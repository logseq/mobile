#!/usr/bin/env bash
# Cloud Agent install for logseq/mobile (Linux OCaml core).
# Idempotent: safe to re-run. Does not start servers or run tests.
# Set LOGSEQ_CLOUD_SKIP_SYSTEM=1 when baseInstall already ran the system layer.
set -euo pipefail

[ ! -d '/agent/repos/mobile' ] || cd '/agent/repos/mobile' || exit $?
cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

export DEBIAN_FRONTEND=noninteractive
export GIT_TERMINAL_PROMPT=0
export OPAMYES=1
export GIT_CONFIG_COUNT=3
export GIT_CONFIG_KEY_0="url.https://github.com/.insteadOf"
export GIT_CONFIG_VALUE_0="git@github.com:"
export GIT_CONFIG_KEY_1="url.https://github.com/.insteadOf"
export GIT_CONFIG_VALUE_1="ssh://git@github.com/"
export GIT_CONFIG_KEY_2="url.https://github.com/.insteadOf"
export GIT_CONFIG_VALUE_2="git+ssh://git@github.com/"

SDL3_PREFIX="${LOGSEQ_SDL3_PREFIX:-/opt/sdl3}"
export PKG_CONFIG_PATH="${SDL3_PREFIX}/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
export LD_LIBRARY_PATH="${SDL3_PREFIX}/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export LIBRARY_PATH="${SDL3_PREFIX}/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
export C_INCLUDE_PATH="${SDL3_PREFIX}/include${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"

script_dir=$(cd "$(dirname "$0")" && pwd)
if [ "${LOGSEQ_CLOUD_SKIP_SYSTEM:-0}" != 1 ]; then
  bash "$script_dir/cloud-agent-system-linux.sh"
fi

if command -v opam >/dev/null 2>&1; then
  eval "$(opam env --switch=5.5.2 --set-switch)" || true
fi

opam pin add -n -y melange-edn-core git+https://github.com/logseq/melange-edn.git#main
opam pin add -n -y melange-edn-native git+https://github.com/logseq/melange-edn.git#main
opam pin add -n -y melange-transit-core git+https://github.com/logseq/melange-transit.git#main
opam pin add -n -y melange-transit-native git+https://github.com/logseq/melange-transit.git#main

# Fresh switch: install deps then drop lockfile-vendored packages (duniverse owns them).
# Re-runs skip the heavy deps pass when melange + opam-monorepo are already present.
if ! opam list --color=never --installed --short | grep -qx 'opam-monorepo'; then
  opam install . --deps-only --yes --with-test --assume-depexts
  if [ -f logseq.opam.locked ]; then
    comm -12 \
      <(grep -oE '"[a-zA-Z0-9_.-]+" \{= "[^"]*" & \?vendor\}' logseq.opam.locked | cut -d'"' -f2 | sort) \
      <(opam list --color=never --installed --short | sort) \
      | xargs -r opam remove -y || true
  fi
  opam install -y melange.7.0.1-55
  opam install -y opam-monorepo.0.3.6
else
  opam install -y dune.3.24.2 melange.7.0.1-55 opam-monorepo.0.3.6
fi
opam install -y dune.3.24.2

if [ ! -d duniverse ] || [ ! -d duniverse/lui ]; then
  for attempt in 1 2 3; do
    if opam exec -- opam-monorepo pull; then
      break
    fi
    [ "$attempt" -lt 3 ] || exit 1
    sleep 10
  done
fi

# Pin-depends that opam-monorepo does not vendor (logseq git pins).
if [ -f logseq.opam ]; then
  for pin in $(grep -oE 'logseq/[A-Za-z0-9_-]+\.git#[A-Za-z0-9._/-]+' logseq.opam | sort -u); do
    url="${pin%%#*}"
    sha="${pin##*#}"
    name="$(basename "$url" .git)"
    if [ -d "duniverse/$name" ]; then
      if [ -d "duniverse/$name/.git" ]; then
        current="$(git -C "duniverse/$name" rev-parse HEAD 2>/dev/null || true)"
        if [ "$current" != "$sha" ] && [ "${#sha}" -ge 7 ]; then
          git -C "duniverse/$name" fetch --quiet "https://github.com/$url" "$sha" || true
          git -C "duniverse/$name" checkout --quiet "$sha" 2>/dev/null \
            || git -C "duniverse/$name" checkout --quiet FETCH_HEAD || true
        fi
      fi
      continue
    fi
    git clone --quiet "https://github.com/$url" "duniverse/$name"
    if ! git -C "duniverse/$name" checkout --quiet "$sha"; then
      git -C "duniverse/$name" fetch --quiet "https://github.com/$url" "$sha"
      git -C "duniverse/$name" checkout --quiet FETCH_HEAD
    fi
  done
fi

mkdir -p "$HOME/.config/dune"
printf '(lang dune 3.0)\n(cache enabled)\n' > "$HOME/.config/dune/config"

ocaml -version
dune --version
test "$(opam --color=never --version)" = "2.6.1"
test "$(ocamlc -version)" = "5.5.2"
test "$(dune --version)" = "3.24.2"
case "$(melc --version 2>/dev/null || true)" in
  "Melange 7.0.1-55"*) ;;
  *) echo "error: melange 7.0.1-55 is required (found: $(melc --version 2>/dev/null || echo missing))" >&2; exit 1 ;;
esac
for pin in \
  '"dune" {= "3.24.2"}' \
  '"dune-build-info" {= "3.24.2" & ?vendor}' \
  '"dune-configurator" {= "3.24.2" & ?vendor}' \
  '"js_of_ocaml" {= "6.5.0" & ?vendor}' \
  '"js_of_ocaml-compiler" {= "6.5.0" & ?vendor}' \
  '"js_of_ocaml-ppx" {= "6.5.0" & ?vendor}' \
  '"melange" {= "7.0.1-55" & ?vendor}'; do
  grep -Fq "$pin" logseq.opam.locked || { echo "error: lockfile is missing $pin" >&2; exit 1; }
done
test -d duniverse/lui
pkg-config --exists sdl3
echo "cloud-agent-install: ok"
