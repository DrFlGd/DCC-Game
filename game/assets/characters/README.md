# Character sprite sheets

**Status: original generated art** (art direction PR), same format as
[the enemy sheets](../enemies/README.md): `sheet.png` (5 facings × 19 columns:
idle, walk, windup, strike, hurt, death) and `sheet.json`, written by
[`tools/sprites/gen_sprites.py`](../../../tools/sprites/gen_sprites.py).

| Folder | Used by | Notes |
| --- | --- | --- |
| `crawler/` | the crawler (`room_renderer.gd`) | after the owner's reference render: black vest and cape, skin arms, dark gauntlet, bandana mask, pink heart boxers, black boots ([STYLE_GUIDE](../../../docs/art/STYLE_GUIDE.md#the-crawler-and-the-cat)); `facing_8.png` (8 × 48 px idle frames) keeps the legacy contract |
| `royal_cat/` | Her Royal Purrness, the default companion (`companion.gd`, `sheet` in `companions.json`) | orange tabby, sunglasses, purple crown, pink tag; windup / strike are the cast pose; 4-way facing like the hound |
| `companion/` | the Scrap Hound prototype (`companion.gd`) | 4-way facing maps onto the sheet's E / S / W / N; downed = the last death frame. `facing_4.png` is the old 5-frame placeholder, kept only as a fallback for `companions.json` |
| `camera_drone/` | the show's camera drones that hover near the crawler | presentation only |

Regenerate with `python3 tools/sprites/gen_sprites.py --only crawler,companion,royal_cat,camera_drone`,
re-import in Godot and commit the PNGs with their `.import` files.
