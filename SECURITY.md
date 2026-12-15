# Security Policy

## Reporting a Vulnerability

Web browsers process hostile, untrusted network and document input by default. Please report suspected out-of-bounds memory accesses, integer overflows, parser hangs, HTTP request/response smuggling, TLS validation bypasses, or memory leaks privately via [GitHub Security Advisories](https://github.com/calinrus-dev/agares/security/advisories/new) rather than opening a public issue.

Include:
- Affected package (`pal/`, `aga_core`, `aga_net`, `aga_dom`, `aga_css`, `aga_layout`, `aga_ai`, or `aga_browser`)
- Minimal reproducing HTML, CSS, URL, HTTP payload, or CLI command
- Expected vs. observed behavior (sanitizer trace if available)

## Security Architecture & Verification Scope

- **C11 PAL Hardening:** All C11 code in `pal/` compiles with `-std=c11 -Wall -Wextra -Werror` and is tested under Clang AddressSanitizer (`detect_leaks=1`) and UndefinedBehaviorSanitizer.
- **Bounded Non-Recursive Parsers:** HTML5, CSS3, URL, and HTTP parsers enforce explicit nesting depth, token/node/rule caps, and overflow-checked length arithmetic.
- **Origin & AI Context Boundaries:** `Url.origin()` enforces explicit scheme/host/port tuples; local AI/MAX extraction operates on the sanitized `SemanticTree` with hard token budgets and strips `<script>`/`<style>` executable payloads.
- **Adversarial Fuzz Gate:** `pixi run test-fuzz` exercises crafted deeply nested HTML, malformed entities, unclosed CSS blocks, oversized chunk headers, and malformed URLs on every CI run.
