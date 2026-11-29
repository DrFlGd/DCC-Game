extends RefCounted
## Icon atlases by mapping (art direction PR; STYLE_GUIDE §8 asset-pack drop-in).
##
## An atlas is a PNG plus a JSON mapping beside it:
##   {"atlas": "items_16x16.png", "tile_size": 16, "atlases": {key: file},
##    "required": [...], "icons": {name: [col, row] | {cell, atlas, width}},
##    "items": {item_id: [col, row] | {...}}}
## `icons` hold the generic keys (kind:weapon, credits, prop:crate, ...);
## `items` optionally give one item id its own icon. A purchased pack drops
## in by replacing the PNG and editing (or replacing) the JSON: no code.
##
##   var items := IconAtlas.load_atlas(IconAtlas.ITEMS)
##   var icon := IconAtlas.lookup(items, "wpn_nail_pistol", "kind:weapon")
##   canvas.draw_texture_rect_region(icon["texture"], rect, icon["region"])
## Pure module: no autoloads.

const ITEMS := "res://assets/items/items.json"
const DECOR := "res://assets/broadcast/decor.json"
## Keys the item atlas must map (the renderer draws these).
const ITEM_KEYS := ["kind:weapon", "kind:active", "kind:passive", "kind:consumable", "credits",
    "health_orb", "loot_box", "sponsor_crate", "prop:crate", "prop:crate_broken", "prop:barrel",
    "prop:barrel_broken", "prop:explosive", "prop:explosive_broken"]

static var _cache: Dictionary = {}


## Parsed atlas: {path, data, textures {key: Texture2D}, icons {name: entry},
## items {id: entry}} where entry = {texture, region}; {} when missing.
static func load_atlas(path: String) -> Dictionary:
    if _cache.has(path):
        return _cache[path]
    var result: Dictionary = {}
    if FileAccess.file_exists(path):
        var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
        if parsed is Dictionary:
            result = {"path": path, "data": parsed, "icons": {}, "items": {}}
            for group in ["icons", "items", "decor"]:
                var out: Dictionary = {}
                for name in Dictionary(parsed.get(group, {})).keys():
                    var entry: Dictionary = _entry(parsed, path, parsed[group][name])
                    if entry["texture"] != null:
                        out[name] = entry
                result[group] = out
    _cache[path] = result
    return result


static func _entry(data: Dictionary, path: String, ref) -> Dictionary:
    var size: int = int(data.get("tile_size", 16))
    var cell = ref.get("cell", null) if ref is Dictionary else ref
    var width: int = int(ref.get("width", 1)) if ref is Dictionary else 1
    var file: String = String(data.get("atlas", ""))
    if ref is Dictionary and String(ref.get("atlas", "")) != "":
        file = String(data.get("atlases", {}).get(String(ref["atlas"]), file))
    var png: String = path.get_base_dir() + "/" + file
    var texture: Texture2D = load(png) as Texture2D if ResourceLoader.exists(png) else null
    if not (cell is Array) or cell.size() != 2:
        return {"texture": null, "region": Rect2()}
    return {"texture": texture, "region": Rect2(int(cell[0]) * size, int(cell[1]) * size, size * width, size)}


## The icon for item `id` (its own entry first), else the generic `fallback`
## key; {} when neither is mapped.
static func lookup(atlas: Dictionary, id: String, fallback: String = "") -> Dictionary:
    if atlas.is_empty():
        return {}
    if atlas.get("items", {}).has(id):
        return atlas["items"][id]
    if atlas.get("icons", {}).has(id):
        return atlas["icons"][id]
    return atlas.get("icons", {}).get(fallback, {})


## Problems with a mapping (parsed JSON) whose files sit in `base_dir`;
## [] when complete: tile_size 16, the atlas files exist, every `required`
## key (and every key in `must_have`) is mapped inside its PNG.
static func validate(data: Dictionary, base_dir: String, must_have: Array = []) -> Array[String]:
    var problems: Array[String] = []
    var size: int = int(data.get("tile_size", 16))
    if size != 16:
        problems.append("tile_size must be 16 (got %d)" % size)
    var files: Dictionary = {"": String(data.get("atlas", ""))}
    for key in Dictionary(data.get("atlases", {})).keys():
        files[key] = String(data["atlases"][key])
    var grids: Dictionary = {}
    for key in files.keys():
        var png: String = base_dir + "/" + String(files[key])
        var texture: Texture2D = load(png) as Texture2D if ResourceLoader.exists(png) else null
        if texture == null:
            problems.append("atlas %s is missing" % files[key])
            continue
        grids[key] = Vector2i(texture.get_width() / size, texture.get_height() / size)
    var required: Array = Array(data.get("required", [])) + must_have
    var groups: Dictionary = {}
    groups.merge(Dictionary(data.get("icons", {})))
    groups.merge(Dictionary(data.get("decor", {})))
    for key in required:
        if not groups.has(String(key)):
            problems.append("%s is not mapped" % key)
    var all_refs: Dictionary = groups.duplicate()
    all_refs.merge(Dictionary(data.get("items", {})))
    for name in all_refs.keys():
        var ref = all_refs[name]
        var cell = ref.get("cell", null) if ref is Dictionary else ref
        var width: int = int(ref.get("width", 1)) if ref is Dictionary else 1
        var key: String = String(ref.get("atlas", "")) if ref is Dictionary else ""
        if not grids.has(key):
            if not files.has(key):
                problems.append("%s names unknown atlas %s" % [name, key])
            continue
        var grid: Vector2i = grids[key]
        if not cell is Array or cell.size() != 2 or int(cell[0]) < 0 \
                or int(cell[0]) + width > grid.x or int(cell[1]) < 0 or int(cell[1]) >= grid.y:
            problems.append("%s is outside the %dx%d grid" % [name, grid.x, grid.y])
    return problems
