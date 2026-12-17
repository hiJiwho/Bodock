#!/usr/bin/env bash
# Syncs Bodock-store registry.json (and optionally .BDM / second-party bundles)
# into hosting/bodock/store/ so https://bodock.753210.xyz/store/... serves them
# over Google GTS / Cloudflare TLS (avoiding Windows BoringSSL issues on GitHub Pages).
#
# Usage:
#   ./tools/sync_store_mirror.sh                 # Sync registry.json only
#   ./tools/sync_store_mirror.sh --with-bundles  # Also mirror system/, first/, second/ and rewrite URLs
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
STORE_REPO="${BODOCK_STORE_DIR:-$ROOT/../Bodock-store}"
DEST="$ROOT/hosting/bodock/store"
MIRROR_BASE="https://bodock.753210.xyz/store"

if [[ ! -f "$STORE_REPO/registry.json" ]]; then
  echo "ERROR: $STORE_REPO/registry.json not found. Set BODOCK_STORE_DIR to your Bodock-store checkout." >&2
  exit 1
fi

mkdir -p "$DEST"

if [[ "${1:-}" == "--with-bundles" ]]; then
  for sub in system first second; do
    if [[ -d "$STORE_REPO/$sub" ]]; then
      mkdir -p "$DEST/$sub"
      cp -R "$STORE_REPO/$sub/." "$DEST/$sub/"
    fi
  done

  python3 - "$STORE_REPO/registry.json" "$DEST/registry.json" "$MIRROR_BASE" <<'PY'
import json, sys

src, dst, base = sys.argv[1], sys.argv[2], sys.argv[3].rstrip('/')
prefixes = (
    'https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/',
    'https://hijiwho.github.io/Bodock-store/',
)

def rewrite(val):
    if not isinstance(val, str):
        return val
    for p in prefixes:
        if val.startswith(p):
            return f"{base}/{val[len(p):]}"
    return val

with open(src, 'r', encoding='utf-8') as f:
    data = json.load(f)

if 'bootstrapUrl' in data:
    data['bootstrapUrl'] = rewrite(data['bootstrapUrl'])

for mod in data.get('modules', []):
    for key in ('url', 'downloadUrl', 'icon', 'iconUrl'):
        if key in mod:
            mod[key] = rewrite(mod[key])

with open(dst, 'w', encoding='utf-8') as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write('\n')
PY
  echo "✓ Synced registry.json + system/first/second bundles to $DEST (URLs rewritten to $MIRROR_BASE)"
else
  cp "$STORE_REPO/registry.json" "$DEST/registry.json"
  echo "✓ Synced registry.json to $DEST/registry.json"
fi
