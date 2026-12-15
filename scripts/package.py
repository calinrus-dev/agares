#!/usr/bin/env python3
"""Precompiles standalone Agares Mojo packages (.mojoc) and assembles release bundles."""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIST_DIR = ROOT / "dist"
PKG_DIR = DIST_DIR / "packages"
VERSION = "0.2.0"

STANDALONE_PKGS = (
    "aga_core",
    "aga_net",
    "aga_dom",
    "aga_css",
    "aga_layout",
    "aga_ai",
)


def _host_env() -> dict[str, str]:
    env = os.environ.copy()
    if Path("/usr/bin/ld").exists():
        env["PATH"] = "/usr/bin:" + env.get("PATH", "")
    return env


def build_packages() -> list[Path]:
    mojo = shutil.which("mojo")
    if not mojo:
        raise RuntimeError("mojo not found on PATH")
    PKG_DIR.mkdir(parents=True, exist_ok=True)
    outputs: list[Path] = []
    for pkg in STANDALONE_PKGS:
        out_mojoc = PKG_DIR / f"{pkg}.mojoc"
        cmd = [
            mojo,
            "precompile",
            "--Werror",
            "-I",
            str(ROOT / "src"),
            str(ROOT / "src" / pkg),
            "-o",
            str(out_mojoc),
        ]
        print("+", " ".join(cmd), flush=True)
        subprocess.run(cmd, cwd=ROOT, env=_host_env(), check=True)
        outputs.append(out_mojoc)

    # Also build version-independent source tarball of standalone libraries.
    src_tar = DIST_DIR / f"agares-libs-src-{VERSION}.tar.gz"
    with tarfile.open(src_tar, "w:gz") as tf:
        for pkg in STANDALONE_PKGS:
            tf.add(ROOT / "src" / pkg, arcname=f"agares-libs/{pkg}")
        tf.add(ROOT / "pal", arcname="agares-libs/pal")
        tf.add(ROOT / "LICENSE-MIT", arcname="agares-libs/LICENSE-MIT")
        tf.add(ROOT / "LICENSE-APACHE", arcname="agares-libs/LICENSE-APACHE")
    outputs.append(src_tar)
    print(f"PASS packages | {len(STANDALONE_PKGS)} .mojoc packages + {src_tar.name}")
    return outputs


def build_dist() -> None:
    subprocess.run([sys.executable, str(ROOT / "scripts" / "build.py")], cwd=ROOT, check=True)
    outputs = build_packages()
    bundle = DIST_DIR / f"agares-{VERSION}-linux-x86_64.tar.gz"
    with tarfile.open(bundle, "w:gz") as tf:
        tf.add(ROOT / "build" / "agares", arcname="agares/bin/agares")
        tf.add(ROOT / "build" / "libagares_pal.a", arcname="agares/lib/libagares_pal.a")
        tf.add(ROOT / "pal", arcname="agares/include/agares")
        tf.add(ROOT / "examples", arcname="agares/share/examples")
        tf.add(ROOT / "README.md", arcname="agares/README.md")
        tf.add(ROOT / "LICENSE-MIT", arcname="agares/LICENSE-MIT")
        tf.add(ROOT / "LICENSE-APACHE", arcname="agares/LICENSE-APACHE")
    outputs.append(bundle)

    sums_lines: list[str] = []
    for p in sorted(outputs):
        h = hashlib.sha256(p.read_bytes()).hexdigest()
        sums_lines.append(f"{h}  {p.relative_to(DIST_DIR).as_posix()}")
    (DIST_DIR / "SHA256SUMS").write_text("\n".join(sums_lines) + "\n", encoding="utf-8")
    print(f"PASS dist | {bundle.name} + SHA256SUMS")


def main() -> int:
    parser = argparse.ArgumentParser(description="Package Agares standalone libs and release tarball")
    parser.add_argument("--packages-only", action="store_true")
    parser.add_argument("--dist", action="store_true")
    args = parser.parse_args()
    if args.dist:
        build_dist()
    else:
        build_packages()
    return 0


if __name__ == "__main__":
    sys.exit(main())
