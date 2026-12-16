#!/usr/bin/env bash
# 04:00 회차 일괄 배포 스크립트
# 포함: Codock 5종 Export UI, sys-* 13종(.bodock.753210.xyz), sys-store(store.753210.xyz),
#       first-meal-call, first-class-msg, comcigan_worker(/health), Firebase bdmsys/bdmmod 301
# 사용법:
#   ./Bodock/tools/deploy_0400.sh --dry-run
#   ./Bodock/tools/deploy_0400.sh --execute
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

echo "=== 1) Codock 빌드 및 codock-edit 워커 배포 ==="
run bash -c "cd '$ROOT/../Codock' && npm run typecheck && npm test && npm run build"
run npx wrangler deploy --config "$ROOT/tools/cf_sites/codock_edit/wrangler.toml"

echo "=== 2) comcigan_worker 배포 (/health 200 추가) ==="
run npx wrangler deploy --config "$ROOT/tools/comcigan_worker/wrangler.toml"

echo "=== 3) UI 수정 모듈 3종 배포 (first-meal-call, first-class-msg, sys-store) ==="
for m in first-meal-call first-class-msg sys-store; do
  run npx wrangler deploy --config "$WM/out/$m/wrangler.toml"
done

echo "=== 4) sys-* 13종 (*.sys.mod.bodock.753210.xyz) 6병렬 배포 ==="
if [[ "$MODE" == "--dry-run" ]]; then
  echo "[DRY-RUN] parallel wrangler deploy for 13 sys-* workers (*.sys.mod.bodock.753210.xyz)"
else
  ls -1 "$WM"/out/sys-{auth,class-messaging,cloud-core,files-core,neis,office-overlay,pdf-viewer,pen-tools,scheduler,school,tbp-viewer,timetable,webview}/wrangler.toml \
    | xargs -P 6 -n 1 bash -c 'cfg="$1"; name=$(basename "$(dirname "$cfg")"); npx wrangler deploy --config "$cfg" >/tmp/wr_"$name".log 2>&1 && echo "[OK] $name" || echo "[FAIL] $name"' _
fi

echo "=== 5) Firebase Hosting bdmsys / bdmmod 301 리다이렉트 배포 (bodock 프로젝트) ==="
run bash -c "cd '$ROOT' && npx firebase-tools deploy --project bodock --only hosting:bdmsys,hosting:bdmmod"

echo "=== 완료 ($MODE) ==="
