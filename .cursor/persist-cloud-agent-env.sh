#!/bin/bash
# Copy the Cloud Agent env snippet into $HOME and source it from login shells.
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
src="$repo_root/.cursor/cloud-agent-env.sh"
dest="$HOME/.logseq-mobile-cloud-agent-env.sh"
marker='# logseq-mobile-cloud-agent'

cp "$src" "$dest"

snippet="
$marker
# shellcheck disable=SC1091
[ -f \"$dest\" ] && . \"$dest\"
"

append_once() {
  target=$1
  if [ -f "$target" ] && grep -qF "$marker" "$target" 2>/dev/null; then
    return 0
  fi
  printf '%s\n' "$snippet" >> "$target"
}

append_once "$HOME/.profile"
append_once "$HOME/.bash_profile"
append_once "$HOME/.bashrc"
append_once "$HOME/.zprofile"
append_once "$HOME/.zshrc"
