extends SceneTree
## Balance guard (gameplay rework PR 8, docs/design/BALANCE.md). The numbers
## below were tuned with the dodging bot (tools/room_pace.gd); this test keeps
## later data edits inside the bands that tuning measured, so a change that
## moves the clock, the bosses or the encounter budgets far enough to need a
## new bot sweep fails here first. Pure data and formulas: no Game scene.
## Royal cat rework: the companion on by default adds damage, so her missile
## numbers are guarded too (CAT_ROOM_SHARE_MAX); the bands themselves are
## unchanged.
## Run: godot --headless --path game --script res://tests/balance_test.gd
## Set BALANCE_PRINT=1 to print the measured values.
const Collapse = preload("res://scripts/collapse_policy.gd")
const Generator = preload("res://scripts/floor_generator.gd")
const Enemies = preload("res://scripts/enemy_system.gd")
const BossBrain = preload("res://scripts/boss/boss_brain.gd")
const RULES_PATH := "res://data/prototype_rules.json"
const SHOW_PATH := "res://data/show.json"
const SEEDS := [424242, 977, 1954, 2931, 5150]
## Start seconds per depth (BALANCE.md §2: about the competent bot's time for
## the mandatory route, so the capped gains are the margin).
const START_BANDS := [[115, 145], [125, 155], [135, 170], [145, 185], [155, 200], [165, 215]]
## Max HP of the crawler at each depth's boss in the bot's full runs
## (BALANCE.md §4); the reference for boss hits.
const REF_PLAYER_HP := [20, 31, 40, 49, 49, 58]
## Mean boss hit / reference HP per depth (a hit the crawler fails to dodge).
const BOSS_HIT_BANDS := [[0.12, 0.3], [0.1, 0.3], [0.12, 0.3], [0.12, 0.3], [0.12, 0.3], [0.12, 0.3]]
## Mean enemy HP in a normal room per depth (all waves, elites included),
## over ENCOUNTER_SAMPLES seeded plans.
const ROOM_HP_BANDS := [[150, 230], [200, 300], [220, 335], [255, 385], [305, 460], [350, 525]]
const ENCOUNTER_SAMPLES := 60
## Royal cat (companion on by default): the most her missiles may deal in a
## normal room at the bot's pace (full uptime, every volley landing), as a
## share of that depth's mean room HP. She helps; the crawler does the work.
const CAT_ROOM_SHARE_MAX := 0.2
const COMPANIONS_PATH := "res://data/companions.json"
var failures := 0
## Mean normal-room HP per depth, filled by _test_encounters().
var room_hp: Array = []
var verbose := false


func _initialize() -> void:
    verbose = OS.get_environment("BALANCE_PRINT") != ""
    var rules: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(RULES_PATH))
    var show: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SHOW_PATH))
    var catalogue: Dictionary = Enemies.load_catalogue()
    _test_clock(rules, show, catalogue)
    _test_bosses(catalogue)
    _test_encounters(catalogue)
    _test_royal_cat(rules)
    if failures == 0:
        print("BALANCE TEST PASSED")
        quit(0)
    else:
        push_error("BALANCE TEST FAILED (%d)" % failures)
        quit(1)


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL BALANCE: " + detail)


func note(text: String) -> void:
    if verbose:
        print("  " + text)


func _in(value: float, band: Array) -> bool:
    return value >= float(band[0]) and value <= float(band[1])


# --- Clock (COLLAPSE_SYSTEM §4) ---------------------------------------------------

func _test_clock(rules: Dictionary, show: Dictionary, catalogue: Dictionary) -> void:
    var policy = Collapse.new(rules["collapse"])
    var clock: Dictionary = Collapse.clock_config(rules["collapse"])
    var previous := 0.0
    for depth in range(1, 7):
        var starts: Array = []
        for seed_value in SEEDS:
            starts.append(policy.start_seconds(Generator.generate(seed_value + depth, 11 + depth / 2), depth))
        var low: float = starts.min()
        var high: float = starts.max()
        note("depth %d start %s" % [depth, starts])
        check(low >= float(START_BANDS[depth - 1][0]) and high <= float(START_BANDS[depth - 1][1]),
            "depth %d start seconds %s inside %s" % [depth, starts, START_BANDS[depth - 1]])
        check(low >= previous, "start seconds never fall with depth (%d: %.0f after %.0f)" % [depth, low, previous])
        previous = low
        # The start is about the route at pace: pace must grow with depth.
        check(policy.pace_seconds("normal", depth + 1) > policy.pace_seconds("normal", depth)
            and policy.pace_seconds("boss", depth + 1) > policy.pace_seconds("boss", depth),
            "room and boss pace grow with depth %d" % depth)
    # Gains: small per event, capped per floor (BALANCE.md §2).
    var cap: Dictionary = clock.get("earned_cap", rules["collapse"]["clock"].get("earned_cap", {}))
    check(not cap.is_empty() and _in(float(cap.get("ratio", 0.0)), [0.15, 0.3]),
        "earned-time cap is 15-30 %% of the start (%s)" % cap.get("ratio", "none"))
    for reason in ["room_clear", "wave_clear", "secret_found", "ratings", "perk:"]:
        check(Array(cap.get("reasons", [])).has(reason), "the cap covers %s" % reason)
    var first_start: float = policy.start_seconds(Generator.generate(SEEDS[0], 11), 1)
    check(policy.clear_seconds("normal") <= 0.05 * first_start and policy.clear_seconds("normal") > 0.0,
        "a normal clear buys 0-5 %% of the floor 1 start (%s s)" % policy.clear_seconds("normal"))
    check(policy.clear_seconds("elite") <= 2.0 * policy.clear_seconds("normal")
        and policy.clear_seconds("challenge") <= 2.0 * policy.clear_seconds("normal"),
        "elite and challenge clears buy at most twice a normal clear")
    check(policy.wave_seconds() <= policy.clear_seconds("normal"), "a wave buys less than a room")
    var ratings: Array = show.get("rewards", {}).get("room_clear_seconds", [])
    check(not ratings.is_empty() and float(ratings.max()) <= policy.clear_seconds("normal"),
        "the best rating tier buys at most a normal clear (%s)" % [ratings])
    var boss_down: Array = BossBrain.defaults(catalogue).get("boss_down", {}).get("clock_seconds", [20, 5])
    for depth in range(1, 7):
        var bonus: float = float(boss_down[0]) + float(boss_down[1]) * float(depth - 1)
        check(bonus <= 0.15 * float(START_BANDS[depth - 1][0]),
            "boss-down bonus %.0f s stays under 15 %% of the depth %d start" % [bonus, depth])


# --- Bosses (ENEMY_TIERS §7) --------------------------------------------------------

func _test_bosses(catalogue: Dictionary) -> void:
    var defs: Dictionary = catalogue["enemies"]
    for depth in range(1, 7):
        var rng := RandomNumberGenerator.new()
        rng.seed = depth
        var pick: Dictionary = Enemies.pick_boss(catalogue, depth, rng)
        var boss_id: String = String(pick.get("id", ""))
        var definition: Dictionary = defs.get(boss_id, {})
        var band: Dictionary = Enemies.band_rules(catalogue, int(definition.get("band", 1)))
        var rematch: Dictionary = pick.get("rematch", {})
        var hp: float = float(definition.get("hp", 0)) * float(rematch.get("hp_mult", 1.0))
        var hp_band: Array = band.get("boss_hp", [0, 0])
        check(_in(float(definition.get("hp", 0)), hp_band), "%s HP %s inside the band %s" % [boss_id,
            definition.get("hp", 0), hp_band])
        check(hp <= float(hp_band[1]) * 1.25, "depth %d boss HP %.0f at most 1.25 x the band top" % [depth, hp])
        # Mean hit of the damaging steps (bullets, melee, beams; hazards use
        # their flat damage) against the crawler's HP at that depth.
        var script: Dictionary = BossBrain.script_for(catalogue, definition)
        var total := 0.0
        var count := 0
        for pattern_id in script.get("patterns", {}):
            for spec in script["patterns"][pattern_id].get("steps", []):
                var top: int = BossBrain.max_hit(definition, spec)
                if top <= 0:
                    continue
                var mean: float = float(top)
                if spec.has("die"):
                    mean = float(top) - float(int(spec["die"]) - 1) / 2.0
                total += mean + float(rematch.get("damage_add", 0))
                count += 1
        var hit: float = total / maxf(1.0, float(count))
        var share: float = hit / float(REF_PLAYER_HP[depth - 1])
        note("depth %d %s HP %.0f mean hit %.1f = %.0f %% of %d HP" % [depth, boss_id, hp, hit,
            share * 100.0, REF_PLAYER_HP[depth - 1]])
        check(_in(share, BOSS_HIT_BANDS[depth - 1]), "depth %d %s mean hit %.1f is %.0f %% of %d HP (band %s)"
            % [depth, boss_id, hit, share * 100.0, REF_PLAYER_HP[depth - 1], BOSS_HIT_BANDS[depth - 1]])
        # The second floor of a pair is the rematch.
        check(rematch.is_empty() == (depth % 2 == 1), "depth %d rematch %s" % [depth, rematch])
        var pause: Array = script.get("pause", BossBrain.defaults(catalogue).get("pause", [0.45, 0.8]))
        var shortest: float = float(pause[0]) * float(rematch.get("pause_mult", 1.0))
        check(shortest >= 0.3, "depth %d boss pause %.2f s leaves a breather" % [depth, shortest])
    # The pre-show touch-up heals part of the missing HP at the boss door.
    var touch_up: float = float(BossBrain.defaults(catalogue).get("touch_up_ratio", 0.0))
    check(_in(touch_up, [0.3, 0.7]), "the boss-door touch-up heals 30-70 %% of the missing HP (%s)" % touch_up)
    check(BossBrain.validate(catalogue).is_empty(), "boss scripts validate: %s" % [BossBrain.validate(catalogue)])


# --- Encounters (ENCOUNTER_RULES §3.2) ----------------------------------------------

func _test_encounters(catalogue: Dictionary) -> void:
    var previous := 0.0
    for depth in range(1, 7):
        var total := 0.0
        for sample in range(ENCOUNTER_SAMPLES):
            var rng := RandomNumberGenerator.new()
            rng.seed = 9001 + depth * 1013 + sample * 37
            var plan: Dictionary = Enemies.compose_waves(catalogue, "normal", depth, rng)
            for pick in plan["picks"]:
                var foe: Dictionary = Enemies.make_instance(catalogue, String(pick["id"]), Vector2.ZERO,
                    int(plan["band"]), String(pick.get("elite", "")))
                total += float(foe["max_hp"])
        var mean: float = total / float(ENCOUNTER_SAMPLES)
        note("depth %d normal room HP %.0f (budget %d)" % [depth, mean,
            Enemies.threat_budget(catalogue, "normal", depth, "standard")])
        check(_in(mean, ROOM_HP_BANDS[depth - 1]), "depth %d normal room HP %.0f inside %s" % [depth, mean,
            ROOM_HP_BANDS[depth - 1]])
        check(mean >= previous * 0.95, "room HP does not drop with depth (%d: %.0f after %.0f)" % [depth, mean, previous])
        previous = mean
        room_hp.append(mean)


# --- Royal cat (companions.json cmp_royal_cat) ----------------------------------------

## Upper bound of the cat's damage in a normal room: mean missile damage x
## max_targets / cooldown x the room's pace seconds, at most
## CAT_ROOM_SHARE_MAX of the mean room HP at every depth. Pure data.
func _test_royal_cat(rules: Dictionary) -> void:
    var policy = Collapse.new(rules["collapse"])
    var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(COMPANIONS_PATH))
    var attack: Dictionary = data["companions"]["cmp_royal_cat"]["attacks"][0]
    for depth in range(1, 7):
        var mean_hit: float = (float(attack["damage_min"]) + float(attack["damage_max"])) * 0.5 \
            + floorf(float(attack["damage_per_depth"]) * float(depth - 1))
        var dps: float = mean_hit * float(attack.get("max_targets", 1)) / float(attack["cooldown"])
        var share: float = dps * policy.pace_seconds("normal", depth) / float(room_hp[depth - 1])
        note("depth %d cat %.2f dps, %.0f %% of a normal room at pace" % [depth, dps, share * 100.0])
        check(share <= CAT_ROOM_SHARE_MAX, "depth %d: the cat deals at most %.0f %% of a room (%.0f %%)"
            % [depth, CAT_ROOM_SHARE_MAX * 100.0, share * 100.0])
