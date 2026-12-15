#!/usr/bin/env python3
"""End-to-end native CLI test suite for ./build/agares (including live local HTTP & mock MAX Serve)."""

from __future__ import annotations

import http.server
import json
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BIN = ROOT / "build" / "agares"


def run_cli(*args: str, expect_ok: bool = True) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run([str(BIN), *args], cwd=ROOT, capture_output=True, text=True)
    if expect_ok and proc.returncode != 0:
        raise AssertionError(f"CLI failed: {args}\nstdout:\n{proc.stdout}\nstderr:\n{proc.stderr}")
    if not expect_ok and proc.returncode == 0:
        raise AssertionError(f"CLI unexpectedly succeeded: {args}")
    return proc


class _MockHttpAndMaxHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: object) -> None:
        pass

    def do_GET(self) -> None:
        if self.path == "/v1/models":
            payload = b'{"object":"list","data":[{"id":"mock-max-llama"}]}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return
        if self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/page.html")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.path == "/gzip":
            import gzip
            raw_html = b"<!DOCTYPE html><html><head><title>Gzipped Live Page</title></head><body><h1>Compressed OK</h1></body></html>"
            body = gzip.compress(raw_html)
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Encoding", "gzip")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        body = (
            b"<!DOCTYPE html><html><head><title>Live HTTP Page</title></head>"
            b"<body><h1>Served Over Socket</h1><p>Agares C11 PAL fetched this page.</p></body></html>"
        )
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self) -> None:
        length = int(self.headers.get("Content-Length", "0"))
        _ = self.rfile.read(length)
        payload = json.dumps(
            {
                "id": "chatcmpl-mock",
                "choices": [
                    {
                        "index": 0,
                        "message": {
                            "role": "assistant",
                            "content": "MAX verified: Agares uses SIMD parsers and 64B DisplayCmd lists.",
                        },
                    }
                ],
            }
        ).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


def main() -> int:
    if not BIN.exists():
        raise FileNotFoundError(f"Missing binary: {BIN}")

    # 1. Help, version, devices JSON
    out = run_cli("--version").stdout
    assert "agares 0.2.0" in out
    dev = json.loads(run_cli("devices", "--json").stdout)
    assert dev["cpus"] >= 1
    assert isinstance(dev["tls"], bool)
    assert "http_codecs" in dev

    # 2. Parse, layout, render PPM, semantic, offline AI on welcome.html
    parsed = run_cli("parse", "examples/welcome.html", "--stats").stdout
    assert "Agares" in parsed and "truncated=false" in parsed

    lay = run_cli("layout", "examples/welcome.html", "--viewport", "1280x720").stdout
    assert "viewport=1280x720" in lay

    with tempfile.TemporaryDirectory(prefix="aga_cli_") as tmp:
        ppm_path = Path(tmp) / "welcome.ppm"
        ren = run_cli("render", "examples/welcome.html", "-o", str(ppm_path), "--viewport", "800x450", "-t", "2").stdout
        assert "Rendered :" in ren
        raw_ppm = ppm_path.read_bytes()
        assert raw_ppm.startswith(b"P6\n800 450\n255\n")
        assert len(raw_ppm) == len(b"P6\n800 450\n255\n") + 800 * 450 * 3

    sem = run_cli("semantic", "examples/welcome.html", "--budget", "256").stdout
    assert "# TITLE: Agares" in sem and "[heading:1" in sem

    ai_off = run_cli("ai", "examples/welcome.html", "--query", "SIMD rasterizer display lists", "--offline").stdout
    assert "tier0-mojo-simd" in ai_off

    # 3. Live local HTTP fetch (with 302 redirect) + live Modular MAX Serve POST round-trip
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _MockHttpAndMaxHandler)
    port = srv.server_address[1]
    th = threading.Thread(target=srv.serve_forever, daemon=True)
    th.start()
    try:
        fetched = run_cli("parse", f"http://127.0.0.1:{port}/redirect", "--stats").stdout
        assert "Live HTTP Page" in fetched

        gz_fetched = run_cli("parse", f"http://127.0.0.1:{port}/gzip", "--stats").stdout
        assert "Gzipped Live Page" in gz_fetched

        dev_max = json.loads(run_cli("devices", "--json", "--max-url", f"http://127.0.0.1:{port}").stdout)
        assert dev_max["max_serve"] is True

        ai_max = run_cli(
            "ai",
            "examples/welcome.html",
            "--query",
            "What does Agares use?",
            "--max-url",
            f"http://127.0.0.1:{port}",
            "--model",
            "mock-max-llama",
        ).stdout
        assert "tier2-modular-max" in ai_max
        assert "MAX verified:" in ai_max
    finally:
        srv.shutdown()
        srv.server_close()

    # 4. Built-in bench JSON smoke test
    bjson = json.loads(run_cli("bench", "--cards", "30", "--viewport", "320x200", "--iters", "3", "--json").stdout)
    assert bjson["dom_nodes"] > 100
    assert bjson["parse_mb_s"] > 0.0

    # 5. Clean error diagnostics (no raw traceback)
    bad = run_cli("unknown_cmd", expect_ok=False)
    assert "agares error:" in bad.stderr and "Traceback" not in bad.stderr

    print("PASS cli e2e suite (devices, parse, layout, render PPM, semantic, live HTTP+redirect, live MAX bridge, bench)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
