#!/bin/bash
# Ubuntu Cloud Agent baseInstall: apt toolchain, SDL3, opam 5.5.0, Android SDK
# with emulator + API 34 x86_64 system image for nested-virtualization AVDs.
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

bash "$repo_root/scripts/cloud-agent-system-linux.sh"

export LOGSEQ_ANDROID_EMULATOR=1
bash "$repo_root/.cursor/install-android-sdk.sh"

eval "$(opam env --switch=5.5.0 --set-switch)"
opam install --yes --assume-depexts dune.3.24.2 opam-monorepo.0.3.6

echo "base-install-linux: ok"
