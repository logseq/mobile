#!/usr/bin/env python3
"""Exercise stale SwiftPM resource bundle pruning in both iOS build scripts."""
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
FUNCTION = "prune_stale_swift_resource_bundles"


def extract_function(source, script):
    lines = source.splitlines(keepends=True)
    try:
        start = next(i for i, line in enumerate(lines) if line.startswith(FUNCTION + "() {"))
    except StopIteration:
        raise AssertionError(f"{script} does not define {FUNCTION}")
    if lines[start].rstrip().endswith("}"):
        return lines[start]
    end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("}")), None)
    if end is None:
        raise AssertionError(f"{script} does not close {FUNCTION}")
    return "".join(lines[start:end + 1])


def make_fixture(scratch):
    build = scratch / "platform dir" / "release build"
    stale = [
        build / "Stale_Old.bundle",
        build / "spaced bundle.bundle",
        build / "Logseq_Logseq.bundle",
    ]
    for bundle in stale:
        bundle.mkdir(parents=True)
        (bundle / "payload.txt").write_text("stale resource\n")
    keep_dir = build / "keep-dir"
    keep_dir.mkdir(parents=True)
    (keep_dir / "keep.txt").write_text("keep\n")
    (build / "keep-file.txt").write_text("keep\n")
    (build / "File.bundle").write_text("regular file\n")
    target = scratch / "link target" / "value.txt"
    target.parent.mkdir(parents=True)
    target.write_text("link target\n")
    link = build / "Link.bundle"
    link.symlink_to(target.parent)
    nested = build / "nested dir" / "Nested_Inner.bundle"
    nested.mkdir(parents=True)
    (nested / "keep.txt").write_text("nested keep\n")
    sibling = build.parent / "Sibling.bundle"
    sibling.mkdir()
    (sibling / "keep.txt").write_text("sibling keep\n")
    root_bundle = scratch / "Root.bundle"
    root_bundle.mkdir()
    (root_bundle / "keep.txt").write_text("scratch-root keep\n")
    preserved = [
        (keep_dir / "keep.txt", "keep\n"),
        (build / "keep-file.txt", "keep\n"),
        (build / "File.bundle", "regular file\n"),
        (nested / "keep.txt", "nested keep\n"),
        (sibling / "keep.txt", "sibling keep\n"),
        (root_bundle / "keep.txt", "scratch-root keep\n"),
        (target, "link target\n"),
    ]
    return build, stale, preserved, link, target.parent


def check_script(script):
    relative = script.relative_to(ROOT)
    source = script.read_text()
    calls = re.findall(rf"(?m)^[ \t]*{FUNCTION}[ \t]*$", source)
    assert len(calls) == 1, f"{relative}: expected one call to {FUNCTION}, found {len(calls)}"
    prune = extract_function(source, relative)
    with tempfile.TemporaryDirectory(prefix="logseq-resource-pruning-") as directory:
        scratch = Path(directory) / "fixture with spaces" / "Swift scratch"
        scratch.mkdir(parents=True)
        build, stale, preserved, link, link_target = make_fixture(scratch)
        prelude = (
            "set -euo pipefail\n"
            "die() { echo \"error: $*\" >&2; exit 1; }\n"
            f"swift_scratch_dir={shlex.quote(str(scratch))}\n"
            f"swift_build_dir={shlex.quote(str(build))}\n"
        )
        result = subprocess.run(["/bin/bash", "-c", prelude + prune + f"\n{FUNCTION}\n"],
                                capture_output=True, text=True, timeout=10)
        assert result.returncode == 0, f"{relative}: prune failed: {result.stderr.strip()}"
        for bundle in stale:
            assert not bundle.exists() and not bundle.is_symlink(), \
                f"{relative}: stale bundle survived: {bundle.name}"
        for path, content in preserved:
            assert path.is_file() and not path.is_symlink() and path.read_text() == content, \
                f"{relative}: prune changed unrelated entry: {path.relative_to(scratch)}"
        assert link.is_symlink() and os.readlink(link) == str(link_target), \
            f"{relative}: prune changed unrelated symlink: {link.name}"


def main():
    failures = 0
    for platform in ("device", "simulator"):
        script = ROOT / "scripts" / f"build-mobile-ios-{platform}.sh"
        try:
            check_script(script)
        except (AssertionError, subprocess.TimeoutExpired) as error:
            print(f"not ok - {error}", file=sys.stderr)
            failures += 1
        else:
            print(f"ok - {platform} build prunes stale top-level resource bundles and preserves unrelated entries")
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
