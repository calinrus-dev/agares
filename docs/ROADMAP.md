# Agares Roadmap

Honest milestone plan separating verified v0.1 capabilities from planned browser subsystems.

---

## v0.1 — Clean-Room Data-Oriented Foundation (Shipped)

- [x] Strict unidirectional 6-package standalone Mojo 1.2 DAG (`aga_core`, `aga_net`, `aga_dom`, `aga_css`, `aga_layout`, `aga_ai`) + `aga_browser` native CLI, dual-licensed `MIT OR Apache-2.0`
- [x] Strict C11 PAL (`pal/aga_pal.c`, `pal/aga_net.c`, `pal/aga_max.c`): 64B aligned allocator, atomic-refcounted CoW `BufferRef`, DLPack v1.0 (`kDLCPU`/`kDLCUDA`), persistent hybrid-core atomic work-stealing thread pool, safe `mmap`/buffered file I/O, runtime `dlopen` TLS 1.3 (`libssl`), CUDA/NVRTC + Vulkan 1.3 probes, and Modular MAX HTTP bridge — verified under Clang ASan/UBSan
- [x] `aga_core`: 32-byte SIMD structural scanner, FNV-1a `StringInterner` with pre-seeded HTML/CSS `AtomId`s, WHATWG-aligned `Url` & `Origin` parser/resolver, `Arena64`
- [x] `aga_net`: SIMD HTTP/1.1 header & chunked decoder, zero-copy `NetCache`, `file://` + `http://` + `https://` client with bounded redirects and size caps
- [x] `aga_dom`: 32-byte SIMD HTML5 tokenizer, flat SoA `DomDocument` with hard depth/node guards, and token-budgeted `SemanticTree` projection
- [x] `aga_css`: SIMD CSS3 tokenizer, bucket-indexed selector matcher with packed specificity, UA stylesheet + `<style>` + inline `style` cascade into SoA `ComputedStyleTable`
- [x] `aga_layout`: SoA Block/Inline/Flexbox layout engine, `64 B` `DisplayCmd` list (`comptime assert size_of[DisplayCmd]() == 64`), and multi-threaded Mojo SIMD tile rasterizer (RGBA8 + DLPack v1.0 + PPM export)
- [x] `aga_ai`: In-process Mojo SIMD inference kernels (`F32` + `Q8_0` block-32 GEMV, `RMSNorm`, `SiLU`, `Softmax`, Attention verified against `Float64`), local semantic DOM scorer, DLPack v1.0 export, and Modular MAX serving client (`agares ai`)
- [x] Full verification pipeline: hygiene/layering/FFI gate, C11 ASan/UBSan stress tests, 6 standalone isolation builds, unit suites, CLI e2e tests, adversarial fuzz suite, and reproducible benchmarks (`bench/RESULTS.md`)

---

## v0.2 — Native Wayland/XCB Window, Compressed HTTP & CUDA/NVRTC GPU Compute (Shipped Core / In Progress)

- [x] Zero-header `dlopen` native Wayland (`wl_shm` + `xdg-shell`) + XCB fallback browser window (`pal/aga_window.c`, `agares open`, `0.0%` CPU idle wait via `poll(-1)`, editable URL bar, `<a href>` click navigation, scroll, live telemetry bar, and `Ctrl+K` AI/MAX sidebar)
- [x] Streaming anti-zip-bomb `gzip` / `deflate` / `brotli` / `zstd` HTTP `Content-Encoding` decompression via `dlopen` (`pal/aga_net.c` + `aga_net`)
- [x] Runtime `dlopen` **CUDA Driver + NVRTC JIT** GPU compute (`pal/aga_max.c`, vectorized `float4` GEMV `177.4 GFLOP/s` / `13.40x` vs 20T CPU AVX2 on RTX 3070 Ti with FNV-1a PTX disk cache)
- [ ] Vulkan 1.3 GPU Compositor consuming Agares's exact `64 B` `DisplayCmd` buffer directly (hardware rounded-rect SDF, Kawase backdrop blur, SDF glyph atlas, damage-rect partial recompositing at 120–240 Hz)
- [ ] TrueType/OpenType text shaping & font fallback plus compressed image decoding (`PNG`, `JPEG`, `WebP`, `AVIF` via clean-room BSD libraries)
- [ ] HTTP/2 multiplexed framing (`HPACK` + stream prioritization) and HTTP/3 (QUIC) transport
- [ ] CSS Grid layout, `position: absolute/fixed/sticky`, `z-index` stacking contexts, media queries, and parallel work-stealing style calculation across the PAL pool

---

## v0.3 — Clean-Room JS/Wasm Runtime & Multi-Process Site Isolation

- [ ] Site-isolated renderer processes (`Origin`-keyed process boundary, `memfd` shared display-list rings, Linux `seccomp-bpf` / Landlock sandbox)
- [ ] Clean-room WebAssembly (Wasm) bytecode decoder & tier-1 Mojo/LLVM execution engine
- [ ] Minimal clean-room ECMAScript bytecode VM focused on fast cold start, DOM bindings over flat `Int32` node handles, and Fetch/EventLoop microtasks
- [ ] Persistent SQLite/archive-backed HTTP disk cache, cookie jar with strict `SameSite`/`Partitioned` isolation, and privacy-first tracker blocking driven by Tier-0 `aga_ai`

---

## v0.4 — Full Native MAX Multimodal Engine & Phoenix Media Pipeline

- [ ] Native `window.ai` / WebAI capability API backed by Tier-0 Mojo SIMD (microsecond classifiers/embeddings) and Tier-2 Modular MAX (local GPU LLMs/VLMs with zero-copy `kDLCUDA` viewport vision via DLPack v1.0)
- [ ] Native `<video>` / `<audio>` playback integrating clean-room AV1/H.264/Opus/CMAF streaming pipelines (aligned with Phoenix's `DLPack v1.0` & zero-copy GPU decode architecture)
- [ ] Tabbed native browser chrome rendered directly through Agares's own 64B `DisplayCmd` compositor, omnibox with local semantic history search, and DevTools/Inspector protocol
