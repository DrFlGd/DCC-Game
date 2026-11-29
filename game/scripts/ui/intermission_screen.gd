extends "res://scripts/ui/screen_base.gd"
## Between-floor screen (Game state INTERMISSION, GAME_DESIGN §5): floor recap
## from RunState.floor_stats() and a single Descend button. Simulation and the
## run clock are frozen while it is open.

const Biomes = preload("res://scripts/biomes.gd")
const Collapse = preload("res://scripts/collapse_policy.gd")
const ShowRules = preload("res://scripts/show/show_rules.gd")

signal descend_requested

var descend_button: Button
## The recap dictionary last shown (for tests and the announcer).
var recap: Dictionary = {}


func _ready() -> void:
    layer = 12
    super()


## `floor_recap` is RunState.close_floor() plus "healed" (HP restored here).
func open(floor_recap: Dictionary, next_depth: int, target_depth: int, hp: int,
        max_hp: int) -> void:
    recap = floor_recap.duplicate(true)
    var depth: int = int(recap.get("depth", next_depth - 1))
    var content := _begin(Vector2(330, 0), 0.9)
    content.add_child(_text("FLOOR %d CLEARED" % depth, 20, GOLD, HORIZONTAL_ALIGNMENT_CENTER))
    content.add_child(_text(quip(recap), 9, SOFT, HORIZONTAL_ALIGNMENT_CENTER))
    content.add_child(HSeparator.new())
    _rows(content, [
        ["Rooms explored", "%d / %d" % [int(recap.get("rooms_explored", 0)),
            int(recap.get("rooms_total", 0))]],
        ["Clock left", "%s of %s" % [Collapse.format(float(recap.get("clock_left", 0.0))),
            Collapse.format(float(recap.get("budget", 0.0)))]],
        ["Peak ratings", show_line(recap.get("show", {}))],
        ["Ratings bonus", bonus_line(recap.get("show", {}))],
        ["Kills", str(int(recap.get("kills", 0)))],
        ["Damage taken", str(int(recap.get("damage_taken", 0)))],
        ["Floor time", format_time(float(recap.get("run_time_seconds", 0.0)))],
        ["Patched up", "+%d HP  (now %d/%d)" % [int(recap.get("healed", 0)), hp, max_hp]],
    ])
    content.add_child(HSeparator.new())
    descend_button = _button("Descend to floor %d of %d" % [next_depth, target_depth],
        func(): descend_requested.emit())
    content.add_child(descend_button)
    # Wave 3B: where the next floor leads (biome by depth).
    content.add_child(_text("Next: %s" % Biomes.display_name(Biomes.for_depth(next_depth)),
        8, SOFT, HORIZONTAL_ALIGNMENT_CENTER))
    content.add_child(_text("Leftover time does not carry over. The next floor sets its own clock.",
        8, MUTED, HORIZONTAL_ALIGNMENT_CENTER))
    descend_button.grab_focus()


## "MUST-SEE  ·  best combo 9" from a show record (floor or run).
static func show_line(record: Dictionary) -> String:
    var config: Dictionary = ShowRules.default_config()
    return "%s  ·  best combo %d" % [ShowRules.tier_name(int(record.get("peak_tier", 0)), config),
        int(record.get("best_combo", 0))]


## The end-of-floor ratings bonus: the show score's tier, its credits and
## the sponsor pick waiting on the next floor at a high tier.
static func bonus_line(record: Dictionary) -> String:
    var config: Dictionary = ShowRules.default_config()
    var text: String = "%s show: +%d cr" % [ShowRules.tier_name(int(record.get("bonus_tier", 0)), config),
        int(record.get("bonus_credits", 0))]
    if bool(record.get("bonus_pick", false)):
        text += ", sponsor pick next floor"
    return text


## One original "dungeon system" line keyed to how the floor went.
static func quip(floor_recap: Dictionary) -> String:
    var left: float = float(floor_recap.get("clock_left", 0.0))
    if left <= 0.5:
        return "Exact change. Accounting is impressed and slightly annoyed."
    if left <= 15.0:
        return "That was close. The ceiling sends its regards."
    if int(floor_recap.get("show", {}).get("peak_tier", 0)) >= 4:
        return "The audience is still screaming. Please descend before they want an encore."
    if int(floor_recap.get("damage_taken", 0)) == 0:
        return "Not a scratch. The insurance department has opened an inquiry."
    if int(floor_recap.get("rooms_explored", 0)) * 2 < int(floor_recap.get("rooms_total", 0)):
        return "Efficient. Unsightly, but efficient. Please mind the stairwell."
    return "Floor processed. Please do not linger in the stairwell."
