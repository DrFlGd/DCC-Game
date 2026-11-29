extends SceneTree
## Captures screenshots from the live game in its default 1280x720 window: the
## 640x360 canvas at 2x (D-16), exactly as a player sees it.
## Needs a display with OpenGL; on a headless Linux box use Xvfb. The wrapper
## tools/capture.sh does that for you:
##   tools/capture.sh [--seed N] [--out DIR] [--set moments|readme|screens] [--clip-frames N]
## or by hand, from the repository root:
##   xvfb-run -a godot --path game --rendering-driver opengl3 --audio-driver Dummy \
##       --script ../tools/screenshot.gd -- [--seed N] [--out DIR] [--set NAME] [--clip-frames N]
## (the --script path may also be absolute).
##
## Sets:
##   readme  (default here) 01-title.png, 02-stone-crypt-fight.png,
##           03-fungal-cavern.png, 04-level-up-skills.png into DIR (default
##           docs/art/screenshots/): the README screenshots.
##   moments (the default of tools/capture.sh) 01-title.png, 02-first-room.png,
##           03-combat.png, 04-pause.png, 05-level-up.png: key moments of one
##           seed, for before/after comparisons in pull requests.
##   screens every menu and overlay (title, settings, controls, a stocked HUD
##           with a pickup tooltip, floor map, choice dialog, pause pages,
##           level-up, intermission, summary), then the HUD, level-up and
##           pause again at 150 % text with high contrast: a layout check for
##           the 640x360 canvas. Settings are restored afterwards.
## --clip-frames N also saves N frames of the fight from the moment the crawler
## walks in (every second frame) as clip/frame-0001.png...; capture.sh turns
## them into combat.mp4.
##
## The player's HP is topped up every frame so a shot never lands on the death
## screen; the shots use the real renderer, HUD and menus, nothing is staged
## beyond that. The pause menu and level-up are opened with the real `pause`
## and `debug_level_up` (F9) actions. Prints "CAPTURE OK <n> files" at the end.
## Game scripts use autoloads, so everything is load()ed at runtime.

const Layout = preload("res://scripts/room_layout.gd")
const SETS := ["readme", "moments", "screens"]
## Frames after entering the fight room at which 03-combat.png is taken.
const COMBAT_SHOT_FRAME := 50

var seed_value := 5150
var out_dir := ""
var set_name := "readme"
var clip_frames := 0
var game
var run_state: Node
var saved := 0
var failed := 0


func _initialize() -> void:
    var args := OS.get_cmdline_user_args()
    for i in args.size():
        var has_value := i + 1 < args.size()
        if args[i] == "--seed" and has_value:
            seed_value = int(args[i + 1])
        elif args[i] == "--out" and has_value:
            out_dir = args[i + 1]
        elif args[i] == "--set" and has_value:
            set_name = args[i + 1]
        elif args[i] == "--clip-frames" and has_value:
            clip_frames = maxi(0, int(args[i + 1]))
    if not SETS.has(set_name):
        push_error("screenshot: unknown --set '%s' (use one of %s)" % [set_name, SETS])
        quit(2)
        return
    if seed_value < 1:
        push_error("screenshot: --seed must be a whole number >= 1")
        quit(2)
        return
    if out_dir == "":
        out_dir = ProjectSettings.globalize_path("res://").path_join("../docs/art/screenshots").simplify_path()
    elif out_dir.is_relative_path():
        out_dir = OS.get_environment("PWD").path_join(out_dir).simplify_path()
    DirAccess.make_dir_recursive_absolute(out_dir)
    call_deferred("_run")


func _run() -> void:
    run_state = get_root().get_node("RunState")
    game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    await _frames(15)
    await _shot("01-title.png")
    if set_name == "moments":
        await _moments()
    elif set_name == "screens":
        await _screens()
    else:
        await _readme()
    print("CAPTURE %s %d files in %s (seed %d, set %s)" % [
        "OK" if failed == 0 else "FAILED", saved, out_dir, seed_value, set_name])
    quit(1 if failed > 0 else 0)


## The four README screenshots (unchanged since Wave 3D).
func _readme() -> void:
    game.start_run(seed_value)
    await _frames(5)
    _enter_hostile_room()
    await _fight(120)
    await _shot("02-stone-crypt-fight.png")

    game._start_floor(3)
    await _frames(5)
    _enter_hostile_room()
    await _fight(200)
    await _shot("03-fungal-cavern.png")

    Input.action_release("fire")
    run_state.award_xp(300)
    await _frames(20)
    await _shot("04-level-up-skills.png")


## Title (already taken), first room, a fight, the pause menu, the level-up.
func _moments() -> void:
    game.start_run(seed_value)
    await _frames(30)
    await _shot("02-first-room.png")

    # The combat shot lands COMBAT_SHOT_FRAME frames after the door, once the
    # 0.6 s entry pause is over and the fight is under way. The clip (if any)
    # starts at the door and keeps every second frame.
    _enter_hostile_room()
    if clip_frames > 0:
        DirAccess.make_dir_recursive_absolute(out_dir.path_join("clip"))
    var frame := 0
    while frame < maxi(COMBAT_SHOT_FRAME, clip_frames * 2):
        await _fight(1)
        frame += 1
        if frame % 2 == 0 and frame / 2 <= clip_frames:
            await _shot("clip/frame-%04d.png" % (frame / 2), false)
        if frame == COMBAT_SHOT_FRAME:
            await _shot("03-combat.png")

    Input.action_release("fire")
    await _frames(2)
    _press_action("pause")
    await _frames(10)
    await _shot("04-pause.png")
    _press_action("pause")
    await _frames(5)

    _press_action("debug_level_up")
    await _frames(20)
    await _shot("05-level-up.png")


## Every screen of the game, for layout checks (see the class comment).
func _screens() -> void:
    var settings = game.settings
    var saved_scale: float = settings.text_scale
    var saved_contrast: bool = settings.high_contrast
    game.open_settings()
    await _frames(6)
    await _shot("02-settings.png")
    game.settings_screen.controls_screen.open()
    await _frames(6)
    await _shot("03-controls.png")
    game.settings_screen.controls_screen.close()
    game.settings_screen.close()
    await _frames(2)

    game.start_run(seed_value)
    await _frames(5)
    _stock_loadout()
    # A weapon on the floor under the crawler shows the pickup tooltip.
    var spot: Vector2 = game.player.world_position + Vector2(40, 30)
    load("res://scripts/pickups.gd").spawn("wpn_mop_pike", spot, run_state.current_room_id)
    game.player.world_position = spot
    await _frames(10)
    await _shot("04-hud.png")
    game.open_map()
    await _frames(4)
    await _shot("05-map.png")
    game.close_map()
    game.services.dialog.open("A SHRINE HUMS", "Offer 2 ticks of the collapse clock for a blessing,"
        + " or walk away. The audience is split.", [{"id": "pray", "label": "Pray (2 ticks)"},
        {"id": "leave", "label": "Leave"}])
    game._change_state(game.State.DIALOG)
    await _frames(4)
    await _shot("06-dialog.png")
    game.services.dialog.close()
    game._change_state(game.State.RUNNING)
    await _frames(2)

    _press_action("pause")
    await _frames(6)
    await _shot("07-pause.png")
    var menu = game.character_menu
    for page in [["08-character.png", "_open_character_page"], ["09-inventory.png", "_open_inventory_page"],
            ["10-skills.png", "_open_skills_page"], ["11-achievements.png", "_open_achievements_page"],
            ["12-abandon.png", "_open_abandon_page"]]:
        menu.call(String(page[1]))
        await _frames(4)
        await _shot(String(page[0]))
    menu._open_overview_page()
    _press_action("pause")
    await _frames(4)
    _press_action("debug_level_up")
    await _frames(10)
    await _shot("13-level-up.png")
    menu.close_menu()
    game._change_state(game.State.RUNNING)
    await _frames(2)

    game.intermission_screen.open({"rooms_explored": 9, "rooms_total": 22, "ticks_left": 7,
        "budget": 26, "kills": 14, "damage_taken": 11, "run_time_seconds": 312.0, "healed": 6}, 2, 6,
        run_state.hp, run_state.max_hp)
    game._change_state(game.State.INTERMISSION)
    await _frames(4)
    await _shot("14-intermission.png")
    game.intermission_screen.close()
    game._end_run("defeated", "YOU DIED! R = retry, N = new seed.", "rat_scavenger")
    await _frames(6)
    await _shot("15-summary.png")

    # Accessibility: 150 % text and high contrast on the busiest screens.
    settings.set_value("text_scale", 1.5)
    settings.set_value("high_contrast", true)
    game.start_run(seed_value)
    await _frames(5)
    _stock_loadout()
    _enter_hostile_room()
    await _fight(50)
    Input.action_release("fire")
    await _shot("16-hud-text150-contrast.png")
    _press_action("pause")
    await _frames(6)
    await _shot("17-pause-text150-contrast.png")
    _press_action("pause")
    await _frames(4)
    _press_action("debug_level_up")
    await _frames(10)
    await _shot("18-level-up-text150-contrast.png")
    menu.close_menu()
    game._change_state(game.State.RUNNING)
    game.character_menu.show_pause(run_state.ability_scores, game._character_context())
    game._change_state(game.State.PAUSED)
    menu._open_inventory_page()
    await _frames(4)
    await _shot("19-inventory-text150-contrast.png")
    menu.close_menu()
    game._change_state(game.State.RUNNING)
    game._end_run("defeated", "YOU DIED! R = retry, N = new seed.", "rat_scavenger")
    await _frames(6)
    await _shot("20-summary-text150-contrast.png")
    game.show_title()
    game.open_settings()
    await _frames(6)
    await _shot("21-settings-text150-contrast.png")
    game.settings_screen.controls_screen.open()
    await _frames(6)
    await _shot("22-controls-text150-contrast.png")
    game.settings_screen.controls_screen.close()
    game.settings_screen.close()
    settings.set_value("text_scale", saved_scale)
    settings.set_value("high_contrast", saved_contrast)


## Gives the crawler an active item, consumables, a passive and an active
## skill so every HUD slot has something in it.
func _stock_loadout() -> void:
    var inventory: Script = load("res://scripts/inventory.gd")
    inventory.acquire("itm_floor_stomp")
    inventory.acquire("itm_bandage_roll", Vector2.INF, 2)
    inventory.acquire("itm_speed_draught")
    inventory.acquire("itm_hazard_vest")
    inventory.add_credits(35)
    # Level 3 unlocks both active skills (the level itself is staged too).
    var skills: Script = load("res://scripts/skill_system.gd")
    run_state.level = maxi(run_state.level, 3)
    run_state.skill_points += 3
    for pick in [["skl_sidestep", 0], ["skl_mandatory_hype", 1]]:
        if bool(skills.learn(String(pick[0])).get("ok", false)):
            skills.assign_slot(String(pick[0]), int(pick[1]))
    load("res://scripts/status_system.gd").apply("player", {"status": "hasted", "duration": 8.0}, "capture")
    game.items.recompute()


## Walks through the first door of the start room that leads to a normal room.
func _enter_hostile_room() -> void:
    var room: Dictionary = run_state.floor["rooms"][run_state.current_room_id]
    for direction in ["N", "E", "S", "W"]:
        if room["neighbors"].has(direction):
            var next: Dictionary = run_state.floor["rooms"][int(room["neighbors"][direction])]
            if String(next["kind"]) == "normal":
                game._enter_neighbor(direction)
                return
    push_warning("screenshot: no normal room next to the start room for seed %d" % seed_value)


## Plays `frames` frames, aiming the mouse at the nearest live enemy and firing.
func _fight(frames: int) -> void:
    for i in frames:
        run_state.hp = run_state.max_hp
        var target := Vector2.INF
        for foe in run_state.current_room().get("enemies", []):
            if int(foe.get("hp", 0)) > 0:
                var pos := Vector2(foe["pos"])
                if target == Vector2.INF or pos.distance_to(game.player.world_position) \
                        < target.distance_to(game.player.world_position):
                    target = pos
        if target != Vector2.INF:
            get_root().warp_mouse(Layout.world_to_screen(target, game.layout))
            Input.action_press("fire")
        else:
            Input.action_release("fire")
        await process_frame


## Sends one press and release of `action` through the input pipeline, as a
## key or button would.
func _press_action(action: String) -> void:
    for pressed in [true, false]:
        var event := InputEventAction.new()
        event.action = action
        event.pressed = pressed
        Input.parse_input_event(event)


func _frames(count: int) -> void:
    for i in count:
        await process_frame


func _shot(file_name: String, verbose: bool = true) -> void:
    await RenderingServer.frame_post_draw
    var image: Image = get_root().get_texture().get_image()
    var path := out_dir.path_join(file_name)
    var err := image.save_png(path)
    if err == OK:
        saved += 1
    else:
        failed += 1
        push_error("screenshot: could not save %s (error %d)" % [path, err])
    if verbose or err != OK:
        print("screenshot %s -> %s (%dx%d, error %d)" % [file_name, path, image.get_width(),
            image.get_height(), err])
