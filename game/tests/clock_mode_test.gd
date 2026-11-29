extends SceneTree
## Floor clock modes (playtest feedback after v0.2.0, COLLAPSE_SYSTEM §14):
## the `clock_mode` setting (validated, persisted), the pure per-room rules
## (move cost, revisit rate, free exit, the starting-time formula, door
## labels), the live per-room clock on the Game (no drain over time, each door
## move costs time through the ledger, low-time events on a move, grace on
## zero, free moves during grace, gains still apply, the mode fixed at run
## start and recorded in the summary and report) and the real-time clock left
## unchanged. Also the announcer's per-mode lines.
## Run: godot --headless --path game --script res://tests/clock_mode_test.gd
## Pure modules (no autoload references) are preloaded; Game is load()ed.
const Collapse = preload("res://scripts/collapse_policy.gd")
const Settings = preload("res://scripts/core/settings.gd")
const Generator = preload("res://scripts/floor_generator.gd")
const FloorMap = preload("res://scripts/ui/floor_map.gd")
const Lines = preload("res://scripts/core/announcer_lines.gd")
const Brain = preload("res://scripts/core/announcer_brain.gd")
const SEED := 424242
const STEP := 1.0 / 60.0
const SCRATCH := "user://clock_mode_test.cfg"
## COLLAPSE_SYSTEM §14: per-room starting seconds of seed 424242, floor 1
## (route 3 normal + boss + exit = 40 s; 5 rooms off the route x 10 s x 1.0 x 2
## = 100 s; + 10 s slack).
const DOCUMENTED_PER_ROOM_START := 150.0
## COLLAPSE_SYSTEM §4: the real-time start of the same floor (unchanged).
const DOCUMENTED_REALTIME_START := 130.0
var failures := 0
var clock_changed: Array = []
var clock_low: Array = []
var grace_started: Array = []


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL CLOCK MODE: " + detail)


func _run() -> void:
    var events: Node = get_root().get_node("Events")
    var rs: Node = get_root().get_node("RunState")
    events.clock_changed.connect(func(b, a, r): clock_changed.append([b, a, r]))
    events.clock_low.connect(func(t): clock_low.append(t))
    events.grace_started.connect(func(s): grace_started.append(s))
    _test_setting()
    _test_policy()
    _test_data_knobs()
    _test_start_formula()
    _test_announcer_lines()
    var game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    _test_realtime_unchanged(game, rs)
    _test_per_room_moves(game, rs)
    _test_per_room_grace(game, rs)
    _test_per_room_exit(game, rs)
    _test_mode_fixed_per_run(game, rs)
    game.queue_free()
    if failures == 0:
        print("PASS: clock modes (setting, per-room move costs, revisits, free exit, start formula, no drain, grace, real time unchanged)")
    quit(1 if failures > 0 else 0)


## Physics steps with i-frames held, so nothing kills the crawler.
func _steps(game, count: int) -> void:
    for _i in range(count):
        if game.state != game.State.RUNNING:
            return
        game.player.invulnerability = 1.0
        game._physics_process(STEP)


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


## The first door to an unvisited room that is not the boss, the exit or a
## secret room ("" if none).
func _direction_to_new(rs: Node) -> String:
    var rooms: Array = rs.floor["rooms"]
    var here: Dictionary = rooms[rs.current_room_id]
    for direction in ["N", "E", "S", "W"]:
        if here["neighbors"].has(direction):
            var id: int = int(here["neighbors"][direction])
            if not rs.visited.has(id) and not ["boss", "exit", "secret"].has(String(rooms[id]["kind"])):
                return direction
    return ""


## The door of the current room that leads to room `id` ("" if none).
func _direction_of(rs: Node, id: int) -> String:
    var here: Dictionary = rs.floor["rooms"][rs.current_room_id]
    for direction in here["neighbors"]:
        if int(here["neighbors"][direction]) == id:
            return String(direction)
    return ""


## Empties the current room of hostiles (no kill, so no clear and no time
## gained; wave_total 0 so no wave counts as cleared) so the door lock never
## seals it while frames run.
func _quiet_room(rs: Node) -> void:
    var state: Dictionary = rs.current_room()
    state["enemies"] = []
    state["waves"] = []
    state["incoming"] = []
    state["wave_total"] = 0


func _last_reason(rs: Node) -> String:
    return String(rs.clock_ledger.back()["reason"]) if not rs.clock_ledger.is_empty() else ""


func _test_setting() -> void:
    if FileAccess.file_exists(SCRATCH):
        DirAccess.remove_absolute(SCRATCH)
    var settings = Settings.new(SCRATCH)
    check(settings.clock_mode == "realtime", "the default clock mode is realtime")
    check(Settings.KEYS.has("clock_mode") and Settings.CLOCK_MODES == Collapse.MODES,
        "clock_mode is a setting key; its values are the policy's modes")
    check(settings.set_value("clock_mode", "per_room") and settings.clock_mode == "per_room",
        "per_room is accepted")
    check(not settings.set_value("clock_mode", "turbo") and settings.clock_mode == "per_room",
        "an unknown mode is refused and the old value kept")
    check(not settings.set_value("clock_mode", 1) and settings.clock_mode == "per_room",
        "a non-string mode is refused")
    check(settings.save_settings(), "settings save")
    var loaded = Settings.new(SCRATCH)
    check(loaded.load_settings() and loaded.clock_mode == "per_room", "clock_mode round-trips")
    check(loaded.to_dict()["clock_mode"] == "per_room", "to_dict carries clock_mode")
    # A hand-edited file with a bad value falls back to the default.
    var file := ConfigFile.new()
    file.load(SCRATCH)
    file.set_value(Settings.SECTION, "clock_mode", "sideways")
    file.save(SCRATCH)
    var fallback = Settings.new(SCRATCH)
    fallback.load_settings()
    check(fallback.clock_mode == "realtime", "an invalid saved mode loads as realtime")
    DirAccess.remove_absolute(SCRATCH)
    var screen = load("res://scripts/ui/settings_screen.gd")
    check(screen.clock_mode_hint("realtime") == "Drains while you play."
        and screen.clock_mode_hint("per_room") == "Only door moves cost time.", "one hint per mode")
    check(screen.clock_mode_hint("per_room", "realtime").ends_with("From the next run.")
        and not screen.clock_mode_hint("per_room", "per_room").contains("next run"),
        "mid-run, a different mode says it applies from the next run")


func _test_policy() -> void:
    var collapse: Dictionary = Generator.default_config()["collapse"]
    var realtime = Collapse.new(collapse)
    var per_room = Collapse.new(collapse, "per_room")
    check(realtime.mode == "realtime" and realtime.drains() and not realtime.per_room(),
        "the default policy is real time")
    check(per_room.per_room() and not per_room.drains(), "per_room policy")
    check(Collapse.normalize_mode("per_room") == "per_room" and Collapse.normalize_mode("x") == "realtime"
        and Collapse.normalize_mode(null) == "realtime", "normalize_mode falls back to realtime")
    check(Collapse.new(collapse, "bogus").mode == "realtime", "an unknown mode builds a real-time policy")
    # Move costs: transit_seconds, the exit free, revisits at revisit_ratio.
    check(per_room.move_cost("normal") == 10.0 and per_room.move_cost("elite") == 10.0
        and per_room.move_cost("boss") == 10.0, "a move costs transit_seconds (10 s)")
    check(per_room.move_cost("exit") == 0.0 and per_room.move_cost("exit", true) == 0.0,
        "moving into the exit costs 0")
    check(per_room.move_cost("normal", true) == 10.0, "a revisit costs revisit_ratio (1.0) x the cost")
    check(realtime.move_cost("normal") == 0.0, "real time: doors cost nothing")
    var custom: Dictionary = collapse.duplicate(true)
    custom["clock"]["per_room"] = {"transit_seconds": 8, "revisit_ratio": 0.5,
        "by_kind": {"guild_hall": 4}}
    var tuned = Collapse.new(custom, "per_room")
    check(tuned.move_cost("normal") == 8.0 and tuned.move_cost("normal", true) == 4.0,
        "revisit_ratio 0.5 halves the cost of a visited room")
    check(tuned.move_cost("guild_hall") == 4.0 and tuned.move_cost("exit") == 0.0,
        "by_kind overrides the cost per kind and keeps the default exit entry")
    check(float(tuned.per_room_config()["explore_ratio"]) == 1.0, "missing keys keep their defaults")
    # Door labels: cost first, then the clear bonus of a fight ahead.
    check(per_room.door_label("normal", false) == "-10s +5s" and per_room.door_label("elite", false) == "-10s +10s",
        "per-room door label: cost and clear bonus")
    check(per_room.door_label("normal", true, true) == "-10s" and per_room.door_label("treasure", false) == "-10s",
        "a cleared or fightless room shows only the cost")
    check(per_room.door_label("guild_hall", false) == "-10s" and per_room.door_label("shrine", false) == "-10s",
        "room rates do not apply in the per-room mode")
    check(per_room.door_label("exit", false) == "" and per_room.door_label("normal", false, false, true) == "+5s",
        "the exit and moves during grace show no cost")
    check(realtime.door_label("normal", false) == "+5s" and realtime.door_label("guild_hall", false) == "II"
        and realtime.door_label("shrine", false, true) == "1/2", "real-time door labels unchanged")


## Every per-room knob is in prototype_rules.json with a `_doc_<key>` line,
## so it can be tuned from data (untuned, set by playtesting).
func _test_data_knobs() -> void:
    var rules = JSON.parse_string(FileAccess.get_file_as_string("res://data/prototype_rules.json"))
    var data: Dictionary = rules["collapse"]["clock"].get("per_room", {}) if rules is Dictionary else {}
    check(data.has("_doc"), "collapse.clock.per_room has a _doc line")
    for key in Collapse.CLOCK_DEFAULTS["per_room"]:
        check(data.has(key) and data.has("_doc_" + String(key)),
            "collapse.clock.per_room.%s is in the data with a _doc_%s line" % [key, key])


func _test_start_formula() -> void:
    var collapse: Dictionary = Generator.default_config()["collapse"]
    # A hand-built floor: start 0 -> 1 -> 2 -> boss 3 -> exit 4 on the route,
    # a treasure and an elite room off it and a hidden secret room.
    var floor := {"start_id": 0, "boss_id": 3, "exit_id": 4, "mandatory_route": [0, 1, 2, 3, 4], "rooms": [
        {"id": 0, "kind": "start"}, {"id": 1, "kind": "normal"}, {"id": 2, "kind": "normal"},
        {"id": 3, "kind": "boss"}, {"id": 4, "kind": "exit"}, {"id": 5, "kind": "treasure"},
        {"id": 6, "kind": "elite"}, {"id": 7, "kind": "secret"}]}
    var policy = Collapse.new(collapse, "per_room")
    # route 10 + 10 + 10 + 0 = 30; off route (treasure, elite) 20 x 1.0 x 2 = 40; slack 10.
    check(policy.per_room_start_seconds(floor) == 80.0, "start = route + explore + slack (got %s)"
        % policy.per_room_start_seconds(floor))
    check(policy.start_seconds(floor, 4) == 80.0, "start_seconds dispatches on the mode; depth does not matter")
    var custom: Dictionary = collapse.duplicate(true)
    custom["clock"]["per_room"] = {"explore_ratio": 0.5, "backtrack_factor": 2, "slack_seconds": 3,
        "round_to": 5}
    # 30 + 0.5 x 2 x 20 + 3 = 53 -> rounded up to 55.
    check(Collapse.new(custom, "per_room").per_room_start_seconds(floor) == 55.0,
        "explore_ratio, backtrack_factor, slack and round_to")
    custom["clock"]["per_room"]["max_start_seconds"] = 40
    check(Collapse.new(custom, "per_room").per_room_start_seconds(floor) == 40.0, "max_start_seconds caps it")
    check(Collapse.new(collapse).start_seconds(floor, 1) != 80.0, "the real-time start keeps its own formula")


func _test_announcer_lines() -> void:
    var data := {"schema_version": 1, "settings": {}, "lines": {"idle": [
        {"text": "both", "weight": 1.0, "priority": 1, "cooldown_seconds": 0, "once_per_run": false,
            "category": "taunt"},
        {"text": "realtime", "weight": 1.0, "priority": 1, "cooldown_seconds": 0, "once_per_run": false,
            "category": "taunt", "clock_mode": "realtime"},
        {"text": "per room", "weight": 1.0, "priority": 1, "cooldown_seconds": 0, "once_per_run": false,
            "category": "taunt", "clock_mode": "per_room"}]}}
    var brain = Brain.new(data)
    brain.reset_run(7)
    var seen := {"realtime": {}, "per_room": {}}
    for i in range(60):
        for mode in ["realtime", "per_room"]:
            seen[mode][String(brain.pick("idle", {"clock_mode": mode}, float(i)).get("text", ""))] = true
    check(seen["realtime"].has("realtime") and not seen["realtime"].has("per room"),
        "real-time runs never pick per-room lines")
    check(seen["per_room"].has("per room") and not seen["per_room"].has("realtime"),
        "per-room runs never pick real-time lines")
    check(seen["per_room"].has("both") and seen["realtime"].has("both"), "untagged lines play in both")
    var bad: Dictionary = data.duplicate(true)
    bad["lines"]["idle"][0]["clock_mode"] = "sometimes"
    var problems: Array = Lines._validate_line("idle", 0, bad["lines"]["idle"][0], {})
    check(problems.size() == 1 and String(problems[0]).contains("clock_mode"), "clock_mode values are validated")
    # The shipped lines about a running clock are tagged real time.
    var shipped: Dictionary = Lines.load_data()
    for line in shipped["lines"]["idle"]:
        if String(line["text"]).contains("clock runs whether you do"):
            check(String(line.get("clock_mode", "")) == "realtime", "the idle 'clock runs' line is real time only")


func _test_realtime_unchanged(game, rs: Node) -> void:
    game.start_run(SEED, "realtime")
    check(rs.clock_mode == "realtime" and not game.rules.per_room(), "realtime run")
    check(rs.clock == DOCUMENTED_REALTIME_START, "real-time floor 1 still starts at 130 s (got %s)" % rs.clock)
    clock_changed.clear()
    var before: float = rs.clock
    game._enter_neighbor(_direction_to(rs, "normal"))
    check(rs.clock == before and clock_changed.is_empty() and rs.transit_seconds() == 0.0,
        "real time: a door costs nothing")
    _quiet_room(rs)
    _steps(game, 60)
    check(absf((before - rs.clock) - 1.0) < 0.02 and rs.clock_rate == 1.0, "real time: 60 frames drain 1 s")
    check(String(rs.summary()["clock_mode"]) == "realtime" and String(rs.floor_stats()["clock_mode"]) == "realtime",
        "summary and floor record name the real-time mode")
    # The default run reads the setting (realtime unless changed).
    game.start_run(SEED)
    check(rs.clock_mode == String(game.settings.clock_mode), "start_run(seed) takes the setting's mode")


func _test_per_room_moves(game, rs: Node) -> void:
    game.start_run(SEED, "per_room")
    check(rs.clock_mode == "per_room" and game.rules.per_room(), "per_room run")
    check(rs.clock == DOCUMENTED_PER_ROOM_START and rs.floor_budget == DOCUMENTED_PER_ROOM_START,
        "per-room floor 1 of seed 424242 starts at 150 s (got %s)" % rs.clock)
    # The same formula, computed here from the floor itself.
    var rooms: Array = rs.floor["rooms"]
    var route: Array = rs.floor["mandatory_route"]
    var expected := 0.0
    for id in route:
        if int(id) != int(rs.floor["start_id"]):
            expected += 0.0 if String(rooms[int(id)]["kind"]) == "exit" else 10.0
    for room in rooms:
        if not route.has(int(room["id"])) and String(room["kind"]) != "secret":
            expected += 10.0 * 1.0 * 2.0
    expected = ceilf((expected + 10.0) / 5.0) * 5.0
    check(rs.floor_budget == expected, "start = route moves + explore allowance + slack (%s vs %s)"
        % [rs.floor_budget, expected])
    # No drain in the start room or anywhere else.
    _steps(game, 120)
    check(rs.clock == DOCUMENTED_PER_ROOM_START and rs.clock_rate == 0.0, "per room: no drain in the start room")
    # A move costs 10 s through the ledger and clock_changed.
    var start_id: int = rs.current_room_id
    clock_changed.clear()
    game._enter_neighbor(_direction_to(rs, "normal"))
    var room_id: int = rs.current_room_id
    check(room_id != start_id and rs.clock == DOCUMENTED_PER_ROOM_START - 10.0, "a move costs 10 s (clock %s)" % rs.clock)
    check(_last_reason(rs) == "transition" and is_equal_approx(float(rs.clock_ledger.back()["amount"]), -10.0),
        "the move is a ledger entry with reason transition")
    check(clock_changed.size() == 1 and String(clock_changed[0][2]) == "transition", "clock_changed(transition)")
    check(is_equal_approx(float(rs.telemetry["time_spent"]), 10.0) and rs.transit_seconds() == 10.0,
        "the move counts as time_spent and transit time")
    check(not game.combat.fx.numbers.is_empty() and String(game.combat.fx.numbers.back()["text"]) == "-10s"
        or not game.combat.fx.show_numbers, "a -10s pop over the crawler")
    # Time passing in a room costs nothing.
    _quiet_room(rs)
    var held: float = rs.clock
    _steps(game, 180)
    check(rs.clock == held and rs.clock_rate == 0.0, "per room: 3 s in a room drain nothing")
    # Revisit: back to the start room at revisit_ratio x the cost.
    game._enter_neighbor(_direction_of(rs, start_id))
    check(rs.current_room_id == start_id and rs.clock == held - 10.0, "a revisit costs 1.0 x 10 s")
    game.rules.per_room_rules["revisit_ratio"] = 0.5
    var at_start: float = rs.clock
    game._enter_neighbor(_direction_of(rs, room_id))
    check(rs.clock == at_start - 5.0, "with revisit_ratio 0.5 a revisit costs 5 s (clock %s)" % rs.clock)
    game.rules.per_room_rules["revisit_ratio"] = 1.0
    # Gains still apply.
    var before_gain: float = rs.clock
    get_root().get_node("Events").room_cleared.emit(room_id)
    check(is_equal_approx(rs.clock - before_gain, 5.0), "a room clear still buys 5 s")
    # Low-time events fire on a move that crosses a threshold.
    clock_low.clear()
    rs.clock = 35.0
    game._enter_neighbor(_direction_to_new(rs))
    check(rs.clock == 25.0 and clock_low == [30.0], "a move from 35 s to 25 s fires clock_low(30) (%s)" % [clock_low])
    # The floor map labels the doors with their cost.
    var model: Dictionary = FloorMap.build_model(rs.floor, rs.visited, rs.current_room_id, rs.clock,
        game.rules, rs.room_states, false)
    var costed := false
    for edge in model["edges"]:
        if String(edge["label"]).begins_with("-10s"):
            costed = true
    check(costed and bool(model["per_room"]), "floor map door labels show the move cost")
    var hud = load("res://scripts/ui/hud.gd")
    check(hud.clock_label(0.0, 10.0) == "DOOR -10s" and hud.clock_label(0.0) == "PAUSED"
        and hud.clock_label(1.0) == "COLLAPSE", "HUD label: the door cost per room, unchanged in real time")
    check(game.hud.door_cost() == 10.0, "HUD door cost from the run's rules")
    var summary: Dictionary = rs.summary()
    check(String(summary["clock_mode"]) == "per_room" and String(rs.floor_stats()["clock_mode"]) == "per_room",
        "summary and floor record name the per-room mode")
    var report: Dictionary = JSON.parse_string(load("res://scripts/ui/summary_screen.gd").report_text(summary, "test"))
    check(String(report.get("clock_mode", "")) == "per_room", "the run report names the mode")


func _test_per_room_grace(game, rs: Node) -> void:
    game.start_run(SEED, "per_room")
    grace_started.clear()
    clock_low.clear()
    rs.clock = 15.0
    game._enter_neighbor(_direction_to_new(rs))
    check(rs.clock == 5.0 and clock_low == [10.0] and grace_started.is_empty(),
        "15 s -> 5 s crosses the 10 s threshold (%s)" % [clock_low])
    var previous: int = rs.current_room_id
    game._enter_neighbor(_direction_to_new(rs))
    check(rs.clock == 0.0 and grace_started == [10.0] and rs.grace_active(),
        "a move that runs the clock out starts the 10 s grace")
    check(_last_reason(rs) == "transition" and is_equal_approx(float(rs.clock_ledger.back()["amount"]), -5.0),
        "the move is clamped at 0 (5 s paid)")
    check(game.move_cost("normal", false) == 0.0, "moves during grace cost nothing")
    var ledger_size: int = rs.clock_ledger.size()
    var here: int = rs.current_room_id
    game._enter_neighbor(_direction_of(rs, previous))
    check(rs.current_room_id == previous and rs.clock == 0.0 and rs.clock_ledger.size() == ledger_size,
        "a move during grace is free")
    # Grace still runs in real time in the per-room mode.
    _steps(game, 60)
    check(float(rs.grace["remaining"]) < 9.1 and float(rs.grace["remaining"]) > 8.9,
        "grace counts down in real time (%s left)" % rs.grace["remaining"])
    # A gain stabilises; the next move costs again.
    rs.add_time(12.0, "item:itm_test")
    check(not rs.grace_active() and rs.clock == 12.0, "a gain during grace stabilises the floor")
    game._enter_neighbor(_direction_of(rs, here))
    check(rs.current_room_id == here and rs.clock == 2.0, "after grace a move costs again (clock %s)" % rs.clock)


func _test_per_room_exit(game, rs: Node) -> void:
    game.start_run(SEED, "per_room")
    grace_started.clear()
    var boss_id: int = int(rs.floor["boss_id"])
    rs.boss_defeated = true
    rs.current_room_id = boss_id
    rs.visited[boss_id] = true
    game._load_room(boss_id)
    rs.clock = 3.0
    game._enter_neighbor(_direction_to(rs, "exit"))
    check(grace_started.is_empty() and game.state == game.State.INTERMISSION
        and is_equal_approx(float(rs.floor_history.back()["clock_left"]), 3.0),
        "moving into the exit costs 0: 3 s left is enough")
    # The next floor keeps the mode and sets its own per-room start.
    game.descend()
    check(rs.clock_mode == "per_room" and rs.depth == 2
        and rs.floor_budget == game.rules.per_room_start_seconds(rs.floor), "floor 2: same mode, its own start")


func _test_mode_fixed_per_run(game, rs: Node) -> void:
    var saved: String = game.settings.clock_mode
    game.settings.clock_mode = "realtime"
    game.start_run(SEED)
    check(rs.clock_mode == "realtime", "the run starts in the setting's mode")
    # Changing the setting mid-run does not change the run.
    game.settings.set_value("clock_mode", "per_room")
    var before: float = rs.clock
    game._enter_neighbor(_direction_to(rs, "normal"))
    check(rs.clock_mode == "realtime" and not game.rules.per_room() and rs.clock == before,
        "a mid-run change leaves the current run real time")
    game.start_run(SEED)
    check(rs.clock_mode == "per_room" and game.rules.per_room(), "the change applies at the next run start")
    game.settings.clock_mode = saved
