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
##           03-fungal-cavern.png, 04-level-up-cards.png (PR 8: the 1-of-3
##           perk cards) and 05-grand-marquee.png (PR 8: the floor 5 boss
##           mid-pattern) into DIR (default docs/art/screenshots/): the
##           README screenshots.
##   moments (the default of tools/capture.sh) 01-title.png, 02-first-room.png,
##           03-combat.png, 04-pause.png, 05-level-up.png: key moments of one
##           seed, for before/after comparisons in pull requests.
##   show    (PR 5) the show layer on one seed: 30-challenge-hud (a sponsor
##           challenge in the HUD strip and its toast), 31-ratings-combo (a high
##           tier with a running combo and the tier banner), 32-drop-telegraph
##           (a sponsor crate's falling shadow), 33-crate-landed, 34-toast-feed,
##           35-clock-low (under 30 s, pulsing), 36-time-gain (ROOM CLEAR and
##           the "+Ns" floats), 37-intermission (peak tier, best combo, the
##           ratings bonus) and 38-summary (peak tier). The ratings are pushed
##           with ShowDirector.score() on top of the bot's real kills, and the
##           clock is set to 31 s for the low-time shot; the rest is real play.
##           --clip-frames N records the combo and drop part of it.
##   builds  (PR 6) the build layer on one seed: 40-hud-slots (the slot
##           column: melee, ranged, ability 1 and 2, consumable), 41-level-up-
##           cards (the pick-1-of-3 cards with synergy hints, opened with F9),
##           42-synergy-banner (a perk completing a synergy), 43-perk-fight and
##           44-perk-fight-late (orbiting blades, homing ricochets, shrapnel and
##           kill blasts in a real fight), 45-inventory-synergies (the pause
##           Inventory page: perks with tags, synergies on / missing),
##           46-pickup-card (the compact NEW PERK strip and the toast feed) and
##           47-controls and 48-controls-abilities (the trimmed controls
##           screen, top and bottom). Perks are granted with
##           Inventory.acquire; kills award no XP, so no level-up interrupts
##           the fight. --clip-frames N records the fight.
##   bosses  (PR 7) the boss fights of floors 1, 3 and 5 and the elites:
##           50/53/56-intro-<boss> (the 1.5 s name card), 51/54/57-<boss>-
##           phase1 and 52/55/58-<boss>-final (a telegraphed pattern in the
##           first and the last phase), 60-phase-transition (the roar: flash,
##           banner, rings), 61-boss-down (slow motion, the payout banner and
##           the loot box), 62-elite-riot-shield, 63-elite-rallying,
##           64-elite-copycat and 65-miniboss. The bot fights for real; HP
##           is pushed across the phase thresholds with Combat.apply_damage,
##           the crawler is untouchable and placed in the lower half when a
##           fight starts, and the elite and mini-boss rooms are staged (their
##           foes are spawned into a cleared normal room).
##   cat     (royal cat rework) 70-cat-perch and 71-cat-missile: the crawler
##           with the cat on its shoulder, and a fight with one of her magic
##           missiles in flight.
##   rooms   (PR 4) one shot per room kind and room feature, jumping straight
##           to the first room of that kind on floors 1-6 of the seed:
##           10-challenge-altar, 11-challenge-waves, 12-shrine, 13-trap-gauntlet,
##           14-elite, 15-secret-wall, 16-secret-revealed, 17-secret-room,
##           18-explosive-fuse, 19-explosive-blast, 20-room-reward,
##           21-wave-two (add --room KIND to only jump to that kind).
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
const SETS := ["readme", "moments", "screens", "rooms", "show", "builds", "bosses", "cat"]
## Frames after entering the fight room at which 03-combat.png is taken.
const COMBAT_SHOT_FRAME := 50

var seed_value := 5150
var out_dir := ""
var set_name := "readme"
var clip_frames := 0
var room_filter := ""
## PR 7 bosses set: the crawler cannot be hurt (a floor 5 boss can one-shot
## the level-1 capture crawler between two HP top-ups).
var untouchable := false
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
        elif args[i] == "--room" and has_value:
            room_filter = args[i + 1]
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
    elif set_name == "rooms":
        await _rooms()
    elif set_name == "show":
        await _show()
    elif set_name == "builds":
        await _builds()
    elif set_name == "bosses":
        await _bosses()
    elif set_name == "cat":
        await _cat()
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
    await _shot("04-level-up-cards.png")
    # Pick the first card, then the floor 5 boss mid-pattern (staged like the
    # bosses set: no intro wait, the crawler in the open lower half).
    var guard := 0
    while run_state.pending_perk_picks > 0 and game.state == game.State.LEVEL_UP and guard < 10:
        guard += 1
        game._on_perk_picked(0)
        await _frames(4)
    untouchable = true
    game._start_floor(5)
    await _frames(5)
    if _jump_to("boss", 5):
        for _i in range(300):
            if game.state == game.State.RUNNING and game.boss_director.intro.is_empty():
                break
            await _frames(1)
        var boss: Dictionary = game.boss_director.live_boss()
        game.player.world_position = Vector2(272, 236)
        if not boss.is_empty():
            await _fight_until_pattern(boss, 150, 300)
        await _shot("05-grand-marquee.png")
    Input.action_release("fire")
    untouchable = false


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


## Royal cat rework: 70-cat-perch (the crawler standing in the start room
## with Her Royal Purrness on its shoulder) and 71-cat-missile (a real fight,
## taken while one of her magic missiles is mid-flight). The crawler stands
## still while it shoots (its HP is topped up every frame, no i-frame blink),
## so she stays perched.
func _cat() -> void:
    game.start_run(seed_value, "", "cat")
    await _frames(90)
    await _shot("70-cat-perch.png")
    _enter_hostile_room()
    var taken := false
    for _i in range(900):
        await _fight(1)
        for missile in game.combat.projectiles:
            if String(missile["owner"]) == "companion" and float(missile.get("age", 0.0)) >= 0.3:
                taken = true
        if taken:
            await _shot("71-cat-missile.png")
            break
    if not taken:
        push_warning("screenshot: no cat missile within 15 s for seed %d" % seed_value)
        await _shot("71-cat-missile.png")
    Input.action_release("fire")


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
    game.services.dialog.open("A SHRINE HUMS", "Offer 30 seconds of HP for borrowed time,"
        + " or walk away. The audience is split.", [{"id": "pray", "label": "Borrowed Time (+30s)"},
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

    game.intermission_screen.open({"rooms_explored": 9, "rooms_total": 11, "clock_left": 47.0,
        "budget": 195.0, "kills": 14, "damage_taken": 11, "run_time_seconds": 312.0, "healed": 6,
        "show": {"peak_tier": 3, "best_combo": 9, "bonus_tier": 2, "bonus_credits": 12}}, 2, 6,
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


## PR 6: the build layer (see the class comment).
func _builds() -> void:
    var events: Node = get_root().get_node("Events")
    events.enemy_killed.disconnect(game._on_enemy_killed)
    var inventory: Script = load("res://scripts/inventory.gd")
    game.start_run(seed_value)
    await _frames(5)
    _stock_loadout()
    await _frames(20)
    await _shot("40-hud-slots.png")
    # A projectile, a defence / melee and an economy / kill perk: most offered
    # perks then complete or advance a synergy, so the cards show the hints.
    inventory.acquire("itm_drill_bit_tips")
    inventory.acquire("itm_tip_jar")
    inventory.add_credits(40)
    await _frames(140)
    _press_action("debug_level_up")
    await _frames(12)
    await _shot("41-level-up-cards.png")
    game.character_menu.pick_card(0)
    await _frames(4)
    if game.character_menu.mode != "closed":
        game.character_menu.close_menu()
        game._change_state(game.State.RUNNING)
    await _frames(160)
    # Volatile Name Tags (kill + explosive) completes Powder Keg with the
    # drill bits and Fragmentation with the tip jar.
    inventory.acquire("itm_volatile_name_tags")
    await _frames(14)
    await _shot("42-synergy-banner.png")
    for id in ["itm_ceiling_fan_blades", "itm_ceiling_fan_blades", "itm_ricochet_wax",
            "itm_heat_seeking_glue", "itm_shrapnel_coupons"]:
        inventory.acquire(id)
    game.items.recompute()
    await _frames(150)
    _enter_hostile_room()
    if clip_frames > 0:
        DirAccess.make_dir_recursive_absolute(out_dir.path_join("clip"))
    for frame in range(1, maxi(130, clip_frames * 2) + 1):
        await _fight(1)
        if clip_frames > 0 and frame % 2 == 0 and frame / 2 <= clip_frames:
            await _shot("clip/frame-%04d.png" % (frame / 2), false)
        if frame == 70:
            await _shot("43-perk-fight.png")
        if frame == 130:
            await _shot("44-perk-fight-late.png")
    Input.action_release("fire")
    await _frames(2)
    _press_action("pause")
    await _frames(6)
    game.character_menu._open_inventory_page()
    await _frames(4)
    await _shot("45-inventory-synergies.png")
    _press_action("pause")
    await _frames(6)
    if game.character_menu.mode != "closed":
        game.character_menu.close_menu()
        game._change_state(game.State.RUNNING)
    await _frames(120)
    inventory.acquire("itm_static_buildup")
    await _frames(12)
    await _shot("46-pickup-card.png")
    game.show_title()
    await _frames(4)
    game.open_settings()
    await _frames(6)
    game.settings_screen.controls_screen.open()
    await _frames(6)
    await _shot("47-controls.png")
    # The rest of the (trimmed) list: abilities, interact, consumable, map, pause.
    for node in game.settings_screen.controls_screen.find_children("*", "ScrollContainer", true, false):
        node.scroll_vertical = 10000
    await _frames(4)
    await _shot("48-controls-abilities.png")
    game.settings_screen.controls_screen.close()
    game.settings_screen.close()


## PR 4: one shot per new room kind and feature (see the class comment).
func _rooms() -> void:
    game.start_run(seed_value)
    await _frames(5)
    if _wants("challenge") and _jump_to("challenge"):
        await _idle(40)
        await _shot("10-challenge-altar.png")
        for feature in run_state.current_room()["interactables"]:
            if String(feature["kind"]) == "altar":
                game.player.world_position = Vector2(feature["pos"]) + Vector2(0, 20)
                game.services.use_altar(feature)
        await _idle(24)
        await _shot("11-challenge-waves.png")
    if _wants("shrine") and _jump_to("shrine"):
        for feature in run_state.current_room()["interactables"]:
            if String(feature["kind"]) == "shrine":
                game.player.world_position = Vector2(feature["pos"]) + Vector2(0, 16)
        await _idle(10)
        game.services.try_interact()
        await _frames(10)
        await _shot("12-shrine.png")
        game.services.dialog.cancel()
        await _frames(2)
    if _wants("trap") and _jump_to("trap"):
        await _idle(20)
        var gauntlet: Dictionary = run_state.current_room().get("gauntlet", {})
        var gauntlet_script: Script = load("res://scripts/gauntlet.gd")
        for _i in range(240):
            var warning := 0
            for device in gauntlet.get("devices", []):
                if String(device["kind"]) == "spike_line" and gauntlet_script.cycle_state(device,
                        float(gauntlet["clock"])) != "idle":
                    warning += 1
            if warning > 0:
                break
            await _idle(1)
        await _idle(6)
        await _shot("13-trap-gauntlet.png")
    if _wants("elite") and _jump_to("elite"):
        await _fight(90)
        await _shot("14-elite.png")
        Input.action_release("fire")
    if _wants("secret") and _jump_to("secret"):
        var wall: Dictionary = run_state.current_room()["secret_wall"]
        var door: Vector2 = Layout.DOOR_CENTERS[String(wall["direction"])]
        game.player.world_position = door + (Layout.MID - door).normalized() * 40.0
        game.player.aim_at(door)
        for _hit in range(2):
            game.props.hit_wall(door)
            await _idle(10)
        await _idle(10)
        await _shot("15-secret-wall.png")
        game.props.hit_wall(door)
        await _idle(8)
        await _shot("16-secret-revealed.png")
        await _idle(20)
        game._enter_neighbor(String(wall["direction"]))
        await _idle(30)
        await _shot("17-secret-room.png")
    if _wants("explosive") and _jump_to("explosive"):
        var barrels: Array = []
        for prop in run_state.current_room().get("destructibles", []):
            if String(prop["kind"]) == "explosive":
                barrels.append(prop)
        for foe in run_state.current_room().get("enemies", []):
            foe["dormant"] = 999.0
        game.player.world_position = Vector2(barrels[0]["pos"]) + Vector2(0, 70).limit_length(70)
        game.player.world_position = game.player.world_position.clamp(Vector2(16, 16), Layout.ARENA.size - Vector2(16, 16))
        game.props.damage_prop(barrels[0], 1, "player")
        await _idle(16)
        await _shot("18-explosive-fuse.png")
        for _i in range(60):
            if not game.props.blasts.is_empty():
                break
            await _idle(1)
        await _idle(3)
        await _shot("19-explosive-blast.png")
    # The staged kills below would open the level-up screen: Game's XP award
    # is unhooked for these shots (and hooked up again after them).
    var events: Node = get_root().get_node("Events")
    events.enemy_killed.disconnect(game._on_enemy_killed)
    if _wants("reward") and (_jump_to("reward") or _jump_to("reward:consumable")):
        var room: Dictionary = run_state.current_room()
        for _i in range(600):
            if not load("res://scripts/waves.gd").hostiles_remaining(room):
                break
            for foe in room["enemies"].duplicate():
                if int(foe["hp"]) > 0:
                    game.combat.apply_damage(foe, int(foe["hp"]) + 50, {"source": "player"})
            game.waves.land_all_now()
            await _idle(1)
        await _idle(40)
        # Stand on the reward so its card and prompt show (a "pick 1 of 2"
        # offer reads as two diamonds otherwise).
        for pickup in load("res://scripts/pickups.gd").current():
            if pickup.has("choice_group") or String(pickup.get("id", "")).begins_with("itm_"):
                game.player.world_position = Vector2(pickup["pos"]) + Vector2(0, 6)
                break
        await _idle(20)
        await _shot("20-room-reward.png")
    if _wants("waves") and _jump_to("normal"):
        var room: Dictionary = run_state.current_room()
        for foe in room["enemies"].duplicate():
            if int(foe["hp"]) > 0:
                game.combat.apply_damage(foe, int(foe["hp"]) + 50, {"source": "player"})
        await _idle(45)
        await _shot("21-wave-two.png")
    events.enemy_killed.connect(game._on_enemy_killed)


## PR 5: the show layer (see the class comment).
func _show() -> void:
    var events: Node = get_root().get_node("Events")
    events.enemy_killed.disconnect(game._on_enemy_killed)
    game.start_run(seed_value)
    await _frames(5)
    var director = game.show_director
    if not await _jump_to_challenge():
        push_warning("screenshot: no sponsor challenge on floors 1-4 for seed %d" % seed_value)
    await _fight(40)
    await _shot("30-challenge-hud.png")
    # Real kills plus a burst of style events: a high tier with a combo.
    if clip_frames > 0:
        DirAccess.make_dir_recursive_absolute(out_dir.path_join("clip"))
    var clip := 0
    for burst in range(7):
        director.score("kill")
        director.score("multi_kill", {"count": 2}, 1.0, true)
        for _i in range(6):
            await _fight(1)
            if clip_frames > 0 and clip < clip_frames:
                clip += 1
                await _shot("clip/frame-%04d.png" % clip, false)
    await _shot("31-ratings-combo.png")
    # A fresh crate: its shadow telegraphs for 0.8 s before it lands.
    # Shoot with about two thirds of the telegraph left (crate still high), whatever the frame rate
    # (a slow software renderer runs several physics steps per frame).
    if not director.drop_crate("tier_up", false):
        push_warning("screenshot: no spot for the telegraph crate")
    var falling: Dictionary = director.drops.back() if not director.drops.is_empty() else {}
    for _i in range(60):
        if falling.is_empty() or float(falling["left"]) <= 0.65 * float(falling["total"]):
            break
        await _fight(1)
        if clip_frames > 0 and clip < clip_frames:
            clip += 1
            await _shot("clip/frame-%04d.png" % clip, false)
    await _shot("32-drop-telegraph.png")
    for _i in range(40):
        director.score("kill", {}, 0.3)
        await _fight(1)
        if clip_frames > 0 and clip < clip_frames:
            clip += 1
            await _shot("clip/frame-%04d.png" % clip, false)
    await _shot("33-crate-landed.png")
    while clip_frames > 0 and clip < clip_frames:
        await _fight(1)
        clip += 1
        await _shot("clip/frame-%04d.png" % clip, false)
    await _fight(30)
    await _shot("34-toast-feed.png")
    # Low time: the clock drains through 30 s for real.
    run_state.clock = 31.0
    await _fight(90)
    await _shot("35-clock-low.png")
    # Clear the room: ROOM CLEAR, the clear and ratings seconds float up.
    var room: Dictionary = run_state.current_room()
    for _i in range(600):
        if not load("res://scripts/waves.gd").hostiles_remaining(room):
            break
        for foe in room["enemies"].duplicate():
            if int(foe["hp"]) > 0:
                game.combat.apply_damage(foe, int(foe["hp"]) + 50, {"source": "player"})
        game.waves.land_all_now()
        await _idle(1)
    await _idle(12)
    await _shot("36-time-gain.png")
    await _idle(30)
    # The exit: the real floor bonus and the intermission recap.
    run_state.boss_defeated = true
    game.hud.banner_queue.clear()
    game._complete_floor()
    await _frames(8)
    await _shot("37-intermission.png")
    game.descend()
    await _frames(5)
    events.enemy_killed.connect(game._on_enemy_killed)
    game._end_run("defeated", "YOU DIED! R = retry, N = new seed.", "rat_scavenger")
    await _frames(8)
    await _shot("38-summary.png")


## Enters normal or elite rooms on floors 1-4 until one posts a sponsor
## challenge (ShowDirector rolls it on entry). Returns false if none does.
func _jump_to_challenge() -> bool:
    for depth in range(1, 5):
        if depth != int(run_state.depth):
            game._start_floor(depth)
        for room in run_state.floor["rooms"]:
            var id: int = int(room["id"])
            if not String(room["kind"]) in ["normal", "elite"] or id == int(run_state.floor["start_id"]):
                continue
            var door: String = String(room["neighbors"].keys()[0])
            run_state.current_room_id = id
            run_state.visited[id] = true
            game.combat.clear_projectiles()
            game.combat.clear_hazards()
            game.player.enter_through({"N": "S", "S": "N", "E": "W", "W": "E"}[door])
            game._load_room(id)
            run_state.get_node("/root/Events").room_entered.emit(id, String(room["kind"]), {}, true)
            if not Dictionary(run_state.show.get("challenge", {})).is_empty():
                return true
    return false


func _wants(kind: String) -> bool:
    return room_filter == "" or room_filter == kind


## Plays `frames` frames without input, the crawler's HP topped up.
func _idle(frames: int) -> void:
    Input.action_release("fire")
    for _i in frames:
        run_state.hp = run_state.max_hp
        await process_frame


## PR 7: the boss fights (floors 1, 3, 5), a phase transition, the boss-down
## moment, three elites and a mini-boss.
func _bosses() -> void:
    var events: Node = get_root().get_node("Events")
    events.enemy_killed.disconnect(game._on_enemy_killed)
    untouchable = true
    game.start_run(seed_value)
    await _frames(5)
    var shot := 50
    var bosses := [[1, "brute"], [3, "warden"], [5, "marquee"]]
    for entry in bosses:
        var depth: int = entry[0]
        var label: String = entry[1]
        if depth != int(run_state.depth):
            game._start_floor(depth)
        if not _jump_to("boss", depth):
            continue
        # The card is timed in physics frames; wait for its middle, not a frame count.
        for _i in range(240):
            if game.boss_director.intro.is_empty() or game.boss_director.intro_ratio() >= 0.45:
                break
            await _frames(1)
        await _shot("%d-intro-%s.png" % [shot, label])
        var boss: Dictionary = game.boss_director.live_boss()
        for _i in range(240):
            if game.state == game.State.RUNNING:
                break
            await _frames(1)
        # Staged: the crawler steps into the open lower half so the patterns read.
        game.player.world_position = Vector2(272, 236)
        await _fight_until_pattern(boss, 150, 260)
        await _shot("%d-%s-phase1.png" % [shot + 1, label])
        var script: Dictionary = load("res://scripts/boss/boss_brain.gd").script_for(game.catalogue,
            game.catalogue["enemies"][String(boss["definition"])])
        var phases: Array = script["phases"]
        # Phase 2 (the transition shot on the first boss), then the last phase.
        for index in range(1, phases.size()):
            var target: int = int(floorf(float(phases[index]["below"]) * float(boss["max_hp"]))) - 2
            boss["invulnerable"] = 0.0
            game.combat.apply_damage(boss, maxi(1, int(boss["hp"]) - target), {"source": "player"})
            if index == 1 and label == "brute":
                await _fight(8)
                await _shot("60-phase-transition.png")
            await _fight(90)
        await _fight_until_pattern(boss, 60, 300)
        await _shot("%d-%s-final.png" % [shot + 2, label])
        if label == "marquee":
            boss["invulnerable"] = 0.0
            game.combat.apply_damage(boss, int(boss["hp"]) + 5, {"source": "player", "slot": "melee"})
            # Game's kill handler is unhooked here (no level-up modal), so the
            # boss_defeated it would send (exit unlock, loot box) is sent by hand.
            run_state.boss_defeated = true
            events.boss_defeated.emit(String(boss["definition"]))
            await _fight(14)
            await _shot("61-boss-down.png")
        else:
            boss["invulnerable"] = 0.0
            game.combat.apply_damage(boss, int(boss["hp"]) + 5, {"source": "player"})
            await _fight(40)
        shot += 3
    Input.action_release("fire")
    # Elites and a mini-boss, staged in a normal room of the current floor.
    var enemies: Script = load("res://scripts/enemy_system.gd")
    var setups := [["62-elite-riot-shield.png", [["shellback_charger", "riot_shield", Vector2(380, 150)],
            ["rat_scavenger", "", Vector2(420, 90)]]],
        ["63-elite-rallying.png", [["bell_acolyte", "rallying", Vector2(400, 150)],
            ["rat_scavenger", "", Vector2(360, 110)], ["rat_scavenger", "", Vector2(440, 200)],
            ["spitting_rat", "", Vector2(450, 110)]]],
        ["64-elite-copycat.png", [["spitting_rat", "copycat", Vector2(400, 140)],
            ["rat_scavenger", "overclocked", Vector2(330, 220)]]],
        ["65-miniboss.png", [["brass_usher", "", Vector2(400, 144)]]]]
    for setup in setups:
        if not _jump_to("normal", int(run_state.depth)):
            break
        var room: Dictionary = run_state.current_room()
        var foes: Array = []
        var serial := 0
        for spec in setup[1]:
            var foe: Dictionary = enemies.make_instance(game.catalogue, String(spec[0]), spec[2],
                enemies.band_for_depth(game.catalogue, int(run_state.depth)), String(spec[1]),
                "staged_%d" % serial)
            foe["dormant"] = 0.3
            foe["rng_seed"] = seed_value + serial * 31
            foes.append(foe)
            serial += 1
        room["enemies"] = foes
        room["waves"] = []
        room["incoming"] = []
        game.player.world_position = Vector2(150, 144)
        await _fight(70 if String(setup[0]) != "65-miniboss.png" else 110)
        await _shot(String(setup[0]))
    Input.action_release("fire")
    untouchable = false
    events.enemy_killed.connect(game._on_enemy_killed)


## Fights until `boss` shows a telegraphed (or running) pattern, at least
## `least` and at most `most` frames.
func _fight_until_pattern(boss: Dictionary, least: int, most: int) -> void:
    await _fight(least)
    for _i in range(most - least):
        var mode: String = String(boss.get("boss_state", {}).get("mode", ""))
        var t: float = float(boss.get("boss_state", {}).get("t", 0.0))
        if (mode == "telegraph" and t > 0.25) or (mode == "active" and t > 0.15):
            return
        await _fight(1)


## Moves the run to the first room of `kind` on floors 1-6 (changing floor if
## needed) and enters it through its first door, as a real transition would
## look (room_entered fires; doors cost no time). "secret" finds a room with a
## hidden secret wall; "explosive" a normal room with explosive barrels;
## "reward" a normal room whose clear reward is a pick-1-of-2 ("reward:<kind>"
## for another reward kind); "normal" the
## first normal room. PR 7: `from_depth` skips the floors above it.
## Returns false if none exists.
func _jump_to(kind: String, from_depth: int = 1) -> bool:
    var generator: Script = load("res://scripts/floor_generator.gd")
    for depth in range(from_depth, 7):
        if depth != int(run_state.depth):
            game._start_floor(depth)
        for room in run_state.floor["rooms"]:
            var id: int = int(room["id"])
            var match_kind: bool = String(room["kind"]) == kind
            if kind == "secret":
                match_kind = generator.has_hidden_secret(room)
            elif kind == "explosive":
                match_kind = String(room["kind"]) == "normal" and _has_explosive(id)
            elif kind.begins_with("reward"):
                var rewards: Script = load("res://scripts/room_rewards.gd")
                var wanted: String = "choice" if kind == "reward" else kind.trim_prefix("reward:")
                var room_kind: String = String(room["kind"])
                match_kind = room_kind in ["normal", "elite"] and String(rewards.roll(
                    load("res://scripts/content/content_db.gd").default_db(), rewards.rules(run_state.config),
                    room_kind, run_state.floor_seed(), int(run_state.depth), id, int(run_state.max_hp))["reward"]) == wanted
            if not match_kind or id == int(run_state.floor["start_id"]):
                continue
            var door: String = String(room["neighbors"].keys()[0])
            run_state.current_room_id = id
            run_state.visited[id] = true
            game.combat.clear_projectiles()
            game.combat.clear_hazards()
            game.player.enter_through({"N": "S", "S": "N", "E": "W", "W": "E"}[door])
            game._load_room(id)
            run_state.get_node("/root/Events").room_entered.emit(id, String(room["kind"]), {}, true)
            return true
    push_warning("screenshot: no %s room on floors 1-6 for seed %d" % [kind, seed_value])
    return false


## Loads room `id` (if needed) and reports whether it holds an explosive barrel.
func _has_explosive(id: int) -> bool:
    game._load_room(id)
    for prop in run_state.room_states[id].get("destructibles", []):
        if String(prop["kind"]) == "explosive":
            return true
    return false


## Gives the crawler an active item, consumables, a passive and an active
## skill so every HUD slot has something in it.
func _stock_loadout() -> void:
    var inventory: Script = load("res://scripts/inventory.gd")
    inventory.acquire("itm_floor_stomp")
    inventory.acquire("itm_bandage_roll", Vector2.INF, 2)
    inventory.acquire("itm_speed_draught")
    inventory.acquire("itm_hazard_vest")
    inventory.add_credits(35)
    # PR 6: one active skill in ability slot 1; the active item takes slot 2.
    var skills: Script = load("res://scripts/skill_system.gd")
    run_state.level = maxi(run_state.level, 3)
    if bool(skills.learn_free("skl_sidestep").get("ok", false)):
        skills.assign_slot("skl_sidestep", 0)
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
        if untouchable:
            game.player.invulnerability = maxf(game.player.invulnerability, 0.2)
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
