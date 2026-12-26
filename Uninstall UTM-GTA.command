#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

set +e
bash "$SCRIPT_DIR/install.sh" --uninstall
STATUS=$?
set -e

echo ""
read -r -p "Press Return to close this window..." _
exit "$STATUS"
