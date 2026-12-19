#!/usr/bin/env bash

set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
expected_root="$repo_root/_build/apple-toolchains"

assert_contains() {
  local name=$1
  local output=$2
  local expected=$3
  if [[ $output != *"$expected"* ]]; then
    echo "not ok - $name: expected '$expected'" >&2
    echo "$output" >&2
    exit 1
  fi
  echo "ok - $name"
}

for script in build-mobile-ios-simulator.sh build-mobile-ios-device.sh; do
  grep -F 'scripts/build-mobile-ocaml.sh' "$repo_root/scripts/$script" >/dev/null || {
    echo "not ok - $script does not use the shared Dune builder" >&2
    exit 1
  }
  if grep -Eq '\.cmx|output-complete-obj|link-objects.txt|build-mobile-ocaml-deps.sh' \
    "$repo_root/scripts/$script"; then
    echo "not ok - $script contains OCaml dependency or linker internals" >&2
    exit 1
  fi
done
echo "ok - iOS scripts delegate OCaml builds to Dune"

for script in build-mobile-ios-simulator.sh build-mobile-ios-device.sh; do
  grep -F 'LOGSEQ_SQLITE_LINK_FILE="$sdk_path/usr/lib/libsqlite3.tbd"' \
    "$repo_root/scripts/$script" >/dev/null || {
    echo "not ok - $script does not use the SDK SQLite text stub" >&2
    exit 1
  }
done
echo "ok - Apple builds use SDK SQLite text stubs"

for script in bootstrap-macos-ocaml.sh build-macos-app.sh test-macos-app-bundle.sh test-macos-build.sh; do
  [[ ! -e "$repo_root/scripts/$script" ]] || {
    echo "not ok - desktop macOS build script still exists: $script" >&2
    exit 1
  }
done
echo "ok - desktop macOS build scripts are removed"

simulator_settings=$(LOGSEQ_IOS_PRINT_BUILD_SETTINGS=1 \
  "$repo_root/scripts/build-mobile-ios-simulator.sh")
assert_contains "simulator uses OCaml 5.5" "$simulator_settings" "ocaml-version=5.5.2"
assert_contains "simulator toolchain is workspace-local" "$simulator_settings" \
  "toolchain-root=$expected_root"

device_settings=$(LOGSEQ_IOS_PRINT_BUILD_SETTINGS=1 \
  "$repo_root/scripts/build-mobile-ios-device.sh")
assert_contains "device uses OCaml 5.5" "$device_settings" "ocaml-version=5.5.2"
assert_contains "device toolchain is workspace-local" "$device_settings" \
  "toolchain-root=$expected_root"
