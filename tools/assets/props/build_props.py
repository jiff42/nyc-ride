"""Generate priority NYC street props and trees (CC0 procedural, Blender 4.5).

Outputs GLB models (LOD0 / LOD1 / optional LOD2) matching docs/world-asset-list.md:
  - lamp_cobra      9.0 m  (<= 600 / 80 tris)
  - lamp_park       3.6 m  (<= 800 / 80 tris)
  - hydrant         0.8 m  (<= 600 / 60 tris)
  - bench_park      1.8 m  (<= 800 / 100 tris)
  - signal_mast     6.2 m  (<= 1200 / 220 tris)
  - trash_basket    0.9 m  (<= 450 / 90 tris)
  - bus_shelter     3.8 m  (<= 1200 / 260 tris)
  - subway_entrance 4.2 m  (<= 1400 / 320 tris)
  - awning_store    3.6 m  (<= 280 / 60 tris)
  - bike_rack       0.85 m (<= 320 / 80 tris)
  - muni_meter      1.55 m (<= 320 / 80 tris)
  - cafe_table      2.35 m (<= 900 / 200 tris)
  - tree_plane     16.0 m  (<= 4000 / 900 / 12 tris, 1 bark + 1 alpha-mask leaf mat)
  - tree_elm       18.0 m  (<= 4000 / 900 / 12 tris, 1 bark + 1 alpha-mask leaf mat)

Usage:
  blender --background --python-exit-code 1 --python tools/assets/props/build_props.py -- --out game/assets/models/props
"""
import argparse
import json
import math
import os
import random
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser()
    p.add_argument("--out", default="game/assets/models/props")
    p.add_argument("--tex-dir", default="/tmp/nyc_prop_tex")
    return p.parse_args(argv)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_pbr_mat(name, base_color=(0.5, 0.5, 0.5, 1.0), metallic=0.0, roughness=0.65,
                 emission=None, emission_strength=0.0, use_vcol=False):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = base_color
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if use_vcol:
        vc = nt.nodes.new("ShaderNodeVertexColor")
        vc.layer_name = "Col"
        nt.links.new(vc.outputs["Color"], bsdf.inputs["Base Color"])
    if emission is not None and emission_strength > 0.0:
        bsdf.inputs["Emission Color"].default_value = emission
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def make_tex_mat(name, img_path, roughness=0.82, alpha_clip=False, double_sided=False):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    mat.use_backface_culling = not double_sided
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = roughness
    tex = nt.nodes.new("ShaderNodeTexImage")
    img = bpy.data.images.load(str(img_path))
    img.pack()
    tex.image = img
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    if alpha_clip:
        nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
        mat.blend_method = "CLIP" if hasattr(mat, "blend_method") else "OPAQUE"
        if hasattr(mat, "alpha_threshold"):
            mat.alpha_threshold = 0.42
        # Blender 4.2+ glTF exporter honors surface alphaMode MASK when using Greater Than or alpha_threshold
        gt = nt.nodes.new("ShaderNodeMath")
        gt.operation = "GREATER_THAN"
        gt.inputs[1].default_value = 0.42
        nt.links.new(tex.outputs["Alpha"], gt.inputs[0])
        nt.links.new(gt.outputs["Value"], bsdf.inputs["Alpha"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def paint_vcol(mesh, rgba):
    ca = mesh.color_attributes.get("Col")
    if ca is None:
        ca = mesh.color_attributes.new(name="Col", type="BYTE_COLOR", domain="CORNER")
    c = (rgba[0], rgba[1], rgba[2], rgba[3] if len(rgba) > 3 else 1.0)
    for i in range(len(ca.data)):
        ca.data[i].color = c


def add_tube(bm, pts, radii, segs=8, cap_start=False, cap_end=False, uv_scale_v=1.0, mat_index=0):
    uv_layer = bm.loops.layers.uv.verify()
    rings = []
    acc_v = 0.0
    vs = [0.0]
    for i in range(1, len(pts)):
        acc_v += (pts[i] - pts[i - 1]).length * uv_scale_v
        vs.append(acc_v)
    for i, (p, r) in enumerate(zip(pts, radii)):
        if i == 0:
            t = (pts[1] - pts[0]).normalized()
        elif i == len(pts) - 1:
            t = (pts[-1] - pts[-2]).normalized()
        else:
            t = ((pts[i] - pts[i - 1]).normalized() + (pts[i + 1] - pts[i]).normalized()).normalized()
        ref = Vector((1, 0, 0)) if abs(t.x) < 0.85 else Vector((0, 1, 0))
        u = t.cross(ref).normalized()
        v = t.cross(u).normalized()
        ring = []
        for s in range(segs):
            a = 2.0 * math.pi * s / segs
            co = p + (u * math.cos(a) + v * math.sin(a)) * r
            ring.append(bm.verts.new(co))
        rings.append(ring)
    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((r0[s], r0[sn], r1[sn], r1[s]))
            f.material_index = mat_index
            f.smooth = True
            u0, u1 = s / segs, (s + 1) / segs
            f.loops[0][uv_layer].uv = (u0, vs[i])
            f.loops[1][uv_layer].uv = (u1, vs[i])
            f.loops[2][uv_layer].uv = (u1, vs[i + 1])
            f.loops[3][uv_layer].uv = (u0, vs[i + 1])
    if cap_start:
        f = bm.faces.new(rings[0][::-1])
        f.material_index = mat_index
    if cap_end:
        f = bm.faces.new(rings[-1])
        f.material_index = mat_index


def add_box(bm, center, size, rot=None, mat_index=0, col_rgba=None):
    sx, sy, sz = size
    m = Matrix.Translation(center)
    if rot is not None:
        m = m @ rot.to_4x4()
    m = m @ Matrix.Diagonal((sx, sy, sz, 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    verts = set(res["verts"])
    for f in bm.faces:
        if all(v in verts for v in f.verts):
            f.material_index = mat_index
            f.smooth = False
            if col_rgba is not None:
                cl = bm.loops.layers.color.verify()
                for lp in f.loops:
                    lp[cl] = col_rgba


def set_face_col(faces, bm, rgba):
    cl = bm.loops.layers.color.verify()
    for f in faces:
        for lp in f.loops:
            lp[cl] = rgba


def add_lathe(bm, profile, segs=12, mat_index=0, col_rgba=None, smooth=True):
    """profile: list of (radius, z) from bottom to top."""
    cl = bm.loops.layers.color.verify()
    rings = []
    for r, z in profile:
        if r <= 1e-5:
            rings.append([bm.verts.new(Vector((0.0, 0.0, z)))])
        else:
            rings.append([
                bm.verts.new(Vector((r * math.cos(2 * math.pi * s / segs), r * math.sin(2 * math.pi * s / segs), z)))
                for s in range(segs)
            ])
    created = []
    for i in range(len(rings) - 1):
        a, b = rings[i], rings[i + 1]
        if len(a) == 1 and len(b) > 1:
            for s in range(segs):
                sn = (s + 1) % segs
                created.append(bm.faces.new((a[0], b[sn], b[s])))
        elif len(a) > 1 and len(b) == 1:
            for s in range(segs):
                sn = (s + 1) % segs
                created.append(bm.faces.new((a[s], a[sn], b[0])))
        elif len(a) > 1 and len(b) > 1:
            for s in range(segs):
                sn = (s + 1) % segs
                created.append(bm.faces.new((a[s], a[sn], b[sn], b[s])))
    for f in created:
        f.material_index = mat_index
        f.smooth = smooth
        if col_rgba is not None:
            for lp in f.loops:
                lp[cl] = col_rgba


def finalize_and_export(bm, mats, name, out_path):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    for m in mats:
        mesh.materials.append(m)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    tris = sum(max(0, len(p.vertices) - 2) for p in mesh.polygons)
    zs = [v.co.z for v in mesh.vertices]
    xs = [v.co.x for v in mesh.vertices]
    ys = [v.co.y for v in mesh.vertices]
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
    )
    print(f"  {Path(out_path).name:22s} tris={tris:5d} h={max(zs)-min(zs):5.2f}m "
          f"size=({max(xs)-min(xs):.2f},{max(ys)-min(ys):.2f},{max(zs)-min(zs):.2f}) "
          f"bytes={os.path.getsize(out_path)}", flush=True)
    return tris


def _save_rgba_png(path, rgba_u8):
    h, w, _ = rgba_u8.shape
    img = bpy.data.images.new("_tmp_tex", width=w, height=h, alpha=True)
    # Blender expects bottom-to-top flat float RGBA
    flipped = np.flipud(rgba_u8).astype(np.float32) / 255.0
    img.pixels.foreach_set(flipped.ravel())
    img.filepath_raw = str(path)
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


def generate_bark_texture(path, base_rgb, patch_rgb, seed=1):
    rng = np.random.default_rng(seed)
    w, h = 256, 256
    arr = np.zeros((h, w, 3), dtype=np.float32)
    arr[:] = base_rgb
    x = np.linspace(0, 1, w)[None, :]
    y = np.linspace(0, 1, h)[:, None]
    furrow = np.sin(x * 26 * math.pi + np.sin(y * 8 * math.pi) * 1.4) * 0.5 + 0.5
    noise = rng.normal(0.0, 0.06, (h, w))
    arr *= (0.78 + 0.34 * furrow[:, :, None] + noise[:, :, None])
    if patch_rgb is not None:
        # Smooth multi-sine mottled patches (London plane exfoliating bark)
        m = (
            np.sin(x * 5.0 * math.pi + seed) * np.cos(y * 4.0 * math.pi + seed * 0.7)
            + 0.6 * np.sin((x + y) * 7.0 * math.pi - seed)
            + 0.35 * np.cos((x - y * 1.3) * 11.0 * math.pi)
        )
        mask = np.clip((m - 0.35) * 2.2, 0.0, 0.85)[:, :, None]
        arr = arr * (1.0 - mask) + np.array(patch_rgb)[None, None, :] * mask
    rgba = np.ones((h, w, 4), dtype=np.uint8) * 255
    rgba[:, :, :3] = np.clip(arr * 255, 0, 255).astype(np.uint8)
    _save_rgba_png(path, rgba)


def generate_leaf_card_texture(path, leaf_rgb_a, leaf_rgb_b, seed=1):
    rng = random.Random(seed)
    w, h = 512, 512
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    rgba = np.zeros((h, w, 4), dtype=np.uint8)

    # Branching central twig + secondary shoots
    main_x = w * 0.5 + np.sin((yy / h) * math.pi * 1.4 + seed) * 14.0
    twig = (np.abs(xx - main_x) < 4.0) & (yy > 54) & (yy < h - 10)
    rgba[twig] = (72, 55, 36, 255)
    for sy_frac, side, ang_d in ((0.76, -1, 0.58), (0.64, 1, 0.52), (0.50, -1, 0.62), (0.38, 1, 0.56), (0.28, -1, 0.45)):
        y0 = h * sy_frac
        x0 = float(w * 0.5 + math.sin(sy_frac * math.pi * 1.4 + seed) * 14.0)
        dx_s = xx - x0
        dy_s = yy - y0
        ux = dx_s * side * math.cos(ang_d) - dy_s * math.sin(ang_d)
        vy = dx_s * side * math.sin(ang_d) + dy_s * math.cos(ang_d)
        shoot = (ux > 0) & (ux < 155) & (np.abs(vy) < 2.6 * (1.0 - ux / 210.0))
        rgba[shoot] = (78, 60, 40, 255)

    # Multi-layered serrated leaf cluster with sunlit outer & shaded inner depth
    for i in range(96):
        ang = rng.uniform(0, math.tau)
        rad_n = rng.random() ** 0.62
        rad = rad_n * 188.0
        cx = w * 0.5 + math.cos(ang) * rad * 0.94
        cy = h * 0.47 + math.sin(ang) * rad * 0.88
        if cx < 38 or cx > w - 38 or cy < 36 or cy > h - 44:
            continue
        rx = rng.uniform(28.0, 52.0)
        ry = rng.uniform(17.0, 32.0)
        la = ang + rng.uniform(-0.75, 0.75)
        ca, sa = math.cos(la), math.sin(la)
        dx = xx - cx
        dy = yy - cy
        u = dx * ca + dy * sa
        v = -dx * sa + dy * ca
        # Serrated pointed-ovate silhouette
        u_norm = np.clip(u / rx, -1.0, 1.0)
        theta = np.arctan2(v, u)
        serr = 1.0 + 0.095 * np.sin(theta * 11.0 + i)
        taper = 1.0 - 0.30 * np.abs(u_norm) - 0.14 * u_norm
        ell = (u / (rx * serr)) ** 2 + (v / np.maximum(ry * taper * serr, 2.0)) ** 2
        mask = ell <= 1.0

        # Depth shading: inner leaves cooler/darker, outer sunlit tips brighter/warmer
        t = rng.random()
        depth_shade = 0.68 + 0.40 * rad_n + 0.12 * (1.0 - cy / h)
        local_var = rng.uniform(0.90, 1.12)
        shade = depth_shade * local_var
        vein = np.exp(-((v / 2.2) ** 2)) * (u > -rx * 0.7) * (u < rx * 0.75)
        tip_grad = 0.86 + 0.24 * np.clip(u_norm * 0.5 + 0.5, 0.0, 1.0)
        base_r = leaf_rgb_a[0] * (1 - t) + leaf_rgb_b[0] * t
        base_g = leaf_rgb_a[1] * (1 - t) + leaf_rgb_b[1] * t
        base_b = leaf_rgb_a[2] * (1 - t) + leaf_rgb_b[2] * t
        r_ch = np.clip((base_r * shade * tip_grad + vein * 18.0), 0, 255).astype(np.uint8)
        g_ch = np.clip((base_g * shade * tip_grad + vein * 24.0), 0, 255).astype(np.uint8)
        b_ch = np.clip((base_b * shade * tip_grad + vein * 8.0), 0, 255).astype(np.uint8)
        rgba[mask, 0] = r_ch[mask]
        rgba[mask, 1] = g_ch[mask]
        rgba[mask, 2] = b_ch[mask]
        rgba[mask, 3] = 255

    # Bleed colour into transparent texels to eliminate dark mipmap fringes
    opaque = rgba[:, :, 3] > 20
    if opaque.any():
        mean_col = rgba[opaque, :3].mean(axis=0).astype(np.uint8)
        rgba[~opaque, :3] = mean_col
    _save_rgba_png(path, rgba)


def build_lamp_cobra(out_dir):
    """9.0 m NYC cobra-head streetlight."""
    for lod, segs, arm_pts in (
        ("", 8, 7),
        ("_lod1", 5, 3),
    ):
        clear_scene()
        metal = make_pbr_mat("LampMetal", (0.28, 0.30, 0.32, 1.0), metallic=0.82, roughness=0.42)
        lens = make_pbr_mat("LampLens", (0.95, 0.92, 0.82, 1.0), metallic=0.0, roughness=0.25,
                            emission=(1.0, 0.90, 0.68, 1.0), emission_strength=0.6)
        bm = bmesh.new()
        # Base flange + tapered shaft up to 8.4 m
        prof = [
            (0.24, 0.0), (0.24, 0.06), (0.18, 0.12), (0.17, 0.72),
            (0.13, 0.85), (0.11, 3.8), (0.075, 8.2), (0.065, 8.55),
        ]
        if lod:
            prof = [(0.20, 0.0), (0.14, 0.7), (0.075, 8.55)]
        add_lathe(bm, prof, segs=segs, mat_index=0, smooth=True)
        # Curved mast arm extending along -Y (forward in glTF -Z)
        pts = []
        rads = []
        for i in range(arm_pts):
            t = i / (arm_pts - 1)
            y = -t * 2.15
            z = 8.45 + math.sin(t * math.pi * 0.68) * 0.52
            pts.append(Vector((0.0, y, z)))
            rads.append(0.055 * (1.0 - 0.32 * t))
        add_tube(bm, pts, rads, segs=max(4, segs - 2), cap_end=True, mat_index=0)
        # Cobra luminaire hood + glowing bottom lens
        tip = pts[-1]
        add_box(bm, tip + Vector((0.0, -0.34, 0.02)), (0.34, 0.76, 0.14), mat_index=0)
        add_box(bm, tip + Vector((0.0, -0.36, -0.055)), (0.28, 0.62, 0.03), mat_index=1)
        finalize_and_export(bm, [metal, lens], "lamp_cobra", out_dir / f"lamp_cobra{lod}.glb")


def build_lamp_park(out_dir):
    """3.6 m Central Park heritage cast-iron lamppost with glass globe."""
    for lod, segs, g_prof in (
        ("", 10, [(0.11, 3.00), (0.19, 3.12), (0.22, 3.26), (0.18, 3.41), (0.09, 3.49)]),
        ("_lod1", 6, [(0.11, 3.00), (0.22, 3.26), (0.09, 3.49)]),
    ):
        clear_scene()
        iron = make_pbr_mat("CastIron", (0.10, 0.14, 0.11, 1.0), metallic=0.72, roughness=0.48)
        globe = make_pbr_mat("LampGlobe", (0.96, 0.94, 0.88, 1.0), metallic=0.0, roughness=0.18,
                             emission=(1.0, 0.86, 0.60, 1.0), emission_strength=0.5)
        bm = bmesh.new()
        prof = [
            (0.24, 0.0), (0.24, 0.08), (0.19, 0.14), (0.16, 0.55), (0.19, 0.62),
            (0.11, 0.76), (0.085, 2.40), (0.12, 2.52), (0.09, 2.66), (0.13, 2.94), (0.11, 3.00),
        ]
        if lod:
            prof = [(0.22, 0.0), (0.12, 0.75), (0.085, 2.98)]
        add_lathe(bm, prof, segs=segs, mat_index=0, smooth=True)
        add_lathe(bm, g_prof, segs=segs, mat_index=1, smooth=True)
        # Bronze finial cap
        add_lathe(bm, [(0.10, 3.48), (0.13, 3.50), (0.04, 3.56), (0.0, 3.60)], segs=max(6, segs), mat_index=0)
        finalize_and_export(bm, [iron, globe], "lamp_park", out_dir / f"lamp_park{lod}.glb")


def build_hydrant(out_dir):
    """0.8 m classic NYC fire hydrant (matte charcoal-red body, silver bonnet & brass caps)."""
    for lod, segs in (("", 10), ("_lod1", 6)):
        clear_scene()
        body_mat = make_pbr_mat("HydrantBody", (0.58, 0.09, 0.07, 1.0), metallic=0.35, roughness=0.45)
        trim_mat = make_pbr_mat("HydrantTrim", (0.72, 0.74, 0.76, 1.0), metallic=0.80, roughness=0.36)
        bm = bmesh.new()
        body_prof = [
            (0.16, 0.0), (0.16, 0.06), (0.125, 0.08), (0.115, 0.56), (0.145, 0.58), (0.145, 0.62),
        ]
        bonnet_prof = [
            (0.135, 0.62), (0.12, 0.69), (0.08, 0.735), (0.042, 0.745), (0.038, 0.80), (0.0, 0.805),
        ]
        if lod:
            body_prof = [(0.15, 0.0), (0.115, 0.60)]
            bonnet_prof = [(0.13, 0.60), (0.05, 0.75), (0.0, 0.80)]
        add_lathe(bm, body_prof, segs=segs, mat_index=0)
        add_lathe(bm, bonnet_prof, segs=segs, mat_index=1)
        n_seg = max(6, segs - 2) if lod == "" else 4
        # Front pumper nozzle (-Y) + 2 side hose nozzles (+/-X)
        add_tube(bm, [Vector((0, -0.09, 0.42)), Vector((0, -0.20, 0.42))], [0.068, 0.068], segs=n_seg, cap_end=True, mat_index=1)
        add_tube(bm, [Vector((-0.10, 0, 0.45)), Vector((-0.19, 0, 0.45))], [0.048, 0.048], segs=n_seg, cap_end=True, mat_index=1)
        add_tube(bm, [Vector((0.10, 0, 0.45)), Vector((0.19, 0, 0.45))], [0.048, 0.048], segs=n_seg, cap_end=True, mat_index=1)
        finalize_and_export(bm, [body_mat, trim_mat], "hydrant", out_dir / f"hydrant{lod}.glb")


def build_bench_park(out_dir):
    """1.8 m World's Fair Central Park bench (green cast-iron legs + weathered wood slats)."""
    for lod in ("", "_lod1"):
        clear_scene()
        wood_mat = make_pbr_mat("BenchWood", (0.34, 0.24, 0.16, 1.0), metallic=0.0, roughness=0.78)
        iron_mat = make_pbr_mat("BenchIron", (0.10, 0.16, 0.12, 1.0), metallic=0.72, roughness=0.48)
        bm = bmesh.new()
        w = 1.80
        # Three cast-iron leg frames
        frame_xs = (-0.78, 0.0, 0.78) if lod == "" else (-0.78, 0.78)
        for x in frame_xs:
            if lod == "":
                add_box(bm, Vector((x, -0.22, 0.22)), (0.045, 0.055, 0.44), mat_index=1)
                add_box(bm, Vector((x, 0.22, 0.22)), (0.045, 0.055, 0.44), mat_index=1)
                add_box(bm, Vector((x, 0.0, 0.42)), (0.045, 0.48, 0.045), mat_index=1)
                back_rot = Matrix.Rotation(math.radians(-16), 3, "X")
                add_box(bm, Vector((x, 0.27, 0.64)), (0.045, 0.045, 0.46), rot=back_rot, mat_index=1)
                if abs(x) > 0.1:
                    add_box(bm, Vector((x, 0.0, 0.60)), (0.045, 0.42, 0.032), mat_index=1)
                    add_box(bm, Vector((x, -0.20, 0.51)), (0.040, 0.040, 0.18), mat_index=1)
            else:
                add_box(bm, Vector((x, 0.0, 0.22)), (0.05, 0.44, 0.44), mat_index=1)
        # Wood seat slats
        n_seat = 6 if lod == "" else 1
        for i in range(n_seat):
            t = i / (n_seat - 1) if n_seat > 1 else 0.5
            y = -0.21 + t * 0.42
            z = 0.445 + (0.012 if i in (0, n_seat - 1) else 0.0)
            add_box(bm, Vector((0.0, y, z)), (w, 0.055 if lod == "" else 0.44, 0.032 if lod == "" else 0.05), mat_index=0)
        # Wood backrest slats
        n_back = 4 if lod == "" else 1
        back_rot = Matrix.Rotation(math.radians(-16), 3, "X")
        for i in range(n_back):
            t = i / (n_back - 1) if n_back > 1 else 0.5
            z = 0.55 + t * 0.29
            y = 0.23 + t * 0.085
            add_box(bm, Vector((0.0, y, z)), (w, 0.032 if lod == "" else 0.05, 0.068 if lod == "" else 0.38), rot=back_rot, mat_index=0)
        finalize_and_export(bm, [wood_mat, iron_mat], "bench_park", out_dir / f"bench_park{lod}.glb")


def add_leaf_card(bm, center, size, yaw, pitch, roll, mat_index=1):
    uv_layer = bm.loops.layers.uv.verify()
    rot = Matrix.Rotation(yaw, 3, "Z") @ Matrix.Rotation(pitch, 3, "X") @ Matrix.Rotation(roll, 3, "Y")
    hw, hh = size * 0.5, size * 0.5
    corners = [Vector((-hw, 0, -hh)), Vector((hw, 0, -hh)), Vector((hw, 0, hh)), Vector((-hw, 0, hh))]
    uvs = [(0, 0), (1, 0), (1, 1), (0, 1)]
    vs = [bm.verts.new(center + rot @ c) for c in corners]
    f = bm.faces.new(vs)
    f.material_index = mat_index
    f.smooth = False
    for lp, uv in zip(f.loops, uvs):
        lp[uv_layer].uv = uv


def build_tree(out_dir, tex_dir, name, height, trunk_h, crown_r, vase=False, seed=42):
    rng = random.Random(seed)
    bark_path = Path(tex_dir) / f"{name}_bark.png"
    leaf_path = Path(tex_dir) / f"{name}_leaf.png"
    if vase:
        generate_bark_texture(bark_path, (0.28, 0.24, 0.20), None, seed=seed)
        generate_leaf_card_texture(leaf_path, (58, 108, 44), (94, 140, 56), seed=seed)
    else:
        generate_bark_texture(bark_path, (0.34, 0.31, 0.25), (0.58, 0.55, 0.44), seed=seed)
        generate_leaf_card_texture(leaf_path, (64, 114, 46), (104, 148, 58), seed=seed)

    # LOD0 & LOD1: branching trunk + multi-angle alpha-scissor foliage clusters
    for lod, trunk_segs, n_limbs, cards_per_limb in (
        ("", 8, 9 if not vase else 10, 14),
        ("_lod1", 5, 5, 6),
    ):
        clear_scene()
        bark_mat = make_tex_mat(f"{name}_bark", bark_path, roughness=0.92)
        leaf_mat = make_tex_mat(f"{name}_leaf", leaf_path, roughness=0.72, alpha_clip=True, double_sided=True)
        bm = bmesh.new()
        # Trunk with slight flare at base and natural organic curve
        r_base = height * (0.032 if not vase else 0.028)
        t_pts = [
            Vector((0, 0, 0.0)),
            Vector((0.08, -0.05, trunk_h * 0.35)),
            Vector((-0.05, 0.07, trunk_h * 0.72)),
            Vector((0.0, 0.0, trunk_h)),
        ]
        t_rads = [r_base * 1.45, r_base * 0.92, r_base * 0.78, r_base * 0.58]
        if lod == "_lod1":
            t_pts = [t_pts[0], t_pts[2], t_pts[3]]
            t_rads = [t_rads[0], t_rads[2], t_rads[3]]
        add_tube(bm, t_pts, t_rads, segs=trunk_segs, cap_start=True, mat_index=0, uv_scale_v=0.45)

        limb_tips = []
        for i in range(n_limbs):
            az = (i / n_limbs) * math.tau + rng.uniform(-0.22, 0.22)
            base_z = trunk_h * rng.uniform(0.75, 1.0)
            p0 = Vector((0.0, 0.0, base_z))
            if vase:
                # American Elm cathedral arch
                reach = crown_r * rng.uniform(0.72, 1.05)
                top_z = height * rng.uniform(0.76, 0.94)
                p1 = Vector((math.cos(az) * reach * 0.35, math.sin(az) * reach * 0.35, (base_z + top_z) * 0.56))
                p2 = Vector((math.cos(az) * reach * 0.78, math.sin(az) * reach * 0.78, top_z))
                p3 = Vector((math.cos(az) * reach * 1.0, math.sin(az) * reach * 1.0, top_z - rng.uniform(0.5, 1.4)))
                pts = [p0, p1, p2, p3] if lod == "" else [p0, p2, p3]
                rads = [r_base * 0.42, r_base * 0.26, r_base * 0.14, r_base * 0.06] if lod == "" else [r_base * 0.40, r_base * 0.18, r_base * 0.08]
                limb_tips.append(p2)
                limb_tips.append(p3)
            else:
                # London Plane wide spreading crown
                reach = crown_r * rng.uniform(0.65, 1.05)
                top_z = trunk_h + (height - trunk_h) * rng.uniform(0.45, 0.95)
                p1 = Vector((math.cos(az) * reach * 0.5, math.sin(az) * reach * 0.5, (base_z + top_z) * 0.52))
                p2 = Vector((math.cos(az) * reach, math.sin(az) * reach, top_z))
                pts = [p0, p1, p2]
                rads = [r_base * 0.42, r_base * 0.24, r_base * 0.09]
                limb_tips.append(p1.lerp(p2, 0.55))
                limb_tips.append(p2)
            add_tube(bm, pts, rads, segs=max(4, trunk_segs - 2), cap_end=True, mat_index=0, uv_scale_v=0.5)

        # Central leader crown cluster
        limb_tips.append(Vector((0.0, 0.0, height * 0.88)))
        limb_tips.append(Vector((0.0, 0.0, height * 0.72)))

        for tip in limb_tips:
            for _ in range(cards_per_limb // 2):
                off = Vector((
                    rng.uniform(-crown_r * 0.34, crown_r * 0.34),
                    rng.uniform(-crown_r * 0.34, crown_r * 0.34),
                    rng.uniform(-crown_r * 0.24, crown_r * 0.26),
                ))
                sz = rng.uniform(2.6, 4.4) if lod == "" else rng.uniform(3.6, 5.4)
                add_leaf_card(
                    bm, tip + off, sz,
                    rng.uniform(0, math.tau), rng.uniform(-0.65, 0.65), rng.uniform(-0.5, 0.5),
                    mat_index=1,
                )
        finalize_and_export(bm, [bark_mat, leaf_mat], name, out_dir / f"{name}{lod}.glb")

    # LOD2: 2-quad crossed-card impostor (4 triangles, <= 12 target!)
    clear_scene()
    leaf_mat = make_tex_mat(f"{name}_leaf", leaf_path, roughness=0.75, alpha_clip=True, double_sided=True)
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.verify()
    cw = crown_r * 1.15
    for ang in (0.0, math.pi * 0.5):
        r = Matrix.Rotation(ang, 3, "Z")
        corners = [Vector((-cw, 0, height * 0.16)), Vector((cw, 0, height * 0.16)),
                   Vector((cw, 0, height * 1.0)), Vector((-cw, 0, height * 1.0))]
        vs = [bm.verts.new(r @ c) for c in corners]
        f = bm.faces.new(vs)
        f.material_index = 0
        for lp, uv in zip(f.loops, [(0, 0), (1, 0), (1, 1), (0, 1)]):
            lp[uv_layer].uv = uv
    finalize_and_export(bm, [leaf_mat], f"{name}_lod2", out_dir / f"{name}_lod2.glb")


def generate_awning_texture(path, color_a=(22, 68, 48), color_b=(218, 210, 188), stripe_w=24, seed=7):
    rng = np.random.default_rng(seed)
    w, h = 256, 256
    x = np.arange(w)[None, :]
    y = np.arange(h)[:, None]
    stripe = ((x // stripe_w) % 2) == 0
    arr = np.where(stripe[:, :, None], np.array(color_a, dtype=np.float32), np.array(color_b, dtype=np.float32))
    # Subtle woven canvas micro-texture and mild weather darkening near top/bottom hem
    weave = (np.sin(x * 1.8) * 0.5 + np.sin(y * 1.8) * 0.5) * 4.5
    hem = 0.88 + 0.14 * np.sin(np.clip(y / h, 0.0, 1.0) * math.pi)
    noise = rng.normal(0.0, 3.5, (h, w, 1))
    arr = np.clip((arr + weave[:, :, None] + noise) * hem[:, :, None], 0, 255)
    rgba = np.ones((h, w, 4), dtype=np.uint8) * 255
    rgba[:, :, :3] = arr.astype(np.uint8)
    _save_rgba_png(path, rgba)


def generate_poster_texture(path):
    w, h = 256, 384
    arr = np.zeros((h, w, 3), dtype=np.uint8)
    arr[:] = (228, 224, 214)
    # Dark header band
    arr[0:52, :] = (24, 34, 48)
    arr[52:60, :] = (212, 162, 42)
    # Stylized generic abstract transit lines (no real logos)
    arr[90:340, 28:40] = (46, 128, 86)
    arr[90:340, 62:74] = (206, 62, 48)
    arr[110:330, 110:122] = (42, 92, 178)
    arr[150:162, 28:224] = (212, 162, 42)
    arr[236:248, 28:224] = (46, 128, 86)
    arr[354:372, 24:232] = (42, 52, 68)
    # Station dots
    yy, xx = np.mgrid[0:h, 0:w]
    for cx, cy in ((34, 156), (68, 156), (116, 156), (186, 156), (34, 242), (116, 242), (196, 242)):
        m = ((xx - cx) ** 2 + (yy - cy) ** 2) <= 10 ** 2
        arr[m] = (246, 246, 244)
        mi = ((xx - cx) ** 2 + (yy - cy) ** 2) <= 5 ** 2
        arr[mi] = (24, 34, 48)
    rgba = np.ones((h, w, 4), dtype=np.uint8) * 255
    rgba[:, :, :3] = arr
    _save_rgba_png(path, rgba)


def add_uv_box(bm, center, size, rot=None, mat_index=0, uv_scale=(1.0, 1.0)):
    uv_layer = bm.loops.layers.uv.verify()
    sx, sy, sz = size
    m = Matrix.Translation(center)
    if rot is not None:
        m = m @ rot.to_4x4()
    m = m @ Matrix.Diagonal((sx, sy, sz, 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    verts = set(res["verts"])
    for f in bm.faces:
        if all(v in verts for v in f.verts):
            f.material_index = mat_index
            f.smooth = False
            n = f.normal
            ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
            for lp in f.loops:
                co = lp.vert.co - center
                if az >= ax and az >= ay:
                    u, v = co.x / max(sx, 1e-4) + 0.5, co.y / max(sy, 1e-4) + 0.5
                elif ax >= ay:
                    u, v = co.y / max(sy, 1e-4) + 0.5, co.z / max(sz, 1e-4) + 0.5
                else:
                    u, v = co.x / max(sx, 1e-4) + 0.5, co.z / max(sz, 1e-4) + 0.5
                lp[uv_layer].uv = (u * uv_scale[0], v * uv_scale[1])


def build_signal_mast(out_dir):
    """6.2 m NYC yellow cantilevered traffic signal pole, 3-lens head, ped box & street blade."""
    for lod, segs in (("", 8), ("_lod1", 5)):
        clear_scene()
        pole_yellow = make_pbr_mat("SignalYellow", (0.78, 0.58, 0.08, 1.0), metallic=0.45, roughness=0.42)
        housing_dark = make_pbr_mat("SignalHousing", (0.14, 0.16, 0.14, 1.0), metallic=0.55, roughness=0.48)
        red_l = make_pbr_mat("LensRed", (0.95, 0.16, 0.10, 1.0), roughness=0.2, emission=(1.0, 0.18, 0.10, 1.0), emission_strength=1.4)
        amber_l = make_pbr_mat("LensAmber", (0.92, 0.62, 0.08, 1.0), roughness=0.2, emission=(0.95, 0.65, 0.10, 1.0), emission_strength=0.18)
        green_l = make_pbr_mat("LensGreen", (0.12, 0.88, 0.42, 1.0), roughness=0.2, emission=(0.14, 0.92, 0.44, 1.0), emission_strength=1.2)
        blade_mat = make_pbr_mat("StreetBlade", (0.07, 0.31, 0.18, 1.0), metallic=0.2, roughness=0.46)
        bm = bmesh.new()
        prof = [
            (0.22, 0.0), (0.22, 0.08), (0.16, 0.14), (0.14, 0.68), (0.105, 0.78),
            (0.085, 3.8), (0.072, 5.95), (0.055, 6.20), (0.0, 6.23),
        ] if lod == "" else [(0.19, 0.0), (0.11, 0.7), (0.07, 6.20)]
        add_lathe(bm, prof, segs=segs, mat_index=0, smooth=True)
        # Cantilever arm extending over road (-Y)
        arm_pts = [Vector((0, 0, 5.55)), Vector((0, -1.6, 5.82)), Vector((0, -3.15, 5.86))] if lod == "" else [Vector((0, 0, 5.60)), Vector((0, -3.15, 5.86))]
        add_tube(bm, arm_pts, [0.068, 0.056, 0.046] if lod == "" else [0.064, 0.046], segs=max(4, segs - 2), cap_end=True, mat_index=0)
        # Primary suspended 3-lens head at tip of arm
        head_c = Vector((0, -2.85, 5.26))
        add_box(bm, head_c, (0.36, 0.28, 0.96), mat_index=0)
        add_box(bm, head_c + Vector((0, -0.02, 0.0)), (0.30, 0.26, 0.88), mat_index=1)
        for dz, mi in ((0.28, 2), (0.0, 3), (-0.28, 4)):
            add_box(bm, head_c + Vector((0, -0.14, dz)), (0.20, 0.05, 0.20), mat_index=mi)
            if lod == "":
                add_box(bm, head_c + Vector((0, -0.21, dz + 0.09)), (0.22, 0.14, 0.03), mat_index=1)
        # Lower side-mounted pole signal head (facing -Y) + pedestrian box
        if lod == "":
            add_box(bm, Vector((0.20, -0.02, 3.65)), (0.28, 0.24, 0.78), mat_index=0)
            add_box(bm, Vector((0.20, -0.13, 3.90)), (0.16, 0.04, 0.16), mat_index=2)
            add_box(bm, Vector((0.20, -0.13, 3.65)), (0.16, 0.04, 0.16), mat_index=3)
            add_box(bm, Vector((0.20, -0.13, 3.40)), (0.16, 0.04, 0.16), mat_index=4)
            # Pedestrian walk/don't-walk box
            add_box(bm, Vector((-0.24, -0.02, 2.55)), (0.30, 0.22, 0.34), mat_index=1)
            add_box(bm, Vector((-0.24, -0.14, 2.55)), (0.22, 0.02, 0.26), mat_index=3)
            # Green NYC street name blade
            add_box(bm, Vector((0.0, -0.78, 5.20)), (0.04, 1.15, 0.24), mat_index=5)
            add_box(bm, Vector((0.52, 0.0, 5.20)), (0.98, 0.04, 0.24), mat_index=5)
        else:
            add_box(bm, Vector((0.0, -0.72, 5.20)), (0.05, 1.05, 0.24), mat_index=5)
        finalize_and_export(bm, [pole_yellow, housing_dark, red_l, amber_l, green_l, blade_mat], "signal_mast", out_dir / f"signal_mast{lod}.glb")


def build_trash_basket(out_dir):
    """0.9 m dark-green NYC wire-mesh litter basket."""
    for lod, segs, n_ribs in (("", 10, 8), ("_lod1", 6, 0)):
        clear_scene()
        green_wire = make_pbr_mat("BasketGreen", (0.09, 0.22, 0.13, 1.0), metallic=0.68, roughness=0.48)
        liner_dark = make_pbr_mat("BasketLiner", (0.06, 0.06, 0.07, 1.0), metallic=0.05, roughness=0.72)
        bm = bmesh.new()
        if lod == "":
            # Bottom ring & recessed dark inner liner
            add_lathe(bm, [(0.0, 0.0), (0.22, 0.0), (0.225, 0.06), (0.28, 0.80), (0.0, 0.78)], segs=segs, mat_index=1, smooth=True)
            # Horizontal reinforcing rings
            for rz, rr in ((0.06, 0.235), (0.30, 0.252), (0.56, 0.270), (0.82, 0.295)):
                pts = [Vector((rr * math.cos(a), rr * math.sin(a), rz)) for a in [i * math.tau / segs for i in range(segs + 1)]]
                add_tube(bm, pts, [0.015] * len(pts), segs=4, mat_index=0)
            # Vertical cage bars
            for i in range(n_ribs):
                a = i * math.tau / n_ribs
                p0 = Vector((0.23 * math.cos(a), 0.23 * math.sin(a), 0.02))
                p1 = Vector((0.295 * math.cos(a), 0.295 * math.sin(a), 0.86))
                add_tube(bm, [p0, p1], [0.012, 0.012], segs=4, cap_end=True, mat_index=0)
            # Top flared rim collar
            add_lathe(bm, [(0.275, 0.80), (0.31, 0.87), (0.295, 0.90), (0.255, 0.86)], segs=segs, mat_index=0, smooth=True)
        else:
            add_lathe(bm, [(0.0, 0.0), (0.23, 0.0), (0.30, 0.88), (0.0, 0.84)], segs=segs, mat_index=0, smooth=True)
        finalize_and_export(bm, [green_wire, liner_dark], "trash_basket", out_dir / f"trash_basket{lod}.glb")


def build_bus_shelter(out_dir, tex_dir):
    """3.8 m NYC dark-steel & glass transit shelter with bench and transit map poster."""
    poster_path = Path(tex_dir) / "shelter_poster.png"
    generate_poster_texture(poster_path)
    for lod in ("", "_lod1"):
        clear_scene()
        steel = make_pbr_mat("ShelterSteel", (0.12, 0.14, 0.15, 1.0), metallic=0.82, roughness=0.38)
        glass = make_pbr_mat("ShelterGlass", (0.62, 0.74, 0.78, 1.0), metallic=0.10, roughness=0.10)
        glass.node_tree.nodes["Principled BSDF"].inputs["Alpha"].default_value = 0.42
        if hasattr(glass, "blend_method"):
            glass.blend_method = "BLEND"
        wood = make_pbr_mat("ShelterWood", (0.36, 0.25, 0.16, 1.0), metallic=0.0, roughness=0.72)
        poster = make_tex_mat("ShelterPoster", poster_path, roughness=0.35)
        bm = bmesh.new()
        w = 3.8
        d = 1.45
        h = 2.55
        # Corner and rear structural posts
        post_xs = (-1.82, -0.60, 0.60, 1.82) if lod == "" else (-1.82, 1.82)
        for px in post_xs:
            add_box(bm, Vector((px, 0.62, h * 0.5)), (0.09, 0.09, h), mat_index=0)
        # Front roof support posts at ends
        for px in (-1.82, 1.82):
            add_box(bm, Vector((px, -0.62, h * 0.5)), (0.09, 0.09, h), mat_index=0)
        # Gently arched cantilevered roof
        roof_tilt = Matrix.Rotation(math.radians(-4), 3, "X")
        add_box(bm, Vector((0.0, 0.0, h + 0.08)), (w + 0.24, d + 0.34, 0.10), rot=roof_tilt, mat_index=0)
        add_box(bm, Vector((0.0, -0.78, h + 0.14)), (w + 0.26, 0.09, 0.14), mat_index=0)
        # Back tinted glass panels & top/bottom mullions
        add_box(bm, Vector((0.0, 0.62, 1.32)), (w - 0.16, 0.03, 1.98), mat_index=1)
        add_box(bm, Vector((0.0, 0.62, 0.28)), (w - 0.16, 0.07, 0.06), mat_index=0)
        add_box(bm, Vector((0.0, 0.62, 2.34)), (w - 0.16, 0.07, 0.06), mat_index=0)
        # Left end illuminated poster adbox (faces -X / +X)
        add_box(bm, Vector((-1.82, 0.0, 1.24)), (0.14, 1.18, 1.72), mat_index=0)
        add_uv_box(bm, Vector((-1.82, 0.0, 1.24)), (0.16, 1.04, 1.54), mat_index=3)
        # Right end partial windbreak glass
        if lod == "":
            add_box(bm, Vector((1.82, 0.0, 1.30)), (0.03, 1.12, 1.92), mat_index=1)
        # Wooden bench inside shelter
        if lod == "":
            for bx in (-1.05, 0.0, 1.05):
                add_box(bm, Vector((bx, 0.30, 0.24)), (0.05, 0.38, 0.44), mat_index=0)
            for i in range(4):
                add_box(bm, Vector((0.0, 0.14 + i * 0.10, 0.47)), (2.40, 0.08, 0.04), mat_index=2)
        else:
            add_box(bm, Vector((0.0, 0.30, 0.46)), (2.40, 0.38, 0.06), mat_index=2)
        finalize_and_export(bm, [steel, glass, wood, poster], "bus_shelter", out_dir / f"bus_shelter{lod}.glb")


def build_subway_entrance(out_dir):
    """Classic NYC green cast-iron subway entrance railing + twin globe entrance posts."""
    for lod, segs in (("", 8), ("_lod1", 5)):
        clear_scene()
        iron = make_pbr_mat("SubwayGreen", (0.08, 0.23, 0.14, 1.0), metallic=0.68, roughness=0.44)
        stone = make_pbr_mat("SubwayCurb", (0.48, 0.47, 0.44, 1.0), metallic=0.0, roughness=0.86)
        globe_g = make_pbr_mat("SubwayGlobeGreen", (0.18, 0.72, 0.34, 1.0), roughness=0.18,
                               emission=(0.18, 0.85, 0.38, 1.0), emission_strength=0.95)
        sign_dark = make_pbr_mat("SubwaySign", (0.05, 0.06, 0.07, 1.0), metallic=0.15, roughness=0.38)
        bm = bmesh.new()
        hw, d = 1.25, 3.6
        # Low granite curb parapet around 3 sides (open toward -Y entry)
        add_box(bm, Vector((-hw, 0.0, 0.14)), (0.20, d, 0.28), mat_index=1)
        add_box(bm, Vector((hw, 0.0, 0.14)), (0.20, d, 0.28), mat_index=1)
        add_box(bm, Vector((0.0, d * 0.5, 0.14)), (hw * 2 + 0.20, 0.20, 0.28), mat_index=1)
        # Dark recessed stairwell floor slab so it never looks hollow
        add_box(bm, Vector((0.0, 0.1, 0.03)), (hw * 2 - 0.18, d - 0.20, 0.06), mat_index=3)
        # Green cast-iron perimeter railing
        rail_h = 1.12
        for sx in (-hw, hw):
            add_box(bm, Vector((sx, 0.0, rail_h)), (0.08, d, 0.07), mat_index=0)
            add_box(bm, Vector((sx, 0.0, 0.34)), (0.06, d, 0.05), mat_index=0)
            n_pickets = 11 if lod == "" else 3
            for i in range(n_pickets):
                py = -d * 0.46 + (i / max(1, n_pickets - 1)) * d * 0.92
                add_box(bm, Vector((sx, py, 0.72)), (0.04, 0.04, 0.80), mat_index=0)
        # Back rail
        add_box(bm, Vector((0.0, d * 0.5, rail_h)), (hw * 2 + 0.08, 0.08, 0.07), mat_index=0)
        add_box(bm, Vector((0.0, d * 0.5, 0.34)), (hw * 2 + 0.08, 0.06, 0.05), mat_index=0)
        if lod == "":
            for i in range(7):
                px = -hw + 0.2 + i * ((hw * 2 - 0.4) / 6.0)
                add_box(bm, Vector((px, d * 0.5, 0.72)), (0.04, 0.04, 0.80), mat_index=0)
        # Twin front entrance posts + glowing green glass globes + dark header sign
        front_y = -d * 0.5
        for sx in (-hw, hw):
            add_box(bm, Vector((sx, front_y, 1.50)), (0.14, 0.14, 3.00), mat_index=0)
            add_box(bm, Vector((sx, front_y, 3.02)), (0.20, 0.20, 0.10), mat_index=0)
            gprof = [(0.08, 3.07), (0.18, 3.16), (0.21, 3.28), (0.17, 3.40), (0.0, 3.46)]
            # Lathe centered on (0,0), translate created verts to (sx, front_y)
            before = set(bm.verts)
            add_lathe(bm, gprof, segs=segs, mat_index=2, smooth=True)
            for v in bm.verts:
                if v not in before:
                    v.co.x += sx
                    v.co.y += front_y
        # Dark subway header sign beam connecting the twin posts
        add_box(bm, Vector((0.0, front_y, 2.66)), (hw * 2 - 0.10, 0.16, 0.38), mat_index=3)
        add_box(bm, Vector((0.0, front_y, 2.87)), (hw * 2 + 0.10, 0.20, 0.06), mat_index=0)
        add_box(bm, Vector((0.0, front_y, 2.45)), (hw * 2 + 0.10, 0.20, 0.06), mat_index=0)
        finalize_and_export(bm, [iron, stone, globe_g, sign_dark], "subway_entrance", out_dir / f"subway_entrance{lod}.glb")


def build_awning_store(out_dir, tex_dir):
    """3.6 m angled Manhattan storefront canvas awning mounted flush at y=0, projecting to -Y."""
    tex_path = Path(tex_dir) / "awning_canvas.png"
    generate_awning_texture(tex_path, color_a=(20, 62, 44), color_b=(222, 214, 194), stripe_w=24, seed=7)
    for lod in ("", "_lod1"):
        clear_scene()
        canvas = make_tex_mat("AwningCanvas", tex_path, roughness=0.84, double_sided=True)
        metal = make_pbr_mat("AwningFrame", (0.14, 0.15, 0.16, 1.0), metallic=0.78, roughness=0.42)
        bm = bmesh.new()
        uv_layer = bm.loops.layers.uv.verify()
        hw = 1.80
        proj = 1.25
        top_z = 0.86
        front_z = 0.18
        valance_z = -0.06
        # Sloped canopy top quad
        v0 = bm.verts.new(Vector((-hw, 0.0, top_z)))
        v1 = bm.verts.new(Vector((hw, 0.0, top_z)))
        v2 = bm.verts.new(Vector((hw, -proj, front_z)))
        v3 = bm.verts.new(Vector((-hw, -proj, front_z)))
        f = bm.faces.new((v0, v1, v2, v3))
        f.material_index = 0
        for lp, uv in zip(f.loops, ((0, 1), (2, 1), (2, 0), (0, 0))):
            lp[uv_layer].uv = uv
        # Front hanging valance
        v4 = bm.verts.new(Vector((hw, -proj, valance_z)))
        v5 = bm.verts.new(Vector((-hw, -proj, valance_z)))
        fv = bm.faces.new((v3, v2, v4, v5))
        fv.material_index = 0
        for lp, uv in zip(fv.loops, ((0, 0.30), (2, 0.30), (2, 0.0), (0, 0.0))):
            lp[uv_layer].uv = uv
        # Side triangular end caps
        for sx, a, b in ((-hw, v0, v3), (hw, v2, v1)):
            c = bm.verts.new(Vector((sx, 0.0, front_z)))
            fs = bm.faces.new((a, b, c))
            fs.material_index = 0
            for lp, uv in zip(fs.loops, ((0, 0.8), (0.6, 0.2), (0, 0.2))):
                lp[uv_layer].uv = uv
        # Steel wall mount bar and angled side brackets
        if lod == "":
            add_box(bm, Vector((0.0, -0.03, top_z)), (hw * 2, 0.05, 0.05), mat_index=1)
            add_box(bm, Vector((0.0, -proj + 0.02, front_z)), (hw * 2, 0.04, 0.04), mat_index=1)
            for sx in (-hw + 0.05, 0.0, hw - 0.05):
                add_tube(bm, [Vector((sx, -0.03, front_z - 0.06)), Vector((sx, -proj + 0.06, front_z))], [0.022, 0.022], segs=5, mat_index=1)
        finalize_and_export(bm, [canvas, metal], "awning_store", out_dir / f"awning_store{lod}.glb")


def build_bike_rack(out_dir):
    """0.85 m NYC DOT dark-steel circular hoop bike rack."""
    for lod, n_arc, tube_s in (("", 14, 7), ("_lod1", 7, 4)):
        clear_scene()
        steel = make_pbr_mat("RackSteel", (0.15, 0.16, 0.18, 1.0), metallic=0.84, roughness=0.40)
        bm = bmesh.new()
        r = 0.36
        cz = 0.44
        pts = []
        for i in range(n_arc + 1):
            a = -math.pi * 0.42 + (i / n_arc) * (math.pi * 1.84)
            pts.append(Vector((r * math.cos(a), 0.0, cz + r * math.sin(a))))
        add_tube(bm, pts, [0.032] * len(pts), segs=tube_s, cap_start=True, cap_end=True, mat_index=0)
        # Central support post & bolted base flange
        add_box(bm, Vector((0.0, 0.0, 0.09)), (0.28, 0.14, 0.05), mat_index=0)
        add_box(bm, Vector((0.0, 0.0, 0.02)), (0.34, 0.22, 0.04), mat_index=0)
        # Inner NYC horizontal cross bar
        if lod == "":
            add_box(bm, Vector((0.0, 0.0, cz)), (r * 1.92, 0.04, 0.04), mat_index=0)
        finalize_and_export(bm, [steel], "bike_rack", out_dir / f"bike_rack{lod}.glb")


def build_muni_meter(out_dir):
    """1.55 m NYC grey/blue parking pay station."""
    for lod in ("", "_lod1"):
        clear_scene()
        body = make_pbr_mat("MeterGrey", (0.50, 0.52, 0.54, 1.0), metallic=0.62, roughness=0.42)
        blue = make_pbr_mat("MeterBlue", (0.12, 0.30, 0.58, 1.0), metallic=0.25, roughness=0.40)
        dark = make_pbr_mat("MeterDark", (0.09, 0.10, 0.12, 1.0), metallic=0.30, roughness=0.35)
        bm = bmesh.new()
        add_box(bm, Vector((0.0, 0.0, 0.03)), (0.36, 0.32, 0.06), mat_index=2)
        add_box(bm, Vector((0.0, 0.0, 0.72)), (0.28, 0.24, 1.32), mat_index=0)
        add_box(bm, Vector((0.0, 0.0, 1.36)), (0.31, 0.26, 0.24), mat_index=1)
        if lod == "":
            # Sloped solar cap
            add_box(bm, Vector((0.0, 0.01, 1.52)), (0.30, 0.24, 0.05), rot=Matrix.Rotation(math.radians(14), 3, "X"), mat_index=2)
            # Screen & keypad recess on front (-Y)
            add_box(bm, Vector((0.0, -0.125, 1.08)), (0.18, 0.03, 0.20), mat_index=2)
            add_box(bm, Vector((0.0, -0.125, 0.84)), (0.16, 0.03, 0.14), mat_index=1)
            add_box(bm, Vector((0.0, -0.125, 0.58)), (0.14, 0.03, 0.08), mat_index=2)
        finalize_and_export(bm, [body, blue, dark], "muni_meter", out_dir / f"muni_meter{lod}.glb")


def build_cafe_table(out_dir):
    """Sidewalk cafe round bistro table + 2 chairs + warm canvas umbrella."""
    for lod, segs in (("", 10), ("_lod1", 6)):
        clear_scene()
        metal = make_pbr_mat("CafeMetal", (0.14, 0.15, 0.16, 1.0), metallic=0.80, roughness=0.40)
        top_mat = make_pbr_mat("CafeMarble", (0.82, 0.80, 0.76, 1.0), metallic=0.0, roughness=0.32)
        canvas = make_pbr_mat("CafeUmbrella", (0.64, 0.20, 0.16, 1.0), metallic=0.0, roughness=0.80)
        wood = make_pbr_mat("CafeChairWood", (0.36, 0.24, 0.15, 1.0), metallic=0.0, roughness=0.70)
        bm = bmesh.new()
        # Table base, center post, marble round tabletop
        add_lathe(bm, [(0.0, 0.0), (0.28, 0.0), (0.24, 0.04), (0.04, 0.08), (0.032, 0.72), (0.0, 0.72)], segs=segs, mat_index=0, smooth=True)
        add_lathe(bm, [(0.0, 0.72), (0.44, 0.72), (0.44, 0.755), (0.0, 0.755)], segs=segs, mat_index=1, smooth=True)
        # Umbrella pole + wide canvas canopy
        add_tube(bm, [Vector((0, 0, 0.75)), Vector((0, 0, 2.38))], [0.024, 0.020], segs=max(4, segs - 2), cap_end=True, mat_index=0)
        canopy = [(1.12, 1.96), (0.88, 2.16), (0.38, 2.31), (0.0, 2.38)] if lod == "" else [(1.10, 1.96), (0.0, 2.36)]
        add_lathe(bm, canopy, segs=max(6, segs), mat_index=2, smooth=False)
        # Two opposite bistro chairs
        for side in (-1.0, 1.0):
            cx = side * 0.66
            add_box(bm, Vector((cx, 0.0, 0.45)), (0.38, 0.38, 0.04), mat_index=3)
            add_box(bm, Vector((cx + side * 0.17, 0.0, 0.69)), (0.04, 0.38, 0.44), mat_index=3)
            if lod == "":
                for lx in (-0.15, 0.15):
                    for ly in (-0.15, 0.15):
                        add_box(bm, Vector((cx + lx, ly, 0.22)), (0.035, 0.035, 0.44), mat_index=0)
            else:
                add_box(bm, Vector((cx, 0.0, 0.22)), (0.32, 0.32, 0.42), mat_index=0)
        finalize_and_export(bm, [metal, top_mat, canvas, wood], "cafe_table", out_dir / f"cafe_table{lod}.glb")


def main():
    args = parse_args()
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    tex_dir = Path(args.tex_dir)
    tex_dir.mkdir(parents=True, exist_ok=True)
    print("=== Building priority NYC street props & trees ===", flush=True)
    build_lamp_cobra(out_dir)
    build_lamp_park(out_dir)
    build_hydrant(out_dir)
    build_bench_park(out_dir)
    build_signal_mast(out_dir)
    build_trash_basket(out_dir)
    build_bus_shelter(out_dir, tex_dir)
    build_subway_entrance(out_dir)
    build_awning_store(out_dir, tex_dir)
    build_bike_rack(out_dir)
    build_muni_meter(out_dir)
    build_cafe_table(out_dir)
    build_tree(out_dir, tex_dir, "tree_plane", height=16.0, trunk_h=4.6, crown_r=5.2, vase=False, seed=101)
    build_tree(out_dir, tex_dir, "tree_elm", height=18.0, trunk_h=5.8, crown_r=6.4, vase=True, seed=202)
    print("=== Done ===", flush=True)


if __name__ == "__main__":
    main()
