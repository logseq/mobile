#!/usr/bin/env python3
"""Focused tests for the shared iOS share extension activation contract."""

import copy
import plistlib
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from ios_share_activation import SHARE_BUNDLE, share_activation_error

TRACKED = plistlib.loads((ROOT / "apple/App/ShareExtension/Info.plist").read_bytes())
TEXT = "NSExtensionActivationSupportsText"
IMAGE = "NSExtensionActivationSupportsImageWithMaxCount"
FILE = "NSExtensionActivationSupportsFileWithMaxCount"


class ShareActivationTests(unittest.TestCase):
    def check(self, mutate, fragment):
        info = copy.deepcopy(TRACKED)
        attributes = info["NSExtension"]["NSExtensionAttributes"]
        mutate(info, attributes["NSExtensionActivationRule"])
        error = share_activation_error(info)
        self.assertIsNotNone(error)
        self.assertIn(SHARE_BUNDLE, error)
        self.assertIn(fragment, error)

    def test_tracked_plist_is_accepted(self):
        self.assertIsNone(share_activation_error(TRACKED))

    def test_missing_and_disabled_fields_are_rejected(self):
        cases = [
            (lambda i, r: i.pop("NSExtension"), "missing NSExtension dictionary"),
            (lambda i, r: i["NSExtension"].pop("NSExtensionAttributes"), "missing share activation rule"),
            (lambda i, r: i["NSExtension"]["NSExtensionAttributes"].pop("NSExtensionActivationRule"), "missing share activation rule"),
            (lambda i, r: r.clear(), "text sharing is disabled"),
            (lambda i, r: r.update({TEXT: False}), "text sharing is disabled"),
            (lambda i, r: r.update({TEXT: "true"}), "text sharing is disabled"),
            (lambda i, r: r.update({TEXT: 1}), "text sharing is disabled"),
            (lambda i, r: r.update({IMAGE: 0}), "image sharing is disabled"),
            (lambda i, r: r.update({FILE: 0}), "file sharing is disabled"),
            (lambda i, r: r.update({IMAGE: -1}), "image sharing is disabled"),
        ]
        for mutate, fragment in cases:
            with self.subTest(fragment=fragment):
                self.check(mutate, fragment)

    def test_missing_and_malformed_counts_are_rejected(self):
        for key, kind in [(IMAGE, "image"), (FILE, "file")]:
            fragment = f"{kind} sharing is disabled"
            for value in [None, "20", 20.5, True, False]:
                with self.subTest(key=key, value=value):
                    self.check(lambda i, r, k=key, v=value: r.__setitem__(k, v), fragment)
            with self.subTest(key=key, case="missing"):
                self.check(lambda i, r, k=key: r.pop(k), fragment)
if __name__ == "__main__":
    unittest.main()
