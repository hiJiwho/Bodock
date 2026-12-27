#!/usr/bin/env python3
"""Bodock release version-sync & release-gate integrity checker (BDK-R55-04 / B-R54-01).

Canonical version: `packages/bodock_kernel/pubspec.yaml` -> `version: X.Y.Z`.
Canonical build number: `apps/bodock_class/pubspec.yaml` -> `version: X.Y.Z+N`.

Checks performed:
  1. App pubspec.yaml versions (bodock_class / bodock_standalone) = X.Y.Z+N
  2. Both app pubspec.lock files pin bodock_kernel = X.Y.Z
  3. hosting/bdo/kernel/version.json latestVersion/buildNumber/releaseNotes = X.Y.Z/N
  4. hosting/bodock/index.html static fallback badge and CloudDock HTML version text = vX.Y.Z
  5. .github/workflows/build.yml release manifest / tag / title / notes = vX.Y.Z
  6. apps/*/windows/runner/Runner.rc fallback VERSION_AS_NUMBER / VERSION_AS_STRING = X,Y,Z,N
  7. bodock_kernel Dart version constants (kBodockAppVersion / kernelVersion / rootVersion) = X.Y.Z
  8. Release gate integrity: no job required by publish-latest-release sets job-level
     `continue-on-error: true` (GitHub Actions then reports needs.<job>.result == 'success'
     even when the job failed, which defeats the publish gate), and the publish job's
     `if:` requires needs.<job>.result == 'success' for every needed job.

Usage:
  python3 scripts/check_version_sync.py              # check the repository
  python3 scripts/check_version_sync.py --self-test  # positive + negative self-tests
  python3 scripts/check_version_sync.py --root DIR   # check another checkout/copy
"""

from __future__ import annotations

import json
import re
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

KERNEL_PUBSPEC = "packages/bodock_kernel/pubspec.yaml"
APP_PUBSPECS = [
    "apps/bodock_class/pubspec.yaml",
    "apps/bodock_standalone/pubspec.yaml",
]
APP_LOCKS = [
    "apps/bodock_class/pubspec.lock",
    "apps/bodock_standalone/pubspec.lock",
]
VERSION_JSON = "hosting/bdo/kernel/version.json"
LANDING_HTML = "hosting/bodock/index.html"
CLOUDDOCK_HTML = [
    "hosting/clouddock/index.html",
    "hosting/clouddock/connect/index.html",
]
BUILD_YML = ".github/workflows/build.yml"
RUNNER_RCS = [
    "apps/bodock_class/windows/runner/Runner.rc",
    "apps/bodock_standalone/windows/runner/Runner.rc",
]
DART_CONSTANT_FILES = [
    "packages/bodock_kernel/lib/src/runtime/bodock_module_manager.dart",
    "packages/bodock_kernel/lib/src/runtime/bodock_kernel_update_service.dart",
    "packages/bodock_kernel/lib/src/evc/bodock_root_bridge.dart",
    "packages/bodock_kernel/lib/src/runtime/bodock_root_module_manifest.dart",
]

ANCHOR_FILES = [
    KERNEL_PUBSPEC,
    *APP_PUBSPECS,
    *APP_LOCKS,
    VERSION_JSON,
    LANDING_HTML,
    *CLOUDDOCK_HTML,
    BUILD_YML,
    *RUNNER_RCS,
    *DART_CONSTANT_FILES,
]

SEMVER = r"(\d+)\.(\d+)\.(\d+)"
V_TOKEN_RE = re.compile(r"v(\d+\.\d+\.\d+)")


def _read(root: Path, rel: str) -> str:
    return (root / rel).read_text(encoding="utf-8").replace("\r\n", "\n")


def _pubspec_version(text: str) -> str | None:
    m = re.search(r"(?m)^version:\s*(\S+)\s*$", text)
    return m.group(1) if m else None


def _lock_version(text: str, package: str) -> str | None:
    m = re.search(rf"(?m)^  {re.escape(package)}:\n((?:    .*\n)+)", text)
    if not m:
        return None
    block = m.group(1)
    v = re.search(r"version:\s*\"?([^\"\n]+)\"?\s*$", block, re.M)
    return v.group(1).strip() if v else None


def _parse_version(raw: str | None) -> tuple[int, int, int, int | None] | None:
    """Parses X.Y.Z or X.Y.Z+N. Returns (major, minor, patch, build or None)."""
    if not raw:
        return None
    m = re.fullmatch(rf"{SEMVER}(?:\+(\d+))?", raw.strip())
    if not m:
        return None
    return (int(m.group(1)), int(m.group(2)), int(m.group(3)),
            int(m.group(4)) if m.group(4) is not None else None)


def _parse_jobs(text: str) -> dict[str, dict]:
    """Minimal, dependency-free parser for job-level keys of a GitHub Actions YAML."""
    jobs: dict[str, dict] = {}
    lines = text.splitlines()
    in_jobs = False
    current: str | None = None
    collecting_needs_list = False
    for idx, line in enumerate(lines, start=1):
        if not in_jobs:
            if re.match(r"^jobs:\s*$", line):
                in_jobs = True
            continue
        if line and not line.startswith(" "):
            break
        job_match = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
        if job_match:
            current = job_match.group(1)
            jobs[current] = {
                "line": idx,
                "needs": [],
                "continue_on_error": False,
                "if": "",
            }
            collecting_needs_list = False
            continue
        if current is None:
            continue
        if collecting_needs_list:
            item = re.match(r"^      -\s*['\"]?([A-Za-z0-9_-]+)['\"]?\s*$", line)
            if item:
                jobs[current]["needs"].append(item.group(1))
                continue
            collecting_needs_list = False
        if re.match(r"^    [A-Za-z0-9_-]+:", line):
            # A 4-space key is job-level config (steps entries are 6-space lists).
            if re.match(r"^    continue-on-error:\s*true\s*$", line):
                jobs[current]["continue_on_error"] = True
                jobs[current]["continue_on_error_line"] = idx
            needs_inline = re.match(r"^    needs:\s*(.+?)\s*$", line)
            if needs_inline:
                raw = needs_inline.group(1).strip()
                if raw.startswith("["):
                    jobs[current]["needs"] = [
                        x.strip().strip("\"'")
                        for x in raw.strip("[]").split(",")
                        if x.strip()
                    ]
                else:
                    jobs[current]["needs"] = [raw.strip("\"'")]
            elif re.match(r"^    needs:\s*$", line):
                collecting_needs_list = True
            if_match = re.match(r"^    if:\s*(.+?)\s*$", line)
            if if_match:
                jobs[current]["if"] = if_match.group(1)
    return jobs


def check_repo(root: Path) -> tuple[dict | None, list[str], list[str]]:
    errors: list[str] = []
    checks: list[str] = []

    def ok(name: str) -> None:
        checks.append(name)

    def ok_since(name: str, before: int) -> None:
        if len(errors) == before:
            ok(name)

    # ---- 1. Canonical version from kernel pubspec -------------------------
    kernel_raw = _pubspec_version(_read(root, KERNEL_PUBSPEC))
    parsed = _parse_version(kernel_raw)
    if parsed is None or parsed[3] is not None:
        errors.append(
            f"{KERNEL_PUBSPEC}: kernel version must be X.Y.Z, got {kernel_raw!r}"
        )
        return None, errors, checks
    major, minor, patch, _ = parsed
    version = f"{major}.{minor}.{patch}"

    # ---- 2. App pubspec versions + build number ---------------------------
    n_app = len(errors)
    build_numbers: dict[str, int] = {}
    for rel in APP_PUBSPECS:
        raw = _pubspec_version(_read(root, rel))
        app_parsed = _parse_version(raw)
        if app_parsed is None or app_parsed[3] is None:
            errors.append(f"{rel}: app version must be X.Y.Z+N, got {raw!r}")
            continue
        if app_parsed[:3] != (major, minor, patch):
            errors.append(
                f"{rel}: version {raw!r} drifts from kernel version {version!r}"
            )
        build_numbers[rel] = app_parsed[3]
    build_number: int | None = None
    if build_numbers:
        values = set(build_numbers.values())
        if len(values) != 1:
            errors.append(
                f"app build numbers disagree: {build_numbers} (must match)"
            )
        build_number = next(iter(values))
    ok_since(f"app pubspec versions = {version}+{build_number}", n_app)
    expected_full = f"{version}+{build_number if build_number is not None else 0}"

    # ---- 3. App pubspec.lock bodock_kernel pins ---------------------------
    n0 = len(errors)
    for rel in APP_LOCKS:
        lock_v = _lock_version(_read(root, rel), "bodock_kernel")
        if lock_v != version:
            errors.append(
                f"{rel}: bodock_kernel lock version {lock_v!r} != kernel version {version!r}"
            )
    ok_since(f"app pubspec.lock bodock_kernel = {version}", n0)

    # ---- 4. version.json ---------------------------------------------------
    n0 = len(errors)
    try:
        vjson = json.loads(_read(root, VERSION_JSON))
        if str(vjson.get("latestVersion")) != version:
            errors.append(
                f"{VERSION_JSON}: latestVersion {vjson.get('latestVersion')!r} != {version!r}"
            )
        if build_number is not None and vjson.get("buildNumber") != build_number:
            errors.append(
                f"{VERSION_JSON}: buildNumber {vjson.get('buildNumber')!r} != {build_number!r}"
            )
        notes = str(vjson.get("releaseNotes", ""))
        notes_ver = re.match(r"^v?(\d+\.\d+\.\d+)\b", notes.strip())
        if not notes_ver or notes_ver.group(1) != version:
            errors.append(
                f"{VERSION_JSON}: releaseNotes must start with 'v{version}', got {notes[:24]!r}"
            )
    except (ValueError, OSError) as exc:
        errors.append(f"{VERSION_JSON}: unreadable/invalid JSON: {exc}")
    ok_since(f"version.json = {version} (build {build_number})", n0)

    # ---- 5. HTML fallback + CloudDock display versions --------------------
    n0 = len(errors)
    landing = _read(root, LANDING_HTML)
    badge = re.search(r'<span id="bodockLatestVersion">([^<]+)</span>', landing)
    if not badge or badge.group(1).strip() != f"v{version}":
        errors.append(
            f"{LANDING_HTML}: bodockLatestVersion fallback is "
            f"{badge.group(1).strip() if badge else 'missing'!r}, expected 'v{version}'"
        )
    for rel in [LANDING_HTML, *CLOUDDOCK_HTML]:
        tokens = sorted(set(V_TOKEN_RE.findall(_read(root, rel))))
        stale = [t for t in tokens if t != version]
        if stale:
            errors.append(f"{rel}: stale version token(s) {stale}, expected ['{version}']")
    ok_since(f"HTML version text = v{version}", n0)

    # ---- 6. build.yml release constants + release gate integrity ----------
    build_text = _read(root, BUILD_YML)
    n_tokens = len(errors)
    tokens = sorted(set(V_TOKEN_RE.findall(build_text)))
    stale = [t for t in tokens if t != version]
    if stale:
        errors.append(f"{BUILD_YML}: stale release version token(s) {stale}, expected only '{version}'")
    if f'"version": "v{version}"' not in build_text:
        errors.append(f'{BUILD_YML}: release-manifest "version": "v{version}" not found')
    if f"RELEASE_TAG: v{version}" not in build_text:
        errors.append(f"{BUILD_YML}: RELEASE_TAG: v{version} not found")
    ok_since(f"build.yml release constants = v{version}", n_tokens)

    n_gate = len(errors)
    jobs = _parse_jobs(build_text)
    publish = jobs.get("publish-latest-release")
    publish_needs = publish["needs"] if publish else []
    if publish is None:
        errors.append(f"{BUILD_YML}: publish-latest-release job not found")
    elif not publish_needs:
        errors.append(f"{BUILD_YML}: publish-latest-release has no needs list")
    else:
        for dep in publish_needs:
            dep_job = jobs.get(dep)
            if dep_job is None:
                errors.append(f"{BUILD_YML}: publish needs unknown job {dep!r}")
                continue
            if dep_job["continue_on_error"]:
                errors.append(
                    f"{BUILD_YML}: job {dep!r} sets job-level continue-on-error: true "
                    f"(line {dep_job.get('continue_on_error_line')}); GitHub Actions then reports "
                    f"needs.{dep}.result == 'success' even when it failed, which defeats the "
                    f"publish-latest-release gate"
                )
            if f"needs.{dep}.result == 'success'" not in publish["if"]:
                errors.append(
                    f"{BUILD_YML}: publish-latest-release `if:` does not require "
                    f"needs.{dep}.result == 'success'"
                )
        ok_since(
            f"release gate integrity (publish needs {publish_needs}, no job-level continue-on-error)",
            n_gate,
        )

    # ---- 7. Windows Runner.rc fallback versions ---------------------------
    n0 = len(errors)
    expected_number = f"{major},{minor},{patch},{build_number if build_number is not None else 0}"
    expected_string = f"{version}.{build_number if build_number is not None else 0}"
    for rel in RUNNER_RCS:
        rc = _read(root, rel)
        num = re.search(r"(?m)^#define VERSION_AS_NUMBER\s+(\S+)\s*$", rc)
        # Skip the FLUTTER_VERSION_* macro form; locate the literal fallback.
        literals = re.findall(r"(?m)^#define VERSION_AS_NUMBER\s+(\d+,\d+,\d+,\d+)\s*$", rc)
        strings = re.findall(r'(?m)^#define VERSION_AS_STRING\s+"([^"]+)"\s*$', rc)
        if not literals or literals[0] != expected_number:
            errors.append(
                f"{rel}: VERSION_AS_NUMBER fallback {literals[0] if literals else (num.group(1) if num else None)!r} "
                f"!= {expected_number!r}"
            )
        if not strings or strings[0] != expected_string:
            errors.append(
                f"{rel}: VERSION_AS_STRING fallback {strings[0] if strings else None!r} "
                f"!= {expected_string!r}"
            )
    ok_since(f"Runner.rc fallback versions = {expected_number} / \"{expected_string}\"", n0)

    # ---- 8. Kernel Dart version constants ---------------------------------
    n0 = len(errors)
    constant_patterns = [
        ("kBodockAppVersion", re.compile(r"kBodockAppVersion\s*=\s*'([^']+)'")),
        ("kernelVersion", re.compile(r"kernelVersion\s*=\s*'([^']+)'")),
        ("rootVersion", re.compile(r"rootVersion:\s*'([^']+)'")),
    ]
    for rel in DART_CONSTANT_FILES:
        dart = _read(root, rel)
        for name, pattern in constant_patterns:
            for found in pattern.findall(dart):
                if found != version:
                    errors.append(
                        f"{rel}: {name} constant {found!r} != {version!r}"
                    )
    ok_since(f"kernel Dart version constants = {version}", n0)

    info = {
        "version": version,
        "build": build_number,
        "full": expected_full,
    }
    return info, errors, checks


def run_check(root: Path) -> int:
    info, errors, checks = check_repo(root)
    for name in checks:
        print(f"[OK]   {name}")
    for err in errors:
        print(f"[FAIL] {err}")
    if errors:
        print(f"RESULT: FAIL ({len(errors)} error(s))")
        return 1
    version = info["version"] if info else "?"
    print(f"RESULT: PASS — version {version} (build {info['build'] if info else '?'}), {len(checks)} checks")
    return 0


def self_test() -> int:
    major_minor_patch = _pubspec_version(_read(ROOT, KERNEL_PUBSPEC)) or ""
    parsed = _parse_version(major_minor_patch)
    if parsed is None:
        print("[selftest] FAIL: cannot read canonical kernel version")
        return 1
    x, y, z, _ = parsed
    version = f"{x}.{y}.{z}"
    wrong = f"{x}.{y}.{z + 1}"
    app_parsed = _parse_version(_pubspec_version(_read(ROOT, APP_PUBSPECS[0])))
    build_n = app_parsed[3] if app_parsed and app_parsed[3] is not None else 0
    full = f"{version}+{build_n}"
    wrong_full = f"{wrong}+{build_n}"

    with tempfile.TemporaryDirectory(prefix="bodock_version_sync_selftest_") as td:
        root = Path(td)
        for rel in ANCHOR_FILES:
            dst = root / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / rel, dst)
        saved = {rel: (root / rel).read_bytes() for rel in ANCHOR_FILES}

        # Positive case: the real anchor tree must pass.
        _, errs, checks = check_repo(root)
        if errs:
            print("[selftest] FAIL positive: baseline copy reported errors:")
            for e in errs:
                print(f"  - {e}")
            return 1
        print(f"[selftest] PASS positive: baseline copy clean ({len(checks)} checks)")

        def replace_once(rel: str, old: str, new: str) -> None:
            p = root / rel
            text = p.read_text(encoding="utf-8")
            if old not in text:
                raise AssertionError(f"mutation anchor not found in {rel}: {old!r}")
            p.write_text(text.replace(old, new, 1), encoding="utf-8")

        def mutate_lock(rel: str) -> None:
            p = root / rel
            text = p.read_text(encoding="utf-8")
            m = re.search(r"(?m)^  bodock_kernel:\n((?:    .*\n)+)", text)
            assert m, rel
            block = m.group(1)
            mutated = re.sub(r'version:\s*"?[^"\n]+"?', f'version: "{wrong}"', block, count=1)
            p.write_text(text[:m.start(1)] + mutated + text[m.end(1):], encoding="utf-8")

        def mutate_runner_rc(rel: str) -> None:
            p = root / rel
            text = p.read_text(encoding="utf-8")
            pat = re.compile(rf"(?m)^(#define VERSION_AS_NUMBER ){x},{y},{z},{build_n}\s*$")
            assert pat.search(text), rel
            p.write_text(pat.sub(rf"\g<1>{x},{y},{z},{build_n + 1}", text, count=1), encoding="utf-8")

        def mutate_build_continue_on_error(rel: str) -> None:
            p = root / rel
            text = p.read_text(encoding="utf-8")
            m = re.search(r"(?m)^  build-macos:\n", text)
            assert m, rel
            p.write_text(
                text[:m.end()] + "    continue-on-error: true\n" + text[m.end():],
                encoding="utf-8",
            )

        def mutate_build_drop_gate_guard(rel: str) -> None:
            p = root / rel
            text = p.read_text(encoding="utf-8")
            guard = " && needs.build-macos.result == 'success'"
            assert guard in text, rel
            p.write_text(text.replace(guard, "", 1), encoding="utf-8")

        def mutate_dart_constant(rel: str) -> None:
            p = root / rel
            text = p.read_text(encoding="utf-8")
            pat = re.compile(rf"kBodockAppVersion\s*=\s*'{re.escape(version)}'")
            assert pat.search(text), rel
            p.write_text(pat.sub(f"kBodockAppVersion = '{wrong}'", text, count=1), encoding="utf-8")

        cases = [
            ("kernel pubspec drift", KERNEL_PUBSPEC,
             lambda rel: replace_once(rel, f"version: {version}", f"version: {wrong}"),
             "drifts from kernel version"),
            ("app pubspec drift", APP_PUBSPECS[0],
             lambda rel: replace_once(rel, f"version: {full}", f"version: {wrong_full}"),
             APP_PUBSPECS[0]),
            ("app pubspec.lock drift", APP_LOCKS[0], mutate_lock, APP_LOCKS[0]),
            ("version.json drift", VERSION_JSON,
             lambda rel: replace_once(rel, f'"latestVersion": "{version}"', f'"latestVersion": "{wrong}"'),
             VERSION_JSON),
            ("landing fallback drift", LANDING_HTML,
             lambda rel: replace_once(rel, f">v{version}<", f">v{wrong}<"),
             LANDING_HTML),
            ("clouddock html drift", CLOUDDOCK_HTML[0],
             lambda rel: replace_once(rel, f"v{version}", f"v{wrong}"),
             CLOUDDOCK_HTML[0]),
            ("build.yml release tag drift", BUILD_YML,
             lambda rel: replace_once(rel, f"RELEASE_TAG: v{version}", f"RELEASE_TAG: v{wrong}"),
             BUILD_YML),
            ("Runner.rc number fallback drift", RUNNER_RCS[1], mutate_runner_rc, RUNNER_RCS[1]),
            ("kernel Dart constant drift", DART_CONSTANT_FILES[0], mutate_dart_constant, DART_CONSTANT_FILES[0]),
            ("job-level continue-on-error gates publish", BUILD_YML,
             mutate_build_continue_on_error, "continue-on-error"),
            ("publish if: missing needs.<job>.result guard", BUILD_YML,
             mutate_build_drop_gate_guard, "needs.build-macos.result == 'success'"),
        ]

        for name, rel, mutate, expect_kw in cases:
            mutate(rel)
            try:
                _, errs, _ = check_repo(root)
                if any(expect_kw in e for e in errs):
                    print(f"[selftest] PASS negative: {name} -> rejected ({errs[0][:120]})")
                else:
                    print(f"[selftest] FAIL negative: {name} was not rejected as expected (errors={errs})")
                    return 1
            finally:
                for r, data in saved.items():
                    (root / r).write_bytes(data)

    print(f"[selftest] RESULT: PASS — 1 positive + {len(cases)} negative cases")
    return 0


def main(argv: list[str]) -> int:
    if "--self-test" in argv:
        return self_test()
    root = ROOT
    if "--root" in argv:
        idx = argv.index("--root")
        if idx + 1 >= len(argv):
            print("--root requires a directory")
            return 2
        root = Path(argv[idx + 1]).resolve()
    return run_check(root)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
