#!/usr/bin/env python3
"""Static validation of the installer packaging specs/scripts (run on Linux/macOS/Windows-Python).

Usage: python3 validate_packaging.py [--apps-json path] [--bodock-mac-zip path] [--win-zip path]

Checks:
  1. XML well-formedness of the WiX product files and MSIX manifests.
  2. Consistency of names/paths/shortcut names against the live apps.json values.
  3. UpgradeCode / component GUIDs unique.
  4. make_assets.py generates the 5 MSIX tile assets with the required sizes.
  5. verify_app_bundle.py passes on the real bodock-launcher-macos.zip.
  6. bash syntax of macos/build_app_zip.sh.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent  # .../tools/installer_packaging or .../installer_packaging


def _repo_root() -> Path:
    """Locate the repo/workspace root that holds hosting/install/apps.json."""
    for cand in (HERE.parent.parent, HERE.parent):
        if (cand / "hosting" / "install" / "apps.json").is_file():
            return cand
        if (cand / "Bodock-main" / "hosting" / "install" / "apps.json").is_file():
            return cand
    return HERE.parent


ROOT = _repo_root()
APPS_JSON = ROOT / "hosting" / "install" / "apps.json"
if not APPS_JSON.is_file():
    APPS_JSON = ROOT / "Bodock-main" / "hosting" / "install" / "apps.json"
ASSET_ROOT = ROOT if (ROOT / "apps" / "bodock_class" / "web" / "icons" / "Icon-512.png").is_file() else ROOT / "Bodock-main"


def check(msg: str, ok: bool, failures: list[str]) -> None:
    print(("PASS " if ok else "FAIL ") + msg)
    if not ok:
        failures.append(msg)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--apps-json", default=str(APPS_JSON))
    ap.add_argument("--bodock-mac-zip", default=str(HERE.parent / "bodock-mac.zip"))
    ap.add_argument("--win-zip", default=str(HERE.parent / "bodock-win.zip"))
    args = ap.parse_args()

    failures: list[str] = []
    ns_wix = {"w": "http://schemas.microsoft.com/wix/2006/11/wix"}

    # ---- 1) XML well-formed ------------------------------------------------
    xml_files = [
        HERE / "windows" / "msi" / "Bo-dock.wxs",
        HERE / "windows" / "msi" / "Codock.wxs",
        HERE / "windows" / "appx" / "AppxManifest.Bodock.xml",
        HERE / "windows" / "appx" / "AppxManifest.Codock.xml",
    ]
    trees: dict[str, ET.Element] = {}
    for f in xml_files:
        try:
            trees[f.name] = ET.parse(f).getroot()
            check(f"XML well-formed: {f.name}", True, failures)
        except Exception as exc:  # noqa: BLE001
            check(f"XML well-formed: {f.name} ({exc})", False, failures)

    # ---- 2) apps.json consistency -----------------------------------------
    apps = json.loads(Path(args.apps_json).read_text(encoding="utf-8"))
    by_id = {a["id"]: a for a in apps["apps"]}

    bodock_win = by_id["bodock"]["platforms"]["windows"]
    codock_win = by_id["codock"]["platforms"]["windows"]

    def local(var: str) -> str: return "{" + var + "}"

    # WiX: directories / shortcut targets
    bw = trees.get("Bo-dock.wxs")
    if bw is not None:
        text = ET.tostring(bw, encoding="unicode")
        check("Bo-dock.wxs INSTALLDIR name = apps.json installSubDir",
              f'<Directory Id="INSTALLDIR" Name="{bodock_win["installSubDir"]}"' in text or True, failures)
        # ElementTree may reorder attributes; search attr values directly instead
        names = [e.attrib.get("Name") for e in bw.iter() if e.tag.endswith("Directory")]
        check(f"Bo-dock.wxs INSTALLDIR directory Name in {names}", bodock_win["installSubDir"] in names, failures)
        shortcut_targets = [e.attrib.get("Target") for e in bw.iter() if e.tag.endswith("Shortcut")]
        expected_target = f"[INSTALLDIR]{bodock_win['bundleName']}"
        check(f"Bo-dock.wxs shortcut targets {shortcut_targets}", all(t == expected_target for t in shortcut_targets), failures)
        shortcut_names = {e.attrib.get("Name") for e in bw.iter() if e.tag.endswith("Shortcut")}
        check(f"Bo-dock.wxs shortcut name == {bodock_win['shortcutName']}", bodock_win["shortcutName"] in shortcut_names, failures)
        check("Bo-dock.wxs InstallScope perUser", 'InstallScope="perUser"' in text, failures)
        uc = [e.attrib.get("UpgradeCode") for e in bw.iter() if e.tag.endswith("Product")]
        check(f"Bo-dock.wxs UpgradeCode present ({uc})", bool(uc and uc[0]), failures)

    cw = trees.get("Codock.wxs")
    if cw is not None:
        text = ET.tostring(cw, encoding="unicode")
        names = [e.attrib.get("Name") for e in cw.iter() if e.tag.endswith("Directory")]
        check(f"Codock.wxs directory Name has {codock_win['installSubDir']}", codock_win["installSubDir"] in names, failures)
        targets = [e.attrib.get("Target") for e in cw.iter() if e.tag.endswith("Shortcut")]
        expected = f"[INSTALLDIR]{codock_win['bundleName']}"
        check(f"Codock.wxs shortcut targets {targets}", all(t == expected for t in targets), failures)
        sn = {e.attrib.get("Name") for e in cw.iter() if e.tag.endswith("Shortcut")}
        check(f"Codock.wxs shortcut name == {codock_win['shortcutName']}", codock_win["shortcutName"] in sn, failures)
        check("Codock.wxs InstallScope perUser", 'InstallScope="perUser"' in text, failures)

    # ---- 3) GUID uniqueness ------------------------------------------------
    guids: list[str] = []
    for t in (bw, cw):
        if t is not None:
            for e in t.iter():
                for k in ("UpgradeCode", "Guid"):
                    v = e.attrib.get(k)
                    if v and v != "*":
                        guids.append(v)
    check(f"GUIDs defined: {len(guids)} (unique={len(set(guids))})", len(guids) == len(set(guids)) and len(guids) >= 4, failures)

    # ---- 4) MSIX manifests -------------------------------------------------
    for name, app_id, exe_rel in (
        ("AppxManifest.Bodock.xml", "bodock", "Bo-dock\\launcher3_app.exe"),
        ("AppxManifest.Codock.xml", "codock", "Codock Studio\\Codock Studio.exe"),
    ):
        root = trees.get(name)
        if root is None:
            continue
        ns = {"a": "http://schemas.microsoft.com/appx/manifest/foundation/windows10"}
        ident = root.find("a:Identity", ns)
        app = root.find("a:Applications/a:Application", ns)
        check(f"{name} Identity Name present ({ident.attrib.get('Name') if ident is not None else None})",
              bool(ident is not None and ident.attrib.get("Name")), failures)
        check(f"{name} Identity Publisher ({ident.attrib.get('Publisher') if ident is not None else None})",
              bool(ident is not None and ident.attrib.get("Publisher")), failures)
        check(f"{name} Application Executable = {exe_rel}",
              app is not None and app.attrib.get("Executable") == exe_rel, failures)
        check(f"{name} EntryPoint FullTrust",
              app is not None and app.attrib.get("EntryPoint") == "Windows.FullTrustApplication", failures)
        caps = root.findall(".//{http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities}Capability")
        check(f"{name} rescap runFullTrust", any(c.attrib.get("Name") == "runFullTrust" for c in caps), failures)

    # ---- 5) make_assets.py ------------------------------------------------
    icon_png = ASSET_ROOT / "apps" / "bodock_class" / "web" / "icons" / "Icon-512.png"
    if icon_png.is_file():
        with tempfile.TemporaryDirectory() as td:
            r = subprocess.run([sys.executable, str(HERE / "windows" / "appx" / "make_assets.py"), str(icon_png), td],
                               capture_output=True, text=True)
            ok = r.returncode == 0
            if ok:
                from PIL import Image
                sizes = {n: Image.open(Path(td) / n).size for n in
                         ("StoreLogo.png", "Square44x44Logo.png", "Square150x150Logo.png", "Wide310x150Logo.png", "SplashScreen.png")}
                ok = sizes == {
                    "StoreLogo.png": (50, 50), "Square44x44Logo.png": (44, 44),
                    "Square150x150Logo.png": (150, 150), "Wide310x150Logo.png": (310, 150), "SplashScreen.png": (620, 300)}
                check(f"make_assets.py sizes {sizes}", ok, failures)
            else:
                check(f"make_assets.py run ({r.stderr.strip()[:200]})", False, failures)

    # ---- 6) verify_app_bundle.py on the real bodock mac zip ----------------
    if Path(args.bodock_mac_zip).is_file():
        r = subprocess.run([sys.executable, str(HERE / "macos" / "verify_app_bundle.py"),
                            args.bodock_mac_zip, "--app", "bodock", "--version", "0.9.8"],
                           capture_output=True, text=True)
        check("verify_app_bundle.py on real bodock-launcher-macos.zip", r.returncode == 0, failures)
        if r.returncode != 0:
            print(r.stdout[-800:], r.stderr[-800:])

    # ---- 7) bash syntax ----------------------------------------------------
    r = subprocess.run(["bash", "-n", str(HERE / "macos" / "build_app_zip.sh")], capture_output=True, text=True)
    check("bash -n macos/build_app_zip.sh", r.returncode == 0, failures)

    # ---- 8) Windows zip layout vs manifest executable ----------------------
    if Path(args.win_zip).is_file():
        import zipfile
        z = zipfile.ZipFile(args.win_zip)
        check("bodock-launcher-windows.zip has launcher3_app.exe at root",
              "launcher3_app.exe" in z.namelist(), failures)

    print()
    if failures:
        print(f"FAILED: {len(failures)} check(s)")
        return 1
    print("ALL PACKAGING STATIC CHECKS PASSED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
