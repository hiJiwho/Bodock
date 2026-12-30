#!/usr/bin/env bash
# Bodock / Codock Studio macOS & Linux Uninstaller CLI (Bash 3.2+ compatible, no sudo required)
set -euo pipefail

UNINSTALLER_VERSION="1.0.0"

APP_FILTER="all"
PURGE_DATA=0
DRY_RUN=0
ASSUME_YES=0
JSON_OUT=0

usage() {
  cat <<'EOF'
Usage: uninstall.sh [OPTIONS]

Options:
  --app <bodock|codock|all>   Target app to uninstall (default: all)
  --purge-data                Also remove user data & bridge config (default: preserve user data)
  --dry-run                   Preview targets and sizes without deleting or stopping processes
  --yes, -y                   Skip interactive confirmation prompt
  --json                      Output structured JSON result to stdout
  --help, -h                  Show this help message

Environment overrides (for testing):
  UNINSTALL_SH_ROOT           Prefix for /Applications (default: empty)
  UNINSTALL_SH_HOME           Override $HOME directory
  UNINSTALL_SH_SKIP_PROCS     Set to 1 to skip process inspection/termination
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app)
      shift
      if [[ $# -eq 0 ]]; then
        printf 'ERROR: --app requires a value (bodock|codock|all)\n' >&2
        exit 1
      fi
      APP_FILTER="$1"
      ;;
    --app=*)
      APP_FILTER="${1#--app=}"
      ;;
    --purge-data)
      PURGE_DATA=1
      ;;
    --dry-run)
      DRY_RUN=1
      ;;
    --yes|-y)
      ASSUME_YES=1
      ;;
    --json)
      JSON_OUT=1
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      printf 'ERROR: Unknown option: %s\n' "$1" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

# Portable lowercase for Bash 3.2 compatibility
APP_FILTER="$(printf '%s' "$APP_FILTER" | tr '[:upper:]' '[:lower:]')"
case "$APP_FILTER" in
  bodock|codock|all) ;;
  *)
    printf 'ERROR: Invalid --app value "%s". Expected: bodock, codock, or all.\n' "$APP_FILTER" >&2
    exit 1
    ;;
esac

ROOT_PREFIX="${UNINSTALL_SH_ROOT:-}"
ROOT_PREFIX="${ROOT_PREFIX%/}"
USER_HOME="${UNINSTALL_SH_HOME:-$HOME}"
USER_HOME="${USER_HOME%/}"

log_msg() {
  local level="$1"
  local msg="$2"
  if [[ "$JSON_OUT" -eq 0 ]]; then
    printf '[%s] %s\n' "$level" "$msg"
  fi
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

get_path_size_bytes() {
  local p="$1"
  if [[ ! -e "$p" && ! -L "$p" ]]; then
    printf '0'
    return
  fi
  if [[ -L "$p" ]]; then
    printf '0'
    return
  fi
  if [[ -f "$p" ]]; then
    local sz=""
    # GNU stat (-c) first, then BSD/macOS stat (-f): 'stat -f' on Linux prints filesystem info, not the size.
    sz="$(stat -c '%s' "$p" 2>/dev/null || stat -f '%z' "$p" 2>/dev/null || printf '0')"
    case "$sz" in
      ''|*[!0-9]*) sz=0 ;;
    esac
    printf '%s' "${sz:-0}"
    return
  fi
  if [[ -d "$p" ]]; then
    local kb=""
    kb="$(du -sk "$p" 2>/dev/null | awk '{print $1}' || printf '0')"
    printf '%s' "$(( ${kb:-0} * 1024 ))"
    return
  fi
  printf '0'
}

format_bytes() {
  local b="$1"
  if [[ "$b" -ge 1073741824 ]]; then
    awk -v n="$b" 'BEGIN { printf "%.2f GB", n/1073741824 }'
  elif [[ "$b" -ge 1048576 ]]; then
    awk -v n="$b" 'BEGIN { printf "%.2f MB", n/1048576 }'
  elif [[ "$b" -ge 1024 ]]; then
    awk -v n="$b" 'BEGIN { printf "%.1f KB", n/1024 }'
  else
    printf '%s B' "$b"
  fi
}

TARGET_APPS=()
if [[ "$APP_FILTER" == "all" ]]; then
  TARGET_APPS=("bodock" "codock")
else
  TARGET_APPS=("$APP_FILTER")
fi

# Parallel arrays for Bash 3.2 compatibility
PLAN_APP=()
PLAN_CAT=()
PLAN_PATH=()
PLAN_EXISTS=()
PLAN_SIZE=()

add_plan_item() {
  local app_id="$1"
  local cat="$2"
  local path="$3"
  local existing_path
  for existing_path in "${PLAN_PATH[@]+"${PLAN_PATH[@]}"}"; do
    if [[ "$existing_path" == "$path" ]]; then
      return
    fi
  done
  local ex=0
  local sz=0
  if [[ -e "$path" || -L "$path" ]]; then
    ex=1
    sz="$(get_path_size_bytes "$path")"
  fi
  PLAN_APP+=("$app_id")
  PLAN_CAT+=("$cat")
  PLAN_PATH+=("$path")
  PLAN_EXISTS+=("$ex")
  PLAN_SIZE+=("$sz")
}

APP_BUNDLE_PATHS=()

for aid in "${TARGET_APPS[@]}"; do
  if [[ "$aid" == "bodock" ]]; then
    p1="${ROOT_PREFIX}/Applications/Bo-dock.app"
    p2="${USER_HOME}/Applications/Bo-dock.app"
    add_plan_item "bodock" "app" "$p1"
    add_plan_item "bodock" "app" "$p2"
    APP_BUNDLE_PATHS+=("$p1" "$p2")
    if [[ "$PURGE_DATA" -eq 1 ]]; then
      # Code-verified paths:
      #   ~/Library/Application Support/Bodock (remote_wallpaper_service.dart)
      #   ~/Library/Caches/Bodock (desktop_system_apps_service.dart)
      #   ~/.cache/bodock (remote_wallpaper_service.dart Linux)
      add_plan_item "bodock" "data" "${USER_HOME}/Library/Application Support/Bodock"
      add_plan_item "bodock" "data" "${USER_HOME}/Library/Caches/Bodock"
      add_plan_item "bodock" "data" "${USER_HOME}/.cache/bodock"
      # Candidate / legacy paths (removed only if present)
      add_plan_item "bodock" "data" "${USER_HOME}/Library/Application Support/Bo-dock"
      add_plan_item "bodock" "data" "${USER_HOME}/.config/bodock"
    fi
  elif [[ "$aid" == "codock" ]]; then
    p1="${ROOT_PREFIX}/Applications/Codock Studio.app"
    p2="${USER_HOME}/Applications/Codock Studio.app"
    add_plan_item "codock" "app" "$p1"
    add_plan_item "codock" "app" "$p2"
    APP_BUNDLE_PATHS+=("$p1" "$p2")
    # Codock CLI hook wrapper (only removed when its contents carry the installer-managed marker)
    add_plan_item "codock" "cli-wrapper" "${USER_HOME}/.local/bin/codock"
    if [[ "$PURGE_DATA" -eq 1 ]]; then
      # Candidate Electron/Chromium userData paths (needs verification in Codock repo)
      add_plan_item "codock" "data" "${USER_HOME}/Library/Application Support/Codock Studio"
      add_plan_item "codock" "data" "${USER_HOME}/Library/Caches/Codock Studio"
      add_plan_item "codock" "data" "${USER_HOME}/.config/Codock Studio"
    fi
  fi
done

# Bridge config (~/.config/bodock-installer)
if [[ "$APP_FILTER" == "all" || "$PURGE_DATA" -eq 1 ]]; then
  add_plan_item "shared" "bridge-config" "${USER_HOME}/.config/bodock-installer"
fi

# Inspect running processes strictly scoped to target app bundle paths
PROC_PIDS=()
PROC_PATHS=()
if [[ "${UNINSTALL_SH_SKIP_PROCS:-0}" != "1" ]] && command -v pgrep >/dev/null 2>&1; then
  for bpath in "${APP_BUNDLE_PATHS[@]+"${APP_BUNDLE_PATHS[@]}"}"; do
    if [[ -d "$bpath" ]]; then
      while IFS= read -r pid; do
        [[ -z "$pid" ]] && continue
        if [[ "$pid" == "$$" || "$pid" == "$PPID" ]]; then
          continue
        fi
        # Avoid duplicates
        dup=0
        for seen_pid in "${PROC_PIDS[@]+"${PROC_PIDS[@]}"}"; do
          if [[ "$seen_pid" == "$pid" ]]; then
            dup=1
            break
          fi
        done
        if [[ "$dup" -eq 0 ]]; then
          PROC_PIDS+=("$pid")
          PROC_PATHS+=("$bpath")
        fi
      done < <(pgrep -f -- "$bpath" 2>/dev/null || true)
    fi
  done
fi

TOTAL_BYTES=0
EXISTING_COUNT=0
idx=0
while [[ "$idx" -lt "${#PLAN_PATH[@]}" ]]; do
  if [[ "${PLAN_EXISTS[$idx]}" -eq 1 ]]; then
    EXISTING_COUNT=$((EXISTING_COUNT + 1))
    TOTAL_BYTES=$((TOTAL_BYTES + PLAN_SIZE[idx]))
  fi
  idx=$((idx + 1))
done

# Interactive confirmation
if [[ "$DRY_RUN" -eq 0 && "$ASSUME_YES" -eq 0 ]]; then
  if [[ ! -t 0 ]]; then
    if [[ "$JSON_OUT" -eq 1 ]]; then
      printf '{"status":"error","error":"confirmation_required","message":"Non-interactive mode requires --yes (or use --dry-run)."}\n'
    else
      printf '[ERROR] Non-interactive mode requires --yes (or use --dry-run).\n' >&2
    fi
    exit 1
  fi
  log_msg "INFO" "Target apps: ${TARGET_APPS[*]} | Purge data: $([[ "$PURGE_DATA" -eq 1 ]] && echo yes || echo no)"
  log_msg "INFO" "Found ${EXISTING_COUNT} existing target(s), total size $(format_bytes "$TOTAL_BYTES")."
  idx=0
  while [[ "$idx" -lt "${#PLAN_PATH[@]}" ]]; do
    if [[ "${PLAN_EXISTS[$idx]}" -eq 1 ]]; then
      printf '  - [%s] %s (%s)\n' "${PLAN_CAT[$idx]}" "${PLAN_PATH[$idx]}" "$(format_bytes "${PLAN_SIZE[$idx]}")"
    fi
    idx=$((idx + 1))
  done
  if [[ "$PURGE_DATA" -eq 0 ]]; then
    log_msg "INFO" "User data will be PRESERVED. Pass --purge-data to remove user data as well."
  else
    log_msg "WARN" "WARNING: --purge-data is enabled. User data directories will be permanently deleted."
  fi
  printf 'Proceed with uninstall? [y/N] '
  read -r answer
  answer="$(printf '%s' "$answer" | tr '[:upper:]' '[:lower:]')"
  if [[ "$answer" != "y" && "$answer" != "yes" ]]; then
    log_msg "WARN" "Uninstall cancelled by user."
    exit 1
  fi
fi

# Stop processes (or preview in --dry-run)
PROC_JSON_ITEMS=()
pidx=0
while [[ "$pidx" -lt "${#PROC_PIDS[@]}" ]]; do
  pid="${PROC_PIDS[$pidx]}"
  bpath="${PROC_PATHS[$pidx]}"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_msg "DRY-RUN" "[PROC] Would stop PID ${pid} (${bpath})"
    PROC_JSON_ITEMS+=("{\"pid\":${pid},\"path\":\"$(json_escape "$bpath")\",\"action\":\"dry-run\",\"status\":\"would_stop\"}")
  else
    log_msg "INFO" "Stopping PID ${pid} (${bpath})..."
    kill -TERM "$pid" 2>/dev/null || true
    waited=0
    while [[ "$waited" -lt 6 ]]; do
      if ! kill -0 "$pid" 2>/dev/null; then
        break
      fi
      sleep 0.5
      waited=$((waited + 1))
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -KILL "$pid" 2>/dev/null || true
    fi
    PROC_JSON_ITEMS+=("{\"pid\":${pid},\"path\":\"$(json_escape "$bpath")\",\"action\":\"stopped\",\"status\":\"ok\"}")
  fi
  pidx=$((pidx + 1))
done

# Delete targets (or preview in --dry-run)
REMOVED_JSON=()
SKIPPED_JSON=()
FAILED_JSON=()
REMOVED_COUNT=0
SKIPPED_COUNT=0
FAILED_COUNT=0

idx=0
while [[ "$idx" -lt "${#PLAN_PATH[@]}" ]]; do
  aid="${PLAN_APP[$idx]}"
  cat="${PLAN_CAT[$idx]}"
  path="${PLAN_PATH[$idx]}"
  ex="${PLAN_EXISTS[$idx]}"
  sz="${PLAN_SIZE[$idx]}"

  if [[ "$ex" -eq 0 ]]; then
    SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
    SKIPPED_JSON+=("{\"appId\":\"$(json_escape "$aid")\",\"category\":\"$(json_escape "$cat")\",\"path\":\"$(json_escape "$path")\",\"reason\":\"not_found\"}")
    idx=$((idx + 1))
    continue
  fi

  # Codock CLI hook: never delete a codock file that the Bodock installer did not generate.
  if [[ "$cat" == "cli-wrapper" ]]; then
    if [[ ! -f "$path" ]] || ! grep -q "codock-cli-wrapper (managed by Bodock installer)" "$path" 2>/dev/null; then
      SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
      SKIPPED_JSON+=("{\"appId\":\"$(json_escape "$aid")\",\"category\":\"$(json_escape "$cat")\",\"path\":\"$(json_escape "$path")\",\"reason\":\"not_managed_by_installer\"}")
      idx=$((idx + 1))
      continue
    fi
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_msg "DRY-RUN" "[${cat}] ${path} ($(format_bytes "$sz"))"
    REMOVED_COUNT=$((REMOVED_COUNT + 1))
    REMOVED_JSON+=("{\"appId\":\"$(json_escape "$aid")\",\"category\":\"$(json_escape "$cat")\",\"path\":\"$(json_escape "$path")\",\"sizeBytes\":${sz},\"action\":\"dry-run\"}")
  else
    if rm -rf -- "$path" 2>/dev/null; then
      log_msg "OK" "Removed [${cat}] ${path}"
      REMOVED_COUNT=$((REMOVED_COUNT + 1))
      REMOVED_JSON+=("{\"appId\":\"$(json_escape "$aid")\",\"category\":\"$(json_escape "$cat")\",\"path\":\"$(json_escape "$path")\",\"sizeBytes\":${sz},\"action\":\"removed\"}")
    else
      log_msg "ERROR" "Failed to remove [${cat}] ${path}"
      FAILED_COUNT=$((FAILED_COUNT + 1))
      FAILED_JSON+=("{\"appId\":\"$(json_escape "$aid")\",\"category\":\"$(json_escape "$cat")\",\"path\":\"$(json_escape "$path")\",\"error\":\"rm_failed\"}")
    fi
  fi
  idx=$((idx + 1))
done

# Codock CLI hook: strip only the managed PATH block from shell rc files.
if [[ "$APP_FILTER" == "all" || "$APP_FILTER" == "codock" ]]; then
  for rc in "${USER_HOME}/.zshrc" "${USER_HOME}/.zprofile" "${USER_HOME}/.bashrc" "${USER_HOME}/.bash_profile" "${USER_HOME}/.profile"; do
    if [[ -f "$rc" ]] && grep -qF "# >>> codock CLI (managed by Bodock installer) >>>" "$rc" 2>/dev/null; then
      if [[ "$DRY_RUN" -eq 1 ]]; then
        log_msg "DRY-RUN" "[cli-rc] ${rc} (codock PATH block)"
        REMOVED_COUNT=$((REMOVED_COUNT + 1))
        REMOVED_JSON+=("{\"appId\":\"codock\",\"category\":\"cli-rc\",\"path\":\"$(json_escape "$rc")\",\"sizeBytes\":0,\"action\":\"dry-run\"}")
      else
        tmp_rc="${rc}.codock-block.$$"
        if awk '
          index($0, "# >>> codock CLI (managed by Bodock installer) >>>") == 1 { in_block = 1; next }
          index($0, "# <<< codock CLI (managed by Bodock installer) <<<") == 1 { in_block = 0; next }
          in_block != 1 { print }
        ' "$rc" > "$tmp_rc" 2>/dev/null && cat "$tmp_rc" > "$rc"; then
          rm -f "$tmp_rc"
          log_msg "OK" "Removed [cli-rc] ${rc} (codock PATH block)"
          REMOVED_COUNT=$((REMOVED_COUNT + 1))
          REMOVED_JSON+=("{\"appId\":\"codock\",\"category\":\"cli-rc\",\"path\":\"$(json_escape "$rc")\",\"sizeBytes\":0,\"action\":\"removed\"}")
        else
          rm -f "$tmp_rc"
          log_msg "ERROR" "Failed to remove [cli-rc] ${rc} (codock PATH block)"
          FAILED_COUNT=$((FAILED_COUNT + 1))
          FAILED_JSON+=("{\"appId\":\"codock\",\"category\":\"cli-rc\",\"path\":\"$(json_escape "$rc")\",\"error\":\"rc_update_failed\"}")
        fi
      fi
    fi
  done
fi

join_json_array() {
  local out=""
  local first=1
  local item
  for item in "$@"; do
    if [[ "$first" -eq 1 ]]; then
      out="$item"
      first=0
    else
      out="${out},${item}"
    fi
  done
  printf '[%s]' "$out"
}

APPS_JSON_ARR=()
for aid in "${TARGET_APPS[@]}"; do
  APPS_JSON_ARR+=("\"$(json_escape "$aid")\"")
done

STATUS_STR="ok"
if [[ "$FAILED_COUNT" -gt 0 ]]; then
  STATUS_STR="partial_error"
fi

OS_NAME="$(uname -s | tr '[:upper:]' '[:lower:]')"
if [[ "$OS_NAME" == "darwin" ]]; then
  OS_NAME="macos"
fi

if [[ "$JSON_OUT" -eq 1 ]]; then
  printf '{"status":"%s","os":"%s","version":"%s","apps":%s,"purgeData":%s,"dryRun":%s,"totalBytes":%s,"processes":%s,"removed":%s,"skipped":%s,"failed":%s}\n' \
    "$STATUS_STR" \
    "$OS_NAME" \
    "$UNINSTALLER_VERSION" \
    "$(join_json_array "${APPS_JSON_ARR[@]+"${APPS_JSON_ARR[@]}"}")" \
    "$([[ "$PURGE_DATA" -eq 1 ]] && echo true || echo false)" \
    "$([[ "$DRY_RUN" -eq 1 ]] && echo true || echo false)" \
    "$TOTAL_BYTES" \
    "$(join_json_array "${PROC_JSON_ITEMS[@]+"${PROC_JSON_ITEMS[@]}"}")" \
    "$(join_json_array "${REMOVED_JSON[@]+"${REMOVED_JSON[@]}"}")" \
    "$(join_json_array "${SKIPPED_JSON[@]+"${SKIPPED_JSON[@]}"}")" \
    "$(join_json_array "${FAILED_JSON[@]+"${FAILED_JSON[@]}"}")"
else
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log_msg "OK" "DRY-RUN complete (no changes made): ${REMOVED_COUNT} planned, ${SKIPPED_COUNT} skipped, ${FAILED_COUNT} failed (total $(format_bytes "$TOTAL_BYTES"))."
  else
    log_msg "$([[ "$FAILED_COUNT" -gt 0 ]] && echo WARN || echo OK)" "Uninstall complete: ${REMOVED_COUNT} removed, ${SKIPPED_COUNT} skipped, ${FAILED_COUNT} failed (total $(format_bytes "$TOTAL_BYTES"))."
  fi
fi

if [[ "$FAILED_COUNT" -gt 0 ]]; then
  exit 1
fi
exit 0
