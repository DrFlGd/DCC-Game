extends Node
## Companion: the run's follower (Wave 3E prototype, D-10, COMBAT_AND_RPG §13;
## royal cat rework).
##
## Created by Game while `RunState.companion_enabled` is true. Since the royal
## cat rework that follows the **Companion** setting (Cat / Off / Hound,
## Settings.companion, read at every run start like clock_mode):
## RunState.companion_id names the companions.json record (cmp_royal_cat by
## default, cmp_scrap_hound for Hound). `companion.enabled` in
## prototype_rules.json is now a master switch (false hides every companion),
## and the F8 developer key `debug_toggle_companion` still flips it for the
## session.
##
## Two behaviours (companions.json `behaviour`):
## - "melee" (the Scrap Hound): chases and bites, can be targeted and downed
##   (everything below).
## - "caster" (Her Royal Purrness, the royal cat): follows, perches on the
##   crawler's shoulder while it stands still, and every cooldown fires a
##   homing magic missile (Combat.spawn_companion_missile, owner "companion")
##   at the nearest visible enemy. Missile damage is rolled here with `rng`
##   (damage_min..damage_max + damage_per_depth x (depth - 1)) and dealt
##   through Combat.apply_damage() with source "companion"; it is counted in
##   the `companion_damage` telemetry key. The cat is **not targetable**
##   (`targetable: false`): enemies never retarget to her, bullets pass
##   through, apply_damage on her does nothing, so she is never downed. That
##   was the simpler of the two safety options: no HP bar to babysit, no
##   revive loop, and no enemy AI change.
##
## The AI is pure (companion_ai.gd); this node owns the live dictionary
## (`state`), its own RandomNumberGenerator and the side effects:
## - Bites that connect always land (gameplay rework PR 3): d20 + to-hit
##   against the enemy's AC only picks critical / graze / full, and their dice
##   roll with `rng`
##   (never RunState.rng) and deal damage through Combat.apply_damage() with
##   context {source: "companion"}: XP, credits and kill telemetry still go to
##   the crawler, item triggers (on_hit, on_kill) do not fire.
## - Enemy strikes and bullets reach it through Combat.hit_companion(), which
##   rolls (graze or full, same rule) against its AC with the same `rng`;
##   damage lands in take_damage().
## - 0 HP -> "downed": the crawler stands within revive.radius for
##   revive.channel_seconds to revive it at revive.hp_ratio; it also gets up
##   after revive.auto_seconds, and fully at every floor start.
## - Command: hold `interact` for `companion.command_hold_seconds` (0.4 s)
##   with no interactable prompt showing -> toggles "stay" / "follow".
## - Buff: crawler_buffs.pickup_radius goes to RunState.companion_pickup_bonus
##   (read by Loadout.player_stats()) while the companion is up.
## - `rng` is reseeded to RunState.seed ^ depth at every floor start, so the
##   companion is deterministic per seed and the run's own dice are untouched.
## Signals: Events.companion_spawned / companion_downed / companion_revived /
## companion_killed_enemy; announcer lines via Events.announcement_requested
## with literal text (no announcer.json change).
const AI = preload("res://scripts/companion_ai.gd")
const Companions = preload("res://scripts/companions.gd")
const RPG = preload("res://scripts/rpg_rules.gd")
const SpriteSheets = preload("res://scripts/art/sprite_sheets.gd")
## Generated sprite sheet v2 (tools/sprites/gen_sprites.py): the hound's
## default; a record's `sheet` (Companions.sheet_path) wins.
const SHEET_PATH := Companions.DEFAULT_SHEET
## The cast flash and hit spark colours (palette `pink` and `magenta`).
const MISSILE_FLASH := Color("#ff86c8")
const MISSILE_SPARK := Color("#d23b9a")
## RoomRenderer draws the crawler's feet this far below its world position
## (24 x FOOT); a perched companion's feet sit perch.height px above them.
const CRAWLER_FEET := 6.72
## Height of a caster's head above its feet (the missile's launch point).
const CAST_HEAD := 6.0

const DEFAULT_RULES := {"retarget_chance": 0.3, "retarget_radius": 64.0,
    "retarget_interval": 1.0, "command_hold_seconds": 0.4}
const DOWNED_FRAME := 4
const HP_BAR := Color("#e7b25b")

var game
var companion_id := Companions.DEFAULT_ID
var definition: Dictionary = {}
## The live companion dictionary (companion_ai.gd documents the keys); empty
## until spawn().
var state: Dictionary = {}
var rng := RandomNumberGenerator.new()
## `companion` block of prototype_rules.json merged over DEFAULT_RULES.
var rules: Dictionary = DEFAULT_RULES.duplicate()
## Kills credited to the companion this run.
var kills := 0
## Damage its missiles dealt this run (casters; also telemetry companion_damage).
var damage_dealt := 0
## Missiles fired this run (casters).
var missiles_fired := 0
## The `kill` announcer line plays once per floor.
var _kill_announced := false
## res:// folder of the sheet drawn for this companion.
var sheet_path := SHEET_PATH
var _hold := 0.0
var _hold_fired := false
var _texture: Texture2D
var _last_pos := Vector2.ZERO
var _moving := 0.0


func _ready() -> void:
    Events.floor_started.connect(_on_floor_started)
    Events.room_entered.connect(_on_room_entered)
    Events.level_up.connect(_on_level_up)


## Binds the Game node and loads the definition named by `companion.id`.
func setup(game_node) -> void:
    game = game_node
    var config: Dictionary = RunState.config.get("companion", {})
    rules = DEFAULT_RULES.duplicate()
    rules.merge(config, true)
    companion_id = String(RunState.companion_id) if String(RunState.companion_id) != "" \
        else Companions.DEFAULT_ID
    definition = Companions.definition(companion_id)
    if definition.is_empty():
        push_warning("Companion %s is not in companions.json" % companion_id)
    sheet_path = Companions.sheet_path(definition)
    var sprite: String = String(definition.get("sprite", ""))
    if sprite != "" and ResourceLoader.exists(sprite):
        _texture = load(sprite) as Texture2D


func is_spawned() -> bool:
    return not state.is_empty()


func is_up() -> bool:
    return is_spawned() and not AI.is_down(state)


## Up, targetable (companions.json `targetable`) and out of its post-hit
## i-frames. The royal cat is never hittable.
func is_hittable() -> bool:
    return is_up() and is_targetable() and float(state.get("iframes", 0.0)) <= 0.0


## False for a companion enemies ignore and nothing can damage (the cat).
func is_targetable() -> bool:
    return Companions.is_targetable(definition)


func is_caster() -> bool:
    return Companions.behaviour(definition) == "caster"


## Sitting on the crawler's shoulder (casters with a perch).
func is_perched() -> bool:
    return bool(state.get("perched", false))


## Where a missile leaves from: its head, CAST_HEAD px above its drawn feet
## (on the crawler's shoulder while perched; see draw_on).
func cast_origin() -> Vector2:
    if is_perched():
        return position() + Vector2(0.0, CRAWLER_FEET - perch_height() - CAST_HEAD)
    return position() - Vector2(0.0, CAST_HEAD)


## px above the crawler's drawn feet where a perched companion sits.
func perch_height() -> float:
    return float(definition.get("perch", {}).get("height", 9.0))


## The y used to sort it among actors: just in front of the crawler while
## perched (it sits on the crawler), else its own feet.
func sort_y() -> float:
    if is_perched() and game != null:
        return game.player.world_position.y + 7.5
    return position().y + 4.0


func position() -> Vector2:
    return state.get("pos", Vector2.INF)


func radius() -> float:
    return float(state.get("radius", 5.0))


func armor_class() -> int:
    return int(state.get("ac", 12))


## Fresh instance beside the crawler at the crawler's level; reseeds `rng`.
func spawn() -> void:
    if definition.is_empty() or game == null:
        return
    rng.seed = _seed()
    kills = 0
    damage_dealt = 0
    missiles_fired = 0
    _kill_announced = false
    state = AI.make_instance(definition, game.player.world_position, RunState.level, companion_id)
    AI.teleport(state, definition, _crawler_world())
    _hold_first_cast()
    _sync_buff()
    Events.companion_spawned.emit(companion_id)
    _announce("spawned", 2, "flavour")


## Removes the companion (F8 off) and unbinds it from Game, so it ignores
## Events until the node is freed (Game queue_frees it).
func despawn() -> void:
    state = {}
    game = null
    RunState.companion_pickup_bonus = 0.0


## One simulation step. `world` is build_world() (tests pass their own).
func update(delta: float, world: Dictionary) -> void:
    if not is_spawned():
        return
    _poll_command(delta, world)
    for action in AI.step(state, definition, delta, world):
        match String(action["type"]):
            "bite":
                _resolve_bite(action, world)
            "cast":
                _cast(action, world)
            "revive":
                revive(float(definition.get("revive", {}).get("hp_ratio", 0.5)))


## The world dictionary for AI.step() from the live Game.
func build_world() -> Dictionary:
    var prompt: String = ""
    if game.door_lock != null:
        prompt = game.door_lock.prompt()
    if prompt == "" and game.items != null:
        prompt = game.items.prompt
    if prompt == "" and game.services != null:
        prompt = game.services.prompt
    return {"crawler_pos": game.player.world_position, "crawler_aim": game.player.aim_direction,
        "blocked": game.combat.blocked(), "foes": game.combat.enemies(),
        "preferred_id": game.combat.last_player_target, "can_command": prompt == ""}


## Adds the companion keys to Combat's enemy `world` (enemy_system.gd
## update_companion_target documents them).
## An untargetable companion reports itself as not alive here, so enemies
## never retarget to it.
func add_to_world(world: Dictionary) -> void:
    world["companion_alive"] = is_up() and is_targetable()
    world["companion_pos"] = position()
    world["companion_rules"] = rules
    world["retarget_seed"] = _seed()


## Damage from Combat.apply_damage(): HP, i-frames, number, downed.
## An untargetable companion (the cat) ignores every hit.
func take_damage(amount: int, context: Dictionary) -> int:
    if amount <= 0 or not is_up() or not is_targetable():
        return 0
    var applied: int = mini(amount, int(state["hp"]))
    state["hp"] = int(state["hp"]) - applied
    state["iframes"] = float(definition.get("hit_iframes", 0.4))
    if game != null and game.combat != null:
        game.combat.fx.flash("companion", Color(4, 0.8, 0.8, 1))
        game.combat.fx.number("companion", position(), applied, "player")
    if int(state["hp"]) <= 0:
        AI.knock_down(state)
        _sync_buff()
        Events.say("%s is down! Stand over it to revive." % state["name"], "combat")
        Events.companion_downed.emit()
        _announce("downed", 3, "warning")
    elif String(context.get("source", "")) != "":
        Events.say("%s takes %d damage (%d/%d)." % [state["name"], applied, int(state["hp"]),
            int(state["max_hp"])], "combat")
    return applied


func revive(ratio: float) -> void:
    if not AI.is_down(state):
        return
    AI.stand_up(state, ratio)
    _sync_buff()
    Events.say("%s is back up (%d/%d HP)." % [state["name"], int(state["hp"]),
        int(state["max_hp"])], "combat")
    Events.companion_revived.emit()
    _announce("revived", 3, "celebration")


## Toggles "stay" / "follow". Returns the new mode.
func toggle_command() -> String:
    if not is_up():
        return String(state.get("mode", "follow"))
    state["mode"] = "follow" if String(state["mode"]) == "stay" else "stay"
    state["target_id"] = ""
    state["waypoints"] = []
    Events.say("%s: %s." % [state["name"], "STAY" if state["mode"] == "stay" else "FOLLOW"], "info")
    _announce(String(state["mode"]), 1, "flavour")
    return String(state["mode"])


## {name, hp, max_hp, state, mode, revive (0..1), targetable, charge (0..1:
## how ready the next missile is; 1 for melee companions), perched} for the
## HUD pip.
func hud_info() -> Dictionary:
    if not is_spawned():
        return {}
    var channel: float = maxf(0.01, float(definition.get("revive", {}).get("channel_seconds", 2.0)))
    var charge := 1.0
    if is_caster():
        var attack: Dictionary = Companions.primary_attack(definition)
        var left: float = float(state["cooldowns"].get(String(attack.get("id", "")), 0.0))
        charge = clampf(1.0 - left / maxf(0.01, float(attack.get("cooldown", 2.0))), 0.0, 1.0)
    return {"name": String(state["name"]), "hp": int(state["hp"]), "max_hp": int(state["max_hp"]),
        "state": String(state["state"]), "mode": String(state["mode"]),
        "revive": clampf(float(state.get("revive_progress", 0.0)) / channel, 0.0, 1.0),
        "targetable": is_targetable(), "charge": charge, "perched": is_perched()}


## Drawn by RoomRenderer in its actor pass (world coordinates, its transform).
## `tint` is the light at its feet, `time` the renderer's animation clock.
func draw_on(canvas: CanvasItem, tint: Color = Color.WHITE, time: float = 0.0) -> void:
    if not is_spawned():
        return
    var at: Vector2 = position()
    var size := Vector2(float(definition.get("render", [20, 20])[0]),
        float(definition.get("render", [20, 20])[1]))
    var down: bool = AI.is_down(state)
    var modulation := tint
    if game != null and game.combat != null:
        var amount: float = game.combat.fx.flash_amount("companion")
        if amount > 0.0:
            modulation = modulation.lerp(game.combat.fx.flash_color("companion"), amount)
    if float(state.get("iframes", 0.0)) > 0.0 and not down:
        modulation.a = 0.5 if int(float(Time.get_ticks_msec()) / 62.5) % 2 == 0 else 0.9
    var sheet: Dictionary = SpriteSheets.info(sheet_path)
    var perched: bool = is_perched()
    _moving = 0.25 if at.distance_squared_to(_last_pos) > 0.01 and not perched \
        else maxf(0.0, _moving - 0.02)
    _last_pos = at
    var ground: Vector2 = at + Vector2(0.0, size.y * 0.28)
    if perched and game != null:
        # On the crawler's shoulder: its feet sit perch.height px above the
        # crawler's drawn feet.
        ground = at + Vector2(0.0, CRAWLER_FEET - perch_height())
    if not sheet.is_empty():
        # Companion facing is 4-way (E, S, W, N); the sheet's legacy index is 8-way.
        var facing8: int = posmod(int(state["facing"]), 4) * 2
        var anim := "idle"
        var t: float = time
        if down:
            anim = "death"
            t = 99.0
        elif float(state.get("wind_up", 0.0)) > 0.0:
            anim = "windup"
        elif float(state.get("cast_flash", 0.0)) > 0.0:
            anim = "strike"
            t = AI.CAST_FLASH - float(state["cast_flash"])
        elif _moving > 0.0:
            anim = "walk"
        SpriteSheets.draw(canvas, sheet, ground, facing8, anim, t, modulation)
    elif _texture != null:
        var frame := Vector2(_texture.get_width() / 5.0, _texture.get_height())
        var column: int = DOWNED_FRAME if down else posmod(int(state["facing"]), 4)
        canvas.draw_texture_rect_region(_texture, Rect2(at - size * 0.5, size),
            Rect2(float(column) * frame.x, 0.0, frame.x, frame.y), modulation)
    else:
        canvas.draw_circle(at, radius(), Color("#c58b4a") if not down else Color("#6b4a2a"))
    if float(state.get("wind_up", 0.0)) > 0.0:
        var aim: Vector2 = state.get("aim", Vector2.RIGHT)
        if is_caster():
            # The cast: a small pink glow gathering at its head.
            var k: float = 1.0 - clampf(float(state["wind_up"]) / maxf(0.01,
                float(Companions.primary_attack(definition).get("wind_up", 0.25))), 0.0, 1.0)
            canvas.draw_circle(cast_origin(), 1.0 + 2.0 * k, Color(MISSILE_FLASH, 0.35 + 0.4 * k))
        else:
            canvas.draw_arc(at, 12.0, aim.angle() - 0.8, aim.angle() + 0.8, 8, Color("#ffd27a"), 1.0)
    if not is_targetable():
        return  # nothing can hurt it: no HP bar
    var top: float = at.y - size.y * 0.5 - 4.0
    if down:
        var progress: float = hud_info()["revive"]
        var revive_radius: float = float(definition.get("revive", {}).get("radius", 24.0))
        canvas.draw_arc(at, revive_radius, 0.0, TAU, 32, Color(1.0, 0.85, 0.4, 0.35), 1.0)
        if progress > 0.0:
            canvas.draw_arc(at, revive_radius, -PI * 0.5, -PI * 0.5 + TAU * progress, 32,
                Color("#ffe08a"), 2.0)
        return
    var ratio: float = clampf(float(state["hp"]) / float(maxi(1, int(state["max_hp"]))), 0.0, 1.0)
    canvas.draw_rect(Rect2(at.x - 8, top, 16, 2), Color("#151b25"))
    canvas.draw_rect(Rect2(at.x - 8, top, 16 * ratio, 2), HP_BAR)
    if String(state["mode"]) == "stay":
        canvas.draw_rect(Rect2(at.x - 2, top - 5, 4, 3), Color("#8fd3ff"))


# --- Internals ---------------------------------------------------------------------

func _seed() -> int:
    return RunState.seed ^ RunState.depth


func _crawler_world() -> Dictionary:
    return {"crawler_pos": game.player.world_position, "crawler_aim": game.player.aim_direction,
        "blocked": game.combat.blocked()}


func _resolve_bite(action: Dictionary, world: Dictionary) -> void:
    var foe: Dictionary = AI.find(world.get("foes", []), String(action["target_id"]))
    if foe.is_empty() or game == null:
        return
    var attack: Dictionary = action["attack"]
    var numbers: Dictionary = AI.attack_numbers(definition, attack, RunState.level)
    var definition_id: String = String(foe["definition"])
    var foe_ac: int = int(foe.get("ac", game.combat.definition_of(foe).get("ac", 10)))
    # Gameplay rework PR 3: a bite that connects always lands; the d20 only
    # picks critical / graze / full (Combat.resolve_hit, the companion's RNG).
    var roll: Dictionary = game.combat.resolve_hit(rng, int(numbers["to_hit"]), foe_ac,
        int(numbers["die"]), int(numbers["bonus"]), 1)
    var damage: int = int(roll["damage"])
    var direction: Vector2 = (Vector2(foe["pos"]) - position()).normalized()
    game.combat.apply_damage(foe, damage, {"source": "companion", "slot": "melee",
        "critical": bool(roll["critical"]), "graze": bool(roll["graze"]), "direction": direction,
        "knockback": float(attack.get("knockback", 0.0)), "knockback_direction": direction,
        "damage_type": String(attack.get("damage_type", "physical"))})
    if int(foe["hp"]) <= 0:
        kills += 1
        RunState.count("companion_kills")
        Events.companion_killed_enemy.emit(definition_id)


## A caster's volley: one homing missile per target id (Combat owns the
## projectile), with a cast flash at its head.
func _cast(action: Dictionary, world: Dictionary) -> void:
    if game == null or game.combat == null:
        return
    var attack: Dictionary = action["attack"]
    var origin: Vector2 = cast_origin()
    for target_id in action.get("target_ids", []):
        var foe: Dictionary = AI.find(world.get("foes", []), String(target_id))
        if foe.is_empty():
            continue
        game.combat.spawn_companion_missile(origin, foe, attack)
        missiles_fired += 1
    game.combat.add_perk_fx("cast", origin, 6.0)


## Damage of one missile: damage_min..damage_max rolled with `rng` (never
## RunState.rng) plus floor(damage_per_depth x (depth - 1)).
func missile_damage(attack: Dictionary, depth: int) -> int:
    var low: int = int(attack.get("damage_min", 1))
    var high: int = maxi(low, int(attack.get("damage_max", 2)))
    var roll: int = rng.randi_range(low, high)
    return maxi(1, roll + int(floorf(float(attack.get("damage_per_depth", 0.0)) * float(maxi(0, depth - 1)))))


## Combat calls this when one of its missiles reaches `foe`: damage through
## apply_damage (source "companion": XP and credits to the crawler, no item
## triggers, no hit-stop), the hit spark, telemetry and the kill line.
func missile_hit(missile: Dictionary, foe: Dictionary) -> int:
    if game == null or game.combat == null or int(foe.get("hp", 0)) <= 0:
        return 0
    var attack: Dictionary = missile.get("attack", Companions.primary_attack(definition))
    var damage: int = missile_damage(attack, RunState.depth)
    var direction: Vector2 = Vector2(missile.get("velocity", Vector2.RIGHT)).normalized()
    var definition_id: String = String(foe["definition"])
    var applied: int = game.combat.apply_damage(foe, damage, {"source": "companion", "slot": "companion",
        "direction": direction, "knockback": float(attack.get("knockback", 0.0)),
        "knockback_direction": direction, "triggers": false,
        "damage_type": String(attack.get("damage_type", "arcane"))})
    var at: Vector2 = missile["pos"]
    game.combat.fx.sparks(at, -direction, MISSILE_SPARK, 5, int(at.x * 7.0 + at.y * 13.0))
    game.combat.add_perk_fx("missile_hit", at, 5.0)
    if applied > 0:
        damage_dealt += applied
        RunState.count("companion_damage", applied)
    if int(foe["hp"]) <= 0:
        kills += 1
        RunState.count("companion_kills")
        Events.companion_killed_enemy.emit(definition_id)
        if not _kill_announced:
            _kill_announced = true
            _announce("kill", 2, "celebration")
    return applied


## Hold `interact` (nothing to interact with) for command_hold_seconds.
## Companions with `commandable: false` (the cat) ignore it.
func _poll_command(delta: float, world: Dictionary) -> void:
    if not InputMap.has_action("interact") or not Companions.is_commandable(definition):
        return
    if not Input.is_action_pressed("interact") or not bool(world.get("can_command", false)):
        _hold = 0.0
        _hold_fired = false
        return
    _hold += delta
    if _hold >= float(rules.get("command_hold_seconds", 0.4)) and not _hold_fired:
        _hold_fired = true
        toggle_command()


func _sync_buff() -> void:
    var bonus: float = float(definition.get("crawler_buffs", {}).get("pickup_radius", 0.0))
    RunState.companion_pickup_bonus = bonus if is_up() else 0.0


func _announce(kind: String, priority: int, category: String) -> void:
    var lines: Array = definition.get("lines", {}).get(kind, [])
    if lines.is_empty():
        return
    var text: String = String(lines[rng.randi_range(0, lines.size() - 1)]) if lines.size() > 1 \
        else String(lines[0])
    Events.announcement_requested.emit("companion_" + kind, {"text": text, "priority": priority,
        "category": category})


func _on_floor_started(depth: int, _floor: Dictionary) -> void:
    if game == null:
        return
    if depth <= 1 or not is_spawned():
        spawn()
        return
    rng.seed = _seed()
    _kill_announced = false
    var revive_rules: Dictionary = definition.get("revive", {})
    state["max_hp"] = AI.max_hp_for(definition, RunState.level)
    if bool(revive_rules.get("on_floor_start", true)):
        if AI.is_down(state):
            revive(1.0)
        state["hp"] = int(state["max_hp"])
    state["mode"] = "follow"
    AI.teleport(state, definition, _crawler_world())
    _hold_first_cast()
    _sync_buff()
    _announce("floor", 1, "flavour")


## Room entry (and the floor's start room): appear beside the crawler,
## following. A downed companion is carried along, still downed.
func _on_room_entered(_room_id: int, _kind: String, _entry: Dictionary, _first: bool) -> void:
    if not is_spawned() or game == null:
        return
    state["mode"] = "follow"
    AI.teleport(state, definition, _crawler_world())
    _hold_first_cast()


## Casters wait attacks[0].first_delay s after a spawn or room entry before
## their first missile (enemies are still waking up anyway).
func _hold_first_cast() -> void:
    if not is_caster() or state.is_empty():
        return
    var attack: Dictionary = Companions.primary_attack(definition)
    var key: String = String(attack.get("id", "missile"))
    state["cooldowns"][key] = maxf(float(state["cooldowns"].get(key, 0.0)),
        float(attack.get("first_delay", 0.0)))


func _on_level_up(level: int, _pending: int) -> void:
    if not is_spawned():
        return
    var old_max: int = int(state["max_hp"])
    state["max_hp"] = AI.max_hp_for(definition, level)
    if is_up():
        state["hp"] = mini(int(state["max_hp"]), int(state["hp"]) + int(state["max_hp"]) - old_max)
