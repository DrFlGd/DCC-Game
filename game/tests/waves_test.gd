extends SceneTree
## Gameplay rework PR 4 (ENCOUNTER_RULES §3.1): spawn waves on Main.tscn and
## the pure Waves rules. Covers wave counts per room kind, the trigger rules
## (mostly dead, timer, min gap, breather), telegraphs (duration, harmless and
## invulnerable, landing with dormancy), spawn spots (distance from the
## crawler, never in obstacles) over many seeds, doors staying sealed between
## waves, wave_started / wave_cleared before room_cleared, the HUD label and
## challenge-room arming.
## Run: godot --headless --path game --script res://tests/waves_test.gd
## Autoloads are fetched at runtime and game scripts load()ed (see run_all.sh);
## waves.gd and room_contents.gd are pure and may be preloaded.
const Waves = preload("res://scripts/waves.gd")
const Contents = preload("res://scripts/room_contents.gd")
const RunRules = preload("res://scripts/core/run_rules.gd")
const SEED := 424242
const FRAME := 1.0 / 60.0
var failures := 0
var game
var rs: Node
var events: Node
var Enemies
var Generator
var WaveDirector
var catalogue: Dictionary
var cfg: Dictionary
var seen: Dictionary = {}


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL WAVES: " + detail)


func _run() -> void:
    rs = get_root().get_node("RunState")
    events = get_root().get_node("Events")
    Enemies = load("res://scripts/enemy_system.gd")
    Generator = load("res://scripts/floor_generator.gd")
    WaveDirector = load("res://scripts/wave_director.gd")
    catalogue = Enemies.load_catalogue()
    cfg = Enemies.wave_settings(catalogue)
    for name in ["wave_started", "wave_cleared", "room_cleared", "doors_unlocked"]:
        seen[name] = []
    events.wave_started.connect(func(id, wave, total): seen["wave_started"].append([id, wave, total]))
    events.wave_cleared.connect(func(id, wave, total): seen["wave_cleared"].append([id, wave, total]))
    events.room_cleared.connect(func(id): seen["room_cleared"].append([id, seen["wave_cleared"].size()]))
    events.doors_unlocked.connect(func(id, reason): seen["doors_unlocked"].append([id, reason]))
    _test_config()
    _test_trigger_rules()
    _test_pick_spawn()
    _test_spawn_sweep()
    game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    game.start_run(SEED)
    _test_room_waves()
    _test_telegraph()
    _test_full_room()
    _test_timer_trigger()
    _test_challenge_arming()
    game.queue_free()
    if failures == 0:
        print("PASS: wave config, trigger rules, spawn picks and sweep, telegraphs, sealed doors, wave events, timer, challenge arming")
    quit(1 if failures > 0 else 0)


func _test_config() -> void:
    var telegraph: Array = cfg.get("telegraph", [])
    check(telegraph.size() == 2 and float(telegraph[0]) >= 0.6 and float(telegraph[1]) <= 0.9,
        "telegraph range inside 0.6..0.9 s: %s" % [telegraph])
    check(float(cfg.get("crawler_distance", 0)) >= 96.0, "spawns keep at least 96 px from the crawler")
    check(float(cfg.get("spawn_dormancy", 0)) > 0.0, "landed spawns are briefly dormant")


## A room state with live `alive` enemies of `threat` each and one more wave to come.
func _state(alive: int, threat: int, wave_threat: int) -> Dictionary:
    var foes: Array = []
    for i in range(alive):
        foes.append({"hp": 5, "threat": threat, "wave": 0, "pos": Vector2(100 + i * 30, 100)})
    return {"enemies": foes, "waves": [[{"hp": 5, "threat": 2}]], "incoming": [], "armed": true,
        "wave": 1, "wave_total": 2, "wave_threat": wave_threat}


func _test_trigger_rules() -> void:
    var gap: float = float(cfg["min_gap"])
    var later: float = gap + 0.1
    check(not Waves.should_trigger(_state(3, 2, 6), {"since_wave": later, "since_empty": -1.0}, cfg),
        "a full wave holds the next one back")
    check(Waves.should_trigger(_state(1, 2, 6), {"since_wave": later, "since_empty": -1.0}, cfg),
        "one survivor left triggers the next wave (mostly dead)")
    check(Waves.should_trigger(_state(2, 1, 12), {"since_wave": later, "since_empty": -1.0}, cfg),
        "survivors holding at most the threat ratio trigger the next wave")
    check(not Waves.should_trigger(_state(1, 2, 6), {"since_wave": gap - 0.1, "since_empty": -1.0}, cfg),
        "never sooner than min_gap after the last landing")
    check(Waves.should_trigger(_state(3, 2, 6), {"since_wave": float(cfg["trigger_seconds"]), "since_empty": -1.0}, cfg),
        "trigger_seconds sends the next wave in regardless")
    var empty: Dictionary = _state(0, 2, 6)
    check(not Waves.should_trigger(empty, {"since_wave": 0.0, "since_empty": 0.0}, cfg),
        "a wiped-out wave waits for the breather")
    check(Waves.should_trigger(empty, {"since_wave": 0.0, "since_empty": float(cfg["breather"])}, cfg),
        "then the next wave starts")
    var landing: Dictionary = _state(0, 2, 6)
    landing["incoming"] = [{"foe": {"hp": 5}, "pos": Vector2.ZERO, "left": 0.5, "total": 0.7}]
    check(not Waves.should_trigger(landing, {"since_wave": 99.0, "since_empty": 99.0}, cfg),
        "nothing while a wave is still landing")
    var unarmed: Dictionary = _state(0, 2, 6)
    unarmed["armed"] = false
    check(not Waves.should_trigger(unarmed, {"since_wave": 99.0, "since_empty": 99.0}, cfg),
        "an unarmed challenge room never triggers on its own")
    var last: Dictionary = _state(0, 2, 6)
    last["waves"] = []
    check(not Waves.should_trigger(last, {"since_wave": 99.0, "since_empty": 99.0}, cfg),
        "no wave left, no trigger")
    # Summons do not count as survivors.
    var summons: Dictionary = _state(0, 2, 6)
    summons["enemies"] = [{"hp": 3, "threat": 1, "summoner": "x", "pos": Vector2.ZERO}]
    check(int(Waves.live(summons)["alive"]) == 0, "summons are not wave survivors")
    check(Waves.hostiles_remaining(summons), "but a live summon still holds the room")
    # Pending: incoming plus waves to come; label.
    var state: Dictionary = _state(1, 2, 6)
    state["incoming"] = [{"foe": {"hp": 5}, "pos": Vector2.ZERO, "left": 0.3, "total": 0.7}]
    check(Waves.pending(state) == 2, "pending counts telegraphs and later waves")
    check(WaveDirector.label_for({"wave": 2, "wave_total": 3, "armed": true}) == "WAVE 2/3", "HUD label")
    check(WaveDirector.label_for({"wave": 1, "wave_total": 1}) == "", "no label for a single wave")
    check(WaveDirector.label_for({"wave": 0, "wave_total": 3, "armed": false}) == "", "no label before arming")
    check(is_equal_approx(Waves.telegraph_ratio({"left": 0.35, "total": 0.7}), 0.5), "telegraph ratio")


func _test_pick_spawn() -> void:
    var foe: Dictionary = {"radius": 6.0, "spawn_candidates": [Vector2(100, 100), Vector2(400, 200),
        Vector2(450, 100)]}
    var blocked: Dictionary = {Contents.cell_of(Vector2(400, 200)): true}
    var spot: Vector2 = Waves.pick_spawn(foe, Vector2(110, 100), [], blocked, 96.0)
    check(spot == Vector2(450, 100), "skips a near candidate and one inside an obstacle: %s" % [spot])
    var crowded: Vector2 = Waves.pick_spawn(foe, Vector2(110, 100), [{"pos": Vector2(452, 100), "radius": 6.0}],
        {}, 96.0)
    check(crowded == Vector2(400, 200), "skips a candidate crowded by a live enemy: %s" % [crowded])
    var cornered: Vector2 = Waves.pick_spawn({"radius": 6.0, "spawn_candidates": [Vector2(100, 100),
        Vector2(150, 100)]}, Vector2(110, 100), [], {}, 96.0)
    check(cornered == Vector2(150, 100), "without a far candidate, the farthest one: %s" % [cornered])


## Every later-wave spawn over many seeds and depths, for the crawler standing
## at each door and in the middle: inside free space, and at least
## crawler_distance away whenever any candidate is.
func _test_spawn_sweep() -> void:
    var minimum: float = float(cfg["crawler_distance"])
    var spawns := 0
    var near := 0
    var counts := {}
    for depth in range(1, 7):
        for seed_value in range(1, 26):
            var floor_data: Dictionary = Generator.generate(seed_value * 7919 + depth,
                RunRules.room_count(depth, rs.config), {"depth": depth})
            for room in floor_data["rooms"]:
                var kind: String = String(room["kind"])
                if not ["normal", "elite", "challenge"].has(kind):
                    continue
                var contents: Dictionary = Contents.generate(seed_value, int(room["id"]), room["neighbors"], kind)
                var blocked: Dictionary = contents["blocked"]
                var spawned: Dictionary = Enemies.generate_waves(catalogue, kind, seed_value,
                    int(room["id"]), blocked, depth, room["neighbors"])
                var waves: Array = spawned["waves"]
                var key: String = "%s:%d" % [kind, waves.size()]
                counts[key] = int(counts.get(key, 0)) + 1
                for index in range(waves.size()):
                    for foe in waves[index]:
                        check(int(foe["wave"]) == index, "enemies carry their wave index")
                        var telegraph: float = float(foe["telegraph"])
                        check(telegraph >= 0.6 and telegraph <= 0.9, "telegraph %.2f s in range" % telegraph)
                        for candidate in foe["spawn_candidates"]:
                            check(Contents.can_occupy(candidate, float(foe["radius"]), blocked),
                                "spawn candidate %s is never inside an obstacle" % [candidate])
                    if index == 0:
                        continue
                    for door in ["N", "E", "S", "W", ""]:
                        var crawler: Vector2 = Vector2(Contents.COLUMNS, Contents.ROWS) * Contents.TILE * 0.5
                        if door != "":
                            if not room["neighbors"].has(door):
                                continue
                            crawler = _door_point(door)
                        var entries: Array = Waves.plan_incoming(waves[index], crawler, [], blocked, cfg)
                        for entry in entries:
                            spawns += 1
                            var pos: Vector2 = entry["pos"]
                            var radius: float = float(entry["foe"]["radius"])
                            check(Contents.can_occupy(pos, radius, blocked), "a landing spot is free space")
                            if pos.distance_to(crawler) < minimum:
                                near += 1
                                var any_far := false
                                for candidate in entry["foe"]["spawn_candidates"]:
                                    if Vector2(candidate).distance_to(crawler) >= minimum:
                                        any_far = true
                                check(not any_far or entries.size() > 1,
                                    "a near spawn only when no candidate keeps the distance")
    print("waves sweep: %d later-wave spawns, %d nearer than %d px, rooms by kind:waves %s" % [spawns, near, int(minimum), counts])
    check(spawns > 1000, "the sweep planned many spawns (%d)" % spawns)
    check(float(near) / float(maxi(1, spawns)) <= 0.01,
        "at most 1%% of spawns land nearer than %d px (%d of %d)" % [int(minimum), near, spawns])
    for key in counts:
        var parts: PackedStringArray = String(key).split(":")
        var count: int = int(parts[1])
        if parts[0] == "normal":
            check(count >= 2 and count <= 3, "a normal room has 2-3 waves (%s)" % key)
        else:
            check(count == 3, "%s rooms have 3 waves (%s)" % [parts[0], key])


func _door_point(direction: String) -> Vector2:
    var size: Vector2 = Vector2(Contents.COLUMNS, Contents.ROWS) * Contents.TILE
    match direction:
        "N":
            return Vector2(size.x * 0.5, 12)
        "S":
            return Vector2(size.x * 0.5, size.y - 12)
        "E":
            return Vector2(size.x - 12, size.y * 0.5)
    return Vector2(12, size.y * 0.5)


## Enters the first normal room next to the start (crawler kept healthy).
func _enter_normal_room() -> Dictionary:
    game.start_run(SEED)
    for name in seen:
        seen[name].clear()
    var rooms: Array = rs.floor["rooms"]
    for direction in ["N", "E", "S", "W"]:
        var here: Dictionary = rooms[rs.current_room_id]
        if here["neighbors"].has(direction) and rooms[int(here["neighbors"][direction])]["kind"] == "normal":
            game._enter_neighbor(direction)
            rs.hp = 500
            rs.max_hp = 500
            return rs.current_room()
    check(false, "no normal room next to the start room")
    return {}


func _test_room_waves() -> void:
    var room: Dictionary = _enter_normal_room()
    var total: int = int(room["wave_total"])
    check(total >= 2 and total <= 3, "the room has 2-3 waves (%d)" % total)
    check(int(room["wave"]) == 1 and not Array(room["enemies"]).is_empty(), "wave 1 is present on entry")
    check(Array(room["waves"]).size() == total - 1, "the other waves wait")
    check(seen["wave_started"].size() == 1 and seen["wave_started"][0][1] == 1
        and seen["wave_started"][0][2] == total, "wave_started(room, 1, total) on entry: %s" % [seen["wave_started"]])
    check(WaveDirector.label_for(room) == "WAVE 1/%d" % total, "HUD reads WAVE 1/%d" % total)


func _test_telegraph() -> void:
    var room: Dictionary = _enter_normal_room()
    var before: int = Array(room["enemies"]).size()
    for foe in room["enemies"]:
        foe["dormant"] = 999.0
    game.player.world_position = Vector2(272, 144)
    check(game.waves.start_next_wave(), "start_next_wave sends wave 2 in")
    var incoming: Array = room["incoming"]
    check(not incoming.is_empty() and Array(room["enemies"]).size() == before,
        "wave 2 is telegraphing, not in the enemies list")
    for entry in incoming:
        check(float(entry["total"]) >= 0.6 and float(entry["total"]) <= 0.9, "telegraph lasts 0.6-0.9 s")
        check(Vector2(entry["pos"]).distance_to(game.player.world_position) >= float(cfg["crawler_distance"]),
            "the spawn keeps away from the crawler")
        check(Contents.can_occupy(entry["pos"], float(entry["foe"]["radius"]), room["blocked"]),
            "the spawn is not inside an obstacle")
    # Invulnerable: the crawler's swing, shots and enemy-hitting hazards at a
    # sigil touch nothing; harmless: standing on it costs no HP.
    var entry: Dictionary = incoming[0]
    var foe: Dictionary = entry["foe"]
    var full: int = int(foe["hp"])
    var target: Vector2 = entry["pos"]
    game.player.world_position = target + Vector2(-14, 0)
    game.player.aim_direction = Vector2.RIGHT
    game.combat.player_melee()
    game.combat.player_fire()
    for _i in range(10):
        game.combat.update_projectiles(FRAME)
    var Hazards = load("res://scripts/hazards.gd")
    game.combat.spawn_hazard(Hazards.make("spike", target, 24.0, 0.0, 50, 0.5, "test",
        {"hits_enemies": true}))
    game.combat.update_hazards(FRAME)
    game.combat.update_hazards(FRAME)
    check(int(foe["hp"]) == full, "a telegraphing spawn takes no damage (%d of %d)" % [int(foe["hp"]), full])
    game.player.world_position = target
    var hp_before: int = rs.hp
    for _i in range(12):
        game.combat.update_enemies(FRAME)
    check(rs.hp == hp_before, "a telegraphing spawn deals no damage")
    # Landing: after the telegraph the foe joins the enemies, dormant.
    game.combat.hazards.clear()
    game.player.world_position = Vector2(272, 144)
    var longest := 0.0
    for item in room["incoming"]:
        longest = maxf(longest, float(item["left"]))
    var frames: int = int(ceil(longest / FRAME)) + 1
    for _i in range(frames):
        game.waves.update(FRAME)
    check(Array(room["incoming"]).is_empty(), "every telegraph landed after its time")
    check(Array(room["enemies"]).has(foe) and Vector2(foe["pos"]) == target, "the foe appears on its sigil")
    check(float(foe.get("dormant", 0.0)) > 0.0, "a landed spawn is briefly dormant")
    check(int(room["wave"]) == 2 and seen["wave_started"].size() == 2, "wave 2 announced once")


## Kills every wave: doors stay sealed between waves, every wave_cleared comes
## before the single room_cleared.
func _test_full_room() -> void:
    var room: Dictionary = _enter_normal_room()
    var total: int = int(room["wave_total"])
    var lock = game.door_lock
    game.player.world_position = Vector2(272, 144)
    for _i in range(40):
        lock.update(FRAME)
    check(lock.locked, "doors seal after entry")
    var guard := 0
    while Waves.hostiles_remaining(room) and guard < 4000:
        guard += 1
        for foe in room["enemies"].duplicate():
            foe["dormant"] = 999.0
            if int(foe["hp"]) > 0:
                game.combat.apply_damage(foe, int(foe["hp"]) + 10, {"source": "test"})
        if Waves.hostiles_remaining(room):
            check(lock.is_locked(), "doors stay sealed while waves remain")
        game.waves.update(FRAME)
        lock.update(FRAME)
    check(not Waves.hostiles_remaining(room), "the room empties")
    check(seen["wave_started"].size() == total, "wave_started for each wave: %s" % [seen["wave_started"]])
    check(seen["wave_cleared"].size() == total, "wave_cleared for each wave: %s" % [seen["wave_cleared"]])
    var order: Array = []
    for item in seen["wave_cleared"]:
        order.append(int(item[1]))
    var expected: Array = []
    for n in range(1, total + 1):
        expected.append(n)
    check(order == expected, "waves clear in order: %s" % [order])
    check(seen["room_cleared"].size() == 1 and int(seen["room_cleared"][0][1]) == total,
        "room_cleared once, after the last wave_cleared: %s" % [seen["room_cleared"]])
    for _i in range(5):
        lock.update(FRAME)
    check(not lock.is_locked(), "doors open after the last wave")


## A wave that stands its ground still gets reinforced after trigger_seconds.
func _test_timer_trigger() -> void:
    var room: Dictionary = _enter_normal_room()
    for foe in room["enemies"]:
        foe["dormant"] = 999.0
    game.player.world_position = Vector2(272, 144)
    var waited := 0.0
    while Array(room["incoming"]).is_empty() and waited < 30.0:
        game.waves.update(FRAME)
        waited += FRAME
    check(not Array(room["incoming"]).is_empty(), "wave 2 arrives on the timer")
    check(absf(waited - float(cfg["trigger_seconds"])) < 0.1,
        "after trigger_seconds (%.2f s)" % waited)


func _test_challenge_arming() -> void:
    game.start_run(SEED)
    var challenge_id := -1
    for room in rs.floor["rooms"]:
        if String(room["kind"]) == "challenge":
            challenge_id = int(room["id"])
    check(challenge_id >= 0, "the floor has a challenge room")
    if challenge_id < 0:
        return
    rs.current_room_id = challenge_id
    rs.visited[challenge_id] = true
    game._load_room(challenge_id)
    var room: Dictionary = rs.current_room()
    events.room_entered.emit(challenge_id, "challenge", {}, true)
    check(not Waves.armed(room) and Array(room["enemies"]).is_empty(), "a challenge room starts unarmed and empty")
    check(int(room["wave_total"]) == 3 and Array(room["waves"]).size() == 3, "three waves wait for the altar")
    check(not Waves.hostiles_remaining(room), "an unarmed room holds no hostiles")
    game.player.world_position = Vector2(272, 144)
    for _i in range(60):
        game.door_lock.update(FRAME)
        game.waves.update(FRAME)
    check(not game.door_lock.is_locked(), "the doors stay open until the altar is used")
    check(Array(room["incoming"]).is_empty(), "no wave starts on its own")
    game.waves.arm_room()
    check(Waves.armed(room) and int(room["wave"]) == 1 and not Array(room["incoming"]).is_empty(),
        "arming sends wave 1 in with telegraphs")
    for _i in range(40):
        game.door_lock.update(FRAME)
    check(game.door_lock.is_locked(), "arming seals the doors")
