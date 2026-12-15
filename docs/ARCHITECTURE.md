# Agares Architecture

Agares is a clean-room, data-oriented web browser engine written in **Mojo 1.2** with a strict **C11 platform abstraction layer** (`pal/`). It is the third standalone systems project alongside **Malphas Engine** (Vulkan 1.3 + Planar ECS) and **Phoenix** (SIMD/GPU multimedia engine), applying the same cache-conscious, single-language, zero-bloat architecture to web browsing and local AI execution.

Agares targets four structural bottlenecks of legacy C++ browsers:

1. **Pointer-Chasing AoS Trees:** Legacy DOM, style, and layout engines allocate millions of scattered heap objects with virtual dispatch and reference-count thrashing. Agares stores DOM nodes, computed styles, and layout boxes in flat Structure-of-Arrays (SoA) arenas indexed by dense `Int32` handles, keeping traversal sequential and L1/L2 friendly.
2. **Scalar Byte-at-a-Time Parsing:** Traditional HTML, CSS, and HTTP tokenizers inspect one byte per iteration. Agares uses portable 32-byte Mojo SIMD structural scanning (`aga_core.simd_scan`) to locate delimiters (`<`, `&`, `\r`, `\n`, `:`, `{`, `}`, `;`) in parallel via bitmask trailing-zero extraction.
3. **Multi-Decade Dependency Accumulation:** Instead of pulling tens of millions of lines of legacy C++ libraries (Blink, Skia, ICU monoliths, custom build meta-generators), Agares compiles from a minimal C11 PAL + standalone Mojo packages with runtime `dlopen` discovery for TLS (`libssl`), CUDA/NVRTC, and Vulkan 1.3.
4. **Bolted-On Cloud AI:** Instead of scraping rendered DOM strings through heavy JavaScript extensions, Agares projects its SoA DOM directly into a token-budgeted **Semantic Tree** and runs **in-process Mojo SIMD local inference** (`F32` / `Q8_0`) plus zero-copy **DLPack v1.0** tensor export and **Modular MAX** serving integration.

---

## Module Dependency Graph

Every library compiles and passes tests in strict isolation with only its declared dependencies (`python3 scripts/check_standalone.py`):

```text
pal/ (C11 static archive: aga_pal.c + aga_net.c + aga_max.c)
  |
  v  [Single FFI boundary: src/aga_core/pal.mojo]
+--------------+
|   aga_core   |  Arena64, CoW BufferRef, DLPack v1.0, StringInterner (AtomId),
+--------------+  WHATWG URL + Origin, 32-byte SIMD structural scanner, PAL bridge
   ^     ^     ^           ^
   |     |     |           +-------------------------------------+
   |     |     +----------------------+                          |
   |     +-----------+                |                          |
+----------+   +-----------+   +------------+             +------------+
| aga_net  |   |  aga_dom  |   |  aga_css   |             |   aga_ai   |
+----------+   +-----------+   +------------+             +------------+
 SIMD HTTP/1.1  SIMD HTML5      SIMD CSS3                  Byte/Hash Tok,
 Chunked/HDR,   Tokenizer,      Tokenizer,                 SIMD F32/Q8_0
 LRU Cache,     SoA DomDoc,     Bucketed Selector          GEMV, RMSNorm,
 TLS/File Fetch SemanticTree    Index & Cascade            Attention, MAX
   ^               ^               ^                          ^
   |               +-------+-------+                          |
   |                       |                                  |
   |               +--------------+                           |
   |               |  aga_layout  |  SoA BoxTree (Block/Inline/Flex),
   |               +--------------+  64B DisplayCmd List, SIMD Tile
   |                       ^         Rasterizer (RGBA8 + DLPack + PPM)
   |                       |                                  |
   +---------------+-------+----------------------------------+
                   |
            +-------------+
            | aga_browser |  Navigation Pipeline, Timing Telemetry, Native CLI
            +-------------+  (devices, fetch, parse, layout, render, semantic, ai, bench)
```

---

## Core Subsystems

### 1. Single C11 Platform Boundary (`pal/` -> `src/aga_core/pal.mojo`)

All OS primitives route through a strict C11 static archive (`-std=c11 -Wall -Wextra -Werror`) verified under Clang ASan/UBSan:

- **`pal/aga_pal.c` (Core Runtime):**
  - 64-byte aligned allocator (`aga_alloc_aligned`, `aga_alloc_zeroed`, `aga_free_aligned`).
  - Atomic-refcounted Copy-on-Write buffer blocks (`AgaBufferBlock`) with official **DLPack v1.0** (`AgaDLManagedTensorVersioned`) zero-copy tensor export (`kDLCPU` / `kDLCUDA`).
  - Persistent hybrid-core work-stealing thread pool (`N - 1` background pthreads + caller as worker 0, dynamic `atomic_fetch_add` range claiming, condition-variable parking with `0.0%` idle CPU).
  - Safe zero-copy `mmap(MAP_PRIVATE)` file reader (automatic buffered `read()` fallback for pipes, FIFOs, and empty files) and 4 MiB chunked `write_all` with `EINTR` retry.
  - Monotonic nanosecond clock (`aga_time_ns`), CPU topology (`aga_cpu_count`), and peak RSS telemetry (`aga_peak_rss_kb`).
- **`pal/aga_net.c` (Network & TLS 1.3):**
  - Non-blocking `poll()`-guarded TCP sockets with explicit connect/read timeouts and hard response-size ceilings.
  - Runtime `dlopen` TLS 1.3 transport via system `libssl.so.3` / `libcrypto.so.3` (SNI + default CA verification, zero link-time OpenSSL lock-in on minimal environments).
  - Raw HTTP/1.x request exchange and JSON `POST` transport for local Modular MAX serving.
- **`pal/aga_max.c` (Hardware & MAX Discovery):**
  - Runtime `dlopen` probes for NVIDIA CUDA Driver (`libcuda.so.1`, SM version, VRAM bytes) + NVRTC (`libnvrtc.so`), Vulkan 1.3 loader (`libvulkan.so.1`), and Modular MAX runtime / `MAX_ENDPOINT` serving daemon health checks.

### 2. Core Primitives & SIMD Structural Scanner (`aga_core`)

- **`StringInterner` (`AtomId = UInt32`):** Open-addressed FNV-1a 64-bit string interning table pre-seeded with compile-time HTML5 tag atoms (`ATOM_HTML`, `ATOM_BODY`, `ATOM_DIV`, `ATOM_H1`..`ATOM_H6`, `ATOM_A`, `ATOM_SCRIPT`, `ATOM_STYLE`, etc.) and CSS property atoms (`PROP_DISPLAY`, `PROP_FLEX_DIRECTION`, `PROP_BACKGROUND_COLOR`, etc.). Comparing tags or properties is a single `UInt32` comparison.
- **`simd_scan.mojo`:** 32-byte AVX2/NEON vector scans (`find_next_byte`, `find_any_2`, `find_any_4`, `skip_ascii_ws`, `ascii_tolower_eq`) converting SIMD equality masks into integer bitmasks via `count_trailing_zeros`.
- **`Url` & `Origin` (`url.mojo`):** WHATWG-aligned URL parser (`scheme`, `host`, `port`, `path`, `query`, `fragment`), default-port normalization, relative URL resolution, percent-decoding, and explicit `(scheme, host, port)` origin comparison.

### 3. SIMD Network & HTTP/1.1 Layer (`aga_net`)

- **`http.mojo`:** SIMD CRLF header scanner (`find_crlf`), strict header-count and line-length bounds, chunked transfer-encoding decoder with overflow guards, case-insensitive header lookup, and `Content-Type` / charset parsing.
- **`cache.mojo`:** FNV-1a keyed in-memory response cache backed by refcounted CoW `BufferRef` payloads (zero-copy cache hits).
- **`client.mojo`:** Unified fetch pipeline supporting `file://`, `http://`, and `https://` with bounded redirect following and cache integration.

### 4. SIMD HTML5 Tokenizer, SoA DOM & Semantic Tree (`aga_dom`)

- **`tokenizer.mojo`:** Scans raw HTML buffers 32 bytes at a time to jump directly to `<` and `&`, decodes named and numeric character references safely, handles void elements, comments, DOCTYPE, and rawtext elements (`<script>`, `<style>`).
- **`tree.mojo` (`DomDocument`):** Flat SoA node arena (`kind`, `tag_atom`, `parent`, `first_child`, `last_child`, `next_sibling`, `attr_start`, `attr_len`, `text_off`, `text_len`, `id_atom`, `class_off`, `class_len`, `depth`) plus a contiguous `text_arena` byte buffer and flat `DomAttr` table. Hard caps (`MAX_DOM_DEPTH = 256`, `MAX_DOM_NODES = 1_000_000`) prevent stack overflow and OOM attacks.
- **`semantic.mojo` (`SemanticTree`):** Zero-JS structural projection of the SoA DOM into typed semantic roles (`HEADING`, `LINK`, `BUTTON`, `INPUT`, `PARAGRAPH`, `LIST_ITEM`, `NAV`, `MAIN`, `IMAGE`), stripping `<script>`/`<style>` noise and emitting compact token-budgeted context for `aga_ai` and Modular MAX.

### 5. SIMD CSS3 Parser, Bucketed Selector Index & Cascade (`aga_css`)

- **`tokenizer.mojo` & `stylesheet.mojo`:** SIMD CSS3 lexer and parser extracting selectors (`#id`, `.class`, `tag`, `*`, simple descendant/child chains), specificity packed into `UInt32` (`(id << 20) | (class << 10) | tag`), colors (`#rgb`, `#rrggbb`, `rgb()`, named colors), and lengths (`px`, `%`, `em`, `rem`, `vh`, `vw`). Rules are indexed by rightmost key bucket (`id`, `class`, `tag`, universal) for O(1) candidate lookup instead of O(R) full-stylesheet scans.
- **`cascade.mojo` (`ComputedStyleTable`):** Flat SoA style table parallel to `DomDocument` nodes, combining the built-in UA stylesheet, embedded `<style>` blocks, and inline `style="..."` declarations with inheritance (`color`, `font_size`, `line_height`, `text_align`).

### 6. SoA Box/Flex Layout, 64B Display List & SIMD Tile Rasterizer (`aga_layout`)

- **`box_tree.mojo` (`LayoutTree`):** Single-pass SoA layout engine resolving `display: block`, `inline`, `flex` (`row` and `column`, `gap`, `flex-grow`, `justify-content`, `align-items`), `none`, 4-sided `margin`/`padding`/`border`, percentage/viewport units, and deterministic word-wrapped inline text measurement.
- **`display_list.mojo` (`DisplayCmd` — 64 Bytes):** Packed `64 B` command struct (`comptime assert size_of[DisplayCmd]() == 64`) representing solid rects, rounded SDF rects, borders, text runs, and clip push/pop commands. The layout matches cache-line alignment and mirrors `MalphasUIPrimitive` so a Vulkan 1.3 GPU backend can consume the exact same command buffer without format translation.
- **`rasterizer.mojo`:** Tile-based `RGBA8` software compositor (`BufferRef` 64B-aligned, exportable zero-copy via **DLPack v1.0** `kDLCPU`) using Mojo 1.2 SIMD alpha blending (`width = 8`), analytic rounded-rectangle SDF edges, built-in crisp bitmap glyph renderer, clip stack, multi-threaded tile dispatch via `pal_pool_dispatch`, and PPM output.

### 7. In-Process Local Inference & Modular MAX Integration (`aga_ai`)

Detailed in [`docs/AI_MAX_ARCHITECTURE.md`](AI_MAX_ARCHITECTURE.md):

- **Tier 0 (In-Process Mojo SIMD):** Byte/word tokenizer, deterministic n-gram semantic embedder, SIMD `F32` and `Q8_0` (block-32 symmetric quantized) matrix-vector kernels, `RMSNorm`, `SiLU`, `Softmax`, and Scaled Dot-Product Attention — enabling sub-millisecond on-device page ranking, tracker/ad signal scoring, and semantic search with `0` network round-trips.
- **Tier 1 (Zero-Copy DLPack v1.0):** Exports both `aga_ai` weight/activation tensors and `aga_layout` RGBA8 framebuffers as `DLManagedTensorVersioned` (`kDLCPU` / `kDLCUDA`) for zero-copy handoff to MAX / CUDA / PyTorch.
- **Tier 2 (Modular MAX Serving Bridge):** Sends token-budgeted `SemanticTree` prompts to local `max serve` / MAX Engine endpoints over `pal/aga_max.c` for full-scale local LLM/VLM reasoning on the RTX GPU while keeping the browser core cleanly dual-licensed (`MIT OR Apache-2.0`).

---

## Relation to Malphas Engine and Phoenix

Agares is fully self-contained and has zero build-time coupling to its sibling repositories, while sharing identical architectural contracts across the trilogy:

| Project | Domain | Shared Architectural DNA |
| :--- | :--- | :--- |
| **Malphas Engine** | Vulkan 1.3 Game Engine & Planar ECS | Strict C11 PAL, 64B-aligned SoA, 64B UI/Display primitives, standalone `.mojoc` libraries, `--Werror`, hygiene/ABI gates. |
| **Phoenix** | SIMD/GPU Multimedia & Codecs | Strict C11 PAL, hybrid atomic work-stealing pool, runtime `dlopen` CUDA/NVRTC, per-plane **DLPack v1.0** (`kDLCPU`/`kDLCUDA`). |
| **Agares** | Data-Oriented & AI-Native Browser | Strict C11 PAL, SIMD web parsers, SoA DOM/CSS/Layout/DisplayList, SIMD tile rasterizer, in-process Mojo SIMD AI + **Modular MAX** bridge. |
