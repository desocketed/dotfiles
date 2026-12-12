#!/usr/bin/env python3
"""Draw one cheat-sheet SVG per keymap layer.

Usage: gen_svg.py GEN_LABELS_PY KEYBOARD_JSON KEYMAP_C OUT_DIR
Key positions come from the LAYOUT of keyboard.json, labels from gen_labels.py
(its definitions only: it runs main() at the end without a __main__ guard).
"""

import json
import sys
from html import escape
from pathlib import Path

_gen = {}
exec(Path(sys.argv[1]).read_text().rsplit("\nmain()", 1)[0], _gen)
label, layers = _gen["label"], _gen["layers"]

UNIT, GAP, PAD, TOP = 48, 4, 16, 48
BG, KEY, PASS, TEXT, DIM = "#1e1e2e", "#313244", "#252536", "#cdd6f4", "#6c7086"


def svg(name: str, codes: list[str], keys: list[dict]) -> str:
    width = max(k["x"] + k.get("w", 1) for k in keys) * UNIT + 2 * PAD
    height = max(k["y"] + k.get("h", 1) for k in keys) * UNIT + PAD + TOP
    out = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width:.0f}" height="{height:.0f}">',
        f'<rect width="100%" height="100%" rx="12" fill="{BG}"/>',
        f'<text x="{width / 2:.0f}" y="32" text-anchor="middle" font-family="monospace" '
        f'font-size="20" font-weight="bold" fill="{TEXT}">{escape(name.title())}</text>',
        '<g font-family="monospace" font-weight="bold" text-anchor="middle">',
    ]
    for key, code in zip(keys, codes):
        text = label(code)
        through = text == "▽"
        x, y = PAD + key["x"] * UNIT, TOP + key["y"] * UNIT
        w, h = key.get("w", 1) * UNIT - GAP, key.get("h", 1) * UNIT - GAP
        size = 14 if len(text) <= 3 else 11 if len(text) <= 6 else 9
        out.append(f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" rx="6" '
                   f'fill="{PASS if through else KEY}"/>')
        out.append(f'<text x="{x + w / 2:.1f}" y="{y + h / 2 + size / 3:.1f}" font-size="{size}" '
                   f'fill="{DIM if through else TEXT}">{escape(text)}</text>')
    out += ["</g>", "</svg>", ""]
    return "\n".join(out)


def main() -> None:
    _, _, board, keymap, out = sys.argv
    keys = json.loads(Path(board).read_text())["layouts"]["LAYOUT"]["layout"]
    Path(out).mkdir(parents=True, exist_ok=True)
    for name, codes in layers(Path(keymap).read_text()).items():
        Path(out, f"{name}.svg").write_text(svg(name, codes, keys))


if __name__ == "__main__":
    main()
