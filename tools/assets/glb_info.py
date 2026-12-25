"""List nodes, triangle counts and materials of GLB files."""
import json
import struct
import sys

for f in sys.argv[1:]:
    b = open(f, "rb").read()
    d = json.loads(b[20:20 + struct.unpack_from("<I", b, 12)[0]])
    total = 0
    print(f, "materials", [m["name"] for m in d.get("materials", [])])
    for n in d["nodes"]:
        if "mesh" in n:
            t = [(d["materials"][p["material"]]["name"] if "material" in p else "-", d["accessors"][p["indices"]]["count"] // 3) for p in d["meshes"][n["mesh"]]["primitives"]]
            total += sum(x[1] for x in t)
            print("  ", n["name"], t)
    print("   total", total)
