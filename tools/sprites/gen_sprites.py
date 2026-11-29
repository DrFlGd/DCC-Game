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
  sheet.json      cell size (fitted: the smallest multiple of 8 holding
                  every frame), pivot, facings, animations (frames, fps, loop),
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


def render_frame(entry, anim, i, n, row_angle, phase, cell, pivot):
    pose = Pose(anim, i, n, phase)
    model = entry["build"](pose)
    M, off = pose_transform(pose, entry["height"])
    scale = float(entry.get("scale", 1.0))
    M, off = np.asarray(M) * scale, np.asarray(off) * scale
    if entry.get("fixed_angle") is not None:
        # A set piece (the stage boss) always faces the audience; only its
        # pose changes with the facing row.
        row_angle = entry["fixed_angle"]
    return render(model.prims, model.marks, (cell, cell), pivot, math.radians(row_angle),
                  pose_matrix=M, pose_offset=off)


def render_frames(entry, phase):
    """Every frame on a roomy canvas (twice the nominal cell, pivot centred
    the same way), so nothing is cut before the cell is fitted."""
    big = entry["cell"] * 2
    pad = entry["cell"] // 2
    pivot = (entry["pivot"][0] + pad, entry["pivot"][1] + pad)
    frames = []
    for _name, angle in ROWS:
        row = []
        for anim, count, _fps, _loop in ANIMS:
            for i in range(count):
                row.append(render_frame(entry, anim, i, count, angle, phase, big, pivot))
        frames.append(row)
    for row in frames:
        for img in row:
            a = img[:, :, 3]
            if a[0].any() or a[-1].any() or a[:, 0].any() or a[:, -1].any():
                raise SystemExit("%s: a frame leaves the %d px render canvas; raise its nominal cell"
                                 % (entry["id"], big))
    return frames, pivot


def fit_cell(all_frames, pivot, nominal):
    """The smallest square cell (a multiple of 8, at least `nominal`) holding
    every opaque pixel of every frame with a 1 px margin, the pivot centred
    horizontally (mirroring stays exact): (cell, (pivot_x, pivot_y), crop
    origin in the big canvas)."""
    x0 = y0 = 10 ** 6
    x1 = y1 = -1
    for frames in all_frames:
        for row in frames:
            for img in row:
                ys, xs = np.nonzero(img[:, :, 3])
                if len(xs):
                    x0, x1 = min(x0, xs.min()), max(x1, xs.max() + 1)
                    y0, y1 = min(y0, ys.min()), max(y1, ys.max() + 1)
    half = max(pivot[0] - x0, x1 - pivot[0]) + 1
    above, below = pivot[1] - y0 + 1, y1 - pivot[1] + 1
    cell = max(nominal, int(math.ceil(max(2 * half, above + below) / 8.0)) * 8)
    px = cell // 2
    py = cell - int(below) - max(0, (cell - int(above) - int(below)) // 3)
    return cell, (px, int(py)), (int(pivot[0] - px), int(pivot[1] - py))


def crop(img, x, y, size):
    """A size x size window of `img` at (x, y); outside pixels are clear."""
    out = np.zeros((size, size, 4), dtype=np.uint8)
    h, w = img.shape[:2]
    x0, y0, x1, y1 = max(0, x), max(0, y), min(w, x + size), min(h, y + size)
    if x1 > x0 and y1 > y0:
        out[y0 - y:y1 - y, x0 - x:x1 - x] = img[y0:y1, x0:x1]
    return out


def build_sheet(frames, cell, origin):
    sheet = np.zeros((cell * len(ROWS), cell * FRAME_COUNT, 4), dtype=np.uint8)
    ox, oy = origin
    for r, row in enumerate(frames):
        for col, img in enumerate(row):
            sheet[r * cell:(r + 1) * cell, col * cell:(col + 1) * cell] = crop(img, ox, oy, cell)
    return Image.fromarray(sheet, "RGBA")


def frame_of(sheet_img, cell, row, col, mirror=False):
    img = sheet_img.crop((col * cell, row * cell, (col + 1) * cell, (row + 1) * cell))
    return img.transpose(Image.FLIP_LEFT_RIGHT) if mirror else img


def legacy_strip(sheet_img, cell, pivot, frame):
    """Idle frames E, SE, S, SW, W, NW, N, NE in `frame`-sized cells (native
    pixels: the pivot lands at (frame / 2, 0.8 * frame), cropping if needed)."""
    out = Image.new("RGBA", (frame * 8, frame), (0, 0, 0, 0))
    rows = {name: r for r, (name, _a) in enumerate(ROWS)}
    for k, facing in enumerate(LEGACY_ORDER):
        src = MIRROR.get(facing, facing)
        mirrored = facing in MIRROR
        img = frame_of(sheet_img, cell, rows[src], 0, mirrored)
        px = cell - pivot[0] if mirrored else pivot[0]
        canvas = Image.new("RGBA", (frame, frame), (0, 0, 0, 0))
        canvas.paste(img, (frame // 2 - px, int(frame * 0.8) - pivot[1]))
        out.paste(canvas, (k * frame, 0))
    return out


def body_box(sheet_img, cell):
    """Opaque bounds of the idle south frame: (x0, y0, x1, y1) in the cell."""
    img = np.array(frame_of(sheet_img, cell, 0, 0))
    ys, xs = np.nonzero(img[:, :, 3])
    return [int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1]


def clipped(sheet_img, cell):
    """Frames whose opaque pixels reach the cell border (cut off in game)."""
    a = np.array(sheet_img)[:, :, 3]
    count = 0
    for y in range(0, a.shape[0], cell):
        for x in range(0, a.shape[1], cell):
            f = a[y:y + cell, x:x + cell]
            if f[0].any() or f[-1].any() or f[:, 0].any() or f[:, -1].any():
                count += 1
    return count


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
    rendered = [render_frames(entry, phase) for phase in phases]
    cell, pivot, origin = fit_cell([f for f, _p in rendered], rendered[0][1], entry["cell"])
    entry["cell"], entry["pivot"] = cell, pivot
    first = None
    for phase, (frames, _p) in zip(phases, rendered):
        img = build_sheet(frames, cell, origin)
        name = "sheet.png" if phase == 1 else "sheet_p%d.png" % phase
        img.save(os.path.join(out_dir, name), optimize=True)
        if first is None:
            first = img
        if preview_dir:
            img.resize((img.width * 3, img.height * 3), Image.NEAREST).save(
                os.path.join(preview_dir, "%s_%s" % (entry["id"], name)))
    bounds = body_box(first, cell)
    edge = clipped(first, cell)
    if edge:
        print("warning: %s touches the cell edge in %d frames" % (entry["id"], edge))
    with open(os.path.join(out_dir, "sheet.json"), "w", encoding="utf-8") as handle:
        json.dump(sheet_json(entry, bounds, phases), handle, indent=2)
        handle.write("\n")
    if entry.get("legacy"):
        name, frame = entry["legacy"]
        legacy_strip(first, cell, pivot, frame).save(os.path.join(out_dir, name), optimize=True)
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
