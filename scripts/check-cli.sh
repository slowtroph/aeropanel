#!/bin/bash
# Checks that an `aerospace` command line tool offers every command and flag AeroPanel uses.
# Needs no running AeroSpace: it only reads `--version` and each command's `--help`.
# Usage: scripts/check-cli.sh [path/to/aerospace]
set -u
BIN=${1:-aerospace}
fail=0

version=$("$BIN" --version 2>/dev/null | sed -n 's/.*client version: \([^ ]*\).*/\1/p' | head -1)
if [ -n "$version" ]; then
  echo "✓ --version reports client version $version"
else
  echo "✗ --version: no \"client version:\" line"
  fail=1
fi

# need <command> <text that its --help must contain>...
need() {
  local cmd=$1; shift
  local help missing=()
  if ! help=$("$BIN" "$cmd" --help 2>&1); then
    echo "✗ $cmd: --help failed: $help"
    fail=1
    return
  fi
  for s in "$@"; do
    grep -qF -- "$s" <<<"$help" || missing+=("$s")
  done
  if [ ${#missing[@]} -eq 0 ]; then
    echo "✓ $cmd"
  else
    echo "✗ $cmd: missing ${missing[*]}"
    fail=1
  fi
}

need subscribe --all
need trigger-binding --mode
need config --get --json --keys --config-path
need list-modes --current
need list-workspaces --all --format --focused --monitor --visible
need list-windows --all --format --focused
need workspace "<workspace-name>"
need move-node-to-workspace "<workspace-name>" --window-id
need flatten-workspace-tree --workspace
need layout --window-id --root
need move --window-id --boundaries --boundaries-action left
need join-with --window-id left
need balance-sizes --workspace
need focus --window-id
need mode "<binding-mode>"
need enable on

exit $fail
