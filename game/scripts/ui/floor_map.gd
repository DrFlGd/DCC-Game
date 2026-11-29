extends CanvasLayer
## Full-screen floor map overlay (PROCEDURAL_GENERATION §7, `map` action).
##
## Shows visited rooms filled in their kind colour, scouted rooms (adjacent to
## a visited room) as outlines, links touching a visited room, the current
## room highlighted, and the net tick change of every door of the current
## room. The exit appears once discovered (visited or scouted). Game freezes
## the world (State.MAP) while it is open.
## build_model() is pure and the node never reads autoloads, so tests may
## preload this script; Game passes the model in with open().
## Wave 3C: text follows text_scale and the header names the device's close
## inputs (Back / B on a gamepad).
const Accessibility = preload("res://scripts/core/accessibility.gd")
const InputBindings = preload("res://scripts/core/input_bindings.gd")
const Waves = preload("res://scripts/waves.gd")
const Collapse = preload("res://scripts/collapse_policy.gd")

## Fill colours by room kind (shared with the HUD minimap).
const KIND_COLORS := {
    "start": Color("#9fb3c8"), "normal": Color("#788b9d"), "boss": Color("#ec9c9d"),
    "exit": Color("#eacb7b"), "guild_hall": Color("#a4efd6"), "treasure": Color("#f2d16b"),
    "elite": Color("#d77be0"), "trap": Color("#e48a5a"), "shrine": Color("#8fb8ff"),
    "challenge": Color("#ff7f9c"), "secret": Color("#ffe9a0")
}
## Map icons by kind. Scouted rooms only reveal boss, exit and guild hall
## (door tints already do); other specials show "?".
const KIND_ICONS := {"start": "S", "boss": "B", "exit": "X", "guild_hall": "G",
    "treasure": "$", "elite": "E", "trap": "!", "shrine": "+", "challenge": "C", "secret": "*",
    "normal": ""}
const REVEALED_WHEN_SCOUTED := ["boss", "exit", "guild_hall"]
## Map cells keep a room's proportions (36x20 tiles with walls, D-16).
const ROOM_ASPECT := 36.0 / 20.0

var model: Dictionary = {}
var canvas: Control


func _ready() -> void:
    layer = 8
    canvas = Control.new()
    canvas.name = "MapCanvas"
    canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
    canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    canvas.draw.connect(_draw_map)
    canvas.visible = false
    add_child(canvas)


func is_open() -> bool:
    return not model.is_empty()


func open(new_model: Dictionary) -> void:
    model = new_model
    if canvas != null:
        canvas.visible = true
        canvas.queue_redraw()


func close() -> void:
    model = {}
    if canvas != null:
        canvas.visible = false


## Pure map model. `policy` is a CollapsePolicy (door previews), `room_states`
## RunState.room_states (cleared markers). Returns
## {rooms: [{id, grid, kind, state ("visited"|"scouted"), icon, current,
##   cleared}], edges: [{a, b, label}], current_id, clock, bounds: Rect2i}.
## Edge `label` is the door preview of the far room through a door of the
## current room (PR 5: CollapsePolicy.door_label, "+8s" / "II" / "1/2";
## "sealed" for the exit before the boss dies; "" for other edges). In the
## per-room clock mode the label leads with the move's cost ("-10s +5s",
## visited rooms at the revisit rate; `free_moves` (grace) drops the cost),
## and the model carries `per_room` for the header.
static func build_model(floor: Dictionary, visited: Dictionary, current_id: int, clock: float,
        policy, room_states: Dictionary = {}, boss_defeated: bool = false,
        free_moves: bool = false) -> Dictionary:
    var rooms: Array = floor.get("rooms", [])
    var known: Dictionary = {}
    for room in rooms:
        var id: int = int(room["id"])
        if visited.has(id):
            known[id] = "visited"
    for id in known.keys():
        for neighbor in rooms[int(id)]["neighbors"].values():
            if not known.has(int(neighbor)):
                known[int(neighbor)] = "scouted"
    var entries: Array[Dictionary] = []
    var bounds := Rect2i()
    var first := true
    for room in rooms:
        var id: int = int(room["id"])
        if not known.has(id):
            continue
        var kind: String = String(room["kind"])
        var state: String = String(known[id])
        var icon: String = String(KIND_ICONS.get(kind, "?"))
        if state == "scouted" and not REVEALED_WHEN_SCOUTED.has(kind):
            icon = "?" if kind != "normal" else ""
        var grid: Vector2i = room["grid"]
        bounds = Rect2i(grid, Vector2i.ONE) if first else bounds.merge(Rect2i(grid, Vector2i.ONE))
        first = false
        entries.append({"id": id, "grid": grid, "kind": kind if state == "visited" or
                REVEALED_WHEN_SCOUTED.has(kind) else "unknown", "state": state, "icon": icon,
            "current": id == current_id,
            "cleared": state == "visited" and Array(room_states.get(id, {}).get("enemies", [])).is_empty()})
    var edges: Array[Dictionary] = []
    for room in rooms:
        var a: int = int(room["id"])
        for neighbor in room["neighbors"].values():
            var b: int = int(neighbor)
            if b <= a or not (visited.has(a) or visited.has(b)):
                continue
            var label := ""
            if a == current_id or b == current_id:
                var far: int = b if a == current_id else a
                var kind: String = String(rooms[far]["kind"])
                if kind == "exit" and not boss_defeated:
                    label = "sealed"
                elif policy != null:
                    var far_state: Dictionary = room_states.get(far, {})
                    label = policy.door_label(kind, not far_state.is_empty()
                        and not Waves.hostiles_remaining(far_state) and Waves.pending(far_state) == 0,
                        visited.has(far), free_moves)
            edges.append({"a": a, "b": b, "label": label})
    var per_room: bool = policy != null and policy.per_room()
    return {"rooms": entries, "edges": edges, "current_id": current_id, "clock": clock,
        "bounds": bounds, "per_room": per_room,
        "move_cost": policy.move_cost("normal") if per_room else 0.0}


## Size of one grid step for a map of `span` grid cells in `area` px: as large
## as fits, at most `max_height` tall, ROOM_ASPECT times as wide as tall.
static func cell_unit(span: Vector2, area: Vector2, max_height: float) -> Vector2:
    var height: float = minf(max_height, minf(area.y / maxf(1.0, span.y),
        area.x / (maxf(1.0, span.x) * ROOM_ASPECT)))
    return Vector2(height * ROOM_ASPECT, height)


func _draw_map() -> void:
    if model.is_empty():
        return
    var view: Vector2 = canvas.get_viewport_rect().size
    canvas.draw_rect(Rect2(Vector2.ZERO, view), Color(0.02, 0.03, 0.06, 0.93))
    var font: Font = ThemeDB.fallback_font
    var close_hint: String = "%s / B: close" % InputBindings.hint("map") if InputBindings.is_gamepad() \
        else "%s / Esc: close" % InputBindings.hint("map")
    var clock_text: String = Collapse.format(float(model["clock"]))
    if bool(model.get("per_room", false)):
        clock_text += " (-%ds per door)" % roundi(float(model.get("move_cost", 0.0)))
    canvas.draw_string(font, Vector2(12, 8 + Accessibility.px(10)), "FLOOR MAP  |  CLOCK %s  |  %s"
        % [clock_text, close_hint], HORIZONTAL_ALIGNMENT_LEFT, -1.0, Accessibility.px(10),
        Color("#f2da99"))
    var bounds: Rect2i = model["bounds"]
    var span := Vector2(maxi(1, bounds.size.x), maxi(1, bounds.size.y))
    var top: float = 16.0 + float(Accessibility.px(10))
    var area := Rect2(Vector2(16, top), view - Vector2(32, top + 12.0))
    var unit: Vector2 = cell_unit(span, area.size, 36.0)
    var origin: Vector2 = (area.position + (area.size - span * unit) * 0.5).floor()
    var centers: Dictionary = {}
    for room in model["rooms"]:
        var grid: Vector2i = room["grid"]
        centers[int(room["id"])] = origin + (Vector2(grid - bounds.position) + Vector2(0.5, 0.5)) * unit
    for edge in model["edges"]:
        if not centers.has(int(edge["a"])) or not centers.has(int(edge["b"])):
            continue
        var a: Vector2 = centers[int(edge["a"])]
        var b: Vector2 = centers[int(edge["b"])]
        canvas.draw_line(a, b, Color("#56657a"), 1.0)
        if String(edge["label"]) != "":
            var label_size: int = Accessibility.px(8)
            var label_at: Vector2 = (a + b) * 0.5 + Vector2(-6 - 2 * maxi(0, String(edge["label"]).length() - 4), -2)
            canvas.draw_string_outline(font, label_at, String(edge["label"]),
                HORIZONTAL_ALIGNMENT_LEFT, -1.0, label_size, 3, Color(0, 0, 0, 0.85))
            canvas.draw_string(font, label_at, String(edge["label"]),
                HORIZONTAL_ALIGNMENT_LEFT, -1.0, label_size, Color.WHITE)
    var size: Vector2 = (unit * 0.62).floor()
    for room in model["rooms"]:
        var center: Vector2 = centers[int(room["id"])]
        var rect := Rect2((center - size * 0.5).floor(), size)
        var color: Color = KIND_COLORS.get(String(room["kind"]), Color("#788b9d"))
        if String(room["state"]) == "visited":
            canvas.draw_rect(rect, color)
        else:
            canvas.draw_rect(rect, Color(color, 0.18))
            canvas.draw_rect(rect, color, false, 1.0)
        if bool(room["current"]):
            canvas.draw_rect(rect.grow(2.0), Color.WHITE, false, 1.0)
        if String(room["icon"]) != "":
            var icon_size: int = Accessibility.px(9)
            canvas.draw_string(font, Vector2(rect.position.x, center.y + icon_size * 0.35),
                String(room["icon"]), HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, icon_size,
                Color("#101720"))
        if bool(room["cleared"]):
            canvas.draw_circle(rect.end - Vector2(3, 3), 1.5, Color("#a5d49b"))
