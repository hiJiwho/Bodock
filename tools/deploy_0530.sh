#!/usr/bin/env bash
# 05:30 회차 증분 배포 스크립트
# 포함: Codock (5-Target Export + sysApi 커스텀 도메인), codock-landing,
#       first-meal-call, first-class-msg, sys-store (CJK 칩 잘림 최종 수정),
#       first-memo, first-noise (basic.all.mod.bodock.753210.xyz 커스텀 도메인)
# 사용법:
#   ./Bodock/tools/deploy_0530.sh --dry-run
#   ./Bodock/tools/deploy_0530.sh --execute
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

echo "=== 1) Codock 빌드 및 codock-edit / codock-landing 워커 배포 ==="
run bash -c "cd '$ROOT/../Codock' && npm run typecheck && npm test && npm run build"
run npx wrangler deploy --config "$ROOT/tools/cf_sites/codock_edit/wrangler.toml"
run npx wrangler deploy --config "$ROOT/tools/cf_sites/codock_landing/wrangler.toml"

echo "=== 2) 수정 모듈 5종 배포 (meal-call, class-msg, sys-store, memo, noise) ==="
for m in first-meal-call first-class-msg sys-store first-memo first-noise; do
  run npx wrangler deploy --config "$WM/out/$m/wrangler.toml"
done

echo "=== 완료 ($MODE) ==="
