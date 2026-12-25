#!/bin/bash
# Restore duniverse from the lockfile and extra logseq.opam git pins.
# Idempotent. bash 3.2 compatible (no mapfile / associative arrays).
# opam-monorepo 0.3.6 segfaults on macOS/OCaml 5.5.0, so macOS always uses
# .cursor/vendor-duniverse.py. Linux still prefers opam-monorepo.
set -euo pipefail

export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin${PATH:+:$PATH}"
export GIT_TERMINAL_PROMPT=0
export OPAMYES=1

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

if command -v opam >/dev/null 2>&1; then
  eval "$(opam env --switch=5.5.2 --set-switch 2>/dev/null)" || true
fi

if command -v opam >/dev/null 2>&1; then
  opam pin add -n -y melange-edn-core git+https://github.com/logseq/melange-edn.git#main
  opam pin add -n -y melange-edn-native git+https://github.com/logseq/melange-edn.git#main
  opam pin add -n -y melange-transit-core git+https://github.com/logseq/melange-transit.git#main
  opam pin add -n -y melange-transit-native git+https://github.com/logseq/melange-transit.git#main
fi

pulled=0
if [ "$(uname -s)" != Darwin ] && command -v opam >/dev/null 2>&1; then
  if [ ! -d duniverse ] || [ ! -d duniverse/lui ]; then
    attempt=1
    while [ "$attempt" -le 3 ]; do
      if opam exec --switch=5.5.2 -- opam-monorepo pull; then
        pulled=1
        break
      fi
      attempt=$((attempt + 1))
      sleep 10
    done
  else
    pulled=1
  fi
fi

if [ "$pulled" -ne 1 ]; then
  PYTHONUNBUFFERED=1 python3 "$repo_root/.cursor/vendor-duniverse.py"
# Python already handles the extra logseq.opam pins.
elif [ -f logseq.opam ]; then
  grep -oE 'logseq/[A-Za-z0-9_-]+\.git#[A-Za-z0-9._/-]+' logseq.opam | sort -u |
    while IFS= read -r pin; do
      repository=${pin%%#*}
      revision=${pin##*#}
      checkout="duniverse/$(basename "$repository" .git)"
      if [ -d "$checkout/.git" ]; then
        current=$(git -c core.fsmonitor=false -c core.untrackedCache=false \
          -C "$checkout" rev-parse --verify --quiet HEAD 2>/dev/null || true)
        if [ "$current" = "$revision" ] ||
          { [ -n "$current" ] &&
            ! printf '%s\n' "$revision" | grep -Eq '^[0-9a-fA-F]{40}$'; }; then
          continue
        fi
        git -c core.fsmonitor=false -c core.untrackedCache=false \
          -C "$checkout" fetch --quiet --depth=1 origin "$revision"
        git -c core.fsmonitor=false -c core.untrackedCache=false \
          -C "$checkout" checkout --quiet --detach FETCH_HEAD
        continue
      fi
      # Archive dirs from the lockfile have no .git; leave them alone.
      if [ -d "$checkout" ]; then
        continue
      fi
      git -c core.fsmonitor=false -c core.untrackedCache=false \
        clone --quiet --depth=1 "https://github.com/$repository" "$checkout"
      git -c core.fsmonitor=false -c core.untrackedCache=false \
        -C "$checkout" fetch --quiet --depth=1 origin "$revision"
      git -c core.fsmonitor=false -c core.untrackedCache=false \
        -C "$checkout" checkout --quiet --detach FETCH_HEAD
    done
fi

test -d duniverse
echo "vendor-ocaml: ok"
