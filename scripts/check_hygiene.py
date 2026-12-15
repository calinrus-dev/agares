#!/usr/bin/env python3
"""Static architecture, layering, FFI boundary, nomenclature, and Markdown link hygiene gate."""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

LAYER_ALLOWED_DEPS: dict[str, frozenset[str]] = {
    "aga_core": frozenset({"aga_core"}),
    "aga_net": frozenset({"aga_core", "aga_net"}),
    "aga_dom": frozenset({"aga_core", "aga_dom"}),
    "aga_css": frozenset({"aga_core", "aga_dom", "aga_css"}),
    "aga_layout": frozenset({"aga_core", "aga_dom", "aga_css", "aga_layout"}),
    "aga_ai": frozenset({"aga_core", "aga_dom", "aga_ai"}),
    "aga_browser": frozenset(
        {"aga_core", "aga_net", "aga_dom", "aga_css", "aga_layout", "aga_ai", "aga_browser"}
    ),
}

HARD_LINE_CAP = 850
SOFT_LINE_WARN = 800

IMPORT_FROM_RE = re.compile(r"^\s*from\s+(\.+[A-Za-z0-9_.]*|[A-Za-z_][A-Za-z0-9_.]*)\s+import\b")
IMPORT_PLAIN_RE = re.compile(r"^\s*import\s+([A-Za-z_][A-Za-z0-9_.]*)")
PYTHON_IMPORT_RE = re.compile(r"(?:^|\s)(?:from|import)\s+(?:std\.)?python\b")
EXTERNAL_CALL_RE = re.compile(r"\bexternal_call\b")
LEGACY_ALIAS_RE = re.compile(r"^\s*alias\s+[A-Za-z_]")
VERSION_SUFFIX_RE = re.compile(r"\b[A-Za-z][A-Za-z0-9]*_(?:v[0-9]+|new|old|legacy)\b")
MD_LINK_RE = re.compile(r"!?\[[^\]]*\]\(([^)]+)\)")


def check_mojo_sources(errors: list[str], warnings: list[str]) -> int:
    src_dir = ROOT / "src"
    if not src_dir.exists():
        return 0
    count = 0
    for path in sorted(src_dir.rglob("*.mojo")):
        count += 1
        rel = path.relative_to(ROOT).as_posix()
        parts = path.relative_to(src_dir).parts
        pkg = parts[0]
        if pkg not in LAYER_ALLOWED_DEPS:
            errors.append(f"{rel}: unknown top-level package '{pkg}'")
            continue

        if VERSION_SUFFIX_RE.search(path.stem):
            errors.append(f"{rel}: forbidden versioned filename suffix")

        text = path.read_text(encoding="utf-8")
        lines = text.splitlines()
        if len(lines) > HARD_LINE_CAP:
            errors.append(f"{rel}: {len(lines)} lines exceeds hard cap ({HARD_LINE_CAP})")
        elif len(lines) > SOFT_LINE_WARN:
            warnings.append(f"{rel}: {len(lines)} lines exceeds soft budget ({SOFT_LINE_WARN})")

        allowed = LAYER_ALLOWED_DEPS[pkg]
        for lineno, line in enumerate(lines, start=1):
            stripped = line.split("#", 1)[0]
            if PYTHON_IMPORT_RE.search(stripped):
                errors.append(f"{rel}:{lineno}: Python interop is forbidden in src/")
            if EXTERNAL_CALL_RE.search(stripped) and rel != "src/aga_core/pal.mojo":
                errors.append(f"{rel}:{lineno}: external_call is only permitted in src/aga_core/pal.mojo")
            if LEGACY_ALIAS_RE.match(stripped):
                errors.append(f"{rel}:{lineno}: legacy 'alias' is forbidden; use 'comptime'")

            m_from = IMPORT_FROM_RE.match(stripped)
            m_imp = IMPORT_PLAIN_RE.match(stripped)
            target = m_from.group(1) if m_from else (m_imp.group(1) if m_imp else None)
            if target and not target.startswith("."):
                top = target.split(".", 1)[0]
                if top in LAYER_ALLOWED_DEPS and top not in allowed:
                    errors.append(
                        f"{rel}:{lineno}: forbidden layer import '{top}' from '{pkg}' "
                        f"(allowed: {sorted(allowed)})"
                    )
    return count


def check_pal_sources(errors: list[str]) -> int:
    pal_dir = ROOT / "pal"
    if not pal_dir.exists():
        return 0
    count = 0
    for path in sorted(pal_dir.glob("*.[ch]")):
        count += 1
        rel = path.relative_to(ROOT).as_posix()
        lines = path.read_text(encoding="utf-8").splitlines()
        if len(lines) > HARD_LINE_CAP:
            errors.append(f"{rel}: {len(lines)} lines exceeds hard cap ({HARD_LINE_CAP})")
    return count


def check_markdown_links(errors: list[str]) -> int:
    md_files = [
        p
        for p in sorted(ROOT.rglob("*.md"))
        if ".pixi" not in p.parts and "build" not in p.parts and "dist" not in p.parts
    ]
    for path in md_files:
        text = path.read_text(encoding="utf-8")
        for m in MD_LINK_RE.finditer(text):
            raw = m.group(1).strip()
            if not raw or raw.startswith(("http://", "https://", "mailto:", "#")):
                continue
            target_part = raw.split("#", 1)[0]
            if not target_part:
                continue
            resolved = (path.parent / target_part).resolve()
            if not resolved.exists():
                errors.append(f"{path.relative_to(ROOT).as_posix()}: broken link '{raw}'")
    return len(md_files)


def main() -> int:
    errors: list[str] = []
    warnings: list[str] = []
    mojo_count = check_mojo_sources(errors, warnings)
    pal_count = check_pal_sources(errors)
    md_count = check_markdown_links(errors)

    for w in warnings:
        print("HYGIENE WARN:", w, file=sys.stderr)
    if errors:
        for err in errors:
            print("HYGIENE ERROR:", err, file=sys.stderr)
        return 1

    print(
        f"PASS hygiene | {mojo_count} Mojo sources, {pal_count} C11 PAL files, "
        f"{md_count} Markdown files checked — 0 violations"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
