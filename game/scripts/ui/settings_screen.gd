extends "res://scripts/ui/screen_base.gd"
## Settings page, reachable from the title screen and the pause menu. Edits a
## Settings instance (scripts/core/settings.gd) in place and emits
## `setting_changed(key, value)` after each accepted change; Game saves,
## applies window changes and emits Events.settings_changed. `closed` fires
## when Back (or Esc, routed by Game) closes the page.
##
## Wave 3C: accessibility rows (text size, high contrast, reduced flash,
## colour-blind telegraphs, gamepad aim assist) and a "Remap controls…" row that
## opens the controls screen (ui/controls_screen.gd, a child of this node).
## Rebinding there is relayed as setting_changed("input_bindings", overrides)
## so Game saves it like any other setting. Changing text size or contrast
## rebuilds this page at once, keeping focus. The rows sit in a scroll box so
## the page fits a 480 px tall window at 150 % text.
## Clock modes (after v0.2.0): a "Floor clock" row (Real time / Per room) with
## a one-line hint for the chosen mode. The mode applies from the next run.
## In the pause menu a mode other than the run's adds "From the next run."
## Royal cat rework: a "Companion" row (Cat / Off / Hound, Settings.companion)
## that also applies from the next run.

signal setting_changed(key: String, value: Variant)
signal closed

const Settings = preload("res://scripts/core/settings.gd")
const ControlsScreen = preload("res://scripts/ui/controls_screen.gd")
## Settings that change how this page itself looks (rebuilt after a change).
const RESTYLE_KEYS := ["text_scale", "high_contrast"]
## Floor clock options, in Settings.CLOCK_MODES order: name and one-line hint.
const CLOCK_MODE_NAMES := ["Real time", "Per room"]
const CLOCK_MODE_HINTS := ["Drains while you play.", "Only door moves cost time."]
## Companion options, in Settings.COMPANION_MODES order.
const COMPANION_NAMES := ["Cat", "Off", "Hound"]

var settings
var back_button: Button
var controls_button: Button
var controls_screen: ControlsScreen
var volume_label: Label
var music_label: Label
var sfx_label: Label
var shake_label: Label
var clock_hint: Label
## The run's clock mode while a run is in progress ("" on the title screen);
## the hint says when the chosen mode differs from it.
var run_clock_mode := ""


func _ready() -> void:
    layer = 20
    super()
    controls_screen = ControlsScreen.new()
    controls_screen.name = "ControlsScreen"
    add_child(controls_screen)
    controls_screen.bindings_changed.connect(func():
        setting_changed.emit("input_bindings", InputBindings.overrides()))
    controls_screen.closed.connect(_on_controls_closed)


## `current_run_mode` is the clock mode of the run in progress (the pause
## menu), "" when there is none (the title screen).
func open(target_settings, current_run_mode: String = "") -> void:
    settings = target_settings
    run_clock_mode = current_run_mode
    _build_page("")


func _build_page(focus_name: String) -> void:
    var content := _begin(Vector2(380, 0), 0.75)
    content.add_child(_text("SETTINGS", 18, GOLD))
    var scroll := ScrollContainer.new()
    var view_height: float = 360.0
    if is_inside_tree():
        view_height = get_viewport().get_visible_rect().size.y
    scroll.custom_minimum_size = Vector2(370, clampf(view_height - 130.0 * Accessibility.text_scale(),
        100.0, 280.0))
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    scroll.follow_focus = true
    content.add_child(scroll)
    var grid := GridContainer.new()
    grid.columns = 2
    grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    grid.add_theme_constant_override("h_separation", 12)
    grid.add_theme_constant_override("v_separation", 4)
    scroll.add_child(grid)

    # The browser build fills the page, so it has no window resolution row.
    # `first` gets the initial focus.
    var first: Control = null
    if not OS.has_feature("web"):
        grid.add_child(_label("Window resolution"))
        var resolution := OptionButton.new()
        resolution.name = "resolution"
        for preset in Settings.RESOLUTION_PRESETS:
            resolution.add_item("%d × %d" % [preset.x, preset.y])
        resolution.select(Settings.RESOLUTION_PRESETS.find(settings.resolution))
        resolution.item_selected.connect(func(index: int):
            change("resolution", Settings.RESOLUTION_PRESETS[index]))
        _style_control(resolution)
        grid.add_child(resolution)
        first = resolution

    grid.add_child(_label("Fullscreen"))
    var fullscreen_toggle := _toggle("fullscreen")
    grid.add_child(fullscreen_toggle)
    if first == null:
        first = fullscreen_toggle

    volume_label = _label("")
    grid.add_child(volume_label)
    grid.add_child(_slider(settings.master_volume, "master_volume"))
    music_label = _label("")
    grid.add_child(music_label)
    grid.add_child(_slider(settings.music_volume, "music_volume"))
    sfx_label = _label("")
    grid.add_child(sfx_label)
    grid.add_child(_slider(settings.sfx_volume, "sfx_volume"))

    grid.add_child(_label("Damage numbers"))
    grid.add_child(_toggle("show_damage_numbers"))

    shake_label = _label("")
    grid.add_child(shake_label)
    grid.add_child(_slider(settings.screen_shake, "screen_shake"))

    # Wave 3C accessibility.
    grid.add_child(_label("Text size"))
    var text_size := OptionButton.new()
    text_size.name = "text_scale"
    for option in Settings.TEXT_SCALES:
        text_size.add_item("%d %%" % roundi(float(option) * 100.0))
    text_size.select(maxi(0, Settings.TEXT_SCALES.find(settings.text_scale)))
    text_size.item_selected.connect(func(index: int):
        change("text_scale", Settings.TEXT_SCALES[index]))
    _style_control(text_size)
    grid.add_child(text_size)
    grid.add_child(_label("High contrast"))
    grid.add_child(_toggle("high_contrast"))
    grid.add_child(_label("Reduced flashing"))
    grid.add_child(_toggle("reduced_flash"))
    grid.add_child(_label("Patterned telegraphs"))
    grid.add_child(_toggle("colorblind_telegraphs"))
    grid.add_child(_label("Gamepad aim assist"))
    grid.add_child(_toggle("aim_assist"))
    # Art direction PR: lighting quality and the broadcast filter.
    grid.add_child(_label("Lighting"))
    var lighting := OptionButton.new()
    lighting.name = "lighting"
    for mode in Settings.LIGHTING_MODES:
        lighting.add_item(String(mode).capitalize())
    lighting.select(maxi(0, Settings.LIGHTING_MODES.find(settings.lighting)))
    lighting.item_selected.connect(func(index: int):
        change("lighting", Settings.LIGHTING_MODES[index]))
    _style_control(lighting)
    grid.add_child(lighting)
    grid.add_child(_label("Broadcast filter"))
    grid.add_child(_toggle("broadcast_filter"))
    # Gameplay: the floor clock mode (applies from the next run).
    grid.add_child(_label("Floor clock"))
    var clock_mode := OptionButton.new()
    clock_mode.name = "clock_mode"
    for option in CLOCK_MODE_NAMES:
        clock_mode.add_item(option)
    clock_mode.select(maxi(0, Settings.CLOCK_MODES.find(settings.clock_mode)))
    clock_mode.item_selected.connect(func(index: int):
        change("clock_mode", Settings.CLOCK_MODES[index]))
    _style_control(clock_mode)
    grid.add_child(clock_mode)
    grid.add_child(Control.new())
    clock_hint = _text("", 8, MUTED)
    clock_hint.name = "clock_hint"
    clock_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    clock_hint.custom_minimum_size.x = 150
    grid.add_child(clock_hint)
    # Gameplay: the run companion (applies from the next run).
    grid.add_child(_label("Companion"))
    var companion := OptionButton.new()
    companion.name = "companion"
    for option in COMPANION_NAMES:
        companion.add_item(option)
    companion.select(maxi(0, Settings.COMPANION_MODES.find(settings.companion)))
    companion.item_selected.connect(func(index: int):
        change("companion", Settings.COMPANION_MODES[index]))
    _style_control(companion)
    grid.add_child(companion)
    # Last row of the grid so D-pad down reaches it before Back.
    grid.add_child(_label("Controls"))
    controls_button = _button("Remap controls…", open_controls)
    controls_button.name = "controls"
    grid.add_child(controls_button)
    _update_labels()

    var note := _text("Music also sets the ambience; effects also set menu sounds. Reduced flashing"
        + " also caps hit-stop and screen shake; high contrast hides the broadcast filter."
        + " The floor clock and the companion apply from the next run. Saved to user://settings.cfg.", 8, MUTED)
    note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    note.custom_minimum_size.x = 370
    content.add_child(note)
    back_button = _button("Back", close)
    back_button.name = "back"
    content.add_child(back_button)
    _add_hint(content)
    var target: Node = center.find_child(focus_name, true, false) if focus_name != "" else null
    if target is Control:
        (target as Control).grab_focus()
    else:
        first.grab_focus()


## Applies one change through Settings validation; emits setting_changed when
## the value was accepted. Text size and contrast rebuild the page.
func change(key: String, value) -> bool:
    if settings == null or not settings.set_value(key, value):
        return false
    _update_labels()
    setting_changed.emit(key, settings.get(key))
    if RESTYLE_KEYS.has(key) and is_open():
        call_deferred("_build_page", key)
    return true


## Opens the controls screen above this page.
func open_controls() -> void:
    if is_open():
        controls_screen.open()


## Esc / Start (through Game) and B: closes the controls screen when it is
## open (cancelling a capture first), otherwise this page.
func back() -> void:
    if controls_screen != null and controls_screen.is_open():
        if controls_screen.is_capturing():
            controls_screen.cancel_capture()
        else:
            controls_screen.close()
        return
    close()


func close() -> void:
    if controls_screen != null and controls_screen.is_open():
        controls_screen.close()
    var was_open: bool = is_open()
    super()
    if was_open:
        closed.emit()


func _on_cancel() -> bool:
    back()
    return true


func _on_controls_closed() -> void:
    if is_open() and controls_button != null and is_instance_valid(controls_button):
        controls_button.grab_focus()


func _label(value: String) -> Label:
    return _text(value, 10, MUTED)


func _toggle(key: String) -> CheckButton:
    var toggle := CheckButton.new()
    toggle.name = key
    toggle.button_pressed = bool(settings.get(key))
    toggle.toggled.connect(func(on: bool): change(key, on))
    _style_control(toggle)
    return toggle


func _style_control(control: Control) -> void:
    control.add_theme_font_size_override("font_size", Accessibility.px(10))


func _slider(value: float, key: String) -> HSlider:
    var slider := HSlider.new()
    slider.name = key
    slider.min_value = 0
    slider.max_value = 100
    slider.step = 5
    slider.value = round(value * 100.0)
    slider.custom_minimum_size = Vector2(140, 16)
    slider.value_changed.connect(func(v: float): change(key, v / 100.0))
    return slider


func _update_labels() -> void:
    if volume_label != null and is_instance_valid(volume_label):
        volume_label.text = "Master volume  %d%%" % roundi(settings.master_volume * 100.0)
    if music_label != null and is_instance_valid(music_label):
        music_label.text = "Music volume  %d%%" % roundi(settings.music_volume * 100.0)
    if sfx_label != null and is_instance_valid(sfx_label):
        sfx_label.text = "Effects volume  %d%%" % roundi(settings.sfx_volume * 100.0)
    if shake_label != null and is_instance_valid(shake_label):
        shake_label.text = "Screen shake  %d%%" % roundi(settings.screen_shake * 100.0)
    if clock_hint != null and is_instance_valid(clock_hint):
        clock_hint.text = clock_mode_hint(settings.clock_mode, run_clock_mode)


## The hint under the Floor clock row: what `mode` does, plus "from the next
## run" while a run in `run_mode` is in progress with another mode.
static func clock_mode_hint(mode: String, run_mode: String = "") -> String:
    var hint: String = CLOCK_MODE_HINTS[maxi(0, Settings.CLOCK_MODES.find(mode))]
    if run_mode != "" and run_mode != mode:
        hint += " From the next run."
    return hint
