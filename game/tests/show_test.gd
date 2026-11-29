extends SceneTree
## Gameplay rework PR 5, the show layer (docs/design/RATINGS_AND_SPONSORS.md):
## the ratings meter (tiers, gains x combo, decay, passive decay, damage drop),
## every style event on the live Game, sponsor drops (placement never in
## obstacles or props, the 0.8 s telegraph, seeded contents, opening a crate),
## sponsor buffs applying and expiring through the status system, every
## challenge type's success and failure, ratings time on room clears and the
## end-of-floor ratings bonus.
## Run: godot --headless --path game --script res://tests/show_test.gd
## Pure modules (no autoload references) are preloaded; Game is load()ed.
const ShowRules = preload("res://scripts/show/show_rules.gd")
const Challenges = preload("res://scripts/show/challenges.gd")
const SponsorDrops = preload("res://scripts/show/sponsor_drops.gd")
const Contents = preload("res://scripts/room_contents.gd")
const ContentDB = preload("res://scripts/content/content_db.gd")
const SEED := 424242
const STEP := 1.0 / 60.0
var failures := 0
var styles: Array = []
var tiers: Array = []
var incoming: Array = []
var opened: Array = []
var resolved: Array = []


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL SHOW: " + detail)


func _run() -> void:
    var config: Dictionary = ShowRules.default_config()
    _test_config(config)
    _test_meter(config)
    _test_challenges_pure(config)
    _test_drops_pure(config)
    var events: Node = get_root().get_node("Events")
    var rs: Node = get_root().get_node("RunState")
    events.style_scored.connect(func(kind, points, info): styles.append([kind, points, info]))
    events.ratings_tier_changed.connect(func(tier, previous): tiers.append([tier, previous]))
    events.sponsor_drop_incoming.connect(func(pos, reason): incoming.append([pos, reason]))
    events.sponsor_crate_opened.connect(func(contents): opened.append(contents))
    events.challenge_resolved.connect(func(id, challenge, won): resolved.append([String(challenge["id"]), won]))
    var game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    # Kills below would open the level-up screen: Game's XP award is unhooked.
    events.enemy_killed.disconnect(game._on_enemy_killed)
    _test_style_events(game, rs, events)
    _test_damage_and_decay(game, rs)
    _test_live_drops(game, rs)
    _test_buffs(game, rs)
    _test_live_challenge(game, rs, events)
    _test_rewards(game, rs, events)
    events.enemy_killed.connect(game._on_enemy_killed)
    game.queue_free()
    if failures == 0:
        print("PASS: ratings meter, style events, sponsor drops and crates, buffs, challenges, ratings rewards")
    quit(1 if failures > 0 else 0)


func _kinds() -> Array:
    var result: Array = []
    for entry in styles:
        result.append(String(entry[0]))
    return result


func _enter_normal(game, rs: Node) -> int:
    var here: Dictionary = rs.floor["rooms"][rs.current_room_id]
    for direction in ["N", "E", "S", "W"]:
        if here["neighbors"].has(direction):
            var id: int = int(here["neighbors"][direction])
            if String(rs.floor["rooms"][id]["kind"]) == "normal" and not rs.visited.has(id):
                game._enter_neighbor(direction)
                return id
    return -1


func _live_foe(rs: Node) -> Dictionary:
    for foe in rs.current_room().get("enemies", []):
        if int(foe.get("hp", 0)) > 0:
            return foe
    return {}


## Kills the first live enemy with `context` (overkill adds max_hp past 0).
func _kill(game, rs: Node, context: Dictionary, overkill: bool = false) -> bool:
    var foe: Dictionary = _live_foe(rs)
    for _attempt in range(3):
        if not foe.is_empty():
            break
        game.waves.land_all_now()
        foe = _live_foe(rs)
        if foe.is_empty():
            game.waves.start_next_wave()
            game.waves.land_all_now()
            foe = _live_foe(rs)
    if foe.is_empty():
        return false
    game.combat.apply_damage(foe, int(foe["hp"]) + (int(foe["max_hp"]) if overkill else 0), context)
    return true


# --- Pure rules -------------------------------------------------------------

func _test_config(config: Dictionary) -> void:
    check(ShowRules.validate(config).is_empty(), "show.json validates: %s" % [ShowRules.validate(config)])
    check(Challenges.validate(config).is_empty(), "challenges validate: %s" % [Challenges.validate(config)])
    var names: Array = []
    for tier in ShowRules.tiers(config):
        names.append(String(tier["name"]))
    check(names == ["DEAD AIR", "WATCHABLE", "TRENDING", "MUST-SEE", "LEGENDARY"], "five tiers: %s" % [names])
    check(ShowRules.max_rating(config) == 100.0, "meter 0..100")
    for kind in ["kill", "melee_kill", "crit", "crit_kill", "multi_kill", "close_dodge",
            "environment_kill", "chain_explosion", "overkill", "low_hp_kill", "elite_kill",
            "boss_kill", "no_hit_wave", "no_hit_room", "speed_wave", "speed_room", "challenge_won"]:
        check(ShowRules.points_for(kind, config) > 0.0, "style %s has points in data" % kind)
    var broken: Dictionary = config.duplicate(true)
    broken["rewards"]["room_clear_seconds"] = [1, 2]
    broken["ratings"]["tiers"][1]["min"] = 0
    check(ShowRules.validate(broken).size() >= 2, "validator catches bad tiers and reward rows")
    var few: Dictionary = config.duplicate(true)
    few["challenges"]["types"] = few["challenges"]["types"].slice(0, 3)
    few["challenges"]["types"].append({"id": "bogus", "text": "x", "weight": 1})
    var problems: Array[String] = Challenges.validate(few)
    check(problems.size() >= 2, "challenge validator: unknown type and too few types (%s)" % [problems])


func _test_meter(config: Dictionary) -> void:
    var state: Dictionary = ShowRules.new_state(config)
    check(float(state["rating"]) == 10.0 and int(state["tier"]) == 0, "a floor starts at 10 (DEAD AIR)")
    check(ShowRules.tier_for(19.9, config) == 0 and ShowRules.tier_for(20.0, config) == 1
        and ShowRules.tier_for(60.0, config) == 3 and ShowRules.tier_for(100.0, config) == 4, "tier mins")
    check(ShowRules.next_tier(38.0, 2, config) == 2 and ShowRules.next_tier(35.9, 2, config) == 1
        and ShowRules.next_tier(61.0, 2, config) == 3, "tiers drop only past the 4-point margin")
    # Combo: each style event adds one; gains x min(2.5, 1 + 0.15 x (combo - 1)).
    check(ShowRules.multiplier(1, config) == 1.0 and is_equal_approx(ShowRules.multiplier(3, config), 1.3)
        and ShowRules.multiplier(30, config) == 2.5, "combo multiplier steps and cap")
    var first: Dictionary = ShowRules.score(state, "kill", config)
    var second: Dictionary = ShowRules.score(state, "kill", config)
    check(is_equal_approx(float(first["points"]), 2.0) and is_equal_approx(float(second["points"]), 2.3)
        and int(state["combo"]) == 2 and is_equal_approx(float(state["rating"]), 14.3),
        "gains are points x combo multiplier (%s)" % state["rating"])
    check(int(state["floor"]["counts"]["kill"]) == 2 and int(state["run"]["best_combo"]) == 2,
        "floor and run records count styles and the best combo")
    # Combo window: 2.5 s without a style event resets it.
    var reset := false
    for _i in range(149):
        reset = reset or bool(ShowRules.advance(state, STEP, true, false, config)["combo_reset"])
    check(not reset and int(state["combo"]) == 2, "combo holds inside the window")
    for _i in range(3):
        reset = reset or bool(ShowRules.advance(state, STEP, true, false, config)["combo_reset"])
    check(reset and int(state["combo"]) == 0, "combo resets after 2.5 s")
    # Decay: none for 2 s after a style event, then 1.6/s in combat, 0.5/s calm, x3 passive.
    state["rating"] = 50.0
    state["tier"] = 2
    state["since_style"] = 0.0
    check(ShowRules.decay_rate(state, true, false, config) == 0.0, "no decay during the delay")
    state["since_style"] = 3.0
    check(ShowRules.decay_rate(state, true, false, config) == 1.6
        and ShowRules.decay_rate(state, false, false, config) == 0.5
        and is_equal_approx(ShowRules.decay_rate(state, true, true, config), 4.8),
        "decay: combat 1.6/s, calm 0.5/s, passive x3")
    for _i in range(60):
        ShowRules.advance(state, STEP, true, true, config)
    check(absf(float(state["rating"]) - 45.2) < 0.05, "one passive second costs 4.8 (%s)" % state["rating"])
    check(ShowRules.is_passive(2.5, 0.0, 50.0, config) and ShowRules.is_passive(2.5, 80.0, 200.0, config)
        and not ShowRules.is_passive(2.5, 80.0, 50.0, config) and not ShowRules.is_passive(1.0, 0.0, 50.0, config),
        "passive: no attack for 2 s while still, or while hiding far away")
    # Damage: base 6 + 1.5 x HP, at most 25; status ticks 1.5 x HP; combo reset.
    state["rating"] = 50.0
    state["combo"] = 5
    var hit: Dictionary = ShowRules.take_damage(state, 4, false, config)
    check(float(hit["drop"]) == 12.0 and float(state["rating"]) == 38.0 and int(state["combo"]) == 0,
        "a 4-damage hit drops 12 and resets the combo")
    check(float(ShowRules.take_damage(state, 30, false, config)["drop"]) == 25.0, "the drop caps at 25")
    check(float(ShowRules.take_damage(state, 2, true, config)["drop"]) == 3.0, "status ticks: per-HP only")
    check(float(ShowRules.take_damage(state, 999, false, config)["after"]) == 0.0, "the meter floors at 0")
    # Rewards: seconds per tier on a clear, the floor score, the bonus.
    check(ShowRules.clear_seconds(0, config) == 0.0 and ShowRules.clear_seconds(3, config) == 7.0
        and ShowRules.clear_seconds(4, config) == 10.0, "room clear seconds by tier")
    var scored: Dictionary = ShowRules.new_state(config)
    scored["rating"] = 70.0
    ShowRules.record_room(scored, 1)
    scored["rating"] = 50.0
    ShowRules.record_room(scored, 2)
    check(float(scored["floor"]["score"]) == 60.0, "the floor score is the mean at each clear")
    var bonus: Dictionary = ShowRules.floor_bonus(60.0, config)
    check(int(bonus["tier"]) == 3 and int(bonus["credits"]) == 20 and bool(bonus["pick"])
        and String(bonus["table"]) == "ratings_bonus", "MUST-SEE floor: 20 credits and a pick")
    var dull: Dictionary = ShowRules.floor_bonus(15.0, config)
    check(int(dull["credits"]) == 0 and not bool(dull["pick"]), "DEAD AIR floor: nothing")


func _test_challenges_pure(config: Dictionary) -> void:
    check(Challenges.TYPES.size() >= 6, "at least six challenge types")
    # Seeded roll: deterministic, ~35 % of combat rooms, only eligible types.
    var posted := 0
    var total := 0
    var ids: Dictionary = {}
    for floor_seed in range(40):
        for room_id in range(1, 11):
            var room := {"kind": "normal", "explosives": room_id % 3, "foes": room_id % 6}
            var rolled: Dictionary = Challenges.roll(config, floor_seed, 2, room_id, room)
            check(rolled == Challenges.roll(config, floor_seed, 2, room_id, room), "rolls are seeded")
            total += 1
            if not rolled.is_empty():
                posted += 1
                ids[String(rolled["id"])] = true
                if String(rolled["id"]) == "explosion_kills":
                    check(int(room["explosives"]) > 0, "explosion challenges need a barrel")
                if String(rolled["id"]) == "multi_kill":
                    check(int(room["foes"]) >= 4, "multi-kill challenges need a crowd")
                check(not "{target}" in String(rolled["text"]), "text has its target filled in")
    var rate: float = float(posted) / float(total)
    check(rate > 0.25 and rate < 0.45, "about 35 %% of combat rooms post a challenge (%.2f)" % rate)
    check(ids.size() >= 6, "the roll reaches every kind of challenge (%s)" % [ids.keys()])
    check(Challenges.roll(config, 1, 1, 3, {"kind": "treasure"}).is_empty()
        and Challenges.roll(config, 1, 1, 3, {"kind": "boss"}).is_empty(), "no challenges outside combat rooms")
    var speed: Dictionary = Challenges.make({"id": "speed_clear", "text": "Under {target}s", "target": [26, 4]}, 3, 5)
    check(int(speed["target"]) == 34 and String(speed["text"]) == "Under 34s", "targets scale with depth")
    # Every type: one success and one failure script.
    var cases := {
        "melee_only": [[{"type": "kill", "melee": true}, {"type": "room_cleared", "elapsed": 9.0}],
            [{"type": "player_fired"}]],
        "no_damage": [[{"type": "kill"}, {"type": "room_cleared", "elapsed": 9.0}],
            [{"type": "player_damaged", "amount": 1}]],
        "no_dodge": [[{"type": "room_cleared", "elapsed": 9.0}], [{"type": "dodged"}]],
        "speed_clear": [[{"type": "tick", "elapsed": 10.0}, {"type": "room_cleared", "elapsed": 20.0}],
            [{"type": "tick", "elapsed": 26.5}]],
        "explosion_kills": [[{"type": "kill", "explosive": true}, {"type": "kill", "explosive": true}],
            [{"type": "kill", "explosive": true}, {"type": "room_cleared", "elapsed": 5.0}]],
        "crit_kills": [[{"type": "kill", "critical": true}, {"type": "kill", "critical": true}],
            [{"type": "kill", "critical": false}, {"type": "room_cleared", "elapsed": 5.0}]],
        "combo": [[{"type": "combo", "combo": 4}, {"type": "combo", "combo": 6}],
            [{"type": "combo", "combo": 5}, {"type": "room_cleared", "elapsed": 5.0}]],
        "multi_kill": [[{"type": "multi_kill", "count": 2}],
            [{"type": "kill"}, {"type": "room_cleared", "elapsed": 5.0}]],
        "close_calls": [[{"type": "close_dodge"}, {"type": "close_dodge"}],
            [{"type": "close_dodge"}, {"type": "left_room"}]],
    }
    var targets := {"speed_clear": 26, "explosion_kills": 2, "crit_kills": 2, "combo": 6,
        "multi_kill": 2, "close_calls": 2}
    for id in Challenges.TYPES:
        check(cases.has(id), "a test script for challenge " + id)
        if not cases.has(id):
            continue
        for index in range(2):
            var challenge: Dictionary = Challenges.make({"id": id, "text": "t", "target": targets.get(id, 0)}, 1, 4)
            var status := "active"
            for event in cases[id][index]:
                status = Challenges.observe(challenge, event)
            var want: String = "success" if index == 0 else "failed"
            check(status == want, "%s: %s (got %s)" % [id, want, status])
            check(Challenges.observe(challenge, {"type": "room_cleared", "elapsed": 1.0}) == want,
                "%s resolves once" % id)
    var running: Dictionary = Challenges.make({"id": "no_damage", "text": "t"}, 1, 4)
    check(Challenges.observe(running, {"type": "left_room"}) == "failed", "leaving the room fails a challenge")
    var partial: Dictionary = Challenges.make({"id": "crit_kills", "text": "t", "target": 2}, 1, 4)
    Challenges.observe(partial, {"type": "kill", "critical": true})
    check(Challenges.progress_text(partial) == "1/2", "progress text 1/2")
    var timer: Dictionary = Challenges.make({"id": "speed_clear", "text": "t", "target": 30}, 1, 4)
    Challenges.observe(timer, {"type": "tick", "elapsed": 12.2})
    check(Challenges.progress_text(timer) == "18s", "speed clear shows its countdown")


func _test_drops_pure(config: Dictionary) -> void:
    var blocked: Dictionary = {}
    for x in range(10, 20):
        for y in range(4, 14):
            blocked[Vector2i(x, y)] = true
    var crawler: Vector2 = Contents.cell_center(Vector2i(15, 9))
    var enemies: Array = [crawler + Vector2(40, 0), crawler + Vector2(-40, 0)]
    var avoid: Array = [crawler + Vector2(0, 50)]
    var found := 0
    for serial in range(200):
        var seed_value: int = SponsorDrops.seed_for(5150, 2, 4, serial)
        var spot: Vector2 = SponsorDrops.place(seed_value, crawler, blocked, enemies, avoid, config)
        check(spot == SponsorDrops.place(seed_value, crawler, blocked, enemies, avoid, config),
            "placement is seeded")
        if spot == Vector2.INF:
            continue
        found += 1
        var cell: Vector2i = Contents.cell_of(spot)
        check(not blocked.has(cell) and Contents.is_walkable(cell, blocked), "never in an obstacle or prop")
        check(spot.distance_to(crawler) >= 18.0 and spot.distance_to(crawler) <= 84.0 + 12.0,
            "near the crawler, never on it (%.1f px)" % spot.distance_to(crawler))
        for point in enemies + avoid:
            check(spot.distance_to(point) >= 20.0, "keeps clear of enemies and pickups")
        check(SponsorDrops.valid_spot(spot, crawler, blocked, enemies, avoid, config), "valid_spot agrees")
    check(found > 150, "a spot is found almost always (%d/200)" % found)
    var walled: Dictionary = {}
    for x in range(Contents.COLUMNS):
        for y in range(Contents.ROWS):
            walled[Vector2i(x, y)] = true
    check(SponsorDrops.place(1, crawler, walled, [], [], config) == Vector2.INF, "no spot: INF")
    # Contents: seeded, by tier, every kind reachable, a valid payload each.
    var db: Dictionary = ContentDB.default_db()
    var kinds: Dictionary = {}
    var buffs_high := 0
    var buffs_low := 0
    for serial in range(400):
        var seed_value: int = SponsorDrops.seed_for(5150, 2, 4, serial)
        var low: Dictionary = SponsorDrops.roll_contents(seed_value, 0, 2, 4, 12, config, db)
        var high: Dictionary = SponsorDrops.roll_contents(seed_value, 4, 2, 4, 12, config, db)
        check(low == SponsorDrops.roll_contents(seed_value, 0, 2, 4, 12, config, db), "contents are seeded")
        kinds[String(low["kind"])] = true
        buffs_low += 1 if String(low["kind"]) == "buff" else 0
        buffs_high += 1 if String(high["kind"]) == "buff" else 0
        match String(high["kind"]):
            "health":
                check(int(high["amount"]) == 4, "health: 25 %% of 12 HP, at least 4")
            "credits":
                check(int(high["amount"]) >= 7 and int(high["amount"]) <= 12, "credits 5-10 + 2 per depth")
            "consumable":
                check(String(ContentDB.record(String(high["id"]), db).get("kind", "")) == "consumable",
                    "a consumable from the sponsor_drop table")
            "buff":
                check(SponsorDrops.drop_config(config)["buffs"].has(high["status"])
                    and float(high["seconds"]) == 10.0, "one of the sponsor buffs for 10 s")
    check(kinds.size() == 4, "health, credits, consumables and buffs all drop: %s" % [kinds.keys()])
    check(buffs_high > buffs_low, "higher tiers favour buffs (%d vs %d)" % [buffs_high, buffs_low])
    for status in SponsorDrops.drop_config(config)["buffs"]:
        var record: Dictionary = ContentDB.status(String(status), db)
        check(String(record.get("kind", "")) == "buff" and not Array(record.get("stat_modifiers", [])).is_empty(),
            "sponsor buff %s is a status with stat modifiers" % status)
    check(SponsorDrops.drop_config(config)["buffs"].size() >= 3, "three or four timed buffs")
    check(SponsorDrops.label({"kind": "health", "amount": 6}) == "+6 HP"
        and SponsorDrops.label({"kind": "buff", "status": "x", "seconds": 10.0}, "Rapid Fire") == "Rapid Fire 10s",
        "crate labels")


# --- Live Game --------------------------------------------------------------

func _test_style_events(game, rs: Node, events: Node) -> void:
    game.start_run(SEED)
    var room_id: int = _enter_normal(game, rs)
    var director = game.show_director
    check(room_id > 0 and director.in_fight(), "a normal room is a fight")
    check(float(rs.show["rating"]) == 10.0, "the meter starts the floor at 10")
    styles.clear()
    # A melee critical overkill: kill + melee_kill + crit_kill + overkill, one combo step.
    _kill(game, rs, {"source": "player", "slot": "melee", "critical": true}, true)
    var kinds: Array = _kinds()
    for kind in ["kill", "melee_kill", "crit_kill", "overkill"]:
        check(kinds.has(kind), "style %s fires (%s)" % [kind, kinds])
    check(int(rs.show["combo"]) == 1, "one kill bundle is one combo step")
    # A second kill within 0.6 s: multi_kill (count 2).
    styles.clear()
    _kill(game, rs, {"source": "player", "slot": "ranged"})
    check(_kinds().has("multi_kill") and int(styles[_kinds().find("multi_kill")][2]["count"]) == 2,
        "two kills in 0.6 s are a multi-kill (%s)" % [_kinds()])
    # Low HP kill, environment kill.
    for _i in range(60):
        director.update(STEP)
    styles.clear()
    var hp: int = rs.hp
    rs.hp = 2
    _kill(game, rs, {"source": "player", "slot": "ranged"})
    rs.hp = hp
    check(_kinds().has("low_hp_kill"), "low_hp_kill fires at <= 30 %% HP")
    styles.clear()
    _kill(game, rs, {"source": "env:explosive"})
    check(_kinds().has("environment_kill") and _kinds().has("kill"), "environment_kill fires for a barrel kill")
    # Crit (no kill), chain explosion, elite and boss kills.
    styles.clear()
    events.critical_hit.emit("rat_scavenger", 4, false)
    events.prop_exploded.emit(Vector2(100, 100), true)
    events.prop_exploded.emit(Vector2(100, 100), false)
    events.enemy_killed_by.emit("rat_scavenger", {"source": "player", "elite": true, "max_hp": 10})
    events.enemy_killed_by.emit("armored_brute", {"source": "player", "boss": true, "max_hp": 60})
    events.enemy_killed_by.emit("rat_scavenger", {"source": "enemy:friendly_fire", "max_hp": 10})
    kinds = _kinds()
    check(kinds.has("crit") and kinds.count("chain_explosion") == 1 and kinds.has("elite_kill")
        and kinds.has("boss_kill"), "crit, chain_explosion, elite_kill, boss_kill fire (%s)" % [kinds])
    check(kinds.count("kill") == 2, "kills not credited to the crawler score nothing")
    # Close dodge: an attack eaten by dodge i-frames, once per roll.
    styles.clear()
    game.player.dodge_iframes = 0.3
    game.player.invulnerability = 0.3
    game.combat.on_player_dodged(Vector2.RIGHT)
    game.combat.hit_player(30, 6, 1, "rat_scavenger")
    game.combat.hit_player(30, 6, 1, "rat_scavenger")
    check(_kinds().count("close_dodge") == 1, "close_dodge fires once per roll (%s)" % [_kinds()])
    game.player.dodge_iframes = 0.0
    game.player.invulnerability = 0.0
    # Wave and room clears: no-hit and speed.
    styles.clear()
    events.wave_started.emit(room_id, 2, 3)
    events.wave_cleared.emit(room_id, 2, 3)
    check(_kinds().has("no_hit_wave") and _kinds().has("speed_wave"), "no_hit_wave and speed_wave fire")
    styles.clear()
    events.room_cleared.emit(room_id)
    check(_kinds().has("no_hit_room") and _kinds().has("speed_room"), "no_hit_room and speed_room fire")
    check(int(rs.telemetry["style_events"]) > 10, "style events are counted in telemetry")
    check(int(rs.show["run"]["peak_tier"]) >= 1 and not tiers.is_empty(), "the tier rose during the fight")


func _test_damage_and_decay(game, rs: Node) -> void:
    game.start_run(SEED)
    _enter_normal(game, rs)
    var director = game.show_director
    rs.show["rating"] = 50.0
    rs.show["tier"] = 2
    rs.show["combo"] = 4
    var before: float = float(rs.show["rating"])
    var hp: int = rs.hp
    game.player.invulnerability = 0.0
    game.combat.hit_player(40, 6, 1, "rat_scavenger")
    var taken: int = hp - rs.hp
    check(taken > 0 and is_equal_approx(before - float(rs.show["rating"]), minf(25.0, 6.0 + 1.5 * taken))
        and int(rs.show["combo"]) == 0, "damage drops the meter sharply (-%s for %d HP)" % [
        before - float(rs.show["rating"]), taken])
    # Passive: standing still without attacking in a fight decays x3 after 2 s.
    rs.show["rating"] = 60.0
    rs.show["tier"] = 3
    rs.show["since_style"] = 0.0
    for foe in rs.current_room()["enemies"]:
        foe["dormant"] = 999.0
    for _i in range(int(4.0 / STEP)):
        rs.hp = rs.max_hp
        game.player.invulnerability = 1.0
        game._physics_process(STEP)
    var passive_loss: float = 60.0 - float(rs.show["rating"])
    # Delay 2 s, then 2 s at 1.6 x 3 = 4.8/s (the crawler never attacked).
    check(director.is_passive() and absf(passive_loss - 9.6) < 1.0,
        "passive play decays three times faster (lost %.2f in 4 s)" % passive_loss)
    check(int(rs.show["tier"]) == 2, "falling under the margin drops a tier")


func _test_live_drops(game, rs: Node) -> void:
    game.start_run(SEED)
    _enter_normal(game, rs)
    var director = game.show_director
    incoming.clear()
    opened.clear()
    # Crossing a threshold mid-fight drops a crate (tier >= WATCHABLE).
    rs.show["rating"] = 18.0
    rs.show["tier"] = 0
    director.score("kill")
    director.score("kill")
    check(incoming.size() == 1 and String(incoming[0][1]) == "tier_up", "crossing 20 mid-fight drops a crate")
    director.score("multi_kill", {}, 6.0)
    check(incoming.size() == 1, "the 5 s cooldown holds the next drop")
    check(director.drops.size() == 1, "one crate is falling")
    var spot: Vector2 = Vector2(incoming[0][0])
    var foes: Array = []
    for foe in rs.current_room()["enemies"]:
        if int(foe["hp"]) > 0:
            foes.append(Vector2(foe["pos"]))
    check(SponsorDrops.valid_spot(spot, game.player.world_position, game.combat.blocked(), [], [],
        director.config), "the crate's spot is walkable and not on the crawler")
    # 0.8 s shadow telegraph, then it lands as a pickup.
    for _i in range(47):
        director.update(STEP)
    check(director.drops.size() == 1 and float(director.drops[0]["left"]) > 0.0, "still falling at 0.78 s")
    for _i in range(3):
        director.update(STEP)
    var crate: Dictionary = {}
    for entry in load("res://scripts/pickups.gd").current():
        if String(entry["id"]) == "sponsor_crate":
            crate = entry
    check(director.drops.is_empty() and not crate.is_empty() and Vector2(crate["pos"]) == spot,
        "after 0.8 s the crate lands where its shadow was")
    # Walking onto it opens it (taken on contact) and applies the contents.
    game.player.world_position = Vector2(crate["pos"])
    game.items.update(STEP)
    check(opened.size() == 1 and int(rs.telemetry["sponsor_drops"]) == 1, "touching the crate opens it")
    for entry in load("res://scripts/pickups.gd").current():
        check(String(entry["id"]) != "sponsor_crate", "an opened crate is gone")
    # Each content kind applies.
    var credits: int = int(load("res://scripts/inventory.gd").credits())
    director.open_crate({"pos": spot, "contents": {"kind": "credits", "amount": 9}})
    check(int(load("res://scripts/inventory.gd").credits()) == credits + 9, "credits crate")
    rs.hp = 3
    director.open_crate({"pos": spot, "contents": {"kind": "health", "amount": 4}})
    check(rs.hp == 7, "health crate")
    director.open_crate({"pos": spot, "contents": {"kind": "buff", "status": "sponsor_overdrive", "seconds": 10.0}})
    check(rs.statuses.has("sponsor_overdrive"), "buff crate applies the status")
    check(String(opened.back()["label"]) == "Overdrive 10s", "crate payload carries its label")
    # Out of the fight nothing drops.
    incoming.clear()
    for foe in rs.current_room()["enemies"]:
        foe["hp"] = 0
    rs.current_room()["enemies"].clear()
    rs.current_room()["waves"] = []
    rs.current_room()["incoming"] = []
    rs.show["rating"] = 58.0
    director.score("kill")
    check(incoming.is_empty(), "no mid-fight drops once the room is quiet")


func _test_buffs(game, rs: Node) -> void:
    game.start_run(SEED)
    var status_system: Script = load("res://scripts/status_system.gd")
    var expected := {"sponsor_rapid_fire": "ranged_cooldown", "sponsor_overdrive": "damage_bonus",
        "sponsor_sprint": "move_speed", "sponsor_lucky": "crit_range"}
    for status in expected:
        status_system.apply("player", {"status": status, "duration": 10.0}, "sponsor")
        var stats: Array = []
        for modifier in status_system.player_modifiers():
            stats.append(String(modifier.get("stat", "")))
        check(rs.statuses.has(status) and stats.has(expected[status]),
            "%s applies %s (%s)" % [status, expected[status], stats])
    check(status_system.speed_multiplier("player") > 1.3, "sprint deal speeds the crawler up")
    var line: String = load("res://scripts/ui/hud.gd").status_line()
    check("Rapid Fire" in line and "Sprint Deal" in line, "the HUD names the buffs: " + line)
    for _i in range(99):
        status_system.tick_all(game.combat, 0.1)
    check(rs.statuses.has("sponsor_lucky"), "buffs last 10 s")
    for _i in range(3):
        status_system.tick_all(game.combat, 0.1)
    for status in expected:
        check(not rs.statuses.has(status), "%s expires" % status)
    check(status_system.player_modifiers().is_empty(), "no modifiers once the buffs expire")


func _test_live_challenge(game, rs: Node, events: Node) -> void:
    game.start_run(SEED)
    var room_id: int = _enter_normal(game, rs)
    var director = game.show_director
    resolved.clear()
    incoming.clear()
    rs.show["challenge"] = Challenges.make({"id": "combo", "text": "Reach a {target}x combo", "target": 3},
        1, room_id)
    director.score("kill")
    director.score("kill")
    check(resolved.is_empty(), "a 2x combo is not yet a 3x")
    var before: float = float(rs.show["rating"])
    director.score("kill")
    check(resolved == [["combo", true]], "the third style event wins the combo challenge")
    check(float(rs.show["rating"]) - before > 25.0, "a win is a big ratings boost (+%s)" % (float(rs.show["rating"]) - before))
    check(not incoming.is_empty() and String(incoming.back()[1]) == "challenge", "a win drops a prize crate")
    check(game.hud.banner_text == "CHALLENGE WON" or game.hud.banner_queue.any(
        func(entry): return entry["text"] == "CHALLENGE WON"), "a win gets the big banner")
    check(int(rs.telemetry["challenges_won"]) == 1, "wins are counted")
    # Failure: just the toast (no banner, no crate).
    resolved.clear()
    incoming.clear()
    rs.show["challenge"] = Challenges.make({"id": "no_damage", "text": "No damage"}, 1, room_id)
    var banners: int = game.hud.banner_queue.size()
    game.player.invulnerability = 0.0
    game.combat.hit_player(40, 6, 1, "rat_scavenger")
    check(resolved == [["no_damage", false]] and incoming.is_empty()
        and game.hud.banner_queue.size() == banners and int(rs.telemetry["challenges_failed"]) == 1,
        "a failed challenge only fails (toast, no crate, no banner)")
    # The HUD strip shows the active challenge with its progress.
    rs.show["challenge"] = Challenges.make({"id": "crit_kills", "text": "Land {target} critical kills", "target": 2},
        1, room_id)
    Challenges.observe(rs.show["challenge"], {"type": "kill", "critical": true})
    check(load("res://scripts/ui/hud.gd").challenge_line(rs.show["challenge"])
        == "SPONSOR: Land 2 critical kills  1/2", "HUD challenge line with progress")


func _test_rewards(game, rs: Node, events: Node) -> void:
    game.start_run(SEED)
    check(game.hud.clock_floats.is_empty(), "a floor's starting time is not a +Ns float")
    var room_id: int = _enter_normal(game, rs)
    # HUD: gains in one moment merge into one float; tier banners never lag.
    rs.add_time(8.0, "room_clear")
    rs.add_time(4.0, "ratings")
    check(game.hud.clock_floats.size() == 1 and game.hud.float_text(
        float(game.hud.clock_floats[0]["amount"])) == "+12s", "+8s and +4s float as +12s")
    game.hud.clock_floats.clear()
    game.hud.banner_queue.clear()
    game.hud.banner_left = 0.0
    game.hud.room_clear_left = 0.0
    game.hud.show_banner("WAVE 2/3")
    game.hud.show_banner("TRENDING!", Color.GREEN, "RATINGS UP")
    game.hud.show_banner("MUST-SEE!", Color.YELLOW, "RATINGS UP")
    check(game.hud.banner_text == "WAVE 2/3" and game.hud.banner_queue.size() == 1
        and game.hud.banner_queue[0]["text"] == "MUST-SEE!", "a newer tier banner replaces the queued one")
    var hud_script: Script = load("res://scripts/ui/hud.gd")
    check(hud_script.clock_color(61.0) != hud_script.clock_color(59.0)
        and hud_script.clock_color(59.0) != hud_script.clock_color(29.0), "clock colours: amber at 60 s, red at 30 s")
    check(hud_script.clock_label(0.0) == "PAUSED" and hud_script.clock_label(0.5) == "SLOWED"
        and hud_script.clock_label(1.0) == "COLLAPSE", "the clock says when a room pauses or slows it")
    game.hud.banner_queue.clear()
    # Ratings time on a room clear: rewards.room_clear_seconds by tier.
    rs.show["rating"] = 65.0
    rs.show["tier"] = 3
    var size: int = rs.clock_ledger.size()
    events.room_cleared.emit(room_id)
    var ratings_time := 0.0
    for entry in rs.clock_ledger.slice(size):
        if String(entry["source"]) == "ratings":
            ratings_time += float(entry["amount"])
    check(ratings_time == 7.0 or ratings_time == 10.0, "MUST-SEE clears buy 7 s (+%s)" % ratings_time)
    check(float(rs.show["floor"]["time_earned"]) == ratings_time, "the show records the time it earned")
    check(Array(rs.show["floor"]["room_ratings"]).size() == 1, "the clear is a floor-score sample")
    # The exit: credits by the floor's show score and a pick on the next floor.
    var credits: int = int(load("res://scripts/inventory.gd").credits())
    var boss_id: int = int(rs.floor["boss_id"])
    rs.boss_defeated = true
    rs.current_room_id = boss_id
    rs.visited[boss_id] = true
    game._load_room(boss_id)
    for side in rs.floor["rooms"][boss_id]["neighbors"]:
        if int(rs.floor["rooms"][boss_id]["neighbors"][side]) == int(rs.floor["exit_id"]):
            game._enter_neighbor(side)
            break
    var recap: Dictionary = game.intermission_screen.recap
    var show: Dictionary = recap.get("show", {})
    check(game.state == game.State.INTERMISSION and int(show.get("bonus_tier", -1)) >= 3
        and int(show.get("bonus_credits", 0)) >= 20 and bool(show.get("bonus_pick", false)),
        "the recap carries the ratings bonus: %s" % [show])
    check(int(load("res://scripts/inventory.gd").credits()) == credits + int(show.get("bonus_credits", 0)),
        "bonus credits are paid at the exit")
    check(int(show.get("peak_tier", 0)) >= 3, "the recap carries the floor's peak tier")
    game.descend()
    var offers: Array = []
    for entry in load("res://scripts/pickups.gd").current():
        if String(entry.get("choice_group", "")) == "ratings_bonus":
            offers.append(entry)
    check(offers.size() == 2 and rs.current_room_id == int(rs.floor["start_id"]),
        "a pick 1 of 2 waits in the next start room")
    check(float(rs.show["rating"]) == 10.0 and int(rs.show["run"]["peak_tier"]) >= 3,
        "a new floor restarts the meter; the run keeps its peak")
