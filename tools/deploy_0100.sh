#!/usr/bin/env bash
# 01:00 일괄 빌드·배포 스크립트
# 사용법:
#   ./Bodock/tools/deploy_0100.sh --dry-run    # 배포 명령만 출력 (실행 안 함)
#   ./Bodock/tools/deploy_0100.sh --execute    # 실제 빌드 및 클라우드 배포 실행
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

echo "=== 1) 미빌드 sys-* 모듈 빌드 (14종 중 out/ 없는 항목) ==="
for m in "$ROOT/../Bodock-sysmod/evc_modules"/*/; do
  id="$(basename "$m")"
  if [[ ! -f "$WM/out/sys-$id/index.html" ]]; then
    run "$WM/build_web_module.sh" sys "$id"
  fi
done

echo "=== 2) first-* 26종 Workers Static Assets 배포 (명시적 --config 지정) ==="
for d in "$WM/out"/first-*; do
  [[ -f "$d/wrangler.toml" ]] || continue
  run npx wrangler deploy --config "$d/wrangler.toml"
done

echo "=== 3) sys-* 14종 Workers Static Assets 배포 (명시적 --config 지정) ==="
for d in "$WM/out"/sys-*; do
  [[ -f "$d/wrangler.toml" ]] || continue
  run npx wrangler deploy --config "$d/wrangler.toml"
done

echo "=== 4) CF Sites (fast.bodock / bodock / login / bdm / codock / codock-edit) 배포 ==="
for s in bodock_fast bodock_landing bodock_login bodock_mod codock_landing codock_edit; do
  run npx wrangler deploy --config "$ROOT/tools/cf_sites/$s/wrangler.toml"
done

echo "=== 5) Firebase Hosting 배포 (bodock 프로젝트 기준) ==="
run bash -c "cd '$ROOT' && npx firebase-tools deploy --project bodock --only hosting:bodock,hosting:bdo,hosting:codock,hosting:codock-edit,hosting:bodock-login,hosting:bodock-shell"

echo "=== 완료 ($MODE) ==="
