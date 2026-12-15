#!/usr/bin/env python3
"""Generates the minimalist Agares brand suite (dark/light SVG & PNG marks, seals, GitHub headers)."""

from __future__ import annotations

import math
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRAND = ROOT / "docs" / "brand"
BRAND.mkdir(parents=True, exist_ok=True)

OBSIDIAN = "#0B0C10"
SURFACE_DARK = "#111622"
ALABASTER = "#F8FAFC"
SURFACE_LIGHT = "#FFFFFF"
STEEL = "#64748B"
STEEL_MID = "#CBD5E1"
LIGHT_MID = "#475569"
LIGHT_SHAD = "#94A3B8"
PURE_WHITE = "#F8FAFC"
EMERALD = "#10B981"
CYAN = "#38BDF8"

SANS_FONT = "Adwaita Sans, Fira Sans, Noto Sans, sans-serif"
MONO_FONT = "JetBrainsMonoNL Nerd Font, Fira Code, monospace"


def pts(coords: list[tuple[float, float]]) -> str:
    return " ".join(f"{x:.2f},{y:.2f}" for x, y in coords)


def render_mark(dark: bool = True) -> str:
    c_hero = PURE_WHITE if dark else OBSIDIAN
    c_mid = STEEL_MID if dark else LIGHT_MID
    c_shadow = STEEL if dark else LIGHT_SHAD
    c_accent = EMERALD

    # Architectural A-chevron + speed bridge + compass diamond core
    left_leg = [(120.0, 28.0), (96.0, 28.0), (34.0, 206.0), (66.0, 206.0), (120.0, 56.0)]
    right_leg = [(120.0, 28.0), (144.0, 28.0), (206.0, 206.0), (174.0, 206.0), (120.0, 56.0)]
    inner_arch = [(120.0, 86.0), (146.0, 154.0), (120.0, 140.0), (94.0, 154.0)]
    speed_bar = [(68.0, 152.0), (172.0, 152.0), (182.0, 174.0), (58.0, 174.0)]
    core_gem = [(120.0, 102.0), (132.0, 122.0), (120.0, 134.0), (108.0, 122.0)]

    return "\n".join([
        f'    <polygon points="{pts(right_leg)}" fill="{c_shadow}"/>',
        f'    <polygon points="{pts(speed_bar)}" fill="{c_mid}"/>',
        f'    <polygon points="{pts(left_leg)}" fill="{c_hero}"/>',
        f'    <polygon points="{pts(inner_arch)}" fill="{c_mid}"/>',
        f'    <polygon points="{pts(core_gem)}" fill="{c_accent}"/>',
    ])


def circular_text(
    text: str, cx: float, cy: float, radius: float, step_deg: float, top: bool, size: float, fill: str
) -> str:
    n = len(text)
    span = (n - 1) * step_deg
    dy = size * 0.35
    out: list[str] = []
    for i, ch in enumerate(text):
        if ch == " ":
            continue
        theta = (-90.0 - span * 0.5 + i * step_deg) if top else (90.0 + span * 0.5 - i * step_deg)
        rot = (theta + 90.0) if top else (theta - 90.0)
        rad = math.radians(theta)
        x = cx + radius * math.cos(rad)
        y = cy + radius * math.sin(rad)
        safe = ch.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
        out.append(
            f'<text x="0" y="{dy:.2f}" transform="translate({x:.2f},{y:.2f}) rotate({rot:.2f})" '
            f'fill="{fill}" font-family="{MONO_FONT}" font-size="{size}" font-weight="600" '
            f'text-anchor="middle">{safe}</text>'
        )
    return "\n  ".join(out)


def render_svg_to_png(svg_path: Path, png_path: Path, width: int, height: int) -> None:
    rsvg = shutil.which("rsvg-convert")
    if rsvg:
        subprocess.run([rsvg, "-w", str(width), "-h", str(height), str(svg_path), "-o", str(png_path)], check=True)


def write_marks() -> None:
    for name, dark in (("agares-mark-dark.svg", True), ("agares-mark-light.svg", False)):
        svg = (
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 240" width="512" height="512">\n'
            f'  <g shape-rendering="geometricPrecision">\n{render_mark(dark)}\n  </g>\n</svg>\n'
        )
        (BRAND / name).write_text(svg, encoding="utf-8")


def write_headers() -> None:
    for suffix, dark in (("dark", True), ("light", False)):
        bg0 = "#090D16" if dark else "#F8FAFC"
        bg1 = "#111827" if dark else "#E2E8F0"
        border = "#1E293B" if dark else "#CBD5E1"
        title_fg = PURE_WHITE if dark else OBSIDIAN
        sub_fg = "#94A3B8" if dark else "#475569"
        pill_bg = "#131C2E" if dark else "#FFFFFF"
        pill_bd = "#1E3A34" if dark else "#A7F3D0"
        grid_col = "#1E293B" if dark else "#CBD5E1"

        svg = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 340" width="1280" height="340">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0%" stop-color="{bg0}"/>
      <stop offset="100%" stop-color="{bg1}"/>
    </linearGradient>
    <radialGradient id="glow" cx="22%" cy="50%" r="48%">
      <stop offset="0%" stop-color="{EMERALD}" stop-opacity="0.16"/>
      <stop offset="55%" stop-color="{CYAN}" stop-opacity="0.06"/>
      <stop offset="100%" stop-color="{bg0}" stop-opacity="0"/>
    </radialGradient>
    <pattern id="grid" width="32" height="32" patternUnits="userSpaceOnUse">
      <path d="M 32 0 L 0 0 0 32" fill="none" stroke="{grid_col}" stroke-width="0.7" stroke-opacity="0.35"/>
    </pattern>
  </defs>
  <rect x="0" y="0" width="1280" height="340" rx="20" fill="url(#bg)"/>
  <rect x="0" y="0" width="1280" height="340" rx="20" fill="url(#grid)"/>
  <rect x="0" y="0" width="1280" height="340" rx="20" fill="url(#glow)"/>
  <rect x="1" y="1" width="1278" height="338" rx="19" fill="none" stroke="{border}" stroke-width="2"/>

  <g transform="translate(86, 56) scale(0.95)" shape-rendering="geometricPrecision">
{render_mark(dark)}
  </g>

  <text x="356" y="146" fill="{title_fg}" font-family="{SANS_FONT}" font-size="76" font-weight="800" letter-spacing="6">AGARES</text>
  <text x="360" y="192" fill="{sub_fg}" font-family="{SANS_FONT}" font-size="23" font-weight="500">Clean-Room Data-Oriented Web Browser Engine  |  Mojo 1.2 + C11 PAL + Modular MAX</text>

  <g font-family="{MONO_FONT}" font-size="14" font-weight="600">
    <rect x="360" y="224" width="170" height="34" rx="17" fill="{pill_bg}" stroke="{pill_bd}" stroke-width="1.5"/>
    <text x="445" y="246" fill="{EMERALD}" text-anchor="middle">32B SIMD PARSERS</text>

    <rect x="544" y="224" width="176" height="34" rx="17" fill="{pill_bg}" stroke="{border}" stroke-width="1.5"/>
    <text x="632" y="246" fill="{title_fg}" text-anchor="middle">64B DISPLAY LIST</text>

    <rect x="734" y="224" width="184" height="34" rx="17" fill="{pill_bg}" stroke="{border}" stroke-width="1.5"/>
    <text x="826" y="246" fill="{CYAN}" text-anchor="middle">WAYLAND / XCB PAL</text>

    <rect x="932" y="224" width="214" height="34" rx="17" fill="{pill_bg}" stroke="{pill_bd}" stroke-width="1.5"/>
    <text x="1039" y="246" fill="{EMERALD}" text-anchor="middle">LOCAL AI + MAX + CUDA</text>
  </g>
</svg>
"""
        svg_path = BRAND / f"agares-github-header-{suffix}.svg"
        png_path = BRAND / f"agares-github-header-{suffix}.png"
        svg_path.write_text(svg, encoding="utf-8")
        render_svg_to_png(svg_path, png_path, 1280, 340)


def write_seals() -> None:
    for suffix, dark in (("obsidian", True), ("light", False)):
        bg = OBSIDIAN if dark else ALABASTER
        ring = "#1E293B" if dark else "#CBD5E1"
        txt = "#94A3B8" if dark else "#475569"
        svg = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">
  <circle cx="256" cy="256" r="244" fill="{bg}" stroke="{ring}" stroke-width="4"/>
  <circle cx="256" cy="256" r="228" fill="none" stroke="{EMERALD}" stroke-width="2" stroke-opacity="0.65"/>
  <circle cx="256" cy="256" r="164" fill="none" stroke="{ring}" stroke-width="2"/>
  {circular_text("AGARES WEB ENGINE", 256.0, 256.0, 196.0, 8.2, True, 19.0, txt)}
  {circular_text("MOJO 1.2  C11 PAL  MAX", 256.0, 256.0, 196.0, 6.2, False, 16.0, EMERALD)}
  <circle cx="60" cy="256" r="4" fill="{EMERALD}" fill-opacity="0.7"/>
  <circle cx="452" cy="256" r="4" fill="{EMERALD}" fill-opacity="0.7"/>
  <g transform="translate(136, 136) scale(1.0)" shape-rendering="geometricPrecision">
{render_mark(dark)}
  </g>
</svg>
"""
        svg_path = BRAND / f"agares-seal-{suffix}.svg"
        png_path = BRAND / f"agares-seal-{suffix}.png"
        svg_path.write_text(svg, encoding="utf-8")
        render_svg_to_png(svg_path, png_path, 512, 512)


def main() -> int:
    write_marks()
    write_headers()
    write_seals()
    print("PASS brand | exported SVG & PNG brand assets to docs/brand/")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
