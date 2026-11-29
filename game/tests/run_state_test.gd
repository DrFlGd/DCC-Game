extends SceneTree
## Unit tests for the RunState autoload (no Game scene involved).
## Run: godot --headless --path game --script res://tests/run_state_test.gd
## Autoload nodes already exist under /root when _initialize() runs, but the
## RunState/Events identifiers cannot be used in this file (it is compiled
## before autoloads are registered), so they are fetched with get_node().
var failures := 0
var seen: Dictionary = {}


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL RUNSTATE: " + detail)


func _record(name: String, args: Array) -> void:
    if not seen.has(name):
        seen[name] = []
    seen[name].append(args)


func _count(name: String) -> int:
    return seen.get(name, []).size()


func _run() -> void:
    var events: Node = get_root().get_node("Events")
    var rs: Node = get_root().get_node("RunState")
    events.run_started.connect(func(s): _record("run_started", [s]))
    events.xp_gained.connect(func(a, t): _record("xp_gained", [a, t]))
    events.level_up.connect(func(l, p): _record("level_up", [l, p]))
    events.player_damaged.connect(func(a, s): _record("player_damaged", [a, s]))
    events.player_healed.connect(func(a): _record("player_healed", [a]))
    events.player_died.connect(func(c): _record("player_died", [c]))
    events.clock_changed.connect(func(b, a, r): _record("clock_changed", [b, a, r]))
    events.stats_changed.connect(func(s): _record("stats_changed", [s]))
    events.run_ended.connect(func(o, s): _record("run_ended", [o, s]))

    # start_run resets everything from prototype_rules.json.
    check(rs.ensure_config(), "config loads")
    rs.inventory["torch"] = 1
    rs.skills.append("dodge_roll")
    rs.start_run(777)
    check(seen["run_started"] == [[777]], "run_started emitted with seed")
    check(rs.seed == 777 and rs.rng.seed == 777, "seed and combat RNG set")
    check(rs.depth == 1 and rs.outcome == "running" and not rs.boss_defeated, "fresh run flags")
    check(rs.clock == float(rs.config["collapse"]["clock"]["slack_seconds"]) and rs.show.is_empty(),
        "clock from config until the first floor sets it; show state reset")
    check(rs.xp == 0 and rs.level == 1 and not ("pending_stat_points" in rs) and rs.pending_perk_picks == 0,
        "fresh progression")
    check(rs.ability_scores == rs.config["player_ability_scores"], "scores from config")
    check(rs.hp == rs.max_hp and rs.max_hp == 12 and rs.ac == 12 and rs.proficiency == 2,
        "derived stats for 14/14/14 start (HP 12, AC 12, prof +2)")
    check(rs.inventory.is_empty() and rs.skills.is_empty(), "inventory and skills reset")
    for key in rs.TELEMETRY_KEYS:
        check(float(rs.telemetry[key]) == 0.0, "telemetry reset: " + key)
    check(rs.visited.is_empty() and rs.room_states.is_empty(), "floor state cleared")
    var first_rolls := [rs.rng.randi(), rs.rng.randi()]
    rs.start_run(777)
    check([rs.rng.randi(), rs.rng.randi()] == first_rolls, "same seed reproduces combat dice")

    # award_xp (PR 6): a multi-level jump banks one perk pick per level and
    # raises two abilities per level by itself (perks.auto_stats), healing by
    # the max-HP gain.
    seen.clear()
    var hp_before: int = rs.hp
    var start: Dictionary = rs.ability_scores.duplicate()
    rs.award_xp(2700)
    check(rs.xp == 2700 and rs.level == 4, "2700 XP reaches level 4")
    check(rs.pending_perk_picks == 3 and not ("pending_stat_points" in rs), "three levels bank three picks")
    check(seen["xp_gained"] == [[2700, 2700]], "xp_gained(amount, total)")
    check(seen["level_up"] == [[4, 3]], "one level_up for a multi-level award")
    check(int(rs.ability_scores["CON"]) == int(start["CON"]) + 2 and int(rs.ability_scores["DEX"])
        == int(start["DEX"]) + 2 and int(rs.ability_scores["STR"]) == int(start["STR"]) + 1
        and int(rs.ability_scores["WIS"]) == int(start["WIS"]) + 1,
        "levels 2-4 raise DEX+CON, STR+CON, DEX+WIS by themselves")
    check(_count("stats_changed") == 3, "stats_changed once per level")
    check(rs.proficiency == 2 and rs.max_hp > hp_before and rs.hp == rs.max_hp,
        "max HP grows and current HP follows")
    rs.award_xp(-50)
    check(rs.xp == 2700 and _count("level_up") == 1, "negative XP ignored")
    rs.award_xp(3800)
    check(rs.level == 5 and rs.proficiency == 3 and rs.pending_perk_picks == 4,
        "level 5 adds a pick and raises proficiency")
    check(rs.auto_stat_names(5) == ["STR", "INT"] and rs.auto_stat_names(1).is_empty(),
        "auto stats cycle by level")

    # Level-up stat packages are capped at stat_score_cap.
    seen.clear()
    var max_before: int = rs.max_hp
    var dex: int = int(rs.ability_scores["DEX"])
    var added: Dictionary = rs.apply_stat_package({"CON": 2, "DEX": 9, "XYZ": 3})
    check(int(rs.ability_scores["DEX"]) == mini(20, dex + 9) and added.get("DEX", 0) == mini(20, dex + 9) - dex
        and not added.has("XYZ"), "packages cap at 20 and ignore unknown abilities")
    check(rs.max_hp > max_before and rs.hp == rs.max_hp, "CON raises max HP and heals the gain")
    check(_count("stats_changed") == 1, "stats_changed emitted once")

    # Damage and healing clamp to [0, max_hp].
    rs.start_run(5)
    seen.clear()
    check(rs.apply_damage_to_player(5, "rat") == 5 and rs.hp == rs.max_hp - 5, "damage applied")
    check(rs.heal_player(3) == 3 and rs.hp == rs.max_hp - 2, "heal applied")
    check(rs.heal_player(999) == 2 and rs.hp == rs.max_hp, "heal clamps to max HP")
    check(rs.heal_player(0) == 0 and rs.heal_player(-4) == 0, "non-positive heal ignored")
    check(seen["player_healed"] == [[3], [2]], "player_healed reports HP actually restored")
    check(rs.apply_damage_to_player(0, "none") == 0 and rs.apply_damage_to_player(-3, "x") == 0,
        "non-positive damage ignored")
    rs.apply_damage_to_player(999, "boss")
    check(rs.hp == 0, "damage clamps at 0 HP")
    check(seen["player_died"] == [["boss"]], "player_died once with cause")
    check(rs.apply_damage_to_player(4, "rat") == 0 and _count("player_died") == 1,
        "dead player takes no further damage")
    check(rs.heal_player(5) == 0 and rs.hp == 0, "dead player cannot be healed")
    check(seen["player_damaged"] == [[5, "rat"], [999, "boss"]], "player_damaged payloads")
    check(int(rs.telemetry["damage_taken"]) == 1004, "damage_taken telemetry")

    # Clock (PR 5, seconds): one-step changes and the real-time drain.
    rs.start_run(5)
    rs.reset_for_floor(1, 100.0)
    seen.clear()
    check(rs.clock == 100.0 and rs.floor_budget == 100.0 and rs.clock_ledger.is_empty(),
        "reset_for_floor sets the floor's clock")
    check(is_equal_approx(rs.add_time(8.0, "room_clear"), 8.0) and rs.clock == 108.0, "add_time gains")
    check(rs.add_time(0.0, "nothing") == 0.0 and rs.clock_ledger.size() == 1, "no-op adds nothing")
    check(seen["clock_changed"] == [[100.0, 108.0, "room_clear"]], "clock_changed(before, after, reason)")
    check(is_equal_approx(rs.drain_clock(0.5), 107.5) and _count("clock_changed") == 1,
        "drain_clock is silent")
    rs.add_time(-500.0, "curse")
    check(rs.clock == 0.0 and rs.drain_clock(1.0) == 0.0, "the clock clamps at zero")
    check(is_equal_approx(float(rs.telemetry["time_spent"]), 0.5 + 107.5)
        and is_equal_approx(float(rs.telemetry["time_earned"]), 8.0),
        "time_spent counts drains and losses, time_earned gains")
    check(rs.clock_ledger.size() == 2 and String(rs.clock_ledger[1]["source"]) == "curse"
        and is_equal_approx(float(rs.clock_ledger[1]["amount"]), -107.5), "ledger records actual changes")

    # Telemetry listens to the bus.
    events.enemy_killed.emit("rat_scavenger", 25, Vector2.ZERO)
    events.enemy_damaged.emit("1_0", 7, false)
    events.projectile_fired.emit("player", {})
    events.projectile_fired.emit("enemy", {})
    events.melee_swung.emit("player", Vector2.ZERO, Vector2.RIGHT)
    events.room_entered.emit(3, "normal", {}, true)
    events.room_entered.emit(3, "normal", {}, false)
    check(int(rs.telemetry["kills"]) == 1 and int(rs.telemetry["damage_dealt"]) == 7,
        "kills and damage_dealt from signals")
    check(int(rs.telemetry["shots_fired"]) == 1 and int(rs.telemetry["melee_swings"]) == 1,
        "only player shots and swings counted")
    check(int(rs.telemetry["rooms_entered"]) == 1, "rooms_entered counts first visits only")
    check(rs.xp == 0, "RunState alone does not award XP for kills (Game does)")
    rs.advance_clock(1.5)

    # Floors and summary.
    rs.visited[4] = true
    rs.boss_defeated = true
    rs.reset_for_floor(2)
    check(rs.depth == 2 and rs.visited.is_empty() and not rs.boss_defeated, "floor reset")
    check(rs.floor_seed(1) == 5 and rs.floor_seed(2) != 5, "depth 1 keeps run seed")
    var summary: Dictionary = rs.end_run("victory")
    check(rs.outcome == "victory" and summary["outcome"] == "victory", "end_run sets outcome")
    for key in ["seed", "depth", "outcome", "level", "xp", "hp", "max_hp", "clock", "show",
            "rooms_visited", "boss_defeated", "inventory", "skills", "cause", "floors",
            "target_depth", "floor_budget"] + rs.TELEMETRY_KEYS:
        check(summary.has(key), "summary has " + key)
    check(summary["seed"] == 5 and summary["depth"] == 2 and summary["kills"] == 1,
        "summary values")
    check(is_equal_approx(float(summary["run_time_seconds"]), 1.5), "run time tracked")
    check(_count("run_ended") == 1 and seen["run_ended"][0][0] == "victory", "run_ended emitted")

    if failures == 0:
        print("PASS: RunState start_run, XP/level-up, auto stats and packages, damage/heal clamps, clock, telemetry, summary")
    quit(1 if failures > 0 else 0)
