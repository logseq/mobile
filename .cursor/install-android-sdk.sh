#!/bin/bash
# Idempotent Android SDK bootstrap for Cloud Agents (macOS or Linux).
# Installs cmdline-tools, platform 37, build-tools 37.0.0, NDK, and CMake.
# Set LOGSEQ_ANDROID_EMULATOR=1 to also install the emulator, API 34 x86_64
# system image, and a pixel_6 AVD (Linux nested-virtualization path).
set -euo pipefail

export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}"

ANDROID_HOME="${ANDROID_HOME:-$HOME/android-sdk}"
export ANDROID_HOME
export ANDROID_SDK_ROOT="$ANDROID_HOME"

# Pinned to the Homebrew android-commandlinetools cask revision current as of
# this environment (see brew info --cask android-commandlinetools).
CMDLINE_VERSION="${LOGSEQ_ANDROID_CMDLINE_VERSION:-13114758}"
# AGP compileSdk 37 maps to platforms;android-37.0 (not android-37).
PLATFORM="${LOGSEQ_ANDROID_PLATFORM:-android-37.0}"
BUILD_TOOLS="${LOGSEQ_ANDROID_BUILD_TOOLS:-37.0.0}"
NDK="${LOGSEQ_ANDROID_NDK:-27.0.12077973}"
CMAKE="${LOGSEQ_ANDROID_CMAKE:-3.22.1}"
EMU_API="${LOGSEQ_ANDROID_EMU_API:-android-34}"
EMU_IMAGE="system-images;${EMU_API};google_apis;x86_64"

os=$(uname -s)
case "$os" in
  Darwin) tools_zip="commandlinetools-mac-${CMDLINE_VERSION}_latest.zip" ;;
  Linux) tools_zip="commandlinetools-linux-${CMDLINE_VERSION}_latest.zip" ;;
  *)
    echo "error: unsupported OS for Android SDK install: $os" >&2
    exit 1
    ;;
esac

sdkmanager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
if [ ! -x "$sdkmanager" ]; then
  mkdir -p "$ANDROID_HOME/cmdline-tools"
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/logseq-android-sdk.XXXXXX")
  # shellcheck disable=SC2064
  trap "rm -rf -- '$tmp'" EXIT
  curl -fsSLo "$tmp/tools.zip" \
    "https://dl.google.com/android/repository/${tools_zip}"
  unzip -qo "$tmp/tools.zip" -d "$tmp"
  rm -rf "$ANDROID_HOME/cmdline-tools/latest"
  # The zip contains a top-level cmdline-tools/ directory.
  if [ -d "$tmp/cmdline-tools" ]; then
    mv "$tmp/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
  else
    echo "error: unexpected commandlinetools zip layout" >&2
    exit 1
  fi
  trap - EXIT
  rm -rf -- "$tmp"
  sdkmanager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
fi

if [ ! -x "$sdkmanager" ]; then
  echo "error: sdkmanager missing at $sdkmanager" >&2
  exit 1
fi

# yes exits 141 (SIGPIPE) when sdkmanager closes the pipe; that is expected.
set +e
yes 2>/dev/null | "$sdkmanager" --sdk_root="$ANDROID_HOME" --licenses >/dev/null
set -e

# bash 3.2 arrays (not associative). Keep ';' inside quoted package ids.
set -- \
  "platform-tools" \
  "platforms;${PLATFORM}" \
  "build-tools;${BUILD_TOOLS}" \
  "ndk;${NDK}" \
  "cmake;${CMAKE}"
if [ "${LOGSEQ_ANDROID_EMULATOR:-0}" = 1 ]; then
  set -- "$@" "emulator" "$EMU_IMAGE"
fi
"$sdkmanager" --sdk_root="$ANDROID_HOME" --install "$@"

if [ "${LOGSEQ_ANDROID_EMULATOR:-0}" = 1 ]; then
  avdmanager="$ANDROID_HOME/cmdline-tools/latest/bin/avdmanager"
  if [ -x "$avdmanager" ]; then
    avd_home="${ANDROID_AVD_HOME:-$HOME/.android/avd}"
    if [ -d "$avd_home/pixel_6.avd" ]; then
      echo "install-android-sdk: keeping existing AVD pixel_6"
    else
      echo no | "$avdmanager" create avd \
        -n pixel_6 \
        -k "$EMU_IMAGE" \
        --device pixel_6
    fi
  fi
fi

test -x "$ANDROID_HOME/platform-tools/adb"
test -d "$ANDROID_HOME/ndk/$NDK"
echo "install-android-sdk: ok ($ANDROID_HOME)"
