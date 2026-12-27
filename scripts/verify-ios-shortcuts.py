#!/usr/bin/env python3
"""Verify the discoverable shortcuts and widget extension in an assembled iOS app."""
import json
import pathlib
import plistlib
import sys

from ios_shortcuts import shortcuts_error

app = pathlib.Path(sys.argv[1])
widget = app / "PlugIns/LogseqWidgets.appex"
def metadata(bundle):
    return json.loads((bundle / "Metadata.appintents/extract.actionsdata").read_bytes())

host = metadata(app)
extension = metadata(widget)
info = plistlib.loads((widget / "Info.plist").read_bytes())
host_info = plistlib.loads((app / "Info.plist").read_bytes())
error = shortcuts_error(host, host_info, extension, info)
if error:
    raise SystemExit(error)
assert info.get("CFBundleSupportedPlatforms") == host_info["CFBundleSupportedPlatforms"], "Widget platform must match host"
assert info["CFBundleIdentifier"] in {
    host_info["CFBundleIdentifier"] + ".shortcuts",
    host_info["CFBundleIdentifier"] + ".widgets",
}, "Widget bundle identifier must belong to the host app"
assert info["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
assert (widget / info["CFBundleExecutable"]).is_file()
print("Verified Logseq app shortcuts, background capture actions, and the embedded widget extension")
