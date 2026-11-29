# Ratings and Sponsors — the show layer

**Status:** Implemented (gameplay rework PR 5). Every number is a tunable prototype default in [`game/data/show.json`](../../game/data/show.json); playtest pending.  
**Last updated:** 2026-11-29 (PR 7: boss ratings, boss challenges, boss down)  
**Related:** [COLLAPSE_SYSTEM](COLLAPSE_SYSTEM.md) (the real-time clock that ratings buy back), [ENCOUNTER_RULES](ENCOUNTER_RULES.md) (waves and room kinds), [gameplay rework plan](../plans/2026-11-29-gameplay-rework-plan.md).

The dungeon is a broadcast. An unseen audience watches the crawler, and how much they enjoy it is the **ratings meter**. Stylish, aggressive play raises it; hiding and getting hit lowers it. A high meter pays out three ways: **seconds on the collapse clock**, **sponsor crates** that fall mid-fight, and an **end-of-floor bonus**. On about a third of combat rooms a **sponsor challenge** offers a crate and a big ratings boost for playing a certain way.

"Audience", "sponsors" and "ratings" are generic concepts. Every name, tier, line and item here is original to this project.

## 1. Principles

1. **Reward the play we want.** Kills, crits, close dodges, explosions and fast or clean clears score. Standing back and plinking does not, and the meter drains three times as fast while you do it.
2. **Readable at a glance.** One bar, one tier word, one combo number, one challenge line. Tier changes get a banner and a line from the announcer; small events never do.
3. **It pays in time.** Ratings are the main way to buy back the collapse clock, so aggression and speed reinforce each other.
4. **Deterministic.** The show layer never draws from `RunState.rng`. Drop spots, crate contents and challenges seed their own generators from the floor seed, the depth, the room and a serial. The combat trace in the determinism fixture is unchanged by ratings.
5. **Frozen with the world.** `ShowDirector.update` only runs on RUNNING frames outside hit-stop, so menus, level-up, dialogs and the intermission freeze the meter, the combo, falling crates and challenge timers.

## 2. The meter

| Key (`ratings.*`) | Default | Meaning |
| --- | --- | --- |
| `max` | 100 | Meter range is 0–100. |
| `floor_start` | 10 | Each floor starts here (the audience tunes back in). |
| `tiers` | see below | Five tiers by minimum value, each with a name and HUD colour. |
| `tier_down_margin` | 4 | Hysteresis: you drop a tier only once you are 4 below its minimum, so the tier word does not flicker. |

| Tier | Minimum | Colour | Room-clear seconds (§4.1) | Floor bonus credits (§4.3) |
| --- | ---: | --- | ---: | ---: |
| DEAD AIR | 0 | grey `#8a96a8` | 0 | 0 |
| WATCHABLE | 20 | blue `#9fd3ff` | 2 | 6 |
| TRENDING | 40 | green `#8ff0a4` | 4 | 12 |
| MUST-SEE | 60 | gold `#ffd86b` | 7 | 20 + a pick |
| LEGENDARY | 80 | pink `#ff7ad9` | 10 | 32 + a pick |

### 2.1 Combo

Every style event adds 1 to the combo. `combo.window` (2.5 s) without a style event resets it to 0, and so does taking damage. Every gain is multiplied by `min(max_mult, 1 + step × (combo − 1))`, which is ×1.0 at combo 1, ×1.15 at 2, ×1.6 at 5, ×2.35 at 10 and caps at ×2.5 (`step` 0.15, `max_mult` 2.5).

One kill can be several events (a melee crit kill of an elite is `kill` + `melee_kill` + `crit_kill` + `elite_kill`). Only the first adds to the combo; the rest are *chained*: they score at the current multiplier without growing the combo, so a single kill cannot jump the combo by four.

### 2.2 Decay

After `decay.delay` (2 s) without a style event, the meter drains:

- `combat_per_second` 1.6 /s while hostiles remain in an armed room;
- `calm_per_second` 0.5 /s otherwise (cleared rooms, corridors);
- × `passive_mult` 3 while **passive**: in a fight, and either no attack for `passive_idle_seconds` (2 s) while standing still (speed under `still_speed` 12 px/s), or no attack while every enemy is farther than `passive_far_px` (180 px).

So hiding in a corner costs about 4.8 points a second, and a TRENDING meter falls to WATCHABLE in roughly five seconds of hiding.

### 2.3 Damage

Taking a hit costs `base + per_hp × damage`, capped at `max` (6 + 1.5 × damage, at most 25) and resets the combo. Status ticks (poison, burn) cost only `per_hp × damage`, so a dot does not wipe the meter.

## 3. Style events

Points before the combo multiplier (`style.events`):

| Event | Points | When it fires |
| --- | ---: | --- |
| `kill` | 2 | Any enemy killed by the crawler, its effects, statuses, environment or companion. |
| `melee_kill` | +2 | The kill was a melee weapon hit. |
| `crit` | 1 | A critical hit that does not kill. |
| `crit_kill` | +2 | The killing hit was a crit. |
| `multi_kill` | +4 | A kill within `multi_kill_window` (0.6 s) of the previous kill. Each further kill in the chain counts again. |
| `close_dodge` | 5 | During a dodge's i-frames, an enemy attack lands on the crawler and is eaten, or an enemy shot passes within `close_dodge_radius` (14 px) of its hitbox. At most one per dodge. |
| `environment_kill` | +6 | The kill came from an explosive barrel, a hazard or a trap. |
| `chain_explosion` | 4 | An explosive prop was set off by another explosion. |
| `overkill` | +2 | The killing hit overshot by at least `overkill_fraction` (50 %) of the enemy's max HP. |
| `low_hp_kill` | +4 | A kill while the crawler is at or below `low_hp_fraction` (30 %) HP. |
| `elite_kill` | +10 | The enemy was an elite (+6 before PR 7, when elites only had more HP). |
| `miniboss_kill` | +12 | The enemy was a mini-boss (PR 7). |
| `boss_kill` | +15 | The enemy was a boss. |
| `boss_no_hit_phase` | 10 | PR 7: a boss phase (or the final phase, at the kill) ended without the crawler taking damage. |
| `boss_phase_speed` | +8 | PR 7: a boss phase ended within `speed_phase_seconds` (18 s, `bosses.json`). It chains onto a no-hit phase. |
| `boss_perfect_dodge` | 4 | PR 7: a dangerous boss pattern ended without touching the crawler and with a close call (a bullet, shockwave or beam within `close_call_px`, 22 px). |
| `boss_down` | +12 | PR 7: the boss died. The points are ×(1 + 0.5 × clean phases) (`boss_down.per_clean_phase`). |
| `no_hit_wave` | 6 | A wave of a multi-wave room cleared without taking damage. |
| `no_hit_room` | 10 | A combat room cleared without taking damage. |
| `speed_wave` | 5 | A wave cleared within `speed.wave_seconds` (7 + 1 per depth after the first) of its start. |
| `speed_room` | 8 | A room cleared within `speed.room_seconds` (18 + 3 per depth) of its first wave. |
| `challenge_won` | 25 | A sponsor challenge succeeded (§5). |

"+" marks events that chain onto a kill (§2.1). Kills by enemies' own hazards or friendly fire between enemies do not count for the crawler (`ShowDirector.CREDITED_PREFIXES`).

## 4. Rewards

### 4.1 Ratings to time

On every room clear the clock gains `rewards.room_clear_seconds[tier]` (0 / 1 / 2 / 3 / 5 s since PR 8, was 0 / 2 / 4 / 7 / 10 s; it counts against the floor's earned-time cap, [COLLAPSE_SYSTEM §5](COLLAPSE_SYSTEM.md#5-gains-and-the-clock-ledger)), on top of the clock's own room-clear and wave-clear seconds ([COLLAPSE_SYSTEM §5](COLLAPSE_SYSTEM.md#5-gains-and-the-clock-ledger)). It is written to the clock ledger with the source `ratings` and shows as a "+Ns" float on the HUD clock.

### 4.2 Sponsor crates

**When.** A crate falls when the meter rises past one of `drops.thresholds` (20, 40, 50, 60, 80, 90) **mid-fight** (hostiles remain), at WATCHABLE or better (`min_tier` 1), each threshold at most once per room, at most `max_per_room` (2) per room and `cooldown` (5 s) apart. A won challenge always drops a prize crate, outside these limits.

**Where.** The spot is seeded (`SponsorDrops.seed_for(floor seed, depth, room, serial)`) at `distance` 36–84 px from the crawler, never on the crawler, never inside an obstacle or prop, at least `min_enemy_distance` (20 px) from every enemy and clear of other pickups, features and falling crates. If no spot fits after the tries, no crate falls.

**Telegraph.** A shadow grows on the spot for `telegraph` 0.8 s, with a light shake and a burst when it lands. The crate is then a pickup taken on contact. It stays in the room if you leave.

**Contents** (weights by the tier at the drop; `challenge_contents` for prize crates):

| Tier | Health | Credits | Consumable | Buff | Perk (PR 6) |
| --- | ---: | ---: | ---: | ---: | ---: |
| DEAD AIR | 35 | 35 | 15 | 15 | 0 |
| WATCHABLE | 30 | 30 | 20 | 20 | 0 |
| TRENDING | 25 | 25 | 20 | 30 | 0 |
| MUST-SEE | 20 | 20 | 25 | 31 | 4 |
| LEGENDARY | 15 | 15 | 25 | 37 | 8 |
| Challenge prize | 25 | 15 | 25 | 25 | 10 |

- **Health:** 25 % of max HP, at least 4.
- **Credits:** 5–10, +2 per depth after the first.
- **Consumable:** one roll on the `sponsor_drop` loot table (any consumable, never empty). When the consumable slot holds another id it drops on the floor instead (one slot since PR 6).
- **Perk (PR 6):** one roll on the `sponsor_perk` table (perks only, `sponsored` ones weighted up, COMBAT_AND_RPG §11), acquired on contact like a floor perk; if every perk is maxed it pays credits instead.
- **Buff:** one of four 10 s sponsor statuses (`data/content/effects.json`, tag `sponsor`, refresh on re-apply):

| Buff | Effect |
| --- | --- |
| Rapid Fire | Ranged cooldown ×0.5, melee cooldown ×0.7. |
| Overdrive | +3 damage on every hit. |
| Sprint Deal | Move speed ×1.35. |
| Lucky Break | Crit range +4 faces of the d20. |

The opened crate's contents show in the toast feed ("SPONSOR CRATE: Overdrive 10s") and the buff appears in the HUD status row with its time left.

### 4.3 End-of-floor bonus

The floor's **show score** is the mean meter value at each combat-room clear (boss included). At the exit it picks a tier:

- credits by `floor_bonus.credits_by_tier` (0 / 6 / 12 / 20 / 32);
- at MUST-SEE or better (`pick_min_tier` 3), and not on the last floor, a **pick 1 of 2** from the `ratings_bonus` loot table (weapons, passives and actives, uncommon or better) waits in the next floor's start room.

The intermission shows the bonus, the floor's peak tier and best combo.

## 5. Sponsor challenges

On the first visit to a combat room (`challenges.kinds`: normal, elite, challenge) that still has hostiles, a seeded roll (`Challenges.seed_for(floor seed, depth, room)`) posts a challenge with probability `chance` 0.35. The type is drawn by weight from the types that fit the room. The challenge shows in the HUD strip with its progress and resolves once.

| Type | Text | Target | Succeeds | Fails |
| --- | --- | --- | --- | --- |
| `melee_only` | Clear the room with melee only | — | on the clear | the crawler fires a ranged weapon |
| `no_damage` | Clear the room without taking damage | — | on the clear | any damage |
| `no_dodge` | Clear the room without dodging | — | on the clear | any dodge |
| `speed_clear` | Clear the room in under Ns | 26 + 4 per depth s | on the clear in time | the timer runs out |
| `explosion_kills` | Kill N with explosions | 2 | at N explosive kills | the room clears first |
| `crit_kills` | Land N critical kills | 2 | at N crit kills | the room clears first |
| `combo` | Reach a Nx combo | 6 | at combo N | the room clears first |
| `multi_kill` | Kill N enemies at once | 2 | on a multi-kill of N | the room clears first |
| `close_calls` | Pull off N close dodges | 2 | at N close dodges | the room clears first |

**Boss rooms (PR 7)** always post one of their boss's own sponsor challenges, which are written in `bosses.json` (`scripts.<boss>.challenges`). The roll is seeded like the others (`Challenges.roll_boss`), and the targets are absolute rather than scaled by depth.

| Type | Example (sponsor) | Succeeds | Fails |
| --- | --- | --- | --- |
| `boss_no_hit_phase` | "Survive one Marquee act without a single burn" (Encore Ointment) | a phase ends with no damage taken | the boss dies first |
| `boss_speed_phase` | "Knuckle Butter pays if the Brute loses his first phase in 22s" | phase 1 ends within the target | phase 1 ends later |
| `boss_dodges` | "Slip through 3 of the Warden's patterns untouched" (Drip-Dri) | N dangerous patterns end without touching the crawler | the boss dies first |
| `boss_melee_finish` | "Floor the Brute with a melee hit. Knuckle Butter insists" | the killing blow is melee | it is not |

**Boss down (PR 7)** has its own payout on top of the kill events:

- 0.5 s of slow motion at 0.3× and a screen flash.
- The final phase is rated (no-hit, speed).
- `boss_down` ratings are scaled by the clean phases.
- The clock gains 10 + 2 × (depth − 1) s (`clock_ledger` reason `boss_down`; PR 8, was 20 + 5 × (depth − 1); never capped).
- A BOSS DOWN banner replaces ROOM CLEAR.
- The sponsor loot box drops where the boss fell.
- `Events.boss_down(definition_id, {seconds, time_bonus, ratings, clean_phases, melee})` fires.

`explosion_kills` needs an explosive barrel in the room; `multi_kill` needs at least 4 enemies across its waves. Leaving the room fails any active challenge. The challenge timer starts when the fight starts and freezes with the world.

**Success:** a "CHALLENGE WON" banner, `challenge_won` (+25 before the multiplier) and a prize crate. **Failure:** only the announcer's toast. A failure costs nothing; the room's normal rewards are unchanged.

## 6. Announcer and HUD

**Announcer** (`data/announcer.json`): PR 5 adds 73 original lines over the triggers `ratings_up`, `ratings_legendary`, `ratings_down`, `combo_big`, `multi_kill`, `close_dodge`, `environment_kill`, `chain_explosion`, `speed_clear`, `no_hit_room`, `sponsor_drop`, `sponsor_crate`, `challenge_posted`, `challenge_won`, `challenge_failed`, `clock_low` and `clock_critical`. Every line is at most 90 characters and uses only its trigger's placeholders, and every common trigger has at least 5 lines (enforced by `announcer_test`).

**Toast feed:** at most 2 toasts at once (`settings.max_visible`), top right under the minimap, in a smaller font; 1.8 s plus 0.03 s per character, at most 3.5 s; rate-limited to one every 2.5 s unless the line's priority is 4 or more. A queue of 8 drops lines older than 4 s, so the feed never lags far behind the action.

**Banners** are for big moments: a tier up ("TRENDING!", subtitle "RATINGS UP"), a challenge won, the floor and boss banners, the room clear. Banners queue; a newer banner with the same subtitle replaces a queued or showing one, so a fast run of tier-ups shows only the latest tier. Achievements use the smaller achievement toast.

**HUD strip** (top 40 px): the ratings bar coloured by tier with the tier name and value, the combo ("9 COMBO x2.20") while it is 2 or more, the clock in m:ss (§[COLLAPSE_SYSTEM 8](COLLAPSE_SYSTEM.md#8-hud-door-preview-and-map)), and the active challenge line with its progress ("Kill 2 with explosions 1/2", "Clear the room in under 26s 14s").

## 7. Achievements

Nine new achievements (`data/achievements.json`, 32 in all):

| Id | Title | Requirement |
| --- | --- | --- |
| `prime_time` | Prime Time | Reach MUST-SEE. |
| `appointment_viewing` | Appointment Viewing | Reach LEGENDARY. |
| `ten_out_of_ten` | Ten Out of Ten | Reach a 10x combo. |
| `group_booking` | Group Booking | A 4-kill multi-kill. |
| `care_package` | Care Package | Open a sponsor crate. |
| `matador` | Matador | 10 close dodges in one run. |
| `sponsored_content` | Sponsored Content | Win a sponsor challenge. |
| `brand_ambassador` | Brand Ambassador | Win 5 sponsor challenges in one run. |
| `against_the_clock` | Against the Clock | Win a speed-clear challenge. |

## 8. Telemetry

`RunState.show` holds `{rating, tier, combo, combo_left, since_style, floor, run, room, challenge, pending_pick}`. The `floor` and `run` records each carry `peak_tier`, `best_combo`, per-event `counts`, `styles`, `drops`, `crates`, `challenges_won`, `challenges_failed`, `time_earned`, `score` and the `bonus_*` fields. The intermission and the run summary show the peak tier and best combo; the per-run telemetry report (`user://telemetry/`) carries both records.

## 9. Code and tests

| File | Role |
| --- | --- |
| `game/data/show.json` | Every number above. |
| `game/scripts/show/show_rules.gd` | Pure meter rules: tiers, combo, score, damage, decay, passive test, room-clear seconds, floor bonus, config validation. |
| `game/scripts/show/sponsor_drops.gd` | Pure drop placement and contents. |
| `game/scripts/show/challenges.gd` | Pure challenge roll, eligibility and validators. |
| `game/scripts/show_director.gd` | Run-time glue: listens to `Events`, scores, drops and lands crates, opens them, posts and resolves challenges, pays the floor bonus. |
| `game/scripts/ui/hud.gd` | Ratings row, combo, challenge strip, clock floats, queued banners, crate shadows. |

`game/tests/show_test.gd` covers the config validation, the tier ladder and hysteresis, the combo multiplier, every style event in a live room, damage and passive decay, drop placement (never on the crawler, an obstacle or an enemy; seeded), the drop gates, crate contents and every buff's stat change, each challenge type's success and failure, challenge posting rate (about 35 % over many rooms), the ratings-to-time payout, the floor bonus and the HUD floats and banner dedupe. `announcer_test` and `achievements_test` cover the new lines and achievements.

## 10. Open questions

- Should high tiers also raise loot quality or XP? (Today they pay time, crates and the floor bonus.)
- Do sponsor challenges need a small ratings penalty on failure to feel tense, or is "no reward" enough?
- Should passive detection use line of sight as well as distance?
- Tune the decay against real players: the bots suggest a competent player sits at TRENDING to MUST-SEE in fights and touches LEGENDARY on floor 1.
