"""Minimal GLB writer for the mesh kit (static node trees; skinned models go through Blender)."""
import io
import json
import struct
from pathlib import Path

import numpy as np
from PIL import Image


def _axes(p):
    return np.stack([p[..., 0], p[..., 2], -p[..., 1]], -1)


def _quat(R):
    C = np.array([[1, 0, 0], [0, 0, 1], [0, -1, 0]], float)
    M = C @ np.asarray(R, float) @ C.T
    w = np.sqrt(max(0, 1 + np.trace(M))) / 2
    if w > 1e-3:
        q = np.array([(M[2, 1] - M[1, 2]), (M[0, 2] - M[2, 0]), (M[1, 0] - M[0, 1])]) / (4 * w)
        return [*q, w]
    val, vec = np.linalg.eigh((M + M.T) / 2)
    return [*vec[:, -1], 0.0]


class Scene:
    def __init__(self, generator="NYC Ride asset kit"):
        self.doc = {"asset": {"version": "2.0", "generator": generator}, "scene": 0, "scenes": [{"nodes": []}],
                    "nodes": [], "meshes": [], "accessors": [], "bufferViews": [], "materials": []}
        self.bin = bytearray()
        self.names, self.mats = {}, {}

    def _view(self, data, target=None):
        while len(self.bin) % 4:
            self.bin.append(0)
        v = {"buffer": 0, "byteOffset": len(self.bin), "byteLength": len(data)}
        if target:
            v["target"] = target
        self.bin += data
        self.doc["bufferViews"].append(v)
        return len(self.doc["bufferViews"]) - 1

    def _acc(self, a, kind, comp, target=None, norm=False):
        e = {"bufferView": self._view(a.tobytes(), target), "componentType": comp, "count": len(a), "type": kind}
        if norm:
            e["normalized"] = True
        if kind == "VEC3" and comp == 5126:
            e["min"], e["max"] = a.min(0).tolist(), a.max(0).tolist()
        self.doc["accessors"].append(e)
        return len(self.doc["accessors"]) - 1

    def texture(self, image, jpeg=False):
        if isinstance(image, np.ndarray):
            image = Image.fromarray(image)
        buf = io.BytesIO()
        image.save(buf, "JPEG", quality=92) if jpeg else image.save(buf, "PNG", optimize=True)
        for k in ("images", "textures", "samplers"):
            self.doc.setdefault(k, [])
        if not self.doc["samplers"]:
            self.doc["samplers"].append({"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497})
        self.doc["images"].append({"bufferView": self._view(buf.getvalue()), "mimeType": "image/jpeg" if jpeg else "image/png",
                                   "name": f"tex{len(self.doc['images'])}"})
        self.doc["textures"].append({"source": len(self.doc["images"]) - 1, "sampler": 0})
        return len(self.doc["textures"]) - 1

    def material(self, name, color=(1, 1, 1, 1), metal=0.0, rough=.6, albedo=None, orm=None, normal=None,
                 emissive=None, emissive_tex=None, alpha=None, cutoff=.5, double=False):
        """Textures are indices returned by texture(). alpha is None, 'MASK' or 'BLEND'."""
        pbr = {"baseColorFactor": list(color) + [1] * (4 - len(color)), "metallicFactor": metal, "roughnessFactor": rough}
        m = {"name": name, "pbrMetallicRoughness": pbr}
        if albedo is not None:
            pbr["baseColorTexture"] = {"index": albedo}
        if orm is not None:
            pbr["metallicRoughnessTexture"] = {"index": orm}
            m["occlusionTexture"] = {"index": orm}
        if normal is not None:
            m["normalTexture"] = {"index": normal}
        if emissive is not None:
            m["emissiveFactor"] = list(emissive)
        if emissive_tex is not None:
            m["emissiveTexture"] = {"index": emissive_tex}
        if alpha:
            m["alphaMode"] = alpha
            if alpha == "MASK":
                m["alphaCutoff"] = cutoff
        if double:
            m["doubleSided"] = True
        self.doc["materials"].append(m)
        self.mats[name] = len(self.doc["materials"]) - 1

    def node(self, name, parts=None, parent=None, at=(0, 0, 0), R=None, extras=None):
        """parts: {material name: Mesh}. Positions are relative to the node."""
        n = {"name": name}
        at = np.asarray(at, float)
        if np.abs(at).max() > 0:
            n["translation"] = _axes(at).tolist()
        if R is not None:
            n["rotation"] = _quat(R)
        if extras:
            n["extras"] = extras
        if parts:
            prims = []
            for mat, m in parts.items():
                if m is None or m.tris == 0:
                    continue
                at_ = {"POSITION": self._acc(_axes(m.pos).astype("<f4"), "VEC3", 5126, 34962),
                       "NORMAL": self._acc(_axes(m.nrm).astype("<f4"), "VEC3", 5126, 34962),
                       "TEXCOORD_0": self._acc((m.uv * [1, -1] + [0, 1]).astype("<f4"), "VEC2", 5126, 34962)}
                if (m.col < .999).any():
                    at_["COLOR_0"] = self._acc((np.clip(m.col, 0, 1) * 255 + .5).astype("u1"), "VEC4", 5121, 34962, True)
                small = len(m.pos) < 65535
                ix = m.idx.reshape(-1).astype("<u2" if small else "<u4")
                prims.append({"attributes": at_, "indices": self._acc(ix, "SCALAR", 5123 if small else 5125, 34963),
                              "material": self.mats[mat]})
            self.doc["meshes"].append({"name": name, "primitives": prims})
            n["mesh"] = len(self.doc["meshes"]) - 1
        self.doc["nodes"].append(n)
        i = len(self.doc["nodes"]) - 1
        self.names[name] = i
        if parent is None:
            self.doc["scenes"][0]["nodes"].append(i)
        else:
            self.doc["nodes"][self.names[parent]].setdefault("children", []).append(i)
        return name

    def save(self, path):
        while len(self.bin) % 4:
            self.bin.append(0)
        self.doc["buffers"] = [{"byteLength": len(self.bin)}]
        for k in ("materials", "meshes", "accessors", "bufferViews"):
            if not self.doc[k]:
                del self.doc[k]
        js = json.dumps(self.doc, separators=(",", ":")).encode()
        js += b" " * (-len(js) % 4)
        out = struct.pack("<4sII", b"glTF", 2, 28 + len(js) + len(self.bin))
        out += struct.pack("<I4s", len(js), b"JSON") + js + struct.pack("<I4s", len(self.bin), b"BIN\0") + bytes(self.bin)
        Path(path).parent.mkdir(parents=True, exist_ok=True)
        Path(path).write_bytes(out)
        return len(out)
