#!/usr/bin/env python3
"""Packs the 3D movements into Serenity/Resources/Movements.pack.

Source: TalktoFit 3D Exercises (MIT, pinned commit), male body only, plus gym3d machines (MIT).
Needs numpy. Run from the repo root:

  git clone https://github.com/cihataykas/talktofit-3d-exercises /tmp/ttf && git -C /tmp/ttf checkout f28f0b3
  python3 scripts/movements/build.py /tmp/ttf

links.csv pairs library exercises with clips (reviewed by hand).
views.json holds the camera angle that shows a mistake best, where the author's angle hides it,
and null for mistakes a still body can't show.
"""
import collections
import csv
import json
import multiprocessing
import struct
import sys
import zlib
from pathlib import Path

import numpy as np

COMMIT = "f28f0b3bc43bdb826dd366a48aceba1b00261d20"
HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1] / "Serenity" / "Resources" / "Movements.pack"
DATA = Path(sys.argv[1]) / "data"
METRE, TURN, BIND = 8000, 16384, 16000

# Gear whose plates the app puts on itself: axes are (y, z) of each sleeve, start and end are |x|.
BAR = {"kind": "bar", "own": 20, "axes": [[0, 0]], "start": 0.686, "end": 1.1}
MOUNTS = {
    "bar": BAR, "bar-light": BAR, "bar-heavy": BAR, "bar-empty": BAR,
    "ez": {"kind": "bar", "own": 10, "axes": [[-0.015, 0]], "start": 0.426, "end": 0.69},
    "trapbar": {"kind": "bar", "own": 25, "axes": [[-0.1855, 0]], "start": 0.718, "end": 0.98},
    "cambered": {"kind": "bar", "own": 20, "axes": [[0, 0]], "start": 0.678, "end": 0.95},
    "gym-smith-machine-1": {"kind": "bar", "own": 20, "axes": [[1.076, 0.2238]], "start": 0.792, "end": 1.099},
    "gym-leg-press-45-1": {"kind": "press", "own": 0, "axes": [[1.0573, -0.3126], [1.4023, -0.658]], "start": 0.335, "end": 0.8},
    "dumbbell": {"kind": "bell", "own": 2, "axes": [[0, 0]], "start": 0.0775, "end": 0.172},
    "dumbbell-small": {"kind": "bell", "own": 2, "axes": [[0, 0]], "start": 0.0775, "end": 0.172},
    "gym-lat-pulldown-1": {"kind": "stack", "own": 0, "axes": [], "start": 0, "end": 0},
}


def deflate(data):
    packer = zlib.compressobj(9, zlib.DEFLATED, -15)
    return packer.compress(data) + packer.flush()


def split(values):
    """int16 as all low bytes, then all high bytes."""
    raw = np.frombuffer(values.astype("<i2").tobytes(), np.uint8)
    return raw[0::2].tobytes() + raw[1::2].tobytes()


def delta(values, axis=0):
    return np.diff(values.astype(np.int64), axis=axis, prepend=0)


def wrap(values):
    return ((values + 32768) % 65536 - 32768).astype(np.int16)


def quantise(values, scale):
    out = np.round(values.astype(float) * scale)
    assert np.abs(out).max(initial=0) <= 32767, np.abs(values).max()
    return out


def blob(meta, streams):
    body, layout = b"", {}
    for key, (data, shape) in streams.items():
        layout[key] = [len(body), len(data), *shape]
        body += data
    head = json.dumps({**meta, "s": layout}, separators=(",", ":")).encode()
    return deflate(struct.pack("<I", len(head)) + head + body)


def read_clip(name):
    raw = (DATA / "clips" / f"{name}-male.bin").read_bytes()
    start = struct.unpack("<I", raw[4:8])[0]
    return json.loads(raw[8:start]), raw, start


def read_shared(folder, name):
    header = json.loads((DATA / folder / f"{name}.json").read_text())
    raw = (DATA / folder / f"{name}.bin").read_bytes()
    return header, lambda key, kind: np.frombuffer(raw[header["layout"][key][0]:sum(header["layout"][key])], kind)


# MARK: clips

def pack_clip(name):
    header, raw, start = read_clip(name)
    layout = header["layout"]

    def get(key, kind="<f4"):
        offset, size = layout[key]
        return np.frombuffer(raw, kind, size // np.dtype(kind).itemsize, start + offset)

    joints = len(json.loads((DATA / "rigs" / f"{header['rig']}.json").read_text())["joints"])
    poses, offsets = set(header["paths"].values()), set(header.get("offsets") or [])
    offsets |= {key + "Ramp" for key in offsets}
    streams = {}
    for key in layout:
        if key in poses:
            m = get(key).reshape(-1, joints, 3, 4)
            values = np.concatenate([quantise(m[..., :2].reshape(len(m), joints, 6), TURN), quantise(m[..., 3], METRE)], -1).astype(np.int64)
            d = delta(values)
            d[2:] = d[2:] - d[1:-1].copy()
            streams[key] = split(wrap(d).transpose(1, 2, 0)), (len(m), joints, 9)
        elif key in offsets:
            m = get(key).reshape(-1, joints * 12)
            streams[key] = split(quantise(m, METRE).T), (len(m), joints, 12)
        elif key == "faces":
            streams[key] = split(wrap(delta(get(key, "<u2")))), (layout[key][1] // 2,)
        elif key[-1] in "LR" and key[:-1] + "L" in layout and key[:-1] + "R" in layout:
            continue  # marked skin areas: the app doesn't paint mistakes
        elif key == "depth" or key in (header.get("timings") or {}).values():
            curve = np.round(get(key) * 65535)
            streams[key] = split(wrap(delta(curve))), (len(curve),)
        else:
            width = 3 if key.endswith("Bar") else 7 * len(header.get("rigid") or [1]) if key.endswith("Rigid") else 6 * sum(len(p) == 4 for p in header.get("parts") or [])
            values = quantise(get(key), METRE).reshape(-1, width)
            streams[key] = split(wrap(delta(values)).T), (len(values), width)
    keep = ("rig", "fps", "paths", "offsets", "timings", "overheadSwitch", "prop", "propJoints", "stationary", "pieces", "rigid", "parts", "water", "shadows", "counts", "camera")
    meta = {key: header[key] for key in keep if header.get(key) not in (None, [], {})}
    meta["guides"] = {key: g for key, g in (header.get("guides") or {}).items()}
    gear = [x for x in (header.get("prop"), header.get("stationary")) if x] + [p[0] for p in header.get("pieces") or []] + (header.get("rigid") or [])
    return name, blob(meta, streams), header["rig"], gear


# MARK: gear

def components(points, faces):
    """Which loose piece each triangle belongs to."""
    _, weld = np.unique(points.round(4), axis=0, return_inverse=True)
    weld = weld.ravel()
    parent = list(range(weld.max() + 1))

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for a, b, c in weld[faces]:
        root = find(a)
        parent[find(b)] = root
        parent[find(c)] = root
    return np.array([find(x) for x in weld[faces[:, 0]]])


def tag(name, low, high):
    """None drops a piece, "" keeps it, "p3" and "pin" are parts of a weight stack."""
    near, far = sorted(np.abs([low[0], high[0]]))
    if low[0] < 0 < high[0]:
        near = 0
    mount = MOUNTS.get(name)
    if mount and mount["kind"] in ("bar", "press"):
        for y, z in mount["axes"]:
            reach = np.hypot(np.abs([low[1] - y, high[1] - y]).max(), 0), np.abs([low[2] - z, high[2] - z]).max()
            middle = np.hypot((low[1] + high[1]) / 2 - y, (low[2] + high[2]) / 2 - z)
            if near > mount["start"] - 0.0025 and max(reach) > 0.0265 and (middle < 0.2) and max(reach) < 0.24 and far < mount["start"] + 0.16:
                return None
    if mount and mount["kind"] == "bell" and near > 0.0755:
        return None
    if name == "gym-lat-pulldown" and low[0] > -0.05 and high[0] < 0.0486 and low[2] > -0.447 and high[2] < -0.1 and high[1] - low[1] < 0.031 and 0.094 < low[1] < 0.63:
        return f"p{int(((low[1] + high[1]) / 2 - 0.0945) / 0.02845)}"
    if name == "gym-lat-pulldown-1" and low[1] > 0.345 and high[1] < 0.385 and high[0] > 0.045:
        return "pin"
    return ""


def pack_gear(name):
    header, get = read_shared("equipment", name)
    points, normals, faces = get("positions", "<f4").reshape(-1, 3), get("normals", "<f4").reshape(-1, 3), get("indices", "<u2").reshape(-1, 3).astype(int)
    colour = np.repeat(np.arange(len(header["counts"])), np.array(header["counts"]) // 3)
    tags = np.full(len(faces), "", dtype=object)
    if name in MOUNTS or name == "gym-lat-pulldown":
        piece = components(points, faces)
        for p in np.unique(piece):
            corner = points[faces[piece == p].ravel()]
            tags[piece == p] = tag(name, corner.min(0), corner.max(0))
    groups, order = [], []
    for label in sorted({t for t in tags if t is not None}):
        for c in range(len(header["counts"])):
            mine = np.flatnonzero((tags == label) & (colour == c))
            if len(mine):
                groups.append([label, len(mine) * 3, header["colors"][c]])
                order.append(mine)
    faces = faces[np.concatenate(order)]
    used, faces = np.unique(faces, return_inverse=True)
    points, normals, faces = points[used], normals[used], faces.ravel()
    scale = min(METRE, int(32000 / np.abs(points).max()))
    small = np.round(normals * 127).astype(np.int8)
    return name, blob({"groups": groups, "scale": scale}, {
        "p": (split(wrap(delta(quantise(points, scale))).T), (len(points), 3)),
        "n": (small.T.tobytes(), (len(points), 3)),
        "i": (split(wrap(delta(faces))), (len(faces),)),
    })


# MARK: bodies

def smooth(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


def refine(rig, names, rest, tri, spans, bones, bind):
    """The source ties each patch of skin to one bone too abruptly, so shoulders and hips tear.
    This spreads the weights over the mesh there. Returns the new lists and where the app should also relax the skin."""
    count, joints = len(spans), len(names)
    owner = np.repeat(np.arange(count), spans)
    weights = np.zeros((count, joints), np.float32)
    np.add.at(weights, (owner, bones), bind[:, 3])
    edges = np.unique(np.sort(np.concatenate([tri[:, [0, 1]], tri[:, [1, 2]], tri[:, [2, 0]]]), axis=1), axis=0)
    edges = edges[edges[:, 0] != edges[:, 1]]
    both = np.concatenate([edges, edges[:, ::-1]])
    both = both[np.lexsort((both[:, 1], both[:, 0]))]
    first = np.searchsorted(both[:, 0], np.arange(count))
    degree = np.bincount(both[:, 0], minlength=count)
    mask, times = np.zeros(count), np.zeros(count)
    zones = [(s * 0.193, 1.40, -0.053, 0.27, 26) for s in (-1, 1)] + [(s * 0.11, 0.93, -0.01, 0.25, 10) for s in (-1, 1)] + [(0, 0.87, -0.02, 0.2, 16)]
    for x, y, z, radius, rounds in zones:
        m = smooth(1.6 * (1 - np.linalg.norm(rest - [x, y, z], axis=1) / radius))
        times = np.where(m > mask, rounds, times)
        mask = np.maximum(mask, m)
    fixed = [i for i, n in enumerate(names) if n.startswith(("grip", "foot", "fore1", "fore2", "head"))]
    mask[(weights[:, fixed] > 0).any(1)] = 0
    for step in range(26):
        mean = np.add.reduceat(weights[both[:, 1]], first, axis=0) / degree[:, None]
        k = np.where(step < times, mask, 0)[:, None]
        weights = weights * (1 - k) + mean * k
    new_spans, new_bones, new_bind, at = [], [], [], np.concatenate([[0], np.cumsum(spans.astype(int))])
    for i in range(count):
        if mask[i] <= 0:
            new_spans.append(spans[i])
            new_bones.append(bones[at[i]:at[i + 1]])
            new_bind.append(bind[at[i]:at[i + 1]])
            continue
        top = np.argsort(-weights[i])[:4]
        top = top[weights[i][top] > 0.004]
        w = weights[i][top] / weights[i][top].sum()
        new_spans.append(len(top))
        new_bones.append(top)
        new_bind.append(np.concatenate([rest[i] * w[:, None], w[:, None]], 1))
    return np.array(new_spans, np.uint8), np.concatenate(new_bones).astype(np.uint8), np.concatenate(new_bind), np.round(mask * 255).astype(np.uint8)


def rest_pose(rig, names, spans, bones, bind):
    """Skin in the pose it was modelled in. Hands are stored in their own axes."""
    flat = "-palm-" in rig
    turn, origin = np.tile(np.eye(3), (len(names), 1, 1)), np.zeros((len(names), 3))
    for i, n in enumerate(names):
        if not n.startswith("grip"):
            continue
        s = -1 if n.endswith("L") else 1
        along = np.array([s * (0.38 if flat else 0.35), -1, 0.12 if flat else 0.1])
        along /= np.linalg.norm(along)
        side = np.cross(along, [0, 0, -1 if flat else 1])
        side /= np.linalg.norm(side)
        turn[i] = np.stack([side, along, np.cross(side, along)], 1)
        origin[i] = np.array([s * 0.212, 0.52, -0.004]) * 1.82 + turn[i] @ [0, 0.09, 0 if flat else 0.015]
    owner = np.repeat(np.arange(len(spans)), spans)
    moved = np.einsum("nij,nj->ni", turn[bones], bind[:, :3]) + origin[bones] * bind[:, 3:]
    rest = np.zeros((len(spans), 3))
    np.add.at(rest, owner, moved)
    return rest


def pack_rig(job):
    rig, atlas = job
    header, get = read_shared("rigs", rig)
    names, weld, drawn = header["joints"], get("weld", "<u2"), get("indices", "<u2")
    spans, bones, bind = get("spans", "u1"), get("bones", "u1"), get("bind", "<f4").reshape(-1, 4)
    rest = rest_pose(rig, names, spans, bones, bind)
    spans, bones, bind, mask = refine(rig, names, rest, weld[drawn].reshape(-1, 3).astype(int), spans, bones, bind)
    return rig, blob({"rig": rig, "joints": names}, {
        "weld": (split(wrap(delta(weld))), (len(weld),)),
        "uv": (split(wrap(delta(get("uv", "<u2").reshape(-1, 2))).T), (len(weld), 2)),
        "indices": (split(wrap(delta(drawn))), (len(drawn),)),
        "spans": (spans.tobytes(), (len(spans),)),
        "bones": (bones.tobytes(), (len(bones),)),
        "bind": (split(quantise(bind, BIND).T), (len(bind), 4)),
        "mask": (mask.tobytes(), (len(mask),)),
        "atlas": (atlas.tobytes(), (len(atlas),)),
    })


def muscle_atlas(catalog):
    """One map of 22 muscles, merged from every clip's own few."""
    votes, seen = {}, collections.Counter()
    for entry in catalog.values():
        header, raw, start = read_clip(entry["id"])
        offset, size = header["layout"]["faces"]
        faces, at = np.frombuffer(raw, "<u2", size // 2, start + offset), 0
        for muscle, count in zip(entry["muscles"], header["counts"][1:]):
            votes.setdefault(muscle["name"], np.zeros(43517))[faces[at:at + count // 3]] += 1
            seen[muscle["name"]] += 1
            at += count // 3
    names = sorted(votes)
    share = np.stack([votes[n] / seen[n] for n in names])
    return names, np.where(share.max(0) >= 0.3, share.argmax(0) + 1, 0).astype(np.uint8)


def main():
    catalog = {c["id"]: c for c in json.loads((DATA / "catalog.json").read_text())}
    links = {r["library_id"]: r["clip"] for r in csv.DictReader(open(HERE / "links.csv"))}
    views = json.loads((HERE / "views.json").read_text())
    wanted = sorted(set(links.values()))
    names, atlas = muscle_atlas(catalog)
    with multiprocessing.get_context("fork").Pool(8) as pool:
        clips = pool.map(pack_clip, wanted, chunksize=8)
        gear = pool.map(pack_gear, sorted({g for c in clips for g in c[3]}), chunksize=4)
        rigs = pool.map(pack_rig, [(r, atlas) for r in sorted({c[2] for c in clips})])
    body, index = b"", {"commit": COMMIT, "muscles": names, "links": links, "clips": {}, "gear": {}, "rigs": {}}

    def look(clip, mistake):
        """A better angle, or no ghost at all for mistakes the body's shape doesn't show, like rushing."""
        if mistake not in views.get(clip, {}):
            return {}
        view = views[clip][mistake]
        return {"view": view} if view else {"spoken": True}

    def add(data):
        nonlocal body
        body += data
        return [len(body) - len(data), len(data)]

    for name, data, _, parts in clips:
        entry = catalog[name]
        loads = next((g for g in parts if g in MOUNTS), None)
        index["clips"][name] = {
            "at": add(data),
            **({"loads": loads} if loads else {}),
            "muscles": [{"name": m["name"], "share": m["share"]} for m in entry["muscles"]],
            "mistakes": [{"id": m["id"], "label": m["label"], **look(name, m["id"])} for m in entry["mistakes"]],
        }
    for name, data in gear:
        index["gear"][name] = {"at": add(data), **({"mount": MOUNTS[name]} if name in MOUNTS else {})}
    for name, data in rigs:
        index["rigs"][name] = {"at": add(data)}
    index["skin"] = {"at": add((HERE / "skin.jpg").read_bytes())}
    head = deflate(json.dumps(index, separators=(",", ":")).encode())
    OUT.write_bytes(b"SMV1" + struct.pack("<I", len(head)) + head + body)
    print(f"{len(links)} exercises, {len(clips)} clips, {len(gear)} gear, {OUT.stat().st_size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
