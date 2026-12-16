#!/usr/bin/env bash
# 07:00 회차 배포 스크립트 (07:30 전수 테스트 ⑤ 직전)
# 포함: Codock 최신 검증본(22/22 단위 테스트 통과) → codock-edit 워커 배포
# 사용법:
#   ./Bodock/tools/deploy_0700.sh --dry-run
#   ./Bodock/tools/deploy_0700.sh --execute
set -euo pipefail

MODE="${1:---dry-run}"
if [[ "$MODE" != "--dry-run" && "$MODE" != "--execute" ]]; then
  echo "Usage: $0 [--dry-run|--execute]"
  exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

run() {
  if [[ "$MODE" == "--dry-run" ]]; then
    echo "[DRY-RUN] $*"
  else
    echo "[RUN] $*"
    "$@"
  fi
}

echo "=== 1) Codock 타입체크 · 전체 단위 테스트 · 웹/Electron 빌드 ==="
run bash -c "cd '$ROOT/../Codock' && npm run typecheck && npm test && npm run build"

echo "=== 2) codock-edit 워커 배포 ==="
run npx wrangler deploy --config "$ROOT/tools/cf_sites/codock_edit/wrangler.toml"

echo "=== 완료 ($MODE) ==="
