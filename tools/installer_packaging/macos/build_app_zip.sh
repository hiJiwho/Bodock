#!/usr/bin/env bash
# Bo-dock / Codock Studio — macOS .app.zip builder + verifier (run on macOS).
#
#   ./build_app_zip.sh -App bodock -AppPath "/path/Bo-dock.app" -Version 0.9.8
#   ./build_app_zip.sh -App bodock -InZip bodock-launcher-macos.zip -Version 0.9.8
#   ./build_app_zip.sh -App bodock -AppPath "Bo-dock.app" -Sign -            # ad-hoc codesign
#   ./build_app_zip.sh -App codock -AppPath "Codock Studio.app" -Sign "Developer ID Application: …"
#
# - ditto 를 써야 심링크(Contents/Frameworks/*/Versions/Current)와 실행 비트가 보존된다.
# - 결과 zip 이름:
#     bodock: Bo-dock-<ver>-macos.app.zip           (내부 Bo-dock.app)
#     codock: Codock.Studio-<ver>-<arch>-mac.app.zip (내부 Codock Studio.app)
set -euo pipefail

APP=""; APP_PATH=""; IN_ZIP=""; VERSION=""; OUT_DIR="release"; SIGN_IDENTITY=""; DO_SIGN=0; VERIFY_ONLY=0
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '2,14p' "$0"; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    -App) APP="$2"; shift 2 ;;
    -AppPath) APP_PATH="$2"; shift 2 ;;
    -InZip) IN_ZIP="$2"; shift 2 ;;
    -Version) VERSION="$2"; shift 2 ;;
    -Out) OUT_DIR="$2"; shift 2 ;;
    -Sign) DO_SIGN=1; SIGN_IDENTITY="${2:--}"; if [[ "$SIGN_IDENTITY" == -* && "$SIGN_IDENTITY" != "-" ]]; then SIGN_IDENTITY="-"; else shift; fi ;;
    -VerifyOnly) VERIFY_ONLY=1; shift ;;
    -h|--help) usage ;;
    *) echo "Unknown arg: $1" >&2; usage ;;
  esac
done

[[ "$APP" == "bodock" || "$APP" == "codock" ]] || { echo "ERROR: -App bodock|codock required" >&2; usage; }
[[ -n "$VERSION" ]] || { echo "ERROR: -Version required (e.g. 0.9.8)" >&2; usage; }

case "$APP" in
  bodock) BUNDLE_NAME="Bo-dock.app" ;;
  codock) BUNDLE_NAME="Codock Studio.app" ;;
esac

TMP=""
cleanup() { [[ -n "$TMP" && -d "$TMP" ]] && rm -rf "$TMP"; }
trap cleanup EXIT

if [[ -n "$IN_ZIP" ]]; then
  [[ -f "$IN_ZIP" ]] || { echo "ERROR: -InZip not found: $IN_ZIP" >&2; exit 1; }
  TMP="$(mktemp -d)"
  echo "[1/5] ditto -x -k $IN_ZIP -> $TMP"
  ditto -x -k "$IN_ZIP" "$TMP"
  APP_PATH="$TMP/$BUNDLE_NAME"
fi

[[ -d "$APP_PATH" ]] || { echo "ERROR: .app bundle not found: $APP_PATH" >&2; exit 1; }

if [[ "$VERIFY_ONLY" == "1" ]]; then
  python3 "$SCRIPT_DIR/verify_app_bundle.py" "$APP_PATH" --app "$APP" --version "$VERSION"
  exit $?
fi

echo "[2/5] verify_app_bundle.py (pre-sign)"
python3 "$SCRIPT_DIR/verify_app_bundle.py" "$APP_PATH" --app "$APP" --version "$VERSION"

if [[ "$DO_SIGN" == "1" ]]; then
  echo "[3/5] codesign (identity: $SIGN_IDENTITY)"
  if [[ "$SIGN_IDENTITY" == "-" ]]; then
    codesign --force --deep --sign - "$APP_PATH"
  else
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_PATH"
  fi
  codesign --verify --deep --strict --verbose=2 "$APP_PATH"
else
  echo "[3/5] codesign skipped (pass -Sign [-] | \"Developer ID Application: …\")"
  if command -v codesign >/dev/null 2>&1; then
    codesign --verify --deep --strict --verbose=2 "$APP_PATH" || true
  fi
fi

mkdir -p "$OUT_DIR"
ARCH="$(uname -m)"
if [[ "$APP" == "bodock" ]]; then
  OUT_ZIP="$OUT_DIR/Bo-dock-${VERSION}-macos.app.zip"
else
  OUT_ZIP="$OUT_DIR/Codock.Studio-${VERSION}-${ARCH}-mac.app.zip"
fi

echo "[4/5] ditto -c -k --keepParent -> $OUT_ZIP"
rm -f "$OUT_ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$OUT_ZIP"

echo "[5/5] verify output zip"
python3 "$SCRIPT_DIR/verify_app_bundle.py" "$OUT_ZIP" --app "$APP" --version "$VERSION"

shasum -a 256 "$OUT_ZIP"
ls -l "$OUT_ZIP"
echo "Done. Gatekeeper 안내문: 우클릭 → 열기 (또는 담당자 서명 시 notarize+staple)."
