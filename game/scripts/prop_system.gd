extends Node
## PropSystem (gameplay rework PR 4): destructible props and secret walls of
## the current room. Child of Game (created in Game._ready); Game calls
## update() every simulated RUNNING frame after the hazards.
##
## Props (props.gd) stand in `room_state.destructibles` and in `blocked`:
## - crates and barrels lose 1 HP per hit (a player or enemy shot, a melee
##   swing, a blast); at 0 they break, free their cell and may drop credits or
##   a health orb (seeded, Props.drop_for);
## - an explosive barrel lights on any hit: a 0.5 s fuse (prototype_rules
##   props.fuse) shown as a flashing ring, then a blast of props.radius px that
##   damages enemies AND the crawler (knockback for both, source
##   "env:explosive", so its kills are environment kills), lights other
##   explosives in reach (props.chain_fuse), breaks crates and opens a cracked
##   wall in reach.
## Secret walls: a room with a hidden secret neighbour (FloorGenerator
## `secret`) keeps `room_state.secret_wall` {direction, room, hits, revealed}.
## secret.hits shots or swings (or one blast within secret.blast_reach px)
## open it: the link joins the room's neighbours (a real door from then on)
## and Events.secret_revealed fires.
const Props = preload("res://scripts/props.gd")
const Contents = preload("res://scripts/room_contents.gd")
const Layout = preload("res://scripts/room_layout.gd")
const Pickups = preload("res://scripts/pickups.gd")
const Combat = preload("res://scripts/combat.gd")
const Player = preload("res://scripts/player.gd")
const Fx = preload("res://scripts/fx.gd")
const Loadout = preload("res://scripts/loadout.gd")

const CRATE_COLOR := Color("#c79a5b")
const BLAST_COLOR := Color("#ffb347")
const WALL_COLOR := Color("#cfc3b0")
## Shots stopping within this many px of a cracked wall's centre hit it.
const WALL_HIT_RADIUS := 24.0
## Seconds a blast ring stays on screen (presentation only).
const BLAST_SECONDS := 0.35

var game
var rules: Dictionary = {}
var secret_rules: Dictionary = {}
## Live blast rings for the renderer: [{pos, radius, t}].
var blasts: Array[Dictionary] = []
var _wall_cooldown := 0.0


func setup(game_node) -> void:
    game = game_node
    rules = Props.rules(RunState.config)
    secret_rules = RunState.config.get("secret", {})
    if not Events.room_entered.is_connected(_on_room_entered):
        Events.room_entered.connect(_on_room_entered)


func props() -> Array:
    return RunState.current_room().get("destructibles", [])


func secret_wall() -> Dictionary:
    return RunState.current_room().get("secret_wall", {})


## Per-frame step (RUNNING only): fuses burn down and blow; blast rings age.
func update(delta: float) -> void:
    _wall_cooldown = maxf(0.0, _wall_cooldown - delta)
    for i in range(blasts.size() - 1, -1, -1):
        blasts[i]["t"] = float(blasts[i]["t"]) + delta
        if float(blasts[i]["t"]) >= BLAST_SECONDS:
            blasts.remove_at(i)
    var due: Array = []
    for prop in props():
        if Props.is_lit(prop) and int(prop["hp"]) > 0:
            prop["fuse"] = float(prop["fuse"]) - delta
            if float(prop["fuse"]) <= 0.0:
                due.append(prop)
    for prop in due:
        explode(prop)


## A projectile stopped at `point` (it hit an obstacle or the room edge).
## Damages the prop there, or counts a hit on the cracked wall (player shots).
## Returns true when something took the hit.
func on_projectile_stopped(point: Vector2, owner: String) -> bool:
    var prop: Dictionary = Props.at_point(props(), point, 4.0)
    if prop.is_empty():
        for offset in [Vector2(-3, 0), Vector2(3, 0), Vector2(0, -3), Vector2(0, 3)]:
            prop = Props.at_cell(props(), Contents.cell_of(point + offset))
            if not prop.is_empty():
                break
    if not prop.is_empty():
        damage_prop(prop, 1, "player" if owner == "player" else "enemy")
        return true
    if owner == "player":
        return hit_wall(point)
    return false


## A melee swing: every prop (and the cracked wall) the weapon's hit shape
## reaches takes one hit.
func on_melee(profile: Dictionary, origin: Vector2, aim: Vector2) -> void:
    var standing: Array = []
    for prop in props():
        if int(prop["hp"]) > 0:
            standing.append({"pos": prop["pos"], "radius": Props.RADIUS, "prop": prop})
    for index in Combat.melee_hits(profile, origin, aim, standing):
        damage_prop(standing[index]["prop"], 1, "player")
    var wall: Dictionary = secret_wall()
    if wall.is_empty() or bool(wall.get("revealed", false)):
        return
    var center: Vector2 = Layout.DOOR_CENTERS[String(wall["direction"])]
    var reach: float = float(profile.get("reach", Combat.MELEE_REACH))
    var toward: Vector2 = center - origin
    if toward.length() <= reach + 14.0 and (toward.length() < 1.0 or aim.dot(toward.normalized()) > 0.2):
        hit_wall(center)


## One hit on `prop` from `source`: explosives light, others lose HP and break at 0.
func damage_prop(prop: Dictionary, amount: int, source: String, chained: bool = false) -> void:
    if int(prop["hp"]) <= 0:
        return
    if String(prop["kind"]) == "explosive":
        var fuse: float = float(rules.get("chain_fuse" if chained else "fuse", 0.5))
        if not Props.is_lit(prop) or float(prop["fuse"]) > fuse:
            prop["fuse"] = fuse
            prop["fuse_total"] = fuse
            prop["chained"] = chained
            prop["lit_by"] = source
        return
    prop["hp"] = int(prop["hp"]) - maxi(1, amount)
    game.combat.fx.flash(String(prop["id"]), Color(3, 3, 3, 1))
    if int(prop["hp"]) <= 0:
        break_prop(prop, source)


## Removes a crate or barrel: frees its cell, drops its seeded loot.
func break_prop(prop: Dictionary, source: String) -> void:
    prop["hp"] = 0
    _remove(prop)
    var at: Vector2 = prop["pos"]
    game.combat.fx.burst(at, CRATE_COLOR, 12, String(prop["id"]).hash())
    game.combat.fx.shake(Fx.SHAKE_LIGHT)
    var drop: Dictionary = Props.drop_for(prop, rules, RunState.floor_seed(), RunState.current_room_id)
    if int(drop["credits"]) > 0:
        Pickups.spawn(Pickups.CREDITS, at, RunState.current_room_id, {"count": int(drop["credits"])})
    elif int(drop["health"]) > 0:
        Pickups.spawn(Pickups.HEALTH_ORB, at, RunState.current_room_id, {"amount": int(drop["health"])})
    Events.prop_broken.emit(String(prop["kind"]), at, source)


## Blows an explosive up now (its fuse ran out): damages and knocks back
## enemies and the crawler in reach, lights other explosives, breaks crates and
## opens a cracked wall in reach.
func explode(prop: Dictionary) -> void:
    if int(prop["hp"]) <= 0:
        return
    prop["hp"] = 0
    prop["fuse"] = -1.0
    _remove(prop)
    var center: Vector2 = prop["pos"]
    var radius: float = float(rules.get("radius", 46.0))
    var damage: Dictionary = Props.blast_damage(rules, RunState.depth)
    # PR 6 Hazmat Permit: barrel_damage_mult scales the enemy share and
    # barrel_immune spares the crawler.
    var build: Dictionary = Loadout.player_stats()
    damage = damage.duplicate()
    damage["enemy"] = roundi(float(damage["enemy"]) * maxf(0.0, float(build.get("barrel_damage_mult", 1.0))))
    var spare_player: bool = int(build.get("barrel_immune", 0)) > 0
    var knockback: float = float(rules.get("knockback", 48.0))
    blasts.append({"pos": center, "radius": radius, "t": 0.0})
    var combat = game.combat
    combat.fx.burst(center, BLAST_COLOR, 26, String(prop["id"]).hash())
    combat.fx.burst(center, Color("#fff1c2"), 10, String(prop["id"]).hash() + 7)
    combat.fx.smoke(center, radius, String(prop["id"]).hash())
    combat.fx.shake(Fx.SHAKE_HEAVY)
    var context := {"source": "env:explosive", "damage_type": "fire", "knockback": knockback,
        "triggers": false}
    for foe in combat.enemies().duplicate():
        if int(foe["hp"]) <= 0:
            continue
        var offset: Vector2 = Vector2(foe["pos"]) - center
        if offset.length() > radius + float(foe.get("radius", 6.0)):
            continue
        var hit: Dictionary = context.duplicate()
        hit["direction"] = offset.normalized() if offset.length() > 0.5 else Vector2.RIGHT
        combat.apply_damage(foe, int(damage["enemy"]), hit)
    var player = game.player
    var to_player: Vector2 = player.world_position - center
    if RunState.hp > 0 and not spare_player and to_player.length() <= radius + Player.RADIUS \
            and not player.is_invulnerable():
        var hit: Dictionary = context.duplicate()
        hit["direction"] = to_player.normalized() if to_player.length() > 0.5 else Vector2.UP
        combat.apply_damage(player, int(damage["player"]), hit)
    for other in props().duplicate():
        if int(other["hp"]) <= 0 or Vector2(other["pos"]).distance_to(center) > radius + Props.RADIUS:
            continue
        if String(other["kind"]) == "explosive":
            damage_prop(other, 1, "env:explosive", true)
        else:
            break_prop(other, "env:explosive")
    var wall: Dictionary = secret_wall()
    if not wall.is_empty() and not bool(wall.get("revealed", false)):
        var door: Vector2 = Layout.DOOR_CENTERS[String(wall["direction"])]
        if door.distance_to(center) <= float(secret_rules.get("blast_reach", 64.0)):
            reveal()
    Events.prop_exploded.emit(center, bool(prop.get("chained", false)))
    Events.prop_broken.emit("explosive", center, String(prop.get("lit_by", "env:explosive")))


## One hit on the cracked wall (shots and swings; at most one per
## secret.hit_cooldown s). Returns true when it counted.
func hit_wall(point: Vector2) -> bool:
    var wall: Dictionary = secret_wall()
    if wall.is_empty() or bool(wall.get("revealed", false)):
        return false
    var center: Vector2 = Layout.DOOR_CENTERS[String(wall["direction"])]
    if point.distance_to(center) > WALL_HIT_RADIUS:
        return false
    if _wall_cooldown > 0.0:
        return true
    _wall_cooldown = float(secret_rules.get("hit_cooldown", 0.12))
    wall["hits"] = int(wall.get("hits", 0)) + 1
    game.combat.fx.burst(center, WALL_COLOR, 6, int(wall["hits"]) * 97)
    game.combat.fx.shake(Fx.SHAKE_LIGHT)
    if int(wall["hits"]) >= int(secret_rules.get("hits", 3)):
        reveal()
    else:
        Events.say("The wall cracks a little more.", "info")
    return true


## Opens the cracked wall: the secret room becomes a neighbour of this room.
func reveal() -> void:
    var wall: Dictionary = secret_wall()
    if wall.is_empty() or bool(wall.get("revealed", false)):
        return
    wall["revealed"] = true
    var direction: String = String(wall["direction"])
    var secret_id: int = int(wall["room"])
    RunState.floor["rooms"][RunState.current_room_id]["neighbors"][direction] = secret_id
    var center: Vector2 = Layout.DOOR_CENTERS[direction]
    game.combat.fx.burst(center, WALL_COLOR, 22, secret_id * 131)
    game.combat.fx.burst(center, Color("#ffe08a"), 10, secret_id * 131 + 1)
    game.combat.fx.shake(Fx.SHAKE_MEDIUM)
    Events.secret_revealed.emit(RunState.current_room_id, secret_id)
    Events.say("The wall gives way. SECRET ROOM. The sponsors pretend they hid it on purpose.",
        "progression")


func _remove(prop: Dictionary) -> void:
    var state: Dictionary = RunState.current_room()
    state.get("blocked", {}).erase(Vector2i(prop["cell"]))
    var list: Array = state.get("destructibles", [])
    for i in range(list.size()):
        if is_same(list[i], prop):
            list.remove_at(i)
            return


func _on_room_entered(_id: int, _kind: String, _entry: Dictionary, _first: bool) -> void:
    blasts.clear()
    _wall_cooldown = 0.0
