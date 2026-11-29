# Combat and RPG — rules v1

- **Status:** Proposed. The d20 core, six stats, XP/levels, level-up allocation and the basic melee and ranged attacks are **implemented**. Wave 2D implemented §3 (dodge, stamina, movement penalties), the knockback step of §6, §8 (hit feedback) and §9 (D-07 door lock). The gameplay rework's PR 3 (combat feel) replaced the miss rule with the graze rule (§6.1), raised the tempo (§3.1), retuned the telegraph minimums (§10) and the feedback (§8). Wave 2B implemented the weapon patterns (§4.1, §5), statuses on actors (§7), the item side of the damage pipeline (§6) and the D-09 inventory (§12). Wave 2F implemented §11 (skill points, learning rules, active skills, the `use_skill_*` actions and INT scaling). The gameplay rework's PR 6 (builds) replaced the level-up allocation with a pick-1-of-3 perk card, added synergies and build tags (§11), trimmed the inputs to two ability slots and one consumable (§2, §12). Each section lists its deviations.
- **Last updated:** 2026-11-29
- **Roadmap:** Phase 1C and 1D
- **Decisions covered:** D-02 (aim input), D-07 (door lock), D-09 (inventory and resources), D-10 (companions), D-14 (melee ruleset)
- **Related:** [Content rules (weapons, items, skills, effects, statuses)](CONTENT_RULES.md) · [Game design](GAME_DESIGN.md) · [Enemy tiers](ENEMY_TIERS.md) · [Encounter rules](ENCOUNTER_RULES.md) · [Prototype spec](ROOM_ENEMY_RPG_PROTOTYPE.md) · [`rpg_rules.gd`](../../game/scripts/rpg_rules.gd)

**Where this lives in code (Wave 1A architecture):**

- `player.gd` owns movement, aim and the attack and dodge timers.
- `combat.gd` owns projectiles, hit rolls, enemy attacks and the single damage entry point `apply_damage(target, amount, context)`.
- The `RunState` autoload (`core/run_state.gd`) holds HP, XP, level, ability scores, inventory, skills, the seeded `rng` and telemetry.
- The `Events` autoload (`core/events.gd`) carries the signals that items, skills, the HUD and the announcer react to: `enemy_damaged`, `enemy_killed`, `player_damaged`, `player_died`, `projectile_fired`, `melee_swung`, `xp_gained`, `level_up`, `item_used`, `skill_learned`.

New features hook into those signals or into `apply_damage`. They do not edit `game.gd`.

Units: world pixels (px), where 16 px is one tile, and seconds (s). The walkable room interior is 544×288 px (34×18 tiles, D-16).

## 1. Current prototype behaviour

These values were in `main.gd` at main @ 9bb993d. The Wave 1A refactor moved them unchanged into `player.gd` and `combat.gd` constants. **This table is history:** PR 3 changed the speeds, the cooldowns and the hit rule. The current values are in §3.1 and §6.1.

| Thing | Value | Source (after 1A) |
| --- | --- | --- |
| Player move speed | 105 px/s, 8-way, normalised diagonal | `prototype_rules.json` `player_speed`; `player.gd` `DEFAULT_SPEED` |
| Player collision radius | 5.5 px | `player.gd` `RADIUS` |
| Aim | Mouse (or the right stick via the `aim_*` actions), continuous; facing snaps to 8 sprite directions | `player.gd` `aim_at` |
| Ranged | `fire` held (LMB). Cooldown 0.28 s; projectile 215 px/s, life 2.0 s (≈ 430 px); stopped by obstacle cells. Hit = d20 + DEX mod + proficiency vs AC; damage d6 + DEX mod | `player.gd` `FIRE_COOLDOWN`; `combat.gd` `PLAYER_SHOT_*` |
| Melee | `melee` held (Space). Cooldown 0.50 s. Hits every enemy within 32 px + its radius whose direction has a dot product > 0.45 with the aim (≈ ±63°, i.e. 127° total). Resolves instantly, with no LOS check. d20 + STR mod + proficiency; d6 + STR mod | `player.gd` `MELEE_COOLDOWN`; `combat.gd` `MELEE_REACH`, `MELEE_ARC_DOT` |
| Melee visual | Arc of radius 30 px, ±0.7 rad (≈ ±40°), shown for 0.17 s. **Narrower than the hit cone** | `room_renderer.gd`; `player.gd` `MELEE_FLASH` |
| Player i-frames after being hit | 0.8 s | `player.gd` `HIT_INVULNERABILITY` |
| Crits | Natural 20 doubles the damage dice; natural 1 always misses | `rpg_rules.gd` |
| Enemy attacks | No wind-up. When the cooldown is 0, the target is in range and LOS is clear, a melee attack resolves instantly and a ranged attack spawns its projectile instantly. The initial cooldown is a random 0.2–0.8 s | `combat.gd` |
| Enemy projectiles | Speed from data (spitting rat 117.5 px/s), life 2.8 s; `twin_shot` fires two at ±0.15 rad | `combat.gd` |
| HP | 10 + CON mod at level 1; + max(1, 6 + CON mod) per level | `rpg_rules.gd`, `RunState.sync_progression()` |
| AC | 10 + DEX mod (12 at start) | `rpg_rules.gd` |
| Level-up | 2 points per level, cap 20, a modal overlay that cannot be skipped | `character_menu.gd`; `game.gd` state `LEVEL_UP` |

Single-target DPS before hit chance: ranged ≈ 19.6 (5.5 / 0.28), melee ≈ 11 (5.5 / 0.50). **The prototype favours ranged by about 1.8×.** The Wave 1B starter weapons `wpn_nail_pistol` and `wpn_crowbar` reproduce these numbers on purpose, so that 2B can switch to data without changing the feel. §4.2 records the balance target for the retune that comes after.

## 2. Input — D-02

**Implemented (D-02, Wave 3C):** mouse aim on desktop, plus right-stick aim on gamepad, through the `aim_*` actions (right-stick axes). All gameplay input goes through Input Map actions, and no code reads raw keycodes. Bindings are remappable in game (below), so the table lists defaults.

Rows marked *1A* are bound in `project.godot` today. Rows marked *proposed* are added by the feature PR that needs them.

| Action | Keyboard / mouse | Gamepad | Status |
| --- | --- | --- | --- |
| `move_up/down/left/right` | WASD / arrows | Left stick | 1A |
| `aim_up/down/left/right` | (mouse position) | Right stick | **3C** (live; see the aim rules below) |
| `fire` | LMB (hold repeats) | RT | 1A |
| `melee` | Space (hold repeats) | RB | 1A |
| `dodge` | Shift | B | 1A (bound; action implemented in 2D) |
| `ability_1` (ability slot 1: an active skill or the active item) | Q | LB | **PR 6** (was `use_skill_1` Z / LT and `use_item` Q / LB) |
| `ability_2` (ability slot 2) | F | LT | **PR 6** (was `use_skill_2` X / gamepad X) |
| `interact` (pick up, shrine, service) | E | A | 1A; 2B adds weapon/active pickups, the loot box and the shop |
| `use_consumable` (the one consumable slot) | C | X | **PR 6** (was the selected belt slot on D-pad down) |
| `map` | M | Back/View | 1A (bound; full map in 2E) |
| `pause` | Esc | Start/Menu | 1A |
| `toggle_log` | L | — | 2G; keyboard-only extra since PR 6, not on the controls screen |
| `restart_seed` / `new_seed` / `debug_level_up` | R / N / F9 | — | 1A developer keys. Proposed: R and N only on the summary screen or in debug builds, to avoid accidental restarts |

*Implemented (PR 6), input trim:* the gameplay set is exactly move, aim, fire, melee, dodge, `ability_1`, `ability_2`, `interact`, `use_consumable`, plus `pause` and `map` (`InputBindings.ACTIONS`; the controls screen lists only these). Removed: `use_item` (the active item now sits in an ability slot, §12), `swap_weapon` (never had a job), `next_consumable` (one consumable slot, §12) and the gamepad L3 binding of `toggle_log`. `use_skill_1` / `use_skill_2` were renamed `ability_1` / `ability_2` and moved to the two most reachable inputs on each device (Q / F, LB / LT). Game polls both with a press-edge latch, so a held LT fires once per pull. Free gamepad inputs: Y, L3, R3 and the whole D-pad (left free for menus). **Migration:** `InputBindings.migrate()` runs on every saved `[input]` section before it is applied (and on `Settings.load_settings`): overrides of `use_skill_1/2` move to `ability_1/2`, overrides of the removed actions are dropped, and a file that still conflicts falls back to the defaults as before, so an old `settings.cfg` never leaves an action unbound or two actions on one input. `tests/inventory_test.gd` fails if two gameplay actions share a key or button; `tests/skills_test.gd` also checks axis directions; `tests/perks_test.gd` covers the migration and the controls screen list.

*Implemented (3C), aim rules* (`Player.resolve_aim`, every simulated frame; tunables in `prototype_rules.json` `input`):

1. Right stick (raw `aim_*` strength) past a radial deadzone of 0.25 (`aim_deadzone`): aim along the stick; the gamepad becomes the current device.
2. Otherwise, if the mouse moved (2 px or more) or keyboard/mouse is the current device: aim at the mouse.
3. Otherwise (gamepad, stick centred): aim along the movement when `aim_fallback_to_move` (default true) and the crawler moves; else keep the last direction.

The current device is the last one with a meaningful input (any key, click or mouse movement; any pad button or a stick / trigger past half-way); `Events.input_device_changed` switches hint wording (HUD, menus, prompts) and a gamepad reticle is drawn at 34 px along the aim.

*Aim assist, deviation:* the open question is settled as **on by default for gamepad aim only** (setting `aim_assist`; never applied to the mouse): an 8° cone either side (`aim_assist_degrees`, 0 disables) within 200 px (`aim_assist_range`); the target with the smallest angle wins, ties go to the nearer, then the earlier enemy; dormant and dead enemies are ignored. No RNG is drawn, so seeded runs are unchanged. The unassisted stick aim is kept separately, so a held aim does not creep onto enemies.

*Implemented (3C), remapping:* Settings → Remap controls lists every action in the table except the developer ones (`restart_seed`, `new_seed`, `debug_level_up`, `debug_toggle_companion`), with a keyboard/mouse and a gamepad column. Rebinding captures the next key, mouse button, pad button or axis direction; an input another gameplay action uses is swapped with this action's old binding (a `refuse` mode exists for callers), and the developer keys and pause's Esc / Start are refused, so the no-shared-input rule holds at runtime. `pause` always keeps Esc and Start; the aim actions' keyboard column is the mouse. Overrides persist in `user://settings.cfg` `[input]` as event strings (`key:<physical>`, `keycode:<n>`, `mouse:<n>`, `joy_button:<n>`, `joy_axis:<n>:+|-`) and are applied at boot before the title screen; a conflicting file falls back to the defaults. *Deviation:* `ui_accept` / `ui_cancel` are redeclared in `project.godot` with gamepad A / B added, because Godot 4.7 binds no pad buttons to them; every screen is operable with a gamepad alone (A confirms, B backs out).

*Implemented (3C), accessibility:* `text_scale` (1.0 / 1.25 / 1.5), `high_contrast` (opaque panels, outlined text, saturated telegraph palette), `reduced_flash` (subtle short hit tint, hit-stop ≤ 0.03 s, shake ≤ 25 % of the slider, no strobing blink or pulses) and `colorblind_telegraphs` (pattern plus type letter on wind-ups). See `game/README.md` "Input and accessibility".

## 3. Movement, dodge and stamina

**Implemented in Wave 2D** (`player.gd` dodge/dash state and attack phases, `RunState` stamina, `Game.try_dodge`, `Combat.player_move_multiplier`; tunables in `prototype_rules.json` `feel.stamina`, `feel.dodge`, `feel.attack_timing`, `feel.attack_move_multipliers`). Deviations:

- The roll follows an ease-out curve (fast start), covering exactly 64 px in 0.22 s (PR 3; previously 48 px in 0.25 s).
- I-frames are a dedicated `player.dodge_iframes` timer that blocks every damage source, DoT included. Since the 2B merge, `Combat.on_player_dodged()` also applies the `evasive` status for the same window and fires `on_dodge`. ItemSystem mirrors any `evasive` status, such as one from an item, into `dodge_iframes`.
- The prototype melee and ranged attacks still resolve instantly, so they have no wind-up. Melee has 0.08 s active and 0.12 s recovery (arc defaults), and ranged has 0.20 s recovery (PR 3; previously 0.10 / 0.18 / 0.28), so holding `fire` keeps the 85 % speed. 2B's patterns call `player.begin_attack(pattern, windup, active, recovery)`.
- A dodge press is buffered for 0.12 s, so a press during recovery still fires.
- WIS scaling is +10 % regen per positive modifier, so the starting WIS 12 regenerates 33/s. The two-chain rule holds: the third dodge is ready 0.75 s after the second.
- The content stat `dodge_cooldown` is `player.dodge_gap` (from `feel.dodge.cooldown`, 0); the items team sets it from loadout modifiers.

- **Move:** 160 px/s (PR 3; previously 105) with an acceleration ramp, see §3.1. Movement speed while attacking: arc 60 %, thrust 40 %, spin 50 %, ranged 85 %.
- **Dodge roll (Proposed default, `dodge` action):** travels 64 px (4 tiles) over 0.22 s in the movement direction, or the aim direction when standing still.
  - **I-frames** for the first 0.18 s, implemented by applying the Wave 1B `evasive` status (`invulnerable` flag) for 0.18 s. Then 0.08 s of recovery during which the crawler cannot dodge or attack.
  - Passes through enemies but not obstacles; it slides along walls.
  - A dodge can cancel attack *recovery* but not *wind-up* or *active* frames.
  - It cannot pass through a locked door.
  - It fires the content trigger `on_dodge`, which the `skl_sidestep` skill uses.
- **Stamina pool:** 100, held in `RunState`. It is used only by dodge and skills (`stamina_cost` in `skills.json`), never by basic attacks.
  - Dodge costs 35.
  - Regeneration is 30/s after a 0.6 s delay since the last spend, with WIS scaling (§11).
  - Starting from full, the crawler can chain 2 dodges back to back, and a third dodge becomes available ≈ 0.75 s after the second.
  - The content stat `dodge_cooldown` (1B) adds a minimum gap between dodges, 0 by default.
- **Hit i-frames:** stay at 0.8 s after the crawler takes damage, and are shown as the existing white ring plus a sprite blink.

### 3.1 Tempo (PR 3)

PR 3 raised the moment-to-moment speed. The aim was a crawler that crosses a 34-tile room in about 3.4 s, shots that reach across the room, and enemies that close in fast enough to matter. Every value is data:

| What | Value | Data |
| --- | --- | --- |
| Crawler speed | 160 px/s (544 px room: 3.4 s; was 105 px/s and 5.2 s) | `prototype_rules.json` `player_speed`; `player.gd` `DEFAULT_SPEED` |
| Crawler acceleration | 3000 px/s² up to speed (about 0.05 s), 4200 px/s² down and when reversing | `feel.movement.accel` / `decel`; `player.step_move()`. A value ≤ 0 means instant |
| Dodge | 64 px over 0.22 s, i-frames 0.18 s, recovery 0.08 s | `feel.dodge` |
| Melee phases | active 0.08 s, recovery 0.12 s | `feel.attack_timing` |
| Ranged recovery | 0.20 s | `feel.attack_timing.ranged_recovery` |
| Nail pistol | cooldown 0.20 s, 380 px/s, range 600 px (life 1.58 s) | `weapons.json` |
| Other guns | 350–420 px/s; range ≥ 560 px except the close-range scattergun (230 px) and the laser beam (300 px) | `weapons.json`; `content_test.gd` guardrail |
| Crowbar | cooldown 0.40 s (was 0.50), knockback 30 px | `weapons.json` |
| Default melee knockback | 30 px (was 20), +5 % per positive STR mod | `feel.knockback.default_melee` |
| Enemy speeds by role | chaser 75–110, ranged 50–70, tank 45–55, charger 50–70 (dash 280–400), summoner 45–65, support 55–75 px/s | `enemies.json` `ai.role_speeds`, `ai.charge_speed`; validator |
| Enemy projectiles | 150–220 px/s at band I (spit 170 px/s), life 2.6 s | `enemies.json`; `feel.projectiles.enemy_ttl` |
| Enemy wind-ups | about 25 % shorter than before PR 3, never below the band minimum (§10) | `enemies.json` |
| Scrap Hound | 178 px/s (was 118, which kept pace with a 105 px/s crawler) | `companions.json` |

Band-I crossing times for the 544 px interior: crawler 3.4 s, rat pup 5.2 s, rat scavenger 5.7 s, spitting rat 9.1 s, hulking rat 10.9 s, pistol shot 1.43 s.

**AI (PR 3, `enemy_system.gd`).** The behaviour is driven by the `ai` block in `enemies.json`, and is off for an enemy world without it (the pure unit tests):

- **Flanking.** Chasers do not all run straight at the crawler. Each live mover takes a slot from its rank among its allies: 0, +1, −1, +½, −½, ±¾ times `flank.spread_degrees` (60°). It aims at a point rotated by that angle around the crawler, at `flank.ring` (0.55) of its distance, capped at `flank.max_offset` (96 px). If that point is inside an obstacle or outside the room, it tries half the angle, then the crawler itself. Within `flank.commit_distance` (44 px) it goes straight in. When the lane to the target is clear, it steers directly; otherwise it uses the BFS path.
- **Strafing.** Kiting enemies (`preferred_distance`) hold a band of `strafe.band` (×1.35) around their preferred distance. Inside the band they circle the crawler at `strafe.speed_mult` (0.75) of their speed and start on a side picked from their id and switch every `strafe.switch_seconds` (1.3 s) or when blocked.
- **Separation.** After moving, enemies that overlap (radius sum + `separation.padding`, 6 px) push apart at up to `separation.speed` (70 px/s), never into obstacles. Stationary enemies do not move for it; bosses do, but they do not flank.
- All of it is deterministic. It uses positions, ids and timers only, never the RNG.

## 4. Melee — D-14

**Proposed default (D-14):** melee attacks are **directionally aimed, weapon-specific patterns** (arc, thrust, spin). Each swing has wind-up, active and recovery frames. A swing can hit several targets, applies knockback and is gated by its cooldown. Stamina is reserved for dodge and skills.

The shape numbers (reach, angle, cooldown, dice, knockback, pierce) come from each weapon record, as defined in [CONTENT_RULES.md §5](CONTENT_RULES.md#5-weapons-weaponsjson). This section adds the **timing and hit rules** that the records do not cover yet.

### 4.1 Patterns

| Rule | **Arc** (`wpn_crowbar`, `wpn_box_cutter`, `wpn_demolition_maul`) | **Thrust** (`wpn_mop_pike`) | **Spin** (`wpn_novelty_flail`) |
| --- | --- | --- | --- |
| Hit shape | Sector of radius `reach` + target radius, width `arc_degrees`, centred on aim | Capsule of length `reach` along aim, width 10 px (`arc_degrees` only sets the visual flare) | Circle of radius `reach` + target radius |
| Starter values | crowbar: 32 px, 127°, 0.50 s, d6, knockback 20 | pike: 48 px, 0.62 s, d8, knockback 25, pierce 2 | flail: 30 px, 360°, 0.90 s, d6+1, knockback 35 |
| Wind-up / active / recovery (proposed defaults) | 0.08 / 0.10 / 0.18 s | 0.12 / 0.08 / 0.20 s | 0.20 / 0.15 / 0.30 s |
| Targets per swing | every enemy in the sector, as in the prototype | 1 + `pierce`, in order along the line | every enemy in the circle |
| Knockback direction | away from the crawler | along the aim | radial |
| Aim behaviour | follows the aim until active begins | locks at the start of wind-up | n/a |

Proposed new optional weapon fields for 2B/2D (to be added to the content schema): `windup`, `active` and `recovery` in seconds. When absent, the defaults above apply. `cooldown` keeps its 1B meaning: the time from one swing start to the next.

*Implemented (2B):* the three hit shapes, targets per swing and knockback directions in the table (`Combat.melee_hits()`; thrust half-width 5 px plus the target radius; arc and spin keep the prototype's resolution order), read from `Loadout.attack_profile("melee")` with passives and statuses applied. The swing outline is drawn as the real shape (sector at `reach` with the weapon's `arc_degrees`, the thrust lane, the spin circle), which fixes the ±40° / ±63° mismatch. After the 2D merge, a swing calls `player.begin_attack(<weapon pattern>, 0, melee_active, melee_recovery)`, so the per-pattern movement penalty applies. The weapon's `knockback` (STR-scaled like 2D's default shove) goes in the damage context, and 2D's finalise step applies it. **Deviations:** hits still resolve on the press. There is no wind-up, the phase lengths come from `feel.attack_timing` rather than per-weapon data, and there is no per-swing LOS. `wpn_crowbar`'s 127° gives a dot threshold of 0.446 instead of 0.45.

### 4.2 Rules

- **Active frames:** during the active window, the hit shape is tested every physics tick against enemy circles. Each enemy can be hit at most **once per swing** (per-swing hit registry). Each hit fires the content trigger `on_hit` once per enemy.
- **Line of sight:** a target only counts if the segment from the crawler to the target centre is not blocked by an obstacle cell. The same `has_line_of_sight` helper already serves enemies. This is new; the prototype ignores LOS.
- **Hold to repeat:** holding `melee` swings again as soon as the cooldown allows. This matches the prototype.
- **Knockback:** the weapon's `knockback` (px) is applied as an impulse over 0.12 s with linear decay. Obstacles stop it with no wall-slam damage in v1. It is scaled by the target's `knockback_resist` (0 = full, 1 = immune): chasers 0, tanks 0.75, elites +0.25, bosses 1. Knockback never pushes an actor through a door portal.
- **Visual = hitbox:** the drawn arc, line or circle must match the hit shape exactly. This fixes the prototype's mismatch between a ±40° drawing and a ±63° hit cone.
- **Balance target (for the post-2B balance pass):** single-target melee DPS should be ≈ 1.1–1.3× ranged DPS at equal stats and rarity, to pay for the risk. Multi-target and knockback are the melee identity. Starting points for the retune, once playtested:
  - raise `wpn_crowbar` to d8 at 0.45 s; or
  - slow `wpn_nail_pistol` to 0.40 s.
  Record the result in `BALANCE_GUIDELINES.md` (Phase 3).

## 5. Ranged attacks

- **Starting ranged weapon:** `wpn_nail_pistol`: d6 + DEX, cooldown 0.20 s, 380 px/s, range 600 px, pierce 0 (PR 3; it reproduced the prototype's 0.28 s, 215 px/s and 430 px before). Projectile radius 2.5 px.
- **Patterns** (`attack_pattern`):
  - `single`;
  - `spread`: `projectile_count` shots fanned over `spread_degrees`;
  - `burst`: `burst_count` shots `burst_interval` apart, with jitter;
  - `beam`: a placeholder. Proposed: hitscan ticks every 0.1 s along `range`, blocked by obstacles.
  Each projectile makes its own attack roll (CONTENT_RULES §5); since PR 3 that roll decides crit, graze or full hit (§6.1).
- *Implemented (2B):* all four patterns, from `Loadout.attack_profile("ranged")`. `spread` fans `projectile_count` pellets evenly over `spread_degrees`; `burst` fires the first shot at once and queues the rest `burst_interval` apart (the staple rifle: 3 shots over 0.14 s), each jittered by ±`spread_degrees`/2 with `RunState.rng`; `beam` is one hitscan tick per trigger pull, so it ticks every `cooldown` (0.2 s for the laser pointer, not the proposed 0.1 s) while held, along `range`, stopped by obstacles, hitting 1 + `pierce` enemies nearest first. Pierce uses a per-projectile hit registry (`projectile["hit"]`). Extra projectiles from modifiers on a no-spread weapon fan 8° apart. Projectiles carry `pierce`, `knockback`, `effects`, `weapon_id` and `slot`; a projectile keeps the weapon that fired it for `on_hit`.
- **Collision:** projectiles are removed on obstacle cells (as implemented). Each projectile hits once, unless `pierce > 0`, in which case it can hit up to `pierce + 1` distinct targets.
- **Hostile projectile guardrails** (per band, [ENEMY_TIERS.md §4](ENEMY_TIERS.md#4-stat-guardrails-per-band)): maximum speed 200 / 210 / 220 / 240 / 260 px/s (PR 3; previously 140 / 160 / 180 / 200 / 230). Drawn radius ≥ 2.5 px with a contrasting outline. At most 12 hostile projectiles alive in the room at band I, rising to 24 at band V.
- **Dodging projectiles:** the crawler's 160 px/s lateral speed must always be enough to sidestep a single aimed shot fired from ≥ 120 px. That is why a projectile's band cap stays at no more than about 1.6× the crawler's speed.

## 6. Hit resolution and damage pipeline

Wave 1A made `combat.gd` `apply_damage(target, amount, context)` the **only** place that changes HP. It emits the existing signals `Events.enemy_damaged`, `enemy_killed`, `player_damaged` and `player_died`. Its doc comment reserves the space *before* the HP change for resistances, shields, statuses and on-hit triggers. All rolls use `RunState.rng` in a fixed order, which keeps runs deterministic. v1 fills the pipeline in this order:

| Step | Where | What |
| --- | --- | --- |
| 1. **Base:** attack roll | `combat.gd` `resolve_hit` (from `hit_enemy`, `hit_player`, `hit_companion`) | Roll d20 + attack bonus (ability mod + proficiency + `attack_bonus` modifiers) against the target's AC. **Every attack that touches its target lands** (§6.1). A natural roll in the crit range is a critical and doubles the weapon dice. A natural 1, or a total below the AC, is a graze: half damage, at least 1, and half knockback. |
| 2. **Weapon** | same | Add the ability modifier and the weapon's `damage_bonus`, and tag the damage type (`physical`, `fire`, `toxic`, `arcane`). |
| 3. **Passives** | `apply_damage`, via `effect_resolver.collect_modifiers` / `apply_stat_modifiers` | Apply the attacker's `damage_bonus`, `melee_damage_bonus` and `ranged_damage_bonus`. Stat order is fixed by 1B: every add, then every multiply, then set. |
| 4. **Statuses** | `apply_damage` | Apply the attacker's outgoing modifiers (proposed `weakened` ×0.75), then the target's incoming ones (proposed `vulnerable` ×1.25 and `marked` +2), then `damage_taken_mult`. |
| 5. **Armour** | `apply_damage` | Subtract flat damage reduction (enemy `dr`), but never below 1. Apply the type multiplier: resist ×0.5, weak ×1.5, immune ×0. Then the `shielded` pool absorbs damage before HP. |
| 6. **Finalise** | `apply_damage` | Round down. The minimum is 1 on a hit unless the target is immune. Change HP, emit the signals, then run `on_hit`, `on_kill` and `on_damage_taken` effects, then knockback. |

- **Knockback step — Implemented (2D)** in `Combat._apply_knockback`, after the signals and `_feedback()`, on a surviving target only. It reads `context.knockback` in px; a melee hit without one uses `feel.knockback.default_melee` (20 px), +5 % per positive STR mod. The direction is `context.direction`, otherwise away from `context.origin` or the crawler. Enemies go through `Enemies.apply_knockback`, which applies `knockback_resist`, stops at walls and interrupts interruptible wind-ups. Bosses take at most ×0.25 (`feel.knockback.boss_mult`, or `boss_knockback_mult` on the definition): the effective factor is min(1 − resist, cap). The crawler is pushed through `Enemies.push`. Enemy strike knockback now enters through `hit_player(..., extra)` and the same step. Deviations: the push is applied instantly rather than over 0.12 s. A wall slam deals no damage. A push stops at obstacles and at the room edge, so it can never carry an actor through a doorway, whether the door is locked or not.
- **Proposed `context` keys:** `critical`, `source` and `index` exist today. v1 adds `damage_type`, `slot` (`melee`/`ranged`), `attacker` and `breakdown`, an array of `{step, delta}` that floating numbers and telemetry can read.
- **AC vs armour:** AC decides **whether** a hit lands, and armour DR decides **how much** gets through. Both exist on purpose.
- **Status ticks and `damage` effects** (1B: auto-hit, no AC) enter at step 4 with `context.source = "status:<id>"` or `"effect:<id>"`.

*Implemented (2B + 2C):* step 1–2 in `hit_enemy` / `hit_player` with the weapon's numbers from `Loadout.attack_profile()` (step 3's passive damage and attack bonuses are already inside the profile, so they are not added again in `apply_damage`). Enemy side of `apply_damage`: phase-roar invulnerability, `Enemies.mitigate()` (resistances, front guard, DR, 2C), ward and shield pools (2C), then the `shielded` status (2B); after the HP change: `Events.enemy_damaged`, `on_hit` (only for player attacks, `source == "player"`), death, `room_cleared`, then `on_kill` (credited for `player`, `status:` and `effect:` sources). Player side: dodge i-frames (which `evasive` sets) ignore the hit, `damage_taken_mult`, `shielded` absorbs, HP changes (status ticks do not start the 0.8 s hit i-frames), then the context `status` is applied (enemy attacks and hazards such as spore puddles, firebombs and floods) and `on_damage_taken` fires. Context keys added by 2B: `weapon_id`, `knockback` (px; applied by 2D's finalise step), `direction` (`knockback_direction` is kept as an alias), `effects` (the weapon's effect ids), `status`, `triggers` (false suppresses item triggers), plus `effect`/`status`/`applied_by` on effect and DoT damage. **Not yet:** `weakened` / `vulnerable` / `marked` (not in the data), `crit_threshold`, and the `breakdown` array.

### 6.1 Hit rule — hits always land (PR 3)

Real-time misses read as bugs: a nail visibly passed through a rat and nothing happened. Since PR 3 the d20 no longer decides *whether* an attack lands, only *how well*:

| Natural d20 | Total vs AC | Result | Damage | Feedback |
| --- | --- | --- | --- | --- |
| ≥ 21 − `crit_range` | any | **Critical** | weapon dice doubled | big yellow number, crit sparks, 50 ms hit-stop, `Events.critical_hit` (announcer) |
| 1 | any | **Graze** | ×`graze_mult` (0.5), rounded down, at least 1 | small grey number, half knockback |
| 2 … | total < AC | **Graze** | as above | as above |
| 2 … | total ≥ AC | **Hit** | full | white number |

- **Crit range.** `crit_range` is the number of d20 faces that crit: `feel.hit.crit_range_base` (1, a natural 20) + floor(max(0, DEX mod) × `crit_range_per_dex_mod`) + the content stat `crit_range`, clamped to 1 … `crit_range_max` (6). The starting DEX 15 (+2) gives 3, so 18–20 crit. The older `crit_threshold` stat still works: the profile takes the wider of the two. The profile exposes it as `attack_profile(...).crit_range`. Enemies use `feel.hit.enemy_crit_range` (1); the hound uses 1.
- **The same rule on the crawler.** Enemy strikes and bullets that touch the crawler always deal at least 1, unless it is invulnerable (dodge or hit i-frames, `evasive`). AC now trims damage rather than avoiding it, which raises incoming damage by about a quarter. The encounter rework (PR 4) and the balance pass rebalance around it.
- **Determinism.** Exactly one d20 per attack from `RunState.rng` (the hound's own `companion.rng`), then the damage dice, in the old order. The juice is RNG-free. `RPG.roll_to_hit` remains for legacy callers; new code uses `RPG.resolve_attack`, `RPG.graze_damage` and `RPG.crit_range`.
- **Gone:** the `MISS` floater and the "Missed X" log lines. The log reads "Crit / Graze / Hit X for N damage".
- **Expected damage.** Pistol (+4 to hit, d6 + 2) against AC 12 went from 3.75 to 4.97 per shot. With the 0.20 s cooldown, its sustained DPS went from 13.4 to 24.9.

## 7. Status effects

**Implemented as data (Wave 1B, `effects.json`):** see [CONTENT_RULES.md §4](CONTENT_RULES.md#4-statuses) for the full stacking rules.

*Implemented on actors (2B, [`status_system.gd`](../../game/scripts/status_system.gd)):* the crawler's map is `RunState.statuses` and each enemy's is `enemy["statuses"]`; `ItemSystem` ticks both every frame through `EffectResolver.tick_statuses`. Periodic damage goes through `combat.apply_damage` (`source = "status:<id>"`, damage type from the status tag: fire, toxic, else physical, so enemy resistances and DR apply). `slowed` / `hasted` scale the crawler's speed and each enemy's `speed` for its AI step; `hasted` also shortens both attack cooldowns. `stunned` blocks the crawler's movement and attacks and puts an enemy's AI into its 2C `stunned` state (interrupting a wind-up). `shielded` absorbs before HP on both sides. `evasive` holds the crawler's dodge i-frames, and every dodge applies it for the i-frame window (then `on_dodge` fires). `concealed` places a decoy where it was used: enemies path to it and their strikes land on it (projectiles already fired can still hit). Every rule below is implemented except the proposed statuses themselves. Markers are coloured pips above HP bars (`room_renderer.gd` `draw_status_markers()`), and the HUD lists the crawler's statuses with their time left.

| Status | Behaviour (1B defaults) |
| --- | --- |
| `burning` | 2 × stacks damage / 1.0 s, 3 s, stacks to 3 |
| `poisoned` | 1 × stacks / 1.0 s, 5 s, stacks to 5 |
| `bleeding` | 1 × stacks / 0.5 s, 3 s, stacks to 5 |
| `slowed` | move speed × 0.6, 1.5 s, refresh |
| `stunned` | cannot act, 0.6 s, cannot be chained |
| `shielded` | absorbs a 6-damage pool, 5 s |
| `hasted` | move speed × 1.3, attack cooldowns × 0.85, 3 s |
| `evasive` | invulnerable, 0.3 s (dodge i-frames) |
| `concealed` | untargetable, 3 s (decoy) |

**Proposed additions** (for enemies and hazards in 2C/2E; add them to `effects.json` in the same format):

| Status | Effect | Default | Stacking |
| --- | --- | --- | --- |
| `vulnerable` | incoming damage × 1.25 | 4 s | refresh |
| `weakened` | outgoing damage × 0.75 | 5 s | refresh |
| `marked` | +2 flat incoming damage | 6 s | refresh |
| `rooted` | cannot move, can attack | 1.5 s | refresh |

**Rules on top of 1B:**

- **Bosses** are immune to `stunned` and `rooted`, and `slowed` lasts half as long on them.
- **Elites** take half the duration of `stunned`.
- Each actor carries at most 6 distinct statuses.
- WIS reduces the duration of harmful statuses on the crawler by 10 % per positive modifier, to a minimum of 50 %.
- **Hazards** apply statuses through the same `apply_status` path, with `source = "hazard:<id>"`.
- The status icon row sits above the actor's HP bar.

## 8. Hit feedback

| Cue | Default | Notes |
| --- | --- | --- |
| Hit-stop | none on a normal hit, 50 ms crit, 60 ms kill (PR 3) | global time-scale freeze; at most 120 ms of hit-stop within any 0.5 s window |
| Flash | target sprite goes white for 0.06 s | the crawler flashes red when hit |
| Damage numbers | float up 12 px over 0.6 s; white normal, big yellow crit, small grey graze, red on the crawler, green heal | numbers within 0.1 s on the same target merge |
| Screen shake | crawler hit 2 px / 0.15 s, crit 1 px / 0.08 s, boss slam 4 px / 0.25 s | translation only, never rotation |
| Death burst | 16 particles plus a ring, 0.45 s, and a small shake | PR 3 |
| Room clear | doors-open sound + 0.4 s gold border pulse | |

Accessibility (3C): *Reduced flash* turns flashes into outlines, and *Screen shake* is a 0–100 % slider. Hit-stop stays on, because it carries timing information.

**Implemented in Wave 2D:** `scripts/fx.gd` holds the state (pure, no RNG). Combat owns `combat.fx` and calls `_feedback()` in the finalise step. Game freezes the simulation while `combat.hitstop` runs and simulates only the remainder of the frame that ends it. `room_renderer.gd` draws the cues in self-contained functions (`_draw_fx`, `_flash_modulation`, `_crawler_modulation`, `_draw_dodge_trail`, `feel_shake`). Values and deviations:

- **Hit-stop.** Only hits by the crawler stop time: 40 ms for a hit, 70 ms for a crit, 90 ms for a kill. A boss phase change gives 90 ms, the crawler being hit 50 ms, and a room clear 120 ms. Requests take the longest, not the sum, and stay within the 120 ms per 0.5 s budget; only the room clear is forced past it. DoT never stops time.
- **Flash.** 0.08 s. Enemies go HDR-white and the crawler red. The crawler also blinks during hit and dodge i-frames.
- **Damage numbers.** Gated by `settings.show_damage_numbers`. A crit is larger and yellow, a graze small and grey (PR 3; it replaced the grey `MISS`), DoT (`source = "status:*"`) is small, the crawler's numbers are red and heals green. Numbers on one target merge within 0.1 s.
- **Shake.** Hits 0.6 px / 0.06 s, crits and kills 1 px / 0.08 s, crawler damage 2 px / 0.15 s, boss phase changes and grace start 4 px / 0.25 s. It is scaled by `settings.screen_shake` and added to the grace shake as a renderer offset.
- **Death bursts.** 8 squares, 0.3 s, in the elite tint (else bone, red for bosses).
- **Room clear.** The 120 ms hit-stop, a ~1.1 s "ROOM CLEAR" HUD banner with the gold border pulse, doors fading open over 0.5 s, and an announcer `room_cleared` line. There is no sound yet (audio is Wave 3).

**PR 3 additions (`fx.gd`, `room_renderer.gd`, `combat.gd` `_feedback` / `_fire_juice`).** All of it is RNG-free (patterns come from salts and hashes) and honours the settings:

- **Hit-stop:** 0 ms for a normal hit, 50 ms for a crit, 60 ms for a kill, 50 ms when the crawler is hit, 90 ms for a boss phase, 120 ms room clear (`feel.hitstop`). *Reduced flash* caps it at 30 ms.
- **Numbers:** crit 18 px yellow (`#ffd84a`); graze 8 px grey (`#9aa3ad`); separate crawler styles for graze and crit.
- **Actors:** a 1 px dark outline on every enemy and the crawler, white hit flash, and a squash on hit (0.14 s, x +30 % / y −24 %, feet planted; halved with *Reduced flash*).
- **Shots:** crawler shots are warm and bright (trail, glow, white core) and drawn above actors. Enemy shots are magenta/red with a dark rim.
- **Guns:** a muzzle flash (0.06 s), an ejected shell (not for beams), 3 sparks per hit (6 on a crit) in the impact direction, and a recoil kick: the camera nudges `feel.juice.recoil_px` (1.5 px) along the aim, ×1.8 for heavy guns. Melee gives a 1 px kick. The kick scales with the *Screen shake* slider, and at 0 % it is off.
- **Kills:** a 16-particle burst with a ring and a 1.8 px / 0.12 s shake.
- **Low HP:** below `feel.juice.low_hp_fraction` (30 %) a red vignette pulses at 1.4 Hz. With *Reduced flash* it is steady.
- **Readability:** floor decals and small props are drawn at 12 px and dimmed. The barrel and skull-pile obstacles keep a dark footprint, and the barrels stay at full colour.

## 9. D-07 — Door lock and room persistence

**Implemented in Wave 2D** (`scripts/door_lock.gd`, a child node of Game; tunables in `feel.door_lock`). The lock emits `Events.doors_locked(room_id)` and `doors_unlocked(room_id, reason)`, where `reason` is `cleared`, `grace` or `failsafe`. `_enter_neighbor` refuses while the doors are sealed, and the HUD prompt reads *Sealed until clear*. Sealed doors are drawn with a red tint, an iron bar and a gold lock, and they fade open. Deviations:

- **Inside.** The crawler counts as "inside" when it is ≥ 24 px from *every linked doorway*, not from every wall, so hugging a far wall cannot keep the doors open.
- **Grace.** The grace unlock always wins. If grace ends by stabilising while hostiles live, the doors seal again.
- **Failsafe path test.** It uses plain grid connectivity, which is the enemy pathfinder's fallback, from the crawler's cell to each hostile's cell or a cell next to it. It runs every 0.25 s while sealed.
- **Failsafe despawn.** It emits no `enemy_killed` and no `room_cleared`, so no XP, clear grant or achievement is awarded. A despawned boss still sets `boss_defeated`, so the floor cannot softlock. The despawn is logged with `push_warning` and the `failsafe_despawns` telemetry counter.

**Proposed default (D-07):** doors lock until the room is cleared in rooms that contain hostiles, and never in safe rooms.

- **Locking kinds:** `normal`, `elite`, `boss`, and `trap` when it contains non-trap hostiles. **Never-locking kinds:** `start`, `guild_hall`, `exit`, `treasure`, `shrine`.
- **When doors lock:** 0.5 s after entry, once the crawler is ≥ 24 px inside the room. This stops door-camping without trapping a player who steps straight back out.
- **Dormancy:** enemies are dormant for 0.6 s after entry. They neither move nor attack, and their wind-up starts after this.
- **Unlock:** when the last non-trap hostile dies. Summons count as hostiles until their summoner and they are all dead.
- **Grace period:** all doors unlock as soon as the clock reaches 0 ([COLLAPSE_SYSTEM.md §6](COLLAPSE_SYSTEM.md#6-zero-clock-outcome--d-05)).
- **Failsafe:** if, for 15 s, no remaining hostile has a navigation path to the crawler and no damage has been dealt in either direction, those hostiles despawn, with no XP. This is logged as a generator bug.
- **Persistence:** cleared rooms stay cleared for the floor, as implemented. Because of the lock, a fight is never half-finished on revisit, except when it was abandoned during grace. Dropped loot persists.

## 10. Enemy telegraph rule

**Implemented in Wave 2C** for every enemy attack (data fields `wind_up`, `recovery` and `telegraph` ∈ `arc | line | circle | dash`; see [ENEMY_TIERS.md §8](ENEMY_TIERS.md#8-data-schema-enemiesjson-schema_version-2-implemented)). Room-entry dormancy (§9) is implemented too; the door lock followed in Wave 2D.

**Rule:** every enemy attack has a visible wind-up of at least **0.26 s at band I**. Validation tests enforce the per-band minimum ([ENEMY_TIERS.md §4](ENEMY_TIERS.md#4-stat-guardrails-per-band)): 0.26 / 0.23 / 0.21 / 0.19 / 0.17 s for bands I–V. Boss heavy attacks and any area attack need **≥ 0.4 s** at every band (`enemies.json` `ai.area_min_wind_up`). PR 3 shortened every wind-up by about 25 % from 0.35 / 0.30 / 0.28 / 0.25 / 0.22 and 0.5 s; both telegraph cues are unchanged.

- **Visible means two cues:** (1) the sprite tints or pulses (50 % blend to the attack colour), **and** (2) a shape cue that matches the hitbox:
  - melee: an arc or circle outline at reach;
  - ranged: a 1 px aim line;
  - charge: a lane rectangle;
  - area: a ground circle that fills up.
- **Direction lock:** melee attacks and charges track the crawler for the first 60 % of the wind-up, then lock. Ranged attacks lock their aim at 80 %.
- **Resolution at the end of the wind-up:** a melee attack checks its hitbox against the crawler's position *at that moment*. Stepping out of range or dodging makes it whiff. This replaces the prototype's instant range check.
- **Recovery:** ≥ 0.25 s after every attack, during which the enemy cannot attack again. This is the punish window.
- **Data:** each `attacks[]` entry gains `windup_s`, `recovery_s` and `telegraph` (`arc` | `circle` | `line` | `lane` | `area`).

## 11. RPG progression and skills

- **Keep the d20 core:** six abilities, modifier = floor((score − 10) / 2), proficiency +2 rising every 4 levels, 5e-style cumulative XP thresholds, HP 10 + CON mod plus max(1, 6 + CON mod) per level. All of this is implemented in `rpg_rules.gd`, and the state is held in `RunState`.
- **Level-up (gameplay rework PR 6): pick 1 of 3 cards.** The Wave 2F stat allocation (2 free points and 1 skill point per level, with Confirm / Save for later) is gone: `stat_points_per_level` and `skills.points_per_level` are 0. Each level instead does two things:
  1. **Auto stat growth.** Two abilities rise by 1 (cap 20), cycled by level from `perks.auto_stats` in `prototype_rules.json`: level 2 DEX + CON, 3 STR + CON, 4 DEX + WIS, 5 STR + INT, 6 CON + CHA, then the cycle repeats (`RunState.auto_stat_growth`). A CON rise heals by the max-HP gain. The level-up toast names the gains.
  2. **One pick.** The run freezes (state `LEVEL_UP`, the clock stops) and `character_menu.gd` shows `perks.cards` (3) cards built by the pure module `scripts/content/perk_offers.gd`. A multi-level XP award queues one pick per level (`RunState.pending_perk_picks`), shown one after another.
  - **Cards.** Each card rolls *r*: *r* < `stat_card_chance` (0.12) gives a **stat package** ("Training Montage", one of `perks.stat_packages`, e.g. +2 STR +1 CON; at most one per offer); *r* < 0.12 + `skill_card_chance` (0.12) gives a **skill rank** (a skill whose next rank is learnable now; at most one per offer; picking it learns the rank for free); otherwise a **perk**, drawn without replacement from the lootable passive items (`kind: passive`, not `no_loot`, `min_depth` ≤ depth, below `stack_max`). When no perk is left the card falls back to a stat package.
  - **Perk weight** = `rarity_weights[rarity]` (common 6, uncommon 4, rare 2, sponsored 0.6, epic 0.5, legendary 0.2) × (1 + `tag_match` (1.0) × the number of the perk's build tags you already own) × `synergy_complete` (2.5) if taking it switches a synergy on, or × `synergy_advance` (1.3) if it leaves a synergy one perk short. So builds snowball gently: a perk sharing two of your tags is 3× as likely, a synergy completer 2.5× more.
  - **Determinism.** The offer is seeded only by `hash("perk:<run seed>:<level>:<reroll index>")` (`PerkOffers.seed_for`), never `RunState.rng`: opening, rerolling or picking never shifts the combat dice, the same seed shows the same cards for the same picks, and the offer is a pure function of the state, so it can be recomputed at any time (tests and `tools/room_pace.gd` call it directly).
  - **Reroll.** One per level-up (`rerolls_per_level`), paid in credits: `reroll_cost` 10 + `reroll_cost_per_depth` 5 per floor below the first (10 / 15 / 20 ... credits). It redraws all three cards with the next reroll index. The button shows the price and greys out when you cannot afford it or already rerolled; the counter resets on every pick.
  - **Card face** (172 × 206 px, legible at 640×360): the rarity as a coloured strip across the top and border (`Inventory.RARITY_COLORS`; sponsored is pink), the kind (PERK / STATS / SKILL), name, build tags, the effect lines, the stack (`2/2` when it would be your second copy), and a teal **COMPLETES: <synergy>** or a dimmer **TOWARD: <synergy>** hint, and the perk's flavour line. Stat packages list `DEX 14 -> 16`; skill ranks list the next rank's effects. Focus starts on the first card; left/right (D-pad, stick, arrows) moves, A / Enter picks, the reroll button sits under the cards. The mouse works too.
  - A pick emits `Events.perk_chosen(kind, id)` and counts `perks_picked`; a perk goes through `Inventory.acquire` (so `item_picked_up`, `inventory_changed` and the synergy check fire as for a floor pickup). F9 (`debug_level_up`) awards the XP of one level, so it opens a pick too.
  - **Skills** still follow the [CONTENT_RULES.md §6](CONTENT_RULES.md#6-items-itemsjson-and-skills-skillsjson) model (`unlock_level`, `max_rank`, `prerequisites`, ranks that replace each other) but are now learned only from skill cards (`SkillSystem.learn_free` checks every rule except the point cost). The pause menu's **Skills** page lists the tree and rebinds the two ability slots; it no longer spends points.
  - **Deviation:** the earlier "draw 3 rank-ups" idea became the general card draw above; rank-ups are one card kind among three.
- **Perks** are the passive items of [CONTENT_RULES.md §6](CONTENT_RULES.md#6-items-itemsjson-and-skills-skillsjson): 38 lootable ones (50 items in all), each carrying build tags from `ContentDB.PERK_TAGS` (`projectile`, `melee`, `dodge`, `explosive`, `crit`, `kill`, `defense`, `show`, `economy`, `fire`, `bleed`, `orbital`, `chain`, `ricochet`). They come from level-up cards, chests, room rewards, sponsor crates and the boss loot box, and most change behaviour rather than a number:

  | Behaviour | Perks | Where it lives |
  | --- | --- | --- |
  | Projectile shape | Ricochet Floor Wax (wall bounces), Heat-Seeking Glue (homing), Snowball Rounds (grow with distance), Bowling-Ball Rounds (big, slow, heavy), Sewing-Needle Rounds (small, fast, rapid), Drill-Bit Tips (pierce), Closing Argument (the last shot of a burst crits) | `combat.gd` projectile update (`bounces`, `homing`, `growth`, `projectile_size`, `last_shot_crit`) |
  | On-kill bursts | Volatile Name Tags (explode), Shrapnel Coupons (shards), Live Studio Audience (explode at combo 5+), Novelty Vampire Straw (heal from the third kill of a streak) | effect ops `damage` in a radius, `spawn_projectiles`; condition `kill_streak_at_least`, `combo_at_least` |
  | Orbit and contact | Ceiling Fan Blades (two blades that cut and eat bullets), Linebacker Shoulder Pads (dodge rolls hit) | `build_system.gd` |
  | Defence | Return Policy (melee swings bat bullets back), Cardboard Cutout (a dodge leaves a decoy), Commercial-Break Shield (shield after 3 s of calm), Spite Battery, Hi-Vis Hazard Vest (melee attackers take 3) | `combat.gd` reflect, the decoy status, `calm_seconds_at_least`, target `attacker` |
  | Crits | Static Build-Up (crits chain lightning), Second Opinion (crits may stun), Overtime Clause (crits add clock), Hype Glasses (crit faces per ratings tier) | trigger `on_crit`, op `chain_damage`, `scale_by: ratings_tier` |
  | Dodge | Hot Soles (burning ground along the roll), Energy-Drink Reflexes (a dodge reloads the gun), Knockoff Running Shoes | `spawn_hazard` (ground fire that hurts only enemies), `cooldown_reduction` |
  | Show and economy | Crowd-Pleaser Trigger (attack speed per combo step), Syndication Deal (ratings never fall below Watchable), Sponsor Hotline (more sponsor crates), Tip Jar, Coupon Book (shop prices), Shop Vac (pickup magnet) | `show_director.gd`, `item_system.gd`, `scale_by: combo`, `grant_credits` |
  | Hazards and melee | Hazmat Permit (barrels hit harder and never hurt you), Party Favors (melee hits may pop), Serrated Lanyard (bleed) | `prop_system.gd`, `hazards.gd`, statuses |

  Copies stack up to `stack_max` (most perks 1, a dozen 2); the effect's `stacking` decides what a copy adds. `tests/perks_test.gd` drives every lootable perk through a table of probes, one per perk, and checks the observable behaviour.
- **Synergies** (`game/data/content/synergies.json`, `scripts/content/synergies.gd`): 12 named pairs or triples of build tags. A synergy is on while the owned perks cover each required tag **with a different perk** (one perk tagged `crit` + `chain` does not complete Storm Front alone). Active synergies join the loadout as `syn_` records with their own effects, so they use the same effect model.

  | Synergy | Needs | Does |
  | --- | --- | --- |
  | Powder Keg | projectile + explosive | 35 % of your shots burst for 2 around the target |
  | Pinball Wizard | ricochet + crit | +1 wall bounce and +1 crit face |
  | Scorched Earth | dodge + fire | every dodge ignites enemies within 40 px |
  | Blender | orbital + melee | +1 orbiting blade, blades cut 2 harder |
  | Storm Front | crit + chain | chain lightning jumps 2 more times |
  | Highlight Reel | crit + show | crits feed the ratings meter |
  | Bloodbath | kill + defense | every kill grants a 3-point shield for 6 s |
  | Fragmentation | kill + explosive | every kill throws 4 shrapnel shards |
  | Mirror Ball | melee + defense | melee swings bat enemy bullets back (twice as hard with Return Policy) |
  | Golden Parachute | show + economy | kills have a 25 % chance to pay 2 credits |
  | Fireworks Finale | projectile + explosive + show | kills add 1 s to the clock (4 s internal cooldown) |
  | Hit and Run | dodge + projectile | after every dodge you fire twice as fast for 1.5 s |

  `BuildSystem.refresh_synergies()` runs on every `inventory_changed`: a newly active synergy emits `Events.synergy_activated(id)`, logs a System line and shows a teal **SYNERGY: NAME** banner with its tags; one that switches off emits `synergy_deactivated`. The pause menu's **Inventory** page lists every synergy above the perks, active ones first and then the closest, each as `[ON]` or with its tags marked owned (`+tag`) or missing (`-tag`). The level-up cards hint at the synergy a perk would complete or advance.
- **Balance check** (`tools/room_pace.gd --perks none|greedy`, 8 seeds, the human-ish bot that never dodges; the crawler is levelled to 1 / 3 / 4 on arrival at floors 1 / 2 / 3 through the real level-up flow): mean seconds to clear a normal room on floors 1 / 2 / 3 are 13.2 / 16.8 / 19.5 when it takes only stat packages and 13.2 / 16.1 / 16.2 when a greedy picker takes the synergy-completing or most on-tag perk every time (p90 on floor 3: 28.3 → 22.9 s). On whole floors (`--floors`) the greedy build leaves the floor-3 exit with 224 s of 245 on the clock instead of 202 (minimum 194 vs 177), partly from Fireworks Finale's clock seconds. A good build is about 17 % faster by floor 3, which is noticeable without trivialising the floor; this PR 6 measurement is kept as history.
- **Perks after the PR 8 balance pass** ([BALANCE.md](BALANCE.md), 12 seeds, the dodging bot playing whole runs with real level-ups):
  - **Greedy vs random picks.** Taking the synergy-completing or rarest card every time wins 9 runs in 12; taking any card at random wins 8 in 12 and loses earlier (floors 3–5 rather than 5). Builds matter, but no build carries a run on its own.
  - **Boss fights** (full HP at the door): with greedy perks the competent bot takes 35–44 % of its HP from the floor 4–6 bosses; with stat cards only, 50–60 %. Fight times are about the same (43–56 s vs 60–62 s).
  - **Perk clock time is capped.** Sponsor Stopwatch, Overtime Clause and Fireworks Finale used to log their seconds as item time and added about 40 s a floor by floor 5 with greedy picks. Their `grant_time` now carries the reason `perk:<id>` and shares the per-floor earned-time cap (20 % of the start) with room clears and ratings ([COLLAPSE_SYSTEM §4](COLLAPSE_SYSTEM.md#4-starting-time--d-04)). Consumables and actives (`item:`) and skills (`skill:`) stay uncapped: they are used up or recharge.
  - **Melee builds are the slow ones.** The only competent runs that ran out of time had melee synergies (Blender, Mirror Ball) and slowed down in floor 5 rooms; a melee pass is a follow-up ([BALANCE §6](BALANCE.md#6-known-gaps)).
- **BuildSystem** (`scripts/build_system.gd`, child of Game) runs the per-frame perk mechanics that are not a single trigger: the kill streak (kills within `perks.kill_streak_window` 3 s of each other; taking damage ends it), calm seconds (since you last dealt or took damage), orbiting blades, dash damage and the pickup magnet. It draws no RNG, so seeded runs replay.
- **What each ability does** (INT, WIS and CHA are "reserved" in the prototype UI and are activated here):

  | Ability | Effect |
  | --- | --- |
  | STR | Melee to-hit and damage; +5 % knockback per positive mod |
  | DEX | Ranged to-hit and damage; AC |
  | CON | HP |
  | INT | Skill and effect magnitude +10 % per positive mod |
  | WIS | Stamina regen +10 % per positive mod; shorter harmful statuses (§7) |
  | CHA | Guild-hall prices −10 % per positive mod; +1 roll on the boss loot box at mod ≥ +3 |

- **Active skills** (`kind: active`, with `cooldown` and `stamina_cost`) are bound to 2 ability slots (`ability_1` Q / LB, `ability_2` F / LT; `skills.slots`; PR 6 renamed them from `use_skill_1/2` and folded the active item in, see §12). Passive skills are always on. *Implemented (2F):* a newly learned active takes the first free slot; the Skills page rebinds them. Using one checks `blocks_actions` (stunned), the slot's cooldown and `RunState.spend_stamina(stamina_cost)`, then runs the current rank's `on_use` effects through `EffectRunner.fire_skill()`, starts the rank's `cooldown` (a rank may override it) and counts `skills_used`. Cooldowns tick only while RUNNING and clear at every floor start. `cooldown_reduction` with `stat: skills` shortens them (Panic Mode's kill refund) and `stat: dodge` shortens the dodge gap. `skl_sidestep` is also a 40 px / 0.18 s dash (`skills.dashes`), through `player.start_dash()` + `combat.on_player_dodged()`, so `on_dodge` fires and its `evasive` status doubles as the dash's i-frames. `skl_mandatory_hype` slows enemies within 80 px, hastes the crawler and (rank 2) shields for 5. The HUD shows both slots with a cooldown sweep (or the active item's recharge arc) and greys a slot whose stamina cost is not affordable.
- **INT scaling (implemented, 2F):** every skill effect carries `magnitude_mult` = 1 + `skills.int_magnitude_per_mod` (0.1) per positive INT modifier (`Loadout.skill_magnitude_mult`, applied by `EffectResolver.scale_magnitude` in `collect_modifiers`). `add`, `heal`, `damage`, `cooldown_reduction` and positive status magnitudes multiply; `multiply` operations scale their distance from 1 (×0.9 → ×0.88 at INT 14); `set` and `grant_ticks` never scale. Item effects are not scaled.
- **Expected progression (guardrail):**

  | End of floor | 1 | 2 | 3 | 4 | 5 | 6 |
  | --- | ---: | ---: | ---: | ---: | ---: | ---: |
  | Crawler level | 3 | 4 | 4–5 | 5 | 6 | 7 |
  | Max HP (CON 14 → 16) | ≈ 28 | ≈ 36 | ≈ 45 | ≈ 50 | ≈ 58 | ≈ 67 |

  The XP values that produce these levels are in [ENEMY_TIERS.md §4](ENEMY_TIERS.md#4-stat-guardrails-per-band).

## 12. D-09 — Inventory and resources

**Proposed default (D-09):** **1 melee + 1 ranged + 1 active item + unlimited passives + 6 consumable stack slots**, and a single **stamina** resource. Mana is deferred. Inventory lives in `RunState.inventory`, and pickups emit `Events.item_picked_up` and `Events.item_used`. The item fields are defined in [CONTENT_RULES.md §6](CONTENT_RULES.md#6-items-itemsjson-and-skills-skillsjson).

| Slot | Count | Rules |
| --- | ---: | --- |
| Melee weapon | 1 | Picking up another swaps it (with `interact`), and the old weapon drops where the crawler stands |
| Ranged weapon | 1 | Same swap rule |
| Active item | 1 | Swap rule. Recharges by its `cooldown` and `cooldown_unit` (`seconds`, `rooms_cleared` or `floors`), with `charges` uses per recharge. Clock-touching actives never use `seconds` (1B rule). HUD shows the recharge |
| Passives | unlimited | Owned permanently; copies up to `stack_max` |
| Consumables | 6 slots | Each slot holds one item id, stacked to its `stack_max`. When all slots are full, picking up a new id prompts a swap |
| Stamina | 100 | Dodge 35; skills use their `stamina_cost`; regen per §3 |

- `swap_weapon` (bound in 1A) has no job under this default, because both weapon slots are always equipped. It is reserved for a possible spare-weapon slot (open question 8).
- Picking up an item never pauses the game. Its tooltip appears at 1.5× scale while the crawler stands on it.

**Implemented (Wave 2B), with deviations:**

- The inventory is the dictionary `RunState.inventory`, managed by `scripts/inventory.gd`: `melee`, `ranged`, `active` plus `active_state`, `passives` and `consumables` as `[{id, count}]` lists, the `selected` belt slot, `credits` and `effect_cooldowns`. Inventory changes emit `Events.inventory_changed`.
- Weapon and active swaps need `interact`. The old item drops at the crawler's feet as a pickup.
- Actives recharge in all three units (`seconds`, `rooms_cleared`, `floors`). `charges` is honoured, and the HUD shows a recharge arc.
- *(Superseded by PR 6, below: one consumable slot.)* The belt holds 6 slots. `C` (D-pad down) uses the selected slot, and `V` (D-pad right) moves to the next one. When the belt is full, a new id waits on the floor until `interact` swaps it for the selected slot.
- Passives and consumables are collected on contact. Weapons, actives and loot boxes need `interact`.
- **Credits** are the run currency: they come from kills (XP × 0.1, minimum 1) and room clears, and are spent at the guild-hall `shop`.
- The HUD shows weapons, the active item and the selected belt slot as compact slots in the left room margin, credits and statuses in the top strip (D-16), and a floor tooltip for pickups. The pause menu has an Inventory page.
- Stamina is Wave 2D's pool (§3). A dodge also applies the `evasive` status for its i-frame window and fires loadout `on_dodge` effects.
- **Deviation:** `swap_weapon` stays unused (removed in PR 6).
- **Deviation:** a passive already at `stack_max` stays on the floor instead of being picked up.

**Gameplay rework PR 6 (D-09 updated), current rules:**

| Slot | Count | Rules |
| --- | ---: | --- |
| Melee, ranged weapon | 1 each | Unchanged: `interact` swaps, the old weapon drops |
| Ability slots | 2 | Each holds a learned active skill **or** the active item (`RunState.skill_slots`, `SkillSystem.slots()`). The held active item always sits in exactly one slot: the first empty one, else slot 2 (the skill there is unslotted but stays learned; the Skills page rebinds it). `ability_1` / `ability_2` use whatever the slot holds; the active item keeps its recharge rules and `charges`. A pickup prompt says which slot it would take ("[E] Take X (replaces Y on ability 2)") |
| Perks | unlimited | The passive items (§11), copies up to `stack_max` |
| Consumable | **1** slot | `inventory.consumable_slots` 1 (was 6). The slot stacks one id to its `stack_max`; `use_consumable` (C / X) uses it. Another id waits on the floor with "[E] Swap X for Y"; the old stack drops where you stand. `next_consumable` is gone |
| Stamina | 100 | Unchanged |

- **Why:** the old layout spread four "use" actions (active item, two skills, belt plus belt cycling) over the controller, and the six-slot belt was rarely more than two deep. One consumable slot and two ability slots keep every action on a face button or shoulder, and the active item competes with skills for a slot, which is a real choice.
- **Rarity** (CONTENT_RULES §2) gains `sponsored` (pink `#ff7ad9`): perks from the show's sponsors. The depth curve gives it no weight, so ordinary room drops never roll it; the boss loot box, challenge, secret-room and ratings-bonus tables add a flat `sponsored` weight (`rarity_flat`), sponsor crates can hold a perk from the `sponsor_perk` table, and level-up cards draw it at weight 0.6.
- **Pickup card:** the NEW ITEM / NEW PERK card is a compact 150 × 40 px strip at the room's top-left corner (rarity edge, name, tags, the first effect line wrapped to two lines with an ellipsis), so it no longer runs off the right edge or collides with the toast feed.
- `swap_weapon` was removed (open question 8 is closed: no spare weapon slot).

## 13. Companions — D-10

**Status (royal cat rework): a companion is on by default.** The **Companion** setting (Cat / Off / Hound) picks it at each run start: **Her Royal Purrness** (`cmp_royal_cat`), a crowned tabby who follows, perches on the crawler's shoulder and fires homing magic missiles at the nearest visible enemy every 2 s, and who is **not targetable** (enemies ignore her, nothing damages her, she is never downed). The Scrap Hound below stays available as **Hound**. Her rules and numbers: [game/README.md → Companions](../../game/README.md#companions); tests: `game/tests/royal_cat_test.gd`. `companion.enabled` in `prototype_rules.json` is now a master switch (true).

**Wave 3E status, kept for the hound: prototype implemented behind `companion.enabled`.** The flag was `false` by default, so the vertical slice shipped with no companion, as D-10 proposed. Developers turn it on with the flag or the F8 key (`debug_toggle_companion`, keyboard only, for the session). Code: `game/scripts/companion.gd` (node), `companion_ai.gd` (pure AI), `companions.gd` (loader and validator), `game/data/companions.json` (schema v1). Tests: `game/tests/companion_test.gd`.

The one companion is the **Scrap Hound** (`cmp_scrap_hound`), an original, scrappy dungeon-bred hound. It has 16 HP (+3 per crawler level above 1), AC 13 and a speed of 118 px/s, against the crawler's 105.

Rules as built:

- **Follow.** It stays within `follow_distance` (28 px) of the crawler. Beyond 1.8 × that, or after a fight, it returns at 1.35 × speed. It uses the obstacle collision the crawler uses (axis sliding), with a grid path when it has no line of sight.
- **Leash.** It teleports beside the crawler (behind the crawler's aim, on a free cell in line of sight) in three cases: on every room entry, when it is more than `leash_distance` (170 px) away, or when it has made no progress for `stuck_seconds` (1.5 s).
- **Target selection.** It considers living enemies within `engage_radius` (160 px) **of the crawler**, in this order:
  1. the crawler's last target (`Combat.last_player_target`, set by damage with source `"player"`);
  2. else its current target, kept until 32 px beyond the radius;
  3. else the enemy nearest the companion.
- **Independent attacks.** The bite uses the enemies.json v2 attack schema: melee, 14 px reach, 0.15 s wind-up, 0.9 s cooldown, 0.2 s recovery, d4 + DEX, proficiency from the crawler's level, 6 px knockback.
  - It rolls d20 against the enemy's AC and deals damage with the companion's **own RNG**, seeded `RunState.seed ^ depth` at each floor start. `RunState.rng` is never consumed.
  - Damage goes through `Combat.apply_damage(foe, n, {source: "companion"})`. XP, per-kill credits and the kill counters go to the crawler, and `companion_kills` telemetry counts the kill.
  - Item `on_hit` and `on_kill` triggers do **not** fire, and companion hits cause no hit-stop.
- **Survivability.**
  - **Retargeting** (`EnemySystem.update_companion_target`). Every non-boss enemy with a melee, dash or area attack may switch to the companion; `targets_companion` in a definition overrides this. The check runs while the enemy is idle, every `retarget_interval` (1 s). It switches when the companion is within `retarget_radius` (64 px), is nearer than the crawler, and a hash roll of (instance id, evaluation count, `seed ^ depth`) comes in under `retarget_chance` (0.3). The roll uses no RNG stream.
  - **Hits.** Enemy strikes on the companion and enemy bullets that touch it go through `Combat.hit_companion()` (d20 against its AC, companion RNG), then 0.4 s of i-frames.
  - **Downed.** At 0 HP it is downed: enemies return to the crawler, and the downed hound is carried along on room changes. It revives at 50 % HP after the crawler stands within 24 px for 2 s, or by itself after 25 s. Every floor start revives it at full HP.
- **Commands.** Hold `interact` for 0.4 s with no interaction prompt showing to toggle between **stay** and **follow**.
  - In **stay** it holds its position and only bites enemies already in reach.
  - A room entry resets it to follow.
- **Buffs.** While it is up, the crawler gets +1 to `pickup_radius` through `Loadout.player_stats()`.
- **Presentation.**
  - **Sprite:** a generated 24×24 placeholder with four facings and a downed frame, plus an HP bar, a wind-up arc and the revive ring.
  - **HUD:** an HP pip (PAL, STAY or DOWN).
  - **Events:** `companion_spawned`, `companion_downed`, `companion_revived` and `companion_killed_enemy`.
  - **Announcer:** original lines through `announcement_requested` with literal text, so `announcer.json` is unchanged.

Deviations from the earlier foundation notes:

- It is its own pure module (`companion_ai.gd`), not the enemy AI with `faction: "ally"`. It reuses that module's pathing, line of sight and attack schema, but follower behaviour shares little with the enemy state machine.
- When stuck it **teleports** beside the crawler after 1.5 s. The earlier note had it despawn after 5 s and respawn at the next room entry.
- It never blocks doors, the crawler's attacks never touch it (so there is no knockback from the crawler), and it costs no collapse time. All three hold.
- **Not built:**
  - statuses on the companion (`StatusSystem` targets stay `"player"` or an enemy);
  - ground hazards, puddles, death bursts and pulls hitting it;
  - enemy strikes cleaving both the crawler and the companion (a strike hits only its chosen target);
  - more than one companion;
  - equipment and skill interactions;
  - a settings or title-screen toggle (Wave 3C owns settings).

## 14. Open questions

1. ~~Do d20 misses feel bad in real time?~~ Resolved in PR 3: hits always land, and a roll below the AC grazes for half (§6.1).
2. Should stamina also gate sprinting? (Default: no sprint.)
3. Should melee be able to deflect projectiles (a timed active frame destroys an enemy projectile)? (Default: no in v1; candidate skill.)
4. Should wall-slam knockback deal damage? (Default: no; candidate passive.)
5. Should active items recharge by time or by room clear? (Default: time; content can opt into charges.)
6. Should gamepad aim assist ship? (Default: off; an 8° option is a later candidate.)
7. Should the level cap stay at 20 when the slice tops out at about 7? (Default: yes; no change needed.)
8. ~~Should there be a spare weapon slot that `swap_weapon` cycles?~~ Resolved in PR 6: no; `swap_weapon` was removed.
