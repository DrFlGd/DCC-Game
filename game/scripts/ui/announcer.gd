extends CanvasLayer
## The dungeon "system" (GAME_DESIGN.md §8): a presentation-only announcer.
##
## Listens to `Events`, picks flavour lines from data/announcer.json through
## the pure AnnouncerBrain, and shows them as a compact toast feed (PR 5: at
## most two, top-right under the minimap, never over the room centre) plus a
## scrolling system log (Input Map action `toggle_log`, L / L3). It also runs
## achievements (data/achievements.json -> Events.achievement_unlocked), keeps
## the profile (user://profile.json) and writes a telemetry report per run
## (user://telemetry/). It never changes game state and never emits
## `Events.message`: the HUD message line stays terse gameplay status.
##
## Other systems ask for lines with
##   Events.announcement_requested.emit("chest_opened", {"enemy": "Mimic"})
## or show literal text with
##   Events.announcement_requested.emit("my_feature", {"text": "...", "priority": 3})
const Lines = preload("res://scripts/core/announcer_lines.gd")
const Brain = preload("res://scripts/core/announcer_brain.gd")
const Achievements = preload("res://scripts/core/achievements.gd")
const Profile = preload("res://scripts/core/profile.gd")
const Telemetry = preload("res://scripts/core/telemetry.gd")
const Enemies = preload("res://scripts/enemy_system.gd")
const Collapse = preload("res://scripts/collapse_policy.gd")
const ShowRules = preload("res://scripts/show/show_rules.gd")
## Wave 3C: toasts and the log follow text_scale and high_contrast; the hint
## names the live toggle_log binding for the last-used device.
const Accessibility = preload("res://scripts/core/accessibility.gd")
const InputBindings = preload("res://scripts/core/input_bindings.gd")

## Above the HUD, map, dialog and settings so toasts show over them while
## the run is live (see PANEL_LAYER for the title, summary and intermission).
## Toasts are held back while a modal (pause, level-up) is open.
const LAYER := 25
## Game states (Events.game_state_changed, Wave 2A) that count as modal.
## MAP and DIALOG are the Wave 2E floor map and choice modal.
const MODAL_STATES := ["LEVEL_UP", "PAUSED", "MAP", "DIALOG"]
## Signals from other Wave 2 teams; connected only if Events declares them.
const OPTIONAL_SIGNALS := ["grace_started", "grace_ended", "hazard_spawned", "chest_opened",
    "shrine_used", "guild_rested", "game_state_changed"]
const VICTORY_OUTCOMES := ["victory", "escaped"]
## PR 5: the toast feed stacks down from just under the minimap at the right
## edge (over the room's north-east corner), never over the middle of the
## room (D-16, 640x360). Achievement toasts use the smaller font.
const TOAST_TOP := 42.0
const TOAST_RIGHT := 3.0
const TOAST_GAP := 2.0
const TOAST_FONT := 8
const ACHIEVEMENT_FONT := 7
const TOAST_PADDING := Vector2(5, 2)
## PR 6: the in-play feed never runs below this y (logical px); toasts that
## would cross it wait (oldest stay on top), so the feed cannot creep over the
## room or other overlays. toast_rects() is the pure layout.
const TOAST_BOTTOM := 168.0
## Widest toast text (logical px) before it wraps.
const TOAST_MAX_WIDTH := 190.0
## Panel screens keep centred toasts this wide.
const PANEL_TOAST_MAX_WIDTH := 380.0
## Combo counts that get an announcer line (PR 5).
const COMBO_CALLOUTS := [8, 12, 16, 24]
## Style events (show.json) that get their own trigger (PR 5).
const STYLE_TRIGGERS := {"multi_kill": "multi_kill", "close_dodge": "close_dodge",
    "environment_kill": "environment_kill", "chain_explosion": "chain_explosion",
    "speed_room": "speed_clear", "no_hit_room": "no_hit_room"}
const LOG_FONT := 8
## Game states whose screens are centred panels: toasts stack from the bottom
## and sit on PANEL_LAYER, under those panels (12) and settings (20, 21), so a
## toast never hides a button; on the 640x360 canvas a panel at 150 % text
## fills the screen height (D-16).
const BOTTOM_TOAST_STATES := ["TITLE", "SUMMARY", "INTERMISSION"]
const PANEL_LAYER := 11
const CATEGORY_COLORS := {
    "flavour": Color("#e5eafa"), "warning": Color("#ffb36b"), "celebration": Color("#f6d48d"),
    "sponsor": Color("#d2b6ff"), "taunt": Color("#bfe3ea"), "obituary": Color("#ff9a9a"),
    "achievement": Color("#a9e7c5"), "system": Color("#9fd3ff")
}

var brain: Brain
## Parsed announcer.json ({} if it failed validation; see `problems`).
var data: Dictionary = {}
var problems: Array[String] = []
var definitions: Array = []
## Per-run achievement counters (Achievements.observe).
var tracker: Dictionary = Achievements.new_tracker()
var telemetry: Telemetry
## Seconds since this node started; the brain's clock (real time, not run time).
var clock := 0.0
## Force the modal gate shut (e.g. a screen that is not a Game state).
var modal_override := false
## Write profile and telemetry files. Under `--script` (tests) they go to user://test/.
var persist := true
var telemetry_dir := Telemetry.DEFAULT_DIR
var last_report_path := ""
var log_open := false
var enemy_names: Dictionary = {}
var _definitions_by_id: Dictionary = {}
var _state_modal := false
## Last Events.game_state_changed state ("" until 2A's signal fires).
var _game_state := ""
var _last_input_at := 0.0
var _low_hp_armed := true
var _killer := ""
var _canvas: Control
var _log_panel: PanelContainer
var _log_text: RichTextLabel
var _hint: Label
var _log_version := -1
var _log_title: Label


func _ready() -> void:
    layer = LAYER
    _configure_storage()
    data = Lines.load_data()
    problems = Lines.validate(data)
    if not problems.is_empty():
        push_warning("Announcer lines invalid, announcer muted: %s" % [problems])
        data = {}
    brain = Brain.new(data)
    definitions = Achievements.default_definitions()
    _definitions_by_id = Achievements.by_id(definitions)
    enemy_names = _load_enemy_names()
    telemetry = Telemetry.new()
    telemetry.name = "Telemetry"
    telemetry.clock = _run_clock
    add_child(telemetry)
    telemetry.attach(Events)
    _build_ui()
    Events.run_started.connect(_on_run_started)
    Events.floor_started.connect(_on_floor_started)
    Events.room_entered.connect(_on_room_entered)
    Events.room_cleared.connect(_on_room_cleared)
    Events.clock_changed.connect(_on_clock_changed)
    Events.clock_low.connect(_on_clock_low)
    Events.enemy_killed.connect(_on_enemy_killed)
    Events.player_damaged.connect(_on_player_damaged)
    Events.player_healed.connect(_on_player_healed)
    Events.player_died.connect(_on_player_died)
    Events.level_up.connect(_on_level_up)
    Events.boss_defeated.connect(_on_boss_defeated)
    Events.floor_cleared.connect(_on_floor_cleared)
    Events.run_ended.connect(_on_run_ended)
    Events.achievement_unlocked.connect(_on_achievement_unlocked)
    Events.announcement_requested.connect(_on_announcement_requested)
    Events.critical_hit.connect(_on_critical_hit)
    Events.ratings_tier_changed.connect(_on_ratings_tier_changed)
    Events.combo_changed.connect(_on_combo_changed)
    Events.style_scored.connect(_on_style_scored)
    Events.sponsor_drop_incoming.connect(_on_sponsor_drop_incoming)
    Events.sponsor_crate_opened.connect(_on_sponsor_crate_opened)
    Events.challenge_posted.connect(_on_challenge_posted)
    Events.challenge_resolved.connect(_on_challenge_resolved)
    for signal_name in OPTIONAL_SIGNALS:
        _connect_optional(signal_name)
    Events.settings_changed.connect(func(_values): apply_accessibility())
    Events.input_device_changed.connect(func(_device): apply_accessibility())
    apply_accessibility()


## Re-applies text size, contrast and hint wording to the built controls
## (toasts are drawn every frame and need nothing).
func apply_accessibility() -> void:
    if _log_panel == null:
        return
    var log_key: String = InputBindings.hint("toggle_log")
    _hint.text = "%s: system log" % log_key
    _hint.add_theme_font_size_override("font_size", Accessibility.px(8))
    _hint.add_theme_constant_override("outline_size", Accessibility.outline())
    _hint.add_theme_color_override("font_outline_color", Accessibility.OUTLINE_COLOR)
    _log_title.text = "SYSTEM LOG  (%s to close)" % log_key
    _log_title.add_theme_font_size_override("font_size", Accessibility.px(9))
    _log_text.add_theme_font_size_override("normal_font_size", Accessibility.px(LOG_FONT))
    var style := _log_panel.get_theme_stylebox("panel") as StyleBoxFlat
    if style != null:
        style.bg_color = Accessibility.panel(Color(0.03, 0.05, 0.09, 0.88))
        style.border_color = Accessibility.HIGH_CONTRAST_BORDER if Accessibility.high_contrast() \
            else Color("#5fb3b3")


## Picks a line for `trigger` (placeholders from RunState, overridden by
## `extra`) and queues it. Returns the entry, or {} if nothing was picked.
func announce(trigger: String, extra: Dictionary = {}) -> Dictionary:
    return brain.announce(trigger, _context(extra), clock)


func is_modal() -> bool:
    return modal_override or _state_modal or _menu_open()


func toggle_log() -> void:
    log_open = not log_open
    _log_panel.visible = log_open
    _log_version = -1


func _process(delta: float) -> void:
    clock += delta
    brain.set_modal(is_modal(), clock)
    _check_idle()
    brain.update(clock)
    _layout_ui()
    _canvas.queue_redraw()
    if log_open and _log_version != brain.log_version:
        _refresh_log()


func _input(event: InputEvent) -> void:
    if event is InputEventMouseMotion or (event is InputEventJoypadMotion \
            and absf((event as InputEventJoypadMotion).axis_value) > 0.3) \
            or (event.is_pressed() and not event.is_echo()):
        _last_input_at = clock
    if InputMap.has_action("toggle_log") and event.is_action_pressed("toggle_log"):
        toggle_log()
        get_viewport().set_input_as_handled()


# --- Signal handlers ---------------------------------------------------------

func _on_run_started(run_seed: int) -> void:
    brain.reset_run(run_seed)
    _track("run_started", {"seed": run_seed})
    _low_hp_armed = true
    _killer = ""
    _last_input_at = clock
    announce("run_started")


func _on_floor_started(depth: int, _floor: Dictionary) -> void:
    _track("floor_started", {"depth": depth})
    if depth > 1:
        announce("floor_started")


func _on_room_entered(room_id: int, kind: String, entry: Dictionary, first_visit: bool) -> void:
    _track("room_entered", {"room_id": room_id, "kind": kind, "first_visit": first_visit,
        "door": not entry.is_empty()})
    if entry.is_empty():
        return  # a floor's start room: run_started / floor_started speak for it
    if kind == "boss" and not RunState.boss_defeated:
        announce("boss_room_entered")
    elif first_visit or kind == "start" or kind == "boss":
        announce("room_entered." + kind)


func _on_room_cleared(room_id: int) -> void:
    _track("room_cleared", {"room_id": room_id})


func _on_clock_changed(before: float, after: float, reason: String) -> void:
    _track("clock_changed", {"before": before, "after": after, "reason": reason})


## PR 5: the real-time clock drained past a low-time threshold; the first
## (clock_low_seconds, 30 s) gets a warning line, a lower one (10 s) the
## critical warning.
func _on_clock_low(threshold: float) -> void:
    _track("clock_low", {"threshold": threshold})
    if threshold >= float(brain.settings["clock_low_seconds"]) - 0.01:
        announce("clock_low")
    else:
        announce("clock_critical")


# --- The show (PR 5) ------------------------------------------------------------

func _on_ratings_tier_changed(tier: int, previous: int) -> void:
    _track("ratings_tier_changed", {"tier": tier, "previous": previous})
    var context := {"tier": ShowRules.tier_name(tier, ShowRules.default_config())}
    if tier > previous:
        announce("ratings_legendary" if tier >= ShowRules.tiers(ShowRules.default_config()).size() - 1
            else "ratings_up", context)
    elif tier < previous:
        announce("ratings_down", context)


func _on_combo_changed(combo: int, multiplier: float) -> void:
    _track("combo_changed", {"combo": combo, "multiplier": multiplier})
    if COMBO_CALLOUTS.has(combo):
        announce("combo_big", {"combo": combo})


func _on_style_scored(kind: String, points: float, info: Dictionary) -> void:
    var fields: Dictionary = {"kind": kind, "points": points}
    for key in ["count", "combo", "challenge"]:
        if info.has(key):
            fields[key] = info[key]
    _track("style_scored", fields)
    if not STYLE_TRIGGERS.has(kind):
        return
    var context := {}
    if info.has("count"):
        context["count"] = int(info["count"])
    if info.has("enemy"):
        context["enemy"] = enemy_name(String(info["enemy"]))
    else:
        context["enemy"] = "enemy"
    announce(String(STYLE_TRIGGERS[kind]), context)


func _on_sponsor_drop_incoming(_position: Vector2, reason: String) -> void:
    _track("sponsor_drop_incoming", {"reason": reason})
    if reason != "challenge":  # challenge_won already speaks for the prize
        announce("sponsor_drop")


func _on_sponsor_crate_opened(contents: Dictionary) -> void:
    _track("sponsor_crate_opened", {"kind": String(contents.get("kind", ""))})
    announce("sponsor_crate", {"contents": String(contents.get("label", "a mystery"))})


func _on_challenge_posted(room_id: int, challenge: Dictionary) -> void:
    _track("challenge_posted", {"room_id": room_id, "id": String(challenge.get("id", ""))})
    announce("challenge_posted", {"challenge": String(challenge.get("text", ""))})


func _on_challenge_resolved(room_id: int, challenge: Dictionary, success: bool) -> void:
    _track("challenge_resolved", {"room_id": room_id, "id": String(challenge.get("id", "")),
        "success": success})
    announce("challenge_won" if success else "challenge_failed",
        {"challenge": String(challenge.get("text", ""))})


func _on_enemy_killed(definition_id: String, xp: int, _position: Vector2) -> void:
    _track("enemy_killed", {"definition_id": definition_id, "xp": xp})
    var context := {"enemy": enemy_name(definition_id)}
    if int(tracker["run.kills"]) == 1:
        announce("first_blood", context)
        return
    var streak: int = int(tracker["run.streak"])
    var streak_key := "kill_streak.%d" % streak
    if brain.has_trigger(streak_key):
        context["streak"] = streak
        announce(streak_key, context)
    else:
        announce("enemy_killed." + definition_id, context)


## PR 3: a critical hit by the crawler. Low priority with long per-line
## cooldowns in the data, so crits colour the feed without flooding it.
func _on_critical_hit(definition_id: String, amount: int, _killed: bool) -> void:
    announce("critical_hit", {"enemy": enemy_name(definition_id), "damage": amount})


func _on_player_damaged(amount: int, source: String) -> void:
    _track("player_damaged", {"amount": amount, "source": source})
    if RunState.hp <= 0:
        return
    var max_hp: int = maxi(1, RunState.max_hp)
    var fraction: float = float(RunState.hp) / float(max_hp)
    var context := {"enemy": enemy_name(source), "damage": amount}
    if _low_hp_armed and fraction <= float(brain.settings["low_hp_fraction"]):
        _low_hp_armed = false
        announce("low_hp", context)
    elif float(amount) >= float(brain.settings["big_hit_fraction"]) * float(max_hp):
        announce("player_damaged_big", context)


func _on_player_healed(_amount: int) -> void:
    if float(RunState.hp) / float(maxi(1, RunState.max_hp)) >= float(brain.settings["low_hp_rearm_fraction"]):
        _low_hp_armed = true


func _on_player_died(cause: String) -> void:
    _killer = cause
    _track("player_died", {"cause": cause})


func _on_level_up(level: int, pending_points: int) -> void:
    _track("level_up", {"level": level, "pending_points": pending_points})
    announce("level_up")


func _on_boss_defeated(definition_id: String) -> void:
    _track("boss_defeated", {"definition_id": definition_id})
    announce("boss_defeated", {"enemy": enemy_name(definition_id)})


func _on_floor_cleared(depth: int) -> void:
    _track("floor_cleared", {"depth": depth})
    announce("floor_cleared")


func _on_run_ended(outcome: String, summary: Dictionary) -> void:
    if _killer.is_empty() and outcome == "defeated":
        _killer = String(summary.get("cause", ""))
    if outcome == "defeated" and String(tracker["run.cause"]).is_empty():
        tracker["run.cause"] = _killer
    _track("run_ended", {"outcome": outcome})
    var key: String = "run_ended." + ("victory" if VICTORY_OUTCOMES.has(outcome) else outcome)
    announce(key, {"enemy": enemy_name(_killer)})
    var profile: Dictionary = Profile.current()
    Profile.record_run(profile, summary, outcome, _killer, int(tracker["run.floors_cleared"]))
    if not persist:
        return
    Profile.save_current()
    var unix: int = int(Time.get_unix_time_from_system())
    var report: Dictionary = telemetry.build_report(summary, RunState.clock_ledger,
        brain.history, unix)
    last_report_path = Telemetry.write_report(report, telemetry_dir)


func _on_achievement_unlocked(id: String) -> void:
    var unix: int = int(Time.get_unix_time_from_system())
    if not Profile.unlock(Profile.current(), id, RunState.seed, unix):
        return
    telemetry.note_unlock(id, unix)
    if persist:
        Profile.save_current()
    var definition: Dictionary = _definitions_by_id.get(id, {})
    announce("achievement_unlocked", {"achievement": String(definition.get("title", id)),
        "quip": String(definition.get("quip", ""))})


func _on_announcement_requested(trigger: String, context: Dictionary) -> void:
    if brain.has_trigger(trigger):
        announce(trigger, context)
    elif context.has("text"):
        brain.custom(String(context["text"]), int(context.get("priority", 2)),
            String(context.get("category", "system")), clock, trigger)


func _on_optional(signal_name: String, args: Array) -> void:
    match signal_name:
        "game_state_changed":
            _game_state = String(args[1]) if args.size() >= 2 else ""
            _state_modal = MODAL_STATES.has(_game_state)
            layer = PANEL_LAYER if BOTTOM_TOAST_STATES.has(_game_state) else LAYER
        "grace_started":
            _track(signal_name, {})
            announce("grace_started")
        "grace_ended":
            var declined: bool = not args.is_empty() and args[0] is bool and not args[0]
            if RunState.outcome == "running" and RunState.hp > 0 and not declined:
                _track(signal_name, {})
                announce("grace_stabilised")
        "hazard_spawned":
            announce("hazard_spawned")
        _:
            _track(signal_name, {})
            announce(signal_name)


# --- Helpers -----------------------------------------------------------------

## Display name for an enemy definition id ("" -> "dungeon").
func enemy_name(definition_id: String) -> String:
    if definition_id.is_empty():
        return "dungeon"
    return String(enemy_names.get(definition_id, definition_id.replace("_", " ").capitalize()))


## Folds an event into the achievement tracker and emits any unlocks.
func _track(type: String, fields: Dictionary) -> void:
    var event: Dictionary = fields.duplicate()
    event["type"] = type
    event["time"] = _run_clock()
    Achievements.observe(tracker, event)
    var profile: Dictionary = Profile.current()
    var snapshot: Dictionary = Achievements.build_snapshot(tracker, _live(), profile["stats"],
        profile["achievements"])
    for id in Achievements.evaluate(snapshot, event, definitions):
        Events.achievement_unlocked.emit(id)


func _context(extra: Dictionary) -> Dictionary:
    var context := {
        "depth": RunState.depth, "kills": int(RunState.telemetry.get("kills", 0)),
        "clock": Collapse.format(RunState.clock), "seed": RunState.seed, "level": RunState.level,
        "hp": maxi(0, RunState.hp), "max_hp": RunState.max_hp, "xp": RunState.xp,
        "room": RunState.current_room_id, "clock_mode": RunState.clock_mode
    }
    context.merge(extra, true)
    return context


func _live() -> Dictionary:
    return {"hp": RunState.hp, "max_hp": RunState.max_hp, "clock": RunState.clock,
        "depth": RunState.depth, "level": RunState.level, "outcome": RunState.outcome,
        "seed": RunState.seed, "run_time": _run_clock()}


func _run_clock() -> float:
    return float(RunState.telemetry.get("run_time_seconds", 0.0))


func _check_idle() -> void:
    var playing: bool = _game_state.is_empty() or _game_state == "RUNNING"
    if RunState.floor.is_empty() or RunState.outcome != "running" or brain.modal or not playing:
        _last_input_at = clock
        return
    var idle: float = clock - _last_input_at
    if idle >= float(brain.settings["idle_seconds"]):
        announce("idle", {"idle": int(idle)})
        _last_input_at = clock


func _menu_open() -> bool:
    var parent: Node = get_parent()
    if parent == null:
        return false
    var menu = parent.get("character_menu")
    return menu is Object and is_instance_valid(menu) and menu.has_method("is_open") \
        and bool(menu.is_open())


func _connect_optional(signal_name: String) -> void:
    if not Events.has_signal(signal_name):
        return
    var arity := 0
    for info in Events.get_signal_list():
        if info["name"] == signal_name:
            arity = (info["args"] as Array).size()
    var handler: Callable
    match arity:
        0: handler = func(): _on_optional(signal_name, [])
        1: handler = func(a): _on_optional(signal_name, [a])
        2: handler = func(a, b): _on_optional(signal_name, [a, b])
        3: handler = func(a, b, c): _on_optional(signal_name, [a, b, c])
        4: handler = func(a, b, c, d): _on_optional(signal_name, [a, b, c, d])
        _: return
    Events.connect(signal_name, handler)


## Tests (`--script`) keep their profile and telemetry away from the player's.
func _configure_storage() -> void:
    if not OS.get_cmdline_args().has("--script"):
        return
    if Profile.profile_path == Profile.DEFAULT_PATH:
        Profile.use_path("user://test/profile.json")
    if telemetry_dir == Telemetry.DEFAULT_DIR:
        telemetry_dir = "user://test/telemetry"


func _load_enemy_names() -> Dictionary:
    var names: Dictionary = {}
    var catalogue: Dictionary = Enemies.load_catalogue()
    var enemies: Dictionary = catalogue.get("enemies", {})
    for id in enemies:
        names[String(id)] = String(enemies[id].get("name", id))
    return names


# --- Drawing -----------------------------------------------------------------

func _build_ui() -> void:
    _canvas = Control.new()
    _canvas.name = "Toasts"
    _canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    _canvas.draw.connect(_draw_toasts)
    add_child(_canvas)
    _log_panel = PanelContainer.new()
    _log_panel.name = "SystemLog"
    _log_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var style := StyleBoxFlat.new()
    style.bg_color = Color(0.03, 0.05, 0.09, 0.88)
    style.border_color = Color("#5fb3b3")
    style.set_border_width_all(1)
    style.set_corner_radius_all(3)
    style.set_content_margin_all(6)
    _log_panel.add_theme_stylebox_override("panel", style)
    var column := VBoxContainer.new()
    column.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _log_panel.add_child(column)
    var title := Label.new()
    _log_title = title
    title.text = "SYSTEM LOG  (L to close)"
    title.add_theme_font_size_override("font_size", 9)
    title.add_theme_color_override("font_color", Color("#f6d48d"))
    column.add_child(title)
    _log_text = RichTextLabel.new()
    _log_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _log_text.scroll_active = true
    _log_text.scroll_following = true
    _log_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
    _log_text.add_theme_font_size_override("normal_font_size", LOG_FONT)
    column.add_child(_log_text)
    _log_panel.visible = false
    add_child(_log_panel)
    _hint = Label.new()
    _hint.text = "L: system log"
    _hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _hint.add_theme_font_size_override("font_size", 8)
    _hint.add_theme_color_override("font_color", Color(0.75, 0.85, 0.9, 0.55))
    add_child(_hint)


func _layout_ui() -> void:
    # D-16: the log docks on the right over the room (below the toasts'
    # band); the "L: system log" hint left the HUD with the other control
    # hints (they live on the controls screen and in the pause menu).
    var view: Vector2 = get_viewport().get_visible_rect().size
    var width: float = clampf(view.x * 0.34, 160.0, 240.0)
    _log_panel.position = Vector2(view.x - width - 4.0, 100.0)
    _log_panel.size = Vector2(width, maxf(80.0, view.y - 104.0))
    _hint.position = Vector2(view.x - _hint.get_minimum_size().x - 4.0, view.y - 14.0)
    _hint.visible = false


func _refresh_log() -> void:
    _log_version = brain.log_version
    _log_text.clear()
    for entry in brain.log_lines:
        _log_text.push_color(CATEGORY_COLORS.get(entry["category"], Color.WHITE))
        _log_text.add_text("• " + String(entry["text"]).replace("\n", " — "))
        _log_text.pop()
        _log_text.newline()


## PR 5 feed: in play the toasts stack down from TOAST_TOP at the right edge
## (left-aligned text, at most TOAST_MAX_WIDTH wide); over the title,
## intermission and summary panels they stay centred and stack up from the
## bottom edge so they do not hide the panel's top.
func _draw_toasts() -> void:
    var font: Font = ThemeDB.fallback_font
    var view: Vector2 = _canvas.size
    var contrast: bool = Accessibility.high_contrast()
    var from_bottom: bool = BOTTOM_TOAST_STATES.has(_game_state)
    var limit: float = PANEL_TOAST_MAX_WIDTH if from_bottom else TOAST_MAX_WIDTH
    var max_text: float = minf(limit, view.x - 40.0) - TOAST_PADDING.x * 2.0
    var align: int = HORIZONTAL_ALIGNMENT_CENTER if from_bottom else HORIZONTAL_ALIGNMENT_LEFT
    # Larger text makes the HUD strip taller; the toasts move down with it.
    var y: float = TOAST_TOP + 24.0 * (Accessibility.text_scale() - 1.0)
    if from_bottom:
        y = view.y - 4.0
    var sizes: Array = []
    var widths: Array = []
    var fonts: Array = []
    for entry in brain.on_screen:
        var text: String = String(entry["text"])
        var font_size: int = Accessibility.px(ACHIEVEMENT_FONT if String(entry["category"])
            == "achievement" else TOAST_FONT)
        var natural: Vector2 = font.get_multiline_string_size(text, align, -1, font_size)
        var text_width: float = minf(natural.x, max_text)
        var text_size: Vector2 = font.get_multiline_string_size(text, align, text_width, font_size)
        sizes.append(Vector2(text_width, text_size.y) + TOAST_PADDING * 2.0)
        widths.append(text_width)
        fonts.append(font_size)
    var rects: Array = toast_rects(sizes, view, from_bottom, y)
    for index in range(rects.size()):
        var entry: Dictionary = brain.on_screen[index]
        var text: String = String(entry["text"])
        var alpha: float = brain.alpha_for(entry, clock)
        var font_size: int = int(fonts[index])
        var text_width: float = float(widths[index])
        var box: Rect2 = rects[index]
        var accent: Color = CATEGORY_COLORS.get(entry["category"], Color.WHITE)
        var strong: bool = int(entry["priority"]) >= 4 or contrast
        _canvas.draw_rect(box, Color(0.0, 0.0, 0.0, alpha) if contrast
            else Color(0.03, 0.05, 0.09, 0.86 * alpha))
        if strong:
            _canvas.draw_rect(box, Color(accent, alpha), false, 1.0)
        # A category stripe on the left edge keeps the feed scannable.
        _canvas.draw_rect(Rect2(box.position, Vector2(2.0, box.size.y)), Color(accent, alpha))
        var text_at: Vector2 = box.position + Vector2(TOAST_PADDING.x,
            TOAST_PADDING.y + font.get_ascent(font_size))
        if contrast:
            _canvas.draw_multiline_string_outline(font, text_at, text, align,
                text_width, font_size, -1, Accessibility.OUTLINE, Color(0, 0, 0, alpha))
        _canvas.draw_multiline_string(font, text_at, text, align,
            text_width, font_size, -1, Color(accent, alpha))


## PR 6: the toast boxes for `sizes` (in feed order) on a `view` canvas. In
## play they stack down from `top` at the right edge, TOAST_GAP apart, and
## stop before TOAST_BOTTOM (the rest are left out); on panel screens they
## are centred and stack up from the bottom edge. Boxes never overlap.
static func toast_rects(sizes: Array, view: Vector2, from_bottom: bool, top: float) -> Array:
    var rects: Array = []
    var y: float = top
    for size in sizes:
        var box_size: Vector2 = size
        var box := Rect2(Vector2(view.x - TOAST_RIGHT - box_size.x, y), box_size)
        if from_bottom:
            box.position = Vector2((view.x - box_size.x) * 0.5, y - box_size.y)
            if box.position.y < 0.0:
                break
            y -= box_size.y + TOAST_GAP
        else:
            if box.end.y > maxf(TOAST_BOTTOM, top + box_size.y):
                break
            y += box_size.y + TOAST_GAP
        rects.append(box)
    return rects
