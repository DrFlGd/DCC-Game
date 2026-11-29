extends RefCounted
## Room geometry and the room-to-screen mapping (D-16, gameplay rework PR 2).
##
## Every room is 36x20 tiles of 16 px including a 1-tile wall ring: 576x320
## px, with a 34x18-tile (544x288 px) walkable interior. World coordinates
## start at the interior's top-left corner, so the walls sit just outside
## ARENA (-16..0 and ARENA.end..ARENA.end + 16). Doors are 2-tile gaps at the
## midpoint of each wall.
##
## The game renders on a 640x360 logical canvas (project.godot: canvas_items
## stretch, keep aspect, integer scaling), so on screen the room fills the
## canvas below a 40 px HUD strip with 32 px side margins:
##   walls   x 32..608, y 40..360
##   floor   x 48..592, y 56..344
## The window size only changes the integer scale of that canvas; it never
## changes the tile count.
const TILE_SIZE := 16
## Walkable interior in tiles (world grid cells 0..COLUMNS-1, 0..ROWS-1).
const COLUMNS := 34
const ROWS := 18
## Wall thickness in tiles and the full room including walls.
const WALL := 1
const ROOM_COLUMNS := COLUMNS + 2 * WALL
const ROOM_ROWS := ROWS + 2 * WALL
## Walkable interior in world px.
const ARENA := Rect2(0.0, 0.0, 544.0, 288.0)
## Wall ring width in world px.
const BORDER := 16.0
## Logical canvas size (project.godot display/window/size/viewport_*).
const CANVAS := Vector2(640.0, 360.0)
## Height of the HUD strip above the room on the canvas.
const HUD_TOP := 40.0
## Smallest window the game allows (one canvas at 1x).
const MIN_WINDOW := CANVAS
## Room midpoint (the corner shared by the four centre cells).
const MID := Vector2(272.0, 144.0)
## The two cells of each door, along its wall: columns for N/S, rows for W/E.
const DOOR_COLUMNS := [16, 17]
const DOOR_ROWS := [8, 9]
## The cell flood fills and reachability checks start from (just SE of MID).
const CENTER_CELL := Vector2i(17, 9)
## Door centres on the wall line, in world px.
const DOOR_CENTERS := {"N": Vector2(272.0, 0.0), "S": Vector2(272.0, 288.0),
    "W": Vector2(0.0, 144.0), "E": Vector2(544.0, 144.0)}


## The two walkable cells right inside door `direction` (N, E, S or W).
static func door_cells(direction: String) -> Array[Vector2i]:
    match direction:
        "N": return [Vector2i(DOOR_COLUMNS[0], 0), Vector2i(DOOR_COLUMNS[1], 0)]
        "S": return [Vector2i(DOOR_COLUMNS[0], ROWS - 1), Vector2i(DOOR_COLUMNS[1], ROWS - 1)]
        "W": return [Vector2i(0, DOOR_ROWS[0]), Vector2i(0, DOOR_ROWS[1])]
        "E": return [Vector2i(COLUMNS - 1, DOOR_ROWS[0]), Vector2i(COLUMNS - 1, DOOR_ROWS[1])]
    return []


## The two cells `depth` tiles inside door `direction` (0 = the door cells).
static func door_cells_inset(direction: String, depth: int) -> Array[Vector2i]:
    var inward: Vector2i = {"N": Vector2i.DOWN, "S": Vector2i.UP, "W": Vector2i.RIGHT,
        "E": Vector2i.LEFT}.get(direction, Vector2i.ZERO)
    var cells: Array[Vector2i] = []
    for cell in door_cells(direction):
        cells.append(cell + inward * depth)
    return cells


## Room placement on a canvas of `window_size` logical px. The scale is the
## largest whole number that fits the room and the HUD strip (1 on the
## 640x360 canvas); the room is centred horizontally under the HUD strip.
static func compute(window_size: Vector2) -> Dictionary:
    var view := Vector2(maxf(MIN_WINDOW.x, window_size.x), maxf(MIN_WINDOW.y, window_size.y))
    var scale: float = maxf(1.0, floorf(minf(view.x / CANVAS.x, view.y / CANVAS.y)))
    var block := Vector2(ARENA.size.x + BORDER * 2.0, ARENA.size.y + BORDER * 2.0 + HUD_TOP) * scale
    var corner := Vector2(floorf((view.x - block.x) * 0.5), floorf((view.y - block.y) * 0.5))
    var offset := corner + Vector2(BORDER, HUD_TOP + BORDER) * scale
    return {
        "viewport": view, "columns": COLUMNS, "rows": ROWS, "arena": ARENA,
        "center": ARENA.get_center(), "scale": scale, "offset": offset
    }


static func world_to_screen(point: Vector2, layout: Dictionary) -> Vector2:
    return Vector2(layout["offset"]) + point * float(layout["scale"])


static func screen_to_world(point: Vector2, layout: Dictionary) -> Vector2:
    return (point - Vector2(layout["offset"])) / float(layout["scale"])
