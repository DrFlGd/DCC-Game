extends Node
## Autoload `Events`: the project-wide signal bus.
##
## Gameplay systems announce what happened here; UI, telemetry, audio and the
## feature teams subscribe instead of reaching into each other's nodes. Emitters
## never depend on who listens. Payloads use plain types (int, String, Vector2,
## Dictionary) so listeners stay decoupled from node classes.
##
## Conventions:
## - Signals are emitted *after* the state change they describe has been applied
##   to `RunState`, except `message`, which is purely presentational.
## - `owner` arguments are the String "player" or "enemy".
## - Never emit gameplay signals from `_draw` code.
## - Scripts that a `--script` test `preload`s cannot reference the `Events`
##   identifier at compile time (see tests/run_all.sh); tests use
##   `get_root().get_node("Events")` instead.

# --- Run and floor lifecycle -------------------------------------------------

## A new run began with this seed; `RunState` has already been reset.
signal run_started(seed: int)
## Floor `depth` (1-based) was generated. `floor` is the Generator dictionary
## (rooms, start_id, boss_id, exit_id, guild_id, seed).
signal floor_started(depth: int, floor: Dictionary)
## The player entered `room_id` of type `kind` ("start", "normal", "boss",
## "guild_hall", "exit", "treasure", "elite", "trap", "shrine", "challenge",
## "secret"). `ledger_entry` describes the door transition ({room_id,
## room_kind, first_visit, source: "transition", clock}; empty for the floor's
## start room). PR 5: doors cost no time; the real-time clock drains instead.
## `first_visit` is true the first time this room is entered on this floor.
signal room_entered(room_id: int, kind: String, ledger_entry: Dictionary, first_visit: bool)
## Every enemy in `room_id` is dead, including every wave. Emitted once, when
## the last one dies. ItemSystem hangs the room-clear reward on it.
signal room_cleared(room_id: int)
## Gameplay rework PR 4: wave `wave` (1-based) of `total` in `room_id` began:
## wave 1 when the crawler first walks in (or a challenge altar is used),
## later waves when their spawn telegraphs start (WaveDirector). PR 5 ratings
## hook here.
signal wave_started(room_id: int, wave: int, total: int)
## Every enemy of wave `wave` (and its summons) in `room_id` is dead. Emitted
## before room_cleared for the last wave.
signal wave_cleared(room_id: int, wave: int, total: int)
## The collapse clock jumped from `before` to `after` seconds in one step
## (RunState.add_time: clears, ratings, items, shrines, trap drains, the floor
## budget). The continuous real-time drain does not emit it (gameplay rework
## PR 5). `reason` is the ledger source.
signal clock_changed(before: float, after: float, reason: String)
## The clock drained past a low-time threshold (`collapse.clock.low_seconds`,
## 30 s and 10 s by default). Once per threshold crossing.
signal clock_low(threshold: float)
## The boss of the current floor died; the exit is now unlocked.
signal boss_defeated(definition_id: String)
## The player took the unsealed exit of floor `depth`. Emitted before the
## intermission opens, and also on the final floor right before
## run_ended("victory").
signal floor_cleared(depth: int)
## The run is over. `outcome` is "victory", "collapsed", "defeated" or
## "abandoned"; `summary` is RunState.summary() (its "cause" says why).
signal run_ended(outcome: String, summary: Dictionary)
## Game's state machine moved between states, named as in game.gd's State enum:
## "TITLE", "RUNNING", "LEVEL_UP", "PAUSED", "INTERMISSION", "SUMMARY".
## For UI, audio and the announcer to follow screens without polling Game.
signal game_state_changed(previous: String, current: String)

# --- Collapse clock and rooms (Wave 2E) ---------------------------------------

## The clock reached 0 through a non-exit event and a grace period of
## `seconds` began (10 s the first time on a floor, 5 s the second). Doors
## unlock and debris falls. Emitted after RunState.grace is set.
signal grace_started(seconds: float)
## The grace period ended. `stabilised` is true when time was regained (the
## floor is safe again); false when it ended by hard collapse, the exit or
## death (RunState.grace.outcome says which).
signal grace_ended(stabilised: bool)
## A ground hazard was added to Combat.hazards. `data` is the live entry
## (hazards.gd shape: pos, radius, telegraph_remaining, damage, duration,
## source, kind, ...); mutate it only through the hazards module.
signal hazard_spawned(data: Dictionary)
## A treasure chest in `room_id` was opened and rolled `loot_ids` (content
## ids from the treasure_room loot table). Inventory is the items team's job.
signal chest_opened(room_id: int, loot_ids: Array)
## A shrine was used; `choice` is the trade-off taken (PR 4: "blood_pact",
## "borrowed_time", "tithe" or "cursed_gift"; see RoomServices.SHRINE_OFFERS).
signal shrine_used(choice: String)
## Gameplay rework PR 4: a challenge altar in `room_id` was used; its waves
## start and the doors seal.
signal challenge_started(room_id: int)
## Gameplay rework PR 4: the cracked wall of `room_id` gave way and links to
## the secret room `secret_id` (floor room ids).
signal secret_revealed(room_id: int, secret_id: int)
## Gameplay rework PR 4: a destructible prop ("crate", "barrel" or
## "explosive") broke at world `position`; `source` is what broke it.
signal prop_broken(kind: String, position: Vector2, source: String)
## Gameplay rework PR 4: an explosive barrel blew up at `position`;
## `chained` is true when another blast lit it.
signal prop_exploded(position: Vector2, chained: bool)
## Gameplay rework PR 4: the room-clear reward of `room_id` was placed:
## `reward` is "nothing", "credits", "health", "consumable" or "choice".
signal room_reward(room_id: int, reward: String)
## The crawler rested at a guild hall (full heal, once per floor).
signal guild_rested()

# --- The show: ratings, sponsors, challenges (gameplay rework PR 5) ------------

## A style event scored: `kind` is a key of show.json `style.events`
## (kill, multi_kill, crit, close_dodge, ...); `points` is the gain after the
## combo multiplier; `info` carries the event's details (count, source, ...).
signal style_scored(kind: String, points: float, info: Dictionary)
## The ratings tier moved from `previous` to `tier` (0 Dead Air .. 4 Legendary).
signal ratings_tier_changed(tier: int, previous: int)
## The combo counter changed: `combo` style events in a row (0 = reset) and
## the gain multiplier it gives.
signal combo_changed(combo: int, multiplier: float)
## The crawler dodged through an enemy attack or projectile (i-frames ate it)
## or a projectile passed within `close_dodge.radius` px during a roll.
signal close_dodge(source: String)
## A sponsor crate is falling: its shadow telegraph started at world
## `position`. `reason` is "tier_up", "threshold" or "challenge".
signal sponsor_drop_incoming(position: Vector2, reason: String)
## The sponsor crate landed at `position` and can be picked up.
signal sponsor_drop_landed(position: Vector2, contents: Dictionary)
## The crawler opened a sponsor crate: `contents` is {kind: "health" |
## "credits" | "consumable" | "buff", ...}.
signal sponsor_crate_opened(contents: Dictionary)
## A sponsor challenge was posted for `room_id` (`challenge` is the
## challenges.gd instance: id, type, text, target, ...).
signal challenge_posted(room_id: int, challenge: Dictionary)
## The room's challenge resolved: `success` true (bonus crate + ratings) or
## false (just the toast).
signal challenge_resolved(room_id: int, challenge: Dictionary, success: bool)

# --- Bosses, mini-bosses and elites (gameplay rework PR 7) ---------------------

## A boss room's intro card opened (the clock and the fight are frozen for
## `card.seconds`): card {title, epithet, sponsor, seconds, definition}.
signal boss_intro_started(definition_id: String, card: Dictionary)
## The intro card closed and the fight is on.
signal boss_intro_ended(definition_id: String)
## A boss or mini-boss crossed an HP threshold into phase `phase` (0-based).
## info: {from, phase, name, announce, seconds (time spent in the previous
## phase), no_hit (the crawler took no damage in it), crumbled, boss, final}.
signal boss_phase_changed(instance_id: String, definition_id: String, phase: int, info: Dictionary)
## A boss pattern finished. result: {name, danger (it could hurt), damaged
## (it hurt the crawler), close (something passed within close_call_px),
## boss (false for mini-bosses)}.
signal boss_pattern_ended(instance_id: String, definition_id: String, pattern_id: String, result: Dictionary)
## The boss-down sequence started (slow motion, payout): info {seconds
## (fight length), time_bonus, ratings, clean_phases, melee}.
signal boss_down(definition_id: String, info: Dictionary)
## A mini-boss landed in the room.
signal miniboss_spotted(instance_id: String, definition_id: String)
## An elite became active in the room (`modifier` is its elite id).
signal elite_spotted(instance_id: String, modifier: String)

# --- Combat ------------------------------------------------------------------

## An enemy instance (enemy["instance_id"], e.g. "3_1") lost `amount` HP.
signal enemy_damaged(instance_id: String, amount: int, critical: bool)
## Gameplay rework PR 3: the crawler landed a critical hit (the d20 rolled in
## its crit range) on an enemy of type `definition_id` for `amount`; `killed`
## when it was the killing blow. Announcer-eligible (trigger `critical_hit`).
signal critical_hit(definition_id: String, amount: int, killed: bool)
## An enemy of type `definition_id` died at world `position`, worth `xp`.
## XP is awarded by Game in response to this signal.
signal enemy_killed(definition_id: String, xp: int, position: Vector2)
## Gameplay rework PR 4: emitted right after enemy_killed with the kill's
## flavour, for ratings (PR 5) and announcer lines: {source (the damage
## source: "player", "status:<id>", "env:explosive", "trap:<kind>",
## "hazard:<kind>", an enemy id, ...), environment_kill (true for env:, trap:
## and hazard: sources), instance_id, position, room_id, wave (0-based), slot,
## weapon_id, elite (bool), boss (bool); PR 5 adds critical (bool),
## overkill (damage past 0 HP) and max_hp, for the ratings}.
signal enemy_killed_by(definition_id: String, flavour: Dictionary)
## The player lost `amount` HP. `source` describes the attacker or hazard.
signal player_damaged(amount: int, source: String)
## The player regained `amount` HP (after clamping to max HP).
signal player_healed(amount: int)
## Player HP reached zero. `cause` is the source of the killing blow.
signal player_died(cause: String)
## A projectile was spawned. `data` is the live projectile dictionary
## (pos, velocity, ttl, owner, die, bonus, attack_bonus).
signal projectile_fired(owner: String, data: Dictionary)
## A melee swing started at world `position` towards unit vector `direction`.
signal melee_swung(owner: String, position: Vector2, direction: Vector2)

# --- Combat feel (Wave 2D) ---------------------------------------------------

## The crawler started a dodge roll (or a skill dash through the same code
## path) along unit vector `direction`. Emitted by Combat.on_player_dodged(),
## which is also where the content trigger `on_dodge` fires.
signal dodged(direction: Vector2)
## RunState.stamina changed (spend, regen, refill). Regen only emits when the
## whole-number value changes or the pool is full again.
signal stamina_changed(current: float, maximum: float)
## The doors of `room_id` sealed (D-07): a locking room with live hostiles,
## 0.5 s after entry, once the crawler is 24 px inside.
signal doors_locked(room_id: int)
## The doors of `room_id` opened again. `reason` is "cleared", "grace" or
## "failsafe".
signal doors_unlocked(room_id: int, reason: String)

# --- Progression -------------------------------------------------------------

## The player gained `amount` XP; `total` is the new cumulative XP.
signal xp_gained(amount: int, total: int)
## The player reached `level`. Gameplay rework PR 6: `pending_points` is the
## number of perk picks waiting (one per level gained); the abilities already
## rose under the hood (RunState.auto_stat_growth).
signal level_up(level: int, pending_points: int)
## Ability scores changed (level-up allocation, future items/curses).
signal stats_changed(scores: Dictionary)
## Achievement `id` (data/achievements.json) was earned for the first time.
## Emitted by the Announcer (2G); it saves the profile and shows a toast.
signal achievement_unlocked(id: String)

# --- Feature-team stubs (declared now so teams can wire them in parallel) ----

## An item entered the inventory (scripts/inventory.gd, Wave 2B): a pickup,
## a purchase or a swap. Emitted after RunState.inventory changed.
signal item_picked_up(item_id: String)
## An active item or a consumable was used (its on_use effects already ran).
signal item_used(item_id: String)
## Content id `item_id` was placed on the floor as a pickup at world
## `position` (swap drops, loot drops, chest and loot-box contents) (2B).
signal item_dropped(item_id: String, position: Vector2)
## RunState.inventory changed in any way (slots, stacks, charges, credits).
## Passive stat modifiers are recomputed in response (2B).
signal inventory_changed()
## Credits moved by `amount` (negative when spent); `total` is the new balance (2B).
signal credits_changed(amount: int, total: int)
## A status was added to (`active` true) or removed from (`active` false) an
## actor. `target` is "player" or an enemy instance_id (2B, status_system.gd).
signal status_changed(target: String, status_id: String, active: bool)
## The boss loot box in `room_id` was opened and rolled `loot_ids` (the
## boss_kill table); the ids are placed as pickups at the crate (2B).
signal loot_box_opened(room_id: int, loot_ids: Array)
## The crawler learned rank `rank` of skill `skill_id` (1 = newly learned;
## ranks replace each other). Emitted by SkillSystem.learn() after
## RunState.skills and RunState.skill_points changed (2F). ItemSystem
## recomputes passive stats in response.
signal skill_learned(skill_id: String, rank: int)
## The crawler used active skill `skill_id` at `rank`: stamina was spent, its
## on_use effects already ran and its cooldown started (2F, SkillSystem).
signal skill_used(skill_id: String, rank: int)

# --- Builds (gameplay rework PR 6) ---------------------------------------------

## Synergy `synergy_id` (data/content/synergies.json) switched on: the perks
## the crawler holds now cover every tag it requires. ItemSystem emits it
## after recomputing passives; the HUD shows a banner.
signal synergy_activated(synergy_id: String)
## Synergy `synergy_id` switched off (a perk that covered one of its tags left).
signal synergy_deactivated(synergy_id: String)
## A level-up card was taken: `kind` is "perk", "stats" or "skill", `id` the
## perk or skill id ("" for a stat package). Emitted by Game.
signal perk_chosen(kind: String, id: String)

# --- Companion prototype (Wave 3E, companion.gd) -------------------------------

## The follower `companion_id` (data/companions.json) appeared beside the
## crawler: run start with `companion.enabled`, or the F8 developer toggle.
signal companion_spawned(companion_id: String)
## The companion reached 0 HP and is downed (the crawler can revive it).
signal companion_downed()
## The downed companion got back up (revive channel, auto timer, floor start).
signal companion_revived()
## The companion's bite killed an enemy of type `definition_id` (enemy_killed
## has already been emitted; XP and credits went to the crawler).
signal companion_killed_enemy(definition_id: String)

# --- Presentation ------------------------------------------------------------

## Player settings changed and were saved. `settings` is Settings.to_dict()
## (resolution, fullscreen, master_volume, music_volume, sfx_volume,
## show_damage_numbers, screen_shake; Wave 3C adds text_scale, high_contrast,
## reduced_flash, colorblind_telegraphs, aim_assist). scripts/audio.gd applies
## the volumes. Also emitted after the controls screen rebinds an action.
signal settings_changed(settings: Dictionary)

## The player switched input device: "keyboard" (keyboard and mouse) or
## "gamepad" (Wave 3C). Game emits it from its input handling; hint lines
## (HUD, menus) re-read InputBindings.hint() for the new device.
signal input_device_changed(device: String)

## Asks the dungeon-system announcer for a line. `trigger` is a key in
## data/announcer.json; `context` fills its {placeholders}. With no lines for
## `trigger`, context["text"] is shown verbatim (context "priority" 1-5 and
## "category" optional). Flavour only: terse gameplay status stays on `message`.
signal announcement_requested(trigger: String, context: Dictionary)

## A one-line status message for the HUD. `category` is one of "info",
## "combat", "progression", "collapse" or "outcome". The newest message wins.
signal message(text: String, category: String)


## Convenience wrapper so emitters read like prose.
func say(text: String, category: String = "info") -> void:
    message.emit(text, category)
