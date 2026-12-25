#!/usr/bin/env python3
"""Reconcile Bo-dock module registries.

- Removes known ghost modules with no real .BDM artifact.
- Preserves `pending: true` system-tier entries (e.g. `oobe` with webUrl before
  its .BDM bundle is published) even when `sha256` is not yet set.
- Excludes any other entry missing a valid non-empty sha256 digest.
- Deduplicates entries by id (preferring `system` tier when duplicate exists,
  e.g. keeping `timetable` as `system` with `timetable.sys.mod.bodock.753210.xyz`).
- Recomputes `counts` (system/first/second/third) from the actual module list
  for Schema v3 registries (`hosting/bodock/registry.json`,
  `hosting/bodock/store/registry.json`).
"""

from __future__ import annotations

import json
import os
import re
import tempfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

GHOST_IDS = {
    "class-monitor",
    "dday",
    "dictionary",
    "pc-sync",
    "poll",
    "scoreboard",
    "seat-chart",
}

V3_REGISTRIES = [
    ROOT / "hosting/bodock/registry.json",
    ROOT / "hosting/bodock/store/registry.json",
]

SYSMOD_REGISTRY = ROOT / "hosting/bdo/sysmod/registry.json"


def _tier_priority(entry: dict) -> int:
    tier = str(entry.get("tier") or entry.get("layer") or "").lower()
    if tier in ("system", "sys", "sysmod"):
        return 0
    if tier in ("first", "firstmod"):
        return 1
    if tier in ("second", "secondmod"):
        return 2
    return 3


def _is_pending_system(entry: dict) -> bool:
    return entry.get("pending") is True and _tier_priority(entry) == 0


def reconcile_modules(modules: list[dict]) -> tuple[list[dict], list[str]]:
    removed: list[str] = []
    by_id: dict[str, dict] = {}
    order: list[str] = []

    for mod in modules:
        if not isinstance(mod, dict):
            continue
        mod_id = str(mod.get("id") or "").strip()
        sha = str(mod.get("sha256") or "").strip()
        if not mod_id:
            removed.append("(empty id)")
            continue

        if mod_id in GHOST_IDS:
            removed.append(f"{mod_id} (ghost)")
            continue
        if not re.fullmatch(r"[0-9a-fA-F]{64}", sha) and not _is_pending_system(mod):
            removed.append(f"{mod_id} (missing sha256)")
            continue

        if mod_id in by_id:
            prev = by_id[mod_id]
            if _tier_priority(mod) < _tier_priority(prev):
                removed.append(f"{mod_id} (duplicate tier={prev.get('tier')})")
                by_id[mod_id] = mod
            else:
                removed.append(f"{mod_id} (duplicate tier={mod.get('tier')})")
            continue

        by_id[mod_id] = mod
        order.append(mod_id)

    return [by_id[i] for i in order], removed


def compute_counts(modules: list[dict]) -> dict[str, int]:
    c = Counter()
    for mod in modules:
        tier = str(mod.get("tier") or mod.get("layer") or "first").lower()
        if tier in ("system", "sys", "sysmod"):
            c["system"] += 1
        elif tier in ("first", "firstmod"):
            c["first"] += 1
        elif tier in ("second", "secondmod"):
            c["second"] += 1
        elif tier in ("third", "thirdmod"):
            c["third"] += 1
    return {
        "system": c["system"],
        "first": c["first"],
        "second": c["second"],
        "third": c["third"],
    }


def _atomic_write_text(path: Path, content: str) -> None:
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(content)
            fh.flush()
            os.fsync(fh.fileno())
        os.chmod(tmp_name, (path.stat().st_mode & 0o777) if path.exists() else 0o644)
        os.replace(tmp_name, path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def _load_registry(path: Path) -> dict:
    if path.is_symlink():
        raise ValueError(f"Refusing symlinked registry file: {path}")
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or not isinstance(data.get("modules", []), list):
        raise ValueError(f"Invalid registry structure in {path}")
    return data


def main() -> None:
    for path in V3_REGISTRIES:
        data = _load_registry(path)
        cleaned, removed = reconcile_modules(data.get("modules", []))
        data["modules"] = cleaned
        data["counts"] = compute_counts(cleaned)
        _atomic_write_text(
            path,
            json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        )
        print(
            f"[v3] {path.relative_to(ROOT)}: "
            f"{len(cleaned)} modules, counts={data['counts']}, removed={removed}"
        )

    sys_data = _load_registry(SYSMOD_REGISTRY)
    cleaned_sys, removed_sys = reconcile_modules(sys_data.get("modules", []))
    sys_data["modules"] = cleaned_sys
    _atomic_write_text(
        SYSMOD_REGISTRY,
        json.dumps(sys_data, ensure_ascii=False, indent=2) + "\n",
    )
    print(
        f"[sysmod] {SYSMOD_REGISTRY.relative_to(ROOT)}: "
        f"{len(cleaned_sys)} modules, removed={removed_sys}"
    )


if __name__ == "__main__":
    main()
