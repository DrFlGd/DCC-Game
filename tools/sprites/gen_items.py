#!/usr/bin/env python3
"""Generate the placeholder item/prop icon atlas and the broadcast wall decor.

  game/assets/items/items_16x16.png + items.json
      16 px icons by key: kind:weapon, kind:active, kind:passive,
      kind:consumable, credits, health_orb, loot_box, sponsor_crate,
      prop:crate, prop:barrel, prop:explosive (+ broken states). A purchased
      pack replaces the PNG and/or the mapping; see docs/art/STYLE_GUIDE.md
      section 8. Per-item icons may be added under "items" {id: [col, row]}.
  game/assets/broadcast/decor_16x16.png + decor.json
      original fake-sponsor posters and ON AIR / LIVE banners for the north
      wall, plus the boss-room camera rig.

Everything is drawn in the master palette (palette.py) with a 1 px ink
outline and a top-left highlight. Deterministic; original art.

Usage (from the repository root): python3 tools/sprites/gen_items.py
"""
import json
import os
import sys

from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from palette import rgba  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
T = 16

# 3x5 pixel font for banner text.
FONT = {
    "A": ["010", "101", "111", "101", "101"], "E": ["111", "100", "110", "100", "111"],
    "I": ["111", "010", "010", "010", "111"], "L": ["100", "100", "100", "100", "111"],
    "N": ["101", "111", "111", "101", "101"], "O": ["111", "101", "101", "101", "111"],
    "R": ["110", "101", "110", "101", "101"], "V": ["101", "101", "101", "101", "010"],
    "T": ["111", "010", "010", "010", "010"], "!": ["010", "010", "010", "000", "010"],
    "S": ["111", "100", "111", "001", "111"], "P": ["110", "101", "110", "100", "100"],
    "Y": ["101", "101", "010", "010", "010"], " ": ["000", "000", "000", "000", "000"],
}


class Canvas:
    def __init__(self, w, h):
        self.im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        self.px = self.im.load()
        self.w, self.h = w, h

    def p(self, x, y, c):
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[x, y] = rgba(c) if isinstance(c, str) else c

    def rect(self, x0, y0, x1, y1, c):
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                self.p(x, y, c)

    def disc(self, cx, cy, r, c):
        for y in range(self.h):
            for x in range(self.w):
                if (x + 0.5 - cx) ** 2 + (y + 0.5 - cy) ** 2 <= r * r:
                    self.p(x, y, c)

    def text(self, x, y, value, c):
        for ch in value:
            glyph = FONT.get(ch, FONT[" "])
            for gy, row in enumerate(glyph):
                for gx, bit in enumerate(row):
                    if bit == "1":
                        self.p(x + gx, y + gy, c)
            x += 4

    def outline(self):
        src = self.im.copy().load()
        for y in range(self.h):
            for x in range(self.w):
                if src[x, y][3]:
                    continue
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < self.w and 0 <= ny < self.h and src[nx, ny][3]:
                        self.px[x, y] = rgba("ink")
                        break
        return self


def tile(draw):
    c = Canvas(T, T)
    draw(c)
    return c.outline().im


# --- Icons ---------------------------------------------------------------------------

def weapon(c):  # nail pistol
    c.rect(3, 6, 12, 8, "slate")
    c.rect(3, 6, 12, 6, "bone")
    c.rect(4, 9, 6, 12, "leather")
    c.rect(4, 9, 4, 12, "rust")
    c.rect(12, 7, 13, 7, "amber")


def active(c):  # charged gadget: a battery with a bolt
    c.rect(4, 3, 11, 13, "navy")
    c.rect(5, 4, 10, 12, "azure")
    c.rect(6, 2, 9, 2, "slate")
    for x, y in ((8, 5), (7, 6), (6, 7), (7, 7), (8, 7), (9, 7), (8, 8), (7, 9), (7, 10)):
        c.p(x, y, "gold")


def passive(c):  # sponsor medal
    c.rect(6, 1, 9, 5, "magenta")
    c.rect(7, 1, 7, 5, "pink")
    c.disc(8, 10, 4.5, "amber")
    c.disc(8, 10, 3.0, "gold")
    c.p(7, 9, "paper")


def consumable(c):  # a vial
    c.rect(6, 2, 9, 4, "bone")
    c.rect(5, 5, 10, 13, "mint")
    c.rect(5, 9, 10, 13, "teal")
    c.rect(6, 6, 6, 8, "paper")


def credits(c):
    c.disc(6.5, 9.5, 4.2, "ember")
    c.disc(6.5, 9.5, 3.2, "amber")
    c.disc(10.5, 7.5, 4.2, "ember")
    c.disc(10.5, 7.5, 3.2, "gold")
    c.rect(10, 6, 10, 9, "amber")


def health_orb(c):
    c.disc(8, 8, 5.5, "leaf")
    c.disc(8, 8, 4.3, "lime")
    c.rect(7, 5, 8, 10, "paper")
    c.rect(5, 7, 10, 8, "paper")


def loot_box(c):
    c.rect(2, 5, 13, 13, "leather")
    c.rect(2, 5, 13, 7, "amber")
    c.rect(7, 5, 8, 13, "gold")
    c.rect(2, 9, 13, 9, "gold")
    c.p(3, 6, "paper")


def sponsor_crate(c):
    c.rect(2, 3, 13, 13, "studio")
    c.rect(2, 3, 13, 4, "pink")
    c.rect(7, 3, 8, 13, "gold")
    c.rect(2, 8, 13, 8, "gold")
    c.disc(8, 8.5, 1.6, "paper")


def crate(c, broken=False):
    if broken:
        for x, y in ((3, 11), (5, 12), (9, 11), (12, 12), (7, 13)):
            c.rect(x, y, x + 2, y, "rust")
        return
    c.rect(2, 3, 13, 13, "rust")
    c.rect(2, 3, 13, 4, "tan")
    for x in (2, 13):
        c.rect(x, 3, x, 13, "leather")
    for i in range(10):
        c.p(3 + i, 4 + i, "leather")
        c.p(12 - i, 4 + i, "leather")


def barrel(c, explosive=False):
    body = "crimson" if explosive else "rust"
    light = "scarlet" if explosive else "tan"
    c.rect(4, 2, 11, 14, body)
    c.rect(5, 2, 6, 14, light)
    c.rect(4, 1, 11, 1, "leather" if not explosive else "wine")
    if explosive:
        # Hazard band: diagonal gold / ink stripes read as "explodes" at a glance.
        for y in range(6, 11):
            for x in range(4, 12):
                c.p(x, y, "gold" if ((x + y) // 2) % 2 == 0 else "ink")
        c.rect(4, 5, 11, 5, "ink")
        c.rect(4, 11, 11, 11, "ink")
        c.p(8, 0, "amber")
        c.p(7, 0, "gold")
    else:
        for y in (4, 11):
            c.rect(4, y, 11, y, "bone")


def barrel_broken(c):
    for x, y in ((3, 12), (6, 13), (10, 12), (12, 13)):
        c.rect(x, y, x + 2, y, "rust")
    c.rect(5, 11, 9, 11, "bone")


ICONS = [
    ("kind:weapon", weapon), ("kind:active", active), ("kind:passive", passive),
    ("kind:consumable", consumable), ("credits", credits), ("health_orb", health_orb),
    ("loot_box", loot_box), ("sponsor_crate", sponsor_crate),
    ("prop:crate", crate), ("prop:crate_broken", lambda c: crate(c, True)),
    ("prop:barrel", barrel), ("prop:barrel_broken", barrel_broken),
    ("prop:explosive", lambda c: barrel(c, True)), ("prop:explosive_broken", barrel_broken),
]
REQUIRED = [name for name, _ in ICONS]


# --- Broadcast decor (posters and banners for the north wall face) -----------------------

def poster(bg, fg, glyph):
    def draw(c):
        c.rect(2, 1, 13, 14, bg)
        c.rect(2, 1, 13, 1, "paper")
        glyph(c, fg)
    return draw


def g_fist(c, fg):  # Knuckle Butter: a fist
    c.rect(5, 5, 10, 10, fg)
    for x in (5, 7, 9):
        c.p(x, 5, "ink")
    c.rect(5, 11, 10, 12, "gold")


def g_star(c, fg):  # Encore Ointment: a star
    for y, (a, b) in enumerate(((7, 8), (7, 8), (4, 11), (5, 10), (6, 9), (5, 10), (4, 6))):
        c.rect(a, 4 + y, b, 4 + y, fg)
    c.rect(9, 10, 11, 10, fg)


def g_wave(c, fg):  # Dead Air Soda: a bottle with a wave
    c.rect(7, 3, 8, 5, fg)
    c.rect(6, 6, 9, 12, fg)
    c.rect(6, 9, 9, 9, "paper")


def g_eye(c, fg):  # a ratings eye
    c.rect(4, 7, 11, 9, fg)
    c.rect(6, 6, 9, 10, fg)
    c.rect(7, 7, 8, 9, "ink")


def banner(text, bg, fg, width=32):
    def draw(c):
        c.rect(0, 3, width - 1, 11, bg)
        c.rect(0, 3, width - 1, 3, "pink" if bg == "crimson" else "gold")
        c.text((width - len(text) * 4 + 1) // 2, 5, text, fg)
        c.rect(1, 12, 1, 14, "slate")
        c.rect(width - 2, 12, width - 2, 14, "slate")
    return draw


DECOR = [
    ("poster_knuckle", 1, poster("crimson", "sand", g_fist)),
    ("poster_encore", 1, poster("studio", "gold", g_star)),
    ("poster_soda", 1, poster("navy", "sky", g_wave)),
    ("poster_ratings", 1, poster("deep_teal", "mint", g_eye)),
    ("banner_on_air", 2, banner("ON AIR", "crimson", "paper")),
    ("banner_live", 2, banner("LIVE", "studio", "gold")),
    ("banner_vote", 2, banner("VOTE!", "deep_teal", "gold")),
]


def build_atlas(entries, columns):
    cells = []
    for name, width, draw in entries:
        cells.append((name, width, draw))
    rows = []
    row, used = [], 0
    for entry in cells:
        if used + entry[1] > columns:
            rows.append(row)
            row, used = [], 0
        row.append((entry, used))
        used += entry[1]
    rows.append(row)
    img = Image.new("RGBA", (columns * T, len(rows) * T), (0, 0, 0, 0))
    mapping = {}
    for r, row in enumerate(rows):
        for (name, width, draw), col in row:
            c = Canvas(width * T, T)
            draw(c)
            img.alpha_composite(c.outline().im, (col * T, r * T))
            mapping[name] = [col, r] if width == 1 else {"cell": [col, r], "width": width}
    return img, mapping


def main():
    items_dir = os.path.join(ROOT, "game", "assets", "items")
    os.makedirs(items_dir, exist_ok=True)
    img, mapping = build_atlas([(n, 1, d) for n, d in ICONS], 8)
    img.save(os.path.join(items_dir, "items_16x16.png"), optimize=True)
    with open(os.path.join(items_dir, "items.json"), "w", encoding="utf-8") as handle:
        json.dump({
            "atlas": "items_16x16.png", "tile_size": T, "generated": True, "placeholder": True,
            "source": "tools/sprites/gen_items.py (generated placeholder icons; replace with the purchased pack)",
            "required": REQUIRED, "icons": mapping, "items": {}, "atlases": {},
        }, handle, indent=2)
        handle.write("\n")
    decor_dir = os.path.join(ROOT, "game", "assets", "broadcast")
    os.makedirs(decor_dir, exist_ok=True)
    img, mapping = build_atlas(DECOR, 8)
    img.save(os.path.join(decor_dir, "decor_16x16.png"), optimize=True)
    with open(os.path.join(decor_dir, "decor.json"), "w", encoding="utf-8") as handle:
        json.dump({
            "atlas": "decor_16x16.png", "tile_size": T, "generated": True,
            "source": "tools/sprites/gen_items.py (original fake sponsors; no real brands)",
            "decor": mapping,
        }, handle, indent=2)
        handle.write("\n")
    print("wrote game/assets/items/items_16x16.png, items.json, assets/broadcast/decor_16x16.png, decor.json")


if __name__ == "__main__":
    main()
