# Collapse System — clock v2 (real time)

- **Status:** Implemented (gameplay rework PR 5; re-tuned with a per-floor earned-time cap in PR 8). Clock v1 (integer ticks charged on room transitions, Waves 2A and 2E, re-derived in PR 4) is superseded; its record is kept in [§12](#12-history-tick-clock-v0-and-v1). After v0.2.0 a **per-room clock mode** joins it as a setting ([§14](#14-clock-modes-real-time-and-per-room)); real time stays the default and everything in §1–§11 describes it.
- **Code:** [`collapse_policy.gd`](../../game/scripts/collapse_policy.gd) (pure rules), [`collapse_clock.gd`](../../game/scripts/collapse_clock.gd) (the live clock), [`run_state.gd`](../../game/scripts/core/run_state.gd) (`clock`, `add_time`, `drain_clock`, the ledger), [`hazards.gd`](../../game/scripts/hazards.gd), [`run_rules.gd`](../../game/scripts/core/run_rules.gd) (route weights), [`prototype_rules.json`](../../game/data/prototype_rules.json) (`collapse.*`).
- **Last updated:** 2026-11-29 (clock modes, §14; before that gameplay rework PR 8: pace, gains and the earned-time cap, [BALANCE.md](BALANCE.md))
- **Decisions covered:** D-03 (what the clock charges for), D-04 (unit and starting time), D-05 (zero-clock outcome)
- **Related:** [Ratings and sponsors](RATINGS_AND_SPONSORS.md) (ratings buy time back) · [Game design](GAME_DESIGN.md) · [Procedural generation](PROCEDURAL_GENERATION.md) · [Encounter rules §3.2](ENCOUNTER_RULES.md) (room pace)

The collapse clock is the signature mechanic: the floor is coming down and the crawler has to keep moving. It should tempt the player to take *one more room* and reward playing well, without ever punishing something the player could not see. No number here is a claim about the books; they are tunable prototype defaults.

## 1. Principles

1. **Time is the cost.** The clock is real time in seconds. Exploring costs exactly the time it takes, so a fast, aggressive player can afford more side rooms than a slow one. Nothing else is charged.
2. **Every floor is winnable by construction.** The starting time is derived from the floor's mandatory route and the measured room pace ([§4](#4-starting-time--d-04)), not rolled independently.
3. **Good play buys time back.** Clearing rooms and waves returns seconds, and the ratings meter ([RATINGS_AND_SPONSORS](RATINGS_AND_SPONSORS.md)) adds more for stylish play. Hiding and kiting earn nothing and drain the meter.
4. **The clock only runs while you play.** Every menu and modal (pause, level-up, the floor map, choice dialogs, the intermission, settings) freezes it with the world. Safe rooms (the start room, the guild hall and its shop) pause it; a shrine slows it.
5. **Running out is dramatic, not instant.** A grace period turns a mistake into a last dash ([§6](#6-zero-clock-outcome--d-05)).
6. **Everything is data.** Pace, rates, gains, thresholds and grace timings live in `prototype_rules.json` under `collapse.clock` and `collapse.grace`; the behaviour lives in `collapse_policy.gd` and `collapse_clock.gd`. Tests step the simulation at a fixed 1/60 s, so every number is deterministic.

## 2. Unit and drain

- **Unit:** seconds (`RunState.clock`, a float). The HUD shows `m:ss`, rounded up, so `0:01` means there is still time.
- **Drain:** `CollapseClock.update(step)` runs once per `RUNNING` physics frame, after hit-stop (`Combat.advance_feedback`), and removes `step × rate` seconds, where `rate` is the current room's drain multiplier:

  | Room | Rate | Why |
  | --- | ---: | --- |
  | `start` | 0 (paused) | read the floor, pick up the ratings bonus pick |
  | `guild_hall` (and its shop) | 0 (paused) | shopping should not be a race |
  | `shrine` | 0.5 (slowed) | a quiet room for a trade-off decision |
  | everything else | 1 | |

  Data: `collapse.clock.room_rates` (`default` as fallback). `RunState.clock_rate` holds the live rate for the HUD (`PAUSED` / `SLOWED` label).
- **Frozen states:** Game only steps the clock while `RUNNING`, so `PAUSED`, `LEVEL_UP`, `MAP`, `DIALOG`, `INTERMISSION`, `SUMMARY` and `TITLE` never drain it. Hit-stop frames do not drain it either.
- **One-step changes** (gains, items, shrines, drain plates) go through `RunState.add_time(seconds, reason)`: clamped at 0, a ledger entry (`clock_ledger`: source, before, after, amount) and `Events.clock_changed(before, after, reason)`. The per-frame drain uses `RunState.drain_clock(seconds)`, which is silent (no signal, no ledger) and counts as `time_spent`.
- **Low time:** `Events.clock_low(threshold)` fires once when the drain crosses each of `collapse.clock.low_seconds` (30 s, 10 s) on the way down.

## 3. What the clock charges for — D-03

**Decision (PR 5): doors cost nothing; only time spent costs time.**

| Trigger | Effect | Data |
| --- | --- | --- |
| Time in a room | `−step × rate` every running frame | `collapse.clock.room_rates` |
| Door (first entry or revisit) | **0** | — |
| Room clear | `+5 s` (normal), `+10 s` (elite, challenge), `0` (boss) | `collapse.clock.gains.room_clear` |
| Wave clear (every wave but the room's last) | `+1 s` | `collapse.clock.gains.wave_clear` |
| Secret wall opened | `+8 s` | `collapse.clock.gains.secret_found` |
| Ratings on a room clear | `+0 / 1 / 2 / 3 / 5 s` by tier | `show.json rewards.room_clear_seconds` |
| Boss down | `+10 s + 2 s × (depth − 1)` | `bosses.json defaults.boss_down.clock_seconds` |
| **Per-floor cap (PR 8)** | clears, waves, secrets, ratings and perk triggers add up to at most 20 % of the floor's start ([§5](#5-gains-and-the-clock-ledger)) | `collapse.clock.earned_cap` |
| Items, skills (`grant_time` effect op) | e.g. Borrowed Time Pouch `+20 s`, Collapse Tick Shard `+10 s`, Sponsor Stopwatch `+10 s` (20 % on clear) | `effects.json` (`grant_time`, 1–60 s) |
| Shrine trade-offs | Borrowed Time `+30 s` for 30 % of current HP; Tithe half your credits for a full heal and `+10 s` | `prototype_rules.json shrine.*.seconds` |
| Drain plates (trap rooms) | `−8 s` after a 0.6 s telegraph, one-shot | `hazards.drain_plate.seconds` |
| Floor start | set to the floor's starting time ([§4](#4-starting-time--d-04)) | `collapse.clock.*` |

**Why doors are free** (the brief asked for a decision):

- *Real time already charges for exploring.* A side room costs the 20–45 s it takes to clear and cross. A door fee on top would charge twice for the same thing, and it would punish the player who is fast enough to make the detour cheap.
- *Free doors keep fleeing and backtracking honest.* Walking back to the guild hall, or retreating through a cleared room, costs only the walk. A per-door fee would make the floor map a cost puzzle again and bring back v1's soft-lock reasoning.
- *Readable previews.* Door labels now say what the room does to the clock, not what entering costs: `+5s` / `+10s` (PR 8; `+8s` / `+15s` in PR 5) for a fight still ahead (its clear bonus), `II` for paused rooms, `1/2` for a shrine, nothing otherwise. One currency, one rule.
- *Alternatives rejected:* a flat 2–3 s per first entry (a small invisible tax, noise next to 20 s rooms); keeping tick costs beside the clock (two currencies to read); charging revisits (punishes the map and the shop).

Transitions are never refused, as in v1. The exit resolves before any zero handling.

## 4. Starting time — D-04

Each floor starts with a fresh clock; leftover time never carries over.

```
expected(floor, depth) = Σ over the mandatory route, start excluded: pace(kind, depth) + transit_seconds
start(floor, depth)    = round_up_to(route_factor × expected + slack_seconds + slack_per_room × visible rooms, round_to)
                         capped at max_start_seconds
pace(kind, depth)      = base + per_depth × (depth − 1)            (ENCOUNTER_RULES §3.2, a typical player)
```

| Key (`collapse.clock`) | Default (PR 8) | Meaning |
| --- | --- | --- |
| `pace.normal` | `[18, 3.5]` | a normal room: 18 s on floor 1, +3.5 s per floor |
| `pace.elite`, `pace.challenge` | `[30, 4]` | about 1.6× a normal room |
| `pace.boss` | `[45, 3]` | the boss fight |
| `pace.exit` | `[0, 0]` | the exit is a door |
| `transit_seconds` | 4 | walking door to door through a room |
| `route_factor` | 1.08 | 8 % margin on the route |
| `slack_seconds` | 0 | a flat cushion (20 in PR 5) |
| `slack_per_room` | 0 | seconds per visible room (2 in PR 5) |
| `round_to` | 5 | starting times are multiples of 5 s |
| `max_start_seconds` | 600 | readability cap (10:00) |

The mandatory route is the cheapest start → boss → exit route by the generator's **route weights** ([§9](#9-generator-feasibility-route-weights)); on floors 1–6 it is always 3 normal rooms + boss + exit, because the spine is 5 rooms and every special room is kept off it.

| Depth | Route | Expected | **Start** | (m:ss) | PR 5 start |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | 3 normal + boss + exit | 119 s | **130 s** | 2:10 | 195 s |
| 2 | same | 132.5 s | **145 s** | 2:25 | 220 s |
| 3 | same | 146 s | **160 s** | 2:40 | 245 s |
| 4 | same | 159.5 s | **175 s** | 2:55 | 270 s |
| 5 | same | 173 s | **190 s** | 3:10 | 290 s |
| 6 | same | 186.5 s | **205 s** | 3:25 | 315 s |

Worked example, floor 1: expected = 3 × (18 + 4) + (45 + 4) + (0 + 4) = 119 s; 1.08 × 119 = 128.52 → **130 s**. The 60-seed sweep in `collapse_test` finds the same starting time for every seed of a depth (the route never varies on floors 1–6) and checks it grows with depth; `balance_test` keeps each depth inside a band.

**How the constants were derived (PR 8).** The pace is the competent bot's measured time per route room in full runs (fight plus collecting, [BALANCE.md](BALANCE.md)): about 22 s a room on floor 1 and 39 s on floor 6 including the walk, and 41–62 s per boss fight. With the slack removed, the start is about the time a good player needs for the mandatory route, and the margin comes from what the floor pays back: the capped gains (up to 20 % of the start) and the boss kill. A competent player therefore reaches the exit with about a third of the start left, or spends that margin on one or two side rooms; a slower player dips into grace now and then on floors 2–3.

**What that buys.** Side rooms are paid for with the margin a player earns on the floor, not with a cushion handed out at the start: a fast, stylish clear of the route leaves time for one or two optional rooms; a slow one does not. Paused rooms (start, guild hall, shop) are free to visit.

## 5. Gains and the clock ledger

`CollapseClock` grants the room and wave clear seconds (`Events.room_cleared`, `Events.wave_cleared` for every wave but the last) and the secret bonus (`Events.secret_revealed`). `ShowDirector` grants the ratings seconds on the same room clear (`reason` = `ratings`). Every grant is a ledger entry with its source: `room_clear`, `wave_clear`, `secret_found`, `ratings`, `item:<id>`, `skill:<id>`, `shrine`, `hazard:<id>`. Telemetry sums them into `time_earned`; the drain and losses go into `time_spent`.

**Per-floor cap (PR 8).** In PR 5 the competent bot earned back about as much as it spent, so the clock never mattered for a good player. Since PR 8, the gains whose reason is listed in `collapse.clock.earned_cap.reasons` (`room_clear`, `wave_clear`, `secret_found`, `ratings`, and every `perk:<id>`: the time that passive perks such as the Sponsor Stopwatch or Fireworks Finale grant on clears, crits and kills) add up to at most `earned_cap.ratio` (**0.2**) × the floor's starting time: 26 s on floor 1, 41 s on floor 6. `RunState.add_time` clips the gain that crosses the cap and refuses the rest; `floor_stats().time_capped` counts the refused seconds and the HUD message line says "The sponsors stop buying time on this floor." once. Never capped: the boss kill (`boss_down`, it pays for the walk to the exit), shrine trades (`shrine`, a price paid in HP or credits), used items (`item:<id>`, a consumable or an active spent on purpose), skills, and any gain while grace is running (a clear always stabilises). The cap resets with every floor.

## 6. Zero-clock outcome — D-05

Unchanged from v1 apart from the unit of the triggers. When the clock reaches 0 (the drain or a loss), and the crawler is not entering the exit:

1. **Grace starts:** `collapse.grace.seconds` (10 s). The clock widget becomes a red `COLLAPSE IN` countdown with a bar, the screen gets a dust vignette, and the announcer plays `grace_started`. The clock does not drain during grace.
2. **Doors unlock** in the current room even with hostiles alive (`CollapseClock.doors_unlocked()`, used by the D-07 door lock).
3. **Debris waves** in whichever room the crawler is in: a 14 px circle, 0.8 s telegraph, 2 flat damage (dodge i-frames avoid it), the first marker of each wave on the crawler. Wave table `collapse.grace.waves`: 1 marker every 1.5 s above 7 s left, 2 every 1.0 s above 3.5 s, 3 every 0.6 s below. Debris also hits enemies.
4. **Resolution:**
   - **Exit entered** (boss dead): the floor is cleared (`grace_outcome` `exit`).
   - **Any time gained** (a clear, a wave, an item, a shrine): grace ends, the floor is *stabilised* and the clock restarts from the gain. A second grace on the same floor lasts **5 s** (`repeat_seconds`); a third zero on the floor collapses at once (`max_per_floor` 2).
   - **Grace timer at 0:** hard collapse, the run ends `collapsed` (cause `collapse on floor N`).
   - **Death** during grace: `grace_outcome` `death`.
5. Every modal freezes the grace timer and the hazards, as it freezes the clock.

Signals: `grace_started(seconds)`, `grace_ended(stabilised)`, `hazard_spawned(data)`.

## 7. Time sources and sinks

| Source | Mechanism | Magnitude |
| --- | --- | --- |
| Normal / elite / challenge room clear | `gains.room_clear` | +5 / +10 / +10 s (capped per floor) |
| Wave clear (not the last) | `gains.wave_clear` | +1 s (capped) |
| Secret wall | `gains.secret_found` | +8 s (capped) |
| Ratings tier on a room clear | `show.json rewards.room_clear_seconds` | +0 / 1 / 2 / 3 / 5 s (capped) |
| Boss down | `bosses.json defaults.boss_down.clock_seconds` | +10 s + 2 s per floor below the first |
| `itm_time_pouch` (active) | `grant_time` on use, recharges after 3 rooms | +20 s |
| `itm_tick_shard` (consumable) | `grant_time` on use | +10 s |
| `itm_sponsor_stopwatch` (passive) | `grant_time` on room clear, 20 % (`perk:`, capped) | +10 s |
| Shrine: Borrowed Time / Tithe | one-time trade-off | +30 s / +10 s |
| Drain plate (sink) | telegraphed, one-shot | −8 s |
| `fx_panic_mode_haste` | condition `clock_below: 45` | (a haste, not time) |

Effect data uses the `grant_time` operation (whole seconds, 1–60) and the `clock_below` condition (seconds, 1–600); `content_db.gd` validates both.

## 8. HUD, door preview and map

- **Clock widget** (top strip, left of the minimap): `m:ss`; amber at ≤ `amber_seconds` (60 s), red at ≤ the first `low_seconds` (30 s), where the panel also pulses (faster under 10 s; steady with reduced flash). The label reads `COLLAPSE`, or `PAUSED` / `SLOWED` where the room's rate is 0 / below 1. Every gain or loss shows as a `+5s` / `−8s` float over the label row, the digits flash its colour, and gains in the same moment add up (`+5s` and `+2s` show as `+7s`). A new floor's starting time is not a gain.
- **Door preview:** `+5s` / `+10s` on doors to fights still ahead (their clear bonus), `II` for paused rooms, `1/2` for a shrine, `sealed` for the exit before the boss dies. Because a label reveals a room's kind (an elite's `+10s`), that is intended information, as v1's costs were.
- **Floor map (M):** the header shows the clock; the current room's doors show the same labels.
- **Pause menu:** `Collapse m:ss (paused)`.
- **Intermission:** clock left of the floor's starting time; **summary:** time spent / earned.

## 9. Generator feasibility (route weights)

The generator still needs a notion of "the cheapest mandatory route" to keep special rooms optional and the guild hall reachable. PR 5 keeps the PR 4 tick costs for that, renamed **route weights** (`collapse.route.weights`: default 2, start 0, boss 3, guild hall 0, exit 1, elite 3, trap 1, shrine 1, challenge 2, treasure 2, secret 0), and the PR 4 checks unchanged (`collapse.budget`: route budget = route + max(3, ⌈0.25 × visible rooms⌉), ≤ 70, guild path ≤ 50 % of it). They never touch the clock. Because the weights and checks did not change, every floor layout is identical to PR 4 (the determinism fixtures for the floor graph, geometry, obstacles and encounters are unchanged). `floor.route_budget` and `floor.mandatory_route` record the result.

The generator guarantees, for every seed: a start → boss → exit path; no elite, trap, shrine or challenge room on the cheapest route; the guild hall off the spine and reachable within half the route budget; the re-roll on failure (seed + k × 104729).

## 10. Anti-patterns and safeguards

| Anti-pattern | Safeguard |
| --- | --- |
| Beelining start → boss → exit | Side rooms hold most XP, loot and the guild hall; clears and ratings pay time back (up to the cap), so a fast player can afford one or two of them. |
| Exploring everything without tension | Every room costs its real time; the per-floor cap (PR 8) stops clears and ratings from paying for a full sweep; passive play earns no ratings seconds and drains the meter three times faster. |
| Hiding and kiting to stay safe | The clock keeps running; the ratings meter decays ×3 while passive (no attack for 2 s while still, or far from every enemy). |
| Losing time to menus or reading | Every modal freezes the clock; safe rooms pause it. |
| Unknowable punishment | Drain plates are telegraphed; door labels are exact; low-time warnings at 30 s and 10 s. |
| Unwinnable seed | The starting time is derived from the route and the measured pace; tests sweep it per depth. |
| Grace farming | Second grace 5 s, third zero is an instant collapse. |

## 11. Telemetry and tuning targets

Per floor (`RunState.floor_stats`): `budget` (starting seconds), `clock_left`, `time_spent`, `time_earned`, `grace_triggered`, `grace_outcome`, `grace_time_used`, plus the show record (peak tier, best combo, ratings per room). The per-run report (`user://telemetry/`) carries the `clock_ledger`.

**Targets (PR 8, [BALANCE.md](BALANCE.md)):** the competent bot (full runs, up to two side rooms a floor while the clock allows) leaves the exit with about **25–40 %** of the start; a slower bot dips into grace now and then on floors 2–3; collapses stay rare for the competent bot. The bot sweep and its results are in [BALANCE.md §4](BALANCE.md#4-results-before-and-after); the PR 5 measurement below is kept as history (the clock then started at 195–315 s with uncapped gains).

**Measured (PR 5, historical; `tools/room_pace.gd --floors`, 6 seeds per depth, the bot walks the mandatory route only and fights every room with the clock and the show running; HP is topped up):**

| Bot | Depth | Start | Clock left at exit, mean / min | Collapsed | Graces | Bot died | Mean peak tier | Earned per floor | Room time (clear) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| competent | 1 | 195 s | **189.0 / 176.2 s** | 0/6 | 0 | 0 | 4.0 (LEGENDARY) | 60.8 s | 8–18 s |
| competent | 2 | 220 s | **202.8 / 187.5 s** | 0/6 | 0 | 0 | 3.8 | 60.8 s | 10–27 s |
| competent | 3 | 245 s | **186.1 / 169.1 s** | 0/6 | 0 | 1 | 2.7 | 44.7 s | 12–35 s |
| passive | 1 | 195 s | **52.1 / 36.1 s** | 0/6 | 0 | 0 | 0.7 | 33.7 s | 17–84 s |
| passive | 2 | 220 s | **61.8 / 31.5 s** | 0/6 | 0 | 0 | 0.8 | 34.3 s | 22–72 s |
| passive | 3 | 245 s | **16.1 / 0.0 s** | 2/6 | 2 | 1 | 1.5 | 22.0 s | 37–120 s |

`godot --headless --path game --script ../tools/room_pace.gd -- --floors --seeds 6 --depths 1-3 [--passive]` (seeds 977 × 1…6; `PACE_DEBUG=1` prints each seed's room times). "Bot died": the bot's HP is topped up once per frame, so a burst bigger than its max HP can still kill it; those floors are left out of the clock means. On depth 3 one passive seed also got *stuck* (a room hit the 120 s cap with an enemy it could not reach, so the doors stayed shut) and is left out too.

The competent bot clears a route room in 8–35 s and earns back about as much as it spends (room and wave clears plus 7–10 s of ratings per clear at MUST-SEE and LEGENDARY), so it reaches the exit with 170–215 s left: that is the time a player has for side rooms, two to five of them. The passive bot (it hangs back at 180–260 px and only shoots 0.8 s of every 2.4 s, which is also what the meter calls passive) sits at DEAD AIR to WATCHABLE, earns a third of the competent bot's time, finishes floors 1–2 with 30–90 s and starts collapsing on floor 3, as intended. The route pace in §4 (22 s a room on floor 1) is slower than the competent bot on purpose: it stands for a typical player who also dodges, loots and reads. Real players explore, so their clock at the exit will be well below the bot's; the 20–60 s target is checked against telemetry in PR 8.

## 12. History: tick clock v0 and v1

- **v0 (single-floor prototype):** integer ticks charged on first entry, refused transitions when short, an immediate collapse at 0 (a soft-lock when every door cost too much, and a "collapsed" report on a last-tick exit).
- **v1 (Waves 2A and 2E, re-derived in PR 4):** ticks charged on first entry (normal 2, boss 3, elite 3, trap 1, shrine 1, exit 1; guild hall +3 on entry), never refused, clamped at 0, the D-05 grace period; budget = cheapest route + max(3, ⌈0.25 × rooms⌉) = 13–14 ticks on floors 1–6. Items granted 1–2 ticks, the shrine +3 / +1, drain plates −1.
- **v2 (PR 5, this document):** real time in seconds; doors free; route weights kept for the generator only. Every v1 tick source was converted: `grant_ticks` → `grant_time` (×10 s), `ticks_below` → `clock_below` (seconds), `Events.ticks_changed` → `clock_changed`, `RunState.ticks` / `tick_ledger` / `add_ticks` → `clock` / `clock_ledger` / `add_time`, telemetry `ticks_spent` / `ticks_granted` → `time_spent` / `time_earned`.

## 13. Open questions

1. ~~Should a cap limit time earned per floor?~~ **Resolved (PR 8):** yes, 20 % of the start for clears, waves, secrets, ratings and perk triggers (§5); the bot earned back as much as it spent without one.
2. Should difficulty modes scale `route_factor` / `slack_seconds` / `earned_cap.ratio` (for example Relaxed 1.3 / 20 s / 0.3, Standard 1.08 / 0 / 0.2)? Default: not yet; decide after the first playtests ([PLAYTEST.md](../PLAYTEST.md)).
3. ~~Should the boss clear give time?~~ **Resolved (PR 7, PR 8):** the boss kill pays `boss_down.clock_seconds` (10 s + 2 s per floor since PR 8), never capped; the room clear itself still gives 0.
4. Should leftover time convert to something at the intermission (XP, credits)? Default: no; the ratings bonus already rewards a strong floor.

## 14. Clock modes: real time and per room

**Why.** The first playtest feedback on v0.2.0 (Jerred) was that the real-time clock "really forces you to sprint to the finish without any exploring". He asked for a toggle between the current timing and "a version where moving to a new room takes time off the counter". Both now exist as the **Floor clock** setting.

| | **Real time** (`realtime`, default) | **Per room** (`per_room`) |
| --- | --- | --- |
| What costs time | every running frame (§2), × the room rate | each **door move**; time in a room is free |
| Door | free | `transit_seconds` (10 s); a visited room `revisit_ratio` × that (1.0); **the exit 0** |
| Room rates (start, guild hall, shrine) | 0 / 0 / 0.5 | do not apply |
| Starting time | route pace (§4) | route moves + an exploration allowance (below) |
| Gains, earned cap (§5) | yes | the same, unchanged |
| Hitting 0 | grace (§6) | the same grace, in real time; **moves during grace are free** |
| Low-time warnings | the drain crosses 30 s / 10 s | a move (or any loss) crosses 30 s / 10 s |

**The setting.** `clock_mode` in `user://settings.cfg` (`Settings.CLOCK_MODES`, validated; anything else loads as `realtime`). The settings page (title screen and pause menu) shows it as **Floor clock: Real time / Per room** with a one-line hint for each ("Drains while you play." / "Only door moves cost time."). **A change applies at the next run start**: `Game.start_run` reads the setting once and `RunState.start_run(seed, mode)` stores it in `RunState.clock_mode`, so it cannot be flipped mid-floor (from the pause menu the hint adds "From the next run."). `Game.start_run(seed, mode)` takes an explicit mode for tests and the bot.

**Per-room rules** (data `collapse.clock.per_room`, defaults in `CollapsePolicy.CLOCK_DEFAULTS`, pure functions in `collapse_policy.gd`; every number is **untuned, set by playtesting**, see the knobs below):

- `CollapseClock.update` skips the drain (`RunState.clock_rate` 0) but still runs the grace countdown.
- `Game._enter_neighbor` charges `CollapsePolicy.move_cost(kind, revisit)` through `RunState.add_time(−cost, "transition")`, so the ledger, telemetry (`time_spent`, the floor's `transit_time`), the HUD and `Events.clock_changed` all see it. A move is never refused; a move that reaches 0 starts the normal grace (10 s, then 5 s, a third zero collapses). During grace every move is free. The exit always resolves first.
- `CollapseClock` fires `Events.clock_low` when a move (or any other loss) crosses a `low_seconds` threshold, since there is no drain to do it.
- `move_cost(kind, revisit)` = `by_kind[kind]` (else `transit_seconds`) × (`revisit_ratio` if the room was visited). `by_kind` defaults to `{"exit": 0}`.

**Starting time** (`CollapsePolicy.per_room_start_seconds`; the depth does not enter, bigger floors get more time):

```
route   = Σ move_cost(kind) over the mandatory route, start excluded          (3 normal + boss + exit = 40 s)
explore = explore_ratio × backtrack_factor × Σ move_cost(kind) over the rooms off the route (hidden secret rooms excluded)
start   = round_up_to(route + explore + slack_seconds, round_to), capped at max_start_seconds
```

**Knobs — untuned, set by playtesting.** Every per-room number lives in `game/data/prototype_rules.json` under `collapse.clock.per_room`, each with a `_doc_<key>` line saying what it does; edit them there (the code defaults only apply when a key is missing). The defaults are a sensible starting point, not a measured balance; the owner tunes them from playtests.

| Key (`collapse.clock.per_room`) | Default | Meaning |
| --- | --- | --- |
| `transit_seconds` | 10 | one door move into a new room |
| `by_kind` | `{"exit": 0}` | per destination kind; the exit is free |
| `revisit_ratio` | 1.0 | a move into a visited room costs this × the cost |
| `explore_ratio` | 1.0 | share of the off-route rooms the allowance pays for |
| `backtrack_factor` | 2 | each off-route room is paid twice: in and back out |
| `slack_seconds` | 10 | a flat cushion |
| `round_to` | 5 | starting times are multiples of 5 s |
| `max_start_seconds` | 600 | readability cap |

With the starting values (every seed of a depth has the same room count and route length, so the start only varies with depth):

| Depth | Rooms (visible) | Route | Off-route allowance | **Start** | Real-time start |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 11 | 40 s | 5 × 20 = 100 s | **150 s** | 130 s |
| 2–3 | 12 | 40 s | 6 × 20 = 120 s | **170 s** | 145 / 160 s |
| 4–5 | 13 | 40 s | 7 × 20 = 140 s | **190 s** | 175 / 190 s |
| 6 | 14 | 40 s | 8 × 20 = 160 s | **210 s** | 205 s |

Worked example, floor 1 of seed 424242: route 3 × 10 + 10 (boss) + 0 (exit) = 40 s; 5 rooms off the route × 10 s × 1.0 × 2 = 100 s; + 10 s = **150 s** (`clock_mode_test`).

**Intent for tuning.** A player who explores most of a floor should feel the pressure but usually fit; one who explores everything and backtracks a lot should run out. Knobs to reach for first: `transit_seconds` (the price of every door), `explore_ratio` (how much exploring the start pays for), `revisit_ratio` (how much backtracking hurts) and `slack_seconds`.

**What else changes in per-room mode:**

- **HUD:** the clock's label row reads `DOOR -10s` instead of `COLLAPSE` / `PAUSED` / `SLOWED`; every move shows its `−10s` float (the same float as gains, in red) and a `−10s` pop over the crawler; under 30 s the panel turns red but holds steady instead of pulsing, since nothing drains until the next door.
- **Door labels** (room and floor map) lead with the move's cost: `-10s +5s` (cost, then the clear bonus of a fight still ahead), `-10s` for a cleared or fightless room, nothing for the exit or during grace. The floor map header adds `(-10s per door)`. Paused / slowed labels (`II`, `1/2`) do not appear.
- **Pause menu:** `Collapse m:ss (per room)`.
- **Announcer:** lines may carry `"clock_mode"`; such a line only plays in runs of that mode (`AnnouncerLines.fits_clock_mode`). The three real-time lines that would lie ("the clock runs whether you do or not", "the clock is running…", "the clock stops" at the guild hall) are tagged `realtime`, and one per-room line each replaces them.
- **Unchanged, and still true:** sponsor `speed_clear` challenges and the speed ratings measure real seconds in a room, which is a style test, not the clock; ratings, secrets, perks, items, shrines and the boss bonus still buy time (with the same earned cap); drain plates still cost 8 s; `photo_finish` still means a floor cleared with ≤ 10 s left.
- **Data:** `RunState.summary()`, every floor record and the telemetry report carry `clock_mode`; the floor record adds `transit_time`; the summary screen shows the mode ("… · per room clock") and **Copy run report** includes `clock_mode` and per-floor `transit_time`.

**Open questions.** Should revisits be cheaper (a `revisit_ratio` of 0.5 makes backtracking to the guild hall or shop less punishing)? Should some kinds cost less (`by_kind`, for example a cheap guild hall)? Decide from playtest reports, which name the mode.

