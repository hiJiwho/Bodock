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

if [[ -L "$STORE_REPO/registry.json" ]] || [[ ! -f "$STORE_REPO/registry.json" ]]; then
  echo "ERROR: $STORE_REPO/registry.json not found or is a symlink. Set BODOCK_STORE_DIR to your Bodock-store checkout." >&2
  exit 1
fi
if [[ -L "$DEST" ]] || [[ -L "$DEST/registry.json" ]]; then
  echo "ERROR: Refusing to write through symlinked destination under $DEST." >&2
  exit 1
fi

python3 -m json.tool "$STORE_REPO/registry.json" >/dev/null

mkdir -p "$DEST"

MODE="${1:-}"
if [[ -n "$MODE" && "$MODE" != "--with-bundles" ]]; then
  echo "ERROR: Unknown argument: $MODE (expected --with-bundles or none)" >&2
  exit 2
fi

atomic_copy_registry() {
  local tmp_file
  tmp_file="$(mktemp "$DEST/.registry.json.tmp.XXXXXX")"
  trap 'rm -f "${tmp_file:-}"' RETURN
  cp -- "$STORE_REPO/registry.json" "$tmp_file"
  mv -f -- "$tmp_file" "$DEST/registry.json"
  trap - RETURN
}

if [[ "$MODE" == "--with-bundles" ]]; then
  for sub in system first second; do
    if [[ -L "$STORE_REPO/$sub" ]]; then
      echo "ERROR: Refusing symlinked bundle directory: $STORE_REPO/$sub" >&2
      exit 1
    fi
    if [[ -d "$STORE_REPO/$sub" ]]; then
      if find "$STORE_REPO/$sub" -type l -print -quit | grep -q .; then
        echo "ERROR: Symlink detected inside $STORE_REPO/$sub; aborting." >&2
        exit 1
      fi
      if [[ -L "$DEST/$sub" ]]; then
        echo "ERROR: Refusing symlinked destination: $DEST/$sub" >&2
        exit 1
      fi
      if [[ -d "$DEST/$sub" ]] && find "$DEST/$sub" -type l -print -quit | grep -q .; then
        echo "ERROR: Symlink detected inside destination $DEST/$sub; aborting." >&2
        exit 1
      fi
      mkdir -p "$DEST/$sub"
      cp -RP -- "$STORE_REPO/$sub/." "$DEST/$sub/"
    fi
  done

  atomic_copy_registry
  echo "✓ Synced registry.json (raw URLs preserved) + system/first/second bundles to $DEST"
else
  atomic_copy_registry
  echo "✓ Synced registry.json to $DEST/registry.json"
fi
