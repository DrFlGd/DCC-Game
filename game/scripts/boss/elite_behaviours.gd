extends RefCounted
## Elite behaviour modifiers at run time (gameplay rework PR 7,
## ENEMY_TIERS.md §6). Elites change how a fight plays, not only its HP:
##
##   volatile     death burst (a telegraphed fire ring that also hits enemies)
##   splitting    dies into `split.count` smaller, faster copies
##   overclocked  faster, shorter cooldowns and wind-ups (make_instance), with
##                afterimages
##   riot_shield  a frontal shield (`guard`) that turns toward the crawler at
##                guard.turn_rate deg/s and cuts frontal hits to
##                guard.multiplier (Enemies.mitigate): flank it
##   leeching     heals heal_mult x the damage it deals, and a slice of max HP
##                when an ally dies within aura_radius
##   blinking     every `blink.every` s marks a spot near the crawler
##                (telegraph s) and teleports there; being hit hurries it
##   copycat      answers the crawler's shots with an aimed shot of its own
##                after a short tell (mirror.cooldown between answers)
##   rallying     allies within rally.radius move and attack faster and hit
##                harder while it lives (links drawn by the renderer)
##
## Combat owns one instance (`combat.elites`) and calls update() each frame
## before the enemies act, plus the hooks on_player_fired, on_player_hit,
## on_enemy_damaged and on_death. Timers and positions come from RNGs seeded
## by the elite's rng_seed (never RunState.rng); landing hits roll through
## Combat.hit_player like any enemy attack.
const Enemies = preload("res://scripts/enemy_system.gd")
const Contents = preload("res://scripts/room_contents.gd")
const Hazards = preload("res://scripts/hazards.gd")
const Layout = preload("res://scripts/room_layout.gd")
const Fx = preload("res://scripts/fx.gd")
const StatusSystem = preload("res://scripts/status_system.gd")
const RPG = preload("res://scripts/rpg_rules.gd")

## Afterimage samples kept for overclocked elites (renderer trail).
const TRAIL := 4
const TRAIL_EVERY := 0.05

var combat


func _init(combat_node = null) -> void:
    combat = combat_node


func modifiers() -> Dictionary:
    return combat.catalogue.get("elites", {}).get("modifiers", {})


func mod_of(foe: Dictionary) -> Dictionary:
    return modifiers().get(String(foe.get("elite", "")), {})


static func has_mod(foe: Dictionary, mod_id: String) -> bool:
    return Array(foe.get("modifiers", [])).has(mod_id)


static func rng_for(foe: Dictionary, salt: String, serial: int) -> RandomNumberGenerator:
    var rng := RandomNumberGenerator.new()
    rng.seed = hash("%d|elite|%s|%d" % [int(foe.get("rng_seed", 0)), salt, serial])
    return rng


## One frame: callouts, rally auras, shield turning, blinks, copycat answers
## and afterimages.
func update(delta: float) -> void:
    var foes: Array = combat.enemies()
    var player_pos: Vector2 = combat.player.world_position
    for foe in foes:
        foe["rally_speed"] = 1.0
        foe["rally_cooldown"] = 1.0
        foe["rally_bonus"] = 0
        foe["rallied"] = false
    for foe in foes.duplicate():
        if int(foe.get("hp", 0)) <= 0:
            continue
        if bool(foe.get("miniboss", false)) and not bool(foe.get("announced", false)) \
                and float(foe.get("dormant", 0.0)) <= 0.0:
            foe["announced"] = true
            Events.miniboss_spotted.emit(String(foe["instance_id"]), String(foe["definition"]))
        if String(foe.get("elite", "")) == "" or bool(foe.get("boss", false)):
            continue
        if not bool(foe.get("announced", false)) and float(foe.get("dormant", 0.0)) <= 0.0:
            foe["announced"] = true
            _callout(foe)
        for mod_id in foe.get("modifiers", []):
            match String(mod_id):
                "rallying":
                    _rally(foe, foes)
                "riot_shield":
                    _turn_shield(foe, delta, player_pos)
                "blinking":
                    _blink(foe, delta, player_pos)
                "copycat":
                    _copycat(foe, delta, player_pos)
                "overclocked":
                    _trail(foe, delta)


func _callout(foe: Dictionary) -> void:
    var mod: Dictionary = mod_of(foe)
    var line: String = String(mod.get("callout", "Elite detected: {enemy}.")).replace("{enemy}",
        String(combat.definition_of(foe).get("name", foe["name"])))
    Events.elite_spotted.emit(String(foe["instance_id"]), String(foe["elite"]))
    Events.announcement_requested.emit("elite_spotted", {"enemy": String(foe["name"]),
        "modifier": String(mod.get("name_prefix", foe["elite"])), "text": line, "priority": 3,
        "category": "warning"})


func _rally(foe: Dictionary, foes: Array) -> void:
    var rally: Dictionary = modifiers().get("rallying", {}).get("rally", {})
    var radius: float = float(rally.get("radius", 96.0))
    var linked: Array = []
    for ally in foes:
        if is_same(ally, foe) or int(ally.get("hp", 0)) <= 0 or bool(ally.get("boss", false)):
            continue
        if Vector2(ally["pos"]).distance_to(Vector2(foe["pos"])) > radius:
            continue
        ally["rally_speed"] = float(rally.get("speed_mult", 1.2))
        ally["rally_cooldown"] = float(rally.get("cooldown_mult", 0.75))
        ally["rally_bonus"] = int(rally.get("damage_add", 1))
        ally["rallied"] = true
        linked.append(String(ally["instance_id"]))
    foe["rally_links"] = linked


func _turn_shield(foe: Dictionary, delta: float, player_pos: Vector2) -> void:
    var guard: Dictionary = foe.get("guard", {})
    var aim: Vector2 = foe.get("guard_aim", Vector2(foe.get("aim", Vector2.LEFT)))
    var want: Vector2 = player_pos - Vector2(foe["pos"])
    if want.length_squared() < 0.0001:
        return
    var turn: float = deg_to_rad(float(guard.get("turn_rate", 110.0))) * delta
    var diff: float = aim.angle_to(want)
    foe["guard_aim"] = aim.rotated(clampf(diff, -turn, turn)).normalized()


func _blink(foe: Dictionary, delta: float, player_pos: Vector2) -> void:
    var spec: Dictionary = modifiers().get("blinking", {}).get("blink", {})
    if float(foe.get("dormant", 0.0)) > 0.0:
        return
    var pending: Dictionary = foe.get("blink_to", {})
    if not pending.is_empty():
        pending["left"] = float(pending["left"]) - delta
        if float(pending["left"]) <= 0.0:
            var from: Vector2 = foe["pos"]
            var target: Vector2 = pending["pos"]
            if Contents.can_occupy(target, float(foe["radius"]), combat.blocked()):
                foe["pos"] = target
                foe["waypoints"] = []
                combat.fx.burst(from, Color(String(foe.get("tint", "#c08cff"))), 10, int(foe["rng_seed"]) + 3)
                combat.fx.burst(target, Color(String(foe.get("tint", "#c08cff"))), 10, int(foe["rng_seed"]) + 5)
            foe["blink_to"] = {}
        return
    if not foe.has("blink_timer"):
        foe["blink_timer"] = _next_blink(foe, spec)
    foe["blink_timer"] = float(foe["blink_timer"]) - delta
    if float(foe["blink_timer"]) > 0.0 or String(foe.get("state", "idle")) != "idle":
        return
    var spot: Vector2 = blink_spot(foe, player_pos, spec, combat.blocked())
    foe["blink_timer"] = _next_blink(foe, spec)
    if spot == Vector2.INF:
        return
    var telegraph: float = float(spec.get("telegraph", 0.55))
    foe["blink_to"] = {"pos": spot, "left": telegraph, "total": telegraph}


func _next_blink(foe: Dictionary, spec: Dictionary) -> float:
    var serial: int = int(foe.get("blink_serial", 0)) + 1
    foe["blink_serial"] = serial
    var every: Array = spec.get("every", [3.2, 4.4])
    return rng_for(foe, "blink", serial).randf_range(float(every[0]), float(every[1]))


## A blink destination: `distance` px from the crawler at a seeded angle, on
## a free spot inside the room (INF when none fits).
static func blink_spot(foe: Dictionary, player_pos: Vector2, spec: Dictionary, blocked: Dictionary) -> Vector2:
    var rng := rng_for(foe, "blink_spot", int(foe.get("blink_serial", 0)))
    var range_px: Array = spec.get("distance", [56, 88])
    for _attempt in range(16):
        var point: Vector2 = player_pos + Vector2.RIGHT.rotated(rng.randf() * TAU) \
            * rng.randf_range(float(range_px[0]), float(range_px[1]))
        if Layout.ARENA.grow(-16.0).has_point(point) and Contents.can_occupy(point, float(foe["radius"]), blocked):
            return point
    return Vector2.INF


func _copycat(foe: Dictionary, delta: float, player_pos: Vector2) -> void:
    foe["mirror_cooldown"] = maxf(0.0, float(foe.get("mirror_cooldown", 0.0)) - delta)
    var queued: float = float(foe.get("mirror_tell", 0.0))
    if queued <= 0.0:
        return
    queued -= delta
    foe["mirror_tell"] = queued
    if queued > 0.0:
        return
    foe["mirror_tell"] = 0.0
    var spec: Dictionary = modifiers().get("copycat", {}).get("mirror", {})
    var aim: Vector2 = (player_pos - Vector2(foe["pos"])).normalized()
    if aim.length_squared() < 0.0001:
        return
    var definition: Dictionary = combat.definition_of(foe)
    var scores: Dictionary = definition.get("scores", {})
    var bullet := {
        "pos": Vector2(foe["pos"]) + aim * (float(foe["radius"]) + 4.0),
        "velocity": aim * float(spec.get("speed", 135.0)), "ttl": 2.6, "owner": "enemy",
        "die": int(spec.get("die", 4)), "bonus": int(foe.get("damage_bonus_add", 0)),
        "attack_bonus": RPG.attack_bonus(scores, "DEX", int(definition.get("level", 1)), true),
        "source": String(foe["definition"]), "mult": float(foe.get("damage_mult", 1.0)),
        "style": "mirror", "attacker_id": String(foe["instance_id"])
    }
    combat.projectiles.append(bullet)
    Events.projectile_fired.emit("enemy", bullet)


func _trail(foe: Dictionary, delta: float) -> void:
    foe["trail_clock"] = float(foe.get("trail_clock", 0.0)) + delta
    if float(foe["trail_clock"]) < TRAIL_EVERY:
        return
    foe["trail_clock"] = 0.0
    var trail: Array = foe.get("trail", [])
    if trail.is_empty() or Vector2(trail.back()).distance_to(Vector2(foe["pos"])) > 1.5:
        trail.append(Vector2(foe["pos"]))
    elif not trail.is_empty():
        trail.pop_front()
    while trail.size() > TRAIL:
        trail.pop_front()
    foe["trail"] = trail


## The crawler fired: every awake copycat off cooldown starts its tell.
func on_player_fired() -> void:
    var spec: Dictionary = modifiers().get("copycat", {}).get("mirror", {})
    for foe in combat.enemies():
        if not has_mod(foe, "copycat") or int(foe.get("hp", 0)) <= 0 or float(foe.get("dormant", 0.0)) > 0.0:
            continue
        if float(foe.get("mirror_cooldown", 0.0)) > 0.0 or float(foe.get("mirror_tell", 0.0)) > 0.0:
            continue
        foe["mirror_cooldown"] = float(spec.get("cooldown", 0.9))
        foe["mirror_tell"] = float(spec.get("telegraph", 0.25))


## An attack by `attacker` (an enemy dictionary) dealt `amount` to the crawler.
func on_player_hit(attacker, amount: int) -> void:
    if not attacker is Dictionary or amount <= 0 or not has_mod(attacker, "leeching"):
        return
    var spec: Dictionary = modifiers().get("leeching", {}).get("leech", {})
    heal(attacker, int(round(float(amount) * float(spec.get("heal_mult", 2.0)))))


## Heals an enemy (never above max) with a green number.
func heal(foe: Dictionary, amount: int) -> int:
    var before: int = int(foe["hp"])
    foe["hp"] = mini(int(foe["max_hp"]), before + maxi(0, amount))
    var healed: int = int(foe["hp"]) - before
    if healed > 0:
        combat.fx.number(String(foe["instance_id"]) + ":heal", Vector2(foe["pos"]), healed, "heal")
    return healed


## The crawler hurt an elite: blinking elites hurry their next blink.
func on_enemy_damaged(foe: Dictionary, context: Dictionary) -> void:
    if has_mod(foe, "blinking") and String(context.get("source", "")) == "player" \
            and float(foe.get("blink_timer", 99.0)) > 1.0 and foe.get("blink_to", {}).is_empty():
        foe["blink_timer"] = 1.0


## Death side effects: splitting copies, leech feeding, volatile bursts.
func on_death(foe: Dictionary) -> void:
    var foes: Array = combat.enemies()
    var leech: Dictionary = modifiers().get("leeching", {}).get("leech", {})
    for other in foes:
        if has_mod(other, "leeching") and int(other.get("hp", 0)) > 0 \
                and Vector2(other["pos"]).distance_to(Vector2(foe["pos"])) <= float(leech.get("aura_radius", 70.0)):
            heal(other, int(ceilf(float(other["max_hp"]) * float(leech.get("ally_death_heal", 0.15)))))
    if has_mod(foe, "splitting"):
        split(foe)


## Spawns the splitting elite's copies around its corpse (plain enemies of
## the same archetype: hp_fraction of the elite's max HP, smaller, briefly
## dormant). Returns them.
func split(foe: Dictionary) -> Array:
    var spec: Dictionary = modifiers().get("splitting", {}).get("split", {})
    var foes: Array = combat.enemies()
    var children: Array = []
    var count: int = int(spec.get("count", 2))
    var rng := rng_for(foe, "split", 0)
    var base_angle: float = rng.randf() * TAU
    for i in range(count):
        var radius: float = float(foe["radius"]) * float(spec.get("radius_mult", 0.75))
        var spot: Vector2 = Vector2(foe["pos"])
        for attempt in range(8):
            var angle: float = base_angle + TAU * float(i) / float(count) + float(attempt) * 0.4
            var candidate: Vector2 = Vector2(foe["pos"]) + Vector2.RIGHT.rotated(angle) * float(spec.get("spread", 14.0))
            if Contents.can_occupy(candidate, radius, combat.blocked()):
                spot = candidate
                break
        var child: Dictionary = Enemies.make_instance(combat.catalogue, String(foe["definition"]), spot,
            int(foe.get("band", 1)), "", "%s_split%d" % [foe["instance_id"], i])
        child["max_hp"] = maxi(1, int(round(float(foe["max_hp"]) * float(spec.get("hp_fraction", 0.35)))))
        child["hp"] = child["max_hp"]
        child["radius"] = radius
        child["speed"] = float(child["speed"]) * 1.15
        child["xp"] = int(round(float(foe.get("xp", 0)) * float(spec.get("xp_fraction", 0.2))))
        child["threat"] = 0
        child["dormant"] = float(spec.get("dormant", 0.45))
        child["attack_cooldown"] = 0.6
        child["rng_seed"] = rng.randi()
        child["wave"] = int(foe.get("wave", 0))
        child["split_child"] = true
        child["name"] = "Split " + String(combat.definition_of(foe).get("name", foe["name"]))
        foes.append(child)
        children.append(child)
    combat.fx.burst(Vector2(foe["pos"]), Color(String(foe.get("tint", "#7dffb0"))), 18, int(foe["rng_seed"]) + 11)
    return children
