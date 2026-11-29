extends SceneTree
## Gameplay rework PR 3 hit rule (COMBAT_AND_RPG §6): every contact lands, the
## d20 decides only critical / graze / full, DEX widens the crit range, the
## same rule applies to enemy attacks on the crawler, and it all replays per
## seed. Pure rules first (rpg_rules.gd), then live contact on Main.tscn.
## Run: godot --headless --path game --script res://tests/hit_rules_test.gd
## Autoloads are fetched at runtime and game scripts load()ed (see run_all.sh);
## rpg_rules.gd and fx.gd are pure and may be preloaded.
const RPG = preload("res://scripts/rpg_rules.gd")
const Fx = preload("res://scripts/fx.gd")
const SEED := 424242
const FRAME := 1.0 / 60.0
var failures := 0
var checks := 0
var game
var rs: Node
var events: Node
var Enemies
var crits: Array = []
var damage_log: Array = []


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    checks += 1
    if not condition:
        failures += 1
        push_error("FAIL HIT RULES: " + detail)


func _run() -> void:
    _test_resolve_attack()
    _test_graze_and_crit_range()
    rs = get_root().get_node("RunState")
    events = get_root().get_node("Events")
    Enemies = load("res://scripts/enemy_system.gd")
    events.critical_hit.connect(func(id, amount, killed): crits.append([id, amount, killed]))
    events.player_damaged.connect(func(amount, source): damage_log.append([amount, source]))
    game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    game.start_run(SEED)
    _test_projectile_contact_always_lands()
    _test_melee_contact_always_lands()
    _test_enemy_contact_on_crawler()
    _test_feedback_styles()
    _test_crit_event_and_determinism()
    game.queue_free()
    if failures == 0:
        print("PASS (%d checks): hits always land, graze vs full, crit range with DEX, enemy contact, determinism" % checks)
    quit(1 if failures > 0 else 0)


## RPG.resolve_attack classifies every d20 face by the rule, consumes exactly
## one draw (like the old roll_to_hit) and never misses.
func _test_resolve_attack() -> void:
    var rng := RandomNumberGenerator.new()
    var twin := RandomNumberGenerator.new()
    var faces: Dictionary = {}
    for i in range(400):
        rng.seed = 1000 + i
        twin.seed = 1000 + i
        var natural: int = twin.randi_range(1, 20)
        var roll: Dictionary = RPG.resolve_attack(rng, 4, 12, 3)
        check(int(roll["d20"]) == natural, "one d20 draw per attack (seed %d)" % (1000 + i))
        check(bool(roll["hit"]), "an attack that touched always lands")
        var critical: bool = natural >= 18
        var graze: bool = not critical and (natural == 1 or natural + 4 < 12)
        check(bool(roll["critical"]) == critical and bool(roll["graze"]) == graze,
            "d20 %d: critical %s graze %s" % [natural, roll["critical"], roll["graze"]])
        check(int(roll["total"]) == natural + 4, "total = d20 + bonus")
        faces[natural] = true
    check(faces.size() == 20, "every d20 face was exercised")
    # Grazes only below AC; a natural 1 always grazes; a natural 20 always crits.
    rng.seed = 7
    for _i in range(200):
        var roll: Dictionary = RPG.resolve_attack(rng, 100, 12, 1)
        if int(roll["d20"]) == 1:
            check(bool(roll["graze"]), "a natural 1 grazes even with a huge bonus")
        else:
            check(not bool(roll["graze"]), "a huge bonus never grazes (d20 %d)" % int(roll["d20"]))
        if int(roll["d20"]) == 20:
            check(bool(roll["critical"]), "a natural 20 crits")
    rng.seed = 9
    for _i in range(200):
        var roll: Dictionary = RPG.resolve_attack(rng, -100, 12, 1)
        check(bool(roll["hit"]) and (bool(roll["graze"]) != bool(roll["critical"])),
            "a hopeless bonus grazes unless it crits (d20 %d)" % int(roll["d20"]))


func _test_graze_and_crit_range() -> void:
    check(RPG.graze_damage(1, 0.5) == 1 and RPG.graze_damage(2, 0.5) == 1 and RPG.graze_damage(5, 0.5) == 2
        and RPG.graze_damage(8, 0.5) == 4 and RPG.graze_damage(0, 0.5) == 1, "graze = floor(x 0.5), min 1")
    var rules := {"crit_range_base": 1, "crit_range_per_dex_mod": 1, "crit_range_max": 6}
    var expected := {8: 1, 10: 1, 12: 2, 14: 3, 16: 4, 18: 5, 20: 6, 30: 6}
    for dex in expected:
        check(RPG.crit_range({"DEX": dex}, 0, rules) == int(expected[dex]),
            "DEX %d crits on %d faces" % [dex, int(expected[dex])])
    check(RPG.crit_range({"DEX": 14}, 2, rules) == 5, "items widen the range (crit_range stat)")
    check(RPG.crit_range({"DEX": 14}, -10, rules) == 1, "the range never drops below a natural 20")
    # The crit range is honoured: range 3 crits on 18-20 only, and all three happen.
    var rng := RandomNumberGenerator.new()
    rng.seed = 55
    var crit_faces: Dictionary = {}
    for _i in range(600):
        var roll: Dictionary = RPG.resolve_attack(rng, 4, 12, 3)
        if bool(roll["critical"]):
            crit_faces[int(roll["d20"])] = true
    var faces: Array = crit_faces.keys()
    faces.sort()
    check(faces == [18, 19, 20], "crit_range 3 crits on 18-20: %s" % [faces])


## An obstacle-free copy of the current room holding `foes`.
func _arena(foes: Array, player_pos: Vector2) -> Array:
    var room: Dictionary = rs.current_room()
    room["blocked"] = {}
    room["enemies"] = foes
    game.combat.hazards.clear()
    game.combat.projectiles.clear()
    game.combat.hitstop = 0.0
    game.combat.fx.update(1.0)  # past the hit-stop budget window
    game.combat.fx.clear()
    game.player.reset(player_pos, 160.0)
    rs.hp = 500
    rs.max_hp = 500
    crits.clear()
    damage_log.clear()
    return room["enemies"]


func _dummy(pos: Vector2, id: String) -> Dictionary:
    var foe: Dictionary = Enemies.make_instance(game.catalogue, "rubble_golem", pos, 1, "", id)
    foe["dormant"] = 999.0
    foe["hp"] = 5000
    foe["max_hp"] = 5000
    foe["ac"] = 40
    foe["dr"] = 0
    foe["knockback_resist"] = 1.0
    return foe


## 60 player shots fired straight into a high-AC target: every one deals >= 1.
func _test_projectile_contact_always_lands() -> void:
    var target: Dictionary = _dummy(Vector2(200, 150), "wall_of_ac")
    _arena([target], Vector2(100, 150))
    var landed := 0
    for i in range(60):
        var before: int = int(target["hp"])
        game.combat.projectiles.append({"pos": Vector2(200, 150) - Vector2(4, 0), "velocity": Vector2(380, 0),
            "ttl": 1.0, "owner": "player", "die": 6, "bonus": 0, "attack_bonus": -20,
            "source": "player", "pierce": 0, "knockback": 0.0, "effects": [], "weapon_id": "wpn_nail_pistol",
            "slot": "ranged", "hit": {}, "crit_range": 1})
        game.combat.update_projectiles(FRAME)
        if int(target["hp"]) <= before - 1:
            landed += 1
        game.combat.hitstop = 0.0
    check(landed == 60, "every shot that touched dealt damage (%d of 60)" % landed)
    check(game.combat.projectiles.is_empty(), "the shots were spent on contact")


## Every swing that reaches a target deals damage, whatever the target's AC.
func _test_melee_contact_always_lands() -> void:
    var target: Dictionary = _dummy(Vector2(120, 150), "swing_target")
    _arena([target], Vector2(100, 150))
    game.player.aim_direction = Vector2.RIGHT
    for i in range(40):
        var before: int = int(target["hp"])
        game.combat.player_melee()
        check(int(target["hp"]) < before, "swing %d deals damage through AC 40" % i)
        game.combat.hitstop = 0.0


## Enemy attacks on the crawler: contact lands (graze or full) unless dodged.
func _test_enemy_contact_on_crawler() -> void:
    _arena([], Vector2(150, 150))
    rs.ac = 99
    var grazes := 0
    for _i in range(40):
        game.player.invulnerability = 0.0
        game.player.dodge_iframes = 0.0
        var before: int = rs.hp
        check(game.combat.hit_player(-50, 6, 0, "test"), "an enemy strike that touched lands")
        check(rs.hp <= before - 1, "and deals at least 1 damage")
        if before - rs.hp <= 3:
            grazes += 1
    check(grazes >= 30, "against a huge AC most strikes graze for half (%d of 40 <= 3)" % grazes)
    # Dodging still wins: i-frames refuse the strike and the bullet.
    game.player.invulnerability = 0.0
    game.player.dodge_iframes = 0.2
    check(not game.combat.hit_player(100, 6, 0, "test"), "dodge i-frames still avoid a strike")
    game.player.dodge_iframes = 0.0
    # An enemy bullet touching the crawler always hurts.
    rs.ac = 99
    var before_hp: int = rs.hp
    game.combat.projectiles.append({"pos": Vector2(146, 150), "velocity": Vector2(170, 0), "ttl": 1.0,
        "owner": "enemy", "die": 4, "bonus": 0, "attack_bonus": -50, "source": "spitting_rat", "mult": 1.0,
        "status": ""})
    game.player.invulnerability = 0.0
    game.combat.update_projectiles(FRAME)
    check(rs.hp < before_hp, "an enemy bullet that touches deals damage (%d -> %d)" % [before_hp, rs.hp])


## Graze numbers are small and grey, crits big and yellow; no MISS anywhere.
func _test_feedback_styles() -> void:
    check(int(Fx.STYLES["graze"]["size"]) < int(Fx.STYLES["normal"]["size"])
        and int(Fx.STYLES["crit"]["size"]) > int(Fx.STYLES["normal"]["size"]) + 4, "graze small, crit big")
    check(Fx.STYLES["crit"]["color"] == Color("#ffd84a"), "crits are yellow")
    var target: Dictionary = _dummy(Vector2(200, 150), "style_target")
    _arena([target], Vector2(100, 150))
    game.combat.apply_damage(target, 2, {"source": "player", "graze": true})
    check(game.combat.fx.numbers.back()["style"] == "graze", "a graze shows the graze style")
    game.combat.fx.clear()
    game.combat.apply_damage(target, 9, {"source": "player", "critical": true})
    check(game.combat.fx.numbers.back()["style"] == "crit", "a crit shows the crit style")
    check(game.combat.hitstop > 0.03 and game.combat.hitstop <= 0.06, "a crit stops time for 40-60 ms (%.3f)"
        % game.combat.hitstop)
    check(game.combat.fx.squash_scale("style_target") != Vector2.ONE, "a hit squashes the sprite")
    check(game.combat.fx.flash_amount("style_target") > 0.0, "a hit flashes the sprite")
    check(not game.combat.fx.particles.is_empty(), "a hit throws sparks")
    # Knockback from a graze is scaled by graze_mult.
    var rat: Dictionary = Enemies.make_instance(game.catalogue, "rat_scavenger", Vector2(200, 150), 1, "", "kb_rat")
    rat["dormant"] = 999.0
    rat["hp"] = 500
    rat["ac"] = 99
    _arena([rat], Vector2(100, 150))
    var pushes: Array = []
    for _i in range(20):
        rat["pos"] = Vector2(200, 150)
        game.combat.hit_enemy(0, -50, 4, 0, {"slot": "melee", "knockback": 30.0, "direction": Vector2.RIGHT})
        pushes.append(snappedf(float(rat["pos"].x) - 200.0, 0.1))
    check(pushes.has(15.0), "a graze pushes half as far (pushes %s)" % [pushes])


## Crits raise Events.critical_hit; the same seed replays the same rolls.
func _test_crit_event_and_determinism() -> void:
    var first: Array = _roll_sequence()
    var second: Array = _roll_sequence()
    check(first == second, "the same seed replays the same crit / graze / damage sequence")
    var crit_count := 0
    var graze_count := 0
    for entry in first:
        crit_count += 1 if bool(entry[0]) else 0
        graze_count += 1 if bool(entry[1]) else 0
    check(crit_count > 0 and graze_count > 0 and crit_count + graze_count < first.size(),
        "a mixed sequence: %d crits, %d grazes of %d" % [crit_count, graze_count, first.size()])
    check(crits.size() == crit_count, "Events.critical_hit fired once per player crit (%d vs %d)"
        % [crits.size(), crit_count])


func _roll_sequence() -> Array:
    rs.rng.seed = 777
    var target: Dictionary = _dummy(Vector2(200, 150), "seq_target")
    target["ac"] = 13
    _arena([target], Vector2(100, 150))
    var context := {"slot": "ranged", "crit_range": 3, "direction": Vector2.RIGHT}
    var out: Array = []
    for _i in range(80):
        var before: int = int(target["hp"])
        var hits: Array = []
        var watcher := func(_id, _amount, critical): hits.append(critical)
        events.enemy_damaged.connect(watcher)
        game.combat.hit_enemy(0, 4, 6, 2, context)
        events.enemy_damaged.disconnect(watcher)
        var dealt: int = before - int(target["hp"])
        var graze: bool = game.combat.fx.numbers.back()["style"] == "graze" if not game.combat.fx.numbers.is_empty() else false
        out.append([bool(hits[0]) if not hits.is_empty() else false, graze, dealt])
        game.combat.fx.clear()
        game.combat.hitstop = 0.0
    return out
