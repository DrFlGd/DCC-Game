extends SceneTree
## Enemy roster, encounter budgets and the pure enemy state machine.
## Run: godot --headless --path game --script res://tests/enemies_test.gd
## Pure logic only: enemy_system.gd never references the autoloads, so it is
## preloaded. Live combat resolution is covered by enemy_combat_test.gd.
const Enemies = preload("res://scripts/enemy_system.gd")
const Generator = preload("res://scripts/floor_generator.gd")
const Contents = preload("res://scripts/room_contents.gd")
const SEEDS := 20
var failures := 0
var catalogue: Dictionary = {}


func _initialize() -> void:
    catalogue = Enemies.load_catalogue()
    _test_shipped_catalogue()
    _test_broken_records()
    _test_budgets_and_composition()
    _test_boss_and_elite_rooms()
    _test_spawn_constraints()
    _test_scaling_and_elites()
    _test_phases()
    _test_geometry()
    _test_state_machine()
    _test_tempo_data()
    _test_separation()
    _test_flanking_and_strafing()
    if failures == 0:
        print("PASS: enemy schema v2, roster, budgets, composition, spawns, scaling, phases, AI timing, tempo, separation, flanking")
    quit(1 if failures > 0 else 0)


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL ENEMIES: " + detail)


func has_problem(problems: Array[String], fragment: String) -> bool:
    for problem in problems:
        if problem.contains(fragment):
            return true
    return false


func _test_shipped_catalogue() -> void:
    var problems: Array[String] = Enemies.validate_catalogue(catalogue)
    check(problems.is_empty(), "shipped catalogue validates: %s" % [problems])
    check(int(catalogue["schema_version"]) == 2, "schema_version 2")
    var defs: Dictionary = catalogue["enemies"]
    var normal_roles: Dictionary = {}
    var normals := 0
    var bosses: Array = []
    for enemy_id in defs:
        var data: Dictionary = defs[enemy_id]
        if bool(data["boss"]):
            bosses.append(enemy_id)
            check(data["phases"].size() >= 2, "%s has at least two phases" % enemy_id)
        elif not bool(data.get("summon_only", false)):
            normals += 1
            normal_roles[data["role"]] = true
        var minimum: float = float(Enemies.band_rules(catalogue, int(data["band"]))["min_wind_up"])
        for attack in data["attacks"]:
            check(float(attack["wind_up"]) >= minimum - 0.0001,
                "%s.%s wind-up >= the band minimum %.2f s" % [enemy_id, attack["id"], minimum])
        var sheet: Dictionary = Enemies.sheet_info(catalogue, String(data["sprite"]))
        var texture: Texture2D = load(String(sheet["path"])) as Texture2D
        check(texture != null, "%s sprite sheet loads" % enemy_id)
        if texture != null:
            check(texture.get_size() == Vector2(sheet["frame"].x * 8, sheet["frame"].y),
                "%s sheet is 8 frames of the declared size" % enemy_id)
    check(normals >= 8, "at least 8 normal archetypes (got %d)" % normals)
    check(normal_roles.size() >= 6, "normal archetypes span 6+ roles: %s" % [normal_roles.keys()])
    check(bosses.size() == 2 and "armored_brute" in bosses and "sump_warden" in bosses,
        "two bosses: %s" % [bosses])
    check(defs["sump_warden"]["phases"].size() == 3, "sump warden has three phases")
    check(catalogue["elites"]["modifiers"].size() >= 2, "two elite modifiers")
    for rat in ["rat_scavenger", "spitting_rat", "hulking_rat"]:
        check(int(defs[rat]["band"]) == 1, rat + " is band I")
    check(Enemies.max_hit(defs["hulking_rat"], Enemies.attack_by_id(defs["hulking_rat"], "claw")) == 7,
        "hulking claw retuned to max 7")
    check(Enemies.max_hit(defs["armored_brute"], Enemies.attack_by_id(defs["armored_brute"], "maul")) == 10,
        "brute maul retuned to max 10")
    check("beast" in defs["rat_scavenger"]["tags"] and "armored" in defs["rubble_golem"]["tags"],
        "target_tag tags present")


func _test_broken_records() -> void:
    var broken: Dictionary = catalogue.duplicate(true)
    var rat: Dictionary = broken["enemies"]["rat_scavenger"]
    rat["behavior"]["mode"] = "teleport"
    rat["abilities"] = ["laser_eyes"]
    rat["attacks"][0]["wind_up"] = 0.1
    rat["attacks"][0]["telegraph"] = "line"
    rat["role"] = "sniper"
    rat["phases"] = [{"below": 1.0, "attacks": ["bite"]}]
    rat["resistances"] = {"cold": 0.5}
    rat["attacks"][0]["damage_bonus"] = 9
    broken["enemies"]["spitting_rat"]["attacks"][0]["projectile_speed"] = 400
    broken["enemies"]["spitting_rat"]["attacks"][0]["type"] = "beam"
    broken["enemies"]["nest_mother"]["attacks"][0]["summon"]["id"] = "rat_scavenger"
    broken["enemies"]["sump_warden"]["phases"][1]["attacks"].append("tsunami")
    broken["enemies"]["spore_puffer"].erase("threat")
    broken["enemies"]["lobber"]["abilities"] = []
    var problems: Array[String] = Enemies.validate_catalogue(broken)
    check(has_problem(problems, "rat_scavenger: unknown behavior mode 'teleport'"),
        "unknown behaviour id fails with a clear message: %s" % [problems])
    check(has_problem(problems, "unknown ability 'laser_eyes'"), "unknown ability rejected")
    check(has_problem(problems, "rat_scavenger.bite: wind_up 0.10 s is below the band minimum"),
        "wind-up below band minimum rejected")
    check(has_problem(problems, "telegraph 'line' is not valid for a melee attack"), "telegraph/type mismatch")
    check(has_problem(problems, "unknown role 'sniper'"), "unknown role rejected")
    check(has_problem(problems, "only bosses have phases[]"), "phases on a non-boss rejected")
    check(has_problem(problems, "unknown resistance tag 'cold'"), "unknown resistance tag rejected")
    check(has_problem(problems, "max non-crit hit 13 exceeds the band cap 7"), "damage guardrail")
    check(has_problem(problems, "unknown attack type 'beam'"), "unknown attack type rejected")
    check(has_problem(problems, "must be a summon_only enemy"), "summon id must be a summon")
    check(has_problem(problems, "uses unknown attack 'tsunami'"), "phase attack ids checked")
    check(has_problem(problems, "spore_puffer: missing threat"), "missing field reported")
    check(has_problem(problems, "lobber.firebomb: puddle attacks need the 'puddle' ability"),
        "attack type requires its ability")
    var old: Dictionary = catalogue.duplicate(true)
    old["schema_version"] = 1
    check(has_problem(Enemies.validate_catalogue(old), "schema_version must be 2"), "schema version checked")


func _plan_for(seed_value: int, room_id: int, kind: String, depth: int) -> Dictionary:
    var rng := RandomNumberGenerator.new()
    rng.seed = seed_value * 73 + room_id * 10211 + 41
    return Enemies.compose_encounter(catalogue, kind, depth, rng)


func _test_budgets_and_composition() -> void:
    var defs: Dictionary = catalogue["enemies"]
    var cfg: Dictionary = Enemies.settings(catalogue)
    # Gameplay rework PR 4: budget (14 + 5 x depth) x intensity x kind, spent in waves.
    check(Enemies.threat_budget(catalogue, "normal", 1, "standard") == 19, "depth 1 standard budget 19")
    check(Enemies.threat_budget(catalogue, "normal", 6, "heavy") == 57, "depth 6 heavy budget 57")
    check(Enemies.threat_budget(catalogue, "boss", 1) == 7, "depth 1 boss escort budget 7")
    check(Enemies.threat_budget(catalogue, "challenge", 1, "standard") == 30, "depth 1 challenge budget 30")
    check(Enemies.threat_budget(catalogue, "start", 3) == 0, "start rooms get no budget")
    check(Enemies.threat_budget(catalogue, "trap", 3) == 0, "trap gauntlets hold no enemies")
    check(Enemies.wave_count(catalogue, "normal", "light") == 2
        and Enemies.wave_count(catalogue, "normal", "standard") == 3
        and Enemies.wave_count(catalogue, "normal", "heavy") == 3
        and Enemies.wave_count(catalogue, "elite", "light") == 3
        and Enemies.wave_count(catalogue, "challenge", "light") == 3
        and Enemies.wave_count(catalogue, "boss", "standard") == 1, "wave counts by intensity and kind")
    for budget in [7, 15, 22, 52]:
        for count in [1, 2, 3]:
            var shares: Array[int] = Enemies.wave_budgets(catalogue, budget, count)
            var sum := 0
            for share in shares:
                sum += share
            check(shares.size() == count and sum == budget, "wave shares add up (%d / %d)" % [budget, count])
    var previous_mean := -1.0
    for depth in range(1, 7):
        var band: int = Enemies.band_for_depth(catalogue, depth)
        var caps: Dictionary = cfg["role_caps"][str(band)]
        var max_count: int = int(cfg["max_enemies"][str(band)])
        var total := 0
        var rooms := 0
        for seed_index in range(SEEDS):
            for room_id in range(1, 9):
                var plan: Dictionary = _plan_for(9000 + seed_index * 31, room_id, "normal", depth)
                var label := "depth %d seed %d room %d" % [depth, seed_index, room_id]
                var budget: int = int(plan["budget"])
                var spent: int = int(plan["spent"])
                total += spent
                rooms += 1
                var waves: Array = plan["waves"]
                check(waves.size() == Enemies.wave_count(catalogue, "normal", String(plan["intensity"])),
                    "%s: %d waves for a %s room" % [label, waves.size(), plan["intensity"]])
                check(spent <= budget + 2 * waves.size() + 2 and spent >= int(float(budget) * 0.8),
                    "%s: spent %d close to budget %d" % [label, spent, budget])
                var sum := 0
                for wave in waves:
                    var picks: Array = wave["picks"]
                    var roles: Dictionary = {}
                    var ids: Dictionary = {}
                    var wave_sum := 0
                    for pick in picks:
                        var data: Dictionary = defs[pick["id"]]
                        wave_sum += int(pick["threat"])
                        roles[pick["role"]] = int(roles.get(pick["role"], 0)) + 1
                        ids[pick["id"]] = int(ids.get(pick["id"], 0)) + 1
                        check(depth >= int(data["min_depth"]) and depth <= int(data["max_depth"]),
                            "%s: %s eligible at this depth" % [label, pick["id"]])
                        check(not bool(data["boss"]) and not bool(data.get("summon_only", false)),
                            "%s: no bosses or summons in the pool" % label)
                    sum += wave_sum
                    # Rule 5 overspend: 2, or one chaser (<= 4) next to an elite.
                    var allowance: int = 4 if picks.any(func(pick): return String(pick["elite"]) != "") else 2
                    check(wave_sum == int(wave["spent"]) and wave_sum <= int(wave["budget"]) + allowance,
                        "%s: wave spent %d within its share %d + 2" % [label, wave_sum, int(wave["budget"])])
                    check(picks.size() >= 2 and picks.size() <= max_count,
                        "%s: wave count %d within 2..%d" % [label, picks.size(), max_count])
                    for role in caps:
                        check(int(roles.get(role, 0)) <= int(caps[role]), "%s: %s cap" % [label, role])
                    for enemy_id in ids:
                        check(int(ids[enemy_id]) <= 3, "%s: repetition cap" % label)
                    if band == 1:
                        check(roles.has("chaser"), "%s: band I wave has a chaser" % label)
                    elif picks.size() >= 3:
                        check(roles.has("chaser") or roles.has("charger"), "%s: pressure role" % label)
                    if band <= 2:
                        check(int(roles.get("ranged", 0)) < picks.size(), "%s: not all ranged" % label)
                    if roles.has("support"):
                        check(picks.size() - int(roles["support"]) >= 2, "%s: support has company" % label)
                    if depth < 3:
                        check(not roles.has("summoner") and not roles.has("charger"),
                            "%s: no band II roles before depth 3" % label)
                check(sum == spent and plan["picks"].size() == _pick_total(waves),
                    "%s: spent and picks are the waves' totals" % label)
        var mean: float = float(total) / float(rooms)
        check(mean > previous_mean, "mean threat rises with depth (%d: %.2f)" % [depth, mean])
        previous_mean = mean
    var first: Dictionary = _plan_for(424242, 5, "normal", 4)
    var second: Dictionary = _plan_for(424242, 5, "normal", 4)
    check(str(first) == str(second), "composition is deterministic")


func _pick_total(waves: Array) -> int:
    var count := 0
    for wave in waves:
        count += Array(wave["picks"]).size()
    return count


func _test_boss_and_elite_rooms() -> void:
    var defs: Dictionary = catalogue["enemies"]
    var seen_options: Dictionary = {}
    for depth in range(1, 7):
        for seed_index in range(SEEDS):
            var plan: Dictionary = _plan_for(700 + seed_index, 3, "boss", depth)
            var picks: Array = plan["picks"]
            var bosses := 0
            for pick in picks:
                if bool(pick.get("boss", false)):
                    bosses += 1
                elif Enemies.band_for_depth(catalogue, depth) == 1:
                    check(not ["summoner", "support"].has(String(pick["role"])), "band I escort roles")
            check(bosses == 1 and bool(picks[0].get("boss", false)), "exactly one boss, placed first")
            check(int(plan["spent"]) <= int(plan["budget"]) + 2, "escort within budget + 2")
            var boss_id: String = String(picks[0]["id"])
            seen_options["%s%s" % [boss_id, picks[0]["elite"]]] = true
            if depth <= 2:
                check(boss_id == "armored_brute", "depths 1-2 boss is the brute")
            elif depth <= 4:
                check(boss_id == "sump_warden", "depths 3-4 boss is the sump warden")
            check(bool(defs[boss_id]["boss"]), "boss pool entries are boss-flagged")
    check(seen_options.has("sump_warden") and seen_options.has("armored_brutebulwark"),
        "depth 5-6 pool yields both the warden and the bulwark brute: %s" % [seen_options.keys()])
    var elites := 0
    for seed_index in range(SEEDS):
        var plan: Dictionary = _plan_for(300 + seed_index, 7, "elite", 3)
        var count := 0
        for pick in plan["picks"]:
            if String(pick["elite"]) != "":
                count += 1
                check(catalogue["elites"]["modifiers"].has(String(pick["elite"])), "known modifier")
        check(count == 1, "elite room has exactly one elite")
        # PR 4: the elite arrives with the last of the room's three waves.
        var last: Array = plan["waves"].back()["picks"]
        check(plan["waves"].size() == 3 and last.any(func(pick): return String(pick["elite"]) != ""),
            "the elite is in the last wave")
        elites += count
        var normal: Dictionary = _plan_for(300 + seed_index, 7, "normal", 2)
        for pick in normal["picks"]:
            check(String(pick["elite"]) == "", "no elites in band I normal rooms")
    check(elites == SEEDS, "elite rooms always field an elite")


func _test_spawn_constraints() -> void:
    var spawn: Dictionary = Enemies.settings(catalogue)["spawn"]
    var config: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/prototype_rules.json"))
    var caps: Dictionary = config.get("room_obstacle_caps", {})
    # D-16: 24 on the old 24x24 room, scaled with the walkable area to 26.
    check(int(caps.get("boss", 99)) <= 26, "boss rooms keep an open arena (obstacle cap <= 26)")
    for seed_index in range(4):
        var seed_value: int = 1300 + seed_index
        var generated: Dictionary = Generator.generate(seed_value, 22)
        for room in generated["rooms"]:
            var kind: String = String(room["kind"])
            if not ["normal", "boss", "elite", "trap"].has(kind):
                continue
            for depth in [1, 3, 5]:
                var id: int = int(room["id"])
                var blocked: Dictionary = Contents.generate(seed_value, id, room["neighbors"], kind,
                    38, caps)["blocked"]
                var foes: Array[Dictionary] = Enemies.generate_encounter(catalogue, kind, seed_value,
                    id, blocked, depth, room["neighbors"])
                var again: Array[Dictionary] = Enemies.generate_encounter(catalogue, kind, seed_value,
                    id, blocked, depth, room["neighbors"])
                check(str(foes) == str(again), "same seed/depth/room -> same encounter")
                var plan: Dictionary = _plan_for(seed_value, id, kind, depth)
                check(foes.size() == plan["picks"].size(), "every planned enemy is placed")
                var boss_pos := Vector2.INF
                for foe in foes:
                    if bool(foe["boss"]):
                        boss_pos = foe["pos"]
                        check(Vector2(foe["pos"]) == Enemies.MID, "boss spawns at the room midpoint")
                for i in range(foes.size()):
                    var foe: Dictionary = foes[i]
                    var point: Vector2 = foe["pos"]
                    var radius: float = float(foe["radius"])
                    check(Contents.can_occupy(point, radius, blocked), "spawn fits its radius")
                    check(int(foe["dormant"]) == 0 and float(foe["attack_cooldown"]) >= 0.4
                        and float(foe["attack_cooldown"]) <= 1.0, "first cooldown 0.4-1.0 s")
                    if bool(foe["boss"]):
                        continue
                    # PR 4: wave 1 keeps the S3 door distance (the crawler walks
                    # in); later waves keep waves.later_portal_distance and pick
                    # their spot away from the crawler at spawn time.
                    var keep_out: float = Enemies.portal_distance(catalogue,
                        catalogue["enemies"][foe["definition"]]) if int(foe["wave"]) == 0 \
                        else float(Enemies.wave_settings(catalogue)["later_portal_distance"])
                    check(Array(foe["spawn_candidates"]).size() >= 1
                        and Vector2(foe["spawn_candidates"][0]) == Vector2(foe["pos"]),
                        "the first spawn candidate is the planned position")
                    for candidate in foe["spawn_candidates"]:
                        check(Contents.can_occupy(candidate, radius, blocked),
                            "every spawn candidate fits outside obstacles")
                    check(float(foe["telegraph"]) >= 0.6 and float(foe["telegraph"]) <= 0.9,
                        "spawn telegraph 0.6-0.9 s")
                    for direction in room["neighbors"]:
                        check(point.distance_to(Enemies.PORTAL_CENTERS[direction]) >= keep_out,
                            "%s spawns >= %d px from portal %s" % [foe["definition"], keep_out, direction])
                        var reach: Dictionary = Enemies.flood(blocked, Contents.portal_cells(direction), 0.0)
                        check(reach.has(Contents.cell_of(point)), "spawn reachable from portal " + direction)
                    if boss_pos != Vector2.INF:
                        check(point.distance_to(boss_pos) >= float(spawn["escort_boss_gap"]),
                            "escort keeps its distance from the boss")
                    for j in range(i):
                        if int(foes[j]["wave"]) != int(foe["wave"]):
                            continue
                        check(point.distance_to(foes[j]["pos"]) >= radius + float(foes[j]["radius"])
                            + float(spawn["gap"]) - 0.01, "spawns keep the S2 gap")


func _test_scaling_and_elites() -> void:
    var scavenger: Dictionary = Enemies.make_instance(catalogue, "rat_scavenger", Vector2.ZERO, 3)
    check(int(scavenger["veteran"]) == 2 and int(scavenger["max_hp"]) == 25, "veteran HP x1.25^2 (16 -> 25)")
    check(int(scavenger["xp"]) == 56 and int(scavenger["threat"]) == 4, "veteran XP x1.5^2, threat +2")
    check(int(scavenger["attack_bonus_add"]) == 2 and int(scavenger["damage_bonus_add"]) == 2,
        "veteran attack and damage bonus")
    var bite: Dictionary = Enemies.attack_by_id(catalogue["enemies"]["rat_scavenger"], "bite")
    check(is_equal_approx(Enemies.wind_up_of(scavenger, bite), 0.26 * 0.81), "veteran wind-up x0.9^2")
    var golem: Dictionary = Enemies.make_instance(catalogue, "rubble_golem", Vector2.ZERO, 3, "bulwark")
    check(int(golem["max_hp"]) == 223, "bulwark elite HP 85 x1.75 x1.5")
    check(int(golem["xp"]) == 375 and int(golem["threat"]) == 12, "elite XP x2.5 and threat x2")
    check(int(golem["shield"]) == 8 and is_equal_approx(float(golem["knockback_resist"]), 1.0),
        "bulwark shield 8 and knockback resist +0.25 (capped at 1)")
    check(String(golem["name"]) == "Bulwark Rubble Golem" and Color.html_is_valid(String(golem["tint"])),
        "elite name prefix and tint")
    check(int(golem["ac"]) == 15 and is_equal_approx(float(golem["damage_mult"]), 1.15),
        "bulwark AC +1, elite damage x1.15")
    var volatile: Dictionary = Enemies.make_instance(catalogue, "shellback_charger", Vector2.ZERO, 3, "volatile")
    check("volatile" in volatile["modifiers"] and "elite" in volatile["tags"], "volatile modifier tagged")
    check(volatile["name"] == "Volatile Shellback Charger" and float(volatile["speed"]) > 32.0,
        "volatile prefix and speed")
    var brute: Dictionary = Enemies.make_instance(catalogue, "armored_brute", Enemies.MID, 3, "bulwark")
    check(int(brute["max_hp"]) == 280 and int(brute["shield"]) == 8 and bool(brute["boss"]),
        "boss elites keep their band HP and gain the modifier's shield")
    check(int(Enemies.make_instance(catalogue, "sump_warden", Enemies.MID, 2)["max_hp"]) == 220
        and int(Enemies.make_instance(catalogue, "sump_warden", Enemies.MID, 3)["max_hp"]) == 320,
        "sump warden HP 220 / 320 by band")
    var golem_plain: Dictionary = Enemies.make_instance(catalogue, "rubble_golem", Vector2(100, 100), 3)
    check(is_equal_approx(Enemies.apply_knockback(golem_plain, Vector2.RIGHT, 40.0, {}), 10.0),
        "knockback scaled by knockback_resist 0.75")
    var warden: Dictionary = Enemies.make_instance(catalogue, "sump_warden", Enemies.MID, 2)
    check(Enemies.apply_knockback(warden, Vector2.RIGHT, 40.0, {}) == 0.0, "warden is knockback-immune")


func _test_phases() -> void:
    var brute: Dictionary = catalogue["enemies"]["armored_brute"]
    check(Enemies.phase_index(brute, 42, 42) == 0 and Enemies.phase_index(brute, 21, 42) == 0,
        "brute phase 1 down to 50 %")
    check(Enemies.phase_index(brute, 20, 42) == 1, "brute phase 2 below 50 %")
    var warden: Dictionary = catalogue["enemies"]["sump_warden"]
    check(Enemies.phase_index(warden, 54, 90) == 0 and Enemies.phase_index(warden, 53, 90) == 1,
        "warden phase 2 below 60 %")
    check(Enemies.phase_index(warden, 22, 90) == 2 and Enemies.phase_index(warden, 23, 90) == 1,
        "warden phase 3 below 25 %")
    var foe: Dictionary = Enemies.make_instance(catalogue, "sump_warden", Enemies.MID, 2)
    check(Enemies.active_attack_ids(foe, warden) == ["tide_spray", "flood_pulse"], "phase 1 attack set")
    Enemies.enter_phase(foe, 2)
    check(Enemies.active_attack_ids(foe, warden).has("tide_spray_wide"), "phase 3 attack set")
    check(float(foe["invulnerable"]) == 1.0 and foe["state"] == "idle", "phase roar")
    foe["hp"] = 20
    check(Enemies.is_enraged(foe, warden) and Enemies.cooldown_mult(foe, warden) == 0.8,
        "warden enrage below 25 %: cooldowns x0.8")


func _test_geometry() -> void:
    var defs: Dictionary = catalogue["enemies"]
    # twin_shot: a stationary crawler at the preferred range is in the path of
    # the aimed shot; a moving one is led by 0.25 rad.
    var spitter: Dictionary = Enemies.make_instance(catalogue, "spitting_rat", Vector2(100, 200), 1)
    spitter["aim"] = Vector2.RIGHT
    var spit: Dictionary = Enemies.attack_by_id(defs["spitting_rat"], "spit")
    var still: Array[Vector2] = Enemies.volley_directions(spitter, defs["spitting_rat"], spit, Vector2.ZERO)
    check(still.size() == 2 and still[0] == Vector2.RIGHT, "twin_shot: one shot straight at the crawler")
    var target := Vector2(205, 200)
    var hit := false
    for direction in still:
        var shot: Vector2 = Vector2(100, 200) + direction * 10.0
        for _i in range(200):
            shot += direction * 117.5 / 60.0
            hit = hit or shot.distance_to(target) < 5.5 + 3.0
    check(hit, "a stationary crawler at 105 px is hit")
    var moving: Array[Vector2] = Enemies.volley_directions(spitter, defs["spitting_rat"], spit,
        Vector2(0, 105))
    check(is_equal_approx(moving[1].angle(), 0.25), "lead shot leans 0.25 rad toward the motion")
    var spray: Array[Vector2] = Enemies.volley_directions(spitter, defs["sump_warden"],
        Enemies.attack_by_id(defs["sump_warden"], "tide_spray"), Vector2.ZERO)
    check(spray.size() == 5 and is_equal_approx(spray[0].angle_to(spray[4]), deg_to_rad(60.0)),
        "tide spray fans 5 shots over 60 degrees")
    var gap: float = 100.0 * deg_to_rad(15.0) - 2.0 * 2.0
    check(gap >= 14.0, "tide spray gaps are dodgeable at 100 px")
    var rat: Dictionary = Enemies.make_instance(catalogue, "rat_scavenger", Vector2(100, 100), 1)
    rat["aim"] = Vector2.RIGHT
    var bite: Dictionary = Enemies.attack_by_id(defs["rat_scavenger"], "bite")
    check(Enemies.melee_hits(rat, bite, Vector2(118, 100), 5.5), "bite hits in front at reach")
    check(not Enemies.melee_hits(rat, bite, Vector2(130, 100), 5.5), "bite whiffs past reach")
    check(not Enemies.melee_hits(rat, bite, Vector2(85, 100), 5.5), "bite whiffs behind")


func _world(player_pos: Vector2, allies: Array) -> Dictionary:
    return {"player_pos": player_pos, "player_velocity": Vector2.ZERO, "blocked": {}, "allies": allies}


func _test_state_machine() -> void:
    var defs: Dictionary = catalogue["enemies"]
    var rat: Dictionary = Enemies.make_instance(catalogue, "rat_scavenger", Vector2(100, 100), 1, "", "t_0")
    Enemies.on_room_entered(rat, 0.6)
    var player := Vector2(112, 100)
    var allies: Array = [rat]
    var elapsed := 0.0
    var first_strike := -1.0
    var wind_up_start := -1.0
    for _frame in range(120):
        var actions: Array[Dictionary] = Enemies.step(rat, defs["rat_scavenger"], 1.0 / 60.0,
            _world(player, allies))
        elapsed += 1.0 / 60.0
        if elapsed < 0.6 - 0.001:
            check(rat["state"] == "idle" and rat["pos"] == Vector2(100, 100) and actions.is_empty(),
                "dormant for 0.6 s after room entry")
        if wind_up_start < 0.0 and rat["state"] == "winding_up":
            wind_up_start = elapsed
        for action in actions:
            if action["type"] == "strike" and first_strike < 0.0:
                first_strike = elapsed
                check(bool(action["hit"]), "bite connects with a crawler that stays in reach")
    check(wind_up_start >= 0.6 - 0.001, "no wind-up during dormancy (started %.3f)" % wind_up_start)
    check(first_strike > 0.0 and first_strike - wind_up_start >= 0.26 - 0.02,
        "strike resolves only after the 0.26 s wind-up (%.3f -> %.3f)" % [wind_up_start, first_strike])
    # Ranged enemies check line of sight before winding up.
    var spitter: Dictionary = Enemies.make_instance(catalogue, "spitting_rat", Vector2(40, 200), 1, "", "t_1")
    var wall: Dictionary = {Vector2i(5, 12): true, Vector2i(5, 11): true, Vector2i(5, 13): true}
    var world: Dictionary = _world(Vector2(150, 200), [spitter])
    world["blocked"] = wall
    check(Enemies.choose_attack(spitter, defs["spitting_rat"], world).is_empty(),
        "no ranged wind-up without line of sight")
    world["blocked"] = {}
    check(not Enemies.choose_attack(spitter, defs["spitting_rat"], world).is_empty(),
        "ranged wind-up with a clear line")
    # Charger: a dash into a wall stuns.
    var charger: Dictionary = Enemies.make_instance(catalogue, "shellback_charger", Vector2(470, 192), 3, "", "t_2")
    charger["state"] = "dashing"
    charger["attack"] = "ram"
    charger["aim"] = Vector2.RIGHT
    charger["dash_left"] = 120.0
    var stunned := false
    for _frame in range(30):
        for action in Enemies.step(charger, defs["shellback_charger"], 1.0 / 60.0, _world(Vector2(100, 100), [charger])):
            stunned = stunned or action["type"] == "wall_stun"
    check(stunned and charger["state"] == "stunned", "charger stuns itself on a wall")
    # Support flees a close crawler and only casts with allies in range.
    var acolyte: Dictionary = Enemies.make_instance(catalogue, "bell_acolyte", Vector2(200, 200), 3, "", "t_3")
    var start: Vector2 = acolyte["pos"]
    Enemies.advance(acolyte, defs["bell_acolyte"], 0.5, Vector2(230, 200), {}, _world(Vector2(230, 200), [acolyte]))
    check(Vector2(acolyte["pos"]).x < start.x, "support flees the crawler")
    check(Enemies.choose_attack(acolyte, defs["bell_acolyte"], _world(Vector2(330, 200), [acolyte])).is_empty(),
        "support does not cast alone")
    var buddy: Dictionary = Enemies.make_instance(catalogue, "rat_scavenger", Vector2(190, 210), 3, "", "t_4")
    check(Enemies.choose_attack(acolyte, defs["bell_acolyte"], _world(Vector2(330, 200), [acolyte, buddy]))["id"]
        == "ward_peal", "support wards a nearby ally")


## Gameplay rework PR 3: the tempo lives in data and stays inside the ranges
## the rework plan asks for, and every attack keeps a visible telegraph.
func _test_tempo_data() -> void:
    var ai: Dictionary = catalogue.get("ai", {})
    var defs: Dictionary = catalogue["enemies"]
    check(is_equal_approx(float(ai.get("crawler_speed", 0)), 160.0), "ai.crawler_speed is the 160 px/s crawler")
    var expected := {"chaser": [75.0, 110.0], "ranged": [50.0, 70.0], "tank": [45.0, 55.0]}
    for role in expected:
        var bounds: Array = ai.get("role_speeds", {}).get(role, [])
        check(bounds.size() == 2 and float(bounds[0]) >= float(expected[role][0]) - 0.01
            and float(bounds[1]) <= float(expected[role][1]) + 0.01,
            "role_speeds.%s within %s: %s" % [role, expected[role], bounds])
    for enemy_id in defs:
        var data: Dictionary = defs[enemy_id]
        var speed: float = float(data["speed"])
        var role: String = String(data["role"])
        if expected.has(role) and not bool(data.get("summon_only", false)):
            check(speed >= float(expected[role][0]) and speed <= float(expected[role][1]),
                "%s (%s) moves %.0f px/s, within %s" % [enemy_id, role, speed, expected[role]])
        for attack in data["attacks"]:
            check(float(attack["wind_up"]) > 0.0 and String(attack.get("telegraph", "")) != "",
                "%s.%s is telegraphed" % [enemy_id, attack["id"]])
            if String(attack["type"]) == "ranged":
                var shot: float = float(attack["projectile_speed"])
                check(shot >= 150.0 and shot <= 220.0 and shot < 350.0,
                    "%s.%s shots fly %.0f px/s (150-220, slower than the crawler's)" % [enemy_id,
                        attack["id"], shot])
            if String(attack["type"]) == "dash" and role == "charger":
                check(float(attack["dash_speed"]) >= 280.0, "%s charges fast (%s px/s)" % [enemy_id,
                    attack["dash_speed"]])
    # The rat scavenger crosses the 544 px room in under 7 s, the crawler in 3.4 s.
    check(544.0 / float(defs["rat_scavenger"]["speed"]) < 7.0, "a chaser crosses the room in < 7 s")
    # A role speed outside its range is rejected by the validator.
    var broken: Dictionary = catalogue.duplicate(true)
    broken["enemies"]["rat_scavenger"]["speed"] = 43
    check(has_problem(Enemies.validate_catalogue(broken), "rat_scavenger: speed 43 outside the chaser range"),
        "slow chasers are rejected")
    broken = catalogue.duplicate(true)
    broken["enemies"]["shellback_charger"]["attacks"][0]["dash_speed"] = 200
    check(has_problem(Enemies.validate_catalogue(broken), "a charger's dash_speed must be within"),
        "slow charges are rejected")


func _ai_world(player_pos: Vector2, allies: Array) -> Dictionary:
    var world: Dictionary = _world(player_pos, allies)
    world["ai"] = catalogue["ai"]
    return world


## Stacked enemies drift apart; separation is deterministic and respects walls.
func _test_separation() -> void:
    var defs: Dictionary = catalogue["enemies"]
    var make := func(id: String, pos: Vector2) -> Dictionary:
        var foe: Dictionary = Enemies.make_instance(catalogue, "rat_scavenger", pos, 1, "", id)
        foe["attack_cooldown"] = 99.0
        return foe
    var a: Dictionary = make.call("sep_a", Vector2(200, 150))
    var b: Dictionary = make.call("sep_b", Vector2(200, 150))
    var c: Dictionary = make.call("sep_c", Vector2(202, 151))
    var allies: Array = [a, b, c]
    var far := Vector2(500, 150)
    for _i in range(60):
        for foe in allies:
            Enemies.step(foe, defs["rat_scavenger"], 1.0 / 60.0, _ai_world(far, allies))
    var minimum := INF
    for i in range(allies.size()):
        for j in range(i + 1, allies.size()):
            minimum = minf(minimum, Vector2(allies[i]["pos"]).distance_to(allies[j]["pos"]))
    var reach: float = float(a["radius"]) * 2.0
    check(minimum >= reach - 0.5, "stacked chasers separate to about their radii (closest %.1f px, want %.1f)"
        % [minimum, reach])
    # The same start replays to the same positions (no RNG).
    var a2: Dictionary = make.call("sep_a", Vector2(200, 150))
    var b2: Dictionary = make.call("sep_b", Vector2(200, 150))
    var c2: Dictionary = make.call("sep_c", Vector2(202, 151))
    var again: Array = [a2, b2, c2]
    for _i in range(60):
        for foe in again:
            Enemies.step(foe, defs["rat_scavenger"], 1.0 / 60.0, _ai_world(far, again))
    check(a2["pos"] == a["pos"] and b2["pos"] == b["pos"] and c2["pos"] == c["pos"],
        "separation is deterministic")
    # Without the ai block (pure tests, old behaviour) nothing pushes.
    var d: Dictionary = make.call("sep_d", Vector2(300, 150))
    var e: Dictionary = make.call("sep_e", Vector2(300, 150))
    Enemies.separate(d, [d, e], 0.1, {}, {})
    check(d["pos"] == Vector2(300, 150), "no ai block, no separation")
    # Walls still stop the push.
    var f: Dictionary = make.call("sep_f", Vector2(7.5, 150))
    var g: Dictionary = make.call("sep_g", Vector2(10, 150))
    for _i in range(30):
        Enemies.separate(f, [f, g], 1.0 / 60.0, {}, catalogue["ai"])
    check(float(f["pos"].x) >= float(f["radius"]) - 0.01, "separation never pushes through the wall")


## Chasers spread around the crawler instead of conga-lining, and ranged
## enemies strafe inside their preferred band.
func _test_flanking_and_strafing() -> void:
    var defs: Dictionary = catalogue["enemies"]
    var player := Vector2(400, 144)
    var pack: Array = []
    for i in range(3):
        var foe: Dictionary = Enemies.make_instance(catalogue, "rat_scavenger",
            Vector2(120, 144 + float(i) * 2.0), 1, "", "pack_%d" % i)
        foe["attack_cooldown"] = 99.0
        pack.append(foe)
    var spread: float = deg_to_rad(float(catalogue["ai"]["flank"]["spread_degrees"]))
    var angles: Array = []
    for foe in pack:
        angles.append(snappedf(Enemies.flank_angle(foe, pack, spread), 0.001))
    check(angles[0] == 0.0 and absf(float(angles[1])) > 0.5 and absf(float(angles[2])) > 0.5
        and signf(float(angles[1])) != signf(float(angles[2])),
        "the pack takes slots 0, +1 and -1 around the crawler: %s" % [angles])
    for _i in range(150):
        for foe in pack:
            Enemies.step(foe, defs["rat_scavenger"], 1.0 / 60.0, _ai_world(player, pack))
    var bearings: Array = []
    for foe in pack:
        bearings.append((Vector2(foe["pos"]) - player).angle())
    var widest := 0.0
    for i in range(bearings.size()):
        for j in range(i + 1, bearings.size()):
            widest = maxf(widest, absf(angle_difference(float(bearings[i]), float(bearings[j]))))
    check(widest > deg_to_rad(35.0), "the pack approaches from different sides (widest gap %.0f deg)"
        % rad_to_deg(widest))
    for foe in pack:
        check(Vector2(foe["pos"]).distance_to(player) < 140.0, "flankers still close in (%s)" % foe["pos"])
    # Without the ai block the old straight chase is unchanged.
    var lone: Dictionary = Enemies.make_instance(catalogue, "rat_scavenger", Vector2(120, 144), 1, "", "lone")
    lone["attack_cooldown"] = 99.0
    check(Enemies.flank_target(lone, player, [lone], {}, {}) == player,
        "no ai block: chasers head straight for the crawler")
    var near: Vector2 = Vector2(pack[1]["pos"]) + Vector2(30, 0)
    check(Enemies.flank_target(pack[1], near, pack, {}, catalogue["ai"]) == near,
        "inside the commit distance a flanker goes straight in")
    # Strafing: a spitting rat in its band slides sideways and keeps its distance.
    var spitter: Dictionary = Enemies.make_instance(catalogue, "spitting_rat", Vector2(260, 144), 1, "", "strafer")
    spitter["attack_cooldown"] = 99.0
    var target := Vector2(260 + 150, 144)
    var start: Vector2 = spitter["pos"]
    var sides: Dictionary = {}
    for _i in range(180):
        Enemies.step(spitter, defs["spitting_rat"], 1.0 / 60.0, _ai_world(target, [spitter]))
        sides[signf(float(spitter["pos"].y) - start.y)] = true
    var distance: float = Vector2(spitter["pos"]).distance_to(target)
    check(absf(float(spitter["pos"].y) - start.y) > 4.0 or sides.size() >= 2,
        "the spitter strafes sideways (%s)" % spitter["pos"])
    check(sides.has(1.0) and sides.has(-1.0), "the strafe switches sides over 3 s")
    check(distance >= 130.0 and distance <= 200.0, "and keeps mid distance (%.0f px)" % distance)

