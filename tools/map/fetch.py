"""Download every raw source once into tools/map/cache (never committed).

    python tools/map/fetch.py            fetch what is missing
    python tools/map/fetch.py --force X  refetch layer X
"""
import argparse
import json
import sys
import time

import requests

from common import CACHE, FETCH_BOX, SKYLINE_BOX

UA = {"User-Agent": "nyc-ride-map-pipeline/1.0"}
SODA = "https://data.cityofnewyork.us/resource/{}.geojson"
OVERPASS = [
    "https://overpass.kumi.systems/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

# name -> (dataset id, geometry column)
NYC = {
    "roadbed": ("i36f-5ih7", "the_geom"),
    "sidewalk": ("52n9-sdep", "the_geom"),
    "median": ("ees7-4ufv", "the_geom"),
    "curb": ("5xvt-8cbk", "the_geom"),
    "pavement_edge": ("vs44-rznx", "the_geom"),
    "retaining_wall": ("s2pi-ccum", "the_geom"),
    "transport_structure": ("r9cu-9r7b", "the_geom"),
    "shoreline": ("59xk-wagz", "the_geom"),
    "park": ("y6ja-fw4f", "the_geom"),
    "openspace": ("b7j8-z8a7", "the_geom"),
    "parking_lot": ("7cgt-uhhz", "the_geom"),
    "plaza": ("ue2e-9jm2", "the_geom"),
    "hydro": ("pjs3-c3z5", "the_geom"),
    "hydro_structure": ("6hbv-tek4", "the_geom"),
    "centerline": ("inkn-q76z", "the_geom"),
    "bikeroute": ("mzxg-pwib", "the_geom"),
    "building": ("5zhs-2jue", "the_geom"),
    "tree": ("hn5i-inap", "location"),
    "hydrant": ("5bgh-vtsn", "the_geom"),
}
DEM = {
    "dem_a.tif": "https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/1m/Projects/NY_CMPG_2013/TIFF/USGS_one_meter_x58y452_NY_CMPG_2013.tif",
    "dem_b.tif": "https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/1m/Projects/NY_CMPG_2013/TIFF/USGS_one_meter_x58y451_NY_CMPG_2013.tif",
}
CITYGML = "https://s-media.nyc.gov/agencies/oti/DA_WISE_GML.zip"


def wkt(b):
    w, s, e, n = b
    return f"POLYGON(({w} {s},{e} {s},{e} {n},{w} {n},{w} {s}))"


def get(url, tries=5, **kw):
    for i in range(tries):
        try:
            r = requests.get(url, headers=UA, timeout=300, **kw)
            if r.status_code == 200:
                return r
            print("  http", r.status_code, r.text[:200])
        except requests.RequestException as ex:
            print("  retry", ex)
        time.sleep(5 * (i + 1))
    raise SystemExit(f"failed: {url}")


def soda(name, ds, where, select=None):
    feats, off, page = [], 0, 20000
    while True:
        p = {"$where": where, "$limit": page, "$offset": off, "$order": ":id"}
        if select:
            p["$select"] = select
        fs = get(SODA.format(ds), params=p).json()["features"]
        feats += fs
        off += page
        if len(fs) < page:
            break
    (CACHE / f"{name}.geojson").write_text(json.dumps({"type": "FeatureCollection", "features": feats}))
    print(name, len(feats))


def stream(url, path):
    tmp = path.with_suffix(".part")
    with requests.get(url, headers=UA, stream=True, timeout=300) as r:
        r.raise_for_status()
        with open(tmp, "wb") as f:
            for c in r.iter_content(1 << 20):
                f.write(c)
    tmp.rename(path)
    print(path.name, path.stat().st_size)


def overpass(name, q):
    for i in range(6):
        try:
            r = requests.post(OVERPASS[i % len(OVERPASS)], data={"data": q}, headers=UA, timeout=600)
            if r.status_code == 200 and "elements" in r.text[:2000]:
                (CACHE / f"{name}.json").write_text(r.text)
                print(name, len(r.json()["elements"]))
                return
            print("  overpass", r.status_code, r.text[:200])
        except requests.RequestException as ex:
            print("  retry", ex)
        time.sleep(15)
    raise SystemExit("overpass failed")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--force", nargs="*", default=[])
    a = ap.parse_args()

    def need(fn, key):
        return key in a.force or not (CACHE / fn).exists()

    for k, (ds, col) in NYC.items():
        if need(f"{k}.geojson", k):
            soda(k, ds, f"intersects({col}, '{wkt(FETCH_BOX)}')")
    if need("skyline.geojson", "skyline"):
        soda("skyline", "5zhs-2jue", f"intersects(the_geom, '{wkt(SKYLINE_BOX)}') AND height_roof > 180")
    if need("pluto.json", "pluto"):
        w, s, e, n = FETCH_BOX
        cols = ("bbl,address,bldgclass,landuse,yearbuilt,numfloors,retailarea,officearea,resarea,unitsres,"
                "bldgarea,latitude,longitude,histdist,landmark,numbldgs")
        rows = []
        while True:
            fs = get("https://data.cityofnewyork.us/resource/64uk-42ks.json", params={
                "$select": cols, "$limit": 20000, "$offset": len(rows), "$order": "bbl",
                "$where": f"latitude between {s} and {n} and longitude between {w} and {e}"}).json()
            rows += fs
            if len(fs) < 20000:
                break
        (CACHE / "pluto.json").write_text(json.dumps(rows))
        print("pluto", len(rows))
    for fn, url in DEM.items():
        if need(fn, fn):
            stream(url, CACHE / fn)
    w, s, e, n = FETCH_BOX
    bb = f"{s},{w},{n},{e}"
    H = f"[out:json][timeout:300][maxsize:900000000][bbox:{bb}];"
    if need("osm_ways.json", "osm_ways"):
        overpass("osm_ways", H + '(way[highway];way[railway];way[barrier];way[man_made];way[bridge];way[tunnel];'
                 'way[footway];way["area:highway"];);out body geom;')
    if need("osm_areas.json", "osm_areas"):
        overpass("osm_areas", H + '(wr[leisure];wr[natural];wr[landuse];wr[amenity];wr[tourism];wr[historic];'
                 'wr[waterway];wr[place];wr[man_made];);out body geom;')
    if need("osm_buildings.json", "osm_buildings"):
        overpass("osm_buildings", H + '(wr["building:part"];wr[building][name];wr[building]["building:levels"];);out body geom;')
    if need("osm_nodes.json", "osm_nodes"):
        overpass("osm_nodes", H + '(node[highway];node[amenity];node[shop];node[railway];node[historic];node[tourism];'
                 'node[natural];node[barrier];node[man_made];node[emergency];node[name];);out body;')
    if need("osm_nj.json", "osm_nj"):
        overpass("osm_nj", '[out:json][timeout:300];(way[building](if:number(t["height"])>25||number(t["building:levels"])>7)'
                 '(40.725,-74.045,40.800,-74.005);way[natural=coastline](40.70,-74.06,40.83,-73.90););out body geom;')
    if need("citygml.zip", "citygml"):
        stream(CITYGML, CACHE / "citygml.zip")
    print("done")


if __name__ == "__main__":
    sys.exit(main())
