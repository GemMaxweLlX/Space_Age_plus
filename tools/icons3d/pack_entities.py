"""Собирает кадры tools/icons3d/entities.py в листы спрайтов Factorio и пишет их описание.

- растягивает кадр по вертикали в √2 и уменьшает до 64 px на тайл (HR, scale = 0.5);
- обрезает все кадры по общему силуэту, считает shift относительно центра постройки;
- кладёт листы в <модуль>/graphics/entity/<имя>/ и описание в <модуль>/prototypes/sprites/<имя>.lua.

Запуск: python3 -I tools/icons3d/pack_entities.py [--preview] [имя ...]   (нужен Pillow)
"""
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
SRC = Path(__file__).resolve().parent / "renders" / "entities"
PPU = 96
TILE = 64
LINE = 8

MODS = {
    "storm-stabilizer": "space-age-plus-echaris",
    "storm-anchor": "space-age-plus-aquara",
    "planetary-scanner": "space-age-plus-core",
    "decipherer": "space-age-plus-core",
    "auto-decipherer": "space-age-plus-core",
}
SIZES = {  # размер постройки в тайлах — только для предпросмотра сетки
    "storm-stabilizer": 3, "storm-anchor": 2, "planetary-scanner": 3, "decipherer": 1, "auto-decipherer": 1,
}


def load(path):
    img = Image.open(path).convert("RGBA")
    w, h = img.size
    k = TILE / PPU
    return img.resize((round(w * k), round(h * k * math.sqrt(2))), Image.LANCZOS)


def shadowize(img):
    """Тень Factorio — чёрный цвет с прозрачностью."""
    black = Image.new("RGBA", img.size, (0, 0, 0, 255))
    black.putalpha(img.getchannel("A").point(lambda v: 0 if v < 24 else v))
    return black


def union_box(frames):
    box = None
    for f in frames:
        b = f.getchannel("A").point(lambda v: 255 if v > 3 else 0).getbbox()
        if b is None:
            continue
        box = b if box is None else (min(box[0], b[0]), min(box[1], b[1]), max(box[2], b[2]), max(box[3], b[3]))
    # чётные размеры — чтобы при scale = 0.5 не было полупиксельных сдвигов
    l, t, r, b = box
    return l, t, r + (r - l) % 2, b + (b - t) % 2


def sheet(frames, out_path):
    box = union_box(frames)
    w, h = box[2] - box[0], box[3] - box[1]
    line = min(LINE, len(frames))
    rows = math.ceil(len(frames) / line)
    out = Image.new("RGBA", (w * line, h * rows), (0, 0, 0, 0))
    for i, f in enumerate(frames):
        out.paste(f.crop(box), ((i % line) * w, (i // line) * h))
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out.save(out_path, optimize=True)
    fw, fh = frames[0].size
    shift = ((box[0] + w / 2 - fw / 2) / TILE, (box[1] + h / 2 - fh / 2) / TILE)
    return {"width": w, "height": h, "count": len(frames), "line_length": line, "shift": shift, "box": box}


def lua_layer(mod, rel, info):
    return (f'{{\n    filename = "__{mod}__/{rel}",\n'
            f'    width = {info["width"]}, height = {info["height"]}, '
            f'count = {info["count"]}, line_length = {info["line_length"]},\n'
            f'    shift = {{ {info["shift"][0]:.4f}, {info["shift"][1]:.4f} }}, scale = 0.5,\n  }}')


def preview(name, main, shadow):
    """Первый кадр поверх сетки тайлов — проверить, что постройка стоит в своих клетках."""
    size = SIZES[name]
    fw, fh = main[0].size
    bg = Image.new("RGBA", (fw, fh), (64, 62, 52, 255))
    d = ImageDraw.Draw(bg)
    cx, cy = fw / 2, fh / 2
    for i in range(-6, 7):
        d.line((cx + i * TILE, 0, cx + i * TILE, fh), fill=(80, 78, 66, 255))
        d.line((0, cy + i * TILE, fw, cy + i * TILE), fill=(80, 78, 66, 255))
    half = size * TILE / 2
    d.rectangle((cx - half, cy - half, cx + half, cy + half), outline=(220, 200, 60, 255), width=2)
    sh = shadow[0].copy()
    sh.putalpha(sh.getchannel("A").point(lambda v: v // 2))
    bg.alpha_composite(sh)
    bg.alpha_composite(main[0])
    return bg


def pack(name):
    mod = MODS[name]
    src = SRC / name
    main = [load(p) for p in sorted(src.glob("main_*.png"))]
    shadow = [shadowize(load(p)) for p in sorted(src.glob("shadow_*.png"))]
    base = f"graphics/entity/{name}/{name}"
    info = {"main": sheet(main, ROOT / mod / f"{base}.png"),
            "shadow": sheet(shadow, ROOT / mod / f"{base}-shadow.png")}
    rel = {"main": f"{base}.png", "shadow": f"{base}-shadow.png"}
    if (src / "idle.png").exists():
        info["idle"] = sheet([load(src / "idle.png")], ROOT / mod / f"{base}-idle.png")
        rel["idle"] = f"{base}-idle.png"
    lines = ["-- Сгенерировано tools/icons3d/pack_entities.py — не править руками.", "return {"]
    for key in info:
        lines.append(f"  {key} = {lua_layer(mod, rel[key], info[key])},")
    lines.append("}")
    lua = ROOT / mod / "prototypes" / "sprites" / f"{name}.lua"
    lua.parent.mkdir(parents=True, exist_ok=True)
    lua.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("written", mod, name, {k: (v["width"], v["height"], v["count"]) for k, v in info.items()})
    return preview(name, main, shadow)


def main():
    names = [a for a in sys.argv[1:] if not a.startswith("--")] or list(MODS)
    previews = [pack(n) for n in names]
    if "--preview" in sys.argv:
        w = sum(p.width for p in previews)
        h = max(p.height for p in previews)
        out = Image.new("RGBA", (w, h), (40, 40, 40, 255))
        x = 0
        for p in previews:
            out.paste(p, (x, 0))
            x += p.width
        out.save(SRC / "preview.png")
        print("preview", SRC / "preview.png")


if __name__ == "__main__":
    main()
