#!/usr/bin/env python3
"""Populate duniverse/ from logseq.opam.locked without opam-monorepo.

opam-monorepo 0.3.6 segfaults on macOS/OCaml 5.5.0 (exit 139). This reader
understands x-opam-monorepo-duniverse-dirs and is idempotent.
"""
from __future__ import annotations

import hashlib
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request
import zipfile
from urllib.parse import urlsplit
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOCK = ROOT / "logseq.opam.locked"
DUNIVERSE = ROOT / "duniverse"
OPAM = ROOT / "logseq.opam"
JOBS = int(os.environ.get("LOGSEQ_VENDOR_JOBS", "8"))
GIT = [
    "git",
    "-c",
    "core.fsmonitor=false",
    "-c",
    "core.untrackedCache=false",
]
GIT_ENV = dict(os.environ)
GIT_ENV["GIT_OPTIONAL_LOCKS"] = "0"
SRC_MARKER = ".logseq-vendor-src"
OPAM_CACHE = "https://opam.ocaml.org/cache"
DIGEST_LENGTHS = {"md5": 32, "sha256": 64, "sha512": 128}


def parse_quoted_list(src: str, start: int) -> tuple[object, int]:
    """Parse an opam list starting at src[start] == '['."""
    i = start + 1
    n = len(src)
    items: list[object] = []
    while i < n:
        while i < n and src[i] in " \t\r\n":
            i += 1
        if i >= n:
            break
        if src[i] == "]":
            return items, i + 1
        if src[i] == "[":
            item, i = parse_quoted_list(src, i)
            items.append(item)
            continue
        if src[i] == '"':
            i += 1
            buf: list[str] = []
            while i < n:
                ch = src[i]
                if ch == "\\":
                    i += 1
                    if i < n:
                        buf.append(src[i])
                        i += 1
                    continue
                if ch == '"':
                    i += 1
                    break
                buf.append(ch)
                i += 1
            items.append("".join(buf))
            continue
        raise ValueError("unexpected token at %d: %r" % (i, src[i : i + 20]))
    raise ValueError("unclosed list")


def duniverse_entries(lock_text: str) -> list[tuple[str, str, list[str]]]:
    marker = "x-opam-monorepo-duniverse-dirs:"
    pos = lock_text.find(marker)
    if pos < 0:
        raise SystemExit("lockfile is missing x-opam-monorepo-duniverse-dirs")
    i = lock_text.find("[", pos)
    parsed, _ = parse_quoted_list(lock_text, i)
    entries: list[tuple[str, str, list[str]]] = []
    for item in parsed:
        if not isinstance(item, list) or len(item) < 2:
            continue
        url = item[0]
        name = item[1]
        hashes: list[str] = []
        if len(item) >= 3 and isinstance(item[2], list):
            hashes = [h for h in item[2] if isinstance(h, str)]
        if isinstance(url, str) and isinstance(name, str):
            entries.append((url, name, hashes))
    return entries


def git_checkout(url: str, dest: Path) -> None:
    raw = url
    if raw.startswith("git+"):
        raw = raw[4:]
    revision = ""
    if "#" in raw:
        raw, revision = raw.rsplit("#", 1)
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists() and (dest / ".git").exists():
        try:
            current = subprocess.check_output(
                GIT + ["-C", str(dest), "rev-parse", "HEAD"],
                stderr=subprocess.DEVNULL,
                text=True,
                env=GIT_ENV,
            ).strip()
        except subprocess.CalledProcessError:
            current = ""
        if revision and current == revision:
            return
    if not dest.exists() or not (dest / ".git").exists():
        subprocess.check_call(
            GIT + ["clone", "--quiet", "--depth=1", raw, str(dest)],
            env=GIT_ENV,
        )
    if revision:
        try:
            current = subprocess.check_output(
                GIT + ["-C", str(dest), "rev-parse", "HEAD"],
                stderr=subprocess.DEVNULL,
                text=True,
                env=GIT_ENV,
            ).strip()
        except subprocess.CalledProcessError:
            current = ""
        if current == revision:
            return
        fetch_from = "origin"
        remotes = subprocess.check_output(
            GIT + ["-C", str(dest), "remote"],
            text=True,
            env=GIT_ENV,
        )
        if "origin" not in remotes.split():
            fetch_from = raw
        subprocess.check_call(
            GIT + ["-C", str(dest), "fetch", "--quiet", "--depth=1", fetch_from, revision],
            env=GIT_ENV,
        )
        subprocess.check_call(
            GIT + ["-C", str(dest), "checkout", "--quiet", "--detach", "FETCH_HEAD"],
            env=GIT_ENV,
        )


def extract_archive(archive: Path, dest: Path) -> None:
    tmp = Path(tempfile.mkdtemp(prefix="logseq-vendor-"))
    try:
        name = archive.name.lower()
        if name.endswith(".zip"):
            with zipfile.ZipFile(archive) as zf:
                zf.extractall(tmp)
        else:
            with tarfile.open(archive) as tf:
                try:
                    tf.extractall(tmp, filter="data")
                except TypeError:
                    tf.extractall(tmp)
        children = [p for p in tmp.iterdir() if p.name != "__MACOSX"]
        src = children[0] if len(children) == 1 else tmp
        shutil.copytree(src, dest)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def _digest(data: bytes, algo: str) -> str:
    if algo == "sha256":
        return hashlib.sha256(data).hexdigest()
    if algo == "sha512":
        return hashlib.sha512(data).hexdigest()
    if algo == "md5":
        return hashlib.md5(data).hexdigest()
    raise ValueError("unsupported digest %s" % algo)


def verify_archive(path: Path, hashes: list[str]) -> None:
    if not hashes:
        return
    data = path.read_bytes()
    last_err: Exception | None = None
    for spec in hashes:
        if "=" not in spec:
            continue
        algo, expected = spec.split("=", 1)
        try:
            actual = _digest(data, algo)
        except ValueError as exc:
            last_err = exc
            continue
        if actual != expected:
            raise ValueError("%s mismatch for %s" % (algo, path.name))
        return
    if last_err is not None:
        raise last_err
    raise ValueError("no usable lockfile digest for %s" % path.name)


def src_marker(url: str, hashes: list[str]) -> str:
    preferred = next((h for h in hashes if h.startswith("sha256=")), "")
    if not preferred and hashes:
        preferred = hashes[0]
    return "%s\n%s\n" % (url, preferred)


def dest_is_current(dest: Path, url: str, hashes: list[str]) -> bool:
    expected = src_marker(url, hashes)
    marker = dest / SRC_MARKER
    if dest.exists() and marker.is_file():
        return marker.read_text() == expected
    if dest.exists() and any(p.name != SRC_MARKER for p in dest.iterdir()):
        # Existing dirs from before the marker: keep them until the lockfile URL
        # or digest changes, then dest_is_current fails and we re-download.
        marker.write_text(expected)
        return True
    return False


def _curl_download(url: str, tmp: Path) -> None:
    subprocess.check_call(
        [
            "curl",
            "-fsSL",
            "--retry",
            "5",
            "--retry-delay",
            "2",
            "--connect-timeout",
            "20",
            "--max-time",
            "180",
            "-o",
            str(tmp),
            url,
        ]
    )


def cache_url(url: str, hashes: list[str]) -> str | None:
    parsed = urlsplit(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        return None
    for spec in hashes:
        algo, sep, digest = spec.partition("=")
        length = DIGEST_LENGTHS.get(algo)
        if not sep or length is None or len(digest) != length:
            continue
        if any(ch not in "0123456789abcdef" for ch in digest):
            continue
        return "%s/%s/%s/%s" % (OPAM_CACHE, algo, digest[:2], digest)
    return None


def _cache_download(url: str, tmp: Path) -> None:
    with urllib.request.urlopen(url, timeout=30) as response, tmp.open("wb") as out:
        shutil.copyfileobj(response, out)


def fetch_archive(url: str, dest: Path, hashes: list[str] | None = None) -> None:
    hashes = hashes or []
    if dest_is_current(dest, url, hashes):
        return
    suffix = Path(url.split("?")[0]).suffix or ".tgz"
    cache_candidate = cache_url(url, hashes)
    cache_tried = False
    last_err: Exception | None = None
    for attempt in range(1, 6):
        fd, tmp_name = tempfile.mkstemp(prefix="logseq-vendor-", suffix=suffix)
        os.close(fd)
        tmp = Path(tmp_name)
        try:
            try:
                try:
                    _curl_download(url, tmp)
                except (OSError, subprocess.CalledProcessError):
                    urllib.request.urlretrieve(url, tmp)
                verify_archive(tmp, hashes)
            except Exception:
                if cache_candidate is None or cache_tried:
                    raise
                cache_tried = True
                _cache_download(cache_candidate, tmp)
                verify_archive(tmp, hashes)
            dest.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(prefix=".logseq-vendor-", dir=dest.parent) as staging:
                staged = Path(staging) / "tree"
                extract_archive(tmp, staged)
                (staged / SRC_MARKER).write_text(src_marker(url, hashes))
                if dest.exists():
                    shutil.rmtree(dest)
                os.rename(staged, dest)
            return
        except Exception as exc:
            last_err = exc
            time.sleep(attempt * 2)
        finally:
            tmp.unlink(missing_ok=True)
    raise last_err if last_err is not None else RuntimeError("download failed: %s" % url)


def vendor_one(url: str, name: str, hashes: list[str] | None = None) -> str:
    dest = DUNIVERSE / name
    if url.startswith("git+") or url.startswith("git://"):
        git_checkout(url, dest)
    else:
        fetch_archive(url, dest, hashes or [])
    return name


def extra_pins(lock_names: set[str]) -> None:
    if not OPAM.exists():
        return
    text = OPAM.read_text()
    pins = sorted(set(
        line for line in __import__("re").findall(
            r"logseq/[A-Za-z0-9_-]+\.git#[A-Za-z0-9._/-]+", text
        )
    ))
    for pin in pins:
        repository, revision = pin.split("#", 1)
        name = Path(repository).stem
        if name in lock_names:
            continue
        dest = DUNIVERSE / name
        git_checkout("git+https://github.com/%s#%s" % (repository, revision), dest)


def write_duniverse_dune() -> None:
    DUNIVERSE.mkdir(parents=True, exist_ok=True)
    (DUNIVERSE / "dune").write_text("; generated by .cursor/vendor-duniverse.py\n(vendored_dirs *)\n")


def main() -> int:
    if not LOCK.exists():
        print("error: missing", LOCK, file=sys.stderr)
        return 1
    entries = duniverse_entries(LOCK.read_text())
    DUNIVERSE.mkdir(parents=True, exist_ok=True)
    print("vendor-duniverse: %d lockfile dirs" % len(entries))
    errors: list[tuple[str, str, list[str], Exception]] = []
    with ThreadPoolExecutor(max_workers=JOBS) as pool:
        futs = {
            pool.submit(vendor_one, url, name, hashes): (url, name, hashes)
            for url, name, hashes in entries
        }
        for fut in as_completed(futs):
            url, name, hashes = futs[fut]
            try:
                fut.result()
                print("  ok", name, flush=True)
            except Exception as exc:
                errors.append((url, name, hashes, exc))
                print("  fail", name, exc, file=sys.stderr, flush=True)
    if errors:
        print("vendor-duniverse: retrying %d failed dirs serially" % len(errors), flush=True)
        remaining: list[tuple[str, str, list[str], Exception]] = []
        for url, name, hashes, _exc in errors:
            try:
                vendor_one(url, name, hashes)
                print("  ok", name, "(retry)", flush=True)
            except Exception as exc:
                remaining.append((url, name, hashes, exc))
                print("  fail", name, exc, file=sys.stderr, flush=True)
        errors = remaining
    extra_pins({name for _url, name, _hashes in entries})
    write_duniverse_dune()
    if errors:
        print("error: %d duniverse entries failed" % len(errors), file=sys.stderr)
        return 1
    if not (DUNIVERSE / "lui").is_dir() and not any(DUNIVERSE.iterdir()):
        print("error: duniverse is empty", file=sys.stderr)
        return 1
    print("vendor-duniverse: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
