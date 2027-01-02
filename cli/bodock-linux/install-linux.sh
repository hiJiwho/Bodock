#!/usr/bin/env bash
# Bodock Linux CLI installer.
# Links <prefix>/bin/bodock -> <repo>/cli/bodock-linux/bin/bodock.
# No sudo is required and nothing outside <prefix>/bin is written.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
CLI_LAUNCHER="$SCRIPT_DIR/bin/bodock"
CLI_LIB="$SCRIPT_DIR/lib/bodock_cli.py"
REQUIRED_PYTHON_MINOR=8

PREFIX="${BODOCK_PREFIX:-$HOME/.local}"
DRY_RUN=0
FORCE=0

usage() {
  cat <<'EOF'
Bodock Linux CLI installer

Usage:
  bash cli/bodock-linux/install-linux.sh [--prefix <dir>] [--dry-run] [--force] [--help]

Options:
  --prefix <dir>   Install prefix (default: $HOME/.local)
                   The symlink is created at <prefix>/bin/bodock
  --prefix=<dir>   Same as --prefix <dir>
  --dry-run        Print planned actions without creating or changing files
  --force          Back up an existing regular file at <prefix>/bin/bodock before linking
  -h, --help       Show this help

Notes:
  - No sudo is required. Files are written only under <prefix>/bin.
  - Requires Python 3.8+ (standard library only).
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix)
      if [ $# -lt 2 ] || [ -z "${2:-}" ]; then
        printf '[bodock] --prefix requires a directory.\n' >&2
        exit 2
      fi
      PREFIX="$2"
      shift 2
      ;;
    --prefix=*)
      PREFIX="${1#--prefix=}"
      if [ -z "$PREFIX" ]; then
        printf '[bodock] --prefix= requires a directory.\n' >&2
        exit 2
      fi
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf '[bodock] Unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "$PREFIX" in
  "~") PREFIX="$HOME" ;;
  "~/"*) PREFIX="$HOME/${PREFIX#\~/}" ;;
esac
case "$PREFIX" in
  /*) ;;
  *) PREFIX="$(pwd)/$PREFIX" ;;
esac

BIN_DIR="$PREFIX/bin"
TARGET="$BIN_DIR/bodock"
SOURCE_REAL="$(readlink -f "$CLI_LAUNCHER" 2>/dev/null || printf '%s' "$CLI_LAUNCHER")"

if [ ! -f "$CLI_LAUNCHER" ]; then
  printf '[bodock] Launcher not found: %s\n' "$CLI_LAUNCHER" >&2
  exit 1
fi
if [ ! -f "$CLI_LIB" ]; then
  printf '[bodock] CLI library not found: %s\n' "$CLI_LIB" >&2
  exit 1
fi

# Optional Python probe: report only, installation still proceeds.
PY_STATUS="not-found"
PY_DETAIL=""
for cand in "${BODOCK_PYTHON:-}" "$(command -v python3 2>/dev/null || true)" /usr/bin/python3 /usr/local/bin/python3; do
  if [ -z "$cand" ] || [ ! -x "$cand" ]; then
    continue
  fi
  ver="$("$cand" -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2>/dev/null || true)"
  major="$(printf '%s' "$ver" | cut -d. -f1)"
  minor="$(printf '%s' "$ver" | cut -d. -f2)"
  case "$major" in ''|*[!0-9]*) continue ;; esac
  case "$minor" in ''|*[!0-9]*) continue ;; esac
  PY_DETAIL="$cand ($ver)"
  if [ "$major" -gt 3 ] || { [ "$major" -eq 3 ] && [ "$minor" -ge "$REQUIRED_PYTHON_MINOR" ]; }; then
    PY_STATUS="ok"
  else
    PY_STATUS="old"
  fi
  break
done

EXISTING_KIND="none"
ALREADY=0
if [ -L "$TARGET" ]; then
  EXISTING_KIND="symlink"
  CURRENT_REAL="$(readlink -f "$TARGET" 2>/dev/null || true)"
  if [ "$CURRENT_REAL" = "$SOURCE_REAL" ]; then
    ALREADY=1
  fi
elif [ -e "$TARGET" ]; then
  EXISTING_KIND="file"
fi

if [ "$EXISTING_KIND" = "file" ] && [ "$FORCE" -ne 1 ]; then
  printf '[bodock] A regular file already exists at %s.\n' "$TARGET" >&2
  printf '[bodock] Re-run with --force to back it up (bodock.bak.<timestamp>) and replace it, or choose another --prefix.\n' >&2
  exit 1
fi

if [ "$DRY_RUN" -eq 1 ]; then
  printf '[bodock] dry-run: no files will be changed\n'
  printf '[dry-run] mkdir -p %s\n' "$BIN_DIR"
  printf '[dry-run] chmod +x %s\n' "$CLI_LAUNCHER"
  if [ "$ALREADY" -eq 1 ]; then
    printf '[dry-run] symlink already up to date: %s -> %s\n' "$TARGET" "$CLI_LAUNCHER"
  else
    if [ "$EXISTING_KIND" = "file" ]; then
      printf '[dry-run] mv %s %s.bak.<timestamp>\n' "$TARGET" "$TARGET"
    fi
    printf '[dry-run] ln -sfn %s %s\n' "$CLI_LAUNCHER" "$TARGET"
  fi
  case "$PY_STATUS" in
    ok) printf '[dry-run] Python check: ok (%s)\n' "$PY_DETAIL" ;;
    old) printf '[dry-run] Python check: WARN %s is older than 3.%s+\n' "$PY_DETAIL" "$REQUIRED_PYTHON_MINOR" ;;
    *) printf '[dry-run] Python check: WARN python3 (3.%s+) not found on PATH\n' "$REQUIRED_PYTHON_MINOR" ;;
  esac
  case ":$PATH:" in
    *":$BIN_DIR:"*) printf '[dry-run] PATH check: ok (%s is on PATH)\n' "$BIN_DIR" ;;
    *) printf '[dry-run] PATH check: WARN %s is not on PATH\n' "$BIN_DIR" ;;
  esac
  exit 0
fi

if [ "$ALREADY" -eq 1 ]; then
  printf '[bodock] Already installed: %s -> %s\n' "$TARGET" "$CLI_LAUNCHER"
else
  if ! mkdir -p "$BIN_DIR" 2>/dev/null; then
    printf '[bodock] Cannot create %s. Choose a writable --prefix (for example --prefix "$HOME/.local"); sudo is not required.\n' "$BIN_DIR" >&2
    exit 1
  fi
  if [ ! -w "$BIN_DIR" ]; then
    printf '[bodock] Directory is not writable: %s. Choose another --prefix; sudo is not required.\n' "$BIN_DIR" >&2
    exit 1
  fi
  if [ "$EXISTING_KIND" = "file" ]; then
    BACKUP="$TARGET.bak.$(date +%Y%m%d%H%M%S)"
    mv -- "$TARGET" "$BACKUP"
    printf '[bodock] Backed up existing file: %s\n' "$BACKUP"
  fi
  ln -sfn "$CLI_LAUNCHER" "$TARGET"
  printf '[bodock] Installed: %s -> %s\n' "$TARGET" "$CLI_LAUNCHER"
fi

if [ -w "$CLI_LAUNCHER" ]; then
  chmod +x "$CLI_LAUNCHER" 2>/dev/null || true
fi

case "$PY_STATUS" in
  ok) printf '[bodock] Python check: ok (%s)\n' "$PY_DETAIL" ;;
  old)
    printf '[bodock] WARN: %s is older than Python 3.%s. Install Python 3.%s+ or set BODOCK_PYTHON.\n' "$PY_DETAIL" "$REQUIRED_PYTHON_MINOR" "$REQUIRED_PYTHON_MINOR" >&2
    ;;
  *)
    printf '[bodock] WARN: python3 (3.%s+) was not found. `bodock` needs Python 3.%s+ at runtime (or BODOCK_PYTHON).\n' "$REQUIRED_PYTHON_MINOR" "$REQUIRED_PYTHON_MINOR" >&2
    ;;
esac

case ":$PATH:" in
  *":$BIN_DIR:"*)
    printf '[bodock] PATH check: ok (%s is on PATH)\n' "$BIN_DIR"
    ;;
  *)
    printf '[bodock] PATH check: %s is not on PATH yet.\n' "$BIN_DIR"
    printf '[bodock] Add it to your shell profile (e.g. ~/.bashrc or ~/.zshrc):\n'
    printf '  export PATH="%s:$PATH"\n' "$BIN_DIR"
    ;;
esac

printf '[bodock] Run `bodock help` to get started.\n'
