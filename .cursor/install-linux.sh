#!/bin/bash
# Ubuntu Cloud Agent install: duniverse, dune cache, Gradle deps.
# System packages and the Android SDK come from base-install-linux.sh.
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

export LOGSEQ_CLOUD_SKIP_SYSTEM=1
export ANDROID_HOME="${ANDROID_HOME:-$HOME/android-sdk}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator${PATH:+:$PATH}"
export DUNE_CACHE="${DUNE_CACHE:-enabled}"
export DUNE_CACHE_STORAGE_MODE="${DUNE_CACHE_STORAGE_MODE:-copy}"

bash "$repo_root/scripts/cloud-agent-install.sh"

if command -v opam >/dev/null 2>&1; then
  eval "$(opam env --switch=5.5.0 --set-switch)" || true
fi

mkdir -p "$HOME/.config/dune"
printf '(lang dune 3.0)\n(cache enabled)\n' > "$HOME/.config/dune/config"

opam exec --switch=5.5.0 -- dune build \
  shared/native/logseq_e2e_seed.exe \
  shared/native/logseq_sync_client.exe \
  shared/test/test_main.exe

if [ -x android/gradlew ] && [ -d duniverse/lui/platform/android/lui ]; then
  (
    cd android
    ./gradlew --no-daemon :app:compileDebugUnitTestKotlin -PlogseqRequireNativeCore=false
  )
fi

echo "install-linux: ok"
