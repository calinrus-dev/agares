# Agares

[![License: MIT OR Apache-2.0](https://img.shields.io/badge/license-MIT%20OR%20Apache--2.0-10B981.svg)](LICENSE-MIT)
[![CI](https://github.com/calinrus-dev/agares/actions/workflows/ci.yml/badge.svg)](https://github.com/calinrus-dev/agares/actions/workflows/ci.yml)
![Mojo 1.2.0](https://img.shields.io/badge/Mojo-1.2.0-11141A.svg)
![C11 PAL](https://img.shields.io/badge/PAL-Strict%20C11%20ASan%2FUBSan-11141A.svg)

A clean-room, data-oriented web browser engine written in **Mojo 1.2** with a strict **C11 platform layer** (`pal/`), 32-byte SIMD structural parsers, flat Structure-of-Arrays (SoA) DOM/CSS/Layout, cache-line `64 B` DisplayLists, a multi-threaded SIMD tile rasterizer, and native local AI inference integrated with **DLPack v1.0** and **Modular MAX**.

Agares completes the standalone Mojo 1.2 + C11 PAL engineering trilogy alongside **Malphas Engine** (Vulkan 1.3 + Planar ECS) and **Phoenix** (SIMD/GPU multimedia engine), replacing legacy C++ pointer-chasing DOM trees, multi-decade dependency stacks, and cloud-tethered AI bolt-ons with a single typed Mojo codebase.

> [!IMPORTANT]
> **Honest Project Status (v0.1 Foundation):** Agares v0.1 ships a verified, end-to-end headless & CLI native browser pipeline (`URL -> HTTP/TLS 1.3 -> 32B SIMD HTML5 -> SoA DOM -> SIMD CSS3/Cascade -> Block/Flex Layout -> 64B DisplayList -> MT SIMD RGBA8 Rasterizer + PPM/DLPack v1.0 -> SemanticTree -> Local Mojo SIMD AI & Modular MAX Serve bridge`) with `20.1 MiB` peak RSS and zero legacy browser dependencies. Interactive Wayland/Vulkan 1.3 windowing, HTTP/2-3, and clean-room JS/Wasm execution are staged in [`docs/ROADMAP.md`](docs/ROADMAP.md).

---

## Platform & Capability Matrix

Every row marked **Verified** is compiled and tested automatically by [`.github/workflows/ci.yml`](.github/workflows/ci.yml) (`pixi run test`).

| Subsystem | Status | What Works Today | Honest Limitations / Next |
| :--- | :---: | :--- | :--- |
| **Strict C11 PAL (`pal/`)** | **Verified** | 64B aligned allocator, atomic-refcounted CoW `BufferRef`, **DLPack v1.0** (`kDLCPU`/`kDLCUDA`), hybrid-core work-stealing thread pool (`N-1` + caller, recursive-safe), safe `mmap`/buffered file I/O, runtime `dlopen` TLS 1.3 (`libssl`), CUDA/NVRTC + Vulkan 1.4 loader probes, Modular MAX HTTP bridge — `0` warnings under `-Wall -Wextra -Werror`, `0` leaks under Clang ASan/UBSan. | Live Wayland/XCB window swapchain and `seccomp-bpf` multi-process renderer sandboxing are planned in v0.2–v0.3. |
| **6 Standalone Mojo 1.2 Libraries** | **Verified** | Strict unidirectional DAG (`aga_core`, `aga_net`, `aga_dom`, `aga_css`, `aga_layout`, `aga_ai`), isolated `-I` compilation (`pixi run test-standalone`), `mojo precompile --Werror` `.mojoc` packages, source tarball (`pixi run dist`). | `.mojoc` binaries are tied to Mojo 1.2.x; use the source tarball across compiler upgrades. |
| **Networking & HTTP/1.1 (`aga_net`)** | **Verified** | 32B SIMD CRLF header parser, overflow-checked `Transfer-Encoding: chunked` decoder, duplicate `Content-Length` smuggling rejection, FNV-1a zero-copy `NetCache`, `file://`/`http://`/`https://` fetch with bounded redirects & poll timeouts. | HTTP/2 HPACK, HTTP/3 QUIC, and `gzip`/`brotli`/`zstd` content-decoding are planned in v0.2. |
| **HTML5 & SoA DOM (`aga_dom`)** | **Verified** | 32B SIMD structural tokenizer (`144.3 MB/s`), flat SoA `DomDocument` indexed by `Int32` with FNV-1a `StringInterner`, hard non-recursive depth/node caps (`MAX_DOM_DEPTH = 256`), and token-budgeted `SemanticTree` extractor. | Full WHATWG tree-construction adoption agency and SVG/MathML foreign-content namespaces are planned. |
| **CSS3 & Cascade (`aga_css`)** | **Verified** | SIMD CSS3 lexer, packed specificity, right-key selector buckets (`#id`, `.class`, `tag`, `*`), descendant/`>` combinators, `#hex`/`rgb()`/`rgba()` colors, `px`/`%`/`em`/`rem`/`vw`/`vh` units, UA defaults, `<style>` + inline `style`, inheritance. | `@media` evaluation, CSS Grid, `position: absolute/fixed`, and pseudo-elements are planned in v0.2. |
| **Layout & SIMD Rasterizer (`aga_layout`)** | **Verified** | Single-pass SoA Block, Inline word-wrap, and Flexbox (`row`/`column`, `gap`, `flex-grow`, `justify-content`), exact **`64 B` `DisplayCmd`** (`comptime assert size_of[DisplayCmd]() == 64`), multi-threaded 8-wide SIMD tile rasterizer (**1,129.9 MPix/s** at 720p), SDF rounded corners, embedded 5x7 glyphs, **DLPack v1.0** RGBA8 export & PPM output. | Vulkan 1.3 GPU compositor over the same `64 B` `DisplayCmd` buffer and FreeType/HarfBuzz/SDF font shaping are next in v0.2. |
| **Local AI & Modular MAX (`aga_ai`)** | **Verified** | Tier-0 in-process Mojo SIMD kernels (`F32` & `Q8_0` block-32 GEMV verified against `Float64`, `RMSNorm`, `SiLU`, `Softmax`, causal `Scaled Dot-Product Attention`), deterministic `128-dim` semantic DOM ranker, tracker signal classifier, DLPack v1.0 tensors, and live Tier-2 **Modular MAX Serve** HTTP bridge (`agares ai`). | Full in-process GGUF/MAX graph execution and `window.ai` JS bindings are staged for v0.3–v0.4. |
| **JS / Wasm & Live Windowing** | **Planned** | Not implemented in v0.1. | Staged cleanly in [`docs/ROADMAP.md`](docs/ROADMAP.md) (v0.2 Vulkan/Wayland window, v0.3 Wasm/ECMAScript VM). |

---

## Measured Benchmarks

Measured on an Intel Core i7-12700H (20T) + NVIDIA GeForce RTX 3070 Ti Laptop GPU via `pixi run bench` (median of 9 warm RAM runs on a 300-card Flexbox document: `79,729` bytes HTML+CSS, `2,214` SoA DOM nodes, `2,207` layout boxes, `1,805` 64B `DisplayCmd`s, `1280x720` viewport). Full methodology and raw JSON in [`bench/RESULTS.md`](bench/RESULTS.md).

| Stage / Workload | Median Latency | Throughput / Metric | Notes |
| :--- | :---: | :---: | :--- |
| **HTML5 32B SIMD Parse -> SoA DOM** | **526.8 us** | **144.3 MB/s** | **22.3x** faster than Python `html.parser` (`11.77 ms` / `6.5 MB/s`) |
| **CSS3 Parse + Bucketed Cascade** | **1,100.8 us** | `2,214` nodes styled | Right-key selector buckets + inheritance |
| **Flex/Block Layout + 64B DisplayList** | **3,435.0 us** | `2,207` boxes / `1,805` cmds | Single-pass SoA layout + deterministic wrapping |
| **SemanticTree Extraction (2048 tok)** | **142.0 us** | AI-ready DOM projection | Strips `<script>`/`<style>`, preserves DOM handles |
| **SIMD Tile Rasterizer (`1T`, 1280x720)** | **1,666.3 us** | **553.1 MPix/s** | 8-wide SIMD span fills + SDF rounded corners + glyphs |
| **SIMD Tile Rasterizer (`20T`, 1280x720)** | **815.6 us** | **1,129.9 MPix/s** | Hybrid-core PAL work-stealing pool (`2.04x` MT scaling) |
| **Tier-0 Local AI `F32` GEMV (`512x1024`)** | **75.0 us** | **13.98 GFLOP/s** | 8-wide AVX2 FMA + PAL pool (`MAE < 1e-4` vs `Float64`) |
| **Tier-0 Local AI `Q8_0` GEMV (`512x1024`)** | **77.1 us** | **13.61 GFLOP/s** | Block-32 `Int8` weights + register dequantization |
| **Peak Process RSS** | — | **20.1 MiB** (`20,552 KiB`) | Full parse + cascade + layout + raster + AI weights |

---

## Standalone Mojo Packages

Every library compiles and passes tests in strict isolation (`pixi run test-standalone`, 6/6 packages) and precompiles via `mojo precompile --Werror` (`pixi run build-packages`):

| Package | Path | Internal Dependencies | Provides |
| :--- | :--- | :--- | :--- |
| `aga_core` | [`src/aga_core/`](src/aga_core/) | — *(wraps `pal/`)* | Single C11 FFI boundary (`pal.mojo`), `Arena64`, atomic CoW `BufferRef`, DLPack v1.0, 32B SIMD structural scanners, FNV-1a `StringInterner`, WHATWG `Url` & `Origin`. |
| `aga_net` | [`src/aga_net/`](src/aga_net/) | `aga_core` | SIMD HTTP/1.1 header & chunked decoder, zero-copy `NetCache`, `file://`/`http://`/`https://` fetch client with bounded redirects. |
| `aga_dom` | [`src/aga_dom/`](src/aga_dom/) | `aga_core` | 32B SIMD HTML5 tokenizer, non-recursive flat SoA `DomDocument` (`MAX_DOM_DEPTH = 256`), token-budgeted `SemanticTree`. |
| `aga_css` | [`src/aga_css/`](src/aga_css/) | `aga_core`, `aga_dom` | SIMD CSS3 lexer, packed specificity, right-key selector buckets, cascade & inheritance into `ComputedStyleTable`. |
| `aga_layout` | [`src/aga_layout/`](src/aga_layout/) | `aga_core`, `aga_dom`, `aga_css` | SoA Block/Inline/Flexbox layout, exact `64 B` `DisplayCmd` list, multi-threaded SIMD RGBA8 tile rasterizer + DLPack v1.0 & PPM export. |
| `aga_ai` | [`src/aga_ai/`](src/aga_ai/) | `aga_core`, `aga_dom` | Freestanding Mojo SIMD `F32`/`Q8_0` GEMV, `RMSNorm`, `SiLU`, `Softmax`, Attention, local semantic DOM scorer, tracker signal pass, DLPack v1.0 & Modular MAX Serve client. |
| `aga_browser` | [`src/aga_browser/`](src/aga_browser/) | All packages | Navigation pipeline, microsecond telemetry, built-in `bench`, and native CLI `./build/agares`. |

---

## CLI Usage

```bash
# Discover CPU topology, dlopen TLS 1.3, CUDA/NVRTC GPU, Vulkan loader & Modular MAX Serve
./build/agares devices

# Parse HTML5 into SoA DOM with microsecond stats
./build/agares parse examples/welcome.html --stats

# Compute Block/Flexbox layout and 64-byte DisplayList
./build/agares layout examples/welcome.html --viewport 1280x720 --dump

# Render page end-to-end with the multi-threaded Mojo SIMD tile rasterizer
./build/agares render examples/welcome.html -o build/welcome.ppm --viewport 1280x720

# Extract token-budgeted SemanticTree for AI / agent workflows
./build/agares semantic examples/welcome.html --budget 256

# Run local Tier-0 Mojo SIMD semantic inference (offline) or route to Modular MAX Serve
./build/agares ai examples/welcome.html --query "SIMD parsers 64-byte display list" --offline
./build/agares ai examples/welcome.html --query "Summarize the architecture" --max-url http://127.0.0.1:8000

# Run reproducible built-in micro-benchmarks
./build/agares bench --cards 300 --viewport 1280x720 --iters 9
```

---

## Quick Start

Requires [Pixi](https://pixi.sh/) (provisions Mojo 1.2, Clang, LLD, LLVM tools, and Python automatically; an opt-in `[feature.max]` environment is declared separately for running Modular MAX without affecting the `MIT OR Apache-2.0` default build):

```bash
pixi install
pixi run test        # All 11 gates: hygiene, C11 ASan/UBSan PAL, 6 standalone builds, unit suites, CLI e2e (HTTP + MAX mock), 100 adversarial fuzz docs
pixi run build       # Compiles native ./build/agares
pixi run dist        # Precompiles 6 .mojoc packages + release tarballs + SHA256SUMS
pixi run bench       # Runs reproducible benchmarks and refreshes bench/RESULTS.md
```

---

## Documentation

- [Architecture Overview](docs/ARCHITECTURE.md)
- [RFC-0001: Architectural Debate & Consensus](docs/RFC-0001-CONSENSUS.md)
- [Local AI & Modular MAX Architecture](docs/AI_MAX_ARCHITECTURE.md)
- [Engineering Standards](docs/ENGINEERING_STANDARDS.md)
- [Naming Guide](docs/NAMING_GUIDE.md)
- [Benchmark Report](bench/RESULTS.md)
- [Roadmap](docs/ROADMAP.md)
- [Contributing](CONTRIBUTING.md) & [Security](SECURITY.md)

## License

Dual-licensed under **MIT** ([LICENSE-MIT](LICENSE-MIT)) or **Apache-2.0** ([LICENSE-APACHE](LICENSE-APACHE)), at your option. Clean-room implementation with zero Blink, Gecko, WebKit, or Skia code.
