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
## PR 5 (the show layer): the centre column's second row is the ratings
##   meter (tier name in its colour, bar, value, combo multiplier) and the
##   third row the sponsor challenge with its progress (else the statuses,
##   else the newest message). The clock widget shows the real-time collapse
##   clock as m:ss (amber at <= amber_seconds, red and pulsing under the first
##   low threshold) with PAUSED / SLOWED while the room's clock rate is not 1,
##   and a "+8s" float beside it on every gain. show_banner() takes a colour
##   and a subtitle and queues big moments so none is lost.
## Per-room clock mode (COLLAPSE_SYSTEM §14): the label row reads "DOOR -10s"
##   (the cost of a move into a new room) instead of COLLAPSE / PAUSED, every
##   move shows its "-10s" float, and the red band holds steady instead of
##   pulsing, because the clock does not move until the next door.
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
const Collapse = preload("res://scripts/collapse_policy.gd")
const ShowRules = preload("res://scripts/show/show_rules.gd")
const Challenges = preload("res://scripts/show/challenges.gd")
const ContentDB = preload("res://scripts/content/content_db.gd")
const SponsorDrops = preload("res://scripts/show/sponsor_drops.gd")
const BossBrain = preload("res://scripts/boss/boss_brain.gd")
## Clock colour thresholds in seconds when the rules give none (COLLAPSE_SYSTEM §8).
const CLOCK_AMBER := 60.0
const CLOCK_RED := 30.0
## Seconds a "+8s" clock float shows in the clock widget; gains within
## FLOAT_MERGE seconds of each other add up into one float ("+18s").
const FLOAT_SECONDS := 1.4
const FLOAT_MERGE := 0.3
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
## PR 6: five slots (was seven) at 22 px.
const SLOT_SIZE := 22.0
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
## PR 5: the banner's colour, subtitle and length, and the banners waiting
## behind it ([{text, color, subtitle, seconds}], at most BANNER_QUEUE).
var banner_color := Color(1.0, 0.45, 0.45)
var banner_subtitle := ""
var banner_total := 1.0
var banner_queue: Array = []
## PR 5: clock gain and loss floats ([{amount, left}], newest last).
var clock_floats: Array = []
## HUD clock time (seconds since _ready) for the low-clock pulse.
var _pulse_time := 0.0
## door_cost() of the current run (-1 until computed).
var _door_cost := -1.0
const BANNER_QUEUE := 3
## Wave 3E: the Companion node while the prototype is on (set by Game), else null.
var companion = null
## PR 7: the boss card, phase pips and screen flash read these (Game sets them).
var boss_director = null
var fx = null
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
    Events.clock_changed.connect(_on_clock_changed)
    Events.run_started.connect(func(_seed): _door_cost = -1.0)
    Events.input_device_changed.connect(func(_device): refresh())
    Events.settings_changed.connect(func(_values): refresh())


func _process(delta: float) -> void:
    _pulse_time += delta
    room_clear_left = maxf(0.0, room_clear_left - delta)
    # A banner waits while ROOM CLEAR shows, then the queue plays in order.
    if room_clear_left <= 0.0:
        banner_left = maxf(0.0, banner_left - delta)
        if banner_left <= 0.0 and not banner_queue.is_empty():
            _start_banner(banner_queue.pop_front())
    for entry in clock_floats:
        entry["left"] = float(entry["left"]) - delta
    clock_floats = clock_floats.filter(func(entry): return float(entry["left"]) > 0.0)
    refresh()


## Starts the ~1 s "ROOM CLEAR" flourish (DoorLock calls it on a locking room's clear).
## PR 7: a boss kill clears its room too; the BOSS DOWN banner (BossDirector)
## is that room's clear moment, so ROOM CLEAR stays away.
func show_room_clear() -> void:
    if boss_director != null and bool(boss_director.get("down_moment")):
        boss_director.down_moment = false
        return
    room_clear_left = ROOM_CLEAR_SECONDS
    refresh()


## PR 4: a short banner over the room (WaveDirector: "WAVE 2/3", "FINAL WAVE").
## PR 5: `color` and a small `subtitle` line (ratings tiers, challenges); a
## banner that arrives while another shows waits in a short queue.
## A newer banner with the same subtitle (a tier that rose again) replaces the
## one showing or waiting, so the banner never lags behind the meter.
func show_banner(text: String, color: Color = Color(1.0, 0.45, 0.45), subtitle: String = "") -> void:
    var entry: Dictionary = {"text": text, "color": color, "subtitle": subtitle,
        "seconds": BANNER_SECONDS + (0.4 if subtitle != "" else 0.0)}
    if subtitle != "":
        banner_queue = banner_queue.filter(func(queued): return String(queued["subtitle"]) != subtitle)
        if banner_left > 0.0 and banner_subtitle == subtitle and room_clear_left <= 0.0:
            _start_banner(entry)
            refresh()
            return
    if banner_left > 0.0 or room_clear_left > 0.0:
        banner_queue.append(entry)
        while banner_queue.size() > BANNER_QUEUE:
            banner_queue.pop_front()
    else:
        _start_banner(entry)
    refresh()


func _start_banner(entry: Dictionary) -> void:
    banner_text = String(entry["text"])
    banner_color = entry["color"]
    banner_subtitle = String(entry["subtitle"])
    banner_total = float(entry["seconds"])
    banner_left = banner_total


## A "+8s" float in the clock widget for every gain (or loss) of half a
## second or more; a new floor's starting time is not a gain.
func _on_clock_changed(before: float, after: float, reason: String) -> void:
    if reason.begins_with("floor "):
        clock_floats.clear()
        return
    var change: float = after - before
    if absf(change) < 0.5:
        return
    if not clock_floats.is_empty():
        var last: Dictionary = clock_floats.back()
        if FLOAT_SECONDS - float(last["left"]) <= FLOAT_MERGE and signf(float(last["amount"])) == signf(change):
            last["amount"] = float(last["amount"]) + change
            last["left"] = FLOAT_SECONDS
            return
    clock_floats.append({"amount": change, "left": FLOAT_SECONDS})
    while clock_floats.size() > 2:
        clock_floats.pop_front()


## "+18s" / "-8s" for a float amount.
static func float_text(amount: float) -> String:
    return "%s%ds" % ["+" if amount > 0.0 else "-", int(round(absf(amount)))]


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
    _draw_boss_intro(view)
    _draw_screen_flash(view)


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
    _draw_ratings(Vector2(CENTER_LEFT, 14.0 * row), width)
    # Row 3: the sponsor challenge, else the statuses, else the newest message.
    var third := Vector2(CENTER_LEFT, 12.0 * row + 22.0 * row)
    var active: Dictionary = RunState.show.get("challenge", {})
    var statuses: String = status_line()
    if not active.is_empty() and String(active.get("status", "")) == "active":
        var line: String = challenge_line(active)
        if statuses != "":
            line += "  ·  " + statuses
        _fit_centered(line, third, width, 8, Color("#d2b6ff"))
    elif statuses != "":
        _fit_centered(statuses, third, width, 8, Color("#c9e3ff"))
    else:
        _fit_centered(message, third, width, 8, Color("#eccba6"))


## "SPONSOR: Kill 2 with explosions  1/2" for the HUD strip.
static func challenge_line(active: Dictionary) -> String:
    var progress: String = Challenges.progress_text(active)
    return "SPONSOR: %s%s" % [String(active.get("text", "")),
        "  " + progress if progress != "" else ""]


## The ratings row: tier name in its colour, the 0..max bar with the tier
## marks, the value and the combo multiplier while a combo runs.
func _draw_ratings(origin: Vector2, width: float) -> void:
    var show: Dictionary = RunState.show
    if show.is_empty():
        return
    var config: Dictionary = ShowRules.default_config()
    var tier: int = int(show.get("tier", 0))
    var color: Color = ShowRules.tier_color(tier, config)
    var rating: float = float(show.get("rating", 0.0))
    var maximum: float = ShowRules.max_rating(config)
    var combo: int = int(show.get("combo", 0))
    var name: String = ShowRules.tier_name(tier, config)
    var font: Font = ThemeDB.fallback_font
    var name_width: float = 60.0
    var bar_width: float = clampf(width - name_width - 118.0, 60.0, 150.0)
    var total: float = name_width + bar_width + 118.0
    var left: float = origin.x + floorf((width - total) * 0.5)
    var baseline: float = origin.y + 7.0
    var label_width: float = font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
        Accessibility.px(8)).x
    _text(name, Vector2(left + name_width - 4.0 - label_width, baseline), 8, color)
    var bar := Rect2(Vector2(left + name_width, origin.y), Vector2(bar_width, 6.0))
    canvas.draw_rect(bar.grow(1.0), Color("#0b0f16"))
    canvas.draw_rect(Rect2(bar.position, Vector2(bar.size.x * clampf(rating / maximum, 0.0, 1.0),
        bar.size.y)), color)
    for entry in ShowRules.tiers(config):
        var mark: float = float(entry.get("min", 0.0)) / maximum
        if mark > 0.0:
            canvas.draw_line(bar.position + Vector2(bar.size.x * mark, 0),
                bar.position + Vector2(bar.size.x * mark, bar.size.y), Color(0, 0, 0, 0.55), 1.0)
    var after: String = "%d" % int(rating)
    if combo >= 2:
        after += "  x%.2f  %d COMBO" % [ShowRules.multiplier(combo, config), combo]
        after = after.replace(".00", ".0")
        # The combo text brightens as the window runs out of time.
        var window: float = float(config.get("ratings", {}).get("combo", {}).get("window", 2.5))
        var urgency: float = 1.0 - clampf(float(show.get("combo_left", 0.0)) / maxf(0.01, window), 0.0, 1.0)
        _text(after, Vector2(bar.end.x + 4.0, baseline), 8,
            Color("#ffe9a8").lerp(Color("#ff9a6b"), urgency))
    else:
        _text(after, Vector2(bar.end.x + 4.0, baseline), 8, Color("#a7b4c2"))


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


## The crawler's statuses as one short line ("" when none), by their
## content names ("Rapid Fire 8.0s").
static func status_line() -> String:
    var parts: PackedStringArray = []
    var ids: Array = RunState.statuses.keys()
    ids.sort()
    for status_id in ids:
        var instance: Dictionary = RunState.statuses[status_id]
        var named: String = String(ContentDB.status(String(status_id)).get("name", ""))
        var label: String = "%s %.1fs" % [named if named != "" else String(status_id).capitalize(),
            float(instance["remaining"])]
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
        "%s/%s: abilities" % [key.call("ability_1"), key.call("ability_2")],
        "%s: consumable" % key.call("use_consumable")]
    var secondary: PackedStringArray = ["%s: pause / stats" % key.call("pause"),
        "%s: map" % key.call("map")]
    if not pad:
        secondary.append("L: log")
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
## STAY marker, DOWN with the revive progress while downed). Royal cat
## rework: an untargetable companion has no HP to show, so its pip is a
## violet charge bar (the next missile) labelled CAT.
func _draw_companion_pip(origin: Vector2) -> void:
    if companion == null:
        return
    var info: Dictionary = companion.hud_info()
    if info.is_empty():
        return
    var width := 24.0
    canvas.draw_rect(Rect2(origin - Vector2(1, 1), Vector2(width + 2, 5)), Color("#0b0f16"))
    if not bool(info.get("targetable", true)):
        var charge: float = clampf(float(info.get("charge", 1.0)), 0.0, 1.0)
        canvas.draw_rect(Rect2(origin, Vector2(width * charge, 3)),
            Color("#d23b9a") if charge >= 1.0 else Color("#7a2a8c"))
        _text("CAT", origin + Vector2(width + 3, 4), 6, Color("#ff86c8"))
        return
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
    var t: float = 1.0 - banner_left / maxf(0.01, banner_total)
    var alpha: float = clampf(minf(t * 8.0, banner_left * 4.0), 0.0, 1.0)
    var size: int = Accessibility.px(16.0 * (1.0 + 0.2 * maxf(0.0, 1.0 - t * 6.0)))
    var font: Font = ThemeDB.fallback_font
    var width: float = font.get_string_size(banner_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
    # Mid-room, below the announcer toasts that stack from the top strip.
    var at := Vector2(roundf((view.x - width) * 0.5), roundf(view.y * 0.5 + size * 0.35))
    var sub: int = Accessibility.px(8)
    var extra: float = float(sub + 3) if banner_subtitle != "" else 0.0
    canvas.draw_rect(Rect2(Vector2(0, at.y - size - 2), Vector2(view.x, size + 8 + extra)),
        Color(0.08, 0.01, 0.03, 0.5 * alpha))
    canvas.draw_string_outline(font, at, banner_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, 3,
        Color(0.1, 0.0, 0.02, alpha))
    canvas.draw_string(font, at, banner_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size,
        Color(banner_color, alpha))
    if banner_subtitle != "":
        var sub_width: float = font.get_string_size(banner_subtitle, HORIZONTAL_ALIGNMENT_LEFT,
            -1.0, sub).x
        var sub_at := Vector2(roundf((view.x - sub_width) * 0.5), at.y + sub + 3.0)
        canvas.draw_string_outline(font, sub_at, banner_subtitle, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
            sub, 2, Color(0.1, 0.0, 0.02, alpha))
        canvas.draw_string(font, sub_at, banner_subtitle, HORIZONTAL_ALIGNMENT_LEFT, -1.0, sub,
            Color(1.0, 0.95, 0.85, alpha))


## PR 7: the boss bar across the top of the room (over the north wall): the
## boss's title, its HP with a tick at every phase threshold, one pip per
## phase (lit up to the current one), the roar / stunned state and the name
## of the pattern it is winding up. A mini-boss gets a slimmer gold bar.
## Self-contained: reads RunState (and the catalogue through boss_director).
func _draw_boss_bar(view: Vector2) -> void:
    var boss: Dictionary = {}
    var mini: Dictionary = {}
    for foe in RunState.current_room().get("enemies", []):
        if int(foe["hp"]) <= 0:
            continue
        if bool(foe.get("boss", false)) and boss.is_empty():
            boss = foe
        elif bool(foe.get("miniboss", false)) and mini.is_empty():
            mini = foe
    if not boss.is_empty():
        _draw_boss_strip(view, boss, false)
    elif not mini.is_empty():
        _draw_boss_strip(view, mini, true)


func _draw_boss_strip(view: Vector2, boss: Dictionary, mini: bool) -> void:
    var script: Dictionary = _script_of(boss)
    var phases: Array = script.get("phases", [])
    var width: float = 200.0 if mini else 300.0
    var height: float = maxf(8.0 if mini else 10.0, float(Accessibility.px(8)) + 2.0)
    var origin := Vector2(floorf(view.x * 0.5 - width * 0.5), Layout.HUD_TOP + 3.0)
    var ratio: float = clampf(float(boss["hp"]) / float(maxi(1, int(boss["max_hp"]))), 0.0, 1.0)
    var st: Dictionary = boss.get("boss_state", {})
    var mode: String = String(st.get("mode", ""))
    var roaring: bool = mode == "roar" or float(boss.get("invulnerable", 0.0)) > 0.0
    var fill := Color("#c9a13a") if mini else Color("#c2303c")
    if roaring:
        fill = fill.lerp(Color.WHITE, Accessibility.steady(0.45 + 0.35 * sin(_pulse_time * 20.0), 0.5))
    canvas.draw_rect(Rect2(origin - Vector2(2, 2), Vector2(width + 4, height + 4)), Color("#05070b"))
    canvas.draw_rect(Rect2(origin, Vector2(width, height)), Color("#2a1016") if not mini else Color("#2a2210"))
    canvas.draw_rect(Rect2(origin, Vector2(width * ratio, height)), fill)
    canvas.draw_rect(Rect2(origin, Vector2(width * ratio, 2)), Color(1, 1, 1, 0.22))
    # Threshold ticks: where the next phases begin.
    for i in range(1, phases.size()):
        var x: float = origin.x + width * float(phases[i].get("below", 0.0))
        var reached: bool = int(boss.get("phase", 0)) >= i
        canvas.draw_line(Vector2(x, origin.y - 2), Vector2(x, origin.y + height + 2),
            Color("#ffe9a8") if not reached else Color(1, 1, 1, 0.35), 2.0)
    var edge := Color("#ff9aa0") if not mini else Color("#ffd27a")
    if roaring:
        edge = Color.WHITE
    canvas.draw_rect(Rect2(origin - Vector2(1, 1), Vector2(width + 2, height + 2)), edge, false, 1.0)
    var title: String = String(script.get("title", String(boss.get("name", "Boss")).to_upper()))
    if String(boss.get("elite", "")) != "":
        title = String(boss.get("name", title)).to_upper()
    _text_box(title, origin + Vector2(0, height - 1), width, 8, Color.WHITE, true)
    # Phase pips right of the bar.
    var pip_at := origin + Vector2(width + 9.0, height * 0.5)
    for i in range(phases.size()):
        var center := pip_at + Vector2(10.0 * i, 0)
        var lit: bool = i <= int(boss.get("phase", 0))
        canvas.draw_circle(center, 3.6, Color("#05070b"))
        canvas.draw_circle(center, 2.6, (Color("#ffd86b") if lit else Color("#4a3a40")))
    # Below the bar: what the boss is doing (roar / open / the pattern's name).
    var status := ""
    var status_color := Color("#ffd8d8")
    if roaring:
        status = "ROAR - INVULNERABLE"
        status_color = Color.WHITE
    elif mode == "stunned":
        status = "STUNNED - HIT IT!"
        status_color = Color("#ffe78b")
    elif mode == "telegraph" or mode == "active":
        status = String(BossBrain.pattern(script, String(st.get("pattern", ""))).get("name", "")).to_upper()
    if status != "":
        _text_box(status, origin + Vector2(0, height + 10), width, 7, status_color, true)
    if not phases.is_empty():
        var phase_name: String = String(phases[clampi(int(boss.get("phase", 0)), 0, phases.size() - 1)].get("name", ""))
        _text(phase_name.to_upper(), origin + Vector2(-4.0 - float(ThemeDB.fallback_font.get_string_size(
            phase_name.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1.0, Accessibility.px(7)).x) - 6.0, height - 1),
            7, Color("#ffd86b") if not mini else Color("#ffe3a3"))


func _script_of(foe: Dictionary) -> Dictionary:
    if boss_director == null or boss_director.game == null:
        return {}
    var definition: Dictionary = boss_director.game.catalogue.get("enemies", {}).get(String(foe["definition"]), {})
    return BossBrain.script_for(boss_director.game.catalogue, definition)


## PR 7: the boss intro card (1.5 s, the world frozen): a band across the
## room with the title sliding in, the epithet, the sponsor gag and a pip per
## phase; a thin bar runs out as the card closes.
## Art direction PR: the boss intro is a broadcast lower third: a dimmed
## room, a name bar sliding in from the left above the room's bottom edge
## (red ON AIR tab, title, epithet, sponsor line, phase pips) and a timer
## line. The diagonal show stripes stay still with reduced_flash.
func _draw_boss_intro(view: Vector2) -> void:
    if boss_director == null or boss_director.intro.is_empty():
        return
    var card: Dictionary = boss_director.intro
    var t: float = boss_director.intro_ratio()
    var appear: float = clampf(t * 6.0, 0.0, 1.0)
    var fade: float = clampf((1.0 - t) * 8.0, 0.0, 1.0)
    var alpha: float = minf(appear, fade)
    canvas.draw_rect(Rect2(Vector2(0, Layout.HUD_TOP), Vector2(view.x, view.y - Layout.HUD_TOP)),
        Color(0.0, 0.0, 0.0, 0.35 * alpha))
    var font: Font = ThemeDB.fallback_font
    var title: String = String(card.get("title", "BOSS")).to_upper()
    var epithet: String = String(card.get("epithet", ""))
    var sponsor: String = String(card.get("sponsor", ""))
    var title_size: int = Accessibility.px(22)
    var width: float = maxf(font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1.0, title_size).x,
        font.get_string_size(epithet, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Accessibility.px(9)).x) + 36.0
    width = clampf(width, 220.0, view.x - 80.0)
    var slide: float = 1.0 - clampf(t * 5.0, 0.0, 1.0)
    slide = slide * slide * slide * (width + 60.0)
    var left: float = 40.0 - slide
    var top: float = roundf(view.y - 104.0)
    var ink := Color(0.05, 0.05, 0.08, alpha)
    # ON AIR tab above the bar.
    canvas.draw_rect(Rect2(Vector2(left - 2.0, top - 16.0), Vector2(62.0, 16.0)), ink)
    canvas.draw_rect(Rect2(Vector2(left, top - 14.0), Vector2(58.0, 14.0)), Color(0.92, 0.29, 0.29, alpha))
    _text_alpha("ON AIR", Vector2(left + 8.0, top - 4.0), 8, Color(0.96, 0.95, 0.92, alpha))
    # Name bar: light title plate, dark sub plate, red accent edge.
    canvas.draw_rect(Rect2(Vector2(left - 2.0, top - 2.0), Vector2(width + 4.0, 62.0)), ink)
    canvas.draw_rect(Rect2(Vector2(left, top), Vector2(8.0, 58.0)), Color(0.92, 0.29, 0.29, alpha))
    canvas.draw_rect(Rect2(Vector2(left + 8.0, top), Vector2(width - 8.0, 30.0)), Color(0.96, 0.95, 0.92, alpha))
    canvas.draw_rect(Rect2(Vector2(left + 8.0, top + 30.0), Vector2(width - 8.0, 28.0)), Color(0.11, 0.10, 0.16, alpha))
    canvas.draw_string(font, Vector2(left + 16.0, top + 24.0), title, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
        title_size, Color(0.05, 0.05, 0.08, alpha))
    if epithet != "":
        _text_alpha(epithet, Vector2(left + 16.0, top + 42.0), 9, Color(1.0, 0.92, 0.85, alpha))
    if sponsor != "":
        _text_alpha("SPONSORED BY " + sponsor.to_upper(), Vector2(left + 16.0, top + 54.0), 7,
            Color(1.0, 0.85, 0.4, alpha))
    var pips: int = int(card.get("phases", 0))
    for i in range(pips):
        canvas.draw_circle(Vector2(left + width - 12.0 - 10.0 * i, top + 44.0), 3.0, Color(1.0, 0.85, 0.4, alpha))
    # Diagonal show stripes under the bar.
    var stripe_y: float = top + 60.0
    canvas.draw_rect(Rect2(Vector2(left, stripe_y), Vector2(width, 4.0)), ink)
    var x: float = left - 8.0 + fmod(Accessibility.steady(_pulse_time * 40.0, 0.0), 16.0)
    while x < left + width - 10.0:
        canvas.draw_colored_polygon(PackedVector2Array([Vector2(x, stripe_y + 4), Vector2(x + 4, stripe_y),
            Vector2(x + 10, stripe_y), Vector2(x + 6, stripe_y + 4)]), Color(1.0, 0.82, 0.35, 0.85 * alpha))
        x += 16.0
    canvas.draw_rect(Rect2(Vector2(left + 8.0, top + 57.0), Vector2((width - 8.0) * (1.0 - t), 1.0)),
        Color(1, 1, 1, 0.6 * alpha))


func _text_alpha(value: String, position: Vector2, font_size: int, color: Color) -> void:
    var font: Font = ThemeDB.fallback_font
    canvas.draw_string(font, position, value, HORIZONTAL_ALIGNMENT_LEFT, -1.0, Accessibility.px(font_size), color)


## PR 7: the full-screen flash of a phase roar or a boss down (fx.gd; faint
## with reduced_flash).
func _draw_screen_flash(view: Vector2) -> void:
    if fx == null:
        return
    var color: Color = fx.screen_flash_color()
    if color.a <= 0.0:
        return
    canvas.draw_rect(Rect2(Vector2.ZERO, view), color)


# --- Ability and item slots (D-16) ------------------------------------------------

## The slot column in the left room margin, top-down (gameplay rework PR 6:
## five slots, one per gameplay button): melee, ranged, ability 1, ability 2
## (an active skill or the active item) and the consumable. Each slot shows
## its live binding, a two-letter tag in the item's colour and a cooldown
## shade; full names live in the pause menu's inventory page.
func _draw_slots(view: Vector2) -> void:
    var entries: Array = slot_entries()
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


## The slot column's entries, in order: {key, tag, name, color, fill,
## corner, empty, kind ("weapon", "skill", "item", "consumable")}.
static func slot_entries() -> Array:
    var model: Dictionary = Inventory.describe()
    var entries: Array = []
    for slot in ["melee", "ranged"]:
        var weapon: Dictionary = model[slot]
        entries.append({"key": InputBindings.hint("melee" if slot == "melee" else "fire"),
            "tag": tag_for(String(weapon.get("name", "-"))), "name": String(weapon.get("name", "-")),
            "color": weapon.get("color", Color.WHITE), "fill": 1.0, "corner": "", "empty": false,
            "kind": "weapon"})
    for entry in SkillSystem.describe_slots():
        var slot_index: int = int(entry.get("slot", 0))
        var key: String = InputBindings.hint(SkillSystem.SLOT_ACTIONS[slot_index]) \
            if slot_index < SkillSystem.SLOT_ACTIONS.size() else String(entry["key"])
        if String(entry["id"]) == "":
            entries.append({"key": key, "tag": "", "color": Color.WHITE, "fill": 1.0,
                "corner": "", "empty": true, "kind": "skill"})
            continue
        if String(entry.get("kind", "")) == "item":
            var active: Dictionary = model["active"]
            entries.append({"key": key, "tag": tag_for(String(entry["name"])), "name": String(entry["name"]),
                "color": active.get("color", Color.WHITE), "fill": float(entry.get("fraction", 1.0)),
                "corner": str(int(entry["charges"])) if int(entry["max_charges"]) > 1
                    or int(entry["charges"]) <= 0 else "", "empty": false, "kind": "item"})
            continue
        var left: float = float(entry["cooldown_left"])
        var fill: float = 1.0 if left <= 0.0 \
            else clampf(1.0 - left / maxf(0.01, float(entry["cooldown"])), 0.0, 1.0)
        entries.append({"key": key, "tag": tag_for(String(entry["name"])), "name": String(entry["name"]),
            "color": Color.WHITE if bool(entry["affordable"]) else Color("#7d8b99"), "fill": fill,
            "corner": "%d" % ceili(left) if left > 0.0 else "", "empty": false, "kind": "skill"})
    var belt: Array = model["consumables"]
    if not belt.is_empty():
        var item: Dictionary = belt[0]
        entries.append({"key": InputBindings.hint("use_consumable"), "tag": tag_for(String(item["name"])),
            "name": String(item["name"]), "color": item.get("color", Color.WHITE), "fill": 1.0,
            "corner": "x%d" % int(item["count"]), "empty": false, "kind": "consumable"})
    else:
        entries.append({"key": InputBindings.hint("use_consumable"), "tag": "", "color": Color.WHITE,
            "fill": 1.0, "corner": "", "empty": true, "kind": "consumable"})
    _unique_tags(entries)
    return entries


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
        _text_box(String(entry["tag"]), rect.position + Vector2(0, rect.size.y - 4.0), rect.size.x, 9,
            entry["color"], true)
    else:
        _text_box("-", rect.position + Vector2(0, rect.size.y - 5.0), rect.size.x, 8, Color("#4f5d6c"))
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
    var info: Dictionary
    if id == "loot_box":
        info = {"name": "Sponsor Loot Box", "rarity": "epic", "kind": "crate",
            "description": "Two rewards inside, never common. Opening it is mandatory for the ratings.",
            "color": Inventory.RARITY_COLORS["epic"]}
    elif id == "sponsor_crate":
        info = {"name": "Sponsor Crate", "rarity": "sponsored", "kind": "drop",
            "description": "Inside: %s. Walk over it." % SponsorDrops.label(hover.get("contents", {})),
            "color": Color("#ffd86b")}
    else:
        info = Inventory.label(id)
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

## Colour of the clock: amber at <= `amber` seconds, red at <= `red`.
static func clock_color(seconds: float, amber: float = CLOCK_AMBER, red: float = CLOCK_RED) -> Color:
    if seconds <= red:
        return Color("#ff6b6b")
    if seconds <= amber:
        return Color("#ffc15e")
    return Color("#f2da99")


## The clock widget's label: PAUSED where the room stops the clock (start,
## guild hall), SLOWED where it runs slower (shrine), else COLLAPSE. In the
## per-room mode (`door_cost` >= 0) it names the cost of a door move instead.
static func clock_label(rate: float, door_cost: float = -1.0) -> String:
    if door_cost >= 0.0:
        return "DOOR -%ds" % roundi(door_cost)
    if rate <= 0.0:
        return "PAUSED"
    if rate < 1.0:
        return "SLOWED"
    return "COLLAPSE"


## The collapse clock (m:ss) left of the minimap; it pulses under the first
## low threshold; during grace a large red countdown and a remaining-grace
## bar replace it. Gains float beside it ("+8s").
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
    var clock_rules: Dictionary = Collapse.clock_config(RunState.config.get("collapse", {}))
    var amber: float = float(clock_rules.get("amber_seconds", CLOCK_AMBER))
    var lows: Array = clock_rules.get("low_seconds", [CLOCK_RED])
    var red: float = float(lows[0]) if not lows.is_empty() else CLOCK_RED
    var seconds: float = RunState.clock
    var color: Color = clock_color(seconds, amber, red)
    var fill := Color("#222c39")
    var per_room: bool = RunState.clock_mode == "per_room"
    if seconds <= red:
        # Under the first low threshold the panel pulses red, faster near zero.
        # Per-room mode: a steady red, since nothing drains until the next door.
        var speed: float = 6.0 if seconds > red * 0.34 else 11.0
        var wave: float = 0.5 if per_room else Accessibility.steady(0.5 + 0.5 * sin(_pulse_time * speed), 0.5)
        fill = Color("#222c39").lerp(Color("#6a1218"), 0.35 + 0.5 * wave)
        color = Color("#ff6b6b").lerp(Color("#ffffff"), 0.4 * wave)
    _panel(Rect2(origin, size), fill)
    var rate: float = RunState.clock_rate
    var gain: Dictionary = clock_floats.back() if not clock_floats.is_empty() else {}
    var number: int = 18 if Accessibility.text_scale() <= 1.0 else 15
    if gain.is_empty():
        if per_room:
            _text(clock_label(rate, door_cost()), origin + Vector2(4, 8), 6, Color("#ff9d8f"))
        else:
            _text(clock_label(rate), origin + Vector2(4, 8), 6,
                Color("#9fd3ff") if rate < 1.0 else Color("#dce6f0"))
        _text_box(Collapse.format(seconds), origin + Vector2(0, 29), size.x, number, color, true)
        return
    # A gain (green) or a loss (red) floats up over the label row, the digits
    # flash its colour and the panel edge lights up while it fades.
    var t: float = 1.0 - float(gain["left"]) / FLOAT_SECONDS
    var alpha: float = clampf(float(gain["left"]) * 2.5, 0.0, 1.0)
    var tint: Color = Color("#8ff0a4") if float(gain["amount"]) > 0.0 else Color("#ff8a7a")
    canvas.draw_rect(Rect2(origin, size), Color(tint, 0.9 * alpha), false, 1.0)
    _text_box(float_text(float(gain["amount"])), origin + Vector2(0, 10.0 - 3.0 * minf(1.0, t * 4.0)),
        size.x, 9, Color(tint, alpha), true)
    _text_box(Collapse.format(seconds), origin + Vector2(0, 29), size.x, number,
        color.lerp(tint, clampf(1.0 - t * 2.5, 0.0, 1.0)), true)


## Per-room clock mode: what a door move into a new normal room costs
## (`collapse.clock.per_room.transit_seconds`).
## Cached per run (reset on run_started).
func door_cost() -> float:
    if _door_cost < 0.0:
        _door_cost = Collapse.new(RunState.config.get("collapse", {}), RunState.clock_mode).move_cost("normal")
    return _door_cost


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
