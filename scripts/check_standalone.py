#!/usr/bin/env python3
"""Verifies all 6 standalone Agares Mojo packages compile and pass tests in isolated -I trees."""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from build import mojo_linker_args  # noqa: E402

STANDALONE_PACKAGES: dict[str, tuple[str, ...]] = {
    "aga_core": ("aga_core",),
    "aga_net": ("aga_core", "aga_net"),
    "aga_dom": ("aga_core", "aga_dom"),
    "aga_css": ("aga_core", "aga_dom", "aga_css"),
    "aga_layout": ("aga_core", "aga_dom", "aga_css", "aga_layout"),
    "aga_ai": ("aga_core", "aga_dom", "aga_ai"),
}

SMOKE_TESTS: dict[str, str] = {
    "aga_core": "tests/test_core.mojo",
    "aga_net": "tests/test_net.mojo",
    "aga_dom": "tests/test_dom.mojo",
    "aga_css": "tests/test_css.mojo",
    "aga_layout": "tests/test_layout.mojo",
    "aga_ai": "tests/test_ai.mojo",
}


def main() -> int:
    mojo = shutil.which("mojo")
    if not mojo:
        print("ERROR: mojo not found on PATH", file=sys.stderr)
        return 1

    pal_lib = ROOT / "build" / "libagares_pal.a"
    if not pal_lib.exists():
        subprocess.run([sys.executable, str(ROOT / "scripts" / "build.py"), "--pal-only"], cwd=ROOT, check=True)

    link_args = mojo_linker_args()
    env = os.environ.copy()
    if Path("/usr/bin/ld").exists():
        env["PATH"] = "/usr/bin:" + env.get("PATH", "")

    for pkg, allowed in STANDALONE_PACKAGES.items():
        test_file = ROOT / SMOKE_TESTS[pkg]
        if not test_file.exists():
            print(f"ERROR: missing standalone test {test_file}", file=sys.stderr)
            return 1
        with tempfile.TemporaryDirectory(prefix=f"aga_iso_{pkg}_") as tmp:
            iso_src = Path(tmp) / "src"
            iso_src.mkdir()
            for dep in allowed:
                shutil.copytree(ROOT / "src" / dep, iso_src / dep)
            out_bin = Path(tmp) / f"test_{pkg}"
            cmd = [
                mojo,
                "build",
                "-O2",
                "--Werror",
                "-I",
                str(iso_src),
                str(test_file),
                "-o",
                str(out_bin),
                *link_args,
            ]
            subprocess.run(cmd, cwd=ROOT, env=env, check=True)
            subprocess.run([str(out_bin)], cwd=ROOT, check=True)
            print(f"PASS standalone | {pkg} (allowed deps: {', '.join(allowed)})", flush=True)

    return 0


if __name__ == "__main__":
    sys.exit(main())
