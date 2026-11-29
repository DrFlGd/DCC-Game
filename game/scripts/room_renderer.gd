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
## Art direction PR ("dungeon as a live broadcast", docs/art/STYLE_GUIDE.md):
## three passes. `_draw()` here is the ground (floor, decals, patches, the
## north wall's 3/4 face with its posters and the north door). Child layers
## draw after it: LightLayer multiplies the ground by the light map
## (assets/shaders/light_mul.gdshader, scripts/art/lighting.gd), GlowLayer
## adds emissive glows, and TopLayer (draw_top) holds everything standing or
## signalling: ground telegraphs, then the y-sorted pass (obstacles, props,
## enemies, the companion, the crawler, side walls, doors and the lifted
## south wall, so actors walk behind the south wall and in front of the
## north one), then shots, effects, bars, labels and numbers. Standing
## things are tinted on the CPU by Lighting.sample/actor_tint (enemies never
## below actor_min); telegraphs, shots and text stay unlit so they read.
## Actors play the generated v2 sheets (scripts/art/sprite_sheets.gd):
## idle, walk, wind-up, strike, hurt and death with timing from sheet.json;
## a killed enemy leaves a short death animation (`corpses`, cosmetic).
## Every `_c.draw_*` call targets the canvas of the pass being drawn.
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
const SpriteSheets = preload("res://scripts/art/sprite_sheets.gd")
const Lighting = preload("res://scripts/art/lighting.gd")
const IconAtlas = preload("res://scripts/art/icon_atlas.gd")
const LIGHT_SHADER = preload("res://assets/shaders/light_mul.gdshader")
const CRAWLER_SPRITE := "res://assets/characters/crawler/facing_8.png"
const DRONE_SPRITE := "res://assets/characters/camera_drone"
const ELITE_AURA = preload("res://assets/enemies/_elite/aura.png")
## 3/4 walls: the side and south walls' caps are drawn WALL_LIFT px higher in
## the y-sorted pass (their height), so actors pass behind the south wall.
const WALL_LIFT := 4.0
## Sort key of pieces that are always in front (south wall, its corners).
const FRONT := 100000.0
## The ground point of an actor sits this share of its render height below
## its position, so the body is centred where the hit circle is.
const FOOT := 0.28
## Side-wall sconces (rows) and north-wall poster rules.
const SCONCE_ROWS := [4, 13]
const POSTERS := ["poster_knuckle", "poster_encore", "poster_soda", "poster_ratings"]
const BANNERS := {"boss": "banner_on_air", "challenge": "banner_vote", "elite": "banner_live"}
## Seconds a corpse lingers after its death animation, fading out.
const CORPSE_FADE := 0.35


## One drawing pass after the ground: "light" (multiply), "glow" (add) or
## "top" (normal). It calls back into the renderer while it draws.
class Layer extends Node2D:
    var renderer
    var pass_name := ""

    func _draw() -> void:
        if renderer != null:
            renderer.draw_pass(self, pass_name)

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
## Royal cat magic missiles: smaller than enemy shots, no dark rim, a violet
## streak, a pink glow and a pale core, so they never read as incoming fire.
const MISSILE_TRAIL := Color(0.48, 0.16, 0.55, 0.75)
const MISSILE_GLOW := Color(1.0, 0.53, 0.78, 0.6)
const MISSILE_CORE := Color("#f6f2ea")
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
## The canvas the current pass draws on (self, or a Layer).
var _c: CanvasItem = self
## Art direction PR: lights, the pass layers and per-actor animation state.
var lighting = Lighting.new()
## Cached static floor (drawn behind this node; see _sync_floor_layer).
var floor_layer: Layer
var _floor_signature := 0
var light_layer: Layer
## The world-resolution light map (LIGHT_SHADER on a quad) and its material.
var light_viewport: SubViewport
var light_material: ShaderMaterial
var glow_layer: Layer
var top_layer: Layer
## instance id / "player" -> {anim, t, pos, hp, facing, definition, phase}.
var anims: Dictionary = {}
## Death animations still playing: [{sheet, pos, facing, t, phase, tint}].
var corpses: Array = []
## Camera drones hovering near the crawler (world px).
var drones: Array = []
var _frame_shake := Vector2.ZERO
var _base_offset := Vector2.ZERO
var _anim_room := -1
var _anim_time := 0.0
var _feature_cache: Dictionary = {}
var _items_atlas: Dictionary = {}
var _decor_atlas: Dictionary = {}


func setup(player_node, combat_node, collapse_rules, enemy_catalogue: Dictionary) -> void:
    texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
    player = player_node
    combat = combat_node
    rules = collapse_rules
    catalogue = enemy_catalogue
    _ensure_layers()


func _ready() -> void:
    _ensure_layers()


## Creates the light, glow and top layers (children draw after the ground).
func _ensure_layers() -> void:
    if top_layer != null:
        return
    # The static floor (background, tiles, overlays, dressing) is cached on its
    # own layer behind this node and redrawn only when the room changes; the
    # shake moves the layer instead (web performance: about 3 ms a frame).
    floor_layer = _make_layer("FloorLayer", "floor")
    floor_layer.show_behind_parent = true
    light_layer = _make_layer("LightLayer", "light")
    var multiply := CanvasItemMaterial.new()
    multiply.blend_mode = CanvasItemMaterial.BLEND_MODE_MUL
    light_layer.material = multiply
    # The light map renders at world resolution (walls included) in its own
    # viewport; LightLayer stretches it over the room.
    light_viewport = SubViewport.new()
    light_viewport.name = "LightMap"
    light_viewport.size = Vector2i(int(ROOM.size.x + TILE * 2.0), int(ROOM.size.y + TILE * 2.0))
    light_viewport.disable_3d = true
    light_viewport.transparent_bg = false
    light_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    var quad := ColorRect.new()
    quad.size = Vector2(light_viewport.size)
    var mat := ShaderMaterial.new()
    mat.shader = LIGHT_SHADER
    quad.material = mat
    light_viewport.add_child(quad)
    light_material = mat
    add_child(light_viewport)
    glow_layer = _make_layer("GlowLayer", "glow")
    var add := CanvasItemMaterial.new()
    add.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
    glow_layer.material = add
    top_layer = _make_layer("TopLayer", "top")
    _items_atlas = IconAtlas.load_atlas(IconAtlas.ITEMS)
    _decor_atlas = IconAtlas.load_atlas(IconAtlas.DECOR)


## Redraws the cached floor layer when what it shows changed, and moves it
## with this frame's shake.
func _sync_floor_layer() -> void:
    if floor_layer == null or RunState.floor.is_empty():
        return
    floor_layer.position = _frame_shake * float(layout.get("scale", 1.0))
    var room: Dictionary = RunState.floor["rooms"][RunState.current_room_id]
    var signature: int = [RunState.current_room_id, RunState.floor_seed(), String(room.get("biome", "")),
        lighting.enabled(), layout.get("offset", Vector2.ZERO), layout.get("scale", 1.0),
        RunState.current_room().get("blocked", {}).size(), layout.get("viewport", Layout.CANVAS)].hash()
    if signature != _floor_signature:
        _floor_signature = signature
        floor_layer.queue_redraw()


func _make_layer(layer_name: String, pass_name: String) -> Layer:
    var layer := Layer.new()
    layer.name = layer_name
    layer.renderer = self
    layer.pass_name = pass_name
    layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
    add_child(layer)
    return layer


## Per frame: animation clocks, drones, the light list and the shake offset
## shared by every pass; then every pass redraws.
func _process(delta: float) -> void:
    if RunState.floor.is_empty() or player == null or combat == null:
        return
    var step: float = delta
    if combat.fx != null and combat.fx.hitstop > 0.0:
        step = 0.0
    elif combat.fx != null and combat.fx.slowmo_left > 0.0:
        step *= combat.fx.slowmo_scale
    advance_art(step)
    queue_redraw()
    _sync_floor_layer()
    for layer in [light_layer, glow_layer, top_layer]:
        if layer != null:
            layer.queue_redraw()


## Advances the cosmetic state by `step` seconds (tests call it directly).
func advance_art(step: float) -> void:
    _anim_time += step
    sync_lighting_settings()
    if RunState.current_room_id != _anim_room:
        anims.clear()
        corpses.clear()
        drones.clear()
        _anim_room = RunState.current_room_id
    _update_anims(step)
    _update_drones(step)
    _frame_shake = grace_shake() + feel_shake()
    build_lights()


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
    _c = self
    if floor_layer == null:
        var viewport: Vector2 = Vector2(layout.get("viewport", Layout.CANVAS))
        _c.draw_rect(Rect2(Vector2.ZERO, viewport), BACKGROUND)
    if RunState.floor.is_empty() or player == null:
        return
    _sync_floor_layer()
    _begin_world()
    _draw_room()
    _end_world()


## A pass layer's draw: the light map, the glows or the top pass.
func draw_pass(canvas: CanvasItem, pass_name: String) -> void:
    if pass_name == "floor" and (RunState.floor.is_empty() or player == null):
        canvas.draw_rect(Rect2(Vector2.ZERO, Vector2(layout.get("viewport", Layout.CANVAS))).grow(8.0), BACKGROUND)
        return
    if RunState.floor.is_empty() or player == null or combat == null:
        return
    _c = canvas
    match pass_name:
        "floor":
            var viewport: Vector2 = Vector2(layout.get("viewport", Layout.CANVAS))
            _c.draw_rect(Rect2(Vector2.ZERO, viewport).grow(8.0), BACKGROUND)
            var shake: Vector2 = _frame_shake
            _frame_shake = Vector2.ZERO
            _begin_world()
            _draw_floor_static()
            _end_world()
            _frame_shake = shake
        "light":
            _draw_light_map()
        "glow":
            if lighting.enabled():
                _begin_world()
                _draw_glows()
                _end_world()
        "top":
            _begin_world()
            _draw_actors()
            _end_world()
            _draw_low_hp_vignette(Vector2(layout.get("viewport", Layout.CANVAS)))
    _c = self


## Applies this frame's shake (grace + hit feedback) and the world transform.
func _begin_world() -> void:
    _base_offset = layout.get("offset", Vector2.ZERO)
    var scale: float = float(layout.get("scale", 1.0))
    layout["offset"] = _base_offset + _frame_shake * scale
    _c.draw_set_transform(layout["offset"], 0.0, Vector2.ONE * scale)


func _end_world() -> void:
    _c.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
    layout["offset"] = _base_offset


## The ground pass: floor, ambient overlays (lighting off only), dressing,
## patches, floor devices and plates, the north wall (3/4 face, posters, the
## north door) and the unlifted side and south walls whose outer edge shows
## under the lifted caps. Standing things are in draw_top's sorted pass.
func _draw_room() -> void:
    var room: Dictionary = RunState.floor["rooms"][RunState.current_room_id]
    var kind: String = String(room["kind"])
    var biome: String = String(room.get("biome", Biomes.default_id()))
    use_biome(biome)
    var state: Dictionary = RunState.current_room()
    var floor_seed: int = RunState.floor_seed()
    var room_id: int = int(room["id"])
    if floor_layer == null:
        _draw_floor_static()
    _draw_patches(state.get("patches", []))
    _draw_gauntlet(state.get("gauntlet", {}), false)
    _draw_plates()
    if kind == "exit":
        _piece("stairs_down", MID, Vector2(32, 32))
    var links: Dictionary = room["neighbors"]
    _draw_walls(links)
    _draw_posters(links, kind, floor_seed, room_id)
    if links.has("N"):
        _draw_door("N", int(links["N"]))


## The part of the ground that only changes with the room (cached on
## floor_layer): floor tiles, the lighting-off ambient overlay, the room-kind
## tint and the dressing.
func _draw_floor_static() -> void:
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
            _piece(floor_slot(cell, floor_seed, room_id, dressing), tile_center, Vector2(TILE, TILE),
                0.0, Color.WHITE, ((x * 73856093) ^ (y * 19349663)) >> 3)
    var ambient: Color = Biomes.ambient(biome)
    if ambient.a > 0.0 and not lighting.enabled():
        _c.draw_rect(ROOM, ambient)
    var tint := Color.TRANSPARENT
    if kind == "boss":
        tint = Color(0.3, 0.05, 0.09, 0.16)
    elif kind == "guild_hall":
        tint = Color(0.04, 0.30, 0.22, 0.14)
    elif kind == "exit":
        tint = Color(0.35, 0.24, 0.06, 0.14)
    if tint.a > 0.0:
        _c.draw_rect(ROOM, tint)
    _draw_dressing(blocked, floor_seed, room_id, dressing, biome)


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
        if slot == "feature_b" and float(light["alpha"]) > 0.0 and not lighting.enabled():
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
    _c.draw_circle(center, radius, Color(color, alpha * 0.5))
    _c.draw_circle(center, radius * 0.55, Color(color, alpha))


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


## Trap and drain plates (floor level, ground pass).
func _draw_plates() -> void:
    var state: Dictionary = RunState.current_room()
    for plate in state.get("plates", []):
        var center: Vector2 = Contents.cell_center(plate["cell"])
        var drain: bool = String(plate["kind"]) == "drain"
        var color := Color("#c46bff") if drain else Color("#bfbfbf")
        if not bool(plate["armed"]):
            color = Color(color, 0.35)
        _c.draw_rect(Rect2(center - Vector2(6, 6), Vector2(12, 12)), Color(color, 0.25))
        _c.draw_rect(Rect2(center - Vector2(6, 6), Vector2(12, 12)), color, false, 1.0)
        if drain and bool(plate["armed"]):
            _text("-1", center + Vector2(-5, -8), 9, Color("#e7b6ff"))


## One interactable (chest, shrine, the guild rest station and sign, the
## challenge altar), drawn in the y-sorted pass.
func _draw_feature(feature: Dictionary) -> void:
    var center: Vector2 = feature["pos"]
    var used: bool = bool(feature.get("used", false))
    var tint := Color(1, 1, 1, 0.45) if used else Color.WHITE
    match String(feature["kind"]):
        "chest":
            _piece("chest", center, Vector2(TILE, TILE), 0.0, tint * _lit(center + Vector2(0, 6), "prop"))
        "shrine":
            _c.draw_circle(center, 7.0, Color("#8fb8ff", 0.35 if used else 0.9))
            _c.draw_arc(center, 9.0, 0.0, TAU, 20, Color("#dfe9ff", tint.a), 1.0)
        "rest":
            _c.draw_rect(Rect2(center - Vector2(7, 4), Vector2(14, 8)), Color("#6e9e8a", tint.a))
            _c.draw_rect(Rect2(center - Vector2(7, 4), Vector2(4, 8)), Color("#e8f2ea", tint.a))
        "altar":
            _draw_altar(center, used)
        "shop_sign", "shop":
            _c.draw_rect(Rect2(center - Vector2(6, 7), Vector2(12, 8)), Color("#a77b4f"))
            _c.draw_line(center + Vector2(0, 1), center + Vector2(0, 7), Color("#6b4a2b"), 2.0)
        _:
            _c.draw_circle(center, 5.0, Color("#fff1a7", tint.a))


## The wall ring by slot (art direction PR: 3/4 walls). Ground pass: the
## north wall's face (`wall_face`, `wall_face_lit` at the torch columns) on
## row -1 with the north corners, a soft shadow at its foot, the side walls
## and the south wall at their footprint, and thresholds in door gaps. The
## y-sorted pass then draws the side and south caps again WALL_LIFT px higher
## (`wall_pieces`), in front of whatever stands south of them.
func _draw_walls(links: Dictionary) -> void:
    for x in range(COLUMNS):
        var px: float = (float(x) + 0.5) * TILE
        var gap: bool = Layout.DOOR_COLUMNS.has(x)
        if links.has("N") and gap:
            _piece("threshold", Vector2(px, -TILE * 0.5), Vector2(TILE, TILE))
        else:
            _piece("wall_face_lit" if LIT_COLUMNS.has(x) else "wall_face", Vector2(px, -TILE * 0.5),
                Vector2(TILE, TILE))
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
    # Contact shadow on the floor at the north wall's foot (sells its height).
    for k in range(4):
        _c.draw_rect(Rect2(0, float(k), ROOM.size.x, 1.0), Color(0.02, 0.01, 0.05, 0.42 - 0.1 * float(k)))
    for k in range(2):
        _c.draw_rect(Rect2(float(k), 0, 1.0, ROOM.size.y), Color(0.02, 0.01, 0.05, 0.25 - 0.1 * float(k)))
        _c.draw_rect(Rect2(ROOM.end.x - 1.0 - float(k), 0, 1.0, ROOM.size.y), Color(0.02, 0.01, 0.05, 0.25 - 0.1 * float(k)))


## The lifted wall caps of the y-sorted pass: [{key, slot, center, rotation,
## door}] (world px; key = the piece's base y, FRONT for the south wall).
## Pure: tests read it to check the 3/4 draw order.
static func wall_pieces(links: Dictionary) -> Array:
    var pieces: Array = []
    for y in range(ROWS):
        var py: float = (float(y) + 0.5) * TILE - WALL_LIFT
        var key: float = float(y + 1) * TILE
        var gap: bool = Layout.DOOR_ROWS.has(y)
        if not (links.has("W") and gap):
            pieces.append({"key": key, "slot": "wall_edge_w", "center": Vector2(-TILE * 0.5, py), "rotation": 0.0})
        if not (links.has("E") and gap):
            pieces.append({"key": key, "slot": "wall_edge_e", "center": Vector2(ROOM.end.x + TILE * 0.5, py),
                "rotation": 0.0})
    for x in range(COLUMNS):
        if links.has("S") and Layout.DOOR_COLUMNS.has(x):
            continue
        pieces.append({"key": FRONT, "slot": "wall_south",
            "center": Vector2((float(x) + 0.5) * TILE, ROOM.end.y + TILE * 0.5 - WALL_LIFT), "rotation": 0.0})
    pieces.append({"key": FRONT, "slot": "corner_out_sw", "center": Vector2(-8, ROOM.end.y + 8 - WALL_LIFT),
        "rotation": 0.0})
    pieces.append({"key": FRONT, "slot": "corner_out_se", "center": ROOM.end + Vector2(8, 8 - WALL_LIFT),
        "rotation": 0.0})
    for direction in ["W", "E", "S"]:
        if links.has(direction):
            var key: float = FRONT if direction == "S" else float(Layout.DOOR_ROWS[1] + 1) * TILE
            pieces.append({"key": key, "slot": "door", "door": direction, "center": Layout.DOOR_CENTERS[direction],
                "rotation": 0.0})
    return pieces


## Sponsor posters and a show banner on the north wall face (original fake
## sponsors, assets/broadcast/decor.json), placed per room by cell hash.
func _draw_posters(links: Dictionary, kind: String, floor_seed: int, room_id: int) -> void:
    if _decor_atlas.is_empty():
        return
    var decor: Dictionary = _decor_atlas.get("decor", {})
    var taken: Dictionary = {}
    for x in LIT_COLUMNS:
        taken[x] = true
    for x in Layout.DOOR_COLUMNS:
        taken[x] = true
        taken[x - 1] = true
        taken[x + 1] = true
    if BANNERS.has(kind) and decor.has(BANNERS[kind]):
        var bx: int = 10 if links.has("N") else 16
        _decor_piece(decor[BANNERS[kind]], Vector2(float(bx) * TILE, -TILE * 0.5 + 1.0))
        taken[bx - 1] = true
        taken[bx] = true
    var placed := 0
    for k in range(6):
        if placed >= 2:
            break
        var x: int = 2 + Biomes.cell_hash(floor_seed, room_id, Vector2i(k, -1), 21) % (COLUMNS - 4)
        if taken.has(x) or taken.has(x - 1) or taken.has(x + 1):
            continue
        var name: String = POSTERS[Biomes.cell_hash(floor_seed, room_id, Vector2i(k, -1), 23) % POSTERS.size()]
        if decor.has(name):
            _decor_piece(decor[name], Vector2((float(x) + 0.5) * TILE, -TILE * 0.5 + 2.0))
            taken[x] = true
            placed += 1


func _decor_piece(entry: Dictionary, center: Vector2) -> void:
    var region: Rect2 = entry["region"]
    var size: Vector2 = region.size * Vector2(1.0, 0.75)
    _c.draw_texture_rect_region(entry["texture"], Rect2(center - size * 0.5, size), region)


## Door leaf slot: door_locked while DoorLock seals the room, door_open toward
## rooms already visited, door_closed otherwise.
func door_slot(next_id: int) -> String:
    if door_lock != null and float(door_lock.visual) > 0.5:
        return "door_locked"
    return "door_open" if RunState.visited.has(next_id) else "door_closed"


## Door leaves of `direction`. The north door is drawn in the ground pass as
## part of the wall face; the others come from the y-sorted pass, lifted like
## their walls and tinted by the light there.
func _draw_door(direction: String, next_id: int, lift: float = 0.0, light: Color = Color.WHITE) -> void:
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
    var door_center: Vector2 = Layout.DOOR_CENTERS.get(direction, MID)
    var rotation: float = {"N": 0.0, "S": PI, "W": -PI * 0.5, "E": PI * 0.5}.get(direction, 0.0)
    if direction == "N":
        door_center = Vector2(MID.x, -TILE * 0.5)
    else:
        door_center = door_center + Vector2(0, -lift)
        if direction == "S":
            door_center.y += TILE * 0.5
        elif direction == "W":
            door_center.x -= TILE * 0.5
        else:
            door_center.x += TILE * 0.5
    # Two 16px leaf sprites visually fill each 32px linked-door opening.
    var door_offset := Vector2(TILE * 0.5, 0).rotated(rotation)
    var leaf: String = door_slot(next_id)
    _piece(leaf, door_center - door_offset, Vector2(TILE, TILE), rotation, color * light)
    _piece(leaf, door_center + door_offset, Vector2(TILE, TILE), rotation, color * light)
    _draw_door_lock(Layout.DOOR_CENTERS.get(direction, MID) + Vector2(0, -lift), rotation)


## PR 5: what each door's room gives back ("+8s", "II", "1/2"), top pass.
func _draw_door_labels(links: Dictionary) -> void:
    for direction in DIRECTIONS:
        if not links.has(direction):
            continue
        var next_id: int = int(links[direction])
        var kind: String = String(RunState.floor["rooms"][next_id]["kind"])
        var label: String = door_preview(rules, kind, next_id)
        if label == "":
            continue
        var label_pos: Vector2 = {"N": Vector2(MID.x - 16, 30), "S": Vector2(MID.x - 16, ROOM.end.y - 19),
            "W": Vector2(16, MID.y + 6), "E": Vector2(ROOM.end.x - 40, MID.y + 6)}[direction]
        # Per-room clock mode: a "-10s" cost (coral) leads the label.
        var tint: Color = Color("#9be7a1") if label.begins_with("+") else (
            Color("#ff9d8f") if label.begins_with("-") else Color("#9fd3ff"))
        if label.length() > 5 and direction == "E":
            label_pos.x -= 6.0 * float(label.length() - 5)
        _text_outlined(label, label_pos, 11, tint)


## Room-kind label centred two tiles below the north wall (top pass).
func _draw_room_label(kind: String) -> void:
    if kind == "boss":
        # PR 7: while the boss lives, its HUD bar names the room instead.
        if RunState.boss_defeated:
            _label_centered("BOSS", ROOM_LABEL_Y, Color("#ffb4b7"))
    elif kind == "guild_hall":
        _label_centered("GUILD", ROOM_LABEL_Y, Color("#b4f9d8"))
    elif kind == "exit":
        _label_centered("EXIT", ROOM_LABEL_Y, Color("#ffdc91"))
    elif ROOM_LABELS.has(kind):
        _label_centered(String(ROOM_LABELS[kind][0]), ROOM_LABEL_Y, ROOM_LABELS[kind][1])


## Obstacles block movement and shots, so each sits on a dark footprint of its
## cell; barrels (pillar) keep full colour, skull piles (rubble) are muted.
## Art direction PR: the footprint is drawn under, the piece in the y-sorted
## pass, tinted by the light at its foot.
func _draw_obstacle(prop: Dictionary) -> void:
    var cell: Vector2i = prop["cell"]
    var center: Vector2 = Contents.cell_center(cell)
    var pillar: bool = prop["kind"] == "pillar"
    var light: Color = _lit(center + Vector2(0, 6), "prop")
    _piece("obstacle_pillar" if pillar else "obstacle_rubble", center + Vector2(0, -2),
        Vector2(TILE, TILE), 0.0, (Color.WHITE if pillar else RUBBLE_TINT) * light)


## The top pass: ground telegraphs and loot, then the y-sorted pass, then
## shots, effects, bars and text (unlit, so they always read).
func _draw_actors() -> void:
    var now: float = float(Time.get_ticks_msec()) / 1000.0
    var room: Dictionary = RunState.floor["rooms"][RunState.current_room_id]
    var state: Dictionary = RunState.current_room()
    var links: Dictionary = room["neighbors"]
    # 1. On the ground: telegraphs, footprints, shadows, corpses, loot.
    for prop in state.get("props", []):
        var center: Vector2 = Contents.cell_center(prop["cell"])
        _c.draw_rect(Rect2(center - Vector2(7, 4), Vector2(14, 11)), FOOTPRINT)
    for prop in state.get("destructibles", []):
        if int(prop.get("hp", 0)) > 0:
            _c.draw_rect(Rect2(Vector2(prop["pos"]) - Vector2(7, 3), Vector2(14, 10)), FOOTPRINT)
    # PR 7: boss hazards have their own shapes (debris, spotlights, pyro).
    for entry in combat.hazards:
        if bool(entry.get("boss_hazard", false)):
            BossRender.draw_hazard(_c, entry, now, ThemeDB.fallback_font)
        else:
            Hazards.draw_telegraph(_c, entry, ThemeDB.fallback_font)
    if combat.bosses != null:
        BossRender.draw_shockwaves(_c, combat.bosses.shockwaves, BossRender.primitive_color(catalogue, "slam"))
    _draw_fuses(state.get("destructibles", []))
    _draw_spawn_sigils()
    _draw_drop_shadows()
    _draw_corpses()
    for foe in state.get("enemies", []):
        _draw_enemy_under(foe)
    _draw_actor_shadow(player.world_position + Vector2(0, 24.0 * FOOT), 6.0)
    _draw_player_ring(player.world_position + Vector2(0, 24.0 * FOOT))
    _draw_pickups()
    # 2. The y-sorted pass (3/4 depth): standing things by their base y.
    var sorted: Array = []
    for prop in state.get("props", []):
        sorted.append([Contents.cell_center(prop["cell"]).y + 7.0, _draw_obstacle.bind(prop)])
    for prop in state.get("destructibles", []):
        if int(prop.get("hp", 0)) > 0:
            sorted.append([Vector2(prop["pos"]).y + 6.0, _draw_destructible.bind(prop)])
    for feature in state.get("interactables", []):
        sorted.append([Vector2(feature["pos"]).y + 6.0, _draw_feature.bind(feature)])
    for foe in state.get("enemies", []):
        sorted.append([_ground_of(foe).y, _draw_enemy_body.bind(foe)])
    if combat.get("companion") != null and combat.companion.is_spawned():
        var companion_y: float = combat.companion.sort_y() if combat.companion.has_method("sort_y") \
            else combat.companion.position().y + 4.0
        sorted.append([companion_y, _draw_companion])
    sorted.append([player.world_position.y + 24.0 * FOOT, _draw_crawler])
    for piece in wall_pieces(links):
        sorted.append([float(piece["key"]), _draw_wall_piece.bind(piece, links)])
    _draw_gauntlet(state.get("gauntlet", {}), true)
    sorted.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
    for entry in sorted:
        entry[1].call()
    _draw_secret_wall(state.get("secret_wall", {}))
    # 3. In the air: shots, effects, drones, bars and text.
    var at: Vector2 = player.world_position
    _c.draw_line(at, at + player.aim_direction * 13.0, Color("#f9dc92"), 1.0)
    _draw_blasts()
    _draw_particles()
    _draw_orbitals()
    _draw_projectiles()
    _draw_perk_fx()
    _draw_muzzles()
    # Wave 2B: the swing outline is the weapon's hit shape (arc / thrust / spin).
    if player.melee_flash > 0.0:
        _draw_swing(combat.last_swing)
    _draw_item_overlay()
    if player.invulnerability > 0.0:
        _c.draw_arc(at, 12.0, 0.0, TAU, 24, Color(1, 1, 1, 0.42), 1.0)
    _draw_falling_crates()
    _draw_drones()
    for foe in state.get("enemies", []):
        _draw_enemy_over(foe)
    _draw_room_label(String(room["kind"]))
    _draw_door_labels(links)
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
        _c.draw_circle(at, radius + 2.0, Color(0.0, 0.0, 0.0, 0.25 + 0.25 * ratio))
        _c.draw_circle(at, radius * (0.35 + 0.65 * ratio), Color(glow, 0.22 + 0.25 * ratio))
        _c.draw_arc(at, radius, 0.0, TAU, 28, Color(glow, 0.9), 1.5)
        var spin: float = Accessibility.steady(t * 3.0, 0.0)
        for i in range(4):
            var angle: float = spin + TAU * float(i) / 4.0
            var tip: Vector2 = at + Vector2.RIGHT.rotated(angle) * (radius + 3.0)
            _c.draw_line(tip, at + Vector2.RIGHT.rotated(angle) * (radius - 3.0), Color(glow, 0.95), 1.5)
        _c.draw_arc(at, radius + 3.0, -PI * 0.5, -PI * 0.5 + TAU * ratio, 28, Color(1, 1, 1, 0.85), 1.0)
        var definition: Dictionary = catalogue["enemies"].get(String(foe["definition"]), {})
        var sheet: Dictionary = _sheet(String(definition.get("sprite", "")))
        var fade := Color(1, 1, 1, clampf((ratio - 0.35) * 1.4, 0.0, 0.7))
        if not sheet["v2"].is_empty() and ratio > 0.35:
            SpriteSheets.draw(_c, sheet["v2"], at + Vector2(0, Vector2(sheet["render"]).y * FOOT), 2, "idle", 0.0, fade)
        elif sheet["texture"] != null and ratio > 0.35:
            _draw_actor_sprite(sheet["texture"], at, sheet["render"], 4, fade, "")


## Sprite id -> {texture (legacy strip), render, v2 (SpriteSheets.info or {})}.
func _sheet(sprite: String) -> Dictionary:
    if not _sheets.has(sprite):
        var info: Dictionary = Enemies.sheet_info(catalogue, sprite)
        var path: String = String(info["path"])
        _sheets[sprite] = {"texture": load(path) as Texture2D if ResourceLoader.exists(path) else null,
            "render": info["render"], "v2": SpriteSheets.info(path)}
    return _sheets[sprite]


## The ground point of an enemy (its shadow and sprite pivot).
func _ground_of(foe: Dictionary) -> Vector2:
    var definition: Dictionary = catalogue.get("enemies", {}).get(String(foe.get("definition", "")), {})
    var render: Vector2 = _sheet(String(definition.get("sprite", "")))["render"]
    return Vector2(foe["pos"]) + Vector2(0.0, render.y * FOOT)


## A soft contact shadow under an actor's feet.
func _draw_actor_shadow(ground: Vector2, half_width: float) -> void:
    var points := PackedVector2Array()
    for k in range(12):
        var a: float = TAU * float(k) / 12.0
        points.append(ground + Vector2(cos(a) * half_width, sin(a) * half_width * 0.42))
    _c.draw_colored_polygon(points, Color(0.02, 0.01, 0.05, 0.38))


## The crawler's floor ring: a thin mint ellipse at its feet, so the player
## reads at a glance on every biome floor (STYLE_GUIDE §7).
func _draw_player_ring(ground: Vector2) -> void:
    var points := PackedVector2Array()
    for k in range(17):
        var a: float = TAU * float(k) / 16.0
        points.append(ground + Vector2(cos(a) * 8.0, sin(a) * 3.4))
    _c.draw_polyline(points, Color(0.44, 0.88, 0.75, 0.55), 1.0)


## Under an enemy: its shadow, elite aura, boss telegraphs and its wind-up
## telegraph (drawn before the sorted pass, unlit).
func _draw_enemy_under(foe: Dictionary) -> void:
    var definition: Dictionary = catalogue["enemies"][foe["definition"]]
    var sheet: Dictionary = _sheet(String(definition["sprite"]))
    var sprite_size: Vector2 = sheet["render"]
    var ground: Vector2 = _ground_of(foe)
    var now: float = float(Time.get_ticks_msec()) / 1000.0
    _draw_actor_shadow(ground, maxf(5.0, sprite_size.x * 0.36))
    if String(foe.get("tint", "")) != "":
        BossRender.draw_elite_under(_c, foe, sprite_size, now)
        var frame: int = int(Accessibility.steady(now * 8.0, 0.0)) % 4
        var tint := Color(String(foe["tint"]))
        _c.draw_texture_rect_region(ELITE_AURA, Rect2(ground - Vector2(16, 8), Vector2(32, 16)),
            Rect2(frame * 32, 0, 32, 16), Color(tint, 0.9))
    if Enemies.is_scripted(definition):
        BossRender.draw_telegraphs(_c, foe, catalogue, BossBrain.script_for(catalogue, definition))
        return
    var state: String = String(foe.get("state", "idle"))
    if state == "winding_up" or state == "dashing":
        var attack: Dictionary = Enemies.attack_by_id(definition, String(foe.get("attack", "")))
        var cue: Color = Accessibility.telegraph_color(String(attack.get("type", "melee")), TELEGRAPH_COLORS)
        _draw_telegraph(foe, attack, cue)


## The enemy itself (y-sorted pass): its animated v2 sheet, tinted by the
## light (never below actor_min), its elite tint, wind-up cue and hit flash.
func _draw_enemy_body(foe: Dictionary) -> void:
    var definition: Dictionary = catalogue["enemies"][foe["definition"]]
    var sheet: Dictionary = _sheet(String(definition["sprite"]))
    var sprite_size: Vector2 = sheet["render"]
    var point: Vector2 = foe["pos"]
    var ground: Vector2 = _ground_of(foe)
    var state: String = String(foe.get("state", "idle"))
    var attack: Dictionary = Enemies.attack_by_id(definition, String(foe.get("attack", "")))
    var modulation := Color.WHITE
    var now: float = float(Time.get_ticks_msec()) / 1000.0
    var scripted: bool = Enemies.is_scripted(definition)
    if String(foe.get("tint", "")) != "":
        modulation = Color.WHITE.lerp(Color(String(foe["tint"])), 0.25)
    if scripted:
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
            0.25 + 0.12 * sin(float(foe.get("state_time", 0.0)) * 18.0), 0.3)
        modulation = modulation.lerp(cue, pulse)
    var light: Color = _lit(ground, "enemy")
    modulation = Color(modulation.r * light.r, modulation.g * light.g, modulation.b * light.b, modulation.a)
    if float(foe.get("dormant", 0.0)) > 0.0:
        modulation.a = 0.55
    var key: String = String(foe.get("instance_id", ""))
    modulation = _flash_modulation(key, modulation)
    if float(foe.get("invulnerable", 0.0)) > 0.0:
        _c.draw_arc(point, sprite_size.x * 0.5 + 3.0, 0.0, TAU, 28, Color(1, 1, 1, 0.6), 1.0)
    if scripted:
        BossRender.draw_boss_state(_c, foe, sprite_size, now)
    var v2: Dictionary = sheet.get("v2", {})
    if not v2.is_empty():
        var st: Dictionary = anims.get(key, {})
        var squash: Vector2 = combat.fx.squash_scale(key) if combat != null and key != "" else Vector2.ONE
        SpriteSheets.draw(_c, v2, ground, int(foe["facing"]), String(st.get("anim", "idle")),
            float(st.get("t", 0.0)), modulation, int(foe.get("phase", 0)) + 1, squash)
    elif sheet["texture"] != null:
        _draw_actor_sprite(sheet["texture"], point, sprite_size, int(foe["facing"]), modulation, key)
    else:
        _c.draw_circle(point, float(foe["radius"]) + 1.0, OUTLINE)
        _c.draw_circle(point, float(foe["radius"]), modulation)


## Over an enemy (top pass): elite icons and rally links, the stun star, the
## HP bar and its shield.
func _draw_enemy_over(foe: Dictionary) -> void:
    var definition: Dictionary = catalogue["enemies"][foe["definition"]]
    var sheet: Dictionary = _sheet(String(definition["sprite"]))
    var sprite_size: Vector2 = sheet["render"]
    var point: Vector2 = foe["pos"]
    if String(foe.get("tint", "")) != "":
        var links: Array = []
        for other in RunState.current_room().get("enemies", []):
            if Array(foe.get("rally_links", [])).has(String(other.get("instance_id", ""))):
                links.append(other["pos"])
        BossRender.draw_elite_over(_c, foe, sprite_size, links)
    if Enemies.is_scripted(definition):
        # The HUD's boss bar carries the HP of bosses and mini-bosses.
        return
    var top: float = _sprite_top(foe, sheet)
    if String(foe.get("state", "idle")) == "stunned":
        _text("*", Vector2(point.x - 3, top - 4), 12, Color("#ffe78b"))
    var bar_top: float = top - 4.0
    var hp_ratio: float = clampf(float(foe["hp"]) / float(foe["max_hp"]), 0.0, 1.0)
    _c.draw_rect(Rect2(point.x - 10, bar_top, 20, 3), Color("#0e0c15"))
    _c.draw_rect(Rect2(point.x - 9, bar_top + 1, 18 * hp_ratio, 1), Color("#8fcf4a"))
    var pool: int = int(foe.get("shield", 0)) + int(foe.get("ward", 0))
    if pool > 0:
        _c.draw_rect(Rect2(point.x - 10, bar_top - 3, minf(20.0, 3.0 * float(pool)), 2),
            Color("#8fc4ff"))


## The top of an enemy's drawn body (world y), for bars and markers.
func _sprite_top(foe: Dictionary, sheet: Dictionary) -> float:
    var v2: Dictionary = sheet.get("v2", {})
    if v2.is_empty():
        return Vector2(foe["pos"]).y - Vector2(sheet["render"]).y * 0.5 - 2.0
    var body: Array = v2.get("body", [0, 0, 0, 0])
    return _ground_of(foe).y - (Vector2(v2["pivot"]).y - float(body[1])) - 1.0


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
                _c.draw_colored_polygon(fan, faint)
            _c.draw_arc(point, reach, aim.angle() - half, aim.angle() + half, 14, cue, 1.5)
        "line":
            _c.draw_line(point, point + aim * float(attack.get("range", 120.0)), Color(cue, 0.8), 1.0)
        "dash":
            var lane: float = float(attack.get("dash_distance", 64.0)) if String(foe["state"]) != "dashing" \
                else float(foe.get("dash_left", 0.0))
            var side: Vector2 = aim.orthogonal() * float(foe["radius"])
            var far: Vector2 = point + aim * lane
            _c.draw_colored_polygon(PackedVector2Array([point + side, far + side, far - side,
                point - side]), faint)
            _c.draw_polyline(PackedVector2Array([point + side, far + side, far - side, point - side,
                point + side]), cue, 1.0)
        "circle":
            var center: Vector2 = foe.get("target_point", point)
            var radius: float = float(attack.get("aoe_radius", 24.0))
            _c.draw_circle(center, radius * progress, faint)
            _c.draw_arc(center, radius, 0.0, TAU, 32, cue, 1.5)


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
        _c.draw_line(segment[0], segment[1], dark, 2.5)
        _c.draw_line(segment[0], segment[1], Color(cue, 0.55 + 0.4 * progress), 1.0)
    var letter: String = String(TELEGRAPH_LETTERS.get(String(attack.get("type", "melee")), "!"))
    var at: Vector2 = point + Vector2(-3.5, -16.0)
    _c.draw_string_outline(ThemeDB.fallback_font, at, letter, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, 3, dark)
    _c.draw_string(ThemeDB.fallback_font, at, letter, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, cue)


## Draws one atlas slot of the current biome at `center` (world px), tinted by
## the biome's fallback tint when it borrows another biome's art. Art
## direction PR: slots come from the tiles.json mapping (Biomes.art pieces),
## so a pack can use several PNGs, stacked layers and per-cell variants;
## `variant` picks among a slot's variants.
func _piece(slot: String, center: Vector2, size: Vector2, rotation: float = 0.0,
        modulation: Color = Color.WHITE, variant: int = 0) -> void:
    if _art.is_empty():
        use_biome(Biomes.default_id())
    var tint: Color = _art.get("tint", Color.WHITE)
    var color: Color = modulation if tint == Color.WHITE else modulation * tint
    var piece: Dictionary = _art.get("pieces", {}).get(slot, {})
    if piece.is_empty():
        _atlas_piece(atlas_texture(), slot_region(slot), center, size, rotation, color)
        return
    var main: Dictionary = piece
    var variants: Array = piece.get("variants", [])
    if not variants.is_empty():
        # The slot's own cell is choice 0, then each variant.
        var pick: int = posmod(variant, variants.size() + 1)
        main = piece if pick == 0 else variants[pick - 1]
    _atlas_piece(_texture_for(String(main["texture"])), main["region"], center, size, rotation, color)
    for layer in piece.get("layers", []):
        _atlas_piece(_texture_for(String(layer["texture"])), layer["region"], center, size, rotation, color)


## A tileset texture by path (cached; the crypt sampler as last resort).
func _texture_for(path: String) -> Texture2D:
    if path == "" or path == String(_art.get("texture", "")):
        return atlas_texture()
    if not _atlases.has(path):
        var texture: Texture2D = load(path) as Texture2D if ResourceLoader.exists(path) else null
        _atlases[path] = texture if texture != null else CRYPT
    return _atlases[path]


## Light at `point` for a standing thing of class `who` ("enemy", "player",
## "prop"); white with lighting off.
func _lit(point: Vector2, who: String = "prop") -> Color:
    return lighting.actor_tint(point, who)


## One lifted wall cap or side/south door of the y-sorted pass.
func _draw_wall_piece(piece: Dictionary, links: Dictionary) -> void:
    var center: Vector2 = piece["center"]
    var light: Color = lighting.sample(center + Vector2(0, TILE * 0.5)) if lighting.enabled() else Color.WHITE
    if String(piece["slot"]) == "door":
        var direction: String = String(piece["door"])
        _draw_door(direction, int(links[direction]), WALL_LIFT, light)
        return
    # Caps are the wall's lit top surface: keep them a step above the floor.
    light = light.lerp(Color.WHITE, 0.3)
    _piece(String(piece["slot"]), center, Vector2(TILE, TILE), float(piece["rotation"]), light)
    var slot: String = String(piece["slot"])
    if slot == "wall_edge_w" or slot == "wall_edge_e":
        var row: int = int(floorf((center.y + WALL_LIFT) / TILE))
        if SCONCE_ROWS.has(row):
            _draw_sconce(Vector2(-2.0 if slot == "wall_edge_w" else ROOM.end.x + 2.0, center.y + 1.0))


## A side-wall sconce: iron cup and a flickering flame (the light source the
## lighting pass places there).
func _draw_sconce(at: Vector2) -> void:
    var flick: float = 0.0 if lighting.reduced_flash else sin(_anim_time * 9.0 + at.y) * 0.5
    _c.draw_rect(Rect2(at.x - 2.0, at.y, 4.0, 2.0), Color("#0e0c15"))
    _c.draw_rect(Rect2(at.x - 1.0, at.y + 2.0, 2.0, 2.0), Color("#423d52"))
    _c.draw_circle(at + Vector2(0, -2.0), 2.4 + flick * 0.4, Color("#e86a2c"))
    _c.draw_circle(at + Vector2(0, -1.6), 1.3, Color("#ffe58a"))


func _atlas_piece(atlas: Texture2D, region: Rect2, center: Vector2, size: Vector2,
        rotation: float = 0.0, modulation: Color = Color.WHITE) -> void:
    var offset: Vector2 = layout["offset"]
    var scale: float = float(layout["scale"])
    _c.draw_set_transform(offset + center * scale, rotation, Vector2.ONE * scale)
    _c.draw_texture_rect_region(atlas, Rect2(-size * 0.5, size), region, modulation)
    _c.draw_set_transform(offset, 0.0, Vector2.ONE * scale)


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
    _c.draw_texture_rect_region(sheet, Rect2(center - size * 0.5, size),
        Rect2(float(index) * frame_size.x, 0.0, frame_size.x, frame_size.y), modulation)


func _text(value: String, position: Vector2, font_size: int, color: Color) -> void:
    _c.draw_string(ThemeDB.fallback_font, position, value,
        HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color)


## Room-kind label centred on the room at baseline `y` (world px), outlined.
func _label_centered(value: String, y: float, color: Color) -> void:
    var font: Font = ThemeDB.fallback_font
    var width: float = font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1.0, ROOM_LABEL_SIZE).x
    var at := Vector2(roundf(MID.x - width * 0.5), y)
    _c.draw_string_outline(font, at, value, HORIZONTAL_ALIGNMENT_LEFT, -1.0, ROOM_LABEL_SIZE, 3,
        Color(0, 0, 0, 0.55))
    _c.draw_string(font, at, value, HORIZONTAL_ALIGNMENT_LEFT, -1.0, ROOM_LABEL_SIZE, color)


# --- Wave 2B: pickups, swings, beams, decoy and status markers -----------------

## Floor loot: a rarity-coloured diamond (weapons get a blade line, the loot
## box is a gold crate) with a slow pulse ring. The tooltip is the HUD's job.
func _draw_pickups() -> void:
    var pulse: float = 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) / 260.0)
    for entry in RunState.current_room().get("pickups", []):
        var center: Vector2 = entry["pos"]
        var id: String = String(entry["id"])
        if _draw_pickup_icon(entry, id, center, pulse):
            continue
        if id == "loot_box":
            _c.draw_rect(Rect2(center - Vector2(7, 6), Vector2(14, 12)), Color("#b8862f"))
            _c.draw_rect(Rect2(center - Vector2(7, 6), Vector2(14, 12)), Color("#ffe08a"), false, 1.0)
            _c.draw_line(center + Vector2(-7, -1), center + Vector2(7, -1), Color("#ffe08a"), 1.0)
            _c.draw_arc(center, 11.0 + pulse * 2.0, 0.0, TAU, 24, Color("#ffd24a", 0.6), 1.0)
            continue
        if id == Pickups.CREDITS:
            var bob: float = pulse * 1.5
            for k in range(mini(3, 1 + int(entry.get("count", 1)) / 4)):
                var coin: Vector2 = center + Vector2(-3.0 + 3.0 * float(k), -bob - float(k))
                _c.draw_circle(coin, 3.5, Color("#c99a1c"))
                _c.draw_circle(coin, 2.5, Color("#ffd84a"))
                _c.draw_line(coin + Vector2(0, -1.5), coin + Vector2(0, 1.5), Color("#a5770f"), 1.0)
            continue
        if id == Pickups.SPONSOR_CRATE:
            _draw_sponsor_crate(center, 1.0, pulse)
            continue
        if id == Pickups.HEALTH_ORB:
            _c.draw_circle(center, 5.0 + pulse, Color("#3fd46b", 0.35))
            _c.draw_circle(center, 4.0, Color("#7dff9a"))
            _c.draw_rect(Rect2(center - Vector2(1, 3), Vector2(2, 6)), Color.WHITE)
            _c.draw_rect(Rect2(center - Vector2(3, 1), Vector2(6, 2)), Color.WHITE)
            continue
        var info: Dictionary = Inventory.label(id)
        var color: Color = info["color"]
        if String(entry.get("choice_group", "")) != "":
            # PR 4: a "pick 1 of 2" offer sits on a pedestal ring.
            _c.draw_circle(center, 10.0, Color(0.05, 0.05, 0.1, 0.55))
            _c.draw_arc(center, 11.0, 0.0, TAU, 24, Color("#b9d2ff", 0.6 + 0.3 * pulse), 1.0)
        var diamond := PackedVector2Array([center + Vector2(0, -6), center + Vector2(5, 0),
            center + Vector2(0, 6), center + Vector2(-5, 0)])
        _c.draw_colored_polygon(diamond, Color(color, 0.85))
        _c.draw_polyline(diamond + PackedVector2Array([center + Vector2(0, -6)]), Color.WHITE, 1.0)
        if String(info["kind"]) == "weapon":
            _c.draw_line(center + Vector2(-4, 4), center + Vector2(4, -4), Color("#20262e"), 1.5)
        _c.draw_arc(center, 8.0 + pulse * 1.5, 0.0, TAU, 20, Color(color, 0.45), 1.0)
        if int(entry.get("count", 1)) > 1:
            _text(str(int(entry["count"])), center + Vector2(4, -4), 8, Color.WHITE)


## PR 5: a sponsor crate (violet box, gold straps and a star) at `center`,
## scaled by `size`; `pulse` rings it once it has landed.
func _draw_sponsor_crate(center: Vector2, size: float, pulse: float) -> void:
    var half := Vector2(7, 6) * size
    var box := Rect2(center - half, half * 2.0)
    _c.draw_rect(box, Color("#5b3a9e"))
    _c.draw_rect(Rect2(box.position, Vector2(box.size.x, 2.0 * size)), Color("#9c7ee8"))
    _c.draw_rect(box, Color("#ffd86b"), false, 1.0)
    _c.draw_line(Vector2(center.x, box.position.y), Vector2(center.x, box.end.y), Color("#ffd86b"), 1.5)
    _c.draw_line(Vector2(box.position.x, center.y), Vector2(box.end.x, center.y), Color("#ffd86b"), 1.0)
    _c.draw_circle(center, 2.0 * size, Color("#fff4c2"))
    if pulse >= 0.0:
        _c.draw_arc(center, 11.0 + pulse * 2.5, 0.0, TAU, 24, Color("#d2b6ff", 0.7), 1.0)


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
        _c.draw_circle(center, 4.0 + 6.0 * t, Color(0.0, 0.0, 0.0, 0.25 + 0.35 * t))
        _c.draw_arc(center, 18.0 - 7.0 * t, 0.0, TAU, 28, Color("#ffd86b", 0.5 + 0.5 * t), 1.5)
        _c.draw_arc(center, 13.0, -PI * 0.5, -PI * 0.5 + TAU * t, 28, Color("#d2b6ff"), 2.0)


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
        _c.draw_line(center + Vector2(0, -8), center + Vector2(0, -8 - 14.0 * left), Color("#d2b6ff", 0.6), 1.0)
        _draw_sponsor_crate(center, 1.0, -1.0)


## PR 4: crates, wooden barrels and explosive barrels (y-sorted pass). Art
## direction PR: icons from the item atlas mapping (assets/items/items.json,
## prop:crate / prop:barrel / prop:explosive), tinted by the light and
## flashed when hit; drawn shapes stay as the fallback.
func _draw_destructible(prop: Dictionary) -> void:
    var center: Vector2 = prop["pos"]
    var lift: float = combat.fx.flash_amount(String(prop["id"])) if combat != null else 0.0
    var flash: Color = Color.WHITE.lerp(Color(2.5, 2.5, 2.5), lift)
    var kind: String = String(prop["kind"])
    var icon: Dictionary = IconAtlas.lookup(_items_atlas, "prop:" + kind)
    if not icon.is_empty():
        var light: Color = _lit(center + Vector2(0, 6), "prop")
        _c.draw_texture_rect_region(icon["texture"], Rect2(center - Vector2(8, 10), Vector2(16, 16)),
            icon["region"], flash * light)
        if int(prop["hp"]) < int(prop.get("max_hp", 1)):
            _c.draw_line(center + Vector2(-2, -7), center + Vector2(1, -1), Color("#0e0c15"), 1.0)
        return
    _draw_destructibles([prop])


## Fallback shapes when the item atlas maps no prop icon.
func _draw_destructibles(list: Array) -> void:
    for prop in list:
        if int(prop.get("hp", 0)) <= 0:
            continue
        var center: Vector2 = prop["pos"]
        _c.draw_rect(Rect2(center - Vector2(7, 5), Vector2(14, 12)), FOOTPRINT)
        var lift: float = combat.fx.flash_amount(String(prop["id"])) if combat != null else 0.0
        var flash: Color = Color.WHITE.lerp(Color(2.5, 2.5, 2.5), lift)
        match String(prop["kind"]):
            "crate":
                var box := Rect2(center - Vector2(7, 7), Vector2(14, 13))
                _c.draw_rect(box, CRATE_WOOD * flash)
                _c.draw_rect(Rect2(box.position, Vector2(box.size.x, 2)), Color(1.0, 0.86, 0.6, 0.7))
                _c.draw_rect(box, CRATE_EDGE, false, 1.0)
                _c.draw_line(box.position + Vector2(1.5, 1.5), box.end - Vector2(1.5, 1.5), CRATE_EDGE, 1.0)
                _c.draw_line(Vector2(box.position.x + 1.5, box.end.y - 1.5), Vector2(box.end.x - 1.5, box.position.y + 1.5),
                    CRATE_EDGE, 1.0)
                if int(prop["hp"]) < int(prop.get("max_hp", 1)):
                    _c.draw_line(center + Vector2(-2, -6), center + Vector2(1, 0), Color.BLACK, 1.0)
            "barrel", "explosive":
                var explosive: bool = String(prop["kind"]) == "explosive"
                var body := Rect2(center - Vector2(5.5, 7), Vector2(11, 14))
                var wood: Color = (EXPLOSIVE_RED if explosive else BARREL_WOOD) * flash
                _c.draw_rect(body, wood)
                _c.draw_rect(Rect2(body.position + Vector2(1, 0), Vector2(2, body.size.y)), Color(1, 1, 1, 0.22))
                _c.draw_rect(body, Color("#3a0a06") if explosive else CRATE_EDGE, false, 1.0)
                if explosive:
                    _c.draw_rect(Rect2(body.position + Vector2(0, 5), Vector2(body.size.x, 4)), EXPLOSIVE_BAND)
                    for k in range(3):
                        var x: float = body.position.x + 1.0 + 3.5 * float(k)
                        _c.draw_line(Vector2(x, body.position.y + 9), Vector2(x + 2.5, body.position.y + 5), Color("#2a0a08"), 1.0)
                    _c.draw_circle(center + Vector2(0, -8), 1.5, Color("#ffe08a"))
                else:
                    for y in [3.0, 10.0]:
                        _c.draw_line(body.position + Vector2(0, y), body.position + Vector2(body.size.x, y), Color("#d9c08a"), 1.0)
                    if int(prop["hp"]) < int(prop.get("max_hp", 1)):
                        _c.draw_line(center + Vector2(-3, -4), center + Vector2(2, 3), Color.BLACK, 1.0)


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
        _c.draw_circle(center, radius, Color(1.0, 0.35, 0.1, 0.06 + 0.12 * ratio))
        _c.draw_circle(center, radius * ratio, Color(1.0, 0.55, 0.15, 0.16))
        _c.draw_arc(center, radius, 0.0, TAU, 40, Color(1.0, 0.45, 0.2, 0.85), 1.5)
        _c.draw_circle(center, 7.5, Color(1, 1, 1, 0.85) if blink else Color(1.0, 0.25, 0.1, 0.9))
        _c.draw_line(center + Vector2(0, -6), center + Vector2(2, -10), Color("#ffe08a"), 1.5)


## PR 4: blast rings (PropSystem.blasts): a white flash core and an expanding
## orange shock ring over BLAST_SECONDS.
func _draw_blasts() -> void:
    if combat == null or combat.get("props") == null:
        return
    for blast in combat.props.blasts:
        var t: float = clampf(float(blast["t"]) / 0.35, 0.0, 1.0)
        var center: Vector2 = blast["pos"]
        var radius: float = float(blast["radius"])
        _c.draw_circle(center, radius * (0.4 + 0.6 * t), Color(1.0, 0.6, 0.2, 0.45 * (1.0 - t)))
        _c.draw_circle(center, radius * 0.35 * (1.0 - t), Color(1.0, 0.95, 0.8, 0.9 * (1.0 - t)))
        _c.draw_arc(center, radius * (0.5 + 0.6 * t), 0.0, TAU, 40, Color(1.0, 0.85, 0.5, 1.0 - t), 3.0 * (1.0 - t) + 1.0)


## PR 4: the challenge altar: a dark plinth with a bell that glows until used.
func _draw_altar(center: Vector2, used: bool) -> void:
    var pulse: float = 0.5 + 0.5 * sin(float(Time.get_ticks_msec()) / 220.0)
    if not used:
        _c.draw_circle(center, 13.0 + 2.0 * pulse, Color(1.0, 0.3, 0.45, 0.16))
    _c.draw_rect(Rect2(center - Vector2(8, 2), Vector2(16, 9)), Color("#2b2233"))
    _c.draw_rect(Rect2(center - Vector2(8, 2), Vector2(16, 9)), Color("#ff8fa8", 0.4 if used else 0.9), false, 1.0)
    var bell := Color("#8a7a8f") if used else Color("#ffcf6b")
    _c.draw_colored_polygon(PackedVector2Array([center + Vector2(-5, 0), center + Vector2(-3, -8),
        center + Vector2(3, -8), center + Vector2(5, 0)]), bell)
    _c.draw_circle(center + Vector2(0, -9), 1.5, bell)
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
            _c.draw_line(at + back * 0.6, at + back * 2.2, Color(0.8, 0.7, 0.55, 0.35), radius * 1.2)
            _c.draw_circle(at + Vector2(0, 2), radius, Color(0, 0, 0, 0.35))
            _c.draw_circle(at, radius, Color("#8d7b66"))
            _c.draw_arc(at, radius, 0.0, TAU, 20, Color("#3d3328"), 1.5)
            var spin: float = float(device.get("spin", 0.0))
            for k in range(3):
                var spoke: Vector2 = Vector2.RIGHT.rotated(spin + TAU * float(k) / 3.0) * (radius - 2.0)
                _c.draw_line(at, at + spoke, Color("#5b4d3e"), 1.5)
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
            _c.draw_rect(base, Color(0.08, 0.07, 0.09, 0.55))
            _c.draw_rect(base, Color("#7a6f66", 0.8), false, 1.0)
            if state == "warn":
                _c.draw_rect(base.grow(-1.0), Color(TRAP_WARN, 0.3 + 0.5 * warn))
                _c.draw_rect(base, Color(1.0, 0.8, 0.4, 0.9), false, 1.5)
            if state == "active":
                _c.draw_rect(base.grow(-1.0), Color(1.0, 0.25, 0.2, 0.35))
                for k in range(3):
                    var x: float = base.position.x + 2.5 + float(k) * (size - 5.0) * 0.5
                    _c.draw_colored_polygon(PackedVector2Array([Vector2(x - 2, base.end.y - 2),
                        Vector2(x, base.position.y + 1), Vector2(x + 2, base.end.y - 2)]), SPIKE_STEEL)
            else:
                for k in range(3):
                    var x: float = base.position.x + 2.5 + float(k) * (size - 5.0) * 0.5
                    _c.draw_circle(Vector2(x, center.y), 1.0, Color("#2b2522"))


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
    _c.draw_colored_polygon(PackedVector2Array([face - across * 15.0 - inward * 7.0, face + across * 15.0 - inward * 7.0,
        face + across * 15.0 + inward * 7.0, face - across * 15.0 + inward * 7.0]), Color(0.85, 0.78, 0.66, 0.16))
    var width: float = 1.5 + 0.8 * float(hits)
    var crack := Color(0.04, 0.03, 0.04, 1.0)
    var points := PackedVector2Array()
    for k in range(7):
        var along: float = -14.0 + 28.0 * float(k) / 6.0
        var wobble: float = [0.0, -3.0, 2.5, -1.5, 3.0, -2.5, 0.5][k]
        points.append(face + across * along + inward * wobble)
    _c.draw_polyline(points, crack, width)
    var light := Color(1.0, 0.86, 0.55, 0.25 + 0.2 * glow + 0.15 * float(hits))
    _c.draw_polyline(points, light, maxf(0.5, width - 1.6))
    var branches := [[2, Vector2(-2, 5)], [4, Vector2(3, -5)], [1, Vector2(1, -5)], [5, Vector2(-1, 6)]]
    for i in range(mini(branches.size(), 2 + hits)):
        var from: Vector2 = points[int(branches[i][0])]
        var tip: Vector2 = from + across * float(branches[i][1].x) + inward * float(branches[i][1].y)
        _c.draw_line(from, tip, crack, maxf(1.0, width - 0.5))
    # Fallen chips just inside the room.
    for k in range(3 + hits):
        var offset: float = -10.0 + 7.0 * float(k)
        _c.draw_rect(Rect2(door + inward * (14.0 + float(k % 2) * 3.0) + across * offset - Vector2.ONE, Vector2(2, 2)),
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
            _c.draw_colored_polygon(PackedVector2Array([origin + side, far + side, far - side,
                origin - side]), Color(color, 0.25))
            _c.draw_polyline(PackedVector2Array([origin + side, far + side, far - side,
                origin - side]), color, 1.5)
        "spin":
            _c.draw_circle(origin, reach, Color(color, 0.12))
            _c.draw_arc(origin, reach, 0.0, TAU, 32, color, 2.0)
        _:
            var half: float = deg_to_rad(float(swing.get("arc_degrees", 127.0))) * 0.5
            var fan := PackedVector2Array([origin])
            for i in range(15):
                fan.append(origin + aim.rotated(-half + 2.0 * half * float(i) / 14.0) * reach)
            _c.draw_colored_polygon(fan, Color(color, 0.18))
            _c.draw_arc(origin, reach, aim.angle() - half, aim.angle() + half, 16, color, 2.5)


## Beam ticks, the concealment decoy and status markers on every actor.
func _draw_item_overlay() -> void:
    for beam in combat.beams:
        var fade: float = clampf(float(beam["ttl"]) / 0.08, 0.0, 1.0)
        _c.draw_line(beam["from"], beam["to"], Color(1.0, 0.3, 0.25, 0.9 * fade), 2.0)
        _c.draw_line(beam["from"], beam["to"], Color(1, 1, 1, 0.7 * fade), 0.7)
    var decoy: Vector2 = StatusSystem.decoy_position()
    if decoy != Vector2.INF:
        var sheet: Dictionary = SpriteSheets.info(CRAWLER_SPRITE)
        if sheet.is_empty():
            _draw_facing_sprite(CRAWLER, decoy, Vector2(24, 24), 2, Color(1, 1, 1, 0.55))
        else:
            SpriteSheets.draw(_c, sheet, decoy + Vector2(0, 24.0 * FOOT), 2, "idle", _anim_time,
                Color(1, 0.8, 0.95, 0.6))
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
        _c.draw_rect(Rect2(at, Vector2(5, 5)), color)
        _c.draw_rect(Rect2(at, Vector2(5, 5)), Color("#0b0f16"), false, 1.0)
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
    var sheet: Dictionary = SpriteSheets.info(CRAWLER_SPRITE)
    for i in range(3):
        var ghost := Color(0.56, 0.77, 1.0, 0.32 - 0.09 * float(i))
        var ghost_at: Vector2 = at + back * (5.0 + 6.0 * float(i))
        if sheet.is_empty():
            _draw_facing_sprite(CRAWLER, ghost_at, Vector2(24, 24), player.facing, ghost)
        else:
            SpriteSheets.draw(_c, sheet, ghost_at + Vector2(0, 24.0 * FOOT), player.facing, "walk",
                float(i) * 0.1, ghost)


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
            _c.draw_arc(burst["pos"], 4.0 + 16.0 * ring_t, 0.0, TAU, 24, Color(1, 1, 1, ring_alpha),
                maxf(0.5, 2.5 * (1.0 - ring_t)))
        for particle in burst["particles"]:
            var size: float = float(particle["size"]) * (1.0 - 0.5 * t)
            var point: Vector2 = Vector2(burst["pos"]) + Vector2(particle["dir"]) \
                * float(particle["speed"]) * float(burst["life"]) * (1.0 - (1.0 - t) * (1.0 - t))
            _c.draw_rect(Rect2(point - Vector2(size, size) * 0.5, Vector2(size, size)), color)
    var font: Font = ThemeDB.fallback_font
    for entry in combat.fx.numbers:
        var pose: Dictionary = combat.fx.number_pose(entry)
        var text: String = String(entry["text"])
        var size: int = int(entry["size"])
        var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
        var at: Vector2 = Vector2(pose["pos"]) + Vector2(-width * 0.5, -12.0)
        var color: Color = entry["color"]
        color.a = float(pose["alpha"])
        _c.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, 3,
            Color(0.05, 0.05, 0.08, color.a))
        _c.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, color)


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
                _c.draw_line(point - velocity.normalized() * 5.0, point, SHARD_TRAIL, 1.5)
                _c.draw_circle(point, 1.8, SHARD_CORE)
                continue
            if velocity.length_squared() > 1.0:
                _c.draw_line(point - velocity.normalized() * 8.0 * minf(size, 1.6), point,
                    PLAYER_SHOT_TRAIL, 2.0 * minf(size, 2.0))
            if bool(projectile.get("reflected", false)):
                _c.draw_circle(point, 3.6 * size, ENEMY_SHOT_BODY)
            _c.draw_circle(point, 3.0 * size, PLAYER_SHOT_GLOW)
            _c.draw_circle(point, 1.8 * size, PLAYER_SHOT_CORE)
            if int(projectile.get("bounces", 0)) > 0 or float(projectile.get("homing", 0.0)) > 0.0:
                _c.draw_arc(point, 3.0 * size + 1.5, 0.0, TAU, 10, RICOCHET_RIM, 1.0)
        elif projectile["owner"] == "companion":
            # Royal cat: a small homing magic missile with a fading streak.
            if velocity.length_squared() > 1.0:
                var back: Vector2 = velocity.normalized()
                for k in range(3):
                    _c.draw_circle(point - back * (3.0 + 2.5 * k), 1.6 - 0.4 * k,
                        Color(MISSILE_TRAIL, MISSILE_TRAIL.a * (1.0 - 0.3 * k)))
            _c.draw_circle(point, 2.6, MISSILE_GLOW)
            _c.draw_circle(point, 1.2, MISSILE_CORE)
        elif projectile.has("style"):
            # PR 7: boss bullets (bosses.json styles) and copycat shots.
            BossRender.draw_bullet(_c, projectile, BossBrain.defaults(catalogue).get("styles", {}))
        else:
            _c.draw_circle(point, 4.5, ENEMY_SHOT_RIM)
            _c.draw_circle(point, 3.4, ENEMY_SHOT_BODY)
            _c.draw_circle(point, 1.4, ENEMY_SHOT_CORE)


## PR 6: orbiting blades (Ceiling Fan Blades): small spinning crosses.
func _draw_orbitals() -> void:
    if combat == null or combat.get("orbitals") == null:
        return
    var spin: float = Accessibility.steady(float(Time.get_ticks_msec()) / 1000.0 * 12.0, 0.0)
    for blade in combat.orbitals:
        var at: Vector2 = blade
        _c.draw_circle(at, 4.6, Color(BLADE_EDGE, 0.85))
        for k in range(2):
            var arm: Vector2 = Vector2.RIGHT.rotated(spin + PI * 0.5 * float(k)) * 4.2
            _c.draw_line(at - arm, at + arm, BLADE_COLOR, 1.5)
        _c.draw_circle(at, 1.2, Color.WHITE)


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
                _c.draw_circle(at, radius * (0.4 + 0.6 * t), Color(PERK_BLAST, 0.35 * (1.0 - t) * strength))
                _c.draw_arc(at, radius * (0.5 + 0.5 * t), 0.0, TAU, 24, Color(1.0, 0.9, 0.6, (1.0 - t) * strength), 1.5)
            "fire":
                _c.draw_arc(at, radius * (0.6 + 0.4 * t), 0.0, TAU, 20, Color(PERK_FIRE, (1.0 - t) * strength), 2.0)
            "bolt":
                var to: Vector2 = entry["to"]
                var mid: Vector2 = (at + to) * 0.5 + (to - at).orthogonal().normalized() * 4.0 * (1.0 - t)
                var color := Color(BOLT_COLOR, (1.0 - t) * strength)
                _c.draw_line(at, mid, color, 2.0)
                _c.draw_line(mid, to, color, 2.0)
                _c.draw_line(at, mid, Color(1, 1, 1, (1.0 - t) * strength), 1.0)
                _c.draw_line(mid, to, Color(1, 1, 1, (1.0 - t) * strength), 1.0)
            "reflect":
                _c.draw_arc(at, 4.0 + 6.0 * t, 0.0, TAU, 16, Color(1.0, 0.5, 0.85, (1.0 - t) * strength), 1.5)
            "cast":
                # Royal cat cast flash: a pink ring and a four-point twinkle.
                _c.draw_arc(at, 2.0 + radius * t, 0.0, TAU, 12, Color(MISSILE_GLOW, (1.0 - t) * strength), 1.0)
                var arm: float = (1.0 - t) * 4.0
                _c.draw_line(at - Vector2(arm, 0), at + Vector2(arm, 0), Color(MISSILE_CORE, (1.0 - t) * strength), 1.0)
                _c.draw_line(at - Vector2(0, arm), at + Vector2(0, arm), Color(MISSILE_CORE, (1.0 - t) * strength), 1.0)
            "missile_hit":
                _c.draw_circle(at, radius * (0.5 + 0.5 * t), Color(MISSILE_TRAIL, 0.5 * (1.0 - t) * strength))
                _c.draw_arc(at, radius * (0.6 + 0.6 * t), 0.0, TAU, 12, Color(MISSILE_GLOW, (1.0 - t) * strength), 1.0)


## PR 3: hit sparks (short streaks) and spent casings (small brass bits).
func _draw_particles() -> void:
    if combat == null:
        return
    for particle in combat.fx.particles:
        var t: float = clampf(float(particle["age"]) / maxf(0.001, float(particle["life"])), 0.0, 1.0)
        var color: Color = particle["color"]
        var point: Vector2 = particle["pos"]
        var kind: String = String(particle["kind"])
        if kind == "spark":
            color.a = 1.0 - t
            var tail: Vector2 = Vector2(particle["vel"]) * 0.035
            _c.draw_line(point - tail, point, color, 1.0)
        elif kind == "confetti":
            # Tumbling bits: alternate a wide and a tall rect as they spin.
            color.a = 1.0 - t * t * t
            var flip: bool = int(float(particle["age"]) * 14.0 + float(particle.get("spin", 0.0))) % 2 == 0
            var size: float = float(particle["size"])
            var extent := Vector2(size + 1.0, size) if flip else Vector2(size, size + 1.0)
            _c.draw_rect(Rect2((point - extent * 0.5).round(), extent), color)
        elif kind == "dust" or kind == "smoke":
            color.a = (1.0 - t) * (0.55 if kind == "dust" else 0.7)
            var radius: float = roundf(float(particle["size"]))
            _c.draw_circle(point.round(), radius, color)
            if kind == "smoke":
                _c.draw_circle(point.round() + Vector2(-radius * 0.3, -radius * 0.3), radius * 0.45,
                    Color(0.47, 0.44, 0.54, color.a * 0.6))
        else:
            color.a = 1.0 - t * t
            _c.draw_rect(Rect2(point - Vector2(1.0, 0.5), Vector2(2.0, 1.0)), color)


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
        _c.draw_circle(point, 4.5 * (1.0 - 0.4 * t), glow)
        _c.draw_line(point, point + aim * 7.0 * (1.0 - t), Color(1.0, 0.95, 0.75, (1.0 - t) * strength), 2.0)
        _c.draw_circle(point, 1.8, Color(1, 1, 0.9, (1.0 - t) * strength))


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
        _c.draw_polygon(PackedVector2Array([outer_points[i], outer_points[j], inner_points[j],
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
    _c.draw_rect(Rect2(door_center + inward * 0.5 - half, half * 2.0), Color(0.75, 0.08, 0.1, 0.38 * amount))
    _c.draw_line(door_center + inward * 0.5 - across, door_center + inward * 0.5 + across,
        Color(0.2, 0.2, 0.24, amount), 3.0)
    _c.draw_circle(door_center + inward * 0.5, 2.5, Color(1.0, 0.82, 0.35, amount))


# --- Art direction PR: actors, corpses, drones, lights and glows -----------------------

## The crawler (y-sorted pass): its dodge trail and animated sheet, tinted by
## the light (never below actor_min.player), the hit flash and i-frame blink.
func _draw_crawler() -> void:
    var at: Vector2 = player.world_position
    _draw_dodge_trail(at)
    var sheet: Dictionary = SpriteSheets.info(CRAWLER_SPRITE)
    var modulation: Color = _crawler_modulation()
    var light: Color = _lit(at, "player")
    modulation = Color(modulation.r * light.r, modulation.g * light.g, modulation.b * light.b, modulation.a)
    if sheet.is_empty():
        _draw_actor_sprite(CRAWLER, at, Vector2(24, 24), player.facing, modulation, "player")
        return
    var st: Dictionary = anims.get("player", {})
    var squash: Vector2 = combat.fx.squash_scale("player") if combat != null else Vector2.ONE
    SpriteSheets.draw(_c, sheet, at + Vector2(0, 24.0 * FOOT), player.facing, String(st.get("anim", "idle")),
        float(st.get("t", 0.0)), modulation, 1, squash)


## Wave 3E companion (it draws itself), tinted by the light.
func _draw_companion() -> void:
    var companion = combat.companion
    if companion.has_method("draw_on"):
        companion.draw_on(_c, _lit(companion.position(), "player"), _anim_time)


## Which animation an actor plays: wind-up and strike from its attack state,
## hurt while stunned or flashing, walk while it moves, else idle. Pure.
static func anim_for(state: String, speed: float, hurt: bool) -> String:
    match state:
        "winding_up", "roar":
            return "windup"
        "dashing", "attacking", "recovery":
            return "strike"
        "stunned":
            return "hurt"
    if hurt:
        return "hurt"
    return "walk" if speed > 8.0 else "idle"


## Advances every actor's animation clock; enemies that vanish from the room
## (killed) leave a corpse that plays its death animation.
func _update_anims(step: float) -> void:
    var seen: Dictionary = {}
    var fx = combat.fx if combat != null else null
    for foe in RunState.current_room().get("enemies", []):
        var key: String = String(foe.get("instance_id", ""))
        seen[key] = true
        var pos: Vector2 = foe["pos"]
        var st: Dictionary = anims.get(key, {"anim": "idle", "t": 0.0, "pos": pos})
        var speed: float = pos.distance_to(Vector2(st["pos"])) / maxf(step, 0.0001) if step > 0.0 else 0.0
        var hurt: bool = fx != null and fx.flash_amount(key) > 0.3
        _advance(st, anim_for(String(foe.get("state", "idle")), speed, hurt), step)
        st["pos"] = pos
        st["facing"] = int(foe.get("facing", 2))
        st["definition"] = String(foe.get("definition", ""))
        st["phase"] = int(foe.get("phase", 0)) + 1
        st["tint"] = String(foe.get("tint", ""))
        anims[key] = st
    for key in anims.keys():
        if key == "player" or seen.has(key):
            continue
        var st: Dictionary = anims[key]
        var definition: Dictionary = catalogue.get("enemies", {}).get(String(st.get("definition", "")), {})
        var sheet: Dictionary = _sheet(String(definition.get("sprite", ""))) if not definition.is_empty() else {}
        if not sheet.is_empty() and not sheet["v2"].is_empty():
            corpses.append({"sheet": sheet["v2"], "pos": Vector2(st["pos"]) + Vector2(0, Vector2(sheet["render"]).y * FOOT),
                "facing": int(st.get("facing", 2)), "t": 0.0, "phase": int(st.get("phase", 1))})
        anims.erase(key)
    for corpse in corpses:
        corpse["t"] = float(corpse["t"]) + step
    corpses = corpses.filter(func(c): return float(c["t"]) < SpriteSheets.length(c["sheet"], "death") + CORPSE_FADE)
    if player != null:
        var st: Dictionary = anims.get("player", {"anim": "idle", "t": 0.0, "pos": player.world_position})
        var speed: float = player.world_position.distance_to(Vector2(st["pos"])) / maxf(step, 0.0001) \
            if step > 0.0 else 0.0
        var want := "idle"
        if RunState.hp <= 0:
            want = "death"
        elif player.melee_flash > 0.0 or (fx != null and not fx.muzzles.is_empty()):
            want = "strike"
        elif fx != null and fx.flash_amount("player") > 0.3:
            want = "hurt"
        elif speed > 8.0 or player.is_dodging():
            want = "walk"
        _advance(st, want, step * (1.6 if player.is_dodging() else 1.0))
        st["pos"] = player.world_position
        anims["player"] = st


func _advance(st: Dictionary, want: String, step: float) -> void:
    # Strike holds until it has played once, so a quick shot still reads.
    if String(st["anim"]) == "strike" and want != "strike" and float(st["t"]) < 0.12:
        st["t"] = float(st["t"]) + step
        return
    if String(st["anim"]) != want:
        st["anim"] = want
        st["t"] = 0.0
    else:
        st["t"] = float(st["t"]) + step


## Death animations of the room's fallen (cosmetic; they fade out).
func _draw_corpses() -> void:
    for corpse in corpses:
        var sheet: Dictionary = corpse["sheet"]
        var t: float = float(corpse["t"])
        var over: float = t - SpriteSheets.length(sheet, "death")
        var alpha: float = 1.0 if over <= 0.0 else clampf(1.0 - over / CORPSE_FADE, 0.0, 1.0)
        var light: Color = _lit(corpse["pos"], "enemy")
        SpriteSheets.draw(_c, sheet, corpse["pos"], int(corpse["facing"]), "death", t,
            Color(light.r, light.g, light.b, alpha), int(corpse["phase"]))


## Camera drones: one follows the crawler (two in boss and challenge rooms),
## easing toward an orbit point beside it. Cosmetic, no RNG.
func _update_drones(step: float) -> void:
    if player == null:
        return
    var room: Dictionary = RunState.floor["rooms"][RunState.current_room_id]
    var count: int = 2 if ["boss", "challenge"].has(String(room["kind"])) else 1
    while drones.size() < count:
        drones.append({"pos": player.world_position + Vector2(-30.0 + 60.0 * drones.size(), -20.0)})
    drones.resize(count)
    for k in range(count):
        var a: float = _anim_time * 0.55 + float(k) * PI
        var target: Vector2 = player.world_position + Vector2(cos(a) * 34.0, -26.0 + sin(a * 1.7) * 6.0)
        target = target.clamp(Vector2(8, 8), ROOM.end - Vector2(8, 8))
        var drone: Dictionary = drones[k]
        drone["pos"] = Vector2(drone["pos"]).lerp(target, 1.0 - exp(-2.5 * step))


func _draw_drones() -> void:
    var sheet: Dictionary = SpriteSheets.info(DRONE_SPRITE)
    if sheet.is_empty():
        return
    for drone in drones:
        var at: Vector2 = drone["pos"]
        _draw_actor_shadow(at + Vector2(0, 10), 3.0)
        var toward: Vector2 = player.world_position - at
        var facing: int = posmod(roundi(toward.angle() / (PI * 0.25)), 8)
        SpriteSheets.draw(_c, sheet, at + Vector2(0, 10), facing, "idle", _anim_time, Color(1, 1, 1, 0.95))


## Reads the Lighting and accessibility settings into `lighting`; hides the
## light and glow layers when lighting is off.
func sync_lighting_settings() -> void:
    var settings = Settings.shared()
    lighting.mode = String(settings.lighting)
    lighting.high_contrast = bool(settings.high_contrast)
    lighting.reduced_flash = bool(settings.reduced_flash)
    for layer in [light_layer, glow_layer]:
        if layer != null:
            layer.visible = lighting.enabled()
    if light_viewport != null:
        light_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if lighting.enabled() \
            else SubViewport.UPDATE_DISABLED


## Gathers this frame's light sources and hands them to `lighting`, then the
## light map's shader uniforms.
func build_lights() -> void:
    if not lighting.enabled():
        lighting.build({})
        return
    var room: Dictionary = RunState.floor["rooms"][RunState.current_room_id]
    var kind: String = String(room["kind"])
    var biome: String = String(room.get("biome", Biomes.default_id()))
    var links: Dictionary = room["neighbors"]
    var state: Dictionary = RunState.current_room()
    var spec: Dictionary = Lighting.config().get("biomes", {}).get(biome, {})
    var ctx := {"biome": biome, "kind": kind, "time": _anim_time,
        "torch_color": String(spec.get("torch", "#ffb23e")),
        "spotlights": int(Lighting.config().get("room_kinds", {}).get(kind, {}).get("spotlights", 0))}
    if player != null:
        ctx["crawler"] = player.world_position + Vector2(0, -4)
    var torches: Array = []
    for x in LIT_COLUMNS:
        if not (links.has("N") and Layout.DOOR_COLUMNS.has(x)):
            torches.append(Vector2((float(x) + 0.5) * TILE, -6.0))
    ctx["torches"] = torches
    var sconces: Array = []
    for y in SCONCE_ROWS:
        sconces.append(Vector2(-2.0, (float(y) + 0.5) * TILE))
        sconces.append(Vector2(ROOM.end.x + 2.0, (float(y) + 0.5) * TILE))
    ctx["sconces"] = sconces
    if kind == "exit":
        ctx["stairs"] = MID
    if combat != null and combat.fx != null:
        ctx["muzzles"] = combat.fx.muzzles
        var kills: Array = []
        for burst in combat.fx.bursts:
            if bool(burst.get("ring", false)):
                kills.append({"pos": burst["pos"], "color": burst["color"],
                    "t": float(burst["age"]) / maxf(0.01, float(burst["life"]))})
        ctx["kills"] = kills
    if combat != null:
        var shots: Array = []
        for projectile in combat.projectiles:
            shots.append({"pos": projectile["pos"], "owner": projectile["owner"]})
        ctx["shots"] = shots
        var blasts: Array = []
        if combat.get("props") != null:
            for blast in combat.props.blasts:
                blasts.append({"pos": blast["pos"], "radius": float(blast["radius"]),
                    "t": float(blast["t"]) / 0.35})
        if combat.get("perk_fx") != null:
            for entry in combat.perk_fx:
                if String(entry["kind"]) == "blast":
                    blasts.append({"pos": entry["pos"], "radius": float(entry.get("radius", 24.0)),
                        "t": float(entry["age"]) / maxf(0.01, float(entry["life"]))})
        ctx["blasts"] = blasts
        var hazards: Array = []
        for entry in combat.hazards:
            hazards.append({"pos": entry["pos"], "radius": float(entry.get("radius", 24.0)),
                "color": entry.get("color", Color("#ea4a4a")) if entry.get("color") is Color else Color("#ea4a4a")})
        for prop in state.get("destructibles", []):
            if Props.is_lit(prop) and int(prop.get("hp", 0)) > 0:
                hazards.append({"pos": prop["pos"], "radius": 30.0, "color": Color("#e86a2c")})
        for patch in state.get("patches", []):
            if bool(patch.get("armed", true)) and not Array(patch.get("cells", [])).is_empty():
                var cells: Array = patch["cells"]
                hazards.append({"pos": Contents.cell_center(Vector2i(cells[cells.size() / 2])), "radius": 26.0,
                    "color": Color(String(patch.get("color", "#8fcf4a"))) if patch.get("color") is String \
                        else Color("#8fcf4a")})
        ctx["hazards"] = hazards
    var crates: Array = []
    var pickups: Array = []
    for entry in state.get("pickups", []):
        var id: String = String(entry["id"])
        if id == Pickups.SPONSOR_CRATE or id == "loot_box":
            crates.append({"pos": entry["pos"]})
        elif id != Pickups.CREDITS:
            pickups.append({"pos": entry["pos"], "color": Inventory.label(id)["color"] if id != Pickups.HEALTH_ORB \
                else Color("#8fcf4a")})
    if show_director != null:
        for entry in show_director.drops:
            if int(entry["room_id"]) == RunState.current_room_id:
                crates.append({"pos": entry["pos"]})
    ctx["crates"] = crates
    ctx["pickups"] = pickups
    ctx["features"] = _feature_lights(state, biome)
    ctx["feature_color"] = Biomes.light(biome)["color"]
    lighting.build(ctx)
    # Light map texel (0, 0) is world (-16, -16): the wall ring's corner.
    var params: Dictionary = lighting.shader_params({"offset": Vector2(TILE, TILE), "scale": 1.0})
    if light_material != null:
        for key in params.keys():
            light_material.set_shader_parameter(key, params[key])


## Glowing dressing features of the room (cached per room).
func _feature_lights(state: Dictionary, biome: String) -> Array:
    var key := "%d:%d" % [RunState.floor_seed(), RunState.current_room_id]
    if not _feature_cache.has(key):
        var out: Array = []
        if float(Biomes.light(biome)["alpha"]) > 0.0:
            var picks: Dictionary = dressing_for(state.get("blocked", {}), RunState.floor_seed(),
                RunState.current_room_id, Biomes.dressing(biome))
            for cell in picks.keys():
                if String(picks[cell]) == "feature_b" and out.size() < 4:
                    out.append(Contents.cell_center(cell))
        _feature_cache = {key: out}
    return _feature_cache[key]


## The light map: one quad over the room, multiplied (LightLayer's shader).
func _draw_light_map() -> void:
    if not lighting.enabled() or light_viewport == null:
        return
    var scale: float = float(layout.get("scale", 1.0))
    var offset: Vector2 = Vector2(layout.get("offset", Vector2.ZERO)) + _frame_shake * scale
    var top_left: Vector2 = offset + Vector2(-TILE, -TILE) * scale
    _c.draw_texture_rect(light_viewport.get_texture(), Rect2(top_left,
        Vector2(light_viewport.size) * scale), false)


## Additive glows (GlowLayer): stepped halos around light sources and the
## show spotlights' beams from the ceiling.
func _draw_glows() -> void:
    var strength: float = float(lighting.mode_config().get("glow", 1.0))
    for glow in lighting.glows:
        var at: Vector2 = glow["pos"]
        var radius: float = float(glow["radius"])
        var c: Color = glow["color"]
        var e: float = clampf(float(glow["energy"]), 0.0, 1.5)
        _c.draw_circle(at, radius * 1.8, Color(c, 0.1 * e))
        _c.draw_circle(at, radius, Color(c, 0.22 * e))
        _c.draw_circle(at, radius * 0.45, Color(c, 0.4 * e))
    for light in lighting.lights:
        if String(light["kind"]) == "spotlight":
            var pool: Vector2 = light["pos"]
            var top := Vector2(MID.x + (pool.x - MID.x) * 0.35, -TILE)
            var half: float = float(light["radius"]) * 0.75
            _c.draw_colored_polygon(PackedVector2Array([top - Vector2(3, 0), top + Vector2(3, 0),
                pool + Vector2(half, 0), pool - Vector2(half, 0)]), Color(1.0, 0.94, 0.78, 0.07 * strength))
        elif String(light["kind"]) in ["player_shot", "enemy_shot"]:
            _c.draw_circle(light["pos"], 4.0, Color(light["color"], 0.25 * strength))


## Floor loot from the item atlas mapping (assets/items/items.json): the
## item's own icon, else its kind's; credits, orbs, loot boxes and sponsor
## crates have their own keys. Returns false when nothing is mapped (the
## drawn-shape fallback then runs).
func _draw_pickup_icon(entry: Dictionary, id: String, center: Vector2, pulse: float) -> bool:
    var key: String = id
    var ring := Color("#ffe58a")
    if id != Pickups.CREDITS and id != Pickups.HEALTH_ORB and id != "loot_box" and id != Pickups.SPONSOR_CRATE:
        var info: Dictionary = Inventory.label(id)
        key = "kind:" + String(info["kind"])
        ring = info["color"]
    var icon: Dictionary = IconAtlas.lookup(_items_atlas, id, key)
    if icon.is_empty():
        return false
    if String(entry.get("choice_group", "")) != "":
        _c.draw_circle(center, 10.0, Color(0.05, 0.05, 0.1, 0.55))
        _c.draw_arc(center, 11.0, 0.0, TAU, 24, Color("#b9d2ff", 0.6 + 0.3 * pulse), 1.0)
    var bob: float = Accessibility.steady(pulse * 1.5, 0.5)
    _c.draw_circle(center + Vector2(0, 6), 5.0, Color(0, 0, 0, 0.3))
    _c.draw_texture_rect_region(icon["texture"], Rect2(center - Vector2(8, 9 + bob), Vector2(16, 16)), icon["region"])
    _c.draw_arc(center, 9.0 + pulse * 1.5, 0.0, TAU, 20, Color(ring, 0.5), 1.0)
    if int(entry.get("count", 1)) > 1:
        _text(str(int(entry["count"])), center + Vector2(5, -3), 8, Color.WHITE)
    return true


## Outlined world text (door labels).
func _text_outlined(value: String, position: Vector2, font_size: int, color: Color) -> void:
    _c.draw_string_outline(ThemeDB.fallback_font, position, value, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
        font_size, 3, Color(0.05, 0.04, 0.08, 0.8))
    _c.draw_string(ThemeDB.fallback_font, position, value, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color)
