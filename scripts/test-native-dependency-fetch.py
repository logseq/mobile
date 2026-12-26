#!/usr/bin/env python3
"""Retry one truncated cold dependency download and keep cache/hash behavior."""
import hashlib
import http.client
import io
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "shared/native/nlp"))
import fetch


class Truncated(io.BytesIO):
    def read(self, *args):
        raise http.client.IncompleteRead(b"partial")

class FetchTest(unittest.TestCase):
    def setUp(self):
        entry = tempfile.TemporaryDirectory()
        self.addCleanup(entry.cleanup)
        env = mock.patch.dict("os.environ", {"XDG_CACHE_HOME": entry.name})
        env.start()
        self.addCleanup(env.stop)
        stream = io.BytesIO()
        with tarfile.open(fileobj=stream, mode="w"):
            pass
        self.data = stream.getvalue()
        self.spec = {"url": "https://example.invalid/dependency.tar", "sha256": hashlib.sha256(self.data).hexdigest()}
        self.target = Path(entry.name) / "logseq/native-dependencies" / self.spec["sha256"]

    def test_retry_once_then_warm_cache(self):
        with mock.patch("urllib.request.urlopen", side_effect=[Truncated(), io.BytesIO(self.data)]) as open_url:
            with fetch.archive(self.spec) as source:
                self.assertEqual(source.getmembers(), [])
        self.assertEqual(open_url.call_args_list, [mock.call(self.spec["url"], timeout=60)] * 2)
        self.assertEqual(self.target.read_bytes(), self.data)
        with mock.patch("urllib.request.urlopen", side_effect=AssertionError("warm cache fetched")) as open_url:
            with fetch.archive(self.spec) as source:
                self.assertEqual(source.getmembers(), [])
        self.assertEqual(open_url.call_count, 0)

    def test_second_truncation_propagates_without_cache(self):
        with mock.patch("urllib.request.urlopen", side_effect=[Truncated(), Truncated()]) as open_url:
            with self.assertRaises(http.client.IncompleteRead):
                fetch.archive(self.spec)
        self.assertEqual(open_url.call_count, 2)
        self.assertEqual(list(self.target.parent.glob("*")), [])

    def test_checksum_mismatch_does_not_cache(self):
        with mock.patch("urllib.request.urlopen", side_effect=[io.BytesIO(self.data)]) as open_url:
            with self.assertRaisesRegex(RuntimeError, "checksum mismatch"):
                fetch.archive(dict(self.spec, sha256="0" * 64))
        self.assertEqual((open_url.call_count, list(self.target.parent.glob("*"))), (1, []))

if __name__ == "__main__":
    unittest.main()
