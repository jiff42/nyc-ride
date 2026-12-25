"""Build the player rider GLB + LOD1/LOD2 using Blender 4.5 + MPFB 2.0.18.

Usage:
    blender -b -P tools/assets/riders/build_rider.py [-- --out game/assets/models/riders]

Assets used (all verified CC0 / CC-BY):
  - MakeHuman system assets (CC0): base mesh, young_caucasian_male skin, eyebrow001,
    brown eyes, short02 hair, male_casualsuit05 (charcoal jacket + blue jeans, no logo).
  - shoes02_ccby (CC BY 3.0, author: punkduck): punkduck_cycling_shoes.
  - Procedural urban cycling helmet (CC0, NYC Ride).

Outputs in --out:
  - rider_default.glb       (LOD0 <= 25,000 tris)
  - rider_default_lod1.glb  (LOD1 <=  8,000 tris)
  - rider_default_lod2.glb  (LOD2 <=  2,500 tris)
  - rider_meta.json         (measured height, limb lengths, bone list, tri counts)
"""
import argparse
import json
import math
import os
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

from bl_ext.user_default.mpfb.services.assetservice import AssetService
from bl_ext.user_default.mpfb.services.humanservice import HumanService
from bl_ext.user_default.mpfb.services.rigservice import RigService

BONE_MAP = {
    "pelvis": "Hips",
    "spine_01": "Spine",
    "spine_02": "Chest",
    "spine_03": "UpperChest",
    "neck_01": "Neck",
    "head": "Head",
    "clavicle_l": "LeftShoulder",
    "upperarm_l": "LeftUpperArm",
    "lowerarm_l": "LeftLowerArm",
    "hand_l": "LeftHand",
    "thigh_l": "LeftUpperLeg",
    "calf_l": "LeftLowerLeg",
    "foot_l": "LeftFoot",
    "ball_l": "LeftToes",
    "clavicle_r": "RightShoulder",
    "upperarm_r": "RightUpperArm",
    "lowerarm_r": "RightLowerArm",
    "hand_r": "RightHand",
    "thigh_r": "RightUpperLeg",
    "calf_r": "RightLowerLeg",
    "foot_r": "RightFoot",
    "ball_r": "RightToes",
    "thumb_01_l": "LeftThumbMetacarpal",
    "thumb_02_l": "LeftThumbProximal",
    "thumb_03_l": "LeftThumbDistal",
    "index_01_l": "LeftIndexProximal",
    "index_02_l": "LeftIndexIntermediate",
    "index_03_l": "LeftIndexDistal",
    "middle_01_l": "LeftMiddleProximal",
    "middle_02_l": "LeftMiddleIntermediate",
    "middle_03_l": "LeftMiddleDistal",
    "ring_01_l": "LeftRingProximal",
    "ring_02_l": "LeftRingIntermediate",
    "ring_03_l": "LeftRingDistal",
    "pinky_01_l": "LeftLittleProximal",
    "pinky_02_l": "LeftLittleIntermediate",
    "pinky_03_l": "LeftLittleDistal",
    "thumb_01_r": "RightThumbMetacarpal",
    "thumb_02_r": "RightThumbProximal",
    "thumb_03_r": "RightThumbDistal",
    "index_01_r": "RightIndexProximal",
    "index_02_r": "RightIndexIntermediate",
    "index_03_r": "RightIndexDistal",
    "middle_01_r": "RightMiddleProximal",
    "middle_02_r": "RightMiddleIntermediate",
    "middle_03_r": "RightMiddleDistal",
    "ring_01_r": "RightRingProximal",
    "ring_02_r": "RightRingIntermediate",
    "ring_03_r": "RightRingDistal",
    "pinky_01_r": "RightLittleProximal",
    "pinky_02_r": "RightLittleIntermediate",
    "pinky_03_r": "RightLittleDistal",
}

LOD_TARGETS = [
    ("", 23500, 1024),
    ("_lod1", 7200, 512),
    ("_lod2", 1950, 256),
]


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    ap = argparse.ArgumentParser()
    default_out = str(Path(__file__).resolve().parents[3] / "game/assets/models/riders")
    ap.add_argument("--out", default=default_out)
    return ap.parse_args(argv)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def find_mh_asset(subdir, name_contains):
    roots = AssetService.get_available_data_roots()
    for root in roots:
        d = Path(root) / subdir
        if not d.exists():
            continue
        for p in sorted(d.rglob("*")):
            if p.suffix in (".mhclo", ".mhmat") and name_contains in p.name.lower():
                return str(p)
    raise FileNotFoundError(f"Could not find MakeHuman asset {subdir}/{name_contains}")


def make_vertex_color_mat(name, roughness=0.55, metallic=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    vcol = nt.nodes.new("ShaderNodeVertexColor")
    vcol.layer_name = "Col"
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    nt.links.new(vcol.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def paint_mesh_vcol(mesh, color_rgba):
    if not mesh.color_attributes:
        col = mesh.color_attributes.new(name="Col", type="BYTE_COLOR", domain="CORNER")
    else:
        col = mesh.color_attributes.active_color
        col.name = "Col"
    for item in col.data:
        item.color = color_rgba


def simplify_material_to_gltf(mat, fallback_name, max_res=1024, roughness=0.72, metallic=0.0):
    """Extract first diffuse/color image texture from MPFB shader into a clean glTF Principled BSDF."""
    img = None
    if mat and mat.use_nodes:
        for node in mat.node_tree.nodes:
            if node.type == "TEX_IMAGE" and node.image is not None:
                # Prefer albedo/diffuse texture over normal/roughness
                iname = node.image.name.lower()
                if "normal" in iname or "bump" in iname or "rough" in iname or "spec" in iname:
                    continue
                img = node.image
                break
    out_mat = bpy.data.materials.new(fallback_name)
    out_mat.use_nodes = True
    nt = out_mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if img is not None:
        if img.size[0] > max_res or img.size[1] > max_res:
            w, h = img.size[0], img.size[1]
            scale = max_res / max(w, h)
            img.scale(max(1, int(w * scale)), max(1, int(h * scale)))
        if not img.packed_file:
            try:
                img.pack()
            except Exception:
                pass
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = img
        nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    else:
        bsdf.inputs["Base Color"].default_value = (0.45, 0.42, 0.40, 1.0)
    return out_mat


def build_helmet(head_center, head_radius_x, head_radius_y, head_radius_z, armature, headgear_mat):
    """Create a sleek urban commuter cycling helmet weighted 100% to Head bone."""
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=28, v_segments=16, radius=1.0)
    to_del = []
    for v in bm.verts:
        p = v.co
        # Cut lower rim slightly higher at front forehead (above brows), lower at back of skull
        cut_z = -0.12 - 0.16 * max(0.0, -p.y) + 0.16 * max(0.0, p.y)
        if p.z < cut_z:
            to_del.append(v)
            continue
        sx = head_radius_x * 1.12
        sy = head_radius_y * 1.15
        sz = head_radius_z * 1.05
        # Subtle outward flare only at the very bottom brim
        brim = 1.0 + 0.025 * max(0.0, 0.05 - p.z)
        x = p.x * sx * brim
        y = p.y * sy * brim
        z = p.z * sz
        # Sleek rear tail and modest front sun visor lip
        if p.y < -0.40 and p.z < 0.25:
            y -= 0.022 * (-p.y - 0.40)
        if p.y > 0.70 and 0.0 < p.z < 0.24:
            y += 0.028 * (p.y - 0.70)
            z -= 0.006 * (p.y - 0.70)
        v.co = Vector((x, y, z))
    bmesh.ops.delete(bm, geom=to_del, context="VERTS")
    bm.normal_update()

    mesh = bpy.data.meshes.new("HelmetMesh")
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new("Helmet", mesh)
    bpy.context.scene.collection.objects.link(obj)
    sol = obj.modifiers.new("Solidify", "SOLIDIFY")
    sol.thickness = 0.014
    sol.offset = 1.0
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.modifier_apply(modifier=sol.name)

    # Color shell matte slate blue-grey, inner rim dark charcoal, rear reflector red
    col = obj.data.color_attributes.new(name="Col", type="BYTE_COLOR", domain="CORNER")
    for poly in obj.data.polygons:
        c = (0.14, 0.19, 0.24, 1.0)
        local_dir = poly.center.normalized()
        if poly.normal.dot(local_dir) < -0.15:
            c = (0.04, 0.04, 0.045, 1.0)
        elif poly.center.y < -0.095 and poly.center.z < 0.015:
            c = (0.76, 0.14, 0.10, 1.0)
        for li in poly.loop_indices:
            col.data[li].color = c

    for poly in obj.data.polygons:
        poly.use_smooth = True

    obj.data.transform(Matrix.Translation(head_center))
    obj.data.update()
    obj.data.materials.clear()
    obj.data.materials.append(headgear_mat)

    vg = obj.vertex_groups.new(name="Head")
    vg.add(list(range(len(obj.data.vertices))), 1.0, "REPLACE")
    obj.parent = armature
    obj.matrix_parent_inverse = Matrix.Identity(4)
    arm_mod = obj.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = armature
    obj.select_set(False)
    return obj


def build_base_rider(max_res=1024):
    clear_scene()
    from bl_ext.user_default.mpfb.services.targetservice import TargetService
    macro = TargetService.get_default_macro_info_dict()
    macro.update({
        "gender": 1.0,      # adult male
        "age": 0.52,        # ~30 years old
        "muscle": 0.56,
        "weight": 0.45,
        "height": 0.55,     # ~1.79 m realistic adult cyclist
        "proportions": 0.72,
    })
    basemesh = HumanService.create_human(
        mask_helpers=True,
        detailed_helpers=False,
        extra_vertex_groups=True,
        feet_on_ground=False,
        scale=0.1,
        macro_detail_dict=macro,
    )
    basemesh.name = "RiderBase"

    # Load verified CC0 skin
    skin_path = find_mh_asset("skins", "young_caucasian_male")
    HumanService.set_character_skin(skin_path, basemesh, skin_type="MAKESKIN")

    # Add game_engine 53-bone rig (has all humanoid + finger bones)
    armature = HumanService.add_builtin_rig(basemesh, "game_engine", import_weights=True)
    armature.name = "RiderRig"

    # Equip verified CC0 + CC-BY clothes/hair/eyes/shoes
    assets = [
        ("Clothes", find_mh_asset("clothes", "male_casualsuit05.mhclo")),
        ("Clothes", find_mh_asset("clothes", "punkduck_cycling_shoes.mhclo")),
        ("Hair", find_mh_asset("hair", "short02.mhclo")),
        ("Eyebrows", find_mh_asset("eyebrows", "eyebrow001.mhclo")),
        ("Eyes", find_mh_asset("eyes", "high-poly.mhclo")),
    ]
    equipped = {}
    for atype, path in assets:
        obj = HumanService.add_mhclo_asset(
            path,
            basemesh,
            asset_type=atype,
            subdiv_levels=0,
            material_type="MAKESKIN",
            set_up_rigging=True,
            interpolate_weights=True,
            import_subrig=False,
            import_weights=True,
        )
        equipped[atype + ":" + Path(path).stem] = obj

    # Bake shape keys and apply mask modifiers so hidden skin underneath clothes is dropped!
    bpy.ops.object.select_all(action="DESELECT")
    for obj in list(bpy.data.objects):
        if obj.type != "MESH":
            continue
        bpy.context.view_layer.objects.active = obj
        if obj.data.shape_keys:
            obj.select_set(True)
            bpy.ops.object.shape_key_remove(all=True, apply_mix=True)
            obj.select_set(False)
        for mod in list(obj.modifiers):
            if mod.type == "MASK":
                try:
                    bpy.ops.object.modifier_apply(modifier=mod.name)
                except Exception:
                    obj.modifiers.remove(mod)

    # Refit the armature to the baked basemesh vertices (MPFB fits rigs against the raw Basis before shape keys are applied).
    from bl_ext.user_default.mpfb.services.rigservice import RigService
    RigService.refit_existing_armature(armature, basemesh)

    # Bake every mesh & armature into clean world space rotated 180° around Z (+Y forward in Blender = -Z in glTF),
    # then translate both edit_bones and mesh vertices identically so feet sit at Z=0 with identity transforms.
    rot_z180 = Matrix.Rotation(math.pi, 4, "Z")
    bpy.ops.object.select_all(action="DESELECT")
    for obj in bpy.data.objects:
        if obj.type == "MESH":
            mw = rot_z180 @ obj.matrix_world
            obj.parent = None
            obj.matrix_world = Matrix.Identity(4)
            obj.data.transform(mw)
            obj.data.update()

    # Transform armature edit bones by the exact same matrix
    arm_mw = rot_z180 @ armature.matrix_world
    armature.matrix_world = Matrix.Identity(4)
    bpy.context.view_layer.objects.active = armature
    bpy.ops.object.mode_set(mode="EDIT")
    eb = armature.data.edit_bones
    if "pelvis" in eb and "Root" in eb:
        eb["pelvis"].parent = None
        eb.remove(eb["Root"])
    for b in eb:
        b.transform(arm_mw, scale=True, roll=True)
    for old, new in BONE_MAP.items():
        if old in eb:
            eb[old].name = new
    bpy.ops.object.mode_set(mode="OBJECT")

    # Shift both mesh vertices and bones vertically so lowest vertex sits exactly at Z = 0
    min_z = min(
        v.co.z
        for obj in bpy.data.objects
        if obj.type == "MESH"
        for v in obj.data.vertices
    )
    dz = -min_z
    shift_m = Matrix.Translation((0.0, 0.0, dz))
    for obj in bpy.data.objects:
        if obj.type == "MESH":
            obj.data.transform(shift_m)
            obj.data.update()
            obj.parent = armature
            obj.matrix_parent_inverse = Matrix.Identity(4)
            for vg in obj.vertex_groups:
                if vg.name in BONE_MAP:
                    vg.name = BONE_MAP[vg.name]
            for mod in list(obj.modifiers):
                if mod.type == "ARMATURE":
                    mod.object = armature
    bpy.context.view_layer.objects.active = armature
    bpy.ops.object.mode_set(mode="EDIT")
    for b in armature.data.edit_bones:
        b.transform(shift_m)
    bpy.ops.object.mode_set(mode="OBJECT")

    def bone_head(name):
        return armature.data.bones[name].head_local.copy()

    leg_len = (bone_head("LeftUpperLeg") - bone_head("LeftLowerLeg")).length + \
              (bone_head("LeftLowerLeg") - bone_head("LeftFoot")).length
    arm_len = (bone_head("LeftUpperArm") - bone_head("LeftLowerArm")).length + \
              (bone_head("LeftLowerArm") - bone_head("LeftHand")).length
    neck_pos = bone_head("Neck")
    head_pos = bone_head("Head")
    max_z = max(v.co.z for obj in bpy.data.objects if obj.type == "MESH" for v in obj.data.vertices)
    print(
        f"  aligned bones: Hips.z={bone_head('Hips').z:.3f} Neck.z={neck_pos.z:.3f} "
        f"Head.z={head_pos.z:.3f} LeftFoot.z={bone_head('LeftFoot').z:.3f} max_z={max_z:.3f}",
        flush=True,
    )
    assert 0.04 <= bone_head("LeftFoot").z <= 0.18, f"LeftFoot.z out of range: {bone_head('LeftFoot').z}"
    assert 0.80 <= bone_head("Hips").z <= 1.12, f"Hips.z out of range: {bone_head('Hips').z}"
    assert 1.38 <= neck_pos.z <= 1.62, f"Neck.z out of range: {neck_pos.z}"
    assert 1.48 <= head_pos.z <= 1.72, f"Head.z out of range: {head_pos.z}"

    # Create at most 4 clean materials: Skin, Clothes, Shoes, Headgear
    skin_src = basemesh.data.materials[0] if basemesh.data.materials else None
    skin_mat = simplify_material_to_gltf(skin_src, "Skin", max_res=max_res, roughness=0.62)

    suit_obj = next(v for k, v in equipped.items() if "male_casualsuit05" in k)
    clothes_src = suit_obj.data.materials[0] if suit_obj.data.materials else None
    clothes_mat = simplify_material_to_gltf(clothes_src, "Clothes", max_res=max_res, roughness=0.82)

    shoes_obj = next(v for k, v in equipped.items() if "cycling_shoes" in k)
    shoes_src = shoes_obj.data.materials[0] if shoes_obj.data.materials else None
    shoes_mat = simplify_material_to_gltf(shoes_src, "Shoes", max_res=min(max_res, 512), roughness=0.58)

    headgear_mat = make_vertex_color_mat("Headgear", roughness=0.45, metallic=0.05)

    # Build procedural cycling helmet sized and centered directly on the actual hair/head mesh
    hair_obj = next(v for k, v in equipped.items() if "short02" in k)
    eyes_obj = next(v for k, v in equipped.items() if "high-poly" in k)
    brows_obj = next(v for k, v in equipped.items() if "eyebrow001" in k)

    hair_xs = [v.co.x for v in hair_obj.data.vertices]
    hair_ys = [v.co.y for v in hair_obj.data.vertices]
    hair_zs = [v.co.z for v in hair_obj.data.vertices]
    hx = (max(hair_xs) - min(hair_xs)) * 0.5
    hy = (max(hair_ys) - min(hair_ys)) * 0.5
    hz = (max(hair_zs) - min(hair_zs)) * 0.5
    helmet_center = Vector((
        0.0,
        (min(hair_ys) + max(hair_ys)) * 0.5 - 0.005,
        max(hair_zs) - hz * 0.72,
    ))
    helmet_obj = build_helmet(helmet_center, max(0.088, hx * 0.96), max(0.108, hy * 0.98), max(0.102, hz * 0.98), armature, headgear_mat)
    helmet_obj.matrix_parent_inverse = Matrix.Identity(4)

    # Assign unified materials & vertex colors for Headgear
    basemesh.data.materials.clear()
    basemesh.data.materials.append(skin_mat)
    suit_obj.data.materials.clear()
    suit_obj.data.materials.append(clothes_mat)
    shoes_obj.data.materials.clear()
    shoes_obj.data.materials.append(shoes_mat)

    for obj, rgba in (
        (hair_obj, (0.09, 0.06, 0.04, 1.0)),
        (brows_obj, (0.07, 0.05, 0.03, 1.0)),
        (eyes_obj, (0.14, 0.10, 0.07, 1.0)),
    ):
        obj.data.materials.clear()
        obj.data.materials.append(headgear_mat)
        paint_mesh_vcol(obj.data, rgba)

    # Split basemesh into Head vertices (above neck cut) and Body vertices (torso, arms, hands, legs)
    head_cut_z = neck_pos.z + 0.045
    bpy.ops.object.select_all(action="DESELECT")
    head_skin = basemesh.copy()
    head_skin.data = basemesh.data.copy()
    head_skin.name = "HeadSkin"
    bpy.context.scene.collection.objects.link(head_skin)

    bm = bmesh.new()
    bm.from_mesh(basemesh.data)
    del_v = [v for v in bm.verts if v.co.z > head_cut_z]
    bmesh.ops.delete(bm, geom=del_v, context="VERTS")
    bm.to_mesh(basemesh.data)
    bm.free()

    bm = bmesh.new()
    bm.from_mesh(head_skin.data)
    del_v = [v for v in bm.verts if v.co.z <= head_cut_z - 0.012]
    bmesh.ops.delete(bm, geom=del_v, context="VERTS")
    bm.to_mesh(head_skin.data)
    bm.free()

    # Join Head parts -> single mesh object named "Head"
    bpy.ops.object.select_all(action="DESELECT")
    for o in (head_skin, hair_obj, brows_obj, eyes_obj, helmet_obj):
        o.select_set(True)
    bpy.context.view_layer.objects.active = head_skin
    bpy.ops.object.join()
    head_obj = bpy.context.view_layer.objects.active
    head_obj.name = "Head"
    head_obj.data.name = "Head"

    # Join Body parts -> single mesh object named "Body"
    bpy.ops.object.select_all(action="DESELECT")
    for o in (basemesh, suit_obj, shoes_obj):
        o.select_set(True)
    bpy.context.view_layer.objects.active = basemesh
    bpy.ops.object.join()
    body_obj = bpy.context.view_layer.objects.active
    body_obj.name = "Body"
    body_obj.data.name = "Body"

    # Ensure clean Armature modifier & smooth shading on both objects
    for obj in (head_obj, body_obj):
        obj.parent = armature
        obj.matrix_parent_inverse = Matrix.Identity(4)
        for mod in list(obj.modifiers):
            if mod.type == "ARMATURE":
                mod.object = armature
        for poly in obj.data.polygons:
            poly.use_smooth = True

    head_min_z = min(v.co.z for v in head_obj.data.vertices)
    body_max_x = max(abs(v.co.x) for v in body_obj.data.vertices)
    assert head_min_z >= neck_pos.z, f"Head mesh dips into torso: {head_min_z:.3f} < {neck_pos.z:.3f}"
    assert body_max_x >= 0.35, f"Body mesh missing arms/hands: max |x|={body_max_x:.3f}"

    meta = {
        "height_m": round(max_z, 3),
        "leg_length_m": round(leg_len, 3),
        "arm_length_m": round(arm_len, 3),
        "bones": [b.name for b in armature.data.bones],
        "bone_count": len(armature.data.bones),
        "materials": sorted({m.name for o in (head_obj, body_obj) for m in o.data.materials}),
    }
    return armature, head_obj, body_obj, meta


def tri_count(obj):
    dg = bpy.context.evaluated_depsgraph_get()
    ev = obj.evaluated_get(dg)
    m = ev.to_mesh()
    m.calc_loop_triangles()
    n = len(m.loop_triangles)
    ev.to_mesh_clear()
    return n


def decimate_to(obj, target_tris):
    cur = tri_count(obj)
    if cur <= target_tris:
        return cur
    ratio = max(0.05, min(0.99, target_tris / float(cur)))
    mod = obj.modifiers.new("DecimateLOD", "DECIMATE")
    mod.decimate_type = "COLLAPSE"
    mod.ratio = ratio
    mod.use_collapse_triangulate = True
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    # Apply decimate BEFORE armature modifier so weights stay attached
    bpy.ops.object.modifier_move_to_index(modifier=mod.name, index=0)
    bpy.ops.object.modifier_apply(modifier=mod.name)
    return tri_count(obj)


def export_lod(out_path, target_tris, max_res):
    armature, head_obj, body_obj, meta = build_base_rider(max_res=max_res)
    # Split budget ~25% Head / ~75% Body
    h_cur = tri_count(head_obj)
    b_cur = tri_count(body_obj)
    total = h_cur + b_cur
    if total > target_tris:
        h_target = max(350, int(target_tris * min(0.30, max(0.18, h_cur / max(total, 1)))))
        b_target = max(600, target_tris - h_target)
        h_cur = decimate_to(head_obj, h_target)
        b_cur = decimate_to(body_obj, b_target)

    # Export glTF binary (+Y up, -Z forward from Blender +Y forward)
    bpy.ops.object.select_all(action="DESELECT")
    armature.select_set(True)
    head_obj.select_set(True)
    body_obj.select_set(True)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=out_path,
        export_format="GLB",
        use_selection=True,
        export_apply=False,
        export_yup=True,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_image_format="JPEG",
        export_jpeg_quality=88,
        export_skins=True,
        export_all_influences=False,
        export_def_bones=False,
        export_animations=False,
    )
    meta["head_tris"] = h_cur
    meta["body_tris"] = b_cur
    meta["total_tris"] = h_cur + b_cur
    meta["bytes"] = os.path.getsize(out_path)
    return meta


def main():
    args = parse_args()
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    report = {}
    for suf, target, res in LOD_TARGETS:
        p = out_dir / f"rider_default{suf}.glb"
        print(f"=== Building {p.name} (target <= {target} tris, tex <= {res}) ===", flush=True)
        meta = export_lod(str(p), target, res)
        report[p.name] = meta
        print(
            f"  height={meta['height_m']}m leg={meta['leg_length_m']}m arm={meta['arm_length_m']}m "
            f"bones={meta['bone_count']} mats={meta['materials']} "
            f"tris={meta['total_tris']} (head={meta['head_tris']}, body={meta['body_tris']}) "
            f"bytes={meta['bytes']}",
            flush=True,
        )
    (out_dir / "rider_meta.json").write_text(json.dumps(report, indent=2), encoding="utf-8")


if __name__ == "__main__":
    main()
