#!/usr/bin/env bash
# Syncs Bodock-store registry.json (and optionally system/, first/, second/ .BDM bundles)
# into hosting/bodock/store/ while preserving the original raw GitHub URLs
# (https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/...) in registry.json.
#
# Usage:
#   ./tools/sync_store_mirror.sh                 # Sync registry.json only
#   ./tools/sync_store_mirror.sh --with-bundles  # Also copy system/, first/, second/ bundles (no URL rewrite)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STORE_REPO="${BODOCK_STORE_DIR:-$ROOT/../Bodock-store}"
DEST="$ROOT/hosting/bodock/store"

if [[ ! -f "$STORE_REPO/registry.json" ]]; then
  echo "ERROR: $STORE_REPO/registry.json not found. Set BODOCK_STORE_DIR to your Bodock-store checkout." >&2
  exit 1
fi

mkdir -p "$DEST"

MODE="${1:-}"
if [[ -n "$MODE" && "$MODE" != "--with-bundles" ]]; then
  echo "ERROR: Unknown argument: $MODE (expected --with-bundles or none)" >&2
  exit 2
fi
if [[ "$MODE" == "--with-bundles" ]]; then
  for sub in system first second; do
    if [[ -d "$STORE_REPO/$sub" ]]; then
      mkdir -p "$DEST/$sub"
      cp -RP -- "$STORE_REPO/$sub/." "$DEST/$sub/"
    fi
  done

  cp -- "$STORE_REPO/registry.json" "$DEST/registry.json"
  echo "✓ Synced registry.json (raw URLs preserved) + system/first/second bundles to $DEST"
else
  cp -- "$STORE_REPO/registry.json" "$DEST/registry.json"
  echo "✓ Synced registry.json to $DEST/registry.json"
fi
