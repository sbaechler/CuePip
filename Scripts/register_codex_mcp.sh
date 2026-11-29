#!/bin/bash
set -euo pipefail
app="${CUEPIP_APP:-${LINGOVAULT_APP:-$HOME/Applications/CuePip.app}}"
if [[ -z "${CUEPIP_APP:-}${LINGOVAULT_APP:-}" && ! -d "$app" && -d /Applications/CuePip.app ]]; then app=/Applications/CuePip.app; fi
helper="$app/Contents/Helpers/lingovault-mcp"
[[ -x "$helper" ]] || { echo "Missing bundled helper: $helper" >&2; exit 1; }
command -v codex >/dev/null || { echo "Codex CLI is not on PATH." >&2; exit 1; }
if codex mcp get lingovault --json >/dev/null 2>&1; then
  echo "The name lingovault is already registered; leaving its config unchanged. Check that its helper path still points to your installed CuePip.app."
  exit 0
fi
codex mcp add lingovault -- "$helper"
