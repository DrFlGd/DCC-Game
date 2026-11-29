extends RefCounted
## Deterministic obstacle/decoration map of the 34x18-tile walkable interior
## (room_layout.gd, D-16). Every linked exit is reachable from the center and
## from every other exit (flood fill on 4-neighbor cells).
const Interactables = preload("res://scripts/interactables.gd")
const Biomes = preload("res://scripts/biomes.gd")
const Hazards = preload("res://scripts/hazards.gd")
const Layout = preload("res://scripts/room_layout.gd")
## Walkable grid in cells (x 0..COLUMNS-1, y 0..ROWS-1).
const COLUMNS := Layout.COLUMNS
const ROWS := Layout.ROWS
const TILE := 16.0
const DIRECTIONS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
## Obstacle caps per kind (PROCEDURAL_GENERATION §5); prototype_rules.json
## `room_obstacle_caps` overrides them. Kinds not listed use the full density.
## Boss rooms keep the prototype's full density until the clearance check lands.
## PR 2 scaled the counts with the walkable area (612 cells, was 576).
const DEFAULT_CAPS := {"start": 14, "guild_hall": 14, "exit": 14, "treasure": 14,
    "shrine": 14, "trap": 21, "elite": 32}
## Obstacles in a normal room when the config gives none (prototype_rules.json
## `obstacle_count`).
const DEFAULT_DENSITY := 32
## Share of static obstacles drawn as rubble (skull piles); the rest are
## pillars (barrels). PR 8: 0.63 -> 0.5 with 40 -> 32 obstacles in normal
## rooms, so about 16 skull piles instead of 25 and the same barrels.
const RUBBLE_SHARE := 0.5
## The always-open staging area around the room centre (8x6 cells), where the
## crawler arrives on a floor start and props stand.
const STAGING := Rect2i(13, 6, 8, 6)
## The 4x4 spawn centre (plates, patches and dressing stay out).
const SPAWN_CENTRE := Rect2i(15, 7, 4, 4)
## Safe kinds: no enemies, doors never lock (COMBAT_AND_RPG §9).
const SAFE_KINDS := ["start", "guild_hall", "exit", "treasure", "shrine", "secret"]
## Cells around the staging area where props (chest, shrine, rest station)
## may stand: its corners, off the central cross.
const FEATURE_RING := [Vector2i(13, 6), Vector2i(14, 6), Vector2i(13, 7), Vector2i(20, 6),
    Vector2i(19, 6), Vector2i(20, 7), Vector2i(13, 11), Vector2i(13, 10), Vector2i(14, 11),
    Vector2i(20, 11), Vector2i(19, 11), Vector2i(20, 10)]
## PR 4: the challenge altar (north edge of the staging area, off the centre cell).
const ALTAR_CELL := Vector2i(17, 7)
## Guild hall rest station and shop cells (two staging corners).
const GUILD_REST_CELL := Vector2i(13, 6)
const GUILD_SHOP_CELL := Vector2i(20, 6)
## Default trap-plate settings (prototype_rules.json `hazards.trap_plates`).
const DEFAULT_PLATES := {"min": 2, "max": 4, "max_drain": 2}

static func portal_cells(direction: String) -> Array[Vector2i]:
    return Layout.door_cells(direction)


## True when `cell` lies in the lane in front of a door: within `half` cells
## of the door's centre line and at most `depth` cells from its wall. Every
## door counts, linked or not (the rules are the same for every room).
static func in_door_lane(cell: Vector2i, half: int, depth: int) -> bool:
    var low_x: int = int(Layout.DOOR_COLUMNS[0]) - half + 1
    var high_x: int = int(Layout.DOOR_COLUMNS[1]) + half - 1
    var low_y: int = int(Layout.DOOR_ROWS[0]) - half + 1
    var high_y: int = int(Layout.DOOR_ROWS[1]) + half - 1
    if cell.x >= low_x and cell.x <= high_x and (cell.y <= depth or cell.y >= ROWS - 1 - depth):
        return true
    return cell.y >= low_y and cell.y <= high_y and (cell.x <= depth or cell.x >= COLUMNS - 1 - depth)

static func cell_of(point: Vector2) -> Vector2i:
    return Vector2i(int(floorf(point.x / TILE)), int(floorf(point.y / TILE)))

static func cell_center(cell: Vector2i) -> Vector2:
    return Vector2(cell) * TILE + Vector2.ONE * (TILE * 0.5)

static func is_walkable(cell: Vector2i, blocked: Dictionary) -> bool:
    return cell.x >= 0 and cell.y >= 0 and cell.x < COLUMNS and cell.y < ROWS and not blocked.has(cell)

static func find_path(blocked: Dictionary, start: Vector2i, target: Vector2i) -> Array[Vector2i]:
    var empty: Array[Vector2i] = []
    if not is_walkable(start, blocked) or not is_walkable(target, blocked):
        return empty
    var queue: Array[Vector2i] = [start]
    var parents: Dictionary = {start: start}
    var index := 0
    while index < queue.size():
        var cell: Vector2i = queue[index]
        index += 1
        if cell == target:
            break
        for direction in DIRECTIONS:
            var neighbor: Vector2i = cell + direction
            if is_walkable(neighbor, blocked) and not parents.has(neighbor):
                parents[neighbor] = cell
                queue.append(neighbor)
    if not parents.has(target):
        return empty
    var path: Array[Vector2i] = []
    var current: Vector2i = target
    while current != start:
        path.push_front(current)
        current = parents[current]
    path.push_front(start)
    return path

static func exits_reachable(blocked: Dictionary, links: Dictionary) -> bool:
    var start: Vector2i = Layout.CENTER_CELL
    if not is_walkable(start, blocked):
        return false
    for key in links.keys():
        var targets: Array[Vector2i] = portal_cells(String(key))
        var connected := false
        for target in targets:
            if not find_path(blocked, start, target).is_empty():
                connected = true
                break
        if not connected:
            return false
    return true

## Obstacle count for `kind`: `density` capped by `caps` (DEFAULT_CAPS if empty).
static func density_for(kind: String, density: int, caps: Dictionary = {}) -> int:
    var table: Dictionary = caps if not caps.is_empty() else DEFAULT_CAPS
    return mini(density, int(table[kind])) if table.has(kind) else density


## Generates a room interior: {blocked, props, interactables, plates, patches}.
## `props` are obstacles (rubble/pillar). `interactables` are
## Interactables.make() entries (chest, shrine, rest, shop) whose cells are
## also blocked. `plates` are trap pressure plates {id, cell, kind
## ("spike" | "drain"), armed, rearm}. Obstacle draws are unchanged from the
## prototype; features use their own RNG stream so obstacle maps of existing
## kinds keep their layout. Wave 3B: `patches` are the biome's floor hazard
## patches (Hazards.make_patch shape; [] for biomes without hazards), drawn
## from a third RNG stream so obstacles, features and plates never change.
static func generate(seed_value: int, room_id: int, links: Dictionary, kind: String,
        density: int = DEFAULT_DENSITY, caps: Dictionary = {}, plate_rules: Dictionary = {},
        biome: String = "") -> Dictionary:
    var rng := RandomNumberGenerator.new()
    rng.seed = int(seed_value) + int(room_id) * 7919 + 39317
    var blocked: Dictionary = {}
    var props: Array[Dictionary] = []
    density = density_for(kind, density, caps)
    var candidates: Array[Vector2i] = []
    for y in range(2, ROWS - 2):
        for x in range(2, COLUMNS - 2):
            var cell := Vector2i(x, y)
            # Keep an open center staging area for player and several enemies.
            if STAGING.has_point(cell):
                continue
            # Door approach lanes (6 cells wide, 4 deep) stay clear for both
            # halves of each portal.
            if in_door_lane(cell, 3, 3):
                continue
            candidates.append(cell)
    # Deterministic Fisher–Yates shuffle.
    for i in range(candidates.size() - 1, 0, -1):
        var j: int = rng.randi_range(0, i)
        var temp: Vector2i = candidates[i]
        candidates[i] = candidates[j]
        candidates[j] = temp
    for cell in candidates:
        if blocked.size() >= density:
            break
        blocked[cell] = true
        if not exits_reachable(blocked, links):
            blocked.erase(cell)
            continue
        var kind_name := "rubble" if rng.randf() < RUBBLE_SHARE else "pillar"
        props.append({"cell": cell, "kind": kind_name})
    var result := {"blocked": blocked, "props": props, "interactables": [], "plates": []}
    _add_features(result, seed_value, room_id, links, kind, plate_rules)
    result["patches"] = biome_patches(seed_value, room_id, kind, biome, blocked,
        result["plates"])
    return result


## Biome floor patches for a room (biomes.json `hazards`, filtered by room
## kind): per spec, per_room [min, max] patches of cells [min, max] connected
## cells. Patches never block movement; they avoid obstacles, plates (and
## their neighbours), the 4x4 spawn centre, door lanes and each other.
static func biome_patches(seed_value: int, room_id: int, kind: String, biome: String,
        blocked: Dictionary, plates: Array = []) -> Array[Dictionary]:
    var patches: Array[Dictionary] = []
    var specs: Array = Biomes.hazard_specs(biome, kind) if biome != "" else []
    if specs.is_empty():
        return patches
    var rng := RandomNumberGenerator.new()
    rng.seed = int(seed_value) + int(room_id) * 7919 + 61031
    var taken: Dictionary = {}
    for plate in plates:
        _reserve(taken, Vector2i(plate["cell"]))
    for spec in specs:
        var per_room: Array = spec.get("per_room", [1, 1])
        var sizes: Array = spec.get("cells", [1, 1])
        for _n in range(rng.randi_range(int(per_room[0]), int(per_room[1]))):
            for _attempt in range(30):
                var anchor := Vector2i(rng.randi_range(2, COLUMNS - 3), rng.randi_range(2, ROWS - 3))
                if not _patch_cell_ok(anchor, blocked, taken):
                    continue
                var want: int = rng.randi_range(int(sizes[0]), int(sizes[1]))
                var cells: Array[Vector2i] = [anchor]
                for _grow in range(want * 6):
                    if cells.size() >= want:
                        break
                    var next: Vector2i = cells[rng.randi_range(0, cells.size() - 1)] \
                        + DIRECTIONS[rng.randi_range(0, 3)]
                    if not cells.has(next) and _patch_cell_ok(next, blocked, taken):
                        cells.append(next)
                for cell in cells:
                    _reserve(taken, cell)
                patches.append(Hazards.make_patch(spec, cells,
                    "%s_%d_%d" % [String(spec["kind"]), room_id, patches.size()]))
                break
    return patches


static func _reserve(taken: Dictionary, cell: Vector2i) -> void:
    for dy in range(-1, 2):
        for dx in range(-1, 2):
            taken[cell + Vector2i(dx, dy)] = true


static func _patch_cell_ok(cell: Vector2i, blocked: Dictionary, taken: Dictionary) -> bool:
    if cell.x < 2 or cell.y < 2 or cell.x > COLUMNS - 3 or cell.y > ROWS - 3:
        return false
    if blocked.has(cell) or taken.has(cell):
        return false
    if SPAWN_CENTRE.has_point(cell):
        return false
    return not in_door_lane(cell, 2, 3)


static func _add_features(result: Dictionary, seed_value: int, room_id: int, links: Dictionary,
        kind: String, plate_rules: Dictionary) -> void:
    var rng := RandomNumberGenerator.new()
    rng.seed = int(seed_value) + int(room_id) * 7919 + 83492
    var blocked: Dictionary = result["blocked"]
    var features: Array = result["interactables"]
    var ring: Array = FEATURE_RING.duplicate()
    match kind:
        "treasure":
            features.append(Interactables.make("chest", ring[rng.randi_range(0, ring.size() - 1)],
                room_id))
        "shrine":
            features.append(Interactables.make("shrine", ring[rng.randi_range(0, ring.size() - 1)],
                room_id))
        "guild_hall":
            features.append(Interactables.make("rest", GUILD_REST_CELL, room_id))
            # Wave 2B: the guild shop (ItemSystem registers the "shop" kind).
            features.append(Interactables.make("shop", GUILD_SHOP_CELL, room_id,
                {"once": false}))
        "trap":
            result["plates"] = _trap_plates(rng, room_id, blocked, links, plate_rules)
        # PR 4: the challenge altar stands just north of the centre; the
        # secret room's chest on a staging corner (table secret_room).
        "challenge":
            features.append(Interactables.make("altar", ALTAR_CELL, room_id))
        "secret":
            features.append(Interactables.make("chest", ring[rng.randi_range(0, ring.size() - 1)],
                room_id, {"table": "secret_room", "salt": 5, "bonus_credits": true}))
    for feature in features:
        var cell: Vector2i = feature["cell"]
        blocked[cell] = true
        # Staging cells never disconnect a portal, but stay safe if that changes.
        if not exits_reachable(blocked, links):
            blocked.erase(cell)


static func _trap_plates(rng: RandomNumberGenerator, room_id: int, blocked: Dictionary,
        links: Dictionary, plate_rules: Dictionary) -> Array[Dictionary]:
    var rules: Dictionary = DEFAULT_PLATES.duplicate()
    rules.merge(plate_rules, true)
    var plates: Array[Dictionary] = []
    var wanted: int = rng.randi_range(int(rules["min"]), int(rules["max"]))
    # 1-2 drain plates (capped by max_drain), always leaving at least one spike.
    var drains: int = mini(mini(int(rules["max_drain"]), rng.randi_range(1, 2)), wanted - 1)
    var candidates: Array[Vector2i] = []
    for y in range(3, ROWS - 3):
        for x in range(3, COLUMNS - 3):
            var cell := Vector2i(x, y)
            # Not in the 4x4 centre (start spawn) or right inside a door.
            if SPAWN_CENTRE.has_point(cell) or in_door_lane(cell, 1, 3):
                continue
            if not blocked.has(cell):
                candidates.append(cell)
    for i in range(candidates.size() - 1, 0, -1):
        var j: int = rng.randi_range(0, i)
        var temp: Vector2i = candidates[i]
        candidates[i] = candidates[j]
        candidates[j] = temp
    for cell in candidates:
        if plates.size() >= wanted:
            break
        var crowded := false
        for plate in plates:
            var other: Vector2i = plate["cell"]
            if absi(other.x - cell.x) <= 1 and absi(other.y - cell.y) <= 1:
                crowded = true
                break
        if crowded:
            continue
        plates.append({"id": "plate_%d_%d" % [room_id, plates.size()], "cell": cell,
            "kind": "drain" if plates.size() < drains else "spike", "armed": true, "rearm": 0.0})
    return plates

static func can_occupy(point: Vector2, radius: float, blocked: Dictionary) -> bool:
    if point.x < radius or point.y < radius or point.x > Layout.ARENA.size.x - radius \
            or point.y > Layout.ARENA.size.y - radius:
        return false
    for delta in [Vector2(-radius, -radius), Vector2(radius, -radius),
            Vector2(-radius, radius), Vector2(radius, radius)]:
        if blocked.has(cell_of(point + delta)):
            return false
    return true
