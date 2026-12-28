#!/usr/bin/env python3
"""Generate the MSIX tile assets required by AppxManifest (Assets/*.png).

Usage:
    python3 make_assets.py <source-icon.png> <out-assets-dir>

Outputs (RGBA PNG, square tiles keep aspect ratio on transparent background):
    StoreLogo.png            50x50
    Square44x44Logo.png      44x44
    Square150x150Logo.png    150x150
    Wide310x150Logo.png      310x150
    SplashScreen.png         620x300
"""
import sys
from pathlib import Path

try:
    from PIL import Image
except ImportError:  # pragma: no cover
    print("ERROR: Pillow (PIL) is required: python3 -m pip install pillow", file=sys.stderr)
    sys.exit(2)

TARGETS = {
    "StoreLogo.png": (50, 50),
    "Square44x44Logo.png": (44, 44),
    "Square150x150Logo.png": (150, 150),
    "Wide310x150Logo.png": (310, 150),
    "SplashScreen.png": (620, 300),
}


def fit_square(src: Image.Image, size: tuple[int, int]) -> Image.Image:
    w, h = size
    canvas = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    side = min(w, h)
    ratio = side / max(src.width, src.height)
    new_w, new_h = max(1, round(src.width * ratio)), max(1, round(src.height * ratio))
    art = src.resize((new_w, new_h), Image.LANCZOS)
    canvas.paste(art, ((w - new_w) // 2, (h - new_h) // 2), art)
    return canvas


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    src_path, out_dir = Path(sys.argv[1]), Path(sys.argv[2])
    if not src_path.is_file():
        print(f"ERROR: source icon not found: {src_path}", file=sys.stderr)
        return 1
    out_dir.mkdir(parents=True, exist_ok=True)
    src = Image.open(src_path).convert("RGBA")
    for name, size in TARGETS.items():
        fit_square(src, size).save(out_dir / name)
        print(f"wrote {out_dir / name} ({size[0]}x{size[1]})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
