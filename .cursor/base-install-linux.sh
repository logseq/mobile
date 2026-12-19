#!/bin/bash
# Ubuntu Cloud Agent baseInstall: apt toolchain, SDL3, OCaml 5.5.2 / opam 2.6.1, Android SDK
# with emulator + API 34 x86_64 system image for nested-virtualization AVDs.
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

bash "$repo_root/scripts/cloud-agent-system-linux.sh"

export LOGSEQ_ANDROID_EMULATOR=1
bash "$repo_root/.cursor/install-android-sdk.sh"

eval "$(opam env --switch=5.5.2 --set-switch)"
opam install --yes --assume-depexts dune.3.24.2 opam-monorepo.0.3.6
test "$(opam --color=never --version)" = "2.6.1"
test "$(opam exec --color=never --switch=5.5.2 -- ocamlc -version)" = "5.5.2"
test "$(opam exec --color=never --switch=5.5.2 -- dune --version)" = "3.24.2"

echo "base-install-linux: ok"
