#!/usr/bin/env bash
set -euo pipefail

if [[ "${INSTALL_SH_ALLOW_NON_DARWIN:-0}" != "1" ]] && [[ "$(uname -s)" != "Darwin" ]]; then
  printf 'ERROR: This installer is for macOS only.\n' >&2
  exit 1
fi

check_python3() {
  local py_bin="${INSTALL_SH_PYTHON:-python3}"

  if [[ "$(uname -s)" == "Darwin" ]] && [[ "$py_bin" == "python3" || "$py_bin" == "/usr/bin/python3" ]]; then
    if ! xcode-select -p >/dev/null 2>&1; then
      if [[ -x /opt/homebrew/bin/python3 ]]; then
        py_bin="/opt/homebrew/bin/python3"
      elif [[ -x /usr/local/bin/python3 ]]; then
        py_bin="/usr/local/bin/python3"
      else
        printf 'ERROR: python3 requires Xcode Command Line Tools on macOS.\n' >&2
        printf 'Run: xcode-select --install\n' >&2
        exit 1
      fi
    fi
  fi

  if ! command -v "$py_bin" >/dev/null 2>&1; then
    printf 'ERROR: python3 executable not found: %s\n' "$py_bin" >&2
    exit 1
  fi

  PYTHON_BIN="$py_bin"
}

check_python3

exec "$PYTHON_BIN" - "$@" <<'PYEOF'
from __future__ import annotations

import argparse
import hashlib
import hmac
import http.client
import http.server
import json
import os
import posixpath
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path

AGENT_VERSION = "1.0.0"
DEFAULT_HOST = "127.0.0.1"
DEFAULT_PORT = 54321
DEFAULT_APPS_JSON_URL = "https://install.753210.xyz/apps.json"

ALLOWED_APP_IDS = ("bodock", "codock")

# Codock CLI hook (codock app only): ~/.local/bin/codock wrapper + guarded shell rc PATH block.
CODOCK_CLI_MARKER = "codock-cli-wrapper (managed by Bodock installer) v1.0.0"
CODOCK_RC_BEGIN = "# >>> codock CLI (managed by Bodock installer) >>>"
CODOCK_RC_END = "# <<< codock CLI (managed by Bodock installer) <<<"
CODOCK_CLI_REQUIRED_NODE_MAJOR = 22
CODOCK_CLI_RC_NAMES = (".zshrc", ".zprofile", ".bashrc", ".bash_profile", ".profile")
ORIGIN_PROD_RE = re.compile(r"\Ahttps://(([a-z0-9-]+\.)*install\.753210\.xyz|bodock-install\.web\.app)\Z")
ORIGIN_LOCAL_RE = re.compile(r"\Ahttp://(127\.0\.0\.1|localhost)(:[1-9][0-9]{0,4})?\Z")
GITHUB_PATH_RE = re.compile(r"\A/hiJiwho/(Bodock-releases|Bodock|Codock)/")

ALLOWED_STATIC_HOSTS = frozenset({
    "install.753210.xyz",
    "bodock-install.web.app",
})
ALLOWED_REDIRECT_HOSTS = frozenset({
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
})

MAX_REQUEST_BYTES = 64 * 1024
MAX_DOWNLOAD_BYTES = 500 * 1024 * 1024
MAX_UNZIPPED_BYTES = 2 * 1024 * 1024 * 1024
MAX_ZIP_ENTRIES = 25000
MAX_REDIRECTS = 5


class InstallError(Exception):
    def __init__(self, message: str, status_code: int = 400, code: str = "install_error"):
        super().__init__(message)
        self.message = message
        self.status_code = status_code
        self.code = code


def validate_host_header(host_header: str, port: int) -> bool:
    if not isinstance(host_header, str) or not host_header.strip():
        return False
    val = host_header.strip().lower()
    return val in (f"127.0.0.1:{port}", f"localhost:{port}")



_SESSION_ORIGIN_CONSENT: dict[str, bool] = {}
_CONSENT_LOCK = threading.Lock()
_INSTALL_LOCK = threading.Lock()

# Live progress for the web UI (GET /progress). Read by BridgeHandler while
# POST /install is still running (it blocks until the pipeline finishes).
_PROGRESS_LOCK = threading.Lock()
_PROGRESS_STATE: dict = {
    "phase": "idle",
    "appId": None,
    "step": None,
    "percent": 0,
    "message": "",
    "updatedAt": None,
}


def set_progress(phase: str, message: str = "", *, app_id: str | None = None, step: str | None = None, percent: int | None = None) -> None:
    with _PROGRESS_LOCK:
        _PROGRESS_STATE["phase"] = phase
        if app_id is not None:
            _PROGRESS_STATE["appId"] = app_id
        if step is not None:
            _PROGRESS_STATE["step"] = step
        if percent is not None:
            _PROGRESS_STATE["percent"] = max(0, min(100, int(percent)))
        if message:
            _PROGRESS_STATE["message"] = message
        _PROGRESS_STATE["updatedAt"] = time.time()


def get_progress() -> dict:
    with _PROGRESS_LOCK:
        return dict(_PROGRESS_STATE)

def _trusted_origins_file() -> Path:
    return Path.home() / ".config" / "bodock-installer" / "trusted-origins.json"

def confirm_origin_consent(origin: str) -> bool:
    if not origin:
        return True
    if os.environ.get("INSTALL_SH_DENY_ORIGIN", "") == "1":
        return False
    if os.environ.get("INSTALL_SH_NO_CONFIRM", "") == "1":
        return True
    if os.environ.get("INSTALL_SH_ALLOW_NON_DARWIN", "") == "1" and os.environ.get("INSTALL_SH_REQUIRE_CONSENT", "") != "1":
        return True
    with _CONSENT_LOCK:
        if origin in _SESSION_ORIGIN_CONSENT:
            return _SESSION_ORIGIN_CONSENT[origin]
        cfg_path = _trusted_origins_file()
        try:
            if cfg_path.exists():
                saved = json.loads(cfg_path.read_text(encoding="utf-8"))
                if isinstance(saved, list) and origin in saved:
                    _SESSION_ORIGIN_CONSENT[origin] = True
                    return True
        except Exception:
            pass
        approved = False
        try:
            if sys.platform == "darwin":
                script = (
                    'on run argv\n'
                    'set reqOrigin to item 1 of argv\n'
                    'display dialog ("Allow " & reqOrigin & " to connect to local Bodock installer bridge?") '
                    'buttons {"Deny", "Allow"} default button "Allow" with title "Bodock Installer Consent"\n'
                    'end run'
                )
                res = subprocess.run(["osascript", "-e", script, "--", origin], capture_output=True, text=True, timeout=60)
                approved = res.returncode == 0 and "Allow" in (res.stdout or "")
        except Exception:
            approved = False
        _SESSION_ORIGIN_CONSENT[origin] = approved
        if approved:
            tmp_path = None
            try:
                cfg_path.parent.mkdir(parents=True, exist_ok=True)
                saved = []
                if cfg_path.exists():
                    cur = json.loads(cfg_path.read_text(encoding="utf-8"))
                    if isinstance(cur, list):
                        saved = cur
                if origin not in saved:
                    saved.append(origin)
                fd, tmp_name = tempfile.mkstemp(prefix=".trusted-origins-", dir=str(cfg_path.parent))
                tmp_path = Path(tmp_name)
                with os.fdopen(fd, "w", encoding="utf-8") as fh:
                    fh.write(json.dumps(saved, indent=2))
                os.replace(tmp_path, cfg_path)
            except Exception:
                if tmp_path is not None:
                    try:
                        tmp_path.unlink(missing_ok=True)
                    except Exception:
                        pass
        return approved

def validate_origin(origin: str) -> str | None:
    if not isinstance(origin, str) or not origin.strip():
        return None
    if "\r" in origin or "\n" in origin:
        return None
    lower = origin.strip().lower()
    if ORIGIN_PROD_RE.match(lower):
        return lower
    if os.environ.get("INSTALL_SH_ALLOW_LOCALHOST_ORIGINS") == "1":
        if ORIGIN_LOCAL_RE.match(lower):
            parsed = urllib.parse.urlparse(lower)
            if parsed.port is None or (1 <= parsed.port <= 65535):
                return lower
    return None


def validate_app_id(app_id: str) -> str:
    if not isinstance(app_id, str):
        raise InstallError("app id must be a string", 400, "validation_failed")
    normalized = app_id.strip().lower()
    if normalized not in ALLOWED_APP_IDS:
        raise InstallError(
            f"Unsupported app id '{app_id}'. Allowed: {', '.join(ALLOWED_APP_IDS)}",
            400,
            "validation_failed",
        )
    return normalized


def validate_https_url(url: str, *, allow_file_for_test: bool = False, is_redirect: bool = False) -> str:
    if not isinstance(url, str) or not url.strip():
        raise InstallError("Missing download URL", 400, "validation_failed")
    raw = url.strip()
    if any(ch.isspace() for ch in raw) or "\\" in raw:
        raise InstallError("Invalid characters in download URL", 400, "validation_failed")

    parsed = urllib.parse.urlparse(raw)
    if allow_file_for_test and parsed.scheme == "file" and os.environ.get("INSTALL_SH_ALLOW_LOCAL_FILE") == "1":
        return raw

    path_low = (parsed.path or "").lower()
    if "%2e" in path_low or "%2f" in path_low or "%5c" in path_low:
        raise InstallError("Encoded path traversal in URL is not allowed", 400, "validation_failed")

    if parsed.scheme != "https":
        raise InstallError(f"Only HTTPS URLs are allowed (got '{parsed.scheme}')", 400, "validation_failed")
    if parsed.port not in (None, 443):
        raise InstallError("Only default HTTPS port 443 is allowed", 400, "validation_failed")
    if parsed.username or parsed.password:
        raise InstallError("URLs with embedded credentials are not allowed", 400, "validation_failed")

    for seg in parsed.path.split("/"):
        if seg in ("..", "."):
            raise InstallError("Path traversal segments are not allowed in URL", 400, "validation_failed")

    host = (parsed.hostname or "").lower()
    if host == "github.com":
        if not GITHUB_PATH_RE.match(parsed.path):
            raise InstallError("GitHub URL path is not in allowed repositories", 403, "forbidden_url")
        return raw
    if host in ALLOWED_STATIC_HOSTS:
        return raw
    if is_redirect and host in ALLOWED_REDIRECT_HOSTS:
        return raw

    raise InstallError(f"Download host '{host}' is not in allowlist", 403, "forbidden_url")


class _SafeRedirectHandler(urllib.request.HTTPRedirectHandler):
    max_redirections = MAX_REDIRECTS

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        resolved = urllib.parse.urljoin(req.full_url, newurl)
        validate_https_url(resolved, is_redirect=True)
        return super().redirect_request(req, fp, code, msg, headers, resolved)


def download_zip(url: str, dest_zip: Path) -> None:
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme == "file" and os.environ.get("INSTALL_SH_ALLOW_LOCAL_FILE") == "1":
        src = Path(urllib.request.url2pathname(parsed.path))
        if not src.is_file():
            raise InstallError(f"Local test zip not found: {src}", 404, "not_found")
        shutil.copy2(src, dest_zip)
        return

    opener = urllib.request.build_opener(_SafeRedirectHandler)
    req = urllib.request.Request(
        url,
        headers={"User-Agent": f"bodock-install-agent/{AGENT_VERSION}"},
    )
    total = 0
    try:
        with opener.open(req, timeout=60) as resp, dest_zip.open("wb") as out:
            try:
                expected_total = int(resp.headers.get("Content-Length", "0") or 0)
            except (TypeError, ValueError):
                expected_total = 0
            last_reported_kb = -1
            while True:
                chunk = resp.read(65536)
                if not chunk:
                    break
                total += len(chunk)
                if total > MAX_DOWNLOAD_BYTES:
                    raise InstallError("Download exceeds maximum allowed size", 413, "too_large")
                out.write(chunk)
                reported_kb = total // (256 * 1024)
                if reported_kb != last_reported_kb:
                    last_reported_kb = reported_kb
                    pct = 5 + (int(45 * total / expected_total) if expected_total > 0 else 0)
                    set_progress(
                        "installing",
                        f"다운로드 중... ({total // 1024} KB" + (f" / {expected_total // 1024} KB" if expected_total > 0 else "") + ")",
                        step="download",
                        percent=min(50, pct),
                    )
        if total == 0:
            raise InstallError("Downloaded archive is empty", 502, "download_failed")
    except urllib.error.HTTPError as exc:
        raise InstallError(f"Download failed with HTTP {exc.code}", 502, "download_failed") from exc
    except urllib.error.URLError as exc:
        raise InstallError(f"Download failed: {exc.reason}", 502, "download_failed") from exc
    except (http.client.HTTPException, TimeoutError, OSError) as exc:
        raise InstallError(f"Download failed: {exc}", 502, "download_failed") from exc


def _is_zip_symlink(info: zipfile.ZipInfo) -> bool:
    mode = (info.external_attr >> 16) & 0o170000
    return mode == stat.S_IFLNK


def validate_zip_safety(zip_path: Path) -> None:
    if not zipfile.is_zipfile(zip_path):
        raise InstallError("Downloaded file is not a valid zip archive", 400, "invalid_archive")

    total_uncompressed = 0
    symlink_paths: set[str] = set()
    entry_paths: list[str] = []
    with zipfile.ZipFile(zip_path, "r") as zf:
        infos = zf.infolist()
        if len(infos) > MAX_ZIP_ENTRIES:
            raise InstallError("Zip archive contains too many entries", 400, "invalid_archive")

        for info in infos:
            name = info.filename
            if "\x00" in name or "\\" in name:
                raise InstallError(f"Unsafe zip entry name: {name!r}", 400, "zip_slip")
            if name.startswith("/"):
                raise InstallError(f"Absolute zip entry rejected: {name!r}", 400, "zip_slip")
            if ".." in name.split("/"):
                raise InstallError(f"Zip-slip entry rejected: {name!r}", 400, "zip_slip")

            total_uncompressed += max(0, info.file_size)
            if total_uncompressed > MAX_UNZIPPED_BYTES:
                raise InstallError("Zip archive exceeds uncompressed size limit", 400, "invalid_archive")

            norm_entry = posixpath.normpath(name.rstrip("/"))
            entry_paths.append(norm_entry)

            if _is_zip_symlink(info):
                if info.file_size > 4096:
                    raise InstallError(f"Oversized symlink entry rejected: {name!r}", 400, "zip_slip")
                with zf.open(info, "r") as lf:
                    raw_link = lf.read(4097)
                if len(raw_link) > 4096:
                    raise InstallError(f"Oversized symlink entry rejected: {name!r}", 400, "zip_slip")
                link_target = raw_link.decode("utf-8", errors="strict")
                if "\x00" in link_target or link_target.startswith("/"):
                    raise InstallError(
                        f"Escaping symlink rejected: {name!r} -> {link_target!r}", 400, "zip_slip"
                    )
                link_dir = posixpath.dirname(norm_entry)
                resolved = posixpath.normpath(posixpath.join(link_dir, link_target))
                if resolved == ".." or resolved.startswith("../"):
                    raise InstallError(
                        f"Symlink escapes extraction root: {name!r} -> {link_target!r}", 400, "zip_slip"
                    )
                symlink_paths.add(norm_entry.lower())

        if symlink_paths:
            for ep in entry_paths:
                parts = ep.split("/")
                for idx in range(1, len(parts)):
                    prefix = "/".join(parts[:idx]).lower()
                    if prefix in symlink_paths:
                        raise InstallError(
                            f"Zip entry traverses symlink parent {prefix!r}: {ep!r}", 400, "zip_slip"
                        )


def extract_zip(zip_path: Path, extract_dir: Path) -> None:
    ditto = shutil.which("ditto")
    if ditto:
        res = subprocess.run(
            [ditto, "-xk", str(zip_path), str(extract_dir)],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode != 0:
            raise InstallError(f"ditto extraction failed: {res.stderr.strip()}", 500, "extract_failed")
        return

    unzip = shutil.which("unzip")
    if unzip:
        res = subprocess.run(
            [unzip, "-q", "-o", str(zip_path), "-d", str(extract_dir)],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode != 0:
            raise InstallError(f"unzip extraction failed: {res.stderr.strip()}", 500, "extract_failed")
        return

    # Pure-Python fallback when neither ditto nor unzip exists (e.g., minimal CI containers)
    total_written = 0
    root_real = os.path.realpath(str(extract_dir))
    with zipfile.ZipFile(zip_path, "r") as zf:
        for info in zf.infolist():
            if _is_zip_symlink(info):
                raise InstallError(f"Symlink entry rejected in Python fallback: {info.filename!r}", 400, "zip_slip")
            name = info.filename
            if not name or name.endswith("/"):
                (extract_dir / name).mkdir(parents=True, exist_ok=True)
                continue
            target = (extract_dir / name).resolve()
            if not (str(target) == root_real or str(target).startswith(root_real + os.sep)):
                raise InstallError(f"Zip-slip entry rejected: {name!r}", 400, "zip_slip")
            target.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(info, "r") as src_f, open(target, "wb") as dst_f:
                while True:
                    chunk = src_f.read(65536)
                    if not chunk:
                        break
                    total_written += len(chunk)
                    if total_written > MAX_UNZIPPED_BYTES:
                        raise InstallError("Zip archive exceeds uncompressed size limit", 400, "invalid_archive")
                    dst_f.write(chunk)


def locate_app_bundle(extract_dir: Path, app_id: str) -> Path:
    candidates: list[Path] = []
    for root, dirs, _files in os.walk(extract_dir):
        dirs[:] = [d for d in dirs if d != "__MACOSX"]
        root_path = Path(root)
        for d in list(dirs):
            if d.endswith(".app"):
                candidates.append(root_path / d)
                dirs.remove(d)

    if not candidates:
        raise InstallError(f"No .app bundle found in archive for '{app_id}'", 400, "missing_bundle")

    preferred = {
        "bodock": ("bo-dock.app", "bodock.app"),
        "codock": ("codock studio.app", "codock.app"),
    }.get(app_id, ())
    for cand in candidates:
        if cand.name.lower() in preferred:
            return cand

    candidates.sort(key=lambda p: (len(p.parts), p.name.lower()))
    return candidates[0]


def choose_install_root() -> Path:
    override = os.environ.get("INSTALL_SH_DEST_DIR", "").strip()
    if override:
        dest = Path(override).expanduser()
        dest.mkdir(parents=True, exist_ok=True)
        return dest

    system_apps = Path("/Applications")
    if system_apps.is_dir() and os.access(system_apps, os.W_OK | os.X_OK):
        return system_apps

    user_apps = Path.home() / "Applications"
    user_apps.mkdir(parents=True, exist_ok=True)
    return user_apps


def install_bundle(src_app: Path, dest_root: Path) -> Path:
    import secrets
    nonce = secrets.token_hex(8)
    dest_app = dest_root / src_app.name
    staging_app = dest_root / f".{src_app.name}.staging.{os.getpid()}.{nonce}"

    if staging_app.is_symlink():
        staging_app.unlink()
    elif staging_app.exists():
        shutil.rmtree(staging_app)

    shutil.move(str(src_app), str(staging_app))
    try:
        if dest_app.exists() or dest_app.is_symlink():
            backup_app = dest_root / f".{src_app.name}.bak.{os.getpid()}.{nonce}"
            os.replace(dest_app, backup_app)
            try:
                os.replace(staging_app, dest_app)
            except Exception:
                os.replace(backup_app, dest_app)
                raise
            finally:
                if backup_app.is_symlink():
                    backup_app.unlink(missing_ok=True)
                elif backup_app.exists():
                    shutil.rmtree(backup_app, ignore_errors=True)
        else:
            os.replace(staging_app, dest_app)
    except Exception as exc:
        if staging_app.is_symlink():
            staging_app.unlink(missing_ok=True)
        elif staging_app.exists():
            shutil.rmtree(staging_app, ignore_errors=True)
        raise InstallError(f"Failed to install bundle to {dest_app}: {exc}", 500, "install_failed") from exc

    return dest_app


def clear_quarantine(dest_app: Path) -> None:
    if os.environ.get("INSTALL_SH_SKIP_XATTR") == "1":
        return
    xattr = shutil.which("xattr")
    if xattr:
        subprocess.run([xattr, "-cr", str(dest_app)], capture_output=True, check=False)


def launch_app(dest_app: Path, *, launch_after: bool) -> bool:
    if not launch_after or os.environ.get("INSTALL_SH_SKIP_OPEN") == "1":
        return False
    open_bin = shutil.which("open")
    if not open_bin:
        return False
    res = subprocess.run([open_bin, str(dest_app)], capture_output=True, text=True, check=False)
    return res.returncode == 0


def verify_file_sha256(file_path: Path, expected_sha256: str) -> None:
    norm = expected_sha256.strip().lower()
    if not re.fullmatch(r"[0-9a-f]{64}", norm):
        raise InstallError("Invalid expected sha256 digest format", 400, "validation_failed")
    digest = hashlib.sha256()
    with file_path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            digest.update(chunk)
    actual = digest.hexdigest().lower()
    if not hmac.compare_digest(actual, norm):
        raise InstallError(
            f"SHA-256 checksum mismatch (expected {norm}, got {actual})",
            400,
            "checksum_mismatch",
        )


def _codock_user_home() -> Path:
    override = os.environ.get("UNINSTALL_SH_HOME", "").strip()
    if override:
        return Path(override).expanduser()
    return Path.home()


def _find_node_runtime() -> dict:
    candidates: list[str] = []
    which_node = shutil.which("node")
    if which_node:
        candidates.append(which_node)
    candidates.extend(["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"])
    required_major = CODOCK_CLI_REQUIRED_NODE_MAJOR
    for cand in candidates:
        if not cand or not os.path.isfile(cand):
            continue
        try:
            probe = subprocess.run([cand, "--version"], capture_output=True, text=True, timeout=10, check=False)
        except (OSError, subprocess.SubprocessError) as exc:
            print(f"[WARN] codock CLI: Node.js probe failed for {cand}: {exc}", flush=True)
            continue
        ver_lines = (probe.stdout or probe.stderr or "").strip().splitlines()
        ver = ver_lines[0].strip() if ver_lines else ""
        m = re.match(r"^v?(\d+)\.", ver)
        if not m:
            continue
        major = int(m.group(1))
        return {
            "found": True,
            "ok": major >= required_major,
            "path": cand,
            "version": ver,
            "major": major,
            "requiredMajor": required_major,
        }
    return {
        "found": False,
        "ok": False,
        "path": None,
        "version": None,
        "major": 0,
        "requiredMajor": required_major,
    }


CODOCK_CLI_WRAPPER_TEMPLATE = """#!/usr/bin/env bash
# __CODOCK_CLI_MARKER__
# Resolves cli/codock-cli.mjs: $CODOCK_CLI_JS -> ./cli/codock-cli.mjs (walk up) -> installed Codock Studio -> ~/.codock/cli/codock-cli.mjs
set -u

find_codock_cli() {
  if [ -n "${CODOCK_CLI_JS:-}" ] && [ -f "$CODOCK_CLI_JS" ]; then
    printf '%s\\n' "$CODOCK_CLI_JS"
    return 0
  fi
  local dir="$PWD"
  local depth=0
  while [ -n "$dir" ] && [ "$depth" -lt 8 ]; do
    if [ -f "$dir/cli/codock-cli.mjs" ]; then
      printf '%s\\n' "$dir/cli/codock-cli.mjs"
      return 0
    fi
    if [ "$dir" = "/" ]; then
      break
    fi
    dir="$(dirname "$dir")"
    depth=$((depth + 1))
  done
  local cand
  for cand in \\
    "/Applications/Codock Studio.app/Contents/Resources/app.asar.unpacked/cli/codock-cli.mjs" \\
    "$HOME/Applications/Codock Studio.app/Contents/Resources/app.asar.unpacked/cli/codock-cli.mjs" \\
    "/Applications/Codock Studio.app/Contents/Resources/cli/codock-cli.mjs" \\
    "$HOME/Applications/Codock Studio.app/Contents/Resources/cli/codock-cli.mjs" \\
    "$HOME/.codock/cli/codock-cli.mjs"; do
    if [ -f "$cand" ]; then
      printf '%s\\n' "$cand"
      return 0
    fi
  done
  return 1
}

if ! command -v node >/dev/null 2>&1; then
  printf '[codock] Node.js 22+ is required. Install Node.js 22 or later and retry.\\n' >&2
  exit 1
fi
CODOCK_CLI_PATH="$(find_codock_cli || true)"
if [ -z "$CODOCK_CLI_PATH" ]; then
  printf '[codock] CLI entry cli/codock-cli.mjs not found. Set CODOCK_CLI_JS or install the latest Codock Studio.\\n' >&2
  exit 1
fi
exec node "$CODOCK_CLI_PATH" "$@"
"""


def _codock_rc_block() -> str:
    return "\n".join([
        CODOCK_RC_BEGIN,
        'if [ -d "$HOME/.local/bin" ]; then',
        '  case ":$PATH:" in',
        '    *":$HOME/.local/bin:"*) ;;',
        '    *) export PATH="$HOME/.local/bin:$PATH" ;;',
        '  esac',
        'fi',
        CODOCK_RC_END,
    ]) + "\n"


def _atomic_write_text(path: Path, text: str, *, default_mode: int) -> None:
    if path.is_symlink():
        # Keep dotfile symlinks intact: update the real file instead of replacing the link.
        path = path.resolve()
    mode = default_mode
    try:
        mode = stat.S_IMODE(path.stat().st_mode)
    except OSError:
        mode = default_mode
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=".codock-tmp-", dir=str(path.parent))
    tmp_path = Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as fh:
            fh.write(text)
        os.chmod(tmp_path, mode)
        os.replace(tmp_path, path)
    except Exception:
        try:
            tmp_path.unlink(missing_ok=True)
        except OSError as cleanup_exc:
            print(f"[WARN] codock CLI: temp file cleanup failed for {tmp_path}: {cleanup_exc}", flush=True)
        raise


def _codock_rc_targets(home: Path) -> list[Path]:
    existing = [home / name for name in CODOCK_CLI_RC_NAMES if (home / name).is_file()]
    if existing:
        return existing
    shell_name = os.environ.get("SHELL", "")
    if "zsh" in shell_name or sys.platform == "darwin":
        return [home / ".zshrc"]
    return [home / ".profile"]


def _apply_codock_rc_block(rc_path: Path) -> bool:
    block = _codock_rc_block()
    original = rc_path.read_text(encoding="utf-8") if rc_path.exists() else ""
    if CODOCK_RC_BEGIN in original and CODOCK_RC_END in original:
        start = original.index(CODOCK_RC_BEGIN)
        end = original.index(CODOCK_RC_END, start) + len(CODOCK_RC_END)
        if end < len(original) and original[end] == "\n":
            end += 1
        updated = original[:start] + block + original[end:]
    else:
        prefix = original
        if prefix and not prefix.endswith("\n"):
            prefix += "\n"
        if prefix and not prefix.endswith("\n\n"):
            prefix += "\n"
        updated = prefix + block
    if updated == original:
        return False
    _atomic_write_text(rc_path, updated, default_mode=0o644)
    return True


def _remove_codock_rc_block(rc_path: Path) -> bool:
    try:
        original = rc_path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        print(f"[WARN] codock CLI: could not read {rc_path}: {exc}", flush=True)
        return False
    if CODOCK_RC_BEGIN not in original:
        return False
    start = original.index(CODOCK_RC_BEGIN)
    end_marker = original.find(CODOCK_RC_END, start)
    if end_marker < 0:
        return False
    end = end_marker + len(CODOCK_RC_END)
    if end < len(original) and original[end] == "\n":
        end += 1
    _atomic_write_text(rc_path, original[:start] + original[end:], default_mode=0o644)
    return True


def install_codock_cli_hook() -> dict:
    """Create ~/.local/bin/codock and register a guarded PATH block in shell rc files.
    Only runs when Node.js 22+ is on the machine; otherwise the hook is skipped (install continues)."""
    node_info = _find_node_runtime()
    if not node_info["ok"]:
        reason = "node_below_22" if node_info["found"] else "node_missing"
        print(
            f"[WARN] codock CLI hook skipped ({reason}). Node.js {CODOCK_CLI_REQUIRED_NODE_MAJOR}+ is required; "
            "install Node.js 22 or later and re-run the Codock install.",
            flush=True,
        )
        return {
            "status": "skipped",
            "reason": reason,
            "nodeVersion": node_info["version"],
            "requiredMajor": CODOCK_CLI_REQUIRED_NODE_MAJOR,
        }

    home = _codock_user_home()
    bin_dir = home / ".local" / "bin"
    bin_dir.mkdir(parents=True, exist_ok=True)
    try:
        current_bin_mode = stat.S_IMODE(bin_dir.stat().st_mode)
        os.chmod(bin_dir, current_bin_mode | 0o700)
    except OSError as exc:
        print(f"[WARN] codock CLI: could not adjust permissions on {bin_dir}: {exc}", flush=True)

    wrapper_path = bin_dir / "codock"
    wrapper_text = CODOCK_CLI_WRAPPER_TEMPLATE.replace("__CODOCK_CLI_MARKER__", CODOCK_CLI_MARKER)
    _atomic_write_text(wrapper_path, wrapper_text, default_mode=0o755)
    os.chmod(wrapper_path, 0o755)

    rc_files: list[str] = []
    rc_errors: list[str] = []
    for rc_path in _codock_rc_targets(home):
        try:
            _apply_codock_rc_block(rc_path)
            rc_files.append(str(rc_path))
        except (OSError, UnicodeDecodeError) as exc:
            rc_errors.append(f"{rc_path}: {exc}")

    print(f"[OK] codock CLI wrapper installed: {wrapper_path}", flush=True)
    if rc_files:
        print(f"[INFO] codock CLI PATH block registered: {', '.join(rc_files)}", flush=True)
    if rc_errors:
        print(f"[WARN] codock CLI PATH block failed for: {'; '.join(rc_errors)}", flush=True)
    print('[INFO] Open a new terminal, or run now: export PATH="$HOME/.local/bin:$PATH"', flush=True)
    return {
        "status": "registered",
        "command": "codock",
        "wrapperPath": str(wrapper_path),
        "binDir": str(bin_dir),
        "pathEntry": "~/.local/bin",
        "rcFiles": rc_files,
        "rcErrors": rc_errors,
        "nodePath": node_info["path"],
        "nodeVersion": node_info["version"],
    }


def _remove_codock_cli_hook(*, dry_run: bool, removed: list[dict], skipped: list[dict], failed: list[dict]) -> None:
    home = _codock_user_home()
    wrapper_path = home / ".local" / "bin" / "codock"
    if not wrapper_path.exists() and not wrapper_path.is_symlink():
        skipped.append({"category": "cli-wrapper", "path": str(wrapper_path), "reason": "not_found"})
    else:
        is_managed = False
        inspected = True
        try:
            is_managed = CODOCK_CLI_MARKER in wrapper_path.read_text(encoding="utf-8", errors="replace")
        except OSError as exc:
            inspected = False
            failed.append({"category": "cli-wrapper", "path": str(wrapper_path), "error": str(exc)})
        if inspected and is_managed:
            if dry_run:
                removed.append({"category": "cli-wrapper", "path": str(wrapper_path), "sizeBytes": _path_size_bytes(wrapper_path), "action": "dry-run"})
            else:
                try:
                    wrapper_path.unlink()
                    removed.append({"category": "cli-wrapper", "path": str(wrapper_path), "sizeBytes": 0, "action": "removed"})
                except OSError as exc:
                    failed.append({"category": "cli-wrapper", "path": str(wrapper_path), "error": str(exc)})
        elif inspected and wrapper_path.exists():
            skipped.append({"category": "cli-wrapper", "path": str(wrapper_path), "reason": "not_managed_by_installer"})

    for name in CODOCK_CLI_RC_NAMES:
        rc_path = home / name
        if not rc_path.is_file():
            continue
        try:
            rc_text = rc_path.read_text(encoding="utf-8", errors="replace")
        except OSError as exc:
            failed.append({"category": "cli-rc", "path": str(rc_path), "error": str(exc)})
            continue
        if CODOCK_RC_BEGIN not in rc_text:
            continue
        if dry_run:
            removed.append({"category": "cli-rc", "path": str(rc_path), "action": "dry-run"})
            continue
        try:
            if _remove_codock_rc_block(rc_path):
                removed.append({"category": "cli-rc", "path": str(rc_path), "action": "removed"})
            else:
                skipped.append({"category": "cli-rc", "path": str(rc_path), "reason": "incomplete_marker_block"})
        except OSError as exc:
            failed.append({"category": "cli-rc", "path": str(rc_path), "error": str(exc)})


def run_install_pipeline(
    app_id: str,
    download_url: str,
    *,
    expected_sha256: str | None = None,
    launch_after: bool = True,
) -> dict:
    clean_id = validate_app_id(app_id)
    clean_url = validate_https_url(download_url, allow_file_for_test=True)

    with tempfile.TemporaryDirectory(prefix=f"bodock-install-{clean_id}-") as tmp:
        tmp_path = Path(tmp)
        zip_path = tmp_path / f"{clean_id}.zip"
        extract_dir = tmp_path / "extracted"
        extract_dir.mkdir()

        print(f"[INFO] Downloading {clean_id}...", flush=True)
        set_progress("installing", f"{clean_id} 다운로드 준비 중...", app_id=clean_id, step="download", percent=3)
        download_zip(clean_url, zip_path)
        set_progress("installing", f"{clean_id} 다운로드 완료 — 무결성 확인 중...", app_id=clean_id, step="verify", percent=52)
        if expected_sha256:
            print(f"[INFO] Verifying SHA-256 for {clean_id}...", flush=True)
            verify_file_sha256(zip_path, expected_sha256)
        print(f"[INFO] Validating archive for {clean_id}...", flush=True)
        validate_zip_safety(zip_path)
        set_progress("installing", f"{clean_id} 압축 해제 중...", app_id=clean_id, step="extract", percent=65)
        print(f"[INFO] Extracting {clean_id}...", flush=True)
        extract_zip(zip_path, extract_dir)
        src_app = locate_app_bundle(extract_dir, clean_id)
        dest_root = choose_install_root()
        set_progress("installing", f"{clean_id} 설치 중...", app_id=clean_id, step="install", percent=80)
        dest_app = install_bundle(src_app, dest_root)
        clear_quarantine(dest_app)
        codock_cli = None
        if clean_id == "codock":
            try:
                codock_cli = install_codock_cli_hook()
            except Exception as exc:
                print(f"[WARN] codock CLI hook failed (install continues): {exc}", flush=True)
                codock_cli = {"status": "error", "error": str(exc)}
        set_progress("installing", f"{dest_app.name} 실행 중...", app_id=clean_id, step="launch", percent=95)
        launched = launch_app(dest_app, launch_after=launch_after)
        print(f"[OK] Installed {dest_app.name} -> {dest_app}", flush=True)
        set_progress("done", f"{clean_id} 설치 완료: {dest_app.name}", app_id=clean_id, step="done", percent=100)

    return {
        "id": clean_id,
        "status": "installed",
        "bundleName": dest_app.name,
        "installPath": str(dest_app),
        "launched": launched,
        "codockCli": codock_cli,
    }




def _uninstall_target_paths(app_id: str, *, purge_data: bool) -> dict[str, list[Path]]:
    dest_override = os.environ.get("INSTALL_SH_DEST_DIR", "").strip()
    root_prefix = os.environ.get("UNINSTALL_SH_ROOT", "").strip().rstrip("/")
    home_override = os.environ.get("UNINSTALL_SH_HOME", "").strip()
    user_home = Path(home_override).expanduser() if home_override else Path.home()

    bundle_name = "Bo-dock.app" if app_id == "bodock" else "Codock Studio.app"
    app_paths: list[Path] = []
    if dest_override:
        app_paths.append(Path(dest_override).expanduser() / bundle_name)
    else:
        app_paths.append(Path(f"{root_prefix}/Applications") / bundle_name if root_prefix else Path("/Applications") / bundle_name)
        app_paths.append(user_home / "Applications" / bundle_name)

    data_paths: list[Path] = []
    if purge_data:
        if app_id == "bodock":
            data_paths.extend([
                user_home / "Library" / "Application Support" / "Bodock",
                user_home / "Library" / "Caches" / "Bodock",
                user_home / ".cache" / "bodock",
                user_home / "Library" / "Application Support" / "Bo-dock",
                user_home / ".config" / "bodock",
            ])
        elif app_id == "codock":
            data_paths.extend([
                user_home / "Library" / "Application Support" / "Codock Studio",
                user_home / "Library" / "Caches" / "Codock Studio",
                user_home / ".config" / "Codock Studio",
            ])
        data_paths.append(user_home / ".config" / "bodock-installer")

    return {"apps": app_paths, "data": data_paths}


def _stop_bundle_processes(app_paths: list[Path], *, dry_run: bool) -> list[dict]:
    stopped: list[dict] = []
    if os.environ.get("UNINSTALL_SH_SKIP_PROCS") == "1":
        return stopped
    pgrep = shutil.which("pgrep")
    if not pgrep:
        return stopped
    my_pid = os.getpid()
    parent_pid = os.getppid()
    seen_pids: set[int] = set()
    for bundle in app_paths:
        if not bundle.exists():
            continue
        res = subprocess.run([pgrep, "-f", "--", str(bundle)], capture_output=True, text=True, check=False)
        if res.returncode != 0:
            continue
        for line in (res.stdout or "").splitlines():
            line = line.strip()
            if not line.isdigit():
                continue
            pid = int(line)
            if pid in (my_pid, parent_pid) or pid in seen_pids:
                continue
            seen_pids.add(pid)
            if dry_run:
                stopped.append({"pid": pid, "path": str(bundle), "action": "dry-run", "status": "would_stop"})
                continue
            try:
                os.kill(pid, 15)  # SIGTERM
                for _ in range(6):
                    time.sleep(0.5)
                    try:
                        os.kill(pid, 0)
                    except ProcessLookupError:
                        break
                try:
                    os.kill(pid, 0)
                    os.kill(pid, 9)  # SIGKILL
                except ProcessLookupError:
                    pass
                stopped.append({"pid": pid, "path": str(bundle), "action": "stopped", "status": "ok"})
            except Exception as exc:
                stopped.append({"pid": pid, "path": str(bundle), "action": "stop_failed", "status": "failed", "error": str(exc)})
    return stopped


def _path_size_bytes(target: Path) -> int:
    if not target.exists() and not target.is_symlink():
        return 0
    if target.is_symlink():
        return 0
    if target.is_file():
        try:
            return target.stat().st_size
        except OSError:
            return 0
    total = 0
    for root, _dirs, files in os.walk(target):
        for fn in files:
            try:
                total += (Path(root) / fn).lstat().st_size
            except OSError:
                pass
    return total


def run_uninstall_pipeline(
    app_id: str,
    *,
    purge_data: bool = False,
    dry_run: bool = False,
) -> dict:
    clean_id = validate_app_id(app_id)
    targets = _uninstall_target_paths(clean_id, purge_data=purge_data)

    set_progress("uninstalling", f"{clean_id} 실행 중인 프로세스 확인 중...", app_id=clean_id, step="stopping", percent=15)
    processes = _stop_bundle_processes(targets["apps"], dry_run=dry_run)

    set_progress("uninstalling", f"{clean_id} 바로가기 확인 중...", app_id=clean_id, step="removing-shortcuts", percent=35)

    removed: list[dict] = []
    skipped: list[dict] = []
    failed: list[dict] = []

    def _handle_path(p: Path, category: str) -> None:
        if not p.exists() and not p.is_symlink():
            skipped.append({"category": category, "path": str(p), "reason": "not_found"})
            return
        sz = _path_size_bytes(p)
        if dry_run:
            removed.append({"category": category, "path": str(p), "sizeBytes": sz, "action": "dry-run"})
            return
        try:
            if p.is_symlink() or p.is_file():
                p.unlink()
            else:
                shutil.rmtree(p)
            removed.append({"category": category, "path": str(p), "sizeBytes": sz, "action": "removed"})
        except Exception as exc:
            failed.append({"category": category, "path": str(p), "error": str(exc)})

    set_progress("uninstalling", f"{clean_id} 앱 번들 제거 중...", app_id=clean_id, step="removing-app", percent=65)
    for app_path in targets["apps"]:
        _handle_path(app_path, "app")

    if clean_id == "codock":
        _remove_codock_cli_hook(dry_run=dry_run, removed=removed, skipped=skipped, failed=failed)

    set_progress(
        "uninstalling",
        f"{clean_id} 사용자 데이터 정리 중..." if purge_data else f"{clean_id} 사용자 데이터 보존 확인 완료",
        app_id=clean_id,
        step="removing-data",
        percent=85,
    )
    if purge_data:
        for data_path in targets["data"]:
            _handle_path(data_path, "data")

    status = "partial_error" if failed else ("dry-run" if dry_run else "uninstalled")
    return {
        "id": clean_id,
        "status": status,
        "purgeData": bool(purge_data),
        "dryRun": bool(dry_run),
        "processes": processes,
        "removed": removed,
        "skipped": skipped,
        "failed": failed,
    }


def load_apps_manifest(source: str) -> dict:
    parsed = urllib.parse.urlparse(source)
    if parsed.scheme in ("http", "https"):
        validate_https_url(source)
        opener = urllib.request.build_opener(_SafeRedirectHandler)
        req = urllib.request.Request(source, headers={"User-Agent": f"bodock-install-agent/{AGENT_VERSION}"})
        with opener.open(req, timeout=30) as resp:
            return json.loads(resp.read().decode("utf-8"))
    return json.loads(Path(source).read_text(encoding="utf-8"))


def resolve_app_url(manifest: dict, app_id: str) -> str:
    entry = None
    if isinstance(manifest.get("apps"), list):
        for item in manifest["apps"]:
            if isinstance(item, dict) and str(item.get("id", "")).lower() == app_id:
                entry = item
                break
    elif isinstance(manifest.get("apps"), dict):
        entry = manifest["apps"].get(app_id)

    if not isinstance(entry, dict):
        raise InstallError(f"App '{app_id}' not found in apps.json", 404, "not_found")

    platforms = entry.get("platforms")
    mac_cfg = platforms.get("macos") if isinstance(platforms, dict) else entry.get("macos")
    url = mac_cfg.get("downloadUrl") or mac_cfg.get("url") if isinstance(mac_cfg, dict) else None
    if not url:
        raise InstallError(f"No macOS downloadUrl for '{app_id}' in apps.json", 404, "not_found")
    return str(url)


def make_handler(bound_port: int):
    class BridgeHandler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt: str, *args) -> None:
            sys.stderr.write(f"[bridge] {fmt % args}\n")

        def _write_cors_headers(self, allowed_origin: str | None) -> None:
            if allowed_origin:
                self.send_header("Access-Control-Allow-Origin", allowed_origin)
            self.send_header("Vary", "Origin")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.send_header("Access-Control-Allow-Private-Network", "true")
            self.send_header("Cache-Control", "no-store")

        def _send_json(self, code: int, payload: dict, allowed_origin: str | None = None) -> None:
            body = json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self._write_cors_headers(allowed_origin)
            self.end_headers()
            self.wfile.write(body)
            self.wfile.flush()

        def _check_request_guards(self) -> tuple[bool, str | None]:
            host_hdr = self.headers.get("Host", "")
            if not validate_host_header(host_hdr, bound_port):
                self._send_json(403, {"status": "error", "error": "forbidden_host", "message": "Invalid Host header."})
                return False, None

            raw_origin = self.headers.get("Origin", "")
            if raw_origin:
                allowed = validate_origin(raw_origin)
                if not allowed:
                    self._send_json(403, {"status": "error", "error": "forbidden_origin", "message": "Origin not allowed."})
                    return False, None
                return True, allowed
            return True, None

        def _schedule_shutdown(self, delay: float = 0.2) -> None:
            server = self.server

            def _stop() -> None:
                time.sleep(delay)
                server.shutdown()

            threading.Thread(target=_stop, daemon=True).start()

        def do_OPTIONS(self) -> None:  # noqa: N802
            ok, allowed_origin = self._check_request_guards()
            if not ok:
                return
            self.send_response(204)
            self.send_header("Content-Length", "0")
            self.send_header("Connection", "close")
            self._write_cors_headers(allowed_origin)
            self.end_headers()
            self.wfile.flush()

        def do_GET(self) -> None:  # noqa: N802
            ok, allowed_origin = self._check_request_guards()
            if not ok:
                return
            if self.path == "/ping":
                if allowed_origin and not confirm_origin_consent(allowed_origin):
                    self._send_json(
                        403,
                        {
                            "status": "error",
                            "error": "origin_denied",
                            "message": "User denied local installer bridge consent for this origin.",
                        },
                        allowed_origin,
                    )
                    return
                self._send_json(
                    200,
                    {"status": "ready", "os": "macos", "version": AGENT_VERSION, "consent": "granted"},
                    allowed_origin,
                )
                return
            if self.path == "/progress":
                self._send_json(
                    200,
                    {"status": "ok", "os": "macos", "version": AGENT_VERSION, "progress": get_progress()},
                    allowed_origin,
                )
                return
            self._send_json(404, {"status": "error", "error": "not_found", "message": "Endpoint not found."}, allowed_origin)

        def _handle_uninstall_post(self, allowed_origin: str | None) -> None:
            if allowed_origin and not confirm_origin_consent(allowed_origin):
                self._send_json(
                    403,
                    {
                        "status": "error",
                        "error": "origin_denied",
                        "message": "User denied local installer bridge consent for this origin.",
                    },
                    allowed_origin,
                )
                return

            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self._send_json(400, {"status": "error", "error": "invalid_request", "message": "Invalid Content-Length."}, allowed_origin)
                return

            if length <= 0 or length > MAX_REQUEST_BYTES:
                self._send_json(400, {"status": "error", "error": "invalid_request", "message": "Request body size out of bounds."}, allowed_origin)
                return

            try:
                payload = json.loads(self.rfile.read(length).decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                self._send_json(400, {"status": "error", "error": "invalid_json", "message": "Invalid JSON body."}, allowed_origin)
                return

            if not isinstance(payload, dict):
                self._send_json(400, {"status": "error", "error": "validation_failed", "message": "JSON root must be an object."}, allowed_origin)
                return

            raw_apps = payload.get("apps")
            if not isinstance(raw_apps, list) or len(raw_apps) == 0:
                self._send_json(400, {"status": "error", "error": "validation_failed", "message": "Missing apps array."}, allowed_origin)
                return

            purge_data = bool(payload.get("purgeData", False))
            dry_run = bool(payload.get("dryRun", False))

            validated_ids: list[str] = []
            seen: set[str] = set()
            try:
                for item in raw_apps:
                    if isinstance(item, str):
                        app_id = validate_app_id(item)
                    elif isinstance(item, dict):
                        app_id = validate_app_id(item.get("id") or item.get("app") or "")
                    else:
                        raise InstallError("Each app entry must be a string or object with id.", 400, "validation_failed")
                    if app_id in seen:
                        raise InstallError(f"Duplicate app id: {app_id}", 400, "validation_failed")
                    seen.add(app_id)
                    validated_ids.append(app_id)
            except InstallError as exc:
                self._send_json(exc.status_code, {"status": "error", "error": exc.code, "message": exc.message}, allowed_origin)
                return

            if not _INSTALL_LOCK.acquire(blocking=False):
                self._send_json(
                    409,
                    {"status": "error", "error": "operation_in_progress", "message": "Another install/uninstall operation is already running."},
                    allowed_origin,
                )
                return

            results = []
            has_failure = False
            set_progress("uninstalling", "제거 준비 중...", app_id=validated_ids[0], step="stopping", percent=5)
            try:
                for app_id in validated_ids:
                    res = run_uninstall_pipeline(app_id, purge_data=purge_data, dry_run=dry_run)
                    if res.get("failed"):
                        has_failure = True
                    results.append(res)
                set_progress(
                    "done",
                    "제거 미리보기(Dry-Run) 완료" if dry_run else "제거가 완료되었습니다.",
                    app_id=validated_ids[-1],
                    step="done",
                    percent=100,
                )
            except InstallError as exc:
                set_progress("error", exc.message, step="error")
                self._send_json(exc.status_code, {"status": "error", "error": exc.code, "message": exc.message, "results": results}, allowed_origin)
                return
            except Exception as exc:
                set_progress("error", str(exc), step="error")
                self._send_json(500, {"status": "error", "error": "uninstall_failed", "message": str(exc), "results": results}, allowed_origin)
                return
            finally:
                _INSTALL_LOCK.release()

            status_code = 500 if has_failure else 200
            self._send_json(
                status_code,
                {
                    "status": "partial_error" if has_failure else "ok",
                    "os": "macos",
                    "version": AGENT_VERSION,
                    "purgeData": purge_data,
                    "dryRun": dry_run,
                    "results": results,
                },
                allowed_origin,
            )
            if not dry_run and not has_failure:
                self._schedule_shutdown()

        def do_POST(self) -> None:  # noqa: N802
            ok, allowed_origin = self._check_request_guards()
            if not ok:
                return
            if self.path == "/uninstall":
                self._handle_uninstall_post(allowed_origin)
                return
            if self.path != "/install":
                self._send_json(404, {"status": "error", "error": "not_found", "message": "Endpoint not found."}, allowed_origin)
                return
            if allowed_origin and not confirm_origin_consent(allowed_origin):
                self._send_json(
                    403,
                    {
                        "status": "error",
                        "error": "origin_denied",
                        "message": "User denied local installer bridge consent for this origin.",
                    },
                    allowed_origin,
                )
                return

            try:
                length = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                self._send_json(400, {"status": "error", "error": "invalid_request", "message": "Invalid Content-Length."}, allowed_origin)
                return

            if length <= 0 or length > MAX_REQUEST_BYTES:
                self._send_json(400, {"status": "error", "error": "invalid_request", "message": "Request body size out of bounds."}, allowed_origin)
                return

            try:
                payload = json.loads(self.rfile.read(length).decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                self._send_json(400, {"status": "error", "error": "invalid_json", "message": "Invalid JSON body."}, allowed_origin)
                return

            if not isinstance(payload, dict):
                self._send_json(400, {"status": "error", "error": "validation_failed", "message": "JSON root must be an object."}, allowed_origin)
                return

            options = payload.get("options") if isinstance(payload.get("options"), dict) else {}
            launch_after = bool(options.get("launchAfterInstall", not bool(payload.get("no_launch", False))))

            raw_apps = payload.get("apps")
            if raw_apps is None and (payload.get("id") or payload.get("app")):
                raw_apps = [{"id": payload.get("id") or payload.get("app"), "downloadUrl": payload.get("downloadUrl") or payload.get("url"), "sha256": payload.get("sha256")}]

            if not isinstance(raw_apps, list) or len(raw_apps) == 0:
                self._send_json(400, {"status": "error", "error": "validation_failed", "message": "Missing apps array."}, allowed_origin)
                return

            validated_items: list[tuple[str, str, str | None]] = []
            seen: set[str] = set()
            try:
                for item in raw_apps:
                    if not isinstance(item, dict):
                        raise InstallError("Each app entry must be an object.", 400, "validation_failed")
                    app_id = validate_app_id(item.get("id") or item.get("app") or "")
                    if app_id in seen:
                        raise InstallError(f"Duplicate app id: {app_id}", 400, "validation_failed")
                    dl_url = validate_https_url(item.get("downloadUrl") or item.get("url") or "", allow_file_for_test=True)
                    raw_sha = item.get("sha256")
                    clean_sha = None
                    if raw_sha is not None and str(raw_sha).strip() != "":
                        clean_sha = str(raw_sha).strip().lower()
                        if not re.fullmatch(r"[0-9a-f]{64}", clean_sha):
                            raise InstallError(f"Invalid sha256 digest for {app_id}", 400, "validation_failed")
                    seen.add(app_id)
                    validated_items.append((app_id, dl_url, clean_sha))
            except InstallError as exc:
                self._send_json(exc.status_code, {"status": "error", "error": exc.code, "message": exc.message}, allowed_origin)
                return

            if not _INSTALL_LOCK.acquire(blocking=False):
                self._send_json(
                    409,
                    {"status": "error", "error": "install_in_progress", "message": "Another installation is already running."},
                    allowed_origin,
                )
                return
            results = []
            set_progress("installing", "설치 시작", app_id=validated_items[0][0], step="start", percent=1)
            try:
                for app_id, dl_url, expected_sha in validated_items:
                    results.append(
                        run_install_pipeline(
                            app_id,
                            dl_url,
                            expected_sha256=expected_sha,
                            launch_after=launch_after,
                        )
                    )
            except InstallError as exc:
                set_progress("error", exc.message, step="error")
                self._send_json(exc.status_code, {"status": "error", "error": exc.code, "message": exc.message, "results": results}, allowed_origin)
                return
            except Exception as exc:
                set_progress("error", str(exc), step="error")
                self._send_json(500, {"status": "error", "error": "install_failed", "message": str(exc), "results": results}, allowed_origin)
                return
            finally:
                _INSTALL_LOCK.release()

            self._send_json(
                200,
                {"status": "ok", "os": "macos", "version": AGENT_VERSION, "results": results},
                allowed_origin,
            )
            self._schedule_shutdown()

    return BridgeHandler


def serve_bridge(port: int) -> int:
    server = http.server.ThreadingHTTPServer((DEFAULT_HOST, port), make_handler(port))
    print(f"[OK] macOS local installer agent v{AGENT_VERSION} listening on http://{DEFAULT_HOST}:{port}", flush=True)
    print("[INFO] Return to https://install.753210.xyz in your browser to continue.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Bodock / Codock macOS local installer agent")
    parser.add_argument("--app", help="Comma-separated app ids for CLI mode (bodock,codock)")
    parser.add_argument("--yes", "-y", action="store_true", help="Skip interactive confirmation")
    parser.add_argument("--no-launch", action="store_true", help="Do not launch installed apps")
    parser.add_argument("--apps-json", default=DEFAULT_APPS_JSON_URL, help="URL or local path to apps.json")
    parser.add_argument("--no-confirm", action="store_true", help="Skip interactive origin consent dialog")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT, help="Loopback port for bridge mode")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    if getattr(args, "no_confirm", False):
        os.environ["INSTALL_SH_NO_CONFIRM"] = "1"

    if not args.app:
        return serve_bridge(args.port)

    app_ids = [validate_app_id(part) for part in args.app.split(",") if part.strip()]
    if not app_ids:
        print("ERROR: --app requires at least one valid app id (bodock, codock)", file=sys.stderr)
        return 1

    if not args.yes:
        if not sys.stdin.isatty():
            print("ERROR: Non-interactive mode requires --yes", file=sys.stderr)
            return 1
        answer = input(f"Install {', '.join(app_ids)}? [y/N] ").strip().lower()
        if answer not in ("y", "yes"):
            print("Aborted.")
            return 1

    manifest = load_apps_manifest(args.apps_json)
    results = []
    for app_id in app_ids:
        url = resolve_app_url(manifest, app_id)
        results.append(run_install_pipeline(app_id, url, launch_after=not args.no_launch))

    print(json.dumps({"status": "ok", "os": "macos", "version": AGENT_VERSION, "results": results}, indent=2))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except InstallError as err:
        print(json.dumps({"status": "error", "error": err.code, "message": err.message}), file=sys.stderr)
        sys.exit(1)
PYEOF
