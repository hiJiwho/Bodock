#!/usr/bin/env bash
# 02:30 회차 증분 배포 스크립트 (치명적 버그 3종 + UI 2종 + Codock 최신본)
# 사용법:
#   ./Bodock/tools/deploy_0230.sh --dry-run
#   ./Bodock/tools/deploy_0230.sh --execute
set -euo pipefail

MODE="${1:---dry-run}"
if [[ "$MODE" != "--dry-run" && "$MODE" != "--execute" ]]; then
  echo "Usage: $0 [--dry-run|--execute]"
  exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WM="$ROOT/tools/web_modules"

run() {
  if [[ "$MODE" == "--dry-run" ]]; then
    echo "[DRY-RUN] $*"
  else
    echo "[RUN] $*"
    "$@"
  fi
}

echo "=== 1) Codock 최신 웹/Electron 빌드 ==="
run bash -c "cd '$ROOT/../Codock' && npm run typecheck && npm run build"

echo "=== 2) CF Sites 배포 (codock_landing, codock_edit, bodock_fast, bodock_landing) ==="
for s in codock_landing codock_edit bodock_fast bodock_landing; do
  run npx wrangler deploy --config "$ROOT/tools/cf_sites/$s/wrangler.toml"
done

echo "=== 3) 수정된 모듈 워커 3종 배포 (sys-store → store.753210.xyz, first-meal-call, first-class-msg) ==="
for m in sys-store first-meal-call first-class-msg; do
  run npx wrangler deploy --config "$WM/out/$m/wrangler.toml"
done

echo "=== 4) Firebase Hosting bodock-shell 배포 (무한 iframe 루프 수정 + Codock Workers 연결) ==="
run bash -c "cd '$ROOT' && npx firebase-tools deploy --project bodock --only hosting:bodock-shell"

echo "=== 완료 ($MODE) ==="
