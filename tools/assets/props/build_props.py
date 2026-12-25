"""Generate priority NYC street props and trees (CC0 procedural, Blender 4.5).

Outputs GLB models (LOD0 / LOD1 / optional LOD2) matching docs/world-asset-list.md:
  - lamp_cobra    9.0 m  (<= 600 / 80 tris)
  - lamp_park     3.6 m  (<= 800 / 80 tris)
  - hydrant       0.8 m  (<= 600 / 60 tris)
  - bench_park    1.8 m  (<= 800 / 100 tris)
  - tree_plane   16.0 m  (<= 4000 / 900 / 12 tris, 1 bark + 1 alpha-mask leaf mat)
  - tree_elm     18.0 m  (<= 4000 / 900 / 12 tris, 1 bark + 1 alpha-mask leaf mat)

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
    w, h = 256, 256
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    rgba = np.zeros((h, w, 4), dtype=np.uint8)
    # Central twig
    twig = (np.abs(xx - w * 0.5) < 2.2) & (yy > 34) & (yy < h - 8)
    rgba[twig] = (78, 60, 40, 255)
    # Rich leafy sprig cluster using rotated elliptical leaf masks
    for _ in range(56):
        ang = rng.uniform(0, math.tau)
        rad = (rng.random() ** 0.58) * 90.0
        cx = w * 0.5 + math.cos(ang) * rad * 0.94
        cy = h * 0.48 + math.sin(ang) * rad * 0.86
        if cx < 22 or cx > w - 22 or cy < 22 or cy > h - 24:
            continue
        rx = rng.uniform(16.0, 29.0)
        ry = rng.uniform(10.0, 19.0)
        la = rng.uniform(0, math.tau)
        ca, sa = math.cos(la), math.sin(la)
        dx = xx - cx
        dy = yy - cy
        u = dx * ca + dy * sa
        v = -dx * sa + dy * ca
        # Slightly pointed oval leaf silhouette
        ell = (u / rx) ** 2 + (v / (ry * (1.0 - 0.25 * np.clip(np.abs(u) / rx, 0, 1)))) ** 2
        mask = ell <= 1.0
        t = rng.random()
        shade = rng.uniform(0.86, 1.12)
        col = (
            min(255, int((leaf_rgb_a[0] * (1 - t) + leaf_rgb_b[0] * t) * shade)),
            min(255, int((leaf_rgb_a[1] * (1 - t) + leaf_rgb_b[1] * t) * shade)),
            min(255, int((leaf_rgb_a[2] * (1 - t) + leaf_rgb_b[2] * t) * shade)),
            255,
        )
        rgba[mask] = col
    # Bleed colour into transparent texels to avoid dark mipmap fringes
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
    build_tree(out_dir, tex_dir, "tree_plane", height=16.0, trunk_h=4.6, crown_r=5.2, vase=False, seed=101)
    build_tree(out_dir, tex_dir, "tree_elm", height=18.0, trunk_h=5.8, crown_r=6.4, vase=True, seed=202)
    print("=== Done ===", flush=True)


if __name__ == "__main__":
    main()
