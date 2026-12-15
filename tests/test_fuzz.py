#!/usr/bin/env python3
"""Adversarial & fuzz hardening suite for Agares HTML5/CSS3/Layout/Semantic parsers."""

from __future__ import annotations

import random
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BIN = ROOT / "build" / "agares"


def _crafted_vectors() -> list[tuple[str, bytes]]:
    vectors: list[tuple[str, bytes]] = [
        ("empty", b""),
        ("nul_bytes", b"\x00" * 4096),
        ("deep_div_1000", b"<div>" * 1000 + b"leaf" + b"</div>" * 1000),
        ("unclosed_comment", b"<html><!-- never closed" + b"x" * 2048),
        ("unclosed_script", b"<html><script>var a = '<b></b>';" + b"1" * 2048),
        ("unclosed_style", b"<html><style>body { color: #fff; div { padding: "),
        ("malformed_entities", b"<p>&;&#;&#x;&#999999999999999;&amp&lt;&unknownentity;</p>"),
        ("stray_angle_brackets", b"<<<<>>>><><></></></div   ><123><!---><!>"),
        ("giant_attr_storm", b"<div " + b"a='1' " * 1000 + b">ok</div>"),
        ("unclosed_quotes", b'<a href="https://example.com/unclosed><p>hello'),
        ("css_nested_at_media", b"<style>" + b"@media (min-width: 1px) { " * 50 + b"body { color: red; }" + b"}" * 50 + b"</style><body>hi</body>"),
        ("css_garbage_values", b"<style>div { width: -99999999px; height: NaN; margin: 1 2 3 4 5 6; color: rgb(9999,-5,abc); border-radius: 99999px; }</style><div>x</div>"),
        ("css_unclosed_comment", b"<style>/* unclosed comment body { display: none; }</style><p>visible</p>"),
        ("zero_width_flex", b"<style>.r{display:flex;gap:99999px;}.c{width:0px;}</style><div class='r'><div class='c'>a</div><div class='c'>b</div></div>"),
        ("high_utf8_and_invalid", b"<h1>\xff\xfe\xfd\x80\xc0\xafHello \xf0\x9f\x9a\x80</h1>"),
    ]
    return vectors


def main() -> int:
    if not BIN.exists():
        raise FileNotFoundError(f"Missing binary: {BIN}")

    rng = random.Random(20260405)
    seed_html = (ROOT / "examples" / "welcome.html").read_bytes()

    cases: list[tuple[str, bytes]] = list(_crafted_vectors())

    # 85 seeded bit-flip / splice / truncation fuzz cases over real HTML+CSS
    for i in range(85):
        mut = bytearray(seed_html)
        mode = i % 4
        if mode == 0 and len(mut) > 16:
            # Random truncation
            cut = rng.randint(1, len(mut) - 1)
            mut = mut[:cut]
        elif mode == 1:
            # Random byte flips
            for _ in range(rng.randint(1, 24)):
                pos = rng.randint(0, len(mut) - 1)
                mut[pos] = rng.randint(0, 255)
        elif mode == 2:
            # Splice CSS/HTML syntax tokens
            tokens = [b"<", b">", b"</", b"<!--", b"-->", b"{", b"}", b":", b";", b'"', b"'", b"&", b"\x00"]
            for _ in range(12):
                pos = rng.randint(0, len(mut))
                mut[pos:pos] = rng.choice(tokens)
        else:
            # Pure random bytes
            mut = bytearray(rng.getrandbits(8) for _ in range(rng.randint(32, 2048)))
        cases.append((f"fuzz_{i:03d}", bytes(mut)))

    with tempfile.TemporaryDirectory(prefix="aga_fuzz_") as tmp:
        tmp_dir = Path(tmp)
        total_runs = 0
        for name, payload in cases:
            fpath = tmp_dir / f"{name}.html"
            fpath.write_bytes(payload)
            for cmd in (
                ["layout", str(fpath), "--viewport", "320x240"],
                ["semantic", str(fpath), "--budget", "128"],
            ):
                proc = subprocess.run([str(BIN), *cmd], cwd=ROOT, capture_output=True)
                total_runs += 1
                if proc.returncode < 0:
                    raise AssertionError(f"CRASH (signal {-proc.returncode}) on {name} cmd={cmd}")
                if b"Traceback" in proc.stderr or b"AddressSanitizer" in proc.stderr:
                    raise AssertionError(f"Sanitizer/traceback failure on {name} cmd={cmd}: {proc.stderr!r}")

    print(f"PASS fuzz suite | {len(cases)} adversarial documents ({total_runs} engine executions), 0 crashes, 0 tracebacks")
    return 0


if __name__ == "__main__":
    sys.exit(main())
