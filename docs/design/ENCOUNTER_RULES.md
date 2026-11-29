# Encounter Rules — budgets, composition, spawning

- **Status:** **Implemented** (Wave 2C; **waves, budgets, HP and rewards revised by gameplay rework PR 4**: see [§3.1](#31-waves-gameplay-rework-pr-4), [§3.2](#32-target-room-durations-pr-4) and [§7.1](#71-room-clear-rewards-and-room-kind-chests-pr-4), which win over older sections) in [`enemy_system.gd`](../../game/scripts/enemy_system.gd) (`compose_encounter`, `generate_encounter`) with settings under `encounters` in [`enemies.json`](../../game/data/enemies.json); deviations in [§0](#0-implementation-status-wave-2c). §1 describes the replaced prototype.
- **Last updated:** 2026-11-29 (gameplay rework PR 4; PR 8: budgets, band I–II HP and boss numbers, [BALANCE.md](BALANCE.md); PR 7: bosses fight alone, elites by depth, mini-bosses, boss pace in [§3.3](#33-bosses-elites-and-mini-bosses-pr-7))
- **Roadmap:** Phase 4 (encounter budgets, composition, spawn constraints, validation)
- **Related:** [Enemy tiers](ENEMY_TIERS.md) · [Procedural generation](PROCEDURAL_GENERATION.md) · [Collapse system](COLLAPSE_SYSTEM.md) · [Combat and RPG](COMBAT_AND_RPG.md)

## 0. Implementation status (Wave 2C)

- **Implemented:** the §3 budget formula and intensity roll; R1–R6, R9, R10 and R12; the §4.1 algorithm (pressure role first, then weighted fill; rule-5 fallback); spawn constraints S1–S3, S5, S6 and S9; §6 re-entry (positions reset to spawn points, HP kept); boss pool by depth (ENEMY_TIERS §7). `generate_encounter(catalogue, kind, seed, room_id, blocked, depth = 1, links = {})`: the same `(floor_seed, depth, room_id, links)` always gives the same enemies.
- **Budget accuracy:** every normal room lands within **±10 %** of its budget (`encounters.budget.tolerance`), tighter than T6. A fill prefers picks after which the remaining slots can still reach the window; if a fill still misses, it is redrawn from the same RNG stream (up to `budget.attempts` = 12) and the closest fill is kept. Tests check 20 seeds × 8 rooms × depths 1–6.
- **Elites:** normal rooms roll `elite_chance` per band (0 / 0 / 10 % / 15 % / 20 %); the elite is picked first at ×2 threat. `elite` rooms (kind multiplier 1.5) always have exactly one elite. The floor generator does not emit `elite` rooms yet (2E).
- **Spawns:** ≥ 96 px from every linked portal centre (ranged ≥ 120 px) instead of the old 82 px from the centre cell; without links (tests) ≥ 82 px from the true midpoint (272, 144) (D-16 room). Bosses spawn at (272, 144); escorts ≥ 48 px from the boss. Actors with radius ≥ 8 need clearance (`can_occupy` at the cell centre) and a clearance path from the portals; a second pass accepts plain-grid reachability if no strict spot exists (those actors path with clearance where possible and slide along obstacles otherwise). Boss rooms cap obstacles at 26 (`room_obstacle_caps.boss` in `prototype_rules.json`, shared with the 2E caps).
- **Activation:** 0.6 s dormancy on every room entry (`encounters.dormancy`, applied by Combat on `Events.room_entered`), first cooldown 0.4–1.0 s, then the wind-up: the earliest hit is about 1.35 s after entry, as specified.
- **Trap rooms** (2E) get the R8 enemy part: half a normal budget with no minimum count; the plates are 2E's.
- **R11 biome affinity (Wave 3B):** implemented. `generate_encounter(..., links, biome)` passes the room's biome to `eligible_pool`, which multiplies each archetype's `weight` by `biome_affinity[biome]` (default 1.0; `enemies.json`). `stone_crypt` lists no affinities, so depth 1–2 encounters are identical to 2C. Fungal caverns favour spore puffers, nest mothers and shellbacks (×2), rats (×1.3–1.5) and disfavour band III humanoids and golems (×0.5–0.6); flooded, maintenance and foundry weights follow the [biome matrix](BIOMES_AND_TILESETS.md#3-catalogue-matrix).
- **Not implemented:** R7 (introduction rule; needs per-run "seen" tracking), R8 dart idols, the zoner door-lane rule in S3, S4 clearance *along the path* beyond the reachability flood, S7 and S8. Escort composition uses the budget (the fixed "1 scavenger + 1 spitting rat" escort is gone).
- **Tests:** `tests/enemies_test.gd` covers T1–T5, T7 (20 seeds), T8, T9 and T10; `tests/enemy_combat_test.gd` covers T11 and the telegraph and dormancy timing.

## 1. Prototype behaviour before Wave 2C

- **Tables:**
  - `normal` draws **2–4** enemies uniformly from the pool `[rat_scavenger, rat_scavenger, spitting_rat, hulking_rat]`, so scavengers are twice as likely.
  - `boss` is fixed: `[armored_brute, rat_scavenger, spitting_rat]`.
  - `start`, `guild_hall` and `exit` are empty.
- **Seed:** `seed × 73 + room_id × 10211 + 41`. The encounter is generated once, when the room is first loaded, and persists. Killed enemies stay dead.
- **Placement:**
  - Up to 150 attempts per enemy, on cells 2–31 × 2–15 (34×18 interior, D-16).
  - The cell must be walkable and pass `can_occupy(radius)`.
  - It must be **≥ 82 px from the room midpoint (272, 144)**, and BFS must reach cell (17, 9).
  - It must keep a gap of the two radii + 11 px from other enemies.
  - An enemy that cannot be placed is skipped with a warning.
- **Activation:** enemies act immediately. Their first attack cooldown is a random 0.2–0.8 s.
- **Known gap:** the crawler enters about 21 px inside a door, but the spawn distance is measured from the room centre. An enemy can therefore spawn next to the door the crawler walks through.

**Threat today:** with the v1 threat values (scavenger 2, spitter 3, hulking 4) the pool averages 2.75 per enemy. A normal room therefore holds 5.5–11 threat points, averaging about 8. The v1 depth-1 standard budget is set to match.

## 2. Threat points

Each archetype has a `threat` value in [ENEMY_TIERS.md §5](ENEMY_TIERS.md#5-starter-roster-normal-archetypes). Threat roughly means "how much of the crawler's attention this enemy takes".

| Modifier | Threat |
| --- | --- |
| Base archetype | `threat` (1–6 at bands I–III) |
| Veteran (per band above `min_band`) | +1 |
| Elite | × 2 (after veteran) |
| Summons (`rat_pup`) | 0 (their cost is inside the summoner's) |
| Trap actors | counted in a separate trap budget (§4, R8) |
| Boss | not budgeted; it is the room's fixed centrepiece |

## 3. Threat budget by depth

**PR 8 (current):** `budget(room) = round((14 + 6 × depth) × intensity × kind_multiplier)`, kind multipliers normal 1.0 · elite 1.5 · **challenge 1.6** · boss 0 (bosses fight alone since PR 7, §3.3); trap rooms hold no enemies (their danger is the gauntlet). PR 8 raised `per_depth` from 5 to 6 so rooms grow with depth ([BALANCE.md](BALANCE.md)). The budget is spent in waves (§3.1), so a room holds two to three times the enemies of a Wave 2C room, but never more than the band maximum at once per wave.

| Depth (band) | Light | **Standard** | Heavy | Elite (std) | Challenge (std) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 (I) | 14 | **20** | 26 | 30 | 32 |
| 2 (I) | 18 | **26** | 34 | 39 | 42 |
| 3 (II) | 22 | **32** | 42 | 48 | 51 |
| 4 (II) | 27 | **38** | 49 | 57 | 61 |
| 5 (III) | 31 | **44** | 57 | 66 | 70 |
| 6 (III) | 35 | **50** | 65 | 75 | 80 |

PR 4 used `per_depth` 5 (standard 19 / 24 / 29 / 34 / 39 / 44 on floors 1–6) and a boss escort of 0.35.

The Wave 2C formula and table below are kept for history.

```
budget(room) = round((5 + 3 × depth) × intensity × kind_multiplier)

intensity        light 0.7 (25 %) · standard 1.0 (55 %) · heavy 1.3 (20 %), rolled per room
kind_multiplier  normal 1.0 · elite 1.5 · trap 0.5 · boss escort 0.5 (always standard intensity)
round            half away from zero (GDScript round())
```

| Depth (band) | Light | **Standard** | Heavy | Elite room (std) | Boss escort | Max enemies (non-summon) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 (I) | 6 | **8** | 10 | 12 | 4 | 4 |
| 2 (I) | 8 | **11** | 14 | 17 | 6 | 4 |
| 3 (II) | 10 | **14** | 18 | 21 | 7 | 5 |
| 4 (II) | 12 | **17** | 22 | 26 | 9 | 5 |
| 5 (III) | 14 | **20** | 26 | 30 | 10 | 6 |
| 6 (III) | 16 | **23** | 30 | 35 | 12 | 6 |

Bands IV and V use the same formula with maximum enemy counts of 7 and 8. Config: `encounters.budget.base` 5, `encounters.budget.per_depth` 3, `encounters.intensity` (weights and multipliers), `encounters.kind_multiplier`.

**Collapse interaction (PR 5, gains PR 8):** the clock is real time, so fight length is the cost: a heavy room costs the seconds it takes, and its clear pays the same +5 s (+10 s elite and challenge) plus the ratings seconds, up to the floor's earned-time cap. The starting time comes from the room pace in §3.2 ([COLLAPSE_SYSTEM §4](COLLAPSE_SYSTEM.md#4-starting-time--d-04)). The door preview does not reveal intensity, so heavy rooms carry better drops (§7) to make the risk worth it. *(Clock v1, before PR 5: transitions cost ticks, so fight length never cost anything.)*

### 3.1 Waves (gameplay rework PR 4)

Code: [`enemy_system.gd`](../../game/scripts/enemy_system.gd) (`compose_waves`, `generate_waves`), [`waves.gd`](../../game/scripts/waves.gd) (pure rules), [`wave_director.gd`](../../game/scripts/wave_director.gd) (runtime); config `encounters.waves` in [`enemies.json`](../../game/data/enemies.json).

- **Count:** light rooms 2 waves, standard and heavy 3; elite and challenge rooms always 3; boss rooms 1 (the boss alone since PR 7).
- **Split:** the budget is shared out 45 / 55 % (2 waves) or 28 / 36 / 36 % (3 waves); the last share takes the rounding remainder. Each wave is composed with the §4 rules on its own share (min 2 non-summon enemies per wave, the band's max count per wave). The **elite is always in the last wave** (it may overspend its wave by its chaser's threat so the wave keeps company).
- **Wave 1** is present on entry (with the usual 0.6 s dormancy); a challenge room keeps every wave back until its altar is used.
- **Next wave triggers** (`Waves.should_trigger`), checked every frame after the enemies act:
  - never while a wave is still landing, and never sooner than `min_gap` **1.0 s** after the last landing;
  - when the room is **mostly dead**: at most `trigger_alive` **1** non-summon enemy alive, **or** the survivors' threat ≤ `trigger_threat_ratio` **25 %** of the current wave's;
  - when the current wave has stood for `trigger_seconds` **12 s** (so a wave cannot be stalled forever);
  - **0.6 s** (`breather`) after a wave is wiped out completely.
- **Telegraph:** each later spawn shows a sigil for **0.65–0.9 s** (seeded per enemy, `telegraph`): a glowing circle filling in, a spinning rune ring, a progress arc and the enemy's silhouette fading in (elites glow in their tint). While telegraphing, the enemy lives in `room_state.incoming`, **not** in `enemies`: nothing can hit it and it cannot act (harmless and invulnerable by construction). On landing it joins `enemies` with **0.25 s** of dormancy (`spawn_dormancy`), a small burst and a light shake.
- **Where:** every enemy carries up to 6 precomputed spawn candidates (`spawn_candidates`), each passing S1–S5 against the obstacle map (later waves need only **56 px** from the doors, `later_portal_distance`, so they can use the whole room). When the wave starts, `Waves.pick_spawn` takes the first candidate that is free of live enemies and at least **96 px from the crawler** (`crawler_distance`); if none is that far, the farthest one. Candidates are never inside obstacles or props. Over 25 seeds × depths 1–6 × every door, 7 of 17,758 later-wave spawns (0.04 %) used that fallback (waves_test).
- **HUD:** "WAVE 2/3" in the title strip while hostiles remain, a "WAVE 2/3" / "FINAL WAVE" banner when a later wave starts, "INCOMING" while only telegraphs remain, "RING THE ALTAR" in an unarmed challenge room.
- **Doors and clear:** DoorLock and `room_cleared` wait for every wave (`Waves.hostiles_remaining`); the D-07 room-clear moment plays once, after the last wave.
- **Signals (PR 5 hooks):** `Events.wave_started(room_id, wave, total)` (wave 1 on entry or on arming), `Events.wave_cleared(room_id, wave, total)` (every enemy of that wave and its summons dead; always before `room_cleared` for the last wave). `WaveDirector.timers` (`since_wave`, `since_empty`) are there for speed-clear scoring. Kills also emit `Events.enemy_killed_by(definition_id, flavour)` with `wave` and `environment_kill`.
- **Re-entry:** spawns still telegraphing when the crawler leaves (only possible during grace) re-pick their spot for the new entry and restart their telegraph.

### 3.2 Target room durations (PR 4, retuned in PR 8)

**Target (PR 8):** the competent bot ([BALANCE.md](BALANCE.md), it dodges and levels like a player) clears a normal room in about **15–25 s on floor 1, rising to 25–35 s on floor 6**; a player takes somewhat longer. Elite and challenge rooms run about 1.5× a normal room. PR 8 raised band I and II HP and `budget.per_depth` (5 → 6) because floor 1 rooms fell in about 15 s and deeper rooms barely grew; the measured times are in [BALANCE.md §4](BALANCE.md#4-results-before-and-after). The PR 4 target and measurement below are kept as history.

**Target (PR 4):** a normal room takes about **20–40 s** on floor 1 and grows with depth (about 35–60 s by floor 6 for a player at the expected level); elite and challenge rooms run about 1.5× a normal room.

HP was rebalanced with the budget (enemy HP in [`enemies.json`](../../game/data/enemies.json), band guardrails widened accordingly):

| Enemy | HP PR 4 | HP PR 8 |
| --- | --- | --- |
| rat_scavenger / spitting_rat / rat_pup | 16 / 12 / 5 | **22 / 16** / 5 |
| hulking_rat / shellback_charger / spore_puffer | 38 / 32 / 26 | **44 / 36 / 28** |
| nest_mother / bell_acolyte / lobber | 36 / 22 / 26 | **40** / 22 / 26 |
| rubble_golem | 85 | 85 |
| armored_brute (boss) | 110 (650 since PR 7) | **520** (floor 2 rematch 572) |
| sump_warden (boss) | 220 (720 since PR 7) | 720 (floor 4 rematch 828) |
| grand_marquee (boss, PR 7) | 820 | **880** (floor 6 rematch 1012) |

**Measured (PR 4, historical)** with [`tools/room_pace.gd`](../../tools/room_pace.gd), a bot with a level-1 crawler and the starting loadout at every depth (so deeper numbers are an upper bound: a real run has levels and items by then). It aims at the nearest enemy with ±9° error, re-targets every 0.3 s, sidesteps without firing while a nearby enemy winds up, never dodge-rolls and never needs to heal. Seconds from walking in to `room_cleared`, 8 seeds × 3 normal rooms per depth:

| Depth | Rooms | Waves (mean) | Mean | Median | p10 | p90 | Elite median | Challenge median |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 24 | 2.7 | 13.2 | 13.9 | 7.8 | 19.8 | - | 22.2 |
| 2 | 24 | 2.7 | 17.9 | 18.0 | 10.8 | 25.1 | 27.2 | 24.2 |
| 3 | 24 | 2.8 | 21.5 | 21.7 | 12.0 | 30.4 | - | 38.3 |
| 4 | 24 | 2.8 | 25.4 | 25.1 | 15.0 | 32.5 | 44.4 | 38.9 |
| 5 | 24 | 2.9 | 43.9 | 37.3 | 26.3 | 67.7 | 49.6 | 56.1 |
| 6 | 24 | 2.7 | 39.6 | 38.0 | 25.4 | 55.2 | 58.3 | 65.8 |

Elite and challenge columns: 8 seeds × 1 room (always 3 waves; no floor 1 elite room, and the seeds rolled none on floor 3). Budget base **14** + **5** per depth; at base 10 the floor 1 bot median was about 10.5 s, too short.

A player misses more, dodges, picks up loot and reads telegraphs, so we expect about 1.5–2× the bot's time: floor 1's bot median of about 14 s maps to roughly 20–30 s, inside the target. To retune, change `encounters.budget.base` / `per_depth` (room size) or enemy `hp` (time to kill), then re-run:

```
godot --headless --path game --script ../tools/room_pace.gd -- --seeds 8 [--kind elite|challenge] [--depths 1-6]
```

### 3.3 Bosses, elites and mini-bosses (PR 7)

These rules win over the boss-escort column above, R9 and R12.

- **Bosses fight alone.**
  - `kind_multiplier.boss` is 0 and `min_enemies.boss` is 0, so a boss room holds only its boss.
  - Adds come from summon patterns. Those go through `room_state.incoming` with a spawn sigil, never within 64 px of the crawler, capped per boss and by `summon_room_cap`. They die with the boss.
  - The boss comes from `encounters.boss_pool` by depth: brute on 1–2, warden on 3–4, Grand Marquee on 5+. Since PR 8 the second floor of each pair is a **rematch** (more HP and harder hits; from floor 4 also shorter pauses), and the first walk into a boss room heals 60 % of the missing HP (the pre-show touch-up; [ENEMY_TIERS §0.2](ENEMY_TIERS.md#02-bosses-elites-and-mini-bosses-pr-7)).
- **Elites in normal rooms:**
  - The final wave of a normal room carries one elite with probability `encounters.elite_chance_by_depth`: 0 / 6 / 10 / 14 / 18 / 22 % on floors 1–6, and the last entry covers deeper floors. This replaces the per-band `elite_chance`.
  - Elite rooms keep R9 (the elite in the last wave).
  - The modifier is a weighted pick over the modifiers whose `min_depth` the floor has reached: 4 on floor 1, 6 from floor 2 and 8 from floor 3.
- **Mini-bosses** (`encounters.miniboss`):
  - From floor 3, a challenge room's final wave brings a scripted mini-boss with probability 0.65 (the Spore Matriarch; from floor 5 also the Brass Usher).
  - The mini-boss takes `threat` 8 of that wave's share, so the wave around it is smaller.
  - The mini-boss still counts toward the wave's minimum of 2 enemies.
  - The roll uses the room's encounter RNG, so a seed always gives the same rooms.
- **Boss pace and damage (PR 8).** Targets: the competent, dodging bot finishes a boss with about **30–60 % HP** left; a bot that never rolls usually dies on floors 2–4, not on floor 1; a boss fight starts with the pre-show touch-up (60 % of the missing HP). The fight lasts about 40–65 s for the bot (60–120 s for a player). Results: [BALANCE.md §4](BALANCE.md#4-results-before-and-after). The PR 7 measurement below (no dodge roll, HP topped up) is kept as history.
- **Boss pace (PR 7).** The target is about 36–72 s for the bot per boss fight, which is about 60–120 s for a player.
  - Measured with `room_pace.gd --kind boss` (8 seeds, the crawler levelled to a typical level at that floor's boss).
  - The bot reads telegraphs: it steps out of ground hazards and swipe / slam / charge shapes, sidesteps incoming bullets, walks to a shockwave's gap and leaves a beam's sweep. It never dodge-rolls, and its HP is topped up.
  - Seconds from walking in to the kill:

| Depth (boss, HP) | Level | Perks none: mean / median (p10–p90) | Hits, damage taken | Greedy perks: mean / median (p10–p90) | Hits, damage taken |
| --- | ---: | --- | --- | --- | --- |
| 1 (Brute, 650) | 2 | 44.1 / 46.6 (33.7–53.9) | 8.5, 29 | 45.0 / 43.3 (32.2–56.5) | 8.2, 26 |
| 2 (Brute, 650) | 4 | 37.3 / 37.9 (28.7–50.4) | 7.0, 23 | 34.4 / 34.8 (28.4–41.9) | 5.5, 16 |
| 3 (Warden, 720) | 5 | 42.5 / 46.8 (28.3–48.3) | 9.2, 33 | 39.0 / 39.1 (30.9–48.8) | 8.6, 32 |
| 4 (Warden, 720) | 6 | 47.4 / 47.9 (35.7–59.3) | 19.5, 75 | 36.8 / 38.1 (26.3–49.5) | 7.5, 27 |
| 5 (Marquee, 820) | 7 | 54.6 / 47.4 (39.0–120*) | 7.9, 37 | 40.9 / 42.5 (28.7–50.6) | 5.4, 22 |
| 6 (Marquee, 820) | 8 | 49.1 / 46.5 (37.1–64.2) | 6.0, 24 | 42.6 / 44.8 (31.9–55.8) | 4.9, 19 |

\* One of the eight depth-5 no-perk fights hit the 120 s cap. Tracking spotlights pinned the bot in a bottom corner, out of reach of the marquee at the back of the stage. A player walks up; the bot's approach weight was raised for this, but it still happens about 1 time in 48.

Boss HP went up about 4× from PR 4 (brute 110 → 650, warden 220 → 720) because, alone, a boss died in 11–24 s. The pattern pause (`scripts.<boss>.pause`) sets how often a pattern starts. It was raised for the brute (0.9–1.4 s) and the warden (0.8–1.2 s) to bring down the hits they land in a longer fight. Damage taken is still high for the bot on floors 1 and 4, and PR 8 revisits it. *(PR 8: with a dodging bot the warden and the marquee turned out far too gentle, finishing with 85–95 % of the crawler's HP, so they were made faster and harder-hitting; [BALANCE.md](BALANCE.md).)* To retune, change the boss's `hp` (time to kill) or its script's `pause` and pattern cooldowns (pressure), then re-run:

```
godot --headless --path game --script ../tools/room_pace.gd -- --kind boss --perks none --depths 1-6
godot --headless --path game --script ../tools/room_pace.gd -- --kind boss --perks greedy --depths 1-6
```

## 4. Composition rules

These rules apply to normal, elite and trap rooms. A candidate that would break a rule is rejected and the next weighted pick is tried.

| # | Rule |
| --- | --- |
| R1 | **Count:** at least 2 non-summon enemies in normal rooms; at most the band maximum (§3). |
| R2 | **Band eligibility:** `min_band ≤ band(depth) ≤ max_band`. |
| R3 | **Role caps per room:** ranged (including artillery) ≤ 2 in band I and ≤ 3 from band II; summoner ≤ 1; support ≤ 1; zoner ≤ 1 in bands I–II and ≤ 2 from band III; tank ≤ 1 in bands II–III; charger ≤ 2. |
| R4 | **Pressure:** a room with ≥ 3 enemies contains ≥ 1 chaser or charger. |
| R5 | **No all-ranged rooms** in bands I–II. |
| R6 | **Support needs company:** a support enemy needs ≥ 2 other non-support enemies. |
| R7 | **Introduction:** the first time an archetype appears in a run (RunState tracks this), that room is forced to light or standard intensity and contains exactly 1 of the new archetype. |
| R8 | **Trap rooms:** 2 + ⌊depth / 3⌋ dart idols (maximum 4), on a separate trap budget, plus a 0.5× enemy budget. The enemy part may be empty if the remaining budget is under 4. |
| R9 | **Elite rooms:** exactly 1 elite (2 from band IV), picked from eligible non-trap, non-summon archetypes, plus normal fill. |
| R10 | **Repetition:** at most 3 of the same archetype per room, not counting summons. |
| R11 | **Biome affinity (implemented 3B):** each archetype's base pick weight is multiplied by its `biome_affinity[biome]` (default 1.0; favoured biomes 2.0, disfavoured 0.2–0.8). |
| R12 | **Boss rooms:** the boss is fixed from the depth's boss pool ([ENEMY_TIERS.md §0.2](ENEMY_TIERS.md#02-bosses-elites-and-mini-bosses-pr-7)). Since PR 7 there is no escort ([§3.3](#33-bosses-elites-and-mini-bosses-pr-7)). |

### 4.1 Algorithm (deterministic)

1. Seed the RNG with `floor_seed × 73 + room_id × 10211 + 41` (the existing formula, with the floor seed in place of the run seed).
2. Roll intensity, then compute the budget and the eligible pool (R2, R11).
3. If R7 applies, place the new archetype first.
4. Repeat: draw a weighted candidate. Accept it if its threat ≤ the remaining budget and rules R1–R10 still hold. Stop when the remaining budget is below the cheapest eligible threat, or the count cap is reached.
5. If fewer than 2 enemies were placed, add the cheapest eligible chaser even if it overspends by up to 2. This is the only overspend allowed.
6. Place each enemy with the spawn constraints in §5. If one cannot be placed, drop it and re-draw once from the remaining budget.

## 5. Spawn constraints

| # | Constraint | Status |
| --- | --- | --- |
| S1 | Cell in 2–21 on both axes, walkable, `can_occupy(radius)` | implemented |
| S2 | Distance from other spawns ≥ the two radii + 11 px | implemented |
| S3 | ≥ **96 px from every linked portal centre** (replaces "≥ 82 px from the room centre"). Ranged and artillery ≥ 120 px. Zoners ≥ 64 px from portals and door lanes. | implemented (zoner lane rule: no) |
| S4 | Clearance `k` for large actors ([PROCEDURAL_GENERATION.md §5](PROCEDURAL_GENERATION.md#5-room-interior-rules-v1)) at the spawn and along its path | implemented at the spawn; path via the reachability flood |
| S5 | Reachable from **every linked portal**, not only from the centre, with its clearance | implemented |
| S6 | The boss spawns at the centre (the midpoint 192, 192), and escorts spawn ≥ 48 px from the boss | implemented |
| S7 | Trap actors sit on wall-adjacent cells (column or row 1 or 22) outside the door lanes and face inward. Their lane must not cover portal rows or columns 11–12. | new |
| S8 | No spawn on hazard cells | new |
| S9 | **Activation:** 0.6 s dormancy after the crawler enters, then a first cooldown of 0.4–1.0 s, then the wind-up. The earliest possible hit is about 1.35 s after entry. | implemented |

Spawn positions depend only on `(floor_seed, room_id)`. They never depend on the door the crawler used, so encounters stay identical whatever route is taken.

## 6. Re-entry and persistence

- An encounter is generated once and persists for the floor (as implemented). With D-07 door locks ([COMBAT_AND_RPG.md §9](COMBAT_AND_RPG.md#9-d-07--door-lock-and-room-persistence)), a room is normally left only once it is cleared.
- If the crawler leaves during grace with enemies alive, those enemies keep their HP and statuses. Their positions reset to their spawn cells on re-entry. Statuses keep ticking (they are not paused).
- There are no respawns and no wandering reinforcements in the slice.

## 7. Rewards

Drops roll the Wave 1B loot tables with `loot_rules.roll(db, table_id, seed, depth, room_id, salt)` ([CONTENT_RULES.md §7](CONTENT_RULES.md#7-loot-tables-loot_tablesjson)). Rarity follows the 1B `rarity_weights_by_depth` curve (common to legendary, with bands from depths 1, 3, 5 and 8), and each table's `rarity_multipliers` adjust it. This page decides **which table rolls when**, and the room-intensity adjustments.

| Source | XP | Drop |
| --- | --- | --- |
| Normal enemy | `xp` from data (veteran ×1.5 per band) | none individually |
| Normal room clear | — | `room_normal_clear`: 1 roll, `empty_chance` 0.55, mostly consumables. **Proposed:** light rooms +0.10 empty chance, heavy rooms −0.15 |
| Elite enemy | ×2.5 | **guaranteed** 1 item. **Proposed** new table `elite_kill`: 1 roll, empty chance 0, minimum uncommon |
| Elite room clear | — | +15 s on the clock instead of +8 s (PR 5, [COLLAPSE_SYSTEM.md §3](COLLAPSE_SYSTEM.md#3-what-the-clock-charges-for--d-03)) |
| Treasure chest | — | `treasure_room`: 2 distinct rewards, skewed toward better rarities |
| Boss | boss `xp` | **Boss loot box:** `boss_kill`, 2 distinct rewards that are never common; +1 roll at CHA mod ≥ +3 (`Events.loot_box_opened`, proposed) |
| Floor start | — | `floor_start`: one cheap consumable |
| Guild hall | — | `guild_hall_shop`: 4 offers (shop pricing in 2E) |
| Summons, splitting copies, invulnerable traps | 0 | none |

Use a distinct `salt` for each roll source in the same room (`"clear"`, `"elite:<instance_id>"`, `"chest"`), so that rolls stay independent and deterministic.

### 7.1 Room-clear rewards and room-kind chests (PR 4)

**Room-clear reward** ([`room_rewards.gd`](../../game/scripts/room_rewards.gd), `prototype_rules.json` `room_rewards`): when a normal, elite or challenge room is cleared, one roll seeded by `(floor seed, depth, room)` picks a reward on top of the flat `credits.room_clear` grant (normal 4, elite 10, challenge 12, boss 20). It replaces the gated `room_normal_clear` roll. The reward lands where the last enemy fell.

| Reward | Normal | Elite | Challenge | What |
| --- | ---: | ---: | ---: | --- |
| nothing | 30 % | — | — | — |
| credits | 30 % | 25 % | 50 % | a coin pickup of 4–8 credits + 2 per floor below 1 |
| health | 17 % | 20 % | 50 % | a health orb: 30 % of max HP (at least 4) |
| consumable | 15 % | 20 % | — | one roll of `room_consumable` (never empty, no tick shards) |
| choice | 8 % | 35 % | — | **pick 1 of 2:** two different items from `room_choice` on pedestals; they are taken with interact, never on contact, and taking one makes the other vanish |

Items therefore come from about 23 % of normal rooms (Wave 2C: about 36 % of rooms through the gate and the 55 % empty chance), but floors are half the size and gain chests: with crates (30 % credits, 12 % health orb per crate or barrel) and the room-kind chests below, a floor yields about the same number of items as before and more credits.

| Room | Chest table | Rolls |
| --- | --- | --- |
| challenge (on clear, where the altar stood) | `challenge_room` | 2, never common |
| trap gauntlet (far end) | `trap_room` | 1, leaning uncommon+ |
| secret | `secret_room` | 1, never common, plus 10–18 credits |
| treasure | `treasure_room` | 2 (unchanged) |

Shrine pacts (`itm_pact_blood`, `itm_pact_curse`) are tagged `no_loot`, which LootRules skips, so they never drop or sell.

## 8. Validation tests engineers must write

Rules marked *fail* must break CI. Rules marked *report* print statistics and fail only when far outside the band.

| # | Test | Type |
| --- | --- | --- |
| T1 | Schema v2: every enemy has `role`, `rank`, `min_band`, `threat`, and each attack has `windup_s`, `recovery_s` and `telegraph`; enums are valid | fail |
| T2 | Wind-up ≥ the band minimum at `min_band`. Boss heavy and area attacks ≥ 0.5 s | fail |
| T3 | Hostile projectile speed ≤ the band cap; max non-crit hit ≤ the band cap; HP and AC within the band range | fail (HP/AC: report) |
| T4 | XP per threat point within the band range | fail |
| T5 | Determinism: same `(floor_seed, depth, room_id)` gives identical ids and positions | fail |
| T6 | Budget: spent ≤ budget + 2 always; spent ≥ 60 % of budget in ≥ 95 % of 1,000 sampled rooms per depth | fail / report |
| T7 | Composition rules R1–R12 hold for 1,000 rooms per depth 1–6 | fail |
| T8 | Spawn constraints S1–S8 hold for every placed enemy | fail |
| T9 | Difficulty curve: mean spent threat per normal room rises strictly with depth 1–6 over 200 seeds | fail |
| T10 | Boss rooms contain exactly 1 `rank: boss`, and the escort threat is ≤ its budget + 2 | fail |
| T11 | Summons give 0 XP and no drops, and die with their summoner (AI unit test) | fail |
| T12 | Room-clear condition ignores `required_for_clear: false` actors; every required enemy is reachable from every portal | fail |
| T13 | Introduction rule: in a simulated run, the first appearance of each archetype has count 1 | fail |
| T14 | Damage sanity: a standard room at the reference crawler HP ([ENEMY_TIERS.md §4](ENEMY_TIERS.md#4-stat-guardrails-per-band)) lasts ≥ 6 s with every enemy attacking on cooldown and hitting | report |

The existing smoke tests (normal rooms hold 2–4 enemies, boss rooms ≥ 2, spawns walkable and reachable) stay. The 2–4 check becomes "2 ≤ count ≤ band maximum".

## 9. Telemetry

Recorded per room: depth, kind, intensity, budget, threat spent, archetypes, time to clear, damage taken, crawler HP on entry and exit, statuses applied, and whether the room was cleared flawlessly.

**Tuning targets:** median clear time 12–25 s for standard rooms and 30–60 s for bosses; median damage taken per standard room ≤ 20 % of max HP in band I and ≤ 25 % in bands II–III.

## 10. Open questions

1. Should the door preview hint at intensity (for example, noise or a glow)? (Default: no. The surprise is offset by the rewards.)
2. Should threat budgets also scale with crawler level, a rubber-band? (Default: no; depth only.)
3. Should cleared rooms ever spawn a wandering patrol during grace? (Default: no.)
4. Should elite rooms show the elite's modifier on the door? (Default: no; it shows on room entry, during dormancy.)
5. Should summoner caps be per room (6 pups maximum) as well as per summoner (4)? (Default: yes, both.)
