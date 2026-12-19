#!/usr/bin/env python3
"""Builds the bundled exercise library and muscle map.

Library: MoveKit's open exercise data (CC BY 4.0, pinned release) merged with
Everkinetic (CC BY-SA 4.0) through the reviewed crosswalk.csv. A matched
exercise keeps its Everkinetic id, drawing and steps so saved workouts still
resolve; MoveKit-only exercises get "mk-<slug>"; unmatched Everkinetic ones stay.

Muscle map: body outlines from react-body-highlighter (MIT, pinned version).

Run from the repo root: python3 scripts/exercise-library/build.py
"""
import csv
import json
import re
import urllib.request
from pathlib import Path

MOVEKIT_TAG = "v1.0.20261210"
MOVEKIT_URL = f"https://cdn.jsdelivr.net/gh/movekit-dev/exercise-database@{MOVEKIT_TAG}/data/exercises.json"
BODY_VERSION = "2.0.5"
BODY_URL = f"https://cdn.jsdelivr.net/npm/react-body-highlighter@{BODY_VERSION}/src"

HERE = Path(__file__).resolve().parent
ASSETS = HERE.parents[1] / "Serenity" / "Assets.xcassets" / "Exercises"

# Everkinetic words mapped to MoveKit's, so filters and the muscle map see one vocabulary.
MUSCLES = {"Quads": "Quadriceps", "Abs": "Core", "Traps": "Trapezius", "Lower back": "Lower Back", "Hips": "Glutes"}
EQUIPMENT = {"Dumbbells": "Dumbbell", "Cable": "Cable Machine", "Ball": "Stability Ball", "Bar": "Pull-up Bar",
             "Plate": "Weight Plate", "Smith machine": "Smith Machine"}


def fetch(url):
    with urllib.request.urlopen(url) as response:
        return response.read().decode("utf-8")


def clean_steps(steps):
    """Everkinetic's text has stray HTML headings ("<h3>Tip</h3>") as steps."""
    return [s for s in steps if not re.match(r"\s*<h\d", s) and re.sub(r"<[^>]*>", "", s).strip()]


def unique(items):
    seen, out = set(), []
    for item in items:
        if item.lower() not in seen:
            seen.add(item.lower())
            out.append(item)
    return out


def build_library():
    everkinetic = {e["id"]: e for e in json.loads((HERE / "everkinetic.json").read_text())}
    crosswalk = {}
    with open(HERE / "crosswalk.csv", newline="") as f:
        for row in csv.DictReader(f):
            if row["movekit_slug"]:
                crosswalk.setdefault(row["movekit_slug"], []).append(row["everkinetic_id"])
    movekit = json.loads(fetch(MOVEKIT_URL))["exercises"]
    slugs = {e["slug"] for e in movekit}
    missing = set(crosswalk) - slugs
    if missing:
        raise SystemExit(f"crosswalk names MoveKit slugs missing from {MOVEKIT_TAG}: {sorted(missing)}")

    library = []
    for e in movekit:
        ids = sorted(crosswalk.get(e["slug"], []), key=lambda i: (not everkinetic[i]["drawing"], i))
        base = everkinetic[ids[0]] if ids else None
        library.append({
            "id": base["id"] if base else f"mk-{e['slug']}",
            "name": e["name"],
            "aliases": unique([*(e.get("aliases") or []), *(everkinetic[i]["name"] for i in ids)]),
            "muscles": e["primaryMuscles"],
            "secondary": [m for m in e["secondaryMuscles"] if m not in e["primaryMuscles"]],
            "equipment": e["equipment"],
            "steps": clean_steps(base["steps"]) if base else [],
            "drawing": bool(base and base["drawing"]),
            "formerIds": ids[1:],
            "source": "movekit",
        })
    matched = {i for ids in crosswalk.values() for i in ids}
    for e in everkinetic.values():
        if e["id"] in matched:
            continue
        library.append({
            "id": e["id"],
            "name": e["name"],
            "aliases": [],
            "muscles": unique([MUSCLES.get(m, m) for m in e["muscles"]]),
            "secondary": unique([MUSCLES.get(m, m) for m in e["secondary"] if MUSCLES.get(m, m) not in [MUSCLES.get(p, p) for p in e["muscles"]]]),
            "equipment": unique([EQUIPMENT.get(q, q) for q in e["equipment"]]),
            "steps": clean_steps(e["steps"]),
            "drawing": e["drawing"],
            "formerIds": [],
            "source": "everkinetic",
        })
    ids = [e["id"] for e in library] + [i for e in library for i in e["formerIds"]]
    assert len(ids) == len(set(ids)), "duplicate exercise ids"
    library.sort(key=lambda e: e["id"])
    out = ASSETS / "exercise-library.dataset" / "exercise-library.json"
    out.write_text(json.dumps(library, ensure_ascii=False, separators=(",", ":")))
    print(f"{len(library)} exercises ({len(movekit)} MoveKit, {len(matched)} Everkinetic matched) -> {out}")


def build_muscle_map():
    names = dict(re.findall(r"(\w+): '([a-z-]+)'", fetch(f"{BODY_URL}/component/metadata.ts")))
    source = fetch(f"{BODY_URL}/assets/index.ts")

    def view(const):
        block = source.split(f"export const {const}")[1].split("export const")[0]
        regions = []
        for enum, body in re.findall(r"muscle:\s*MuscleType\.(\w+),\s*svgPoints:\s*\[(.*?)\]", block, re.S):
            for points in re.findall(r"'([^']*)'", body):
                values = [round(float(v), 1) for v in points.split()]
                regions.append({"region": names[enum], "points": values})
        return regions

    out_dir = ASSETS / "muscle-map.dataset"
    out_dir.mkdir(exist_ok=True)
    (out_dir / "Contents.json").write_text(json.dumps({
        "data": [{"filename": "muscle-map.json", "idiom": "universal", "universal-type-identifier": "public.json"}],
        "info": {"author": "xcode", "version": 1},
    }, indent=2) + "\n")
    data = {"front": view("anteriorData"), "back": view("posteriorData")}
    (out_dir / "muscle-map.json").write_text(json.dumps(data, separators=(",", ":")))
    print(f"muscle map: {len(data['front'])} front + {len(data['back'])} back shapes")


if __name__ == "__main__":
    build_library()
    build_muscle_map()
