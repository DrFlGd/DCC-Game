# Procedural Generation — floors, rooms and depth scaling

- **Status:** Implemented with deviations. **Gameplay rework PR 4 changed the room counts, the special-room mix and the interiors: see [Gameplay rework PR 4](#gameplay-rework-pr-4-current-rules) first; where it disagrees with a later section, PR 4 wins.** §1 is the prototype base. Wave 2A added room counts by depth (§3, `run.rooms_by_depth`). Wave 2E added special rooms (§4), the room interior rules (§5, partly), the feasibility re-roll (§6, partly) and the full map (§7). See [Implementation status](#implementation-status-wave-2e). Code: [`floor_generator.gd`](../../game/scripts/floor_generator.gd), [`room_contents.gd`](../../game/scripts/room_contents.gd), [`enemy_system.gd`](../../game/scripts/enemy_system.gd), [`floor_map.gd`](../../game/scripts/ui/floor_map.gd).
- **Last updated:** 2026-11-29 (gameplay rework PR 4)
- **Roadmap:** Phase 1A
- **Decisions covered:** D-06 (floor size, room shapes, branch/loop distribution). Uses D-13 and D-16 (accepted).
- **Related:** [Collapse system](COLLAPSE_SYSTEM.md) · [Encounter rules](ENCOUNTER_RULES.md) · [Biomes](BIOMES_AND_TILESETS.md) · [Game design](GAME_DESIGN.md)

## Gameplay rework PR 4 (current rules)

PR 4 makes floors smaller and denser: fewer rooms, more of them worth entering. Config: `run` and `generation.special_rooms` in [`prototype_rules.json`](../../game/data/prototype_rules.json); code: [`floor_generator.gd`](../../game/scripts/floor_generator.gd).

**Room counts (D-06, revised).** `run.rooms_by_depth` = **11, 12, 12, 13, 13, 14** for floors 1–6, then +2 per floor (`rooms_per_extra_depth`), capped at 24 (`max_rooms`). Hidden secret rooms come on top and are not counted (`floor.room_count` is the visible count). The spine is still `min(max(round(0.35 × rooms), 5), rooms − 3)`, so floors 1–6 have a 5-room spine.

| Depth | Rooms | Treasure | Challenge | Shrine | Elite | Trap | Guild hall | Secret (hidden) | Plain fights* |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 11 | 1 | 1 | 1 | 0 | 0 | 1 | 1 | 4 |
| 2 | 12 | 1 | 1 | 1 | 1 | 0 | 1 | 1 | 4 |
| 3 | 12 | 1 | 1 | 1 | 0 | 1 | 1 | 1 | 4 |
| 4–6 | 13 / 13 / 14 | 1 | 1 | 1 | 1 | 1 | 1 | 1 | 4 / 4 / 5 |

\* normal rooms; start, boss and exit make up the rest. Counts come from `generation.special_rooms.counts_by_depth` (later rows override earlier ones) and `secret_by_depth`. About every third room off the mandatory route is not a plain fight (rooms_test checks the ratio over 60 seeds per depth).

**Room mix (kinds).**

| Kind | Contents | Doors lock? | Route weight (first-entry ticks before PR 5) |
| --- | --- | --- | ---: |
| `normal` | 2–3 spawn waves ([ENCOUNTER_RULES §3.1](ENCOUNTER_RULES.md#31-waves-gameplay-rework-pr-4)), props, a room-clear reward | while hostiles remain | 2 |
| `elite` | 3 waves at ×1.5 budget, the elite in the last wave | yes | 3 (+1 on clear) |
| `challenge` | an **altar**; doors stay open until it is used, then 3 waves at ×1.6 budget; clearing it leaves a `challenge_room` chest (2 rolls, never common) | after the altar | 2 |
| `shrine` | one shrine with two seeded **trade-offs** (blood pact, borrowed time, tithe, cursed gift; `RoomServices.SHRINE_OFFERS`) | no | 1 |
| `trap` | a **gauntlet** (spike lines, rolling debris, timed plates, plus the 2–4 pressure plates) between the doors and a `trap_room` chest on the farthest walkable cell; no enemies | no | 1 |
| `treasure` | one chest (`treasure_room`) | no | 2 |
| `guild_hall` | rest station + shop (at least one per floor) | no | 0, +3 |
| `secret` | hidden behind a **cracked wall** of its host; a chest (`secret_room`, never common) and 10–18 credits; a few crates | no | 0 |

**Placement rules** (on top of §4.2; assignment order `treasure, elite, challenge, trap, shrine`, then secrets):

- Every special stays off the spine (never on the mandatory route).
- **challenge:** never next to the start or an elite room; dead ends weigh ×2.
- **trap:** never next to the guild hall; dead ends are now allowed and weigh ×2 (a gauntlet ends in its chest).
- **elite:** at least `elite_min_hops` (2) hops from the start.
- **guild hall:** at least `guild_min_hops` (2) hops from the start; a floor where that fails re-rolls (check `guild_reachable`).
- **secret:** one per floor, on a free grid cell that touches exactly one room (its host: normal, elite, challenge, trap, shrine or treasure) and nothing else. The host gets `secret = {direction, room}`; the link joins `host.neighbors` only when the wall is opened (`FloorGenerator.has_hidden_secret`, `links_with_secret`). The host's interior keeps that door lane free and reachable, so the opened wall always leads somewhere.
- **Feasibility:** a floor whose mix needed relaxation level 3 (a kind dropped) fails the new `mix` check and re-rolls. Over 200 seeds per depth no floor fails, with about 1.1 attempts on average.

**Interiors.**

- **Props** ([`props.gd`](../../game/scripts/props.gd), `prototype_rules.json` `props`): crates, barrels and explosive barrels, placed after the obstacles on their own RNG stream (`seed + room × 7919 + 52361`), outside the staging area and door lanes. Per kind `[min, max]`: normal crate 1–3, barrel 0–2, **explosive 0–3**; elite and challenge 1–3 explosives; boss 0–2; treasure, secret, start and shrine crates only. Props are obstacles until destroyed, and every prop is only placed if every door stays reachable with all props standing (nothing ever has to be broken).
- **Gauntlets** ([`gauntlet.gd`](../../game/scripts/gauntlet.gd), `gauntlet`): placed after obstacles and plates on their own stream (`+ 27449`). The chest goes on the walkable cell with the longest path from every door (at least 10 steps in tests). 1–3 spike lines are whole columns (or rows) between the doors and the chest; 1–2 rollers bounce along lanes between them; 3–5 timed plates sit on the chest approach. Devices never block movement.
- **Challenge altar:** cell (17, 7), just north of the centre. **Secret chest:** a staging-ring cell.
- Obstacle caps: `challenge` 26, `secret` 6 (`room_obstacle_caps`).

## Implementation status (Wave 2E)

- **Signature:** `Generator.generate(seed, count, {depth, config, budget})`. With no options it reads `prototype_rules.json` at depth 1, so a plain `generate(seed, 11)` equals what Game builds for floor 1 (22 before PR 4). The returned floor adds `depth`, `spine_length`, `specials {kind: [ids]}`, `relaxations [{kind, level, note}]`, `mandatory_route`, `mandatory_route_cost`, `budget`, `generation_seed` and `feasibility {ok, attempt, attempts, checks}`.
- **Geometry unchanged (until PR 4, which changed the room counts and with them every floor's geometry):** every new draw comes after the prototype's guild-hall draw, so existing seeds keep their rooms and links. The determinism test checks the kind-masked signature for seed 424242. Room kinds do change: seed 424242 gains a treasure room (11), and its guild hall moves from room 13 (reachable only through the boss room) to room 18.
- **Counts (§4.1), deviation:** `generation.special_rooms.counts_by_depth` defaults to **1 treasure** on every floor (not 1 + ⌊depth / 3⌋), **elite 0 / 1 / 1 / 1 / 1 / 1** (capped at 1, not ⌊depth / 2⌋), and trap and shrine as in the table.
- **Placement (§4.2):** implemented in assignment order, with relaxation levels 0 (all rules), 1 (no preferences), 2 (no adjacency rules 5–7) and 3 (count − 1). Every relaxation is logged in `floor.relaxations`. **Deviation (guild hall):** the prototype pick is kept unless it is within 2 hops of the start, on the cheapest route, or costs more than `collapse.budget.guild_max_ratio` (50 %) of the budget to reach. In those cases it is re-picked with one extra draw; this happens for about half of all seeds. An elite, trap or shrine that would land on the cheapest route is moved to another candidate.
- **Interiors (§5):** obstacle caps per kind come from `room_obstacle_caps` (13 for safe kinds, trap 20, elite 30). **Boss rooms keep 38** until the clearance check (F8) exists. Treasure rooms have one chest, shrine rooms one shrine, and the guild hall a rest station and a shop sign. These features stand on the always-open staging ring and block their cell. Trap rooms have 2–4 pressure plates, 1–2 of them tick drains and always at least one spike; they are not entities with their own AI. Hazard cells are not implemented. Feature draws use their own RNG stream (`seed + room × 7919 + 83492`).
- **Feasibility (§6):** implemented checks are F1/F2 (a route exists), F3 (budget − route ≥ `min_slack`, budget ≤ `max_start_ticks` 70), F5 (no elite, trap, shrine or guild hall on the cheapest route) and the guild-hall reachability limit. A failed floor re-rolls with `seed + k × 104729` (`generation.feasibility`), up to 20 attempts. Exhausting them calls `push_error` and falls back to attempt 0. F4 is covered by the relaxation log. F7–F9 are not implemented.
- **Not implemented:** `link_probability` (§2.3; every adjacency is still linked at every depth) and the topology report (§9.5). Biomes per depth (§8) landed in Wave 3B.
- **Map (§7), deviation:** the full map (M) shows visited rooms filled with their kind colour, scouted rooms as outlines (boss, exit and guild hall with their icon, other specials as `?`), links touching a visited room, and the net cost of the current room's doors. The exit appears only once it is discovered (visited or scouted), not from floor start, and the boss is not pre-revealed. The cheapest-path-to-exit overlay is not drawn. The minimap only gains kind colours.

## 1. Current prototype behaviour

### 1.1 Floor graph (`floor_generator.gd`)

1. `count = max(8, requested)`. The default request is 22 (`room_count`).
2. Room 0 is placed at grid (0, 0).
3. **Spine:** `spine = min(max(round(0.35 × count), 5), count − 3)` steps. Each step moves **east or south** with equal probability, so the spine is monotone and never self-intersects. Rooms 1…spine are spine rooms.
4. **Boss** = room `spine − 1`; **exit** = room `spine`. The exit is always adjacent to the boss.
5. **Side growth:** the generator repeatedly picks a random empty cell that is 4-adjacent to any existing room, until `count` rooms exist.
6. **Links:** *every* pair of 4-adjacent occupied cells gets a reciprocal door (`neighbors` uses N/E/S/W → room id). This automatically creates loops.
7. **Guild hall:** one random room among ids `spine + 1 … count − 1`, so it is never on the spine.
8. **Output:** `{seed, rooms, start_id, boss_id, exit_id, guild_id}`. `path_between()` is a BFS by hop count. `signature()` is the determinism fingerprint used by tests.

For the default 22 rooms: spine 8, boss id 7, exit id 8, 13 side rooms, 1 guild hall, 18 normal rooms. The start → boss distance is always 7 hops, because the spine is a shortest path.

### 1.2 Room interiors (`room_contents.gd`)

- Every room is 36×20 tiles of 16 px, including a 1-tile wall ring (576×320 px). The walkable interior is a fixed 34×18 grid of cells (544×288 px; D-16, `room_layout.gd`). Door portals are 2-cell gaps at the midpoint of each linked wall: columns 16–17 on the north (row 0) and south (row 17) edges, rows 8–9 on the west (column 0) and east (column 33) edges.
- **Obstacle candidates** are cells 2–31 (x) and 2–15 (y), excluding:
  - the 8×6 staging area at the centre (cells 13–20 × 6–11, `STAGING`);
  - door approach lanes, 6 cells wide and 4 deep: columns 14–19 in rows 0–3 and 14–17, and rows 6–11 in columns 0–3 and 30–33 (`in_door_lane(cell, 3, 3)`).
- The candidates are shuffled with a seeded Fisher–Yates shuffle (`seed + room_id × 7919 + 39317`). Cells are then added one at a time, and a cell is **rejected if BFS from cell (17, 9) (`Layout.CENTER_CELL`, just south-east of the room midpoint) can no longer reach every linked portal**.
- **Density scales with floor area** (612 walkable cells, was 576 in the 24×24 prototype, so every count was scaled by 612/576 and rounded): `obstacle_count` is 40 (was 38; **32 since PR 8**, with the skull-pile share of static obstacles cut from 63 % to 50 %, so normal rooms show about 16 skull piles instead of 25 and keep their barrels, crates and explosive barrels as cover); `start`, `guild_hall`, `exit`, `treasure` and `shrine` rooms are capped at 14 (was 13), `trap` at 21 (20), `elite` at 32 (30) and `boss` at 26 (24) (`prototype_rules.json` `room_obstacle_caps`). [`tests/playfield_test.gd`](../../game/tests/playfield_test.gd) checks room dimensions, door positions, the full obstacle count per kind and door-to-door reachability for every room of 12 seeds.
- Each obstacle is rubble (63 %) or a pillar (37 %). Both block movement, projectiles and LOS.

### 1.3 Encounter placement (`enemy_system.gd`)

- The RNG seed is `seed × 73 + room_id × 10211 + 41`.
- Tables come from `enemies.json`. `normal` picks 2–4 from a weighted pool, `boss` is fixed, and safe kinds are empty.
- Each enemy gets up to 150 placement attempts. A cell from 2–31 × 2–15 is accepted if it is walkable, `can_occupy(radius)` passes, it is ≥ 82 px from the room midpoint (272, 144), BFS reaches cell (17, 9), and it keeps a gap of the two radii + 11 px from other spawns. An enemy that still cannot be placed is skipped with a warning.

## 2. Floor graph rules v1

The existing algorithm stays. The changes below are **append-only to the RNG sequence**: new random draws happen *after* the guild-hall pick, so depth-1 layouts for an existing seed keep their geometry and guild hall.

1. **Seed per floor:** `floor_seed` as defined in [GAME_DESIGN.md §3.1](GAME_DESIGN.md#31-run).
2. **Room count:** from the depth table in §3.
3. **Tree edges and optional links:**
   - Record the growth parent of each side room. Tree edges (spine plus growth parents) are always linked.
   - Other adjacencies are linked with probability `link_probability(depth)`. This is 1.0 at depths 1–2, which matches today's behaviour, and 0.75 from depth 3, which gives more dead ends and fewer trivial loops.
4. **Special kinds:** assigned after the guild hall (§4).
5. **Topology targets** (measured over 200 seeds, not enforced per seed):
   - dead ends (degree 1) are 15–30 % of rooms;
   - cycle count (edges − rooms + 1) is ≥ 2 at 22 rooms and ≥ 5 at 44 rooms;
   - the spine is 30–40 % of rooms.

## 3. Depth scaling — D-06

**Superseded by PR 4:** floors 1–6 now have 11–14 rooms ([PR 4 rules](#gameplay-rework-pr-4-current-rules)); the table below is the Wave 2A design, kept for history.

**Proposed default (D-06):** the test range is **22–44 rooms for the six slice floors**, and **50–80 for depth 7+**. The roadmap's original 40–80 hypothesis is therefore first tested at depths 5–9. Rooms stay single-cell 36×20 in the slice.

| Depth | Band | Rooms | Spine | `link_probability` | Biome | Start ticks, clock v1 (PR 5 uses seconds: [collapse §4](COLLAPSE_SYSTEM.md#4-starting-time--d-04)) |
| ---: | :---: | ---: | ---: | ---: | --- | ---: |
| 1 | I | 22 | 8 | 1.00 | stone_crypt | 26 |
| 2 | I | 26 | 9 | 1.00 | stone_crypt | 30 |
| 3 | II | 30 | 11 | 0.75 | fungal_cavern | 36 |
| 4 | II | 34 | 12 | 0.75 | fungal_cavern | 40 |
| 5 | III | 40 | 14 | 0.75 | flooded_catacombs | 46 |
| 6 | III | 44 | 15 | 0.75 | flooded_catacombs | 50 |
| 7 / 8 / 9 | IV | 50 / 56 / 62 | — | 0.70 | maintenance_tunnels → bone_foundry | formula |
| 10+ | V | 70, then 80 (cap) | — | 0.70 | bone_foundry | formula |

Config shape: `generation.depth_table[]` with the fields `{depth, room_count, link_probability, biome}`. Depths beyond the table reuse its last row.

## 4. Special room kinds

**PR 4:** challenge and secret rooms were added and the counts, contents and placement rules changed; see [PR 4 rules](#gameplay-rework-pr-4-current-rules). The tables below are the Wave 2E design.

| Kind | Purpose | Contents | Locks? | Collapse (see [§5 of collapse](COLLAPSE_SYSTEM.md#3-what-the-clock-charges-for--d-03)) |
| --- | --- | --- | --- | --- |
| `start` | Spawn | none; stairs-up decal | no | 0 |
| `normal` | Combat | encounter from the budget | yes | 2 |
| `boss` | Floor objective | boss + escort | yes | 3 |
| `exit` | Descend | stairs down; sealed until the boss dies | no | 1 |
| `guild_hall` | Safe service hub | heal, services (2E), time grant | no | 0, +3 |
| `treasure` | Loot | 1 chest, which rolls the 1B `treasure_room` loot table (2 rewards skewed toward better rarities); no enemies | no | 2 |
| `trap` | Hazard puzzle | 2–4 trap entities + optional light encounter (0.5× budget); up to 2 tick-drain plates | only with hostiles | 1 |
| `shrine` | Risk/reward trade | 1 shrine: HP → clock seconds, or HP → a random passive | no | 1 |
| `elite` | Hard fight | encounter at 1.5× budget, including ≥ 1 elite | yes | 3, +1 on clear |

### 4.1 Counts per floor

| Kind | Formula | D1 | D2 | D3 | D4 | D5 | D6 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| guild_hall | 1 | 1 | 1 | 1 | 1 | 1 | 1 |
| treasure | 1 + ⌊depth / 3⌋ | 1 | 1 | 2 | 2 | 2 | 3 |
| elite | ⌊depth / 2⌋ | 0 | 1 | 1 | 2 | 2 | 3 |
| trap | depth ≥ 2: 1 + ⌊(depth − 1) / 4⌋ | 0 | 1 | 1 | 1 | 2 | 2 |
| shrine | depth ≥ 3: 1 | 0 | 0 | 1 | 1 | 1 | 1 |
| normal | remainder | 17 | 19 | 21 | 24 | 29 | 31 |

### 4.2 Placement constraints (in assignment order)

1. **Every special kind goes on side rooms only** (ids > spine), as the guild hall already does. This is never relaxed, because it keeps the mandatory route made of normal rooms ([COLLAPSE_SYSTEM.md §9](COLLAPSE_SYSTEM.md#9-generator-feasibility-route-weights)).
2. **guild_hall:** ≥ 2 hops from the start. The rest is as implemented.
3. **treasure:** prefer dead ends. Never adjacent to the start.
4. **elite:** ≥ 3 hops from the start. Rooms adjacent to a treasure room get 2× weight, which makes guarded vaults.
5. **trap:** never adjacent to the guild hall. Never a dead end, because a trap room should be a shortcut, not a cul-de-sac.
6. **shrine:** never adjacent to another special room.
7. **No two specials of the same kind may be adjacent.**
8. **Relaxation order** when constraints cannot be met: drop preferences (dead end, 2× weight), then adjacency rules (5–7), then reduce the count of the kind by 1 and log it. Telemetry records every relaxation.

## 5. Room interior rules v1

| Kind | Obstacle density | Hazard cells (biome) | Notes |
| --- | ---: | ---: | --- |
| normal | 40 | band I: 0 · band II: up to 6 · band III+: up to 12 | as implemented, plus hazards |
| elite | 32 | band II+: up to 8 | more open space for a harder fight |
| boss | **26** | 0 | must satisfy boss-radius clearance (below) |
| trap | 21 | trap entities instead | trap lanes line up with walls |
| start / guild_hall / exit / treasure / shrine | 14 | 0 | as implemented for start, guild hall and exit |

- **Hazard cells** do not block movement or projectiles. They must avoid the staging square, the door lanes and portal cells. Each connected hazard patch is ≤ 6 cells, and the crawler must always have a hazard-free path between portals.
- **Clearance for large actors:** a spawn cell and the route to the centre must have free cells within Chebyshev radius `k = ceil((radius − 7) / 16)` around every step. That gives `k = 0` for radius ≤ 7 (current rats), `k = 1` for radius 8–23 (hulking rat 9, brute 14), and `k = 2` for radius 24–39. A boss room's obstacle generation rejects any obstacle that breaks the boss's clearance path from its spawn to the centre and to every portal.
- **Props** are chosen by the biome's weights ([BIOMES_AND_TILESETS.md](BIOMES_AND_TILESETS.md)). Non-blocking decals are unlimited and do not affect navigation.

## 6. Feasibility checks

The generator runs every check. A failing floor is **re-rolled deterministically**: attempt *k* uses `floor_seed + k × 104729`, with at most 20 attempts. Exhausting all 20 is an error. CI fails, and a release build falls back to attempt 0 and logs the failure.

| # | Check | Implemented? |
| --- | --- | --- |
| F1 | Graph connected; a start → exit path exists | path test exists (smoke test, 8 seeds) |
| F2 | A start → boss → exit path exists on the linked graph after `link_probability` | new |
| F3 | Collapse budget minus the mandatory route cost is ≥ `min_slack` ([collapse §9](COLLAPSE_SYSTEM.md#9-generator-feasibility-route-weights)) | diagnostic only today |
| F4 | Special-room counts met, or a logged relaxation exists | new |
| F5 | No special kind on the cheapest mandatory route | new |
| F6 | Every room: each portal is reachable from the centre | implemented, per obstacle |
| F7 | Every enemy spawn is reachable from the entry portals with its clearance `k` | partially: reachability to the centre, no clearance |
| F8 | The boss room satisfies boss clearance from spawn to the centre and to every portal | new |
| F9 | Spawn distance rules from [ENCOUNTER_RULES.md §5](ENCOUNTER_RULES.md#5-spawn-constraints) | new (the prototype measures from the room centre) |

## 7. Fog, minimap and the full map

**Current:** the minimap (top right of the HUD strip, 76×36 canvas px, centred on the current room, D-16) draws visited rooms plus the exit, which is always shown. Colours: current room white, boss pink, exit gold, guild hall teal, other rooms grey.

**v1 (2E):**

| Room state | Minimap | Full map (M) |
| --- | --- | --- |
| Unknown | not drawn | not drawn |
| Scouted (adjacent to a visited room) | outline only | outline, cost label; an icon for boss, exit and guild hall (which the door tints already reveal); `?` for other specials |
| Visited | filled, kind colour | filled, kind icon, cleared or uncleared marker |
| Always revealed at floor start | start, boss, exit position | same |

- **Links:** a link line is drawn between two rooms when at least one of them is visited.
- **The full map** pauses simulation (as an overlay) and shows the cheapest path to the exit given the current ticks. *(PR 5: the map shows the clock and the door labels; there is no path cost.)*

## 8. Biome assignment

**Implemented (Wave 3B):** `Biomes.for_depth(depth)` reads the depth bands of [`data/biomes.json`](../../game/data/biomes.json) (the §3 table: 1–2 crypt, 3–4 fungal, 5–6 flooded, 7–8 maintenance, 9+ foundry; depths past the last band reuse it) rather than a `depth_table[].biome` column. `Generator.generate()` calls `Biomes.assign(floor)` after the layout and feasibility pass: it sets `floor.biome` and every `room.biome` from depth and kind only, draws no random numbers, and `signature()` ignores the field, so existing seeds and the determinism fixtures are unchanged. The fallback below is live for `flooded_catacombs`, `maintenance_tunnels` and `bone_foundry` (see [BIOMES_AND_TILESETS §0](BIOMES_AND_TILESETS.md#0-implementation-status-wave-3b)).

- `biome(depth)` comes from the depth table (§3). Guild-hall rooms **always** use `guild_interior`, whatever the depth.
- **Missing art fallback:** if a biome's `tileset_16x16.png` is missing, render with `stone_crypt` art multiplied by the biome's `fallback_tint`, and keep the biome's hazards and enemy affinities. This lets 2E and 3B ship mechanics before the art exists.
- **Later option:** at band boundaries, 20 % of side rooms could use the next biome ("intrusion rooms"). Off for the slice.

## 9. Tests engineers must add

1. Determinism: identical `signature()` for the same `(floor_seed, depth)` across 2 runs, for 50 seeds at each depth 1–6.
2. Depth-1 layouts are unchanged by the v1 code for the smoke-test seeds (regression on `signature()` with special kinds masked).
3. F1–F9 hold for 200 seeds per depth 1–6.
4. Special counts match §4.1 (or a logged relaxation) for 200 seeds per depth.
5. Topology targets in §2.5 are met in aggregate (a report test that fails only if outside the band by more than 25 %).
6. The boss room passes the clearance check for the brute's radius (14) on all tested seeds.

## 10. Open questions

1. Multi-cell rooms (2×1, 2×2) at depth ≥ 5? (Default: not in the slice. They need camera work, because D-16 fixes 36×20 tiles per cell and the room already fills the 640×360 canvas.)
2. Should the spine bend in all four directions on deep floors, for less predictable boss placement? (Default: east/south only, as now.)
3. Should the exit sometimes *not* be adjacent to the boss? (Default: adjacent, for the slice.)
4. Should treasure rooms ever be locked behind a key dropped by an elite? (Default: no.)
5. Hazard density: should hazards scale with depth or only with biome? (Default: biome sets the type, depth sets the count: 0 / 6 / 12 for bands I / II / III.)
