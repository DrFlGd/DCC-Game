extends SceneTree
## Playfield geometry (D-16, gameplay rework PR 2): the 640x360 canvas, the
## 36x20-tile room (34x18 walkable, 1-tile walls), door positions, and that
## every generated room of many seeds is fully reachable door to door.
## Run: godot --headless --path game --script res://tests/playfield_test.gd
const Layout = preload("res://scripts/room_layout.gd")
const Contents = preload("res://scripts/room_contents.gd")
const Generator = preload("res://scripts/floor_generator.gd")
const Settings = preload("res://scripts/core/settings.gd")
const Player = preload("res://scripts/player.gd")
## Seeds whose every room is generated and flood-filled.
const SEEDS := 12
const DIRECTIONS := ["N", "E", "S", "W"]
var failures := 0


func _initialize() -> void:
    _test_dimensions()
    _test_canvas()
    _test_doors()
    _test_reachability()
    if failures == 0:
        print("PASS: playfield (36x20 rooms, doors, %d seeds door-to-door reachable)" % SEEDS)
    quit(1 if failures > 0 else 0)


func check(condition: bool, detail: String) -> void:
    if not condition:
        failures += 1
        push_error("FAIL PLAYFIELD: " + detail)


func _test_dimensions() -> void:
    check(Layout.TILE_SIZE == 16 and Contents.TILE == 16.0, "16 px tiles")
    check(Layout.ROOM_COLUMNS == 36 and Layout.ROOM_ROWS == 20, "rooms are 36x20 tiles with walls")
    check(Layout.COLUMNS == 34 and Layout.ROWS == 18 and Contents.COLUMNS == 34
        and Contents.ROWS == 18, "34x18 walkable tiles")
    check(Layout.ARENA == Rect2(0, 0, 544, 288), "walkable interior is 544x288 px")
    check(Layout.ARENA.size + Vector2.ONE * Layout.BORDER * 2.0 == Vector2(576, 320),
        "room with walls is 576x320 px")
    check(Layout.MID == Layout.ARENA.get_center(), "MID is the room centre")
    for cell in [Vector2i(0, 0), Vector2i(33, 17)]:
        check(Contents.is_walkable(cell, {}), "corner cell %s is walkable" % str(cell))
    for cell in [Vector2i(-1, 0), Vector2i(34, 0), Vector2i(0, 18), Vector2i(0, -1)]:
        check(not Contents.is_walkable(cell, {}), "cell %s is outside (wall)" % str(cell))
    check(Contents.can_occupy(Vector2(538, 282), 5.5, {})
        and not Contents.can_occupy(Vector2(540, 282), 5.5, {}), "bodies stop at the east wall")


func _test_canvas() -> void:
    var width: int = int(ProjectSettings.get_setting("display/window/size/viewport_width"))
    var height: int = int(ProjectSettings.get_setting("display/window/size/viewport_height"))
    check(width == 640 and height == 360, "640x360 internal resolution")
    check(String(ProjectSettings.get_setting("display/window/stretch/scale_mode")) == "integer",
        "integer scaling")
    check(String(ProjectSettings.get_setting("display/window/stretch/aspect")) == "keep", "keep aspect")
    check(int(ProjectSettings.get_setting("display/window/size/window_width_override")) == 1280
        and int(ProjectSettings.get_setting("display/window/size/window_height_override")) == 720,
        "1280x720 default window")
    for preset in Settings.RESOLUTION_PRESETS:
        check(preset.x % 640 == 0 and preset.y % 360 == 0 and preset.x / 640 == preset.y / 360,
            "resolution preset %s is a whole multiple of 640x360" % str(preset))
    check(Settings.RESOLUTION_PRESETS.has(Settings.DEFAULT_RESOLUTION), "default is a preset")
    var layout: Dictionary = Layout.compute(Layout.CANVAS)
    check(Layout.world_to_screen(Vector2(-16, -16), layout) == Vector2(32, 40)
        and Layout.world_to_screen(Layout.ARENA.end + Vector2(16, 16), layout) == Vector2(608, 360),
        "room fills the canvas below a 40 px HUD strip with 32 px side margins")
    # Browser build: whole-number scaling unless it would waste the page.
    check(Settings.stretch_for(Vector2i(1280, 720)) == Window.CONTENT_SCALE_STRETCH_INTEGER
        and Settings.stretch_for(Vector2i(1300, 740)) == Window.CONTENT_SCALE_STRETCH_INTEGER,
        "web: whole-number scale when it fills the page")
    check(Settings.stretch_for(Vector2i(1366, 650)) == Window.CONTENT_SCALE_STRETCH_FRACTIONAL
        and Settings.stretch_for(Vector2i(500, 300)) == Window.CONTENT_SCALE_STRETCH_FRACTIONAL,
        "web: fractional scale when whole numbers would waste the page")


func _test_doors() -> void:
    var expected := {"N": [Vector2i(16, 0), Vector2i(17, 0)], "S": [Vector2i(16, 17), Vector2i(17, 17)],
        "W": [Vector2i(0, 8), Vector2i(0, 9)], "E": [Vector2i(33, 8), Vector2i(33, 9)]}
    for direction in DIRECTIONS:
        var cells: Array[Vector2i] = Contents.portal_cells(direction)
        check(str(cells) == str(expected[direction]),
            "%s door cells %s" % [direction, str(cells)])
        var mid: Vector2 = (Contents.cell_center(cells[0]) + Contents.cell_center(cells[1])) * 0.5
        var centre: Vector2 = Layout.DOOR_CENTERS[direction]
        check(is_equal_approx(mid.x, centre.x) if direction in ["N", "S"] else is_equal_approx(mid.y, centre.y),
            "%s door sits at the wall's midpoint" % direction)
    check(Layout.DOOR_CENTERS["N"] == Vector2(272, 0) and Layout.DOOR_CENTERS["S"] == Vector2(272, 288)
        and Layout.DOOR_CENTERS["W"] == Vector2(0, 144) and Layout.DOOR_CENTERS["E"] == Vector2(544, 144),
        "door centres on the wall lines")
    check(Player.door_crossed(Vector2(272, 2)) == "N" and Player.door_crossed(Vector2(272, 286)) == "S"
        and Player.door_crossed(Vector2(2, 144)) == "W" and Player.door_crossed(Vector2(542, 144)) == "E",
        "the crawler leaves through all four doors")
    check(Player.door_crossed(Vector2(250, 2)) == "" and Player.door_crossed(Vector2(2, 120)) == "",
        "the wall beside a door is not a doorway")


## Every room of SEEDS floors (all kinds, real obstacle counts and features):
## each linked door reaches every other linked door and the centre, and the
## obstacle count matches the kind's cap.
func _test_reachability() -> void:
    var config: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/prototype_rules.json"))
    var density: int = int(config.get("obstacle_count", Contents.DEFAULT_DENSITY))
    var caps: Dictionary = config.get("room_obstacle_caps", {})
    var rooms_checked := 0
    var obstacles := 0
    var normal_rooms := 0
    for i in range(SEEDS):
        var seed_value: int = 7000 + i * 37
        var floor: Dictionary = Generator.generate(seed_value, 22 + 4 * (i % 3), {"depth": 1 + i % 4})
        for room in floor["rooms"]:
            var links: Dictionary = room["neighbors"]
            var kind: String = String(room["kind"])
            var contents: Dictionary = Contents.generate(seed_value, int(room["id"]), links, kind,
                density, caps, {}, String(room.get("biome", "")))
            var blocked: Dictionary = contents["blocked"]
            rooms_checked += 1
            var label := "seed %d room %d (%s)" % [seed_value, int(room["id"]), kind]
            check(contents["props"].size() == Contents.density_for(kind, density, caps),
                "%s places its full obstacle count" % label)
            if kind == "normal":
                obstacles += contents["props"].size()
                normal_rooms += 1
            check(Contents.is_walkable(Layout.CENTER_CELL, blocked), "%s centre is open" % label)
            var reach: Dictionary = _flood(blocked, Layout.CENTER_CELL)
            for direction in links.keys():
                for cell in Contents.portal_cells(String(direction)):
                    check(reach.has(cell), "%s door %s cell %s reachable" % [label, direction, str(cell)])
            var doors: Array = links.keys()
            for a in range(doors.size()):
                for b in range(a + 1, doors.size()):
                    var path: Array[Vector2i] = Contents.find_path(blocked,
                        Contents.portal_cells(String(doors[a]))[0], Contents.portal_cells(String(doors[b]))[1])
                    check(not path.is_empty(), "%s door %s -> door %s" % [label, doors[a], doors[b]])
            for feature in contents["interactables"]:
                var cell: Vector2i = feature["cell"]
                var touches := false
                for step in Contents.DIRECTIONS:
                    touches = touches or reach.has(cell + step)
                check(touches, "%s %s can be reached" % [label, String(feature["kind"])])
    check(rooms_checked > SEEDS * 20, "checked %d rooms" % rooms_checked)
    check(normal_rooms > 0 and obstacles == normal_rooms * density,
        "normal rooms carry %d obstacles each" % density)


static func _flood(blocked: Dictionary, start: Vector2i) -> Dictionary:
    var seen: Dictionary = {start: true}
    var queue: Array[Vector2i] = [start]
    var index := 0
    while index < queue.size():
        var cell: Vector2i = queue[index]
        index += 1
        for step in Contents.DIRECTIONS:
            var next: Vector2i = cell + step
            if not seen.has(next) and Contents.is_walkable(next, blocked):
                seen[next] = true
                queue.append(next)
    return seen
