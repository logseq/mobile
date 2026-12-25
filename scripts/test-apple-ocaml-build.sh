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

fixture=$(mktemp -d "${TMPDIR:-/tmp}/logseq-apple-gate.XXXXXX")
trap 'rm -rf -- "$fixture"' EXIT
mkdir -p "$fixture/repo/scripts"
cp "$repo_root/scripts/build-mobile-ios-simulator.sh" \
  "$repo_root/scripts/build-mobile-ios-device.sh" "$fixture/repo/scripts/"
printf '#!/usr/bin/env bash\nexit 71\n' >"$fixture/repo/scripts/bootstrap-ios-ocaml.sh"
printf '#!/usr/bin/env bash\nexit 72\n' >"$fixture/repo/scripts/build-mobile-libffi.sh"
chmod +x "$fixture/repo/scripts/"*.sh

run_gate() {
  local script=$1 expected=$2 label=$3 status
  shift 3
  set +e
  env -u LOGSEQ_APPLE_TOOLCHAIN_ROOT -u LOGSEQ_IOS_TOOLCHAIN_PREFIX \
    -u LOGSEQ_IOS_OCAML_VERSION -u LOGSEQ_IOS_DEPLOYMENT_TARGET \
    -u LOGSEQ_IOS_BUNDLE_ID \
    LOGSEQ_IOS_CONFIG="$fixture/absent-device-config" \
    LOGSEQ_IOS_LINK_INPUTS_ONLY=1 \
    LOGSEQ_IOS_SWIFT_SCRATCH_PATH="$fixture/swift" "$@" \
    "$fixture/repo/scripts/$script" >/dev/null 2>&1
  status=$?
  set -e
  if [[ $status != "$expected" ]]; then
    echo "not ok - $label: expected exit $expected, got $status" >&2
    exit 1
  fi
  echo "ok - $label"
}

for script in build-mobile-ios-simulator.sh build-mobile-ios-device.sh; do
  if [[ $script == *simulator* ]]; then
    target=arm64-apple-ios17.0-simulator-5.5.2
  else
    target=arm64-apple-ios17.0-5.5.2
  fi
  managed="$fixture/repo/_build/apple-toolchains/ios/$target"
  mkdir -p "$managed/bin"
  printf '#!/bin/sh\n' >"$managed/bin/ocamlopt.opt"
  chmod +x "$managed/bin/ocamlopt.opt"
  run_gate "$script" 71 "$script managed missing stamp invokes bootstrap"
  : >"$managed/.logseq-toolchain-complete"
  run_gate "$script" 72 "$script warm stamped target skips bootstrap"
  external="$fixture/external/$target"
  mkdir -p "$external/bin"
  printf '#!/bin/sh\n' >"$external/bin/ocamlopt.opt"
  chmod +x "$external/bin/ocamlopt.opt"
  run_gate "$script" 72 "$script explicit prefix without stamp skips bootstrap" \
    LOGSEQ_IOS_TOOLCHAIN_PREFIX="$external"
done

cat >"$fixture/repo/scripts/bootstrap-ios-ocaml.sh" <<'EOF'
#!/usr/bin/env bash
[[ ${LOGSEQ_APPLE_TOOLCHAIN_ROOT-} == "$EXPECTED_TOOLCHAIN_ROOT" && ${LOGSEQ_IOS_OCAML_VERSION-} == 9.9.9 && ${LOGSEQ_IOS_DEPLOYMENT_TARGET-} == 18.2 && -z ${LOGSEQ_IOS_BUNDLE_ID-} ]] || exit 73
exit 71
EOF
chmod +x "$fixture/repo/scripts/bootstrap-ios-ocaml.sh"
cat >"$fixture/plain-device.env" <<EOF
LOGSEQ_APPLE_TOOLCHAIN_ROOT='$fixture/custom-toolchains'
LOGSEQ_IOS_OCAML_VERSION='9.9.9'
LOGSEQ_IOS_DEPLOYMENT_TARGET='18.2'
LOGSEQ_IOS_BUNDLE_ID='synthetic.unrelated.marker'
EOF
run_gate build-mobile-ios-device.sh 71 "device plain config propagates bootstrap selectors" \
  LOGSEQ_IOS_CONFIG="$fixture/plain-device.env" \
  EXPECTED_TOOLCHAIN_ROOT="$fixture/custom-toolchains"
