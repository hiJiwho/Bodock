#!/usr/bin/env bash
# Bo-dock / Codock 전체 Cloudflare Workers 최신 코드 빌드·배포 스크립트
# 대상:
#   1. login.bodock.753210.xyz (Bodock/tools/cf_sites/bodock_login)
#   2. teach.753210.xyz        (Bodock/tools/cf_sites/bodock_teacher)
#   3. fast.bodock.753210.xyz  (Bodock/tools/cf_sites/bodock_fast)
#   4. bodock.753210.xyz       (Bodock/tools/cf_sites/bodock_landing)
#   5. codock.753210.xyz       (Bodock/tools/cf_sites/codock_landing)
#   6. edit.codock.753210.xyz  (Bodock/tools/cf_sites/codock_edit)
#   7. comcigan.753210.xyz     (Bodock/tools/comcigan_worker)
#
# 사용법:
#   CLOUDFLARE_API_TOKEN=... ./tools/deploy_all_workers.sh
#   (또는 사전에 `npx wrangler login` 완료 후 ./tools/deploy_all_workers.sh)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CODOCK_DIR="${CODOCK_DIR:-$ROOT/../Codock}"

echo "=== 1/4) Flutter Web 빌드 (apps/bodock_class -> teach & fast.bodock) ==="
(
  cd "$ROOT/apps/bodock_class"
  flutter pub get
  flutter build web --release --no-tree-shake-icons --no-wasm-dry-run
)

echo "=== 검증: main.dart.js에 새 login.bodock.753210.xyz OAuth 반영 확인 ==="
grep -o "login\.bodock\.753210\.xyz" "$ROOT/apps/bodock_class/build/web/main.dart.js" | head -n 1 || true
if grep -q "login\.753210\.xyz" "$ROOT/apps/bodock_class/build/web/main.dart.js" 2>/dev/null; then
  echo "[FAIL] main.dart.js에 구 login.753210.xyz 잔존"
  exit 1
fi
if grep -q "login\.bodock\.753210\.xyz" "$ROOT/apps/bodock_class/build/web/main.dart.js"; then
  echo "ERROR: 옛 login.bodock.753210.xyz 문자열이 main.dart.js에 남아 있습니다!" >&2
  exit 1
fi
grep -q "login\.753210\.xyz" "$ROOT/apps/bodock_class/build/web/main.dart.js"
grep -q "drive\.appdata" "$ROOT/hosting/bodock-login/index.html"
echo "✓ bodock_class main.dart.js 및 bodock-login 검증 통과"

echo "=== 2/4) Codock Web 빌드 (edit.codock.753210.xyz) ==="
if [[ -d "$CODOCK_DIR" ]]; then
  (
    cd "$CODOCK_DIR"
    npm install --no-audit --no-fund
    npm run build:web
  )
  grep -q "appDataFolder" "$CODOCK_DIR"/dist/assets/*.js
  echo "✓ Codock dist 검증 통과"
else
  echo "WARN: Codock 디렉터리를 찾을 수 없어 codock_edit 배포를 건너뜁니다 ($CODOCK_DIR)."
fi

echo "=== 3/4) Cloudflare Workers 배포 ==="
npx wrangler deploy --config "$ROOT/tools/cf_sites/bodock_login/wrangler.toml"
npx wrangler deploy --config "$ROOT/tools/cf_sites/bodock_teacher/wrangler.toml"
npx wrangler deploy --config "$ROOT/tools/cf_sites/bodock_fast/wrangler.toml"
npx wrangler deploy --config "$ROOT/tools/cf_sites/bodock_landing/wrangler.toml"
npx wrangler deploy --config "$ROOT/tools/cf_sites/codock_landing/wrangler.toml"
if [[ -d "$CODOCK_DIR/dist" ]]; then
  npx wrangler deploy --config "$ROOT/tools/cf_sites/codock_edit/wrangler.toml"
fi
npx wrangler deploy --config "$ROOT/tools/comcigan_worker/wrangler.toml"

echo "=== 4/4) 배포 완료 ==="
echo "  - https://login.bodock.753210.xyz"
echo "  - https://teach.753210.xyz"
echo "  - https://fast.bodock.753210.xyz"
echo "  - https://bodock.753210.xyz"
echo "  - https://codock.753210.xyz"
echo "  - https://edit.codock.753210.xyz"
echo "  - https://comcigan.753210.xyz"
