extends CanvasLayer
## Screen-space HUD overlay on the 640x360 canvas (D-16, gameplay rework PR 2).
##   Top strip (40 px, above the room): HP and stamina bars, level / XP / AC /
##   credits on the left; floor, room and foes, the newest message and the
##   crawler's statuses in the centre; the collapse clock and the minimap on
##   the right.
##   Left room margin: a column of compact slots (melee, ranged, active item,
##   the two skills, the selected consumable) with live bindings and
##   cooldown shades.
##   Over the room: the boss bar on the north wall, the ROOM CLEAR flourish in
##   the upper third, the interaction prompt near the bottom, pickup tooltips
##   and the gamepad reticle.
## The full loadout and stat detail live in the pause menu; the control hint
## lines left the HUD (controls screen and pause menu). hint_segments() stays
## for those screens.
## Reads RunState only; the message line is fed by `Events.message`. Game
## hides the HUD on the title screen.
## Drawn in immediate mode on a full-rect Control that ignores the mouse, so
## clicks still reach gameplay. Layer 5 keeps it under CharacterMenu (layer 10).
## Wave 3C: slot keys name the bindings of the last-used device
## (InputBindings.hint, Events.input_device_changed); text sizes follow the
## text_scale setting, panels turn opaque with outlined text in high
## contrast, the ROOM CLEAR border stops pulsing with reduced_flash, and the
## gamepad aim reticle is drawn here (`reticle`).
const RPG = preload("res://scripts/rpg_rules.gd")
const Layout = preload("res://scripts/room_layout.gd")
const FloorMap = preload("res://scripts/ui/floor_map.gd")
const Inventory = preload("res://scripts/inventory.gd")
const StatusSystem = preload("res://scripts/status_system.gd")
const SkillSystem = preload("res://scripts/skill_system.gd")
const InputBindings = preload("res://scripts/core/input_bindings.gd")
const Accessibility = preload("res://scripts/core/accessibility.gd")
## Tick counter colour thresholds (COLLAPSE_SYSTEM §8).
const TICKS_AMBER := 6
const TICKS_RED := 3
## D-16 overlay layout on the 640x360 canvas (logical px).
## Left edge of the HP / stamina block and the left edge of the centre column.
const LEFT_X := 4.0
const CENTER_LEFT := 160.0
## HP and stamina bar width.
const BAR_WIDTH := 96.0
## Minimap box (top-right), one floor-grid step in it (36:20 like a room), and
## the collapse clock widget left of it.
const MAP_SIZE := Vector2(76, 36)
const MAP_UNIT := Vector2(9, 5)
const CLOCK_WIDTH := 52.0
## Slot column in the left room margin.
const SLOT_SIZE := 26.0
const SLOT_GAP := 2.0
## Binding names too long for a slot corner.
const SHORT_KEYS := {"Mouse Left": "LMB", "Mouse Right": "RMB", "Mouse Middle": "MMB",
    "Space": "Spc", "Shift": "Shft", "Escape": "Esc", "Enter": "Ent", "Tab": "Tab"}

## Room-to-window mapping from Layout.compute(); Game keeps it current.
var layout: Dictionary = Layout.compute(Layout.CANVAS)
## Newest Events.message text and category.
var message := ""
var message_category := "info"
## Interaction prompt for the feature in reach (set by Game from RoomServices).
var prompt := ""
## Pickup under the crawler (ItemSystem.hover, set by Game); its tooltip is
## drawn at 1.5x above it (COMBAT_AND_RPG §12).
var hover: Dictionary = {}
## Gamepad aim reticle in world px (Vector2.INF hides it; set by Game, 3C).
var reticle := Vector2.INF
## The aim snapped to an enemy (aim assist): the reticle closes up.
var reticle_assisted := false
var canvas: Control
## Seconds left on the "ROOM CLEAR" flourish (show_room_clear, Wave 2D).
var room_clear_left := 0.0
## PR 4: the wave banner ("WAVE 2/3", "FINAL WAVE") and its seconds left.
var banner_text := ""
var banner_left := 0.0
## Wave 3E: the Companion node while the prototype is on (set by Game), else null.
var companion = null
const ROOM_CLEAR_SECONDS := 1.1
const BANNER_SECONDS := 1.0
const WaveDirector = preload("res://scripts/wave_director.gd")
const Waves = preload("res://scripts/waves.gd")


func _ready() -> void:
    layer = 5
    canvas = Control.new()
    canvas.name = "Canvas"
    canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
    canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    canvas.draw.connect(_draw_hud)
    add_child(canvas)
    Events.message.connect(_on_message)
    Events.input_device_changed.connect(func(_device): refresh())
    Events.settings_changed.connect(func(_values): refresh())


func _process(delta: float) -> void:
    room_clear_left = maxf(0.0, room_clear_left - delta)
    banner_left = maxf(0.0, banner_left - delta)
    refresh()


## Starts the ~1 s "ROOM CLEAR" flourish (DoorLock calls it on a locking room's clear).
func show_room_clear() -> void:
    room_clear_left = ROOM_CLEAR_SECONDS
    refresh()


## PR 4: a short banner over the room (WaveDirector: "WAVE 2/3", "FINAL WAVE").
func show_banner(text: String) -> void:
    banner_text = text
    banner_left = BANNER_SECONDS
    refresh()


func refresh() -> void:
    if canvas != null:
        canvas.queue_redraw()


func _on_message(text: String, category: String) -> void:
    message = text
    message_category = category
    refresh()


func _draw_hud() -> void:
    if RunState.floor.is_empty():
        return
    var view: Vector2 = layout["viewport"]
    _draw_status(view)
    _draw_minimap(view)
    _draw_clock(view)
    _draw_boss_bar(view)
    _draw_grace_vignette(view)
    _draw_slots(view)
    _draw_tooltip()
    _draw_reticle()
    _draw_prompt(view)
    _draw_room_clear(view)
    _draw_banner(view)


# --- Top strip (D-16) -----------------------------------------------------------

## Left: HP and stamina bars, level, XP, AC and credits. Centre: floor, room
## and foes, the newest message and the crawler's statuses. The strip is
## STRIP_HEIGHT px tall; rows move down with the text size.
func _draw_status(view: Vector2) -> void:
    var row: float = Accessibility.text_scale()
    var ratio: float = clampf(float(maxi(0, RunState.hp)) / float(maxi(1, RunState.max_hp)), 0.0, 1.0)
    var label_width: float = ceilf(ThemeDB.fallback_font.get_string_size("HP",
        HORIZONTAL_ALIGNMENT_LEFT, -1.0, Accessibility.px(8)).x) + 3.0
    var bar := Rect2(Vector2(LEFT_X + maxf(14.0, label_width), 4.0), Vector2(BAR_WIDTH, 9.0))
    _text("HP", Vector2(LEFT_X, bar.end.y - 1.0), 8, Color("#ff9a9a"))
    canvas.draw_rect(bar.grow(1.0), Color("#0b0f16"))
    canvas.draw_rect(Rect2(bar.position, Vector2(bar.size.x * ratio, bar.size.y)),
        Color("#d4434b") if ratio > 0.3 else Color("#ff2a35"))
    _text_box("%d/%d" % [maxi(0, RunState.hp), RunState.max_hp], Vector2(bar.position.x,
        bar.end.y - 1.0), bar.size.x, 8, Color.WHITE, true)
    _draw_stamina_bar(Vector2(bar.position.x, bar.end.y + 3.0))
    _draw_companion_pip(Vector2(bar.end.x + 18.0, bar.end.y + 3.0))
    var level: int = RunState.level
    _fit("LV %d  XP %d/%s  AC %d  %d cr" % [level, RunState.xp,
        str(RPG.next_level_xp(level)) if level < 20 else "MAX", RunState.ac,
        int(Inventory.describe()["credits"])], Vector2(LEFT_X, 22.0 + 12.0 * row),
        CENTER_LEFT - LEFT_X - 6.0, 8, Color("#c9d6e6"))
    var room: Dictionary = RunState.floor["rooms"][RunState.current_room_id]
    var foes: int = 0
    for foe in RunState.current_room().get("enemies", []):
        if int(foe.get("hp", 0)) > 0:
            foes += 1
    # PR 4: the wave counter ("WAVE 2/3") while a multi-wave room is running.
    var wave: String = WaveDirector.label_for(RunState.current_room())
    var pending: bool = Waves.hostiles_remaining(RunState.current_room())
    var title: String = "FLOOR %d/%d  ·  ROOM %d %s  ·  %s%s" % [RunState.depth,
        int(RunState.config.get("run", {}).get("target_depth", 6)), RunState.current_room_id,
        String(room["kind"]).replace("_", " ").to_upper(),
        "" if wave == "" or not pending else wave + "  ·  ", room_status(RunState.current_room(), foes)]
    var width: float = _center_right(view) - CENTER_LEFT
    _fit_centered(title, Vector2(CENTER_LEFT, 12.0 * row), width, 10, Color("#f2da99"))
    _fit_centered(message, Vector2(CENTER_LEFT, 12.0 * row + 11.0 * row), width, 8,
        Color("#eccba6"))
    var statuses: String = status_line()
    if statuses != "":
        _fit_centered(statuses, Vector2(CENTER_LEFT, 12.0 * row + 21.0 * row), width, 8,
            Color("#c9e3ff"))


## The title strip's room status: "N FOES", "INCOMING" while only spawn
## telegraphs remain, "RING THE ALTAR" in an unarmed challenge room, "CLEAR".
static func room_status(state: Dictionary, foes: int) -> String:
    if foes > 0:
        return "%d FOE%s" % [foes, "" if foes == 1 else "S"]
    if not Waves.armed(state) and Waves.pending(state) > 0:
        return "RING THE ALTAR"
    if Waves.hostiles_remaining(state):
        return "INCOMING"
    return "CLEAR"


## The crawler's statuses as one short line ("" when none).
static func status_line() -> String:
    var parts: PackedStringArray = []
    var ids: Array = RunState.statuses.keys()
    ids.sort()
    for status_id in ids:
        var instance: Dictionary = RunState.statuses[status_id]
        var label: String = "%s %.1fs" % [String(status_id).capitalize(), float(instance["remaining"])]
        if int(instance.get("stacks", 1)) > 1:
            label += " x%d" % int(instance["stacks"])
        if status_id == "shielded":
            label = "Shield %d" % int(instance.get("magnitude", 0))
        parts.append(label)
    return ", ".join(parts)


## Right edge of the strip's centre column (left of the clock widget).
func _center_right(view: Vector2) -> float:
    return view.x - MAP_SIZE.x - CLOCK_WIDTH - 12.0


# --- Control hints and reticle (Wave 3C) ---------------------------------------

## Hint segments for `device` (the current one by default): [primary, secondary].
## Bindings come from the live Input Map, so remapped controls show up here.
## D-16: the HUD no longer draws them (the controls screen and the pause menu
## list the bindings); they stay for those screens and the tests.
static func hint_segments(device: String = "") -> Array:
    var key := func(action: String) -> String: return InputBindings.hint(action, device)
    var pad: bool = (InputBindings.device if device == "" else device) == InputBindings.GAMEPAD
    var primary: PackedStringArray = [
        "%s: move" % InputBindings.move_hint(device), "%s: aim" % InputBindings.aim_hint(device),
        "%s: shoot" % key.call("fire"), "%s: melee" % key.call("melee"),
        "%s: dodge" % key.call("dodge"), "%s: interact" % key.call("interact"),
        "%s: item" % key.call("use_item"),
        "%s/%s: belt" % [key.call("use_consumable"), key.call("next_consumable")],
        "%s/%s: skills" % [key.call("use_skill_1"), key.call("use_skill_2")]]
    var secondary: PackedStringArray = ["%s: pause / stats" % key.call("pause"),
        "%s: map" % key.call("map"), "%s: log" % key.call("toggle_log")]
    if not pad:
        secondary.append("R: replay")
        secondary.append("N: new seed")
    return [primary, secondary]


## Greedy word-wrap of `segments` joined by " | " into lines of at most
## `max_width` px at `font_size`.
static func wrap_segments(segments: PackedStringArray, max_width: float, font_size: int) -> PackedStringArray:
    var font: Font = ThemeDB.fallback_font
    var lines: PackedStringArray = []
    var line := ""
    for segment in segments:
        var candidate: String = segment if line == "" else line + " | " + segment
        if line != "" and font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
                font_size).x > max_width:
            lines.append(line)
            line = segment
        else:
            line = candidate
    if line != "":
        lines.append(line)
    return lines


## Gamepad aim reticle: a ring with four ticks at Player.reticle_point(); it
## tightens and turns gold while aim assist holds a target.
func _draw_reticle() -> void:
    if reticle == Vector2.INF:
        return
    var at: Vector2 = Layout.world_to_screen(reticle, layout)
    var scale: float = float(layout.get("scale", 1.0))
    var radius: float = (5.0 if reticle_assisted else 7.0) * scale
    var color := Color("#ffd86b") if reticle_assisted else Color("#e8f4ff")
    canvas.draw_arc(at, radius, 0.0, TAU, 24, Color(0, 0, 0, 0.7), 2.0)
    canvas.draw_arc(at, radius, 0.0, TAU, 24, color, 1.0)
    for direction in [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]:
        canvas.draw_line(at + direction * (radius + 1.0), at + direction * (radius + 4.0 * scale),
            color, 1.0)


## Stamina pool (Wave 2D): a thin bar under the HP bar; amber when a dodge
## (35) is not affordable. Self-contained: reads RunState only.
func _draw_stamina_bar(origin: Vector2) -> void:
    var width: float = BAR_WIDTH
    var maximum: float = maxf(1.0, RunState.max_stamina)
    var ratio: float = clampf(RunState.stamina / maximum, 0.0, 1.0)
    var cost: float = float(RunState.config.get("feel", {}).get("dodge", {}).get("cost", 35.0))
    var fill := Color("#6fd3a0") if RunState.stamina >= cost else Color("#d9a441")
    canvas.draw_rect(Rect2(origin - Vector2(1, 1), Vector2(width + 2, 5)), Color("#0b0f16"))
    canvas.draw_rect(Rect2(origin, Vector2(width * ratio, 3)), fill)
    var tick: float = width * clampf(cost / maximum, 0.0, 1.0)
    for i in range(1, int(maximum / maxf(1.0, cost)) + 1):
        canvas.draw_line(origin + Vector2(tick * i, 0), origin + Vector2(tick * i, 3),
            Color(0, 0, 0, 0.6), 1.0)
    _text("ST", Vector2(LEFT_X, origin.y + 4.0), 6, Color("#a7cfcb"))


## Wave 3E: a small companion HP pip right of the stamina bar (amber bar,
## STAY marker, DOWN with the revive progress while downed).
func _draw_companion_pip(origin: Vector2) -> void:
    if companion == null:
        return
    var info: Dictionary = companion.hud_info()
    if info.is_empty():
        return
    var width := 24.0
    canvas.draw_rect(Rect2(origin - Vector2(1, 1), Vector2(width + 2, 5)), Color("#0b0f16"))
    if String(info["state"]) == "downed":
        canvas.draw_rect(Rect2(origin, Vector2(width * float(info["revive"]), 3)), Color("#ffe08a"))
        _text("DOWN", origin + Vector2(width + 3, 4), 6, Color("#ff8a7a"))
        return
    var ratio: float = clampf(float(info["hp"]) / float(maxi(1, int(info["max_hp"]))), 0.0, 1.0)
    canvas.draw_rect(Rect2(origin, Vector2(width * ratio, 3)), Color("#e7b25b"))
    _text("PAL" if String(info["mode"]) == "follow" else "STAY", origin + Vector2(width + 3, 4), 6,
        Color("#a7cfcb"))


## "ROOM CLEAR" banner over the room's upper third with a gold border pulse.
func _draw_room_clear(view: Vector2) -> void:
    if room_clear_left <= 0.0:
        return
    var t: float = 1.0 - room_clear_left / ROOM_CLEAR_SECONDS
    var alpha: float = clampf(minf(t * 6.0, room_clear_left * 3.0), 0.0, 1.0)
    var scale: float = 1.0 + 0.25 * maxf(0.0, 1.0 - t * 5.0)
    var size: int = Accessibility.px(22.0 * scale)
    var text := "ROOM CLEAR"
    var font: Font = ThemeDB.fallback_font
    var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
    var at := Vector2(roundf((view.x - width) * 0.5), roundf(Layout.HUD_TOP + 58.0 + size * 0.5))
    canvas.draw_rect(Rect2(Vector2(0, at.y - size - 4), Vector2(view.x, size + 12)),
        Color(0.05, 0.04, 0.02, 0.55 * alpha))
    var border := Color(1.0, 0.84, 0.35, 0.8 * alpha * Accessibility.steady(0.6 + 0.4 * sin(t * 18.0), 0.8))
    canvas.draw_rect(Rect2(Vector2(1, 1), view - Vector2(2, 2)), border, false, 2.0)
    canvas.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, 3,
        Color(0.1, 0.06, 0.0, alpha))
    canvas.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size,
        Color(1.0, 0.86, 0.4, alpha))


## PR 4: the wave banner, a slimmer cousin of ROOM CLEAR (no border pulse),
## across the middle of the room so the announcer toasts never cover it.
func _draw_banner(view: Vector2) -> void:
    if banner_left <= 0.0 or room_clear_left > 0.0:
        return
    var t: float = 1.0 - banner_left / BANNER_SECONDS
    var alpha: float = clampf(minf(t * 8.0, banner_left * 4.0), 0.0, 1.0)
    var size: int = Accessibility.px(16.0 * (1.0 + 0.2 * maxf(0.0, 1.0 - t * 6.0)))
    var font: Font = ThemeDB.fallback_font
    var width: float = font.get_string_size(banner_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
    # Mid-room, below the announcer toasts that stack from the top strip.
    var at := Vector2(roundf((view.x - width) * 0.5), roundf(view.y * 0.5 + size * 0.35))
    canvas.draw_rect(Rect2(Vector2(0, at.y - size - 2), Vector2(view.x, size + 8)),
        Color(0.08, 0.01, 0.03, 0.5 * alpha))
    canvas.draw_string_outline(font, at, banner_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, 3,
        Color(0.1, 0.0, 0.02, alpha))
    canvas.draw_string(font, at, banner_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size,
        Color(1.0, 0.45, 0.45, alpha))


## HP bar for a live boss in the current room (any enemy with "boss": true)
## with its phase in Roman numerals, laid over the room's north wall.
## Self-contained: reads RunState only.
func _draw_boss_bar(view: Vector2) -> void:
    var boss: Dictionary = {}
    for foe in RunState.current_room().get("enemies", []):
        if bool(foe.get("boss", false)) and int(foe["hp"]) > 0:
            boss = foe
            break
    if boss.is_empty():
        return
    var width := 220.0
    var height: float = maxf(10.0, float(Accessibility.px(8)) + 2.0)
    var origin := Vector2(floorf(view.x * 0.5 - width * 0.5), Layout.HUD_TOP + 3.0)
    var ratio: float = clampf(float(boss["hp"]) / float(maxi(1, int(boss["max_hp"]))), 0.0, 1.0)
    canvas.draw_rect(Rect2(origin - Vector2(1, 1), Vector2(width + 2, height + 2)), Color("#0b0f16"))
    canvas.draw_rect(Rect2(origin, Vector2(width * ratio, height)), Color("#b8323c"))
    if int(boss.get("shield", 0)) + int(boss.get("ward", 0)) > 0:
        canvas.draw_rect(Rect2(origin + Vector2(0, height - 2), Vector2(width, 2)), Color("#7fc4ff"))
    var phase: int = int(boss.get("phase", 0))
    var label: String = "%s  %s" % [String(boss.get("name", "Boss")).to_upper(),
        "I".repeat(phase + 1) if phase < 3 else str(phase + 1)]
    _text_box(label, origin + Vector2(0, height - 2), width, 8, Color.WHITE, true)


# --- Ability and item slots (D-16) ------------------------------------------------

## The slot column in the left room margin, bottom-up: belt (C), skills
## (Z, X), active item (Q), ranged (R) and melee (M) weapons. Each slot shows
## its live binding, a two-letter tag in the item's colour and a cooldown
## shade; full names live in the pause menu's inventory page.
func _draw_slots(view: Vector2) -> void:
    var model: Dictionary = Inventory.describe()
    var entries: Array = []
    for slot in ["melee", "ranged"]:
        var weapon: Dictionary = model[slot]
        entries.append({"key": InputBindings.hint("melee" if slot == "melee" else "fire"),
            "tag": tag_for(String(weapon.get("name", "-"))), "name": String(weapon.get("name", "-")), "color": weapon.get("color", Color.WHITE),
            "fill": 1.0, "corner": "", "empty": false})
    var active: Dictionary = model["active"]
    if active.is_empty():
        entries.append({"key": InputBindings.hint("use_item"), "tag": "", "color": Color.WHITE,
            "fill": 1.0, "corner": "", "empty": true})
    else:
        var fraction: float = float(active["fraction"])
        entries.append({"key": InputBindings.hint("use_item"), "tag": tag_for(String(active["name"])), "name": String(active["name"]),
            "color": active.get("color", Color.WHITE), "fill": fraction,
            "corner": str(int(active["charges"])) if int(active["max_charges"]) > 1
                or int(active["charges"]) <= 0 else "", "empty": false})
    for entry in SkillSystem.describe_slots():
        var slot_index: int = int(entry.get("slot", 0))
        var key: String = InputBindings.hint(SkillSystem.SLOT_ACTIONS[slot_index]) \
            if slot_index < SkillSystem.SLOT_ACTIONS.size() else String(entry["key"])
        if String(entry["id"]) == "":
            entries.append({"key": key, "tag": "", "color": Color.WHITE, "fill": 1.0,
                "corner": "", "empty": true})
            continue
        var left: float = float(entry["cooldown_left"])
        var fill: float = 1.0 if left <= 0.0 \
            else clampf(1.0 - left / maxf(0.01, float(entry["cooldown"])), 0.0, 1.0)
        entries.append({"key": key, "tag": tag_for(String(entry["name"])), "name": String(entry["name"]),
            "color": Color.WHITE if bool(entry["affordable"]) else Color("#7d8b99"), "fill": fill,
            "corner": "%d" % ceili(left) if left > 0.0 else "", "empty": false})
    var belt: Array = model["consumables"]
    var selected: int = int(model["selected"])
    if selected < belt.size():
        var item: Dictionary = belt[selected]
        entries.append({"key": InputBindings.hint("use_consumable"), "tag": tag_for(String(item["name"])), "name": String(item["name"]),
            "color": item.get("color", Color.WHITE), "fill": 1.0,
            "corner": "x%d" % int(item["count"]), "empty": false,
            "pips": [selected, belt.size()]})
    else:
        entries.append({"key": InputBindings.hint("use_consumable"), "tag": "", "color": Color.WHITE,
            "fill": 1.0, "corner": "", "empty": true})
    _unique_tags(entries)
    var size: float = SLOT_SIZE
    var x: float = floorf((Layout.world_to_screen(Vector2.ZERO, layout).x - Layout.BORDER
        * float(layout.get("scale", 1.0)) - size) * 0.5)
    x = maxf(2.0, x)
    var y: float = view.y - 2.0 - float(entries.size()) * (size + SLOT_GAP) + SLOT_GAP
    if RunState.skill_points > 0:
        _text_box("+%d" % RunState.skill_points, Vector2(x, y - 3.0), size, 7, Color("#a9e7c5"), true)
    for entry in entries:
        _draw_slot(Rect2(Vector2(x, y), Vector2(size, size)), entry)
        y += size + SLOT_GAP


func _draw_slot(rect: Rect2, entry: Dictionary) -> void:
    _panel(rect, Color(0.06, 0.08, 0.12, 0.88))
    var fill: float = clampf(float(entry.get("fill", 1.0)), 0.0, 1.0)
    if fill < 1.0:
        canvas.draw_rect(Rect2(rect.position, Vector2(rect.size.x, rect.size.y * (1.0 - fill))),
            Color(0.0, 0.0, 0.0, 0.6))
    var edge: Color = Color("#2c3a4c") if bool(entry["empty"]) else Color(entry["color"], 0.8)
    if fill >= 1.0 and not bool(entry["empty"]):
        canvas.draw_rect(rect, edge, false, 1.0)
    else:
        canvas.draw_rect(rect, Color("#2c3a4c"), false, 1.0)
    _text(_short_key(String(entry["key"])), rect.position + Vector2(2, 7), 6, Color("#9fb2c4"))
    if not bool(entry["empty"]):
        _text_box(String(entry["tag"]), rect.position + Vector2(0, 19), rect.size.x, 9,
            entry["color"], true)
    else:
        _text_box("-", rect.position + Vector2(0, 18), rect.size.x, 8, Color("#4f5d6c"))
    if String(entry["corner"]) != "":
        var font: Font = ThemeDB.fallback_font
        var corner: String = String(entry["corner"])
        var width: float = font.get_string_size(corner, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
            Accessibility.px(6)).x
        _text(corner, rect.end - Vector2(width + 2.0, 2.0), 6, Color("#ffd86b"))
    if entry.has("pips"):
        var pips: Array = entry["pips"]
        for i in range(mini(int(pips[1]), 6)):
            canvas.draw_rect(Rect2(rect.position + Vector2(2.0 + 3.0 * i, rect.size.y - 3.0),
                Vector2(2, 1)), Color("#fff1a7") if i == int(pips[0]) else Color("#5a6878"))


## Two-letter tag for an item or skill name: the initials of its first and
## last words ("Complimentary Crowbar" -> "CC"), or the first two letters.
static func tag_for(name: String) -> String:
    var words: PackedStringArray = []
    for word in name.replace("-", " ").split(" ", false):
        if word.length() > 0 and word[0].to_upper() != word[0].to_lower():
            words.append(word)
    if words.is_empty():
        return name.substr(0, 2).to_upper()
    if words.size() == 1:
        return words[0].substr(0, 2).to_upper()
    return (words[0][0] + words[words.size() - 1][0]).to_upper()


## Gives a slot whose tag repeats an earlier slot's tag ("SP" for both Staple
## Pistol and Sidestep) the first other candidate from tag_candidates.
static func _unique_tags(entries: Array) -> void:
    var taken: Dictionary = {}
    for entry in entries:
        if bool(entry["empty"]):
            continue
        if taken.has(entry["tag"]):
            for candidate in tag_candidates(String(entry.get("name", ""))):
                if not taken.has(candidate):
                    entry["tag"] = candidate
                    break
        taken[entry["tag"]] = true


## Fallback two-letter tags for `name`, in order: first two letters of each
## word, then the first letter with each later letter.
static func tag_candidates(name: String) -> PackedStringArray:
    var letters: String = ""
    var result: PackedStringArray = []
    for word in name.replace("-", " ").split(" ", false):
        if word.length() >= 2:
            result.append(word.substr(0, 2).to_upper())
        letters += word
    for i in range(1, letters.length()):
        if letters[i].to_upper() != letters[i].to_lower():
            result.append((letters[0] + letters[i]).to_upper())
    return result


## Binding names shortened to fit a slot corner ("Mouse Left" -> "LMB").
static func _short_key(key: String) -> String:
    var short: String = String(SHORT_KEYS.get(key, key))
    return short if short.length() <= 5 else short.substr(0, 5)


static func _recharge_text(active: Dictionary) -> String:
    var left: float = maxf(0.0, float(active["cooldown"]) - float(active["progress"]))
    match String(active["unit"]):
        "rooms_cleared":
            return "recharge: %d room%s" % [ceili(left), "" if ceili(left) == 1 else "s"]
        "floors":
            return "recharge: %d floor%s" % [ceili(left), "" if ceili(left) == 1 else "s"]
    return "recharge: %.1fs" % left


## Hover tooltip for the pickup under the crawler: name in rarity colour, kind
## and description, above the pickup (below it near the top of the room).
func _draw_tooltip() -> void:
    if hover.is_empty():
        return
    var id: String = String(hover["id"])
    var info: Dictionary = {"name": "Sponsor Loot Box", "rarity": "epic", "kind": "crate",
        "description": "Two rewards inside, never common. Opening it is mandatory for the ratings.",
        "color": Inventory.RARITY_COLORS["epic"]} if id == "loot_box" else Inventory.label(id)
    var font: Font = ThemeDB.fallback_font
    var width := 180.0
    var anchor: Vector2 = Layout.world_to_screen(Vector2(hover["pos"]), layout)
    var description: String = String(info["description"])
    var body: int = Accessibility.px(8)
    var row: float = Accessibility.text_scale()
    var text_height: float = font.get_multiline_string_size(description,
        HORIZONTAL_ALIGNMENT_LEFT, width - 10.0, body).y
    var height: float = 26.0 * row + text_height + 4.0
    var view: Vector2 = layout["viewport"]
    var top: float = anchor.y - height - 12.0
    if top < Layout.HUD_TOP + 2.0:
        top = anchor.y + 12.0
    var at := Vector2(clampf(anchor.x - width * 0.5, 2.0, view.x - width - 2.0),
        clampf(top, Layout.HUD_TOP + 2.0, view.y - height - 2.0))
    _panel(Rect2(at, Vector2(width, height)), Color(0.05, 0.07, 0.1, 0.92))
    canvas.draw_rect(Rect2(at, Vector2(width, height)), info["color"], false, 1.0)
    canvas.draw_string(font, at + Vector2(5, 11 * row), String(info["name"]), HORIZONTAL_ALIGNMENT_LEFT,
        width - 10.0, Accessibility.px(10), info["color"])
    var count: int = int(hover.get("count", 1))
    canvas.draw_string(font, at + Vector2(5, 21 * row), "%s %s%s" % [String(info["rarity"]).to_upper(),
        String(info["kind"]), " x%d" % count if count > 1 else ""], HORIZONTAL_ALIGNMENT_LEFT,
        -1.0, Accessibility.px(7), Color("#a7b4c2"))
    canvas.draw_multiline_string(font, at + Vector2(5, 30 * row), description, HORIZONTAL_ALIGNMENT_LEFT,
        width - 10.0, body, -1, Color("#e5eafa"))


## Draws `value` clipped to `max_width` (an ellipsis when it does not fit).
func _fit(value: String, position: Vector2, max_width: float, font_size: int, color: Color) -> void:
    _text(_clip(value, max_width, font_size), position, font_size, color)


## `value` centred in [position.x, position.x + width], clipped to it.
func _fit_centered(value: String, position: Vector2, width: float, font_size: int, color: Color) -> void:
    _text_box(_clip(value, width, font_size), position, width, font_size, color)


static func _clip(value: String, max_width: float, font_size: int) -> String:
    var font: Font = ThemeDB.fallback_font
    var text: String = value
    while text.length() > 3 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
            Accessibility.px(font_size)).x > max_width:
        text = text.substr(0, text.length() - 2)
    if text != value:
        text = text.substr(0, text.length() - 1) + "…"
    return text


# --- Collapse clock widget (Wave 2E) -------------------------------------------

## Colour of the tick counter: amber at <= 6, red at <= 3.
static func ticks_color(ticks: int) -> Color:
    if ticks <= TICKS_RED:
        return Color("#ff6b6b")
    if ticks <= TICKS_AMBER:
        return Color("#ffc15e")
    return Color("#f2da99")


## Tick counter left of the minimap; during grace a large red countdown and a
## remaining-grace bar replace it.
func _draw_clock(view: Vector2) -> void:
    var origin := Vector2(view.x - MAP_SIZE.x - CLOCK_WIDTH - 6.0, 2.0)
    var size := Vector2(CLOCK_WIDTH, MAP_SIZE.y)
    var grace: Dictionary = RunState.grace
    if bool(grace.get("active", false)):
        var remaining: float = float(grace.get("remaining", 0.0))
        var duration: float = maxf(0.01, float(grace.get("duration", 1.0)))
        _panel(Rect2(origin, size), Color(0.25, 0.02, 0.03, 0.92))
        _text("COLLAPSE IN", origin + Vector2(4, 8), 6, Color("#ffb3b3"))
        _text("%.1f" % remaining, origin + Vector2(4, 28), 18, Color("#ff3b3b"))
        canvas.draw_rect(Rect2(origin + Vector2(4, size.y - 5), Vector2(size.x - 8, 3)), Color("#3a0a0d"))
        canvas.draw_rect(Rect2(origin + Vector2(4, size.y - 5),
            Vector2((size.x - 8) * remaining / duration, 3)), Color("#ff3b3b"))
        return
    _panel(Rect2(origin, size), Color("#222c39"))
    _text("COLLAPSE", origin + Vector2(4, 8), 6, Color("#dce6f0"))
    var font: Font = ThemeDB.fallback_font
    var ticks: String = str(RunState.ticks)
    var number: int = 20 if Accessibility.text_scale() <= 1.0 else 16
    _text(ticks, origin + Vector2(4, 31), number, ticks_color(RunState.ticks))
    var budget: int = int(RunState.floor.get("budget", 0))
    if budget > 0:
        var label: String = "/%d" % budget
        var width: float = font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
            Accessibility.px(8)).x
        var used: float = font.get_string_size(ticks, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
            Accessibility.px(number)).x
        # The budget only shows when it fits beside the count (large text drops it).
        if 4.0 + used + 2.0 + width + 3.0 <= size.x:
            _text(label, origin + Vector2(size.x - width - 3.0, 31), 8, Color("#a7b4c2"))


## Red dust vignette while grace runs; it thickens as time runs out.
func _draw_grace_vignette(view: Vector2) -> void:
    var grace: Dictionary = RunState.grace
    if not bool(grace.get("active", false)):
        return
    var urgency: float = 1.0 - float(grace.get("remaining", 0.0)) \
        / maxf(0.01, float(grace.get("duration", 1.0)))
    var edge: float = 6.0 + 16.0 * urgency
    var tint := Color(0.55, 0.05, 0.05, 0.22 + 0.25 * urgency)
    canvas.draw_rect(Rect2(Vector2.ZERO, Vector2(view.x, edge)), tint)
    canvas.draw_rect(Rect2(Vector2(0, view.y - edge), Vector2(view.x, edge)), tint)
    canvas.draw_rect(Rect2(Vector2(0, edge), Vector2(edge, view.y - edge * 2.0)), tint)
    canvas.draw_rect(Rect2(Vector2(view.x - edge, edge), Vector2(edge, view.y - edge * 2.0)), tint)


## Interaction prompt, centred near the bottom of the room.
func _draw_prompt(view: Vector2) -> void:
    if prompt == "":
        return
    var font: Font = ThemeDB.fallback_font
    var size: int = Accessibility.px(9)
    var text: String = _clip(prompt, view.x - 120.0, 9)
    var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
    var baseline: float = view.y - 30.0
    var at := Vector2(roundf((view.x - width) * 0.5), baseline)
    _panel(Rect2(at + Vector2(-6, -size - 1), Vector2(width + 12, size + 6)),
        Color(0.05, 0.07, 0.1, 0.88))
    _text(text, at, 9, Color("#fff1a7"))


## Top-right minimap: the rooms around the current room, which sits in the
## middle, at a fixed MAP_UNIT per grid step in the room's 36:20 proportions.
## Visited rooms are filled in their kind colour (current room white), rooms
## next to a visited room are outlines (in their kind colour when the floor map
## reveals it: boss, exit, guild hall), the exit is always shown, and lines
## mark the doors of visited rooms (PROCEDURAL_GENERATION §7).
func _draw_minimap(view: Vector2) -> void:
    var floor_data: Dictionary = RunState.floor
    var map_origin := Vector2(view.x - MAP_SIZE.x - 2.0, 2.0)
    var box := Rect2(map_origin, MAP_SIZE)
    _panel(box, Color("#222c39"))
    var rooms: Array = floor_data["rooms"]
    var here: Vector2i = rooms[RunState.current_room_id]["grid"]
    var centre: Vector2 = (box.get_center() - MAP_UNIT * 0.5).floor()
    var inner: Rect2 = box.grow(-2.0)
    var exit_id: int = int(floor_data["exit_id"])
    var scouted: Dictionary = {}
    for id in RunState.visited.keys():
        for neighbor in rooms[int(id)]["neighbors"].values():
            if not RunState.visited.has(int(neighbor)):
                scouted[int(neighbor)] = true
    for room in rooms:
        var id: int = int(room["id"])
        if not RunState.visited.has(id):
            continue
        var from: Vector2 = centre + Vector2(Vector2i(room["grid"]) - here) * MAP_UNIT + MAP_UNIT * 0.5
        for neighbor in room["neighbors"].values():
            var other: int = int(neighbor)
            if other > id or not RunState.visited.has(other):
                var to: Vector2 = centre + Vector2(Vector2i(rooms[other]["grid"]) - here) \
                    * MAP_UNIT + MAP_UNIT * 0.5
                if inner.has_point(from) and inner.has_point(to):
                    canvas.draw_line(from.floor(), to.floor(), Color("#4a5869"), 1.0)
    for room in rooms:
        var id: int = int(room["id"])
        var visited: bool = RunState.visited.has(id)
        if not visited and not scouted.has(id) and id != exit_id:
            continue
        var at: Vector2 = centre + Vector2(Vector2i(room["grid"]) - here) * MAP_UNIT
        var rect: Rect2 = Rect2(at + Vector2(1, 1), MAP_UNIT - Vector2(2, 2)).intersection(inner)
        if rect.size.x <= 0.0 or rect.size.y <= 0.0:
            continue
        var kind: String = String(room["kind"])
        var color: Color = FloorMap.KIND_COLORS.get(kind, Color("#788b9d"))
        if id == RunState.current_room_id:
            color = Color.WHITE
        if visited or id == exit_id:
            canvas.draw_rect(rect, color)
        else:
            var revealed: bool = FloorMap.REVEALED_WHEN_SCOUTED.has(kind)
            canvas.draw_rect(Rect2(rect.position + Vector2(0.5, 0.5), rect.size - Vector2.ONE),
                color if revealed else Color("#5d6b7b"), false, 1.0)


## HUD text at `font_size` x text_scale, outlined in high contrast (3C).
func _text(value: String, position: Vector2, font_size: int, color: Color) -> void:
    var size: int = Accessibility.px(font_size)
    if Accessibility.outline() > 0:
        canvas.draw_string_outline(ThemeDB.fallback_font, position, value,
            HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, Accessibility.outline(), Accessibility.OUTLINE_COLOR)
    canvas.draw_string(ThemeDB.fallback_font, position, value,
        HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, color)


## Centred text in a `width` box; `shadow` adds a thin dark outline so it
## reads over bars and slots.
func _text_box(value: String, position: Vector2, width: float, font_size: int, color: Color,
        shadow: bool = false) -> void:
    var size: int = Accessibility.px(font_size)
    var outline: int = Accessibility.outline() if Accessibility.outline() > 0 else (2 if shadow else 0)
    if outline > 0:
        canvas.draw_string_outline(ThemeDB.fallback_font, position, value,
            HORIZONTAL_ALIGNMENT_CENTER, width, size, outline, Accessibility.OUTLINE_COLOR)
    canvas.draw_string(ThemeDB.fallback_font, position, value, HORIZONTAL_ALIGNMENT_CENTER, width,
        size, color)


## A HUD panel: `normal` fill, or opaque black with a white edge in high contrast.
func _panel(rect: Rect2, normal: Color) -> void:
    canvas.draw_rect(rect, Accessibility.panel(normal))
    if Accessibility.high_contrast():
        canvas.draw_rect(rect, Accessibility.HIGH_CONTRAST_BORDER, false, 1.0)
