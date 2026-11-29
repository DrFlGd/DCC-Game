extends SceneTree
## Art direction PR: the swappable art pipeline and the presentation layer.
##   - every shipped tiles.json validates; broken mappings (wrong tile size,
##     a cell outside its atlas, an unknown atlas key, a missing slot, a
##     fallback cycle) are rejected; the {cell, atlas} form resolves
##   - the item / prop / decor icon atlases map every key the renderer draws;
##     broken icon mappings are rejected; per-item icons win over kind icons
##   - every enemy sprite (data/enemies.json), the crawler, the companions
##     (hound and royal cat) and the camera drone have a generated sheet.json + sheet.png with all six
##     animations at the right frame size; bosses carry phase 2 and 3 sheets,
##     mini-bosses phase 2; playback timing and the mirrored facings
##   - the Lighting setting persists (and rejects junk), "off" builds no
##     lights and hides the renderer's light layers, budgets hold, the
##     crawler light is never trimmed, enemies never drop below actor_min
##   - 3/4 walls: the south wall sorts in front of every actor, side caps by
##     their row, the north wall is never in the sorted pass
##   - the broadcast overlay's viewer count rises with Ratings
## Run: godot --headless --path game --script res://tests/art_test.gd
## Pure modules are preloaded; the renderer (autoload user) is load()ed.
const Biomes = preload("res://scripts/biomes.gd")
const IconAtlas = preload("res://scripts/art/icon_atlas.gd")
const SpriteSheets = preload("res://scripts/art/sprite_sheets.gd")
const Lighting = preload("res://scripts/art/lighting.gd")
const Settings = preload("res://scripts/core/settings.gd")
const Layout = preload("res://scripts/room_layout.gd")

const CHARACTERS := ["res://assets/characters/crawler", "res://assets/characters/companion",
    "res://assets/characters/royal_cat", "res://assets/characters/camera_drone"]
const BOSSES := ["brute_boss", "sump_warden", "grand_marquee"]
const MINIBOSSES := ["spore_matriarch", "brass_usher"]
var failures := 0
var checks := 0


func _initialize() -> void:
    call_deferred("_run")


func check(condition: bool, detail: String) -> void:
    checks += 1
    if not condition:
        failures += 1
        push_error("FAIL ART: " + detail)


func _run() -> void:
    _test_tiles()
    _test_icons()
    _test_sheets()
    _test_playback()
    _test_lighting_setting()
    _test_lighting()
    _test_renderer()
    _test_broadcast()
    if failures == 0:
        print("PASS (%d checks): tile mappings, icon atlases, sprite sheets, playback, lighting setting and budget, 3/4 wall order, broadcast overlay" % checks)
    quit(1 if failures > 0 else 0)


# --- Tiles -------------------------------------------------------------------------

func _test_tiles() -> void:
    var crypt_path: String = String(Biomes.biome("stone_crypt")["tiles"])
    var base: String = crypt_path.get_base_dir()
    var tiles: Dictionary = Biomes.load_tiles(crypt_path)
    for id in Biomes.ids():
        var path: String = String(Biomes.biome(id).get("tiles", ""))
        if path != "":
            var mapping: Dictionary = Biomes.load_tiles(path)
            var problems: Array[String] = Biomes.validate_tiles(mapping, path.get_base_dir())
            check(problems.is_empty(), "%s tiles.json is a complete drop-in mapping: %s" % [id, ", ".join(problems)])
    var wrong_size: Dictionary = tiles.duplicate(true)
    wrong_size["tile_size"] = 32
    check(not Biomes.validate_tiles(wrong_size, base).is_empty(), "tile_size other than 16 is rejected")
    var outside: Dictionary = tiles.duplicate(true)
    outside["slots"]["floor_a"] = [8, 0]
    check(_mentions(Biomes.validate_tiles(outside, base), "floor_a"), "a cell outside the atlas grid is rejected")
    var unknown: Dictionary = tiles.duplicate(true)
    unknown["slots"]["floor_a"] = {"cell": [0, 0], "atlas": "nope"}
    check(_mentions(Biomes.validate_tiles(unknown, base), "floor_a"), "an unknown atlas key is rejected")
    var missing: Dictionary = tiles.duplicate(true)
    missing["slots"].erase("wall_south")
    check(_mentions(Biomes.validate_tiles(missing, base), "wall_south"), "a missing slot is rejected")
    var no_file: Dictionary = tiles.duplicate(true)
    no_file["atlas"] = "does_not_exist.png"
    check(not Biomes.validate_tiles(no_file, base).is_empty(), "a missing atlas PNG is rejected")
    # The extended form: a second atlas and per-slot variants resolve.
    var extended: Dictionary = tiles.duplicate(true)
    extended["atlases"] = {"pack": String(tiles["atlas"])}
    extended["slots"]["floor_a"] = {"cell": [1, 0], "atlas": "pack", "variants": [[0, 0], [1, 0]]}
    check(Biomes.validate_tiles(extended, base).is_empty(),
        "{cell, atlas, variants} slots and an atlases table validate: %s" % [Biomes.validate_tiles(extended, base)])
    var art: Dictionary = Biomes.art("stone_crypt")
    check(art.has("pieces") and art["pieces"].has("wall_face") and art["pieces"]["wall_face"]["texture"] != null,
        "Biomes.art() resolves pieces with their texture")


func _mentions(problems: Array[String], word: String) -> bool:
    for line in problems:
        if line.contains(word):
            return true
    return false


# --- Icons -------------------------------------------------------------------------

func _test_icons() -> void:
    for path in [IconAtlas.ITEMS, IconAtlas.DECOR]:
        var data = JSON.parse_string(FileAccess.get_file_as_string(path))
        check(data is Dictionary, "%s parses" % path)
        if not data is Dictionary:
            continue
        var must: Array = IconAtlas.ITEM_KEYS if path == IconAtlas.ITEMS else []
        var problems: Array[String] = IconAtlas.validate(data, path.get_base_dir(), must)
        check(problems.is_empty(), "%s maps every key inside its PNG: %s" % [path, ", ".join(problems)])
        var broken: Dictionary = data.duplicate(true)
        var group: String = "icons" if path == IconAtlas.ITEMS else "decor"
        var first: String = String(broken[group].keys()[0])
        broken[group][first] = [99, 99]
        check(_mentions(IconAtlas.validate(broken, path.get_base_dir(), must), first),
            "%s: a cell outside the grid is rejected" % path)
        if path == IconAtlas.ITEMS:
            var missing: Dictionary = data.duplicate(true)
            missing["icons"].erase("prop:explosive")
            check(_mentions(IconAtlas.validate(missing, path.get_base_dir(), must), "prop:explosive"),
                "an unmapped required icon is rejected")
    var items: Dictionary = IconAtlas.load_atlas(IconAtlas.ITEMS)
    check(not items.is_empty() and items["icons"].size() >= IconAtlas.ITEM_KEYS.size(), "item atlas loads")
    var generic: Dictionary = IconAtlas.lookup(items, "wpn_not_an_item", "kind:weapon")
    check(not generic.is_empty() and generic["region"].size == Vector2(16, 16), "unknown ids fall back to the kind icon")
    items["items"]["wpn_test"] = {"texture": generic["texture"], "region": Rect2(16, 16, 16, 16)}
    check(IconAtlas.lookup(items, "wpn_test", "kind:weapon")["region"] == Rect2(16, 16, 16, 16),
        "a per-item icon wins over its kind icon")
    items["items"].erase("wpn_test")
    var decor: Dictionary = IconAtlas.load_atlas(IconAtlas.DECOR)
    var banners: int = 0
    for name in decor.get("decor", {}).keys():
        if String(name).begins_with("banner_"):
            banners += 1
            check(decor["decor"][name]["region"].size.x == 32.0, "%s spans two tiles" % name)
    check(banners >= 3, "decor atlas has the ON AIR / LIVE / VOTE banners (%d)" % banners)


# --- Sprite sheets -----------------------------------------------------------------

func _sprite_folders() -> Dictionary:
    var folders: Dictionary = {}
    var data = JSON.parse_string(FileAccess.get_file_as_string("res://data/enemies.json"))
    for id in Dictionary(data.get("sprite_sheets", {})).keys():
        folders[String(id)] = SpriteSheets.folder_of(String(data["sprite_sheets"][id]["path"]))
    for path in CHARACTERS:
        folders[String(path).get_file()] = path
    return folders


func _test_sheets() -> void:
    var folders: Dictionary = _sprite_folders()
    check(folders.size() >= 18, "every enemy, boss and character has a sprite folder (%d)" % folders.size())
    for id in folders.keys():
        var folder: String = folders[id]
        var json_path: String = folder + "/sheet.json"
        check(FileAccess.file_exists(json_path), "%s has sheet.json" % id)
        if not FileAccess.file_exists(json_path):
            continue
        var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(json_path))
        var texture: Texture2D = load(folder + "/sheet.png") as Texture2D
        check(texture != null, "%s has sheet.png" % id)
        if texture == null:
            continue
        var problems: Array[String] = SpriteSheets.validate(data, Vector2i(texture.get_width(), texture.get_height()))
        check(problems.is_empty(), "%s sheet is complete: %s" % [id, ", ".join(problems)])
        var sheet: Dictionary = SpriteSheets.info(folder + "/facing_8.png")
        check(not sheet.is_empty() and sheet["path"] == folder, "%s loads from its legacy sprite path" % id)
        check(bool(data.get("generated", false)) and String(data.get("license", "")).contains("original"),
            "%s is labelled original generated art" % id)
        var cell: Vector2 = sheet["cell"]
        check(int(cell.x) % 8 == 0 and cell.x == cell.y and cell.x >= 24.0,
            "%s cells are square multiples of 8 (%s)" % [id, str(cell)])
        var pivot: Vector2 = sheet["pivot"]
        check(pivot.x > 0.0 and pivot.x < cell.x and pivot.y > 0.0 and pivot.y < cell.y, "%s pivot is inside its cell" % id)
        var anims: Dictionary = sheet["anims"]
        check(int(anims["walk"]["frames"]) == 4 and int(anims["windup"]["frames"]) == 2
            and int(anims["strike"]["frames"]) == 2 and int(anims["hurt"]["frames"]) == 1
            and int(anims["idle"]["frames"]) >= 2 and int(anims["idle"]["frames"]) <= 4
            and int(anims["death"]["frames"]) >= 4 and int(anims["death"]["frames"]) <= 6,
            "%s frame counts follow STYLE_GUIDE §6" % id)
        var wanted: int = 3 if BOSSES.has(id) else (2 if MINIBOSSES.has(id) else 1)
        var phases: Dictionary = sheet["phases"]
        check(phases.size() == wanted - 1, "%s has %d phase sheet(s)" % [id, wanted - 1])
        for p in phases.keys():
            var phase: Texture2D = phases[p]
            check(phase != null and phase.get_size() == texture.get_size(), "%s phase %d matches the base sheet" % [id, p])
        if FileAccess.file_exists(folder + "/facing_8.png") and data.get("id", "") != "companion":
            var legacy: Texture2D = load(folder + "/facing_8.png") as Texture2D
            check(legacy != null and legacy.get_width() == legacy.get_height() * 8,
                "%s keeps the legacy 8-facing strip" % id)


func _test_playback() -> void:
    var sheet: Dictionary = SpriteSheets.info("res://assets/enemies/rat/facing_8.png")
    var walk: Dictionary = sheet["anims"]["walk"]
    var start: int = int(walk["start"])
    var fps: float = float(walk["fps"])
    check(SpriteSheets.column(sheet, "walk", 0.0) == start, "walk starts at its first column")
    check(SpriteSheets.column(sheet, "walk", 4.0 / fps + 0.001) == start, "walk loops")
    var death: Dictionary = sheet["anims"]["death"]
    check(SpriteSheets.column(sheet, "death", 99.0) == int(death["start"]) + int(death["frames"]) - 1,
        "death holds its last frame")
    check(SpriteSheets.column(sheet, "nonsense", 0.0) == int(sheet["anims"]["idle"]["start"]),
        "unknown animations fall back to idle")
    check(is_equal_approx(SpriteSheets.length(sheet, "strike"), 2.0 / float(sheet["anims"]["strike"]["fps"])),
        "length() comes from the sheet's frames and fps")
    # Legacy facing index: E, SE, S, SW, W, NW, N, NE; west side mirrors east.
    var rows: Array = sheet["rows"]
    check(SpriteSheets.row_for(sheet, 0) == [rows.find("E"), false] and SpriteSheets.row_for(sheet, 4) == [rows.find("E"), true]
        and SpriteSheets.row_for(sheet, 3) == [rows.find("SE"), true] and SpriteSheets.row_for(sheet, 6) == [rows.find("N"), false],
        "facings map onto 5 rows with mirrored west sides")
    var boss: Dictionary = SpriteSheets.info("res://assets/enemies/brute_boss/facing_8.png")
    check(SpriteSheets.frame(boss, 2, "idle", 0.0, 3)["texture"] == boss["phases"][3]
        and SpriteSheets.frame(boss, 2, "idle", 0.0, 1)["texture"] == boss["texture"], "boss phases pick their sheet")
    check(SpriteSheets.info("res://assets/enemies/not_a_sprite/facing_8.png").is_empty(),
        "a folder without sheet.json falls back (empty info)")


# --- Lighting ------------------------------------------------------------------------

func _test_lighting_setting() -> void:
    var path := "user://art_test_settings.cfg"
    var settings = Settings.new(path)
    check(settings.lighting == "full" and settings.broadcast_filter, "lighting defaults to full, filter on")
    check(settings.set_value("lighting", "reduced") and settings.set_value("broadcast_filter", false),
        "lighting and broadcast_filter accept valid values")
    check(not settings.set_value("lighting", "dazzling") and settings.lighting == "reduced", "junk lighting is rejected")
    check(settings.save_settings(), "settings save")
    var loaded = Settings.new(path)
    check(loaded.load_settings() and loaded.lighting == "reduced" and not loaded.broadcast_filter,
        "lighting and broadcast filter persist")
    loaded.set_value("lighting", "off")
    loaded.save_settings()
    var again = Settings.new(path)
    again.load_settings()
    check(again.lighting == "off", "lighting off persists")
    DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _busy_ctx() -> Dictionary:
    var torches: Array = []
    var hazards: Array = []
    for i in range(40):
        torches.append(Vector2(float(i) * 13.0, -6.0))
        hazards.append({"pos": Vector2(float(i) * 11.0, 100.0), "radius": 30.0})
    return {"biome": "stone_crypt", "kind": "boss", "time": 1.0, "crawler": Vector2(200, 200),
        "torches": torches, "hazards": hazards, "spotlights": 2, "shots": [{"pos": Vector2(10, 10), "owner": "player"}]}


func _test_lighting() -> void:
    check(Lighting.validate().is_empty(), "lighting.json validates: %s" % [Lighting.validate()])
    var light = Lighting.new()
    light.mode = "off"
    light.build(_busy_ctx())
    check(light.lights.is_empty() and light.ambient == Color.WHITE and not light.enabled(),
        "lighting off builds no lights and a white ambient")
    check(light.actor_tint(Vector2(100, 100)) == Color.WHITE and light.sample(Vector2.ZERO) == Color.WHITE,
        "lighting off leaves every sprite untinted")
    light.mode = "full"
    light.build(_busy_ctx())
    check(light.lights.size() == 32, "full lighting caps at 32 lights (%d)" % light.lights.size())
    check(String(light.lights[0]["kind"]) == "crawler", "the crawler light is never trimmed")
    var params: Dictionary = light.shader_params(Layout.compute(Layout.CANVAS))
    check(int(params["light_count"]) == light.lights.size() and PackedVector4Array(params["lights"]).size() == 32,
        "shader params carry a bounded uniform array")
    light.mode = "reduced"
    light.build(_busy_ctx())
    check(light.lights.size() == 12, "reduced lighting caps at 12 lights (%d)" % light.lights.size())
    var shots := 0
    for entry in light.lights:
        if String(entry["kind"]).ends_with("_shot"):
            shots += 1
    check(shots == 0, "reduced lighting skips projectile lights")
    light.mode = "full"
    light.build({"biome": "stone_crypt", "kind": "boss"})
    var floor_value: float = float(Lighting.config()["actor_min"]["enemy"])
    var tint: Color = light.actor_tint(Vector2(500, 280), "enemy")
    check(maxf(tint.r, maxf(tint.g, tint.b)) >= floor_value - 0.001,
        "enemies in the dark are still drawn at actor_min (%.2f)" % maxf(tint.r, maxf(tint.g, tint.b)))
    var dark: Color = light.ambient
    light.high_contrast = true
    light.build({"biome": "stone_crypt", "kind": "boss"})
    check(light.ambient.v > dark.v, "high contrast lifts the ambient")


# --- Renderer: 3/4 draw order and the lighting switch --------------------------------

func _test_renderer() -> void:
    var Renderer = load("res://scripts/room_renderer.gd")
    var links := {"N": 1, "E": 2, "S": 3, "W": 4}
    var pieces: Array = Renderer.wall_pieces(links)
    var deepest_actor: float = Layout.ARENA.end.y + 40.0
    var south := 0
    for piece in pieces:
        var center: Vector2 = piece["center"]
        check(center.y > 0.0, "no north wall piece is in the sorted pass (%s)" % piece["slot"])
        if String(piece["slot"]) == "wall_south" or String(piece.get("door", "")) == "S":
            south += 1
            check(float(piece["key"]) > deepest_actor, "the south wall draws in front of every actor")
        elif String(piece["slot"]).begins_with("wall_edge"):
            var row: int = int(floorf((center.y + Renderer.WALL_LIFT) / 16.0))
            check(is_equal_approx(float(piece["key"]), float(row + 1) * 16.0),
                "side cap row %d sorts at its tile's bottom edge" % row)
    check(south == Layout.COLUMNS - 2 + 1, "south caps cover the wall except the door gap, plus its door (%d)" % south)
    var closed: Array = Renderer.wall_pieces({})
    var doors := 0
    for piece in closed:
        if String(piece["slot"]) == "door":
            doors += 1
    check(doors == 0, "a room without links has no door pieces")
    # An actor whose feet are at y sorts between the side caps above and below it.
    var actor_y := 100.0
    var before := 0
    var after := 0
    for piece in pieces:
        if String(piece["slot"]) == "wall_edge_w":
            if float(piece["key"]) <= actor_y:
                before += 1
            else:
                after += 1
    check(before == 6 and after == Layout.ROWS - 6 - 2, "y-sort splits the west caps around an actor (%d / %d)" % [before, after])
    check(Renderer.anim_for("winding_up", 0.0, false) == "windup" and Renderer.anim_for("attacking", 0.0, false) == "strike"
        and Renderer.anim_for("chasing", 30.0, false) == "walk" and Renderer.anim_for("idle", 0.0, false) == "idle"
        and Renderer.anim_for("chasing", 30.0, true) == "hurt" and Renderer.anim_for("stunned", 0.0, false) == "hurt",
        "enemy AI states map onto sheet animations")
    var renderer = Renderer.new()
    get_root().add_child(renderer)
    renderer.set_process(false)
    var shared = Settings.shared()
    var saved: String = shared.lighting
    shared.set_value("lighting", "off")
    renderer.sync_lighting_settings()
    renderer.lighting.build({"crawler": Vector2.ZERO})
    check(not renderer.light_layer.visible and not renderer.glow_layer.visible and renderer.lighting.lights.is_empty()
        and renderer.light_viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
        "Lighting off hides the light map and glow layers, stops the light map viewport and removes every light")
    check(renderer.light_viewport.size == Vector2i(576, 320), "the light map renders at world resolution (walls included)")
    shared.set_value("lighting", "full")
    renderer.sync_lighting_settings()
    check(renderer.light_layer.visible and renderer.glow_layer.visible, "Lighting full shows the light layers")
    shared.set_value("lighting", saved)
    renderer.queue_free()


# --- Broadcast overlay -----------------------------------------------------------------

func _test_broadcast() -> void:
    var Overlay = load("res://scripts/ui/broadcast_overlay.gd")
    check(Overlay.viewers_for(0.0, 100.0) < Overlay.viewers_for(50.0, 100.0)
        and Overlay.viewers_for(50.0, 100.0) < Overlay.viewers_for(100.0, 100.0), "viewers rise with the Ratings meter")
    check(Overlay.format_viewers(950.0) == "950" and Overlay.format_viewers(12400.0) == "12.4K"
        and Overlay.format_viewers(120000.0) == "120K", "viewer counts read like a broadcast bug")
