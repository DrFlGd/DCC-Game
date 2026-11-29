extends CanvasLayer
## Reward-moment item card (Wave 2B, GAME_DESIGN §3.3): when an item enters the
## inventory (Events.item_picked_up), a card with its name in the rarity
## colour, its rarity and kind, and one line of what it does slides in for
## CARD_SECONDS. Several pickups queue. Presentation only; it never changes
## state. Owned by ItemSystem (created in its setup()).
## Gameplay rework PR 6: a compact card (WIDTH x HEIGHT) in the top-left
## corner of the room floor (card_rect()), so it never covers the right wall
## or the announcer's toast feed on the right; perks show their build tags.
const Inventory = preload("res://scripts/inventory.gd")
const Layout = preload("res://scripts/room_layout.gd")
const ContentDB = preload("res://scripts/content/content_db.gd")

const CARD_SECONDS := 2.8
const WIDTH := 150.0
const HEIGHT := 40.0
## Summary lines under the name (wrapped; the last one ends in an ellipsis
## when the text is longer).
const SUMMARY_LINES := 2
const SUMMARY_SIZE := 7
const MAX_QUEUE := 4
const INSET := Vector2(4, 4)

var queue: Array[Dictionary] = []
var current: Dictionary = {}
var remaining := 0.0
var canvas: Control


func _ready() -> void:
    layer = 6
    canvas = Control.new()
    canvas.name = "Canvas"
    canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
    canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    canvas.draw.connect(_draw_card)
    add_child(canvas)
    Events.item_picked_up.connect(show_item)
    Events.run_started.connect(func(_seed): clear())


## Queues a card for content id `id`.
func show_item(id: String) -> void:
    if queue.size() >= MAX_QUEUE:
        queue.pop_front()
    queue.append(Inventory.label(id))
    if current.is_empty():
        _next()


func clear() -> void:
    queue.clear()
    current = {}
    remaining = 0.0
    if canvas != null:
        canvas.queue_redraw()


func _next() -> void:
    current = queue.pop_front() if not queue.is_empty() else {}
    remaining = CARD_SECONDS if not current.is_empty() else 0.0
    if canvas != null:
        canvas.queue_redraw()


func _process(delta: float) -> void:
    if current.is_empty():
        return
    remaining -= delta
    if remaining <= 0.0:
        _next()
    elif canvas != null:
        canvas.queue_redraw()


## Where the card sits on a `view`-sized canvas: the top-left of the room
## floor, INSET in from the walls.
static func card_rect(view: Vector2 = Layout.CANVAS) -> Rect2:
    var origin: Vector2 = Layout.world_to_screen(Vector2.ZERO, Layout.compute(view))
    return Rect2(origin + INSET, Vector2(WIDTH, HEIGHT))


## One-line summary of `info` (Inventory.label): a perk's first effect
## description, else the item description.
static func summary(info: Dictionary) -> String:
    var record: Dictionary = ContentDB.record(String(info.get("id", "")))
    if String(info.get("kind", "")) == "passive":
        for effect_id in record.get("effects", []):
            var text: String = String(ContentDB.effect(String(effect_id)).get("description", ""))
            if text != "":
                return text
    return String(info.get("description", ""))


## `text` word-wrapped to `width` px at `size`, at most `max_lines` lines;
## the last line is cut with an ellipsis when text is left over.
static func wrap_lines(text: String, width: float, size: int, max_lines: int,
        font: Font = null) -> PackedStringArray:
    if font == null:
        font = ThemeDB.fallback_font
    var lines: PackedStringArray = []
    var line := ""
    var words: PackedStringArray = text.strip_edges().split(" ", false)
    var i := 0
    while i < words.size():
        var trial: String = words[i] if line == "" else line + " " + words[i]
        if line != "" and font.get_string_size(trial, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > width:
            lines.append(line)
            line = ""
            if lines.size() >= max_lines:
                break
            continue
        line = trial
        i += 1
    if line != "" and lines.size() < max_lines:
        lines.append(line)
    if i < words.size() and not lines.is_empty():
        var last: String = lines[lines.size() - 1]
        while last != "" and font.get_string_size(last + "…", HORIZONTAL_ALIGNMENT_LEFT, -1,
                size).x > width:
            last = last.substr(0, last.length() - 1)
        lines[lines.size() - 1] = last.strip_edges() + "…"
    return lines


func _draw_card() -> void:
    if current.is_empty():
        return
    var view: Vector2 = canvas.get_viewport_rect().size
    var font: Font = ThemeDB.fallback_font
    var color: Color = current.get("color", Color.WHITE)
    var slide: float = clampf((CARD_SECONDS - remaining) / 0.18, 0.0, 1.0)
    var fade: float = clampf(remaining / 0.3, 0.0, 1.0)
    var rect: Rect2 = card_rect(view)
    rect.position.x -= (1.0 - slide) * 12.0
    var kind: String = String(current.get("kind", ""))
    var heading: String = "NEW %s" % ("PERK" if kind == "passive" else kind.to_upper())
    var tags: Array = Array(ContentDB.record(String(current.get("id", ""))).get("tags", [])).filter(
        func(tag): return ContentDB.PERK_TAGS.has(String(tag)))
    canvas.draw_rect(rect, Color(0.06, 0.08, 0.12, 0.93 * fade))
    canvas.draw_rect(Rect2(rect.position, Vector2(3, rect.size.y)), Color(color, fade))
    canvas.draw_rect(rect, Color(color, 0.8 * fade), false, 1.0)
    var right: String = String(current.get("rarity", "")).to_upper()
    if not tags.is_empty():
        right = " ".join(PackedStringArray(tags)).to_upper()
    canvas.draw_string(font, rect.position + Vector2(7, 8), heading, HORIZONTAL_ALIGNMENT_LEFT,
        -1.0, 6, Color(0.75, 0.8, 0.9, fade))
    canvas.draw_string(font, rect.position + Vector2(44, 8), right, HORIZONTAL_ALIGNMENT_RIGHT,
        WIDTH - 50.0, 6, Color(color.lightened(0.3), fade))
    canvas.draw_string(font, rect.position + Vector2(7, 18), String(current.get("name", "")),
        HORIZONTAL_ALIGNMENT_LEFT, WIDTH - 12.0, 9, Color(color, fade))
    var y := 27.0
    for line in wrap_lines(summary(current), WIDTH - 12.0, SUMMARY_SIZE, SUMMARY_LINES, font):
        canvas.draw_string(font, rect.position + Vector2(7, y), line, HORIZONTAL_ALIGNMENT_LEFT,
            -1.0, SUMMARY_SIZE, Color(0.9, 0.92, 0.95, fade))
        y += 8.0
