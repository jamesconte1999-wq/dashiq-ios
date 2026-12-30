#!/usr/bin/env python3
"""Builds the offline cycling graph, merchant list and suburb list bundled with DashIQ.

Inputs (downloaded once into --cache, all free and keyless):
  * OpenStreetMap via Overpass (ODbL 1.0)
  * Geoscience Australia 5 m LiDAR bare-earth DEM via WCS (CC BY 4.0)

Outputs in Packages/DashCore/Sources/DashCore/Resources:
  graph.bin      junction graph with hill-adjusted lengths in both directions
  merchants.tsv  name, lat, lon, category
  suburbs.tsv    name, lat, lon

Run: pip install numpy tifffile imagecodecs scipy && python3 tools/build_geodata.py
"""
import argparse, collections, json, math, pathlib, struct, time, urllib.parse, urllib.request
import numpy as np
import tifffile
from scipy.ndimage import gaussian_filter

SOUTH, WEST, NORTH, EAST = -33.862, 151.075, -33.745, 151.262
BOX = f"({SOUTH},{WEST},{NORTH},{EAST})"
FOOD = "restaurant|fast_food|cafe|food_court|ice_cream|pub|bar|pharmacy|fuel"
QUERIES = {
    "ways": f'way["highway"]{BOX};(._;>;);out body qt;',
    "p1": f'node["amenity"~"^({FOOD})$"]["name"]{BOX};out;',
    "p2": f'way["amenity"~"^({FOOD})$"]["name"]{BOX};out center tags;',
    "p3": f'node["shop"]["name"]{BOX};out;',
    "p4": f'way["shop"]["name"]{BOX};out center tags;',
    "s1": f'node["place"]["name"]{BOX};out;',
}
HOSTS = ["https://overpass-api.de/api/interpreter", "https://overpass.private.coffee/api/interpreter",
         "https://overpass.kumi.systems/api/interpreter", "https://overpass.openstreetmap.fr/api/interpreter"]
DEM = ("https://services.ga.gov.au/gis/services/DEM_LiDAR_5m_2025/MapServer/WCSServer?service=WCS&version=1.0.0"
       f"&request=GetCoverage&coverage=1&crs=EPSG:4283&bbox={WEST},{SOUTH},{EAST},{NORTH}"
       "&width=1700&height=1290&format=GeoTIFF")
AGENT = {"User-Agent": "DashIQ-geodata-build/1.0"}
MAX_EDGE = 250          # metres; keeps snapping error small
SIGNAL_PENALTY = 25     # flat-equivalent metres per signalised node


def overpass(cache, key):
    path = cache / f"{key}.json"
    while not path.exists():
        for host in HOSTS:
            try:
                body = urllib.parse.urlencode({"data": "[out:json][timeout:120];" + QUERIES[key]}).encode()
                raw = urllib.request.urlopen(urllib.request.Request(host, data=body, headers=AGENT), timeout=180).read()
                if "remark" not in json.loads(raw):
                    path.write_bytes(raw)
                    break
            except Exception as error:
                print(key, host, error)
        else:
            time.sleep(20)
    return json.loads(path.read_text())["elements"]


def terrain(cache):
    path = cache / "lidar.tif"
    if not path.exists():
        path.write_bytes(urllib.request.urlopen(urllib.request.Request(DEM, headers=AGENT), timeout=300).read())
    grid = tifffile.imread(path).astype(float)
    grid[(grid < -20) | (grid > 400)] = 0
    grid = gaussian_filter(np.maximum(grid, 0), 1.2)
    rows, cols = grid.shape

    def height(lat, lon):
        y = (NORTH - lat) / (NORTH - SOUTH) * rows - 0.5
        x = (lon - WEST) / (EAST - WEST) * cols - 0.5
        y, x = min(max(y, 0), rows - 1.001), min(max(x, 0), cols - 1.001)
        i, j = int(y), int(x)
        fy, fx = y - i, x - j
        return (grid[i, j] * (1 - fy) * (1 - fx) + grid[i + 1, j] * fy * (1 - fx)
                + grid[i, j + 1] * (1 - fy) * fx + grid[i + 1, j + 1] * fy * fx)
    return height


def metres(a, b):
    dy = (b[0] - a[0]) * 111_132
    dx = (b[1] - a[1]) * 111_320 * math.cos(math.radians((a[0] + b[0]) / 2))
    return math.hypot(dx, dy)


def grade_factor(grade):
    """Flat-equivalent multiplier for a heavy 250 W share bike (about 125 kg all up).

    Uphill speed is power limited; flat cruising is 22 km/h because assist cuts out at 25.
    """
    if grade <= -0.08:
        return 1.05
    if grade <= -0.02:
        return 0.88
    cruise, power, mass = 22 / 3.6, 300.0, 125 * 9.81
    low, high = 0.8, cruise
    for _ in range(24):
        v = (low + high) / 2
        if v * mass * (0.008 + max(grade, 0)) + 0.35 * v ** 3 > power:
            high = v
        else:
            low = v
    return cruise / low if low < cruise * 0.999 else 1.0


FACTORS = {round(g / 200, 3): grade_factor(g / 200) for g in range(-60, 121)}


def factor(grade):
    return FACTORS[round(max(-0.3, min(0.6, grade)) * 200) / 200]


BASE = {"trunk": 1.7, "trunk_link": 1.7, "primary": 1.4, "primary_link": 1.4, "secondary": 1.2, "secondary_link": 1.2,
        "tertiary": 1.05, "tertiary_link": 1.05, "unclassified": 1.0, "residential": 1.0, "living_street": 1.0,
        "service": 1.08, "cycleway": 0.88, "path": 1.1, "track": 1.2, "busway": 1.3, "road": 1.1}
ROUGH = {"gravel", "ground", "dirt", "unpaved", "sand", "grass", "earth", "mud", "woodchips", "rock"}
OPEN = {"yes", "designated", "permissive"}


def classify(tags):
    """Returns (stress multiplier, forward, backward, walk) or None when a bicycle cannot use the way."""
    kind, bike, access = tags.get("highway"), tags.get("bicycle"), tags.get("access")
    if bike in {"no", "private"} or (access in {"no", "private"} and bike not in OPEN):
        return None
    if kind in {"footway", "pedestrian"}:
        structure = tags.get("bridge") in {"yes", "boardwalk"} or tags.get("tunnel") in {"yes", "building_passage"}
        if bike in OPEN:
            stress, walk = 1.0, False
        elif bike == "dismount" or kind == "pedestrian" or structure:
            stress, walk = 1.15, True
        else:
            return None
    elif kind in BASE:
        stress, walk = BASE[kind], bike == "dismount"
        if kind in {"path", "track"} and bike not in OPEN and tags.get("surface") in ROUGH:
            return None
        if kind == "path" and bike is None and (tags.get("foot") == "designated" or tags.get("sac_scale")):
            return None
        if kind not in {"cycleway", "path", "track"} and any(k.startswith("cycleway") and v in {"lane", "track", "separate"}
                                                            for k, v in tags.items()):
            stress = max(0.9, stress - 0.25)
    else:
        return None
    if tags.get("surface") in ROUGH:
        stress *= 1.3
    one = tags.get("oneway") in {"yes", "1", "true"} or tags.get("junction") == "roundabout"
    back = tags.get("oneway") == "-1"
    if tags.get("oneway:bicycle") == "no" or walk or any(str(v).startswith("opposite") for k, v in tags.items() if "cycleway" in k):
        one = back = False
    return stress, not back, not one, walk


def build_graph(elements, height):
    where = {e["id"]: (e["lat"], e["lon"]) for e in elements if e["type"] == "node"}
    signals = {e["id"] for e in elements if e["type"] == "node" and e.get("tags", {}).get("highway") == "traffic_signals"}
    ways, uses = [], collections.Counter()
    for e in elements:
        if e["type"] != "way":
            continue
        rule = classify(e["tags"])
        nodes = [n for n in e["nodes"] if n in where]
        if rule is None or len(nodes) < 2:
            continue
        ways.append((nodes, rule, e["tags"].get("bridge") not in (None, "no") or e["tags"].get("tunnel") not in (None, "no")))
        uses.update(nodes)
        uses[nodes[0]] += 1
        uses[nodes[-1]] += 1

    edges = []
    for nodes, rule, spans in ways:
        ends = (height(*where[nodes[0]]), height(*where[nodes[-1]]))
        total = sum(metres(where[a], where[b]) for a, b in zip(nodes, nodes[1:])) or 1
        run, start, length, part = 0.0, 0, 0.0, []
        for i in range(1, len(nodes)):
            step = metres(where[nodes[i - 1]], where[nodes[i]])
            part.append((step, run))
            run += step
            length += step
            if uses[nodes[i]] > 1 or length >= MAX_EDGE or i == len(nodes) - 1:
                path = nodes[start:i + 1]

                def level(distance, point):
                    return ends[0] + (ends[1] - ends[0]) * distance / total if spans else height(*point)
                up = down = ahead = behind = 0.0
                for (gap, offset), a, b in zip(part, path, path[1:]):
                    pieces = max(1, round(gap / 20))
                    pa, pb = where[a], where[b]
                    levels = []
                    for k in range(pieces + 1):
                        t = k / pieces
                        levels.append(level(offset + gap * t, (pa[0] + (pb[0] - pa[0]) * t, pa[1] + (pb[1] - pa[1]) * t)))
                    for lo, hi in zip(levels, levels[1:]):
                        rise, share = hi - lo, gap / pieces
                        if share < 0.5:
                            continue
                        up += max(0, rise)
                        down += max(0, -rise)
                        slope = rise / max(share, 8)
                        ahead += share * factor(slope)
                        behind += share * factor(-slope)
                if rule[3]:
                    ahead, behind = max(ahead, length) * 3.6, max(behind, length) * 3.6
                lights = sum(n in signals for n in (path[0], path[-1])) * SIGNAL_PENALTY / 2
                edges.append((path, length, up, down, ahead + lights, behind + lights, rule))
                start, length, part = i, 0.0, []
    return where, edges


def strongly_connected(edges):
    out, back = collections.defaultdict(list), collections.defaultdict(list)
    for path, *_, rule in edges:
        a, b = path[0], path[-1]
        if rule[1]:
            out[a].append(b); back[b].append(a)
        if rule[2]:
            out[b].append(a); back[a].append(b)

    def reach(graph, seed):
        seen, stack = {seed}, [seed]
        while stack:
            for n in graph[stack.pop()]:
                if n not in seen:
                    seen.add(n); stack.append(n)
        return seen
    best = set()
    for seed in list(out)[:: max(1, len(out) // 12)]:
        if seed not in best:
            group = reach(out, seed) & reach(back, seed)
            best = max(best, group, key=len)
    return best


def simplify(points, tolerance=4.0):
    if len(points) < 3:
        return points
    a, b = points[0], points[-1]
    span = metres(a, b) or 1
    k = math.cos(math.radians(a[0])) * 111_320
    worst, index = 0, 0
    for i, p in enumerate(points[1:-1], 1):
        x1, y1, x2, y2 = (b[1] - a[1]) * k, (b[0] - a[0]) * 111_132, (p[1] - a[1]) * k, (p[0] - a[0]) * 111_132
        off = abs(x1 * y2 - x2 * y1) / span
        if off > worst:
            worst, index = off, i
    if worst < tolerance:
        return [a, b]
    return simplify(points[:index + 1], tolerance)[:-1] + simplify(points[index:], tolerance)


def contract(edges):
    """Joins two-way edges through plain degree-two nodes so routing visits fewer junctions."""
    changed = True
    while changed:
        changed = False
        touching = collections.defaultdict(list)
        for i, e in enumerate(edges):
            touching[e[0][0]].append(i)
            touching[e[0][-1]].append(i)
        gone, extra = set(), []
        for node, ids in touching.items():
            if len(ids) != 2 or ids[0] == ids[1] or gone & set(ids):
                continue
            one, two = edges[ids[0]], edges[ids[1]]
            if one[6] != two[6] or not (one[6][1] and one[6][2]) or one[1] + two[1] > MAX_EDGE:
                continue
            flip = lambda e: (e[0][::-1], e[1], e[3], e[2], e[5], e[4], e[6])
            if one[0][-1] != node:
                one = flip(one)
            if two[0][0] != node:
                two = flip(two)
            if one[0][-1] != node or two[0][0] != node or one[0][0] == two[0][-1]:
                continue
            gone |= set(ids)
            extra.append((one[0] + two[0][1:], *[x + y for x, y in zip(one[1:6], two[1:6])], one[6]))
            changed = True
        edges = [e for i, e in enumerate(edges) if i not in gone] + extra
    return edges


def write_graph(path, where, edges, height):
    keep = strongly_connected(edges)
    edges = contract([e for e in edges if e[0][0] in keep and e[0][-1] in keep and e[1] >= 0.5])
    ids = {n: i for i, n in enumerate(sorted({e[0][0] for e in edges} | {e[0][-1] for e in edges},
                                             key=lambda n: (round(where[n][0], 2), where[n][1])))}
    node_blob, edge_blob, shape_blob, shapes = bytearray(), bytearray(), bytearray(), 0
    for n in ids:
        node_blob += struct.pack("<iih", round(where[n][0] * 1e6), round(where[n][1] * 1e6), round(height(*where[n]) * 10))
    for nodes, length, up, down, ahead, behind, (stress, forward, backward, walk) in edges:
        line = simplify([where[n] for n in nodes])[1:-1]
        origin = where[nodes[0]]
        for p in line:
            shape_blob += struct.pack("<hh", round((p[0] - origin[0]) * 1e5), round((p[1] - origin[1]) * 1e5))
        flags = (1 if forward else 0) | (2 if backward else 0) | (4 if walk else 0)
        cap = lambda v, top: min(top, max(0, round(v)))
        edge_blob += struct.pack("<IIHHHBBBBIH", ids[nodes[0]], ids[nodes[-1]], cap(length, 65535), cap(ahead, 65535),
                                 cap(behind, 65535), cap(up, 255), cap(down, 255), cap(stress * 100, 255), flags, shapes, len(line))
        shapes += len(line)
    path.write_bytes(struct.pack("<4sIIII", b"DIQ1", 1, len(ids), len(edges), shapes) + node_blob + edge_blob + shape_blob)
    print(f"graph: {len(ids)} junctions, {len(edges)} edges, {shapes} shape points, {path.stat().st_size / 1024:.0f} KB")


def category(tags):
    shop, amenity = tags.get("shop"), tags.get("amenity")
    if shop in {"supermarket", "greengrocer"}:
        return "grocery"
    if shop in {"alcohol", "wine", "beverages"} or amenity in {"pub", "bar"}:
        return "bar"
    if amenity in {"restaurant", "fast_food", "cafe", "food_court", "ice_cream"} or shop in {
            "bakery", "deli", "pastry", "confectionery", "tea", "coffee", "seafood", "butcher", "chocolate"}:
        return "food"
    if shop in {"convenience", "chemist", "florist", "pet", "variety_store", "department_store"} or amenity in {"pharmacy", "fuel"}:
        return "retail"
    return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cache", default="/tmp/geo")
    cache = pathlib.Path(parser.parse_args().cache)
    cache.mkdir(parents=True, exist_ok=True)
    out = pathlib.Path(__file__).resolve().parent.parent / "Packages/DashCore/Sources/DashCore/Resources"
    out.mkdir(parents=True, exist_ok=True)
    height = terrain(cache)
    where, edges = build_graph(overpass(cache, "ways"), height)
    write_graph(out / "graph.bin", where, edges, height)

    rows, seen = [], []
    for e in sum((overpass(cache, k) for k in ("p1", "p2", "p3", "p4")), []):
        kind = category(e["tags"])
        spot = (e.get("lat") or e["center"]["lat"], e.get("lon") or e["center"]["lon"])
        name = " ".join(e["tags"]["name"].split())
        if kind and not any(n == name.lower() and metres(spot, s) < 60 for n, s in seen):
            seen.append((name.lower(), spot))
            rows.append(f"{name}\t{spot[0]:.5f}\t{spot[1]:.5f}\t{kind}")
    (out / "merchants.tsv").write_text("\n".join(sorted(rows)) + "\n")
    places = {e["tags"]["name"]: e for e in overpass(cache, "s1") if e["tags"]["place"] in {"suburb", "town", "village"}}
    (out / "suburbs.tsv").write_text("".join(f"{n}\t{e['lat']:.5f}\t{e['lon']:.5f}\n" for n, e in sorted(places.items())))
    print(f"merchants: {len(rows)}, suburbs: {len(places)}")


if __name__ == "__main__":
    main()
