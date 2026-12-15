# Contributing to Agares

## Engineering Rules

1. **Focused Changes:** Keep each pull request scoped to one clear subsystem or bug fix. Avoid speculative abstractions, unused toggles, and formatting churn.
2. **Clean-Room Licensing:** Agares is dual-licensed under `MIT OR Apache-2.0`. Implement web standards (WHATWG HTML/URL, W3C CSS Syntax/Selectors/Cascade/Flexbox, RFC 9110/9112 HTTP, DLPack v1.0) from public specifications. Do not copy copyleft code or link Blink/Gecko/WebKit/Skia.
3. **Strict Layering & Single FFI Boundary:** Preserve the unidirectional package DAG (`aga_core` -> `{aga_net, aga_dom, aga_ai}` -> `aga_css` -> `aga_layout` -> `aga_browser`) and keep all `external_call` bindings inside `src/aga_core/pal.mojo`.
4. **Honest Benchmarks & Security Rigor:** Any optimization PR must include reproducible before/after numbers and pass the full adversarial fuzz suite with zero crashes and zero ASan/UBSan findings.

## Required Checks

```bash
pixi run test
```

This executes:
1. `scripts/check_hygiene.py` — file-size budgets (`<= 850` lines), unidirectional imports, single FFI boundary, zero Python in `src/`, clean nomenclature, and valid Markdown links.
2. `scripts/build.py --test-pal` — strict C11 compilation (`-std=c11 -Wall -Wextra -Werror`) plus Clang ASan/UBSan stress tests for aligned memory, atomic CoW buffers, DLPack v1.0, hybrid work-stealing thread pool, file I/O, and runtime accelerator/MAX probes.
3. `scripts/check_standalone.py` — isolated compilation and test execution of all 6 standalone Mojo packages (`aga_core`, `aga_net`, `aga_dom`, `aga_css`, `aga_layout`, `aga_ai`) in clean temporary `-I` trees.
4. Full Mojo 1.2 test suite (`core`, `net`, `dom`, `css`, `layout`, `ai`), native CLI end-to-end tests, and adversarial parser fuzz suite (`tests/test_fuzz.py`).

## License

Unless explicitly stated otherwise, any contribution intentionally submitted for inclusion in Agares is dual-licensed under `MIT OR Apache-2.0` ([LICENSE-MIT](LICENSE-MIT) and [LICENSE-APACHE](LICENSE-APACHE)), without additional terms or conditions.
