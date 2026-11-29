extends SceneTree
## Collapse clock v2 (gameplay rework PR 5): the real-time clock in seconds.
## Pure policy (pace, start time, room rates, gains, door labels, m:ss), the
## live clock on the Game (drains only while RUNNING, paused rooms, doors cost
## nothing, clears buy time back, low-time events), the zero-clock grace
## lifecycle in seconds (D-05), debris waves, the hazards module, the
## generator's route budgets and the feasibility re-roll.
## Run: godot --headless --path game --script res://tests/collapse_test.gd
## Pure modules (no autoload references) are preloaded; Game is load()ed.
const Collapse = preload("res://scripts/collapse_policy.gd")
const Hazards = preload("res://scripts/hazards.gd")
const Generator = preload("res://scripts/floor_generator.gd")
const RunRules = preload("res://scripts/core/run_rules.gd")
const SEED := 424242
const STEP := 1.0 / 60.0
## Generator route budgets for depths 1-6 (route weights, COLLAPSE_SYSTEM §9;
## unchanged since PR 4: route 10, slack max(3, ceil(0.25 x rooms))).
const DOCUMENTED_BUDGETS := [13, 13, 13, 14, 14, 14]
## COLLAPSE_SYSTEM §4: starting seconds for depths 1-6 of seed 424242 (route
## 3 normal + boss + exit; PR 8 pace, BALANCE.md).
const DOCUMENTED_START_SECONDS := [130.0, 145.0, 160.0, 175.0, 190.0, 205.0]
var failures := 0
var grace_started: Array = []
var grace_ended: Array = []
var spawned: Array = []
var run_ended: Array = []
var clock_changed: Array = []
var clock_low: Array = []


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL COLLAPSE: " + detail)


func _key(physical: Key) -> InputEventKey:
    var event := InputEventKey.new()
    event.keycode = physical
    event.physical_keycode = physical
    event.pressed = true
    return event


func _direction_to(rs: Node, wanted_kind: String, unvisited: bool = true) -> String:
    var rooms: Array = rs.floor["rooms"]
    var here: Dictionary = rooms[rs.current_room_id]
    for direction in ["N", "E", "S", "W"]:
        if not here["neighbors"].has(direction):
            continue
        var id: int = int(here["neighbors"][direction])
        if String(rooms[id]["kind"]) == wanted_kind and (not unvisited or not rs.visited.has(id)):
            return direction
    return ""


## Physics steps with i-frames held, so enemies and debris never kill the
## crawler while the clock is under test. Stops early when the state changes.
func _steps(game, count: int) -> void:
    for _i in range(count):
        if game.state != game.State.RUNNING:
            return
        game.player.invulnerability = 1.0
        game._physics_process(STEP)


func _run() -> void:
    var events: Node = get_root().get_node("Events")
    var rs: Node = get_root().get_node("RunState")
    events.grace_started.connect(func(s): grace_started.append(s))
    events.grace_ended.connect(func(s): grace_ended.append(s))
    events.hazard_spawned.connect(func(d): spawned.append(d))
    events.run_ended.connect(func(o, s): run_ended.append([o, s]))
    events.clock_changed.connect(func(b, a, r): clock_changed.append([b, a, r]))
    events.clock_low.connect(func(t): clock_low.append(t))
    _test_policy_and_hazards()
    _test_budgets()
    _test_feasibility()
    var game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    _test_live_clock(game, rs, events)
    _test_never_refuse_and_grace(game, rs)
    _test_full_grace_waves(game, rs)
    _test_exit_during_grace(game, rs)
    _test_freeze_and_elite(game, rs, events)
    _test_earned_cap(game, rs)
    game.queue_free()
    if failures == 0:
        print("PASS: real-time clock (drain, pauses, gains, low time), free doors, grace in seconds, waves, hazards, budgets, feasibility")
    quit(1 if failures > 0 else 0)


func _test_policy_and_hazards() -> void:
    var cfg: Dictionary = Generator.default_config()
    var policy = Collapse.new(cfg["collapse"])
    # Pace (ENCOUNTER_RULES §3.2): base + per_depth x (depth - 1).
    check(policy.pace_seconds("normal", 1) == 18.0 and policy.pace_seconds("normal", 3) == 25.0
        and policy.pace_seconds("elite", 2) == 34.0 and policy.pace_seconds("boss", 1) == 45.0
        and policy.pace_seconds("exit", 4) == 0.0 and policy.pace_seconds("treasure", 1) == 18.0,
        "pace by kind and depth (unknown kinds use default)")
    check(policy.room_rate("start") == 0.0 and policy.room_rate("guild_hall") == 0.0
        and policy.room_rate("shrine") == 0.5 and policy.room_rate("normal") == 1.0
        and policy.room_rate("boss") == 1.0, "room rates: start / guild hall paused, shrine half")
    check(policy.clear_seconds("normal") == 5.0 and policy.clear_seconds("elite") == 10.0
        and policy.clear_seconds("challenge") == 10.0 and policy.clear_seconds("boss") == 0.0
        and policy.clear_seconds("treasure") == 0.0 and policy.clear_seconds("start") == 0.0,
        "room clear gains by kind (no gain without a fight)")
    check(policy.wave_seconds() == 1.0 and policy.secret_seconds() == 8.0, "wave and secret gains")
    check(policy.door_label("normal", false) == "+5s" and policy.door_label("elite", false) == "+10s"
        and policy.door_label("normal", true) == "" and policy.door_label("guild_hall", false) == "II"
        and policy.door_label("shrine", false) == "1/2" and policy.door_label("treasure", false) == "",
        "door labels: no door cost, only what the room does to the clock")
    check(Collapse.format(195.0) == "3:15" and Collapse.format(0.2) == "0:01"
        and Collapse.format(0.0) == "0:00" and Collapse.format(59.5) == "1:00"
        and Collapse.format(-3.0) == "0:00", "m:ss rounds up and never goes negative")
    check(policy.band(61.0) == "normal" and policy.band(60.0) == "amber" and policy.band(30.0) == "red",
        "colour bands: amber <= 60 s, red <= 30 s")
    check(policy.crossed_low(30.2, 29.9) == [30.0] and policy.crossed_low(31.0, 5.0) == [30.0, 10.0]
        and policy.crossed_low(29.0, 28.0).is_empty(), "low-time thresholds fire once on the way down")
    # Start time formula (COLLAPSE_SYSTEM §4) by hand for seed 424242 floor 1:
    # route 3 normal + boss + exit, 11 visible rooms.
    var floor_one: Dictionary = Generator.generate(SEED, 11)
    var expected: float = 3.0 * (18.0 + 4.0) + (45.0 + 4.0) + (0.0 + 4.0)
    var raw: float = 1.08 * expected + 0.0 + 0.0 * 11.0
    check(is_equal_approx(policy.start_seconds(floor_one, 1), ceilf(raw / 5.0) * 5.0)
        and policy.start_seconds(floor_one, 1) == 130.0, "start seconds formula (%s)" % policy.start_seconds(floor_one, 1))
    check(policy.start_seconds({}, 1) == 0.0, "empty floor: slack only (0 since PR 8)")
    for kind in ["treasure", "elite", "trap", "shrine", "challenge"]:
        check(policy.route_weight(kind) > 0, "route weight for " + kind)
    check(policy.route_weight("elite") == 3 and policy.route_weight("trap") == 1
        and policy.route_weight("guild_hall") == 0, "route weights keep the PR 4 tick costs")

    # Grace rules (pure).
    var grace_cfg: Dictionary = Collapse.grace_config(cfg["collapse"])
    var state: Dictionary = Collapse.grace_initial()
    check(Collapse.grace_on_zero(state, grace_cfg) == "grace" and float(state["duration"]) == 10.0,
        "first zero: 10 s grace")
    Collapse.grace_finish(state, "stabilised")
    check(Collapse.grace_on_zero(state, grace_cfg) == "grace" and float(state["duration"]) == 5.0,
        "second zero: 5 s grace")
    Collapse.grace_finish(state, "stabilised")
    check(Collapse.grace_on_zero(state, grace_cfg) == "collapse", "third zero collapses")
    check(int(Collapse.grace_wave(9.0, grace_cfg)["markers"]) == 1
        and int(Collapse.grace_wave(5.0, grace_cfg)["markers"]) == 2
        and int(Collapse.grace_wave(1.0, grace_cfg)["markers"]) == 3, "wave table bands")

    # Hazards: telegraph -> one hit per activation -> expire.
    var list: Array[Dictionary] = [Hazards.make("test", Vector2(100, 100), 10.0, 0.5, 2, 0.3,
        "hazard:test")]
    var player := {"pos": Vector2(104, 100), "radius": 5.5, "invulnerable": false}
    var hits: Array = []
    for _i in range(29):
        hits.append_array(Hazards.step(list, STEP, player))
    check(hits.is_empty() and not Hazards.is_active(list[0]), "no damage during the telegraph")
    var total := 0
    for _i in range(40):
        for hit in Hazards.step(list, STEP, player):
            total += int(hit["damage"])
    check(total == 2, "exactly one hit per activation (got %d damage)" % total)
    check(list.is_empty(), "hazard expires after its duration")
    var dodge: Array[Dictionary] = [Hazards.make("test", Vector2(100, 100), 10.0, 0.1, 2, 0.2,
        "hazard:test")]
    var dodged := 0
    for _i in range(30):
        dodged += Hazards.step(dodge, STEP, {"pos": Vector2(100, 100), "radius": 5.5,
            "invulnerable": true}).size()
    check(dodged == 0 and dodge.is_empty(), "i-frames avoid the hit")
    var outside: Array[Dictionary] = [Hazards.make("test", Vector2(10, 10), 8.0, 0.0, 2, 0.2, "x")]
    check(Hazards.step(outside, STEP, player).is_empty(), "no hit outside the circle")
    var puddle: Array[Dictionary] = [Hazards.make("puddle", Vector2(100, 100), 10.0, 0.0, 1, 1.0,
        "enemy:zoner", {"interval": 0.5})]
    var ticks_hits := 0
    for _i in range(70):
        ticks_hits += Hazards.step(puddle, STEP, player).size()
    check(ticks_hits == 2, "interval hazards re-activate (got %d hits)" % ticks_hits)
    var shared: Dictionary = Hazards.normalize({"pos": Vector2(1, 1), "radius": 4.0,
        "telegraph_remaining": 0.3, "damage": 1, "duration": 0.5, "source": "enemy:zoner"})
    check(shared["kind"] == "generic" and float(shared["telegraph"]) == 0.3,
        "2C-shaped entries without kind normalise")
    var foe := {"instance_id": "1_0", "pos": Vector2(100, 100), "radius": 6.0, "hp": 5}
    var both: Array[Dictionary] = [Hazards.make("debris", Vector2(100, 100), 14.0, 0.0, 2, 0.1,
        "hazard:debris", {"hits_enemies": true})]
    var targets: Array = []
    for hit in Hazards.step(both, STEP, player, [foe]):
        targets.append(hit["target"] is String)
    check(targets == [true, false], "debris hits the crawler and enemies once each")


func _test_budgets() -> void:
    var cfg: Dictionary = Generator.default_config()
    var policy = Collapse.new(cfg["collapse"])
    var floor_one: Dictionary = Generator.generate(SEED, 11)
    check(Collapse.budget_for(floor_one, 11, policy) == 13, "route budget floor 1 seed 424242 = 13")
    check(Collapse.mandatory_route_cost(floor_one, policy) == 10, "route weight 10")
    check(int(floor_one["route_budget"]) == 13 and int(floor_one["mandatory_route_cost"]) == 10
        and not floor_one.has("budget"), "floor dict records the route budget (no tick budget)")
    check(Generator.visible_count(floor_one) == 11 and floor_one["rooms"].size() == 12,
        "the secret room is not part of the visible count or the budget")
    for depth in range(1, 7):
        var count: int = RunRules.room_count(depth, cfg)
        var seed_value: int = SEED if depth == 1 else int((SEED + (depth - 1) * 1000003) % 2147483647)
        var floor: Dictionary = Generator.generate(seed_value, count, {"depth": depth})
        var budget: int = Collapse.budget_for(floor, count, policy)
        check(budget == DOCUMENTED_BUDGETS[depth - 1], "depth %d budget %d == %d" % [
            depth, budget, DOCUMENTED_BUDGETS[depth - 1]])
        check(budget == RunRules.route_budget(floor, policy, cfg), "agrees with RunRules depth %d" % depth)
        check(policy.start_seconds(floor, depth) == DOCUMENTED_START_SECONDS[depth - 1],
            "depth %d starts with %s s (documented %s)" % [depth, policy.start_seconds(floor, depth),
            DOCUMENTED_START_SECONDS[depth - 1]])
    # §9.6 sweep: budgets readable, route costs stable around the depth median,
    # start times grow with depth and stay under the cap.
    var previous_median := 0.0
    for depth in range(1, 7):
        var count: int = RunRules.room_count(depth, cfg)
        var routes: Array[int] = []
        var starts: Array[float] = []
        for i in range(60):
            var floor: Dictionary = Generator.generate(9000 + i * 13, count, {"depth": depth})
            routes.append(int(floor["mandatory_route_cost"]))
            starts.append(policy.start_seconds(floor, depth))
            check(int(floor["route_budget"]) <= 70, "budget <= 70")
            check(int(floor["route_budget"]) - int(floor["mandatory_route_cost"]) >= 3, "slack >= 3")
            check(Collapse.mandatory_route_cost(floor, policy)
                == int(Collapse.mandatory_route(floor, policy)["cost"]),
                "route rooms query agrees with RunRules")
        routes.sort()
        starts.sort()
        var median: float = float(routes[routes.size() / 2])
        check(float(routes[0]) >= median * 0.6 and float(routes[-1]) <= median * 1.4,
            "depth %d route cost within +/-40%% of median %d" % [depth, int(median)])
        var start_median: float = starts[starts.size() / 2]
        check(start_median > previous_median and starts[-1] <= 600.0,
            "depth %d median start %s s grows with depth" % [depth, start_median])
        previous_median = start_median


func _test_feasibility() -> void:
    var cfg: Dictionary = Generator.default_config()
    var floor: Dictionary = Generator.generate(SEED, 11)
    check(bool(floor["feasibility"]["ok"]) and int(floor["feasibility"]["attempt"]) == 0
        and int(floor["generation_seed"]) == SEED, "seed 424242 is feasible on attempt 0")
    # A fixed budget that cannot cover the route: every attempt fails, the
    # result falls back to attempt 0 and says so (push_error in the log).
    var starved: Dictionary = Generator.generate(SEED, 11, {"budget": 9})
    check(not bool(starved["feasibility"]["ok"]) and int(starved["feasibility"]["attempts"]) == 20
        and int(starved["generation_seed"]) == SEED
        and Array(starved["feasibility"]["checks"]["failed"]).has("slack"),
        "unaffordable route: 20 attempts, fallback to attempt 0, failure recorded")
    check(Generator.signature(starved["rooms"]) == Generator.signature(floor["rooms"]),
        "fallback is the attempt-0 layout")
    # A tight guild rule makes some seeds re-roll; the re-roll is deterministic.
    var tight: Dictionary = cfg.duplicate(true)
    tight["collapse"]["budget"]["guild_max_ratio"] = 0.2
    var found := false
    for i in range(200):
        var seed_value: int = 3000 + i
        var rolled: Dictionary = Generator.generate(seed_value, 11, {"config": tight})
        var attempt: int = int(rolled["feasibility"]["attempt"])
        if attempt == 0 or not bool(rolled["feasibility"]["ok"]):
            continue
        found = true
        check(int(rolled["generation_seed"]) == seed_value + attempt * 104729
            and int(rolled["seed"]) == seed_value, "re-roll uses seed + k x 104729")
        var again: Dictionary = Generator.generate(seed_value, 11, {"config": tight})
        check(Generator.signature(again["rooms"]) == Generator.signature(rolled["rooms"]),
            "re-rolled floor is deterministic")
        break
    check(found, "a seed that needs a feasibility re-roll exists")


## Enters the first unvisited neighbour of `kind` and returns its id (-1).
func _enter_kind(game, rs: Node, kind: String) -> int:
    var direction: String = _direction_to(rs, kind)
    if direction == "":
        return -1
    game._enter_neighbor(direction)
    return rs.current_room_id


func _test_live_clock(game, rs: Node, events: Node) -> void:
    game.start_run(SEED)
    check(rs.clock == DOCUMENTED_START_SECONDS[0] and rs.floor_budget == DOCUMENTED_START_SECONDS[0],
        "floor 1 starts with 130 s (got %s)" % rs.clock)
    # The start room pauses the clock.
    _steps(game, 60)
    check(rs.clock == DOCUMENTED_START_SECONDS[0] and rs.clock_rate == 0.0,
        "start room: paused (rate %s)" % rs.clock_rate)
    # Doors cost nothing.
    var before: float = rs.clock
    clock_changed.clear()
    var room_id: int = _enter_kind(game, rs, "normal")
    check(room_id >= 0 and rs.clock == before and clock_changed.is_empty(), "a door costs no time")
    check(Dictionary(rs.clock_ledger.back() if not rs.clock_ledger.is_empty() else {}).get("source", "")
        != "transition", "no transition ledger entries")
    # One second of RUNNING frames drains one second.
    _steps(game, 60)
    check(absf((before - rs.clock) - 1.0) < 0.02 and rs.clock_rate == 1.0,
        "60 frames drain 1 s (drained %.3f)" % (before - rs.clock))
    check(absf(float(rs.telemetry["time_spent"]) - (before - rs.clock)) < 0.001,
        "the drain counts as time_spent")
    # Every modal state freezes it.
    var frozen: float = rs.clock
    game._input(_key(KEY_ESCAPE))
    check(game.state == game.State.PAUSED, "pause opens")
    for _i in range(90):
        game._physics_process(STEP)
    check(rs.clock == frozen, "pause freezes the clock")
    game._input(_key(KEY_ESCAPE))
    game._input(_key(KEY_M))
    check(game.state == game.State.MAP, "map opens")
    for _i in range(90):
        game._physics_process(STEP)
    check(rs.clock == frozen, "the floor map freezes the clock")
    game._input(_key(KEY_M))
    game.services.dialog.open("TEST", "Frozen?", [{"id": "leave", "label": "Leave"}])
    game._change_state(game.State.DIALOG)
    for _i in range(90):
        game._physics_process(STEP)
    check(rs.clock == frozen, "a choice dialog freezes the clock")
    game.services.dialog.close()
    game._change_state(game.State.RUNNING)
    rs.award_xp(300)
    check(game.state == game.State.LEVEL_UP, "level-up opens")
    for _i in range(90):
        game._physics_process(STEP)
    check(rs.clock == frozen, "level-up freezes the clock")
    game.character_menu.close_menu()
    game._change_state(game.State.RUNNING)
    _steps(game, 30)
    check(rs.clock < frozen, "the clock resumes when RUNNING again")
    # Guild hall (and its shop) pauses, a shrine halves the drain.
    var kind: String = String(rs.floor["rooms"][room_id]["kind"])
    rs.floor["rooms"][room_id]["kind"] = "guild_hall"
    var at_guild: float = rs.clock
    _steps(game, 60)
    check(rs.clock == at_guild and rs.clock_rate == 0.0, "guild hall pauses the clock")
    rs.floor["rooms"][room_id]["kind"] = "shrine"
    _steps(game, 60)
    check(absf((at_guild - rs.clock) - 0.5) < 0.02 and rs.clock_rate == 0.5, "shrine: half speed")
    rs.floor["rooms"][room_id]["kind"] = kind
    # Time bought back: room clear by kind, every wave but the last.
    var ledger_size: int = rs.clock_ledger.size()
    events.room_cleared.emit(room_id)
    var clear_gain := 0.0
    for entry in rs.clock_ledger.slice(ledger_size):
        if String(entry["source"]) == "room_clear":
            clear_gain += float(entry["amount"])
    check(is_equal_approx(clear_gain, 5.0), "a normal room clear buys 5 s (+%s)" % clear_gain)
    var gained: float = rs.clock
    gained = rs.clock
    events.wave_cleared.emit(room_id, 1, 3)
    check(is_equal_approx(rs.clock - gained, 1.0), "a non-final wave clear buys 1 s")
    gained = rs.clock
    events.wave_cleared.emit(room_id, 3, 3)
    check(rs.clock == gained, "the last wave is paid by the room clear")
    check(float(rs.telemetry["time_earned"]) >= 6.0, "gains count as time_earned")
    # Low-time events: once per threshold on the way down.
    clock_low.clear()
    rs.clock = 30.4
    _steps(game, 60)
    check(clock_low == [30.0], "clock_low(30) once (%s)" % [clock_low])
    rs.clock = 10.2
    _steps(game, 30)
    check(clock_low == [30.0, 10.0], "clock_low(10) at ten seconds (%s)" % [clock_low])
    check(not rs.grace_active() and game.state == game.State.RUNNING, "no grace above zero")


func _test_never_refuse_and_grace(game, rs: Node) -> void:
    game.start_run(SEED)
    grace_started.clear()
    grace_ended.clear()
    spawned.clear()
    run_ended.clear()
    # Seed 424242: start -S-> 1 -E-> 19 -S-> 3 are all unvisited normal rooms.
    check(rs.floor["rooms"][int(rs.floor["rooms"][0]["neighbors"]["S"])]["kind"] == "normal",
        "fixture route starts with a normal room")
    game._enter_neighbor("S")
    rs.clock = 0.25
    var frames := 0
    while not rs.grace_active() and frames < 40:
        _steps(game, 1)
        frames += 1
    check(absi(frames - 15) <= 1, "0.25 s drains in ~15 frames (%d)" % frames)
    check(rs.clock == 0.0 and grace_started == [10.0] and int(rs.grace["count"]) == 1,
        "grace_started(10) when the clock runs out")
    check(game.clock.doors_unlocked(), "doors unlocked during grace")
    check(game.state == game.State.RUNNING and run_ended.is_empty(), "the run goes on")

    # Entering a room during grace is free and the clock stays at zero.
    var free_dir: String = _direction_to(rs, "normal")
    var before_changes: int = clock_changed.size()
    game._enter_neighbor(free_dir)
    check(rs.clock == 0.0 and clock_changed.size() == before_changes, "grace entries cost nothing")

    # Waves: the first lands at once on the crawler; each batch matches the table.
    _steps(game, 120)
    var config: Dictionary = Collapse.grace_config(rs.config["collapse"])
    check(spawned.size() >= 2, "debris spawned during grace (%d)" % spawned.size())
    if not spawned.is_empty():
        check(spawned[0]["kind"] == "debris" and Vector2(spawned[0]["pos"]).distance_to(
            game.player.world_position) < 40.0, "first marker targets the crawler")
        check(int(spawned[0]["damage"]) == 2 and float(spawned[0]["radius"]) == 14.0
            and is_equal_approx(float(spawned[0]["telegraph"]), 0.8), "debris shape from config")
    for data in spawned:
        check(int(data["wave_markers"]) == int(Collapse.grace_wave(
            float(data["grace_remaining"]), config)["markers"]), "batch size matches the wave table")
    check(float(rs.grace["remaining"]) < 8.1 and float(rs.grace["remaining"]) > 7.9,
        "grace timer advanced 2 s (%s)" % rs.grace["remaining"])
    check(rs.clock == 0.0, "the clock does not drain during grace")

    # Time regained stabilises; the clock restarts from the gain.
    rs.add_time(20.0, "item:itm_test")
    check(grace_ended == [true] and not rs.grace_active() and rs.grace["outcome"] == "stabilised"
        and rs.clock == 20.0, "time regained: grace_ended(true), clock 20 s")
    # Second zero on the floor: 5 s, starting in the 2-marker band.
    spawned.clear()
    rs.add_time(-20.0, "hazard:drain_plate")
    check(rs.clock == 0.0 and grace_started == [10.0, 5.0], "second grace lasts 5 s")
    _steps(game, 5)
    check(not spawned.is_empty() and int(spawned[0]["wave_markers"]) == 2,
        "a 5 s grace starts in the 2-marker band")
    rs.add_time(1.0, "skill:skl_test")
    check(grace_ended == [true, true], "second grace stabilised")
    # Third zero: immediate collapse.
    rs.add_time(-1.0, "hazard:drain_plate")
    check(run_ended.size() == 1 and run_ended[0][0] == "collapsed"
        and game.state == game.State.SUMMARY, "third zero on a floor collapses at once")
    check(run_ended[0][1]["cause"] == "collapse on floor 1" and int(run_ended[0][1]["grace_triggered"]) == 2,
        "summary records the cause and two graces")


func _test_full_grace_waves(game, rs: Node) -> void:
    game.start_run(SEED)
    spawned.clear()
    run_ended.clear()
    grace_ended.clear()
    rs.add_time(-rs.clock, "hazard:test")
    check(rs.grace_active(), "add_time to zero starts grace too")
    var frames := 0
    while game.state == game.State.RUNNING and frames < 1000:
        _steps(game, 1)
        frames += 1
    var bands := {1: 0, 2: 0, 3: 0}
    var batches := {}
    for data in spawned:
        batches[float(data["grace_remaining"])] = int(data["wave_markers"])
    for remaining in batches.keys():
        bands[batches[remaining]] = int(bands.get(batches[remaining], 0)) + 1
    check(bands[1] >= 2 and bands[1] <= 3 and bands[2] >= 3 and bands[2] <= 4
        and bands[3] >= 5 and bands[3] <= 7, "wave counts per band: %s" % [bands])
    check(absi(frames - 600) <= 3, "grace lasts 10 s (%d frames)" % frames)
    check(run_ended.size() == 1 and run_ended[0][0] == "collapsed" and grace_ended == [false],
        "timer at zero: hard collapse, grace_ended(false)")
    check(rs.grace["outcome"] == "collapse", "outcome recorded")


func _test_exit_during_grace(game, rs: Node) -> void:
    game.start_run(SEED)
    grace_ended.clear()
    run_ended.clear()
    var boss_id: int = int(rs.floor["boss_id"])
    rs.boss_defeated = true
    rs.current_room_id = boss_id
    rs.visited[boss_id] = true
    game._load_room(boss_id)
    rs.add_time(-rs.clock, "hazard:test")
    check(rs.grace_active(), "grace before the exit")
    game._enter_neighbor(_direction_to(rs, "exit"))
    check(game.state == game.State.INTERMISSION and run_ended.is_empty(),
        "exit during grace clears the floor")
    check(grace_ended == [false] and rs.floor_history.back()["grace_outcome"] == "exit",
        "grace resolved as exit")

    # Last-second exit (no grace): the door is free, so half a second is enough.
    game.start_run(SEED)
    grace_started.clear()
    rs.boss_defeated = true
    rs.current_room_id = boss_id
    rs.visited[boss_id] = true
    game._load_room(boss_id)
    rs.clock = 0.5
    game._enter_neighbor(_direction_to(rs, "exit"))
    check(grace_started.is_empty() and game.state == game.State.INTERMISSION
        and is_equal_approx(float(rs.floor_history.back()["clock_left"]), 0.5),
        "exit with half a second left succeeds without grace")


func _test_freeze_and_elite(game, rs: Node, events: Node) -> void:
    game.start_run(SEED)
    rs.add_time(-rs.clock, "hazard:test")
    _steps(game, 10)
    var remaining: float = float(rs.grace["remaining"])
    var telegraphs: Array = []
    for hazard in game.combat.hazards:
        telegraphs.append(float(hazard["telegraph_remaining"]))
    game._input(_key(KEY_ESCAPE))
    check(game.state == game.State.PAUSED, "pause opens during grace")
    for _i in range(60):
        game._physics_process(STEP)
    var frozen: Array = []
    for hazard in game.combat.hazards:
        frozen.append(float(hazard["telegraph_remaining"]))
    check(float(rs.grace["remaining"]) == remaining and frozen == telegraphs,
        "pause freezes the grace timer and hazards")
    game._input(_key(KEY_ESCAPE))
    check(game.state == game.State.RUNNING, "resume")
    game._input(_key(KEY_M))
    check(game.state == game.State.MAP, "map opens during grace")
    for _i in range(60):
        game._physics_process(STEP)
    check(float(rs.grace["remaining"]) == remaining, "map freezes the grace timer")
    game._input(_key(KEY_M))
    _steps(game, 1)
    check(float(rs.grace["remaining"]) < remaining, "timer resumes after the map closes")

    # Elite clear: +10 s on room_cleared, which also stabilises grace.
    var elite_id: int = int(rs.floor["rooms"].size() - 1)
    var kind: String = String(rs.floor["rooms"][elite_id]["kind"])
    rs.floor["rooms"][elite_id]["kind"] = "elite"
    var before_ended: int = grace_ended.size()
    events.room_cleared.emit(elite_id)
    check(rs.clock >= 10.0 and not rs.grace_active() and grace_ended.size() == before_ended + 1,
        "elite clear buys 10 s and stabilises (clock %s)" % rs.clock)
    rs.floor["rooms"][elite_id]["kind"] = kind


## PR 8 (COLLAPSE_SYSTEM §4.2): clears, waves, secrets, ratings and perk
## triggers buy at most earned_cap.ratio x the start per floor; the boss kill,
## shrines, used items and gains during grace are never capped.
func _test_earned_cap(game, rs: Node) -> void:
    game.start_run(SEED)
    var ratio: float = float(rs.config["collapse"]["clock"]["earned_cap"]["ratio"])
    var cap: float = ratio * rs.floor_budget
    check(is_equal_approx(rs.earned_cap_left(), cap), "a fresh floor can earn %.0f s" % cap)
    var start: float = rs.clock
    var got: float = rs.add_time(cap - 1.0, "room_clear")
    check(is_equal_approx(got, cap - 1.0), "gains below the cap pass in full")
    check(is_equal_approx(rs.add_time(5.0, "ratings"), 1.0), "the cap clips the gain that crosses it")
    check(rs.add_time(3.0, "perk:itm_sponsor_stopwatch") == 0.0 and rs.add_time(2.0, "wave_clear") == 0.0,
        "perk triggers and waves are capped too")
    check(is_equal_approx(float(rs.floor_stats()["time_capped"]), 9.0), "refused seconds are counted (9 s)")
    check(rs.add_time(10.0, "shrine") == 10.0 and rs.add_time(4.0, "item:itm_tick_shard") == 4.0
        and rs.add_time(6.0, "boss_down") == 6.0, "shrines, used items and the boss kill are never capped")
    check(is_equal_approx(rs.clock, start + cap + 20.0), "the clock holds exactly the allowed gains")
    rs.grace["active"] = true
    check(rs._capped_gain(5.0, "room_clear") == 5.0, "a clear during grace is never capped")
    rs.grace["active"] = false
    rs.reset_for_floor(2, 140.0)
    check(is_equal_approx(rs.earned_cap_left(), ratio * 140.0) and float(rs.floor_stats()["time_capped"]) == 0.0,
        "the cap resets with the floor")
