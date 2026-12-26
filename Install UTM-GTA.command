#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

set +e
bash "$SCRIPT_DIR/install.sh"
STATUS=$?
set -e

echo ""
if [ "$STATUS" -eq 0 ]; then
  read -r -p "Done. Press Return to close this window..." _
else
  read -r -p "Installation did not complete. Press Return to close this window..." _
fi
exit "$STATUS"
