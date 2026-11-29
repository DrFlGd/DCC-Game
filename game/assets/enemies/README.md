# Enemy sprite sheets

**Status: original generated art** (art direction PR). Every folder here is
written by [`tools/sprites/gen_sprites.py`](../../../tools/sprites/gen_sprites.py)
from the parametric parts in `tools/sprites/rigs.py` and the per-enemy builders in
`tools/sprites/roster.py`, in the master palette
([STYLE_GUIDE](../../../docs/art/STYLE_GUIDE.md)). No third-party pixels; the
earlier supplied rat and brute sheets and the Pillow placeholders are replaced.

## Per folder

| File | Contents |
| --- | --- |
| `sheet.png` | 5 rows (facings **S, SE, E, NE, N**; SW, W and NW mirror SE, E and NE) × 19 columns: idle 4, walk 4, windup 2, strike 2, hurt 1, death 6 |
| `sheet_p2.png`, `sheet_p3.png` | the same layout for boss phase 2 and 3 (bosses), phase 2 (mini-bosses) |
| `sheet.json` | `cell` (square, a multiple of 8 fitted to every frame), `pivot` (the pixel on the actor's ground point), `body` (idle south bounds, for bars), `rows`, `mirror`, `columns`, `anims {name: {start, frames, fps, loop}}`, `phases`, `generated`, `license` |
| `facing_8.png` | the legacy contract: one row of 8 idle frames **E, SE, S, SW, W, NW, N, NE** at the `frame` size in [`data/enemies.json`](../../data/enemies.json) (used only when a folder has no `sheet.json`) |

- **Lookup:** each enemy's `sprite` in `data/enemies.json` is an id in its
  `sprite_sheets` table; the renderer reads the folder of that path
  (`scripts/art/sprite_sheets.gd`), plays the animation for the enemy's AI state
  and draws the frame at native size with its pivot on the enemy's feet.
- **Elites** have no sheet of their own: `_elite/aura.png` (4 frames of 32×16) is a
  dashed spotlight ring the renderer tints with the modifier colour, plus the PR 7
  icon and tint from `boss_render.gd`.
- **Regenerate:** `python3 tools/sprites/gen_sprites.py [--only id,id] [--preview DIR]`
  from the repository root, then `godot --headless --path game --editor --quit` and
  commit the PNGs with their `.import` files.

| `sprite_sheets` id | Role | Look |
| --- | --- | --- |
| `rat` | chaser | brown scavenger rat with a gold sponsor ear tag |
| `spitting_rat` | ranged | violet rat with green glands that swell before it spits |
| `hulking_rat` | tank | dark bruiser rat with steel shoulder pads, a spiked collar and a sponsor patch |
| `rat_pup` | chaser (summon) | small pale pup |
| `nest_mother` | summoner | rose-furred mother with two pups on her back and a headset |
| `shellback_charger` | charger | wedge-shaped shelled beetle with a ram horn and sponsor stripes |
| `spore_puffer` | zoner | spiked puffball on stubby feet that swells before it vents |
| `bell_acolyte` | support | robed floor manager ringing a hand bell, headset on |
| `lobber` | ranged | hunched stagehand with a sack of bombs and a headset |
| `rubble_golem` | tank | sandstone boulder body with ember cracks, huge fists and a moss cap |
| `brute_boss` | boss | the hallway circuit's champion wrestler: steel plates, red trunks, a title belt; phase 2 loses a pauldron, phase 3 the helmet |
| `sump_warden` | boss | drowned warden in sodden robes with a lantern on a pole; phase 3 loses hood and mask |
| `grand_marquee` | boss | a walking stage: gilt arch, red curtains, a marquee sign of chasing bulbs, footlights (always faces the audience) |
| `spore_matriarch` | mini-boss | magenta-capped fungal mother on a pale stalk |
| `brass_usher` | mini-boss | red-coated usher in white gloves with a sponsor patch |
