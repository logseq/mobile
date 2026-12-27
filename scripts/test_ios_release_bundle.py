#!/usr/bin/env python3
"""Focused tests for the shared iOS release contracts."""

import copy
import plistlib
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from ios_shortcuts import shortcuts_error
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


def shortcut_fixture():
    foreground = ("QuickAddIntent", "RecordAudioIntent", "OpenJournalIntent", "TakePictureIntent")
    background = ("CaptureToJournalIntent", "CaptureTaskToJournalIntent")
    statuses = ("SetWidgetTaskStatusIntent", "ShowWidgetTaskStatusesIntent", "RefreshRandomBlocksWidgetIntent")
    host_actions = {name: {"openAppWhenRun": True} for name in foreground}
    host_actions.update({name: {"openAppWhenRun": False} for name in (*background, "CapturePhotoToJournalIntent", *statuses)})
    host_actions["ShowWidgetTaskStatusesIntent"] = {}
    widget_actions = {name: {"openAppWhenRun": True} for name in foreground[:3]}
    widget_actions.update({name: {"openAppWhenRun": False} for name in statuses})
    host_info = {"UIApplicationShortcutItems": [
        {"UIApplicationShortcutItemType": url, "UIApplicationShortcutItemTitle": title}
        for url, title in (("logseq://audio", "Voice"), ("logseq://capture", "Quick Add"))
    ]}
    return (
        {"actions": host_actions, "autoShortcuts": [{"actionIdentifier": name} for name in foreground + background]},
        host_info, {"actions": widget_actions}, {"UIDeviceFamily": [1, 2]},
    )


class ShortcutContractTests(unittest.TestCase):
    def test_good_accepts_shuffled_and_omitted_defaults(self):
        fixture = shortcut_fixture()
        self.assertIsNone(shortcuts_error(*fixture))
        fixture[0]["autoShortcuts"].reverse()
        for metadata in (fixture[0], fixture[2]):
            for action in metadata["actions"].values():
                if action.get("openAppWhenRun") is False:
                    action.pop("openAppWhenRun")
        self.assertIsNone(shortcuts_error(*fixture))

    def test_missing_or_duplicate_shortcuts(self):
        for identifier in ("TakePictureIntent", "CaptureTaskToJournalIntent"):
            with self.subTest(identifier=identifier):
                fixture = shortcut_fixture()
                host = fixture[0]
                host["autoShortcuts"] = [s for s in host["autoShortcuts"] if s["actionIdentifier"] != identifier]
                self.assertIn(identifier, shortcuts_error(*fixture))
        fixture = shortcut_fixture()
        fixture[0]["autoShortcuts"].append({"actionIdentifier": "QuickAddIntent"})
        error = shortcuts_error(*fixture)
        self.assertGreaterEqual(error.count("QuickAddIntent"), 2)

    def test_missing_action_metadata(self):
        for index, identifier in ((0, "CapturePhotoToJournalIntent"), (2, "QuickAddIntent")):
            with self.subTest(identifier=identifier):
                fixture = shortcut_fixture()
                fixture[index]["actions"].pop(identifier)
                self.assertIn(identifier, shortcuts_error(*fixture))

    def test_open_app_when_run_flags(self):
        for index, identifier, value in [
            (0, "QuickAddIntent", False), (0, "QuickAddIntent", None),
            (2, "RecordAudioIntent", False), (0, "CaptureToJournalIntent", True),
            (0, "CapturePhotoToJournalIntent", True), (0, "SetWidgetTaskStatusIntent", True),
            (2, "RefreshRandomBlocksWidgetIntent", True),
        ]:
            with self.subTest(identifier=identifier, value=value):
                fixture = shortcut_fixture()
                action = fixture[index]["actions"][identifier]
                if value is None:
                    action.pop("openAppWhenRun", None)
                else:
                    action["openAppWhenRun"] = value
                self.assertIn(identifier, shortcuts_error(*fixture))

    def test_widget_family_and_home_screen(self):
        fixture = shortcut_fixture()
        fixture[3]["UIDeviceFamily"] = [1]
        self.assertIn("UIDeviceFamily", shortcuts_error(*fixture))
        fixture = shortcut_fixture()
        fixture[1]["UIApplicationShortcutItems"][1]["UIApplicationShortcutItemTitle"] = "Add"
        self.assertIn("Home Screen", shortcuts_error(*fixture))
        fixture = shortcut_fixture()
        fixture[1]["UIApplicationShortcutItems"].reverse()
        self.assertIn("Home Screen", shortcuts_error(*fixture))

    def test_malformed_shortcuts_and_null_widget(self):
        fixture = shortcut_fixture()
        fixture[0]["autoShortcuts"] = ["QuickAddIntent"]
        self.assertIn("autoShortcuts", shortcuts_error(*fixture))
        host, host_info, _, widget_info = shortcut_fixture()
        self.assertIsNotNone(shortcuts_error(host, host_info, None, widget_info))


if __name__ == "__main__":
    unittest.main()
