# Engineering Standards

Non-negotiable engineering budgets, standalone library isolation rules, memory contracts, C11 sanitizer discipline, and verification gates for Agares.

---

## 1. Language Rules, File-Size Budgets & Modularity

- **Languages:** Runtime and core code is **Mojo 1.2.0+** (`src/`) and **C11** (`pal/`) only. **Zero Python** in `src/` or `pal/`; Python is strictly restricted to offline tooling (`scripts/`, `tests/test_cli.py`, `tests/test_fuzz.py`, `bench/run_bench.py`).
- **Line Budget (`src/**/*.mojo`, `pal/*.{c,h}`):**
  - **Target:** `<= 800` lines per source file (warning threshold).
  - **Hard Cap:** `<= 850` lines per source file (CI failure enforced by `scripts/check_hygiene.py`).
- **Physical Standalone Isolation:**
  - `aga_core`: 0 internal deps (`pal/` via `src/aga_core/pal.mojo` only).
  - `aga_net`: `aga_core` only.
  - `aga_dom`: `aga_core` only.
  - `aga_css`: `aga_core`, `aga_dom`.
  - `aga_layout`: `aga_core`, `aga_dom`, `aga_css`.
  - `aga_ai`: `aga_core`, `aga_dom`.
  - `aga_browser`: full assembly (never imported by any library package).
  Verified with the real Mojo compiler inside isolated temporary `-I` directories by `scripts/check_standalone.py`.
- **Single FFI Boundary:** `external_call` is permitted exclusively in `src/aga_core/pal.mojo`. Enforced statically by `scripts/check_hygiene.py`.

---

## 2. Data-Oriented Memory & Cache Discipline

- **Flat SoA Arenas:** DOM nodes, CSS computed styles, layout boxes, and display commands live in contiguous arrays indexed by `Int32`. Never build recursive heap-allocated object graphs.
- **Cache-Line Alignment:** All PAL buffer allocations, `BufferRef` payloads, tile framebuffers, and quantized weight rows are 64-byte aligned.
- **Exact ABI Layout Contracts:** Every binary record shared across layers or future GPU upload rings verifies its exact byte size at compile time (e.g. `comptime assert size_of[DisplayCmd]() == 64`).
- **Bounded Adversarial Budgets:** Every parser caps nesting depth, node/rule/header counts, and allocation sizes before touching memory.

---

## 3. C11 PAL & Sanitizer Discipline (`pal/`)

- **Strict Compiler Flags:** Compile with `clang`/`gcc` using `-std=c11 -Wall -Wextra -Werror` and zero warnings.
- **ABI Header Hygiene (`pal/*.h`):** Fixed-width `<stdint.h>` types and raw pointers only; zero `long`, `bool`, `_Bool`, raw `enum`, or bitfields across FFI boundaries.
- **Sanitizers:** Every PAL change must pass `python3 scripts/build.py --test-pal` compiled with `-fsanitize=address,undefined` and `ASAN_OPTIONS=detect_leaks=1:halt_on_error=1` / `UBSAN_OPTIONS=print_stacktrace=1:halt_on_error=1`. Zero leaks and zero UB permitted.

---

## 4. Verification Gates & Benchmark Honesty

Before declaring work complete, run:

```bash
pixi run test
```

1. Static hygiene (`scripts/check_hygiene.py`)
2. C11 PAL ASan/UBSan stress gate (`scripts/build.py --test-pal`)
3. 6-package standalone isolation build + test (`scripts/check_standalone.py`)
4. Mojo unit suites (`core`, `net`, `dom`, `css`, `layout`, `ai`) under `--Werror`
5. Native CLI end-to-end tests (`tests/test_cli.py`)
6. Adversarial parser fuzz suite (`tests/test_fuzz.py`)

Benchmarks (`bench/run_bench.py`) must run warm, report median + min/max across `>= 5` iterations, report both `1T` and `MT` where applicable, record peak RSS, and validate numerical/structural outputs.
