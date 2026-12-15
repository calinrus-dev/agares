# Agares Benchmark Report

Measured locally via `python3 bench/run_bench.py` (median of 9 warm runs in RAM, zero disk I/O in hot loops).

## Environment

- **Platform:** `Linux-7.3.8-1-cachyos-x86_64-with-glibc2.44`
- **CPU Threads:** `20`
- **GPU Detected (`dlopen`):** `NVIDIA GeForce RTX 3070 Ti Laptop GPU` (CUDA `8.6`, Vulkan `1.4`)
- **Synthetic Workload:** `300` Flexbox cards (`79,729` bytes HTML+CSS, `2,214` SoA DOM nodes, `2,207` layout boxes, `1,805` 64B `DisplayCmd`s, viewport `1280x720`)

## Measured Results

| Stage / Workload | Median Latency | Throughput / Metric | Notes |
| :--- | :---: | :---: | :--- |
| **HTML5 32B SIMD Parse -> SoA DOM** | **526.8 us** | **144.3 MB/s** | **22.3x** faster than Python `html.parser` (`11769.3 us` / `6.5 MB/s`) |
| **CSS3 Parse + Bucketed Cascade** | **1100.8 us** | `2,214` nodes styled | Right-key selector buckets + inheritance |
| **Flex/Block Layout + 64B DisplayList** | **3435.0 us** | `2,207` boxes / `1,805` cmds | Single-pass SoA layout + word wrapping |
| **SemanticTree Extraction (2048 tok budget)** | **142.0 us** | AI-ready DOM projection | Strips `<script>`/`<style>`, preserves node handles |
| **SIMD Tile Rasterizer (1T, 1280x720 RGBA8)** | **1666.3 us** | **553.1 MPix/s** | 8-wide SIMD span fills + SDF rounded corners + glyphs |
| **SIMD Tile Rasterizer (MT, 20T)** | **815.6 us** | **1129.9 MPix/s** | Hybrid-core PAL work-stealing pool (`2.04x` MT scaling) |
| **Tier-0 Local AI `F32` GEMV (`512x1024`)** | **75.0 us** | **13.98 GFLOP/s** | 8-wide AVX2 FMA + PAL pool (`MAE < 1e-4` vs `Float64`) |
| **Tier-0 Local AI `Q8_0` GEMV (`512x1024`)** | **77.1 us** | **13.61 GFLOP/s** | Block-32 `Int8` weights + register dequantization |
| **Peak Process RSS** | — | **20.1 MiB** (`20,552 KiB`) | Entire browser pipeline + rasterizer + AI weights |

Raw JSON recorded in [`bench/results.json`](results.json).
