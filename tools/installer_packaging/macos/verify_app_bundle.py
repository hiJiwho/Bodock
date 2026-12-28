#!/usr/bin/env python3
"""Validate a macOS .app bundle (directory) or its zip archive for Bo-dock / Codock Studio.

Usage:
    python3 verify_app_bundle.py <Bo-dock.app | Bo-dock.zip> --app bodock --version 0.9.8
    python3 verify_app_bundle.py <Codock Studio.app | Codock.zip> --app codock --version 0.9.8

Exit code 0 = all checks pass, 1 = at least one failure (details printed).
"""
from __future__ import annotations

import argparse
import json
import plistlib
import stat
import sys
import zipfile
from pathlib import Path

EXPECTED = {
    "bodock": {
        "bundle_name": "Bo-dock.app",
        "bundle_id": "com.launcher3.launcher3App",
        "executable": "Bo-dock",
        "icon": "AppIcon.icns",
        "url_schemes": {"bodock", "boardest"},
        "min_symlinks": 1,
    },
    "codock": {
        "bundle_name": "Codock Studio.app",
        "bundle_id": "com.bodock.codock",
        "executable": "Codock Studio",
        "icon": None,
        "url_schemes": set(),
        "min_symlinks": 0,
    },
}


def norm_version(v: str) -> str:
    v = v.strip().lstrip("vV")
    parts = v.replace("-", ".").replace("+", ".").split(".")
    while len(parts) < 3:
        parts.append("0")
    return ".".join(parts[:3])


def load_from_dir(path: Path):
    bundle = path if path.suffix == ".app" else next(path.glob("*.app"))
    plist = plistlib.loads((bundle / "Contents" / "Info.plist").read_bytes())
    names = []
    modes = {}
    links = 0
    for p in bundle.rglob("*"):
        rel = p.relative_to(bundle).as_posix()
        names.append(rel)
        st = p.lstat()
        modes[rel] = st.st_mode
        if stat.S_ISLNK(st.st_mode):
            links += 1
    return bundle.name, plist, names, modes, links


def load_from_zip(path: Path):
    zf = zipfile.ZipFile(path)
    names = zf.namelist()
    top = next(n for n in names if n.endswith(".app/"))
    bundle = top.rstrip("/")
    plist_name = f"{bundle}/Contents/Info.plist"
    plist = plistlib.loads(zf.read(plist_name))
    modes = {}
    links = 0
    for info in zf.infolist():
        mode = info.external_attr >> 16
        modes[info.filename] = mode
        if stat.S_ISLNK(mode):
            links += 1
    return bundle.split("/")[0], plist, names, modes, links


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("path")
    ap.add_argument("--app", choices=sorted(EXPECTED), required=True)
    ap.add_argument("--version", required=True)
    args = ap.parse_args()

    p = Path(args.path)
    if not p.exists():
        print(f"ERROR: path not found: {p}", file=sys.stderr)
        return 2

    if p.is_dir():
        bundle, plist, names, modes, links = load_from_dir(p)
    else:
        bundle, plist, names, modes, links = load_from_zip(p)

    exp = EXPECTED[args.app]
    failures: list[str] = []
    checks: dict[str, object] = {}

    if bundle != exp["bundle_name"]:
        failures.append(f"bundle name {bundle!r} != {exp['bundle_name']!r}")
    checks["bundle"] = bundle

    if plist.get("CFBundleIdentifier") != exp["bundle_id"]:
        failures.append(f"CFBundleIdentifier {plist.get('CFBundleIdentifier')!r} != {exp['bundle_id']!r}")
    if plist.get("CFBundleExecutable") != exp["executable"]:
        failures.append(f"CFBundleExecutable {plist.get('CFBundleExecutable')!r} != {exp['executable']!r}")
    got_ver = plist.get("CFBundleShortVersionString", "")
    if norm_version(got_ver) != norm_version(args.version):
        failures.append(f"CFBundleShortVersionString {got_ver!r} != {args.version!r}")

    exe_rel = f"{bundle}/Contents/MacOS/{exp['executable']}"
    if exe_rel not in names:
        failures.append(f"main executable missing: {exe_rel}")
    else:
        mode = modes.get(exe_rel, 0) & 0o777
        if not (mode & 0o111):
            failures.append(f"main executable not executable (mode {oct(mode)}): {exe_rel}")

    if exp["icon"]:
        icon_rel = f"{bundle}/Contents/Resources/{exp['icon']}"
        if icon_rel not in names:
            failures.append(f"icon missing: {icon_rel}")

    schemes = set(plist.get("CFBundleURLTypes", [{}])[0].get("CFBundleURLSchemes", [])) if plist.get("CFBundleURLTypes") else set()
    for s in exp["url_schemes"]:
        if s not in schemes:
            failures.append(f"CFBundleURLSchemes missing {s!r}")

    if links < exp["min_symlinks"]:
        failures.append(f"framework symlinks lost (found {links}, need >= {exp['min_symlinks']}) — repack with ditto/zip -y")

    checks.update(
        version=got_ver,
        min_os=plist.get("LSMinimumSystemVersion"),
        symlinks=links,
        entries=len(names),
        executable_mode=oct(modes.get(exe_rel, 0) & 0o777) if exe_rel in modes else None,
    )

    print(json.dumps({"ok": not failures, "app": args.app, "checks": checks, "failures": failures}, ensure_ascii=False, indent=2))
    return 0 if not failures else 1


if __name__ == "__main__":
    raise SystemExit(main())
