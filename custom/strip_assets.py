#!/usr/bin/env python3
"""Idempotently removes Whale Island (3D courtyard) & star-prompt assets from app/pubspec.yaml.

Dart AOT tree-shaking removes unreachable Dart code automatically, but Flutter
unconditionally packs every entry listed under `assets:` / `fonts:` in pubspec.yaml.
Run this before `flutter build apk` (or via custom/apply_all.py) to keep 3D assets
and fonts out of the APK.
"""
from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PUBSPEC = ROOT / "app" / "pubspec.yaml"

SKIP_ASSET_SUBSTRINGS = (
    "assets/whale_island/",
    "assets/star/",
)

SKIP_FONT_FAMILIES = (
    "WhaleIslandSerif",
    "WhaleIslandItalic",
)


def strip_pubspec(text: str) -> tuple[str, int]:
    lines = text.splitlines(keepends=True)
    out: list[str] = []
    removed = 0
    skipping_font = False

    for line in lines:
        stripped = line.strip()

        # Detect start/end of a skipped font family block under `fonts:`
        if stripped.startswith("- family:"):
            fam = stripped.split(":", 1)[1].strip()
            if fam in SKIP_FONT_FAMILIES:
                skipping_font = True
                removed += 1
                continue
            skipping_font = False
        elif skipping_font:
            # Stay skipping while indented deeper than `- family:` (indent 4)
            indent = len(line) - len(line.lstrip(" "))
            if stripped == "" or indent <= 4:
                skipping_font = False
                if stripped == "":
                    out.append(line)
                    continue
            else:
                removed += 1
                continue

        if any(s in stripped for s in SKIP_ASSET_SUBSTRINGS) and stripped.startswith("- "):
            removed += 1
            continue

        out.append(line)

    return "".join(out), removed


def main() -> int:
    src = PUBSPEC.read_text(encoding="utf-8")
    dst, removed = strip_pubspec(src)
    if removed:
        PUBSPEC.write_text(dst, encoding="utf-8")
        print(f"strip_assets: removed {removed} lines from app/pubspec.yaml")
    else:
        print("strip_assets: app/pubspec.yaml already clean")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
