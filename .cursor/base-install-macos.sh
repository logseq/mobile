#!/bin/bash
# macOS Cloud Agent baseInstall: long-lived Homebrew tools, OCaml 5.5.2 / opam 2.6.1, Android SDK.
# Idempotent. Do not switch or install Xcode here (pin it in environment.json).
set -euo pipefail

export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}"
export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1
export GIT_TERMINAL_PROMPT=0
export OPAMYES=1

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

# CI (native-tests.yml) installs sdl2 and sdl2_ttf on macOS. pkgconf is already
# on the Grok Build image; brew install is a no-op when a formula is present.
brew install opam sdl2 sdl2_ttf pkgconf

if [ ! -d "${OPAMROOT:-$HOME/.opam}" ]; then
  opam init --disable-sandboxing -a --bare
fi

# Xcode 27's macOS SDK advertises pipe2/dup3 as macOS 27+ symbols. Autoconf
# link tests still succeed on macOS 26, but calling them SIGSEGVs (same class
# of false-positive as scripts/bootstrap-ios-ocaml.sh). Force them off when
# compiling the host switch.
export ac_cv_func_pipe2=no
export ac_cv_func_dup3=no

switch_ok=0
if opam switch list --color=never --short 2>/dev/null | grep -qx '5.5.2'; then
  s_h="${OPAMROOT:-$HOME/.opam}/5.5.2/lib/ocaml/caml/s.h"
  # A switch compiled against Xcode 27 on macOS 26 will define HAS_PIPE2 and
  # SIGSEGV in Unix.pipe. Rebuild until the host compiler leaves it unset.
  if [ -f "$s_h" ] && ! grep -q '^#define HAS_PIPE2' "$s_h"; then
    switch_ok=1
  fi
fi
if [ "$switch_ok" -ne 1 ]; then
  if opam switch list --color=never --short 2>/dev/null | grep -qx '5.5.2'; then
    opam switch remove --yes 5.5.2
  fi
  opam switch create 5.5.2
fi
eval "$(opam env --switch=5.5.2 --set-switch)"

# Host tools used by CONTRIBUTING.md / CI. Repo libraries come from duniverse.
opam install --yes --assume-depexts dune.3.24.2 opam-monorepo.0.3.6
test "$(opam --color=never --version)" = "2.6.1"
test "$(opam exec --color=never --switch=5.5.2 -- ocamlc -version)" = "5.5.2"
test "$(opam exec --color=never --switch=5.5.2 -- dune --version)" = "3.24.2"

bash "$repo_root/.cursor/install-android-sdk.sh"
bash "$repo_root/.cursor/persist-cloud-agent-env.sh"

ANDROID_HOME="${ANDROID_HOME:-$HOME/android-sdk}"
opam exec --color=never --switch=5.5.2 -- ocamlc -version
opam exec --color=never --switch=5.5.2 -- dune --version
command -v sdkmanager >/dev/null 2>&1 || test -x "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
echo "base-install-macos: ok"
