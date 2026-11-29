# DCC Game — art asset structure (16×16 terrain baseline)

Art remains organized by family, not in one shared master sheet. The environment uses **16×16-native source tiles**, while character and enemy assets remain independent eight-direction sheets.

| Family | Current asset | Format |
| --- | --- | --- |
| Stone Crypt, sampler source | [`biomes/stone_crypt/tileset_16x16.png`](biomes/stone_crypt/tileset_16x16.png) | **128×32 PNG**, 8 columns × 2 rows of 16px tiles (12 filled slots); kept untouched; its floor and prop slots are copied, palette-remapped, into the full atlas |
| Stone Crypt, active | [`biomes/stone_crypt/tileset_16x16_full.png`](biomes/stone_crypt/tileset_16x16_full.png) + [`tiles.json`](biomes/stone_crypt/tiles.json) | **128×96 PNG** standard atlas in the master palette: the sampler's floors and props + generated 3/4 walls, doors and rows 2–5 (south wall, corners, door states, threshold, decals, props, urn, hazard frames) |
| Stone Crypt, all-original | [`biomes/stone_crypt/tileset_16x16_original.png`](biomes/stone_crypt/tileset_16x16_original.png) | 128×96 atlas with **no sampler pixels** (generated stand-in for a redistributable build); not referenced by `biomes.json` |
| Stone Crypt, historical | [`biomes/stone_crypt/tileset.png`](biomes/stone_crypt/tileset.png) | Earlier 32px prototype; no longer used by the room renderer |
| Fungal Cavern (floors 3–4) | [`biomes/fungal_cavern/tileset_16x16.png`](biomes/fungal_cavern/tileset_16x16.png) + `tiles.json` | 128×96 generated placeholder atlas (loam floors, mycelium walls, glow caps, puffball, spore patch frames) |
| Guild Interior (guild halls) | [`biomes/guild_interior/tileset_16x16.png`](biomes/guild_interior/tileset_16x16.png) + `tiles.json` | 128×96 generated placeholder atlas (planks, timber walls, lamp, crates, counter, notice board) |
| Flooded Catacombs, Maintenance Tunnels, Bone Foundry | none yet | Drawn as the active crypt atlas × `fallback_tint` from [`data/biomes.json`](../data/biomes.json) |

See [`biomes/README.md`](biomes/README.md) for the standard 8×6 slot layout, the generator and the placeholder labelling.
| Characters (crawler, companion, camera drone) | [`characters/`](characters/README.md) `<id>/sheet.png` + `sheet.json` | **Generated** sheets v2: 5 facings × idle 4, walk 4, windup 2, strike 2, hurt 1, death 6, drawn at native size |
| Enemies, mini-bosses, bosses | [`enemies/`](enemies/README.md) `<id>/sheet.png` (+ `sheet_p2/p3.png`) + `sheet.json` | **Generated** sheets v2 (phase sheets for bosses); `facing_8.png` keeps the legacy 8-facing strip |
| Item, pickup and prop icons | [`items/items_16x16.png`](items/items_16x16.png) + [`items.json`](items/items.json) | 16 px icon atlas by mapping (`scripts/art/icon_atlas.gd`); a pack replaces it by editing the JSON ([STYLE_GUIDE §8](../../docs/art/STYLE_GUIDE.md#8-asset-pack-shopping-list-and-drop-in-format)) |
| Broadcast decor | [`broadcast/decor_16x16.png`](broadcast/decor_16x16.png) + `decor.json` | fake-sponsor posters and ON AIR / LIVE / VOTE banners for the north wall |
| Shaders | [`shaders/`](shaders/) | `light_mul.gdshader` (the light map), `broadcast.gdshader` (the broadcast filter) |
| Weapons | `weapons/<weapon_id>/...` | Independent per-weapon sheets (future task) |
| Audio | [`audio/`](audio/README.md) (`sfx/`, `ambient/`, `music/`) | 38 generated 22050 Hz 16-bit mono WAVs from `tools/gen_sfx.py`; mapped by `data/audio.json` |

## Imported sampler tile coordinates

All coordinates are **source pixels**, written (x, y, width, height). The ZIP's `tileset_index.txt` assigns them in row-major order:

| Tile | Source region | Role |
| --- | --- | --- |
| Floor stone 1 | (0, 0, 16, 16) | Main dungeon floor |
| Floor stone 2 | (16, 0, 16, 16) | Subtle alternate floor |
| Wall top | (32, 0, 16, 16) | Northern wall, rotated placeholder south and corners |
| Wall top edge left (`wall_edge_e`) | (48, 0, 16, 16) | **Eastern** wall (its lit rim faces west, toward the floor). The renderer drew it on the west wall until Wave 3B; fixed |
| Wall top edge right (`wall_edge_w`) | (64, 0, 16, 16) | **Western** wall (rim faces east, toward the floor) |
| Wall face | (80, 0, 16, 16) | Northern inner wall face |
| Wall with torch | (96, 0, 16, 16) | Occasional northern wall decoration |
| Closed wood door | (112, 0, 16, 16) | Double 16px doors at each 32px entrance |
| Stairs down | (0, 16, 16, 16) | Exit landmark |
| Barrel | (16, 16, 16, 16) | Blocking pillar prop |
| Chest | (32, 16, 16, 16) | Included but not placed yet |
| Skull and bones | (48, 16, 16, 16) | Blocking rubble prop |

The sampler explicitly lacks the corner and south-edge tiles described in its bundled README. Since Wave 3B those come from **generated placeholder slots** in rows 2–5 of `tileset_16x16_full.png` (`wall_south`, `corner_out_*`, `threshold`, `door_open`, `door_locked`), so wall-top rotations are no longer drawn. The sampler file itself is an 8×8 pack *sampler* with only 12 tiles; its unused regions are transparent.

## Sprite contract

Sheets v2 (`sheet.json` beside `sheet.png`) hold rows **S, SE, E, NE, N** (SW, W and NW are mirrored) and the six animations with their timing; see [`enemies/README.md`](enemies/README.md). The legacy `facing_8.png` strips (frames **E, SE, S, SW, W, NW, N, NE**) stay for folders without a `sheet.json`. Player facing follows the mouse; enemies follow movement orientation. Everything uses nearest-neighbour filtering. The look is set by [`docs/art/STYLE_GUIDE.md`](../../docs/art/STYLE_GUIDE.md).

## World and display scaling

Each room is always **36×20 tiles of 16×16 world pixels** including a one-tile-thick wall ring, giving a **34×18-cell (544×288 world-pixel) walkable interior** (D-16). The world geometry, obstacles, and attack hit ranges do not change when the user resizes the window or applies a pause-menu resolution preset. The layout script fits that world into the viewport.

## Follow-up art tasks

- [x] South-wall edge, convex corner and threshold tiles replace the temporary rotations (generated placeholders, 3B; concave corners reserved for irregular rooms).
- [x] Open, closed and locked door frames (generated placeholders, 3B).
- [x] Prop, floor and hazard variations with deterministic, biome-appropriate placement (3B).
- [ ] Replace the generated placeholder tiles and item icons with a licensed 16 px pack (drop-in by mapping, STYLE_GUIDE §8).
- [x] Animate locomotion and attack frames for all eight facings (generated sheets v2, art direction PR).
- [ ] Maintain independent tileset and sprite files by biome/character/enemy/weapon.

**Rights note:** Every character, enemy and boss sprite, item icon, poster and banner is **original generated art** (`tools/sprites/`), with no third-party pixels; the earlier supplied crawler, rat and brute sheets are replaced. The 16px sampler artwork (`stone_crypt/tileset_16x16.png`, and its floor and prop slots in `stone_crypt/tileset_16x16_full.png`, copied with their colours remapped) comes from the user's uploaded `Dungeon_Tiles_16x16_FREE_SAMPLER.zip`. The bundled README provides usage directions but no explicit license or redistribution grant. Verify the sampler's permissions before redistributing its art in a public release or source package. Every other biome tile (fungal cavern, guild interior, crypt rows 2–5, `tileset_16x16_original.png`) is generated by `tools/gen_biome_tileset.py` and is a placeholder with no third-party pixels.
