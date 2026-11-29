extends Node
## BuildSystem (gameplay rework PR 6): the per-frame side of perks that is
## not a single trigger. Child of Game (created after ItemSystem).
##
## - Kill streak: RunState.build.kill_streak counts kills chained within
##   perks.kill_streak_window seconds (3 s) of each other; taking damage ends
##   it. It feeds the kill_streak_at_least condition (Novelty Vampire Straw).
## - Calm: RunState.build.calm counts seconds since you last dealt or took
##   damage (calm_seconds_at_least; Commercial Break Shield).
## - Orbitals: `orbitals` blades (Ceiling Fan Blades) circle the crawler at
##   ORBIT_RADIUS; each deals `orbital_damage` to an enemy it touches (once per
##   ORBIT_HIT_GAP s per enemy, source "effect:orbitals") and eats enemy
##   bullets it crosses. Combat.orbitals holds the blade positions the
##   renderer draws.
## - Dash damage: during a dodge roll, `dash_damage` hits each enemy the
##   crawler passes through once per roll (Linebacker Shoulder Pads).
## - Magnet: contact pickups within `magnet` px drift to the crawler
##   (Shop-Vac Attachment).
## - Synergies: when the passives change, Synergies.active() is compared with
##   RunState.build.synergies; Events.synergy_activated / _deactivated fire,
##   a banner names each newly completed synergy.
## Determinism: no RNG; orbit angle is the run's elapsed play time.
const ContentDB = preload("res://scripts/content/content_db.gd")
const Loadout = preload("res://scripts/loadout.gd")
const Synergies = preload("res://scripts/content/synergies.gd")
const Pickups = preload("res://scripts/pickups.gd")
const Inventory = preload("res://scripts/inventory.gd")

const ORBIT_RADIUS := 22.0
const ORBIT_SPEED := 4.2
const BLADE_RADIUS := 4.0
const ORBIT_HIT_GAP := 0.45
const DASH_REACH := 8.0
const MAGNET_SPEED := 150.0
const SYNERGY_COLOR := Color("#7dffd4")

var game
var _orbit_angle := 0.0
var _orbit_hits: Dictionary = {}
var _dash_serial := -1
var _dash_hit: Dictionary = {}
var _clock := 0.0


func setup(game_node) -> void:
    game = game_node
    for pair in [[Events.run_started, _on_run_started], [Events.enemy_killed, _on_enemy_killed],
            [Events.player_damaged, _on_player_damaged], [Events.enemy_damaged, _on_enemy_damaged],
            [Events.inventory_changed, refresh_synergies], [Events.dodged, _on_dodged],
            [Events.room_entered, _on_room_entered]]:
        var event: Signal = pair[0]
        if not event.is_connected(pair[1]):
            event.connect(pair[1])


func _window() -> float:
    return float(RunState.config.get("perks", {}).get("kill_streak_window", 3.0))


## One RUNNING frame.
func update(delta: float) -> void:
    if RunState.outcome != "running":
        return
    _clock += delta
    var build: Dictionary = RunState.build
    build["calm"] = float(build.get("calm", 0.0)) + delta
    if int(build.get("kill_streak", 0)) > 0:
        build["streak_timer"] = float(build.get("streak_timer", 0.0)) - delta
        if float(build["streak_timer"]) <= 0.0:
            build["kill_streak"] = 0
            build["streak_timer"] = 0.0
    var stats: Dictionary = Loadout.player_stats()
    _update_orbitals(delta, stats)
    _update_dash(stats)
    _update_magnet(delta, float(stats.get("magnet", 0.0)))


# --- Orbitals ---------------------------------------------------------------------

## Blade positions for `count` blades at `angle` around `center`.
static func blade_positions(center: Vector2, count: int, angle: float,
        radius: float = ORBIT_RADIUS) -> Array[Vector2]:
    var result: Array[Vector2] = []
    for i in range(maxi(0, count)):
        result.append(center + Vector2.RIGHT.rotated(angle + TAU * float(i) / float(count)) * radius)
    return result


func _update_orbitals(delta: float, stats: Dictionary) -> void:
    var combat = game.combat if game != null else null
    if combat == null:
        return
    var count: int = clampi(int(stats.get("orbitals", 0)), 0, 8)
    if count <= 0:
        combat.orbitals = []
        return
    _orbit_angle = fmod(_orbit_angle + ORBIT_SPEED * delta, TAU)
    var blades: Array[Vector2] = blade_positions(game.player.world_position, count, _orbit_angle)
    combat.orbitals = blades
    for key in _orbit_hits.keys():
        _orbit_hits[key] = float(_orbit_hits[key]) - delta
        if float(_orbit_hits[key]) <= 0.0:
            _orbit_hits.erase(key)
    var damage: int = maxi(1, int(stats.get("orbital_damage", 1)))
    for blade in blades:
        for foe in combat.enemies().duplicate():
            var id: String = String(foe["instance_id"])
            if int(foe["hp"]) <= 0 or _orbit_hits.has(id):
                continue
            if Vector2(foe["pos"]).distance_to(blade) > BLADE_RADIUS + float(foe.get("radius", 6.0)):
                continue
            _orbit_hits[id] = ORBIT_HIT_GAP
            combat.apply_damage(foe, damage, {"source": "effect:orbitals", "damage_type": "physical",
                "direction": (Vector2(foe["pos"]) - game.player.world_position).normalized(),
                "knockback": 6.0})
        for i in range(combat.projectiles.size() - 1, -1, -1):
            var bullet: Dictionary = combat.projectiles[i]
            # Only enemy bullets: the crawler's shots and the cat's missiles pass.
            if String(bullet["owner"]) == "enemy" and Vector2(bullet["pos"]).distance_to(blade) \
                    <= BLADE_RADIUS + 2.0:
                combat.projectiles.remove_at(i)
                combat.fx.sparks(blade, Vector2(bullet["velocity"]).normalized() * -1.0,
                    Color("#c9f2ff"), 3, int(blade.x * 7.0 + blade.y))


# --- Dash damage ----------------------------------------------------------------

func _on_dodged(_direction: Vector2) -> void:
    _dash_serial += 1
    _dash_hit.clear()


func _update_dash(stats: Dictionary) -> void:
    var damage: int = int(stats.get("dash_damage", 0))
    if damage <= 0 or game == null or game.combat == null or not game.player.is_dodging():
        return
    for foe in game.combat.enemies().duplicate():
        var id: String = String(foe["instance_id"])
        if int(foe["hp"]) <= 0 or _dash_hit.has(id):
            continue
        var reach: float = DASH_REACH + float(foe.get("radius", 6.0))
        if Vector2(foe["pos"]).distance_to(game.player.world_position) > reach:
            continue
        _dash_hit[id] = true
        game.combat.apply_damage(foe, damage, {"source": "effect:dash", "damage_type": "physical",
            "direction": game.player.dodge_direction, "knockback": 14.0})
        game.combat.add_perk_fx("blast", Vector2(foe["pos"]), 8.0)


# --- Magnet ---------------------------------------------------------------------

func _update_magnet(delta: float, radius: float) -> void:
    if radius <= 0.0 or game == null:
        return
    var center: Vector2 = game.player.world_position
    for entry in Pickups.current():
        var id: String = String(entry["id"])
        if id == Pickups.LOOT_BOX or Inventory.needs_interact(id) \
                or String(entry.get("choice_group", "")) != "":
            continue
        var pos: Vector2 = entry["pos"]
        var gap: float = pos.distance_to(center)
        if gap > radius or gap < 0.5:
            continue
        entry["pos"] = pos.move_toward(center, MAGNET_SPEED * delta)


# --- Streak and calm --------------------------------------------------------------

func _on_enemy_killed(_definition_id: String, _xp: int, _position: Vector2) -> void:
    var build: Dictionary = RunState.build
    build["kill_streak"] = int(build.get("kill_streak", 0)) + 1
    build["best_streak"] = maxi(int(build.get("best_streak", 0)), int(build["kill_streak"]))
    build["streak_timer"] = _window()


func _on_player_damaged(_amount: int, _source: String) -> void:
    RunState.build["kill_streak"] = 0
    RunState.build["streak_timer"] = 0.0
    RunState.build["calm"] = 0.0


func _on_enemy_damaged(_instance_id: String, _amount: int, _critical: bool) -> void:
    RunState.build["calm"] = 0.0


func _on_room_entered(_room_id: int, _kind: String, _entry: Dictionary, _first: bool) -> void:
    _orbit_hits.clear()
    _dash_hit.clear()


func _on_run_started(_seed: int) -> void:
    _orbit_angle = 0.0
    _orbit_hits.clear()
    _dash_hit.clear()
    _clock = 0.0


# --- Synergies --------------------------------------------------------------------

## Compares the active synergies with the last known set: fires
## Events.synergy_activated / synergy_deactivated and shows a banner for each
## new one. Returns the newly activated ids.
func refresh_synergies() -> Array[String]:
    var db: Dictionary = ContentDB.default_db()
    var now: Array[String] = Synergies.active(RunState.inventory.get("passives", []), db)
    var before: Array = RunState.build.get("synergies", [])
    var added: Array[String] = []
    for id in now:
        if not before.has(id):
            added.append(id)
    var removed: Array[String] = []
    for id in before:
        if not now.has(String(id)):
            removed.append(String(id))
    RunState.build["synergies"] = Array(now)
    for id in removed:
        Events.synergy_deactivated.emit(id)
    for id in added:
        var record: Dictionary = ContentDB.synergy(id, db)
        var name: String = String(record.get("name", id))
        Events.synergy_activated.emit(id)
        Events.say("SYNERGY: %s. %s" % [name, String(record.get("description", ""))], "progression")
        if game != null and game.hud != null and game.hud.has_method("show_banner"):
            var tags: PackedStringArray = []
            for tag in record.get("requires", []):
                tags.append(String(tag).to_upper())
            game.hud.show_banner("SYNERGY: " + name.to_upper(), SYNERGY_COLOR, " + ".join(tags))
    return added
