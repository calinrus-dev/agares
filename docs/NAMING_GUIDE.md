# Naming Guide

Canonical names for packages, modules, symbols, and documentation in Agares. Rules marked **(gated)** are enforced by `scripts/check_hygiene.py`.

---

## 1. Packages and Prefixes

| Package | Path | Prefix / Scope |
| :--- | :--- | :--- |
| `agares_pal` | `pal/` | C11 platform symbols: `aga_*` functions, `Aga*` structs, `AGA_*` constants. |
| `aga_core` | `src/aga_core/` | `pal_*`, `Arena64`, `BufferRef`, `StringInterner`, `AtomId`, `Url`, `Origin`, `simd_*`. |
| `aga_net` | `src/aga_net/` | `HttpRequest`, `HttpResponse`, `HttpHeader`, `NetCache`, `fetch_url`. |
| `aga_dom` | `src/aga_dom/` | `DomDocument`, `DomAttr`, `HtmlTokenizer`, `SemanticTree`, `SemanticNode`. |
| `aga_css` | `src/aga_css/` | `Stylesheet`, `CssRule`, `ComputedStyle`, `ComputedStyleTable`, `compute_styles`. |
| `aga_layout` | `src/aga_layout/` | `LayoutBox`, `LayoutTree`, `DisplayCmd`, `DisplayList`, `Framebuffer`, `rasterize_display_list`. |
| `aga_ai` | `src/aga_ai/` | `LocalTokenizer`, `Q8BlockRow`, `SemanticScorer`, `MaxClient`, `DLPackTensor`. |
| `aga_browser` | `src/aga_browser/` | `BrowserEngine`, `NavigationReport`, CLI entrypoint (`main.mojo`). |

## 2. Symbols & Identifiers

| Kind | Style | Example |
| :--- | :--- | :--- |
| Functions, variables, fields, modules | `snake_case` | `parse_html`, `compute_layout`, `box_tree.mojo` |
| Structs and traits | `PascalCase` | `DomDocument`, `DisplayCmd`, `SemanticTree` |
| Compile-time constants | `UPPER_SNAKE_CASE` via `comptime` | `comptime MAX_DOM_DEPTH: Int = 256` |
| C ABI types (`pal/*.h`) | `Aga` + `PascalCase` | `AgaNetResponse`, `AgaAccelInfo` |
| C ABI macros (`pal/*.h`) | `AGA_` + `UPPER_SNAKE_CASE` | `AGA_PAL_OK`, `AGA_CAP_CUDA` |

- **No opaque abbreviations:** Avoid `Mgr`, `Manager`, `Util`, `Helper`, `Misc`, `Tmp`. Standard domain acronyms (`DOM`, `CSS`, `URL`, `HTTP`, `TLS`, `SIMD`, `SoA`, `SDF`, `RGB`, `RGBA`, `Q8`, `KV`, `LLM`, `MAX`, `PAL`, `FFI`, `LRU`) are allowed.
- **No version suffixes in identifiers or filenames:** Never use `_v1`, `_v2`, `_new`, `_old`, or `_legacy` in code or module names. Replace code in place. **(gated)**
- **Mojo 1.2.0 Idioms:** Use `comptime` (never `alias`), `def` with `mut`/`out`/`read`/`deinit` (never `inout`/`borrowed`/`owned`), and `comptime assert size_of[T]() == N` for binary contracts.

## 3. Documentation Style

- Concise technical English. State verified capabilities and exact measurements rather than marketing adjectives.
- External standards and versions remain explicit (`Mojo 1.2.0`, `C11`, `HTML5`, `CSS3`, `HTTP/1.1`, `TLS 1.3`, `DLPack v1.0`, `Vulkan 1.3`, `Modular MAX`).
- Forward-looking milestones belong in [`ROADMAP.md`](ROADMAP.md).
