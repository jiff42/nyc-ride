"""Generate clean, properly proportioned CC0 NYC traffic vehicle GLBs (Blender 4.5).

Outputs (Blender -Y front -> glTF +Z front in Godot, wheels grounded at Y=0):
  - veh_taxi.glb    (4.70 m yellow NYC cab with roof light, bumpers, mirrors, grille, lamps)
  - veh_sedan.glb   (4.65 m modern 4-door sedan, neutral paintable body surface 0)
  - veh_suv.glb     (4.78 m urban SUV with roof rails, rear hatch, wider tyres)
  - veh_van.glb     (5.25 m NYC delivery cargo van with roof ribs, rear doors)
  - veh_bus.glb     (11.8 m municipal transit bus, blue/white stripe, AC pods, LED marquee)

Usage:
  blender --background --python-exit-code 1 --python tools/assets/traffic/build_vehicles.py -- --out game/assets/models/traffic
"""
import argparse
import math
import os
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser()
    p.add_argument("--out", default="game/assets/models/traffic")
    return p.parse_args(argv)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_mat(name, color, metallic=0.0, roughness=0.5, emission=None, emission_strength=0.0, coat=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if coat > 0.0 and "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = coat
        bsdf.inputs["Coat Roughness"].default_value = 0.08
    if emission is not None and emission_strength > 0.0:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


def add_box(bm, center, size, rot=None, mat_index=0, bevel=0.0):
    m = Matrix.Translation(center)
    if rot is not None:
        m = m @ rot.to_4x4()
    m = m @ Matrix.Diagonal((*size, 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    verts = res["verts"]
    vset = set(verts)
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_index
            f.smooth = False
    if bevel > 0.0:
        edges = [e for e in bm.edges if e.verts[0] in vset and e.verts[1] in vset]
        b = bmesh.ops.bevel(bm, geom=edges, offset=bevel, segments=1, affect="EDGES", clamp_overlap=True)
        for f in b.get("faces", []):
            f.material_index = mat_index
            f.smooth = True


def add_profile_extrude(bm, profile_yz, half_w, mat_index=0, top_taper=1.0, bevel=0.03):
    """Extrude a closed side-view polygon (y, z) across X in [-half_w, +half_w].
    profile_yz ordered CCW viewed from +X; front is -Y."""
    left_v = []
    right_v = []
    z_min = min(z for _, z in profile_yz)
    z_max = max(z for _, z in profile_yz)
    z_span = max(z_max - z_min, 1e-4)
    for y, z in profile_yz:
        tz = max(0.0, (z - z_min) / z_span)
        w = half_w * (1.0 - (1.0 - top_taper) * (tz ** 1.4))
        left_v.append(bm.verts.new(Vector((-w, y, z))))
        right_v.append(bm.verts.new(Vector((w, y, z))))
    n = len(profile_yz)
    faces = []
    for i in range(n):
        j = (i + 1) % n
        f = bm.faces.new((left_v[i], left_v[j], right_v[j], right_v[i]))
        f.material_index = mat_index
        f.smooth = False
        faces.append(f)
    fl = bm.faces.new(left_v[::-1])
    fl.material_index = mat_index
    fr = bm.faces.new(right_v)
    fr.material_index = mat_index
    faces.extend([fl, fr])
    if bevel > 0.0:
        eset = set()
        for f in faces:
            for e in f.edges:
                eset.add(e)
        b = bmesh.ops.bevel(bm, geom=list(eset), offset=bevel, segments=1, affect="EDGES", clamp_overlap=True)
        for f in b.get("faces", []):
            f.material_index = mat_index
            f.smooth = True


def add_wheel(bm, center, radius, width, mat_tyre, mat_rim, segs=14):
    """Wheel axis along X, tire touches z=0 when center.z == radius."""
    x0, x1 = center.x - width * 0.5, center.x + width * 0.5
    outer_r = radius
    rim_r = radius * 0.62
    for ring_x, r_in, r_out in ((x0, rim_r, outer_r), (x1, rim_r, outer_r)):
        pass
    # Build tyre barrel + sidewalls + recessed rim
    r_l_out, r_r_out = [], []
    r_l_rim, r_r_rim = [], []
    for s in range(segs):
        a = s * math.tau / segs
        cy, cz = math.cos(a), math.sin(a)
        r_l_out.append(bm.verts.new(Vector((x0, center.y + outer_r * cy, center.z + outer_r * cz))))
        r_r_out.append(bm.verts.new(Vector((x1, center.y + outer_r * cy, center.z + outer_r * cz))))
        r_l_rim.append(bm.verts.new(Vector((x0 + (0.015 if center.x < 0 else -0.015), center.y + rim_r * cy, center.z + rim_r * cz))))
        r_r_rim.append(bm.verts.new(Vector((x1 + (-0.015 if center.x > 0 else 0.015), center.y + rim_r * cy, center.z + rim_r * cz))))
    for s in range(segs):
        sn = (s + 1) % segs
        ft = bm.faces.new((r_l_out[s], r_l_out[sn], r_r_out[sn], r_r_out[s]))
        ft.material_index = mat_tyre
        ft.smooth = True
        fl = bm.faces.new((r_l_rim[s], r_l_rim[sn], r_l_out[sn], r_l_out[s]))
        fl.material_index = mat_tyre
        fr = bm.faces.new((r_r_out[s], r_r_out[sn], r_r_rim[sn], r_r_rim[s]))
        fr.material_index = mat_tyre
    # Rim caps
    fc_l = bm.faces.new(r_l_rim[::-1])
    fc_l.material_index = mat_rim
    fc_r = bm.faces.new(r_r_rim)
    fc_r.material_index = mat_rim
    # Rim hub lug accent
    out_side = -1.0 if center.x < 0 else 1.0
    add_box(bm, Vector((center.x + out_side * (width * 0.44), center.y, center.z)), (0.05, rim_r * 0.42, rim_r * 0.42), mat_index=mat_rim)


def export_veh(bm, mats, name, out_path):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    for m in mats:
        mesh.materials.append(m)
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    tris = sum(max(0, len(p.vertices) - 2) for p in mesh.polygons)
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
    print(f"  {Path(out_path).name:20s} tris={tris:4d} bytes={os.path.getsize(out_path)}", flush=True)


def build_sedan(out_dir, name="veh_sedan", is_taxi=False):
    clear_scene()
    paint = (0.94, 0.72, 0.06) if is_taxi else (0.72, 0.74, 0.78)
    mats = [
        make_mat("BodyPaint", paint, metallic=0.45 if is_taxi else 0.72, roughness=0.22, coat=0.85),
        make_mat("DarkTrim", (0.10, 0.11, 0.12), metallic=0.15, roughness=0.62),
        make_mat("Glass", (0.10, 0.14, 0.18), metallic=0.35, roughness=0.06, coat=1.0),
        make_mat("Tyre", (0.07, 0.07, 0.075), metallic=0.0, roughness=0.88),
        make_mat("Rim", (0.72, 0.74, 0.78), metallic=0.88, roughness=0.28),
        make_mat("Headlight", (0.98, 0.96, 0.86), roughness=0.12, emission=(1.0, 0.96, 0.82), emission_strength=0.9),
        make_mat("Taillight", (0.85, 0.08, 0.06), roughness=0.15, emission=(1.0, 0.12, 0.08), emission_strength=0.8),
        make_mat("TaxiSign", (0.96, 0.92, 0.68), roughness=0.28, emission=(1.0, 0.90, 0.56), emission_strength=0.7),
    ]
    bm = bmesh.new()
    # Lower sculpted body (front -Y = -2.32, rear +Y = +2.32)
    lower_prof = [
        (-2.30, 0.30), (-2.34, 0.58), (-2.22, 0.80), (-1.22, 0.92),
        (1.42, 0.94), (2.26, 0.90), (2.34, 0.60), (2.28, 0.30),
    ]
    add_profile_extrude(bm, lower_prof, 0.92, mat_index=0, top_taper=0.94, bevel=0.04)
    # Cabin greenhouse (slightly narrower & tapered for realistic automotive silhouette)
    cabin_prof = [
        (-1.26, 0.88), (-0.54, 1.44), (0.78, 1.44), (1.56, 0.90),
    ]
    add_profile_extrude(bm, cabin_prof, 0.82, mat_index=0, top_taper=0.82, bevel=0.03)
    # Flush tinted windshield, rear window & side window bands
    add_box(bm, Vector((0, -0.90, 1.16)), (1.38, 0.82, 0.045), rot=Matrix.Rotation(math.radians(38), 3, "X"), mat_index=2)
    add_box(bm, Vector((0, 1.16, 1.17)), (1.36, 0.84, 0.045), rot=Matrix.Rotation(math.radians(-33), 3, "X"), mat_index=2)
    for sx in (-0.79, 0.79):
        add_box(bm, Vector((sx, 0.14, 1.17)), (0.04, 1.62, 0.38), rot=Matrix.Rotation(math.radians(14 * (-1 if sx > 0 else 1)), 3, "Y"), mat_index=2)
        # B-pillar divider
        add_box(bm, Vector((sx * 1.01, 0.12, 1.17)), (0.05, 0.10, 0.40), rot=Matrix.Rotation(math.radians(14 * (-1 if sx > 0 else 1)), 3, "Y"), mat_index=1)
        # Side mirrors
        add_box(bm, Vector((sx * 1.24, -0.84, 0.94)), (0.20, 0.14, 0.11), mat_index=0, bevel=0.015)
    # Bumpers & grille
    add_box(bm, Vector((0, -2.30, 0.40)), (1.80, 0.14, 0.22), mat_index=1, bevel=0.02)
    add_box(bm, Vector((0, 2.30, 0.42)), (1.80, 0.14, 0.22), mat_index=1, bevel=0.02)
    add_box(bm, Vector((0, -2.31, 0.62)), (0.86, 0.08, 0.22), mat_index=1)
    # Headlights & taillights
    for sx in (-0.66, 0.66):
        add_box(bm, Vector((sx, -2.26, 0.66)), (0.34, 0.10, 0.14), mat_index=5)
        add_box(bm, Vector((sx, 2.28, 0.72)), (0.38, 0.10, 0.14), mat_index=6)
    # Dark underbody skirt
    add_box(bm, Vector((0, 0, 0.28)), (1.68, 4.10, 0.10), mat_index=1)
    # Four wheels touching z=0
    for wx in (-0.88, 0.88):
        for wy in (-1.42, 1.38):
            add_wheel(bm, Vector((wx, wy, 0.34)), 0.34, 0.23, 3, 4, segs=14)
    # NYC taxi roof medallion light + dark trim band
    if is_taxi:
        add_box(bm, Vector((0, 0.05, 1.50)), (0.58, 0.24, 0.06), mat_index=1)
        add_box(bm, Vector((0, 0.05, 1.58)), (0.52, 0.20, 0.14), mat_index=7, bevel=0.02)
        for sx in (-0.935, 0.935):
            add_box(bm, Vector((sx, 0.05, 0.66)), (0.02, 2.15, 0.07), mat_index=1)
    export_veh(bm, mats, name, out_dir / f"{name}.glb")


def build_suv(out_dir):
    clear_scene()
    mats = [
        make_mat("BodyPaint", (0.20, 0.24, 0.28), metallic=0.68, roughness=0.25, coat=0.80),
        make_mat("DarkTrim", (0.09, 0.10, 0.11), metallic=0.10, roughness=0.66),
        make_mat("Glass", (0.10, 0.14, 0.18), metallic=0.35, roughness=0.06, coat=1.0),
        make_mat("Tyre", (0.07, 0.07, 0.075), metallic=0.0, roughness=0.88),
        make_mat("Rim", (0.72, 0.74, 0.78), metallic=0.88, roughness=0.30),
        make_mat("Headlight", (0.98, 0.96, 0.86), roughness=0.12, emission=(1.0, 0.96, 0.82), emission_strength=0.9),
        make_mat("Taillight", (0.85, 0.08, 0.06), roughness=0.15, emission=(1.0, 0.12, 0.08), emission_strength=0.8),
    ]
    bm = bmesh.new()
    lower_prof = [
        (-2.36, 0.36), (-2.38, 0.74), (-2.26, 0.98), (-1.18, 1.08),
        (2.26, 1.08), (2.38, 0.82), (2.34, 0.36),
    ]
    add_profile_extrude(bm, lower_prof, 0.98, mat_index=0, top_taper=0.96, bevel=0.04)
    cabin_prof = [
        (-1.20, 1.04), (-0.58, 1.72), (1.96, 1.72), (2.28, 1.06),
    ]
    add_profile_extrude(bm, cabin_prof, 0.90, mat_index=0, top_taper=0.88, bevel=0.04)
    # Windows (flush with cabin slope)
    add_box(bm, Vector((0, -0.89, 1.38)), (1.56, 0.84, 0.045), rot=Matrix.Rotation(math.radians(46), 3, "X"), mat_index=2)
    add_box(bm, Vector((0, 2.13, 1.39)), (1.56, 0.62, 0.045), rot=Matrix.Rotation(math.radians(-64), 3, "X"), mat_index=2)
    for sx in (-0.86, 0.86):
        add_box(bm, Vector((sx, 0.56, 1.38)), (0.04, 2.65, 0.44), mat_index=2)
        for py in (-0.06, 1.05):
            add_box(bm, Vector((sx * 1.01, py, 1.38)), (0.05, 0.11, 0.46), mat_index=1)
        # Roof rails
        add_box(bm, Vector((sx * 0.78, 0.70, 1.77)), (0.06, 2.20, 0.06), mat_index=1)
        # Mirrors
        add_box(bm, Vector((sx * 1.24, -0.82, 1.08)), (0.22, 0.15, 0.13), mat_index=0, bevel=0.015)
    add_box(bm, Vector((0, -2.35, 0.48)), (1.92, 0.16, 0.28), mat_index=1, bevel=0.02)
    add_box(bm, Vector((0, 2.34, 0.48)), (1.92, 0.16, 0.28), mat_index=1, bevel=0.02)
    add_box(bm, Vector((0, -2.36, 0.78)), (1.02, 0.08, 0.26), mat_index=1)
    for sx in (-0.72, 0.72):
        add_box(bm, Vector((sx, -2.32, 0.80)), (0.34, 0.10, 0.16), mat_index=5)
        add_box(bm, Vector((sx, 2.32, 0.88)), (0.36, 0.10, 0.16), mat_index=6)
    add_box(bm, Vector((0, 0, 0.34)), (1.82, 4.30, 0.12), mat_index=1)
    for wx in (-0.94, 0.94):
        for wy in (-1.48, 1.46):
            add_wheel(bm, Vector((wx, wy, 0.38)), 0.38, 0.26, 3, 4, segs=14)
    export_veh(bm, mats, "veh_suv", out_dir / "veh_suv.glb")


def build_van(out_dir):
    clear_scene()
    mats = [
        make_mat("BodyPaint", (0.86, 0.87, 0.88), metallic=0.22, roughness=0.34, coat=0.45),
        make_mat("DarkTrim", (0.10, 0.11, 0.12), metallic=0.10, roughness=0.68),
        make_mat("Glass", (0.10, 0.14, 0.18), metallic=0.35, roughness=0.06, coat=1.0),
        make_mat("Tyre", (0.07, 0.07, 0.075), metallic=0.0, roughness=0.88),
        make_mat("Rim", (0.64, 0.66, 0.68), metallic=0.80, roughness=0.36),
        make_mat("Headlight", (0.98, 0.96, 0.86), roughness=0.12, emission=(1.0, 0.96, 0.82), emission_strength=0.9),
        make_mat("Taillight", (0.85, 0.08, 0.06), roughness=0.15, emission=(1.0, 0.12, 0.08), emission_strength=0.8),
    ]
    bm = bmesh.new()
    prof = [
        (-2.60, 0.36), (-2.62, 0.96), (-2.42, 1.18), (-1.78, 1.24),
        (-1.26, 2.24), (2.48, 2.28), (2.60, 2.12), (2.60, 0.36),
    ]
    add_profile_extrude(bm, prof, 1.00, mat_index=0, top_taper=0.95, bevel=0.04)
    # Windshield & front door windows
    add_box(bm, Vector((0, -1.53, 1.72)), (1.68, 0.96, 0.045), rot=Matrix.Rotation(math.radians(62), 3, "X"), mat_index=2)
    for sx in (-0.98, 0.98):
        add_box(bm, Vector((sx, -1.06, 1.62)), (0.04, 0.94, 0.56), mat_index=2)
        add_box(bm, Vector((sx * 1.18, -1.54, 1.28)), (0.20, 0.14, 0.24), mat_index=1)
        # Side belt molding trim
        add_box(bm, Vector((sx * 1.01, 0.45, 0.72)), (0.03, 3.60, 0.12), mat_index=1)
    # Rear door seam
    add_box(bm, Vector((0, 2.60, 1.32)), (0.03, 0.04, 1.68), mat_index=1)
    # Bumpers, grille & lights
    add_box(bm, Vector((0, -2.58, 0.46)), (1.96, 0.16, 0.26), mat_index=1)
    add_box(bm, Vector((0, 2.58, 0.46)), (1.96, 0.16, 0.24), mat_index=1)
    add_box(bm, Vector((0, -2.60, 0.84)), (1.06, 0.08, 0.28), mat_index=1)
    for sx in (-0.74, 0.74):
        add_box(bm, Vector((sx, -2.56, 0.84)), (0.32, 0.10, 0.20), mat_index=5)
        add_box(bm, Vector((sx, 2.58, 0.96)), (0.22, 0.10, 0.44), mat_index=6)
    for wx in (-0.96, 0.96):
        for wy in (-1.70, 1.62):
            add_wheel(bm, Vector((wx, wy, 0.37)), 0.37, 0.25, 3, 4, segs=12)
    export_veh(bm, mats, "veh_van", out_dir / "veh_van.glb")


def build_bus(out_dir):
    clear_scene()
    mats = [
        make_mat("BusWhite", (0.86, 0.87, 0.88), metallic=0.18, roughness=0.34, coat=0.4),
        make_mat("BusBlue", (0.08, 0.26, 0.56), metallic=0.25, roughness=0.36, coat=0.4),
        make_mat("DarkTrim", (0.09, 0.10, 0.11), metallic=0.15, roughness=0.62),
        make_mat("Glass", (0.10, 0.15, 0.19), metallic=0.38, roughness=0.06, coat=1.0),
        make_mat("Tyre", (0.07, 0.07, 0.075), metallic=0.0, roughness=0.88),
        make_mat("Rim", (0.64, 0.66, 0.68), metallic=0.80, roughness=0.36),
        make_mat("Headlight", (0.98, 0.96, 0.86), roughness=0.12, emission=(1.0, 0.96, 0.82), emission_strength=1.0),
        make_mat("Taillight", (0.85, 0.08, 0.06), roughness=0.15, emission=(1.0, 0.12, 0.08), emission_strength=0.9),
        make_mat("Marquee", (0.96, 0.68, 0.14), roughness=0.22, emission=(1.0, 0.68, 0.12), emission_strength=1.0),
    ]
    bm = bmesh.new()
    # Main transit bus shell (11.8 m long, 2.54 m wide, 3.04 m tall)
    add_box(bm, Vector((0, 0, 1.68)), (2.54, 11.75, 2.68), mat_index=0, bevel=0.06)
    # Iconic lower transit blue stripe (no real logo!)
    add_box(bm, Vector((0, 0, 0.82)), (2.57, 11.72, 0.56), mat_index=1)
    # Dark window belt wrapping both sides
    for sx in (-1.275, 1.275):
        add_box(bm, Vector((sx, -0.25, 1.96)), (0.04, 10.65, 1.02), mat_index=3)
        # Window mullions
        for py in (-4.4, -2.5, -0.6, 1.3, 3.2, 4.9):
            add_box(bm, Vector((sx * 1.005, py, 1.96)), (0.06, 0.12, 1.05), mat_index=2)
    # Huge panoramic front windshield + amber destination marquee
    add_box(bm, Vector((0, -5.88, 1.72)), (2.28, 0.06, 1.48), mat_index=3)
    add_box(bm, Vector((0, -5.89, 2.68)), (1.92, 0.06, 0.28), mat_index=2)
    add_box(bm, Vector((0, -5.91, 2.68)), (1.56, 0.03, 0.18), mat_index=8)
    # Rear window & bumpers
    add_box(bm, Vector((0, 5.88, 2.08)), (1.92, 0.06, 0.82), mat_index=3)
    add_box(bm, Vector((0, -5.92, 0.48)), (2.56, 0.22, 0.30), mat_index=2)
    add_box(bm, Vector((0, 5.92, 0.48)), (2.56, 0.22, 0.30), mat_index=2)
    # Twin roof HVAC pods
    for ry in (-2.2, 2.0):
        add_box(bm, Vector((0, ry, 3.16)), (1.72, 2.40, 0.28), mat_index=0, bevel=0.04)
    # Front/rear lamps
    for sx in (-0.98, 0.98):
        add_box(bm, Vector((sx, -5.90, 0.78)), (0.32, 0.08, 0.18), mat_index=6)
        add_box(bm, Vector((sx, 5.90, 0.92)), (0.28, 0.08, 0.44), mat_index=7)
    # Side mirrors extending forward on arms
    for sx in (-1.38, 1.38):
        add_box(bm, Vector((sx, -5.65, 2.02)), (0.14, 0.20, 0.42), mat_index=2)
    # Six wheels (front steer + rear axle)
    for wx in (-1.20, 1.20):
        for wy in (-3.65, 2.85):
            add_wheel(bm, Vector((wx, wy, 0.48)), 0.48, 0.32, 4, 5, segs=12)
    export_veh(bm, mats, "veh_bus", out_dir / "veh_bus.glb")


def main():
    args = parse_args()
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    print("=== Building NYC traffic vehicles ===", flush=True)
    build_sedan(out_dir, "veh_taxi", is_taxi=True)
    build_sedan(out_dir, "veh_sedan", is_taxi=False)
    build_suv(out_dir)
    build_van(out_dir)
    build_bus(out_dir)
    print("=== Done ===", flush=True)


if __name__ == "__main__":
    main()
