#!/usr/bin/env python3
"""Build and run the Swift UI suite in an app host using Swift Testing directly."""
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def main():
    core = ROOT / "_build/ios-core/simulator"
    manifest = core / "native-link-inputs.txt"
    if not manifest.is_file():
        raise SystemExit("The app build's native link manifest is missing; rebuild the simulator app")
    published = manifest.read_text().rstrip("\r\n")
    link_inputs = published.split(":")
    if len(link_inputs) != 5:
        raise SystemExit("The app build's native link manifest is invalid; rebuild the simulator app")
    if not Path(link_inputs[0]).is_file():
        raise SystemExit("The app build's native core object is missing; rebuild the simulator app")
    scratch = Path(os.environ.get("LOGSEQ_IOS_SWIFT_SCRATCH_PATH") or (ROOT / "apple/.build"))
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    triple = "arm64-apple-ios17.0-simulator"
    environment = os.environ.copy()
    environment["LOGSEQ_NATIVE_LINK_INPUTS"] = published
    environment["LOGSEQ_SIMULATOR_ENTITLEMENTS"] = str(core / "simulator-entitlements.plist")
    configuration = environment.get("LOGSEQ_IOS_CONFIGURATION", "debug")
    subprocess.run(["swift", "build", "--build-system", "native", "--configuration", configuration,
                    "--package-path", str(ROOT / "apple"), "--disable-sandbox", "--scratch-path", str(scratch),
                    "--triple", triple, "--sdk", sdk, "--target", "LogseqTests", "-Xswiftc", "-enable-testing"],
                   env=environment, check=True)
    environment["LOGSEQ_SWIFT_UI_TEST_SUITE"] = "1"
    subprocess.run(["python3", str(ROOT / "apple/Tests/UI/run-simulator-runtime-check.py"),
                    str(ROOT / "apple/Tests/UI/swift-ui-suite.swift"), "SwiftUISuite"], env=environment, check=True)


if __name__ == "__main__":
    main()
