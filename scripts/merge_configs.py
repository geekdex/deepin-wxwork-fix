#!/usr/bin/env python3
"""Idempotent merger for Wine user.reg and KDE kwinrulesrc."""

import argparse
import configparser
import re
from pathlib import Path


def parse_reg_blocks(text: str) -> dict[str, list[tuple[str, str]]]:
    """Parse simplified Wine .reg sections into {section: [(key_token, raw_val), ...]}."""
    sections: dict[str, list[tuple[str, str]]] = {}
    current_sec: str | None = None
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line or line.startswith(";") or line.startswith("#"):
            continue
        m = re.match(r"^\[(.+)\]$", line)
        if m:
            current_sec = m.group(1)
            sections.setdefault(current_sec, [])
            continue
        if current_sec is not None and "=" in line:
            k, v = line.split("=", 1)
            sections[current_sec].append((k.strip(), v.strip()))
    return sections


def merge_wine_reg(
    user_reg_path: Path,
    patch_reg_path: Path,
    remove_sections: tuple[str, ...] = (),
) -> None:
    """Merge patch_reg_path into Wine user.reg without clobbering unrelated keys."""
    patch_sections = parse_reg_blocks(patch_reg_path.read_text(encoding="utf-8"))

    if not user_reg_path.exists():
        lines = ["WINE REGISTRY Version 2", ";; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000", ""]
        for sec, kvs in patch_sections.items():
            lines.append(f"[{sec}]")
            for k, v in kvs:
                lines.append(f"{k}={v}")
            lines.append("")
        user_reg_path.write_text("\n".join(lines), encoding="utf-8")
        return

    orig_lines = user_reg_path.read_text(encoding="utf-8", errors="replace").splitlines()
    out_lines: list[str] = []
    seen_sections: set[str] = set()

    current_sec: str | None = None
    skip_current_sec = False
    current_handled_keys: set[str] = set()

    def flush_missing_keys() -> None:
        if current_sec and not skip_current_sec and current_sec in patch_sections:
            for k, v in patch_sections[current_sec]:
                if k not in current_handled_keys:
                    insert_idx = len(out_lines)
                    while insert_idx > 0 and out_lines[insert_idx - 1].strip() == "":
                        insert_idx -= 1
                    out_lines.insert(insert_idx, f"{k}={v}")

    sec_header_re = re.compile(r"^\[([^\]]+)\](?:\s+\d+)?\s*$")
    for line in orig_lines:
        m = sec_header_re.match(line)
        if m:
            flush_missing_keys()
            current_sec = m.group(1)
            skip_current_sec = current_sec in remove_sections
            if skip_current_sec:
                continue
            seen_sections.add(current_sec)
            current_handled_keys = set()
            out_lines.append(line)
            continue

        if skip_current_sec:
            continue

        if current_sec and current_sec in patch_sections and "=" in line and not line.lstrip().startswith((";", "#")):
            k_part = line.split("=", 1)[0].strip()
            replaced = False
            for pk, pv in patch_sections[current_sec]:
                if k_part == pk:
                    out_lines.append(f"{pk}={pv}")
                    current_handled_keys.add(pk)
                    replaced = True
                    break
            if replaced:
                continue

        out_lines.append(line)

    flush_missing_keys()

    for sec, kvs in patch_sections.items():
        if sec not in seen_sections:
            if out_lines and out_lines[-1].strip() != "":
                out_lines.append("")
            out_lines.append(f"[{sec}]")
            for k, v in kvs:
                out_lines.append(f"{k}={v}")

    user_reg_path.write_text("\n".join(out_lines) + "\n", encoding="utf-8")


def merge_kwinrules(kwinrules_path: Path, rule_snippet_path: Path) -> None:
    """Idempotently merge a single KWin rule into ~/.config/kwinrulesrc."""
    snippet_kv: dict[str, str] = {}
    for line in rule_snippet_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            snippet_kv[k.strip()] = v.strip()

    target_desc = snippet_kv.get("Description", "")

    cp = configparser.ConfigParser(interpolation=None)
    cp.optionxform = str
    if kwinrules_path.exists():
        cp.read(kwinrules_path, encoding="utf-8")

    target_sec: str | None = None
    existing_ids: list[str] = []
    for sec in cp.sections():
        if sec == "General":
            continue
        existing_ids.append(sec)
        if target_desc and cp.get(sec, "Description", fallback="") == target_desc:
            target_sec = sec

    if target_sec is None:
        numeric_ids = [int(s) for s in existing_ids if s.isdigit()]
        next_id = str(max(numeric_ids, default=0) + 1)
        target_sec = next_id
        cp.add_section(target_sec)
        existing_ids.append(target_sec)

    for k, v in snippet_kv.items():
        cp.set(target_sec, k, v)

    if not cp.has_section("General"):
        cp.add_section("General")

    rules_list = [r.strip() for r in cp.get("General", "rules", fallback="").split(",") if r.strip()]
    if target_sec not in rules_list:
        rules_list.append(target_sec)
    cp.set("General", "count", str(len(rules_list)))
    cp.set("General", "rules", ",".join(rules_list))

    kwinrules_path.parent.mkdir(parents=True, exist_ok=True)
    with kwinrules_path.open("w", encoding="utf-8") as f:
        cp.write(f, space_around_delimiters=False)


def main() -> None:
    parser = argparse.ArgumentParser(description="Merge Wine user.reg and KWin rules.")
    parser.add_argument("--user-reg", type=Path, required=True)
    parser.add_argument("--patch-reg", type=Path, required=True)
    parser.add_argument("--kwinrules", type=Path, required=True)
    parser.add_argument("--kwin-snippet", type=Path, required=True)
    args = parser.parse_args()

    # Remove previously added AppDefaults overrides that broke ANGLE D3D11/D3D9 in 5.0.16
    stale_sections = (
        "Software\\\\Wine\\\\AppDefaults\\\\WXWorkWeb.exe\\\\Direct3D",
        "Software\\\\Wine\\\\AppDefaults\\\\WXWorkWeb.exe\\\\DllOverrides",
        "Software\\\\Wine\\\\AppDefaults\\\\WeMail.exe\\\\Direct3D",
        "Software\\\\Wine\\\\AppDefaults\\\\WeMail.exe\\\\DllOverrides",
    )
    merge_wine_reg(args.user_reg, args.patch_reg, remove_sections=stale_sections)
    merge_kwinrules(args.kwinrules, args.kwin_snippet)


if __name__ == "__main__":
    main()
