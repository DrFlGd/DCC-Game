# Enemy Tiers — roles, bands and starter roster

- **Status:** **Implemented** (Wave 2C) in [`enemies.json`](../../game/data/enemies.json) schema v2 and [`enemy_system.gd`](../../game/scripts/enemy_system.gd), with the deviations listed in [§0](#0-implementation-status-wave-2c). The guardrails in §4 are enforced by `validate_catalogue()` at startup and in CI.
- **Last updated:** 2026-11-29 (PR 7: bosses, elites, mini-bosses; PR 8: balance pass, rematches, the pre-show touch-up)
- **Roadmap:** Phase 4 (taxonomy, tiers, roster)
- **Related:** [Content rules (statuses)](CONTENT_RULES.md#4-statuses) · [Encounter rules](ENCOUNTER_RULES.md) · [Combat and RPG](COMBAT_AND_RPG.md) · [Biomes](BIOMES_AND_TILESETS.md) · [Prototype spec](ROOM_ENEMY_RPG_PROTOTYPE.md)

Every enemy below is an **original design** (`adaptation_type: original`). The rat family already exists in the prototype. Names are working titles and do not refer to anything in the books. Units: px, s; the crawler moves at 160 px/s (105 before the PR 3 tempo pass, §0.1).

## 0. Implementation status (Wave 2C)

**Shipped roster** (base stats at the archetype's band; veteran scaling per §3 is applied at spawn):

| Id | Role | Band | Depths | Threat | HP / AC | Signature attack | Telegraph | XP |
| --- | --- | :---: | :---: | ---: | --- | --- | --- | ---: |
| `rat_scavenger` | chaser | I | 1–6 | 2 | 7 / 12 | bite d4, wind-up 0.26 | arc 100° | 25 |
| `spitting_rat` | ranged | I | 1–6 | 3 | 5 / 12 | twin spit d4 + 2 (toxic), 170 px/s, wind-up 0.34 | line | 50 |
| `hulking_rat` | tank (light) | I | 1–6 | 4 | 17 / 13 | hop-lunge 64 px dash at 220 px/s (0.38) and claw d4 + 3 (0.30) | dash / arc 120° | 100 |
| `shellback_charger` | charger | II | 3–6 | 4 | 14 / 15 | ram: 160 px at 340 px/s, d8 + 2, 56 px knockback, wall stun 1.2 s (0.45) | dash | 90 |
| `spore_puffer` | zoner | II | 3–6 | 3 | 12 / 10 | spore burst: 32 px puddle, 2 dmg/s for 3 s, `poisoned` tag (0.45) | circle | 60 |
| `nest_mother` | summoner | II | 3–6 | 5 | 16 / 12 | squeal: 2 `rat_pup`, cap 4 alive (0.6) | circle | 120 |
| `bell_acolyte` | support | III | 5–6 | 4 | 10 / 13 | ward peal (ward 6 for 6 s) and mending toll (heal 4) in 80 px (0.45) | circle | 90 |
| `rubble_golem` | tank | III | 5–6 | 6 | 40 / 14, DR 2 | slam d10 + 3, radius 28, 56 px knockback (0.52) | circle | 150 |
| `lobber` (Cinder Lobber) | ranged (artillery) | III | 5–6 | 4 | 12 / 12 | firebomb d8 + 2 fire at the crawler's position, lands after 0.9 s (0.4) | circle | 100 |
| `rat_pup` | summon (chaser) | — | — | 0 | 3 / 10 | nip d3 (0.26) | arc 90° | 0 |
| `armored_brute` | boss (scripted, PR 7) | I | 1–2 | — | 520 / 15 (PR 8; floor 2 rematch ×1.1, +1 damage) | 3 phases of swipes, wall-bouncing charges, slams with shockwave rings and debris ([§0.2](#02-bosses-elites-and-mini-bosses-pr-7)) | per pattern | 250 |
| `sump_warden` | boss (scripted, PR 7) | II | 3–4 | — | 720 / 14 (floor 4 rematch ×1.15, +2 damage) | 3 phases of fans, gapped rings, spirals, puddles, drain summons, a sweeping hose beam | per pattern | 450 |
| `grand_marquee` | boss (scripted, PR 7) | III | 5–6 | — | 880 / 14 (PR 8; floor 6 rematch ×1.15, +1 damage) | 3 acts of hunting spotlights, confetti fans and spirals, pyro lines, stagehand summons and a twin finale beam | per pattern | 700 |
| `spore_matriarch` | mini-boss (PR 7) | II | 3+ | 8 | 130 / 13 | 2 phases: spore rings, fans, mould patches, a spore spiral | per pattern | 240 |
| `brass_usher` | mini-boss (PR 7) | III | 5+ | 8 | 190 / 15 | 2 phases: flashlight beam, aisle rush and pinball charges, ticket fans | per pattern | 360 |

**HP in this table** is the Wave 2C value for the normal enemies (PR 4 and PR 8 raised it; the current numbers are in [§5](#5-starter-roster-normal-archetypes)) and the PR 8 value for the bosses.

**Elite modifiers:** since PR 7 there are eight behaviour modifiers (volatile, splitting, overclocked, riot shield, leeching, blinking, copycat, rallying; `bulwark` was retired). They are listed in [§0.2](#02-bosses-elites-and-mini-bosses-pr-7). Every elite gets the elite base: HP ×1.3, damage ×1.1, XP ×2.5, threat ×2 and a name prefix. Wave 2C used HP ×1.75 and damage ×1.15.

**Deviations from the proposal below:**

- **Schema names** follow the Wave 2C brief: `boss: bool` instead of `rank`; `band` plus `min_depth`/`max_depth` instead of `min_band`/`max_band`; `wind_up`/`recovery` instead of `windup_s`/`recovery_s`; `resistances` instead of `resist`; telegraph shapes are `arc | line | circle | dash`. `biome_affinity {biome_id: weight}` landed in Wave 3B (optional per archetype; validated ≥ 0; see ENCOUNTER_RULES R11); `required_for_clear` is not implemented yet. See §8 for the shipped schema.
- **Not built in 2C:** the `dart_idol` trap actor, the band III spore lob, the `swift` and `splitting` modifiers, the shellback's frontal damage reduction while charging, and the `vulnerable` status after a wall hit (the charger is stunned; statuses on actors arrive with 2B). Status tags on attacks and hazards (`poisoned`, `burning`, `slowed`) are recorded but not applied until 2B adds actor statuses; hazards deal their flat damage now. Enemy puddles (spore burst, firebomb, flood pulse) and the volatile death burst are entries in the shared ground-hazard module [`hazards.gd`](../../game/scripts/hazards.gd) (kinds `puddle` and `volatile_burst`), spawned through `Combat.spawn_hazard(Hazards.make(...))`; enemy puddles add `status`, `damage_type` and an `interval` of the attack's `hazard.tick`.
- **Sump Warden simplifications:** Flood Pulse is a 56 px puddle centred on the crawler (1 damage per second for 6 s, tagged `slowed`) instead of a 12×12 quadrant; Drain Call summons at the four corner "drains"; Undertow pulls 32 px and chains into Slam; phase 3 swaps in a 7-shot spray and the `enrage` ability gives cooldowns ×0.8 and speed ×1.2 below 25 %.
- **Boss elites** (the depth 5–6 Bulwark brute) get the modifier's shield and resistances but not the elite HP/XP multipliers; their band HP comes from `hp_by_band`.
- **Guardrails** are validated at each archetype's base band. Veterans can fall slightly outside the XP-per-threat band (a band III rat scavenger earns 14 XP per point against a floor of 15).
- **Interrupts:** `Enemies.apply_knockback()` interrupts a wind-up whose attack is `interruptible` (the acolyte's casts); player weapons do not cause knockback yet.

### 0.1 Tempo pass (PR 3)

The gameplay rework's PR 3 raised every speed to match a 160 px/s crawler, cut wind-ups by about 25 % (never below the band minimum in §4) and moved the AI tuning into the `ai` block of `enemies.json`. The validator checks each enemy's speed against its role range, and each charger's dash against `ai.charge_speed`.

| Id | Role | Speed px/s (before → after) | Crosses 544 px in | Wind-ups (s) | Notes |
| --- | --- | --- | ---: | --- | --- |
| `rat_scavenger` | chaser | 43 → 95 | 5.7 s | bite 0.26 | flanks |
| `rat_pup` | chaser (summon) | 50 → 105 | 5.2 s | nip 0.26 | flanks |
| `spitting_rat` | ranged | 37 → 60 | 9.1 s | spit 0.34 | strafes at 140 px; shots 170 px/s, range 230 |
| `hulking_rat` | tank (light) | 28 → 50 | 10.9 s | hop-lunge 0.38, claw 0.30 | lunge 64 px at 220 px/s from 96 px |
| `shellback_charger` | charger | 32 → 60 | 9.1 s | ram 0.45 | ram 160 px at 340 px/s |
| `nest_mother` | summoner | 30 → 55 | 9.9 s | squeal 0.6 | strafes at 140 px |
| `bell_acolyte` | support | 40 → 65 | 8.4 s | peals 0.45 | strafes at 110 px |
| `rubble_golem` | tank | 26 → 45 | 12.1 s | slam 0.52 | |
| `lobber` | ranged (artillery) | 34 → 55 | 9.9 s | firebomb 0.4 | strafes at 160 px |
| `spore_puffer` | zoner | 0 | — | spore burst 0.45 | stationary |
| `armored_brute` | boss | 31 → 55 | 9.9 s | maul 0.4, shoulder charge 0.52 | charge 150 px at 320 px/s |
| `sump_warden` | boss | 24 → 40 | 13.6 s | spray 0.4, flood 0.75, drain 0.6, undertow 0.6, slam 0.4 | spray 160 px/s |

Role speed ranges (`ai.role_speeds`): chaser 75–110, ranged 50–70, tank 45–55, charger 50–70, summoner 45–65, support 55–75, boss 35–70 px/s. Charger dashes 280–400 px/s, at most 2.5× the crawler. Steering (flank, strafe, separation) is described in [COMBAT_AND_RPG.md §3.1](COMBAT_AND_RPG.md#31-tempo-pr-3). The behaviour-loop text in §5 and §7 keeps its pre-PR 3 numbers as design history; the table above and the data are current.

### 0.2 Bosses, elites and mini-bosses (PR 7)

Gameplay rework PR 7 turned bosses into scripted fights, gave elites real behaviours and added mini-bosses. Sections 6 and 7 below are the Wave 2C proposal and are kept as design history; this section and the data are current.

**Boss framework.** A boss is an `enemies.json` entry with `script`, a key of [`bosses.json`](../../game/data/bosses.json) `scripts`. Its fight is stepped by [`boss_brain.gd`](../../game/scripts/boss/boss_brain.gd), a pure module that tests preload. Combat resolves what the brain returns in [`boss_runtime.gd`](../../game/scripts/boss/boss_runtime.gd). The show around the fight lives in [`boss_director.gd`](../../game/scripts/boss/boss_director.gd): the intro card, banners, ratings and the boss-down payout.

- **Phases** are data. Each phase has `below` (an HP fraction: 1.0, then decreasing), a name, an announcer line, an arena change and a weighted pattern list. Bosses have 2–3 phases and mini-bosses 1–2. All three bosses have 3.
- **Patterns** are a telegraph (≥ `ai.area_min_wind_up`, 0.4 s) followed by timed steps. Each step is one primitive:

  | Primitive | What it does |
  | --- | --- |
  | `ring` | A radial bullet ring with gap windows. |
  | `fan` | An aimed fan of bullets. |
  | `spiral` | Rotating bullet arms. |
  | `beam` | A sweeping beam. With `mirror` it has a twin. |
  | `slam` | A ground slam, then expanding shockwave rings, each with a gap. |
  | `swipe` | A melee arc. |
  | `charge` | A dash lane that bounces off walls. A wall hit with `stun` stuns the boss, and a stunned boss takes ×1.25 damage. |
  | `summon` | Adds that arrive through the wave system: spawn sigils first, never within 64 px of the crawler, with a per-boss cap. |
  | `debris` | Falling markers. |
  | `puddle` | Growing puddles. |
  | `spotlight` | Lights that hunt the crawler, then burn. |
  | `pyro` | Flame lines, each with a gap. |

- **Telegraphs** are drawn per primitive by [`boss_render.gd`](../../game/scripts/boss/boss_render.gd): ring gaps, fan rays, spiral arms, beam sweep wedges, slam discs and the shockwave's gap arrow, swipe arcs, charge lanes and their bounces, and hazard markers.
  - Aim tracks the crawler for the first 60 % of the telegraph.
  - Later steps re-aim until 0.3 s before they fire, and each gets its own short tell.
- **Pattern choice** is weighted over the phase's list. It skips patterns on cooldown, the pattern just used (never twice in a row), and, for up to `range_wait` s, patterns whose `range` does not fit the crawler's distance.
  - Every roll comes from an RNG seeded by the boss's `rng_seed`, a salt and the pattern serial. It never uses `RunState.rng`, so seeded runs replay.
- **Phase transitions:** a phase change starts a roar.
  - The roar lasts `roar_seconds` (1.2 s; ×0.6 for mini-bosses). The boss is invulnerable and its pattern and bullets are cancelled.
  - The screen flashes. With `reduced_flash` it is a faint 0.12 s tint.
  - A heavy shake, a phase banner and the phase's announcer line follow.
  - The arena changes: `crumble` removes obstacles, and `steps` drop hazards.
- **Dodge gaps** are validated: `BossBrain.gap_report()` runs at startup and in `boss_test.gd`.
  - Every bullet volley must leave an empty arc ≥ `min_gap_px` (24 px) at 60 px.
  - Every shockwave must leave a gap that wide.
  - Beams must leave ≥ 60° unswept, and charge lanes are at most 48 px wide.
  - Pyro lines must keep a gap of ≥ 33 px.
  - Ground hazards may cover at most 35 % of the arena per step.
- **Bullets** have four styles (`orb`, `venom`, `star`, `shard`). Each is a dark rim, a saturated body and a light core over a soft halo. `boss_test.gd` checks that one of the three reaches 3:1 contrast on every colour of every biome palette.
- **HUD:**
  - **Boss bar:** 300 px wide with the boss's name, a tick at each phase threshold, phase pips and a status line (ROAR, STUNNED, or the pattern's name).
  - **Mini-boss bar:** a smaller gold bar.
  - **Intro card:** walking into the boss room opens a **1.5 s intro card** (`State.BOSS_INTRO`) with the title, an epithet and a "SPONSORED BY …" gag. The clock, the boss and the crawler are frozen while it shows, and confirm or interact skips it after 0.45 s.

**Roster and assignment** (`encounters.boss_pool`): floors 1–2 get the Armored Brute, 3–4 the Sump Warden and 5+ the Grand Marquee. Boss rooms hold the boss alone (`kind_multiplier.boss` 0); adds come only from summon patterns. **Rematch (PR 8):** the second floor of each pair (2, 4, 6+) meets the same boss again with a `rematch` block on its `boss_pool` option, applied by `Enemies.apply_rematch` when the boss spawns: HP × `hp_mult`, + `damage_add` to every hit and attack roll, and the pauses between patterns × `pause_mult` (`BossBrain` reads `pause_mult`). The brute's rematch is gentle (×1.1 HP, +1 damage), so a player who does not roll yet is not walled on floor 2; the warden gets ×1.15 HP, +2 damage and 0.8× pauses, the marquee ×1.15 HP, +1 damage and 0.8× pauses. The validator keeps `hp_mult` in 1–1.5, `damage_add` in 0–3 and `pause_mult` in 0.5–1. **PR 8 tuning** ([BALANCE.md](BALANCE.md)): the brute is the gentle first boss, 520 HP (was 650), STR 12 (was 18), d4 swipes, charges and slams (was d6) and pauses of 1.2–1.7 s (was 0.9–1.4 s); warden HP 720, DEX 16, faster and denser fans and rings (d10) and spirals (d8), pauses 0.4–0.7 s; marquee HP 880, DEX 16, faster bullets, d10 on the phase 1–2 fans, ring and spiral, heavier spotlights and pyro lines. **Pre-show touch-up (PR 8):** the first walk into a boss room heals `defaults.touch_up_ratio` (0.6) of the missing HP, with a System line, so a fight starts from a known floor of HP rather than whatever the last room left (`BossDirector.touch_up`).

| Boss | Phases (below) | Patterns | Arena |
| --- | --- | --- | --- |
| **The Armored Brute** (chase, 62 px/s) | Warm-Up 1.0 · Gloves Off 0.6 · Last Round 0.3 | maul combo (two swipes), shoulder charge, ground pound (slam and rings) · pinball charge (2 bounces, wall stun), quake stomp, rubble toss (debris and fan) · rampage (charge into slam), aftershock, rubble rain | 4 pillars crumble and debris falls in phases 2 and 3 |
| **The Sump Warden** (kite, 48 px/s) | High Tide 1.0 · Open Drains 0.65 · Burst Main 0.3 | tide spray, sluice ring, flood pulse · drain call (rat pups from the drains), whirlpool spiral, undertow · double sluice, reverse whirlpool, pressure hose (sweeping beam) | 2 obstacles crumble and puddles spread in phases 2 and 3 |
| **The Grand Marquee** (stage: works the back of the room, 50 px/s) | Opening Number 1.0 · Audience Riot 0.66 · Grand Finale 0.33 | spotlight hunt, confetti cannon, marquee ring · pyro lines, audience toss, confetti spiral, stagehands · finale sweep (twin beams), pyro cross, encore ring | 3 props crumble on each act; debris (act 2), pyro lines (act 3) |

Sprites are generated sheets (art direction PR, `tools/sprites/gen_sprites.py`, [STYLE_GUIDE](../art/STYLE_GUIDE.md)): six animations in five facings, with phase 2 and 3 sheets for bosses (armour cracks, masks come off) and a phase 2 sheet for mini-bosses.

**Elites** (`elites.modifiers`) change how a fight plays, not only its HP. [`elite_behaviours.gd`](../../game/scripts/boss/elite_behaviours.gd) runs them.

- Each modifier has a tinted aura, an icon above the head, an announcer callout when the elite wakes (`Events.elite_spotted`), a `min_depth` and a pick weight.
- An elite kill scores `elite_kill` (10).

| Modifier | Floors | Behaviour | Counter |
| --- | --- | --- | --- |
| Volatile | 1+ | Speed ×1.1. On death, a telegraphed 34 px fire ring (2d6) that also hits enemies. | Kill it at range or away from you; use it on groups. |
| Splitting | 1+ | Dies into 2 smaller, faster copies at 35 % HP (20 % XP). | Area damage; keep moving. |
| Overclocked | 1+ | Speed ×1.35, cooldowns ×0.6, wind-ups ×0.85 (never below the band minimum); afterimages. | Spacing; read the shorter tells. |
| Riot-Shielded | 1+ | A 140° frontal shield cuts hits to 15 %. It turns toward the crawler at 110°/s; knockback resist +0.25. | Flank it, or circle faster than it turns. |
| Leeching | 2+ | Heals 2× the damage it deals, and 15 % of its max HP when an ally dies within 70 px. | Don't get hit; kill it before its friends. |
| Blinking | 2+ | Every 3.2–4.4 s marks a spot 56–88 px from the crawler (0.55 s), then teleports there. A hit hurries the next blink. | Watch the purple mark; strike as it lands. |
| Copycat | 3+ | Answers the crawler's shots with an aimed shot of its own after a 0.25 s tell (0.9 s between answers). | Melee it, or shoot in bursts and sidestep. |
| Rallying | 3+ | Allies within 96 px move ×1.2, attack with cooldowns ×0.75 and hit +1 while it lives; links are drawn. | Take it out first. |

Where elites appear:

- **Elite rooms:** the last wave of an elite room carries elites, as before.
- **Normal rooms:** the final wave carries one by depth (`encounters.elite_chance_by_depth`: 0 / 6 / 10 / 14 / 18 / 22 % on floors 1–6).

**Mini-boss rules:**

- From floor 3, a challenge room's final wave brings a scripted **mini-boss** 65 % of the time (`encounters.miniboss`).
- The mini-boss takes 8 threat of that wave's budget.
- It has 1–2 phases and a short roar, a gold bar, a MINI-BOSS banner and an announcer callout. Its kill scores `miniboss_kill` (12).
- Mini-boss HP is checked against the band's `miniboss_hp` range and its hits against the band's max hit +50 %.

**Boss HP** ranges are `bands.*.boss_hp`: I 450–700, II 600–900, III 700–1000, IV 900–1300, V 1200–1700. A boss's max hit stays ≤ 50 % of the band's reference crawler HP. ENCOUNTER_RULES §3.3 has the fight pace these HP numbers aim for.

## 1. Pre-2C roster (historical)

| Id | Role (v1) | Lvl | HP | AC | Speed | Attack | Cooldown | XP | Notes |
| --- | --- | ---: | ---: | ---: | ---: | --- | ---: | ---: | --- |
| `rat_scavenger` | chaser | 1 | 7 | 12 | 43 | bite, melee, range 19, d4 + STR (+0) | 1.05 | 25 | chase, BFS |
| `spitting_rat` | ranged | 1 | 5 | 12 | 37 | spit, d4 + DEX (+2), 117.5 px/s, range 185 | 2.2 | 50 | kites at 105–136 px; `twin_shot` |
| `hulking_rat` | tank (light) | 2 | 17 | 13 | 28 | claw, melee, range 23, d6 + STR (+3) | 1.6 | 100 | `lunge`: speed ×1.35 within 72 px |
| `armored_brute` | boss | 3 | 42 | 15 | 31 | maul, melee, range 30, d8 + STR (+4) + 1 | 1.85 | 250 | the boss table adds 1 scavenger + 1 spitter |

**Observed issues the v1 rules fix (all fixed in Wave 2C):**

- No attack has a wind-up (see the telegraph rule in [COMBAT_AND_RPG.md §10](COMBAT_AND_RPG.md#10-enemy-telegraph-rule)).
- `twin_shot` aims at ±0.15 rad around the crawler. At the spitting rat's 105 px preferred range each shot passes about 16 px to the side, while the crawler's hit radius is 8.5 px. **A stationary crawler is never hit at that range.** v1 aims one shot directly at the crawler and leads the other by 0.25 rad in the crawler's direction of motion.
- Boss detection is hard-coded to the id `armored_brute` (`game.gd` `BOSS_DEFINITION` after Wave 1A). v1 adds a `rank` field (shipped as `boss: true`).
- The hulking rat's claw (max 9) and the brute's maul (max 13) exceed the band I damage guardrail (§4). Proposed retune: hulking claw d4 (max 7), brute `damage_bonus` −2 (max 10).

## 2. Role taxonomy

| Role | Job in a fight | Design rule | Expected counterplay |
| --- | --- | --- | --- |
| **Chaser** | Close the distance and pressure the crawler | Slower than the crawler (≤ 0.7× at band I since PR 3, was 0.6×); flanks and surrounds; short reach | Kite, knock back, kill first in open rooms |
| **Ranged** | Punish standing still | Keeps a range band and strafes inside it. Its shots must be dodgeable by moving sideways | Close the gap, use cover (obstacles block shots) |
| **Charger** | Punish lining up | Long telegraphed straight dash, then a vulnerable recovery | Sidestep late, bait it into obstacles |
| **Zoner** | Deny space | Stationary or slow; creates timed hazard areas | Fight outside its zone; strike between pulses |
| **Summoner** | Grow the fight over time | Summon cap; summons give 0 XP and die with the summoner | Dive the summoner |
| **Tank** | Absorb damage and hold space | High HP or DR, slow, knockback-resistant, has a weak side | Flank it, bait a slam, punish the recovery |
| **Support** | Buff allies | Weak alone; its wind-up can be interrupted | Focus it first; interrupt it |
| **Trap** | Room hazard actor | Fixed lane or area; not required to clear the room | Read the lane, time movement |
| **Elite** | Harder version of a normal enemy | Base archetype + modifier(s) (§6) | The base counter plus the modifier counter |
| **Miniboss** | Elite-room centrepiece (band IV+) | Single enemy with 2 attack patterns, no phases | Pattern learning |
| **Boss** | Floor objective | Phases, escorts, ≥ 0.5 s telegraphs on heavy attacks | Phase learning, positioning |

## 3. Bands and depths

Bands are design tiers, not claims about floors in the books. They are mapped to depths for the six-floor slice and beyond:

| Band | Name | Depths | New challenge (roadmap) | New roles introduced |
| --- | --- | --- | --- | --- |
| I | Introduction | 1–2 | One clear attack each, generous telegraphs | chaser, ranged, light tank, trap |
| II | Pressure | 3–4 | Mixed melee and ranged, positioning, basic statuses | charger, zoner, summoner |
| III | Synergy | 5–6 | Combinations, area denial, specialists | support, tank, artillery-ranged |
| IV | Punishment | 7–9 | Faster patterns, layered hazards, two elite modifiers | miniboss |
| V | Apex | 10+ | Multi-phase encounters everywhere | — |

**Veteran scaling** applies when an archetype appears above its `min_band`, for each band above it:

- HP ×1.25 (compounding);
- attack bonus +1;
- damage bonus +1;
- threat +1;
- XP ×1.5;
- telegraph = max(the archetype's wind-up × 0.9, the band minimum).

It never changes the attack pattern.

## 4. Stat guardrails per band

The guardrails apply to normal enemies at their band, after veteran scaling. **Reference crawler HP** is the expected max HP early in the band, from [COMBAT_AND_RPG.md §11](COMBAT_AND_RPG.md#11-rpg-progression-and-skills).

| Band | Ref. crawler HP | Enemy lvl | HP | AC | Atk bonus | Avg dmg / hit | Max non-crit hit | Min wind-up | Move speed | Hostile projectile max | XP per threat pt | Threat per enemy |
| :---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| I | 20 | 1–2 | 3–18 | 10–13 | +2…+5 | 2–6 | ≤ 7 | 0.26 s | 40–110 | 200 | 10–25 | 1–4 |
| II | 36 | 2–4 | 8–30 | 10–15 | +3…+6 | 3–8 | ≤ 12 | 0.23 s | 40–115 | 210 | 15–30 | 2–5 |
| III | 50 | 3–6 | 10–45 | 12–15 | +4…+7 | 4–10 | ≤ 17 | 0.21 s | 40–120 | 220 | 15–30 | 2–6 |
| IV | 70 | 5–9 | 20–70 | 13–16 | +5…+8 | 6–13 | ≤ 24 | 0.19 s | 45–125 | 240 | 20–40 | 3–8 |
| V | 95 | 8–13 | 35–110 | 14–17 | +7…+10 | 8–17 | ≤ 33 | 0.17 s | 45–130 | 260 | 30–50 | 4–10 |

**Further rules:**

- PR 3 retuned the min wind-up (was 0.35 / 0.30 / 0.28 / 0.25 / 0.22 s), move speed (was 25–55 … 30–95) and hostile projectile max (was 140 … 230) columns for the 160 px/s crawler. Area attacks and boss heavy attacks need ≥ 0.4 s (`ai.area_min_wind_up`, was 0.5 s).
- Elites: HP ×1.75, damage ×1.15.
- Bosses: max non-crit hit ≤ 50 % of the reference HP. Boss HP ranges: I 40–60, II 80–110, III 120–160.
- Only charges may exceed the crawler's speed, and only in a straight, telegraphed line (≤ 2.5× the crawler's speed).
- **Total incoming damage budget:** with every enemy of a standard room attacking on cooldown with no misses, the crawler must survive ≥ 6 s at the reference HP. Since PR 3 there are no misses in play either (grazes deal half), and the shorter cooldowns make this tighter. The 0.8 s hit i-frames remain the main limit. It is not enforced by a test; the encounter and balance PRs re-check it.

**XP pacing** (the target levels are 3 / 4 / 5 / 5 / 6 / 7 after floors 1–6): with about 9 / 9 / 11 / 12 / 14 / 15 combat rooms cleared and the [budget formula](ENCOUNTER_RULES.md#3-threat-budget-by-depth), an average of ≈ 16 XP per threat point in band I and ≈ 22 in bands II–III reaches those levels on the 5e-style thresholds.

## 5. Starter roster: normal archetypes

**Current values (PR 8).** The shipped roster as of v0.2.0, read from [`enemies.json`](../../game/data/enemies.json) at `min_band` (a veteran in a deeper band gets HP ×1.25, XP ×1.5 and +1 attack and damage per band, [§0.1](#01-tempo-pass-pr-3)). Attacks, wind-ups and speeds are in the data file; PR 3 sped every enemy up and PR 4 and PR 8 re-derived HP from the bot's room times ([BALANCE.md](BALANCE.md), [ENCOUNTER_RULES §3.2](ENCOUNTER_RULES.md#32-target-room-durations-pr-4)).

| Id | Role | Band | Threat | HP / AC | Speed (px/s) | XP |
| --- | --- | :---: | ---: | --- | ---: | ---: |
| `rat_scavenger` | chaser | I | 2 | 22 / 12 | 95 | 25 |
| `spitting_rat` | ranged | I | 3 | 16 / 12 | 60 | 50 |
| `hulking_rat` | tank | I | 4 | 44 / 13 | 50 | 100 |
| `shellback_charger` | charger | II | 4 | 36 / 15 | 60 | 90 |
| `spore_puffer` | zoner | II | 3 | 28 / 10 | 0 | 60 |
| `nest_mother` | summoner | II | 5 | 40 / 12 | 55 | 120 |
| `rat_pup` | chaser | II | 0 | 5 / 10 | 105 | 0 |
| `bell_acolyte` | support | III | 4 | 22 / 13 | 65 | 90 |
| `rubble_golem` | tank | III | 6 | 85 / 14, DR 2 | 45 | 150 |
| `lobber` | ranged | III | 4 | 26 / 12 | 55 | 100 |

> **Historical (Wave 2C).** The table and behaviour loops below are the Wave 2C design numbers: HP, speeds, wind-ups and damage have all changed since (PR 3 tempo, PR 4 HP, PR 7 elites, PR 8 balance). They are kept for the design intent and the counterplay notes; the data file is the source of truth.

There are 10 archetypes: 9 normal ones plus a trap. The base stats are at `min_band`. *Loop* is the AI state cycle. All wind-ups meet §4.

| # | Id | Role | Band | Threat | HP / AC | Speed | Attack(s) | XP |
| ---: | --- | --- | :---: | ---: | --- | ---: | --- | ---: |
| 1 | `rat_scavenger` | chaser | I | 2 | 7 / 12 | 43 | bite d4, wind-up 0.35 | 25 |
| 2 | `spitting_rat` | ranged | I | 3 | 5 / 12 | 37 | twin spit d4 + 2, wind-up 0.45 | 50 |
| 3 | `hulking_rat` | tank (light) | I | 4 | 17 / 13 | 28 | claw d4 + 3, wind-up 0.40; hop-lunge | 100 |
| 4 | `shellback_charger` | charger | II | 4 | 14 / 15 | 32 (charge 210) | ram d8 + 2, wind-up 0.6 | 90 |
| 5 | `spore_puffer` | zoner | II | 3 | 12 / 10 | 0 | spore burst (`poisoned`), wind-up 0.6 | 60 |
| 6 | `nest_mother` | summoner | II | 5 | 16 / 12 | 30 | summons 2 `rat_pup`, wind-up 0.8 | 120 |
| 7 | `bell_acolyte` | support | III | 4 | 10 / 13 | 40 | ally Shield 6, wind-up 0.6 | 90 |
| 8 | `rubble_golem` | tank | III | 6 | 40 / 14, DR 2 | 26 | slam d10 + 3, wind-up 0.7 | 150 |
| 9 | `lobber` | ranged (artillery) | III | 4 | 12 / 12 | 34 | bomb d8 fire + `burning`, wind-up 0.5, flight 0.9 | 100 |
| 10 | `dart_idol` | trap | I–V | 2 | invulnerable (band II+ variant "cracked": 10 / 12) | 0 | dart d4, 140 px/s, wind-up 0.5 | 0 (cracked: 20) |
| — | `rat_pup` (summon) | chaser | — | 0 | 3 / 10 | 50 | nip d3, wind-up 0.35 | 0 |

### Behaviour loops, telegraphs and counterplay

1. **Rat scavenger:**
   - **Loop:** chase (BFS, repath 0.35 s) → within 19 px: bite wind-up 0.35 s (red tint, small arc) → resolve → 0.3 s recovery → cooldown 1.05 s.
   - **Counter:** kite it, knock it back, and kill it fast (7 HP).
2. **Spitting rat:**
   - **Loop:** kite to the 105–136 px band → wind-up 0.45 s (1 px aim line, violet glow; aim locks at 80 %) → two shots (one aimed, one leading by 0.25 rad) at 117.5 px/s → recovery 0.4 s → cooldown 2.2 s.
   - **Counter:** strafe against the lead direction, rush it, or put a pillar between you.
3. **Hulking rat:**
   - **Loop:** chase.
   - Within 72 px: **hop-lunge**, which replaces the old speed boost. Wind-up 0.5 s (crouch plus a 48 px lane), then a dash of 48 px at 2.5× speed, then a claw if it lands in reach.
   - Otherwise it claws with a 0.40 s wind-up.
   - **Counter:** sidestep the lane. It recovers for 0.6 s after a hop, which is the moment to punish it.
4. **Shellback charger:**
   - **Loop:** approach until it has LOS within 60–140 px → wind-up 0.6 s (scrapes the ground, 120 px lane rectangle; direction locks at 60 %) → charge 120 px at 210 px/s.
   - Hitting an obstacle or wall leaves it `stunned` and `vulnerable` (proposed status) for 1.2 s. Hitting the crawler deals d8 + 2 and 40 px of knockback.
   - **Counter:** sidestep late, and bait it into pillars. Its shell takes ×0.5 from the front 90° while it charges.
5. **Spore puffer:**
   - **Loop:** stationary. Every 4 s: swell wind-up 0.6 s (a yellow circle fills) → a spore cloud of radius 32 px around itself for 3 s (`poisoned` on contact).
   - Band III veterans also lob a spore at the crawler's position: a 16 px area telegraph for 0.7 s.
   - **Counter:** shoot it from outside 32 px, or melee it right after a burst.
6. **Nest mother:**
   - **Loop:** kite at about 120 px. Every 6 s: squeal wind-up 0.8 s (pulsing ring) → 2 pups appear next to her, with at most 4 alive. **The pups die when she dies.**
   - **Counter:** dive her; a spin attack clears pups.
7. **Bell acolyte:**
   - **Loop:** stays ≥ 90 px from the crawler, near allies. Every 5 s: ring wind-up 0.6 s (an expanding ripple ring of 80 px) → allies inside get `shielded` 6 for 6 s (band IV veterans give `hasted` instead). It has no attack of its own.
   - Any hit that causes knockback or a stun **interrupts** the ring.
   - **Counter:** kill it or interrupt it first.
8. **Rubble golem:**
   - **Loop:** slow chase. Within 28 px: slam wind-up 0.7 s (filled circle, radius 28) → d10 + 3 and 40 px of knockback → recovery 0.8 s.
   - Its front 120° takes ×0.5 from projectiles. Knockback resist 0.75; DR 2.
   - **Counter:** flank it, bait the slam, then punish the 0.8 s recovery.
9. **Lobber:**
   - **Loop:** kite at about 140 px, within 220 px. Every 3.0 s: arm-raise wind-up 0.5 s → lobs a bomb at the crawler's position at the moment of the throw. The ground circle (radius 22) appears at the throw, and the bomb lands 0.9 s later. It ignores LOS, because the lob arcs over obstacles.
   - **Counter:** keep moving and close the gap. It flees slowly (34 px/s).
10. **Dart idol:**
    - **Loop:** wall-mounted and facing into the room. Every 2.5 s: eye-glow wind-up 0.5 s plus a lane line across the room → one dart along the lane.
    - It is not required to clear the room. The "cracked" variant can be destroyed.
    - **Counter:** read the lane, and cross it between darts.

**New AI modes needed** (the validator currently accepts only `chase`, `kite` and `guard`): `charge`, `zone`, `summon`, `support`, `artillery`, `turret` and `boss_script`. Each needs code and a test; see the [prototype spec](ROOM_ENEMY_RPG_PROTOTYPE.md).

## 6. Elite modifiers

> Wave 2C proposal, kept as history. The shipped PR 7 modifiers are in [§0.2](#02-bosses-elites-and-mini-bosses-pr-7).

Base elite rules: HP ×1.75, damage ×1.15, XP ×2.5, threat ×2, a coloured outline and name prefix (for example "Volatile Rat Scavenger"), and a **guaranteed drop**. An elite has one modifier in bands II–III and up to two from band IV. Wind-ups never fall below the band minimum.

| Modifier | Effect | Telegraph / tell | Counter |
| --- | --- | --- | --- |
| **Volatile** (required) | On death, a 0.8 s pulse, then an explosion of radius 32 px for 2d6 that also hits enemies | Orange pulsing outline; a growing circle at death | Kill it at range, or dodge out; use it against groups |
| **Bulwark** (required) | HP ×1.5 on top of elite HP; `shielded` 8 that regenerates after 4 s without taking damage; knockback resist +0.25 | Blue outline; shield bubble | Sustained damage; don't let it rest |
| Swift (optional) | Move +25 %; cooldowns ×0.85 | Green outline, after-images | Keep spacing; dodge timing |
| Splitting (optional) | On death, splits into 2 non-elite copies at 40 % HP, worth 0 XP | Purple outline | Area damage, spin attacks |

## 7. Bosses

> Wave 2C proposal, kept as history. PR 7 replaced it with scripted fights ([§0.2](#02-bosses-elites-and-mini-bosses-pr-7)). The brute and the warden were reworked, and the Grand Marquee is the third boss for floors 5–6.

Both bosses are flagged `"boss": true` (implemented). Killing any boss-flagged enemy unseals the exit, replacing the id check. A phase change gives 1.0 s of invulnerability with a roar, plays the announcer line and clears hostile projectiles.

### 7.1 `armored_brute` (exists), band I, floors 1–2

- **Stats:** HP 42 (floor 2: ×1.25), AC 15, speed 31, radius 14, sprite 48×48.
- **Escort:** floor 1 has 1 scavenger + 1 spitting rat (current table). Floor 2 has 2 scavengers + 1 spitting rat.
- **Phase 1 (100–50 %):** chase. **Maul**: wind-up 0.5 s, a 120° arc outline at a reach of 30 px plus the target's radius, damage d8 + 2 (after the retune), recovery 0.6 s.
- **Phase 2 (< 50 %):** alternates Maul and **Shoulder Charge**: wind-up 0.7 s with a 96 px lane, then a charge at 200 px/s. Hitting a wall stuns it for 1.0 s and makes it `vulnerable`.
- **Counter:** stay outside 40 px between mauls, and bait the charge into pillars. The boss room keeps an open centre (24 obstacles, with clearance).

### 7.2 `sump_warden` (new), bands II–III, floors 3–6

- **Stats:** HP 90 (band II) / 140 (band III), AC 14, speed 24, radius 16, sprite 48×48, knockback-immune, `slowed`-immune.
- **Phase 1 (100–60 %):**
  - **Tide Spray** every 3 s: wind-up 0.5 s, then a fan of 5 projectiles over 60° at 130 px/s, d6 each. The gaps between projectiles are ≥ 14 px at 100 px range.
  - **Flood Pulse** every 9 s: wind-up 1.0 s, marking one 12×12-cell quadrant, which becomes shallow water (−25 % speed) for 6 s.
- **Phase 2 (60–25 %):**
  - Adds **Drain Call** every 8 s: wind-up 0.8 s, then 2 rat pups from the edge drains, with at most 4 alive.
  - Adds **Undertow**: a 0.8 s ring telegraph of radius 60 px, which pulls the crawler 32 px inward. Then a **Slam** (0.5 s wind-up, d10 + 3, arc 120°), then 0.8 s of recovery.
- **Phase 3 (< 25 %):** cooldowns ×0.8 (wind-ups unchanged); Tide Spray fires 7 projectiles.
- **Counter:** fight at mid range and dodge through the fan gaps, avoid the flooded quadrant, clear pups with area attacks, and punish the recovery after Slam.

**Boss pool by depth:**

| Depths | Boss |
| --- | --- |
| 1–2 | brute |
| 3–4 | sump warden (band II) |
| 5–6 | 50/50 sump warden (band III) or brute veteran (band III scaling + Bulwark) |

A third boss for floors 5–6 is an open question.

## 8. Data schema (`enemies.json`, schema_version 2, implemented)

Top level: `schema_version` (2), `sprite_sheets` (`id → {path, frame: [w, h], render: [w, h]}`), `bands` (`"1"…"5"` → the §4 guardrails), `encounters` (budgets, composition and spawn settings, see [ENCOUNTER_RULES.md](ENCOUNTER_RULES.md)), `elites` (`base` multipliers and `modifiers`) and `enemies`.

Per enemy:

| Field | Meaning |
| --- | --- |
| `name`, `level`, `hp`, `ac`, `xp`, `speed`, `collision_radius`, `scores` | as before |
| `role` | `chaser`, `ranged`, `charger`, `zoner`, `summoner`, `tank`, `support`, `elite`, `miniboss`, `boss` |
| `band`, `min_depth`, `max_depth` | base band (veteran scaling counts from it) and pool eligibility |
| `threat`, `weight`, `biome_affinity` | budget cost and pick weight; `biome_affinity {biome_id: multiplier}` (optional, 3B) scales the weight per biome; `summon_only: true` keeps an enemy out of the pool |
| `tags` | strings for content `target_tag` conditions (`beast`, `vermin`, `armored`, `construct`, `fungus`, `humanoid`, …); elites add `elite` and the modifier's tags |
| `boss` | data-driven boss flag: the exit unlocks when any `boss: true` enemy dies |
| `resistances` | multipliers by damage type (`physical`, `fire`, `toxic`, `arcane`) or status id (for 2B); 0 = immune |
| `knockback_resist` (0–1), `dr`, `front_guard {arc, multiplier, slot}` | defence |
| `hp_by_band`, `enrage_below` | boss HP per band; HP fraction where `enrage` applies |
| `sprite` | a `sprite_sheets` id or a `res://` path |
| `abilities[]` | `lunge`, `twin_shot`, `summon`, `dash`, `puddle`, `shield_allies`, `heal_allies`, `enrage` |
| `behavior` | `mode` (`chase`, `kite`, `guard`, `charge`, `zone`, `summon`, `support`), `pathfinding` (`grid_bfs`, `direct`, `stationary`), `preferred_distance`, `repath_seconds`, `detection_range`, `ally_radius` |
| `phases[]` (bosses only) | `{below, attacks[], announce}`; phase *i* applies below `below` × max HP |

Per attack: `id`, `type` (`melee`, `ranged`, `dash`, `area`, `puddle`, `summon`, `support`), `telegraph` (must match the type), `wind_up`, `recovery` (≥ 0.25 unless `then` chains a follow-up), `cooldown`, `range`, `min_range`, `ability`, `proficient`, `damage_die`, `damage_bonus`, `damage_type`, `knockback`, `requires_los` (default true), and type fields: `arc` (melee), `projectile_speed`/`count`/`spread` (ranged), `dash_distance`/`dash_speed`/`stun_on_wall` (dash), `aoe_radius`/`target` (`self` or `player`)/`pull` (area), `hazard {telegraph, duration, tick, damage, status}` (puddle), `summon {id, count, cap, at_edges}`, `effect`/`amount`/`duration`/`interruptible` (support), `then` and `follow_up_only`.

The validator rejects unknown roles, modes, pathfinding, abilities, attack types, telegraphs and resistance tags by name, and checks the §4 guardrails (wind-up minimum, ≥ 0.5 s for area and boss attacks, projectile speed, charge speed ≤ 2.5× the crawler, max non-crit hit, attack bonus, HP, AC, speed, threat and XP per threat point at the base band; boss HP and max hit ≤ 50 % of the reference HP).

## 9. Open questions

1. Should the rat family span every band through veteran scaling, or retire after band II? (Default: it may appear up to band III as filler at ≤ 30 % of a room's threat.)
2. ~~Is a third boss needed for floors 5–6?~~ Resolved in PR 7: the Grand Marquee.
3. ~~Should elites appear outside elite rooms?~~ Resolved in PR 7: yes, in a normal room's final wave, by depth (0–22 %).
4. Should trap actors give XP when destroyed? (Default: the cracked variant gives 20; invulnerable idols give 0.)
5. Should enemy-on-enemy damage apply (Volatile, lobber bombs, hazards)? (Default: yes for explosions and hazards; projectiles never hit their own faction.)
