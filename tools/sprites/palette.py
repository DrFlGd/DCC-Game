"""The DCC Game master palette ("dungeon as a live broadcast").

32 colours, grouped by role (docs/art/STYLE_GUIDE.md). Every generated sprite,
tile and particle uses only these values; the tile generator remaps legacy art
to them with `nearest()`.

    python3 tools/sprites/palette.py   # rewrites docs/art/palette.{gpl,hex,png}
"""
import os
import sys

# (name, hex, role). Order is the swatch order: neutrals dark -> light, then
# warm, fire, enemy red, show magenta, green, player teal, cool blue.
PALETTE = [
    ("ink", "#0e0c15", "outline, deepest shadow"),
    ("shadow", "#1d1a28", "shadow, UI panel"),
    ("stone_dark", "#2e2a3c", "wall/floor dark"),
    ("stone", "#423d52", "floor base"),
    ("stone_light", "#5a546b", "floor light, wall face"),
    ("slate", "#777089", "wall top, metal mid"),
    ("mist", "#9e98ad", "highlight on stone, UI secondary text"),
    ("bone", "#cfcad6", "bone, pale highlight"),
    ("paper", "#f6f2ea", "UI text, specular"),
    ("umber", "#3b2220", "warm shadow, wood dark"),
    ("leather", "#6b3a2a", "wood, fur dark"),
    ("rust", "#a0583a", "fur, skin shadow"),
    ("tan", "#d58a52", "skin, fur light"),
    ("sand", "#f3c27e", "skin highlight, parchment"),
    ("ember", "#e86a2c", "fire, warm light"),
    ("amber", "#ffb23e", "torch light, gold"),
    ("gold", "#ffe58a", "highlight, sponsor gold"),
    ("wine", "#5c1630", "enemy shadow"),
    ("crimson", "#a8243c", "enemy accent"),
    ("scarlet", "#ea4a4a", "enemy light, danger, melee telegraph"),
    ("studio", "#7a2a8c", "show violet"),
    ("magenta", "#d23b9a", "show magenta, enemy shots"),
    ("pink", "#ff86c8", "show highlight"),
    ("moss", "#23452f", "green shadow"),
    ("leaf", "#3f7f3a", "green mid"),
    ("lime", "#8fcf4a", "toxic, positive"),
    ("deep_teal", "#1d4f5a", "player shadow"),
    ("teal", "#2f8f8a", "player accent"),
    ("mint", "#6fe0c0", "player highlight, safe"),
    ("navy", "#24365f", "cool shadow, night"),
    ("azure", "#3f6fbf", "cool light"),
    ("sky", "#8fc4ff", "cool highlight, screens"),
]

HEX = {name: value for name, value, _role in PALETTE}


def rgb(name_or_hex):
    value = HEX.get(name_or_hex, name_or_hex).lstrip("#")
    return (int(value[0:2], 16), int(value[2:4], 16), int(value[4:6], 16))


def rgba(name_or_hex, alpha=255):
    return rgb(name_or_hex) + (alpha,)


# Shading ramps (dark -> light), four steps each, built from palette names. Ramps
# hue-shift: shadows lean violet/cool, highlights lean warm/gold.
RAMPS = {
    "stone": ["ink", "stone_dark", "stone", "stone_light"],
    "steel": ["shadow", "stone", "slate", "bone"],
    "iron": ["ink", "stone_dark", "stone_light", "mist"],
    "bone": ["stone", "mist", "bone", "paper"],
    "fur_brown": ["umber", "leather", "rust", "tan"],
    "fur_grey": ["shadow", "stone", "slate", "mist"],
    "fur_tan": ["leather", "rust", "tan", "sand"],
    "skin": ["leather", "rust", "tan", "sand"],
    "wood": ["umber", "leather", "rust", "tan"],
    "red": ["wine", "crimson", "scarlet", "pink"],
    "fire": ["crimson", "ember", "amber", "gold"],
    "gold": ["leather", "ember", "amber", "gold"],
    "brass": ["umber", "rust", "amber", "gold"],
    "violet": ["shadow", "studio", "magenta", "pink"],
    "magenta": ["wine", "studio", "magenta", "pink"],
    "green": ["moss", "leaf", "lime", "gold"],
    "moss": ["ink", "moss", "leaf", "lime"],
    "teal": ["deep_teal", "teal", "mint", "paper"],
    "blue": ["navy", "azure", "sky", "paper"],
    "navy": ["ink", "navy", "azure", "sky"],
    "cloth_dark": ["ink", "shadow", "stone_dark", "stone"],
    "black": ["ink", "ink", "shadow", "stone"],
    "fur_dark": ["ink", "wine", "leather", "rust"],
    "fur_rose": ["wine", "rust", "tan", "pink"],
    "sandstone": ["umber", "leather", "rust", "tan"],
    "deep_hood": ["ink", "navy", "deep_teal", "teal"],
    "white": ["slate", "mist", "bone", "paper"],
    # The crawler (main-character restyle): pink-white heart boxers, black
    # leather, a patterned bandana, short dark hair. Existing colours only.
    "boxers": ["magenta", "pink", "pink", "paper"],
    "leather_black": ["ink", "shadow", "stone_dark", "stone_light"],
    "bandana": ["ink", "shadow", "stone", "slate"],
    "black_steel": ["ink", "shadow", "stone", "slate"],
    "hair_dark": ["ink", "umber", "umber", "leather"],
    # The royal cat: an orange-brown tabby with a purple crown.
    "tabby": ["umber", "rust", "tan", "sand"],
    "crown": ["shadow", "studio", "studio", "magenta"],
}


def ramp(name):
    return [rgb(c) for c in RAMPS[name]]


def _srgb_to_linear(c):
    c = c / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def oklab(color):
    r, g, b = (_srgb_to_linear(v) for v in color[:3])
    l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
    m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
    s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
    l, m, s = (v ** (1.0 / 3.0) if v > 0 else 0.0 for v in (l, m, s))
    return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)


_LAB = [(name, oklab(rgb(value))) for name, value, _ in PALETTE]


def nearest(color, allowed=None):
    """Nearest palette colour (OKLab distance, lightness weighted 1.4x)."""
    target = oklab(color)
    best, best_d = None, 1e9
    for name, lab in _LAB:
        if allowed is not None and name not in allowed:
            continue
        d = 1.4 * (lab[0] - target[0]) ** 2 + (lab[1] - target[1]) ** 2 + (lab[2] - target[2]) ** 2
        if d < best_d:
            best, best_d = name, d
    return rgb(best)


def write_files(out_dir):
    from PIL import Image, ImageDraw
    os.makedirs(out_dir, exist_ok=True)
    with open(os.path.join(out_dir, "palette.gpl"), "w", encoding="utf-8") as handle:
        handle.write("GIMP Palette\nName: DCC Game broadcast 32\nColumns: 8\n#\n")
        for name, value, role in PALETTE:
            r, g, b = rgb(value)
            handle.write("%3d %3d %3d\t%s (%s)\n" % (r, g, b, name, role))
    with open(os.path.join(out_dir, "palette.hex"), "w", encoding="utf-8") as handle:
        for _name, value, _role in PALETTE:
            handle.write(value.lstrip("#") + "\n")
    cell = 24
    img = Image.new("RGBA", (8 * cell, 4 * cell), rgba("ink"))
    draw = ImageDraw.Draw(img)
    for i, (_name, value, _role) in enumerate(PALETTE):
        x, y = (i % 8) * cell, (i // 8) * cell
        draw.rectangle([x + 1, y + 1, x + cell - 2, y + cell - 2], fill=rgba(value))
    img.save(os.path.join(out_dir, "palette.png"))
    img.resize((img.width * 4, img.height * 4), Image.NEAREST).save(
        os.path.join(out_dir, "palette@4x.png"))


def remap_file(src, dst):
    """Writes `src` (any PNG, e.g. a bought tile pack) to `dst` with every
    opaque pixel moved to its nearest master-palette colour (alpha kept)."""
    from PIL import Image
    img = Image.open(src).convert("RGBA")
    px = img.load()
    cache = {}
    for y in range(img.height):
        for x in range(img.width):
            c = px[x, y]
            if c[3] == 0:
                continue
            if c[:3] not in cache:
                cache[c[:3]] = nearest(c[:3])
            px[x, y] = cache[c[:3]] + (c[3],)
    img.save(dst)


if __name__ == "__main__":
    # python3 tools/sprites/palette.py                  -> docs/art/palette.*
    # python3 tools/sprites/palette.py --remap IN OUT   -> IN remapped to the palette
    if len(sys.argv) == 4 and sys.argv[1] == "--remap":
        remap_file(sys.argv[2], sys.argv[3])
        print("wrote %s (master palette)" % sys.argv[3])
        sys.exit(0)
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    write_files(os.path.join(root, "docs", "art"))
    print("wrote docs/art/palette.gpl, palette.hex, palette.png, palette@4x.png")
