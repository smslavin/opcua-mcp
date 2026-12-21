#!/usr/bin/env bash
# Runs what CI (.github/workflows/tests.yml) runs: pip install -r
# requirements-dev.txt, then python -m pytest. Ends with VERIFY OK.
#
#   scripts/verify.sh           run the checks against .venv-verify
#   scripts/verify.sh --setup   create .venv-verify from requirements-dev.txt first
#
# The OpcuaMCP and OpcuaSimulator services run from .venv in this checkout, so
# the checks use their own venv and leave it alone.
#
# CI-only: the Python 3.11 leg of the matrix (.venv-verify is 3.13). The tests
# start their own simulator.py on free ports, so no other infrastructure is needed.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

venv=.venv-verify
bin="$venv/bin"
[ -d "$venv/Scripts" ] && bin="$venv/Scripts"

if [ "${1:-}" = "--setup" ]; then
  if [ ! -d "$venv" ]; then
    if command -v py >/dev/null 2>&1; then py -3.13 -m venv "$venv"; else python3 -m venv "$venv"; fi
    bin="$venv/bin"
    [ -d "$venv/Scripts" ] && bin="$venv/Scripts"
  fi
  "$bin/python" -m pip install -r requirements-dev.txt
fi

if [ ! -x "$bin/python" ] && [ ! -x "$bin/python.exe" ]; then
  echo "No $venv. Create it with: scripts/verify.sh --setup" >&2
  exit 1
fi

echo "== pytest"
"$bin/python" -m pytest -p no:cacheprovider

echo "VERIFY OK"
