#!/usr/bin/env python3
"""Generate every character sprite sheet of DCC Game (sprites v2).

All enemies, elites' aura, mini-bosses, bosses, the crawler, the companion and
the camera drone are built from parametric parts (tools/sprites/rigs.py and
roster.py), rendered by the ray-caster in raster.py with the master palette
(palette.py), a top-left key light, a 1 px ink outline and selective inner
lines. Output is deterministic and original (no third-party pixels).

Per sprite folder (game/assets/enemies/<id>/ or characters/<id>/):
  sheet.png       5 rows (facings S, SE, E, NE, N; SW, W and NW mirror SE, E
                  and NE) x 19 columns: idle 4, walk 4, windup 2, strike 2,
                  hurt 1, death 6
  sheet_p2.png    (bosses and mini-bosses) the same sheet for phase 2; bosses
  sheet_p3.png    also have phase 3 (armour cracked, masks off)
  sheet.json      cell size, pivot, facings, animations (frames, fps, loop),
                  phase sheets, the "generated" flag
  facing_8.png    the legacy contract: one row of 8 idle frames E, SE, S, SW,
                  W, NW, N, NE (frame size kept from data/enemies.json)

Usage (from the repository root):
    python3 tools/sprites/gen_sprites.py [--only id,id] [--preview DIR]
Requires Pillow and numpy.
"""
import argparse
import json
import math
import os
import sys

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from raster import render  # noqa: E402
from rigs import ANIMS, FRAME_COUNT, Pose, pose_transform  # noqa: E402
import roster  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
GAME = os.path.join(ROOT, "game")
# Sheet rows and the facing angle of each (0 = east, y grows south).
ROWS = [("S", 90.0), ("SE", 45.0), ("E", 0.0), ("NE", -45.0), ("N", -90.0)]
MIRROR = {"SW": "SE", "W": "E", "NW": "NE"}
LEGACY_ORDER = ["E", "SE", "S", "SW", "W", "NW", "N", "NE"]


def render_frame(entry, anim, i, n, row_angle, phase):
    pose = Pose(anim, i, n, phase)
    model = entry["build"](pose)
    M, off = pose_transform(pose, entry["height"])
    cell = entry["cell"]
    if entry.get("fixed_angle") is not None:
        # A set piece (the stage boss) always faces the audience; only its
        # pose changes with the facing row.
        row_angle = entry["fixed_angle"]
    return render(model.prims, model.marks, (cell, cell), entry["pivot"], math.radians(row_angle),
                  pose_matrix=M, pose_offset=off)


def build_sheet(entry, phase):
    cell = entry["cell"]
    sheet = np.zeros((cell * len(ROWS), cell * FRAME_COUNT, 4), dtype=np.uint8)
    for r, (_name, angle) in enumerate(ROWS):
        col = 0
        for anim, frames, _fps, _loop in ANIMS:
            for i in range(frames):
                img = render_frame(entry, anim, i, frames, angle, phase)
                sheet[r * cell:(r + 1) * cell, col * cell:(col + 1) * cell] = img
                col += 1
    return Image.fromarray(sheet, "RGBA")


def frame_of(sheet_img, cell, row, col, mirror=False):
    img = sheet_img.crop((col * cell, row * cell, (col + 1) * cell, (row + 1) * cell))
    return img.transpose(Image.FLIP_LEFT_RIGHT) if mirror else img


def legacy_strip(sheet_img, cell, frame):
    out = Image.new("RGBA", (frame * 8, frame), (0, 0, 0, 0))
    rows = {name: r for r, (name, _a) in enumerate(ROWS)}
    for k, facing in enumerate(LEGACY_ORDER):
        src = MIRROR.get(facing, facing)
        img = frame_of(sheet_img, cell, rows[src], 0, facing in MIRROR)
        if frame != cell:
            # Keep native pixels: centre the cell inside the legacy frame (or crop).
            canvas = Image.new("RGBA", (frame, frame), (0, 0, 0, 0))
            canvas.paste(img, ((frame - cell) // 2, (frame - cell) // 2))
            img = canvas
        out.paste(img, (k * frame, 0))
    return out


def body_box(sheet_img, cell):
    """Opaque bounds of the idle south frame: (x0, y0, x1, y1) in the cell."""
    img = np.array(frame_of(sheet_img, cell, 0, 0))
    ys, xs = np.nonzero(img[:, :, 3])
    return [int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1]


def sheet_json(entry, bounds, phases):
    anims = {}
    start = 0
    for name, frames, fps, loop in ANIMS:
        anims[name] = {"start": start, "frames": frames, "fps": fps, "loop": loop}
        start += frames
    return {
        "id": entry["id"],
        "generated": True,
        "generator": "tools/sprites/gen_sprites.py",
        "license": "original generated art (see game/assets/README.md); no third-party pixels",
        "role": entry.get("role", ""),
        "cell": [entry["cell"], entry["cell"]],
        "pivot": list(entry["pivot"]),
        "body": bounds,
        "rows": [name for name, _a in ROWS],
        "mirror": MIRROR,
        "columns": FRAME_COUNT,
        "anims": anims,
        "phases": {str(p): "sheet_p%d.png" % p for p in phases if p > 1},
    }


def write_entry(entry, preview_dir=None):
    out_dir = os.path.join(GAME, entry["folder"])
    os.makedirs(out_dir, exist_ok=True)
    phases = entry.get("phases", [1])
    first = None
    for phase in phases:
        img = build_sheet(entry, phase)
        name = "sheet.png" if phase == 1 else "sheet_p%d.png" % phase
        img.save(os.path.join(out_dir, name), optimize=True)
        if first is None:
            first = img
        if preview_dir:
            img.resize((img.width * 3, img.height * 3), Image.NEAREST).save(
                os.path.join(preview_dir, "%s_%s" % (entry["id"], name)))
    bounds = body_box(first, entry["cell"])
    with open(os.path.join(out_dir, "sheet.json"), "w", encoding="utf-8") as handle:
        json.dump(sheet_json(entry, bounds, phases), handle, indent=2)
        handle.write("\n")
    if entry.get("legacy"):
        name, frame = entry["legacy"]
        legacy_strip(first, entry["cell"], frame).save(os.path.join(out_dir, name), optimize=True)
    return first


def contact_sheet(images, path, scale=3):
    """One row per sprite: the idle frame of every facing plus a walk, strike and
    death frame, for docs and reviews."""
    rows = []
    for entry, img in images:
        cell = entry["cell"]
        picks = [(r, 0) for r in range(len(ROWS))] + [(0, 5), (2, 6), (0, 10), (2, 11), (0, 12),
                                                     (0, 14), (0, 16), (0, 18)]
        strip = Image.new("RGBA", (cell * len(picks), cell), (0, 0, 0, 0))
        for k, (r, c) in enumerate(picks):
            strip.paste(frame_of(img, cell, r, c), (k * cell, 0))
        rows.append(strip)
    width = max(r.width for r in rows)
    height = sum(r.height for r in rows) + 4 * len(rows)
    out = Image.new("RGBA", (width, height), (66, 61, 82, 255))
    y = 0
    for strip in rows:
        out.alpha_composite(strip, (0, y))
        y += strip.height + 4
    out.resize((out.width * scale, out.height * scale), Image.NEAREST).save(path)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--only", default="", help="comma-separated sprite ids")
    parser.add_argument("--preview", default="", help="also write 3x previews and a contact sheet here")
    parser.add_argument("--contact", default="", help="write only a contact sheet PNG to this path")
    args = parser.parse_args()
    wanted = [s for s in args.only.split(",") if s]
    entries = [e for e in roster.ROSTER if not wanted or e["id"] in wanted]
    if args.preview:
        os.makedirs(args.preview, exist_ok=True)
    done = []
    for entry in entries:
        img = write_entry(entry, args.preview or None)
        done.append((entry, img))
        print("sprite %-18s cell %3d  phases %s -> %s" % (entry["id"], entry["cell"],
              entry.get("phases", [1]), entry["folder"]))
    extras = roster.extras(GAME)
    for path in extras:
        print("extra  %s" % os.path.relpath(path, ROOT))
    if args.preview:
        contact_sheet(done, os.path.join(args.preview, "contact.png"))
    if args.contact:
        contact_sheet(done, args.contact)


if __name__ == "__main__":
    main()
