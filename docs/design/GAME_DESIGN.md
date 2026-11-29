# Game Design — the run loop contract

- **Status:** Proposed (design baseline for the Wave 2 vertical slice). Sections marked *Current prototype* or **Implemented (2A)** describe code in `game/scripts/`. Wave 2A implemented the run loop: §3.1 run start/victory, §3.2 floor steps 1–2, the §3.4 exit rule, the §5 intermission (recap, heal, Descend), the §6 summary header and core blocks, and the §7 `TITLE`, `INTERMISSION` and `SUMMARY` states. Deviations are noted in each section.
- **Last updated:** 2026-10-25; clock wording updated for gameplay rework PR 5 (2026-11-29). **PR 5 note:** the collapse clock is now real time in seconds ([COLLAPSE_SYSTEM.md](COLLAPSE_SYSTEM.md)) and the show layer adds a ratings meter, sponsor crates and challenges ([RATINGS_AND_SPONSORS.md](RATINGS_AND_SPONSORS.md)). Historical sections that mention ticks describe clock v1.
- **Roadmap:** Phase 1A, backlog task 1 ("write the game loop contract")
- **Decisions covered:** D-08 (persistence), D-12 (distribution scope); points to D-03/D-04/D-05 in [COLLAPSE_SYSTEM.md](COLLAPSE_SYSTEM.md)
- **Related:** [Collapse system](COLLAPSE_SYSTEM.md) · [Combat and RPG](COMBAT_AND_RPG.md) · [Procedural generation](PROCEDURAL_GENERATION.md) · [Enemy tiers](ENEMY_TIERS.md) · [Encounter rules](ENCOUNTER_RULES.md) · [Biomes](BIOMES_AND_TILESETS.md) · [Roadmap](../ROADMAP.md) · [Build-out plan](../plans/2026-10-25-full-game-plan.md)

This page is the contract the run-loop, UI and announcer work (Wave 2A, 2G) builds against. Every number is a default that lives in data (`game/data/*.json` or the RunState config), not in scene code.

**Architecture this page assumes (Wave 1A):**

| Piece | Role |
| --- | --- |
| `game.gd` | The orchestrator: owns the state machine (§7), generates floors and handles room transitions |
| `RunState` autoload (`core/run_state.gd`) | All run data: seed, depth, floor, the clock (seconds) and the clock ledger, the show state (ratings, combo, challenge), XP, level, ability scores, HP, inventory, skills, visited rooms, room states, telemetry, `summary()` |
| `Events` autoload (`core/events.gd`) | The signal bus that UI, audio, announcer, items and skills listen to: `run_started`, `floor_started`, `room_entered`, `room_cleared`, `clock_changed`, `clock_low`, `ratings_tier_changed`, `style_scored`, `boss_defeated`, `floor_cleared`, `run_ended`, combat signals and `message` |
| `player.gd`, `combat.gd`, `room_renderer.gd`, `ui/hud.gd` | Movement and input; damage; drawing; HUD |

New loop features add states to `game.gd`, data to `RunState`, and signals to `Events`. Presentation layers only subscribe.

## 1. Vocabulary

| Term | Definition |
| --- | --- |
| **Run** | One attempt from the title screen to a run summary. Owns the run seed, depth, character build, inventory, telemetry and outcome. |
| **Floor** | One procedurally generated room graph at a given **depth** (1 = first floor). Owns its own collapse budget, map discovery and room states. |
| **Room** | One node of the floor graph. Always a fixed 36×20-tile room of 16 px tiles: a 1-tile wall ring around a 34×18-tile (544×288 world px) walkable interior, with up to four cardinal doors at the wall midpoints (D-16). It fills the 640×360 canvas below the HUD strip. Has a **kind** (`start`, `normal`, `boss`, `exit`, `guild_hall`, plus the special kinds in [PROCEDURAL_GENERATION.md](PROCEDURAL_GENERATION.md)). |
| **Encounter** | The hostile population of a room, generated once per room from the encounter tables and threat budget ([ENCOUNTER_RULES.md](ENCOUNTER_RULES.md)). Persists for the life of the floor. |
| **Boss** | The single enemy flagged `rank: "boss"` in the boss room. Killing it unseals the exit. |
| **Exit** | The stairs room. Entering it after the boss is dead ends the floor successfully. |
| **Ratings** | The audience meter (0–100, DEAD AIR to LEGENDARY) fed by style events; it pays clock seconds, sponsor crates and an end-of-floor bonus ([RATINGS_AND_SPONSORS.md](RATINGS_AND_SPONSORS.md)). |
| **Collapse** | The floor's countdown, in **real-time seconds** since PR 5 (it was ticks spent on room transitions before). Clears and ratings buy time back. At zero the floor enters a grace period and then collapses ([COLLAPSE_SYSTEM.md](COLLAPSE_SYSTEM.md)). |
| **Crawler** | The player character. Use this word in UI text; never a character name from the books. |

## 2. Current prototype behaviour

This is the behaviour at main @ 9bb993d, which the Wave 1A refactor preserved. **Superseded by Wave 2A** for the run loop: the game boots to a title screen, runs six floors with per-depth room counts and fresh budgets, resolves the exit before collapse, and ends every run on a summary screen (outcomes `victory`, `defeated`, `collapsed`, `abandoned`; `escaped` is gone). The list below is kept as the historical baseline.

- One floor per run. The HUD always shows `FLOOR 1`. `room_count` 22, `start_ticks` 26 and the seed 424242 come from [`prototype_rules.json`](../../game/data/prototype_rules.json).
- Outcomes (`RunState.outcome`) are `running`, `collapsed`, `escaped` and `defeated`. When the run ends, a banner shows rooms entered, level and XP; `RunState.end_run()` emits `Events.run_ended(outcome, summary)`. **R** repeats the seed and **N** rolls a new one. There is no title screen and no summary screen; `game.gd` has the states `RUNNING`, `LEVEL_UP`, `PAUSED` and `ENDED`.
- The exit is sealed until the enemy with id `armored_brute` dies. The check is hard-coded to that id (`game.gd` `BOSS_DEFINITION`); it is not a data flag.
- Entering a room spends ticks according to the room-kind policy. If the clock reaches 0 on a transition, the run ends at once with `collapsed`, and this check happens *before* the exit check (see the edge case in [COLLAPSE_SYSTEM.md §2](COLLAPSE_SYSTEM.md#12-history-tick-clock-v0-and-v1)).
- Room states (obstacles, surviving enemies) persist across revisits in `RunState.room_states`. Projectiles are cleared on every transition.
- Level-up and Esc pause are modal overlays that freeze simulation. The collapse clock never changes while they are open.
- Death resets everything. Nothing is saved.

## 3. The loop

```mermaid
flowchart TD
    T[Title screen<br/>New run / seed entry / settings / quit] --> RS[Run start<br/>seed, depth = 1, fresh crawler]
    RS --> FG[Generate floor at depth d<br/>graph, budget, biome]
    FG --> R[Enter room<br/>pay collapse cost, door preview shown first]
    R --> E{Hostiles alive?}
    E -- yes --> C[Encounter<br/>doors lock, fight]
    C -- HP 0 --> DEAD[Failure: death]
    C -- cleared --> L[Room clear<br/>loot, XP, doors unlock]
    E -- no --> L
    L --> LV{Level gained?}
    LV -- yes --> LU[Level-up overlay<br/>2 stat points + skill pick] --> CH
    LV -- no --> CH{Choose a door}
    CH -- normal / special room --> R
    CH -- boss room --> B[Boss encounter] --> BK{Boss dead?}
    BK -- no, HP 0 --> DEAD
    BK -- yes --> UNSEAL[Exit unsealed + boss loot box] --> CH
    CH -- exit, unsealed --> X{depth == target_depth?}
    R -- ticks reach 0 --> G[Grace period<br/>10 s, escalating hazards]
    G -- reach exit / gain ticks --> CH
    G -- grace expires --> COL[Failure: collapse]
    X -- no --> INT[Between floors<br/>recap, heal, reward pick] --> NEXT[depth + 1] --> FG
    X -- yes --> WIN[Victory]
    DEAD --> SUM[Run summary]
    COL --> SUM
    WIN --> SUM
    SUM --> T
```

### 3.1 Run

- **Start — Implemented (2A):** the title screen offers *New run* with an optional seed field; leave it empty for a random seed. Seeds are 31-bit positive integers shown on every summary. *Deviation:* the title has two buttons, **New run** (random seed) and **Seeded run** (uses the field, rejecting anything outside 1–2147483647), plus **Settings** and **Quit**.
- **Floor seed derivation (determinism):** use `RunState.floor_seed(depth)`, as implemented in 1A. Depth 1 uses the run seed unchanged, so existing seeds reproduce. Deeper floors use `(run_seed + (depth − 1) × 1000003) mod 2147483647`, which 1A marks as provisional; this page adopts it as the default. Every per-room RNG keeps the existing `seed + room_id × k` pattern on top of the floor seed. With the same run seed and the same choices, a player gets the same floors.
- **Victory — Implemented (2A):** the run is won when the crawler takes the unsealed exit on floor **`target_depth` = 6** (config key `run.target_depth`). Six floors cover bands I–III ([ENEMY_TIERS.md](ENEMY_TIERS.md)) and three biomes ([BIOMES_AND_TILESETS.md](BIOMES_AND_TILESETS.md)). Target run length is 45–60 minutes.
- **Failure:** (a) **death**, when HP reaches 0; (b) **collapse**, when the grace period expires; (c) **abandon**, chosen from the pause menu, which is recorded as a failure with cause `abandoned`. *Implemented (2A):* death (cause = killer's definition id), collapse (cause `collapse on floor N`; still immediate at 0 until 2E's grace period lands) and abandon (pause → *Abandon run* → confirm; outcome and cause `abandoned`).
- An *endless* mode after floor 6 is out of scope for the slice. Reserve it as `run.mode = "endless"`.

### 3.2 Floor

1. `RunState.reset_for_floor(depth)` clears the per-floor state, then `game.gd` generates the graph for `(RunState.floor_seed(), room_count(depth))` ([PROCEDURAL_GENERATION.md](PROCEDURAL_GENERATION.md)) and emits `Events.floor_started(depth, floor)`.
2. Compute the collapse budget from the mandatory route plus depth slack ([COLLAPSE_SYSTEM.md §4](COLLAPSE_SYSTEM.md#4-starting-time--d-04)), and set `RunState.ticks` to it. Today `reset_for_floor` keeps the old ticks, so 2A must set the new budget here.
3. Assign the biome for the depth. Place the crawler at the centre of the start room. Reveal the start, boss and exit positions on the minimap.
4. Roll the `floor_start` loot table (1B: one cheap consumable care package, [CONTENT_RULES.md §7](CONTENT_RULES.md#7-loot-tables-loot_tablesjson)).
5. The announcer plays its floor-intro line, and play begins.

The floor ends with **exit** (success), **death** or **collapse**.

*Implemented (2A):* steps 1–2. `game.gd` `_start_floor(depth)` generates `(RunState.floor_seed(depth), RunRules.room_count(depth))`, computes the budget with `scripts/core/run_rules.gd` (§4 of the collapse doc: Dijkstra route + `max(8, ceil(0.45 × rooms))`; 26 for seed 424242 floor 1) and calls `RunState.reset_for_floor(depth, budget)`, which clears visited rooms, room states, the boss flag and the tick ledger and sets the new clock. The crawler is placed at the start-room centre. `RunState.depth` is passed to `Enemies.generate_encounter` for 2C. Biomes (step 3), the `floor_start` loot roll (step 4) and the intro line (step 5) belong to later waves and 2G.

### 3.3 Room

- **Before entry:** each door shows the net tick change for the room behind it, plus a kind colour for scouted rooms. This was implemented as a label like `E-2` and tinted doors. *PR 5:* doors are free; the label shows a fight's clear bonus (`+8s`), `II` for paused rooms or `1/2` for a shrine.
- **On entry:** pay the cost. If the room has living hostiles and its kind locks (D-07, [COMBAT_AND_RPG.md §9](COMBAT_AND_RPG.md#9-d-07--door-lock-and-room-persistence)), the doors close 0.5 s after the crawler is 24 px inside the room. Enemies are dormant for 0.6 s after entry.
- **Clear:** when the last non-trap hostile dies, the doors unlock and a short "room clear" sting plays (**implemented in 2D**: hit-stop, a "ROOM CLEAR" banner, doors fading open and an announcer line; the door lock itself is [COMBAT_AND_RPG.md §9](COMBAT_AND_RPG.md#9-d-07--door-lock-and-room-persistence)). Room rewards drop at this point (see [ENCOUNTER_RULES.md §7](ENCOUNTER_RULES.md#7-rewards)).
- **Revisit:** free under the default policy, with no respawns. Pickups that were left behind remain on the floor.

### 3.4 Boss and exit

- The boss room is the second-to-last room of the guaranteed spine, and the exit is the last (this is the generator's current behaviour). The exit stays sealed until the boss is dead. A sealed exit door is drawn red and its tooltip reads *Sealed: defeat the floor boss*.
- A boss kill (`Events.boss_defeated`) drops a **boss loot box**. It rolls the 1B `boss_kill` table, which gives 2 distinct rewards that are never common, plus 1 extra roll at CHA mod ≥ +3 ([ENCOUNTER_RULES.md §7](ENCOUNTER_RULES.md#7-rewards)). The box opens in a modal reward overlay, like level-up, that shows what came out; it is not a choice.
- **Rule change from the prototype — Implemented (2A):** entering the unsealed exit always succeeds, even when paying its cost would reduce the clock to 0. Exit resolution happens before collapse resolution.

## 4. What persists — D-08

**Proposed default (D-08): full reset per run, with reserved unlock hooks.**

| Thing | Between rooms (same floor) | Between floors (same run) | Between runs |
| --- | --- | --- | --- |
| HP | persists | persists, then heals 50 % of *missing* HP at the intermission | reset |
| XP, level, ability scores, skills | persist | persist | reset |
| Inventory (weapons, active, passives, consumables) | persists | persists | reset |
| Stamina, cooldowns, statuses | persist (statuses keep ticking) | stamina refilled, cooldowns reset, statuses cleared | reset |
| Collapse clock (seconds since PR 5) | persist | new floor starting time; leftover time **does not** carry over | reset |
| Room states, map discovery | persist | discarded | — |
| Achievements, lifetime stats | — | — | **persist** in `user://profile.json` (presentation only) |
| Unlocks | — | — | **reserved**: `RunState.meta.unlocks: Array[String]`, always empty in the slice |

Implementation note for 2A: `RunState.start_run(seed)` (implemented) already resets XP, scores, HP, inventory, skills, the ledger and telemetry, and `reset_for_floor(depth)` clears the per-floor state. 2A adds:

- `RunState.meta`, loaded from `user://profile.json`. `start_run` never touches it.
- A no-op hook, `apply_meta_unlocks()`, called at the end of `start_run`, so that later meta-progression needs no change to the call sites.
- The between-floor rules in this table (heal, refill stamina, clear statuses, new tick budget) applied by a `RunState.begin_next_floor(depth)` wrapper.

*Implemented (2A), with deviations:* the between-floor rules are split rather than wrapped. `RunState.intermission_heal()` heals `run.intermission_heal_ratio` (0.5) of missing HP when the intermission opens, and `reset_for_floor(depth, budget)` sets the new budget (leftovers discarded); XP, level, scores, HP and inventory carry over. Stamina and statuses do not exist yet. `RunState.meta` and `apply_meta_unlocks()` were **not** added: `user://profile.json` belongs to 2G's `profile.gd`. Settings persist separately in `user://settings.cfg`.

## 5. Between floors (the intermission)

The intermission is a non-combat modal screen that is shown after the exit and before the next floor is generated. Gameplay time is frozen during it.

1. **Floor recap:** rooms explored / total, clock time spent / earned / left (seconds since PR 5), the peak ratings tier, best combo and ratings bonus, kills, damage taken, and loot picked up.
2. **Leftover ticks (proposed, not implemented; superseded by the PR 5 ratings bonus):** each leftover tick would convert to **+10 XP × depth**, capped at +100 XP × depth. This is presented as an "efficiency bonus". It deliberately stays small, so that exploring is still worth more than hoarding (see [COLLAPSE_SYSTEM.md §10](COLLAPSE_SYSTEM.md#10-anti-patterns-and-safeguards)).
3. **Heal:** restore 50 % of missing HP, rounded up.
4. **Announcer:** one sardonic line keyed to how the floor went (fast, slow, near-death, near-collapse).
5. **Descend** button. The next floor generates and the intermission fades out on the new start room.

Level-ups earned from the efficiency bonus open the level-up overlay before the Descend button becomes active.

*Implemented (2A):* state `INTERMISSION` (`scripts/ui/intermission_screen.gd`) after `Events.floor_cleared` when depth < target: recap of rooms explored / total, ticks left of the floor budget, kills, damage taken and floor time (from `RunState.floor_stats()`), the 50 % heal, one original system line, and a focusable **Descend** button. Simulation and run time are frozen. *Not yet:* the leftover-tick efficiency bonus (step 2), ticks spent / granted and loot in the recap, and 2G's announcer line (the screen has its own placeholder quips).

## 6. Run summary

The summary is shown for every outcome. Its data is `RunState.summary()`, the snapshot carried by `Events.run_ended(outcome, summary)`. 2A and 2G extend it with the fields below, and 2G writes it to `user://telemetry/run_<seed>_<timestamp>.json`.

| Block | Contents |
| --- | --- |
| Header | Outcome (Victory / Died / Collapsed / Abandoned), cause (killer enemy id, or "collapse on floor N", or "abandoned"), depth reached, run time, seed |
| Per floor | Rooms explored / total, mandatory route cost, start budget, clock spent / earned / left (seconds), grace triggered (y/n), peak tier and best combo (PR 5) |
| Combat | Kills by archetype, elites and bosses killed, damage dealt / taken, dodges, accuracy (hits / attacks) |
| Build | Level, six ability scores, skills taken, equipped weapons and active item, passives, consumables used |
| Loot | Items collected (by rarity), loot boxes opened |
| Achievements | Earned this run (new ones highlighted) |
| Epitaph | One announcer line chosen by outcome and cause |
| Actions | **Retry seed** · **New run** · **Title** |

*Implemented (2A):* state `SUMMARY` (`scripts/ui/summary_screen.gd`) after every `run_ended`: outcome and cause, depth reached of target and floors cleared, rooms explored, ticks spent / granted, kills, damage dealt / taken, level and XP, run time, the seed in a read-only (selectable) field with a **Copy seed** button, an epitaph line, and **Retry seed** / **New run** / **Title**; **R** / **N** still work. `RunState.summary()` adds `cause`, `target_depth`, `floor_budget`, `rooms_total`, `floors` (one `floor_stats()` record per floor with its `result`) and the `floors_cleared`, `ticks_granted` and `run_time_seconds` telemetry. *Not yet:* the per-floor table on screen (the data is in `floors`), kills by archetype, accuracy, build, loot and achievements blocks, and 2G's telemetry file.

## 7. Screen flow and game states

These are the states of the `game.gd` state machine. `RUNNING`, `LEVEL_UP`, `PAUSED` and `ENDED` exist today. 2A adds `TITLE` and `SUMMARY` (`SUMMARY` replaces today's `ENDED` banner), plus the proposed `REWARD_PICK` and `INTERMISSION`. Overlays freeze simulation and never change the collapse clock. Every transition emits a signal on `Events` so that UI and audio can follow without polling.

| State | Enters from | Leaves to | Simulation | Status |
| --- | --- | --- | --- | --- |
| `TITLE` | boot, summary | `RUNNING` (`RunState.start_run`, `Events.run_started`) | none | **implemented** (2A) |
| `RUNNING` | title, overlays, intermission | `PAUSED`, `LEVEL_UP`, `REWARD_PICK`, `INTERMISSION`, `SUMMARY` | live | exists |
| grace (a flag on `RUNNING`, `RunState.grace_left > 0`) | the clock reaches 0 | normal running (time gained), `INTERMISSION` (exit), `SUMMARY` (collapse or death) | live, grace timer counting | 2E |
| `PAUSED` | `pause` | `RUNNING`, `SUMMARY` (abandon, after confirmation) | frozen | exists; Settings page and Abandon added (2A) |
| `LEVEL_UP` | `Events.level_up` | `RUNNING` (cannot be skipped, as today) | frozen | exists |
| `REWARD_PICK` | boss kill, loot box, chest | `RUNNING` | frozen | proposed (2B) |
| `INTERMISSION` | exit taken, depth < target (`Events.floor_cleared`) | `RUNNING` (new floor, `Events.floor_started`) | frozen | **implemented** (2A) |
| `SUMMARY` (replaces `ENDED`) | victory, death, collapse, abandon (`Events.run_ended`) | `TITLE`, `RUNNING` (retry / new) | none | **implemented** (2A) |

*Implemented (2A):* the enum is `RUNNING, LEVEL_UP, PAUSED, ENDED, TITLE, SUMMARY, INTERMISSION` (appended, so old values are stable). `ENDED` is kept but never entered. Each change emits the existing `Game.state_changed(previous, current)` and the new `Events.game_state_changed(previous_name, current_name)`. A settings page (`scripts/ui/settings_screen.gd` over `scripts/core/settings.gd`) opens from `TITLE` and `PAUSED` without changing state; Esc closes it.

The pause menu keeps the current pages (overview, character, resolution). 2B adds an *Inventory* page and 2F a *Skills* page. Abandon asks for confirmation.

## 8. The dungeon system announcer (presentation layer)

**Status: Implemented with deviations (Wave 2G).** Code: `game/scripts/ui/announcer.gd` (toasts and log), `scripts/core/announcer_brain.gd` (selection and scheduling), `scripts/core/announcer_lines.gd` (validator), `scripts/core/achievements.gd`, `scripts/core/profile.gd`, `scripts/core/telemetry.gd`; data in `game/data/announcer.json` (191 lines, 38 triggers) and `game/data/achievements.json` (23 achievements). See "The System" in [game/README.md](../../game/README.md). Deviations from the text below:

- **Own layer, not `Events.message`.** Toasts are drawn by the Announcer on canvas layer 25 (above the run-loop screens), so the HUD `message` line keeps terse gameplay status and the two never overwrite each other. Other systems request lines with the new `Events.announcement_requested(trigger, context)`.
- **Rate limit 2.5 s, not 4 s,** with up to two toasts visible. Priority ≥ 4 (boss intro, grace, level-up, achievements, death and outcome) bypasses the rate limit, preempts lower-priority toasts after 1 s on screen, and is queued, not dropped, while the pause or level-up modal is open. Lower-priority toasts are dropped while a modal is open and go stale after 4 s in the queue. All of this is tunable in `announcer.json` `settings`.
- **Log on demand.** The system log (last 50 lines) is toggled with the `toggle_log` action (L) during play and over the pause screen. Since gameplay rework PR 6 it is a keyboard-only extra: the gamepad L3 binding was dropped with the input trim (COMBAT_AND_RPG §2), and it is not listed on the controls screen.
- **Line keys** follow the signals: `first_blood` (for `first_kill`), `boss_room_entered` (for `boss_intro`), `boss_defeated` (for `boss_killed`), `run_ended.defeated|collapsed|victory|abandoned` (for `death`, `collapse`, `victory`), plus `room_entered.<kind>`, `kill_streak.<n>`, `enemy_killed.<id>`, `low_hp`, `player_damaged_big`, `ticks_low`, `grace_stabilised`, `idle`, `chest_opened`, `shrine_used`, `guild_rested`, `hazard_spawned` and `achievement_unlocked`. A flawless room is an achievement (`not_a_scratch`) rather than a line key. `elite_spotted`, `boss_phase_changed` and `loot_box_opened` are not wired yet; the room-kind lines (`room_entered.elite`, `.treasure`) and `chest_opened` cover them until those signals exist.
- **Achievements:** 23, each with `id`, `title`, `description`, `quip`, `event`, `requires` (comparisons over run counters, live values, lifetime stats and event fields) and `secret`. The slice asked for 12.
- **Telemetry file name** is `user://telemetry/run-<unix>-<seed>.json` (newest 50 kept), not `run_<seed>_<timestamp>.json`.


The fiction is that the dungeon is run by an indifferent, game-show-like **system**. It narrates the crawl, hands out achievements and loot boxes, and comments on the crawler's choices with dry, sardonic humour. **It is a presentation layer only**: it reacts to `Events` signals and never changes game state.

- **Original content only.** No characters, catchphrases, dialogue or passages from the books. Lines are written for this project and live in JSON (2G owns the file, for example `data/content/announcer.json`), keyed by event.
- **Tone guide:** a bureaucratic, overly cheerful corporate voice delivering bad news. Short, two lines at most, 90 characters per line. Punch at the situation, never at the player's real-world identity. No slurs and no sexual content.
- **Channels:** a toast (top centre, 2.5 s) for events, and a scrolling log on the pause screen. Toasts never cover the room interior's middle 60 %, and they never block input.
- **Rate limit:** at most one toast per 4 s. Priority events (boss intro, grace start, death) pre-empt and are never dropped.
- **Events that need lines (minimum 3 variants each).** The announcer subscribes to `Events`; it never polls `RunState`, apart from reading values for line templates.

  | Line key | Signal |
  | --- | --- |
  | `run_started`, `floor_started`, `boss_killed`, `level_up` | the existing `run_started`, `floor_started`, `boss_defeated` and `level_up` |
  | `first_kill` | the first `enemy_killed` |
  | `clock_low` / `clock_critical` (30 s / 10 s, PR 5) | `clock_low` |
  | `room_cleared_flawless` | `room_cleared` with no `player_damaged` since `room_entered` |
  | `death` | `player_died` |
  | `collapse`, `victory` | `run_ended` |
  | `elite_spotted`, `boss_intro`, `grace_started`, `loot_box_opened`, `achievement` | **new signals** proposed for 2C, 2E, 2B and 2G: `elite_spotted`, `boss_phase_changed`, `grace_started` / `grace_ended`, `loot_box_opened`, `achievement_unlocked` |

  Toasts are shown through the existing `Events.message(text, category)` channel, with `category: "announcer"`.
- **Achievements:** data-defined (`id`, `title`, `quip`, `condition` as an event counter). The slice needs 12. Examples of the shape, written for this project: *"Door Enthusiast — Opened 25 doors. The doors have filed a complaint."* · *"Exact Change — Reached the exit with 0 ticks to spare."*
- **Sample line register** (original): *"Floor 3. Management reminds you that the ceiling is load-bearing, mostly."*

## 9. Scope and IP — D-12

**Proposed default (D-12):** this is a private, non-commercial fan prototype. No exported builds are distributed outside the project team until an IP review has happened, and the source repository must not contain book text. All names, enemies, items, lines and art made for the game are original. A book concept may inspire a mechanic only through the catalogue's `adapted` path ([CATALOG_GUIDE.md](../research/CATALOG_GUIDE.md)). The third-party sampler art keeps its redistribution caveat ([assets README](../../game/assets/README.md)).

## 10. Pacing targets (for telemetry checks)

| Measure | Floor 1 | Floor 3 | Floor 6 |
| --- | --- | --- | --- |
| Rooms on floor (D-06) | 22 | 30 | 44 |
| Rooms explored (median target) | 13–16 | 17–21 | 24–28 |
| Floor time (median target) | 5–7 min | 7–9 min | 9–12 min |
| Crawler level at floor end | 3 | 4–5 | 7 |
| Runs reaching this depth (target) | 100 % start | ~55 % | ~20 % win |

If telemetry misses these bands by more than 25 %, tune `room_count`, the slack ratio and encounter budgets in that order.

## 11. Open questions

1. Should victory at floor 6 offer "continue deeper" (endless) or end the run? (Default: end the run; endless comes later.)
2. Should the intermission offer a shop or guild visit, or stay a single reward pick? (Default: reward pick only; guild hall services are on-floor.)
3. Should the efficiency bonus be XP or a currency once a currency exists? (Default: XP.)
4. Should *Abandon* count toward achievements and lifetime stats? (Default: lifetime stats yes, achievements no.)
5. What meta unlocks, if any, come after the slice (D-08 follow-up)? Candidates: starting-weapon choice and cosmetic crawler palettes. No power unlocks before balance data exists.
6. Should runs support save-and-quit mid-floor? (Default: no for the slice; save only between floors later.)
