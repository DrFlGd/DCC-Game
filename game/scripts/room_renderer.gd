extends Node2D
## Immediate-mode world renderer for the current room (36x20 tiles with walls,
## 34x18 walkable; room_layout.gd).
## Wave 2D: hit feedback from `combat.fx` (shake offset, flashes, numbers,
## death bursts), the i-frame blink and dodge trail, and sealed doors from
## `door_lock`, each drawn by its own _draw_* function below.
##
## Draws floor and wall tiles, props, doors with net tick previews, enemy and
## player sprites, projectiles, ground hazards, enemy attack telegraphs, the
## melee arc and the i-frame ring. It only reads state (RunState, Player,
## Combat) and never mutates it.
## World pixels are mapped to the 640x360 canvas with `layout` (room_layout.gd),
## so the room is always 36x20 tiles whatever the window size.
##
## Wave 3B: tiles are drawn by **slot name** from the room's biome
## (Biomes.art: atlas + tiles.json; art-less biomes draw the stone_crypt atlas
## multiplied by their fallback_tint). _piece(slot, ...) is the one entry
## point; the real south wall, outer corners, thresholds and door states
## replace the rotated wall-top stand-ins. Decals and small props are
## sprinkled per cell from Biomes.cell_hash (floor seed, room, cell): no RNG.
##
## Gameplay rework PR 3 (readability and juice): floor decals and small props
## are drawn smaller and in a dim, desaturated tint so they read as
## background; skull-pile obstacles are muted and every obstacle sits on a
## dark footprint, while barrels stay full colour. Enemies and the crawler get
## a 1 px dark outline, a hit squash and the white flash; player shots are
## warm and bright with a short trail, enemy shots magenta with a dark rim;
## muzzle flashes, sparks, casings, death-burst rings and a low-HP vignette
## pulse come from `combat.fx` (all honour reduced flash / screen shake).
##
## Follow-up candidate: migrate tiles/props to a TileMapLayer and actors to
## Sprite2D/AnimatedSprite2D nodes under a transformed world root once
## animation work starts; keep this script as the debug-overlay layer.
const Contents = preload("res://scripts/room_contents.gd")
const Biomes = preload("res://scripts/biomes.gd")
const Layout = preload("res://scripts/room_layout.gd")
const Enemies = preload("res://scripts/enemy_system.gd")
const Hazards = preload("res://scripts/hazards.gd")
const Collapse = preload("res://scripts/collapse_policy.gd")
const Settings = preload("res://scripts/core/settings.gd")
const Accessibility = preload("res://scripts/core/accessibility.gd")
const Inventory = preload("res://scripts/inventory.gd")
const StatusSystem = preload("res://scripts/status_system.gd")
const Waves = preload("res://scripts/waves.gd")
const Props = preload("res://scripts/props.gd")
const Gauntlet = preload("res://scripts/gauntlet.gd")
const Pickups = preload("res://scripts/pickups.gd")
const Combat = preload("res://scripts/combat.gd")
const BossBrain = preload("res://scripts/boss/boss_brain.gd")
const BossRender = preload("res://scripts/boss/boss_render.gd")

const TILE := 16.0
const COLUMNS := Layout.COLUMNS
const ROWS := Layout.ROWS
const ROOM := Layout.ARENA
const MID := Layout.MID
## Wall-face columns drawn with the lit (torch) variant.
const LIT_COLUMNS := [7, 26]
const DIRECTIONS := ["N", "E", "S", "W"]
const BACKGROUND := Color("#101720")
## Last-resort atlas when a biome's tileset fails to load (rows 0-1 only).
const CRYPT = preload("res://assets/biomes/stone_crypt/tileset_16x16.png")
## Hazard patch animation: 4 frames at 6 fps (BIOMES_AND_TILESETS §8 Q4).
const HAZARD_FPS := 6.0
## Cells never dressed: the 4x4 spawn centre and the door lanes.
const DRESSING_DECAL_SLOTS := ["decal_a", "decal_b", "decal_c", "decal_d"]
const DRESSING_PROP_SLOTS := ["prop_small_a", "prop_small_b"]
const CRAWLER = preload("res://assets/characters/crawler/facing_8.png")
## Telegraph colours by attack type (sprite tint blends 50 % toward these).
const TELEGRAPH_COLORS := {"melee": Color("#ff5a4f"), "area": Color("#ffb347"),
    "dash": Color("#ff8c2a"), "ranged": Color("#d778dc"), "puddle": Color("#c6e05a"),
    "summon": Color("#f2a2c8"), "support": Color("#8fd3ff")}
## Legacy sampler regions (rows 0-1 of the standard atlas), kept for reference
## and for the CRYPT fallback; drawing goes through slot names now.
const FLOOR_TILE := Rect2(0, 0, 16, 16)
const FLOOR_ALT := Rect2(16, 0, 16, 16)
const WALL_TOP := Rect2(32, 0, 16, 16)
const WALL_EDGE_E := Rect2(48, 0, 16, 16)
const WALL_EDGE_W := Rect2(64, 0, 16, 16)
const WALL_FACE := Rect2(80, 0, 16, 16)
const WALL_TORCH := Rect2(96, 0, 16, 16)
const DOOR_TILE := Rect2(112, 0, 16, 16)
const STAIRS := Rect2(0, 16, 16, 16)
const PROP_BARREL := Rect2(16, 16, 16, 16)
const PROP_CHEST := Rect2(32, 16, 16, 16)
const PROP_BONES := Rect2(48, 16, 16, 16)
## PR 3: background dressing is drawn at DECOR_SIZE px in these tints.
const DECOR_SIZE := 12.0
const DECAL_TINT := Color(0.6, 0.58, 0.72, 0.4)
const SMALL_PROP_TINT := Color(0.66, 0.64, 0.76, 0.6)
## Skull-pile (rubble) obstacles are muted toward the floor; barrels are not.
const RUBBLE_TINT := Color(0.72, 0.69, 0.8, 1.0)
const FOOTPRINT := Color(0.03, 0.02, 0.07, 0.26)
const OUTLINE := Color(0.03, 0.02, 0.06, 1.0)
## Bullet colours: the crawler's shots are warm and bright, enemy shots are
## magenta with a dark rim (and larger, so they read first).
const PLAYER_SHOT_CORE := Color("#fff6cf")
const PLAYER_SHOT_GLOW := Color(1.0, 0.72, 0.25, 0.55)
const PLAYER_SHOT_TRAIL := Color(1.0, 0.55, 0.15, 0.55)
const ENEMY_SHOT_RIM := Color("#16040f")
const ENEMY_SHOT_BODY := Color("#ff3fa0")
const ENEMY_SHOT_CORE := Color("#ffd2ec")
const LOW_HP_COLOR := Color(0.85, 0.05, 0.08)
## PR 6 perk visuals.
const SHARD_CORE := Color("#8ff7ff")
const SHARD_TRAIL := Color(0.45, 0.95, 1.0, 0.6)
const RICOCHET_RIM := Color(0.6, 0.95, 1.0, 0.8)
const BLADE_COLOR := Color("#d9f4ff")
const BLADE_EDGE := Color("#3a5a78")
const BOLT_COLOR := Color("#b9a6ff")
const PERK_BLAST := Color("#ffb347")
const PERK_FIRE := Color("#ff7a2e")
## PR 4: incoming spawn sigils.
const SPAWN_SIGIL := Color("#ff4f7e")
## PR 4 props and room kinds.
const CRATE_WOOD := Color("#c8925a")
const CRATE_EDGE := Color("#5a3a1c")
const BARREL_WOOD := Color("#b98552")
const EXPLOSIVE_RED := Color("#d8402f")
const EXPLOSIVE_BAND := Color("#ffd24a")
const SPIKE_STEEL := Color("#d9dde6")
const TRAP_WARN := Color("#ff9a3c")

## Room-to-window mapping from Layout.compute(); Game keeps it current.
var layout: Dictionary = Layout.compute(Layout.CANVAS)
var player
var combat
## CollapsePolicy instance used for the door previews.
var rules
var catalogue: Dictionary = {}
## DoorLock node (Wave 2D); null draws every door open.
var door_lock
## PR 5: the ShowDirector (falling sponsor crates); null in bare tests.
var show_director = null
## sprite id -> {texture: Texture2D, render: Vector2}, loaded on first use.
var _sheets: Dictionary = {}
## Biome atlas path -> Texture2D, loaded on first use (Wave 3B).
var _atlases: Dictionary = {}
## Biomes.art() of the room being drawn (set by _draw_room / use_biome).
var _art: Dictionary = {}


func setup(player_node, combat_node, collapse_rules, enemy_catalogue: Dictionary) -> void:
    texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
    player = player_node
    combat = combat_node
    rules = collapse_rules
    catalogue = enemy_catalogue


## Gameplay rework PR 5: the door preview for neighbour `next_id` of `kind`
## (CollapsePolicy.door_label: "+8s" for a fight still ahead, "II" paused,
## "1/2" slowed, "" none). A room counts as cleared once visited with no
## hostiles left. Per-room clock mode: the move's cost too ("-10s +5s"; a
## visited room at the revisit rate, every door free during grace).
static func door_preview(policy, kind: String, next_id: int) -> String:
    if policy == null:
        return ""
    var state: Dictionary = RunState.room_states.get(next_id, {})
    var cleared: bool = not state.is_empty() and not Waves.hostiles_remaining(state) \
        and Waves.pending(state) == 0
    return policy.door_label(kind, cleared, RunState.visited.has(next_id), RunState.grace_active())


func _draw() -> void:
    var viewport: Vector2 = Vector2(layout.get("viewport", Layout.CANVAS))
    draw_rect(Rect2(Vector2.ZERO, viewport), BACKGROUND)
    if RunState.floor.is_empty() or player == null:
        return
    var base_offset: Vector2 = layout.get("offset", Vector2.ZERO)
    var scale: float = float(layout.get("scale", 1.0))
    # Wave 2E: grace-period screen shake (presentation only; restored below).
    layout["offset"] = base_offset + (grace_shake() + feel_shake()) * scale
    var offset: Vector2 = layout["offset"]
    draw_set_transform(offset, 0.0, Vector2.ONE * scale)
    _draw_room()
    _draw_actors()
    draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
    layout["offset"] = base_offset
    _draw_low_hp_vignette(viewport)


func _draw_room() -> void:
    var room: Dictionary = RunState.floor["rooms"][RunState.current_room_id]
    var kind: String = String(room["kind"])
    var biome: String = String(room.get("biome", Biomes.default_id()))
    use_biome(biome)
    var state: Dictionary = RunState.current_room()
    var blocked: Dictionary = state.get("blocked", {})
    var floor_seed: int = RunState.floor_seed()
    var room_id: int = int(room["id"])
    var dressing: Dictionary = Biomes.dressing(biome)
    for y in range(ROWS):
        for x in range(COLUMNS):
            var cell := Vector2i(x, y)
            var tile_center := Vector2((float(x) + 0.5) * TILE, (float(y) + 0.5) * TILE)
            _piece(floor_slot(cell, floor_seed, room_id, dressing), tile_center, Vector2(TILE, TILE))
    var ambient: Color = Biomes.ambient(biome)
    if ambient.a > 0.0:
        draw_rect(ROOM, ambient)
    var tint := Color.TRANSPARENT
    if kind == "boss":
        tint = Color(0.3, 0.05, 0.09, 0.16)
    elif kind == "guild_hall":
        tint = Color(0.04, 0.30, 0.22, 0.14)
    elif kind == "exit":
        tint = Color(0.35, 0.24, 0.06, 0.14)
    if tint.a > 0.0:
        draw_rect(ROOM, tint)
    _draw_dressing(blocked, floor_seed, room_id, dressing, biome)
    _draw_patches(state.get("patches", []))

    _draw_gauntlet(state.get("gauntlet", {}), false)
    for prop in state.get("props", []):
        _draw_obstacle(prop)
    _draw_destructibles(state.get("destructibles", []))
    _draw_room_features()
    _draw_pickups()
    _draw_drop_shadows()

    var links: Dictionary = room["neighbors"]
    _draw_walls(links)
    for direction in DIRECTIONS:
        if links.has(direction):
            _draw_door(direction, int(links[direction]))
    _draw_secret_wall(state.get("secret_wall", {}))

    # Room-kind label, centred two tiles below the north wall.
    if kind == "boss":
        # PR 7: while the boss lives, its HUD bar names the room instead.
        if RunState.boss_defeated:
            _label_centered("BOSS", ROOM_LABEL_Y, Color("#ffb4b7"))
    elif kind == "guild_hall":
        _label_centered("GUILD", ROOM_LABEL_Y, Color("#b4f9d8"))
    elif kind == "exit":
        _piece("stairs_down", MID, Vector2(32, 32))
        _label_centered("EXIT", ROOM_LABEL_Y, Color("#ffdc91"))
    elif ROOM_LABELS.has(kind):
        _label_centered(String(ROOM_LABELS[kind][0]), ROOM_LABEL_Y, ROOM_LABELS[kind][1])


# --- Wave 3B: biome slots, dressing and patches ----------------------------------

## Selects the biome whose atlas and slot map _piece() draws with.
func use_biome(biome: String) -> void:
    _art = Biomes.art(biome)


## The biome currently drawn (Biomes.art() shape), for tests and the HUD.
func current_art() -> Dictionary:
    return _art


## Atlas texture of the current biome (CRYPT when its tileset cannot load).
func atlas_texture() -> Texture2D:
    var path: String = String(_art.get("texture", ""))
    if path == "":
        return CRYPT
    if not _atlases.has(path):
        var texture: Texture2D = load(path) as Texture2D if ResourceLoader.exists(path) else null
        _atlases[path] = texture if texture != null else CRYPT
    return _atlases[path]


## Atlas region of `slot` in the current biome (standard layout when unnamed).
func slot_region(slot: String) -> Rect2:
    var slots: Dictionary = _art.get("slots", {})
    return slots.get(slot, Biomes.standard_region(slot))


## Floor slot of `cell`: the prototype's floor_b pattern, plus floor_c/d where
## the biome's floor_variant_chance allows (stone_crypt: 0, unchanged look).
static func floor_slot(cell: Vector2i, floor_seed: int, room_id: int, dressing: Dictionary) -> String:
    var chance: float = float(dressing.get("floor_variant_chance", 0.0))
    if chance > 0.0:
        var roll: int = Biomes.cell_hash(floor_seed, room_id, cell, 7)
        if float(roll % 1000) / 1000.0 < chance:
            return "floor_c" if roll % 2 == 0 else "floor_d"
    return "floor_b" if (cell.x * 17 + cell.y * 13) % 9 == 0 else "floor_a"


## Cosmetic decals and small props on free cells, chosen per cell from
## Biomes.cell_hash (no RNG): the same room always dresses the same way.
## Returns the slot drawn at each cell: {Vector2i: String}.
static func dressing_for(blocked: Dictionary, floor_seed: int, room_id: int,
        dressing: Dictionary) -> Dictionary:
    var picks: Dictionary = {}
    var decal_chance: float = float(dressing.get("decal_chance", 0.0))
    var prop_chance: float = float(dressing.get("prop_chance", 0.0))
    var feature_chance: float = float(dressing.get("feature_chance", 0.0))
    if decal_chance <= 0.0 and prop_chance <= 0.0 and feature_chance <= 0.0:
        return picks
    for y in range(1, ROWS - 1):
        for x in range(1, COLUMNS - 1):
            var cell := Vector2i(x, y)
            if blocked.has(cell) or not dressable(cell):
                continue
            var roll: int = Biomes.cell_hash(floor_seed, room_id, cell, 11)
            var unit: float = float(roll % 10000) / 10000.0
            var pick: int = Biomes.cell_hash(floor_seed, room_id, cell, 13)
            if unit < feature_chance:
                picks[cell] = "feature_b"
            elif unit < feature_chance + prop_chance:
                picks[cell] = DRESSING_PROP_SLOTS[pick % DRESSING_PROP_SLOTS.size()]
            elif unit < feature_chance + prop_chance + decal_chance:
                picks[cell] = DRESSING_DECAL_SLOTS[pick % DRESSING_DECAL_SLOTS.size()]
    return picks


## False for the 4x4 spawn centre and the door approach lanes.
static func dressable(cell: Vector2i) -> bool:
    return not Contents.SPAWN_CENTRE.has_point(cell) and not Contents.in_door_lane(cell, 1, 3)


func _draw_dressing(blocked: Dictionary, floor_seed: int, room_id: int, dressing: Dictionary,
        biome: String) -> void:
    var picks: Dictionary = dressing_for(blocked, floor_seed, room_id, dressing)
    var light: Dictionary = Biomes.light(biome)
    for cell in picks.keys():
        var center: Vector2 = Contents.cell_center(cell)
        var slot: String = String(picks[cell])
        if slot == "feature_b" and float(light["alpha"]) > 0.0:
            _draw_light_pool(center, light)
        if slot == "feature_b":
            _piece(slot, center, Vector2(TILE, TILE))
        elif slot.begins_with("prop_small"):
            _piece(slot, center, Vector2(DECOR_SIZE, DECOR_SIZE), 0.0, SMALL_PROP_TINT)
        else:
            _piece(slot, center, Vector2(DECOR_SIZE, DECOR_SIZE), 0.0, DECAL_TINT)


## Soft light pool (two concentric discs) under glowing features.
func _draw_light_pool(center: Vector2, light: Dictionary) -> void:
    var color: Color = light["color"]
    var radius: float = float(light["radius"])
    var alpha: float = float(light["alpha"])
    draw_circle(center, radius, Color(color, alpha * 0.5))
    draw_circle(center, radius * 0.55, Color(color, alpha))


## Current animation frame of an armed patch (4 frames, HAZARD_FPS).
static func hazard_frame(time_seconds: float) -> int:
    return int(floorf(time_seconds * HAZARD_FPS)) % 4


## Biome floor patches: hazard frames (animated while armed, dimmed while
## re-arming) with edge/corner transitions on open sides, or a decal slot
## per cell (luminous puddles).
func _draw_patches(patches: Array) -> void:
    var t: float = float(Time.get_ticks_msec()) / 1000.0
    for patch in patches:
        var cells: Array = patch.get("cells", [])
        var armed: bool = bool(patch.get("armed", true))
        var tile: String = String(patch.get("tile", "hazard"))
        var modulation := Color.WHITE if armed else Color(1, 1, 1, 0.55)
        var lookup: Dictionary = {}
        for cell in cells:
            lookup[Vector2i(cell)] = true
        for cell in cells:
            var center: Vector2 = Contents.cell_center(Vector2i(cell))
            if tile == "hazard":
                var frame: int = hazard_frame(t + float(Vector2i(cell).x) * 0.07) if armed else 0
                _piece("hazard_f%d" % frame, center, Vector2(TILE, TILE), 0.0, modulation)
                for side in [["n", Vector2i(0, -1)], ["e", Vector2i(1, 0)], ["s", Vector2i(0, 1)],
                        ["w", Vector2i(-1, 0)]]:
                    if not lookup.has(Vector2i(cell) + side[1]):
                        _piece("haz_edge_" + String(side[0]), center, Vector2(TILE, TILE), 0.0,
                            modulation)
            else:
                _piece(tile, center, Vector2(TILE, TILE), 0.0, modulation)


# --- Wave 2E: special rooms, interactables, plates, hazards ---------------------

## Banner text and colour for the Wave 2E room kinds.
## Baseline (world px) and size of the room-kind label.
const ROOM_LABEL_Y := 34.0
const ROOM_LABEL_SIZE := 12
const ROOM_LABELS := {
    "treasure": ["TREASURE", Color("#ffe08a")], "elite": ["ELITE", Color("#e9a3f0")],
    "trap": ["TRAPS", Color("#ffb08a")], "shrine": ["SHRINE", Color("#b9d2ff")],
    "challenge": ["CHALLENGE", Color("#ff8fa8")], "secret": ["SECRET", Color("#ffe08a")]
}


## Screen-shake offset in world pixels for the current grace wave, scaled by
## the screen-shake setting. Zero outside grace.
static func grace_shake() -> Vector2:
    if not RunState.grace_active():
        return Vector2.ZERO
    var config: Dictionary = Collapse.grace_config(RunState.config.get("collapse", {}))
    var wave: Dictionary = Collapse.grace_wave(float(RunState.grace["remaining"]), config)
    var amount: float = float(wave.get("shake", 0.0)) * Accessibility.shake_scale()
    var t: float = float(Time.get_ticks_msec()) / 1000.0
    return Vector2(sin(t * 53.0), cos(t * 47.0)) * amount


## Chests, shrines, the guild rest station and sign, and trap plates.
func _draw_room_features() -> void:
    var state: Dictionary = RunState.current_room()
    for plate in state.get("plates", []):
        var center: Vector2 = Contents.cell_center(plate["cell"])
        var drain: bool = String(plate["kind"]) == "drain"
        var color := Color("#c46bff") if drain else Color("#bfbfbf")
        if not bool(plate["armed"]):
            color = Color(color, 0.35)
        draw_rect(Rect2(center - Vector2(6, 6), Vector2(12, 12)), Color(color, 0.25))
        draw_rect(Rect2(center - Vector2(6, 6), Vector2(12, 12)), color, false, 1.0)
        if drain and bool(plate["armed"]):
            _text("-1", center + Vector2(-5, -8), 9, Color("#e7b6ff"))
    for feature in state.get("interactables", []):
        var center: Vector2 = feature["pos"]
        var used: bool = bool(feature.get("used", false))
        var tint := Color(1, 1, 1, 0.45) if used else Color.WHITE
        match String(feature["kind"]):
            "chest":
                _piece("chest", center, Vector2(TILE, TILE), 0.0, tint)
            "shrine":
                draw_circle(center, 7.0, Color("#8fb8ff", 0.35 if used else 0.9))
                draw_arc(center, 9.0, 0.0, TAU, 20, Color("#dfe9ff", tint.a), 1.0)
            "rest":
                draw_rect(Rect2(center - Vector2(7, 4), Vector2(14, 8)), Color("#6e9e8a", tint.a))
                draw_rect(Rect2(center - Vector2(7, 4), Vector2(4, 8)), Color("#e8f2ea", tint.a))
            "altar":
                _draw_altar(center, used)
            "shop_sign", "shop":
                draw_rect(Rect2(center - Vector2(6, 7), Vector2(12, 8)), Color("#a77b4f"))
                draw_line(center + Vector2(0, 1), center + Vector2(0, 7), Color("#6b4a2b"), 2.0)
            _:
                draw_circle(center, 5.0, Color("#fff1a7", tint.a))


## The wall ring by slot: wall_top + wall_face(_lit) north, wall_south south,
## wall_edge_w / wall_edge_e on the sides (the floor-facing rim of each edge
## tile faces the room; see the asset README) and the four outer corners.
## Door gaps show a threshold tile under the leaves.
func _draw_walls(links: Dictionary) -> void:
    for x in range(COLUMNS):
        var px: float = (float(x) + 0.5) * TILE
        var gap: bool = Layout.DOOR_COLUMNS.has(x)
        if links.has("N") and gap:
            _piece("threshold", Vector2(px, -TILE * 0.5), Vector2(TILE, TILE))
        else:
            _piece("wall_top", Vector2(px, -TILE * 0.5), Vector2(TILE, TILE))
            _piece("wall_face_lit" if LIT_COLUMNS.has(x) else "wall_face",
                Vector2(px, TILE * 0.5), Vector2(TILE, TILE))
        if links.has("S") and gap:
            _piece("threshold", Vector2(px, ROOM.end.y + TILE * 0.5), Vector2(TILE, TILE), PI)
        else:
            _piece("wall_south", Vector2(px, ROOM.end.y + TILE * 0.5), Vector2(TILE, TILE))
    for y in range(ROWS):
        var py: float = (float(y) + 0.5) * TILE
        var gap: bool = Layout.DOOR_ROWS.has(y)
        if links.has("W") and gap:
            _piece("threshold", Vector2(-TILE * 0.5, py), Vector2(TILE, TILE), -PI * 0.5)
        else:
            _piece("wall_edge_w", Vector2(-TILE * 0.5, py), Vector2(TILE, TILE))
        if links.has("E") and gap:
            _piece("threshold", Vector2(ROOM.end.x + TILE * 0.5, py), Vector2(TILE, TILE), PI * 0.5)
        else:
            _piece("wall_edge_e", Vector2(ROOM.end.x + TILE * 0.5, py), Vector2(TILE, TILE))
    _piece("corner_out_nw", Vector2(-8, -8), Vector2(TILE, TILE))
    _piece("corner_out_ne", Vector2(ROOM.end.x + 8, -8), Vector2(TILE, TILE))
    _piece("corner_out_se", ROOM.end + Vector2(8, 8), Vector2(TILE, TILE))
    _piece("corner_out_sw", Vector2(-8, ROOM.end.y + 8), Vector2(TILE, TILE))


## Door leaf slot: door_locked while DoorLock seals the room, door_open toward
## rooms already visited, door_closed otherwise.
func door_slot(next_id: int) -> String:
    if door_lock != null and float(door_lock.visual) > 0.5:
        return "door_locked"
    return "door_open" if RunState.visited.has(next_id) else "door_closed"


func _draw_door(direction: String, next_id: int) -> void:
    var destination: Dictionary = RunState.floor["rooms"][next_id]
    var kind: String = String(destination["kind"])
    var color := Color.WHITE
    if kind == "guild_hall":
        color = Color("#a4efe1")
    elif kind == "boss":
        color = Color("#f5b0b0")
    elif kind == "exit":
        color = Color("#f9d57e") if RunState.boss_defeated else Color("#c77179")
    elif kind == "secret":
        color = Color("#ffe9a0")
    var door_center := MID
    var rotation := 0.0
    var label_pos := MID
    match direction:
        "N":
            door_center = Vector2(MID.x, 0)
            label_pos = Vector2(MID.x - 16, 30)
        "S":
            door_center = Vector2(MID.x, ROOM.end.y)
            rotation = PI
            label_pos = Vector2(MID.x - 16, ROOM.end.y - 19)
        "W":
            door_center = Vector2(0, MID.y)
            rotation = -PI * 0.5
            label_pos = Vector2(16, MID.y + 6)
        "E":
            door_center = Vector2(ROOM.end.x, MID.y)
            rotation = PI * 0.5
            label_pos = Vector2(ROOM.end.x - 40, MID.y + 6)
    # Two 16px leaf sprites visually fill each 32px linked-door opening.
    var door_offset := Vector2(TILE * 0.5, 0).rotated(rotation)
    var leaf: String = door_slot(next_id)
    _piece(leaf, door_center - door_offset, Vector2(TILE, TILE), rotation, color)
    _piece(leaf, door_center + door_offset, Vector2(TILE, TILE), rotation, color)
    _draw_door_lock(door_center, rotation)
    # PR 5: doors cost no time; the label says what the room gives back.
    # Per-room mode: a "-10s" cost (coral) leads the label.
    var label: String = door_preview(rules, kind, next_id)
    if label != "":
        var tint: Color = Color("#9be7a1") if label.begins_with("+") else (
            Color("#ff9d8f") if label.begins_with("-") else Color("#9fd3ff"))
        if label.length() > 5 and direction == "E":
            label_pos.x -= 6.0 * float(label.length() - 5)
        _text(label, label_pos, 11, tint)


## Obstacles block movement and shots, so each sits on a dark footprint of its
## cell; barrels (pillar) keep full colour, skull piles (rubble) are muted.
func _draw_obstacle(prop: Dictionary) -> void:
    var cell: Vector2i = prop["cell"]
    var center: Vector2 = Contents.cell_center(cell)
    draw_rect(Rect2(center - Vector2(7, 6), Vector2(14, 13)), FOOTPRINT)
    var pillar: bool = prop["kind"] == "pillar"
    _piece("obstacle_pillar" if pillar else "obstacle_rubble", center,
        Vector2(TILE, TILE), 0.0, Color.WHITE if pillar else RUBBLE_TINT)


func _draw_actors() -> void:
    var now: float = float(Time.get_ticks_msec()) / 1000.0
    # PR 7: boss hazards have their own shapes (debris, spotlights, pyro).
    for entry in combat.hazards:
        if bool(entry.get("boss_hazard", false)):
            BossRender.draw_hazard(self, entry, now, ThemeDB.fallback_font)
        else:
            Hazards.draw_telegraph(self, entry, ThemeDB.fallback_font)
    if combat.bosses != null:
        BossRender.draw_shockwaves(self, combat.bosses.shockwaves, BossRender.primitive_color(catalogue, "slam"))
    _draw_gauntlet(RunState.current_room().get("gauntlet", {}), true)
    _draw_fuses(RunState.current_room().get("destructibles", []))
    _draw_blasts()
    _draw_spawn_sigils()
    _draw_particles()
    for foe in RunState.current_room().get("enemies", []):
        _draw_enemy(foe)
    # Wave 3E: the companion prototype draws itself (companion.gd draw_on).
    if combat.get("companion") != null:
        combat.companion.draw_on(self)
    var at: Vector2 = player.world_position
    var aim: Vector2 = player.aim_direction
    _draw_dodge_trail(at)
    _draw_actor_sprite(CRAWLER, at, Vector2(24, 24), player.facing, _crawler_modulation(), "player")
    draw_line(at, at + aim * 13.0, Color("#f9dc92"), 1.0)
    _draw_orbitals()
    _draw_projectiles()
    _draw_perk_fx()
    _draw_muzzles()
    # Wave 2B: the swing outline is the weapon's hit shape (arc / thrust / spin).
    if player.melee_flash > 0.0:
        _draw_swing(combat.last_swing)
    _draw_item_overlay()
    if player.invulnerability > 0.0:
        draw_arc(at, 12.0, 0.0, TAU, 24, Color(1, 1, 1, 0.42), 1.0)
    _draw_falling_crates()
    _draw_fx()


## PR 4: an incoming spawn's telegraph (WaveDirector): a glowing floor sigil
## that fills in, a spinning rune ring, a drop shadow that tightens and the
## enemy's silhouette fading in. Elites glow in their tint. The enemy is not in
## `enemies` yet, so it can neither hurt nor be hurt.
func _draw_spawn_sigils() -> void:
    var t: float = float(Time.get_ticks_msec()) / 1000.0
    for entry in RunState.current_room().get("incoming", []):
        var foe: Dictionary = entry["foe"]
        var at: Vector2 = entry["pos"]
        var ratio: float = Waves.telegraph_ratio(entry)
        var radius: float = maxf(9.0, float(foe.get("radius", 6.0)) + 5.0)
        var tint: String = String(foe.get("tint", ""))
        var glow: Color = Color(tint) if tint != "" else SPAWN_SIGIL
        draw_circle(at, radius + 2.0, Color(0.0, 0.0, 0.0, 0.25 + 0.25 * ratio))
        draw_circle(at, radius * (0.35 + 0.65 * ratio), Color(glow, 0.22 + 0.25 * ratio))
        draw_arc(at, radius, 0.0, TAU, 28, Color(glow, 0.9), 1.5)
        var spin: float = Accessibility.steady(t * 3.0, 0.0)
        for i in range(4):
            var angle: float = spin + TAU * float(i) / 4.0
            var tip: Vector2 = at + Vector2.RIGHT.rotated(angle) * (radius + 3.0)
            draw_line(tip, at + Vector2.RIGHT.rotated(angle) * (radius - 3.0), Color(glow, 0.95), 1.5)
        draw_arc(at, radius + 3.0, -PI * 0.5, -PI * 0.5 + TAU * ratio, 28, Color(1, 1, 1, 0.85), 1.0)
        var definition: Dictionary = catalogue["enemies"].get(String(foe["definition"]), {})
        var sheet: Dictionary = _sheet(String(definition.get("sprite", "")))
        if sheet["texture"] != null and ratio > 0.35:
            _draw_actor_sprite(sheet["texture"], at, sheet["render"], 4,
                Color(1, 1, 1, clampf((ratio - 0.35) * 1.4, 0.0, 0.7)), "")


func _sheet(sprite: String) -> Dictionary:
    if not _sheets.has(sprite):
        var info: Dictionary = Enemies.sheet_info(catalogue, sprite)
        _sheets[sprite] = {"texture": load(String(info["path"])) as Texture2D,
            "render": info["render"]}
    return _sheets[sprite]


func _draw_enemy(foe: Dictionary) -> void:
    var definition: Dictionary = catalogue["enemies"][foe["definition"]]
    var sheet: Dictionary = _sheet(String(definition["sprite"]))
    var sprite_size: Vector2 = sheet["render"]
    var point: Vector2 = foe["pos"]
    var state: String = String(foe.get("state", "idle"))
    var attack: Dictionary = Enemies.attack_by_id(definition, String(foe.get("attack", "")))
    var modulation := Color.WHITE
    var now: float = float(Time.get_ticks_msec()) / 1000.0
    var scripted: bool = Enemies.is_scripted(definition)
    if String(foe.get("tint", "")) != "":
        var tint := Color(String(foe["tint"]))
        # PR 7: elites glow in their tint and carry their modifier's icon.
        BossRender.draw_elite_under(self, foe, sprite_size, now)
        modulation = Color.WHITE.lerp(tint, 0.25)
    if scripted:
        # PR 7: boss and mini-boss patterns draw their own telegraph shapes.
        var script: Dictionary = BossBrain.script_for(catalogue, definition)
        draw_circle(point + Vector2(0, sprite_size.y * 0.32), sprite_size.x * 0.42, Color(0, 0, 0, 0.3))
        BossRender.draw_telegraphs(self, foe, catalogue, script)
        if state == "winding_up":
            var pulse: float = Accessibility.steady(0.25 + 0.2 * sin(now * 18.0), 0.3)
            modulation = modulation.lerp(Color("#ffb0a0"), pulse)
        elif state == "roar":
            modulation = modulation.lerp(Color.WHITE, Accessibility.steady(0.3 + 0.3 * sin(now * 24.0), 0.35))
    elif state == "winding_up" or state == "dashing":
        # Wave 3C: high-contrast palette; no pulsing with reduced_flash.
        var cue: Color = Accessibility.telegraph_color(String(attack.get("type", "melee")),
            TELEGRAPH_COLORS)
        var pulse: float = Accessibility.steady(
            0.35 + 0.15 * sin(float(foe.get("state_time", 0.0)) * 18.0), 0.4)
        modulation = modulation.lerp(cue, pulse)
        _draw_telegraph(foe, attack, cue)
    if float(foe.get("dormant", 0.0)) > 0.0:
        modulation.a = 0.55
    modulation = _flash_modulation(String(foe.get("instance_id", "")), modulation)
    if float(foe.get("invulnerable", 0.0)) > 0.0:
        draw_arc(point, sprite_size.x * 0.5 + 3.0, 0.0, TAU, 28, Color(1, 1, 1, 0.6), 1.0)
    if scripted:
        BossRender.draw_boss_state(self, foe, sprite_size, now)
    if sheet["texture"] != null:
        _draw_actor_sprite(sheet["texture"], point, sprite_size, int(foe["facing"]), modulation,
            String(foe.get("instance_id", "")))
    else:
        draw_circle(point, float(foe["radius"]) + 1.0, OUTLINE)
        draw_circle(point, float(foe["radius"]), modulation)
    if String(foe.get("tint", "")) != "":
        var links: Array = []
        for other in RunState.current_room().get("enemies", []):
            if Array(foe.get("rally_links", [])).has(String(other.get("instance_id", ""))):
                links.append(other["pos"])
        BossRender.draw_elite_over(self, foe, sprite_size, links)
    if scripted:
        # The HUD's boss bar carries the HP of bosses and mini-bosses.
        return
    if state == "stunned":
        _text("*", point + Vector2(-3, -sprite_size.y * 0.5 - 8), 12, Color("#ffe78b"))
    var bar_top: float = point.y - sprite_size.y * 0.5 - 6
    var hp_ratio: float = clampf(float(foe["hp"]) / float(foe["max_hp"]), 0.0, 1.0)
    draw_rect(Rect2(point.x - 12, bar_top, 24, 3), Color("#151b25"))
    draw_rect(Rect2(point.x - 12, bar_top, 24 * hp_ratio, 3), Color("#a5d49b"))
    var pool: int = int(foe.get("shield", 0)) + int(foe.get("ward", 0))
    if pool > 0:
        draw_rect(Rect2(point.x - 12, bar_top - 3, minf(24.0, 3.0 * float(pool)), 2),
            Color("#7fc4ff"))


## Shape cue for a wind-up, drawn where the attack will land: an arc at reach
## (melee), a 1 px aim line (ranged), a lane (dash) or a filling circle (area).
func _draw_telegraph(foe: Dictionary, attack: Dictionary, cue: Color) -> void:
    var point: Vector2 = foe["pos"]
    var aim: Vector2 = foe.get("aim", Vector2.RIGHT)
    var length: float = maxf(0.001, float(foe.get("state_length", 1.0)))
    var progress: float = clampf(float(foe.get("state_time", 0.0)) / length, 0.0, 1.0)
    var faint := Color(cue, Accessibility.telegraph_fill())
    if Accessibility.colorblind_telegraphs():
        _draw_telegraph_pattern(foe, attack, cue, progress)
    match String(attack.get("telegraph", "arc")):
        "arc":
            var reach: float = float(attack.get("range", 22.0)) + 5.5
            var half: float = deg_to_rad(float(attack.get("arc", 120.0))) * 0.5
            var fan := PackedVector2Array([point])
            for i in range(13):
                fan.append(point + aim.rotated(-half + 2.0 * half * float(i) / 12.0) * reach * progress)
            if progress > 0.05:
                draw_colored_polygon(fan, faint)
            draw_arc(point, reach, aim.angle() - half, aim.angle() + half, 14, cue, 1.5)
        "line":
            draw_line(point, point + aim * float(attack.get("range", 120.0)), Color(cue, 0.8), 1.0)
        "dash":
            var lane: float = float(attack.get("dash_distance", 64.0)) if String(foe["state"]) != "dashing" \
                else float(foe.get("dash_left", 0.0))
            var side: Vector2 = aim.orthogonal() * float(foe["radius"])
            var far: Vector2 = point + aim * lane
            draw_colored_polygon(PackedVector2Array([point + side, far + side, far - side,
                point - side]), faint)
            draw_polyline(PackedVector2Array([point + side, far + side, far - side, point - side,
                point + side]), cue, 1.0)
        "circle":
            var center: Vector2 = foe.get("target_point", point)
            var radius: float = float(attack.get("aoe_radius", 24.0))
            draw_circle(center, radius * progress, faint)
            draw_arc(center, radius, 0.0, TAU, 32, cue, 1.5)


## Wave 3C colour-blind telegraphs: a dark-underlaid pattern inside the shape
## (radial spokes for arcs, rungs across dash lanes, chords across circles,
## ticks along aim lines) and a letter for the attack type over the attacker,
## so telegraphs differ by more than colour.
const TELEGRAPH_LETTERS := {"melee": "M", "area": "A", "dash": "D", "ranged": "R",
    "puddle": "P", "summon": "S", "support": "+"}


func _draw_telegraph_pattern(foe: Dictionary, attack: Dictionary, cue: Color, progress: float) -> void:
    var point: Vector2 = foe["pos"]
    var aim: Vector2 = foe.get("aim", Vector2.RIGHT)
    var dark := Color(0.02, 0.02, 0.04, 0.85)
    var lines: Array = []
    match String(attack.get("telegraph", "arc")):
        "arc":
            var reach: float = float(attack.get("range", 22.0)) + 5.5
            var half: float = deg_to_rad(float(attack.get("arc", 120.0))) * 0.5
            for i in range(5):
                var direction: Vector2 = aim.rotated(-half + 2.0 * half * float(i) / 4.0)
                lines.append([point + direction * reach * 0.35, point + direction * reach])
        "line":
            var reach: float = float(attack.get("range", 120.0))
            var side: Vector2 = aim.orthogonal() * 3.0
            var step := 12.0
            while step < reach:
                lines.append([point + aim * step - side, point + aim * step + side])
                step += 12.0
        "dash":
            var lane: float = float(attack.get("dash_distance", 64.0))
            var side: Vector2 = aim.orthogonal() * float(foe.get("radius", 6.0))
            var step := 8.0
            while step < lane:
                lines.append([point + aim * step - side, point + aim * step + side])
                step += 8.0
        "circle":
            var center: Vector2 = foe.get("target_point", point)
            var radius: float = float(attack.get("aoe_radius", 24.0))
            var offset: float = -radius + 6.0
            while offset < radius:
                var half_chord: float = sqrt(maxf(0.0, radius * radius - offset * offset))
                var a: Vector2 = center + Vector2(-half_chord, offset).rotated(PI * 0.25)
                var b: Vector2 = center + Vector2(half_chord, offset).rotated(PI * 0.25)
                lines.append([a, b])
                offset += 6.0
    for segment in lines:
        draw_line(segment[0], segment[1], dark, 2.5)
        draw_line(segment[0], segment[1], Color(cue, 0.55 + 0.4 * progress), 1.0)
    var letter: String = String(TELEGRAPH_LETTERS.get(String(attack.get("type", "melee")), "!"))
    var at: Vector2 = point + Vector2(-3.5, -16.0)
    draw_string_outline(ThemeDB.fallback_font, at, letter, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, 3, dark)
    draw_string(ThemeDB.fallback_font, at, letter, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, cue)


## Draws one atlas slot of the current biome at `center` (world px), tinted by
## the biome's fallback tint when it borrows another biome's art.
func _piece(slot: String, center: Vector2, size: Vector2, rotation: float = 0.0,
        modulation: Color = Color.WHITE) -> void:
    if _art.is_empty():
        use_biome(Biomes.default_id())
    var tint: Color = _art.get("tint", Color.WHITE)
    _atlas_piece(atlas_texture(), slot_region(slot), center, size, rotation,
        modulation if tint == Color.WHITE else modulation * tint)


func _atlas_piece(atlas: Texture2D, region: Rect2, center: Vector2, size: Vector2,
        rotation: float = 0.0, modulation: Color = Color.WHITE) -> void:
    var offset: Vector2 = layout["offset"]
    var scale: float = float(layout["scale"])
    draw_set_transform(offset + center * scale, rotation, Vector2.ONE * scale)
    draw_texture_rect_region(atlas, Rect2(-size * 0.5, size), region, modulation)
    draw_set_transform(offset, 0.0, Vector2.ONE * scale)


## PR 3: an actor sprite with a 1 px dark outline (four offset silhouettes)
## and its fx hit squash (`key`: instance id or "player"; feet stay planted).
func _draw_actor_sprite(sheet: Texture2D, center: Vector2, size: Vector2, facing: int,
        modulation: Color, key: String) -> void:
    var squash: Vector2 = combat.fx.squash_scale(key) if combat != null and key != "" else Vector2.ONE
    var drawn: Vector2 = size * squash
    var at: Vector2 = center + Vector2(0.0, (size.y - drawn.y) * 0.5)
    var rim := Color(OUTLINE, OUTLINE.a * clampf(modulation.a, 0.0, 1.0))
    for offset in [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1)]:
        _draw_facing_sprite(sheet, at + offset, drawn, facing, rim)
    _draw_facing_sprite(sheet, at, drawn, facing, modulation)


func _draw_facing_sprite(sheet: Texture2D, center: Vector2, size: Vector2, facing: int,
        modulation: Color = Color.WHITE) -> void:
    var index: int = posmod(facing, 8)
    var frame_size := Vector2(sheet.get_width() / 8.0, sheet.get_height())
    draw_texture_rect_region(sheet, Rect2(center - size * 0.5, size),
        Rect2(float(index) * frame_size.x, 0.0, frame_size.x, frame_size.y), modulation)


func _text(value: String, position: Vector2, font_size: int, color: Color) -> void:
    draw_string(ThemeDB.fallback_font, position, value,
        HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color)


## Room-kind label centred on the room at baseline `y` (world px), outlined.
func _label_centered(value: String, y: float, color: Color) -> void:
    var font: Font = ThemeDB.fallback_font
    var width: float = font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1.0, ROOM_LABEL_SIZE).x
    var at := Vector2(roundf(MID.x - width * 0.5), y)
    draw_string_outline(font, at, value, HORIZONTAL_ALIGNMENT_LEFT, -1.0, ROOM_LABEL_SIZE, 3,
        Color(0, 0, 0, 0.55))
    draw_string(font, at, value, HORIZONTAL_ALIGNMENT_LEFT, -1.0, ROOM_LABEL_SIZE, color)


# --- Wave 2B: pickups, swings, beams, decoy and status markers -----------------

## Floor loot: a rarity-coloured diamond (weapons get a blade line, the loot
## box is a gold crate) with a slow pulse ring. The tooltip is the HUD's job.
func _draw_pickups() -> void:
    var pulse: float = 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) / 260.0)
    for entry in RunState.current_room().get("pickups", []):
        var center: Vector2 = entry["pos"]
        var id: String = String(entry["id"])
        if id == "loot_box":
            draw_rect(Rect2(center - Vector2(7, 6), Vector2(14, 12)), Color("#b8862f"))
            draw_rect(Rect2(center - Vector2(7, 6), Vector2(14, 12)), Color("#ffe08a"), false, 1.0)
            draw_line(center + Vector2(-7, -1), center + Vector2(7, -1), Color("#ffe08a"), 1.0)
            draw_arc(center, 11.0 + pulse * 2.0, 0.0, TAU, 24, Color("#ffd24a", 0.6), 1.0)
            continue
        if id == Pickups.CREDITS:
            var bob: float = pulse * 1.5
            for k in range(mini(3, 1 + int(entry.get("count", 1)) / 4)):
                var coin: Vector2 = center + Vector2(-3.0 + 3.0 * float(k), -bob - float(k))
                draw_circle(coin, 3.5, Color("#c99a1c"))
                draw_circle(coin, 2.5, Color("#ffd84a"))
                draw_line(coin + Vector2(0, -1.5), coin + Vector2(0, 1.5), Color("#a5770f"), 1.0)
            continue
        if id == Pickups.SPONSOR_CRATE:
            _draw_sponsor_crate(center, 1.0, pulse)
            continue
        if id == Pickups.HEALTH_ORB:
            draw_circle(center, 5.0 + pulse, Color("#3fd46b", 0.35))
            draw_circle(center, 4.0, Color("#7dff9a"))
            draw_rect(Rect2(center - Vector2(1, 3), Vector2(2, 6)), Color.WHITE)
            draw_rect(Rect2(center - Vector2(3, 1), Vector2(6, 2)), Color.WHITE)
            continue
        var info: Dictionary = Inventory.label(id)
        var color: Color = info["color"]
        if String(entry.get("choice_group", "")) != "":
            # PR 4: a "pick 1 of 2" offer sits on a pedestal ring.
            draw_circle(center, 10.0, Color(0.05, 0.05, 0.1, 0.55))
            draw_arc(center, 11.0, 0.0, TAU, 24, Color("#b9d2ff", 0.6 + 0.3 * pulse), 1.0)
        var diamond := PackedVector2Array([center + Vector2(0, -6), center + Vector2(5, 0),
            center + Vector2(0, 6), center + Vector2(-5, 0)])
        draw_colored_polygon(diamond, Color(color, 0.85))
        draw_polyline(diamond + PackedVector2Array([center + Vector2(0, -6)]), Color.WHITE, 1.0)
        if String(info["kind"]) == "weapon":
            draw_line(center + Vector2(-4, 4), center + Vector2(4, -4), Color("#20262e"), 1.5)
        draw_arc(center, 8.0 + pulse * 1.5, 0.0, TAU, 20, Color(color, 0.45), 1.0)
        if int(entry.get("count", 1)) > 1:
            _text(str(int(entry["count"])), center + Vector2(4, -4), 8, Color.WHITE)


## PR 5: a sponsor crate (violet box, gold straps and a star) at `center`,
## scaled by `size`; `pulse` rings it once it has landed.
func _draw_sponsor_crate(center: Vector2, size: float, pulse: float) -> void:
    var half := Vector2(7, 6) * size
    var box := Rect2(center - half, half * 2.0)
    draw_rect(box, Color("#5b3a9e"))
    draw_rect(Rect2(box.position, Vector2(box.size.x, 2.0 * size)), Color("#9c7ee8"))
    draw_rect(box, Color("#ffd86b"), false, 1.0)
    draw_line(Vector2(center.x, box.position.y), Vector2(center.x, box.end.y), Color("#ffd86b"), 1.5)
    draw_line(Vector2(box.position.x, center.y), Vector2(box.end.x, center.y), Color("#ffd86b"), 1.0)
    draw_circle(center, 2.0 * size, Color("#fff4c2"))
    if pulse >= 0.0:
        draw_arc(center, 11.0 + pulse * 2.5, 0.0, TAU, 24, Color("#d2b6ff", 0.7), 1.0)


## PR 5: the shadow telegraph of each falling sponsor crate: a dark disc that
## grows and darkens, a gold target ring closing in and a countdown arc.
func _draw_drop_shadows() -> void:
    if show_director == null:
        return
    for entry in show_director.drops:
        if int(entry["room_id"]) != RunState.current_room_id:
            continue
        var t: float = 1.0 - clampf(float(entry["left"]) / maxf(0.01, float(entry["total"])), 0.0, 1.0)
        var center: Vector2 = entry["pos"]
        draw_circle(center, 4.0 + 6.0 * t, Color(0.0, 0.0, 0.0, 0.25 + 0.35 * t))
        draw_arc(center, 18.0 - 7.0 * t, 0.0, TAU, 28, Color("#ffd86b", 0.5 + 0.5 * t), 1.5)
        draw_arc(center, 13.0, -PI * 0.5, -PI * 0.5 + TAU * t, 28, Color("#d2b6ff"), 2.0)


## PR 5: the crate itself, falling from the ceiling onto its shadow.
func _draw_falling_crates() -> void:
    if show_director == null:
        return
    for entry in show_director.drops:
        if int(entry["room_id"]) != RunState.current_room_id:
            continue
        var left: float = clampf(float(entry["left"]) / maxf(0.01, float(entry["total"])), 0.0, 1.0)
        var drop: float = 70.0 * left * left
        var center: Vector2 = Vector2(entry["pos"]) - Vector2(0, drop)
        draw_line(center + Vector2(0, -8), center + Vector2(0, -8 - 14.0 * left), Color("#d2b6ff", 0.6), 1.0)
        _draw_sponsor_crate(center, 1.0, -1.0)


## PR 4: crates (planked boxes), wooden barrels (hooped) and explosive
## barrels (red, hazard band, warning glyph). Each sits on a footprint like an
## obstacle, since props block until destroyed.
func _draw_destructibles(list: Array) -> void:
    for prop in list:
        if int(prop.get("hp", 0)) <= 0:
            continue
        var center: Vector2 = prop["pos"]
        draw_rect(Rect2(center - Vector2(7, 5), Vector2(14, 12)), FOOTPRINT)
        var lift: float = combat.fx.flash_amount(String(prop["id"])) if combat != null else 0.0
        var flash: Color = Color.WHITE.lerp(Color(2.5, 2.5, 2.5), lift)
        match String(prop["kind"]):
            "crate":
                var box := Rect2(center - Vector2(7, 7), Vector2(14, 13))
                draw_rect(box, CRATE_WOOD * flash)
                draw_rect(Rect2(box.position, Vector2(box.size.x, 2)), Color(1.0, 0.86, 0.6, 0.7))
                draw_rect(box, CRATE_EDGE, false, 1.0)
                draw_line(box.position + Vector2(1.5, 1.5), box.end - Vector2(1.5, 1.5), CRATE_EDGE, 1.0)
                draw_line(Vector2(box.position.x + 1.5, box.end.y - 1.5), Vector2(box.end.x - 1.5, box.position.y + 1.5),
                    CRATE_EDGE, 1.0)
                if int(prop["hp"]) < int(prop.get("max_hp", 1)):
                    draw_line(center + Vector2(-2, -6), center + Vector2(1, 0), Color.BLACK, 1.0)
            "barrel", "explosive":
                var explosive: bool = String(prop["kind"]) == "explosive"
                var body := Rect2(center - Vector2(5.5, 7), Vector2(11, 14))
                var wood: Color = (EXPLOSIVE_RED if explosive else BARREL_WOOD) * flash
                draw_rect(body, wood)
                draw_rect(Rect2(body.position + Vector2(1, 0), Vector2(2, body.size.y)), Color(1, 1, 1, 0.22))
                draw_rect(body, Color("#3a0a06") if explosive else CRATE_EDGE, false, 1.0)
                if explosive:
                    draw_rect(Rect2(body.position + Vector2(0, 5), Vector2(body.size.x, 4)), EXPLOSIVE_BAND)
                    for k in range(3):
                        var x: float = body.position.x + 1.0 + 3.5 * float(k)
                        draw_line(Vector2(x, body.position.y + 9), Vector2(x + 2.5, body.position.y + 5), Color("#2a0a08"), 1.0)
                    draw_circle(center + Vector2(0, -8), 1.5, Color("#ffe08a"))
                else:
                    for y in [3.0, 10.0]:
                        draw_line(body.position + Vector2(0, y), body.position + Vector2(body.size.x, y), Color("#d9c08a"), 1.0)
                    if int(prop["hp"]) < int(prop.get("max_hp", 1)):
                        draw_line(center + Vector2(-3, -4), center + Vector2(2, 3), Color.BLACK, 1.0)


## PR 4: a lit explosive blinks faster as its fuse burns and shows its blast
## radius filling in: the telegraph of what is about to go off.
func _draw_fuses(list: Array) -> void:
    var radius: float = float(combat.props.rules.get("radius", 46.0)) if combat != null \
        and combat.get("props") != null else 46.0
    for prop in list:
        if not Props.is_lit(prop) or int(prop.get("hp", 0)) <= 0:
            continue
        var center: Vector2 = prop["pos"]
        var total: float = maxf(0.05, float(prop.get("fuse_total", 0.5)))
        var ratio: float = clampf(1.0 - float(prop["fuse"]) / total, 0.0, 1.0)
        var blink: bool = int(float(Time.get_ticks_msec()) / (120.0 - 80.0 * ratio)) % 2 == 0
        draw_circle(center, radius, Color(1.0, 0.35, 0.1, 0.06 + 0.12 * ratio))
        draw_circle(center, radius * ratio, Color(1.0, 0.55, 0.15, 0.16))
        draw_arc(center, radius, 0.0, TAU, 40, Color(1.0, 0.45, 0.2, 0.85), 1.5)
        draw_circle(center, 7.5, Color(1, 1, 1, 0.85) if blink else Color(1.0, 0.25, 0.1, 0.9))
        draw_line(center + Vector2(0, -6), center + Vector2(2, -10), Color("#ffe08a"), 1.5)


## PR 4: blast rings (PropSystem.blasts): a white flash core and an expanding
## orange shock ring over BLAST_SECONDS.
func _draw_blasts() -> void:
    if combat == null or combat.get("props") == null:
        return
    for blast in combat.props.blasts:
        var t: float = clampf(float(blast["t"]) / 0.35, 0.0, 1.0)
        var center: Vector2 = blast["pos"]
        var radius: float = float(blast["radius"])
        draw_circle(center, radius * (0.4 + 0.6 * t), Color(1.0, 0.6, 0.2, 0.45 * (1.0 - t)))
        draw_circle(center, radius * 0.35 * (1.0 - t), Color(1.0, 0.95, 0.8, 0.9 * (1.0 - t)))
        draw_arc(center, radius * (0.5 + 0.6 * t), 0.0, TAU, 40, Color(1.0, 0.85, 0.5, 1.0 - t), 3.0 * (1.0 - t) + 1.0)


## PR 4: the challenge altar: a dark plinth with a bell that glows until used.
func _draw_altar(center: Vector2, used: bool) -> void:
    var pulse: float = 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) / 220.0)
    if not used:
        draw_circle(center, 13.0 + 2.0 * pulse, Color(1.0, 0.3, 0.45, 0.16))
    draw_rect(Rect2(center - Vector2(8, 2), Vector2(16, 9)), Color("#2b2233"))
    draw_rect(Rect2(center - Vector2(8, 2), Vector2(16, 9)), Color("#ff8fa8", 0.4 if used else 0.9), false, 1.0)
    var bell := Color("#8a7a8f") if used else Color("#ffcf6b")
    draw_colored_polygon(PackedVector2Array([center + Vector2(-5, 0), center + Vector2(-3, -8),
        center + Vector2(3, -8), center + Vector2(5, 0)]), bell)
    draw_circle(center + Vector2(0, -9), 1.5, bell)
    if not used:
        _text("!", center + Vector2(-2, -12 - 2.0 * pulse), 10, Color("#ff8fa8"))


## PR 4: trap gauntlet devices. Floor pass (`top` false): spike-line slots and
## timed plates (dim when idle, orange pulse while warning, steel spikes when
## active). Top pass: rolling debris (a spinning boulder with a motion streak).
func _draw_gauntlet(gauntlet: Dictionary, top: bool) -> void:
    if gauntlet.is_empty():
        return
    var clock: float = float(gauntlet.get("clock", 0.0))
    for device in gauntlet.get("devices", []):
        var kind: String = String(device["kind"])
        if kind == "roller":
            if not top:
                continue
            var at: Vector2 = device["pos"]
            var radius: float = float(device["radius"])
            var velocity: Vector2 = device["velocity"]
            var back: Vector2 = -velocity.normalized() * radius
            draw_line(at + back * 0.6, at + back * 2.2, Color(0.8, 0.7, 0.55, 0.35), radius * 1.2)
            draw_circle(at + Vector2(0, 2), radius, Color(0, 0, 0, 0.35))
            draw_circle(at, radius, Color("#8d7b66"))
            draw_arc(at, radius, 0.0, TAU, 20, Color("#3d3328"), 1.5)
            var spin: float = float(device.get("spin", 0.0))
            for k in range(3):
                var spoke: Vector2 = Vector2.RIGHT.rotated(spin + TAU * float(k) / 3.0) * (radius - 2.0)
                draw_line(at, at + spoke, Color("#5b4d3e"), 1.5)
            continue
        if top:
            continue
        var state: String = Gauntlet.cycle_state(device, clock)
        var warn: float = Gauntlet.warn_ratio(device, clock)
        for cell in device.get("cells", []):
            var center: Vector2 = Contents.cell_center(cell)
            var plate := kind == "timed_plate"
            var size: float = 12.0 if plate else 14.0
            var base := Rect2(center - Vector2.ONE * size * 0.5, Vector2.ONE * size)
            draw_rect(base, Color(0.08, 0.07, 0.09, 0.55))
            draw_rect(base, Color("#7a6f66", 0.8), false, 1.0)
            if state == "warn":
                draw_rect(base.grow(-1.0), Color(TRAP_WARN, 0.3 + 0.5 * warn))
                draw_rect(base, Color(1.0, 0.8, 0.4, 0.9), false, 1.5)
            if state == "active":
                draw_rect(base.grow(-1.0), Color(1.0, 0.25, 0.2, 0.35))
                for k in range(3):
                    var x: float = base.position.x + 2.5 + float(k) * (size - 5.0) * 0.5
                    draw_colored_polygon(PackedVector2Array([Vector2(x - 2, base.end.y - 2),
                        Vector2(x, base.position.y + 1), Vector2(x + 2, base.end.y - 2)]), SPIKE_STEEL)
            else:
                for k in range(3):
                    var x: float = base.position.x + 2.5 + float(k) * (size - 5.0) * 0.5
                    draw_circle(Vector2(x, center.y), 1.0, Color("#2b2522"))


## PR 4: a hidden secret's wall: the wall tiles over its door slot are
## cracked (a jagged split with branches, a few fallen chips on the floor and a
## faint glint), and every hit widens the split and lets more light through
## (secret.hits to open).
func _draw_secret_wall(wall: Dictionary) -> void:
    if wall.is_empty() or bool(wall.get("revealed", false)):
        return
    var door: Vector2 = Layout.DOOR_CENTERS[String(wall["direction"])]
    var hits: int = int(wall.get("hits", 0))
    var inward: Vector2 = (MID - door).normalized()
    var across: Vector2 = inward.orthogonal()
    # Centre of the wall tiles in the slot (the north wall shows its face row).
    var face: Vector2 = door + inward * (4.0 if String(wall["direction"]) == "N" else -8.0)
    var glow: float = 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) / 380.0)
    draw_colored_polygon(PackedVector2Array([face - across * 15.0 - inward * 7.0, face + across * 15.0 - inward * 7.0,
        face + across * 15.0 + inward * 7.0, face - across * 15.0 + inward * 7.0]), Color(0.85, 0.78, 0.66, 0.16))
    var width: float = 1.5 + 0.8 * float(hits)
    var crack := Color(0.04, 0.03, 0.04, 1.0)
    var points := PackedVector2Array()
    for k in range(7):
        var along: float = -14.0 + 28.0 * float(k) / 6.0
        var wobble: float = [0.0, -3.0, 2.5, -1.5, 3.0, -2.5, 0.5][k]
        points.append(face + across * along + inward * wobble)
    draw_polyline(points, crack, width)
    var light := Color(1.0, 0.86, 0.55, 0.25 + 0.2 * glow + 0.15 * float(hits))
    draw_polyline(points, light, maxf(0.5, width - 1.6))
    var branches := [[2, Vector2(-2, 5)], [4, Vector2(3, -5)], [1, Vector2(1, -5)], [5, Vector2(-1, 6)]]
    for i in range(mini(branches.size(), 2 + hits)):
        var from: Vector2 = points[int(branches[i][0])]
        var tip: Vector2 = from + across * float(branches[i][1].x) + inward * float(branches[i][1].y)
        draw_line(from, tip, crack, maxf(1.0, width - 0.5))
    # Fallen chips just inside the room.
    for k in range(3 + hits):
        var offset: float = -10.0 + 7.0 * float(k)
        draw_rect(Rect2(door + inward * (14.0 + float(k % 2) * 3.0) + across * offset - Vector2.ONE, Vector2(2, 2)),
            Color(0.78, 0.72, 0.62, 0.8))


## The last swing's hit shape: a sector at reach (arc), a 10 px lane (thrust)
## or a circle (spin).
func _draw_swing(swing: Dictionary) -> void:
    if swing.is_empty():
        return
    var origin: Vector2 = player.world_position
    var aim: Vector2 = swing.get("direction", player.aim_direction)
    var reach: float = float(swing.get("reach", 32.0))
    var color := Color("#fff1a7")
    match String(swing.get("pattern", "arc")):
        "thrust":
            var side: Vector2 = aim.orthogonal() * float(swing.get("width", 10.0)) * 0.5
            var far: Vector2 = origin + aim * reach
            draw_colored_polygon(PackedVector2Array([origin + side, far + side, far - side,
                origin - side]), Color(color, 0.25))
            draw_polyline(PackedVector2Array([origin + side, far + side, far - side,
                origin - side]), color, 1.5)
        "spin":
            draw_circle(origin, reach, Color(color, 0.12))
            draw_arc(origin, reach, 0.0, TAU, 32, color, 2.0)
        _:
            var half: float = deg_to_rad(float(swing.get("arc_degrees", 127.0))) * 0.5
            var fan := PackedVector2Array([origin])
            for i in range(15):
                fan.append(origin + aim.rotated(-half + 2.0 * half * float(i) / 14.0) * reach)
            draw_colored_polygon(fan, Color(color, 0.18))
            draw_arc(origin, reach, aim.angle() - half, aim.angle() + half, 16, color, 2.5)


## Beam ticks, the concealment decoy and status markers on every actor.
func _draw_item_overlay() -> void:
    for beam in combat.beams:
        var fade: float = clampf(float(beam["ttl"]) / 0.08, 0.0, 1.0)
        draw_line(beam["from"], beam["to"], Color(1.0, 0.3, 0.25, 0.9 * fade), 2.0)
        draw_line(beam["from"], beam["to"], Color(1, 1, 1, 0.7 * fade), 0.7)
    var decoy: Vector2 = StatusSystem.decoy_position()
    if decoy != Vector2.INF:
        _draw_facing_sprite(CRAWLER, decoy, Vector2(24, 24), 2, Color(1, 1, 1, 0.55))
        _text("FAN CLUB", decoy + Vector2(-20, -16), 8, Color("#ffd2f0"))
    draw_status_markers()


## Status pips above each enemy's HP bar and above the crawler: one coloured
## square per status (StatusSystem.COLORS), with the stack count when > 1.
## Self-contained: reads RunState and the enemy catalogue only.
func draw_status_markers() -> void:
    for foe in RunState.current_room().get("enemies", []):
        var statuses: Dictionary = foe.get("statuses", {})
        if statuses.is_empty() or int(foe.get("hp", 0)) <= 0:
            continue
        var definition: Dictionary = catalogue.get("enemies", {}).get(foe["definition"], {})
        var sprite_size: Vector2 = _sheet(String(definition.get("sprite", "rat")))["render"]
        var top: float = Vector2(foe["pos"]).y - sprite_size.y * 0.5 - 13.0
        _draw_status_row(statuses, Vector2(Vector2(foe["pos"]).x, top))
    if not RunState.statuses.is_empty():
        _draw_status_row(RunState.statuses, player.world_position + Vector2(0, -19))


func _draw_status_row(statuses: Dictionary, center: Vector2) -> void:
    var ids: Array = statuses.keys()
    ids.sort()
    var start: float = center.x - float(ids.size()) * 3.5
    for i in range(ids.size()):
        var at := Vector2(start + float(i) * 7.0, center.y)
        var color: Color = StatusSystem.COLORS.get(String(ids[i]), Color.WHITE)
        draw_rect(Rect2(at, Vector2(5, 5)), color)
        draw_rect(Rect2(at, Vector2(5, 5)), Color("#0b0f16"), false, 1.0)
        var stacks: int = int(statuses[ids[i]].get("stacks", 1))
        if stacks > 1:
            _text(str(stacks), at + Vector2(0, -1), 6, Color.WHITE)


# --- Combat feel (Wave 2D) -------------------------------------------------------

## Hit-feedback shake in world pixels (already scaled by the screen-shake setting).
func feel_shake() -> Vector2:
    if combat == null or combat.fx == null:
        return Vector2.ZERO
    return combat.fx.shake_offset()


## `modulation` pushed toward the fx flash colour of `key` (HDR white for enemies).
func _flash_modulation(key: String, modulation: Color) -> Color:
    if combat == null or key == "":
        return modulation
    var amount: float = combat.fx.flash_amount(key)
    if amount <= 0.0:
        return modulation
    var flashed: Color = combat.fx.flash_color(key)
    flashed.a = modulation.a
    return modulation.lerp(flashed, amount)


## Crawler tint: red hit flash, and a blink while any i-frames run.
func _crawler_modulation() -> Color:
    var modulation: Color = _flash_modulation("player", Color.WHITE)
    if player.is_invulnerable():
        var t: float = float(Time.get_ticks_msec()) / 1000.0
        # Wave 3C: reduced_flash replaces the 8 Hz blink with a steady fade.
        modulation.a = 0.6 if Accessibility.reduced_flash() \
            else (0.35 if int(t * 16.0) % 2 == 0 else 0.9)
    return modulation


## Fading afterimages behind the crawler while it dashes.
func _draw_dodge_trail(at: Vector2) -> void:
    if not player.is_dodging():
        return
    var back: Vector2 = -player.dodge_direction
    for i in range(3):
        var ghost := Color(0.75, 0.9, 1.0, 0.32 - 0.09 * float(i))
        _draw_facing_sprite(CRAWLER, at + back * (5.0 + 6.0 * float(i)), Vector2(24, 24),
            player.facing, ghost)


## Floating damage numbers and death-burst particles.
func _draw_fx() -> void:
    if combat == null:
        return
    for burst in combat.fx.bursts:
        var t: float = clampf(float(burst["age"]) / float(burst["life"]), 0.0, 1.0)
        var color: Color = burst["color"]
        color.a = 1.0 - t
        if bool(burst.get("ring", false)) and t < 0.6:
            var ring_t: float = t / 0.6
            var ring_alpha: float = (1.0 - ring_t) * (0.35 if combat.fx.reduced_flash else 0.85)
            draw_arc(burst["pos"], 4.0 + 16.0 * ring_t, 0.0, TAU, 24, Color(1, 1, 1, ring_alpha),
                maxf(0.5, 2.5 * (1.0 - ring_t)))
        for particle in burst["particles"]:
            var size: float = float(particle["size"]) * (1.0 - 0.5 * t)
            var point: Vector2 = Vector2(burst["pos"]) + Vector2(particle["dir"]) \
                * float(particle["speed"]) * float(burst["life"]) * (1.0 - (1.0 - t) * (1.0 - t))
            draw_rect(Rect2(point - Vector2(size, size) * 0.5, Vector2(size, size)), color)
    var font: Font = ThemeDB.fallback_font
    for entry in combat.fx.numbers:
        var pose: Dictionary = combat.fx.number_pose(entry)
        var text: String = String(entry["text"])
        var size: int = int(entry["size"])
        var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
        var at: Vector2 = Vector2(pose["pos"]) + Vector2(-width * 0.5, -12.0)
        var color: Color = entry["color"]
        color.a = float(pose["alpha"])
        draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, 3,
            Color(0.05, 0.05, 0.08, color.a))
        draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, color)


## PR 3: live projectiles. The crawler's: a warm trail, an amber glow and a
## pale core; enemies': a dark rim, a magenta body and a pink core.
func _draw_projectiles() -> void:
    for projectile in combat.projectiles:
        var point: Vector2 = projectile["pos"]
        var velocity: Vector2 = projectile.get("velocity", Vector2.ZERO)
        if projectile["owner"] == "player":
            # PR 6: perk shots scale (bowling ball / sewing needle / snowball);
            # shards are small and teal, reflected bullets keep a pink rim.
            var size: float = Combat.shot_scale(projectile)
            if bool(projectile.get("shard", false)):
                draw_line(point - velocity.normalized() * 5.0, point, SHARD_TRAIL, 1.5)
                draw_circle(point, 1.8, SHARD_CORE)
                continue
            if velocity.length_squared() > 1.0:
                draw_line(point - velocity.normalized() * 8.0 * minf(size, 1.6), point,
                    PLAYER_SHOT_TRAIL, 2.0 * minf(size, 2.0))
            if bool(projectile.get("reflected", false)):
                draw_circle(point, 3.6 * size, ENEMY_SHOT_BODY)
            draw_circle(point, 3.0 * size, PLAYER_SHOT_GLOW)
            draw_circle(point, 1.8 * size, PLAYER_SHOT_CORE)
            if int(projectile.get("bounces", 0)) > 0 or float(projectile.get("homing", 0.0)) > 0.0:
                draw_arc(point, 3.0 * size + 1.5, 0.0, TAU, 10, RICOCHET_RIM, 1.0)
        elif projectile.has("style"):
            # PR 7: boss bullets (bosses.json styles) and copycat shots.
            BossRender.draw_bullet(self, projectile, BossBrain.defaults(catalogue).get("styles", {}))
        else:
            draw_circle(point, 4.5, ENEMY_SHOT_RIM)
            draw_circle(point, 3.4, ENEMY_SHOT_BODY)
            draw_circle(point, 1.4, ENEMY_SHOT_CORE)


## PR 6: orbiting blades (Ceiling Fan Blades): small spinning crosses.
func _draw_orbitals() -> void:
    if combat == null or combat.get("orbitals") == null:
        return
    var spin: float = Accessibility.steady(float(Time.get_ticks_msec()) / 1000.0 * 12.0, 0.0)
    for blade in combat.orbitals:
        var at: Vector2 = blade
        draw_circle(at, 4.6, Color(BLADE_EDGE, 0.85))
        for k in range(2):
            var arm: Vector2 = Vector2.RIGHT.rotated(spin + PI * 0.5 * float(k)) * 4.2
            draw_line(at - arm, at + arm, BLADE_COLOR, 1.5)
        draw_circle(at, 1.2, Color.WHITE)


## PR 6: perk effects (Combat.perk_fx): blast rings, chain-lightning bolts,
## fire rings and reflect flashes, fading over their life.
func _draw_perk_fx() -> void:
    if combat == null or combat.get("perk_fx") == null:
        return
    var strength: float = 0.6 if combat.fx.reduced_flash else 1.0
    for entry in combat.perk_fx:
        var t: float = clampf(float(entry["age"]) / maxf(0.001, float(entry["life"])), 0.0, 1.0)
        var at: Vector2 = entry["pos"]
        var radius: float = float(entry.get("radius", 12.0))
        match String(entry["kind"]):
            "blast":
                draw_circle(at, radius * (0.4 + 0.6 * t), Color(PERK_BLAST, 0.35 * (1.0 - t) * strength))
                draw_arc(at, radius * (0.5 + 0.5 * t), 0.0, TAU, 24, Color(1.0, 0.9, 0.6, (1.0 - t) * strength), 1.5)
            "fire":
                draw_arc(at, radius * (0.6 + 0.4 * t), 0.0, TAU, 20, Color(PERK_FIRE, (1.0 - t) * strength), 2.0)
            "bolt":
                var to: Vector2 = entry["to"]
                var mid: Vector2 = (at + to) * 0.5 + (to - at).orthogonal().normalized() * 4.0 * (1.0 - t)
                var color := Color(BOLT_COLOR, (1.0 - t) * strength)
                draw_line(at, mid, color, 2.0)
                draw_line(mid, to, color, 2.0)
                draw_line(at, mid, Color(1, 1, 1, (1.0 - t) * strength), 1.0)
                draw_line(mid, to, Color(1, 1, 1, (1.0 - t) * strength), 1.0)
            "reflect":
                draw_arc(at, 4.0 + 6.0 * t, 0.0, TAU, 16, Color(1.0, 0.5, 0.85, (1.0 - t) * strength), 1.5)


## PR 3: hit sparks (short streaks) and spent casings (small brass bits).
func _draw_particles() -> void:
    if combat == null:
        return
    for particle in combat.fx.particles:
        var t: float = clampf(float(particle["age"]) / maxf(0.001, float(particle["life"])), 0.0, 1.0)
        var color: Color = particle["color"]
        var point: Vector2 = particle["pos"]
        if String(particle["kind"]) == "spark":
            color.a = 1.0 - t
            var tail: Vector2 = Vector2(particle["vel"]) * 0.035
            draw_line(point - tail, point, color, 1.0)
        else:
            color.a = 1.0 - t * t
            draw_rect(Rect2(point - Vector2(1.0, 0.5), Vector2(2.0, 1.0)), color)


## PR 3: muzzle flashes, a bright star at the barrel for MUZZLE_SECONDS
## (dimmed with reduced flash).
func _draw_muzzles() -> void:
    if combat == null:
        return
    var strength: float = 0.5 if combat.fx.reduced_flash else 1.0
    for flash in combat.fx.muzzles:
        var t: float = clampf(float(flash["age"]) / maxf(0.001, float(flash["life"])), 0.0, 1.0)
        var point: Vector2 = flash["pos"]
        var aim: Vector2 = flash["dir"]
        var glow := Color(1.0, 0.8, 0.35, 0.55 * (1.0 - t) * strength)
        draw_circle(point, 4.5 * (1.0 - 0.4 * t), glow)
        draw_line(point, point + aim * 7.0 * (1.0 - t), Color(1.0, 0.95, 0.75, (1.0 - t) * strength), 2.0)
        draw_circle(point, 1.8, Color(1, 1, 0.9, (1.0 - t) * strength))


## PR 3: low-HP vignette. At or below `feel.juice.low_hp_fraction` of max HP a
## red gradient frames the screen and pulses at `low_hp_pulse_hz` (steady
## with reduced flash). Screen space; drawn after the world.
func _draw_low_hp_vignette(viewport: Vector2) -> void:
    if combat == null or RunState.hp <= 0 or RunState.max_hp <= 0:
        return
    var juice: Dictionary = combat.feel.get("juice", {})
    var fraction: float = float(RunState.hp) / float(RunState.max_hp)
    var limit: float = float(juice.get("low_hp_fraction", 0.3))
    if fraction > limit:
        return
    var depth: float = 1.0 - fraction / maxf(0.001, limit)
    var pulse: float = 0.7
    if not combat.fx.reduced_flash:
        pulse = 0.55 + 0.45 * (0.5 + 0.5 * sin(combat.fx.time * TAU * float(juice.get("low_hp_pulse_hz", 1.4))))
    var alpha: float = (0.28 + 0.3 * depth) * pulse
    draw_vignette(Rect2(Vector2.ZERO, viewport), minf(viewport.x, viewport.y) * 0.16,
        Color(LOW_HP_COLOR, alpha))


## A gradient frame: `color` at the edges of `rect` fading to clear `width` px inside.
func draw_vignette(rect: Rect2, width: float, color: Color) -> void:
    var inner: Rect2 = rect.grow(-width)
    var clear := Color(color, 0.0)
    var outer_points := [rect.position, Vector2(rect.end.x, rect.position.y), rect.end,
        Vector2(rect.position.x, rect.end.y)]
    var inner_points := [inner.position, Vector2(inner.end.x, inner.position.y), inner.end,
        Vector2(inner.position.x, inner.end.y)]
    for i in range(4):
        var j: int = (i + 1) % 4
        draw_polygon(PackedVector2Array([outer_points[i], outer_points[j], inner_points[j],
            inner_points[i]]), PackedColorArray([color, color, clear, clear]))


## Sealed-door overlay (D-07): a red lock tint over both leaves and an iron
## bar across the opening, faded by door_lock.visual (doors animate open).
func _draw_door_lock(door_center: Vector2, rotation: float) -> void:
    if door_lock == null or float(door_lock.visual) <= 0.0:
        return
    var amount: float = float(door_lock.visual)
    var across: Vector2 = Vector2(TILE, 0).rotated(rotation)
    var inward: Vector2 = Vector2(0, TILE * 0.5).rotated(rotation)
    var half: Vector2 = Vector2(TILE, TILE * 0.5).rotated(rotation).abs()
    draw_rect(Rect2(door_center + inward * 0.5 - half, half * 2.0), Color(0.75, 0.08, 0.1, 0.38 * amount))
    draw_line(door_center + inward * 0.5 - across, door_center + inward * 0.5 + across,
        Color(0.2, 0.2, 0.24, amount), 3.0)
    draw_circle(door_center + inward * 0.5, 2.5, Color(1.0, 0.82, 0.35, amount))
