# Character sprite sheets

**Status: original generated art** (art direction PR), same format as
[the enemy sheets](../enemies/README.md): `sheet.png` (5 facings × 19 columns:
idle, walk, windup, strike, hurt, death) and `sheet.json`, written by
[`tools/sprites/gen_sprites.py`](../../../tools/sprites/gen_sprites.py).

| Folder | Used by | Notes |
| --- | --- | --- |
| `crawler/` | the crawler (`room_renderer.gd`) | teal top, magenta scarf, backpack and nail pistol; `facing_8.png` (8 × 48 px idle frames) keeps the legacy contract |
| `companion/` | the Scrap Hound prototype (`companion.gd`) | 4-way facing maps onto the sheet's E / S / W / N; downed = the last death frame. `facing_4.png` is the old 5-frame placeholder, kept only as a fallback for `companions.json` |
| `camera_drone/` | the show's camera drones that hover near the crawler | presentation only |

Regenerate with `python3 tools/sprites/gen_sprites.py --only crawler,companion,camera_drone`,
re-import in Godot and commit the PNGs with their `.import` files.
