extends SceneTree
## Bosses, mini-bosses and elites (gameplay rework PR 7).
## Pure checks on BossBrain (phase thresholds, seeded pattern choice, the
## no-repeat rule, telegraphs and dodge gaps of every pattern, boss and
## mini-boss assignment) and live checks on Main.tscn (roar invulnerability,
## the intro card freezing the clock, every elite modifier, summons through
## the wave system, the boss-down payout, boss sponsor challenges and bullet
## contrast on every biome palette).
## Run: godot --headless --path game --script res://tests/boss_test.gd
const BossBrain = preload("res://scripts/boss/boss_brain.gd")
const Enemies = preload("res://scripts/enemy_system.gd")
const Challenges = preload("res://scripts/show/challenges.gd")
const SEED := 424242
const FRAME := 1.0 / 60.0
const SCRIPTED := ["armored_brute", "sump_warden", "grand_marquee", "spore_matriarch", "brass_usher"]
var failures := 0
var checks := 0
var catalogue: Dictionary
var game
var rs: Node
var events: Node


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    checks += 1
    if not condition:
        failures += 1
        push_error("FAIL BOSS: " + detail)


func _run() -> void:
    catalogue = Enemies.load_catalogue()
    _test_validation()
    _test_phase_thresholds()
    _test_pattern_choice()
    _test_telegraphs_and_gaps()
    _test_assignment()
    rs = get_root().get_node("RunState")
    events = get_root().get_node("Events")
    game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    # Kills below would open the level-up screen: Game's XP award is unhooked.
    events.enemy_killed.disconnect(game._on_enemy_killed)
    game.start_run(SEED)
    _test_roar()
    _test_elites()
    _test_miniboss_live()
    _test_summons()
    _test_intro_card()
    _test_boss_down()
    _test_boss_challenges()
    _test_readability()
    events.enemy_killed.connect(game._on_enemy_killed)
    game.queue_free()
    if failures == 0:
        print("PASS (%d checks): boss scripts, phases, pattern choice, telegraphs and gaps, " % checks
            + "assignment, roar, elites, mini-bosses, summons, intro card, boss down, challenges, contrast")
    quit(1 if failures > 0 else 0)


# --- Pure framework -----------------------------------------------------------------

func _world(foe: Dictionary, player: Vector2) -> Dictionary:
    return {"player_pos": player, "player_velocity": Vector2.ZERO, "blocked": {}, "allies": [foe],
        "ai": catalogue.get("ai", {}), "defaults": BossBrain.defaults(catalogue)}


func _boss(enemy_id: String, seed_value: int = 1234) -> Dictionary:
    var definition: Dictionary = catalogue["enemies"][enemy_id]
    var foe: Dictionary = Enemies.make_instance(catalogue, enemy_id, Vector2(272, 110),
        int(definition["band"]), "", enemy_id + "_b")
    foe["rng_seed"] = seed_value
    return foe


func _test_validation() -> void:
    var problems: Array[String] = BossBrain.validate(catalogue)
    check(problems.is_empty(), "boss scripts validate: %s" % [problems])
    check(Enemies.validate_catalogue(catalogue).is_empty(), "catalogue validates with the boss scripts")
    var bosses := 0
    for id in SCRIPTED:
        var definition: Dictionary = catalogue["enemies"].get(id, {})
        check(BossBrain.is_scripted(definition), "%s is scripted" % id)
        if bool(definition.get("boss", false)):
            bosses += 1
            check(Array(BossBrain.script_for(catalogue, definition)["phases"]).size() >= 2,
                "%s has 2-3 phases" % id)
        else:
            check(Enemies.is_miniboss(definition), "%s is a mini-boss" % id)
    check(bosses == 3, "three scripted bosses (%d)" % bosses)
    # A broken script is caught: one phase, a lone pattern, no telegraph, a gapless ring.
    var broken: Dictionary = catalogue.duplicate(true)
    var script: Dictionary = broken["boss_scripts"]["scripts"]["armored_brute"]
    script["phases"] = [script["phases"][0]]
    script["phases"][0]["patterns"] = [script["phases"][0]["patterns"][0]]
    script["patterns"]["maul_combo"]["telegraph"] = 0.1
    script["patterns"]["ground_pound"]["steps"] = [{"type": "ring", "at": 0.0, "count": 40, "gaps": 0,
        "speed": 90}]
    var found: String = "\n".join(BossBrain.validate(broken))
    for needle in ["needs 2-3 phases", "at least two patterns", "telegraph 0.10", "no dodgeable gap"]:
        check(found.contains(needle), "validation reports '%s'" % needle)


func _test_phase_thresholds() -> void:
    for id in SCRIPTED:
        var definition: Dictionary = catalogue["enemies"][id]
        var script: Dictionary = BossBrain.script_for(catalogue, definition)
        var max_hp: int = int(definition["hp"])
        check(BossBrain.phase_index(script, max_hp, max_hp) == 0, "%s starts in phase 1" % id)
        var phases: Array = script["phases"]
        for i in range(1, phases.size()):
            var at: int = int(ceilf(float(phases[i]["below"]) * float(max_hp)))
            check(BossBrain.phase_index(script, at, max_hp) == i - 1
                and BossBrain.phase_index(script, at - 1, max_hp) == i,
                "%s phase %d begins just below %d%% (%d HP)" % [id, i + 1,
                    int(round(float(phases[i]["below"]) * 100.0)), at - 1])
        check(BossBrain.phase_index(script, 1, max_hp) == phases.size() - 1, "%s ends in its last phase" % id)


## The pattern sequence of `foe` over `seconds` with a circling crawler:
## [[phase, pattern], ...] (phase 2 and 3 forced at 1/3 and 2/3 of the time).
func _sequence(enemy_id: String, seed_value: int, seconds: float) -> Array:
    var foe: Dictionary = _boss(enemy_id, seed_value)
    var definition: Dictionary = catalogue["enemies"][enemy_id]
    var script: Dictionary = BossBrain.script_for(catalogue, definition)
    var phases: int = Array(script["phases"]).size()
    var frames: int = int(seconds / FRAME)
    var result: Array = []
    for frame in range(frames):
        var want: int = mini(phases - 1, int(float(frame) / float(frames) * float(phases)))
        if want > int(foe.get("phase", 0)):
            BossBrain.enter_phase(foe, want, 1.0)
        var player: Vector2 = Vector2(272, 180) + Vector2(110, 0).rotated(float(frame) * 0.013)
        for action in BossBrain.step(foe, definition, script, FRAME, _world(foe, player)):
            if String(action["type"]) == "pattern_start":
                result.append([int(foe.get("phase", 0)), String(action["pattern"])])
    return result


func _test_pattern_choice() -> void:
    for id in SCRIPTED:
        var first: Array = _sequence(id, 777, 45.0)
        var again: Array = _sequence(id, 777, 45.0)
        var other: Array = _sequence(id, 778, 45.0)
        check(first.size() >= 8, "%s runs patterns (%d in 45 s)" % [id, first.size()])
        check(first == again, "%s: the same seed replays the same patterns" % id)
        check(first != other, "%s: another seed picks other patterns" % id)
        var repeats := 0
        for i in range(1, first.size()):
            if first[i] == first[i - 1]:
                repeats += 1
        check(repeats == 0, "%s never repeats a pattern back to back (%d repeats)" % [id, repeats])
        var script: Dictionary = BossBrain.script_for(catalogue, catalogue["enemies"][id])
        var seen: Dictionary = {}
        for entry in first:
            seen["%d:%s" % entry] = true
        for i in range(Array(script["phases"]).size()):
            var used := 0
            for entry in script["phases"][i]["patterns"]:
                if seen.has("%d:%s" % [i, entry["id"]]):
                    used += 1
            check(used >= 2, "%s phase %d mixes at least two patterns (%d)" % [id, i + 1, used])
    # Candidates skip the last pattern and patterns on cooldown.
    var foe: Dictionary = _boss("sump_warden")
    var script: Dictionary = BossBrain.script_for(catalogue, catalogue["enemies"]["sump_warden"])
    var st: Dictionary = BossBrain.state(foe)
    st["last"] = "tide_spray"
    st["cooldowns"] = {"sluice_ring": 1.0}
    var ids: Array = []
    for entry in BossBrain.candidates(foe, script, 100.0, 9.0):
        ids.append(String(entry["id"]))
    check(ids == ["flood_pulse"], "candidates skip the last pattern and cooldowns (%s)" % [ids])
    BossBrain.force_pattern(foe, "sluice_ring")
    check(BossBrain.choose_pattern(foe, script, 100.0) == "sluice_ring", "a forced pattern wins once")


## Runs pattern `pattern_id` of `enemy_id` once; returns the record:
## {telegraph_frames, shapes (kinds while telegraphing), bullets: [volleys of
## angles], waves: [...], beams, hazards, ended}.
func _run_pattern(enemy_id: String, phase: int, pattern_id: String) -> Dictionary:
    var foe: Dictionary = _boss(enemy_id, 99)
    var definition: Dictionary = catalogue["enemies"][enemy_id]
    var script: Dictionary = BossBrain.script_for(catalogue, definition)
    foe["phase"] = phase
    BossBrain.force_pattern(foe, pattern_id)
    var record := {"telegraph_frames": 0, "shapes": [], "bullets": [], "waves": [], "beams": 0,
        "hazards": [], "ended": false, "started": false}
    var player := Vector2(150, 220)
    for _frame in range(int(12.0 / FRAME)):
        for action in BossBrain.step(foe, definition, script, FRAME, _world(foe, player)):
            match String(action["type"]):
                "pattern_start":
                    record["started"] = true
                "pattern_end":
                    record["ended"] = true
                "bullets":
                    var angles: Array = []
                    for bullet in action["bullets"]:
                        angles.append(rad_to_deg(Vector2(bullet["dir"]).angle()))
                    record["bullets"].append(angles)
                "shockwaves":
                    record["waves"].append_array(action["waves"])
                "beam":
                    record["beams"] += 1
                "hazards":
                    record["hazards"].append_array(action["entries"])
        var st: Dictionary = BossBrain.state(foe)
        if String(st["mode"]) == "telegraph":
            record["telegraph_frames"] += 1
            for shape in st["telegraphs"]:
                if not record["shapes"].has(String(shape["kind"])):
                    record["shapes"].append(String(shape["kind"]))
        if bool(record["ended"]):
            break
    return record


func _test_telegraphs_and_gaps() -> void:
    var min_gap: float = float(BossBrain.defaults(catalogue).get("min_gap_px", 24.0))
    var area_min: float = float(catalogue.get("ai", {}).get("area_min_wind_up", 0.4))
    var arena: float = 544.0 * 288.0
    var total := 0
    for id in SCRIPTED:
        var script: Dictionary = BossBrain.script_for(catalogue, catalogue["enemies"][id])
        for pattern_id in script["patterns"].keys():
            var spec: Dictionary = script["patterns"][pattern_id]
            var phase := 0
            for i in range(Array(script["phases"]).size()):
                for entry in script["phases"][i]["patterns"]:
                    if String(entry["id"]) == pattern_id:
                        phase = i
            var label: String = "%s.%s" % [id, pattern_id]
            var record: Dictionary = _run_pattern(id, phase, pattern_id)
            total += 1
            check(bool(record["started"]) and bool(record["ended"]), "%s runs to its end" % label)
            check(float(record["telegraph_frames"]) * FRAME >= maxf(area_min, float(spec["telegraph"])) - 2.0 * FRAME,
                "%s telegraphs for %.2f s (%d frames)" % [label, float(spec["telegraph"]), record["telegraph_frames"]])
            for step_spec in spec["steps"]:
                var kind: String = String(step_spec["type"])
                if ["ring", "fan", "spiral", "beam", "slam", "swipe", "charge"].has(kind):
                    check(record["shapes"].has(kind), "%s draws a %s telegraph (%s)" % [label, kind, record["shapes"]])
                var report: Dictionary = BossBrain.gap_report(step_spec, min_gap)
                check(bool(report["ok"]), "%s %s leaves a gap (%s %.1f px)" % [label, kind, report["detail"],
                    float(report["min_gap_px"])])
            # Every volley actually fired leaves an empty arc the crawler fits through.
            for angles in record["bullets"]:
                check(BossBrain.widest_gap_px(angles, 60.0) >= min_gap,
                    "%s volley of %d leaves a %.0f px gap" % [label, angles.size(), BossBrain.widest_gap_px(angles, 60.0)])
            for wave in record["waves"]:
                check(float(wave.get("gap", 0.0)) > 0.0, "%s shockwave has a gap" % label)
            var covered := 0.0
            for entry in record["hazards"]:
                var radius: float = maxf(float(entry.get("radius", 0.0)), float(entry.get("grow_to", 0.0)))
                covered += PI * radius * radius
            check(covered <= 0.4 * arena, "%s ground hazards leave the arena open (%.0f%%)" % [label,
                covered / arena * 100.0])
    check(total >= 30, "every pattern checked (%d)" % total)


func _test_assignment() -> void:
    var expected := {1: "armored_brute", 2: "armored_brute", 3: "sump_warden", 4: "sump_warden",
        5: "grand_marquee", 6: "grand_marquee"}
    for depth in expected.keys():
        var rng := RandomNumberGenerator.new()
        rng.seed = 5 + depth
        var plan: Dictionary = Enemies.compose_waves(catalogue, "boss", depth, rng)
        var ids: Array = []
        for pick in plan["picks"]:
            ids.append(String(pick["id"]))
        check(ids == [expected[depth]], "depth %d boss room holds %s alone (%s)" % [depth, expected[depth], ids])
    # Mini-bosses: challenge rooms on floor 3+ only, from the depth pool.
    var counts := {}
    for depth in range(1, 7):
        for kind in ["normal", "challenge", "elite", "treasure"]:
            var minis := 0
            for i in range(60):
                var rng := RandomNumberGenerator.new()
                rng.seed = 1000 * depth + i
                if not Enemies.roll_miniboss(catalogue, kind, depth, rng).is_empty():
                    minis += 1
            counts["%s@%d" % [kind, depth]] = minis
            if kind != "challenge" or depth < 3:
                check(minis == 0, "no mini-boss in %s rooms at depth %d (%d)" % [kind, depth, minis])
            else:
                check(minis > 20 and minis < 60, "challenge rooms at depth %d bring a mini-boss often (%d/60)" % [
                    depth, minis])
    check(Enemies.miniboss_options(catalogue, 3) == ["spore_matriarch"]
        and Enemies.miniboss_options(catalogue, 5).has("brass_usher"), "mini-boss pool by depth")
    check(Enemies.modifier_options(catalogue, 1).size() == 4 and Enemies.modifier_options(catalogue, 3).size() == 8,
        "elite modifiers unlock by depth (%s)" % [Enemies.modifier_options(catalogue, 3)])


# --- Live -------------------------------------------------------------------------

func _arena(foes: Array, player_pos: Vector2) -> Array:
    var room: Dictionary = rs.current_room()
    room["blocked"] = {}
    room["props"] = []
    room["enemies"] = foes
    room["incoming"] = []
    game.combat.hazards.clear()
    game.combat.projectiles.clear()
    game.combat.bosses.clear()
    game.player.world_position = player_pos
    game.player.invulnerability = 0.0
    rs.hp = 500
    rs.max_hp = maxi(rs.max_hp, 500)
    rs.ac = -100
    return room["enemies"]


func _spawn(enemy_id: String, pos: Vector2, band: int = 1, elite: String = "", id: String = "") -> Dictionary:
    var foe: Dictionary = Enemies.make_instance(game.catalogue, enemy_id, pos, band, elite,
        id if id != "" else "%s_t" % enemy_id)
    foe["attack_cooldown"] = 0.0
    foe["dormant"] = 0.0
    return foe


func _step(seconds: float, keep_safe: bool = true) -> void:
    var elapsed := 0.0
    while elapsed < seconds - 0.0001:
        if keep_safe:
            rs.hp = 500
        game.combat.update_projectiles(FRAME)
        game.combat.update_enemies(FRAME)
        game.combat.update_hazards(FRAME)
        elapsed += FRAME


func _test_roar() -> void:
    var brute: Dictionary = _spawn("armored_brute", Vector2(272, 144), 1, "", "roar_brute")
    _arena([brute], Vector2(80, 60))
    _step(0.5)
    var full: int = int(brute["max_hp"])
    check(int(brute["phase"]) == 0 and int(brute["hp"]) == full and full == 520,
        "the brute fights in phase 1 at 520 HP (%d)" % full)
    var changes: Array = []
    var listener := func(_id, _def, phase, info): changes.append([phase, info])
    events.boss_phase_changed.connect(listener)
    game.combat.projectiles.append({"pos": Vector2(200, 200), "velocity": Vector2.ZERO, "ttl": 3.0,
        "owner": "enemy", "die": 4, "bonus": 0, "source": "armored_brute", "boss_bullet": true,
        "pattern_owner": "roar_brute"})
    # Phase 2 starts below 60 %: one point past the threshold.
    var to_phase_two: int = full - int(ceil(0.6 * float(full))) + 1
    game.combat.apply_damage(brute, to_phase_two, {"source": "player"})
    check(int(brute["phase"]) == 1 and changes.size() == 1, "%d damage starts phase 2 (%d HP)" % [to_phase_two, int(brute["hp"])])
    check(changes.size() == 1 and bool(changes[0][1]["no_hit"]) and not bool(changes[0][1]["final"]),
        "the phase info reports a no-hit, non-final phase")
    check(game.combat.projectiles.is_empty(), "the roar clears the boss's bullets")
    var roar: float = float(BossBrain.defaults(game.catalogue)["roar_seconds"])
    var hp: int = int(brute["hp"])
    var patterns := 0
    var blocked := 0
    var frames: int = int((roar - 0.1) / FRAME)
    for frame in range(frames):
        if frame % 12 == 0 and game.combat.apply_damage(brute, 9, {"source": "player"}) == 0:
            blocked += 1
        _step(FRAME)
        if String(brute["boss_state"]["mode"]) != "roar":
            patterns += 1
    check(blocked == int(ceilf(float(frames) / 12.0)), "every hit during the roar is blocked (%d)" % blocked)
    check(int(brute["hp"]) == hp and patterns == 0, "the roar holds for %.1f s without damage or patterns" % roar)
    _step(0.25)
    check(String(brute["boss_state"]["mode"]) != "roar" and float(brute["invulnerable"]) <= 0.0,
        "the roar ends")
    check(game.combat.apply_damage(brute, 5, {"source": "player"}) > 0, "the boss takes damage after the roar")
    game.combat.apply_damage(brute, int(brute["hp"]) - int(0.25 * float(full)), {"source": "player"})
    check(int(brute["phase"]) == 2 and changes.size() == 2 and bool(changes[1][1]["final"]),
        "the last phase is flagged final")
    # A stunned boss takes extra damage.
    brute["invulnerable"] = 0.0
    brute["boss_state"]["mode"] = "stunned"
    var before: int = int(brute["hp"])
    game.combat.apply_damage(brute, 8, {"source": "player"})
    check(before - int(brute["hp"]) == 10, "a stunned boss takes x1.25 (%d)" % (before - int(brute["hp"])))
    events.boss_phase_changed.disconnect(listener)


func _test_elites() -> void:
    var spotted: Array = []
    var announced: Array = []
    var on_spot := func(id, modifier): spotted.append([id, modifier])
    var on_announce := func(trigger, context): announced.append([trigger, context])
    events.elite_spotted.connect(on_spot)
    events.announcement_requested.connect(on_announce)
    var mods: Dictionary = game.catalogue["elites"]["modifiers"]
    check(mods.size() >= 6, "at least six elite modifiers (%d)" % mods.size())
    for mod_id in mods.keys():
        var mod: Dictionary = mods[mod_id]
        check(String(mod.get("icon", "")) != "" and String(mod.get("callout", "")).contains("{enemy}")
            and String(mod.get("tint", "")) != "", "%s has an icon, a tint and a callout" % mod_id)

    # Callouts: one per elite, when it wakes.
    var rat: Dictionary = _spawn("rat_scavenger", Vector2(300, 150), 2, "volatile", "callout_rat")
    _arena([rat], Vector2(80, 60))
    _step(0.2)
    _step(0.2)
    var calls := 0
    for entry in announced:
        if String(entry[0]) == "elite_spotted":
            calls += 1
    check(spotted.size() == 1 and calls == 1, "an elite is called out once (%d, %d)" % [spotted.size(), calls])

    # Volatile: a death burst.
    game.combat.apply_damage(rat, 999, {"source": "player"})
    check(game.combat.hazards.size() == 1, "volatile: a death burst")

    # Splitting: two smaller copies.
    var splitter: Dictionary = _spawn("rat_scavenger", Vector2(300, 150), 2, "splitting", "split_rat")
    var foes: Array = _arena([splitter], Vector2(80, 60))
    game.combat.apply_damage(splitter, 999, {"source": "player"})
    var children: Array = []
    for foe in foes:
        if bool(foe.get("split_child", false)):
            children.append(foe)
    check(children.size() == 2 and int(children[0]["max_hp"]) < int(splitter["max_hp"])
        and float(children[0]["radius"]) < float(splitter["radius"]), "splitting: two smaller copies")

    # Overclocked: faster, shorter cooldowns and wind-ups, afterimages.
    var plain: Dictionary = _spawn("rat_scavenger", Vector2(300, 150), 2)
    var fast: Dictionary = _spawn("rat_scavenger", Vector2(300, 150), 2, "overclocked", "fast_rat")
    check(float(fast["speed"]) > float(plain["speed"]) * 1.2 and float(fast["cooldown_mult"]) < 1.0
        and float(fast["wind_up_mult"]) < 1.0, "overclocked: speed, cooldown and wind-up")
    _arena([fast], Vector2(60, 60))
    _step(0.5)
    check(Array(fast.get("trail", [])).size() >= 2, "overclocked: afterimages trail it")

    # Riot shield: turns toward the crawler at its turn rate and blocks the front.
    var shield: Dictionary = _spawn("rat_scavenger", Vector2(300, 150), 2, "riot_shield", "shield_rat")
    shield["guard_aim"] = Vector2.RIGHT
    _arena([shield], Vector2(100, 150))
    game.combat.elites.update(0.5)
    var turned: float = rad_to_deg(Vector2.RIGHT.angle_to(Vector2(shield["guard_aim"])))
    var rate: float = float(mods["riot_shield"]["guard"]["turn_rate"])
    check(absf(absf(turned) - rate * 0.5) < 1.0, "riot shield turns %.0f deg in 0.5 s (%.0f)" % [rate * 0.5, turned])
    shield["guard_aim"] = Vector2.LEFT
    var hp: int = int(shield["hp"])
    game.combat.apply_damage(shield, 20, {"source": "player", "direction": Vector2.RIGHT})
    var front: int = hp - int(shield["hp"])
    hp = int(shield["hp"])
    game.combat.apply_damage(shield, 20, {"source": "player", "direction": Vector2.LEFT})
    var back: int = hp - int(shield["hp"])
    check(front * 3 < back, "riot shield: a frontal hit does %d, a flank hit %d" % [front, back])

    # Leeching: heals from its hits and from dying allies nearby.
    var leech: Dictionary = _spawn("rat_scavenger", Vector2(300, 150), 2, "leeching", "leech_rat")
    var ally: Dictionary = _spawn("rat_scavenger", Vector2(320, 150), 2, "", "leech_ally")
    _arena([leech, ally], Vector2(80, 60))
    leech["hp"] = int(leech["max_hp"]) - 12
    game.combat.elites.on_player_hit(leech, 3)
    check(int(leech["hp"]) == int(leech["max_hp"]) - 6, "leeching: heals twice the damage it deals")
    leech["hp"] = 5
    game.combat.apply_damage(ally, 999, {"source": "player"})
    check(int(leech["hp"]) > 5, "leeching: feeds on an ally's death (%d)" % int(leech["hp"]))

    # Blinking: marks a spot near the crawler, then teleports there.
    var blinker: Dictionary = _spawn("rat_scavenger", Vector2(420, 220), 2, "blinking", "blink_rat")
    _arena([blinker], Vector2(150, 120))
    blinker["blink_timer"] = 0.05
    blinker["attack_cooldown"] = 99.0
    var start: Vector2 = blinker["pos"]
    var marked := false
    for _i in range(90):
        game.combat.elites.update(FRAME)
        if not Dictionary(blinker.get("blink_to", {})).is_empty():
            marked = true
    check(marked and Vector2(blinker["pos"]) != start, "blinking: telegraphs, then teleports")
    var near: float = Vector2(blinker["pos"]).distance_to(game.player.world_position)
    check(near >= 55.0 and near <= 89.0, "blinking: lands 56-88 px from the crawler (%.0f)" % near)

    # Copycat: answers a shot with a mirror shot after a tell.
    var copycat: Dictionary = _spawn("rat_scavenger", Vector2(300, 150), 2, "copycat", "copy_rat")
    _arena([copycat], Vector2(100, 150))
    game.combat.elites.on_player_fired()
    check(float(copycat.get("mirror_tell", 0.0)) > 0.0 and game.combat.projectiles.is_empty(),
        "copycat: a tell before the answer")
    for _i in range(30):
        game.combat.elites.update(FRAME)
    var mirrored := 0
    for bullet in game.combat.projectiles:
        if String(bullet.get("style", "")) == "mirror" and Vector2(bullet["velocity"]).x < 0.0:
            mirrored += 1
    check(mirrored == 1, "copycat: one mirror shot aimed at the crawler (%d)" % mirrored)

    # Rallying: allies in range move and attack faster and hit harder.
    var leader: Dictionary = _spawn("rat_scavenger", Vector2(300, 150), 2, "rallying", "rally_rat")
    var close: Dictionary = _spawn("rat_scavenger", Vector2(340, 150), 2, "", "rally_close")
    var far: Dictionary = _spawn("rat_scavenger", Vector2(520, 270), 2, "", "rally_far")
    _arena([leader, close, far], Vector2(80, 60))
    game.combat.elites.update(FRAME)
    check(bool(close["rallied"]) and float(close["rally_speed"]) > 1.0 and int(close["rally_bonus"]) > 0
        and not bool(far["rallied"]) and Array(leader["rally_links"]) == ["rally_close"],
        "rallying: buffs allies in range only")
    game.combat.apply_damage(leader, 999, {"source": "player"})
    game.combat.elites.update(FRAME)
    check(not bool(close["rallied"]), "rallying: the buff ends with the leader")
    events.elite_spotted.disconnect(on_spot)
    events.announcement_requested.disconnect(on_announce)


func _test_miniboss_live() -> void:
    var seen: Array = []
    var scored: Array = []
    var on_seen := func(id, definition): seen.append(definition)
    var on_score := func(kind, _points, _info): scored.append(kind)
    events.miniboss_spotted.connect(on_seen)
    events.style_scored.connect(on_score)
    var mini: Dictionary = _spawn("spore_matriarch", Vector2(300, 150), 2, "", "mini_t")
    check(bool(mini["miniboss"]) and BossBrain.is_scripted(game.catalogue["enemies"]["spore_matriarch"]),
        "the matriarch is a scripted mini-boss")
    _arena([mini], Vector2(80, 60))
    _step(0.1)
    _step(0.1)
    check(seen == ["spore_matriarch"], "a mini-boss is announced once (%s)" % [seen])
    var phases: Array = []
    var on_phase := func(_id, _def, phase, info): phases.append([phase, bool(info["boss"])])
    events.boss_phase_changed.connect(on_phase)
    game.combat.apply_damage(mini, int(mini["max_hp"]) / 2 + 1, {"source": "player"})
    check(phases == [[1, false]], "a mini-boss has a second phase (%s)" % [phases])
    var roar: float = float(mini["invulnerable"])
    check(roar > 0.0 and roar < float(BossBrain.defaults(game.catalogue)["roar_seconds"]),
        "a mini-boss roars shorter (%.2f s)" % roar)
    _step(1.0)
    game.combat.apply_damage(mini, 999, {"source": "player"})
    check(scored.has("miniboss_kill"), "a mini-boss kill scores ratings (%s)" % [scored])
    events.miniboss_spotted.disconnect(on_seen)
    events.style_scored.disconnect(on_score)
    events.boss_phase_changed.disconnect(on_phase)


func _test_summons() -> void:
    var warden: Dictionary = _spawn("sump_warden", Vector2(272, 120), 2, "", "summon_warden")
    _arena([warden], Vector2(272, 250))
    warden["phase"] = 1
    var script: Dictionary = BossBrain.script_for(game.catalogue, game.catalogue["enemies"]["sump_warden"])
    var spec: Dictionary = script["patterns"]["drain_call"]["steps"][0]
    var placed: int = game.combat.bosses.summon_wave(warden, spec)
    var incoming: Array = rs.current_room()["incoming"]
    check(placed >= 1 and incoming.size() == placed, "summons arrive through the wave system (%d)" % placed)
    var clear := true
    for entry in incoming:
        if Vector2(entry["pos"]).distance_to(game.player.world_position) < 64.0 or float(entry["left"]) <= 0.0:
            clear = false
    check(clear, "summon sigils telegraph away from the crawler")
    var again: int = game.combat.bosses.summon_wave(warden, spec)
    check(placed + again <= int(spec.get("cap", 4)), "summons respect the cap (%d)" % (placed + again))
    game.combat.apply_damage(warden, 9999, {"source": "player"})
    check(Array(rs.current_room()["incoming"]).is_empty(), "the boss's pending summons die with it")


## Puts the run in its boss room (boss alive) the way a door would.
func _enter_boss_room() -> Dictionary:
    var boss_id: int = int(rs.floor["boss_id"])
    rs.boss_defeated = false
    rs.current_room_id = boss_id
    rs.visited[boss_id] = true
    game.combat.clear_projectiles()
    game.combat.clear_hazards()
    game._load_room(boss_id)
    game.player.world_position = Vector2(272, 260)
    events.room_entered.emit(boss_id, "boss", {"room_id": boss_id, "room_kind": "boss"}, true)
    return game.boss_director.live_boss()


func _test_intro_card() -> void:
    var cards: Array = []
    var ended: Array = []
    var on_card := func(definition, card): cards.append([definition, card])
    var on_end := func(definition): ended.append(definition)
    events.boss_intro_started.connect(on_card)
    events.boss_intro_ended.connect(on_end)
    game._change_state(game.State.RUNNING)
    # PR 8: the first walk-in heals touch_up_ratio of the missing HP.
    var ratio: float = float(BossBrain.defaults(game.catalogue).get("touch_up_ratio", 0.0))
    rs.hp = 4
    var missing: int = rs.max_hp - rs.hp
    var boss: Dictionary = _enter_boss_room()
    check(ratio > 0.0 and rs.hp == 4 + int(ceil(float(missing) * ratio)),
        "the pre-show touch-up heals %.0f %% of the missing HP (%d/%d)" % [ratio * 100.0, rs.hp, rs.max_hp])
    var healed_hp: int = rs.hp
    events.room_entered.emit(int(rs.floor["boss_id"]), "boss", {}, false)
    check(rs.hp == healed_hp, "walking back in heals nothing")
    game._change_state(game.State.RUNNING)
    cards.clear()
    boss = _enter_boss_room()
    check(not boss.is_empty() and String(boss["definition"]) == "armored_brute", "floor 1's boss is the brute")
    check(game.state == game.State.BOSS_INTRO and cards.size() == 1, "entering the boss room opens the card")
    if cards.size() == 1:
        var card: Dictionary = cards[0][1]
        check(String(card["title"]) == "THE ARMORED BRUTE" and String(card["sponsor"]) != ""
            and String(card["epithet"]) != "" and is_equal_approx(float(card["seconds"]), 1.5),
            "the card has a title, an epithet, a sponsor and 1.5 s (%s)" % [card])
    var clock: float = rs.clock
    var pos: Vector2 = boss["pos"]
    for _i in range(int(1.2 / FRAME)):
        game._physics_process(FRAME)
    check(game.state == game.State.BOSS_INTRO and is_equal_approx(rs.clock, clock)
        and Vector2(boss["pos"]) == pos and String(boss["boss_state"]["mode"] if boss.has("boss_state") else "idle") == "idle",
        "the card freezes the clock and the boss")
    for _i in range(int(0.4 / FRAME)):
        game._physics_process(FRAME)
    check(game.state == game.State.RUNNING and ended == ["armored_brute"], "the card closes after 1.5 s")
    for _i in range(30):
        game._physics_process(FRAME)
    check(rs.clock < clock, "the clock runs once the fight starts")
    check(game.boss_director.fighting and game.boss_director.fight_time > 0.3, "the fight clock runs")
    # The posted challenge comes from the boss's script.
    var challenge: Dictionary = game.show_director.challenge()
    check(not challenge.is_empty() and bool(challenge.get("boss", false))
        and Challenges.BOSS_TYPES.has(String(challenge["id"])), "the boss room posts a boss challenge (%s)" % [challenge])
    events.boss_intro_started.disconnect(on_card)
    events.boss_intro_ended.disconnect(on_end)


func _test_boss_down() -> void:
    var downs: Array = []
    var scored: Array = []
    var on_down := func(definition, info): downs.append([definition, info])
    var on_score := func(kind, points, _info): scored.append([kind, points])
    events.boss_down.connect(on_down)
    events.style_scored.connect(on_score)
    var boss: Dictionary = game.boss_director.live_boss()
    check(not boss.is_empty(), "the boss is still up")
    if boss.is_empty():
        return
    # Phase 1 without a hit, then the kill.
    rs.hp = 500
    boss["invulnerable"] = 0.0
    game.combat.apply_damage(boss, int(boss["hp"]) - 85, {"source": "player"})
    boss["invulnerable"] = 0.0
    var clock: float = rs.clock
    rs.show["rating"] = 10.0
    var ledger_start: int = rs.clock_ledger.size()
    var rating: float = float(rs.show["rating"])
    var pickups_before: int = load("res://scripts/pickups.gd").list(rs.current_room_id).size()
    events.enemy_killed.connect(game._on_enemy_killed)
    game.combat.apply_damage(boss, 9999, {"source": "player", "slot": "melee"})
    events.enemy_killed.disconnect(game._on_enemy_killed)
    var kinds: Array = []
    for entry in scored:
        kinds.append(entry[0])
    check(downs.size() == 1, "Events.boss_down fires once")
    if downs.size() == 1:
        var info: Dictionary = downs[0][1]
        var bonus: float = 10.0 + 2.0 * float(maxi(0, rs.depth - 1))
        var booked := 0.0
        for entry in rs.clock_ledger.slice(ledger_start):
            if String(entry.get("reason", "")) == "boss_down":
                booked += float(entry.get("amount", 0.0))
        check(is_equal_approx(float(info["time_bonus"]), bonus) and is_equal_approx(booked, bonus)
            and rs.clock - clock >= bonus - 0.01,
            "boss down adds %.0f s to the clock (%.1f booked, %s)" % [bonus, booked, rs.clock_ledger.slice(-3)])
        check(int(info["clean_phases"]) >= 1 and bool(info["melee"]) and float(info["ratings"]) > 0.0,
            "the payout counts clean phases and the melee finish (%s)" % [info])
    check(kinds.has("boss_down") and kinds.has("boss_no_hit_phase"), "ratings for the down and the clean phase (%s)" % [kinds])
    check(float(rs.show["rating"]) > rating, "the meter climbs (%.1f -> %.1f, %s)" % [rating, float(rs.show["rating"]), scored])
    check(is_equal_approx(game.combat.fx.slowmo_left, 0.5) and game.combat.fx.slowmo_scale < 0.5,
        "0.5 s of slow motion")
    var step: float = game.combat.fx.consume(0.1)
    check(step < 0.06, "slow motion slows the simulation (%.3f of 0.1 s)" % step)
    var boxes := 0
    for pickup in load("res://scripts/pickups.gd").list(rs.current_room_id):
        if String(pickup["id"]) == "loot_box":
            boxes += 1
    check(boxes == 1 and load("res://scripts/pickups.gd").list(rs.current_room_id).size() > pickups_before,
        "a loot box drops")
    check(rs.boss_defeated and not game.boss_director.fighting, "the fight is over")
    var hud = game.hud
    var banners: Array = [String(hud.banner_text)]
    for queued in hud.banner_queue:
        banners.append(String(queued["text"]))
    check(banners.has("BOSS DOWN") and float(hud.room_clear_left) <= 0.0,
        "BOSS DOWN replaces ROOM CLEAR (%s, %.2f)" % [banners, float(hud.room_clear_left)])
    events.boss_down.disconnect(on_down)
    events.style_scored.disconnect(on_score)


func _test_boss_challenges() -> void:
    for id in ["armored_brute", "sump_warden", "grand_marquee"]:
        var script: Dictionary = BossBrain.script_for(game.catalogue, game.catalogue["enemies"][id])
        var entries: Array = script.get("challenges", [])
        check(entries.size() >= 2, "%s has sponsor challenges" % id)
        for entry in entries:
            check(String(entry.get("sponsor", "")) != "" and Challenges.BOSS_TYPES.has(String(entry["type"])),
                "%s challenge '%s' names a sponsor" % [id, entry.get("id", "")])
        var a: Dictionary = Challenges.roll_boss(entries, 11, 2, 4)
        check(a == Challenges.roll_boss(entries, 11, 2, 4) and bool(a["boss"]) and not String(a["text"]).contains("{"),
            "%s challenge rolls are seeded and filled in (%s)" % [id, a.get("text", "")])
    var no_hit: Dictionary = Challenges.make({"id": "boss_no_hit_phase", "text": "x"}, 2, 1)
    check(Challenges.observe(no_hit, {"type": "boss_phase_end", "no_hit": false}) == "active"
        and Challenges.observe(no_hit, {"type": "boss_phase_end", "no_hit": true}) == "success",
        "boss_no_hit_phase wins on a clean phase")
    var speed: Dictionary = Challenges.make({"id": "boss_speed_phase", "text": "x", "target": 15}, 2, 1)
    speed["target"] = 15
    check(Challenges.observe(speed, {"type": "boss_phase_end", "phase": 0, "seconds": 18.0}) == "failed",
        "boss_speed_phase fails a slow first phase")
    var dodges: Dictionary = Challenges.make({"id": "boss_dodges", "text": "x", "target": 2}, 2, 1)
    dodges["target"] = 2
    Challenges.observe(dodges, {"type": "boss_pattern", "clean": true})
    check(Challenges.observe(dodges, {"type": "boss_pattern", "clean": true}) == "success",
        "boss_dodges counts clean patterns")
    var melee: Dictionary = Challenges.make({"id": "boss_melee_finish", "text": "x"}, 2, 1)
    check(Challenges.observe(melee, {"type": "kill", "boss": false, "melee": true}) == "active"
        and Challenges.observe(melee, {"type": "kill", "boss": true, "melee": false}) == "failed",
        "boss_melee_finish needs a melee kill of the boss")


## WCAG relative luminance.
func _lum(color: Color) -> float:
    var parts: Array = []
    for c in [color.r, color.g, color.b]:
        parts.append(c / 12.92 if c <= 0.03928 else pow((c + 0.055) / 1.055, 2.4))
    return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]


func _contrast(a: Color, b: Color) -> float:
    var la: float = _lum(a)
    var lb: float = _lum(b)
    return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


## Boss bullets read on every biome: on any palette colour one of the
## bullet's rings (dark rim, saturated body, light core) stands out by 3:1.
func _test_readability() -> void:
    var biomes: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/biomes.json"))["biomes"]
    var styles: Dictionary = BossBrain.defaults(game.catalogue)["styles"]
    styles["mirror"] = {"rim": "#1a0418", "body": "#ff6fd8", "core": "#ffffff"}
    var worst := 99.0
    var worst_at := ""
    for style_id in styles.keys():
        var style: Dictionary = styles[style_id]
        for biome_id in biomes.keys():
            var palette: Dictionary = biomes[biome_id].get("palette", {})
            for key in palette.keys():
                var colours: Array = palette[key] if palette[key] is Array else [palette[key]]
                for hex in colours:
                    var floor_colour := Color(String(hex))
                    var best: float = maxf(maxf(_contrast(Color(String(style["rim"])), floor_colour),
                        _contrast(Color(String(style["body"])), floor_colour)),
                        _contrast(Color(String(style["core"])), floor_colour))
                    if best < worst:
                        worst = best
                        worst_at = "%s on %s.%s %s" % [style_id, biome_id, key, hex]
    check(worst >= 3.0, "boss bullets stand out 3:1 on every biome colour (worst %.2f: %s)" % [worst, worst_at])
