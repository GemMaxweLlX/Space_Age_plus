"""Рендер иконок Space Age+ в Blender (модуль bpy), в духе иконок Factorio.

Каждая постройка собирается из простых тел с фасками, грязным металлом и затенением
в щелях; камера ортогональная, сверху-спереди под 45°, свет слева-сверху, как в игре.
Результат — PNG с прозрачным фоном в tools/icons3d/renders/<имя>.png;
tools/icons3d/pack.py сводит их в иконки 120×64 с мип-уровнями.

Запуск: blender -b -P tools/icons3d/render.py [-- имя ...]
   или: <python с модулем bpy> tools/icons3d/render.py [имя ...]
"""
import math
import os
import sys

import bpy  # noqa: E402  (bmesh доступен только после bpy)
import bmesh
from mathutils import Vector

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "renders")
RES = 640


# ---------------------------------------------------------------- сцена

def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 64
    sc.cycles.use_denoising = True
    sc.render.film_transparent = True
    sc.render.resolution_x = sc.render.resolution_y = RES
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGBA"

    world = bpy.data.worlds.new("w")
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.42, 0.44, 0.48, 1)
    bg.inputs[1].default_value = 0.35

    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam = bpy.data.objects.new("cam", cam_data)
    sc.collection.objects.link(cam)
    cam.rotation_euler = (math.radians(45), 0, 0)
    cam.location = (0, -14, 14)
    sc.camera = cam

    sun_data = bpy.data.lights.new("sun", "SUN")
    sun_data.energy = 5.5
    sun_data.angle = math.radians(6)
    sun = bpy.data.objects.new("sun", sun_data)
    sc.collection.objects.link(sun)
    direction = Vector((-1.0, -0.55, 1.35))   # откуда светит: слева, чуть спереди, сверху
    sun.rotation_euler = (-direction).to_track_quat("-Z", "Y").to_euler()

    fill_data = bpy.data.lights.new("fill", "SUN")
    fill_data.energy = 0.8
    fill = bpy.data.objects.new("fill", fill_data)
    sc.collection.objects.link(fill)
    fill.rotation_euler = (-Vector((1, -1, 0.6))).to_track_quat("-Z", "Y").to_euler()
    return cam


def frame(cam, margin=1.06):
    """Подгоняет ortho_scale под габарит всех мешей в кадре."""
    inv = cam.matrix_world.inverted()
    xs, ys = [], []
    for ob in bpy.context.scene.objects:
        if ob.type != "MESH":
            continue
        for corner in ob.bound_box:
            p = inv @ (ob.matrix_world @ Vector(corner))
            xs.append(p.x)
            ys.append(p.y)
    cx, cy = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
    size = max(max(xs) - min(xs), max(ys) - min(ys)) * margin
    cam.data.ortho_scale = size
    cam.location = cam.matrix_world @ Vector((cx, cy, 0))


# ---------------------------------------------------------------- материалы

_mats = {}
ANIM = []      # функции f(t), t ∈ [0, 1): двигают части модели для кадра анимации
PARTS = {}     # именованные части для анимации (заполняют функции построек)


def mat(name, color, metallic=0.6, rough=0.5, grime=0.5, emission=None, strength=6.0, pattern=None):
    """Окрашенный металл: шум грязи по цвету и шероховатости, затемнение в щелях (AO).
    emission — свечение; pattern="data" — светящиеся строки данных для экранов."""
    if name in _mats:
        return _mats[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    n, links = nt.nodes, nt.links
    bsdf = n["Principled BSDF"]
    bsdf.inputs["Metallic"].default_value = metallic
    tex = n.new("ShaderNodeTexCoord")

    noise = n.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 22.0
    noise.inputs["Detail"].default_value = 8.0
    noise.inputs["Roughness"].default_value = 0.65
    links.new(tex.outputs["Object"], noise.inputs["Vector"])

    dirty = n.new("ShaderNodeMix")
    dirty.data_type = "RGBA"
    dirty.inputs["A"].default_value = (*color, 1)
    dirty.inputs["B"].default_value = (color[0] * 0.45, color[1] * 0.42, color[2] * 0.38, 1)
    ramp = n.new("ShaderNodeMapRange")
    ramp.inputs["From Min"].default_value = 0.4
    ramp.inputs["From Max"].default_value = 0.68
    ramp.inputs["To Max"].default_value = grime
    links.new(noise.outputs["Fac"], ramp.inputs["Value"])
    links.new(ramp.outputs["Result"], dirty.inputs["Factor"])

    ao = n.new("ShaderNodeAmbientOcclusion")
    ao.inputs["Distance"].default_value = 0.25
    links.new(dirty.outputs["Result"], ao.inputs["Color"])
    crev = n.new("ShaderNodeMix")
    crev.data_type = "RGBA"
    links.new(ao.outputs["AO"], crev.inputs["Factor"])
    crev.inputs["A"].default_value = (0.02, 0.02, 0.02, 1)
    links.new(dirty.outputs["Result"], crev.inputs["B"])
    color_out = crev.outputs["Result"]
    if grime > 0.05:
        color_out = _weathering(nt, tex, color_out, bsdf, color, grime)
    links.new(color_out, bsdf.inputs["Base Color"])

    rr = n.new("ShaderNodeMapRange")
    rr.inputs["To Min"].default_value = rough - 0.12
    rr.inputs["To Max"].default_value = rough + 0.2
    links.new(noise.outputs["Fac"], rr.inputs["Value"])
    links.new(rr.outputs["Result"], bsdf.inputs["Roughness"])

    if emission:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1)
        if pattern == "data":
            brick = n.new("ShaderNodeTexBrick")
            brick.inputs["Scale"].default_value = 9
            brick.inputs["Mortar Size"].default_value = 0.04
            brick.inputs["Color1"].default_value = (1, 1, 1, 1)
            brick.inputs["Color2"].default_value = (0.15, 0.15, 0.15, 1)
            brick.inputs["Mortar"].default_value = (0, 0, 0, 1)
            brick.offset = 0.37
            brick.squash = 0.6
            brick.inputs["Brick Width"].default_value = 0.35
            brick.inputs["Row Height"].default_value = 0.22
            links.new(tex.outputs["Object"], brick.inputs["Vector"])
            mult = n.new("ShaderNodeMath")
            mult.operation = "MULTIPLY"
            mult.inputs[1].default_value = strength
            links.new(brick.outputs["Color"], mult.inputs[0])
            links.new(mult.outputs[0], bsdf.inputs["Emission Strength"])
        else:
            bsdf.inputs["Emission Strength"].default_value = strength
    _mats[name] = m
    return m


def _mix(nt, a, b, factor):
    m = nt.nodes.new("ShaderNodeMix")
    m.data_type = "RGBA"
    nt.links.new(a, m.inputs["A"])
    if isinstance(b, tuple):
        m.inputs["B"].default_value = (*b, 1)
    else:
        nt.links.new(b, m.inputs["B"])
    nt.links.new(factor, m.inputs["Factor"])
    return m.outputs["Result"]


def _noise(nt, tex, scale, detail=6.0, stretch=(1, 1, 1), lo=0.45, hi=0.7, amount=1.0):
    """Пятна шума → маска 0..amount; stretch вытягивает пятна (подтёки)."""
    n, links = nt.nodes, nt.links
    vec = tex.outputs["Object"]
    if stretch != (1, 1, 1):
        mp = n.new("ShaderNodeMapping")
        mp.inputs["Scale"].default_value = stretch
        links.new(vec, mp.inputs["Vector"])
        vec = mp.outputs["Vector"]
    nz = n.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = scale
    nz.inputs["Detail"].default_value = detail
    links.new(vec, nz.inputs["Vector"])
    r = n.new("ShaderNodeMapRange")
    r.inputs["From Min"].default_value = lo
    r.inputs["From Max"].default_value = hi
    r.inputs["To Max"].default_value = amount
    links.new(nz.outputs["Fac"], r.inputs["Value"])
    return r.outputs["Result"], nz


def _weathering(nt, tex, color_out, bsdf, color, grime):
    """Износ: ржавые пятна, вертикальные подтёки грязи, стёртая до металла краска на рёбрах,
    рельеф вмятин и царапин."""
    n, links = nt.nodes, nt.links
    # ржавчина пятнами
    rust, _ = _noise(nt, tex, 7.0, 12.0, lo=0.54, hi=0.66, amount=min(1.0, 1.3 * grime))
    color_out = _mix(nt, color_out, (0.2, 0.09, 0.035), rust)
    # подтёки сверху вниз
    streak, _ = _noise(nt, tex, 14.0, 4.0, stretch=(7, 7, 0.5), lo=0.45, hi=0.65, amount=min(1.0, 1.1 * grime))
    color_out = _mix(nt, color_out, (0.035, 0.03, 0.025), streak)
    # стёртые рёбра: нормаль со скруглением расходится с геометрической
    bev = n.new("ShaderNodeBevel")
    bev.samples = 8
    bev.inputs["Radius"].default_value = 0.045
    geo = n.new("ShaderNodeNewGeometry")
    dot = n.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    links.new(bev.outputs["Normal"], dot.inputs[0])
    links.new(geo.outputs["Normal"], dot.inputs[1])
    edge = n.new("ShaderNodeMapRange")
    edge.inputs["From Min"].default_value = 0.99
    edge.inputs["From Max"].default_value = 0.88
    links.new(dot.outputs["Value"], edge.inputs["Value"])
    breakup, _ = _noise(nt, tex, 40.0, 8.0, lo=0.3, hi=0.55)
    wear = n.new("ShaderNodeMath")
    wear.operation = "MULTIPLY"
    links.new(edge.outputs["Result"], wear.inputs[0])
    links.new(breakup, wear.inputs[1])
    bare = tuple(min(1.0, 0.55 + c * 0.25) for c in color)
    color_out = _mix(nt, color_out, bare, wear.outputs[0])
    # пыль на горизонтальных поверхностях
    geo2 = n.new("ShaderNodeSeparateXYZ")
    links.new(geo.outputs["Normal"], geo2.inputs["Vector"])
    up = n.new("ShaderNodeMapRange")
    up.inputs["From Min"].default_value = 0.6
    up.inputs["From Max"].default_value = 0.95
    links.new(geo2.outputs["Z"], up.inputs["Value"])
    dust_n, _ = _noise(nt, tex, 5.0, 6.0, lo=0.35, hi=0.75, amount=0.55 * grime)
    dust = n.new("ShaderNodeMath")
    dust.operation = "MULTIPLY"
    links.new(up.outputs["Result"], dust.inputs[0])
    links.new(dust_n, dust.inputs[1])
    color_out = _mix(nt, color_out, (0.27, 0.23, 0.18), dust.outputs[0])
    # рельеф: мелкие вмятины + царапины
    dents = n.new("ShaderNodeTexNoise")
    dents.inputs["Scale"].default_value = 30.0
    dents.inputs["Detail"].default_value = 12.0
    links.new(tex.outputs["Object"], dents.inputs["Vector"])
    bump = n.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.35
    bump.inputs["Distance"].default_value = 0.02
    links.new(dents.outputs["Fac"], bump.inputs["Height"])
    scr = n.new("ShaderNodeTexWave")
    scr.wave_type = "BANDS"
    scr.inputs["Scale"].default_value = 60.0
    scr.inputs["Distortion"].default_value = 18.0
    scr.inputs["Detail"].default_value = 4.0
    links.new(tex.outputs["Object"], scr.inputs["Vector"])
    bump2 = n.new("ShaderNodeBump")
    bump2.inputs["Strength"].default_value = 0.15
    bump2.inputs["Distance"].default_value = 0.005
    links.new(scr.outputs["Fac"], bump2.inputs["Height"])
    links.new(bump.outputs["Normal"], bump2.inputs["Normal"])
    links.new(bump2.outputs["Normal"], bsdf.inputs["Normal"])
    return color_out


def set_emit(material, strength):
    bsdf = material.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Emission Strength"].default_value = strength


def palette():
    return {
        "steel": mat("steel", (0.42, 0.42, 0.43), 0.75, 0.42, 0.55),
        "dark": mat("dark", (0.16, 0.16, 0.17), 0.7, 0.5, 0.4),
        "plate": mat("plate", (0.30, 0.29, 0.28), 0.65, 0.55, 0.7),
        "rust": mat("rust", (0.34, 0.24, 0.17), 0.3, 0.75, 0.6),
        "brass": mat("brass", (0.55, 0.40, 0.18), 0.9, 0.35, 0.4),
        "concrete": mat("concrete", (0.24, 0.235, 0.22), 0.0, 0.9, 0.8),
        "ceramic": mat("ceramic", (0.62, 0.60, 0.56), 0.0, 0.35, 0.3),
        "black": mat("black", (0.03, 0.03, 0.035), 0.2, 0.6, 0.1),
        "hazard": mat("hazard", (0.62, 0.45, 0.08), 0.2, 0.55, 0.6),
    }


# ---------------------------------------------------------------- тела

def _finish(ob, material, bevel, smooth):
    ob.data.materials.append(material)
    if bevel:
        mod = ob.modifiers.new("bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 2
        mod.limit_method = "ANGLE"
    if smooth:
        for poly in ob.data.polygons:
            poly.use_smooth = smooth == "all" or abs(poly.normal.z) < 0.5
    return ob


def _mesh_object(name, bm):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def box(loc, size, material, bevel=0.03, rot=(0, 0, 0)):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co.x *= size[0]
        v.co.y *= size[1]
        v.co.z *= size[2]
    ob = _mesh_object("box", bm)
    ob.location = loc
    ob.rotation_euler = rot
    return _finish(ob, material, bevel, False)


def cyl(loc, r, h, material, verts=32, bevel=0.02, rot=(0, 0, 0), r2=None):
    """Цилиндр (или усечённый конус при r2) с низом в loc.z, если rot не задан."""
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, segments=verts, radius1=r, radius2=r if r2 is None else r2,
                          depth=h)
    ob = _mesh_object("cyl", bm)
    ob.location = (loc[0], loc[1], loc[2] + (h / 2 if rot == (0, 0, 0) else 0))
    ob.rotation_euler = rot
    return _finish(ob, material, bevel, True)


def torus(loc, major, minor, material, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_torus_add(major_radius=major, minor_radius=minor, major_segments=48,
                                     minor_segments=16, location=loc, rotation=rot)
    ob = bpy.context.active_object
    return _finish(ob, material, 0, "all")


def sphere(loc, r, material, scale=(1, 1, 1)):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r, location=loc, segments=32, ring_count=16)
    ob = bpy.context.active_object
    ob.scale = scale
    return _finish(ob, material, 0, "all")


def rod(a, b, r, material, verts=12):
    a, b = Vector(a), Vector(b)
    d = b - a
    ob = cyl((0, 0, 0), r, d.length, material, verts=verts, bevel=0, rot=(0.0001, 0, 0))
    ob.location = (a + b) / 2
    ob.rotation_euler = d.to_track_quat("Z", "Y").to_euler()
    return ob


def bolts(center, radius, count, z, material, r=0.035, phase=0.0):
    for i in range(count):
        a = phase + 2 * math.pi * i / count
        cyl((center[0] + radius * math.cos(a), center[1] + radius * math.sin(a), z), r, 0.04, material,
            verts=6, bevel=0)


def paraboloid(radius, depth, material, rings=12, segs=48):
    bm = bmesh.new()
    center = bm.verts.new((0, 0, 0))
    prev = None
    rows = []
    for i in range(1, rings + 1):
        rr = radius * i / rings
        z = depth * (rr / radius) ** 2
        rows.append([bm.verts.new((rr * math.cos(2 * math.pi * j / segs), rr * math.sin(2 * math.pi * j / segs), z))
                     for j in range(segs)])
    for j in range(segs):
        bm.faces.new((center, rows[0][j], rows[0][(j + 1) % segs]))
    for i in range(1, rings):
        prev, cur = rows[i - 1], rows[i]
        for j in range(segs):
            bm.faces.new((prev[j], cur[j], cur[(j + 1) % segs], prev[(j + 1) % segs]))
    ob = _mesh_object("dish", bm)
    sol = ob.modifiers.new("solid", "SOLIDIFY")
    sol.thickness = 0.05
    return _finish(ob, material, 0, "all")


# ---------------------------------------------------------------- постройки

def storm_stabilizer(p):
    """Echaris, 3×3. Разрядник с изоляторами под тором поля; гасит шторм вокруг."""
    violet = mat("violet", (0.2, 0.15, 0.3), 0.3, 0.3, 0.1, emission=(0.55, 0.35, 1.0), strength=1.0)
    glass = mat("vglass", (0.25, 0.2, 0.35), 0.1, 0.15, 0.0, emission=(0.6, 0.45, 1.0), strength=0.8)
    box((0, 0, 0.17), (2.8, 2.8, 0.34), p["concrete"], 0.05)
    box((0, 0, 0.42), (2.3, 2.3, 0.18), p["plate"], 0.04)
    for sx in (-1, 1):
        for sy in (-1, 1):
            box((sx * 1.15, sy * 1.15, 0.45), (0.55, 0.55, 0.28), p["hazard"], 0.04)
            bolts((sx * 1.15, sy * 1.15), 0.18, 4, 0.59, p["dark"], phase=math.pi / 4)
            rod((sx * 1.1, sy * 1.1, 0.6), (sx * 0.62, sy * 0.62, 2.3), 0.07, p["steel"])
    # конденсаторные банки по бокам
    for x in (-0.85, 0.85):
        cyl((x, -0.75, 0.51), 0.24, 0.55, p["steel"], bevel=0.03)
        cyl((x, -0.75, 1.06), 0.12, 0.08, p["ceramic"], bevel=0.01)
    cyl((0, 0, 0.51), 0.55, 0.3, p["dark"], verts=8, bevel=0.03)
    cyl((0, 0, 0.8), 0.28, 1.5, p["steel"], bevel=0.02)
    for i in range(6):
        cyl((0, 0, 0.95 + i * 0.2), 0.48 - i * 0.025, 0.08, p["ceramic"], bevel=0.02)
    torus((0, 0, 2.35), 0.72, 0.2, p["steel"])
    torus((0, 0, 2.35), 0.72, 0.21, glass, rot=(0, 0, 0)).scale = (1, 1, 0.35)
    sphere((0, 0, 2.38), 0.3, violet)
    # три сгустка поля бегут по кольцу, ядро пульсирует
    spin = bpy.data.objects.new("spin", None)
    bpy.context.scene.collection.objects.link(spin)
    spin.location = (0, 0, 2.35)
    spark = mat("spark", (0.3, 0.2, 0.5), 0.0, 0.3, 0.0, emission=(0.75, 0.6, 1.0), strength=1.4)
    for i in range(3):
        a = 2 * math.pi * i / 3
        sphere((0.72 * math.cos(a), 0.72 * math.sin(a), 0.15), 0.09, spark).parent = spin

    def animate(t):
        spin.rotation_euler = (0, 0, 2 * math.pi * t / 3)
        set_emit(violet, 0.7 + 0.6 * (0.5 + 0.5 * math.sin(2 * math.pi * t * 2)))
        set_emit(glass, 0.5 + 0.5 * (0.5 + 0.5 * math.sin(2 * math.pi * t * 2 + 1.0)))
    ANIM.append(animate)


def storm_anchor(p):
    """Aquara, 2×2. Банка-накопитель с рёбрами, притянутая к фундаменту скобами и тросами."""
    box((0, 0, 0.16), (1.95, 1.95, 0.32), p["concrete"], 0.05)
    for sx in (-1, 1):
        for sy in (-1, 1):
            box((sx * 0.78, sy * 0.78, 0.42), (0.32, 0.32, 0.22), p["dark"], 0.03)
            sphere((sx * 0.78, sy * 0.78, 0.56), 0.07, p["steel"])
            rod((sx * 0.78, sy * 0.78, 0.56), (sx * 0.42, sy * 0.42, 1.55), 0.035, p["dark"])
    cyl((0, 0, 0.32), 0.72, 0.2, p["plate"], bevel=0.03)
    cyl((0, 0, 0.52), 0.58, 1.25, p["steel"], bevel=0.02)
    for i in range(16):
        a = 2 * math.pi * i / 16
        box((0.62 * math.cos(a), 0.62 * math.sin(a), 1.12), (0.12, 0.05, 1.0), p["plate"], 0.015, rot=(0, 0, a))
    bands = []
    for i, z in enumerate((0.62, 1.66)):
        band = mat(f"cyan{i}", (0.1, 0.25, 0.3), 0.2, 0.3, 0.0, emission=(0.25, 0.8, 1.0), strength=1.6)
        cyl((0, 0, z), 0.66, 0.09, band, bevel=0.01)
        bands.append(band)

    def animate(t):
        # разряд: волна яркости бежит от нижнего пояса к верхнему
        for i, band in enumerate(bands):
            set_emit(band, 0.5 + 1.4 * max(0.0, math.sin(2 * math.pi * (t - i * 0.25))))
    ANIM.append(animate)
    PARTS["idle"] = lambda: [set_emit(b, 0.35) for b in bands]
    cyl((0, 0, 1.77), 0.66, 0.12, p["dark"], bevel=0.03)
    cyl((0, 0, 1.89), 0.5, 0.12, p["plate"], verts=8, bevel=0.03)
    bolts((0, 0), 0.58, 12, 1.89, p["steel"])
    # швартовная петля — «якорь»
    torus((0, 0, 2.2), 0.2, 0.06, p["brass"], rot=(math.pi / 2, 0, 0))
    box((0, 0, 2.02), (0.18, 0.22, 0.14), p["dark"], 0.02)
    for x in (-0.3, 0.3):
        cyl((x, 0.15, 2.01), 0.06, 0.16, p["ceramic"], bevel=0.01)


def _terminal(p, accent):
    """Корпус дешифратора 1×1: шкаф с экраном, щелью для карты и решётками."""
    screen = mat("screen" + str(accent), (0.02, 0.02, 0.03), 0.1, 0.2, 0.0, emission=accent, strength=1.6,
                 pattern="data")
    body = mat("body" + str(accent), tuple(0.18 + c * 0.12 for c in accent), 0.55, 0.5, 0.6)
    for sx in (-1, 1):
        for sy in (-1, 1):
            box((sx * 0.36, sy * 0.3, 0.04), (0.14, 0.14, 0.08), p["dark"], 0.01)
    box((0, 0, 0.42), (0.9, 0.78, 0.72), body, 0.04)
    box((0, -0.36, 0.28), (0.92, 0.1, 0.12), p["hazard"], 0.02)
    box((0, -0.395, 0.52), (0.68, 0.02, 0.34), p["black"], 0.01)
    box((0, -0.4, 0.52), (0.6, 0.27, 0.02), screen, 0.0, rot=(math.pi / 2, 0, 0))
    for i in range(5):
        box((0.455, -0.2 + i * 0.1, 0.45), (0.02, 0.05, 0.42), p["dark"], 0.005)
    box((0, 0.05, 0.8), (0.6, 0.5, 0.06), p["plate"], 0.02)
    box((-0.05, 0.05, 0.84), (0.42, 0.08, 0.03), p["black"], 0.0)
    card = mat("card", (0.62, 0.58, 0.46), 0.0, 0.5, 0.3)
    box((-0.05, 0.05, 0.93), (0.3, 0.025, 0.2), card, 0.008)
    box((-0.05, 0.036, 0.96), (0.18, 0.01, 0.05), p["brass"], 0.0)
    cyl((0.33, -0.1, 0.83), 0.05, 0.05, mat("lamp", (0.1, 0.3, 0.1), 0, 0.3, 0, emission=(0.3, 1, 0.4), strength=1.5), bevel=0)


def decipherer(p):
    _terminal(p, (0.6, 0.45, 1.0))


def auto_decipherer(p):
    """Тот же шкаф, но с подающим манипулятором и мотором сверху."""
    _terminal(p, (0.5, 0.4, 1.0))
    blue = mat("inserter", (0.12, 0.28, 0.55), 0.4, 0.45, 0.5)
    cyl((0.28, 0.22, 0.83), 0.12, 0.1, p["dark"], bevel=0.01)
    rod((0.28, 0.22, 0.93), (0.22, -0.05, 1.25), 0.035, blue)
    rod((0.22, -0.05, 1.25), (0.0, -0.05, 1.1), 0.03, blue)
    box((0.0, -0.05, 1.08), (0.08, 0.08, 0.06), p["dark"], 0.01)
    cyl((-0.3, 0.3, 0.83), 0.1, 0.18, p["steel"], bevel=0.01)
    for i in range(8):
        a = 2 * math.pi * i / 8
        box((-0.3 + 0.13 * math.cos(a), 0.3 + 0.13 * math.sin(a), 0.92), (0.05, 0.04, 0.16), p["brass"], 0.005,
            rot=(0, 0, a))


def planetary_scanner(p):
    """3×3. Глубинный сканер: поворотная платформа и большая решётчатая тарелка, смотрящая в небо."""
    cyan = mat("scan", (0.1, 0.3, 0.35), 0.2, 0.3, 0.0, emission=(0.4, 0.9, 1.0), strength=1.2)
    cyl((0, 0, 0), 1.35, 0.32, p["concrete"], verts=8, bevel=0.04)
    cyl((0, 0, 0.32), 1.0, 0.14, p["hazard"], verts=48, bevel=0.02)
    cyl((0, 0, 0.46), 0.9, 0.1, p["dark"], verts=48, bevel=0.02)
    bolts((0, 0), 0.82, 16, 0.56, p["steel"])
    before = set(bpy.context.scene.objects)
    box((0, 0.05, 0.85), (0.9, 0.9, 0.6), p["plate"], 0.05)
    for x in (-0.42, 0.42):
        box((x, 0.05, 1.35), (0.14, 0.4, 0.75), p["steel"], 0.03)
    box((0, -0.41, 0.85), (0.5, 0.02, 0.3), p["dark"], 0.01)
    dish_mat = p["steel"]
    dish = paraboloid(1.45, 0.6, dish_mat)
    rim = torus((0, 0, 0.6), 1.45, 0.05, p["dark"])
    feet = []
    for i in range(3):
        a = math.pi / 2 + 2 * math.pi * i / 3
        feet.append(rod((1.4 * math.cos(a), 1.4 * math.sin(a), 0.6), (0, 0, 1.3), 0.03, p["dark"]))
    horn = cyl((0, 0, 1.22), 0.1, 0.18, p["dark"], bevel=0.01)
    bulb = sphere((0, 0, 1.36), 0.08, cyan)
    root = bpy.data.objects.new("dish_root", None)
    bpy.context.scene.collection.objects.link(root)
    for ob in [dish, rim, horn, bulb, *feet]:
        ob.parent = root
    root.location = (0, 0.15, 1.45)
    root.rotation_euler = (math.radians(14), math.radians(30), 0)
    # поворотная часть: всё, что поставлено на платформу
    turret = bpy.data.objects.new("turret", None)
    bpy.context.scene.collection.objects.link(turret)
    for ob in set(bpy.context.scene.objects) - before:
        if ob.parent is None and ob is not turret:
            ob.parent = turret
    PARTS["turret"] = turret


BUILDS = {
    "storm-stabilizer": storm_stabilizer,
    "storm-anchor": storm_anchor,
    "decipherer": decipherer,
    "auto-decipherer": auto_decipherer,
    "planetary-scanner": planetary_scanner,
}


def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    names = args or list(BUILDS)
    for name in names:
        _mats.clear()
        ANIM.clear()
        PARTS.clear()
        cam = reset()
        BUILDS[name](palette())
        bpy.context.view_layer.update()
        frame(cam)
        bpy.context.scene.render.filepath = f"{OUT}/{name}.png"
        bpy.ops.render.render(write_still=True)
        print("rendered", name)


if __name__ == "__main__":
    main()
