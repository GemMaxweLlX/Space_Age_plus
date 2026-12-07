"""Сводит рендеры из tools/icons3d/render.py в иконки Factorio: обрезка по силуэту,
квадрат с небольшим полем, полоса мип-уровней 64+32+16+8 = 120×64.

Запуск: python3 -I tools/icons3d/pack.py [--preview]   (нужен Pillow)
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
SRC = Path(__file__).resolve().parent / "renders"

TARGETS = {
    "storm-stabilizer": "space-age-plus-echaris/graphics/icons/storm-stabilizer.png",
    "storm-anchor": "space-age-plus-aquara/graphics/icons/storm-anchor.png",
    "decipherer": "space-age-plus-core/graphics/icons/decipherer.png",
    "auto-decipherer": "space-age-plus-core/graphics/icons/auto-decipherer.png",
    "planetary-scanner": "space-age-plus-core/graphics/icons/planetary-scanner.png",
}


def square(img, margin=0.03):
    img = img.crop(img.getchannel("A").getbbox())
    side = int(max(img.size) * (1 + 2 * margin))
    out = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    out.paste(img, ((side - img.width) // 2, (side - img.height) // 2))
    return out


def mipmaps(img):
    strip = Image.new("RGBA", (120, 64), (0, 0, 0, 0))
    x = 0
    for size in (64, 32, 16, 8):
        small = img.resize((size, size), Image.LANCZOS)
        if size <= 32:
            small = small.filter(ImageFilter.UnsharpMask(radius=1, percent=50, threshold=2))
        strip.paste(small, (x, 0))
        x += size
    return strip


def preview(icons):
    cell = 160
    sheet = Image.new("RGBA", (cell * len(icons), 200), (49, 48, 49, 255))
    d = ImageDraw.Draw(sheet)
    for i, img in enumerate(icons):
        x0 = i * cell + 12
        for size, (x, y) in ((128, (x0, 8)), (64, (x0, 140)), (32, (x0 + 76, 156))):
            d.rectangle((x - 3, y - 3, x + size + 2, y + size + 2), fill=(30, 30, 30, 255))
            sheet.alpha_composite(img.resize((size, size), Image.LANCZOS), (x, y))
    return sheet


def main():
    icons = []
    for name, rel in TARGETS.items():
        img = square(Image.open(SRC / f"{name}.png").convert("RGBA"))
        out = ROOT / rel
        out.parent.mkdir(parents=True, exist_ok=True)
        mipmaps(img).save(out, optimize=True)
        icons.append(img)
        print("written", rel)
    if "--preview" in sys.argv:
        preview(icons).save(SRC / "preview.png")
        print("preview", SRC / "preview.png")


if __name__ == "__main__":
    main()
