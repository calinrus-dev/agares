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
| **HTML5 32B SIMD Parse -> SoA DOM** | **573.1 us** | **132.7 MB/s** | **9.1x** faster than Python `html.parser` (`5238.7 us` / `14.5 MB/s`) |
| **CSS3 Parse + Bucketed Cascade** | **1110.7 us** | `2,214` nodes styled | Right-key selector buckets + inheritance |
| **Flex/Block Layout + 64B DisplayList** | **3131.6 us** | `2,207` boxes / `1,805` cmds | Single-pass SoA layout + word wrapping |
| **SemanticTree Extraction (2048 tok budget)** | **135.3 us** | AI-ready DOM projection | Strips `<script>`/`<style>`, preserves node handles |
| **SIMD Tile Rasterizer (1T, 1280x720 RGBA8)** | **1762.8 us** | **522.8 MPix/s** | 8-wide SIMD span fills + SDF rounded corners + glyphs |
| **SIMD Tile Rasterizer (MT, 20T)** | **951.0 us** | **969.1 MPix/s** | Hybrid-core PAL work-stealing pool (`1.85x` MT scaling) |
| **Tier-0 Local AI `F32` GEMV (`512x1024`)** | **61.9 us** | **16.95 GFLOP/s** | 8-wide AVX2 FMA + PAL pool (`MAE < 1e-4` vs `Float64`) |
| **Tier-0 Local AI `Q8_0` GEMV (`512x1024`)** | **53.1 us** | **19.73 GFLOP/s** | Block-32 `Int8` weights + register dequantization |
| **GPU CUDA/NVRTC `F32` GEMV (`4096x4096`, VRAM)** | **189.1 us** | **177.4 GFLOP/s** | **13.40x** vs 20T CPU AVX2 (`2533.8 us`), `MAE=4.28e-06` |
| **Peak Process RSS** | — | **19.6 MiB** (`20,060 KiB`) | Entire browser pipeline + rasterizer + AI weights |

Raw JSON recorded in [`bench/results.json`](results.json).
