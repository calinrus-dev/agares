# RFC-0001: Architectural Debate & Consensus Record

This document records the core engineering trade-offs resolved before scaffolding Agares v0.1.

## 1. Clean-Room Core vs. Wrapping Chromium / WebKit / Gecko

- **Initial Proposal:** Embed an existing layout or JS engine (Blink/CEF, WebKitGTK, or Gecko) and write only the browser shell and AI panel in Mojo.
- **Critique:** Wrapping Chromium or WebKit inherits decades of C++ pointer-chasing DOM/layout overhead, multi-hundred-megabyte binaries, gigabytes of idle tab RAM, and opaque IPC boundaries that defeat the purpose of a native Mojo data-oriented browser.
- **Consensus:** Build Agares clean-room in **Mojo 1.2 + C11 PAL**, dual-licensed under `MIT OR Apache-2.0`. Start with a verified, end-to-end native pipeline (`URL -> HTTP/TLS -> SIMD HTML5 -> SoA DOM -> SIMD CSS3/Cascade -> Block/Flex Layout -> 64B DisplayList -> SIMD Tile Rasterizer -> SemanticTree + Local AI/MAX`) and add native Vulkan 1.3 windowing and clean-room JS/Wasm in staged milestones (`docs/ROADMAP.md`).

## 2. Standalone Mojo 1.2 Core vs. Hard-Linking Modular MAX

- **Initial Proposal:** Depend directly on Modular `max` (`max-core`, `LicenseRef-Modular-Proprietary`, multi-gigabyte install) inside default `pixi.toml` dependencies.
- **Critique:** Hard-linking `max-core` into the base browser binary breaks `MIT OR Apache-2.0` clean-room distribution, balloons CI install time from seconds to minutes, and blocks CPU-only or lightweight builds.
- **Consensus:** Adopt a **3-tier hybrid AI architecture** (`docs/AI_MAX_ARCHITECTURE.md`):
  - Default `pixi.toml` installs lightweight standalone `mojo >= 1.2,<2.0` + `clang`/`lld`.
  - **Tier 0** runs pure Mojo 1.2 SIMD local inference (`F32` + `Q8_0` block-32 GEMV, RMSNorm, SiLU, Softmax, Attention, Semantic Scorer) directly in-process with zero external dependencies.
  - **Tier 1** exports `kDLCPU` / `kDLCUDA` **DLPack v1.0** tensors zero-copy (CUDA/NVRTC probed via `dlopen` in `pal/aga_max.c`).
  - **Tier 2** integrates with **Modular MAX** (`max serve` OpenAI-compatible HTTP/IPC runtime + optional `[feature.max]` Pixi environment) over `pal/aga_max.c` so full local LLMs/VLMs run on GPU without tainting the core license or build speed.

## 3. SoA Flat DOM vs. Object-Oriented Node Graph

- **Initial Proposal:** Model DOM nodes as heap-allocated structs with `List[Node]` children and `Dict[String, String]` attributes.
- **Critique:** Recursive heap nodes cause severe allocator fragmentation, pointer-chasing cache misses during CSS matching/layout, and stack-overflow vulnerabilities on adversarially nested HTML (`<div>` x 50,000).
- **Consensus:** Store all DOM nodes in flat **Structure-of-Arrays** columns (`DomDocument`) indexed by `Int32` node IDs, intern tag/id/property names to `UInt32` `AtomId`s via FNV-1a (`StringInterner`), store raw text slices inside a single contiguous `text_arena`, and enforce iterative parsing with a hard `MAX_DOM_DEPTH = 256` cap.

## 4. Portable 64-Byte Display List vs. Immediate-Mode Painting

- **Initial Proposal:** Paint boxes directly to pixels during layout traversal.
- **Critique:** Coupling layout to pixel writing prevents tile-parallel rasterization, blocks future Vulkan 1.3 GPU compositing, and complicates scroll/recomposite caching.
- **Consensus:** Emit an immutable flat stream of `64 B` `DisplayCmd` records (`comptime assert size_of[DisplayCmd]() == 64`). In v0.1, the Mojo SIMD tile rasterizer consumes `DisplayList` across the PAL work-stealing pool and outputs a 64B-aligned RGBA8 `BufferRef` (exportable via DLPack v1.0). In v0.2, the Vulkan 1.3 compositor consumes the identical 64B command buffer directly on the GPU.

## 5. Runtime `dlopen` TLS & Accelerators vs. Mandatory Link-Time System Libraries

- **Initial Proposal:** Hard-link `-lssl -lcrypto -lvulkan -lcuda` in `scripts/build.py`.
- **Critique:** Hard-linking GPU or TLS shared libraries causes broken builds on minimal headless CI runners and CPU-only hosts.
- **Consensus:** `pal/aga_net.c` dynamically resolves `libssl.so.3` / `libcrypto.so.3` via `dlopen`, and `pal/aga_max.c` dynamically resolves `libcuda.so.1`, `libnvrtc.so`, and `libvulkan.so.1` via `dlopen`. Everything degrades cleanly with explicit capability reporting in `agares devices`.

## 6. Benchmarking Honesty & Reproducibility

- **Consensus:** Never claim unmeasured speedups over Chrome/Firefox on synthetic cherry-picked demos. Publish exact reproducible workloads (`bench/run_bench.py`, `bench/RESULTS.md`) reporting wall time (median + min/max over `>= 5` runs), throughput (`MB/s`, `MPix/s`, `GFLOP/s`), peak RSS, single-thread (`1T`) vs multi-thread (`MT`), and numerical accuracy (`MAE` vs `Float64` reference for SIMD `Q8_0`/`F32` inference kernels).
