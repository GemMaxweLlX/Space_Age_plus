"""Рендер спрайтов построек на карте (кадры анимации и тень) из моделей render.py.

Масштаб как у HR-графики Factorio: после tools/icons3d/pack_entities.py получается 64 px на тайл.
Камера та же, что для иконок (ортогональная, 45°); pack_entities растягивает кадр по вертикали
в √2 раз, чтобы клетки земли стали квадратными, как в игре.

Запуск: blender -b -P tools/icons3d/entities.py [-- имя ...]
   или: <python с модулем bpy> tools/icons3d/entities.py [имя ...]
Кадры: tools/icons3d/renders/entities/<имя>/main_000.png, shadow_000.png, idle.png
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

import render as R  # noqa: E402

PPU = 96                                   # пикселей рендера на единицу (тайл) до сжатия до 64
SUN = Vector((-1.0, 0.3, 1.05))            # свет с запада: тень ложится вправо, как в игре
OUT = os.path.join(R.OUT, "entities")

# view — сторона квадрата обзора в тайлах; frames — кадров анимации; shadow_frames — кадров тени;
# rotate — кадры это повороты башни (радар); idle — отдельный кадр «в покое» (аккумулятор).
ENTITIES = {
    "storm-stabilizer": dict(view=5.0, frames=32, shadow_frames=1),
    "storm-anchor": dict(view=3.6, frames=24, shadow_frames=1, idle=True),
    "planetary-scanner": dict(view=5.0, frames=64, shadow_frames=64, rotate=True),
    "decipherer": dict(view=1.8, frames=1, shadow_frames=1),
    "auto-decipherer": dict(view=1.8, frames=1, shadow_frames=1),
}


def setup(view):
    cam = R.reset()
    sc = bpy.context.scene
    sc.cycles.samples = 32
    sc.render.resolution_x = sc.render.resolution_y = int(view * PPU)
    cam.location = (0, -20, 20)
    cam.data.ortho_scale = view
    sun = bpy.data.objects["sun"]
    sun.rotation_euler = (-SUN).to_track_quat("-Z", "Y").to_euler()
    sun.data.angle = math.radians(3)
    return cam


def shot(path):
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def shadow_mode(on, catcher, models):
    catcher.hide_render = not on
    for ob in models:
        ob.visible_camera = not on
    bpy.context.scene.cycles.samples = 12 if on else 32
    # для тени — только солнце, иначе ловец теней ловит ещё и затенение от неба
    bg = bpy.context.scene.world.node_tree.nodes["Background"]
    bg.inputs[1].default_value = 0.0 if on else 0.35
    bpy.data.objects["fill"].hide_render = on


def pose(cfg, i):
    t = i / cfg["frames"]
    for f in R.ANIM:
        f(t)
    if cfg.get("rotate"):
        # направления Factorio идут по часовой стрелке, начиная с севера
        R.PARTS["turret"].rotation_euler = (0, 0, -2 * math.pi * t)


def build(name):
    cfg = ENTITIES[name]
    R._mats.clear()
    R.ANIM.clear()
    R.PARTS.clear()
    setup(cfg["view"])
    R.BUILDS[name](R.palette())
    models = [ob for ob in bpy.context.scene.objects if ob.type == "MESH"]
    bpy.ops.mesh.primitive_plane_add(size=40, location=(0, 0, 0))
    catcher = bpy.context.active_object
    catcher.is_shadow_catcher = True
    out = os.path.join(OUT, name)
    os.makedirs(out, exist_ok=True)

    shadow_mode(False, catcher, models)
    if cfg.get("idle"):
        R.PARTS["idle"]()
        shot(os.path.join(out, "idle.png"))
    for i in range(cfg["frames"]):
        pose(cfg, i)
        shot(os.path.join(out, f"main_{i:03d}.png"))
    shadow_mode(True, catcher, models)
    step = cfg["frames"] // cfg["shadow_frames"]
    for k in range(cfg["shadow_frames"]):
        pose(cfg, k * step)
        shot(os.path.join(out, f"shadow_{k:03d}.png"))
    print("rendered", name)


def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    for name in args or list(ENTITIES):
        build(name)


if __name__ == "__main__":
    main()
