#!/usr/bin/env bash
# Run the Bodock Linux CLI test suite (Python 3 standard library only).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PYTHON_BIN="${BODOCK_PYTHON:-python3}"

if ! command -v "$PYTHON_BIN" >/dev/null 2>&1; then
  printf '[bodock-test] python3 not found (set BODOCK_PYTHON).\n' >&2
  exit 2
fi

exec "$PYTHON_BIN" -m unittest discover -s "$SCRIPT_DIR" -p 'test_*.py' -v
