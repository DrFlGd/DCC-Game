# Balance — targets, the bot, results

- **Status:** v0.2.0 (gameplay rework PR 8). Tuned with an auto-play bot, not yet with people; the first human playtest follows the [playtest script](../PLAYTEST.md).
- **Last updated:** 2026-11-29
- **Related:** [Collapse system](COLLAPSE_SYSTEM.md) (the clock) · [Encounter rules](ENCOUNTER_RULES.md) (room budgets, boss pace) · [Enemy tiers](ENEMY_TIERS.md) (enemy and boss numbers) · [Combat and RPG](COMBAT_AND_RPG.md) (perks) · [Ratings and sponsors](RATINGS_AND_SPONSORS.md)

PR 8 is the balance pass of the gameplay rework. The game's numbers were set PR by PR with a bot that never dodged and had its HP topped up after every room. This pass taught the bot to dodge-roll, to level up from real XP and to play whole runs from floor 1 to floor 6, then tuned the clock, the bosses and the encounter budgets against what that bot measured. A balance-guard test keeps later data edits inside the measured bands.

## 1. Targets

| Area | Target | Met? (§4) |
| --- | --- | --- |
| **Runs** | A competent player usually wins (at least 9 runs in 12, never lost on floors 1–2); an average player wins about a third of the time (3–5 in 12) and rarely loses on floor 1; losses spread over the floors. | **Yes:** competent 9 / 12 with no loss before floor 5; average 5 / 12 with one floor 1 loss, the rest on floors 3–5. |
| **Bosses** | A competent dodger finishes a boss with **30–60 % HP**; a player who never dodges usually dies on floors 2–4, not floor 1. | **Partly.** With full HP at the door the competent bot loses 30–45 % of its HP to a boss with greedy perks (26–60 % with stat cards only, §4.2), so it ends with 55–70 %, a little above the band; in full runs, after the touch-up, it leaves floors 1–4 with 67–83 %. The bot that never rolls takes 50–94 % of its HP per boss and loses on floors 3–6 (one on floor 1), but the touch-up and its levels carry it further than intended: 4 wins in 12. |
| **Clock** | A competent player reaches the exit with **25–40 %** of the floor's start left; a slower player hits grace now and then on floors 2–3; earned time is capped per floor; every constant documented. | **Mostly.** The competent bot leaves with 37–52 % (it rarely spends the margin on side rooms) and goes into grace 4 times in 69 floors; the average bot leaves with 32–56 %, goes into grace on floors 3–5, and runs out of time in 4 runs of 12. |
| **Rooms** | A normal room takes about **15–25 s on floor 1**, rising to **25–35 s on floor 6**, for the competent bot. | **Yes:** 17.7 s on floor 1 rising to 32.7 s on floor 6 (average bot 21.7 → 41.0 s). |
| **Perks** | Perks shape a run but do not trivialise it: greedy picks beat random picks by a margin, not by a different game; perk time cannot bypass the clock. | **Yes:** greedy 9 / 12, random 8 / 12; perk time is capped with the rest (§2.1). |

"Competent" and "average" are bot profiles (§3), not people. The bot is steadier than most first-time players, so a human should land at or below the average bot on a first run; the [playtest script](../PLAYTEST.md) is how that gets checked.

## 2. What changed

The values live in data; the code defaults follow them (`collapse_policy.gd CLOCK_DEFAULTS`).

### 2.1 The clock ([COLLAPSE_SYSTEM §4](COLLAPSE_SYSTEM.md#4-starting-time--d-04))

| Constant | Before (PR 7) | After (PR 8) | Where |
| --- | --- | --- | --- |
| Pace per normal room | 22 + 4 × (depth − 1) s | **18 + 3.5 × (depth − 1) s** | `prototype_rules.json collapse.clock.pace` |
| Pace per elite / challenge room | 33 + 6 × (depth − 1) s | **30 + 4 × (depth − 1) s** | same |
| Pace per boss | 45 + 8 × (depth − 1) s | **45 + 3 × (depth − 1) s** | same |
| Route factor | 1.15 | **1.08** | `route_factor` |
| Slack | 20 s + 2 s per visible room | **0** | `slack_seconds`, `slack_per_room` |
| **Start, floors 1–6** | 195 / 220 / 245 / 270 / 290 / 315 s | **130 / 145 / 160 / 175 / 190 / 205 s** | (formula) |
| Room clear: normal / elite / challenge | +8 / +15 / +15 s | **+5 / +10 / +10 s** | `gains.room_clear` |
| Wave clear / secret | +2 / +10 s | **+1 / +8 s** | `gains.wave_clear`, `gains.secret_found` |
| Ratings tier on a clear (Dead Air → Legendary) | +0 / 2 / 4 / 7 / 10 s | **+0 / 1 / 2 / 3 / 5 s** | `show.json rewards.room_clear_seconds` |
| Boss down | +20 s + 5 s per floor | **+10 s + 2 s per floor** | `bosses.json defaults.boss_down.clock_seconds` |
| **Earned-time cap** | none | **20 % of the floor's start** | `collapse.clock.earned_cap` |

**Why.** The competent bot finished floors with 84–100 % of the clock left: the start was the route time *plus* a 20 s + 2 s/room slack *plus* a 15 % margin, and every room paid back 8–25 s more. The clock never mattered. The new start is about the competent bot's own time for the mandatory route (its measured pace, §4: about 22 s a room on floor 1 rising to 39 s on floor 6 including the walk, and 41–62 s per boss), and the margin comes from what the floor pays back.

**The earned-time cap** (`RunState.add_time`): per floor, the gains whose reason is listed in `earned_cap.reasons` — room clears, wave clears, secrets, ratings rewards and every `perk:` reason — buy back at most `ratio` × the floor's start (26 s on floor 1, 41 s on floor 6). Past the cap the System says once "The sponsors stop buying time on this floor." and the refused seconds are recorded as `time_capped` in the floor stats. The boss kill, shrines, used items (`item:`), skills (`skill:`) and anything gained during grace are never capped: they are one-off or cost something.

Before PR 8, `grant_time` effects from passive perks and synergies (Sponsor Stopwatch, Overtime Clause, Fireworks Finale) were logged as plain item time. With greedy picks they added about 40 s a floor by floor 5, more than the whole cap. They are now tagged `perk:<id>` and share the cap; consumables and actives are `item:<id>`, skills `skill:<id>` (`effect_runner.gd`).

### 2.2 Bosses ([ENEMY_TIERS §7](ENEMY_TIERS.md), [ENCOUNTER_RULES §3.3](ENCOUNTER_RULES.md#33-bosses-elites-and-mini-bosses-pr-7))

| Boss | Before (PR 7) | After (PR 8) |
| --- | --- | --- |
| Armored Brute (floors 1–2) | 650 HP, STR 18, d6 swipes, charges and slams, pause 0.9–1.4 s | **520 HP, STR 12, d4** swipes, charges and slams, **pause 1.2–1.7 s** |
| Sump Warden (floors 3–4) | 720 HP, DEX 12, pause 0.8–1.2 s, d4–d8 bullets | 720 HP, **DEX 16, pause 0.4–0.7 s**, d8–d10 bullets, faster and denser rings, fans and spirals, harder hazards |
| Grand Marquee (floors 5–6) | 820 HP, DEX 14, d6–d8 bullets | **880 HP, DEX 16**, d8–d12 bullets, faster patterns, spotlights and pyro lines 7–8 damage |
| **Rematch** (second floor of each pair) | the same boss again | Brute **×1.1 HP, +1 damage**; Warden **×1.15 HP, +2 damage, pauses ×0.8**; Marquee **×1.15 HP, +1 damage, pauses ×0.8** |
| **Pre-show touch-up** | none | the first walk into a boss room heals **60 % of the missing HP** (`bosses.json defaults.touch_up_ratio`) |

**Why.** Two problems pulled in opposite directions. With a dodging bot the Warden and the Marquee were far too gentle: the competent bot left them with 83–97 % of its HP (§4, "before"), so they got faster, denser, harder-hitting patterns. The first pass at that (Warden 800 HP, Marquee 950 HP and DEX 17, the Brute at 650 HP and STR 16) overshot: the competent bot cleared 6 runs in 12 and every one of its deaths was a boss, and the average bot died to the Brute in 4 runs of 12 (§4.3). The second pass:

- made the **Brute** the gentle first boss. Crawlers meet it at level 2 with about 20 HP, and a player who has not learned the roll yet should usually live through it: shorter (520 HP), lighter (STR 12, d4) and slower (longer pauses). The floor 2 rematch adds a little HP and +1 damage.
- brought the **Warden** back to its PR 7 720 HP (shorter fights, so less time for the clock to run out mid-fight) and eased the **Marquee** to 880 HP, DEX 16 and +1 damage on the rematch, keeping their new patterns.
- added the **pre-show touch-up**. A boss fight started from whatever HP the last room left, and the bots often arrived at 35–55 %: deaths then came from the room before as much as from the boss. Healing part of the missing HP at the door makes the fight itself the test. It only fires on the first walk-in, so leaving and coming back heals nothing.

The rematch is `encounters.boss_pool` data: a pool entry for one depth carries `rematch: {hp_mult, damage_add, pause_mult}`; `EnemySystem.pick_boss` returns it, the spawn applies it (`apply_rematch`) and the brain scales its pauses by the foe's `pause_mult`.

### 2.3 Rooms ([ENCOUNTER_RULES §3.2](ENCOUNTER_RULES.md#32-target-room-durations-pr-4-retuned-in-pr-8))

| Constant | Before | After |
| --- | --- | --- |
| Threat budget per depth (`encounters.budget.per_depth`) | +5 | **+6** |
| Band I HP: rat scavenger / spitting rat / hulking rat | 16 / 12 / 38 | **22 / 16 / 44** |
| Band II HP: shellback charger / spore puffer / nest mother | 32 / 26 / 36 | **36 / 28 / 40** |

**Why.** Floor 1 rooms fell in about 15 s and deeper rooms barely grew, because the crawler's damage grows with its level and perks faster than the budget grew. Band III+ enemies were left alone; elites and mini-bosses already carry the late-floor pressure.

### 2.4 Fixes found by the bot

- **Damage over time re-applied itself.** A poison or burn tick carried its status in the damage context, so every tick added a stack and refreshed the duration: one spore cloud or bite stacked to five and never wore off. Many of the bot's deaths on floors 3–4 before PR 8 came from it. Fixed in `combat.gd`; `items_combat_test` guards it. *The "before" numbers in §4 include this bug*, so part of the before/after difference on floors 3–4 is the fix, not the tuning.
- **Skull piles.** Normal rooms placed 40 static obstacles, 63 % of them skull piles. Now 32, half of them skull piles (`room_contents.gd`, `prototype_rules.json obstacle_count`): about 16 piles instead of 25, the same barrels and crates.

## 3. Method

### 3.1 The bot

[`tools/room_pace.gd`](../../tools/room_pace.gd) runs the real game code headless at a fixed 1/60 s step: combat, waves, bosses, the clock, the ratings meter and level-ups. It aims at the nearest awake enemy with an aim error, re-picks its target now and then, sidesteps wind-ups, swings at close range, keeps a preferred distance and walks the grid when an obstacle blocks the shot. It steps out of telegraphed boss shapes, ground hazards and incoming bullets.

**New in PR 8: the dodge roll.** Every frame the bot predicts what would hit it within its reaction time plus 0.25 s: enemy bullets on a collision course, wind-ups and dashes, hazard and debris telegraphs about to land, boss swipes, slams, charges, beams and shockwave rings outside their gap. It notices a threat with probability `dodge_skill` (a missed read blinds it for 0.45 s) and rolls no sooner than its reaction time, timed to the impact with a random error, toward the safest open landing spot. Stamina, the cooldown and the recovery are the game's own.

| Profile | Reaction | Aim error | Dodge skill | Roll timing error | Avoid | Plays like |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| **competent** | 0.2 s | ±9° | 0.8 | 0.05 s | 0.85 | a player who knows the game |
| **average** | 0.3 s | ±14° | 0.6 | 0.08 s | 0.7 | a newer player: misses more, rolls late or not at all |
| **passive** | 0.3 s | ±12° | 0.5 | 0.07 s | 0.7 | hangs back at 180–260 px and shoots 0.8 s of every 2.4 s |

`--no-dodge` turns the roll off (the PR 7 bot).

### 3.2 Modes

- **Full runs** (`--run`, new): floors 1–6 end to end, nothing topped up. XP and level-ups with real cards (`--perks greedy` takes the synergy-completing or rarest card, `random` any card), the intermission heal, the guild hall when hurt, health orbs and pickups, and up to `--explore 2` optional combat rooms per floor while the clock allows (counting what the cap still lets the floor earn). The clock, grace and ratings run live. This is the main measurement.
- **Floors** (`--floors`): the mandatory route of one floor on the clock, HP topped up, the crawler levelled to the typical level for that depth.
- **Rooms** (`--kind normal|elite|challenge|boss`): three rooms of a kind per floor, HP topped up; clear times, and for bosses hits and damage taken.

Seeds are 977 × 1..12. Each seed resets the bot's own random generator, so seeds are independent and a single seed replays (`--first K --seeds 1`).

### 3.3 The sweep

[`tools/balance_sweep.sh`](../../tools/balance_sweep.sh) runs 14 probes (11 with `--quick`) and writes a log and a JSON file per probe to `captures/balance/`:

| Probe | Mode | Profile | Perks |
| --- | --- | --- | --- |
| `run-competent`, `run-average`, `run-passive` | full runs | each profile | greedy |
| `run-competent-nododge` | full runs | competent, no roll | greedy |
| `run-competent-random` | full runs | competent | random |
| `floors-competent`, `floors-average`, `floors-passive` | floors | each profile | greedy |
| `rooms-competent`, `rooms-average` | normal rooms | competent, average | greedy |
| `boss-none`, `boss-greedy`, `boss-nododge`, `boss-average` | boss rooms | competent (average) | none / greedy |

"Before" is the PR 7 merge (`715b905`) with the PR 8 bot copied in, so both columns use the same bot.

## 4. Results before and after

All numbers are means over 12 seeds; "before" is PR 7 (with the damage-over-time bug, §2.4), "after" is v0.2.0.

"HP at boss in" is the HP on walking into the boss room, before the pre-show touch-up; "out" is the HP when the boss falls. "Clock left" is at the exit, over the floors the bot cleared. A loss "in a boss room" includes running out of time there. Logs and JSON: `captures/balance/before/`, `captures/balance/after/` (git-ignored; re-run with §7).

### 4.1 Full runs

| Probe | Version | Cleared | Losses by floor 1 / 2 / 3 / 4 / 5 / 6 | Of the losses: in a boss room / collapsed |
| --- | --- | ---: | --- | --- |
| competent | before | **2 / 12** | 1 / 0 / 4 / 3 / 2 / 0 | 2 / 0 |
| competent | after | **9 / 12** | 0 / 0 / 0 / 0 / 3 / 0 | 3 / 2 |
| average | before | **0 / 12** | 2 / 0 / 5 / 2 / 1 / 2 | 4 / 0 |
| average | after | **5 / 12** | 1 / 0 / 1 / 4 / 1 / 0 | 6 / 4 |
| passive | before | **0 / 12** | 12 / 0 / 0 / 0 / 0 / 0 | 2 / 0 |
| passive | after | **0 / 12** | 12 / 0 / 0 / 0 / 0 / 0 | 0 / 1 |
| competent, no roll | before | **1 / 12** | 3 / 0 / 5 / 2 / 1 / 0 | 3 / 0 |
| competent, no roll | after | **4 / 12** | 1 / 0 / 1 / 1 / 2 / 3 | 7 / 1 |
| competent, random perks | before | **1 / 12** | 0 / 0 / 5 / 0 / 1 / 5 | 1 / 0 |
| competent, random perks | after | **8 / 12** | 0 / 0 / 2 / 1 / 1 / 0 | 4 / 1 |

**Competent** (`run-competent`; before starts 195–315 s, after 130–205 s):

| Depth | Before: reached / cleared | Before: clock left | Before: HP at boss in → out | After: reached / cleared | After: start | After: clock left (min) | After: graces | After: HP at boss in → out | After: boss fight | After: floor time | After: side rooms |
| ---: | ---: | ---: | --- | ---: | ---: | --- | ---: | --- | ---: | ---: | ---: |
| 1 | 12 / 11 | 91 % | 98 % → 62 % | 12 / 12 | 130 s | **49 %** (42 s) | 0 | 86 % → **83 %** | 36 s | 107 s | 0.0 |
| 2 | 11 / 11 | 100 % | 88 % → 76 % | 12 / 12 | 145 s | **48 %** (18 s) | 0 | 90 % → **81 %** | 35 s | 126 s | 0.0 |
| 3 | 11 / 7 | 95 % | 89 % → 83 % | 12 / 12 | 160 s | **37 %** (4 s) | 2 | 92 % → **67 %** | 50 s | 157 s | 0.6 |
| 4 | 7 / 4 | 92 % | 100 % → 97 % | 12 / 12 | 175 s | **45 %** (22 s) | 0 | 89 % → **76 %** | 48 s | 159 s | 0.5 |
| 5 | 4 / 2 | 84 % | 99 % → 57 % | 12 / 9 | 190 s | **52 %** (37 s) | 2 | 89 % → **70 %** | 42 s | 160 s | 0.7 |
| 6 | 2 / 2 | 87 % | 100 % → 73 % | 9 / 9 | 205 s | **44 %** (32 s) | 0 | 90 % → **58 %** | 58 s | 190 s | 1.2 |

**Average** (`run-average`; before starts 195–315 s, after 130–205 s):

| Depth | Before: reached / cleared | Before: clock left | Before: HP at boss in → out | After: reached / cleared | After: start | After: clock left (min) | After: graces | After: HP at boss in → out | After: boss fight | After: floor time | After: side rooms |
| ---: | ---: | ---: | --- | ---: | ---: | --- | ---: | --- | ---: | ---: | ---: |
| 1 | 12 / 10 | 80 % | 89 % → 53 % | 12 / 11 | 130 s | **35 %** (17 s) | 0 | 76 % → **71 %** | 42 s | 125 s | 0.0 |
| 2 | 10 / 10 | 86 % | 90 % → 61 % | 11 / 11 | 145 s | **39 %** (17 s) | 0 | 78 % → **71 %** | 41 s | 141 s | 0.0 |
| 3 | 10 / 5 | 84 % | 92 % → 87 % | 11 / 10 | 160 s | **32 %** (22 s) | 1 | 78 % → **58 %** | 54 s | 166 s | 0.2 |
| 4 | 5 / 3 | 79 % | 85 % → 88 % | 10 / 6 | 175 s | **44 %** (9 s) | 3 | 69 % → **65 %** | 51 s | 160 s | 0.1 |
| 5 | 3 / 2 | 62 % | 93 % → 61 % | 6 / 5 | 190 s | **35 %** (18 s) | 1 | 74 % → **72 %** | 54 s | 189 s | 0.3 |
| 6 | 2 / 0 | – | – | 5 / 5 | 205 s | **56 %** (80 s) | 0 | 86 % → **70 %** | 49 s | 164 s | 0.8 |

**Competent, no roll** (`run-competent-nododge`; before starts 195–315 s, after 130–205 s):

| Depth | Before: reached / cleared | Before: clock left | Before: HP at boss in → out | After: reached / cleared | After: start | After: clock left (min) | After: graces | After: HP at boss in → out | After: boss fight | After: floor time | After: side rooms |
| ---: | ---: | ---: | --- | ---: | ---: | --- | ---: | --- | ---: | ---: | ---: |
| 1 | 12 / 9 | 97 % | 93 % → 50 % | 12 / 11 | 130 s | **49 %** (42 s) | 0 | 92 % → **69 %** | 36 s | 106 s | 0.0 |
| 2 | 9 / 9 | 101 % | 95 % → 62 % | 11 / 11 | 145 s | **50 %** (48 s) | 0 | 69 % → **61 %** | 37 s | 122 s | 0.0 |
| 3 | 9 / 4 | 102 % | 93 % → 73 % | 11 / 10 | 160 s | **46 %** (14 s) | 1 | 82 % → **50 %** | 46 s | 149 s | 0.6 |
| 4 | 4 / 2 | 107 % | 98 % → 85 % | 10 / 9 | 175 s | **47 %** (26 s) | 0 | 80 % → **53 %** | 46 s | 155 s | 0.7 |
| 5 | 2 / 1 | 109 % | 100 % → 90 % | 9 / 7 | 190 s | **43 %** (23 s) | 0 | 81 % → **42 %** | 45 s | 172 s | 0.6 |
| 6 | 1 / 1 | 115 % | 100 % → 50 % | 7 / 4 | 205 s | **52 %** (79 s) | 0 | 86 % → **47 %** | 49 s | 180 s | 1.0 |

### 4.2 Floors, rooms and bosses (HP topped up, typical level)

Clock left at the exit of the mandatory route (`--floors`), mean / start:

| Probe | Version | F1 | F2 | F3 | F4 | F5 | F6 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| competent | before | 185 / 195 s (95 %) | 213 / 220 s (97 %) | 206 / 245 s (84 %) | 262 / 270 s (97 %) | 274 / 290 s (95 %) | 276 / 315 s (88 %) |
| competent | after | 66 / 130 s (51 %) | 69 / 145 s (48 %) | 53 / 160 s (33 %) | 88 / 175 s (50 %) | 103 / 190 s (54 %) | 102 / 205 s (50 %) |
| average | before | 166 / 195 s (85 %) | 192 / 220 s (87 %) | 179 / 245 s (73 %) | 229 / 270 s (85 %) | 241 / 290 s (83 %) | 239 / 315 s (76 %) |
| average | after | 51 / 130 s (39 %) | 59 / 145 s (40 %) | 19 / 160 s (12 %), 5 coll. | 52 / 175 s (30 %), 2 coll. | 76 / 190 s (40 %), 1 coll. | 70 / 205 s (34 %), 1 coll. |
| passive | before | 0 / 195 s (0 %), 10 coll. | 7 / 220 s (3 %), 7 coll. | 0 / 245 s (0 %), 7 coll. | 0 / 270 s (0 %), 7 coll. | 0 / 290 s (0 %), 2 coll. | 0 / 315 s (0 %) |
| passive | after | 0 / 130 s (0 %), 11 coll. | 0 / 145 s (0 %), 11 coll. | 0 / 160 s (0 %), 8 coll. | 0 / 175 s (0 %), 9 coll. | 0 / 190 s (0 %), 7 coll. | 0 / 205 s (0 %), 2 coll. |

Seconds to clear a normal room (`--kind normal`), mean (p90):

| Probe | Version | F1 | F2 | F3 | F4 | F5 | F6 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| competent | before | 15.0 s (23) | 18.1 s (26) | 23.6 s (34) | 22.2 s (31) | 28.0 s (41) | 30.0 s (43) |
| competent | after | 17.7 s (25) | 21.7 s (30) | 27.9 s (37) | 27.4 s (37) | 29.1 s (43) | 32.7 s (47) |
| average | before | 18.9 s (27) | 22.5 s (31) | 30.9 s (47) | 25.5 s (35) | 35.3 s (56) | 38.1 s (58) |
| average | after | 21.7 s (33) | 25.9 s (36) | 33.4 s (53) | 32.2 s (48) | 35.5 s (48) | 41.0 s (62) |

Boss fights (`--kind boss`, full HP at the door): seconds, and damage taken as a share of max HP:

| Probe | Version | F1 | F2 | F3 | F4 | F5 | F6 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| competent, stat cards only | before | 37 s, 54 % | 40 s, 35 % | 51 s, 20 % | 52 s, 16 % | 54 s, 34 % | 47 s, 28 % |
| competent, stat cards only | after | 32 s, 36 % | 36 s, 26 % | 55 s, 39 % | 60 s, 50 % | 61 s, 55 % | 62 s, 60 % |
| competent, greedy perks | before | 38 s, 44 % | 34 s, 36 % | 44 s, 44 % | 34 s, 19 % | 47 s, 34 % | 45 s, 20 % |
| competent, greedy perks | after | 32 s, 30 % | 34 s, 30 % | 45 s, 45 % | 43 s, 36 % | 49 s, 35 % | 56 s, 44 % |
| average, greedy perks | before | 41 s, 75 % | 41 s, 44 % | 58 s, 51 % | 51 s, 17 % | 51 s, 32 % | 49 s, 32 % |
| average, greedy perks | after | 35 s, 50 % | 38 s, 40 % | 56 s, 55 % | 63 s, 74 % | 54 s, 68 % | 52 s, 68 % |
| competent, no roll | before | 38 s, 116 % | 34 s, 66 % | 52 s, 29 % | 44 s, 20 % | 47 s, 49 % | 43 s, 43 % |
| competent, no roll | after | 31 s, 66 % | 33 s, 50 % | 49 s, 65 % | 56 s, 79 % | 56 s, 92 % | 58 s, 94 % |

### 4.3 The first pass

| Probe | Cleared | Losses by floor 1 / 2 / 3 / 4 / 5 / 6 | Of the losses: in a boss room / collapsed |
| --- | ---: | --- | --- |
| competent | 6 / 12 | 1 / 1 / 0 / 1 / 3 / 0 | 6 / 0 |
| average | 1 / 12 | 4 / 1 / 2 / 1 / 1 / 2 | 9 / 2 |
| competent, no roll | 1 / 12 | 4 / 6 / 0 / 0 / 0 / 1 | 9 / 0 |

## 5. Reading the numbers

- **The clock matters now.** Before, the competent and average bots finished floors with 62–100 % of the clock, so the clock never shaped a decision. After, the competent bot finishes with about 45 % and the average bot with about 40 %, with single floors as low as 4–9 s; the floor-only probe (HP topped up) shows the average bot collapsing on floors 3–6 now and then. The cap does its job: the bots reach it on almost every floor they clear (the competent bot on 62 of 66), so what a floor pays back is the cap, and the perk time that used to add about 40 s a floor no longer stretches the clock.
- **Why the bot leaves time on the table.** It takes a side room only when the clock, plus what the cap still lets the floor earn, covers the room at its own measured pace; it is cautious and skips side rooms on floors 1–2 entirely. A player who explores more will finish closer to the 25–40 % target, or below it.
- **Wins went up for every profile, and that is mostly the clock and the touch-up, not easier fights.** Before PR 8 the deaths on floors 3–4 were largely the damage-over-time bug (§2.4), and boss fights often started at 35–55 % HP. Normal rooms got longer for the competent bot (+18–23 % on floors 1–4, +4–9 % on floors 5–6) and bosses with full HP at the door take more of the crawler's HP on floors 3–6 than before (the boss table in §4.2).
- **Where runs end.** For the competent bot, only on floor 5 (the Grand Marquee, and two runs that arrived at its door with too little clock). For the average bot, mostly floors 3–4 (the Sump Warden and the clock) with one early loss in a floor 1 room. The no-roll bot loses on floors 3–6. Of the 18 losses in the three main full-run probes, 16 are in a boss room, and 7 of those are the clock running out there.
- **Perks.** Greedy picks (synergy-completing or rarest card) win 9 runs in 12, random picks 8 in 12 (losing earlier, on floors 3–5): a build helps, but the run is decided by play, not by the cards. See [COMBAT_AND_RPG §11](COMBAT_AND_RPG.md#11-rpg-progression-and-skills).
- **The passive bot loses every run on floor 1**, before and after: it hangs back and shoots a third of the time, so the waves pile up and it dies in a floor 1 room (11 runs) or runs out of time (1). That is the design working (the ratings and the clock punish passive play), but it is also the strongest hint that a careful first-time player may find floor 1 hard; the playtest should check it.

## 6. Known gaps

- **Tuned with a bot, not with people.** The competent bot reacts in 0.2 s and never panics. A first-time player is probably closer to the average bot, or below it. The [playtest](../PLAYTEST.md) is the check; if humans collapse on floors 1–2, raise `route_factor` (1.08) first, then `earned_cap.ratio` (0.2).
- **Boss HP left is above the 30–60 % band** for the competent bot (55–83 % depending on the probe and floor), yet the Grand Marquee is still where it loses. The bosses are spiky rather than uniformly hard: a few seeds lose most of their HP in one phase. A follow-up could narrow the spread (fewer stacked patterns in phase 3) rather than raise or lower the averages again.
- **The no-roll bot goes too far.** It should usually lose on floors 2–4; it wins 4 runs in 12 and loses mostly on floors 5–6. The bot still steps out of every telegraph and bullet it sees (only the roll is off), so "no roll" is a strong player without one tool, not a player who does not dodge. Making the roll matter more would need patterns that only a roll gets through (rings without a walkable gap, faster lanes), which is a design change, not a number change.
- **Melee-heavy builds are slow on floors 5–6.** Both competent runs that ran out of time on floor 5 had melee synergies (Blender, Mirror Ball) and spent up to 80 s in a single room there. Ranged builds are faster. A melee pass (reach or damage in bands III–IV) would help more than more time.
- **Average-bot collapses (4 in 12)** happen in the boss room after a slow route, mostly on floors 3–5. A player in that spot sees the clock in the red before the door and can still choose to rush; the bot cannot.
- **The bot sometimes stalls.** On a few seeds an enemy idles out of the bot's reach (a spore puffer behind cover, a dormant elite) and the room hits the bot's 120 s cap; such a run ends as "stuck" and counts as a loss. It happened in tuning runs, not in the final full-run probes.
- **The "before" column includes the damage-over-time bug** (§2.4): part of the before/after difference on floors 3–4 is the fix, not the tuning.
- **Not swept:** elite and challenge room times (the pace formula uses 30 + 4 per floor), shrine trade-offs, sponsor-crate rates, shop prices and loot rates. They kept their PR 4–7 values.

## 7. How to re-run

```sh
# Every probe, 12 seeds, JOBS probes at a time (default: the CPU count); about 1-2 hours on 4 cores
tools/balance_sweep.sh --out captures/balance/mine
# A quicker look: 4 seeds, no passive or random-perk runs
tools/balance_sweep.sh --quick
# One probe by hand
godot --headless --path game --script ../tools/room_pace.gd -- --run --profile competent --perks greedy --seeds 12
godot --headless --path game --script ../tools/room_pace.gd -- --kind boss --perks none --depths 3-4
# Replay one seed of a full run with per-floor records and per-room times
PACE_DEBUG=1 PACE_ROOMS=1 godot --headless --path game --script ../tools/room_pace.gd -- --run --first 3 --seeds 1
# The guard test, printing the measured values
BALANCE_PRINT=1 godot --headless --path game --script res://tests/balance_test.gd
```

Other debug switches in `room_pace.gd`: `PACE_HITS=1` prints every hit the crawler takes, `PACE_POISON=1` the status stacks.

**The balance guard** ([`game/tests/balance_test.gd`](../../game/tests/balance_test.gd), part of `run_all.sh`) is pure data and formulas, no game scene. It checks:

- the start seconds per depth sit inside bands around the tuned values and grow with depth;
- the cap ratio is 15–30 % and covers clears, waves, secrets, ratings and perks; a normal clear buys at most 5 % of the floor 1 start; elite and challenge clears at most twice that; the best ratings tier at most a normal clear; the boss-down bonus under 15 % of the start;
- each boss's HP is inside its band, the rematch at most 1.25 × the band top, the rematch on the even floors, the shortest pause at least 0.3 s, and the mean boss hit is 12–35 % of the crawler's HP at that depth (20 / 31 / 40 / 49 / 49 / 58 HP, the bot's full-run values);
- the mean enemy HP of a normal room per depth (60 seeded plans) sits inside a band and does not fall with depth.

A data edit that fails it has moved the game far enough from the tuning to need a new sweep: re-run the sweep, compare with §4 and move the band in the same change.
