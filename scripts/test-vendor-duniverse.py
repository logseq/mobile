#!/usr/bin/env python3
"""Interrupted archive copy leaves no partial dependency and retry completes."""
import hashlib
import importlib.util
from io import BytesIO
from pathlib import Path
import shutil
import sys
import tarfile
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]
VENDOR = ROOT / ".cursor" / "vendor-duniverse.py"
FILES = {"META": b"fixture\n", "src/core.ml": b"let x = 1\n"}


def load_vendor():
    spec = importlib.util.spec_from_file_location("vendor_duniverse_under_test", VENDOR)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def snapshot(dest: Path):
    if not dest.exists():
        return None
    return {p.relative_to(dest).as_posix(): p.read_bytes() for p in sorted(dest.rglob("*")) if p.is_file()}


class VendorDuniverseTest(unittest.TestCase):
    def test_interrupted_copy_leaves_no_partial_target_and_retry_completes_warm(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            archive = base / "fixture.tar"
            with tarfile.open(archive, "w") as tf:
                for rel, data in FILES.items():
                    info = tarfile.TarInfo("dep-1.0/" + rel)
                    info.size = len(data)
                    tf.addfile(info, BytesIO(data))
            hashes = ["sha256=" + hashlib.sha256(archive.read_bytes()).hexdigest()]
            url = archive.as_uri()
            dest = base / "project/duniverse/dep-alpha"
            vendor = load_vendor()
            calls = []

            def download(_url, tmp):
                calls.append(_url)
                Path(tmp).write_bytes(archive.read_bytes())

            def interrupted_copytree(src, dst, *args, **kwargs):
                src, dst = Path(src), Path(dst)
                first = next(p for p in sorted(src.rglob("*")) if p.is_file())
                target = dst / first.relative_to(src)
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(first, target)
                raise KeyboardInterrupt("interrupted copy")

            with mock.patch.object(vendor, "_curl_download", side_effect=download):
                with mock.patch.object(vendor.shutil, "copytree", new=interrupted_copytree):
                    with self.assertRaises(KeyboardInterrupt):
                        vendor.fetch_archive(url, dest, hashes)
                visible = snapshot(dest)
                vendor.fetch_archive(url, dest, hashes)
                after_retry = snapshot(dest)
                calls_after_retry = list(calls)
                vendor.fetch_archive(url, dest, hashes)
            expected = dict(FILES)
            expected[vendor.SRC_MARKER] = vendor.src_marker(url, hashes).encode()
            self.assertEqual(after_retry, expected, "visible after interruption=%r calls=%r" % (visible, calls_after_retry))
            self.assertIsNone(visible)
            self.assertEqual(snapshot(dest), expected)
            self.assertEqual(calls, calls_after_retry)


if __name__ == "__main__":
    unittest.main()
