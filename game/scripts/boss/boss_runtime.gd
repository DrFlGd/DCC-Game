extends RefCounted
## Combat's side of the boss framework (gameplay rework PR 7).
##
## Combat owns one instance (`combat.bosses`). For every scripted enemy (a
## boss or mini-boss with a bosses.json `script`) Combat calls step() instead
## of Enemies.step(); BossBrain decides, this module resolves the actions:
## bullets become enemy projectiles (with a bosses.json `style`, the pattern
## owner and serial for close calls), strikes roll through Combat.hit_player,
## shockwave rings and beams are hit-tested here every frame, hazard steps go
## to Combat.spawn_hazard, summons go through the wave system (spawn sigils in
## the room's `incoming`, landed by WaveDirector).
##
## It also keeps the numbers the show reads: per pattern (damaged, close
## call, danger) and per phase (time, damaged), and emits
## Events.boss_pattern_ended / boss_phase_changed. Phase thresholds come from
## the script (check_phase): the roar (invulnerable, every boss bullet and
## shockwave cleared), the arena change (obstacles crumble, the phase's arena
## steps land as hazards) and the announcer line.
## Determinism: no RunState.rng except the d20 / damage rolls of hits that
## land (Combat.hit_player), like every other enemy attack.
const BossBrain = preload("res://scripts/boss/boss_brain.gd")
const Enemies = preload("res://scripts/enemy_system.gd")
const Contents = preload("res://scripts/room_contents.gd")
const Hazards = preload("res://scripts/hazards.gd")
const Player = preload("res://scripts/player.gd")
const Fx = preload("res://scripts/fx.gd")
const Layout = preload("res://scripts/room_layout.gd")
const StatusSystem = preload("res://scripts/status_system.gd")

## Seconds between two beam hits from the same boss.
const BEAM_REHIT := 0.6
## Minimum distance (px) between a summon sigil and the crawler.
const SUMMON_CLEARANCE := 64.0

var combat
## Live shockwave rings: BossBrain wave dictionaries plus owner, numbers,
## knockback and source.
var shockwaves: Array = []


func _init(combat_node = null) -> void:
    combat = combat_node


func catalogue() -> Dictionary:
    return combat.catalogue if combat != null else {}


func clear() -> void:
    shockwaves.clear()


## The script of `foe` ({} for unscripted enemies).
func script_of(foe: Dictionary) -> Dictionary:
    var definitions: Dictionary = catalogue().get("enemies", {})
    return BossBrain.script_for(catalogue(), definitions.get(String(foe.get("definition", "")), {}))


## One frame of a scripted enemy: BossBrain.step, then every action.
func step(foe: Dictionary, definition: Dictionary, delta: float, world: Dictionary) -> void:
    var script: Dictionary = BossBrain.script_for(catalogue(), definition)
    if script.is_empty():
        return
    world["defaults"] = BossBrain.defaults(catalogue())
    foe["beam_rehit"] = maxf(0.0, float(foe.get("beam_rehit", 0.0)) - delta)
    var actions: Array[Dictionary] = BossBrain.step(foe, definition, script, delta, world)
    for action in actions:
        resolve(foe, definition, action)


## Resolves one BossBrain action (see boss_brain.gd for the shapes).
func resolve(foe: Dictionary, definition: Dictionary, action: Dictionary) -> void:
    var source: String = String(foe["definition"])
    match String(action["type"]):
        "pattern_end":
            Events.boss_pattern_ended.emit(String(foe["instance_id"]), source,
                String(action["pattern"]), {"name": String(action.get("name", "")),
                    "danger": bool(action.get("danger", false)),
                    "damaged": bool(action.get("damaged", false)),
                    "close": bool(action.get("close", false)),
                    "boss": bool(foe.get("boss", false))})
        "bullets":
            _spawn_bullets(foe, definition, action)
        "boss_strike":
            _strike(foe, definition, action)
        "shockwaves":
            var numbers: Dictionary = BossBrain.numbers(foe, definition, action["spec"])
            for wave in action["waves"]:
                wave["owner"] = String(foe["instance_id"])
                wave["source"] = source
                wave["numbers"] = numbers
                wave["knockback"] = float(action["spec"].get("knockback", 30.0)) * 0.6
                wave["serial"] = int(BossBrain.state(foe).get("serial", 0))
                shockwaves.append(wave)
        "beam":
            _beam(foe, definition, action)
        "hazards":
            for entry in action["entries"]:
                combat.spawn_hazard(entry)
        "summon_wave":
            summon_wave(foe, action["spec"])
        "wall_stun":
            Events.say("%s meets a wall. The wall wins." % foe["name"], "combat")
            combat.fx.shake(Fx.SHAKE_HEAVY)
            combat.fx.burst(Vector2(foe["pos"]), Color("#d9a066"), 14, String(foe["instance_id"]).hash())
        "pattern_start":
            pass


func _spawn_bullets(foe: Dictionary, definition: Dictionary, action: Dictionary) -> void:
    var spec: Dictionary = action["spec"]
    var numbers: Dictionary = BossBrain.numbers(foe, definition, spec)
    var defaults: Dictionary = BossBrain.defaults(catalogue())
    var serial: int = int(BossBrain.state(foe).get("serial", 0))
    for shot in action["bullets"]:
        var bullet := {
            "pos": Vector2(shot["origin"]), "velocity": Vector2(shot["dir"]) * float(shot["speed"]),
            "ttl": float(spec.get("ttl", defaults.get("bullet_ttl", 3.2))), "owner": "enemy",
            "die": int(numbers["die"]), "bonus": int(numbers["bonus"]),
            "attack_bonus": int(numbers["to_hit"]), "source": String(foe["definition"]),
            "mult": float(numbers["mult"]), "status": String(spec.get("status", "")),
            "style": String(shot.get("style", "orb")), "boss_bullet": true,
            "pattern_owner": String(foe["instance_id"]), "pattern_serial": serial,
            "attacker_id": String(foe["instance_id"])
        }
        combat.projectiles.append(bullet)
        Events.projectile_fired.emit("enemy", bullet)


func _strike(foe: Dictionary, definition: Dictionary, action: Dictionary) -> void:
    var spec: Dictionary = action["spec"]
    var kind: String = String(action.get("kind", "swipe"))
    if kind == "slam":
        combat.fx.shake(Fx.SHAKE_HEAVY if float(spec.get("radius", 40.0)) >= 44.0 else Fx.SHAKE_MEDIUM)
        combat.fx.burst(Vector2(action.get("center", foe["pos"])), Color("#ffb347"), 18,
            String(foe["instance_id"]).hash() + int(BossBrain.state(foe).get("serial", 0)))
        # Undertow: the slam drags the crawler in (within twice its radius).
        var pull: float = float(action.get("pull", 0.0))
        if pull > 0.0 and not StatusSystem.has_flag("player", "untargetable"):
            var center: Vector2 = action.get("center", foe["pos"])
            var inward: Vector2 = center - combat.player.world_position
            if inward.length() <= float(spec.get("radius", 40.0)) * 2.2:
                var room_left: float = maxf(0.0, inward.length() - float(foe["radius"]) - Player.RADIUS)
                combat.player.world_position = Enemies.push(combat.player.world_position, inward,
                    minf(pull, room_left), Player.RADIUS, combat.blocked())
    if not bool(action.get("hit", false)) or StatusSystem.has_flag("player", "untargetable"):
        return
    var numbers: Dictionary = BossBrain.numbers(foe, definition, spec)
    var direction: Vector2 = action.get("direction", Vector2.ZERO)
    if direction.length_squared() < 0.0001:
        direction = combat.player.world_position - Vector2(foe["pos"])
    combat.hit_player(int(numbers["to_hit"]), int(numbers["die"]), int(numbers["bonus"]),
        String(foe["definition"]), float(numbers["mult"]),
        {"knockback": float(spec.get("knockback", 0.0)), "direction": direction.normalized(),
            "origin": Vector2(foe["pos"]), "status": String(spec.get("status", "")),
            "attacker": foe, "damage_kind": "strike"})


func _beam(foe: Dictionary, definition: Dictionary, action: Dictionary) -> void:
    if float(foe.get("beam_rehit", 0.0)) > 0.0 or StatusSystem.has_flag("player", "untargetable"):
        return
    var here: Vector2 = combat.player.world_position
    for segment in action["segments"]:
        if not BossBrain.beam_touches(segment, here, Player.RADIUS + 1.0):
            continue
        foe["beam_rehit"] = BEAM_REHIT
        if combat.player.is_invulnerable():
            if combat.player.dodge_iframes > 0.0:
                combat._close_dodge(String(foe["definition"]))
                mark_close(String(foe["instance_id"]))
            return
        var numbers: Dictionary = BossBrain.numbers(foe, definition, action["spec"])
        var along: Vector2 = Vector2(segment["to"]) - Vector2(segment["from"])
        combat.hit_player(int(numbers["to_hit"]), int(numbers["die"]), int(numbers["bonus"]),
            String(foe["definition"]), float(numbers["mult"]),
            {"knockback": 18.0, "direction": along.orthogonal().normalized(), "attacker": foe,
                "damage_kind": "projectile"})
        return


## Frame update after the enemies: shockwave rings grow and hit, boss bullets
## that whistle past the crawler count as close calls.
func update(delta: float) -> void:
    if combat == null or combat.player == null:
        return
    var here: Vector2 = combat.player.world_position
    var dodging: bool = combat.player.dodge_iframes > 0.0
    var hits: Array = BossBrain.step_waves(shockwaves, delta, here, Player.RADIUS,
        combat.player.is_invulnerable())
    for wave in shockwaves:
        if bool(wave.get("hit", false)) or bool(wave.get("near", false)) or float(wave.get("delay", 0.0)) > 0.0:
            continue
        var offset: Vector2 = here - Vector2(wave["center"])
        if absf(offset.length() - float(wave["radius"])) > float(wave["thickness"]) * 0.5 + Player.RADIUS + 6.0:
            continue
        # The ring passed over the crawler without a hit: it used the gap or a roll.
        if BossBrain.in_gap(wave, offset.angle()) or dodging:
            wave["near"] = true
            mark_close(String(wave.get("owner", "")), int(wave.get("serial", -1)))
            if dodging:
                combat._close_dodge(String(wave.get("source", "enemy")))
    for wave in hits:
        if StatusSystem.has_flag("player", "untargetable"):
            continue
        var numbers: Dictionary = wave.get("numbers", {})
        var outward: Vector2 = here - Vector2(wave["center"])
        combat.hit_player(int(numbers.get("to_hit", 3)), int(numbers.get("die", 6)),
            int(numbers.get("bonus", 0)), String(wave.get("source", "enemy")),
            float(numbers.get("mult", 1.0)), {"knockback": float(wave.get("knockback", 20.0)),
                "direction": outward.normalized(), "damage_kind": "projectile"})
    var near: float = float(BossBrain.defaults(catalogue()).get("close_call_px", 22.0))
    var hit_radius: float = BossBrain.CRAWLER_HIT
    for bullet in combat.projectiles:
        if not bool(bullet.get("boss_bullet", false)) or bool(bullet.get("near", false)):
            continue
        var distance: float = Vector2(bullet["pos"]).distance_to(here)
        if distance < hit_radius + near and distance >= hit_radius:
            bullet["near"] = true
            mark_close(String(bullet.get("pattern_owner", "")), int(bullet.get("pattern_serial", -1)))


## Marks the pattern of boss `instance_id` as having had a close call (only
## while `serial` is still its current pattern; -1 = any).
func mark_close(instance_id: String, serial: int = -1) -> void:
    var foe: Dictionary = _find(instance_id)
    if foe.is_empty():
        return
    var st: Dictionary = BossBrain.state(foe)
    if serial < 0 or serial == int(st.get("serial", 0)):
        st["pattern_close"] = true


## Combat calls this for every point of damage the crawler takes: a boss that
## caused it (by definition id) loses its no-hit pattern and phase.
func on_player_damaged(source: String) -> void:
    for foe in combat.enemies():
        if not foe.has("boss_state") or String(foe["definition"]) != source:
            continue
        var st: Dictionary = foe["boss_state"]
        st["pattern_damaged"] = true
        st["phase_damaged"] = true
    # Any damage at all spoils the phase's no-hit bonus.
    for foe in combat.enemies():
        if foe.has("boss_state"):
            foe["boss_state"]["phase_hurt"] = true


## A boss stunned against a wall takes stun_vulnerable_mult (1.25) x damage.
func adjust_damage(foe: Dictionary, amount: int) -> int:
    if amount <= 0 or not foe.has("boss_state") or String(foe["boss_state"].get("mode", "")) != "stunned":
        return amount
    return int(ceilf(float(amount) * float(BossBrain.defaults(catalogue()).get("stun_vulnerable_mult", 1.25))))


## Boss phase thresholds (from the script): returns true when a phase began.
func check_phase(foe: Dictionary, definition: Dictionary) -> bool:
    var script: Dictionary = BossBrain.script_for(catalogue(), definition)
    if script.is_empty():
        return false
    var index: int = BossBrain.phase_index(script, int(foe["hp"]), int(foe["max_hp"]))
    if index <= int(foe.get("phase", 0)):
        return false
    var st: Dictionary = BossBrain.state(foe)
    var info := {"seconds": float(st.get("phase_time", 0.0)), "no_hit": not bool(st.get("phase_hurt", false)),
        "from": int(foe.get("phase", 0)), "phase": index, "boss": bool(foe.get("boss", false)),
        "name": String(script["phases"][index].get("name", "")),
        "announce": String(script["phases"][index].get("announce", "")), "final": index == script["phases"].size() - 1}
    var roar: float = float(BossBrain.defaults(catalogue()).get("roar_seconds", BossBrain.DEFAULT_ROAR))
    if not bool(foe.get("boss", false)):
        roar *= 0.6
    BossBrain.enter_phase(foe, index, roar)
    st["phase_hurt"] = false
    st["phase_damaged"] = false
    cancel_attacks(String(foe["instance_id"]))
    var arena: Dictionary = script["phases"][index].get("arena", {})
    var crumbled: Array = crumble(foe, int(arena.get("crumble", 0)))
    info["crumbled"] = crumbled.size()
    var rng := RandomNumberGenerator.new()
    rng.seed = hash("%d|arena|%d" % [int(foe.get("rng_seed", 0)), index])
    for arena_step in arena.get("steps", []):
        for entry in BossBrain.hazard_entries(arena_step, Vector2(foe["pos"]), combat.player.world_position,
                combat.blocked(), rng, String(foe["definition"])):
            combat.spawn_hazard(entry)
    Events.boss_phase_changed.emit(String(foe["instance_id"]), String(foe["definition"]), index, info)
    return true


## Clears every boss bullet and shockwave of `instance_id` (all enemy
## bullets when "") - the roar wipes the slate.
func cancel_attacks(instance_id: String = "") -> void:
    for i in range(combat.projectiles.size() - 1, -1, -1):
        var bullet: Dictionary = combat.projectiles[i]
        if String(bullet["owner"]) != "enemy":
            continue
        if instance_id == "" or String(bullet.get("pattern_owner", instance_id)) == instance_id \
                or not bool(bullet.get("boss_bullet", false)):
            combat.projectiles.remove_at(i)
    for i in range(shockwaves.size() - 1, -1, -1):
        if instance_id == "" or String(shockwaves[i].get("owner", "")) == instance_id:
            shockwaves.remove_at(i)


## Crumbles `count` obstacles of the current room (seeded by the boss and its
## phase): their cells open up, a dust burst marks each. Returns the cells.
func crumble(foe: Dictionary, count: int) -> Array:
    var cells: Array = []
    if count <= 0:
        return cells
    var room: Dictionary = RunState.current_room()
    var props: Array = room.get("props", [])
    var blocked: Dictionary = room.get("blocked", {})
    var order: Array = []
    for i in range(props.size()):
        order.append(i)
    var rng := RandomNumberGenerator.new()
    rng.seed = hash("%d|crumble|%d" % [int(foe.get("rng_seed", 0)), int(foe.get("phase", 0))])
    for i in range(order.size() - 1, 0, -1):
        var j: int = rng.randi_range(0, i)
        var swap = order[i]
        order[i] = order[j]
        order[j] = swap
    var removed: Array = []
    for index in order:
        if removed.size() >= count:
            break
        removed.append(index)
    removed.sort()
    for k in range(removed.size() - 1, -1, -1):
        var prop: Dictionary = props[int(removed[k])]
        var cell: Vector2i = prop["cell"]
        blocked.erase(cell)
        props.remove_at(int(removed[k]))
        cells.append(cell)
        combat.fx.burst(Contents.cell_center(cell), Color("#b9a58a"), 12, cell.x * 97 + cell.y)
    return cells


## Boss death: its shockwaves, bullets and pending summons go with it.
func on_death(foe: Dictionary) -> void:
    if not foe.has("boss_state") and not BossBrain.is_scripted(combat.definition_of(foe)):
        return
    cancel_attacks(String(foe["instance_id"]))
    var room: Dictionary = RunState.current_room()
    var incoming: Array = room.get("incoming", [])
    for i in range(incoming.size() - 1, -1, -1):
        if String(incoming[i]["foe"].get("summoner", "")) == String(foe["instance_id"]):
            incoming.remove_at(i)


## A summon step through the wave system: up to `count` minions (per-boss
## `cap`, room summon cap) appear as spawn sigils for `telegraph` s at the
## corner drains (`at_edges`) or around the boss, never within
## SUMMON_CLEARANCE of the crawler. Positions come from the boss's seeded RNG.
func summon_wave(foe: Dictionary, spec: Dictionary) -> int:
    var minion_id: String = String(spec.get("id", ""))
    var defs: Dictionary = catalogue().get("enemies", {})
    if not defs.has(minion_id):
        return 0
    var room: Dictionary = RunState.current_room()
    if not room.has("incoming"):
        room["incoming"] = []
    var incoming: Array = room["incoming"]
    var foes: Array = combat.enemies()
    var owner: String = String(foe["instance_id"])
    var alive := 0
    var room_total := 0
    for other in foes:
        if String(other.get("summoner", "")) != "" and int(other.get("hp", 0)) > 0:
            room_total += 1
            if String(other["summoner"]) == owner:
                alive += 1
    for entry in incoming:
        if String(entry["foe"].get("summoner", "")) == owner:
            alive += 1
            room_total += 1
    var room_cap: int = int(catalogue().get("encounters", {}).get("summon_room_cap", 6))
    var count: int = mini(int(spec.get("count", 1)), mini(int(spec.get("cap", 4)) - alive, room_cap - room_total))
    var radius: float = float(defs[minion_id].get("collision_radius", 6))
    var telegraph: float = float(spec.get("telegraph", 0.9))
    var placed := 0
    var taken: Array = []
    for _i in range(maxi(0, count)):
        var serial: int = int(foe.get("summon_serial", 0))
        foe["summon_serial"] = serial + 1
        var rng := RandomNumberGenerator.new()
        rng.seed = int(foe.get("rng_seed", 0)) + serial * 7919
        var spot := Vector2.INF
        for _attempt in range(16):
            var candidate: Vector2
            if bool(spec.get("at_edges", false)):
                candidate = Enemies.EDGE_POINTS[rng.randi_range(0, Enemies.EDGE_POINTS.size() - 1)] \
                    + Vector2(rng.randf_range(-12, 12), rng.randf_range(-12, 12))
            else:
                candidate = Vector2(foe["pos"]) + Vector2.RIGHT.rotated(rng.randf() * TAU) \
                    * (float(foe["radius"]) + radius + rng.randf_range(10.0, 40.0))
            if not Contents.can_occupy(candidate, radius, combat.blocked()):
                continue
            if candidate.distance_to(combat.player.world_position) < SUMMON_CLEARANCE:
                continue
            var crowded := false
            for other in taken:
                if candidate.distance_to(other) < radius * 2.0 + 6.0:
                    crowded = true
            if crowded:
                continue
            spot = candidate
            break
        if spot == Vector2.INF:
            continue
        var minion: Dictionary = Enemies.make_instance(catalogue(), minion_id, spot,
            int(foe.get("band", 1)), "", "%s_s%d" % [owner, serial])
        minion["summoner"] = owner
        minion["wave"] = int(foe.get("wave", 0))
        minion["xp"] = 0
        minion["attack_cooldown"] = 0.5
        minion["rng_seed"] = rng.randi()
        minion["spawn_candidates"] = [spot]
        minion["telegraph"] = telegraph
        incoming.append({"foe": minion, "pos": spot, "left": telegraph, "total": telegraph, "summon": true})
        taken.append(spot)
        placed += 1
    return placed


func _find(instance_id: String) -> Dictionary:
    if instance_id == "":
        return {}
    for foe in combat.enemies():
        if String(foe.get("instance_id", "")) == instance_id:
            return foe
    return {}
