extends SceneTree
## Royal cat companion (Her Royal Purrness, cmp_royal_cat) and the crawler
## restyle: the cat's companions.json record and validation (missile attack,
## caster behaviour, untargetable, original lines), the Companion setting
## (Cat / Off / Hound: validated, persisted, applied at run start, the off
## switch), following and the shoulder perch, the missile cooldown, picking
## the nearest visible enemy, missiles hitting and damaging through
## apply_damage (source "companion", companion_damage telemetry, never
## RunState.rng), no casts without enemies, the cat never targeted or downed,
## and both generated sheets (layout, sizes, signature colours).
## Frames are stepped by hand (1/60 s).
## Run: godot --headless --path game --script res://tests/royal_cat_test.gd
## Autoloads are fetched at runtime and game scripts load()ed (see run_all.sh).
const Settings = preload("res://scripts/core/settings.gd")
const SpriteSheets = preload("res://scripts/art/sprite_sheets.gd")
const SEED := 424242
const FRAME := 1.0 / 60.0
const CAT := "cmp_royal_cat"
const SCRATCH := "user://royal_cat_test.cfg"
## Names and words from the books the project must not borrow (standing
## rule: original writing only).
const BANNED := ["donut", "carl", "mongo", "princess", "mordecai", "zev", "katia"]
var failures := 0
var checks := 0
var game
var rs: Node
var events: Node
var Enemies
var AI
var Companions
var announced: Array = []
var damaged: Array = []


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    checks += 1
    if not condition:
        failures += 1
        push_error("FAIL ROYAL CAT: " + detail)


func _run() -> void:
    rs = get_root().get_node("RunState")
    events = get_root().get_node("Events")
    Enemies = load("res://scripts/enemy_system.gd")
    AI = load("res://scripts/companion_ai.gd")
    Companions = load("res://scripts/companions.gd")
    events.announcement_requested.connect(func(trigger, context):
        if String(trigger).begins_with("companion_"):
            announced.append([String(trigger), String(context.get("text", ""))]))
    events.enemy_damaged.connect(func(id, amount, _crit): damaged.append([id, amount]))
    _test_data()
    _test_setting()
    _test_sheets()
    game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    _test_run_start_and_off_switch()
    game.start_run(SEED, "", "cat")
    _test_follow_and_perch()
    _test_no_enemies()
    _test_nearest_target()
    _test_cooldown()
    _test_missile_hits()
    _test_kill()
    _test_not_targetable()
    game.queue_free()
    if failures == 0:
        print("PASS (%d checks): royal cat data, Companion setting and off switch, sheets, follow and perch, " % checks
            + "no enemies, nearest target, cooldown, missile hits, kill, never targeted or downed")
    quit(1 if failures > 0 else 0)


func _cat() -> Dictionary:
    return Companions.definition(CAT)


func _missile() -> Dictionary:
    return _cat()["attacks"][0]


## Obstacle-free copy of the current room with `foes`; crawler at `at`, the
## cat a little behind it with every timer cleared.
func _arena(foes: Array, at: Vector2 = Vector2(192, 192)) -> Array:
    var room: Dictionary = rs.current_room()
    room["blocked"] = {}
    room["enemies"] = foes
    room["pickups"] = []
    game.combat.clear_projectiles()
    game.combat.clear_hazards()
    game.player.world_position = at
    game.player.aim_direction = Vector2.RIGHT
    rs.hp = 500
    damaged.clear()
    var buddy: Dictionary = game.companion.state
    buddy["pos"] = at + Vector2(-14, 0)
    buddy["cooldowns"] = {}
    buddy["wind_up"] = 0.0
    buddy["recovery"] = 0.0
    buddy["cast_flash"] = 0.0
    buddy["cast_targets"] = []
    buddy["perched"] = false
    buddy["crawler_still"] = 0.0
    buddy["last_crawler"] = at
    buddy["state"] = "follow"
    return room["enemies"]


func _rat(at: Vector2, id: String, hp: int = 500) -> Dictionary:
    var foe: Dictionary = Enemies.make_instance(game.catalogue, "rat_scavenger", at, 1, "", id)
    foe["hp"] = hp
    foe["max_hp"] = hp
    foe["dormant"] = 0.0
    return foe


## Steps the cat and the projectiles (enemies stay put: they are not stepped).
## Returns the times (s from the start) at which missiles left.
func _step(seconds: float) -> Array:
    var releases: Array = []
    var elapsed := 0.0
    while elapsed < seconds - 0.0001:
        var before: int = game.companion.missiles_fired
        game.companion.update(FRAME, game.companion.build_world())
        game.combat.update_projectiles(FRAME)
        elapsed += FRAME
        if game.companion.missiles_fired > before:
            releases.append(elapsed)
    return releases


# --- Data ----------------------------------------------------------------------------

func _test_data() -> void:
    var catalogue: Dictionary = Companions.load_catalogue()
    check(Companions.validate(catalogue).is_empty(), "companions.json validates: %s" % [Companions.validate(catalogue)])
    var cat: Dictionary = _cat()
    check(Companions.DEFAULT_ID == CAT, "the royal cat is the default companion")
    check(String(cat.get("name", "")) == "Her Royal Purrness" and cat.get("adaptation_type") == "original",
        "cmp_royal_cat is the original Her Royal Purrness")
    check(Companions.behaviour(cat) == "caster" and not Companions.is_targetable(cat)
        and not Companions.is_commandable(cat), "a caster that is neither targetable nor commandable")
    var missile: Dictionary = _missile()
    check(String(missile["type"]) == "missile" and is_equal_approx(float(missile["cooldown"]), 2.0),
        "magic missile on a 2.0 s cooldown (%s)" % missile.get("cooldown"))
    check(int(missile["damage_min"]) == 1 and int(missile["damage_max"]) == 2
        and float(missile["damage_per_depth"]) <= 0.5 and int(missile["max_targets"]) == 1,
        "low damage: 1-2 + 0.5 per depth, one target per volley")
    for key in ["range", "missile_speed", "turn_rate", "missile_ttl", "wind_up", "first_delay"]:
        check(missile.has(key), "the missile record carries %s" % key)
    check(FileAccess.file_exists(Companions.sheet_path(cat).path_join("sheet.json")), "the cat's sheet exists")
    check(catalogue["companions"].has("cmp_scrap_hound"), "the Scrap Hound stays in the catalogue")
    # Original writing only: no book names in the name, description or lines.
    var text: String = (String(cat["name"]) + " " + String(cat["description"])).to_lower()
    for kind in cat["lines"]:
        if cat["lines"][kind] is Array:
            for line in cat["lines"][kind]:
                text += " " + String(line).to_lower()
    for word in BANNED:
        check(not text.contains(word), "the cat's text avoids '%s'" % word)
    for kind in ["spawned", "floor", "kill"]:
        check(Array(cat["lines"].get(kind, [])).size() >= 1, "lines.%s has a line" % kind)
    # The validator rejects broken cat records.
    var cases := {
        "damage_min above damage_max": func(r): r["attacks"][0]["damage_min"] = 5,
        "max_targets 0": func(r): r["attacks"][0]["max_targets"] = 0,
        "missile_speed 0": func(r): r["attacks"][0]["missile_speed"] = 0,
        "a melee attack on a caster": func(r): r["attacks"][0]["type"] = "melee",
        "an unknown behaviour": func(r): r["behaviour"] = "sleeper",
        "no spawn line": func(r): r["lines"].erase("spawned"),
        "a missing sheet": func(r): r["sheet"] = "res://assets/characters/no_such_cat",
        "targetable not a bool": func(r): r["targetable"] = "nope",
        "a perch with no delay": func(r): r["perch"]["delay"] = 0,
    }
    for label in cases:
        var broken: Dictionary = catalogue.duplicate(true)
        cases[label].call(broken["companions"][CAT])
        check(not Companions.validate(broken).is_empty(), "the validator rejects %s" % label)


# --- Setting -------------------------------------------------------------------------

func _test_setting() -> void:
    var settings = Settings.new(SCRATCH)
    check(settings.companion == "cat", "the Companion setting defaults to cat")
    check(Settings.KEYS.has("companion") and Settings.COMPANION_MODES == ["cat", "off", "hound"],
        "companion is a setting key with Cat / Off / Hound")
    check(settings.set_value("companion", "off") and settings.companion == "off", "off is accepted")
    check(not settings.set_value("companion", "dragon") and settings.companion == "off", "junk is rejected")
    check(not settings.set_value("companion", 3) and settings.companion == "off", "a number is rejected")
    check(settings.set_value("companion", "hound"), "hound is accepted")
    check(settings.save_settings(), "settings save")
    var loaded = Settings.new(SCRATCH)
    check(loaded.load_settings() and loaded.companion == "hound", "the companion round-trips through the file")
    var file := ConfigFile.new()
    file.load(SCRATCH)
    file.set_value(Settings.SECTION, "companion", "kraken")
    file.save(SCRATCH)
    var repaired = Settings.new(SCRATCH)
    repaired.load_settings()
    check(repaired.companion == "cat", "a junk value on disk falls back to cat")
    DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH))
    var screen = load("res://scripts/ui/settings_screen.gd")
    check(screen.COMPANION_NAMES.size() == Settings.COMPANION_MODES.size(),
        "the settings screen names every companion option")


# --- Run start and the off switch ----------------------------------------------------

func _test_run_start_and_off_switch() -> void:
    var saved: String = game.settings.companion
    game.settings.companion = "cat"
    game.start_run(SEED)
    check(rs.companion_mode == "cat" and rs.companion_id == CAT and game.companion != null
        and game.companion.companion_id == CAT and game.companion.is_up(),
        "the cat setting gives the royal cat at run start")
    var cat_rng: int = rs.rng.state
    game.settings.companion = "off"
    game.start_run(SEED)
    check(not rs.companion_enabled and game.companion == null and game.combat.companion == null
        and game.hud.companion == null, "Off: no companion at all")
    check(rs.rng.state == cat_rng, "the cat consumes no RunState.rng roll at run start")
    game.settings.companion = "hound"
    game.start_run(SEED)
    check(game.companion != null and game.companion.companion_id == "cmp_scrap_hound"
        and not game.companion.is_caster(), "Hound brings the Scrap Hound back")
    game.settings.companion = "cat"
    game.start_run(SEED)
    check(game.companion != null and game.companion.companion_id == CAT and game.companion.is_caster(),
        "switching back to Cat between runs swaps the companion")
    game.settings.companion = "off"
    game.start_run(SEED, "", "cat")
    check(game.companion != null and game.companion.companion_id == CAT,
        "start_run's companion argument overrides the setting")
    game.settings.companion = saved


# --- Follow and perch ----------------------------------------------------------------

func _test_follow_and_perch() -> void:
    _arena([])
    var follow: float = float(_cat()["follow_distance"])
    game.companion.state["pos"] = Vector2(192 + 90, 192)
    # Walk the crawler a little every frame so she never perches.
    for i in range(150):
        game.player.world_position = Vector2(192, 192) + Vector2(0, float(i % 2) * 0.5)
        game.companion.update(FRAME, game.companion.build_world())
    var gap: float = game.companion.position().distance_to(game.player.world_position)
    check(gap <= follow + 1.0 and not game.companion.is_perched(),
        "she trots back within follow_distance while the crawler moves (%.1f px)" % gap)
    var delay: float = float(_cat()["perch"]["delay"])
    _step(delay + 0.2)
    check(game.companion.is_perched(), "after %.1f s standing still she perches on the shoulder" % delay)
    check(game.companion.position().distance_to(game.player.world_position) <= 5.0,
        "perched: her ground point is on the crawler")
    check(game.companion.sort_y() > game.player.world_position.y + 24.0 * 0.28,
        "perched: she draws in front of the crawler")
    check(game.companion.cast_origin().y < game.player.world_position.y - 6.0,
        "perched: missiles leave from shoulder height (%.1f above the crawler's position)"
        % (game.player.world_position.y - game.companion.cast_origin().y))
    game.player.world_position += Vector2(12, 0)
    game.companion.update(FRAME, game.companion.build_world())
    check(not game.companion.is_perched(), "she hops down as soon as the crawler moves")
    # Leash: far away she reappears beside the crawler.
    game.companion.state["pos"] = game.player.world_position + Vector2(300, 0)
    game.companion.update(FRAME, game.companion.build_world())
    check(game.companion.position().distance_to(game.player.world_position) <= follow + 1.0,
        "beyond leash_distance she teleports beside the crawler")


# --- Casting -------------------------------------------------------------------------

func _test_no_enemies() -> void:
    _arena([])
    check(_step(5.0).is_empty() and game.combat.projectiles.is_empty(), "no enemies: no missile in 5 s")
    var sleeper: Dictionary = _rat(Vector2(240, 192), "dormant_1")
    sleeper["dormant"] = 999.0
    _arena([sleeper])
    check(_step(3.0).is_empty(), "a dormant enemy is not a target")
    _arena([_rat(Vector2(192 + float(_missile()["range"]) + 60.0, 192), "far_1")])
    check(_step(3.0).is_empty(), "an enemy beyond range is not a target")


func _test_nearest_target() -> void:
    var here := Vector2(178, 192)
    var near: Dictionary = _rat(Vector2(230, 192), "near")
    var far: Dictionary = _rat(Vector2(178, 300), "far")
    var hidden: Dictionary = _rat(Vector2(150, 192), "hidden")
    var foes: Array = _arena([far, near, hidden])
    var blocked: Dictionary = {}
    blocked[Vector2i(int(floorf(164.0 / 16.0)), 12)] = true
    var world := {"foes": foes, "blocked": blocked}
    var picks: Array = AI.missile_targets(here, _missile(), world)
    check(picks.size() == 1 and String(picks[0]["instance_id"]) == "near",
        "the nearest visible enemy is picked; a nearer one behind a wall is not (%s)" % [_ids(picks)])
    world["blocked"] = {}
    picks = AI.missile_targets(here, _missile(), world)
    check(String(picks[0]["instance_id"]) == "hidden", "with a clear line the nearest one wins")
    var two: Dictionary = _missile().duplicate(true)
    two["max_targets"] = 2
    picks = AI.missile_targets(here, two, world)
    check(_ids(picks) == ["hidden", "near"], "max_targets 2: the two nearest, nearest first (%s)" % [_ids(picks)])
    # Live: the volley's missile flies at the nearest enemy.
    _arena([_rat(Vector2(260, 192), "live_far"), _rat(Vector2(150, 220), "live_near")])
    _step(float(_missile()["wind_up"]) + 2.0 * FRAME)
    check(game.combat.projectiles.size() == 1
        and String(game.combat.projectiles[0]["target_id"]) == "live_near"
        and String(game.combat.projectiles[0]["owner"]) == "companion",
        "the missile is a companion projectile aimed at the nearest enemy")


func _ids(foes: Array) -> Array:
    var out: Array = []
    for foe in foes:
        out.append(String(foe["instance_id"]))
    return out


func _test_cooldown() -> void:
    _arena([_rat(Vector2(260, 192), "dummy", 100000)])
    var releases: Array = _step(6.5)
    var cooldown: float = float(_missile()["cooldown"])
    check(releases.size() == 4, "6.5 s in range: volleys at 0.25, 2.25, 4.25 and 6.25 s (%s)" % [releases])
    check(releases.size() > 0 and absf(float(releases[0]) - float(_missile()["wind_up"])) <= 2.0 * FRAME,
        "the first missile leaves after the wind-up (%s)" % [releases])
    for i in range(1, releases.size()):
        var gap: float = float(releases[i]) - float(releases[i - 1])
        check(absf(gap - cooldown) <= 2.0 * FRAME, "volleys are cooldown apart (%.3f s)" % gap)
    var info: Dictionary = game.companion.hud_info()
    check(not bool(info["targetable"]) and float(info["charge"]) >= 0.0 and float(info["charge"]) <= 1.0,
        "hud_info reports the charge for the CAT pip")
    # A room entry holds the first cast for first_delay.
    game.companion._on_room_entered(0, "normal", {}, true)
    var key: String = String(_missile()["id"])
    check(float(game.companion.state["cooldowns"][key]) >= float(_missile()["first_delay"]) - 0.001,
        "a room entry holds the first missile for first_delay")


func _test_missile_hits() -> void:
    var foes: Array = _arena([_rat(Vector2(250, 192), "target", 500)])
    var rng_before: int = rs.rng.state
    var telemetry_before: int = int(rs.telemetry.get("companion_damage", 0))
    var player_target: String = game.combat.last_player_target
    _step(1.2)
    var lost: int = 500 - int(foes[0]["hp"])
    check(lost >= 1 and lost <= 2, "one depth-1 missile deals 1-2 damage (%d)" % lost)
    check(damaged.size() == 1 and String(damaged[0][0]) == "target", "enemy_damaged fires for the hit")
    check(int(rs.telemetry.get("companion_damage", 0)) - telemetry_before == lost,
        "the damage is counted as companion_damage")
    check(rs.rng.state == rng_before, "missiles never touch RunState.rng")
    check(game.combat.last_player_target == player_target, "a cat hit is not the crawler's hit")
    check(game.combat.projectiles.is_empty(), "the missile is spent on the hit")
    var deep := []
    for _i in range(40):
        deep.append(game.companion.missile_damage(_missile(), 6))
    check(deep.min() >= 3 and deep.max() <= 4, "at depth 6 a missile deals 3-4 (%s..%s)" % [deep.min(), deep.max()])


func _test_kill() -> void:
    var foes: Array = _arena([_rat(Vector2(250, 192), "victim", 1)])
    announced.clear()
    var kills_before: int = int(rs.telemetry.get("companion_kills", 0))
    var xp_before: int = rs.xp
    game.companion._kill_announced = false
    _step(1.2)
    check(foes.is_empty(), "a 1 HP enemy dies to a missile")
    check(int(rs.telemetry.get("companion_kills", 0)) == kills_before + 1, "the kill counts as companion_kills")
    check(rs.xp > xp_before, "the crawler still gets the XP")
    var kill_lines: Array = announced.filter(func(a): return a[0] == "companion_kill")
    check(kill_lines.size() == 1, "her first kill of the floor gets an announcer line")
    _arena([_rat(Vector2(250, 192), "victim_2", 1)])
    _step(1.2)
    check(announced.filter(func(a): return a[0] == "companion_kill").size() == 1, "only once per floor")


func _test_not_targetable() -> void:
    var foes: Array = _arena([_rat(Vector2(170, 192), "biter")])
    var cat = game.companion
    check(not cat.is_hittable(), "the cat is never hittable")
    var world := {}
    cat.add_to_world(world)
    check(not bool(world["companion_alive"]), "enemies see no targetable companion")
    check(not game.combat.hit_companion(30, 8, 5), "enemy strikes on her do nothing")
    check(game.combat.apply_damage(cat, 999, {"source": "rat_scavenger"}) == 0 and cat.is_up(),
        "apply_damage on her does nothing: never downed")
    cat.state["pos"] = Vector2(170, 192)
    for _i in range(240):
        game.combat.update_enemies(FRAME)
    check(String(foes[0].get("target", "player")) != "companion", "an enemy beside her never targets her")
    game.combat.projectiles.append({"pos": cat.position(), "velocity": Vector2(1, 0), "ttl": 1.0,
        "owner": "enemy", "die": 6, "bonus": 2, "attack_bonus": 5, "source": "spitting_rat"})
    game.combat.update_projectiles(FRAME)
    check(cat.is_up() and String(cat.state["state"]) != "downed", "enemy bullets pass through her")


# --- Sheets --------------------------------------------------------------------------

func _test_sheets() -> void:
    var crawler: Dictionary = _sheet_checks("res://assets/characters/crawler", 16.0, 20.0)
    var cat: Dictionary = _sheet_checks("res://assets/characters/royal_cat", 10.0, 12.0)
    # Signature colours in the idle south frame (palette.py hex values).
    for pair in [["#ff86c8", "pink boxers"], ["#ea4a4a", "red hearts"], ["#0e0c15", "black outline and vest"],
            ["#d58a52", "skin-tone arms"], ["#1d1a28", "black cape and vest"]]:
        check(crawler.has(pair[0]), "the crawler's idle frame shows %s (%s)" % [pair[1], pair[0]])
    for pair in [["#7a2a8c", "the purple crown"], ["#ff86c8", "the pink tag"], ["#d58a52", "tabby fur"],
            ["#0e0c15", "the sunglasses"]]:
        check(cat.has(pair[0]), "the cat's idle frame shows %s (%s)" % [pair[1], pair[0]])
    check(not crawler.has("#2f8f8a"), "the crawler is no longer teal-topped")


## Layout checks for a generated character sheet; returns the hex colours of
## its idle south frame.
func _sheet_checks(folder: String, low: float, high: float) -> Dictionary:
    var sheet: Dictionary = SpriteSheets.info(folder)
    check(not sheet.is_empty(), "%s loads" % folder)
    if sheet.is_empty():
        return {}
    var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder + "/sheet.json"))
    var image := Image.load_from_file(ProjectSettings.globalize_path(folder + "/sheet.png"))
    var cell: int = int(data["cell"][0])
    check(int(data["columns"]) == 19 and Array(data["rows"]) == ["S", "SE", "E", "NE", "N"],
        "%s: 5 facings x 19 columns" % folder)
    check(image.get_width() == cell * 19 and image.get_height() == cell * 5, "%s: sheet size matches the cell" % folder)
    for anim in ["idle", "walk", "windup", "strike", "hurt", "death"]:
        check(data["anims"].has(anim), "%s: has the %s animation" % [folder, anim])
    var height: float = SpriteSheets.body_height(sheet)
    check(height >= low and height <= high, "%s: idle height %.0f px in %.0f-%.0f" % [folder, height, low, high])
    var colours := {}
    for y in range(cell):
        for x in range(cell):
            var c: Color = image.get_pixel(x, y)
            if c.a > 0.5:
                colours["#" + c.to_html(false)] = true
    return colours
