extends CanvasLayer
## The broadcast dressing over the room (art direction PR; STYLE_GUIDE §7).
##
## Layer 4: above the world, below the HUD (layer 5), so the filter never
## touches HUD text; the dressing itself draws on a child layer 6 (above the
## HUD's dims, below the menus). Children:
##   Filter  a full-screen ColorRect with assets/shaders/broadcast.gdshader
##           (scanlines, vignette, a chromatic fringe at the edges). Shown
##           while Settings.broadcast_filter is on and high contrast is off;
##           the scanline roll stops with reduced_flash.
##   Canvas  immediate-mode overlay:
##           - the "LIVE" bug and a viewer count over the south wall's
##             right end; the count follows the Ratings meter (RunState.show)
##           - lower-third name bars: elites and mini-bosses as they are
##             spotted (Events.announcement_requested); the boss intro card
##             is the HUD's own lower third (hud.gd)
##           - "INSTANT REPLAY" with letterbox bars for a few seconds after
##             Events.boss_down (the fight's slow motion plays under it)
## Presentation only: reads RunState, never writes it; no RNG.

const Layout = preload("res://scripts/room_layout.gd")
const ShowRules = preload("res://scripts/show/show_rules.gd")
const Accessibility = preload("res://scripts/core/accessibility.gd")
const Settings = preload("res://scripts/core/settings.gd")
const FILTER_SHADER := preload("res://assets/shaders/broadcast.gdshader")

const LOWER_THIRD_SECONDS := 3.2
const REPLAY_SECONDS := 2.4
const INK := Color("#0e0c15")
const LIVE_RED := Color("#ea4a4a")
const PAPER := Color("#f6f2ea")
const GOLD := Color("#ffe58a")

var layout: Dictionary = Layout.compute(Layout.CANVAS)
## Game's HUD: the overlay shows only while it does (no run on the title).
var hud: CanvasLayer
var filter: ColorRect
var canvas: Control
## {title, subtitle, color, left} of the current name bar ({} when none).
var lower_third: Dictionary = {}
var replay_left := 0.0
var viewers := 0.0
var _time := 0.0
var _last_key := ""


## Viewer count shown for a Ratings value (presentation only): about a
## thousand at zero, a hundred-fold more at the top of the meter.
static func viewers_for(rating: float, maximum: float) -> float:
    var ratio: float = clampf(rating / maxf(1.0, maximum), 0.0, 1.0)
    return 1200.0 * pow(10.0, ratio * 2.0)


## "1.2K" / "48.0K" / "120K" style count.
static func format_viewers(count: float) -> String:
    if count >= 100000.0:
        return "%dK" % int(count / 1000.0)
    if count >= 1000.0:
        return "%.1fK" % (count / 1000.0)
    return str(int(count))


func _ready() -> void:
    layer = 4
    filter = ColorRect.new()
    filter.name = "Filter"
    filter.mouse_filter = Control.MOUSE_FILTER_IGNORE
    filter.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var material := ShaderMaterial.new()
    material.shader = FILTER_SHADER
    filter.material = material
    add_child(filter)
    # The dressing sits above the HUD (its dims and banners) but below the
    # menus (CharacterMenu is layer 10), so the filter never touches it.
    var top := CanvasLayer.new()
    top.name = "Top"
    top.layer = 6
    add_child(top)
    canvas = Control.new()
    canvas.name = "Canvas"
    canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
    canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    canvas.draw.connect(_draw_overlay)
    top.add_child(canvas)
    Events.announcement_requested.connect(_on_announcement)
    Events.boss_down.connect(_on_boss_down)
    Events.settings_changed.connect(func(_values): apply_settings())
    Events.run_started.connect(func(_seed): _reset())
    apply_settings()


## Shows or hides the filter from the saved settings.
func apply_settings() -> void:
    var settings = Settings.shared()
    var on: bool = bool(settings.broadcast_filter) and not bool(settings.high_contrast)
    filter.visible = on
    var material := filter.material as ShaderMaterial
    if material != null:
        material.set_shader_parameter("pixel", _window_scale())
        material.set_shader_parameter("scanline", 0.06 if not bool(settings.reduced_flash) else 0.04)


func _window_scale() -> float:
    var size: Vector2 = Vector2(get_viewport().get_visible_rect().size) if is_inside_tree() else Layout.CANVAS
    var window: Vector2 = Vector2(get_window().size) if is_inside_tree() else Layout.CANVAS
    return maxf(1.0, floorf(minf(window.x / maxf(1.0, size.x), window.y / maxf(1.0, size.y))))


func _reset() -> void:
    lower_third = {}
    replay_left = 0.0
    viewers = 0.0


func _process(delta: float) -> void:
    _time += delta
    replay_left = maxf(0.0, replay_left - delta)
    if not lower_third.is_empty():
        lower_third["left"] = float(lower_third["left"]) - delta
        if float(lower_third["left"]) <= 0.0:
            lower_third = {}
    var target: float = 0.0
    if not RunState.show.is_empty():
        var config: Dictionary = ShowRules.default_config()
        target = viewers_for(float(RunState.show.get("rating", 0.0)), ShowRules.max_rating(config))
    viewers = target if viewers <= 0.0 else lerpf(viewers, target, clampf(delta * 1.5, 0.0, 1.0))
    if not bool(Settings.shared().reduced_flash) and filter.visible:
        (filter.material as ShaderMaterial).set_shader_parameter("roll", floorf(_time * 2.0))
    canvas.visible = hud != null and hud.visible and not RunState.floor.is_empty()
    if not canvas.visible:
        return
    # Redraw every frame only while something slides; otherwise only when the
    # count or the blink changes (text drawing is the costly part on the web).
    var key: String = "%s|%s|%s" % [format_viewers(viewers), str(_blink(1.2, 0.8)), str(layout)]
    if not lower_third.is_empty() or replay_left > 0.0 or key != _last_key:
        _last_key = key
        canvas.queue_redraw()


func _on_announcement(trigger: String, context: Dictionary) -> void:
    match trigger:
        "elite_spotted":
            show_lower_third(String(context.get("enemy", "")).to_upper(),
                "ELITE  %s" % String(context.get("modifier", "")).to_upper(), Color("#d23b9a"))
        "miniboss_spotted":
            show_lower_third(String(context.get("enemy", "")).to_upper(), "MINI-BOSS  ON THE FLOOR",
                Color("#ffb23e"))


func _on_boss_down(_definition_id: String, _info: Dictionary) -> void:
    replay_left = REPLAY_SECONDS


## The LIVE dot's blink: on for `on` of every `period` seconds (always on
## with reduced flash).
func _blink(period: float, on: float) -> bool:
    return bool(Settings.shared().reduced_flash) or fmod(_time, period) < on


func show_lower_third(title: String, subtitle: String, color: Color) -> void:
    if title.strip_edges() == "":
        return
    lower_third = {"title": title, "subtitle": subtitle, "color": color, "left": LOWER_THIRD_SECONDS,
        "total": LOWER_THIRD_SECONDS}


func _draw_overlay() -> void:
    var offset: Vector2 = layout["offset"]
    var scale: float = float(layout["scale"])
    var room := Rect2(offset - Vector2(Layout.BORDER, Layout.BORDER) * scale,
        (Layout.ARENA.size + Vector2(Layout.BORDER, Layout.BORDER) * 2.0) * scale)
    _draw_live_bug(room, scale)
    if not lower_third.is_empty():
        var t: float = 1.0 - float(lower_third["left"]) / maxf(0.01, float(lower_third["total"]))
        _draw_lower_third(room, scale, String(lower_third["title"]), String(lower_third["subtitle"]),
            lower_third["color"], t, float(lower_third["total"]))
    if replay_left > 0.0:
        _draw_replay(room, scale)


## Bottom-right of the room, over the south wall: a red LIVE box (its dot
## blinks unless reduced flash) and the viewer count.
func _draw_live_bug(room: Rect2, scale: float) -> void:
    var font: Font = ThemeDB.fallback_font
    var size: int = Accessibility.px(8)
    var count: String = format_viewers(viewers) + " WATCHING"
    var width: float = font.get_string_size(count, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
    var live_width: float = font.get_string_size("LIVE", HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
    var height: float = maxf(11.0 * scale, font.get_height(size) + 1.0)
    var baseline: float = (height + font.get_ascent(size) - font.get_descent(size)) * 0.5
    var tag := Rect2(Vector2(room.end.x - 24.0 * scale - width - 8.0, room.end.y - 2.5 * scale - height),
        Vector2(width + 8.0, height))
    var box_width: float = live_width + 13.0 * scale
    var box := Rect2(tag.position - Vector2(box_width + 1.0, 0.0), Vector2(box_width, height))
    canvas.draw_rect(Rect2(box.position, Vector2(tag.end.x - box.position.x, height)).grow(1.0), INK)
    canvas.draw_rect(box, LIVE_RED)
    if _blink(1.2, 0.8):
        canvas.draw_circle(box.position + Vector2(5.0 * scale, height * 0.5), 2.0 * scale, PAPER)
    canvas.draw_string(font, box.position + Vector2(9.0 * scale, baseline), "LIVE", HORIZONTAL_ALIGNMENT_LEFT,
        -1.0, size, PAPER)
    canvas.draw_rect(tag, Color(0.06, 0.05, 0.09, 0.92))
    canvas.draw_string(font, tag.position + Vector2(4.0, baseline), count, HORIZONTAL_ALIGNMENT_LEFT,
        -1.0, size, GOLD)


## Bottom-left name bar: slides in, holds, slides out (`t` 0..1 of its life).
func _draw_lower_third(room: Rect2, scale: float, title: String, subtitle: String, color: Color,
        t: float, total: float) -> void:
    var font: Font = ThemeDB.fallback_font
    var big: int = Accessibility.px(14)
    var small: int = Accessibility.px(8)
    var width: float = maxf(font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1.0, big).x,
        font.get_string_size(subtitle, HORIZONTAL_ALIGNMENT_LEFT, -1.0, small).x) + 24.0
    var enter: float = clampf(t * total / 0.25, 0.0, 1.0)
    var leave: float = clampf((1.0 - t) * total / 0.25, 0.0, 1.0)
    var shown: float = minf(enter, leave)
    if shown <= 0.0:
        return
    var ease: float = 1.0 - pow(1.0 - shown, 3.0)
    var height := 30.0
    var x: float = room.position.x + 24.0 * scale - (1.0 - ease) * (width + 40.0)
    var y: float = room.end.y - 58.0 * scale
    canvas.draw_rect(Rect2(Vector2(x - 2.0, y - 2.0), Vector2(width + 10.0, height + 4.0)), INK)
    canvas.draw_rect(Rect2(Vector2(x, y), Vector2(6.0, height)), color)
    canvas.draw_rect(Rect2(Vector2(x + 6.0, y), Vector2(width, 19.0)), Color(0.96, 0.95, 0.92, 0.96))
    canvas.draw_rect(Rect2(Vector2(x + 6.0, y + 19.0), Vector2(width, height - 19.0)), Color("#1d1a28"))
    canvas.draw_string(font, Vector2(x + 14.0, y + 15.0), title, HORIZONTAL_ALIGNMENT_LEFT, -1.0, big, INK)
    canvas.draw_string(font, Vector2(x + 14.0, y + 27.0), subtitle, HORIZONTAL_ALIGNMENT_LEFT, -1.0, small,
        color.lightened(0.25))


## Letterbox bars and an "INSTANT REPLAY" slate in the top-right corner.
func _draw_replay(room: Rect2, scale: float) -> void:
    var t: float = 1.0 - replay_left / REPLAY_SECONDS
    var bars: float = clampf(minf(t, 1.0 - t) * 8.0, 0.0, 1.0) * 14.0 * scale
    canvas.draw_rect(Rect2(room.position, Vector2(room.size.x, bars)), Color(0, 0, 0, 0.85))
    canvas.draw_rect(Rect2(Vector2(room.position.x, room.end.y - bars), Vector2(room.size.x, bars)),
        Color(0, 0, 0, 0.85))
    var font: Font = ThemeDB.fallback_font
    var size: int = Accessibility.px(10)
    var text := "INSTANT REPLAY"
    var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
    var at := Vector2(room.position.x + 40.0 * scale, room.end.y - bars - 8.0 * scale)
    canvas.draw_rect(Rect2(at - Vector2(16.0, 11.0), Vector2(width + 22.0, 15.0)), Color(0.05, 0.04, 0.08, 0.9))
    if bool(Settings.shared().reduced_flash) or fmod(_time, 0.8) < 0.5:
        canvas.draw_circle(at + Vector2(-8.0, -4.0), 3.0, LIVE_RED)
    canvas.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, PAPER)
