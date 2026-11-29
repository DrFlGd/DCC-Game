# DCC Game — engineering reference

This is the engineering reference for the Godot project: setup, controls and input, how each system works, config keys, data files, the scripts map and the tests. For what the game is, screenshots, builds and releases, see the [root README](../README.md); for status and next milestones, the [roadmap](../docs/ROADMAP.md).

The game is a playable six-floor slice built in Waves 1–3 of the [full-game plan](../docs/plans/2026-10-25-full-game-plan.md). Art and audio are placeholders: the stone crypt uses the **user-provided 16×16 dungeon sampler tiles** completed by generated tiles, the fungal cavern and guild interior are generated atlases, the crawler and rat sheets were supplied and the rest of the roster and the companion are generated 8-way (companion 4-way) sheets. Projectiles, telegraphs and HUD are drawn shapes; actors have facing poses but no walk or attack animations.

## Engine

**Godot 4.7.2 stable, standard/GDScript build** (not .NET). Engine version was pinned to the latest stable 4.7.2 listed in the official download archive when the project was set up. Get it at https://godotengine.org/download/archive/4.7.2-stable/.

## Quick start

1. Install Godot 4.7.2 standard.
2. Open Godot Project Manager and **Import** `game/project.godot` from this repository.
3. Press **F6** while `scenes/Main.tscn` is open, or **F5** to play the project. The game opens on the **title screen**: choose **New run** (random seed), type a whole number and choose **Seeded run**, open **Settings**, or **Quit**. Every menu works with the keyboard alone (arrows / Tab, Enter, Esc) or a gamepad alone (D-pad or left stick, A to choose, B to go back); see [Input and accessibility](#input-and-accessibility).
4. The game draws a 640×360 canvas scaled by whole numbers (2× in the default 1280×720 window); resizing changes only that scale, and the room always stays **36×20 tiles**. Walk toward decorated door openings to enter the next room. Door labels show the *net tick change* (a negative value means ticks spent; a positive value means granted). Door artwork appears closed even though connected doors are traversable; doors **sealed** by a fight (D-07) get a red tint, an iron bar and a gold lock, and fade open when the room is cleared.

| Input (keyboard / mouse) | Gamepad default | Input Map action | Effect |
| --- | --- | --- | --- |
| WASD or arrow keys | Left stick | `move_up/down/left/right` | Move |
| Mouse | Right stick | `aim_up/down/left/right` | Aim freely in any direction; the last device used decides (see [Input and accessibility](#input-and-accessibility)) |
| Hold left mouse button | Hold RT | `fire` | Shoot projectiles |
| Hold Space | Hold RB | `melee` | Melee attack in aim direction |
| Shift | B | `dodge` | Dodge roll: 48 px in the move direction (aim direction when standing still), i-framed for 0.2 s, costs 35 stamina |
| Esc | Start | `pause` | Open pause menu, view character stats, or resume; closes the settings page |
| Pause → Display resolution | — | — | Choose a common windowed resolution and click **Apply resolution** (saved to settings) |
| Pause → Settings / Abandon run | — | — | Open the settings page; abandon the run (asks to confirm, ends as *abandoned*) |
| Arrows / Tab, Enter, Esc on menus | D-pad or left stick, A, B | `ui_*` (A / B added in `project.godot`) | Move between and press buttons on every screen; B backs out (settings, controls, pause pages, map, shrine dialog) |
| Settings → Remap controls… | — | — | Rebind any gameplay action per device; **Reset to defaults** restores `project.godot` |
| F9 (prototype debug) | — | `debug_level_up` | Award XP up to the next level (auto stat growth and one card pick) so you can test the level-up cards immediately |
| F8 (prototype debug) | — | `debug_toggle_companion` | Turn the companion on / off for this session (spawns it beside you mid-run; see [Companions](#companions)) |
| Arrows / mouse in the level-up cards | D-pad or left stick, A | — | Move between the three cards and pick one; the **Reroll** button under them redraws once per level for credits |
| R | — | `restart_seed` | Restart using same seed (during a run or on the run summary) |
| N | — | `new_seed` | Restart using a new seed (during a run or on the run summary) |
| L | L3 | `toggle_log` | Show / hide the system log (listed and remappable on the controls screen since PR 8; see [The System](#the-system)) |
| E | A | `interact` | Use the feature in reach when the HUD shows a prompt: open a chest, pray at a shrine, rest at the guild hall, browse the shop, pick up a weapon / active item / loot box, swap the consumable |
| Q | LB | `ability_1` | Use ability slot 1: an active skill (when learned, off cooldown and affordable) or the active item (when charged) |
| F | LT | `ability_2` | Use ability slot 2 |
| C | X | `use_consumable` | Use the consumable slot |
| M | Back / Select | `map` | Open / close the full floor map (the world freezes; Esc or B also closes it) |
| 1 / 2, mouse | D-pad / A | — | Pick a shrine option; Esc or B walks away without using it |
| Hold E 0.4 s (no prompt showing) | Hold A | `interact` | Companion: Hound only: toggle the hound between **stay** and **follow** |

Gameplay code reads **Input Map actions** (Project → Project Settings → Input Map), never raw keycodes, so bindings can be changed without touching scripts. Movement uses physical key positions (WASD works on any layout). Gameplay rework PR 6 trimmed the gameplay set to these eleven: move, aim, `fire`, `melee`, `dodge`, `ability_1`, `ability_2`, `interact`, `use_consumable`, `pause` and `map` (the ability actions are polled with a press-edge latch so the LT axis fires once per pull). `use_item`, `swap_weapon` and `next_consumable` were removed and `use_skill_1/2` became `ability_1/2`; saved bindings from older versions are migrated (see [Remapping](#input-and-accessibility)). Free gamepad inputs: Y, L3, R3 and the D-pad (menus only). `tests/inventory_test.gd` and `tests/skills_test.gd` fail if two gameplay actions share a key, button or axis direction; the controls screen keeps that rule at runtime. The table shows the defaults: the HUD slot keys, menus and prompts show the *live* bindings of the device you used last.

**Goal:** on each floor, defeat the boss (red/pink room), then enter the exit (gold room) before the clock hits zero. Taking the exit opens the **intermission** (floor recap, a heal of half your missing HP, **Descend**), and the next, larger floor starts with a fresh clock. Clearing the exit of floor **6** (`run.target_depth`) wins the run. Death, collapse, abandoning or winning opens the **run summary** (outcome, cause, depth, rooms, clock time spent/earned, peak ratings tier and best combo, kills, damage, level/XP, time, copyable seed) with **Retry seed**, **New run** and **Title**. The clock is real time: the start room and guild halls pause it, shrines slow it, and room clears, wave clears and good ratings buy seconds back. Normal rooms spend a **threat budget that grows with depth** (2–4 enemies on floors 1–2, up to 6 by floor 5); every enemy attack has a visible **wind-up telegraph** you can dodge, and enemies wait 0.6 s when you enter. Boss rooms hold the depth's boss (Armored Brute on floors 1–2, Sump Warden from floor 3) plus an escort; bosses change phase at HP thresholds and show an HP bar at the top. Killing enemies earns XP and levels. The minimap (top right) shows the rooms around you that you have visited, plus the exit location.

## What works

- Seeded 2D procedural room graph with branches and adjacency-created loops, plus start/boss/guild-hall/exit tags and side-room **treasure, elite, challenge, trap gauntlet, shrine and hidden secret** rooms; infeasible layouts are re-rolled deterministically.
- **Rooms in waves (gameplay rework PR 4):** every combat room plays 2–3 telegraphed spawn waves ("WAVE 2/3"), holds crates, barrels and explosive barrels, and pays a seeded room-clear reward. See [Rooms, waves and props](#rooms-waves-and-props).
- **Collapse clock v2 (gameplay rework PR 5):** a real-time clock in seconds, frozen in every menu and modal, paused in safe rooms and slowed in shrines; free doors; time bought back by clears, waves, secrets, items and ratings; a zero-clock grace period with escalating debris, stabilising by gaining time, and a hard collapse when the grace runs out. See [The collapse clock](#the-collapse-clock).
- **The show (PR 5):** a ratings meter (Dead Air → Legendary) fed by style events with a combo multiplier, sponsor crates with a 0.8 s telegraph and four 10 s buffs, ratings seconds on every clear, an end-of-floor bonus, and seeded sponsor challenges on about 35 % of combat rooms. See [The show](#the-show-ratings-and-sponsors).
- **Bosses and elites (gameplay rework PR 7):** three scripted 3-phase bosses (Armored Brute on floors 1–2, Sump Warden on 3–4, Grand Marquee on 5–6). Each fight builds weighted patterns from telegraphed primitives, and every one leaves a dodge gap that a test checks. A phase starts with a roar (invulnerable, a screen flash, an arena change), and a boss bar shows phase pips. A 1.5 s sponsored intro card freezes the clock. The show pays boss ratings and runs boss sponsor challenges. Boss down brings slow motion, a loot box, a ratings payout and +20 s on the clock. Elites get 8 behaviour modifiers, and mini-bosses appear in challenge rooms from floor 3. See [Bosses, elites and mini-bosses](#bosses-elites-and-mini-bosses).
- **Interactions** (E): treasure chests, shrine trade-offs, the challenge altar, the guild-hall rest station and shop; trap rooms are gauntlets (spike lines, rolling debris, timed plates, pressure plates) with a chest at the end.
- **Floor map** (M): visited and scouted rooms by kind, the clock, and door labels from the current room.
- Room transitions via matching cardinal doors, room discovery, and an exit locked until the boss is defeated.
- Editable clock rules (starting time, room rates, gains, low-time thresholds) with a clock ledger in the telemetry report.
- HUD with HP, the m:ss clock, the ratings row and the challenge strip (`FLOOR d/6`), door labels for clear bonuses and paused rooms, and restart handling.
- **Six-floor run loop:** title screen (random or typed seed), per-depth room counts and fresh clock starting times, between-floor intermission, victory on floor 6, run summary for every outcome, abandon from pause, and persisted settings.
- Omnidirectional aim (mouse or right stick); weapon-pattern melee and ranged attacks; data-driven enemy AI; enemy health/state maintained across revisits.
- 34 headless test suites (`tests/run_all.sh`), including seeded determinism fixtures, run on CI.
- **Release pipeline (Wave 3D):** Linux / Windows / macOS export presets, `config/version` plus a build stamp shown on the title screen, a tag-driven export workflow. See [Builds and versions](#builds-and-versions).
- **16×16 dungeon sampler stone floors, masonry, torches, side edges, double-leaf doors and prop sprites**, completed by generated placeholder south walls, corners, thresholds and door states (Wave 3B).
- **Biomes by depth (Wave 3B):** stone crypt (floors 1–2), fungal cavern (3–4, spore clouds and luminous puddles), guild interiors for every guild hall; flooded catacombs, maintenance tunnels and bone foundry render as tinted crypt art until their art lands. See [Biomes](#biomes).
- **Eight-way facing sprites** for the player (mouse aim) and every enemy (AI facing); see [`assets/enemies/README.md`](assets/enemies/README.md).
- **Separate per-biome and per-character/enemy assets** rather than a master atlas. See [asset conventions](assets/README.md).
- **Fixed 36×20-tile rooms (D-16)**: a 1-tile wall ring around a 34×18-tile (544×288 world px) walkable interior, on a 640×360 canvas with integer scaling and an overlay HUD. Window size and the 1280×720 / 1920×1080 / 2560×1440 presets (or fullscreen) change only the whole-number scale. Minimum window 640×360.
- **Deterministic rubble and pillar obstacles**, tested for walkable routes from room center to every connected exit.
- **Data-driven enemy roster** (15 enemies: 9 pool archetypes and the summoned rat pup across 7 roles, 3 scripted bosses and 2 mini-bosses; 8 elite modifiers), depth-scaled threat budgets, telegraphed attacks, hazards and summons, and a six-ability d20-inspired XP/level system.
- **Level-up cards** when XP crosses a threshold (gameplay rework PR 6): two abilities rise by 1 automatically, then combat freezes while you pick 1 of 3 seeded cards (mostly perks weighted toward your build, sometimes a stat package or a skill rank), with one paid reroll.
- **Esc pause menu and character-stat page** with HP, AC, level, XP, proficiency, six scores/modifiers, and derived melee/ranged attack bonuses.
- **Perks and synergies** (PR 6): 38 behaviour-changing perks with build tags (ricochets, homing, orbiting blades, shrapnel, chain lightning, fire trails, bullet reflection, ...) and 12 named synergies that switch on when two or three tags come together, with a banner and a list on **Esc → Inventory**.
- **Skills** (Wave 2F): an 8-skill starter tree with ranks and prerequisites (ranks come from level-up cards since PR 6), two ability slots (Q / F) with stamina costs and cooldowns that also hold the active item, and a Skills page in the pause menu.

## Items and loot

Wave 2B wires the content layer (`data/content/*.json`, Wave 1B) into play. Design: [CONTENT_RULES.md §10](../docs/design/CONTENT_RULES.md) and [COMBAT_AND_RPG.md §5, §7, §12](../docs/design/COMBAT_AND_RPG.md#12-d-09--inventory-and-resources).

- **Loadout.** You hold 1 melee weapon, 1 ranged weapon, 1 active item (in one of the two ability slots), any number of perks (passives, stacked up to `stack_max`) and one consumable slot (PR 6; it was a 6-slot belt). A run starts with the crowbar and the nail pistol (`run.starting_loadout`), which reproduce the prototype attacks exactly. The HUD's slot column (left room margin) shows melee, ranged, ability 1, ability 2 (a skill with its cooldown or the active item with its recharge) and the consumable as a two-letter tag under its key; credits sit in the top strip and statuses under the room title. **Esc → Inventory** lists everything with descriptions.
- **Weapons.** Each weapon's `attack_pattern` decides the attack: melee `arc`, `thrust` (a lane, nearest first, through `pierce`) or `spin`; ranged `single`, `spread`, `burst` or `beam` (hitscan). Damage, cooldown, reach, knockback and pierce come from the weapon record, plus passives and statuses (`Loadout.attack_profile`).
- **Pickups.** Loot lies on the floor as a rarity-coloured diamond; standing on it shows its card as a tooltip. Passives and consumables are picked up on contact. Weapons, active items and loot boxes need **E**; the replaced weapon or active drops where you stand. A different consumable shows **[E] Swap X for Y**; the old stack drops where you stand. A compact **NEW ITEM** / **NEW PERK** strip (name, first effect, tags, rarity colour) appears at the room's top-left corner for every pickup.
- **Where loot comes from.** A `floor_start` package at the start of every floor; a seeded **room-clear reward** when a normal, elite or challenge room is cleared (see [Rooms, waves and props](#rooms-waves-and-props)); chests drop their roll as pickups around the chest (treasure, trap, challenge and secret rooms each roll their own table); crates and barrels may drop credits or a health orb; a boss leaves a **loot box** (one more roll at CHA modifier +3 or higher). Loot rolls use their own seeded RNG (seed, depth, room, salt), never `RunState.rng`, so loot never changes the combat dice.
- **Credits** come from kills (a tenth of the XP, at least 1), room clears (normal 4, elite 10, challenge 12, boss 20), credit rewards, broken props and secret rooms (10–18). The guild-hall **shop** (E) offers 3 items from `guild_hall_shop`. Prices rise with rarity, and each positive CHA modifier takes 10 % off, up to half. Bought items are marked sold out.
- **Statuses** (`burning`, `poisoned`, `bleeding`, `slowed`, `stunned`, `shielded`, `hasted`, `evasive`, `concealed`) work on you and on enemies. They are shown as coloured pips above HP bars. Enemy attacks and hazards can apply them (spore puddles poison, firebombs burn). Bosses ignore stun and root, and slows last half as long on them.
- **Rarities.** common, uncommon, rare, epic, legendary and (PR 6) **sponsored** (pink): sponsored perks never come from ordinary room drops, only from the boss loot box, challenge and secret chests, the ratings bonus, sponsor crates and (rarely) level-up cards.
- **Triggers.** Item effects fire on `on_hit`, `on_crit` (PR 6), `on_kill`, `on_damage_taken`, `on_room_enter`, `on_room_clear`, `on_level_up`, `on_dodge`, `on_use` and `periodic`. A clock-touching item (`grant_ticks`) also stabilises the collapse grace like any other tick gain.
- **For other systems.** `Loadout.current(slot, weapon_id)` returns the equipped entries for `EffectResolver.collect_modifiers()`. `StatusSystem.apply(target, effect, source)` applies a status to `"player"` or an enemy dictionary. `EffectRunner.fire(combat, trigger, extra)` fires a trigger. `Pickups.spawn(room_id, id, pos)` drops an item.

## Skills

Wave 2F puts `data/content/skills.json` (Wave 1B) into play. Design: [COMBAT_AND_RPG.md §11](../docs/design/COMBAT_AND_RPG.md#11-rpg-progression-and-skills) and [CONTENT_RULES.md §6](../docs/design/CONTENT_RULES.md#6-items-itemsjson-and-skills-skillsjson).

- **Skill ranks come from level-up cards** (PR 6; `skills.points_per_level` is 0). A **SKILL** card offers the next rank of a skill you could learn now (level, prerequisites and rank checked by `SkillSystem.can_learn`); picking it learns that rank for free (`SkillSystem.learn_free`). **Esc → Skills** shows the tree and your ranks and lets you move an active skill between the two ability slots. Skills persist across floors and reset with a new run.
- **Learning rules** (`scripts/skill_system.gd`, `SkillSystem.can_learn(id)` / `learn(id)`): `unlock_level` (rank 1 only), every prerequisite's skill *and* rank, `max_rank`, `cost` against the banked points. A rank **replaces** the previous rank's effects. Learning a skill emits `Events.skill_learned(id, rank)` and recomputes passive stats at once.
- **Active skills.** A newly learned active (`Sidestep Protocol`, `Mandatory Hype`) takes the first free ability slot: **Q** (LB) for slot 1, **F** (LT) for slot 2. The active item takes the first free slot too, else slot 2. Using one needs the stamina (`stamina_cost`), no `stunned`, and an elapsed cooldown (a rank may shorten the cooldown); it runs the rank's `on_use` effects, emits `Events.skill_used(id, rank)` and starts the cooldown, which ticks only while playing and clears at each floor start. Sidestep is also a 40 px dash (`skills.dashes`) that fires `on_dodge`, so dodge items work with it. `cooldown_reduction` effects with `stat: skills` (Panic Mode's kill refund) and `stat: dodge` now have consumers.
- **INT** raises every skill effect's magnitude by 10 % per positive modifier (`skills.int_magnitude_per_mod`); items are unaffected.
- **HUD.** The two ability slots in the slot column (left room margin) shade while cooling down and show the seconds left, grey out a skill you cannot afford, and show the active item's recharge arc.
- **Config keys** (`data/prototype_rules.json` `skills`): `points_per_level` (0 since PR 6), `slots` (2), `int_magnitude_per_mod` (0.1), `dashes` (skill id → `{distance, duration, recovery}`).
- **For other systems.** `SkillSystem.describe()` is the menu / HUD view model; `SkillSystem.rank_of(id)`, `cooldown_left(id)`, `reduce_cooldowns(seconds)`; `EffectRunner.fire_skill(combat, id, rank, trigger)` runs one skill's effects; `Loadout.skill_magnitude_mult()` is the INT factor.

## Companions

<a id="companion-prototype"></a>Every run has a follower, chosen with the **Companion** setting (Settings, from the title screen or the pause menu): **Cat** (the default), **Off** or **Hound**. Like the floor clock, the choice is read at each run start (`Settings.companion` → `RunState.start_run` → `RunState.companion_mode` / `companion_id`), so a change made mid-run applies from the next run. Design background: [COMBAT_AND_RPG.md §13](../docs/design/COMBAT_AND_RPG.md#13-companions--d-10).

### Her Royal Purrness (the royal cat, default)

`cmp_royal_cat` in `data/companions.json` (`behaviour: "caster"`), sprite `assets/characters/royal_cat/` ([STYLE_GUIDE](../docs/art/STYLE_GUIDE.md#the-crawler-and-the-cat)).

- **Follow and perch.** She trots after you and settles within 18 px (`follow_distance`), at 1.4 x speed when she has fallen behind; beyond 150 px (`leash_distance`) or stuck for 1 s she reappears beside you, and she appears beside you on every room entry. After you stand still for 0.8 s (`perch.delay`) she hops onto your right shoulder (drawn just in front of you, `perch.height` 9 px up) and hops down the moment you move.
- **Magic missile.** Every **2.0 s** (`attacks[0].cooldown`, counted from the start of a cast) she casts at the **nearest visible enemy**: alive, awake (not in its room-entry pause), not roaring, within **150 px** (`range`) of her and in line of sight; ties go to room order. The cast pose lasts 0.25 s (`wind_up`), then the missile leaves from her head (her shoulder while perched) with a pink cast flash. It flies at 170 px/s (`missile_speed`), homes at 7 rad/s (`turn_rate`), lives 1.6 s (`missile_ttl`), re-homes on the nearest enemy if its target dies, and fizzles on an obstacle. A hit deals **1–2** (`damage_min`..`damage_max`) **+ floor(0.5 x (depth − 1))** (`damage_per_depth`): 1–2 on floors 1–2, 2–3 on 3–4, 3–4 on 5–6, as `arcane` damage, with a magenta hit spark. `max_targets` (1) is how many enemies one volley hits (one missile each, nearest first). After a room entry she waits `first_delay` (1.0 s) before her first cast. No enemy in sight: no cast.
- **Damage path.** Missiles are Combat projectiles with owner `"companion"` (`Combat.spawn_companion_missile`); a hit calls `Companion.missile_hit()`, which rolls the damage with the companion's own RNG and deals it through `Combat.apply_damage()` with source `"companion"`: XP and credits go to you, your item `on_hit` / `on_kill` effects do not fire, there is no hit-stop. Her damage is counted in the `companion_damage` telemetry key (and in `damage_dealt`), her kills in `companion_kills`. Orbiting blades and reflect swings ignore her missiles; enemy bullets are unaffected by them.
- **Safety: not targetable** (`targetable: false`). Of the two options (enemies never target her, or she cannot be downed) the framework made "not targetable" the simpler one and it gives both: `Companion.add_to_world()` reports no targetable companion, so enemies never retarget to her; `is_hittable()` is false, so bullets pass through her and `Combat.hit_companion()` does nothing; `take_damage()` ignores every hit, so she is never downed. No HP bar, no revive. The HUD pip right of the stamina bar is a violet **CAT** charge bar (bright magenta when the next missile is ready).
- **Not commandable** (`commandable: false`): holding E never toggles stay.
- **Announcer.** Original lines in `lines`: `spawned` (run start), `floor` (floors 2+), `kill` (her first kill of each floor).
- **Balance.** Her numbers are deliberately low: at full uptime (every volley landing) she deals about 7 % of a normal room's HP at the bot's pace on floors 1–2 and up to 15 % on floors 5–6. `tests/balance_test.gd` keeps that under 20 % (`CAT_ROOM_SHARE_MAX`); the existing bands are unchanged.
- **Determinism.** Her damage rolls and announcer picks use the companion RNG (seeded `seed ^ depth` at each floor start); she never draws from `RunState.rng`. Target choice and homing use no RNG. `tests/determinism_test.gd` pins its seed 424242 fixtures with the companion **off**, checks that a cat-on run start gives the same floor and scripted trace, and replays a cat-on fight twice to the same frame-by-frame trace.

### Scrap Hound (prototype, Companion: Hound)

Wave 3E's follower (`cmp_scrap_hound`, `behaviour: "melee"`, the default behaviour), kept as data and picked with **Hound**.

- **Behaviour.** It follows within 28 px, picks the enemy you hit last (else the enemy nearest to it) within 160 px of you, and bites on its own 0.9 s cooldown after a 0.15 s wind-up. Kills give you the XP and credits. Your item `on_hit` / `on_kill` effects do **not** fire on its kills. It teleports beside you on every room entry, when more than 170 px away, or when stuck for 1.5 s.
- **Danger.** Non-boss melee, dash and area enemies may switch to it when it is within 64 px of them and closer than you (30 %, re-checked each second). Enemy bullets hit it too. At 0 HP it is **downed**: stand within 24 px of it for 2 s to revive it at 50 % HP. It also gets up on its own after 25 s, and at full HP at each floor start.
- **Command.** Hold **E** for 0.4 s with no interaction prompt showing to make it **stay**: it holds its spot and only bites what is in reach. Hold E again to make it follow. Entering a room resets it to follow.
- **Buff.** While it is up, your pickup radius is +1 px (`crawler_buffs`).
- **HUD.** An amber HP pip right of the stamina bar, labelled PAL (or STAY, or DOWN with the revive progress).

### Shared

- **F8** (`debug_toggle_companion`, a keyboard-only developer action) flips the companion for the session: with Cat or Hound it removes it, with Off it brings the cat. The choice holds into later runs of the session.
- **Config keys** (`data/prototype_rules.json` `companion`): `enabled` (true; a master switch: false hides every companion whatever the setting), `default_mode` ("cat", used when no mode is passed), `modes` (setting → companions.json id: `cat` → `cmp_royal_cat`, `hound` → `cmp_scrap_hound`), `retarget_chance` (0.3), `retarget_radius` (64), `retarget_interval` (1.0 s), `command_hold_seconds` (0.4). Per-companion stats, attacks, perch, revive rules and announcer lines live in `data/companions.json` (every key is documented in `scripts/companions.gd`; `_doc` strings in the JSON explain the cat's numbers).
- **Code.** `scripts/companion.gd` (the node: rolls, damage, missiles, revive, signals, drawing), `scripts/companion_ai.gd` (pure AI: `step()` for biters, `step_caster()` / `missile_targets()` for the cat), `scripts/companions.gd` (loader and validator). Enemies retarget in `enemy_system.gd` (`update_companion_target`), `Combat.hit_companion()` handles hits on a targetable companion, `Combat.spawn_companion_missile()` and `_step_companion_missile()` fly the cat's missiles. The companion has its own RNG, seeded from `seed ^ depth`, so it never changes the run's dice. It sends `Events.companion_spawned`, `companion_downed`, `companion_revived` and `companion_killed_enemy`.
- **Tests.** `tests/royal_cat_test.gd` (the cat: data, setting and off switch, sheets, follow and perch, cooldown, nearest target, hits, kills, never targeted or downed) and `tests/companion_test.gd` (the hound).

## Input and accessibility

Wave 3C (D-02, [COMBAT_AND_RPG §2](../docs/design/COMBAT_AND_RPG.md#2-input--d-02)).

**Device switching.** Any key, mouse click or mouse movement (2 px or more) makes keyboard/mouse the current device; any gamepad button or a stick / trigger pushed past half-way makes it the gamepad. Game tracks it in `InputBindings.device` and emits `Events.input_device_changed(device)` (`"keyboard"` or `"gamepad"`); the HUD slot keys, the pause menu, the title / settings / controls / summary hints, the floor map header, shrine dialog and interaction prompts (`[E]` becomes `[A]`) switch wording at once.

**Aiming** (`Player.update_aim`, every simulated frame):

1. Right stick (`aim_*`, raw strength) past `input.aim_deadzone` (0.25, radial): aim along the stick; device = gamepad.
2. Otherwise, if the mouse moved this frame or keyboard/mouse is the current device: aim at the mouse (kept when the pointer is on the crawler).
3. Otherwise (gamepad, stick centred): aim along the movement when `input.aim_fallback_to_move` (true) and the crawler moves, else keep the last aim.

**Aim assist** applies to gamepad aim only (never the mouse) when the **Gamepad aim assist** setting is on (default): the aim snaps to the live, non-dormant enemy with the smallest angle inside `input.aim_assist_degrees` (8°) either side and within `input.aim_assist_range` (200 px); ties go to the nearer, then the earlier enemy. It uses no RNG, so seeded runs are unchanged. The raw stick aim is kept separately, so a held aim does not drift onto enemies. 0° disables it. A **reticle** (ring and ticks, gold while assist holds a target) is drawn by the HUD at `input.reticle_distance` (34 px) along the aim while the gamepad is the device, and hidden for the mouse. All `input.*` values live in `data/prototype_rules.json`.

**Remapping.** Settings → **Remap controls…** opens `ui/controls_screen.gd`: every gameplay action with its keyboard/mouse and gamepad bindings. Choose a binding, then press the new key, mouse button, gamepad button or stick / trigger direction (Esc or Start cancels; 6 s timeout). An input another action uses is **swapped** (that action takes your old binding); pause's Esc / Start and the developer keys (R, N, F9, F8) are refused. Movement keeps its arrow keys as a second binding. `pause` always keeps Esc and Start; a binding you add sits beside them. The aim actions' keyboard column is the mouse and cannot be changed. **Reset to defaults** restores `project.godot`. Developer actions (`restart_seed`, `new_seed`, `debug_level_up`, `debug_toggle_companion`) are not listed.

Overrides are saved to `user://settings.cfg` under `[input]`, one key per changed action, as a list of event strings, and applied before the title screen appears:

```ini
[input]
melee=PackedStringArray("key:71", "joy_button:10")
ability_1=PackedStringArray("key:90", "joy_axis:5:+")
```

Old files are migrated on load (`InputBindings.migrate`, PR 6): `use_skill_1` / `use_skill_2` keys become `ability_1` / `ability_2`, keys of removed actions (`use_item`, `swap_weapon`, `next_consumable`) are dropped, and a file that still conflicts falls back to the defaults. (PR 6 also dropped `toggle_log` keys while the log was hidden; PR 8 lists it again and keeps them.)

| String | Event |
| --- | --- |
| `key:<n>` | keyboard key by physical position (`physical_keycode`; what rebinding stores) |
| `keycode:<n>` | keyboard key by label (`keycode`; the project's Esc / R / N / F9) |
| `mouse:<n>` | mouse button (1 left, 2 right, 3 middle, 8 / 9 side) |
| `joy_button:<n>` | gamepad button (0 A, 1 B, 2 X, 3 Y, 4 Back, 6 Start, 7 L3, 8 R3, 9 LB, 10 RB, 11–14 D-pad up / down / left / right) |
| `joy_axis:<n>:+` / `-` | gamepad axis direction (0 / 1 left stick, 2 / 3 right stick, 4 LT, 5 RT) |

A file that binds one input to two gameplay actions (hand-edited) falls back to the defaults.

**Accessibility settings** (settings page; saved in `[settings]`, applied live through `Events.settings_changed`; helpers in `scripts/core/accessibility.gd`):

| Key | Default | Effect |
| --- | --- | --- |
| `text_scale` | `1.0` | 1.0 / 1.25 / 1.5: font sizes on the HUD (top strip, slot keys and tags, clock, tooltip, prompt), toasts and the system log, every menu, the shrine dialog and the floor map (`Accessibility.px(base)`) |
| `high_contrast` | `false` | Opaque black HUD / menu / toast panels with white edges, outlined text, and a saturated telegraph palette (`Accessibility.telegraph_color`) |
| `reduced_flash` | `false` | Hit flashes become a short subtle tint (≤ 0.05 s, ≤ 30 %, no overbright white), hit-stop is capped at 0.03 s, shake (hits and grace debris) at 25 % of the slider, and the i-frame blink, wind-up pulse and ROOM CLEAR border pulse hold steady |
| `colorblind_telegraphs` | `false` | Enemy wind-ups add a pattern (arc spokes, lane rungs, circle hatching, line ticks) and a letter for the attack type (M, A, D, R, P, S, +) |
| `aim_assist` | `true` | Gamepad aim assist (above) |
| `lighting` | `"full"` | Art direction PR: `full` (up to 32 dynamic lights, flicker, sweeping spotlights), `reduced` (12 lights, a brighter ambient, no flicker, sweeps or projectile lights) or `off` (flat-lit room, no light layers). High contrast lifts the ambient further and keeps actors bright ([Art pipeline](#art-pipeline)) |
| `broadcast_filter` | `true` | Scanlines, a soft vignette and an edge fringe over the world (never the HUD); hidden while `high_contrast` is on, and the scanlines stop rolling with `reduced_flash` |
| `screen_shake` | `1.0` | Unchanged slider (0–1); reduced flash caps it |

## Feel

Combat feel started in Wave 2D. Gameplay rework PR 3 retuned it: hits always land, the tempo is faster, the AI flanks and the feedback is louder. Design: [COMBAT_AND_RPG.md §3, §3.1, §6.1, §8, §9](../docs/design/COMBAT_AND_RPG.md#3-movement-dodge-and-stamina).

- **Hits always land.** A shot or swing that touches its target deals damage. The d20 picks the kind of hit: a crit (the natural roll is in your `crit_range`; 3 faces at the starting DEX 15) doubles the dice and shows a big yellow number. A graze (total below the target's AC, or a natural 1) deals half, at least 1, with half the knockback and a small grey number. Otherwise it is a full hit. The same rule applies to enemies hitting you. Tunables are in `prototype_rules.json` `feel.hit`. The rolls still come from `RunState.rng`, one d20 per attack.
- **Tempo.** You move at 160 px/s with a short ramp (`feel.movement.accel` / `decel`, 3000 / 4200 px/s²), so a room takes 3.4 s to cross. The nail pistol fires every 0.20 s at 380 px/s and reaches 600 px. Chasers run at 75–110 px/s, ranged enemies at 50–70 and tanks at 45–55. Enemy shots fly at 150–220 px/s, and wind-ups are about 25 % shorter than before (0.26 s minimum at band I). Every number is data: `weapons.json`, `enemies.json` (`speed`, `wind_up`, the `ai` block) and `prototype_rules.json` `feel`.
- **Enemy AI.** Chasers spread around you instead of queueing (`ai.flank`). Ranged enemies circle at their preferred distance (`ai.strafe`), and enemies push apart instead of stacking (`ai.separation`). All of it is deterministic: no RNG, only positions, ids and timers.

- **Dodge roll.** Press **Shift** (gamepad **B**) to roll 64 px in 0.22 s. The roll passes through enemies, slides along obstacles and cannot pass a sealed door. The first 0.18 s are invulnerable, and a 0.08 s recovery follows in which you cannot attack or dodge. A dodge cancels attack recovery but not an attack's wind-up or active frames.
- **Stamina.** The roll uses the pool shown as the bar under the HP line: 100 stamina, 35 per roll, refilling at 30/s (+10 % per positive WIS modifier) after 0.6 s without spending. That is two rolls back to back, then a third about 0.75 s later.
- **Attack movement penalty.** Attacking slows you: melee arcs to 60 % (thrust 40 %, spin 50 %), shooting to 85 %.
- **Knockback.** Melee hits knock enemies back, 30 px by default (the crowbar's own value), half on a graze. `knockback_resist` reduces this, and bosses take a quarter at most. A push stops at walls without wall-slam damage, and it interrupts a bell acolyte's chant.
- **Hit feedback.** Ordinary hits do not stop time, so automatic fire stays fluid. Crits stop it for 50 ms, kills 60 ms, a hit on you 50 ms and a boss phase change 90 ms (`feel.hitstop`). The target flashes white and squashes, and sparks fly in the direction of the hit. Damage floats up as numbers: white, big yellow for a crit, small grey for a graze, red on you. Kills burst into 16 particles with a ring and a small shake. Every actor has a 1 px dark outline. Your shots are warm and bright; enemy shots are magenta/red with a dark rim.
- **Gun juice.** Firing shows a muzzle flash, ejects a shell and kicks the camera 1.5 px along the aim (more for the scattergun and crossbow, `feel.juice`). Below 30 % HP a red vignette pulses around the screen.
- **Accessibility.** *Screen shake* scales the shake and the recoil kick (0 % turns both off). *Reduced flash* keeps the hit tint short, halves the squash, caps the shake and kick at 25 %, caps hit-stop at 30 ms and stops the low-HP vignette from pulsing. *Damage numbers* hides every number, crits and grazes included.
- **Sealed rooms (D-07).** In normal, elite, boss and trap rooms with enemies, the doors seal 0.5 s after you are 24 px past the doorway. They open on clear with a **ROOM CLEAR** moment, or as soon as the collapse grace starts. A 15 s failsafe removes enemies that cannot reach you (with no XP) and logs it as a generator bug.
- **For skills and items.**
  - `RunState.spend_stamina(cost) -> bool` spends stamina.
  - `Events.dodged(direction)` and `Events.stamina_changed(current, max)` report rolls and stamina.
  - `Events.doors_locked(room_id)` and `doors_unlocked(room_id, reason)` report the door lock.
  - `combat.on_player_dodged(direction)` is the `on_dodge` hook.
  - `combat.fx` triggers feedback: `request_hitstop(s)`, `hitstop_for(cue)`, `shake(Fx.SHAKE_*)`, `number(key, pos, value, style)` (styles `normal`, `crit`, `graze`, `dot`, `player`, `player_graze`, `player_crit`, `heal`), `flash(key, color)`, `squash(key)`, `burst(pos, color)`, `sparks(pos, dir, color, count)`, `muzzle(pos, aim)`, `shell(pos, aim)` and `kick(dir, px)`.
  - `Events.critical_hit(definition_id, amount, killed)` fires on every crit by the crawler (the announcer's `critical_hit` trigger listens to it).
  - `Combat.resolve_hit(rng, to_hit, ac, die, bonus, crit_range)` resolves one attack under the hit rule. `RPG.resolve_attack`, `RPG.graze_damage` and `RPG.crit_range` are the pure parts.
  - A skill dash is `player.start_dash(direction, distance, duration, iframes, recovery)` followed by `combat.on_player_dodged(direction)`.

## Visual and tile layout

**D-13 revised:** Standard environment tile dimensions are **16×16 native pixels**. The stone-crypt floor uses the provided [`tileset_16x16.png`](assets/biomes/stone_crypt/tileset_16x16.png), an 8-column/2-row sampler atlas with 12 supplied sprites: two floors, wall top and edges, wall face/torch, wood door, stairs, barrel, chest and bones. Each connected side has a **two-tile-wide (32px) opening**, decorated with two native 16px door leaves.

**Every room is exactly 36×20 tiles of 16 px (D-16)**: a 1-tile wall ring (576×320 px drawn) around a 34×18-tile (544×288 world px) walkable interior, with doors at each wall's midpoint. The game renders on a **640×360 canvas** (`project.godot`: `canvas_items` stretch, `keep` aspect, integer scale mode, nearest texture filter, `gui/theme/default_theme_scale` 0.625 so default Control sizes suit the small canvas). On that canvas the room fills everything below a 40 px HUD strip, with 32 px side margins (walls x 32–608, y 40–360; `room_layout.gd`). The window size changes only the whole-number scale: 2× at 1280×720, 3× at 1920×1080, 4× at 2560×1440, letterboxed in between. The browser build uses whole numbers too unless they would leave over 20 % of the page empty, then falls back to fractional scaling (`Settings.stretch_for`). Crossing takes about 3.2 s door to door west to east and 1.7 s north to south at the crawler's 160 px/s (gameplay rework PR 3; at the earlier 105 px/s it was 4.9 s and 2.5 s, and the 24×24 prototype took about 3.4 s either way).

**HUD (overlay).** Top strip: HP and stamina bars, then level, XP, AC and credits (left); floor, room kind and foes, the newest message and your statuses (centre); the collapse clock and a local minimap (right). A second row under the strip shows the ratings bar with its tier and value, the combo while it is 2 or more, and the active sponsor challenge with its progress. A compact column of slots (melee, ranged, ability 1, ability 2, consumable; PR 6) sits over the left room margin; full names are in **Esc → Inventory**. The announcer's toast feed (at most two short toasts, smaller font) sits top right under the minimap; banners are kept for big moments (a tier up, a won challenge, a wave, a room clear, the boss) and never cover the middle of the room. There are no side panels and no controls hint line (**Settings → Remap controls** lists every binding).

This is the **free sampler**, not the complete tile pack. Its README mentions dedicated bottom corners and a south-wall edge that are **not included in the supplied 12-tile assets**. Since Wave 3B the renderer draws by **slot name** from a per-biome 128×96 atlas: the crypt's rows 0–1 are the sampler, and its south wall, corners, thresholds, door states, decals and props in rows 2–5 are generated placeholders (`tileset_16x16_full.png`).

**Art direction PR (3/4 view).** The north wall shows a brick face above the room; side and south walls show their caps, drawn 4 px higher in a y-sorted pass, so actors near them tuck behind (the south wall always draws in front). Characters are **generated sheets** drawn at native pixel size with idle, walk, wind-up, strike, hurt and death animations in eight facings (five drawn, three mirrored); see [Art pipeline](#art-pipeline). Room geometry and collision did not change.

See [asset conventions and tile index](assets/README.md) for the complete mapping. Doors show closed toward unvisited rooms, open toward visited ones and a barred `door_locked` leaf while the room is sealed; door animation remains future work.

## Art pipeline

Art direction PR. The look ("the dungeon as a live broadcast"), the 32-colour palette, outlines, lighting, proportions, animation timings, readability rules and the asset-pack shopping list are in [docs/art/STYLE_GUIDE.md](../docs/art/STYLE_GUIDE.md).

- **Generated characters.** `python3 tools/sprites/gen_sprites.py [--only id,id] [--preview DIR]` (Python 3, Pillow, numpy; about 40 s) writes every enemy, mini-boss, boss, the crawler, the companion and the camera drone: `assets/<enemies|characters>/<id>/sheet.png` (+ `sheet_p2.png` / `sheet_p3.png`), `sheet.json` (cell, pivot, facings, animations with frames / fps / loop) and the legacy `facing_8.png`. [`scripts/art/sprite_sheets.gd`](scripts/art/sprite_sheets.gd) plays them: timing comes from `sheet.json`, never from code; an enemy's AI state picks the animation (`RoomRenderer.anim_for`), the boss's phase picks the sheet, and killed enemies leave a corpse that plays its death animation.
- **Tiles by mapping.** Each biome's `tiles.json` maps the 48 slot names to cells, optionally in extra PNGs, with variants and layers; a bought 16 px pack drops in by editing it (`Biomes.validate_tiles` checks it). `python3 tools/gen_biome_tileset.py --mockups` regenerates the placeholder atlases in the master palette.
- **Icons by mapping.** Pickups, item kinds and props draw from `assets/items/items.json` (+ `items_16x16.png`), wall posters and banners from `assets/broadcast/decor.json` ([`scripts/art/icon_atlas.gd`](scripts/art/icon_atlas.gd)); regenerate with `python3 tools/sprites/gen_items.py`.
- **Lighting.** [`scripts/art/lighting.gd`](scripts/art/lighting.gd) and [`data/lighting.json`](data/lighting.json): a per-biome ambient multiplies the floor and walls (`assets/shaders/light_mul.gdshader`, one quad, at most 32 lights in a uniform array; Compatibility and WebGL 2 safe), lights for torches, sconces, the crawler, muzzle flashes, projectiles, explosions, kills, sponsor crates, pickups, hazards, the stairs and the show spotlights in boss, challenge and elite rooms, and additive glows. Standing things are tinted on the CPU from the same light field, never below `actor_min`, so an enemy never disappears in the dark. Presentation only: nothing reads it back into the simulation, and the determinism fixtures are unchanged.
- **Broadcast layer.** [`scripts/ui/broadcast_overlay.gd`](scripts/ui/broadcast_overlay.gd) (between the world and the HUD): the broadcast filter, a LIVE bug with a viewer count that follows Ratings, lower-third name bars for elites and mini-bosses, and INSTANT REPLAY with letterbox bars after a boss goes down; the HUD's boss intro is an ON AIR lower third; camera drones hover near the crawler; fake-sponsor posters and banners hang on the north wall.
- **VFX.** `fx.gd` adds kill confetti, dodge dust and explosion smoke in palette colours (RNG-free, like every other cue).
- **Tests.** `tests/art_test.gd`.

After regenerating, re-import (`godot --headless --path game --editor --quit`) and commit the PNGs with their `.import` files.

## Biomes

Floors have a **biome by depth** ([`data/biomes.json`](data/biomes.json), [design](../docs/design/BIOMES_AND_TILESETS.md)): `stone_crypt` on floors 1–2, `fungal_cavern` on 3–4, `flooded_catacombs` on 5–6, `maintenance_tunnels` on 7–8 and `bone_foundry` from 9; every guild hall is a `guild_interior`. The generator stamps `room.biome` after the layout (no extra random draws, so seeds and the determinism fixtures are unchanged); the floor line and the intermission screen name the biome.

- **Art:** each biome with art has `assets/biomes/<id>/tileset_16x16.png` (8×6 slots of 16 px) and a `tiles.json` naming the 48 slots; [`scripts/biomes.gd`](scripts/biomes.gd) resolves `Biomes.region(biome, slot)` and the renderer draws through `_piece(slot, ...)`. Biomes without art (flooded, maintenance, foundry) draw the crypt atlas multiplied by their `fallback_tint`. Decals and small props are sprinkled per cell from a hash of the floor seed, room and cell.
- **Hazards:** a biome's `hazards[]` become floor patches in hostile rooms (`room_contents.gd`, its own RNG stream). Standing on a patch fires a telegraphed [`hazards.gd`](scripts/hazards.gd) entry carrying the biome's status: fungal **spore clouds** poison, **luminous puddles** slow; each re-arms after a few seconds. Collapse debris takes the biome's `grace_hazard` flavour (spore bursts in the caverns).
- **Enemies:** `biome_affinity` in [`data/enemies.json`](data/enemies.json) scales pick weights per biome (ENCOUNTER_RULES R11): spore puffers, nest mothers and shellbacks favour the caverns; rats stay common; band III humanoids and golems are rare there. The crypt lists no affinities, so floors 1–2 spawn exactly as before.
- **Regenerate the placeholder atlases:** `python3 tools/gen_biome_tileset.py [--mockups]` from the repository root, then re-import (`godot --headless --path game --editor --quit`).
- **Config knobs:** per biome `depths`, `fallback_tint`, `ambient`, `light`, `dressing` chances, `hazards[]` (`kind, tile, status, damage, telegraph, duration, rearm, radius, color, cells, per_room, room_kinds`) and `grace_hazard`.

## Enemy and RPG design references

See [the gameplay systems specification](../docs/design/ROOM_ENEMY_RPG_PROTOTYPE.md) for how to add enemy types, pick a behaviour mode, choose BFS/direct/stationary navigation, edit attacks and abilities, and tune enemy XP. [ENEMY_TIERS.md](../docs/design/ENEMY_TIERS.md) lists the roster, bands, guardrails and the `enemies.json` v2 schema; [ENCOUNTER_RULES.md](../docs/design/ENCOUNTER_RULES.md) the budgets and spawn rules. `Enemies.validate_catalogue()` rejects an unknown behaviour, attack type or ability by name, and checks every attack against the per-band guardrails (wind-up, damage, projectile speed). The player HUD shows six attributes, AC, HP, proficiency, level, and cumulative XP. D20 attacks use relevant stat modifiers, proficiency, and armor class. This is an action-game adaptation, **not full tabletop D&D**.

## Level-up and pause menus

When XP crosses a level threshold, two abilities rise by 1 (cycled by level: DEX + CON, STR + CON, DEX + WIS, STR + INT, CON + CHA; `perks.auto_stats`, cap 20), combat stops and a **Level Up** overlay shows **three cards** (gameplay rework PR 6, [COMBAT_AND_RPG §11](../docs/design/COMBAT_AND_RPG.md#11-rpg-progression-and-skills)). For quick testing, press **F9 during gameplay** to jump to the next level (debug-only shortcut).

- **Cards.** Mostly **perks** (passive items), weighted by rarity, by the build tags you already own and by whether the perk would complete a synergy; about one card in eight is a **stat package** ("Training Montage", e.g. +2 DEX +1 CON) and about one in eight a **skill rank** you can learn now. Each card shows its rarity as a coloured strip and border, its kind, name, tags, effect lines, the stack count, and **COMPLETES** / **TOWARD** a named synergy, with the flavour line below.
- **Pick** with the arrows, D-pad or left stick and Enter / A, or click. A multi-level XP award queues one pick per level.
- **Reroll** (under the cards): once per level-up, for 10 credits plus 5 per floor below the first; it redraws all three cards. The price is on the button.
- Offers are seeded from the run seed, the level and the reroll count only, so the same seed shows the same cards for the same picks and the combat dice never move.

New scores immediately update AC (DEX), max HP (CON), STR-based melee and DEX-based ranged attack bonuses, and any relevant damage modifiers on new attacks. Raising CON grants the corresponding max-HP increase to current HP. Everything resets on a new run.

Press **Esc** to open the pause menu. Choose **View character stats** to see your build, **Inventory** to see your weapons, ability slots, consumable, perks (with tags) and every synergy (`[ON]` or the tags still missing), **Skills** to see the tree and rebind the two ability slots, select one of the **windowed resolution presets** (1280×720, 1920×1080, 2560×1440: whole multiples of the 640×360 canvas) and click **Apply resolution**, or select **Resume game** to return. Fullscreen is on the Settings page. Large options may be limited by your monitor/window manager; resizing changes the canvas scale, never the 36×20 room. Esc resumes from either pause page. Pausing and leveling both freeze player movement, enemy AI, cooldowns, and projectiles; the collapse clock does not change. **The level-up screen cannot be skipped**; this is intentional for the current prototype.

Offers are built by the pure module [`scripts/content/perk_offers.gd`](scripts/content/perk_offers.gd), and menu rendering/input live separately in [`scripts/character_menu.gd`](scripts/character_menu.gd). Every page works with the keyboard alone or a gamepad alone (see [Input and accessibility](#input-and-accessibility)).

## Run flow and screens

`Game` (`scripts/game.gd`) is a state machine: `TITLE → RUNNING ⇄ PAUSED / LEVEL_UP → INTERMISSION → RUNNING (next floor) … → SUMMARY → TITLE or RUNNING`. Every change emits `Events.game_state_changed(previous, current)` with the state names. The screens are code-built `CanvasLayer`s in `scripts/ui/` (`title_screen.gd`, `intermission_screen.gd`, `summary_screen.gd`, `settings_screen.gd`, sharing `screen_base.gd`); they only emit requests, and `Game` acts on them. Simulation and the run clock (`run_time_seconds`) only advance in `RUNNING`.

**Settings** (`scripts/core/settings.gd`, a plain `RefCounted` with one shared instance, `Settings.shared()`) hold the window resolution preset, fullscreen, master, music and effects volumes (applied to the audio buses by `scripts/audio.gd`), damage numbers on/off, screen-shake intensity, the Wave 3C accessibility keys, the floor clock mode (`clock_mode`: `realtime` or `per_room`, read at each run start), the run companion (`companion`: `cat`, `off` or `hound`, read at each run start; see [Companions](#companions)) and remapped controls (see [Input and accessibility](#input-and-accessibility)). They are loaded and the window settings applied at startup, saved to `user://settings.cfg` on every change, and announced with `Events.settings_changed(values)`. `--script` test runs use `user://settings_test.cfg` instead.

## Editing the clock and floor

Open `data/prototype_rules.json`. Restart the game after editing it.

- `seed`: default seed (424242) used by tests and CI; the title screen picks a random seed for **New run** or takes one for **Seeded run**. Use **R** to reproduce a run, **N** for a new seed.
- `run.target_depth`: the floor whose exit wins the run (default 6).
- `run.rooms_by_depth`: number of visible **rooms per floor** for depths 1–6 (11, 12, 12, 13, 13, 14; gameplay rework PR 4), unrelated to the fixed 36×20 **tiles per room**. Deeper floors add `run.rooms_per_extra_depth` (2) per floor, capped at `run.max_rooms` (24). A hidden secret room comes on top. Floor *d* is generated from `RunState.floor_seed(d)`; floor 1 uses the run seed unchanged.
- `run.intermission_heal_ratio`: share of *missing* HP restored at the intermission (0.5, rounded up).
- `obstacle_count`: target blocking prop count for normal rooms (32 since PR 8, was 40; half are skull piles, half barrels, `RUBBLE_SHARE` in `room_contents.gd`); `room_obstacle_caps` caps the other kinds (safe rooms 14, trap 21, elite 32, boss and challenge 26, secret 6). Both scale with the room's 612 walkable cells.
- `player_ability_scores`: six editable starting attributes (STR/DEX/CON/INT/WIS/CHA); HP, AC, attack bonuses, and progression derive from these.
- `stat_score_cap`: upper limit for each ability score (default 20).
- `collapse.clock` (gameplay rework PR 5, [COLLAPSE_SYSTEM §4](../docs/design/COLLAPSE_SYSTEM.md#4-starting-time--d-04)): the real-time clock in seconds. Each floor starts with **round_up_to(route_factor × Σ route (pace + transit_seconds) + slack_seconds + slack_per_room × visible rooms, round_to)**, capped at `max_start_seconds` (600). `pace.<kind>` is `[base, per_depth]` seconds per room (PR 8, re-derived from the bot: normal `[18, 3.5]`, elite and challenge `[30, 4]`, boss `[45, 3]`), `transit_seconds` 4, `route_factor` 1.08, `slack_seconds` 0, `slack_per_room` 0, `round_to` 5: 130 / 145 / 160 / 175 / 190 / 205 s on floors 1–6 ([BALANCE.md](../docs/design/BALANCE.md)). Leftover time never carries over.
- `collapse.clock.room_rates`: drain multiplier per room kind (`start` and `guild_hall` 0 = paused, `shrine` 0.5 = slowed, `default` 1).
- `collapse.clock.gains`: seconds bought back: `room_clear` by kind (`default` 5, `elite` and `challenge` 10, `boss` 0), `wave_clear` 1 (every wave but the room's last), `secret_found` 8. Ratings add `show.json rewards.room_clear_seconds` on top.
- `collapse.clock.earned_cap` (PR 8): per floor, the gains whose ledger reason is in `reasons` (`room_clear`, `wave_clear`, `secret_found`, `ratings` and every `perk:` reason, the time from passive perk triggers) add up to at most `ratio` (0.2) × the floor's start time; the rest is refused (`floor_stats().time_capped`) and the HUD says so once. The boss kill, shrines, used items (`item:`) and any gain during grace are never capped (`RunState.add_time`).
- `collapse.clock.amber_seconds` (60) / `low_seconds` (`[30, 10]`): the HUD turns amber, then red and pulses; `Events.clock_low` fires once at each low threshold.
- `collapse.clock.per_room` (the per-room clock mode, [COLLAPSE_SYSTEM §14](../docs/design/COLLAPSE_SYSTEM.md#14-clock-modes-real-time-and-per-room)): `transit_seconds` (10) per door move, `by_kind` overrides per destination kind (`exit` 0), `revisit_ratio` (1.0) for a visited room; each floor starts with **round_up_to(Σ route move costs + explore_ratio (1.0) × backtrack_factor (2) × Σ off-route move costs + slack_seconds (10), round_to)**. Gains, the earned cap and grace are shared; `room_rates` do not apply.
- `data/show.json` (a separate file, PR 5): the ratings meter (`ratings`: tiers, decay, damage, combo), style event points (`style.events`), the ratings seconds per clear (`rewards.room_clear_seconds`), sponsor drops (`rewards.drops`: thresholds, limits, telegraph, distance, contents by tier, buffs), the floor bonus and the sponsor challenges (`challenges`: chance, kinds, types with text, target and weight). `ShowRules.validate` checks it at load; see [RATINGS_AND_SPONSORS.md](../docs/design/RATINGS_AND_SPONSORS.md).
- `collapse.route.weights` / `collapse.budget.*`: generator-only route weights and feasibility checks (the cheapest start → boss → exit route by these weights is the mandatory route; a route weight above `max_route_budget` 70 or a guild hall farther than `guild_max_ratio` 0.5 of it re-rolls the layout). They never touch the clock.
- `collapse.grace.seconds` (10) / `repeat_seconds` (5) / `max_per_floor` (2): the zero-clock grace period. `collapse.grace.waves[]` is the debris table (`above` seconds left, `interval`, `markers` per wave, `shake` px); `collapse.grace.debris` the marker (`radius` 14, `telegraph` 0.8 s, `damage` 2, `duration` 0.15 s, `hits_enemies`).
- `generation.special_rooms.counts_by_depth[]`: treasure / elite / challenge / trap / shrine counts; the last row whose `min_depth` ≤ depth wins, missing kinds keep the previous row's value (defaults: 1 treasure, 1 challenge and 1 shrine everywhere, elite 1 on floors 2 and 4+, trap 1 from floor 3). `secret_by_depth` gives 1 hidden secret room per floor. `guild_min_hops` (2) and `elite_min_hops` (2) are placement distances from the start room. Table: [PROCEDURAL_GENERATION, PR 4](../docs/design/PROCEDURAL_GENERATION.md#gameplay-rework-pr-4-current-rules).
- `generation.feasibility.max_attempts` (20) / `seed_stride` (104729): an infeasible floor is regenerated with `seed + attempt × stride`; the outcome is stored in `floor["feasibility"]`.
- `hazards.spike_plate` / `drain_plate` / `trap_plates`: pressure-plate hazards in trap rooms (spikes: 3 damage after 0.5 s, rearm 2 s; drain: −8 s after 0.6 s if you are still on it, one-shot; 2–4 plates per room, 1–2 of them drains).
- `interaction.radius` (26 px). `shrine` holds the trade-offs (`offers` 2; borrowed time, tithe, cursed gift settings).
- `run.starting_loadout` (`["wpn_crowbar", "wpn_nail_pistol"]`): content ids granted at run start.
- `items`: `consumable_slots` 6, `pickup_radius` 10 px (contact pickups), `hover_radius` 14 px (tooltip and E), `drop_spread` 18 px, `floor_start_every_floor`, `room_reward_kinds` (normal, elite, challenge), `nearby_enemy_radius` 64 px (the `nearby_enemies` condition).
- `credits`: `start` 0, `per_kill_xp_ratio` 0.1, `min_per_kill` 1, `room_clear` by kind.
- `shop`: `offers` 3, `rarity_price_multipliers`, `cha_discount_per_mod` 0.1, `max_discount` 0.5, `min_price` 1.
- `feel.stamina` (`max` 100, `regen_per_second` 30, `regen_delay` 0.6, `wis_regen_per_mod` 0.1).
- `feel.dodge` (`cost` 35, `distance` 48, `duration` 0.25, `iframes` 0.2, `recovery` 0.1, `cooldown` 0, the input `buffer` 0.12).
- `feel.attack_timing` (melee active / recovery 0.1 / 0.18 s, ranged recovery 0.28 s) and `feel.attack_move_multipliers` (arc 0.6, thrust 0.4, spin 0.5, ranged 0.85).
- `feel.knockback` (`default_melee` 20 px, `boss_mult` 0.25, `str_bonus_per_mod` 0.05).
- `feel.hitstop`: seconds per cue, plus the `window` / `window_budget` cap of 120 ms per 0.5 s.
- `feel.door_lock` (`delay` 0.5, `inset` 24, `failsafe_seconds` 15, `locking_kinds`).

<a id="the-collapse-clock"></a>**The collapse clock (v2, [COLLAPSE_SYSTEM.md](../docs/design/COLLAPSE_SYSTEM.md)).** The clock is real time in seconds and only runs while you play: pause, level-up, the map, dialogs, the shrine prompt and the intermission freeze it, and hit-stop frames do not count. The start room and guild halls pause it (`PAUSED`), shrines halve it (`SLOWED`). Doors are free and never refused; only the sealed exit refuses. Room clears (+5 s, +10 s elite and challenge), wave clears (+1 s), secret walls (+8 s), ratings (+0–5 s per clear), some items and shrine trades buy time back, each shown as a "+5s" float on the clock; since PR 8 clears, ratings and perk triggers buy at most 20 % of the floor's start time per floor. The HUD shows `m:ss`, amber at 60 s, red and pulsing at 30 s (faster under 10 s). When the clock reaches 0 by anything other than the exit, a **10 s grace period** starts: the clock becomes a red `COLLAPSE IN` countdown, doors stay unlocked, and falling-debris markers telegraph for 0.8 s before dealing 2 damage (a dodge's i-frames avoid them). Gaining any time stabilises the floor; a second zero on the same floor gives 5 s, a third collapses at once. The timer running out ends the run as **collapsed**. The unsealed exit always resolves first, so leaving during grace clears the floor. Door labels show `+5s` / `+10s` for a fight still ahead, `II` for paused rooms and `1/2` for a shrine. Each floor's room count, route and starting time are printed to the console when it starts. **Per-room mode** (Settings → Floor clock → Per room, from the next run): nothing drains; each door move costs 10 s (`DOOR -10s` on the HUD, the cost on door labels), the exit is free, moves during grace are free ([COLLAPSE_SYSTEM §14](../docs/design/COLLAPSE_SYSTEM.md#14-clock-modes-real-time-and-per-room)).

<a id="the-show-ratings-and-sponsors"></a>**The show: ratings and sponsors ([RATINGS_AND_SPONSORS.md](../docs/design/RATINGS_AND_SPONSORS.md), `data/show.json`).** A 0–100 ratings meter starts each floor at 10. Style events score points × a combo multiplier (×1.15 per combo step after the first, up to ×2.5): kills (+ melee, crit, overkill, low-HP, elite, boss, environment bonuses), multi-kills within 0.6 s, close dodges, chain explosions, no-hit and speed waves and rooms, and won challenges. After 2 s without one the meter decays (1.6/s in a fight, 0.5/s outside, ×3 while passive: standing still without attacking or hiding over 180 px from every enemy); a hit costs 6 + 1.5 × damage and resets the combo. Tiers are DEAD AIR, WATCHABLE (20), TRENDING (40), MUST-SEE (60) and LEGENDARY (80); a tier up gets a banner and an announcer line. Rising past a threshold mid-fight drops a **sponsor crate** (at most 2 a room, 5 s apart): a shadow for 0.8 s at a seeded spot 36–84 px away, then a pickup with health, credits, a consumable or a 10 s buff (Rapid Fire, Overdrive, Sprint Deal, Lucky Break). Each room clear adds 0 / 1 / 2 / 3 / 5 s to the clock by tier (PR 8; within the floor's earned-time cap), and the exit pays 0–32 credits by the floor's mean rating, plus a pick 1 of 2 in the next start room at MUST-SEE or better. About 35 % of combat rooms post a seeded **sponsor challenge** in the HUD strip (melee only, no damage, no dodge, a speed clear, explosion kills, crit kills, a combo, a multi-kill, close dodges): a win drops a prize crate and scores +25; a failure is only a toast. The intermission and the summary show the peak tier and best combo.

**Special rooms.** Side rooms (never the guaranteed spine) can be a **treasure** room (a chest that rolls `treasure_room`), a **challenge** room, a **trap** gauntlet, a **shrine**, an **elite** room (+10 s on clear) or a hidden **secret** room; the **guild hall** has a rest station (full heal, once per floor) and the shop (see [Items and loot](#items-and-loot)). Details below.

## Rooms, waves and props

Gameplay rework PR 4. Design: [ENCOUNTER_RULES §3.1–3.2, §7.1](../docs/design/ENCOUNTER_RULES.md#31-waves-gameplay-rework-pr-4), [PROCEDURAL_GENERATION, PR 4](../docs/design/PROCEDURAL_GENERATION.md#gameplay-rework-pr-4-current-rules).

- **Waves.** A combat room's threat budget (`enemies.json` `encounters.budget`, base 14 + 5 per depth) is split into 2–3 waves (`encounters.waves`; elite and challenge rooms always 3). Wave 1 stands in the room on entry. The next wave starts when at most one enemy (or 25 % of the wave's threat) is left, 12 s after the last one landed, or 0.6 s after a wipe. Each later spawn telegraphs for 0.65–0.9 s on a spot at least 96 px from the crawler and never in an obstacle; until it lands it lives in `room_state.incoming`, so nothing can hit it and it cannot act. The HUD shows "WAVE 2/3", a banner announces each later wave, and the doors stay sealed until the last wave is dead. Code: [`waves.gd`](scripts/waves.gd) (pure rules), [`wave_director.gd`](scripts/wave_director.gd) (the node), `EnemySystem.generate_waves`. Signals: `wave_started`, `wave_cleared`.
- **Room kinds.** **Challenge:** doors stay open until you ring the altar (E); then 3 waves at 1.6× budget, and a `challenge_room` chest (never common). **Shrine:** two seeded trade-offs in a choice dialog: blood pact (+2 damage, −3 max HP), borrowed time (+3 ticks for 30 % of your current HP), tithe (half your credits for a full heal and +1 tick) or cursed gift (a treasure-room item and a curse: 20 % more damage taken). **Trap:** a gauntlet of spike lines, rolling debris and timed plates between the doors and a `trap_room` chest on the farthest cell; no enemies. **Elite:** 3 waves at 1.5× budget, the elite in the last one. **Secret:** behind a cracked wall of a neighbouring room; 3 shots or swings (or a blast within 64 px) open it. It costs no ticks and holds a `secret_room` chest and 10–18 credits.
- **Props** ([`props.gd`](scripts/props.gd) placement, [`prop_system.gd`](scripts/prop_system.gd) live; `prototype_rules.json` `props`). Crates (1 HP) and barrels (2 HP) block like obstacles until a shot, swing or blast breaks them; they may drop credits (30 %) or a health orb (12 %). **Explosive barrels** (red, yellow band; 0–3 per normal room) light on any hit, flash a 0.5 s fuse ring, then blow up: 46 px, 14 + 3 per depth damage to enemies and 4 (+0.5 per depth) to the crawler, knockback for both, and they light other explosives (0.22 s chain fuse) and break crates. Their kills are **environment kills** (`Events.enemy_killed_by(id, flavour)` with `environment_kill`, also for `trap:` and `hazard:` sources). Props never cut a door off: every door stays reachable with every prop standing.
- **Room-clear rewards** ([`room_rewards.gd`](scripts/room_rewards.gd), `room_rewards`): one seeded roll per cleared normal, elite or challenge room, on top of the flat credits, placed where the last enemy fell. Normal rooms: nothing 30, credits 30 (4–8 + 2 per depth), health orb 17 (30 % of max HP), consumable 15, **pick 1 of 2** 8 (two items; taking one with E makes the other vanish). Elite rooms lean to choices, challenge rooms to credits and health. Same room, same reward (`LootRules.seed_for`), never `RunState.rng`.
- **Pace and balance.** [`tools/room_pace.gd`](../tools/room_pace.gd) plays the real game with a dodging bot: rooms (`--kind normal|elite|challenge|boss`), whole floors on the clock (`--floors`) or full runs from floor 1 to 6 with real level-ups (`--run`), as a `--profile competent|average|passive` player (`--no-dodge` to compare). [`tools/balance_sweep.sh`](../tools/balance_sweep.sh) runs every probe (12 seeds each) into `captures/balance/`. Targets, method and results: [BALANCE.md](../docs/design/BALANCE.md); `tests/balance_test.gd` keeps the clock, boss and encounter numbers inside the measured bands. `--perks none|greedy` (PR 6) levels the crawler on arrival through the real level-up flow and either takes only stat packages or lets a greedy picker build toward synergies; the comparison is in COMBAT_AND_RPG §11.

## Bosses, elites and mini-bosses

Gameplay rework PR 7. Design: [ENEMY_TIERS §0.2](../docs/design/ENEMY_TIERS.md#02-bosses-elites-and-mini-bosses-pr-7), [ENCOUNTER_RULES §3.3](../docs/design/ENCOUNTER_RULES.md#33-bosses-elites-and-mini-bosses-pr-7).

- **Boss scripts** live in [`data/bosses.json`](data/bosses.json).
  - `defaults` sets the roar, intro card, gap minimum, bullet styles and boss-down payout. `scripts` holds one script per boss or mini-boss: title, epithet, sponsor, `phases` (`below`, name, announce, `arena`, weighted `patterns`), `patterns` (telegraph, recovery, cooldown, move, `range`, timed `steps`) and sponsor `challenges`.
  - An enemy uses a script with `"script": "<id>"` in `enemies.json`. It then needs no `attacks` or `phases`.
  - Primitives: `ring`, `fan`, `spiral`, `beam`, `slam`, `swipe`, `charge`, `summon`, `debris`, `puddle`, `spotlight`, `pyro` and `move`. Their fields are listed in [`boss_brain.gd`](scripts/boss/boss_brain.gd).
  - `BossBrain.validate()` runs at startup and in tests. It checks phase counts and thresholds, ≥ 2 patterns per phase, telegraphs ≥ 0.4 s, a dodge gap on every step (`gap_report`), bullet speed, the boss hit cap and summon ids.
- **Code layout** (all under `scripts/boss/`):
  - `boss_brain.gd`: pure; the state machine, pattern choice, shapes and gaps.
  - `boss_runtime.gd`: `combat.bosses`; bullets, shockwaves, beams, hazards, summons through `room_state.incoming`, phase checks, the roar and the arena.
  - `boss_director.gd`: `game.boss_director`; the intro card, banners, flashes, ratings and the boss-down payout.
  - `elite_behaviours.gd`: `combat.elites`.
  - `boss_render.gd`: telegraphs, bullet styles, shockwaves, beams, auras and icons.
  - The HUD draws the boss bar and the intro card.
- **Intro card:** entering the boss room puts Game in `State.BOSS_INTRO` for 1.5 s (`defaults.intro_seconds`). Confirm or interact skips it after 0.45 s. PR 8: the first walk-in also heals `defaults.touch_up_ratio` (0.6) of the missing HP (the pre-show touch-up, `BossDirector.touch_up`); walking back in heals nothing.
- **Signals:** `boss_intro_started` / `boss_intro_ended`, `boss_phase_changed(instance_id, definition_id, phase, info)`, `boss_pattern_ended`, `boss_down(definition_id, info)`, `miniboss_spotted`, `elite_spotted`.
- **Ratings** (`show.json` style events):
  - Boss events: `boss_no_hit_phase` 10, `boss_phase_speed` 8 (a phase in ≤ 18 s), `boss_perfect_dodge` 4 (a pattern dodged with a close call) and `boss_down` 12 (×1.5 per clean phase).
  - Kills: `miniboss_kill` 12; `elite_kill` is now 10.
- **Boss sponsor challenges:** each boss room posts one of its script's challenges. The types are `boss_no_hit_phase`, `boss_speed_phase`, `boss_dodges` and `boss_melee_finish`.
- **Elites** (`enemies.json` `elites.modifiers`): volatile, splitting, overclocked, riot shield, leeching, blinking, copycat and rallying.
  - Each modifier has an aura tint, an icon, a callout, a `min_depth` and a weight.
  - Elites come in elite rooms' last wave and in normal rooms' final wave (`encounters.elite_chance_by_depth`).
- **Mini-bosses** (`encounters.miniboss`): on floors 3+, a challenge room's final wave brings a mini-boss 65 % of the time.
- **Sprites:** generated sheets v2 (idle, walk, windup, strike, hurt, death; phase sheets per boss) made by `tools/sprites/gen_sprites.py` (art direction PR, see [Art pipeline](#art-pipeline)).
- **Boss pace:** `godot --headless --path game --script ../tools/room_pace.gd -- --kind boss --perks none|greedy`.

## The System

The dungeon is narrated by an indifferent, game-show-flavoured **system** (design: [GAME_DESIGN.md §8](../docs/design/GAME_DESIGN.md#8-the-dungeon-system-announcer-presentation-layer)). It is presentation only: it listens to `Events`, never changes the run, and never writes the HUD message line, which stays terse gameplay status.

- **Toasts (compact feed since PR 5).** Up to two short toasts in a small font at the top right, just under the HUD strip and the minimap, over the room's north-east corner (at most 190 px wide); since PR 6 each toast is measured and placed under the previous one, so two-line toasts never overlap and the feed stops above the room's middle band; achievement toasts use an even smaller font. Each toast stays 1.8 s plus 0.03 s per character (at most 3.5 s), and queued lines older than 4 s are dropped, so the feed never lags. Big moments (a tier up, a won challenge, waves, room clears, the boss) are HUD banners instead; on the title, summary and intermission screens they stack from the bottom edge, under the centred panel, so they never hide a button. Each line has a priority from 1 to 5. Toasts are spaced at least 2.5 s apart, except priority ≥ 4 (boss room, grace, level-up, achievements, outcome), which also replaces a weaker toast after it has been up for 1 s. While the pause or level-up menu is open, toasts wait: low-priority ones are dropped and priority ≥ 4 shows when the menu closes.
- **System log.** Press **L** or **L3** (action `toggle_log`, on the controls screen) for the last 50 lines, during play or over the pause menu.
- **Achievements.** 32 in [`data/achievements.json`](data/achievements.json). When one unlocks, a toast appears and the profile is saved. **Esc → Achievements** lists them all (secret ones show as ??? until earned).
- **Profile.** `user://profile.json` keeps unlocks (with timestamp and seed) and lifetime stats: runs, best depth, total kills and floors, victories, collapses, deaths by cause, last seed. It is saved on every unlock and at the end of every run. A missing file starts blank; an unreadable one is renamed to `profile.json.corrupt`. Read it anywhere with `const Profile = preload("res://scripts/core/profile.gd")` and `Profile.best_depth()`, `total_runs()`, `total_kills()`, `total_floors()`, `victories()`, `deaths_by_cause()`, `last_seed()`, `is_unlocked(id)`, `unlocked()` or `stats()`.
- **Telemetry.** Each finished run writes `user://telemetry/run-<unix>-<seed>.json`, and the newest 50 are kept. A report holds `RunState.summary()` (with the show's floor and run records: peak tier, best combo, style counts, crates, challenges), the clock ledger, seconds per room (`"<depth>:<room>"`), a count of every bus signal, the run's unlocks and every announcer line with its fate (`shown`, `preempted`, `dropped_modal`, `dropped_stale`, ...), for tuning.
- **Where `user://` is:** Linux `~/.local/share/godot/app_userdata/DCC Game/`, Windows `%APPDATA%\Godot\app_userdata\DCC Game\`, macOS `~/Library/Application Support/Godot/app_userdata/DCC Game/` (the folder follows `config/name`; before Wave 3D it was `DCC Game — Technical Prototype`, and data there is not migrated). Headless test runs (`--script`) use the `test/` subfolder so they never touch your profile.

**Adding lines.** Edit [`data/announcer.json`](data/announcer.json): `lines` maps a trigger key to an array of `{"text", "weight", "priority", "cooldown_seconds", "once_per_run", "category"}`. Text is at most two lines (`\n`) of 90 characters. Placeholders are `{depth}`, `{kills}`, `{clock}` (m:ss), `{seed}`, `{level}`, `{hp}`, `{max_hp}`, `{xp}` and `{room}`, plus some that only certain triggers can use: `{enemy}` (kills, big hits, the defeat obituary), `{damage}`, `{streak}`, `{achievement}` / `{quip}`, `{idle}`, and the show's `{tier}`, `{combo}`, `{count}`, `{contents}` and `{challenge}` (PR 5, see `TRIGGER_PLACEHOLDERS` in `scripts/core/announcer_lines.gd`). Categories are `flavour`, `warning`, `celebration`, `sponsor`, `taunt`, `obituary`, `achievement` and `system`. Selection is weighted and seeded (`run seed ^ request counter`), so a replayed seed replays its lines. A shown line puts its trigger on cooldown, and a `once_per_run` line is not repeated until the next run. `tests/announcer_test.gd` validates the file: known triggers, unique texts, placeholders allowed for the trigger, numeric ranges, and at least 5 lines per common trigger. Everything is original writing. Keep the tone corporate, cheerful and indifferent, aim the joke at the situation, never at people, and keep it PG-13.

**New triggers and custom announcements.** Room kinds get `room_entered.<kind>` (add the kind to `ROOM_KINDS` in `scripts/core/announcer_lines.gd`), each enemy may get `enemy_killed.<definition_id>`, and fixed keys live in `FIXED_TRIGGERS`. From any system:

```gdscript
Events.announcement_requested.emit("chest_opened", {})                  # a line from the data
Events.announcement_requested.emit("mimic_bit_you", {"text": "That chest had teeth.", "priority": 3})
```

Unknown triggers with a `text` show that text verbatim (priority defaults to 2, category to `system`). **New achievements** are a JSON record whose `event` is a signal name and whose `requires` maps keys (`run.kills`, `room.damage_taken`, `floor.revisits`, `floor.seconds`, `hp_fraction`, `clock`, `depth`, `life.kills`, `event.<field>`, ...; see `TRACKER_KEYS` and `LIVE_KEYS` in `scripts/core/achievements.gd`) to `{"<op>": value}` with `>=`, `<=`, `>`, `<`, `==`, `!=`, `in` or `contains`. Achievements can also be granted directly with `Events.achievement_unlocked.emit(id)`.

## Audio

Sound is a presentation layer on the `Events` bus (`scripts/audio.gd`, the `Audio` child of `Game`); nothing in the simulation depends on it, and it never touches `RunState.rng`.

- **Buses.** [`default_bus_layout.tres`](default_bus_layout.tres) defines `Master → Music, SFX, Ambient, UI` (wired in `project.godot`, `[audio] buses/default_bus_layout`). `Audio.ensure_buses()` adds any that are missing, so a stale layout never breaks playback.
- **Settings.** `master_volume`, `music_volume` (also the Ambient bus) and `sfx_volume` (also the UI bus) are 0–1 sliders on the settings page, saved to `user://settings.cfg` and applied on `Events.settings_changed` with `linear_to_db` (0 is -80 dB and mutes the bus, 1 is 0 dB). Defaults: 1.0 / 0.8 / 1.0.
- **Sound effects.** A pool of 12 `AudioStreamPlayer`s plays one-shots round-robin; when every player is busy the oldest slot is reused. Each cue has a `cooldown` (so thirty rat hits in one frame play once), a `max_instances` cap on simultaneous copies and a `pitch_var` spread (combat sounds vary ±6 %). Hits after a swing use the melee hit, after a shot the ranged hit, criticals a higher-pitched variant.
- **Music and ambience.** The Music and Ambient buses each own two players and crossfade (0.6 s) when the Game state changes: `TITLE` → title theme, `RUNNING` → crypt drone, a live boss room → boss drone, `INTERMISSION` / `SUMMARY` → the theme at a lower mix. Pause, map and dialog keep the current tracks. Both loops are seamless (whole-cycle oscillators, a `smpl` loop chunk the importer picks up).
- **Menus.** Every `Button` / `Slider` in the tree is hooked through `SceneTree.node_added`: focus plays `ui.move`, a press `ui.confirm`; opening the pause menu plays `ui.open`, resuming `ui.back`.
- **Headless.** The Dummy audio driver still advances playback, so `tests/audio_test.gd` runs the real node; nothing needs a device.

**Regenerating sounds.** Every WAV is synthesised by [`tools/gen_sfx.py`](../tools/gen_sfx.py) (Python 3, standard library only, deterministic): `python3 tools/gen_sfx.py` from the repository root rewrites `assets/audio/{sfx,ambient,music}/*.wav` (22050 Hz, 16-bit mono, peak -6 dBFS, about 2 MB in total); `--only melee_hit level_up` rewrites a subset. See [`assets/audio/README.md`](assets/audio/README.md).

**Adding or retuning a sound.** Edit [`data/audio.json`](data/audio.json). `cues` maps a trigger to `{"stream", "bus", "volume_db", "pitch_var", "cooldown"}` plus optional `max_instances`, `pitch`, `group` (cues in a group share one cooldown) and `loop` (music/ambient only). A trigger is an `Events` signal name (`chest_opened`), a signal with a payload variant that `audio.gd` picks (`melee_swung.player`, `projectile_fired.enemy`, `enemy_damaged.critical`, `enemy_damaged.melee` / `.ranged`, `player_damaged.hazard`, `credits_changed.gain` / `.spend`, `ticks_changed.gain` / `.loss`, `run_ended.victory` / `.defeat`, `message.<category>`), or a reserved `ui.*`, `music.*` or `ambient.*` name. A signal that is only a cue name (`SIMPLE_SIGNALS` in `audio.gd`, e.g. `item_used`, `level_up`, `skill_learned`) needs no code; delete a cue to mute it. Signals another wave has not landed yet go in `pending_signals` (empty now that `skill_used` has landed). `states` maps Game states (and `RUNNING.boss`) to a Music and an Ambient cue. From code: `game.audio.play("item_used")` (returns false when throttled or capped), `audio.set_track("Music", "music.title")`. `tests/audio_test.gd` validates the file: streams exist, buses, numeric ranges, every signal named exists on `Events`, every cue the code asks for is mapped.

## Run tests

From the repository root, with `godot` pointing to Godot 4.7.2 (or `GODOT=/path/to/godot`):

```sh
game/tests/run_all.sh            # reuse the import cache in game/.godot
game/tests/run_all.sh --clean    # delete game/.godot first (CI does this; also CLEAN_IMPORT=1)
```

It runs, failing fast with a summary: the import step, `tests/scripts_parse_test.gd` (compiles every script; the import alone does not report parse errors), `tests/smoke_test.gd`, every other `tests/*_test.gd`, and a short launch of the main scene. A step fails on a non-zero exit, a timeout (`TEST_TIMEOUT`, default 180 s per step), or any `SCRIPT ERROR` in its output. GitHub Actions runs the same script with `--clean` (`.github/workflows/godot-ci.yml`, on pull requests and pushes to `main`). **A segfault (exit code 139)** in the import or the first test after new or changed WAV assets is a stale import cache: re-run with `--clean`.

| Test | Covers |
| --- | --- |
| `playfield_test.gd` | D-16: 36×20 rooms (34×18 walkable, 16 px), the 640×360 canvas, integer scaling and presets, the web stretch rule, door cells and centres, and for every room of 12 seeds the full obstacle count, open centre and door-to-door reachability |
| `smoke_test.gd` | Pure logic: layout, assets, RPG math, catalogue, generation, obstacles, encounters, facing, Input Map |
| `biomes_test.gd` | `biomes.json` validation and depth bands, biome on every room (depths 1–8, guild halls → guild_interior), atlases 128×96 with complete `tiles.json` in the master palette, renderer slot lookup and fallback tint, fungal patches as valid hazard entries, affinity weights (depth 1–2 unchanged), a live fungal floor |
| `art_test.gd` | Art direction PR: every shipped `tiles.json`, `items.json` and `decor.json` validates and broken mappings (tile size, missing PNG, cell outside the grid, unknown atlas, missing slot or icon) are rejected; per-item icons beat kind icons; every enemy, boss, mini-boss and character sheet has the six animations with the style guide's frame counts at its cell size, phase sheets for bosses (3) and mini-bosses (2); playback timing, looping, holds and mirrored facings; the `lighting` setting persists and rejects junk, `off` builds no lights and hides the light layers, the 32 / 12 light budgets, the crawler light kept, the actor floor, high contrast; 3/4 wall draw order; the viewer count |
| `determinism_test.gd` | Seed 424242 floor signature, kind-masked geometry, obstacle maps, encounters and a scripted combat trace equal captured constants (regenerated in Wave 2E for the special rooms, and in gameplay rework PR 2 for the 36×20 rooms: obstacle maps, encounters and the combat trace changed, the floor signature and geometry did not; in PR 3, only the combat trace, for the hit rule, the tempo and the AI; in PR 4, everything including the geometry, for the 11-room floor, props and waves; and in PR 7, the encounters only, because the boss room now holds the 650 HP scripted brute alone. The obstacle probe includes destructibles and the encounter probe every wave) |
| `run_state_test.gd` | `RunState`: start_run, multi-level XP, auto stat growth and stat packages, damage/heal clamps, the clock (`add_time`, `drain_clock`, ledger), telemetry, summary |
| `enemies_test.gd` | Enemy schema v2 (shipped and broken records), roster, budgets within 10 % and composition rules over 20 seeds × depths 1–6, boss/elite rooms, spawn constraints, veteran/elite scaling, phases, twin_shot geometry, dormancy and wind-up state machine, PR 3 tempo data within the role ranges, separation, flanking and strafing |
| `enemy_combat_test.gd` | Live `Combat`: wind-up timing and dodging, dormancy on entry, twin_shot hits a still crawler, scripted boss phase thresholds and roars, wards and volatile elites, summon caps, hazards, support wards, knockback, `boss_defeated` for every boss |
| `boss_test.gd` | PR 7, about 450 checks:<br>• **Pure:** the boss scripts validate, and broken scripts are rejected; the phase thresholds of every scripted enemy; pattern choice is seeded and replays, never repeats back to back, mixes ≥ 2 patterns per phase, and skips cooldowns; every pattern of every script runs, telegraphs for its time, draws its shapes and leaves a dodge gap in every volley it fires; bosses by depth; mini-boss and elite-modifier rules by depth.<br>• **Live:** roar invulnerability and the final-phase flag; the stunned ×1.25; each of the 8 elite modifiers in play, with one callout per elite; a mini-boss announcement, phase and kill rating; summons through `incoming`, with the cap and death cleanup; the intro card freezing the clock and the boss, and the boss challenge it posts; the boss-down payout (clock, ratings, slow motion, loot box); the boss challenge rules; bullet contrast on every biome palette |
| `events_test.gd` | `Events` signals during scripted door transitions, kills, boss gate, death, collapse and floor clear |
| `menu_integration_test.gd` | Live `Main.tscn`: level-up/pause modals, state machine, resolution, F9/R, Input-Map-driven physics loop; gamepad-only traversal (synthesized joypad events): title → Settings → Remap controls → B → B, Start → pause → Inventory → B → B, Back → map → B |
| `input_test.gd` | Wave 3C: aim source rules (stick beats mouse, deadzone, movement fallback, hold), aim-assist geometry, event-string round trips, rebinding (apply, swap, refuse, reserved, movement arrows, pause), defaults, `[input]` and accessibility persistence, text-scale helper, high contrast, reduced flash in `fx`, device hints, controls screen capture / cancel / reset, choice-dialog B, settings rebuild, live gamepad aim and reticle |
| `skills_test.gd` | Skill points per level, `can_learn` rules, ranks replacing each other, INT scaling, slots, Sidestep / Hype in play, refusals, `cooldown_reduction` skills/dodge, Input Map collisions, level-up overlay and Skills page picks |
| `run_loop_test.gd` | Title → `start_run`, room counts and starting times by depth (11 rooms and 130 s on floor 1 for 424242), exit → intermission → fresh floor with carried XP/HP and a fresh clock, exit with half a second left, victory on floor 6, summary after death/abandon with Retry/New/Title, run-time freeze, pause → settings, `user://` settings roundtrip |
| `scripts_parse_test.gd` | Every script under `scripts/` and `tests/` compiles |
| `announcer_test.gd` | Announcer data validator, placeholders, seeded selection, cooldowns, once-per-run, preemption, rate limit, modal suppression; live toasts, log, achievements page and telemetry in `Main.tscn` |
| `collapse_test.gd` | Collapse clock v2 (PR 5): pace and starting seconds (130 / 145 / 160 / 175 / 190 / 205 for depths 1–6), the per-floor earned-time cap, room rates, gains, door labels, m:ss; the live clock (drains only while RUNNING, paused and slowed rooms, free doors, clears buy time, low-time events); grace lifecycle in seconds (10 s, stabilise, 5 s, third zero), debris waves, exit during grace, modal freeze, hazards module, route budgets, route sweep, feasibility re-roll |
| `balance_test.gd` | PR 8 balance guard (BALANCE.md): starting seconds per depth inside their bands and growing, the earned-time cap and gain sizes, boss HP inside the band, mean boss hit vs the crawler's HP per depth, rematches on the second floor of each pair, boss pauses, mean enemy HP of a normal room per depth |
| `show_test.gd` | PR 5 show layer: config validation, tiers and hysteresis, combo multiplier, every style event on the live Game, damage drop and passive decay, drop placement (never on the crawler, obstacles, props or enemies; seeded) and gates, the 0.8 s telegraph, crate contents and labels, the four buffs applying and expiring, every challenge type's success and failure and the ~35 % post rate, ratings seconds on clears, the floor bonus, HUD clock floats and banner dedupe |
| `rooms_test.gd` | Special-room placement over 20 seeds × 6 depths, PR 4 room counts and mix guarantees over 60 seeds per depth, interiors and obstacle caps, chest / shrine trade-offs / guild rest / trap plates on the live game, the interaction registry, the floor map overlay |
| `waves_test.gd` | Gameplay rework PR 4: wave counts per kind, trigger rules (mostly dead, timer, gap, breather), telegraphs harmless and invulnerable, spawn distance from the crawler and never in obstacles over 25 seeds × depths 1–6 × every door, doors sealed between waves, `wave_started` / `wave_cleared` order, challenge arming |
| `room_kinds_test.gd` | Gameplay rework PR 4: prop placement and reachability sweep, crates and barrels, explosive chains, damage and knockback to enemies and the crawler, the `environment_kill` flavour, secret walls and reachability once revealed, gauntlet layout and damage, the challenge altar, seeded room-clear rewards and pick 1 of 2 |
| `inventory_test.gd` | Wave 2B: starting loadout, weapon / active swaps and drops, active recharge by seconds / rooms / floors, the consumable slot and its swap, passive stacking and stats, scripted pickups, chest and boss loot box, credits, the shop, `grant_ticks` stabilising the grace, loot determinism, Input Map collisions |
| `perks_test.gd` | PR 6: every lootable perk through a probe table (one observable behaviour each), stacking to `stack_max`, synergies on and off with the banner, level-up cards (weights, determinism, reroll cost and limit, stat and skill cards), rarity tables and `sponsored`, the consumable slot, the two ability slots with the active item, input trim and settings migration, the controls screen list, card / pickup / toast layout |
| `items_combat_test.gd` | Wave 2B: starter weapons match the PR 3 tempo numbers, spread / burst / beam / pierce, melee arc / thrust / spin geometry, `on_hit` and DoT, shields and player statuses, the decoy, boss immunity, `on_kill` / `on_damage_taken`, hazard statuses, a render pass |
| `hit_rules_test.gd` | Gameplay rework PR 3: crit / graze / hit classification and one d20 per attack, natural 1 and 20, graze damage ≥ 1, crit range from DEX and items, 60 projectile contacts and 40 melee swings that all deal damage through AC 40, enemy strikes and bullets always landing on the crawler (not through dodge i-frames), number styles, crit hit-stop, squash, flash and sparks, graze knockback, `critical_hit` events, determinism |
| `combat_feel_test.gd` | Wave 2D: dodge distance, timing and i-frames, stamina cost/delay/regen and the two-chain rule, dodge refusals, knockback (resist, walls, interrupts, boss cap, crawler), hit-stop freeze and budget, damage numbers and the setting, movement penalties, door lock timing/kinds/grace/clear, locked-door dodge, 15 s failsafe |
| `companion_test.gd` | Wave 3E: `companions.json` validation, flag off (no node, no enemy keys, `RunState.rng` untouched), spawn beside the crawler, follow / leash / stuck teleports, target selection and the crawler's mark, bites on cooldown through `apply_damage` (source `companion`), XP and credits but no `on_kill`, the retarget rule, strikes and bullets on the companion, downed / channel / auto / floor-start revive, room-entry teleport, stay command, F8, per-seed determinism |
| `achievements_test.gd` | Achievements on scripted event sequences (never twice), profile save/load and corrupt-file recovery, telemetry report keys and 50-file retention |
| `release_test.gd` | Wave 3D: `version.json` keys and agreement with `config/version`, project name and 128×128 icon, `export_presets.cfg` (Linux / Windows presets: embedded PCK, x86_64, no console wrapper, paths under `../builds/`; unsigned macOS; the Web preset single-threaded, no COOP/COEP, no PWA, adaptive canvas, exported by `web-preview.yml`), the title screen's bottom-right `v<version> · <commit>` label |

## Builds and versions

Wave 3D. Usage, the release workflow and how to cut a tag are in the [root README](../README.md#run-test-and-build); the details:

- **Presets** ([`export_presets.cfg`](export_presets.cfg)): `Linux x86_64` → `../builds/linux/dcc-game`, `Windows x86_64` → `../builds/windows/dcc-game.exe` (both embed the PCK, no console wrapper; Windows resources are set by Godot's built-in PE editing, no rcedit) and `macOS` → `../builds/macos/dcc-game.zip` (universal, `codesign/codesign=0`, unsigned; users must allow it in Gatekeeper). `Web` → `../builds/web/index.html` (plus `index.js`, `index.wasm`, `index.pck` and icons beside it; see [Browser build](#browser-build)). All presets exclude `tests/*` and include `*.json`. `builds/` is git-ignored; create the folder before exporting. The universal macOS export needs `rendering/textures/vram_compression/import_etc2_astc=true`, which is set in `project.godot` (no 2D texture here uses VRAM compression, so nothing re-imports).
- **Templates:** Godot 4.7.2 export templates (`linux_release.x86_64`, `windows_release_x86_64.exe`, `macos.zip`, and `web_nothreads_release.zip` for the browser) in `~/.local/share/godot/export_templates/4.7.2.stable/` (or `$XDG_DATA_HOME/godot/...`). CI installs them through `chickensoft-games/setup-godot` (`include-templates: true`), falling back to the official `.tpz`.
- **Version:** `application/config/version` in `project.godot` (semver) is the single source. [`version.json`](version.json) holds `{version, commit, built_at}`; the committed file says `commit: "dev"`. [`tools/stamp_version.py`](../tools/stamp_version.py) rewrites it from `config/version` and `git rev-parse --short=7 HEAD` (`--commit`, `--built-at` override; `--reset` restores the committed default). [`scripts/core/version_info.gd`](scripts/core/version_info.gd) reads both (`VersionInfo.info()`, `label_text()`), and the title screen shows the label bottom-right.
- **Icon:** `config/icon` is [`assets/ui/icon.png`](assets/ui/icon.png), a 128×128 placeholder from [`tools/gen_icon.py`](../tools/gen_icon.py).
- **Screenshots:** see [Capture screenshots](#capture-screenshots). The README set is `tools/capture.sh --set readme --out docs/art/screenshots`.

### Browser build

The **Web** preset is single-threaded (`variant/thread_support=false`): it needs no `SharedArrayBuffer` and no COOP/COEP headers, so any static host works, GitHub Pages included. The canvas follows the browser window (`html/canvas_resize_policy=2`, Adaptive), the renderer is Compatibility (WebGL 2), and there is no PWA. Export it locally (with the 4.7.2 web templates installed) and serve the folder with any static server:

```sh
mkdir -p builds/web
godot --headless --path game --export-release "Web" ../builds/web/index.html
python3 -m http.server -d builds/web 8060    # then open http://127.0.0.1:8060/
```

Browser-only behaviour is guarded with `OS.has_feature("web")`: the title screen has no **Quit** button (closing the tab quits), the settings page and pause menu hide the window-resolution controls, and `Settings.apply_window()` never resizes or moves the window (a saved fullscreen setting is still requested; the browser may refuse it outside a click). `user://` (settings, profile, telemetry) lives in the browser's IndexedDB. Audio starts after the first click or key press, as browsers require. Text uses Godot's built-in font only (the browser has no system font fallback), so UI strings should stay within its glyphs: `→` showed as a box and became `->`.

**Previews.** [`.github/workflows/web-preview.yml`](../.github/workflows/web-preview.yml) exports the preset on every push to `main` and every pull request and deploys it to the `gh-pages` branch: `main` at https://drflgd.github.io/DCC-Game/ and pull request *N* at https://drflgd.github.io/DCC-Game/pr-N/. It posts (and then updates) one comment on the pull request with the link, boots the page in headless Chromium and uploads those screenshots as the `web-shots` artifact, and removes `pr-N/` when the pull request closes. Pull requests from forks are built but not deployed. **One-time setup (a repository admin, in the browser):** Settings → Pages → Build and deployment → Source **GitHub Actions**. [`pages.yml`](../.github/workflows/pages.yml) then serves the `gh-pages` branch after every Web preview run.

## Capture screenshots

[`tools/capture.sh`](../tools/capture.sh) takes 1280×720 screenshots (the 640×360 canvas at 2×) of key moments of one seed from the real game, so a pull request can show before/after shots. It runs Godot under Xvfb with the OpenGL renderer (Mesa's llvmpipe is enough; no GPU) and drives [`tools/screenshot.gd`](../tools/screenshot.gd).

```sh
tools/capture.sh                                  # seed 5150 -> captures/seed-5150/
tools/capture.sh --seed 424242 --out /tmp/before  # any seed, any folder
tools/capture.sh --clip-frames 90                 # also clip/frame-*.png and combat.mp4 (ffmpeg)
tools/capture.sh --web                            # also web-01..04 from builds/web in headless Chromium
tools/capture.sh --set readme --out docs/art/screenshots   # regenerate the README screenshots
tools/capture.sh --set screens --out /tmp/screens          # every menu and overlay, plus 150 % text
tools/capture.sh --set rooms --out /tmp/rooms              # one shot per PR 4 room kind and feature
tools/capture.sh --set rooms --room secret                 # only one of them
tools/capture.sh --set show --out /tmp/show                # PR 5: challenge strip, ratings and combo, drop telegraph, toast feed, low clock, summary
tools/capture.sh --set builds --out /tmp/builds            # PR 6: slot column, level-up cards, synergy banner, perk fight, inventory, pickup card, controls
tools/capture.sh --set bosses --out /tmp/bosses            # PR 7: intro cards, each boss in phase 1 and its final phase, a phase roar, boss down, elites, a mini-boss
```

| File | Moment |
| --- | --- |
| `01-title.png` | Title screen |
| `02-first-room.png` | The start room of floor 1, half a second after `start_run(seed)` |
| `03-combat.png` | The first normal room next to the start room, 50 frames after entering, auto-aiming at the nearest enemy and firing |
| `04-pause.png` | The pause menu, opened with the real `pause` action |
| `05-level-up.png` | The level-up overlay, opened with the `debug_level_up` (F9) action |
| `clip/`, `combat.mp4` | With `--clip-frames N`: N frames of that fight from the door (every second frame), and an MP4 at 30 fps when `ffmpeg` is installed |
| `web-01-title.png` … `web-04-level-up.png`, `web-console.log` | With `--web`: the browser build booted in headless Chromium at a 1280×720 page (`--size` on `web_capture.js` picks another), a seeded run typed on the title screen, Esc, F9; the engine's console output |

`--set screens` saves `01-title` … `15-summary` (title, settings, controls, the HUD with a stocked loadout and a pickup tooltip, the floor map, a shrine dialog, every pause page, level-up, intermission, summary) and `16`–`22`, the same screens at 150 % text with high contrast. Use it to check that every screen fits the 640×360 canvas.

`--set builds` (PR 6) saves `40-hud-slots`, `41-level-up-cards`, `42-synergy-banner`, `43-perk-fight`, `44-perk-fight-late`, `45-inventory-synergies`, `46-pickup-card`, `47-controls` and `48-controls-abilities`; perks are granted with `Inventory.acquire` and kills award no XP, so no level-up interrupts the fight.

`--set bosses` (PR 7) saves the following shots:

- Per boss (brute, warden, marquee): `50/53/56-intro-<boss>`, `51/54/57-<boss>-phase1` and `52/55/58-<boss>-final`.
- `60-phase-transition` and `61-boss-down`.
- `62-elite-riot-shield`, `63-elite-rallying`, `64-elite-copycat` and `65-miniboss`.

The bot fights for real. HP is pushed across the phase thresholds with `Combat.apply_damage`. The elite and mini-boss rooms are staged by spawning those foes into a normal room.

`--set rooms` jumps the crawler to each PR 4 room kind of the seed's floors 1–6 and saves `10-challenge-altar`, `11-challenge-waves`, `12-shrine`, `13-trap-gauntlet`, `14-elite`, `15-secret-wall`, `16-secret-revealed`, `17-secret-room`, `18-explosive-fuse`, `19-explosive-blast`, `20-room-reward` and `21-wave-two`. `--room KIND` (challenge, shrine, trap, elite, secret, explosive, reward, waves) takes only that one. Kills staged for these shots award no XP, so no level-up overlay gets in the way.

Requirements: Godot 4.7.2 on `PATH` (or `GODOT=...`), `xvfb-run` (package `xvfb`) unless a `DISPLAY` is set; for `--web`, Node with Playwright's Chromium and an exported `builds/web/`. `captures/` is git-ignored. Each capture uses a fresh temporary `user://` (through `XDG_DATA_HOME`), so saved settings, the profile and old telemetry do not leak into the shots. The crawler's HP is topped up during the fight so a shot never lands on the death screen; nothing else is staged. The same seed gives the same rooms, enemies and menus, but the shots are not pixel-identical between runs (frame timing and announcer lines vary), so compare them by eye. The script fails (exit 1) when the game logs `SCRIPT ERROR` or a file cannot be written. [`tools/web_capture.js`](../tools/web_capture.js) also runs on its own against any deployed build: `node tools/web_capture.js --url https://drflgd.github.io/DCC-Game/pr-N/ --out DIR`.

**Writing tests that touch autoloads.** In `--script` mode (Godot 4.7.2) the `Events` and `RunState` autoload nodes already exist under `/root` when `_initialize()` runs (their `_ready()` runs a frame later), but their global identifiers are **not** visible to the test script or anything it `preload`s, because those compile before autoloads are registered. A compile error there makes Godot hang instead of exiting. So: fetch autoloads with `get_root().get_node("RunState")`, and `load()` game scripts or `res://scenes/Main.tscn` at runtime instead of `preload`ing them. Pure-logic modules that never mention an autoload can still be preloaded.

## Technical structure

The runtime is event-driven. Two autoloads hold shared state and messaging; `Game` orchestrates; each child node has one job; pure-logic modules stay free of nodes.

```text
game/
├── project.godot               # name, config/version, icon, autoloads (Events, RunState), audio bus layout, Input Map
├── export_presets.cfg          # Linux / Windows / macOS (Wave 3D) and Web export presets
├── version.json                # build stamp {version, commit, built_at}; "dev" when unstamped
├── default_bus_layout.tres     # Master -> Music, SFX, Ambient, UI
├── README.md
├── assets/                     # see assets/README.md (separate files, 8-way facing contract)
│   ├── audio/                  # generated WAVs (tools/gen_sfx.py): sfx/, ambient/, music/
│   └── ui/icon.png             # 128x128 placeholder app icon (tools/gen_icon.py)
├── scenes/Main.tscn            # Game root + Player, Combat, RoomRenderer, Hud, CharacterMenu
├── scripts/
│   ├── core/
│   │   ├── events.gd           # autoload Events: the signal bus (documented per signal)
│   │   ├── run_state.gd        # autoload RunState: run data, progression math, telemetry
│   │   ├── run_rules.gd        # rooms by depth, floor budget (route + slack), target depth
│   │   ├── settings.gd         # player settings <-> user://settings.cfg (Settings.shared()), [input] overrides
│   │   ├── input_bindings.gd   # remappable actions, event strings, rebind/swap, defaults, device + key names (3C)
│   │   ├── accessibility.gd    # text scale, high contrast, reduced flash, telegraph palette helpers (3C)
│   │   ├── announcer_lines.gd  # announcer.json validator + {placeholder} resolver
│   │   ├── announcer_brain.gd  # seeded line picking, cooldowns, toast queue rules (pure)
│   │   ├── achievements.gd     # achievement tracker and rules (pure)
│   │   ├── profile.gd          # user://profile.json: unlocks, lifetime stats (static accessors)
│   │   ├── version_info.gd     # config/version + version.json -> "v0.2.0 · dev" (pure, 3D)
│   │   └── telemetry.gd        # per-run report to user://telemetry/
│   ├── audio.gd                # SFX pool, music/ambient crossfade, Events -> data/audio.json cues
│   ├── game.gd                 # orchestrator + State {RUNNING, LEVEL_UP, PAUSED, ENDED(unused),
│   │                           #   TITLE, SUMMARY, INTERMISSION, MAP, DIALOG}: floors, doors, screens
│   ├── collapse_policy.gd      # PR 5 clock rules: pace, starting seconds, room rates, gains, door labels (pure)
│   ├── collapse_clock.gd       # the live clock: drain per frame, gains, low-time events, grace, debris, collapse
│   ├── show_director.gd        # PR 5 show layer node: ratings, style events, sponsor crates, challenges, floor bonus
│   ├── show/                   # PR 5 pure show rules: show_rules.gd, sponsor_drops.gd, challenges.gd
│   ├── hazards.gd              # ground hazards: telegraph -> active -> expire, drawing, biome patches (pure)
│   ├── biomes.gd               # biome catalogue: depth bands, room assignment, atlas slots, hazards (pure)
│   ├── interactables.gd        # interactable entries (chest, shrine, rest, sign...) (pure)
│   ├── room_services.gd        # interact registry + prompts, chest/shrine trade-offs/altar/rest/sign, trap plates, gauntlet
│   ├── waves.gd                # PR 4 wave rules: triggers, spawn pick (pure)
│   ├── wave_director.gd        # PR 4 node: starts waves, telegraphs, wave signals
│   ├── props.gd                # PR 4 destructible props: placement, drops, blast numbers (pure)
│   ├── prop_system.gd          # PR 4 node: prop hits, explosions and chains, the cracked secret wall
│   ├── gauntlet.gd             # PR 4 trap-room gauntlet layout and device cycles (pure)
│   ├── room_rewards.gd         # PR 4 seeded room-clear reward roll (pure)
│   ├── player.gd               # movement + collision, aim, facing, cooldowns, i-frames, dodge/dash, attack phases
│   ├── skill_system.gd         # learning rules, the two ability slots (skills or the active item), cooldowns
│   ├── build_system.gd         # PR 6: kill streak, calm, orbiting blades, dash damage, magnet, synergy banner
│   ├── companion.gd            # Wave 3E follower node behind companion.enabled: rolls, revive, signals, drawing
│   ├── companion_ai.gd         # pure follower AI: follow, leash, targets, bite wind-up, downed (Wave 3E)
│   ├── companions.gd           # companions.json loader and validator (pure)
│   ├── combat.gd               # projectiles, melee arc, d20 hits, enemy AI/attacks, apply_damage() + feedback/knockback
│   ├── fx.gd                   # hit feedback state: hit-stop, shake, flashes, numbers, death bursts (pure)
│   ├── door_lock.gd            # D-07 door lock, unreachable-enemy failsafe, room-clear moment
│   ├── inventory.gd            # RunState.inventory: slots, consumable, credits, active recharge (static)
│   ├── loadout.gd              # Loadout.current(): owned content -> ContentDB.loadout, attack profiles
│   ├── status_system.gd        # statuses on the crawler and enemies: apply, tick, flags, absorb
│   ├── effect_runner.gd        # fires content triggers and executes their effects
│   ├── content/perk_offers.gd  # PR 6: seeded level-up cards, weights, reroll cost (pure)
│   ├── content/synergies.gd    # PR 6: which synergies the owned perks switch on (pure)
│   ├── pickups.gd              # floor pickups per room (room_states[id].pickups)
│   ├── item_system.gd          # node: pickups, loot sources, active / consumables, shop, credits
│   ├── ui/item_card.gd         # compact NEW ITEM / NEW PERK strip
│   ├── room_renderer.gd        # immediate-mode drawing by biome atlas slot: room, doors (clock labels), sponsor crate shadows, actors
│   ├── ui/hud.gd               # overlay HUD: top strip, clock / grace countdown, minimap, slot column, prompt
│   ├── ui/floor_map.gd         # full floor map overlay (M); build_model() is pure
│   ├── ui/choice_dialog.gd     # small modal choice prompt (shrine)
│   ├── ui/announcer.gd         # "The System": toasts, system log, achievements, profile, telemetry
│   ├── ui/title_screen.gd      # New run / Seeded run / Settings / Quit, version label
│   ├── ui/intermission_screen.gd # floor recap + Descend
│   ├── ui/summary_screen.gd    # run summary + Retry seed / New run / Title
│   ├── ui/settings_screen.gd   # settings page (title and pause menu), accessibility rows
│   ├── ui/controls_screen.gd   # remap controls per device, swap on conflict, reset (3C)
│   ├── ui/screen_base.gd       # shared panel/button helpers for the screens above
│   ├── character_menu.gd       # level-up cards, pause, inventory and stat screens
│   ├── floor_generator.gd      # deterministic graph, special rooms, feasibility re-roll
│   ├── room_layout.gd          # 36x20-tile room geometry, doors, room-to-canvas mapping
│   ├── room_contents.gd        # obstacles, chests/shrines/rest, trap plates, biome patches, reachability
│   ├── enemy_system.gd         # catalogue v2 + validator, threat budgets, spawns, enemy AI state machine
│   ├── rpg_rules.gd            # six stats, d20 attack and XP progression
│   └── collapse_policy.gd      # transition pricing, budget (via run_rules), route rooms, grace rules
├── data/
│   ├── biomes.json             # six biomes: depth bands, palettes, atlases, fallback tints, hazards, dressing
│   ├── prototype_rules.json    # run (depths, rooms), collapse clock + route budget, obstacles, abilities
│   ├── show.json               # PR 5 ratings meter, style events, sponsor drops, floor bonus, challenges
│   ├── companions.json         # companion prototype records (schema v1): stats, bite, revive, lines
│   ├── enemies.json            # enemy roster (schema v2), sprite sheets, band guardrails, budgets, elites
│   ├── announcer.json          # system lines by trigger, toast/rate-limit settings
│   ├── audio.json              # Events trigger -> sound cue, state -> music/ambient track
│   └── achievements.json       # achievement definitions
└── tests/
    ├── run_all.sh              # runs everything below; used by CI
    └── *_test.gd               # see "Run tests"
```

**Data flow.** `RunState` is the single source of truth (seed, depth, floor, current room, the clock (seconds) and its rate, the show state (`RunState.show`), XP/level, scores, HP/AC, visited rooms, persisted `room_states`, clock ledger, `inventory` (Wave 2B), `statuses`, `skills` / `skill_points` / `skill_slots` / `skill_cooldowns` (Wave 2F), `telemetry`, parsed `config`). Systems change it through its methods (`start_run`, `reset_for_floor(depth, budget)`, `floor_stats`, `close_floor`, `intermission_heal`, `award_xp`, `apply_damage_to_player`, `heal_player`, `apply_stat_package`, `add_time`, `drain_clock`, `end_run`, `summary`), and everything that happens is announced on `Events` (`room_entered`, `clock_changed`, `enemy_damaged`, `enemy_killed`, `player_damaged`, `level_up`, `run_ended`, `message`, ...). `Game` reacts to `enemy_killed` (XP, boss gate), `level_up` (modal) and `player_died` (defeat), and emits `floor_cleared`, `game_state_changed` and `settings_changed`; `RunState` counts telemetry from the bus; `Hud` shows the newest `message`. All damage flows through `Combat.apply_damage(target, amount, context)`, and all combat dice use `RunState.rng`, so the same seed and inputs replay identically.

**Adding a feature** usually means: add state to `RunState` (or use the reserved `inventory`/`skills`), add or reuse a signal in `events.gd`, and subscribe from your own node rather than editing `game.gd`. Room drawing is still immediate mode; a `TileMapLayer` plus sprite nodes is the candidate follow-up when animation work starts.

### Important scope limits

This is a **vertical slice**, not a finished game. It supports a six-floor descent with the systems above, but only two biomes have their own (placeholder) art so far, and it has no classes, an 8-skill starter tree only, only a flagged one-follower companion prototype (off by default), no finished movement/attack animations, only placeholder synthesised audio, and no mid-run saves (only settings persist). Items have no selling, and weapon swing timing is not yet per-weapon. Enemy and boss abilities, guild-hall services, rewards, and clock numbers require playtesting and subsequent design decisions.

## Troubleshooting

- If Godot cannot locate the main scene, make sure you imported/opened the **game/** directory, not the repository root.
- If controls do not respond, click inside the running game window.
- Resize the window by dragging its border, or choose **Esc → Display resolution → Apply resolution**. The **36×20 room never changes**; only the whole-number scale of the 640×360 canvas does.
- Replaying with **R** repeats the graph exactly but moment-to-moment mouse and keyboard inputs are not recorded.
- If an edited JSON file is invalid, the game reports an error and exits; use the headless smoke-test command after making rule changes.
- If the import step or a test crashes with exit code 139 after pulling new audio, delete `game/.godot` (or run `tests/run_all.sh --clean`).
- An export that fails with "The given export path doesn't exist" needs its `builds/<platform>/` folder created first.
- A browser build that stays on the loading bar: open the browser console. Opening `index.html` from disk (`file://`) does not work; serve the folder over HTTP. The Web preset needs no special headers.
- A PR comment links a preview that returns 404: GitHub Pages is not enabled yet (see [Browser build](#browser-build)), or Pages is still publishing; wait a minute and hard-refresh.

**Asset distribution note:** The sampler README does not include an explicit redistribution license. Before publicly distributing builds or source asset files, confirm the permissions associated with the supplied pack.
