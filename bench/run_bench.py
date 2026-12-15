#!/usr/bin/env python3
"""Reproducible benchmark runner comparing Agares native Mojo 1.2 stages and recording bench/RESULTS.md."""

from __future__ import annotations

import html.parser
import json
import os
import platform
import statistics
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BIN = ROOT / "build" / "agares"
BENCH_DIR = ROOT / "bench"


class _CountingHtmlParser(html.parser.HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.elements = 0
        self.text_bytes = 0

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        self.elements += 1

    def handle_data(self, data: str) -> None:
        self.text_bytes += len(data)


def _generate_matching_html(cards: int) -> str:
    parts = [
        "<!DOCTYPE html><html><head><title>Agares Benchmark Document</title><style>"
        "body { background-color: #0b1120; color: #e2e8f0; padding: 24px; }"
        ".header { background-color: #111827; padding: 16px; border-radius: 8px; margin-bottom: 16px; }"
        ".row { display: flex; gap: 16px; margin-bottom: 12px; }"
        ".card { flex-grow: 1; background-color: #1e293b; border: 1px solid #334155; border-radius: 8px; padding: 14px; }"
        ".tag { color: #10b981; font-size: 14px; }"
        "h1 { color: #f8fafc; font-size: 28px; }"
        "h2 { color: #38bdf8; font-size: 18px; }"
        "p { color: #cbd5e1; font-size: 14px; }"
        "</style></head><body>"
        "<header class='header'><h1>Agares Native Mojo 1.2 Benchmark</h1>"
        "<p>Data-oriented SoA DOM, SIMD parsers, Flexbox layout, 64B DisplayList, and local AI.</p></header>"
        "<main>"
    ]
    rows = (cards + 2) // 3
    idx = 0
    for _ in range(rows):
        parts.append("<div class='row'>")
        for _ in range(3):
            if idx >= cards:
                break
            parts.append(
                f"<article class='card' id='card-{idx}'><h2>Subsystem #{idx}</h2>"
                "<p>SIMD structural scanning processes 32 bytes per iteration with SoA cache locality and zero pointer chasing.</p>"
                f"<a class='tag' href='https://agares.dev/module/{idx}'>Inspect module {idx}</a></article>"
            )
            idx += 1
        parts.append("</div>")
    parts.append("</main></body></html>")
    return "".join(parts)


def _bench_python_html_parser(html_str: str, iters: int = 9) -> float:
    # Warmup
    p = _CountingHtmlParser()
    p.feed(html_str)
    samples: list[float] = []
    for _ in range(iters):
        t0 = time.perf_counter_ns()
        parser = _CountingHtmlParser()
        parser.feed(html_str)
        t1 = time.perf_counter_ns()
        samples.append((t1 - t0) / 1000.0)
    return statistics.median(samples)


def main() -> int:
    if not BIN.exists():
        subprocess.run([sys.executable, str(ROOT / "scripts" / "build.py")], cwd=ROOT, check=True)

    cards = 300
    iters = 9
    raw = subprocess.check_output(
        [str(BIN), "bench", "--cards", str(cards), "--viewport", "1280x720", "--iters", str(iters), "--gpu", "--json"],
        cwd=ROOT,
        text=True,
    ).strip()
    data = json.loads(raw)

    dev = json.loads(subprocess.check_output([str(BIN), "devices", "--json"], cwd=ROOT, text=True).strip())

    html_str = _generate_matching_html(cards)
    py_parse_us = _bench_python_html_parser(html_str, iters)
    py_mb_s = (len(html_str.encode("utf-8")) / (1024 * 1024)) / (py_parse_us / 1e6)
    parse_speedup = py_parse_us / data["parse_us"] if data["parse_us"] > 0 else 0.0

    results = {
        "host": {
            "platform": platform.platform(),
            "cpus": os.cpu_count(),
            "gpu_name": dev.get("gpu_name", ""),
            "cuda": dev.get("cuda", False),
            "vulkan": dev.get("vulkan", False),
        },
        "agares": data,
        "python_stdlib_html_parser_us": py_parse_us,
        "python_stdlib_html_parser_mb_s": py_mb_s,
        "html_parse_speedup_vs_python_stdlib": parse_speedup,
    }

    BENCH_DIR.mkdir(parents=True, exist_ok=True)
    (BENCH_DIR / "results.json").write_text(json.dumps(results, indent=2) + "\n", encoding="utf-8")

    gpu_row = ""
    if data.get("gpu_bench_ok"):
        sp = (
            data["gpu_gemv_2048_cpu_us"] / data["gpu_gemv_2048_vram_us"]
            if data["gpu_gemv_2048_vram_us"] > 0
            else 0.0
        )
        gpu_row = (
            f'| **GPU CUDA/NVRTC `F32` GEMV (`4096x4096`, VRAM)** '
            f'| **{data["gpu_gemv_2048_vram_us"]:.1f} us** '
            f'| **{data["gpu_gemv_2048_gflops"]:.1f} GFLOP/s** '
            f'| **{sp:.2f}x** vs {data["threads"]}T CPU AVX2 (`{data["gpu_gemv_2048_cpu_us"]:.1f} us`), `MAE={data["gpu_gemv_2048_mae"]:.2e}` |\n'
        )

    md = f"""# Agares Benchmark Report

Measured locally via `python3 bench/run_bench.py` (median of {iters} warm runs in RAM, zero disk I/O in hot loops).

## Environment

- **Platform:** `{results["host"]["platform"]}`
- **CPU Threads:** `{data["threads"]}`
- **GPU Detected (`dlopen`):** `{dev.get("gpu_name") or "none"}` (CUDA `{dev.get("cuda_sm")}`, Vulkan `{dev.get("vulkan_api")}`)
- **Synthetic Workload:** `{data["cards"]}` Flexbox cards (`{data["html_bytes"]:,}` bytes HTML+CSS, `{data["dom_nodes"]:,}` SoA DOM nodes, `{data["layout_boxes"]:,}` layout boxes, `{data["display_cmds"]:,}` 64B `DisplayCmd`s, viewport `{data["viewport_w"]}x{data["viewport_h"]}`)

## Measured Results

| Stage / Workload | Median Latency | Throughput / Metric | Notes |
| :--- | :---: | :---: | :--- |
| **HTML5 32B SIMD Parse -> SoA DOM** | **{data["parse_us"]:.1f} us** | **{data["parse_mb_s"]:.1f} MB/s** | **{parse_speedup:.1f}x** faster than Python `html.parser` (`{py_parse_us:.1f} us` / `{py_mb_s:.1f} MB/s`) |
| **CSS3 Parse + Bucketed Cascade** | **{data["style_us"]:.1f} us** | `{data["dom_nodes"]:,}` nodes styled | Right-key selector buckets + inheritance |
| **Flex/Block Layout + 64B DisplayList** | **{data["layout_us"]:.1f} us** | `{data["layout_boxes"]:,}` boxes / `{data["display_cmds"]:,}` cmds | Single-pass SoA layout + word wrapping |
| **SemanticTree Extraction (2048 tok budget)** | **{data["semantic_us"]:.1f} us** | AI-ready DOM projection | Strips `<script>`/`<style>`, preserves node handles |
| **SIMD Tile Rasterizer (1T, 1280x720 RGBA8)** | **{data["raster_1t_us"]:.1f} us** | **{data["raster_1t_mpix_s"]:.1f} MPix/s** | 8-wide SIMD span fills + SDF rounded corners + glyphs |
| **SIMD Tile Rasterizer (MT, {data["threads"]}T)** | **{data["raster_mt_us"]:.1f} us** | **{data["raster_mt_mpix_s"]:.1f} MPix/s** | Hybrid-core PAL work-stealing pool (`{data["raster_1t_us"] / data["raster_mt_us"] if data["raster_mt_us"] > 0 else 1.0:.2f}x` MT scaling) |
| **Tier-0 Local AI `F32` GEMV (`512x1024`)** | **{data["ai_f32_gemv_us"]:.1f} us** | **{data["ai_f32_gflops"]:.2f} GFLOP/s** | 8-wide AVX2 FMA + PAL pool (`MAE < 1e-4` vs `Float64`) |
| **Tier-0 Local AI `Q8_0` GEMV (`512x1024`)** | **{data["ai_q8_gemv_us"]:.1f} us** | **{data["ai_q8_gflops"]:.2f} GFLOP/s** | Block-32 `Int8` weights + register dequantization |
{gpu_row}| **Peak Process RSS** | — | **{data["peak_rss_kb"] / 1024.0:.1f} MiB** (`{data["peak_rss_kb"]:,} KiB`) | Entire browser pipeline + rasterizer + AI weights |

Raw JSON recorded in [`bench/results.json`](results.json).
"""
    (BENCH_DIR / "RESULTS.md").write_text(md, encoding="utf-8")
    print(f"PASS bench | wrote bench/results.json and bench/RESULTS.md (parse={data['parse_mb_s']:.1f} MB/s, raster_mt={data['raster_mt_mpix_s']:.1f} MPix/s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
