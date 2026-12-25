"""Verify rider joint deformation: bend knees 120° and hips 100° using world X axis and render Cycles previews.

Usage:
    blender -b -P tools/assets/riders/test_deform.py -- out_dir game/assets/models/riders/rider_default.glb
"""
import math
import os
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

HDRI = Path(os.environ.get("NYC_ASSET_CACHE", Path.home() / "cache/nyc-ride")) / "ph/street.hdr"


def setup_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.render.engine = "CYCLES"
    s.cycles.samples = 24
    s.cycles.use_denoising = True
    s.render.resolution_x, s.render.resolution_y = 640, 480
    s.view_settings.view_transform = "AgX"
    w = bpy.data.worlds.new("w")
    s.world = w
    w.use_nodes = True
    if HDRI.exists():
        env = w.node_tree.nodes.new("ShaderNodeTexEnvironment")
        env.image = bpy.data.images.load(str(HDRI))
        w.node_tree.links.new(env.outputs[0], w.node_tree.nodes["Background"].inputs[0])
    bpy.ops.mesh.primitive_plane_add(size=20)
    sun = bpy.data.lights.new("sun", "SUN")
    sun.energy = 3.0
    so = bpy.data.objects.new("sun", sun)
    so.rotation_euler = (math.radians(48), 0, math.radians(35))
    s.collection.objects.link(so)
    return s


def rot_world_x(pb, arm, name, deg):
    """Rotate bone around world +X axis (facing +Y -> positive deg tilts top backward, negative tilts forward)."""
    if name not in pb:
        return
    b = pb[name]
    rot_w = Matrix.Rotation(math.radians(deg), 4, "X")
    m = b.matrix.copy()
    pos = m.to_translation()
    new_m = Matrix.Translation(pos) @ rot_w @ Matrix.Translation(-pos) @ m
    b.matrix = new_m
    bpy.context.view_layer.update()


def main():
    argv = sys.argv[sys.argv.index("--") + 1 :]
    out_dir = Path(argv[0])
    glb = os.path.abspath(argv[1])
    out_dir.mkdir(parents=True, exist_ok=True)
    s = setup_scene()
    bpy.ops.import_scene.gltf(filepath=glb)
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    arm.animation_data_clear()

    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="POSE")
    pb = arm.pose.bones
    # Facing +Y, +Z up, +X right:
    # Thigh swings forward (+Y) -> rotate +deg around +X? Right-hand rule on +X: +Y -> +Z, -Z -> +Y!
    # So +deg around +X swings a downward (-Z) thigh FORWARD (+Y)!
    # Knee bends backward (-Y) -> -deg around +X swings a downward (-Z) calf BACKWARD (-Y)!
    # Spine bends forward (+Y) -> -deg around +X swings an upward (+Z) spine FORWARD (+Y)!
    rot_world_x(pb, arm, "Spine", -18)
    rot_world_x(pb, arm, "Chest", -14)
    rot_world_x(pb, arm, "LeftUpperLeg", 100)   # 100° hip bend test!
    rot_world_x(pb, arm, "RightUpperLeg", 70)
    rot_world_x(pb, arm, "LeftLowerLeg", -120)  # 120° knee bend test!
    rot_world_x(pb, arm, "RightLowerLeg", -85)
    rot_world_x(pb, arm, "LeftFoot", 20)
    rot_world_x(pb, arm, "RightFoot", 15)
    rot_world_x(pb, arm, "LeftUpperArm", 55)
    rot_world_x(pb, arm, "RightUpperArm", 55)
    rot_world_x(pb, arm, "LeftLowerArm", 30)
    rot_world_x(pb, arm, "RightLowerArm", 30)
    bpy.ops.object.mode_set(mode="OBJECT")

    cam_data = bpy.data.cameras.new("cam")
    cam = bpy.data.objects.new("cam", cam_data)
    s.collection.objects.link(cam)
    s.camera = cam
    target = Vector((0.0, 0.05, 0.92))
    for name, az, el, dist in (
        ("deform_side", 90, 5, 2.5),
        ("deform_3q", 40, 12, 2.6),
        ("deform_knee", 95, 0, 1.35),
    ):
        a, e = math.radians(az), math.radians(el)
        cam.location = target + Vector((math.sin(a) * math.cos(e), math.cos(a) * math.cos(e), math.sin(e))) * dist
        cam.rotation_euler = (target - cam.location).to_track_quat("-Z", "Y").to_euler()
        s.render.filepath = str(out_dir / f"{name}.png")
        bpy.ops.render.render(write_still=True)
    print("DEFORM RENDERS DONE:", out_dir)


if __name__ == "__main__":
    main()
