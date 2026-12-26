"""Generate clean articulated adult pedestrian GLB (Blender 4.5, CC0).

Exports ped_adult.glb with named pivot nodes (Hips, Torso, Head, ArmL, ArmR, LegL, LegR)
so runtime GDScript drives smooth walking/jogging/idle animations with zero skinning overhead
and swaps named materials (MatJacket, MatPants, MatSkin, MatHair, MatShoe) for diverse crowds.

Usage:
  blender --background --python-exit-code 1 --python tools/assets/traffic/build_pedestrians.py -- --out game/assets/models/traffic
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


def make_mat(name, color, roughness=0.78):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Roughness"].default_value = roughness
    return mat


def add_elliptical_lathe(bm, rings_spec, segs=10, mat_index=0, offset=Vector((0, 0, 0))):
    """rings_spec: list of (rx, ry, z) from bottom to top."""
    rings = []
    for rx, ry, z in rings_spec:
        if rx <= 1e-4 and ry <= 1e-4:
            rings.append([bm.verts.new(offset + Vector((0, 0, z)))])
        else:
            rings.append([
                bm.verts.new(offset + Vector((rx * math.cos(s * math.tau / segs), ry * math.sin(s * math.tau / segs), z)))
                for s in range(segs)
            ])
    for i in range(len(rings) - 1):
        a, b = rings[i], rings[i + 1]
        if len(a) == 1 and len(b) > 1:
            for s in range(segs):
                sn = (s + 1) % segs
                f = bm.faces.new((a[0], b[sn], b[s]))
                f.material_index = mat_index
                f.smooth = True
        elif len(a) > 1 and len(b) == 1:
            for s in range(segs):
                sn = (s + 1) % segs
                f = bm.faces.new((a[s], a[sn], b[0]))
                f.material_index = mat_index
                f.smooth = True
        elif len(a) > 1 and len(b) > 1:
            for s in range(segs):
                sn = (s + 1) % segs
                f = bm.faces.new((a[s], a[sn], b[sn], b[s]))
                f.material_index = mat_index
                f.smooth = True


def add_box(bm, center, size, mat_index=0, bevel=0.015):
    m = Matrix.Translation(center) @ Matrix.Diagonal((*size, 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=m)
    vset = set(res["verts"])
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_index
            f.smooth = True
    if bevel > 0.0:
        edges = [e for e in bm.edges if e.verts[0] in vset and e.verts[1] in vset]
        b = bmesh.ops.bevel(bm, geom=edges, offset=bevel, segments=1, affect="EDGES", clamp_overlap=True)
        for f in b.get("faces", []):
            f.material_index = mat_index
            f.smooth = True


def finish_part(bm, mats, name, loc, parent):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    for m in mats:
        mesh.materials.append(m)
    obj = bpy.data.objects.new(name, mesh)
    obj.location = loc
    bpy.context.scene.collection.objects.link(obj)
    if parent is not None:
        obj.parent = parent
    return obj


def build_ped_adult(out_dir):
    clear_scene()
    m_jacket = make_mat("MatJacket", (0.20, 0.28, 0.42), roughness=0.80)
    m_pants = make_mat("MatPants", (0.14, 0.16, 0.22), roughness=0.84)
    m_skin = make_mat("MatSkin", (0.76, 0.58, 0.46), roughness=0.62)
    m_hair = make_mat("MatHair", (0.16, 0.11, 0.08), roughness=0.72)
    m_shoe = make_mat("MatShoe", (0.18, 0.16, 0.15), roughness=0.66)

    hips = bpy.data.objects.new("Hips", None)
    hips.location = Vector((0.0, 0.0, 0.90))
    bpy.context.scene.collection.objects.link(hips)

    # Torso: sculpted pelvis -> waist -> chest -> shoulders -> neck base
    bm_t = bmesh.new()
    add_elliptical_lathe(bm_t, [
        (0.0, 0.0, -0.06), (0.16, 0.11, -0.02), (0.155, 0.105, 0.12),
        (0.145, 0.100, 0.24), (0.185, 0.118, 0.42), (0.195, 0.115, 0.51),
        (0.125, 0.085, 0.57), (0.068, 0.065, 0.58), (0.0, 0.0, 0.59),
    ], segs=12, mat_index=0)
    # Dark pelvis belt band (material slot 1 = pants)
    add_elliptical_lathe(bm_t, [
        (0.162, 0.112, -0.02), (0.162, 0.112, 0.03),
    ], segs=12, mat_index=1)
    finish_part(bm_t, [m_jacket, m_pants], "Torso", Vector((0, 0, 0)), hips)

    # Head pivot at top of torso (neck at z=0.56 -> top of head at ~0.85 => 1.75 m tall)
    bm_h = bmesh.new()
    add_elliptical_lathe(bm_h, [
        (0.0, 0.0, 0.0), (0.056, 0.056, 0.01), (0.054, 0.054, 0.07),
        (0.088, 0.102, 0.11), (0.104, 0.116, 0.18), (0.100, 0.112, 0.24),
        (0.062, 0.070, 0.28), (0.0, 0.0, 0.295),
    ], segs=12, mat_index=0)
    # Hair cap covering upper/back crown (front face is -Y)
    add_elliptical_lathe(bm_h, [
        (0.108, 0.120, 0.185), (0.107, 0.118, 0.235),
        (0.076, 0.082, 0.282), (0.0, 0.0, 0.302),
    ], segs=12, mat_index=1, offset=Vector((0.0, 0.010, 0.0)))
    finish_part(bm_h, [m_skin, m_hair], "Head", Vector((0.0, 0.0, 0.56)), hips)

    # Arms pivoted at shoulder joints
    for side, nm in ((-1.0, "ArmL"), (1.0, "ArmR")):
        bm_a = bmesh.new()
        add_elliptical_lathe(bm_a, [
            (0.0, 0.0, -0.54), (0.044, 0.046, -0.53), (0.052, 0.054, -0.32),
            (0.062, 0.064, -0.05), (0.058, 0.060, 0.04), (0.0, 0.0, 0.05),
        ], segs=8, mat_index=0)
        # Hand below sleeve cuff
        add_elliptical_lathe(bm_a, [
            (0.0, 0.0, -0.64), (0.036, 0.028, -0.61), (0.038, 0.032, -0.55), (0.0, 0.0, -0.54),
        ], segs=8, mat_index=1)
        finish_part(bm_a, [m_jacket, m_skin], nm, Vector((side * 0.225, 0.0, 0.485)), hips)

    # Legs pivoted at hip joints (reaches -0.90 to touch ground y=0.0 exactly!)
    for side, nm in ((-1.0, "LegL"), (1.0, "LegR")):
        bm_l = bmesh.new()
        add_elliptical_lathe(bm_l, [
            (0.0, 0.0, -0.82), (0.056, 0.060, -0.80), (0.064, 0.068, -0.44),
            (0.082, 0.086, -0.05), (0.072, 0.076, 0.04), (0.0, 0.0, 0.06),
        ], segs=8, mat_index=0)
        # Sneaker / boot pointing toward -Y (glTF +Z front!)
        add_box(bm_l, Vector((0.0, -0.048, -0.855)), (0.098, 0.235, 0.090), mat_index=1, bevel=0.02)
        finish_part(bm_l, [m_pants, m_shoe], nm, Vector((side * 0.095, 0.0, 0.0)), hips)

    out_path = out_dir / "ped_adult.glb"
    bpy.ops.object.select_all(action="SELECT")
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
    tris = sum(sum(max(0, len(p.vertices) - 2) for p in o.data.polygons) for o in bpy.data.objects if o.type == "MESH")
    print(f"  {out_path.name:20s} tris={tris:4d} bytes={os.path.getsize(out_path)}", flush=True)


def main():
    args = parse_args()
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    print("=== Building articulated NYC pedestrian ===", flush=True)
    build_ped_adult(out_dir)
    print("=== Done ===", flush=True)


if __name__ == "__main__":
    main()
