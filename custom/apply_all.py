#!/usr/bin/env python3
"""Applies all repeatable custom-lite transformations before building the APK."""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

CUSTOM = Path(__file__).resolve().parent


def run(script: str, extra: list[str]) -> None:
    cmd = [sys.executable, str(CUSTOM / script), *extra]
    res = subprocess.run(cmd)
    if res.returncode != 0:
        raise SystemExit(res.returncode)


def main() -> int:
    extra = sys.argv[1:]
    run("patch_text.py", extra)
    run("strip_assets.py", [])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
