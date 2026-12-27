"""Shared App Shortcuts, widget intent and Home Screen contract for iOS bundles."""

HOST_BUNDLE = "Logseq.app"
WIDGET_BUNDLE = "LogseqWidgets.appex"
HOST_FOREGROUND = frozenset({
    "QuickAddIntent", "RecordAudioIntent", "OpenJournalIntent", "TakePictureIntent",
})
HOST_BACKGROUND = frozenset({
    "CaptureToJournalIntent", "CaptureTaskToJournalIntent",
})
APP_SHORTCUTS = HOST_FOREGROUND | HOST_BACKGROUND
WIDGET_FOREGROUND = HOST_FOREGROUND - {"TakePictureIntent"}
WIDGET_STATUS = frozenset({
    "SetWidgetTaskStatusIntent", "ShowWidgetTaskStatusesIntent", "RefreshRandomBlocksWidgetIntent",
})
HOST_ACTIONS = APP_SHORTCUTS | {"CapturePhotoToJournalIntent"} | WIDGET_STATUS
WIDGET_ACTIONS = WIDGET_FOREGROUND | WIDGET_STATUS
HOME_SHORTCUTS = [
    ("logseq://audio", "Voice"),
    ("logseq://capture", "Quick Add"),
]


def _bundle_actions_error(bundle, metadata, required, foreground):
    if not isinstance(metadata, dict):
        return f"{bundle}: missing App Intents metadata"
    actions = metadata.get("actions")
    if not isinstance(actions, dict):
        return f"{bundle}: missing App Intents actions metadata"
    missing = sorted(required - set(actions))
    if missing:
        return f"{bundle}: missing App Intents actions {missing}"
    for identifier in sorted(required):
        action = actions[identifier]
        if not isinstance(action, dict):
            return f"{bundle}: invalid App Intents action metadata for {identifier}"
        if identifier in foreground:
            if action.get("openAppWhenRun") is not True:
                return f"{bundle}: {identifier} must set openAppWhenRun = true"
        elif action.get("openAppWhenRun"):
            return f"{bundle}: {identifier} must keep openAppWhenRun false"
    return None


def shortcuts_error(host, host_info, widget, widget_info):
    """Return an actionable error for the iOS shortcut and widget contract, else None."""
    if not isinstance(host_info, dict):
        return f"{HOST_BUNDLE}: invalid Info.plist"
    if not isinstance(widget_info, dict):
        return f"{WIDGET_BUNDLE}: invalid Info.plist"
    error = _bundle_actions_error(HOST_BUNDLE, host, HOST_ACTIONS, HOST_FOREGROUND)
    if error:
        return error
    error = _bundle_actions_error(WIDGET_BUNDLE, widget, WIDGET_ACTIONS, WIDGET_FOREGROUND)
    if error:
        return error
    entries = host.get("autoShortcuts")
    if not isinstance(entries, list) or not all(
            isinstance(entry, dict) and isinstance(entry.get("actionIdentifier"), str) for entry in entries):
        return f"{HOST_BUNDLE}: autoShortcuts must list actionIdentifier entries"
    expected = sorted(APP_SHORTCUTS)
    actual = sorted(entry["actionIdentifier"] for entry in entries)
    if actual != expected:
        return f"{HOST_BUNDLE}: autoShortcuts must list {expected} once; found {actual}"
    if widget_info.get("UIDeviceFamily") != [1, 2]:
        return "Widget extension must set UIDeviceFamily to [1, 2] for iPhone and iPad"
    items = host_info.get("UIApplicationShortcutItems")
    if not isinstance(items, list) or not all(isinstance(item, dict) for item in items):
        return f"{HOST_BUNDLE}: UIApplicationShortcutItems must list {HOME_SHORTCUTS}"
    actual = [(item.get("UIApplicationShortcutItemType"), item.get("UIApplicationShortcutItemTitle")) for item in items]
    if actual != HOME_SHORTCUTS:
        return f"{HOST_BUNDLE}: Home Screen quick actions must be {HOME_SHORTCUTS}; found {actual}"
    return None
