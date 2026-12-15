#!/usr/bin/env python3
"""Build orchestrator for Agares C11 PAL and Mojo 1.2 native binaries."""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD_DIR = ROOT / "build"
PAL_DIR = ROOT / "pal"
PAL_SOURCES = (
    PAL_DIR / "aga_pal.c",
    PAL_DIR / "aga_net.c",
    PAL_DIR / "aga_max.c",
    PAL_DIR / "aga_window.c",
)
PAL_LIB = BUILD_DIR / "libagares_pal.a"
CLI_BIN = BUILD_DIR / "agares"


def _find_tool(candidates: tuple[str, ...]) -> str:
    for name in candidates:
        found = shutil.which(name)
        if found:
            return found
    raise RuntimeError(f"Required tool not found on PATH: {', '.join(candidates)}")


def _host_env() -> dict[str, str]:
    """Prefer host /usr/bin/ld over conda binutils to avoid glibc sysroot mismatch."""
    env = os.environ.copy()
    if Path("/usr/bin/ld").exists():
        env["PATH"] = "/usr/bin:" + env.get("PATH", "")
    return env


def _find_host_cc() -> str:
    for path in ("/usr/bin/clang", "/usr/bin/gcc", "/usr/bin/cc"):
        if Path(path).exists():
            return path
    return _find_tool(("clang", "gcc", "cc"))


def _run(cmd: list[str], env: dict[str, str] | None = None) -> None:
    print("+", " ".join(cmd), flush=True)
    subprocess.run(cmd, cwd=ROOT, env=env, check=True)


def mojo_linker_args() -> list[str]:
    return [
        "-Xlinker",
        str(PAL_LIB),
        "-Xlinker",
        "-lpthread",
        "-Xlinker",
        "-ldl",
    ]


def build_pal() -> Path:
    cc = _find_host_cc()
    ar = _find_tool(("llvm-ar", "ar"))
    obj_dir = BUILD_DIR / "pal"
    obj_dir.mkdir(parents=True, exist_ok=True)

    objs: list[str] = []
    for src in PAL_SOURCES:
        obj = obj_dir / (src.stem + ".o")
        cmd = [
            cc,
            "-std=c11",
            "-O3",
            "-fPIC",
            "-Wall",
            "-Wextra",
            "-Werror",
            "-pthread",
            "-I",
            str(PAL_DIR),
            "-c",
            str(src),
            "-o",
            str(obj),
        ]
        _run(cmd, env=_host_env())
        objs.append(str(obj))

    _run([ar, "rcs", str(PAL_LIB), *objs])
    return PAL_LIB


def test_pal() -> None:
    cc = _find_host_cc()
    out_bin = BUILD_DIR / "tests" / "test_pal_asan"
    out_bin.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        cc,
        "-std=c11",
        "-O1",
        "-g",
        "-Wall",
        "-Wextra",
        "-Werror",
        "-fsanitize=address,undefined",
        "-fno-omit-frame-pointer",
        "-pthread",
        "-I",
        str(PAL_DIR),
        *[str(s) for s in PAL_SOURCES],
        str(ROOT / "tests" / "test_pal.c"),
        "-o",
        str(out_bin),
        "-ldl",
    ]
    _run(cmd, env=_host_env())
    env = os.environ.copy()
    env["UBSAN_OPTIONS"] = "print_stacktrace=1:halt_on_error=1"
    env["ASAN_OPTIONS"] = "detect_leaks=1:halt_on_error=1"
    print("+", str(out_bin), flush=True)
    subprocess.run([str(out_bin)], cwd=ROOT, env=env, check=True)


def build_cli(opt_level: str = "3") -> Path:
    build_pal()
    mojo = _find_tool(("mojo",))
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    cmd = [
        mojo,
        "build",
        f"-O{opt_level}",
        "--Werror",
        "-I",
        str(ROOT / "src"),
        str(ROOT / "src" / "aga_browser" / "main.mojo"),
        "-o",
        str(CLI_BIN),
        *mojo_linker_args(),
    ]
    _run(cmd, env=_host_env())
    return CLI_BIN


def main() -> int:
    parser = argparse.ArgumentParser(description="Build Agares C11 PAL and Mojo CLI binary")
    parser.add_argument("--pal-only", action="store_true", help="Build only libagares_pal.a")
    parser.add_argument("--test-pal", action="store_true", help="Run C11 PAL ASan/UBSan gate")
    parser.add_argument("--opt", default="3", choices=("0", "1", "2", "3"))
    args = parser.parse_args()

    if args.test_pal:
        test_pal()
        return 0
    if args.pal_only:
        build_pal()
        return 0
    build_cli(opt_level=args.opt)
    return 0


if __name__ == "__main__":
    sys.exit(main())
