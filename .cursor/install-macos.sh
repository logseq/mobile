#!/bin/bash
# macOS Cloud Agent install: repo-state deps and build-cache warm-up.
# Idempotent. Compiles the OCaml core and iOS simulator toolchain; does not
# start simulators or run the XCTest / dune runtest suites.
set -euo pipefail

export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}"
export HOMEBREW_NO_AUTO_UPDATE=1
export GIT_TERMINAL_PROMPT=0
export OPAMYES=1
export DUNE_CACHE="${DUNE_CACHE:-enabled}"
export DUNE_CACHE_STORAGE_MODE="${DUNE_CACHE_STORAGE_MODE:-copy}"
export ac_cv_func_pipe2=no
export ac_cv_func_dup3=no

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

# shellcheck disable=SC1091
. "$repo_root/.cursor/cloud-agent-env.sh"

if ! command -v opam >/dev/null 2>&1; then
  echo "error: opam is missing; run base-install-macos.sh first" >&2
  exit 1
fi
eval "$(opam env --switch=5.5.2 --set-switch)"

bash "$repo_root/.cursor/vendor-ocaml.sh"

mkdir -p "$HOME/.config/dune"
printf '(lang dune 3.0)\n(cache enabled)\n' > "$HOME/.config/dune/config"

# Compile the core and the test runner without executing tests.
opam exec --switch=5.5.2 -- dune build \
  shared/native/logseq_e2e_seed.exe \
  shared/native/logseq_sync_client.exe \
  shared/test/test_main.exe

# Cross OCaml + libffi for the iOS Simulator (stamped; skipped when complete).
if [ ! -x "$repo_root/_build/apple-toolchains/ios/arm64-apple-ios17.0-simulator-5.5.2/bin/ocamlopt.opt" ]; then
  bash "$repo_root/scripts/bootstrap-ios-ocaml.sh" simulator
fi
sdk_path=$(xcrun --sdk iphonesimulator --show-sdk-path)
clang=$(xcrun --sdk iphonesimulator --find clang)
clangxx=$(xcrun --sdk iphonesimulator --find clang++)
triple="arm64-apple-ios17.0-simulator"
bash "$repo_root/scripts/build-mobile-libffi.sh" \
  aarch64-apple-darwin \
  "$repo_root/_build/apple-toolchains/ios/libffi-$triple" \
  "$clang -target $triple -isysroot $sdk_path" \
  "$clangxx -target $triple -isysroot $sdk_path" >/dev/null

# SwiftPM downloads (LUI is rewritten from SSH to HTTPS by Cloud Agent git config).
if [ -f apple/Package.swift ]; then
  swift package --package-path apple --disable-sandbox resolve
fi

# Gradle plugin/dep cache for Android JVM work. Native .so is not required.
if [ -x android/gradlew ] && [ -d duniverse/lui/platform/android/lui ]; then
  (
    cd android
    ./gradlew --no-daemon :app:compileDebugUnitTestKotlin -PlogseqRequireNativeCore=false
  )
fi

bash "$repo_root/.cursor/persist-cloud-agent-env.sh"

test -d duniverse/lui
opam exec --color=never --switch=5.5.2 -- dune --version
echo "install-macos: ok"
