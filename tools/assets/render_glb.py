"""Render GLB previews with Cycles on the CPU.

blender -b -P render_glb.py -- out_dir [--az 35] [--el 12] [--dist 1.0] [--lod 0] [--size 640x480] [--samples 24] [--anim NAME:FRAME] a.glb b.glb
--dist multiplies the distance that frames the model; --metres N places the camera N metres away instead (riding view).
"""
import argparse
import math
import os
import sys
from pathlib import Path

import bpy
from mathutils import Vector

HDRI = Path(os.environ.get("NYC_ASSET_CACHE", Path.home() / "cache/nyc-ride")) / "ph/street.hdr"


def reset(args):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.render.engine = "CYCLES"
    s.cycles.samples = args.samples
    s.cycles.use_denoising = True
    s.render.resolution_x, s.render.resolution_y = map(int, args.size.split("x"))
    s.view_settings.view_transform = "AgX"
    w = bpy.data.worlds.new("w")
    s.world = w
    w.use_nodes = True
    env = w.node_tree.nodes.new("ShaderNodeTexEnvironment")
    env.image = bpy.data.images.load(str(HDRI))
    w.node_tree.links.new(env.outputs[0], w.node_tree.nodes["Background"].inputs[0])
    bpy.ops.mesh.primitive_plane_add(size=200)
    m = bpy.data.materials.new("floor")
    m.use_nodes = True
    m.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (.18, .18, .18, 1)
    bpy.context.object.data.materials.append(m)
    sun = bpy.data.lights.new("sun", "SUN")
    sun.energy, sun.angle = 3, .02
    so = bpy.data.objects.new("sun", sun)
    so.rotation_euler = (math.radians(48), 0, math.radians(35))
    s.collection.objects.link(so)
    return s


def main():
    p = argparse.ArgumentParser()
    p.add_argument("out")
    p.add_argument("files", nargs="+")
    p.add_argument("--az", type=float, default=35)
    p.add_argument("--el", type=float, default=12)
    p.add_argument("--dist", type=float, default=1)
    p.add_argument("--metres", type=float)
    p.add_argument("--lod", default="0")
    p.add_argument("--size", default="640x480")
    p.add_argument("--samples", type=int, default=24)
    p.add_argument("--anim")
    p.add_argument("--suffix", default="")
    args = p.parse_args(sys.argv[sys.argv.index("--") + 1:])
    os.makedirs(args.out, exist_ok=True)
    for f in args.files:
        s = reset(args)
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=os.path.abspath(f))
        new = [o for o in bpy.data.objects if o not in before]
        if args.anim:
            name, frame = args.anim.rsplit(":", 1)
            act = next(a for a in bpy.data.actions if a.name.startswith(name))
            for o in new:
                if o.type == "ARMATURE":
                    o.animation_data_create().action = act
                    if act.slots:
                        o.animation_data.action_slot = act.slots[0]
            s.frame_set(int(frame))
        pts = []
        dg = bpy.context.evaluated_depsgraph_get()
        for o in new:
            if o.type != "MESH":
                continue
            lod = o.name.rsplit("_LOD", 1)[1][:1] if "_LOD" in o.name else None
            if (lod is not None and lod != args.lod) or "Icosphere" in o.name:
                o.hide_render = True
                continue
            pts += [o.matrix_world @ Vector(c) for c in o.evaluated_get(dg).bound_box]
        lo = Vector(min(v[i] for v in pts) for i in range(3))
        hi = Vector(max(v[i] for v in pts) for i in range(3))
        mid, rad = (lo + hi) / 2, (hi - lo).length / 2
        cam = bpy.data.cameras.new("c")
        cam.angle = math.radians(40)
        co = bpy.data.objects.new("c", cam)
        s.collection.objects.link(co)
        s.camera = co
        d = args.metres or args.dist * rad / math.sin(math.radians(16))
        az, el = math.radians(args.az), math.radians(args.el)
        # glTF -Z forward arrives as Blender +Y forward, so azimuth 0 looks at the front.
        co.location = mid + d * Vector((math.sin(az) * math.cos(el), math.cos(az) * math.cos(el), math.sin(el)))
        co.location.z = max(co.location.z, .05)
        co.rotation_euler = (mid - co.location).to_track_quat("-Z", "Y").to_euler()
        s.render.filepath = os.path.join(args.out, Path(f).stem + args.suffix + ".png")
        bpy.ops.render.render(write_still=True)


main()
