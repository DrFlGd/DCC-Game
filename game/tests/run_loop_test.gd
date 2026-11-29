extends SceneTree
## Wave 2A run loop on the live Game scene: TITLE -> start_run, multi-floor
## descent (exit -> intermission -> next floor with a fresh clock), exit with
## half a second left (doors are free, PR 5), victory on target_depth, SUMMARY after death / abandon,
## run-time accounting, pause -> settings, and the settings file roundtrip.
## Run: godot --headless --path game --script res://tests/run_loop_test.gd
## Game scripts reference autoloads, so they are load()ed at runtime; the pure
## modules below are safe to preload (see tests/run_all.sh).
const RunRules = preload("res://scripts/core/run_rules.gd")
const Generator = preload("res://scripts/floor_generator.gd")
const Collapse = preload("res://scripts/collapse_policy.gd")
const Settings = preload("res://scripts/core/settings.gd")
const SEED := 424242
const ROUNDTRIP_PATH := "user://settings_roundtrip_test.cfg"
var failures := 0
var seen: Dictionary = {}


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL RUNLOOP: " + detail)


func _key(keycode: Key) -> InputEventKey:
    var event := InputEventKey.new()
    event.keycode = keycode
    event.pressed = true
    return event


func _record(name: String, args: Array) -> void:
    if not seen.has(name):
        seen[name] = []
    seen[name].append(args)


## Marks the boss dead, stands in the boss room and walks into the exit.
func _take_exit(game, rs: Node, seconds: float = -1.0) -> void:
    var boss_id: int = int(rs.floor["boss_id"])
    var exit_id: int = int(rs.floor["exit_id"])
    rs.boss_defeated = true
    rs.current_room_id = boss_id
    rs.visited[boss_id] = true
    game._load_room(boss_id)
    if seconds >= 0.0:
        rs.clock = seconds
    for side in rs.floor["rooms"][boss_id]["neighbors"]:
        if int(rs.floor["rooms"][boss_id]["neighbors"][side]) == exit_id:
            game._enter_neighbor(side)
            return
    check(false, "boss room has a door to the exit")


func _kill_player(game, rs: Node) -> void:
    for _i in range(200):
        if rs.hp <= 0:
            break
        game.player.invulnerability = 0.0
        game.combat.hit_player(30, 6, 1, "rat_scavenger")


func _run() -> void:
    var events: Node = get_root().get_node("Events")
    var rs: Node = get_root().get_node("RunState")
    events.floor_cleared.connect(func(d): _record("floor_cleared", [d]))
    events.floor_started.connect(func(d, _f): _record("floor_started", [d]))
    events.run_ended.connect(func(o, s): _record("run_ended", [o, s]))
    events.settings_changed.connect(func(s): _record("settings_changed", [s]))
    _rules_checks(rs)
    _settings_roundtrip()

    var game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    var S = game.State

    # --- TITLE ------------------------------------------------------------
    check(game.state == S.TITLE and game.title_screen.is_open(), "boot shows the title screen")
    check(not game.hud.visible, "HUD hidden on the title screen")
    check(game.settings == Settings.shared() and game.settings.path == Settings.TEST_PATH,
        "Game uses the shared settings (test file under --script)")
    var runs_before: int = seen.get("run_ended", []).size()
    game._unhandled_input(_key(KEY_R))
    check(game.state == S.TITLE, "R does nothing on the title screen")
    check(not game.title_screen.submit_seed("not a seed") and game.state == S.TITLE,
        "invalid seed text is rejected")
    check(game.title_screen.parse_seed("0") == -1 and game.title_screen.parse_seed("99999999999") == -1
        and game.title_screen.parse_seed(" 77 ") == 77, "seed parsing bounds")
    check(game.title_screen.submit_seed(str(SEED)), "seeded run accepted")
    check(game.state == S.RUNNING and rs.seed == SEED and not game.title_screen.is_open(),
        "TITLE -> seeded start_run -> RUNNING")
    check(game.hud.visible, "HUD visible while running")

    # --- Floor 1 clock -----------------------------------------------------
    # Gameplay rework PR 4: 11 visible rooms (plus a hidden secret). PR 5: the
    # real-time clock starts at 130 s (COLLAPSE_SYSTEM §4).
    check(rs.depth == 1 and RunRules.visible_rooms(rs.floor) == 11
        and rs.floor["rooms"].size() == 12, "floor 1 has 11 rooms and a secret room")
    check(rs.clock == 130.0 and rs.floor_budget == 130.0, "floor 1 starts at 130 s for seed 424242")
    check(float(rs.telemetry["time_earned"]) == 0.0, "the floor's starting time is not time_earned")

    # --- Exit -> intermission -> floor 2 ------------------------------------
    var first_dir := ""
    for side in rs.floor["rooms"][0]["neighbors"]:
        if rs.floor["rooms"][int(rs.floor["rooms"][0]["neighbors"][side])]["kind"] == "normal":
            first_dir = side
            break
    game._enter_neighbor(first_dir)
    rs.award_xp(120)
    rs.apply_damage_to_player(6, "test")
    var xp_before: int = rs.xp
    var scores_before: Dictionary = rs.ability_scores.duplicate(true)
    var level_before: int = rs.level
    game._physics_process(0.5)
    var time_before: float = float(rs.telemetry["run_time_seconds"])
    check(time_before > 0.0, "run time advances while RUNNING")
    seen.erase("floor_cleared")
    _take_exit(game, rs)
    check(seen.get("floor_cleared", []) == [[1]], "exit emits floor_cleared(1)")
    check(game.state == S.INTERMISSION and game.intermission_screen.is_open(),
        "exit opens the intermission")
    check(rs.outcome == "running" and int(rs.telemetry["floors_cleared"]) == 1,
        "run continues; floors_cleared counted")
    var recap: Dictionary = game.intermission_screen.recap
    check(int(recap["depth"]) == 1 and int(recap["rooms_explored"]) == rs.visited.size()
        and int(recap["rooms_total"]) == 11 and float(recap["budget"]) == 130.0
        and float(recap["clock_left"]) > 0.0 and recap.has("show"),
        "intermission recap: floor, rooms explored / total, clock budget and left, show record")
    check(int(recap["healed"]) == 3 and rs.hp == rs.max_hp - 3,
        "intermission heals half the missing HP, rounded up")
    check(game.intermission_screen.descend_button.has_focus(), "Descend button has focus")
    game._physics_process(2.0)
    check(float(rs.telemetry["run_time_seconds"]) == time_before,
        "run time frozen during the intermission")
    game._unhandled_input(_key(KEY_R))
    check(game.state == S.INTERMISSION, "R does nothing on the intermission")
    var hp_carry: int = rs.hp
    game.intermission_screen.descend_requested.emit()
    check(game.state == S.RUNNING and rs.depth == 2, "Descend starts floor 2")
    check(seen.get("floor_started", []).back() == [2], "floor_started(2)")
    check(rs.floor["seed"] == rs.floor_seed(2) and RunRules.visible_rooms(rs.floor) == 12,
        "floor 2 uses floor_seed(2) and 12 rooms")
    check(rs.visited.keys() == [int(rs.floor["start_id"])] and rs.room_states.size() == 1,
        "visited and room_states reset (start room only)")
    check(not rs.boss_defeated and rs.clock_ledger.is_empty(), "boss flag and ledger reset")
    var expected_budget: float = game.rules.start_seconds(rs.floor, 2)
    check(rs.clock == expected_budget and rs.floor_budget == expected_budget and expected_budget == 145.0,
        "fresh floor 2 clock (145 s for seed 424242)")
    check(rs.xp == xp_before and rs.level == level_before and rs.ability_scores == scores_before
        and rs.hp == hp_carry, "XP, level, scores and HP carry over")
    check(game.player.world_position == game.ROOM.get_center(), "player placed at start centre")

    # --- Exit with half a second left is a success (doors are free) ---------
    _take_exit(game, rs, 0.5)
    check(rs.clock == 0.5 and game.state == S.INTERMISSION and rs.outcome == "running",
        "exit with half a second left clears the floor instead of collapsing")
    game.descend()

    # --- Victory on target_depth --------------------------------------------
    var target: int = RunRules.target_depth(rs.config)
    check(target == 6, "default target_depth is 6")
    while rs.depth < target:
        check(RunRules.visible_rooms(rs.floor) == RunRules.room_count(rs.depth, rs.config),
            "floor %d room count" % rs.depth)
        _take_exit(game, rs)
        check(game.state == S.INTERMISSION, "floor %d -> intermission" % rs.depth)
        game.descend()
    check(rs.depth == 6 and RunRules.visible_rooms(rs.floor) == 14, "floor 6 has 14 rooms")
    _take_exit(game, rs)
    check(game.state == S.SUMMARY and rs.outcome == "victory", "exit on floor 6 wins the run")
    var won: Dictionary = seen["run_ended"].back()[1]
    check(won["outcome"] == "victory" and int(won["floors_cleared"]) == 6
        and won["floors"].size() == 6 and int(won["depth"]) == 6, "victory summary")
    check(game.summary_screen.is_open() and game.summary_screen.seed_field.text == str(SEED),
        "summary shows the seed")

    # --- SUMMARY after death; R / Retry / Title ----------------------------
    game._unhandled_input(_key(KEY_R))
    check(game.state == S.RUNNING and rs.seed == SEED and rs.depth == 1,
        "R on the summary retries the seed")
    _kill_player(game, rs)
    check(game.state == S.SUMMARY and game.summary_screen.is_open(), "death opens SUMMARY")
    var died: Dictionary = game.summary_screen.summary
    check(died["outcome"] == "defeated" and died["cause"] == "rat_scavenger"
        and died["floors"].size() == 1 and died["floors"][0]["result"] == "defeated",
        "death summary: outcome, cause, floor record")
    for key in ["time_earned", "floors_cleared", "run_time_seconds", "time_spent", "show",
            "damage_dealt", "damage_taken", "kills", "level", "xp", "seed"]:
        check(died.has(key), "summary has " + key)
    check(game.summary_screen.retry_button.has_focus(), "Retry seed has focus")
    # PR 8: Copy run report (PLAYTEST.md): compact JSON for playtest notes.
    var report = JSON.parse_string(game.summary_screen.copy_report())
    check(report is Dictionary and int(report["seed"]) == SEED and report["outcome"] == "defeated"
        and report["cause"] == "rat_scavenger" and Array(report["floors"]).size() == 1
        and String(report["version"]).begins_with("v") and report.has("perks") and report.has("synergies")
        and Dictionary(report["floors"][0]).has("clock_left") and Dictionary(report["floors"][0]).has("peak_tier"),
        "the run report carries seed, outcome, version, build and floors")
    check(game.summary_screen.copy_label.text.begins_with("Run report copied"), "the copy is confirmed on screen")
    game.summary_screen.retry_requested.emit()
    check(game.state == S.RUNNING and rs.seed == SEED and not game.summary_screen.is_open(),
        "Retry seed restarts")
    _kill_player(game, rs)
    game.summary_screen.new_run_requested.emit()
    check(game.state == S.RUNNING and rs.outcome == "running", "New run from summary")
    _kill_player(game, rs)
    game.summary_screen.title_requested.emit()
    check(game.state == S.TITLE and game.title_screen.is_open() and not game.summary_screen.is_open(),
        "Title from summary")
    game.title_screen.new_run_requested.emit()
    check(game.state == S.RUNNING and rs.seed >= 1, "New run from title uses a random seed")

    # --- Pause -> settings -> back; abandon ----------------------------------
    var escape := _key(KEY_ESCAPE)
    game._input(escape)
    check(game.state == S.PAUSED, "Esc pauses")
    game.character_menu.settings_requested.emit()
    check(game.settings_screen.is_open(), "settings reachable from the pause menu")
    seen.erase("settings_changed")
    check(game.settings_screen.change("screen_shake", 0.5), "settings screen change accepted")
    check(game.settings.screen_shake == 0.5 and seen.get("settings_changed", []).size() == 1
        and seen["settings_changed"][0][0]["screen_shake"] == 0.5, "settings_changed emitted")
    var reread = Settings.new(Settings.TEST_PATH)
    check(reread.load_settings() and reread.screen_shake == 0.5, "change saved to disk")
    game._input(escape)
    check(not game.settings_screen.is_open() and game.state == S.PAUSED
        and game.character_menu.mode == "pause", "Esc closes settings back to the pause menu")
    game.character_menu._open_abandon_page()
    game.character_menu._confirm_abandon()
    check(game.state == S.SUMMARY and rs.outcome == "abandoned" and rs.cause == "abandoned",
        "abandon ends the run as abandoned")
    game.show_title()
    game.title_screen.settings_requested.emit()
    check(game.settings_screen.is_open(), "settings reachable from the title screen")
    game.settings_screen.close()
    check(game.state == S.TITLE and game.title_screen.is_open(), "closing settings returns to title")

    # --- Legacy direct start_run from any state ------------------------------
    game.start_run(SEED)
    check(game.state == S.RUNNING and rs.clock == 130.0, "start_run works directly from TITLE")
    check(seen.get("run_ended", []).size() > runs_before, "runs ended during the test")

    game.queue_free()
    DirAccess.remove_absolute(ProjectSettings.globalize_path(Settings.TEST_PATH))
    if failures == 0:
        print("PASS: title, multi-floor descent with fresh clocks, last-second exit, victory, summary, settings")
    quit(1 if failures > 0 else 0)


func _rules_checks(rs: Node) -> void:
    check(rs.ensure_config(), "config loads")
    var counts: Array = []
    for depth in range(1, 8):
        counts.append(RunRules.room_count(depth, rs.config))
    check(counts == [11, 12, 12, 13, 13, 14, 16], "rooms_by_depth then +2: %s" % [counts])
    check(RunRules.room_count(12, rs.config) == 24 and RunRules.room_count(30, rs.config) == 24,
        "room count capped at 24")
    check(RunRules.slack(11, rs.config) == 3 and RunRules.slack(13, rs.config) == 4
        and RunRules.slack(24, rs.config) == 6 and RunRules.slack(4, rs.config) == 3,
        "slack = max(3, ceil(0.25 x rooms))")
    var policy = Collapse.new(rs.config["collapse"])
    var floor_one: Dictionary = Generator.generate(SEED, 11)
    check(RunRules.mandatory_route_cost(floor_one, policy) == 10
        and RunRules.route_budget(floor_one, policy, rs.config) == 13,
        "seed 424242 floor 1: route 10 + slack 3 = 13")
    # COLLAPSE_SYSTEM §9: slack >= min_slack and budgets stay readable.
    for run_seed in [1, 7, 99, 424242, 1234567]:
        for depth in range(1, 7):
            var d_seed: int = run_seed if depth == 1 else int((run_seed + (depth - 1) * 1000003) % 2147483647)
            var generated: Dictionary = Generator.generate(d_seed, RunRules.room_count(depth, rs.config))
            var route: int = RunRules.mandatory_route_cost(generated, policy)
            var budget: int = RunRules.route_budget(generated, policy, rs.config)
            check(route > 0 and budget - route >= 3 and budget <= 70,
                "seed %d depth %d budget %d route %d" % [run_seed, depth, budget, route])


func _settings_roundtrip() -> void:
    var path_abs: String = ProjectSettings.globalize_path(ROUNDTRIP_PATH)
    DirAccess.remove_absolute(path_abs)
    var fresh = Settings.new(ROUNDTRIP_PATH)
    check(not fresh.load_settings() and fresh.resolution == Settings.DEFAULT_RESOLUTION
        and fresh.show_damage_numbers and fresh.screen_shake == 1.0, "missing file keeps defaults")
    check(fresh.set_value("resolution", Vector2i(1280, 720)), "preset resolution accepted")
    check(not fresh.set_value("resolution", Vector2i(123, 45)), "non-preset resolution rejected")
    check(not fresh.set_value("no_such_key", 1), "unknown key rejected")
    fresh.set_value("fullscreen", true)
    fresh.set_value("master_volume", 1.7)
    fresh.set_value("show_damage_numbers", false)
    fresh.set_value("screen_shake", 0.25)
    check(fresh.master_volume == 1.0, "volume clamped to 1.0")
    fresh.set_value("master_volume", 0.4)
    check(fresh.save_settings() and FileAccess.file_exists(ROUNDTRIP_PATH), "settings saved to user://")
    var loaded = Settings.new(ROUNDTRIP_PATH)
    check(loaded.load_settings(), "settings file loads")
    check(loaded.to_dict() == fresh.to_dict(), "roundtrip: %s vs %s" % [loaded.to_dict(), fresh.to_dict()])
    check(loaded.resolution == Vector2i(1280, 720) and loaded.fullscreen
        and is_equal_approx(loaded.master_volume, 0.4) and not loaded.show_damage_numbers
        and is_equal_approx(loaded.screen_shake, 0.25), "every value survives the roundtrip")
    DirAccess.remove_absolute(path_abs)
