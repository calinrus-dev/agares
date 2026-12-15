# Agent Guidelines (`AGENTS.md`)

Rules for AI coding agents and automated contributors working in `agares`:

1. **Maintainer Mindset (Zero Bloat):**
   - Keep code, identifiers, comments, and documentation in concise technical English.
   - Follow [`docs/NAMING_GUIDE.md`](docs/NAMING_GUIDE.md): canonical prefixes (`aga_`, `Aga`, `AGA_`), descriptive module names, no opaque abbreviations (`Mgr`, `Util`, `Helper`), and no hype prose.
   - Touch only what is needed. Never add speculative abstractions, dead code, or stubbed modules claiming unimplemented features.
   - Never add internal version suffixes (`*_v1`, `*_v2`, `*_new`, `*_old`) to modules or identifiers. Replace code in place.

2. **Hard Architectural Invariants (Never Violate):**
   - **Clean-Room Dual License (`MIT OR Apache-2.0`):** Never copy or link GPL/LGPL browser engines (Blink, Gecko, WebKit, Chromium `//base`, Skia). Runtime detection of external system libraries (`libssl`, `libcuda`, `libnvrtc`, `libvulkan`) and Modular MAX endpoints stays dynamically loaded (`dlopen`) or out-of-process over HTTP/IPC so the core remains portable and cleanly licensed.
   - **Single FFI Boundary (`aga_core.pal`):** Only `src/aga_core/pal.mojo` may declare C FFI `external_call` bindings to `pal/`. Upper packages (`aga_net`, `aga_dom`, `aga_css`, `aga_layout`, `aga_ai`, `aga_browser`) must remain pure Mojo with zero direct C FFI or Python interop.
   - **Strict Unidirectional Package DAG:**
     - `aga_core`: 0 internal dependencies (wraps `pal/`)
     - `aga_net`: `aga_core` only
     - `aga_dom`: `aga_core` only
     - `aga_css`: `aga_core`, `aga_dom`
     - `aga_layout`: `aga_core`, `aga_dom`, `aga_css`
     - `aga_ai`: `aga_core`, `aga_dom`
     - `aga_browser`: `aga_core`, `aga_net`, `aga_dom`, `aga_css`, `aga_layout`, `aga_ai`
     Every standalone package (`aga_core` through `aga_ai`) must pass `python3 scripts/check_standalone.py`.
   - **Data-Oriented SoA & Alignment Contracts:**
     - DOM nodes, computed styles, and layout boxes use flat Structure-of-Arrays arenas indexed by `Int32` handles — never recursive heap-allocated node objects or virtual dispatch trees.
     - `DisplayCmd` is exactly `64 B` (`comptime assert size_of[DisplayCmd]() == 64`), matching cache lines and future GPU upload rings.
     - Framebuffers, arenas, and DLPack buffers are 64-byte aligned with atomic refcounts and explicit release.
   - **Adversarial Input Hardening:**
     - Every HTML, CSS, URL, and HTTP parser enforces explicit depth, element/rule/header count, and byte-size limits without recursion overflow or integer wrap.
     - Malicious or truncated inputs must return structured errors or cleanly truncated trees with `0` crashes and `0` leaks.
   - **Local Inference & MAX Contracts:**
     - `aga_ai` exposes verified in-process Mojo SIMD tensor ops (`F32` and `Q8_0` block-32 quantized GEMV, RMSNorm, SiLU, Softmax, Attention) verified against `Float64` references, zero-copy **DLPack v1.0** (`kDLCPU`/`kDLCUDA`) views, and non-blocking HTTP/IPC Modular MAX serving integration (`pal/aga_max.c`).
   - **Mojo 1.2.0 Idioms & C11 Discipline:**
     - `src/` is Mojo 1.2.0 (`comptime`, `Pointer`, `Span`, `mut`/`out`/`read`/`deinit`, `--Werror`, zero Python).
     - `pal/` is strict C11 (`-std=c11 -Wall -Wextra -Werror`) tested under Clang ASan/UBSan.
     - Source files stay `<= 800` lines target (`<= 850` hard cap enforced by `scripts/check_hygiene.py`).

3. **Verification Gates:**
   Run `pixi run test` (hygiene, C11 ASan/UBSan PAL tests, 6 standalone isolation builds, all Mojo suites, CLI end-to-end tests, and adversarial fuzz suite) before declaring completion. All reported performance figures must come from measured runs on reproducible workloads.
