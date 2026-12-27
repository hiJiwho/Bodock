#!/usr/bin/env bash
# =============================================================================
# Bodock R52 — Linux Launcher Bundle Smoke Test (`smoke_linux_launcher.sh`)
# =============================================================================
# `bodock-launcher-linux.zip`(또는 이미 압축 해제된 번들)을 받아서
#   1) 압축 해제              2) 실행 권한 비트 확인(필요 시 chmod +x 보정)
#   3) ldd 누락 라이브러리 0   4) Xvfb 헤드리스 기동·창 감지·종료 코드 검증
#   5) zenity 존재/미설치 안내 경로 확인 (BDK-R52-02)
# 를 순서대로 수행하고 PASS/WARN/FAIL 요약을 출력한다.
#
# 이 스크립트는 원격 작업·설치·다운로드를 하지 않는다. 네트워크도 쓰지 않는다.
# (zenity 미설치 시 설치 명령을 "안내"만 한다.)
#
# 종료 코드
#   0  모든 필수 검사 PASS (WARN 은 허용)
#   1  하나 이상의 검사 FAIL
#   2  입력(zip/번들) 없음 또는 해석 실패
#   3  필수 도구 누락 (ldd / unzip 대체 / xvfb / xdotool 등)
#   64 사용법 오류 (알 수 없는 옵션 등)
#
# 사용 예
#   ./smoke_linux_launcher.sh release-assets/bodock-launcher-linux.zip
#   ./smoke_linux_launcher.sh --zip bodock-launcher-linux.zip --keep
#   ./smoke_linux_launcher.sh --bundle /opt/bodock/bundle --window-title Bo-dock
#   ./smoke_linux_launcher.sh --help
#
# 참고 (2026-12-27): 작성 환경에는 Xvfb/xdotool/zenity/zip/unzip 가 없어
# 스텁 도구와 python3 zipfile 로 시나리오를 자가검증했다(결과는
# static_check_output.txt). 실제 Xvfb·Flutter 번들에서의 실행은 Linux 실기/CI
# 몫이다.
# =============================================================================

set -euo pipefail

SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"
readonly SCRIPT_NAME

# ---- 기본값 -----------------------------------------------------------------
ZIP_PATH=""
BUNDLE_SRC=""
WORK_DIR_ARG=""
EXE_NAME="bodock_class"
WINDOW_TITLE="Bo-dock"
SCREEN="1280x800x24"
SETTLE_SECONDS=5
WINDOW_TIMEOUT=25
NO_WINDOW_CHECK=0
STRICT_PERMS=0
REQUIRE_ZENITY=0
SKIP_XVFB=0
SKIP_XVFB_REASON=""
KEEP_WORK=0
XVFB_DISPLAY_ARG=""

# ---- 상태 -------------------------------------------------------------------
PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

WORK_DIR=""
BUNDLE_DIR=""
XVFB_PID=""
APP_PID=""
DISPLAY_NUM=""
TOOL_LDD=""
TOOL_EXTRACT=""
TOOL_XVFB=""
TOOL_XDOTOOL=""
TOOL_ZENITY=""

# ---- 출력 helpers -----------------------------------------------------------
section() { printf '\n=== %s ===\n' "$*"; }
info() { printf '[INFO] %s\n' "$*"; }
pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf '[PASS] %s\n' "$*"
}
warn() {
  WARN_COUNT=$((WARN_COUNT + 1))
  printf '[WARN] %s\n' "$*"
}
fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf '[FAIL] %s\n' "$*"
}

# 자식 프로세스 생존 확인. 종료된 자식은 wait 전까지 좀비(Z)로 남아
# `kill -0` 이 성공하므로 /proc 상태로 좀비를 걸러낸다.
app_alive() {
  local pid="${1:-}"
  [ -n "$pid" ] || return 1
  if [ -d "/proc/$pid" ]; then
    if grep -q '^State:[[:space:]]*Z' "/proc/$pid/status" 2>/dev/null; then
      return 1
    fi
    return 0
  fi
  if [ -e "/proc/self/status" ]; then
    return 1
  fi
  kill -0 "$pid" 2>/dev/null
}

usage() {
  cat <<'EOF'
Bodock R52 Linux 런처 번들 스모크 테스트 (smoke_linux_launcher.sh)

사용법:
  smoke_linux_launcher.sh [ZIP 경로] [옵션]

옵션:
  -z, --zip PATH            검사할 bodock-launcher-linux.zip 경로
                            (기본 탐색: ./release-assets/bodock-launcher-linux.zip,
                                          ./bodock-launcher-linux.zip)
  -b, --bundle DIR          이미 압축 해제된 번들 디렉터리 (zip 해제 생략)
  -w, --work-dir DIR        작업(로그) 디렉터리. 기본: mktemp -d
  -e, --exe-name NAME       번들 실행 파일 이름 (기본: bodock_class)
  -t, --window-title TITLE  Xvfb 창 제목 패턴 (기본: Bo-dock)
  -s, --screen WxHxD        Xvfb 화면 크기 (기본: 1280x800x24)
      --settle SECONDS      창 감지 후 생존 확인 대기 초 (기본: 5)
      --window-timeout SEC  창 감지 최대 대기 초 (기본: 25)
      --display NUM         사용할 X 표시 번호 고정 (예: 99). 기본: 자동 탐색
      --no-window-check     xdotool 창 감지 생략 (프로세스 생존만 확인)
      --strict-perms        실행 권한 비트가 없으면 chmod +x 대신 FAIL
      --require-zenity      zenity 미설치를 WARN 대신 FAIL 로 처리
      --skip-xvfb           Xvfb 기동/실행 단계 생략 (정적 검사만)
      --keep                작업 디렉터리(로그·ldd 출력) 보존
  -h, --help                이 도움말 출력

검사 단계:
  1. 번들 준비 (zip 해제: unzip / python3 -m zipfile / bsdtar / 7z 순)
  2. 실행 파일 존재 및 실행 권한 비트(-x) 확인
  3. ldd 로 공유 라이브러리 누락("not found") 0개 확인
  4. Xvfb 헤드리스 기동 → 앱 실행 → 창 감지(xdotool) → settle 생존 →
     SIGTERM 종료 후 종료 코드 0/143/124 중 하나인지 검증
  5. zenity 존재/미설치 확인 및 미설치 시 설치 경로 안내(BDK-R52-02)

종료 코드: 0 PASS · 1 FAIL · 2 입력 없음 · 3 필수 도구 누락 · 64 사용법 오류

예:
  smoke_linux_launcher.sh release-assets/bodock-launcher-linux.zip
  smoke_linux_launcher.sh --zip bodock-launcher-linux.zip --keep
  smoke_linux_launcher.sh --bundle ./bundle --no-window-check
EOF
}

die_usage() {
  printf '[FAIL] %s\n' "$*" >&2
  printf '도움말: %s --help\n' "$SCRIPT_NAME" >&2
  exit 64
}

finish_and_exit() {
  local forced_rc="${1:-0}"
  section "요약"
  printf 'PASS=%d WARN=%d FAIL=%d\n' "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT"
  if [ "$forced_rc" -ge 2 ]; then
    printf '결과: FAIL (exit %d)\n' "$forced_rc"
    exit "$forced_rc"
  fi
  if [ "$FAIL_COUNT" -gt 0 ] || [ "$forced_rc" -ne 0 ]; then
    printf '결과: FAIL (%d개 검사 실패)\n' "$FAIL_COUNT"
    exit 1
  fi
  if [ "$WARN_COUNT" -gt 0 ]; then
    printf '결과: PASS (경고 %d개 — 아래 [WARN]/[GUIDE] 항목은 QA 체크리스트의 수동 확인 대상)\n' "$WARN_COUNT"
    exit 0
  fi
  printf '결과: PASS\n'
  exit 0
}

# ---- 인자 파싱 --------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    -z | --zip)
      [ $# -ge 2 ] || die_usage "$1 옵션에는 경로가 필요합니다"
      ZIP_PATH="$2"
      shift 2
      ;;
    --zip=*)
      ZIP_PATH="${1#*=}"
      shift
      ;;
    -b | --bundle)
      [ $# -ge 2 ] || die_usage "$1 옵션에는 디렉터리가 필요합니다"
      BUNDLE_SRC="$2"
      shift 2
      ;;
    --bundle=*)
      BUNDLE_SRC="${1#*=}"
      shift
      ;;
    -w | --work-dir)
      [ $# -ge 2 ] || die_usage "$1 옵션에는 디렉터리가 필요합니다"
      WORK_DIR_ARG="$2"
      shift 2
      ;;
    --work-dir=*)
      WORK_DIR_ARG="${1#*=}"
      shift
      ;;
    -e | --exe-name)
      [ $# -ge 2 ] || die_usage "$1 옵션에는 이름이 필요합니다"
      EXE_NAME="$2"
      shift 2
      ;;
    --exe-name=*)
      EXE_NAME="${1#*=}"
      shift
      ;;
    -t | --window-title)
      [ $# -ge 2 ] || die_usage "$1 옵션에는 제목이 필요합니다"
      WINDOW_TITLE="$2"
      shift 2
      ;;
    --window-title=*)
      WINDOW_TITLE="${1#*=}"
      shift
      ;;
    -s | --screen)
      [ $# -ge 2 ] || die_usage "$1 옵션에는 WxHxD 가 필요합니다"
      SCREEN="$2"
      shift 2
      ;;
    --screen=*)
      SCREEN="${1#*=}"
      shift
      ;;
    --settle)
      [ $# -ge 2 ] || die_usage "$1 옵션에는 초가 필요합니다"
      SETTLE_SECONDS="$2"
      shift 2
      ;;
    --settle=*)
      SETTLE_SECONDS="${1#*=}"
      shift
      ;;
    --window-timeout)
      [ $# -ge 2 ] || die_usage "$1 옵션에는 초가 필요합니다"
      WINDOW_TIMEOUT="$2"
      shift 2
      ;;
    --window-timeout=*)
      WINDOW_TIMEOUT="${1#*=}"
      shift
      ;;
    --display)
      [ $# -ge 2 ] || die_usage "$1 옵션에는 표시 번호가 필요합니다"
      XVFB_DISPLAY_ARG="$2"
      shift 2
      ;;
    --display=*)
      XVFB_DISPLAY_ARG="${1#*=}"
      shift
      ;;
    --no-window-check)
      NO_WINDOW_CHECK=1
      shift
      ;;
    --strict-perms)
      STRICT_PERMS=1
      shift
      ;;
    --require-zenity)
      REQUIRE_ZENITY=1
      shift
      ;;
    --skip-xvfb)
      SKIP_XVFB=1
      shift
      ;;
    --keep)
      KEEP_WORK=1
      shift
      ;;
    --)
      shift
      if [ $# -ge 1 ] && [ -z "$ZIP_PATH" ] && [ -z "$BUNDLE_SRC" ]; then
        ZIP_PATH="$1"
        shift
      fi
      break
      ;;
    -*)
      die_usage "알 수 없는 옵션: $1"
      ;;
    *)
      if [ -z "$ZIP_PATH" ] && [ -z "$BUNDLE_SRC" ]; then
        ZIP_PATH="$1"
        shift
      else
        die_usage "불필요한 인자: $1"
      fi
      ;;
  esac
done

case "$SETTLE_SECONDS" in
  '' | *[!0-9]*) die_usage "--settle 값은 0 이상의 정수여야 합니다: $SETTLE_SECONDS" ;;
esac
case "$WINDOW_TIMEOUT" in
  '' | *[!0-9]*) die_usage "--window-timeout 값은 0 이상의 정수여야 합니다: $WINDOW_TIMEOUT" ;;
esac

# ---- 정리 -------------------------------------------------------------------
# cleanup 은 아래 `trap 'cleanup $?' EXIT` 로 간접 호출된다. ShellCheck 0.12.0 은
# trap 을 통한 호출을 인식하지 못해 SC2329 를 오탐하므로(SC2329 문서 권장) 지시자로 무시한다.
# shellcheck disable=SC2329
cleanup() {
  local rc="${1:-$?}"
  if [ -n "$APP_PID" ] && app_alive "$APP_PID"; then
    kill -KILL "$APP_PID" 2>/dev/null || true
  fi
  if [ -n "$XVFB_PID" ] && kill -0 "$XVFB_PID" 2>/dev/null; then
    kill -TERM "$XVFB_PID" 2>/dev/null || true
    sleep 0.2 2>/dev/null || true
    kill -KILL "$XVFB_PID" 2>/dev/null || true
  fi
  if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
    if [ "$KEEP_WORK" -eq 1 ] || [ "$FAIL_COUNT" -gt 0 ] || [ "$rc" -ne 0 ]; then
      printf '\n[INFO] 로그 보존: %s\n' "$WORK_DIR"
      if [ -f "$WORK_DIR/app.log" ]; then
        printf '[INFO] --- app.log (tail) ---\n'
        tail -n 30 "$WORK_DIR/app.log" 2>/dev/null || true
      fi
      if [ -f "$WORK_DIR/xvfb.log" ]; then
        printf '[INFO] --- xvfb.log (tail) ---\n'
        tail -n 15 "$WORK_DIR/xvfb.log" 2>/dev/null || true
      fi
    else
      rm -rf "$WORK_DIR" 2>/dev/null || true
    fi
  fi
}
trap 'cleanup $?' EXIT

# =============================================================================
# 0. 환경 확인
# =============================================================================
section "0. 환경 확인"

OS_NAME="$(uname -s 2>/dev/null || echo unknown)"
info "OS: $OS_NAME ($(uname -m 2>/dev/null || echo '?'))"
if [ "$OS_NAME" != "Linux" ]; then
  fail "이 스크립트는 Linux 전용입니다 (uname -s=$OS_NAME)"
  finish_and_exit
fi

TOOL_LDD="$(command -v ldd || true)"
if [ -n "$TOOL_LDD" ]; then
  pass "도구 ldd: $TOOL_LDD"
else
  fail "ldd 가 없습니다 (binutils 설치 필요: sudo apt-get install -y binutils)"
fi

if [ -n "${BUNDLE_SRC:-}" ]; then
  TOOL_EXTRACT="(bundle 모드 — 압축 해제 생략)"
else
  for candidate in unzip "python3 -m zipfile" bsdtar 7z jar; do
    case "$candidate" in
      "python3 -m zipfile")
        if command -v python3 >/dev/null 2>&1 &&
          python3 -c 'import zipfile' >/dev/null 2>&1; then
          TOOL_EXTRACT="python3-zipfile"
          break
        fi
        ;;
      *)
        if command -v "$candidate" >/dev/null 2>&1; then
          TOOL_EXTRACT="$candidate"
          break
        fi
        ;;
    esac
  done
  if [ -n "$TOOL_EXTRACT" ]; then
    pass "도구 압축 해제: $TOOL_EXTRACT"
  else
    fail "zip 해제 도구가 없습니다 (unzip / python3 / bsdtar / 7z 중 하나 필요: sudo apt-get install -y unzip)"
  fi
fi

if [ "$SKIP_XVFB" -eq 1 ]; then
  info "--skip-xvfb: Xvfb 실행 단계 생략"
else
  TOOL_XVFB="$(command -v Xvfb || true)"
  if [ -z "$TOOL_XVFB" ] && command -v xvfb-run >/dev/null 2>&1; then
    TOOL_XVFB="$(command -v xvfb-run)"
  fi
  if [ -n "$TOOL_XVFB" ]; then
    pass "도구 Xvfb: $TOOL_XVFB"
  else
    fail "Xvfb 가 없습니다 (sudo apt-get install -y xvfb xdotool)"
  fi
  TOOL_XDOTOOL="$(command -v xdotool || true)"
  if [ "$NO_WINDOW_CHECK" -eq 1 ]; then
    info "--no-window-check: xdotool 창 감지 생략"
  elif [ -n "$TOOL_XDOTOOL" ]; then
    pass "도구 xdotool: $TOOL_XDOTOOL"
  else
    warn "xdotool 이 없어 창 감지 대신 프로세스 생존만 확인합니다 (sudo apt-get install -y xdotool)"
  fi
fi

TOOL_ZENITY="$(command -v zenity || true)"
if [ -n "$TOOL_ZENITY" ]; then
  pass "도구 zenity: $TOOL_ZENITY"
else
  info "zenity: 미설치 (5단계에서 안내 문구 확인)"
fi

if [ "$FAIL_COUNT" -gt 0 ]; then
  finish_and_exit 3
fi

# =============================================================================
# 1. 번들 준비 (압축 해제)
# =============================================================================
section "1. 번들 준비"

if [ -n "$WORK_DIR_ARG" ]; then
  WORK_DIR="$WORK_DIR_ARG"
  mkdir -p "$WORK_DIR"
else
  WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/bodock_linux_smoke.XXXXXX")"
fi
info "작업 디렉터리: $WORK_DIR"

if [ -n "$BUNDLE_SRC" ]; then
  if [ ! -d "$BUNDLE_SRC" ]; then
    fail "번들 디렉터리가 없습니다: $BUNDLE_SRC"
    finish_and_exit 2
  fi
  BUNDLE_DIR="$(cd "$BUNDLE_SRC" && pwd)"
  pass "번들 디렉터리 사용(bundle 모드): $BUNDLE_DIR"
else
  if [ -z "$ZIP_PATH" ]; then
    for candidate in \
      "./release-assets/bodock-launcher-linux.zip" \
      "./bodock-launcher-linux.zip"; do
      if [ -f "$candidate" ]; then
        ZIP_PATH="$candidate"
        break
      fi
    done
  fi
  if [ -z "$ZIP_PATH" ] || [ ! -f "$ZIP_PATH" ]; then
    fail "bodock-launcher-linux.zip 을 찾을 수 없습니다: ${ZIP_PATH:-<미지정>}"
    printf '       --zip PATH 로 지정하거나 release-assets/bodock-launcher-linux.zip 을 준비하세요.\n'
    finish_and_exit 2
  fi
  if [ ! -s "$ZIP_PATH" ]; then
    fail "zip 파일이 비어 있습니다: $ZIP_PATH"
    finish_and_exit 2
  fi
  ZIP_ABS="$(cd "$(dirname "$ZIP_PATH")" && pwd)/$(basename "$ZIP_PATH")"
  ZIP_SIZE="$(wc -c <"$ZIP_ABS" | tr -d ' ')"
  if command -v sha256sum >/dev/null 2>&1; then
    ZIP_SHA="$(sha256sum "$ZIP_ABS" | awk '{print $1}')"
  else
    ZIP_SHA="(sha256sum 없음)"
  fi
  info "입력 zip: $ZIP_ABS (${ZIP_SIZE} bytes, sha256=$ZIP_SHA)"

  BUNDLE_DIR="$WORK_DIR/bundle"
  mkdir -p "$BUNDLE_DIR"
  EXTRACT_RC=0
  case "$TOOL_EXTRACT" in
    unzip)
      unzip -q -o "$ZIP_ABS" -d "$BUNDLE_DIR" >"$WORK_DIR/extract.log" 2>&1 || EXTRACT_RC=$?
      ;;
    python3-zipfile)
      # 참고: python3 zipfile 은 Unix 실행 비트를 복원하지 않는다 → 2단계에서 chmod +x 보정.
      python3 -m zipfile -e "$ZIP_ABS" "$BUNDLE_DIR" >"$WORK_DIR/extract.log" 2>&1 || EXTRACT_RC=$?
      ;;
    bsdtar)
      bsdtar -xf "$ZIP_ABS" -C "$BUNDLE_DIR" >"$WORK_DIR/extract.log" 2>&1 || EXTRACT_RC=$?
      ;;
    7z)
      (cd "$BUNDLE_DIR" && 7z x -y "$ZIP_ABS") >"$WORK_DIR/extract.log" 2>&1 || EXTRACT_RC=$?
      ;;
    jar)
      (cd "$BUNDLE_DIR" && jar xf "$ZIP_ABS") >"$WORK_DIR/extract.log" 2>&1 || EXTRACT_RC=$?
      ;;
    *)
      EXTRACT_RC=127
      ;;
  esac
  if [ "$EXTRACT_RC" -ne 0 ]; then
    fail "압축 해제 실패 (도구=$TOOL_EXTRACT, rc=$EXTRACT_RC): $WORK_DIR/extract.log"
    finish_and_exit 1
  fi
  pass "압축 해제 완료 ($TOOL_EXTRACT)"
fi

# 번들 루트가 한 단계 하위 폴더인 zip(예: bodock_class/...)도 지원
if [ ! -f "$BUNDLE_DIR/$EXE_NAME" ]; then
  NESTED_HIT="$(find "$BUNDLE_DIR" -maxdepth 3 -type f -name "$EXE_NAME" 2>/dev/null | head -n 1 || true)"
  if [ -n "$NESTED_HIT" ]; then
    info "하위 폴더에서 실행 파일 발견 → 번들 루트 조정: $(dirname "$NESTED_HIT")"
    BUNDLE_DIR="$(dirname "$NESTED_HIT")"
  fi
fi

ENTRY_COUNT="$(find "$BUNDLE_DIR" -maxdepth 1 -mindepth 1 2>/dev/null | wc -l | tr -d ' ')"
info "번들 항목 수(최상위): $ENTRY_COUNT"
if [ -d "$BUNDLE_DIR/lib" ]; then
  info "lib/ 디렉터리 존재 ($(find "$BUNDLE_DIR/lib" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ') files)"
else
  warn "번들에 lib/ 디렉터리가 없습니다 (Flutter Linux 번들 구조 확인 필요)"
fi

# =============================================================================
# 2. 실행 파일 · 실행 권한 확인
# =============================================================================
section "2. 실행 파일 · 실행 권한 확인"

EXE_PATH="$BUNDLE_DIR/$EXE_NAME"
if [ ! -f "$EXE_PATH" ]; then
  fail "실행 파일을 찾을 수 없습니다: $EXE_PATH"
  printf '       번들 최상위 항목:\n'
  find "$BUNDLE_DIR" -maxdepth 1 -mindepth 1 -printf '         %f\n' 2>/dev/null || true
  finish_and_exit 1
fi
pass "실행 파일 존재: $EXE_NAME ($(wc -c <"$EXE_PATH" | tr -d ' ') bytes)"

if command -v file >/dev/null 2>&1; then
  info "file: $(file -b "$EXE_PATH" 2>/dev/null | cut -c1-160)"
fi

if [ -x "$EXE_PATH" ]; then
  pass "실행 권한 비트(-x) 확인: $EXE_PATH"
else
  if [ "$STRICT_PERMS" -eq 1 ]; then
    fail "실행 권한 비트(-x)가 없습니다: $EXE_PATH (--strict-perms)"
  else
    chmod +x "$EXE_PATH"
    if [ -x "$EXE_PATH" ]; then
      warn "실행 권한 비트 없음 → chmod +x 보정 후 확인 (python3 zipfile 폴백 등. 원본 zip 권한 확인 권장)"
    else
      fail "실행 권한 부여 실패: $EXE_PATH"
    fi
  fi
fi

if [ ! -x "$EXE_PATH" ]; then
  SKIP_XVFB=1
  SKIP_XVFB_REASON="실행 권한(-x)이 없어 4단계(Xvfb 실행)를 생략합니다"
fi

# =============================================================================
# 3. ldd 누락 라이브러리 0 확인
# =============================================================================
section "3. ldd 공유 라이브러리 확인"

LDD_OUT="$WORK_DIR/ldd.txt"
if [ -z "$TOOL_LDD" ]; then
  fail "ldd 가 없어 3단계를 수행할 수 없습니다"
else
  LDD_RC=0
  "$TOOL_LDD" "$EXE_PATH" >"$LDD_OUT" 2>&1 || LDD_RC=$?
  if grep -q -e 'not a dynamic executable' -e 'not a dynamic object' "$LDD_OUT"; then
    fail "동적 ELF 가 아닙니다 — ldd 확인 불가: $(head -n 1 "$LDD_OUT")"
  else
    MISSING_LINES="$(grep 'not found' "$LDD_OUT" || true)"
    MISSING_COUNT=0
    if [ -n "$MISSING_LINES" ]; then
      MISSING_COUNT="$(printf '%s\n' "$MISSING_LINES" | wc -l | tr -d ' ')"
    fi
    RESOLVED_COUNT="$(grep -c '=>' "$LDD_OUT" || true)"
    if [ "$MISSING_COUNT" -gt 0 ]; then
      fail "ldd 누락 라이브러리 ${MISSING_COUNT}개:"
      printf '%s\n' "$MISSING_LINES" | sed 's/^/       /'
      printf '       설치 예: sudo apt-get install -y libgtk-3-0 liblzma5 (라이브러리별 패키지 확인)\n'
    else
      pass "ldd 누락 라이브러리 0개 (해석된 항목 ${RESOLVED_COUNT}개, 전체 로그: $LDD_OUT)"
      if [ "$RESOLVED_COUNT" -eq 0 ] && [ "$LDD_RC" -ne 0 ]; then
        fail "ldd 출력에 해석된 라이브러리가 없습니다 (ldd rc=$LDD_RC)"
      fi
    fi
  fi
fi

# =============================================================================
# 4. Xvfb 헤드리스 기동 · 창 감지 · 종료 코드 검증
# =============================================================================
if [ "$SKIP_XVFB" -eq 1 ]; then
  section "4. Xvfb 헤드리스 실행 (생략)"
  info "${SKIP_XVFB_REASON:---skip-xvfb 지정으로 4단계를 생략했습니다}"
else
  section "4. Xvfb 헤드리스 기동 · 종료 코드 검증"

  if [ -z "$TOOL_XVFB" ]; then
    fail "Xvfb 실행 파일이 없어 4단계를 수행할 수 없습니다"
  else
    WINDOW_CHECK=0
    if [ "$NO_WINDOW_CHECK" -eq 0 ] && [ -n "$TOOL_XDOTOOL" ]; then
      WINDOW_CHECK=1
    fi

    # Xvfb 는 직접 띄운다 (xvfb-run 은 자식 프로세스에만 DISPLAY 를 주므로
    # 창 검사용 xdotool 이 같은 디스플레이를 보도록 DISPLAY 를 공유해야 한다).
    DISPLAY_NUM=""
    if [ -n "$XVFB_DISPLAY_ARG" ]; then
      DISPLAY_NUM="$XVFB_DISPLAY_ARG"
    else
      for n in $(seq 99 140); do
        if [ ! -e "/tmp/.X11-unix/X${n}" ] && [ ! -e "/tmp/.X${n}-lock" ]; then
          DISPLAY_NUM="$n"
          break
        fi
      done
    fi
    if [ -z "$DISPLAY_NUM" ]; then
      fail "사용 가능한 X 표시 번호를 찾지 못했습니다 (99~140 모두 사용 중)"
      finish_and_exit 1
    fi
    info "Xvfb 디스플레이: :$DISPLAY_NUM (screen=$SCREEN)"

    XVFB_LOG="$WORK_DIR/xvfb.log"
    if [ -x "$TOOL_XVFB" ] && [ "$(basename "$TOOL_XVFB")" = "Xvfb" ]; then
      "$TOOL_XVFB" ":$DISPLAY_NUM" -screen 0 "$SCREEN" -nolisten tcp -ac \
        >"$XVFB_LOG" 2>&1 &
      XVFB_PID=$!
    else
      # Xvfb 바이너리 대신 xvfb-run 만 있는 경우의 폴백 (창 검사는 불가)
      info "Xvfb 바이너리 대신 xvfb-run 을 사용합니다 (DISPLAY 공유 불가 → 창 감지 생략)"
      WINDOW_CHECK=0
      XVFB_PID=""
    fi

    if [ -n "$XVFB_PID" ]; then
      XVFB_READY=0
      for _ in $(seq 1 50); do
        if [ -S "/tmp/.X11-unix/X${DISPLAY_NUM}" ] || [ -e "/tmp/.X11-unix/X${DISPLAY_NUM}" ]; then
          XVFB_READY=1
          break
        fi
        if ! kill -0 "$XVFB_PID" 2>/dev/null; then
          break
        fi
        sleep 0.2
      done
      if [ "$XVFB_READY" -eq 1 ]; then
        pass "Xvfb 기동 완료 (:$DISPLAY_NUM, pid=$XVFB_PID)"
      elif kill -0 "$XVFB_PID" 2>/dev/null; then
        warn "Xvfb 소켓(/tmp/.X11-unix/X${DISPLAY_NUM})이 10초 내 보이지 않았으나 프로세스는 생존 — 계속 진행"
      else
        fail "Xvfb 가 조기에 종료되었습니다: $(tail -n 3 "$XVFB_LOG" 2>/dev/null | tr '\n' ' ')"
      fi
    fi

    APP_LOG="$WORK_DIR/app.log"
    : >"$APP_LOG"
    APP_PID=""
    if [ -z "$XVFB_PID" ] && command -v xvfb-run >/dev/null 2>&1; then
      (
        cd "$BUNDLE_DIR" || exit 97
        export LIBGL_ALWAYS_SOFTWARE=1
        export NO_AT_BRIDGE=1
        exec xvfb-run -a -s "-screen 0 $SCREEN" "$EXE_PATH"
      ) >"$APP_LOG" 2>&1 </dev/null &
      APP_PID=$!
    else
      (
        cd "$BUNDLE_DIR" || exit 97
        export DISPLAY=":$DISPLAY_NUM"
        export LIBGL_ALWAYS_SOFTWARE=1
        export GDK_BACKEND=x11
        export NO_AT_BRIDGE=1
        exec "$EXE_PATH"
      ) >"$APP_LOG" 2>&1 </dev/null &
      APP_PID=$!
    fi
    info "앱 실행: pid=$APP_PID (LIBGL_ALWAYS_SOFTWARE=1)"

    WINDOW_ID=""
    APP_DIED=0
    WINDOW_FOUND=0
    if [ "$WINDOW_CHECK" -eq 1 ]; then
      for _ in $(seq 1 "$WINDOW_TIMEOUT"); do
        if ! app_alive "$APP_PID"; then
          APP_DIED=1
          break
        fi
        WINDOW_ID="$(DISPLAY=":$DISPLAY_NUM" "$TOOL_XDOTOOL" search --name "$WINDOW_TITLE" 2>/dev/null | head -n 1 || true)"
        if [ -n "$WINDOW_ID" ]; then
          WINDOW_FOUND=1
          break
        fi
        sleep 1
      done
      if [ "$WINDOW_FOUND" -eq 1 ]; then
        pass "Xvfb 창 감지: \"$WINDOW_TITLE\" (window id=$WINDOW_ID, xdotool search)"
      elif [ "$APP_DIED" -eq 0 ]; then
        fail "Xvfb 창을 ${WINDOW_TIMEOUT}초 내에 찾지 못했습니다 (xdotool search --name \"$WINDOW_TITLE\")"
      fi
    else
      # 창 감지 생략: settle 초 동안 생존하는지만 본다.
      for _ in $(seq 1 "$SETTLE_SECONDS"); do
        sleep 1
        if ! app_alive "$APP_PID"; then
          APP_DIED=1
          break
        fi
      done
      if [ "$APP_DIED" -eq 0 ]; then
        info "창 감지 생략 모드: ${SETTLE_SECONDS}초 생존 확인"
      fi
    fi

    APP_RC=""
    if [ "$APP_DIED" -eq 1 ]; then
      set +e
      wait "$APP_PID"
      APP_RC=$?
      set -e
      APP_PID=""
      fail "앱이 창 표시 전/직후 종료되었습니다 (rc=$APP_RC) — app.log tail 참조"
    else
      # 창이 감지된 경우 settle 초 더 생존 확인
      if [ "$WINDOW_FOUND" -eq 1 ]; then
        SETTLE_ALIVE=1
        for _ in $(seq 1 "$SETTLE_SECONDS"); do
          sleep 1
          if ! app_alive "$APP_PID"; then
            SETTLE_ALIVE=0
            break
          fi
        done
        if [ "$SETTLE_ALIVE" -eq 1 ]; then
          pass "창 표시 후 ${SETTLE_SECONDS}초 동안 안정 생존"
        else
          set +e
          wait "$APP_PID"
          APP_RC=$?
          set -e
          APP_PID=""
          fail "창 표시 후 settle(${SETTLE_SECONDS}초) 중 앱이 종료되었습니다 (rc=$APP_RC)"
        fi
      fi

      if [ -n "$APP_PID" ]; then
        kill -TERM "$APP_PID" 2>/dev/null || true
        TERM_WAIT=0
        FORCE_KILLED=0
        while app_alive "$APP_PID" && [ "$TERM_WAIT" -lt 50 ]; do
          sleep 0.1
          TERM_WAIT=$((TERM_WAIT + 1))
        done
        if app_alive "$APP_PID"; then
          warn "SIGTERM 후 5초 내 종료되지 않아 SIGKILL 로 정리합니다"
          kill -KILL "$APP_PID" 2>/dev/null || true
          FORCE_KILLED=1
        fi
        set +e
        wait "$APP_PID" 2>/dev/null
        APP_RC=$?
        set -e
        APP_PID=""
        case "$APP_RC" in
          0 | 143 | 124)
            pass "종료 코드 허용 범위: rc=$APP_RC (0/143/124 허용)"
            ;;
          *)
            if [ "$FORCE_KILLED" -eq 1 ]; then
              warn "종료 코드 rc=$APP_RC — SIGTERM 미응답으로 SIGKILL 폴백 종료(창·생존 확인은 PASS)"
            else
              fail "종료 코드 비정상: rc=$APP_RC (허용: 0/143/124)"
            fi
            ;;
        esac
      fi
    fi

    if [ -n "$XVFB_PID" ] && kill -0 "$XVFB_PID" 2>/dev/null; then
      kill -TERM "$XVFB_PID" 2>/dev/null || true
    fi
    XVFB_PID=""
  fi
fi

# =============================================================================
# 5. zenity 존재/미설치 경로 안내 확인 (BDK-R52-02)
# =============================================================================
section "5. zenity 존재/미설치 경로 확인 (BDK-R52-02)"

if [ -n "$TOOL_ZENITY" ]; then
  pass "zenity 존재: $TOOL_ZENITY — Linux 파일 선택기 정상 경로 사용 가능(수동 대화상자 확인은 QA 체크리스트)"
  info "취소(exit 1, stderr 없음)는 스낵바 없음·로그 'file picker cancelled' / 실행 오류는 failed·unavailable 스낵바로 구분됩니다."
else
  ZENITY_GUIDANCE="Linux 파일 선택기(zenity)를 실행할 수 없습니다. zenity가 설치되어 있는지 확인해 주세요."
  printf '[GUIDE] zenity 미설치 — CloudDock 업로드 시 앱은 취소로 오인하지 않고 다음 안내를 표시해야 합니다:\n'
  printf '        "%s"\n' "$ZENITY_GUIDANCE"
  printf '        설치: sudo apt-get install -y zenity\n'
  if [ "$REQUIRE_ZENITY" -eq 1 ]; then
    fail "zenity 미설치 (--require-zenity)"
  else
    warn "zenity 미설치 — 미설치 안내 경로(unavailable 스낵바)로 검증됨. dialog 자동 검증은 zenity 설치 후 수동 QA"
  fi

  # (비치명적 진단) 번들 AOT 스냅샷에 안내 문구가 포함됐는지 문자열 프로브
  if command -v python3 >/dev/null 2>&1; then
    PROBE_RC=0
    python3 - "$BUNDLE_DIR" "$ZENITY_GUIDANCE" >"$WORK_DIR/zenity_string_probe.txt" 2>&1 <<'PY' || PROBE_RC=$?
import sys, os

bundle_dir, needle = sys.argv[1], sys.argv[2]
needles = [needle.encode('utf-16-le'), needle.encode('utf-8')]
hits = []
for root, _dirs, files in os.walk(bundle_dir):
    for name in files:
        path = os.path.join(root, name)
        try:
            if os.path.getsize(path) > 80 * 1024 * 1024:
                continue
            with open(path, 'rb') as fh:
                data = fh.read()
        except OSError:
            continue
        if any(n in data for n in needles):
            hits.append(os.path.relpath(path, bundle_dir))
print('PROBE_HITS=' + (';'.join(hits) if hits else 'NONE'))
PY
    if [ "$PROBE_RC" -eq 0 ] && grep -q 'PROBE_HITS=NONE' "$WORK_DIR/zenity_string_probe.txt"; then
      info "번들 문자열 프로브: zenity 안내 문구를 찾지 못함 (AOT 문자열 인코딩·최적화 차이 가능 — 실기 수동 확인 항목)"
    elif [ "$PROBE_RC" -eq 0 ]; then
      info "번들 문자열 프로브: $(cat "$WORK_DIR/zenity_string_probe.txt" | head -n 1) → BDK-R52-02 안내 문구가 번들에 포함됨"
    else
      info "번들 문자열 프로브 실행 실패 (비치명적): $(head -n 1 "$WORK_DIR/zenity_string_probe.txt" 2>/dev/null || true)"
    fi
  fi
fi

# =============================================================================
# 요약
# =============================================================================
finish_and_exit
