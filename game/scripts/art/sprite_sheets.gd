extends RefCounted
## Generated sprite sheets v2 (art direction PR; tools/sprites/gen_sprites.py).
##
## A sprite folder holds `sheet.png` (+ `sheet_p2.png` / `sheet_p3.png` for
## boss phases) and `sheet.json`: the cell size, the pivot (the pixel that sits
## on the actor's ground point), five facing rows (S, SE, E, NE, N; SW, W and
## NW mirror SE, E and NE) and the animations with their frame counts, fps and
## looping. Timing comes from that data, never from code.
##
## `info(path)` takes the sprite's legacy path (`.../facing_8.png`, the
## enemies.json / companions.json contract) or its folder, and returns {}
## when the folder has no sheet.json, so callers fall back to the legacy
## 8-facing strip. Pure module: no autoloads, safe to preload from tests.
##
##   var sheet := SpriteSheets.info("res://assets/enemies/rat/facing_8.png")
##   SpriteSheets.draw(canvas, sheet, ground_pos, facing, "walk", t, Color.WHITE)

## Legacy facing index (E, SE, S, SW, W, NW, N, NE) -> [row name, mirrored].
const FACINGS := [["E", false], ["SE", false], ["S", false], ["SE", true], ["E", true],
    ["NE", true], ["N", false], ["NE", false]]
## Every sheet carries these animations (STYLE_GUIDE §6).
const REQUIRED_ANIMS := ["idle", "walk", "windup", "strike", "hurt", "death"]

static var _cache: Dictionary = {}


## The folder of a sprite path (a file path loses its file name).
static func folder_of(path: String) -> String:
    if path.get_extension() != "":
        return path.get_base_dir()
    return path.trim_suffix("/")


## Sheet description for `path`, cached: {texture, phases {int: Texture2D},
## cell, pivot, rows, anims, body, path}; {} without a sheet.json.
static func info(path: String) -> Dictionary:
    var folder: String = folder_of(path)
    if _cache.has(folder):
        return _cache[folder]
    var result: Dictionary = {}
    var json_path: String = folder + "/sheet.json"
    if FileAccess.file_exists(json_path):
        var parsed = JSON.parse_string(FileAccess.get_file_as_string(json_path))
        var png: String = folder + "/sheet.png"
        if parsed is Dictionary and ResourceLoader.exists(png):
            result = parse(parsed)
            result["texture"] = load(png) as Texture2D
            result["path"] = folder
            var phases: Dictionary = {}
            for key in Dictionary(parsed.get("phases", {})).keys():
                var phase_path: String = folder + "/" + String(parsed["phases"][key])
                if ResourceLoader.exists(phase_path):
                    phases[int(key)] = load(phase_path) as Texture2D
            result["phases"] = phases
    _cache[folder] = result
    return result


## The plain-data part of a sheet.json (no textures), for validation and tests.
static func parse(data: Dictionary) -> Dictionary:
    var cell: Array = data.get("cell", [32, 32])
    var pivot: Array = data.get("pivot", [16, 24])
    return {"cell": Vector2(float(cell[0]), float(cell[1])),
        "pivot": Vector2(float(pivot[0]), float(pivot[1])),
        "rows": Array(data.get("rows", ["S", "SE", "E", "NE", "N"])),
        "anims": Dictionary(data.get("anims", {})), "columns": int(data.get("columns", 0)),
        "body": Array(data.get("body", [0, 0, int(cell[0]), int(cell[1])])),
        "generated": bool(data.get("generated", false))}


## Problems with a parsed sheet.json against its texture size; [] when valid.
static func validate(data: Dictionary, texture_size: Vector2i) -> Array[String]:
    var problems: Array[String] = []
    var sheet: Dictionary = parse(data)
    var cell: Vector2 = sheet["cell"]
    for anim in REQUIRED_ANIMS:
        if not sheet["anims"].has(anim):
            problems.append("missing animation %s" % anim)
            continue
        var entry: Dictionary = sheet["anims"][anim]
        if int(entry.get("frames", 0)) < 1 or float(entry.get("fps", 0.0)) <= 0.0:
            problems.append("%s needs frames >= 1 and fps > 0" % anim)
        if (int(entry.get("start", 0)) + int(entry.get("frames", 0))) * int(cell.x) > texture_size.x:
            problems.append("%s runs past the sheet's width" % anim)
    if int(cell.x) * int(sheet["columns"]) != texture_size.x:
        problems.append("width %d is not %d columns of %d" % [texture_size.x, sheet["columns"], int(cell.x)])
    if int(cell.y) * sheet["rows"].size() != texture_size.y:
        problems.append("height %d is not %d rows of %d" % [texture_size.y, sheet["rows"].size(), int(cell.y)])
    return problems


## Column of animation `anim` after `t` seconds (looping, or holding the last
## frame); falls back to idle for an unknown name.
static func column(sheet: Dictionary, anim: String, t: float) -> int:
    var anims: Dictionary = sheet.get("anims", {})
    var entry: Dictionary = anims.get(anim, anims.get("idle", {"start": 0, "frames": 1, "fps": 1.0}))
    var frames: int = maxi(1, int(entry.get("frames", 1)))
    var index: int = int(floorf(maxf(0.0, t) * float(entry.get("fps", 8.0))))
    index = posmod(index, frames) if bool(entry.get("loop", false)) else mini(index, frames - 1)
    return int(entry.get("start", 0)) + index


## Seconds animation `anim` takes to play once.
static func length(sheet: Dictionary, anim: String) -> float:
    var entry: Dictionary = sheet.get("anims", {}).get(anim, {})
    return float(entry.get("frames", 1)) / maxf(0.01, float(entry.get("fps", 8.0)))


## [row index, mirrored] for a legacy facing index.
static func row_for(sheet: Dictionary, facing: int) -> Array:
    var pick: Array = FACINGS[posmod(facing, 8)]
    var row: int = maxi(0, Array(sheet.get("rows", [])).find(pick[0]))
    return [row, pick[1]]


## Source rect and texture for one frame: {texture, region, mirror}.
static func frame(sheet: Dictionary, facing: int, anim: String, t: float, phase: int = 1) -> Dictionary:
    var texture: Texture2D = sheet.get("texture")
    if phase > 1:
        var phases: Dictionary = sheet.get("phases", {})
        for p in range(phase, 1, -1):
            if phases.has(p):
                texture = phases[p]
                break
    var cell: Vector2 = sheet["cell"]
    var pick: Array = row_for(sheet, facing)
    var col: int = column(sheet, anim, t)
    return {"texture": texture, "region": Rect2(Vector2(col * cell.x, int(pick[0]) * cell.y), cell),
        "mirror": bool(pick[1])}


## Draws one frame with its pivot on `ground` (world px, inside the canvas's
## current transform). `squash` scales around the pivot (feet stay planted).
static func draw(canvas: CanvasItem, sheet: Dictionary, ground: Vector2, facing: int, anim: String,
        t: float, modulation: Color = Color.WHITE, phase: int = 1, squash: Vector2 = Vector2.ONE) -> void:
    if sheet.is_empty():
        return
    var f: Dictionary = frame(sheet, facing, anim, t, phase)
    if f["texture"] == null:
        return
    var cell: Vector2 = sheet["cell"]
    var pivot: Vector2 = sheet["pivot"]
    var size: Vector2 = cell * squash
    var top_left: Vector2 = ground - pivot * squash
    if bool(f["mirror"]):
        # A negative width flips the frame horizontally (the west-side facings);
        # the rect keeps its left edge, so the mirrored pivot sets it.
        top_left.x = ground.x - (cell.x - pivot.x) * squash.x
        size.x = -size.x
    canvas.draw_texture_rect_region(f["texture"], Rect2(top_left.round(), size), f["region"], modulation)


## The body's height in px (idle south frame bounds), for bars and markers.
static func body_height(sheet: Dictionary) -> float:
    var body: Array = sheet.get("body", [0, 0, 0, 0])
    return float(int(body[3]) - int(body[1])) if body.size() == 4 else 0.0
