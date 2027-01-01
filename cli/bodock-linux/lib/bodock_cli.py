#!/usr/bin/env python3
"""Bodock Linux CLI implementation (Python 3 standard library only).

Commands:
  bodock status [--json]
  bodock version [--local] [--timeout N] [--json]
  bodock modules list [--source auto|local|remote] [--tier T] [--search TEXT] [--timeout N] [--json]
  bodock doctor [--no-network] [--strict] [--timeout N] [--json]
  bodock install-guide [--target auto|linux|wsl|windows|macos|android] [--json]

Exit codes:
  0  success
  1  runtime or network failure
  2  usage error
"""

from __future__ import annotations

import argparse
import json
import os
import platform
import re
import shutil
import socket
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

CLI_VERSION = "1.0.0"

EXIT_OK = 0
EXIT_ERROR = 1
EXIT_USAGE = 2

RELEASES_PAGE_URL = "https://github.com/hiJiwho/Bodock/releases/latest"
ASSET_BASE_URL = RELEASES_PAGE_URL + "/download/"
INSTALL_SITE_URL = "https://install.753210.xyz/"

DEFAULT_RELEASES_API_URLS = (
    "https://api.github.com/repos/hiJiwho/Bodock/releases/latest",
    "https://api.github.com/repos/hiJiwho/Bodock-releases/releases/latest",
)
DEFAULT_REGISTRY_URLS = (
    "https://raw.githubusercontent.com/hiJiwho/Bodock-store/main/registry.json",
    "https://hijiwho.github.io/Bodock-store/registry.json",
    "https://bodock.753210.xyz/registry.json",
)
DEFAULT_DOCTOR_TARGETS = (
    "open.neis.go.kr",
    "bodock.753210.xyz",
    "install.753210.xyz",
)

SEMVER_RE = re.compile(r"v?(\d+\.\d+\.\d+)")
MODULE_FIELDS = ("id", "name", "version", "tier", "format", "required", "category", "description")


# ---------------------------------------------------------------------------
# Environment / repository helpers
# ---------------------------------------------------------------------------

def env_list(name: str, default: Sequence[str]) -> List[str]:
    raw = os.environ.get(name)
    if raw is None:
        return list(default)
    items = [part.strip() for part in raw.split(",") if part.strip()]
    return items or list(default)


def env_timeout(default: float = 6.0) -> float:
    raw = os.environ.get("BODOCK_TIMEOUT")
    if not raw:
        return default
    try:
        value = float(raw)
    except ValueError:
        return default
    return max(0.5, min(value, 60.0))


def find_repo_root() -> Optional[Path]:
    candidates: List[Path] = []
    override = os.environ.get("BODOCK_REPO_ROOT")
    if override:
        candidates.append(Path(override).expanduser())
    try:
        candidates.append(Path(__file__).resolve().parents[3])
    except IndexError:
        pass
    for candidate in candidates:
        try:
            if (
                (candidate / "hosting" / "bodock" / "registry.json").is_file()
                or (candidate / "hosting" / "bdo" / "kernel" / "version.json").is_file()
            ):
                return candidate
        except OSError:
            continue
    return None


def read_local_metadata(repo_root: Optional[Path]) -> Optional[Dict[str, Any]]:
    if repo_root is None:
        return None
    path = repo_root / "hosting" / "bdo" / "kernel" / "version.json"
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def read_local_registry(repo_root: Optional[Path]) -> Optional[Dict[str, Any]]:
    if repo_root is None:
        return None
    path = repo_root / "hosting" / "bodock" / "registry.json"
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    if not isinstance(data, dict) or not isinstance(data.get("modules"), list):
        return None
    return data


def read_os_release() -> Optional[str]:
    try:
        text = Path("/etc/os-release").read_text(encoding="utf-8", errors="ignore")
    except OSError:
        return None
    for line in text.splitlines():
        if line.startswith("PRETTY_NAME="):
            value = line.split("=", 1)[1].strip().strip('"').strip("'")
            return value or None
    return None


def is_termux() -> bool:
    if os.environ.get("TERMUX_VERSION"):
        return True
    return "com.termux" in os.environ.get("PREFIX", "")


def is_wsl() -> bool:
    if os.environ.get("WSL_DISTRO_NAME"):
        return True
    try:
        version = Path("/proc/version").read_text(encoding="utf-8", errors="ignore").lower()
    except OSError:
        return False
    return "microsoft" in version or "wsl" in version


def detect_environment() -> Dict[str, Any]:
    system = platform.system()
    env: Dict[str, Any] = {
        "os": system.lower() if system else "unknown",
        "arch": platform.machine() or "unknown",
        "release": platform.release() or "unknown",
        "distro": read_os_release(),
        "wsl": False,
        "termux": is_termux(),
        "display": bool(os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")),
    }
    if env["termux"]:
        target = "android"
    elif system == "Windows":
        target = "windows"
    elif system == "Darwin":
        target = "macos"
    elif system == "Linux":
        if is_wsl():
            env["wsl"] = True
            target = "wsl"
        else:
            target = "linux"
    else:
        target = "linux"
    env["target"] = target
    return env


# ---------------------------------------------------------------------------
# Network helpers
# ---------------------------------------------------------------------------

def http_get_json(url: str, timeout: float, headers: Optional[Dict[str, str]] = None) -> Any:
    request_headers = {
        "Accept": "application/json",
        "User-Agent": f"bodock-linux-cli/{CLI_VERSION}",
    }
    token = os.environ.get("GITHUB_TOKEN")
    try:
        host = urllib.parse.urlparse(url).hostname
    except ValueError:
        host = None
    if token and host == "api.github.com":
        request_headers["Authorization"] = f"Bearer {token}"
    if headers:
        request_headers.update(headers)
    request = urllib.request.Request(url, headers=request_headers, method="GET")
    with urllib.request.urlopen(request, timeout=timeout) as response:
        raw = response.read()
    return json.loads(raw.decode("utf-8"))


def normalize_release(data: Any, source: str) -> Optional[Dict[str, Any]]:
    if not isinstance(data, dict):
        return None
    tag = str(data.get("tag_name") or "")
    name = str(data.get("name") or "")
    version = None
    match = SEMVER_RE.search(tag) or SEMVER_RE.search(name)
    if match:
        version = match.group(1)
    assets: List[str] = []
    raw_assets = data.get("assets")
    if isinstance(raw_assets, list):
        for asset in raw_assets:
            if isinstance(asset, dict) and asset.get("name"):
                assets.append(str(asset["name"]))
    return {
        "source": source,
        "tag": tag or None,
        "name": name or None,
        "latestVersion": version,
        "publishedAt": data.get("published_at"),
        "releaseUrl": data.get("html_url"),
        "assets": assets,
    }


# ---------------------------------------------------------------------------
# Shared text helpers
# ---------------------------------------------------------------------------

def print_json(payload: Any) -> None:
    sys.stdout.write(json.dumps(payload, ensure_ascii=False, indent=2) + "\n")


def bool_label(value: bool) -> str:
    return "yes" if value else "no"


# ---------------------------------------------------------------------------
# status
# ---------------------------------------------------------------------------

def collect_status() -> Dict[str, Any]:
    repo_root = find_repo_root()
    metadata = read_local_metadata(repo_root)
    registry = read_local_registry(repo_root)
    warnings: List[str] = []

    which = shutil.which("bodock")
    install: Dict[str, Any] = {"command": "bodock", "path": which, "onPath": bool(which), "symlink": False, "target": None}
    if which:
        try:
            install["symlink"] = os.path.islink(which)
            if install["symlink"]:
                install["target"] = os.path.realpath(which)
        except OSError:
            pass
    else:
        warnings.append("`bodock` was not found on PATH; run cli/bodock-linux/install-linux.sh.")

    if repo_root is None:
        warnings.append("Bodock repository checkout was not detected; local metadata and registry are unavailable.")

    local_meta = None
    if isinstance(metadata, dict):
        local_meta = {
            "version": metadata.get("latestVersion"),
            "buildNumber": metadata.get("buildNumber"),
            "channel": metadata.get("channel"),
            "releaseNotes": metadata.get("releaseNotes"),
        }

    modules: Dict[str, Any] = {"source": None, "count": 0, "generatedAt": None, "counts": None}
    if registry is not None:
        mods = [m for m in registry.get("modules", []) if isinstance(m, dict)]
        tier_counts: Dict[str, int] = {}
        for mod in mods:
            tier = str(mod.get("tier") or "unknown")
            tier_counts[tier] = tier_counts.get(tier, 0) + 1
        modules = {
            "source": "local",
            "count": len(mods),
            "generatedAt": registry.get("generatedAt"),
            "counts": registry.get("counts") if isinstance(registry.get("counts"), dict) else tier_counts,
        }

    return {
        "ok": True,
        "cliVersion": CLI_VERSION,
        "python": platform.python_version(),
        "platform": {
            "system": platform.system(),
            "release": platform.release(),
            "machine": platform.machine(),
            "distro": read_os_release(),
        },
        "repo": {"root": str(repo_root) if repo_root else None, "detected": repo_root is not None},
        "install": install,
        "localMetadata": local_meta,
        "modules": modules,
        "warnings": warnings,
    }


def cmd_status(args: argparse.Namespace) -> int:
    payload = collect_status()
    if args.json:
        print_json(payload)
        return EXIT_OK

    plat = payload["platform"]
    plat_text = f"{plat['system']} {plat['release']} {plat['machine']}"
    if plat.get("distro"):
        plat_text += f" ({plat['distro']})"
    repo = payload["repo"]
    repo_text = f"{repo['root']} (detected)" if repo["detected"] else "not detected"
    install = payload["install"]
    if install["path"]:
        install_text = install["path"]
        if install["symlink"] and install["target"]:
            install_text += f" -> {install['target']}"
        install_text += " [on PATH]" if install["onPath"] else " [not on PATH]"
    else:
        install_text = "not installed (not on PATH)"
    meta = payload["localMetadata"]
    if meta and meta.get("version"):
        meta_text = f"{meta['version']} (channel {meta.get('channel')}, build {meta.get('buildNumber')}) [local metadata]"
    else:
        meta_text = "unknown (local metadata not found)"
    mods = payload["modules"]
    if mods["source"]:
        counts = mods.get("counts") or {}
        counts_text = ", ".join(f"{k} {v}" for k, v in sorted(counts.items())) if isinstance(counts, dict) else ""
        mods_text = f"{mods['count']} modules"
        if counts_text:
            mods_text += f" ({counts_text})"
        if mods.get("generatedAt"):
            mods_text += f" · generatedAt {mods['generatedAt']}"
    else:
        mods_text = "unavailable"

    lines = [
        f"Bodock Linux CLI {payload['cliVersion']}",
        f"Platform       : {plat_text}",
        f"Python         : {payload['python']}",
        f"Repo root      : {repo_text}",
        f"Install        : {install_text}",
        f"Bodock version : {meta_text}",
        f"Modules        : {mods_text}",
    ]
    for warning in payload["warnings"]:
        lines.append(f"WARN           : {warning}")
    sys.stdout.write("\n".join(lines) + "\n")
    return EXIT_OK


# ---------------------------------------------------------------------------
# version
# ---------------------------------------------------------------------------

def cmd_version(args: argparse.Namespace) -> int:
    timeout = args.timeout if args.timeout else env_timeout()
    repo_root = find_repo_root()
    metadata = read_local_metadata(repo_root)
    local_version = metadata.get("latestVersion") if isinstance(metadata, dict) else None
    attempts: List[str] = []

    result: Optional[Dict[str, Any]] = None
    if not args.local:
        urls = env_list("BODOCK_RELEASES_API_URLS", DEFAULT_RELEASES_API_URLS)
        for index, url in enumerate(urls):
            try:
                data = http_get_json(url, timeout)
            except Exception as exc:  # noqa: BLE001 - report every failure and try the next URL
                attempts.append(f"{url}: {exc}")
                continue
            source = "github-release" if index == 0 else "github-release-fallback"
            normalized = normalize_release(data, source)
            if normalized is None:
                attempts.append(f"{url}: unexpected response shape")
                continue
            normalized["apiUrl"] = url
            normalized["latestVersion"] = normalized.get("latestVersion") or local_version
            result = normalized
            break

    if result is None and metadata is not None:
        result = {
            "source": "local-metadata",
            "tag": None,
            "name": None,
            "latestVersion": local_version,
            "publishedAt": None,
            "releaseUrl": RELEASES_PAGE_URL,
            "assets": [],
            "apiUrl": None,
        }

    if result is None:
        error = "Could not read the latest release from GitHub and no local metadata was found."
        if args.json:
            print_json({"ok": False, "cliVersion": CLI_VERSION, "error": error, "attempts": attempts})
        else:
            sys.stderr.write(f"[bodock] {error}\n")
            for attempt in attempts:
                sys.stderr.write(f"[bodock]   tried {attempt}\n")
            sys.stderr.write("[bodock] Use --local inside a Bodock checkout, or check network connectivity.\n")
        return EXIT_ERROR

    latest_version = result.get("latestVersion")
    up_to_date: Optional[bool] = None
    if latest_version and local_version:
        up_to_date = latest_version == local_version
    payload = {
        "ok": True,
        "cliVersion": CLI_VERSION,
        "source": result["source"],
        **{k: result.get(k) for k in ("tag", "name", "latestVersion", "publishedAt", "releaseUrl", "assets", "apiUrl")},
        "localVersion": local_version,
        "upToDate": up_to_date,
        "attempts": attempts,
    }

    if args.json:
        print_json(payload)
        return EXIT_OK

    source = payload["source"]
    version_text = f"v{latest_version}" if latest_version else "unknown"
    if payload.get("tag") and payload["tag"] != f"v{latest_version}":
        version_text += f" (tag {payload['tag']})"
    lines = [
        f"Bodock Linux CLI {CLI_VERSION}",
        f"Latest release : {version_text} [{source}]",
    ]
    if payload.get("name"):
        lines.append(f"Release name   : {payload['name']}")
    if payload.get("publishedAt"):
        lines.append(f"Published      : {payload['publishedAt']}")
    if payload.get("releaseUrl"):
        lines.append(f"Release page   : {payload['releaseUrl']}")
    if local_version:
        lines.append(f"Local metadata : v{local_version}")
    if up_to_date is True:
        lines.append("Status         : up to date")
    elif up_to_date is False:
        lines.append("Status         : local metadata differs from the latest release")
    for attempt in attempts:
        lines.append(f"Note           : {attempt}")
    sys.stdout.write("\n".join(lines) + "\n")
    return EXIT_OK


# ---------------------------------------------------------------------------
# modules list
# ---------------------------------------------------------------------------

def filter_modules(modules: Sequence[Any], tier: Optional[str], search: Optional[str]) -> List[Dict[str, Any]]:
    query = search.lower() if search else None
    out: List[Dict[str, Any]] = []
    for mod in modules:
        if not isinstance(mod, dict):
            continue
        mod_tier = str(mod.get("tier") or "")
        if tier and mod_tier.lower() != tier:
            continue
        if query:
            haystack = " ".join(str(mod.get(key) or "") for key in ("id", "name", "description", "category", "tier", "format")).lower()
            if query not in haystack:
                continue
        out.append({key: mod.get(key) for key in MODULE_FIELDS})
    return out


def cmd_modules(args: argparse.Namespace) -> int:
    if getattr(args, "modules_command", None) != "list":
        sys.stderr.write("[bodock] `bodock modules` requires the `list` subcommand (e.g. `bodock modules list`).\n")
        return EXIT_USAGE

    timeout = args.timeout if args.timeout else env_timeout()
    repo_root = find_repo_root()
    errors: List[str] = []
    source: Optional[str] = None
    source_url: Optional[str] = None
    registry: Optional[Dict[str, Any]] = None

    want_local = args.source in ("auto", "local")
    want_remote = args.source in ("auto", "remote")

    if want_local:
        registry = read_local_registry(repo_root)
        if registry is not None:
            source = "local"
            source_url = str(repo_root / "hosting" / "bodock" / "registry.json")
        elif args.source == "local":
            errors.append("local registry not found (hosting/bodock/registry.json)")

    if registry is None and want_remote:
        for url in env_list("BODOCK_REGISTRY_URLS", DEFAULT_REGISTRY_URLS):
            try:
                data = http_get_json(url, timeout)
            except Exception as exc:  # noqa: BLE001 - report every failure and try the next URL
                errors.append(f"{url}: {exc}")
                continue
            if not isinstance(data, dict) or not isinstance(data.get("modules"), list):
                errors.append(f"{url}: unexpected registry shape")
                continue
            registry = data
            source = "remote"
            source_url = url
            break

    if registry is None:
        error = "Could not load the module catalog."
        if args.json:
            print_json({"ok": False, "error": error, "attempts": errors})
        else:
            sys.stderr.write(f"[bodock] {error}\n")
            for item in errors:
                sys.stderr.write(f"[bodock]   {item}\n")
        return EXIT_ERROR

    raw_modules = registry.get("modules", [])
    filtered = filter_modules(raw_modules, args.tier, args.search)
    payload = {
        "ok": True,
        "source": source,
        "sourceUrl": source_url,
        "generatedAt": registry.get("generatedAt"),
        "storeUrl": registry.get("storeUrl"),
        "total": len([m for m in raw_modules if isinstance(m, dict)]),
        "count": len(filtered),
        "filter": {"tier": args.tier, "search": args.search},
        "modules": filtered,
    }
    if args.json:
        print_json(payload)
        return EXIT_OK

    lines = [f"Bodock modules ({source}) — {payload['count']} of {payload['total']} modules"]
    if payload.get("generatedAt"):
        lines.append(f"Catalog generatedAt: {payload['generatedAt']}")
    if source_url:
        lines.append(f"Source: {source_url}")
    lines.append("")
    id_w = max([len("id")] + [len(str(m.get("id") or "")) for m in filtered])
    name_w = max([len("name")] + [len(str(m.get("name") or "")) for m in filtered])
    lines.append(f"{'id':<{id_w}}  {'version':<8}  {'tier':<7}  {'format':<9}  name")
    lines.append(f"{'-' * id_w}  {'-' * 8}  {'-' * 7}  {'-' * 9}  {'-' * name_w}")
    for mod in filtered:
        lines.append(
            f"{str(mod.get('id') or ''):<{id_w}}  {str(mod.get('version') or ''):<8}  "
            f"{str(mod.get('tier') or ''):<7}  {str(mod.get('format') or ''):<9}  {mod.get('name') or ''}"
        )
    sys.stdout.write("\n".join(lines) + "\n")
    return EXIT_OK


# ---------------------------------------------------------------------------
# doctor
# ---------------------------------------------------------------------------

def make_check(check_id: str, group: str, status: str, detail: str, **extra: Any) -> Dict[str, Any]:
    item: Dict[str, Any] = {"id": check_id, "group": group, "status": status, "detail": detail}
    item.update(extra)
    return item


def parse_doctor_target(spec: str) -> Tuple[str, str, str]:
    """Return (scheme, host, url) for a target spec.

    Accepts a bare host ("bodock.753210.xyz"), host:port, or a full URL.
    """
    if "://" in spec:
        parsed = urllib.parse.urlparse(spec)
        scheme = parsed.scheme or "https"
        host = parsed.hostname or spec
        return scheme, host, spec
    parsed = urllib.parse.urlparse("https://" + spec)
    host = parsed.hostname or spec
    url = "https://" + spec
    return "https", host, url


def check_network_target(spec: str, timeout: float) -> List[Dict[str, Any]]:
    _, host, url = parse_doctor_target(spec)
    checks: List[Dict[str, Any]] = []

    port: Optional[int] = None
    try:
        port = urllib.parse.urlparse(url).port
    except ValueError:
        port = None
    dns_port = port or (443 if url.startswith("https://") else 80)

    dns_ok = False
    try:
        socket.getaddrinfo(host, dns_port, type=socket.SOCK_STREAM)
        dns_ok = True
        checks.append(make_check(f"dns:{host}", "network", "ok", f"DNS resolved ({host})", target=spec))
    except OSError as exc:
        checks.append(make_check(f"dns:{host}", "network", "warn", f"DNS lookup failed: {exc}", target=spec))

    if not dns_ok:
        checks.append(make_check(f"http:{host}", "network", "warn", "Skipped: DNS lookup failed", target=spec))
        return checks

    request = urllib.request.Request(
        url,
        headers={"User-Agent": f"bodock-linux-cli/{CLI_VERSION}", "Accept": "*/*"},
        method="GET",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            code = getattr(response, "status", response.getcode())
        status = "ok" if 200 <= int(code) < 400 else "warn"
        checks.append(make_check(f"http:{host}", "network", status, f"HTTP {code} ({url})", target=spec))
    except urllib.error.HTTPError as exc:
        checks.append(make_check(f"http:{host}", "network", "warn", f"Reachable but HTTP {exc.code} ({url})", target=spec))
    except Exception as exc:  # noqa: BLE001 - network errors are reported as findings
        checks.append(make_check(f"http:{host}", "network", "warn", f"Request failed: {exc} ({url})", target=spec))
    return checks


def collect_doctor_checks(no_network: bool, timeout: float) -> Tuple[List[Dict[str, Any]], List[str]]:
    checks: List[Dict[str, Any]] = []
    skipped: List[str] = []

    system = platform.system()
    distro = read_os_release()
    os_detail = f"{system} {platform.release()} {platform.machine()}"
    if distro:
        os_detail += f" ({distro})"
    checks.append(make_check("os", "environment", "ok" if system == "Linux" else "warn", os_detail))

    py_ok = sys.version_info >= (3, 8)
    checks.append(
        make_check(
            "python",
            "environment",
            "ok" if py_ok else "fail",
            f"Python {platform.python_version()} (requires >= 3.8)",
        )
    )

    checks.append(
        make_check(
            "display",
            "environment",
            "ok" if (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")) else "warn",
            "Graphical session detected (DISPLAY/WAYLAND_DISPLAY set)"
            if (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))
            else "No DISPLAY/WAYLAND_DISPLAY: the GUI launcher needs an X11/Wayland session",
        )
    )

    home_raw = os.environ.get("HOME")
    home = Path.home()
    home_writable = bool(home_raw) and home.is_dir() and os.access(str(home), os.W_OK)
    checks.append(
        make_check(
            "home-writable",
            "permissions",
            "ok" if home_writable else "fail",
            f"{home} is writable" if home_writable else f"{home} is not writable (HOME={home_raw!r})",
        )
    )

    local_bin = home / ".local" / "bin"
    local_parent = home / ".local"
    if local_bin.is_dir():
        writable = os.access(str(local_bin), os.W_OK)
        checks.append(
            make_check(
                "local-bin",
                "permissions",
                "ok" if writable else "fail",
                f"{local_bin} is writable" if writable else f"{local_bin} is not writable",
            )
        )
    elif local_parent.is_dir() and os.access(str(local_parent), os.W_OK):
        checks.append(make_check("local-bin", "permissions", "ok", f"{local_bin} not created yet (parent is writable)"))
    elif local_parent.is_dir():
        checks.append(make_check("local-bin", "permissions", "fail", f"{local_parent} is not writable"))
    else:
        checks.append(make_check("local-bin", "permissions", "ok", f"{local_bin} not created yet (will be created by install-linux.sh)"))

    path_entries = os.environ.get("PATH", "").split(os.pathsep)
    on_path = str(local_bin) in [entry for entry in path_entries if entry]
    checks.append(
        make_check(
            "path",
            "environment",
            "ok" if on_path else "warn",
            f"{local_bin} is on PATH" if on_path else f"{local_bin} is not on PATH (add it to your shell profile)",
        )
    )

    repo_root = find_repo_root()
    checks.append(
        make_check(
            "repository",
            "repository",
            "ok" if repo_root else "warn",
            f"Bodock checkout detected: {repo_root}" if repo_root else "Bodock checkout not detected (set BODOCK_REPO_ROOT)",
        )
    )

    tools = {name: bool(shutil.which(name)) for name in ("git", "curl", "unzip")}
    missing = [name for name, found in tools.items() if not found]
    tools_detail = ", ".join(f"{name}: {'ok' if found else 'missing'}" for name, found in tools.items())
    checks.append(make_check("tools", "tools", "ok" if not missing else "warn", tools_detail))

    registry = read_local_registry(repo_root)
    if registry is not None:
        count = len([m for m in registry.get("modules", []) if isinstance(m, dict)])
        checks.append(make_check("registry-local", "repository", "ok", f"Local module catalog readable ({count} modules)"))
    else:
        checks.append(make_check("registry-local", "repository", "warn", "Local module catalog not found (hosting/bodock/registry.json)"))

    targets = env_list("BODOCK_DOCTOR_HOSTS", DEFAULT_DOCTOR_TARGETS)
    if no_network:
        skipped.append("network")
        for target in targets:
            _, host, _ = parse_doctor_target(target)
            checks.append(make_check(f"dns:{host}", "network", "skipped", "--no-network", target=target))
            checks.append(make_check(f"http:{host}", "network", "skipped", "--no-network", target=target))
    else:
        for target in targets:
            checks.extend(check_network_target(target, timeout))

    return checks, skipped


def cmd_doctor(args: argparse.Namespace) -> int:
    timeout = args.timeout if args.timeout else env_timeout()
    checks, skipped = collect_doctor_checks(args.no_network, timeout)
    summary = {"ok": 0, "warn": 0, "fail": 0, "skipped": 0}
    for check in checks:
        status = check["status"]
        summary[status] = summary.get(status, 0) + 1
    if summary["fail"] > 0:
        overall = "fail"
    elif summary["warn"] > 0:
        overall = "warn"
    else:
        overall = "ok"
    ok = summary["fail"] == 0 and (not args.strict or summary["warn"] == 0)
    payload = {
        "ok": ok,
        "status": overall,
        "strict": bool(args.strict),
        "noNetwork": bool(args.no_network),
        "summary": summary,
        "skippedGroups": skipped,
        "checks": checks,
    }
    if args.json:
        print_json(payload)
    else:
        lines = [f"Bodock doctor — {overall.upper()} (ok {summary['ok']}, warn {summary['warn']}, fail {summary['fail']}, skipped {summary['skipped']})"]
        for check in checks:
            if check["status"] == "skipped":
                continue
            lines.append(f"  [{check['status'].upper():<4}] {check['id']}: {check['detail']}")
        if skipped:
            lines.append(f"  (skipped: {', '.join(skipped)})")
        sys.stdout.write("\n".join(lines) + "\n")
    if not ok:
        return EXIT_ERROR
    return EXIT_OK


# ---------------------------------------------------------------------------
# install-guide
# ---------------------------------------------------------------------------

def build_install_guide(target: str, env: Dict[str, Any], local_version: Optional[str]) -> Dict[str, Any]:
    asset = lambda name: ASSET_BASE_URL + name  # noqa: E731
    links = {
        "releases": RELEASES_PAGE_URL,
        "installSite": INSTALL_SITE_URL,
        "windowsScript": INSTALL_SITE_URL + "install.ps1",
        "macosScript": INSTALL_SITE_URL + "install.sh",
        "sha256Sums": asset("SHA256SUMS.txt"),
        "releaseManifest": asset("release-manifest.json"),
    }
    notes: List[str] = []
    steps: List[Dict[str, Any]] = []
    assets: Dict[str, str] = {}

    if target == "linux":
        assets = {
            "launcher": asset("bodock-launcher-linux.zip"),
            "standalone": asset("bodock-standalone-linux.zip"),
            "sha256Sums": asset("SHA256SUMS.txt"),
        }
        steps = [
            {
                "title": "요구 사항 확인",
                "command": "bodock doctor",
                "note": "x86_64 Linux 데스크톱 세션(X11/Wayland)과 unzip이 필요합니다. 헤드리스 서버에서는 GUI 런처가 실행되지 않습니다.",
            },
            {
                "title": "런처 ZIP 다운로드",
                "command": f"curl -fsSL -o bodock-launcher-linux.zip {assets['launcher']}",
            },
            {
                "title": "압축 해제 및 실행 권한 부여",
                "command": "unzip -q bodock-launcher-linux.zip -d bodock-launcher-linux && chmod +x bodock-launcher-linux/bodock_class",
            },
            {
                "title": "런처 실행",
                "command": "./bodock-launcher-linux/bodock_class",
                "note": "실행 창 제목은 Bo-dock 입니다.",
            },
            {
                "title": "선택: 독립 실행 웹 번들",
                "command": f"curl -fsSL -o bodock-standalone-linux.zip {assets['standalone']}",
                "note": "압축 해제 후 실행 파일은 bodock_class가 아니라 bodock_standalone 입니다.",
            },
            {
                "title": "무결성 확인(선택)",
                "command": "curl -fsSL -O " + links["sha256Sums"] + " && sha256sum bodock-launcher-linux.zip",
                "note": "SHA256SUMS.txt에 기록된 bodock-launcher-linux.zip 해시와 비교하세요.",
            },
            {
                "title": "모듈 카탈로그 확인",
                "command": "bodock modules list",
                "note": "Linux에는 install.753210.xyz 원라인 설치 스크립트가 없고 GitHub 릴리스 ZIP 배포만 제공됩니다.",
            },
        ]
        if not env.get("display"):
            notes.append("현재 세션은 헤드리스입니다(DISPLAY/WAYLAND_DISPLAY 없음). GUI 런처는 X11/Wayland 데스크톱 세션에서 실행하세요.")
    elif target == "wsl":
        assets = {
            "windowsLauncher": asset("bodock-launcher-windows.zip"),
            "windowsOnlineInstaller": asset("BoDock-Install.exe"),
            "linuxLauncher": asset("bodock-launcher-linux.zip"),
            "sha256Sums": asset("SHA256SUMS.txt"),
        }
        steps = [
            {
                "title": "WSL 환경 확인",
                "command": "bodock doctor",
                "note": "WSL이 감지되었습니다. WSL 안의 GUI는 WSLg(X11/Wayland)가 활성화된 경우에만 표시됩니다.",
            },
            {
                "title": "권장: Windows 호스트에 설치",
                "command": "powershell.exe -NoProfile -Command \"irm https://install.753210.xyz/install.ps1 | iex\"",
                "note": "Windows PowerShell 5.1+에서 실행하며 관리자 권한은 필요 없습니다.",
            },
            {
                "title": "또는 WSLg에서 Linux 런처 사용",
                "command": f"curl -fsSL -o bodock-launcher-linux.zip {assets['linuxLauncher']} && unzip -q bodock-launcher-linux.zip -d bodock-launcher-linux && chmod +x bodock-launcher-linux/bodock_class && ./bodock-launcher-linux/bodock_class",
                "note": "WSLg가 꺼져 있으면 창이 표시되지 않습니다.",
            },
        ]
    elif target == "windows":
        assets = {
            "launcher": asset("bodock-launcher-windows.zip"),
            "onlineInstaller": asset("BoDock-Install.exe"),
            "standalone": asset("bodock-standalone-windows.zip"),
            "codockInstaller": asset("Codock-Install.exe"),
            "sha256Sums": asset("SHA256SUMS.txt"),
        }
        steps = [
            {
                "title": "온라인 설치(권장)",
                "command": "irm https://install.753210.xyz/install.ps1 | iex",
                "note": "Windows PowerShell 5.1+에서 실행하며 관리자 권한은 필요 없습니다.",
            },
            {
                "title": "또는 온라인 설치 프로그램",
                "command": assets["onlineInstaller"],
                "note": "BoDock-Install.exe를 내려받아 실행합니다.",
            },
            {
                "title": "또는 런처 ZIP 직접 사용",
                "command": assets["launcher"],
                "note": "압축 해제 후 launcher3_app.exe를 실행합니다.",
            },
            {
                "title": "Codock Studio 설치(선택)",
                "command": assets["codockInstaller"],
                "note": "Codock Studio는 Windows/macOS용 모듈 개발 스튜디오입니다.",
            },
        ]
    elif target == "macos":
        assets = {
            "launcher": asset("bodock-launcher-macos.zip"),
            "onlineInstaller": asset("BoDock-Online-Installer-macOS.zip"),
            "sha256Sums": asset("SHA256SUMS.txt"),
        }
        steps = [
            {
                "title": "온라인 설치(권장)",
                "command": "curl -fsSL https://install.753210.xyz/install.sh | bash",
                "note": "install.sh는 macOS 전용입니다. 완료되면 Bo-dock.app이 /Applications 또는 ~/Applications에 설치됩니다.",
            },
            {
                "title": "또는 런처 ZIP 직접 사용",
                "command": assets["launcher"],
                "note": "압축 해제 후 Bo-dock.app을 /Applications 또는 ~/Applications로 옮깁니다.",
            },
            {
                "title": "또는 온라인 설치 프로그램",
                "command": assets["onlineInstaller"],
            },
        ]
    elif target == "android":
        assets = {
            "apk": asset("bodock-launcher-android.apk"),
        }
        steps = [
            {
                "title": "APK 다운로드",
                "command": assets["apk"],
                "note": "Android 브라우저에서 내려받아 설치합니다.",
            },
            {
                "title": "설치 안내 페이지",
                "command": INSTALL_SITE_URL,
                "note": "설치 완료 후 사이트에서 bodock://setup 스킴으로 설정이 앱에 전달됩니다.",
            },
        ]
        if env.get("termux"):
            notes.append("Termux가 감지되었습니다: bodock CLI(status/modules/doctor/install-guide)는 여기서도 동작하지만 GUI 런처는 Android APK를 설치하세요.")
    else:
        raise ValueError(f"Unsupported target: {target}")

    return {
        "ok": True,
        "target": target,
        "detectedTarget": env.get("target"),
        "detected": env,
        "version": local_version,
        "steps": steps,
        "assets": assets,
        "links": links,
        "notes": notes,
    }


def cmd_install_guide(args: argparse.Namespace) -> int:
    env = detect_environment()
    target = args.target if args.target and args.target != "auto" else env["target"]
    repo_root = find_repo_root()
    metadata = read_local_metadata(repo_root)
    local_version = metadata.get("latestVersion") if isinstance(metadata, dict) else None
    payload = build_install_guide(target, env, local_version)

    if args.json:
        print_json(payload)
        return EXIT_OK

    env_text = f"{env['os']} {env['arch']}"
    if env.get("distro"):
        env_text += f", {env['distro']}"
    if env.get("wsl"):
        env_text += ", WSL"
    if env.get("termux"):
        env_text += ", Termux"
    env_text += ", display " + ("yes" if env.get("display") else "no")
    lines = [f"Bodock 설치 안내 — 대상: {target} ({env_text})"]
    if local_version:
        lines.append(f"Latest version (local metadata): v{local_version}")
    lines.append(f"Releases: {payload['links']['releases']}")
    lines.append("")
    for index, step in enumerate(payload["steps"], start=1):
        lines.append(f"{index}. {step['title']}")
        if step.get("command"):
            lines.append(f"   $ {step['command']}")
        if step.get("note"):
            lines.append(f"   - {step['note']}")
    if payload["notes"]:
        lines.append("")
        for note in payload["notes"]:
            lines.append(f"Note: {note}")
    sys.stdout.write("\n".join(lines) + "\n")
    return EXIT_OK


# ---------------------------------------------------------------------------
# Argument parser / entry point
# ---------------------------------------------------------------------------

def add_json_flag(parser: argparse.ArgumentParser) -> None:
    parser.add_argument(
        "--json",
        action="store_true",
        default=argparse.SUPPRESS,
        help="Print machine-readable JSON",
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="bodock",
        description="Bodock Linux CLI — status, version, module catalog, environment doctor, and install guide.",
        epilog=(
            "Exit codes: 0 success, 1 runtime/network failure, 2 usage error. "
            "Every command accepts --json (before or after the command)."
        ),
    )
    parser.add_argument("--version", action="store_true", dest="show_version", help="Same as `bodock version`")
    parser.add_argument("--json", action="store_true", help="Print machine-readable JSON")
    sub = parser.add_subparsers(dest="command", metavar="<command>")

    p_status = sub.add_parser("status", help="Show CLI, installation, local metadata, and module catalog status")
    add_json_flag(p_status)
    p_status.set_defaults(func=cmd_status)

    p_version = sub.add_parser("version", help="Show the latest Bodock release version (GitHub) or local metadata")
    add_json_flag(p_version)
    p_version.add_argument("--local", action="store_true", help="Read only local metadata (hosting/bdo/kernel/version.json)")
    p_version.add_argument("--timeout", type=float, default=None, metavar="SEC", help="Network timeout in seconds")
    p_version.set_defaults(func=cmd_version)

    p_modules = sub.add_parser("modules", help="Inspect the module catalog")
    add_json_flag(p_modules)
    mod_sub = p_modules.add_subparsers(dest="modules_command", metavar="<subcommand>")
    p_modules_list = mod_sub.add_parser("list", help="List modules from the local repository catalog or the remote catalog")
    add_json_flag(p_modules_list)
    p_modules_list.add_argument("--source", choices=("auto", "local", "remote"), default="auto", help="Catalog source (default: auto)")
    p_modules_list.add_argument("--tier", choices=("system", "first", "second", "third"), default=None, help="Filter by module tier")
    p_modules_list.add_argument("--search", default=None, metavar="TEXT", help="Filter by id/name/description/category")
    p_modules_list.add_argument("--timeout", type=float, default=None, metavar="SEC", help="Network timeout in seconds")
    p_modules_list.set_defaults(func=cmd_modules)

    p_doctor = sub.add_parser("doctor", help="Check Linux environment, permissions, tools, and endpoint reachability")
    add_json_flag(p_doctor)
    p_doctor.add_argument("--no-network", action="store_true", help="Skip DNS/HTTP reachability checks")
    p_doctor.add_argument("--strict", action="store_true", help="Return exit code 1 when any warning remains")
    p_doctor.add_argument("--timeout", type=float, default=None, metavar="SEC", help="Network timeout in seconds")
    p_doctor.set_defaults(func=cmd_doctor)

    p_guide = sub.add_parser("install-guide", help="Show installation steps for the detected environment")
    add_json_flag(p_guide)
    p_guide.add_argument(
        "--target",
        choices=("auto", "linux", "wsl", "windows", "macos", "android"),
        default="auto",
        help="Environment to describe (default: auto-detect)",
    )
    p_guide.set_defaults(func=cmd_install_guide)

    return parser


def main(argv: Optional[Sequence[str]] = None) -> int:
    args_list = list(sys.argv[1:] if argv is None else argv)
    if args_list and args_list[0] == "help":
        args_list = ([args_list[1], "--help"] if len(args_list) > 1 else ["--help"])

    parser = build_parser()
    try:
        args = parser.parse_args(args_list)
    except SystemExit as exc:
        return int(exc.code or 0)

    if not getattr(args, "command", None):
        if getattr(args, "show_version", False):
            args.command = "version"
            args.local = False
            args.timeout = None
            args.func = cmd_version
        else:
            parser.print_help()
            return EXIT_USAGE

    if args.command == "modules":
        if getattr(args, "modules_command", None) != "list":
            sys.stderr.write("[bodock] `bodock modules` requires the `list` subcommand (e.g. `bodock modules list`).\n")
            return EXIT_USAGE
        if not hasattr(args, "func"):
            args.func = cmd_modules

    try:
        return int(args.func(args))
    except BrokenPipeError:
        return EXIT_OK
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    sys.exit(main())
