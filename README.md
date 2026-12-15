<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/agares-github-header-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/brand/agares-github-header-light.png" />
    <img src="docs/brand/agares-github-header-dark.png" alt="Agares — Clean-Room Data-Oriented Web Browser Engine in Mojo 1.2 + C11 PAL" width="100%" />
  </picture>
</p>

<p align="center">
  <a href="LICENSE-MIT"><img src="https://img.shields.io/badge/license-MIT%20OR%20Apache--2.0-10B981.svg" alt="License: MIT OR Apache-2.0" /></a>
  <a href="https://github.com/calinrus-dev/agares/actions/workflows/ci.yml"><img src="https://github.com/calinrus-dev/agares/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <img src="https://img.shields.io/badge/Mojo-1.2.0-11141A.svg" alt="Mojo 1.2.0" />
  <img src="https://img.shields.io/badge/PAL-Strict%20C11%20ASan%2FUBSan-11141A.svg" alt="C11 PAL" />
</p>

A clean-room, data-oriented web browser engine written in **Mojo 1.2** with a strict **C11 platform layer** (`pal/`), native **Wayland (`wl_shm`) + XCB** interactive windowing, 32-byte SIMD structural parsers, flat Structure-of-Arrays (SoA) DOM/CSS/Layout, cache-line `64 B` DisplayLists, a multi-threaded SIMD tile rasterizer, runtime-loaded **CUDA/NVRTC GPU compute**, and native local AI inference integrated with **DLPack v1.0** and **Modular MAX**.

Agares completes the standalone Mojo 1.2 + C11 PAL systems trilogy alongside [**Malphas Engine**](https://github.com/calinrus-dev/malphas-engine) (Vulkan 1.3 + Planar ECS) and [**Phoenix**](https://github.com/calinrus-dev/phoenix) (SIMD/GPU multimedia engine), replacing legacy C++ pointer-chasing DOM trees, multi-decade dependency stacks, and cloud-tethered AI bolt-ons with a single typed Mojo codebase.

> [!IMPORTANT]
> **Honest Project Status (v0.2):** Agares ships an end-to-end native browser pipeline (`URL -> HTTP/TLS 1.3 + gzip/br/zstd -> 32B SIMD HTML5 -> SoA DOM -> SIMD CSS3/Cascade -> Block/Flex Layout -> 64B DisplayList -> MT SIMD RGBA8 Rasterizer + Wayland/XCB interactive window -> SemanticTree -> Tier-0 Mojo SIMD + Tier-1 CUDA/NVRTC GPU + Tier-2 Modular MAX Serve`) at **19.6 MiB** peak RSS with zero Blink/Gecko/WebKit/Skia dependencies. Vulkan 1.3 GPU compositing over the same `64 B` `DisplayCmd` buffer, HTTP/2–3, and clean-room JS/Wasm execution remain staged in [`docs/ROADMAP.md`](docs/ROADMAP.md).

---

## Platform & Capability Matrix

Every row marked **Verified** is compiled and tested automatically by [`.github/workflows/ci.yml`](.github/workflows/ci.yml) (`pixi run test`).

| Subsystem | Status | What Works Today | Honest Limitations / Next |
| :--- | :---: | :--- | :--- |
| **Strict C11 PAL (`pal/`)** | **Verified** | 64B aligned allocator, atomic-refcounted CoW `BufferRef`, **DLPack v1.0** (`kDLCPU`/`kDLCUDA`), hybrid-core work-stealing thread pool (`N-1` + caller, recursive-safe), safe `mmap`/buffered file I/O, runtime `dlopen` TLS 1.3 (`libssl`), `gzip`/`deflate`/`br`/`zstd` decoders, CUDA/NVRTC JIT + Vulkan loader probes, Modular MAX HTTP bridge, and zero-header `dlopen` **Wayland (`wl_shm`) + XCB** windowing — `0` warnings under `-Wall -Wextra -Werror`, `0` leaks under Clang ASan/UBSan. | `seccomp-bpf` / Landlock multi-process renderer sandboxing and Windows/macOS native window backends are planned in v0.3. |
| **Interactive Native Shell (`agares open`)** | **Verified** | Native Wayland (`wl_shm` + `xdg-shell`) with automatic XCB fallback, true `0.0%` CPU idle wait (`poll(-1)`), editable URL bar (`Ctrl+L`), Back/Reload, `<a href>` click hit-testing over `LayoutTree`, smooth vertical scroll, live telemetry status bar, and toggleable `Ctrl+K` **AI/MAX sidebar** rendered by Agares's own `64 B` `DisplayList`. | Vulkan 1.3 GPU presentation, multi-tab chrome, and TrueType/HarfBuzz font shaping are next in the roadmap. |
| **6 Standalone Mojo 1.2 Libraries** | **Verified** | Strict unidirectional DAG (`aga_core`, `aga_net`, `aga_dom`, `aga_css`, `aga_layout`, `aga_ai`), isolated `-I` compilation (`pixi run test-standalone`), `mojo precompile --Werror` `.mojoc` packages, and source tarball (`pixi run dist`). | `.mojoc` binaries are pinned to Mojo 1.2.x; use `agares-libs-src-*.tar.gz` across compiler upgrades. |
| **Networking & HTTP/1.1 (`aga_net`)** | **Verified** | 32B SIMD CRLF header parser, overflow-checked `chunked` decoder, streaming anti-zip-bomb `gzip`/`deflate`/`brotli`/`zstd` decompression (`dlopen`), duplicate `Content-Length` smuggling rejection, FNV-1a zero-copy `NetCache`, `file://`/`http://`/`https://` fetch with bounded redirects. | HTTP/2 HPACK and HTTP/3 QUIC transport are planned next. |
| **HTML5 & SoA DOM (`aga_dom`)** | **Verified** | 32B SIMD structural tokenizer (**132.7 MB/s**), flat SoA `DomDocument` indexed by `Int32` with FNV-1a `StringInterner`, hard non-recursive depth/node caps (`MAX_DOM_DEPTH = 256`), and token-budgeted `SemanticTree` extractor (`135.3 us`). | Full WHATWG tree-construction adoption agency and SVG/MathML namespaces are planned. |
| **CSS3 & Cascade (`aga_css`)** | **Verified** | SIMD CSS3 lexer, packed specificity, right-key selector buckets (`#id`, `.class`, `tag`, `*`), descendant/`>` combinators, `#hex`/`rgb()`/`rgba()` colors, `px`/`%`/`em`/`rem`/`vw`/`vh` units, UA defaults, `<style>` + inline `style`, inheritance. | `@media` evaluation, CSS Grid, `position: absolute/fixed`, and pseudo-elements are planned. |
| **Layout & SIMD Rasterizer (`aga_layout`)** | **Verified** | Single-pass SoA Block, Inline word-wrap, and Flexbox (`row`/`column`, `gap`, `flex-grow`, `justify-content`), exact **`64 B` `DisplayCmd`** (`comptime assert size_of[DisplayCmd]() == 64`), multi-threaded 8-wide SIMD tile rasterizer (**969.1 MPix/s** at 720p), SDF rounded corners, embedded 5x7 glyphs, **DLPack v1.0** RGBA8 export & PPM output. | Vulkan 1.3 GPU compositor over the identical `64 B` `DisplayCmd` buffer and SDF/FreeType glyph atlas are next. |
| **Local AI, CUDA/NVRTC & Modular MAX (`aga_ai`)** | **Verified** | Tier-0 in-process Mojo SIMD (`F32` **16.95 GFLOP/s** & `Q8_0` block-32 **19.73 GFLOP/s** GEMV verified vs `Float64`, `RMSNorm`, `SiLU`, `Softmax`, causal Attention, semantic DOM scorer, tracker signal pass), Tier-1 runtime `dlopen` **CUDA/NVRTC `float4` GPU GEMV** (**177.4 GFLOP/s**, **13.40x** vs 20T CPU AVX2 on RTX 3070 Ti, `MAE = 4.28e-6`) + **DLPack v1.0**, and live Tier-2 **Modular MAX Serve** HTTP bridge (`agares ai`). | Full in-process GGUF/MAX graph execution and `window.ai` JS bindings are staged in v0.3–v0.4. |
| **JS / Wasm & Site Isolation** | **Planned** | Not implemented yet. | Clean-room Wasm/ECMAScript VM and site-isolated processes are staged in [`docs/ROADMAP.md`](docs/ROADMAP.md). |

---

## Measured Benchmarks

Measured on an Intel Core i7-12700H (20T) + NVIDIA GeForce RTX 3070 Ti Laptop GPU via `pixi run bench` (median of 9 warm RAM runs on a 300-card Flexbox document: `79,729` bytes HTML+CSS, `2,214` SoA DOM nodes, `2,207` layout boxes, `1,805` 64B `DisplayCmd`s, `1280x720` viewport). Full report and raw JSON in [`bench/RESULTS.md`](bench/RESULTS.md).

| Stage / Workload | Median Latency | Throughput / Metric | Notes |
| :--- | :---: | :---: | :--- |
| **HTML5 32B SIMD Parse -> SoA DOM** | **573.1 us** | **132.7 MB/s** | **9.1x** faster than Python `html.parser` (`5.24 ms` / `14.5 MB/s`) |
| **CSS3 Parse + Bucketed Cascade** | **1,110.7 us** | `2,214` nodes styled | Right-key selector buckets + inheritance |
| **Flex/Block Layout + 64B DisplayList** | **3,131.6 us** | `2,207` boxes / `1,805` cmds | Single-pass SoA layout + deterministic wrapping |
| **SemanticTree Extraction (2048 tok)** | **135.3 us** | AI-ready DOM projection | Strips `<script>`/`<style>`, preserves DOM handles |
| **SIMD Tile Rasterizer (`1T`, 1280x720)** | **1,762.8 us** | **522.8 MPix/s** | 8-wide SIMD span fills + SDF rounded corners + glyphs |
| **SIMD Tile Rasterizer (`20T`, 1280x720)** | **951.0 us** | **969.1 MPix/s** | Hybrid-core PAL work-stealing pool (`1.85x` MT scaling) |
| **Tier-0 Local AI `F32` GEMV (`512x1024`)** | **61.9 us** | **16.95 GFLOP/s** | 8-wide AVX2 FMA + PAL pool (`MAE < 1e-4` vs `Float64`) |
| **Tier-0 Local AI `Q8_0` GEMV (`512x1024`)** | **53.1 us** | **19.73 GFLOP/s** | Block-32 `Int8` weights + register dequantization |
| **GPU CUDA/NVRTC `F32` GEMV (`4096x4096`, VRAM)** | **189.1 us** | **177.4 GFLOP/s** | **13.40x** vs 20T CPU AVX2 (`2,533.8 us`), `MAE = 4.28e-6` |
| **Peak Browser Process RSS (CPU path)** | — | **19.6 MiB** (`20,060 KiB`) | Entire parse + cascade + layout + raster + Tier-0 AI |

---

## Standalone Mojo Packages

Every library compiles and passes tests in strict isolation (`pixi run test-standalone`, 6/6 packages) and precompiles via `mojo precompile --Werror` (`pixi run build-packages`):

| Package | Path | Internal Dependencies | Provides |
| :--- | :--- | :--- | :--- |
| `aga_core` | [`src/aga_core/`](src/aga_core/) | — *(wraps `pal/`)* | Single C11 FFI boundary (`pal.mojo`), `Arena64`, atomic CoW `BufferRef`, DLPack v1.0, 32B SIMD structural scanners, FNV-1a `StringInterner`, WHATWG `Url` & `Origin`, `NativeWindow`. |
| `aga_net` | [`src/aga_net/`](src/aga_net/) | `aga_core` | SIMD HTTP/1.1 header & chunked decoder, `gzip`/`br`/`zstd` streaming decompression, zero-copy `NetCache`, `file://`/`http://`/`https://` fetch client. |
| `aga_dom` | [`src/aga_dom/`](src/aga_dom/) | `aga_core` | 32B SIMD HTML5 tokenizer, non-recursive flat SoA `DomDocument` (`MAX_DOM_DEPTH = 256`), token-budgeted `SemanticTree`. |
| `aga_css` | [`src/aga_css/`](src/aga_css/) | `aga_core`, `aga_dom` | SIMD CSS3 lexer, packed specificity, right-key selector buckets, cascade & inheritance into `ComputedStyleTable`. |
| `aga_layout` | [`src/aga_layout/`](src/aga_layout/) | `aga_core`, `aga_dom`, `aga_css` | SoA Block/Inline/Flexbox layout, exact `64 B` `DisplayCmd` list, multi-threaded SIMD RGBA8 tile rasterizer + DLPack v1.0 & PPM export. |
| `aga_ai` | [`src/aga_ai/`](src/aga_ai/) | `aga_core`, `aga_dom` | Freestanding Mojo SIMD `F32`/`Q8_0` GEMV, CUDA/NVRTC GPU `F32` GEMV, `RMSNorm`, `SiLU`, `Softmax`, Attention, local semantic DOM scorer, tracker signal pass, DLPack v1.0 & Modular MAX Serve client. |
| `aga_browser` | [`src/aga_browser/`](src/aga_browser/) | All packages | Navigation pipeline, interactive Wayland/XCB native browser window (`agares open`), built-in CPU+GPU `bench`, and native CLI `./build/agares`. |

---

## CLI & Interactive Usage

```bash
# Launch the interactive native Wayland/XCB browser window (0.0% idle CPU, Ctrl+L URL, Ctrl+K AI/MAX)
pixi run open
./build/agares open https://example.com

# Discover CPU topology, dlopen TLS 1.3 + gzip/br/zstd codecs, CUDA/NVRTC GPU, Vulkan & Modular MAX Serve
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

# Run reproducible built-in CPU + RTX GPU micro-benchmarks
./build/agares bench --cards 300 --viewport 1280x720 --iters 9 --gpu
```

---

## Quick Start

Requires [Pixi](https://pixi.sh/) (provisions Mojo 1.2, Clang, LLD, LLVM tools, and Python automatically; an opt-in `[feature.max]` environment is declared separately for running Modular MAX without affecting the `MIT OR Apache-2.0` default build):

```bash
pixi install
pixi run test        # All 11 gates: hygiene, C11 ASan/UBSan PAL, 6 standalone builds, unit suites, CLI e2e (HTTP+gzip+MAX mock), 100 adversarial fuzz docs
pixi run build       # Compiles native ./build/agares
pixi run open        # Opens interactive native Wayland/XCB browser window
pixi run dist        # Precompiles 6 .mojoc packages + release tarballs + SHA256SUMS
pixi run bench       # Runs reproducible CPU + CUDA/NVRTC GPU benchmarks and refreshes bench/RESULTS.md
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

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/agares-seal-obsidian.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/brand/agares-seal-light.png" />
    <img src="docs/brand/agares-seal-obsidian.png" alt="Agares Official Architectural Seal" width="128" />
  </picture>
</p>
