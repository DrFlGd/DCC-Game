extends "res://scripts/ui/screen_base.gd"
## Run summary (Game state SUMMARY, GAME_DESIGN §6), shown after every
## Events.run_ended. Built from the RunState.summary() snapshot only. The seed
## sits in a read-only field (select + copy) with a Copy button.
## PR 8: "Copy run report" puts report_text() (a compact JSON summary for
## playtest reports: version, seed, outcome, build and one record per floor)
## on the clipboard with DisplayServer.clipboard_set, which the browser build
## maps to the page's clipboard API (allowed from the button press).
## Clock modes: the summary and the report name the run's floor clock
## ("Real time" / "Per room", `clock_mode`), and each floor record carries
## the seconds its door moves cost (`transit_time`, per-room mode).

const Collapse = preload("res://scripts/collapse_policy.gd")
const ShowRules = preload("res://scripts/show/show_rules.gd")
const VersionInfo = preload("res://scripts/core/version_info.gd")
## Per-floor keys copied into the run report.
const REPORT_FLOOR_KEYS := ["depth", "result", "budget", "clock_left", "time_spent", "time_earned",
    "transit_time", "grace_triggered", "grace_outcome", "rooms_explored", "rooms_total", "kills", "damage_dealt",
    "damage_taken", "run_time_seconds", "sponsor_drops", "challenges_won", "challenges_failed"]

signal retry_requested
signal new_run_requested
signal title_requested

const TITLES := {
    "victory": "VICTORY", "defeated": "YOU DIED", "collapsed": "FLOOR COLLAPSED",
    "abandoned": "RUN ABANDONED"
}

var seed_field: LineEdit
var retry_button: Button
var report_button: Button
## "Copied ..." feedback under the seed row.
var copy_label: Label
## The summary dictionary last shown.
var summary: Dictionary = {}


func _ready() -> void:
    layer = 12
    super()


func open(run_summary: Dictionary) -> void:
    summary = run_summary.duplicate(true)
    var outcome: String = String(summary.get("outcome", ""))
    var content := _begin(Vector2(360, 0), 0.92)
    content.add_child(_text(String(TITLES.get(outcome, outcome.to_upper())), 20,
        GOLD if outcome == "victory" else Color("#ec9c9d"), HORIZONTAL_ALIGNMENT_CENTER))
    content.add_child(_text(cause_line(summary), 10, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER))
    content.add_child(_text(epitaph(outcome), 9, SOFT, HORIZONTAL_ALIGNMENT_CENTER))
    content.add_child(HSeparator.new())
    _rows(content, [
        ["Depth reached", "Floor %d of %d  (%d cleared)" % [int(summary.get("depth", 1)),
            int(summary.get("target_depth", 6)), int(summary.get("floors_cleared", 0))]],
        ["Rooms explored", str(int(summary.get("rooms_entered", 0)))],
        ["Time spent / earned", "%s / %s  ·  %s clock" % [Collapse.format(float(summary.get("time_spent", 0.0))),
            Collapse.format(float(summary.get("time_earned", 0.0))),
            clock_mode_name(String(summary.get("clock_mode", "realtime"))).to_lower()]],
        ["Peak ratings", peak_line(summary.get("show", {}))],
        ["Sponsor challenges", "%d won / %d failed  ·  %d crates" % [
            int(summary.get("show", {}).get("challenges_won", 0)),
            int(summary.get("show", {}).get("challenges_failed", 0)),
            int(summary.get("show", {}).get("drops", 0))]],
        ["Kills", str(int(summary.get("kills", 0)))],
        ["Damage dealt / taken", "%d / %d" % [int(summary.get("damage_dealt", 0)),
            int(summary.get("damage_taken", 0))]],
        ["Level / XP", "%d / %d" % [int(summary.get("level", 1)), int(summary.get("xp", 0))]],
        ["Run time", format_time(float(summary.get("run_time_seconds", 0.0)))],
    ])
    var seed_row := HBoxContainer.new()
    seed_row.add_theme_constant_override("separation", 5)
    content.add_child(seed_row)
    seed_row.add_child(_text("Seed", 10, MUTED))
    seed_field = LineEdit.new()
    seed_field.text = str(int(summary.get("seed", 0)))
    seed_field.editable = false
    seed_field.focus_mode = Control.FOCUS_CLICK
    seed_field.custom_minimum_size = Vector2(110, 20)
    seed_field.add_theme_font_size_override("font_size", Accessibility.px(10))
    seed_row.add_child(seed_field)
    seed_row.add_child(_button("Copy seed", copy_seed))
    report_button = _button("Copy run report", copy_report)
    seed_row.add_child(report_button)
    copy_label = _text("", 8, MUTED, HORIZONTAL_ALIGNMENT_CENTER)
    content.add_child(copy_label)
    content.add_child(HSeparator.new())
    var actions := HBoxContainer.new()
    actions.add_theme_constant_override("separation", 6)
    actions.alignment = BoxContainer.ALIGNMENT_CENTER
    content.add_child(actions)
    retry_button = _button("Retry seed", func(): retry_requested.emit())
    actions.add_child(retry_button)
    actions.add_child(_button("New run", func(): new_run_requested.emit()))
    actions.add_child(_button("Title", func(): title_requested.emit()))
    # Wave 3C: worded for the last-used device (R / N are keyboard shortcuts).
    _add_hint(content)
    retry_button.grab_focus()


## "Real time" or "Per room" for a run's `clock_mode`.
static func clock_mode_name(mode: String) -> String:
    return "Per room" if mode == "per_room" else "Real time"


## "LEGENDARY  ·  best combo 14" from the run's show record.
static func peak_line(record: Dictionary) -> String:
    var config: Dictionary = ShowRules.default_config()
    return "%s  ·  best combo %d" % [ShowRules.tier_name(int(record.get("peak_tier", 0)), config),
        int(record.get("best_combo", 0))]


func _hint_text() -> String:
    if InputBindings.is_gamepad():
        return nav_hint("", false)
    return "R: retry seed   N: new run   " + nav_hint("", false)


func copy_seed() -> void:
    DisplayServer.clipboard_set(str(int(summary.get("seed", 0))))


## Copies report_text() to the clipboard and says so under the seed row.
## Returns the text copied.
func copy_report() -> String:
    var text: String = report_text(summary, VersionInfo.label_text())
    DisplayServer.clipboard_set(text)
    if copy_label != null:
        copy_label.text = "Run report copied (%d characters). Paste it into your playtest notes." % text.length()
    return text


## The compact run report (PLAYTEST.md): pretty-printed JSON with the version
## label, seed, outcome, cause, level, run time, the build (perks, synergies,
## skills) and one record per floor (REPORT_FLOOR_KEYS plus the peak tier).
static func report_text(run_summary: Dictionary, version: String = "") -> String:
    var floors: Array = []
    for record in run_summary.get("floors", []):
        var row := {}
        for key in REPORT_FLOOR_KEYS:
            if record.has(key):
                var value = record[key]
                row[key] = snappedf(float(value), 0.1) if value is float else value
        row["peak_tier"] = int(record.get("show", {}).get("peak_tier", 0))
        floors.append(row)
    var perks: Array = []
    for entry in run_summary.get("inventory", {}).get("passives", []):
        perks.append("%s x%d" % [String(entry.get("id", "")), int(entry.get("count", 1))])
    var skills: Array = []
    for entry in run_summary.get("skills", []):
        skills.append("%s %d" % [String(entry.get("id", "")), int(entry.get("rank", 1))])
    var report := {
        "game": "DCC Game", "version": version, "seed": int(run_summary.get("seed", 0)),
        "clock_mode": String(run_summary.get("clock_mode", "realtime")),
        "outcome": String(run_summary.get("outcome", "")), "cause": String(run_summary.get("cause", "")),
        "depth": int(run_summary.get("depth", 1)), "level": int(run_summary.get("level", 1)),
        "hp": "%d/%d" % [int(run_summary.get("hp", 0)), int(run_summary.get("max_hp", 0))],
        "run_time_seconds": snappedf(float(run_summary.get("run_time_seconds", 0.0)), 0.1),
        "kills": int(run_summary.get("kills", 0)),
        "damage_dealt": int(run_summary.get("damage_dealt", 0)),
        "damage_taken": int(run_summary.get("damage_taken", 0)),
        "peak_tier": int(run_summary.get("show", {}).get("peak_tier", 0)),
        "weapons": [String(run_summary.get("inventory", {}).get("melee", "")),
            String(run_summary.get("inventory", {}).get("ranged", ""))],
        "perks": perks, "synergies": Array(run_summary.get("synergies", [])), "skills": skills,
        "floors": floors,
    }
    return JSON.stringify(report, "  ", false)


## "Killed by Rat Scavenger on floor 2", "Collapse on floor 3", ...
static func cause_line(run_summary: Dictionary) -> String:
    var cause: String = String(run_summary.get("cause", ""))
    var depth: int = int(run_summary.get("depth", 1))
    match String(run_summary.get("outcome", "")):
        "victory":
            return "Took the exit on floor %d. The dungeon will want that back." % depth
        "defeated":
            var killer: String = cause.replace("_", " ").capitalize() if cause != "" else "something"
            return "Killed by %s on floor %d" % [killer, depth]
        "collapsed":
            return cause.capitalize() if cause != "" else "Collapse on floor %d" % depth
        "abandoned":
            return "Abandoned on floor %d" % depth
    return cause


static func epitaph(outcome: String) -> String:
    match outcome:
        "victory":
            return "Congratulations. Your prize is the knowledge that there is more dungeon."
        "defeated":
            return "Your remains have been filed under 'learning experience'."
        "collapsed":
            return "The ceiling was load-bearing. You were not."
        "abandoned":
            return "Walking away is a valid strategy. It is just not a winning one."
    return ""
