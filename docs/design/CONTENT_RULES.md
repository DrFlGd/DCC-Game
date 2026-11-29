# Content rules: weapons, items, skills, effects and loot

**Status:** Wave 1B content layer, **wired into play in Wave 2B**: weapons drive the crawler's attacks, items are carried in an inventory, statuses tick on actors, every trigger except `on_dodge` fires, and loot drops from rooms, chests, the boss loot box and the guild shop. Skills (Wave 2F) still need their PR; `Loadout.current()` already reads `RunState.skills`. The gameplay rework's PR 6 (builds) added `synergies.json`, the `sponsored` rarity, build tags on every lootable passive (a **perk**), the `on_crit` trigger, the `attacker` target, five operations, five conditions and `scale_by` (marked *PR 6* below). Section 10 lists what is still missing.

All content is plain JSON under [`game/data/content/`](../../game/data/content/). You can add or rebalance content without touching GDScript, as long as you use the fields described here. When you run the content test, every file is checked against these rules.

| File | Holds |
| --- | --- |
| [`effects.json`](../../game/data/content/effects.json) | Stat vocabulary, status definitions, and every reusable **effect** record |
| [`weapons.json`](../../game/data/content/weapons.json) | Melee and ranged weapons |
| [`items.json`](../../game/data/content/items.json) | Active, passive and consumable items |
| [`skills.json`](../../game/data/content/skills.json) | Skills with ranks and prerequisites (learned from level-up cards since PR 6) |
| [`synergies.json`](../../game/data/content/synergies.json) | *PR 6:* named synergies: 2–3 build tags that switch on extra effects (section 9) |
| [`loot_tables.json`](../../game/data/content/loot_tables.json) | Rarity curve by depth and drop tables by context |

| Module | Purpose |
| --- | --- |
| [`content_db.gd`](../../game/scripts/content/content_db.gd) | `load_all()`, `validate(db)`, lookups (`weapon`, `item`, `skill`, `effect`, `status`), `loadout()`, `attack_profile()` |
| [`effect_resolver.gd`](../../game/scripts/content/effect_resolver.gd) | `collect_modifiers`, `apply_stat_modifiers`, `apply_status`, `tick_statuses`, `evaluate_condition`, shields, cooldowns |
| [`loot_rules.gd`](../../game/scripts/content/loot_rules.gd) | `roll(db, table_id, seed, depth, room_id, salt)`: deterministic drops |
| [`content_test.gd`](../../game/tests/content_test.gd) | Validation, counts, stacking, ordering, expiry, conditions, cycles, loot determinism |

**Gameplay integration (Wave 2B):**

| Module | Purpose |
| --- | --- |
| [`inventory.gd`](../../game/scripts/inventory.gd) | `RunState.inventory`: weapon/active slots, passives, the 6-slot belt, credits, swap rules, active recharge |
| [`loadout.gd`](../../game/scripts/loadout.gd) | `Loadout.current()`: the single place effects are gathered (inventory + `RunState.skills`); passive stats and attack profiles |
| [`status_system.gd`](../../game/scripts/status_system.gd) | Status maps on the crawler (`RunState.statuses`) and enemies (`enemy["statuses"]`), ticking, flags, shields |
| [`effect_runner.gd`](../../game/scripts/effect_runner.gd) | Fires a trigger and executes the operations (heal, damage, statuses, clock time, cooldown reduction) |
| [`pickups.gd`](../../game/scripts/pickups.gd) | Floor loot persisted in `room_states[id].pickups` |
| [`item_system.gd`](../../game/scripts/item_system.gd) | The Game child that runs all of the above each frame: loot sources, loot box, active item, consumables, shop |
| [`inventory_test.gd`](../../game/tests/inventory_test.gd), [`items_combat_test.gd`](../../game/tests/items_combat_test.gd) | Inventory, loot, shop, attack patterns, statuses and triggers in the live game |

Run the checks from the repository root:

```sh
godot --headless --path game --script res://tests/content_test.gd
```

A problem is reported as `<id>: <what is wrong>`, for example `wpn_broken_spoon: unknown effect 'fx_missing_effect'` or `wpn_broken_spoon: damage_die=0 outside 1..20`.

---

## 1. Ids and naming

- Every record has an `id` in **snake_case**: lowercase letters, digits and single underscores.
- The prefix shows the record type:

| Prefix | Type | Example |
| --- | --- | --- |
| `wpn_` | weapon | `wpn_mop_pike` |
| `itm_` | item (active, passive or consumable) | `itm_spite_battery` |
| `skl_` | skill | `skl_open_wounds` |
| `fx_` | effect | `fx_bleed_on_hit_25` |

- Status ids have no prefix (`burning`, `slowed`).
- Ids must be unique within a file. Never rename a shipped id; add a new one instead, because ids will be stored in save files and loot history.
- Effect ids should describe what the effect does, not who owns it, so they can be reused: `fx_heal_on_kill_2`, not `fx_vampire_straw_effect`. Rank-specific skill effects are the exception (`fx_iron_gut_2`).
- Display text (`name`, `description`) is free text. Flavour must be **original**: a sardonic dungeon "System" voice, sponsors, loot boxes, audiences, achievements. Never use character names or lines from the books.

## 2. Rarity tiers

| Tier | Intended role | Earliest typical depth |
| --- | --- | --- |
| `common` | Baseline tools, cheap consumables, starter gear | 1 |
| `uncommon` | Build-defining but modest: first synergy pieces | 1 |
| `rare` | Strong synergy pieces, multiplicative effects | 2–3 |
| `epic` | Build capstones, unusual attack patterns | 4+ |
| `legendary` | Run-warping, build-agnostic; never required | 6+ |
| `sponsored` | *PR 6:* perks "from the show's sponsors": show and economy pieces with a twist. Pink (`#ff7ad9`) on every card and pickup | any (special sources only) |

*PR 6:* `sponsored` has **no weight on the depth curve** (section 7), so ordinary tables never roll it. It comes from tables with a `rarity_flat` weight (boss loot box 12, ratings bonus 10, secret room 6, challenge room 4, `sponsor_perk` 30), from sponsor crates (the `perk` contents kind rolls `sponsor_perk`) and from level-up cards (weight 0.6 against common 6, COMBAT_AND_RPG §11). Perks may use any rarity in `ContentDB.PERK_RARITIES`.

`min_depth` on a record is a hard floor: below it, the record can never drop. The loot curve (section 7) controls how often each rarity appears at a given depth.

## 3. The effect model

Every gameplay rule on a weapon, item or skill is an **effect** record in `effects.json`. Records reference effects by id, so one effect can be shared ("25% bleed on hit" is defined once).

An effect reads as: **when** `trigger` fires, **if** `condition` holds, do `operation` to `target` with `magnitude` for `duration`, combining with copies by `stacking`, at most once per `cooldown`.

| Field | Required | Meaning |
| --- | --- | --- |
| `id` | yes | `fx_...` |
| `trigger` | yes | When it fires; see the trigger table |
| `condition` | no | Object of extra requirements, all of which must hold (AND) |
| `target` | yes | `self`, `target` (the enemy hit or killed), `enemies_in_radius`, `projectile`; *PR 6:* `attacker` (the enemy whose strike or bullet hurt you; `on_damage_taken` only) |
| `radius` | for `enemies_in_radius` | World pixels, 8..544 (one tile = 16px, a room = 544×288px) |
| `operation` | yes | What it does; see the operations table |
| `stat` | for stat operations | A key from the `stats` list in `effects.json` |
| `status` | for status operations | A status id |
| `apply` | for `spawn_projectile_modifier` | `add` (default) or `multiply` |
| `magnitude` | yes | The number the operation uses |
| `die` | no, heal/damage only | Adds 1d`die` to `magnitude` (rolled through `rpg_rules.gd`) |
| `duration` | yes | Seconds. `0` = permanent while equipped (passives) or instant. Must be > 0 for `apply_status` |
| `stacking` | yes | `refresh`, `ignore` or `stack_count:N` |
| `cooldown` | no | Seconds before the same source can fire this effect again (internal cooldown) |
| `interval` | for `periodic` | Seconds between firings |
| `scale_by` | no, *PR 6* | Passive `add` / `multiply` only: scale the magnitude by the current `combo`, `ratings_tier` (index, Dead Air = 0) or `kill_streak`, capped at `scale_cap` (1..99). `add` multiplies the magnitude; `multiply` scales its distance from 1 (×0.96 at combo 5 → ×0.80). At 0 the effect contributes nothing |
| `count`, `speed`, `range`, `jumps` | for the PR 6 ops | See the operations table |
| `visual` | no, *PR 6* | `blast` or `fire`: draws a ring where a radius effect lands (pure presentation) |
| `description` | yes | One designer-readable sentence. UI tooltips and level-up cards use it |

### Triggers

| Trigger | Fires when |
| --- | --- |
| `passive` | Always on while owned. Re-evaluated whenever stats are recomputed (conditions like low HP switch it on and off) |
| `on_hit` | Your attack hits an enemy (once per projectile or pellet, once per enemy hit by a swing) |
| `on_kill` | You kill an enemy |
| `on_damage_taken` | You lose HP (after shields) |
| `on_room_enter` | You enter a room (each entry) |
| `on_room_clear` | The last enemy in a room dies |
| `on_use` | You activate the item or skill, or drink the consumable |
| `on_dodge` | You perform a dodge (see `skl_sidestep`) |
| `on_level_up` | You gain a level |
| `periodic` | Every `interval` seconds while owned |
| `on_crit` | *PR 6:* one of your attacks lands a critical hit (fires after its `on_hit`; `target` is the enemy hit) |

### Operations

| Operation | Uses | Effect |
| --- | --- | --- |
| `add` | `stat`, `magnitude` | Adds to a stat (negative values subtract) |
| `multiply` | `stat`, `magnitude` | Multiplies a stat. Must be in (0, 10]; `0.9` = 10% lower |
| `set` | `stat`, `magnitude` | Forces a stat to a value. **With `status` instead of `stat`, sets that status's stack count; `0` removes it (cleanse)** |
| `heal` | `magnitude`, optional `die` | Restores HP |
| `damage` | `magnitude`, optional `die` | Deals damage directly. **It auto-hits: no d20 roll and no AC** |
| `apply_status` | `status`, `duration`, `magnitude` | Applies a status; see section 4 |
| `grant_time` | `magnitude` (1..60, whole seconds) | Adds seconds back to the collapse clock (PR 5; was `grant_ticks`, 1..5 ticks). Must target `self` |
| `spawn_projectile_modifier` | `stat` from `projectile_stats`, `apply`, `magnitude` | Changes projectiles you fire (pierce, count, speed, spread, range, knockback, damage) |
| `cooldown_reduction` | `stat` from `cooldown_keys`, `magnitude` (seconds) | Instantly takes seconds off running cooldowns: `melee`, `ranged`, `items`, `skills`, `dodge`, `all` |
| `spawn_projectiles` | `count` (1..12), `speed` (40..600), `range` (16..600), `magnitude` (the damage die, 1..20) | *PR 6:* fires `count` player shards evenly around the target (or you), each dealing 1d`magnitude`. Shards never trigger `on_hit` effects, so they cannot chain into themselves |
| `spawn_hazard` | `radius` (4..96), `duration` (0.1..20 s), `interval` (0.1..5 s), optional `count` (1..8) and `status` | *PR 6:* places `count` ground patches (spaced along the direction of travel, e.g. the dodge path for `on_dodge`) that damage and/or apply `status` to **enemies only** every `interval` |
| `chain_damage` | `magnitude` (1..99), `jumps` (1..10), `radius`, optional `status` | *PR 6:* lightning jumps from the target to the nearest unhit enemy within `radius`, `jumps` times. Must target `target`. The `chain_jumps` stat adds jumps |
| `grant_credits` | `magnitude` (whole, 1..50) | *PR 6:* pays credits. Must target `self` |
| `add_ratings` | `magnitude` (0 < p ≤ 20) | *PR 6:* adds points to the ratings meter (tier banners and mid-fight drops react as to a style event; the combo is untouched). Must target `self` |

**Stat order is fixed:** for any stat, all `add`s are applied first, then all `multiply`s, then `set` (the last `set` wins). So `+10` and `x2` on a base of 100 always gives 220, whatever the order of your items.

**Stats** (the `stats` list in `effects.json`): the six abilities `STR DEX CON INT WIS CHA`; `max_hp`, `ac`, `move_speed`; `attack_bonus` (to-hit); `damage_bonus`, `melee_damage_bonus`, `ranged_damage_bonus`; `melee_cooldown`, `ranged_cooldown` (seconds; multiply them by less than 1 to attack faster); `melee_reach`, `arc_degrees`, `projectile_speed`, `projectile_count`, `spread_degrees`, `pierce`, `knockback`, `range`; `crit_threshold` (natural roll needed to crit, 20 by default; it widens the crit range to 21 − threshold faces); `crit_range` (extra d20 faces that crit, added to the DEX-based range; gameplay rework PR 3, see [COMBAT_AND_RPG §6.1](COMBAT_AND_RPG.md#61-hit-rule--hits-always-land-pr-3)); `dodge_cooldown`, `damage_taken_mult`, `heal_mult`, `xp_mult`, `pickup_radius`. *PR 6 projectile stats* (also in `projectile_stats`): `bounces` (wall ricochets), `homing` (turn rate, ×180°/s, after 0.2 s), `growth` (+1 damage and +25 % size per 100 px per point), `projectile_size` (size multiplier, 0.3..4). *PR 6 build stats* (read by `Loadout.player_stats()` and the systems): `orbitals` and `orbital_damage` (blades), `reflect` (melee swings bat bullets back; 2 doubles their damage), `dash_damage`, `magnet` (px), `ratings_floor` (tier index the meter cannot fall below), `sponsor_drop_rate`, `barrel_damage_mult`, `barrel_immune`, `last_shot_crit`, `chain_jumps`, `shop_discount` (fraction, capped at 0.75). Some stats do nothing yet; see section 10. To add a new stat, add it to the list **and** ask for integration code: a stat name alone does not implement anything.

### Conditions

All keys are optional and are combined with AND. An unknown key fails validation, and at runtime it is treated as false.

| Key | Value | True when |
| --- | --- | --- |
| `chance` | 0 < p ≤ 1 | A seeded roll succeeds. It is rolled **last**, only if every other key passed |
| `hp_below_pct` / `hp_above_pct` | 0..100 | Your HP percentage is below or above the value |
| `slot` | `melee` / `ranged` | The triggering attack used that slot |
| `status_present` / `status_absent` | status id | The target has, or lacks, that status |
| `target_tag` / `weapon_tag` | string | The target or your weapon has that tag |
| `clock_below` | 1..600 | The collapse clock has fewer seconds left than the value (PR 5; was `ticks_below`) |
| `depth_at_least` | 1..99 | You are at least this deep |
| `room_kind` | string | You are in this room kind (`normal`, `boss`, `guild_hall`, ...) |
| `nearby_enemies_at_least` | 1..99 | At least this many enemies are close by (integration defines "close") |
| `kill_streak_at_least` | 1..99 | *PR 6:* your kill streak (kills within 3 s of each other, `perks.kill_streak_window`; taking damage ends it) is at least this |
| `combo_at_least` | 1..99 | *PR 6:* the ratings combo is at least this |
| `ratings_tier_at_least` | 0..9 | *PR 6:* the ratings tier index (Dead Air = 0) is at least this |
| `calm_seconds_at_least` | 0.1..60 | *PR 6:* this many seconds have passed since you last dealt or took damage |
| `damage_kind` | `strike`, `projectile`, `hazard`, `status` | *PR 6 (`on_damage_taken`):* what hurt you |

Enemy tags live in `enemies.json` (`enemies.<id>.tags`, e.g. `beast`, `vermin`, `armored`, `construct`, `fungus`, `humanoid`) and are copied onto each live enemy dictionary as `tags` (elites add `elite` and their modifier's tags). Pass them to the resolver as `context.target_tags`.

### Stacking

`stacking` controls two things:

1. **How many copies of the same effect id count.** `refresh` and `ignore` count once; `stack_count:N` counts up to N copies. Two Hazard Vests (`fx_ac_plus_1`, `stack_count:2`) give +2 AC, but a third adds nothing.
2. **How an applied status combines** with one already on the target (next section).

*PR 6, perks:* a perk's copies (up to the item's `stack_max`) count as that many copies of each of its effects, so `stack_max` and the effect's `stacking` must agree: `stack_count:2` on the effects of a `stack_max: 2` perk. A perk at `stack_max` is never offered on a level-up card and stays on the floor. Synergy effects count once (`ignore`), however many perks satisfy the synergy. `tests/perks_test.gd` checks the stack of every stackable perk.

## 4. Statuses

Statuses are defined in `effects.json` under `statuses`. An `apply_status` effect names one and can override its duration, magnitude and stacking. An effect `magnitude` or `duration` of 0 means "use the status default".

| Status | Kind | Behaviour | Default stacking |
| --- | --- | --- | --- |
| `burning` | debuff | magnitude × stacks damage every 1.0s | `stack_count:3` |
| `poisoned` | debuff | magnitude × stacks damage every 1.0s, lasts longer | `stack_count:5` |
| `bleeding` | debuff | magnitude × stacks damage every 0.5s | `stack_count:5` |
| `slowed` | debuff | `move_speed` × 0.6 | `refresh` |
| `stunned` | debuff | Cannot move or attack (`blocks_actions`) | `ignore` (cannot be chained) |
| `shielded` | buff | magnitude is a pool of damage absorbed before HP; removed when empty | `refresh` |
| `hasted` | buff | `move_speed` × 1.3, both attack cooldowns × 0.85 | `refresh` |
| `evasive` | buff | Ignores hits (`invulnerable`; dodge i-frames) | `ignore` |
| `concealed` | buff | Enemies lose you and attack your decoy (`untargetable`) | `ignore` |

Stacking rules when the status is **already active**:

- `ignore`: nothing changes.
- `refresh`: remaining time becomes the longer of what is left and the new duration (a refresh never shortens a status). Magnitude becomes the larger of the two.
- `stack_count:N`: adds one stack, up to N, and refreshes as above. Damage per tick is magnitude × stacks.

Periodic ticks fire every `tick_interval`. A tick that lands exactly on expiry still fires, so a 3-second burn with a 1-second interval ticks 3 times. Status fields: `name`, `kind` (`buff`/`debuff`), `periodic` (`none`/`damage`/`heal`), `tick_interval`, `default_magnitude`, `default_duration`, `default_stacking`, `stat_modifiers` (a list of `{stat, operation, magnitude}`), `flags` (`blocks_actions`, `absorbs_damage`, `invulnerable`, `untargetable`), `tags`, `description`.

## 5. Weapons (`weapons.json`)

Weapons only change the inputs to the existing d20 rules in [`rpg_rules.gd`](../../game/scripts/rpg_rules.gd); they never bypass them:

- **To hit:** d20 + ability modifier + proficiency (+ `attack_bonus` modifiers) against the target's AC. A natural 20 crits and doubles the dice.
- **Damage:** 1d`damage_die` + ability modifier + `damage_bonus` (+ `damage_bonus` / `melee_damage_bonus` / `ranged_damage_bonus` modifiers), minimum 1.
- Multi-projectile weapons roll the d20 (crit, graze or hit; every contact lands since PR 3) and damage **per projectile**.

| Field | Melee | Ranged | Notes |
| --- | --- | --- | --- |
| `id`, `name`, `description`, `sprite`, `tags` | ✓ | ✓ | `sprite` is a placeholder path; no art is required yet |
| `slot` | `melee` | `ranged` | |
| `attack_pattern` | `arc`, `thrust`, `spin` | `single`, `spread`, `burst`, `beam` | All implemented (2B). `beam` = one hitscan tick along `range` per `cooldown` while held |
| `damage_die` | ✓ | ✓ | Whole number 1..20 (normally 4/6/8/10/12) |
| `damage_bonus` | ✓ | ✓ | -5..10, added on top of the ability modifier |
| `ability` | ✓ | ✓ | `STR` or `DEX` |
| `cooldown` | ✓ | ✓ | Seconds between attacks, 0.05..5 |
| `reach` | ✓ | | Pixels from the player's centre, 8..96 (enemy radius is added at hit time) |
| `arc_degrees` | ✓ | | Full width of the swing, 1..360. 127° is the prototype's 0.45 dot-product test |
| `range` | | ✓ | Pixels travelled before the shot expires; lifetime = range ÷ speed |
| `projectile_speed` | | ✓ | Pixels per second, 40..600 (0 is allowed for beams) |
| `projectile_count` | | ✓ | Projectiles per shot, 1..12 |
| `spread_degrees` | | ✓ | Total fan angle for `spread`, or random jitter for `burst` |
| `burst_count`, `burst_interval` | | `burst` only | Shots per trigger pull, seconds between them |
| `knockback` | ✓ | ✓ | Push impulse in pixels, 0..200 |
| `pierce` | ✓ | ✓ | Extra enemies passed through (for thrusts: enemies in a line) |
| `rarity`, `min_depth` | ✓ | ✓ | |
| `effects` | ✓ | ✓ | Effect ids. Weapons may only use `passive`, `on_hit`, `on_kill` and `periodic` triggers |
| `adaptation_type` | ✓ | ✓ | `original` or `adapted`. `canon` requires a `source_reference` and is not used in the starter pool |
| `synergy_notes`, `value` | optional | optional | `value` is a placeholder shop price |

**Prototype baseline:** the current shot is 215 px/s, 0.28s, d6 DEX, 2s lifetime. The current swing is 32px reach, 0.5s, d6 STR, about a 127° arc. `wpn_nail_pistol` and `wpn_crowbar` reproduce these exactly, and since Wave 2B the attacks are read from data (the only difference: 127° gives a dot threshold of 0.446 instead of the prototype's 0.45, i.e. 0.25° wider per side). Every other weapon sits within about ×0.5–×2 of those numbers.

### Starter weapons

| Id | Pattern | Dice | Reach/range | Cooldown | Rarity | Identity |
| --- | --- | --- | --- | --- | --- | --- |
| `wpn_crowbar` | arc 127° | d6 STR | 32 | 0.50 | common | Baseline starter |
| `wpn_box_cutter` | arc 100° | d4 DEX | 26 | 0.36 | common | Fast blade, 25% bleed |
| `wpn_demolition_maul` | arc 160° | d10+1 STR | 36 | 0.85 | uncommon | Two-handed cleave, 10% stun, big knockback |
| `wpn_mop_pike` | thrust 40° | d8 STR | 48 | 0.62 | common | Reach, pierces 2 |
| `wpn_novelty_flail` | spin 360° | d6+1 STR | 30 | 0.90 | rare (depth 2) | All-around, 35% slow |
| `wpn_nail_pistol` | single | d6 DEX | 430 | 0.28 | common | Baseline starter |
| `wpn_confetti_scattergun` | spread 4×40° | d4 DEX | 170 | 0.80 | uncommon | Close-range shotgun |
| `wpn_siege_crossbow` | single | d10+2 DEX | 420 @150px/s | 1.10 | uncommon | Slow heavy bolt, pierces 2, slows |
| `wpn_staple_rifle` | burst 3 | d4 DEX | 320 | 0.75 | rare (depth 3) | Burst, 20% poison |
| `wpn_laser_pointer` | beam | d4 DEX | 200 | 0.20 | epic (depth 4) | Placeholder beam, 15% ignite |

## 6. Items (`items.json`) and skills (`skills.json`)

### Items

Items use the same metadata as weapons (`id`, `name`, `rarity`, `min_depth`, `effects`, `tags`, `sprite`, `description`, `adaptation_type`, `synergy_notes`, `value`), plus:

| Field | Meaning |
| --- | --- |
| `kind` | `active` (reusable, has a cooldown), `passive` (always on), `consumable` (used up) |
| `cooldown` | Actives: recharge amount, in `cooldown_unit`. Must be > 0 for actives |
| `cooldown_unit` | `seconds` (≤600), `rooms_cleared` (≤20) or `floors` (≤5). Anything that touches the collapse clock should recharge on rooms or floors, never on seconds, so standing still cannot farm it |
| `charges` | Uses per recharge (actives) or uses per item (consumables, normally 1) |
| `stack_max` | How many copies can be carried (consumables) or owned (passives) |
| `balance_flags` | Optional warnings for reviewers, e.g. `collapse_clock` |

Rules: actives need at least one `on_use` effect; consumable effects must **all** be `on_use`; passives may not have `on_use` effects.

Starter items: actives `itm_time_pouch`, `itm_floor_stomp`, `itm_fan_club_decoy`, `itm_safety_button`; passives `itm_hazard_vest`, `itm_knockoff_sneakers`, `itm_serrated_lanyard`, `itm_lighter_bandolier`, `itm_ricochet_wax`, `itm_spite_battery`, `itm_vampire_straw`, `itm_last_gasp_adrenaline`, `itm_sponsor_stopwatch`, `itm_golden_trophy`; consumables `itm_bandage_roll`, `itm_sponsored_medkit`, `itm_sketchy_antidote`, `itm_speed_draught`, `itm_tick_shard`, `itm_party_popper`.

### Perks (PR 6)

Every passive item without the `no_loot` tag is a **perk**: it can be offered on a level-up card (COMBAT_AND_RPG §11) and dropped by loot tables. The content test enforces two extra rules for perks: at least one **build tag** from `ContentDB.PERK_TAGS` in `tags`, and a rarity from `PERK_RARITIES`.

| Build tag | Means | Example perks |
| --- | --- | --- |
| `projectile` | Changes your shots | Drill-Bit Tips, Heat-Seeking Glue, Snowball Rounds |
| `melee` | Changes your swings | Return Policy, Party Favors, Second Opinion |
| `dodge` | Fires on or changes the dodge | Hot Soles, Cardboard Cutout, Energy-Drink Reflexes |
| `explosive` | Area bursts | Volatile Name Tags, Hazmat Permit, Spite Battery |
| `crit` | Rewards critical hits | Static Build-Up, Closing Argument, Hype Glasses |
| `kill` | Fires on kills | Shrapnel Coupons, Novelty Vampire Straw, Tip Jar |
| `defense` | Shields, thorns, armour | Hi-Vis Hazard Vest, Commercial-Break Shield |
| `show` | Ratings, combo, clock | Crowd-Pleaser Trigger, Syndication Deal, Overtime Clause |
| `economy` | Credits and shops | Coupon Book, Shop Vac, Sponsor Hotline |
| `fire`, `bleed` | Damage over time | Lighter-Fluid Bandolier, Serrated Lanyard |
| `orbital`, `chain`, `ricochet` | One mechanic each | Ceiling Fan Blades, Static Build-Up, Ricochet Floor Wax |

Other tags (`mobility`, `risk`, `utility`, ...) are free text and do not count for synergies or card weights. A perk's `min_depth` keeps it off cards and tables above that depth. Write a perk so that it **changes what you do**, not only a number: a new projectile behaviour, a trigger with a visible result, or a condition the player plays toward (a streak, the combo, calm). Prefer new effects with `visual` or a projectile change, so the effect is visible on screen. The 38 perks are listed in [COMBAT_AND_RPG §11](COMBAT_AND_RPG.md#11-rpg-progression-and-skills); `tests/perks_test.gd` has one probe per perk and fails when a lootable perk has none, so a new perk needs a probe too.

### Skills

| Field | Meaning |
| --- | --- |
| `kind` | `active` (activated, has a cooldown) or `passive` |
| `max_rank` | 1..5 |
| `ranks` | Exactly `max_rank` entries. Each is `{ "effects": [...] }` and may override `cooldown`. A rank **replaces** the previous rank's effects; it does not add to them, so list everything the rank should do |
| `cost` | Skill points per rank, 1..5 |
| `unlock_level` | Character level needed to take rank 1 |
| `prerequisites` | List of `{ "skill": "skl_...", "rank": N }`. Cycles are rejected |
| `cooldown`, `stamina_cost` | Actives only. Stamina is the Wave 2D pool (`RunState.spend_stamina`); `skill_system.gd` spends it and runs the cooldown (Wave 2F) |

Starter tree:

```
skl_iron_gut (L1) ──► skl_mandatory_hype (L3, active)
skl_brawler  (L1) ──► skl_open_wounds    (L3)
skl_steady_aim (L1, rank 2) ──► skl_arson_enthusiast (L4)
skl_sidestep (L2, active)       skl_panic_mode (L5)
```

## 7. Loot tables (`loot_tables.json`)

**`rarity_weights_by_depth`** is a list of bands. A floor uses the deepest band whose `min_depth` ≤ its depth. Bands must start at 1 and increase.

| From depth | common | uncommon | rare | epic | legendary |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 70 | 25 | 5 | 0 | 0 |
| 3 | 55 | 30 | 12 | 3 | 0 |
| 5 | 40 | 32 | 18 | 8 | 2 |
| 8 | 30 | 30 | 22 | 13 | 5 |

**`tables`** are keyed by context. All five contexts must exist: `room_normal_clear`, `treasure_room`, `boss_kill`, `guild_hall_shop`, `floor_start`.

| Field | Meaning |
| --- | --- |
| `rolls` | Number of drops attempted (0..10), or `{ "min": a, "max": b }` |
| `empty_chance` | 0..1 chance that each roll gives nothing |
| `unique` | When true (the default), no record drops twice from one roll of the table |
| `min_rarity`, `max_rarity` | Rarity window for this table |
| `rarity_multipliers` | Per-rarity multiplier on the depth curve (default 1) |
| `sources` | Where candidates come from: `{ "from": "weapons" or "items", "kind"?, "slot"?, "tag"?, "weight" }`. The first source a record matches sets its weight |
| `exclude` | Ids that never drop from this table (starter weapons, tick shards in normal rooms) |

Records can also carry an optional `loot_weight` (default 1) to make them rarer or more common within their rarity.

**How a roll works:** (1) roll `empty_chance`; (2) choose a rarity using depth curve × multiplier, among rarities that still have an eligible record; (3) choose a record of that rarity using its source weight × `loot_weight`. A record is eligible when its `min_depth` ≤ depth and it is not excluded or already dropped. The random seed is built from the table id, run seed, depth, room id and a salt, so the same inputs always give the same loot. Use a different salt for each separate roll in the same room (e.g. reroll buttons).

## 8. Adding a new item in 5 steps

1. **Write or reuse the effects.** Search `effects.json` for an effect that already does what you need. If none exists, add a record with a new `fx_` id and fill in `trigger`, `target`, `operation`, `magnitude`, `duration`, `stacking` and a one-line `description`.
2. **Add the item** to `items.json` with a new `itm_` id. Set `kind`, `rarity` and `min_depth`, list the effect ids in `effects`, and fill in `cooldown`/`cooldown_unit`/`charges`/`stack_max`, `tags`, a placeholder `sprite` path, original flavour `description`, `adaptation_type: "original"` and `synergy_notes`.
3. **Decide where it drops.** It joins any loot table whose `sources` match its kind and rarity automatically. Add it to a table's `exclude` list if it must not drop there.
4. **Flag risks.** If it touches the collapse clock, healing loops or something else likely to trivialise a floor, add `balance_flags` and say why in `synergy_notes`.
5. **Run the content test.** Fix every reported problem until the test passes. Starter-pool counts are asserted, so removing content can fail the test too.

Weapons and skills follow the same steps: effects first, then the record, then loot (weapons) or prerequisites (skills).

## 9. Builds and synergies

### Synergies (`synergies.json`, PR 6)

A synergy record is `{id ("syn_..."), name, requires, effects, description, adaptation_type}`. `requires` lists 2–3 distinct build tags; the synergy is **on** while the owned perks cover every required tag **with a different perk each** (a perk tagged `crit` and `chain` covers only one of Storm Front's two tags). Active synergies join the loadout as records (`Loadout.active_synergies()`), so their `effects` are ordinary effect records with any trigger except `on_use`; they count once. Validation rejects unknown tags, repeats, fewer than 2 or more than 3 tags and empty effect lists. When the set of active synergies changes, `Events.synergy_activated` / `synergy_deactivated` fire and a banner names the new one (`build_system.gd`).

The 12 starter synergies are in [COMBAT_AND_RPG §11](COMBAT_AND_RPG.md#11-rpg-progression-and-skills). To add one: pick tags that at least three perks each carry, so it can come together in different ways; write its effects in `effects.json` (`fx_syn_...`); add the record; run the content test and `tests/perks_test.gd`.

### Builds

Each build is viable without any one specific item. Starter weapons, Sidestep and the common consumables are useful in every build.

| Build | Core pieces | How it plays | Watch for |
| --- | --- | --- | --- |
| **Bleeder** (DEX melee) | Box Cutter, Serrated Lanyard, Brawler → Open Wounds, Knockoff Running Shoes | Fast hits stack bleeding; Open Wounds adds damage against bleeding targets | Bleed stacks cap at 5 per target |
| **Juggernaut** (STR melee) | Demolition Maul or Novelty Flail, Hazard Vest, Spite Battery, Iron Gut → Mandatory Hype, Floor-Stomp | Stand in the crowd, cleave, punish hits | Spite Battery has a 2s internal cooldown |
| **Kiter** (DEX ranged) | Nail Pistol or Siege Crossbow, Ricochet Floor Wax, Steady Aim, Sidestep, Inflatable Fan Club | Pierce lines of enemies from range and keep moving | Pierce stacking on the crossbow (2 + 1 + 1) |
| **Arsonist** (DEX ranged) | Confetti Scattergun, Staple Rifle or Laser Pointer, Lighter-Fluid Bandolier, Steady Aim → Arson Enthusiast | Many projectiles mean many ignite rolls; kills spread fire | Scattergun pellets × ignite chance |
| **Clock-runner** (utility) | Borrowed Time Pouch, Sponsor's Stopwatch, Panic Mode, Speed Draught | Plays on the edge of the collapse clock | **Flagged** `collapse_clock`: see open questions |

Effects that touch the collapse clock (`grant_time`) are deliberately small (10–20 s, about one room's clear bonus; they were 1–2 ticks before PR 5), recharge on rooms rather than seconds, and are excluded from normal-room drops.

## 10. Not implemented yet

Wave 2B wired the content layer into play (weapons, items, statuses, triggers, loot, shop; see the module table at the top and [`game/README.md`](../../game/README.md#items-and-loot)). Still missing:

- **Skills are in play (Wave 2F; PR 6 replaced skill points with level-up skill cards, so `skills.points_per_level` is 0 and the cost check is skipped by `SkillSystem.learn_free`).** `skill_system.gd` grants `skills.points_per_level` skill points per level, enforces `unlock_level`, `prerequisites` (skill and rank), `max_rank` and `cost`, stores `{"id", "rank"}` in `RunState.skills` (only the current rank's effects apply) and runs actives from two ability slots (`ability_1` / `ability_2` since PR 6, which also hold the active item; `skills.slots`). Every `cooldown_reduction` key now has a consumer: `melee`, `ranged` (player attack timers), `items` (the active's seconds recharge), `skills` (every active-skill cooldown), `dodge` (the dodge gap) and `all`. Skill effect magnitudes are INT-scaled (COMBAT_AND_RPG §11); items are not. Still open: no respec, and `skills.json` ranks may override `cooldown` but not `stamina_cost`.
- **`on_dodge`** fires from `Combat.on_player_dodged()` (2D's dodge roll, merged). The roll also applies `evasive` for its i-frame window.
- **Melee timing:** swings still resolve instantly (no wind-up / active / recovery frames, no per-swing LOS); the proposed `windup`/`active`/`recovery` weapon fields are not in the schema yet.
- **Knockback** is computed from the weapon's `knockback` plus modifiers. Melee knockback gets +5 % per positive STR modifier. It travels in the damage context (`knockback`, `direction`), and 2D's finalise step applies it. The crowbar's 20 px equals 2D's default melee shove.
- **Unused stats:** `dodge_cooldown` and `xp_mult` have no consumers. `crit_threshold` and `crit_range` are live since PR 3. `damage_taken_mult`, `heal_mult`, `pickup_radius`, `move_speed`, `max_hp`, `ac`, the damage/attack bonuses, both cooldowns, the melee shape stats and every projectile stat are live.
- **Statuses:** `vulnerable`, `weakened`, `marked` and `rooted` (COMBAT_AND_RPG §7 proposals) are not in `effects.json`; boss immunity to `rooted` is coded for when they are. Status *icons* are coloured pips (renderer, HUD text), not art.
- **Decoy:** `concealed` places an inflatable decoy where the item was used; enemies path to it and their strikes land on it. Enemy projectiles already in flight can still hit you.
- **Timed stat buffs** (stat operations with `duration > 0`) are still not tracked; stat operations on non-passive triggers are ignored. The starter pool uses statuses for every temporary buff.
- **PR 6 build gaps:** perks have no art (cards and pickups use the rarity colour); `epic` has no perk yet; a synergy's effects cannot depend on how many perks feed it; `scale_by` works only on passive stat effects.
- **Selling** items and shop rerolls do not exist; prices are `value` × rarity multiplier (`shop` in `prototype_rules.json`), less 10 % per positive CHA modifier.
- **No art:** every `sprite` path is a placeholder; pickups are rarity-coloured diamonds and the loot box is a drawn crate. See [`assets/weapons/README.md`](../../game/assets/weapons/README.md).
- **Balance** is first-pass and untested in play. `BALANCE_GUIDELINES.md` (Phase 3) is still to be written.
