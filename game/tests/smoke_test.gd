extends SceneTree
## Run: godot --headless --path game --script res://tests/smoke_test.gd
## Pure-logic checks. Only preload scripts that never reference the Events /
## RunState autoload identifiers (see tests/run_all.sh for why).
const Generator = preload("res://scripts/floor_generator.gd")
const Collapse = preload("res://scripts/collapse_policy.gd")
const Layout = preload("res://scripts/room_layout.gd")
const Contents = preload("res://scripts/room_contents.gd")
const Enemies = preload("res://scripts/enemy_system.gd")
const RPG = preload("res://scripts/rpg_rules.gd")
const Player = preload("res://scripts/player.gd")
const CharacterMenu = preload("res://scripts/character_menu.gd")
var failures := 0

func _initialize() -> void:
    run_tests()
    if failures == 0:
        print("PASS: fixed room, scaled viewport, seeded obstacles, exits, AI, encounters and d20 XP")
    quit(1 if failures > 0 else 0)

func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL: " + detail)

func run_tests() -> void:
    var cfg = JSON.parse_string(FileAccess.get_file_as_string("res://data/prototype_rules.json"))
    check(cfg is Dictionary, "config loads")
    if not cfg is Dictionary:
        return
    var collapse = Collapse.new(cfg.get("collapse", {}))
    check(collapse.route_weight("normal") == 2 and collapse.route_weight("boss") == 3,
        "route weights (generator only)")
    check(collapse.room_rate("guild_hall") == 0.0 and collapse.room_rate("normal") == 1.0,
        "guild hall pauses the clock")
    check(collapse.clear_seconds("normal") == 8.0, "a room clear buys time back")
    check(collapse.door_label("boss", false) == "" and collapse.door_label("normal", false) == "+8s",
        "doors never cost time (D-03, PR 5)")

    # D-16: the room is 36x20 tiles with walls (34x18 walkable) on the 640x360
    # canvas; larger canvases only raise the whole-number scale.
    var last_scale := 0.0
    for dimensions in [Vector2(640, 360), Vector2(1280, 720), Vector2(1920, 1080),
            Vector2(2560, 1440)]:
        var l: Dictionary = Layout.compute(dimensions)
        var arena: Rect2 = l["arena"]
        check(int(l["columns"]) == 34 and int(l["rows"]) == 18, "fixed tile count")
        check(arena == Rect2(0, 0, 544, 288), "world bounds never change")
        check(float(l["scale"]) >= last_scale and float(l["scale"]) == floorf(float(l["scale"])),
            "larger window yields same or larger whole-number scale")
        last_scale = float(l["scale"])
        var upper_left: Vector2 = Layout.world_to_screen(Vector2(-16, -16), l)
        var lower_right: Vector2 = Layout.world_to_screen(Vector2(560, 304), l)
        check(upper_left.x >= 0 and upper_left.y >= 40.0 * float(l["scale"]) - 0.01,
            "room ring below the HUD strip")
        check(lower_right.x <= dimensions.x and lower_right.y <= dimensions.y,
            "room ring fits the canvas")
        var sample := Vector2(108.0, 267.0)
        check(Layout.screen_to_world(Layout.world_to_screen(sample, l), l).distance_to(sample) < 0.01,
            "mouse screen/world mapping invertible")
    var canvas: Dictionary = Layout.compute(Vector2(640, 360))
    check(Vector2(canvas["offset"]) == Vector2(48, 56) and float(canvas["scale"]) == 1.0,
        "640x360 canvas: room walls at x 32..608, y 40..360 (floor from 48, 56)")
    check(Layout.compute(Vector2(1920, 1080))["scale"] >
        Layout.compute(Vector2(640, 360))["scale"], "render scale changes with window")

    # Existing art uses separate files. Rat has 8 directional images.
    var crypt: Texture2D = load("res://assets/biomes/stone_crypt/tileset_16x16.png") as Texture2D
    check(crypt != null and crypt.get_size() == Vector2(128, 32), "supplied 16px sampler atlas")
    check(Layout.TILE_SIZE == 16 and Contents.TILE == 16.0, "render and collision grid both 16px")
    for entry in [
        {"path":"res://assets/characters/crawler/facing_8.png", "frame":48},
        {"path":"res://assets/enemies/rat/facing_8.png", "frame":32},
        {"path":"res://assets/enemies/brute_boss/facing_8.png", "frame":96}
    ]:
        var sheet: Texture2D = load(entry["path"]) as Texture2D
        check(sheet != null, "facing sheet loads: " + entry["path"])
        if sheet != null:
            check(sheet.get_size() == Vector2(int(entry["frame"])*8, int(entry["frame"])),
                "facing sheet regions valid")
    for i in range(8):
        var angle: float = float(i) * PI / 4.0
        check(Player.facing_from_vector(Vector2.RIGHT.rotated(angle)) == i,
            "eight-way direction %d" % i)
    check(Player.door_crossed(Vector2(272, 2)) == "N" and Player.door_crossed(Vector2(542, 144)) == "E"
        and Player.door_crossed(Vector2(272, 286)) == "S" and Player.door_crossed(Vector2(2, 144)) == "W",
        "door openings detected on all four sides")
    check(Player.door_crossed(Vector2(40, 2)) == "" and Player.door_crossed(Vector2(272, 144)) == "",
        "walls and interior are not doorways")

    # Every gameplay action used by Player/Game exists in the Input Map.
    for action in ["move_up", "move_down", "move_left", "move_right", "fire", "melee",
            "pause", "restart_seed", "new_seed", "debug_level_up", "dodge", "ability_1",
            "ability_2", "use_consumable", "interact", "map"]:
        check(InputMap.has_action(action), "input action defined: " + action)
        check(not InputMap.action_get_events(action).is_empty(), "input action bound: " + action)
    var has_pad := false
    for event in InputMap.action_get_events("fire"):
        has_pad = has_pad or event is InputEventJoypadMotion
    check(has_pad, "fire has a gamepad trigger binding")

    # Six stats, ability modifiers (including negative odd scores), XP thresholds.
    check(RPG.modifier(8) == -1 and RPG.modifier(9) == -1, "negative modifiers floor")
    check(RPG.modifier(10) == 0 and RPG.modifier(15) == 2, "positive modifiers")
    check(RPG.ABILITIES.size() == 6, "six core abilities")
    check(RPG.level_for_xp(0) == 1 and RPG.level_for_xp(299) == 1, "level 1 XP")
    check(RPG.level_for_xp(300) == 2 and RPG.level_for_xp(900) == 3, "XP milestones")
    check(RPG.proficiency(1) == 2 and RPG.proficiency(5) == 3, "proficiency progression")
    var stats: Dictionary = RPG.player_base_scores()
    check(RPG.armor_class(stats) == 12, "DEX-based armor class")
    check(RPG.player_hp_at_level(2, stats) > RPG.player_hp_at_level(1, stats),
        "leveling increases max HP")
    var dice := RandomNumberGenerator.new()
    dice.seed = 123
    var attack: Dictionary = RPG.resolve_attack(dice, 4, 12, 3)
    check(int(attack["d20"]) >= 1 and int(attack["d20"]) <= 20 and bool(attack["hit"]),
        "d20 roll range; contact always lands (PR 3)")
    check(RPG.roll_damage(dice, 6, 2, false) >= 1, "weapon die and ability damage")

    # Allocation is exact, capped, nonnegative, and cannot invent new stat keys.
    var two_points: Dictionary = {"STR": 1, "CON": 1}
    var allocated: Dictionary = RPG.apply_allocation(stats, two_points, 2, 20)
    check(not allocated.is_empty(), "valid level-up allocation accepted")
    check(int(allocated["STR"]) == 15 and int(allocated["CON"]) == 15,
        "point allocation changes intended ability scores")
    check(RPG.apply_allocation(stats, {"STR": 3}, 2, 20).is_empty(),
        "overspending points is rejected")
    check(RPG.apply_allocation(stats, {"STR": -1, "DEX": 3}, 2, 20).is_empty(),
        "negative point allocations are rejected")
    check(RPG.apply_allocation(stats, {"LCK": 2}, 2, 20).is_empty(),
        "unknown abilities rejected")
    var capped: Dictionary = stats.duplicate(true)
    capped["STR"] = 20
    check(RPG.apply_allocation(capped, {"STR": 1, "DEX": 1}, 2, 20).is_empty(),
        "ability cap enforced")
    check(RPG.player_hp_at_level(3, {"CON": 16}) >
        RPG.player_hp_at_level(3, {"CON": 14}), "CON upgrades affect maximum HP")
    check(RPG.armor_class({"DEX": 16}) > RPG.armor_class({"DEX": 14}),
        "DEX upgrades affect armor class")
    check(RPG.level_for_xp(2700) - RPG.level_for_xp(0) == 3,
        "multi-level XP awards preserve all earned levels")

    # PR 6: the level-up view model is a pick 1 of 3 (cards from PerkOffers).
    var menu = CharacterMenu.new()
    var picked: Array = []
    menu.perk_picked.connect(func(index): picked.append(index))
    menu.show_perk_pick([{"kind": "perk", "id": "a", "name": "A"}, {"kind": "stats", "id": "stats:0",
        "name": "B"}, {"kind": "perk", "id": "c", "name": "C"}], {"level": 2, "can_reroll": false})
    check(menu.mode == "level_up" and menu.cards.size() == 3, "level-up menu shows three cards")
    check(menu.pick_card(2) and picked == [2], "picking a card reports its index")
    check(not menu.pick_card(3) and not menu.request_reroll(), "no fourth card; reroll refused when unaffordable")
    menu.show_pause(stats, {"level": 2, "xp": 300})
    check(menu.mode == "pause", "pause page opens")
    menu.free()

    # Enemy templates and AI definitions are editable data, not hard-coded encounters.
    var catalog: Dictionary = Enemies.load_catalogue()
    check(Enemies.validate_catalogue(catalog).is_empty(), "enemy schema and behavior valid")
    check(catalog["enemies"].size() >= 4, "multiple enemy templates")
    check(catalog["enemies"]["spitting_rat"]["attacks"][0]["type"] == "ranged",
        "ranged enemy weapon defined")
    check(catalog["enemies"]["rat_scavenger"]["attacks"][0]["type"] == "melee",
        "melee enemy weapon defined")

    for offset_seed in range(8):
        var generated: Dictionary = Generator.generate(1100 + offset_seed, 22)
        var again: Dictionary = Generator.generate(1100 + offset_seed, 22)
        var rooms: Array = generated["rooms"]
        check(Generator.signature(rooms) == Generator.signature(again["rooms"]),
            "deterministic floor graph")
        check(not Generator.path_between(rooms, 0, int(generated["exit_id"])).is_empty(),
            "floor exit reachable")
        check(collapse.start_seconds(generated, 1) > 0.0,
            "collapse start time works")
        for room_id in [0, 1, 2, int(generated["boss_id"])]:
            var room: Dictionary = rooms[room_id]
            var obstacle_map: Dictionary = Contents.generate(1100+offset_seed,
                room_id, room["neighbors"], String(room["kind"]), 40)
            var repeats: Dictionary = Contents.generate(1100+offset_seed,
                room_id, room["neighbors"], String(room["kind"]), 40)
            check(obstacle_map["props"] == repeats["props"], "deterministic obstacles")
            check(Contents.exits_reachable(obstacle_map["blocked"], room["neighbors"]),
                "every generated doorway reachable")
            check(Contents.is_walkable(Layout.CENTER_CELL, obstacle_map["blocked"]),
                "player start unobstructed")
            var encounter: Array[Dictionary] = Enemies.generate_encounter(catalog,
                String(room["kind"]), 1100+offset_seed, room_id, obstacle_map["blocked"])
            if room["kind"] == "normal":
                # PR 4: 2-3 waves; each wave holds 2..encounters.max_enemies["1"] (4)
                # at depth 1 (band I).
                var waves: Array = Enemies.generate_waves(catalog, "normal", 1100 + offset_seed,
                    room_id, obstacle_map["blocked"])["waves"]
                check(waves.size() >= 2 and waves.size() <= 3, "normal room has 2-3 waves")
                for wave in waves:
                    check(wave.size() >= 2 and wave.size() <=
                        int(catalog["encounters"]["max_enemies"]["1"]), "every wave has multiple enemies")
            if room["kind"] == "boss":
                # PR 7: the boss fights alone; its adds come from summon patterns.
                check(encounter.size() == 1 and bool(encounter[0].get("boss", false)),
                    "boss room holds the boss alone")
            for foe in encounter:
                check(Contents.can_occupy(foe["pos"], float(foe["radius"]), obstacle_map["blocked"]),
                    "enemy spawns on a walkable tile")
                check(not Contents.find_path(obstacle_map["blocked"],
                    Contents.cell_of(foe["pos"]), Layout.CENTER_CELL).is_empty(),
                    "enemy spawn reachable via navigation graph")
    check(Enemies.has_line_of_sight(Vector2(32, 32), Vector2(80, 32), {}),
        "line of sight over open tiles")
    check(not Enemies.has_line_of_sight(Vector2(32, 32), Vector2(80, 32),
        {Vector2i(3, 2): true}), "obstacle blocks projectile line of sight")
