#!/bin/bash
set -euo pipefail
umask 077

root="$(cd "$(dirname "$0")/.." && pwd -P)"
app="${MATILDA_LEGAL_APP:-$root/MatildaLegal.app}"
data_root="${MATILDA_LEGAL_DATA_ROOT:-$HOME/Library/Application Support/Matilda Legal Preview}"
service="$root/services/legal/dist/legal-service.cjs"
worker="$root/services/legal/dist/pdf.worker.mjs"

fail() { echo "$1" >&2; exit 1; }

[[ $# -eq 0 || ( $# -eq 1 && "$1" == "--check" ) ]] || fail 'Run with no arguments to open the app, or --check to verify the installation.'
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || fail 'Use an Apple silicon Mac with a native Terminal session.'
[[ -x "$app/Contents/MacOS/MatildaLegal" ]] || fail "The Matilda Legal app is missing from $app."
[[ -r "$service" && -r "$worker" ]] || fail 'The legal service or PDF reader is missing. Extract the complete ZIP before running.'

candidates=()
if [[ -n "${MATILDA_LEGAL_NODE:-}" ]]; then
  candidates+=("$MATILDA_LEGAL_NODE")
else
  candidates+=("$(command -v node || true)" /opt/homebrew/opt/node@24/bin/node /usr/local/bin/node)
  for candidate in "${NVM_DIR:-$HOME/.nvm}"/versions/node/v24.*/bin/node; do
    candidates+=("$candidate")
  done
fi
node_path=''
for candidate in "${candidates[@]}"; do
  [[ -x "$candidate" && ! -d "$candidate" ]] || continue
  if [[ "$("$candidate" --version 2>/dev/null)" =~ ^v24\.[0-9]+\.[0-9]+$ ]]; then
    node_path="$candidate"
    break
  fi
done
[[ -n "$node_path" ]] || fail 'Install Node.js 24 for macOS or set MATILDA_LEGAL_NODE to your Node 24 executable.'
export MATILDA_LEGAL_NODE="$node_path"
if [[ "${1:-}" == '--check' ]]; then
  "$node_path" --check "$service"
  /usr/bin/codesign --verify --deep --strict "$app"
  echo "Matilda Legal app, PDF reader and Node $("$node_path" --version) are ready."
  exit 0
fi
exec "$app/Contents/MacOS/MatildaLegal" --project-root="$root" --data-root="$data_root"
