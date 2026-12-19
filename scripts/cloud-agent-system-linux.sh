#!/usr/bin/env bash
# Linux Cloud Agent system layer: apt packages, SDL3, OCaml 5.5.2 / opam 2.6.1.
# Idempotent. Sourced or executed from cloud-agent-install.sh / base-install-linux.sh.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export GIT_TERMINAL_PROMPT=0
export OPAMYES=1

SDL3_PREFIX="${LOGSEQ_SDL3_PREFIX:-/opt/sdl3}"
export PKG_CONFIG_PATH="${SDL3_PREFIX}/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export LD_LIBRARY_PATH="${SDL3_PREFIX}/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export LIBRARY_PATH="${SDL3_PREFIX}/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
export C_INCLUDE_PATH="${SDL3_PREFIX}/include${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"

sudo apt-get update -qq
sudo apt-get install -y -qq \
  build-essential cmake ninja-build pkg-config unzip \
  opam bubblewrap m4 \
  libsqlite3-dev libffi-dev \
  libsdl2-dev libsdl2-ttf-dev \
  libpango1.0-dev libcairo2-dev \
  libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxfixes-dev \
  libxi-dev libxss-dev libxtst-dev libwayland-dev libxkbcommon-dev \
  libdbus-1-dev libibus-1.0-dev libudev-dev \
  libasound2-dev libpulse-dev libdrm-dev libgbm-dev \
  libegl1-mesa-dev libgles2-mesa-dev \
  openjdk-21-jdk

PROFILE_SNIPPET="$HOME/.profile"
MARKER='# logseq-mobile-cloud-agent'
if ! grep -qF "$MARKER" "$PROFILE_SNIPPET" 2>/dev/null; then
  cat >> "$PROFILE_SNIPPET" <<EOF

$MARKER
export PKG_CONFIG_PATH="${SDL3_PREFIX}/lib/pkgconfig\${PKG_CONFIG_PATH:+:\$PKG_CONFIG_PATH}"
export LD_LIBRARY_PATH="${SDL3_PREFIX}/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
export LIBRARY_PATH="${SDL3_PREFIX}/lib\${LIBRARY_PATH:+:\$LIBRARY_PATH}"
export C_INCLUDE_PATH="${SDL3_PREFIX}/include\${C_INCLUDE_PATH:+:\$C_INCLUDE_PATH}"
export ANDROID_HOME="\${ANDROID_HOME:-\$HOME/android-sdk}"
export ANDROID_SDK_ROOT="\$ANDROID_HOME"
export PATH="\$ANDROID_HOME/cmdline-tools/latest/bin:\$ANDROID_HOME/platform-tools:\$ANDROID_HOME/emulator\${PATH:+:\$PATH}"
if command -v opam >/dev/null 2>&1; then
  eval "\$(opam env --switch=5.5.2 --set-switch 2>/dev/null)" || true
fi
EOF
fi

if ! PKG_CONFIG_PATH="${SDL3_PREFIX}/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}" \
     pkg-config --exists sdl3; then
  sudo mkdir -p "$SDL3_PREFIX"
  sudo chown "$(whoami)" "$SDL3_PREFIX"
  TMP_SDL=$(mktemp -d)
  trap 'rm -rf "$TMP_SDL"' EXIT
  curl -fsSL \
    https://raw.githubusercontent.com/logseq/ocaml-sdl3/a9919c19bb4a0ba4857142f007ad93dd2563e799/tooling/install_sdl3.py \
    -o "$TMP_SDL/install_sdl3.py"
  python3 "$TMP_SDL/install_sdl3.py" "$SDL3_PREFIX"
  trap - EXIT
  rm -rf "$TMP_SDL"
fi
sudo ldconfig || true

if [ ! -d "${OPAMROOT:-$HOME/.opam}" ]; then
  opam init --disable-sandboxing -a --bare
fi
if ! opam switch list --color=never --short 2>/dev/null | grep -qx '5.5.2'; then
  opam switch create 5.5.2
fi
eval "$(opam env --switch=5.5.2 --set-switch)"

echo "cloud-agent-system-linux: ok"
