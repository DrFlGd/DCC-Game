extends RefCounted
## Player settings persisted to `user://settings.cfg` (ConfigFile, section
## [settings]). Plain RefCounted, not an autoload: a test can build its own
## instance with a scratch path, and no autoload identifier is involved.
##
## The game uses one shared instance: `Settings.shared()` (with
## `const Settings = preload("res://scripts/core/settings.gd")`). Game loads it
## in _ready, applies the window settings, saves on every change made from the
## settings screen or the pause menu, and then emits
## `Events.settings_changed(values)`. Feature code (damage numbers, screen
## shake, audio) reads `Settings.shared()` and listens to that signal.
##
## Wave 3C adds the accessibility keys (text_scale, high_contrast,
## reduced_flash, colorblind_telegraphs, aim_assist; scripts/core/accessibility.gd
## reads them) and the remapped controls: `bindings` holds
## InputBindings.overrides() ({action: PackedStringArray of event strings such
## as "key:90", "mouse:1", "joy_button:2", "joy_axis:4:+"}) and is saved under
## the [input] section. Game applies it at boot with apply_bindings().
##
## Clock mode (playtest feedback after v0.2.0): `clock_mode` is "realtime"
## (the default) or "per_room" (CLOCK_MODES, COLLAPSE_SYSTEM §14). Game reads
## it at every run start (RunState.clock_mode), so a change made mid-run
## applies from the next run.
##
## Companion (royal cat rework): `companion` is "cat" (the default: Her Royal
## Purrness, the royal cat), "off" or "hound" (the Scrap Hound prototype)
## (COMPANION_MODES). Game reads it at every run start (RunState.start_run),
## like clock_mode, so a change made mid-run applies from the next run.
##
## Under a `--script` test run the shared instance uses `user://settings_test.cfg`
## so tests never overwrite a player's settings.
## No autoload references here: tests and character_menu.gd preload this file.

const PATH := "user://settings.cfg"
const TEST_PATH := "user://settings_test.cfg"
const SECTION := "settings"
## Remapped controls (Wave 3C): one key per overridden action.
const INPUT_SECTION := "input"
const InputBindings = preload("res://scripts/core/input_bindings.gd")
## Text size multipliers offered by the settings screen (Wave 3C).
const TEXT_SCALES := [1.0, 1.25, 1.5]
## Windowed resolutions offered by the settings screen and pause menu: whole
## multiples of the 640x360 canvas (D-16), so pixels stay square and even.
## A saved size from before PR 2 that is not listed falls back to the default.
const RESOLUTION_PRESETS := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const DEFAULT_RESOLUTION := Vector2i(1280, 720)
## The logical canvas (project.godot display/window/size/viewport_*).
const CANVAS := Vector2i(640, 360)
## The browser build switches from whole-number to fractional canvas scaling
## when whole numbers would leave more than this share of the page unused on
## both axes (a 1366x650 page would otherwise show a 640x360 game).
const WEB_FILL_MIN := 0.8
## Setting keys, in the order the settings screen shows them.
const KEYS := ["resolution", "fullscreen", "master_volume", "music_volume", "sfx_volume",
    "show_damage_numbers", "screen_shake", "text_scale", "high_contrast", "reduced_flash",
    "colorblind_telegraphs", "aim_assist", "lighting", "broadcast_filter", "clock_mode",
    "companion"]
## Art direction PR: dynamic lighting quality (scripts/art/lighting.gd).
const LIGHTING_MODES := ["full", "reduced", "off"]
## Floor clock modes offered by the settings screen (CollapsePolicy.MODES):
## the real-time clock, or a clock that only changes when you move between rooms.
const CLOCK_MODES := ["realtime", "per_room"]
## Companion choices offered by the settings screen (RunState.COMPANION_IDS maps
## them to companions.json records); the first is the default.
const COMPANION_MODES := ["cat", "off", "hound"]

static var _shared

## Where load()/save() read and write.
var path := PATH
## Windowed size; always one of RESOLUTION_PRESETS.
var resolution := DEFAULT_RESOLUTION
var fullscreen := false
## 0.0-1.0 linear volumes; scripts/audio.gd maps them to the audio buses
## (Master; Music and Ambient; SFX and UI), 0 = muted (-80 dB).
var master_volume := 1.0
var music_volume := 0.8
var sfx_volume := 1.0
## Floating damage numbers (combat-feel work reads this).
var show_damage_numbers := true
## 0.0 (off) - 1.0 (full) screen-shake multiplier.
var screen_shake := 1.0
## Wave 3C accessibility. Text size multiplier, one of TEXT_SCALES.
var text_scale := 1.0
## Opaque HUD / announcer panels, outlined text, stronger telegraph colours.
var high_contrast := false
## No bright hit flashes or strobes; hit-stop and screen shake capped.
var reduced_flash := false
## Enemy telegraphs get a hatch pattern and a thick outline, not just colour.
var colorblind_telegraphs := false
## Gamepad aim snaps to the nearest enemy inside a small cone
## (prototype_rules.json input.aim_assist_degrees). Never applies to the mouse.
var aim_assist := true
## Art direction PR: "full" (dark ambient, every light), "reduced" (brighter
## ambient, fewer and steadier lights) or "off" (no lighting pass at all).
var lighting := "full"
## The subtle broadcast look (scanlines, vignette, chromatic edge). It is
## never drawn in high contrast; reduced flash keeps it static.
var broadcast_filter := true
## Floor clock: "realtime" (drains while you play) or "per_room" (each door
## move costs time). Applies from the next run start.
var clock_mode := "realtime"
## Run companion: "cat", "off" or "hound". Applies from the next run start.
var companion := "cat"
## Remapped controls: {action: PackedStringArray} (see the class comment).
var bindings: Dictionary = {}


func _init(file_path: String = PATH) -> void:
    path = file_path


## The game's shared instance, loaded from disk on first use.
static func shared():
    if _shared == null:
        var test_run: bool = OS.get_cmdline_args().has("--script")
        _shared = new(TEST_PATH if test_run else PATH)
        _shared.load_settings()
    return _shared


## Reads `path`. A missing file keeps the defaults and returns false; invalid
## values are clamped or replaced by defaults.
func load_settings() -> bool:
    var file := ConfigFile.new()
    if file.load(path) != OK:
        return false
    for key in KEYS:
        set_value(key, file.get_value(SECTION, key, get(key)))
    bindings = {}
    if file.has_section(INPUT_SECTION):
        for action in file.get_section_keys(INPUT_SECTION):
            var value = file.get_value(INPUT_SECTION, action, [])
            if value is Array or value is PackedStringArray:
                bindings[action] = PackedStringArray(Array(value).map(func(v): return str(v)))
    # PR 6: bindings of renamed / removed actions (InputBindings.migrate).
    bindings = InputBindings.migrate(bindings)
    return true


## Writes every key to `path`. Returns true on success.
func save_settings() -> bool:
    var file := ConfigFile.new()
    for key in KEYS:
        file.set_value(SECTION, key, get(key))
    for action in bindings.keys():
        file.set_value(INPUT_SECTION, String(action), PackedStringArray(bindings[action]))
    return file.save(path) == OK


## Sets one key with validation. Returns false for an unknown key or a value
## that cannot be used (the old value is kept).
func set_value(key: String, value) -> bool:
    match key:
        "resolution":
            if not (value is Vector2i and RESOLUTION_PRESETS.has(value)):
                return false
            resolution = value
        "fullscreen":
            fullscreen = bool(value)
        "master_volume", "music_volume", "sfx_volume":
            set(key, clampf(float(value), 0.0, 1.0))
        "show_damage_numbers":
            show_damage_numbers = bool(value)
        "screen_shake":
            screen_shake = clampf(float(value), 0.0, 1.0)
        "text_scale":
            if not (value is float or value is int):
                return false
            var matched := false
            for option in TEXT_SCALES:
                if is_equal_approx(float(value), float(option)):
                    text_scale = float(option)
                    matched = true
            if not matched:
                return false
        "high_contrast", "reduced_flash", "colorblind_telegraphs", "aim_assist", "broadcast_filter":
            set(key, bool(value))
        "lighting":
            if not LIGHTING_MODES.has(String(value)):
                return false
            lighting = String(value)
        "clock_mode":
            if not (value is String or value is StringName) or not CLOCK_MODES.has(String(value)):
                return false
            clock_mode = String(value)
        "companion":
            if not (value is String or value is StringName) or not COMPANION_MODES.has(String(value)):
                return false
            companion = String(value)
        _:
            return false
    return true


func to_dict() -> Dictionary:
    var result: Dictionary = {}
    for key in KEYS:
        result[key] = get(key)
    return result


## Records the live Input Map's overrides (InputBindings.overrides()) so the
## next save_settings() writes them under [input].
func capture_bindings() -> void:
    bindings = InputBindings.overrides()


## Applies `bindings` to the Input Map on top of project.godot's defaults.
## Conflicting or malformed overrides fall back to the defaults (and are
## dropped from `bindings`). Returns true when applied as saved.
func apply_bindings() -> bool:
    var ok: bool = InputBindings.apply_overrides(bindings)
    if not ok:
        bindings = {}
    return ok


## Applies fullscreen / windowed resolution to `window`. Headless runs only
## change the size (there is no real window to centre or make fullscreen).
## The browser build never resizes or moves the window: the canvas follows the
## page (export preset `html/canvas_resize_policy`). Fullscreen is still
## requested there; the browser may refuse it outside a click.
func apply_window(window: Window) -> void:
    if OS.has_feature("web"):
        var wanted := Window.MODE_FULLSCREEN if fullscreen else Window.MODE_WINDOWED
        if window.mode != wanted:
            window.mode = wanted
        apply_web_stretch(window)
        return
    var headless: bool = DisplayServer.get_name() == "headless"
    if fullscreen and not headless:
        window.mode = Window.MODE_FULLSCREEN
        return
    window.mode = Window.MODE_WINDOWED
    window.size = resolution
    if not headless:
        window.move_to_center()


## Canvas scaling for a page of `size`: CONTENT_SCALE_STRETCH_INTEGER when a
## whole-number scale reaches at least WEB_FILL_MIN of the largest scale that
## fits, else CONTENT_SCALE_STRETCH_FRACTIONAL (also for pages smaller than
## the canvas, which then shrinks to fit).
static func stretch_for(size: Vector2i) -> int:
    var fit: float = minf(float(size.x) / float(CANVAS.x), float(size.y) / float(CANVAS.y))
    var whole: float = floorf(fit)
    if whole >= 1.0 and whole / fit >= WEB_FILL_MIN:
        return Window.CONTENT_SCALE_STRETCH_INTEGER
    return Window.CONTENT_SCALE_STRETCH_FRACTIONAL


## Browser build: picks the canvas scaling for the page's current size. Game
## calls it again whenever the page is resized.
static func apply_web_stretch(window: Window) -> void:
    if OS.has_feature("web"):
        window.content_scale_stretch = stretch_for(window.size) as Window.ContentScaleStretch
