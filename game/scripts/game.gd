extends Node2D
## Game: run orchestrator and state machine on the root node of Main.tscn.
##
## Owns floor generation, room loading, door transitions (exit gate), the multi-floor descent, restarts, the F9 debug shortcut and the
## wiring of CharacterMenu and the full-screen menus. It composes the Player,
## Combat, RoomRenderer, Hud, BroadcastOverlay (art direction PR), CharacterMenu, TitleScreen, IntermissionScreen,
## SummaryScreen and SettingsScreen children (from Main.tscn, or created here
## when Game is instanced from script).
##
## Boot shows TITLE; nothing is generated until start_run(seed), which tests
## may call directly from any state.
## All run data lives in the `RunState` autoload; cross-system notifications go
## through the `Events` autoload. Game reacts to enemy_killed (XP, boss gate),
## level_up (modal) and player_died (defeat).
## Wave 2E adds three children created here: CollapseClock (zero-clock grace,
## collapse_clock.gd), RoomServices (interactables and trap plates,
## room_services.gd) and FloorMap (the M overlay, ui/floor_map.gd).
## Wave 2B adds ItemSystem (item_system.gd: inventory, statuses, triggers,
## pickups, loot, shop); Game only routes input and frame steps to it.
## Wave 2D adds DoorLock (D-07 door lock and failsafe, door_lock.gd), the dodge
## roll (try_dodge), stamina regen, attack movement penalties and hit-stop
## (Combat.advance_feedback freezes the simulation).
## Wave 2F adds SkillSystem (skill_system.gd: skill points, learning, the two
## active-skill slots and cooldowns); Game routes `ability_1/2` (PR 6: skills
## or the active item), the frame step and CharacterMenu's skill requests to it.
## Wave 3C (input and accessibility): saved control overrides are applied at
## boot before the title screen; every frame the aim source is resolved
## (right stick, mouse or movement; Player.update_aim) and every input event
## updates the last-used device (InputBindings.device,
## Events.input_device_changed). B (ui_cancel) closes the floor map; the
## settings screen owns the controls screen.
## PR 5 (the show layer) adds ShowDirector (show_director.gd: the ratings meter,
## style events, sponsor drops and challenges). The collapse clock is real time
## now: CollapseClock drains RunState.clock every RUNNING physics step, so every
## modal state pauses it; doors cost nothing.
## Clock modes (after v0.2.0): start_run() fixes the run's clock mode from the
## `clock_mode` setting. In the per-room mode nothing drains and every door
## move costs time (_enter_neighbor, CollapsePolicy.move_cost).
signal state_changed(previous: int, current: int)

## RUNNING: simulation ticks. LEVEL_UP / PAUSED: CharacterMenu is modal and the
## world is frozen. TITLE: title screen, no run yet (boot state).
## SUMMARY: run summary after any run_ended; R / N still restart.
## INTERMISSION: between-floor recap, waiting for Descend.
## ENDED is the single-floor prototype's end banner; it is kept so the values
## stay stable but is no longer entered (SUMMARY replaced it). Append new
## states at the end. Every change is also announced as
## Events.game_state_changed(previous_name, current_name).
## MAP / DIALOG (Wave 2E): floor map overlay or a RoomServices choice modal;
## the world is frozen as in PAUSED.
## PR 7: BOSS_INTRO freezes the world (and the clock) while the boss card shows.
enum State { RUNNING, LEVEL_UP, PAUSED, ENDED, TITLE, SUMMARY, INTERMISSION, MAP, DIALOG, BOSS_INTRO }

const Generator = preload("res://scripts/floor_generator.gd")
const Collapse = preload("res://scripts/collapse_policy.gd")
const Layout = preload("res://scripts/room_layout.gd")
const Contents = preload("res://scripts/room_contents.gd")
const Enemies = preload("res://scripts/enemy_system.gd")
const RPG = preload("res://scripts/rpg_rules.gd")
const CharacterMenu = preload("res://scripts/character_menu.gd")
const Player = preload("res://scripts/player.gd")
const Combat = preload("res://scripts/combat.gd")
const RoomRenderer = preload("res://scripts/room_renderer.gd")
const Biomes = preload("res://scripts/biomes.gd")
const Hud = preload("res://scripts/ui/hud.gd")
const BroadcastOverlay = preload("res://scripts/ui/broadcast_overlay.gd")
const RunRules = preload("res://scripts/core/run_rules.gd")
const Settings = preload("res://scripts/core/settings.gd")
const TitleScreen = preload("res://scripts/ui/title_screen.gd")
const IntermissionScreen = preload("res://scripts/ui/intermission_screen.gd")
const SummaryScreen = preload("res://scripts/ui/summary_screen.gd")
const SettingsScreen = preload("res://scripts/ui/settings_screen.gd")
const CollapseClock = preload("res://scripts/collapse_clock.gd")
const RoomServices = preload("res://scripts/room_services.gd")
const FloorMap = preload("res://scripts/ui/floor_map.gd")
const Announcer = preload("res://scripts/ui/announcer.gd")
const ItemSystem = preload("res://scripts/item_system.gd")
const BuildSystem = preload("res://scripts/build_system.gd")
const PerkOffers = preload("res://scripts/content/perk_offers.gd")
const Synergies = preload("res://scripts/content/synergies.gd")
const Inventory = preload("res://scripts/inventory.gd")
const ContentDB = preload("res://scripts/content/content_db.gd")
const DoorLock = preload("res://scripts/door_lock.gd")
const SkillSystem = preload("res://scripts/skill_system.gd")
const Audio = preload("res://scripts/audio.gd")
const InputBindings = preload("res://scripts/core/input_bindings.gd")
const Companion = preload("res://scripts/companion.gd")
const WaveDirector = preload("res://scripts/wave_director.gd")
const Waves = preload("res://scripts/waves.gd")
const PropSystem = preload("res://scripts/prop_system.gd")
const Props = preload("res://scripts/props.gd")
const Gauntlet = preload("res://scripts/gauntlet.gd")
const ShowDirector = preload("res://scripts/show_director.gd")
const BossDirector = preload("res://scripts/boss/boss_director.gd")
const BossBrain = preload("res://scripts/boss/boss_brain.gd")

## World room bounds (the 34x18-tile walkable interior); never changes with
## window size.
const ROOM := Layout.ARENA

var state: State = State.TITLE
var catalogue: Dictionary = {}
## CollapsePolicy for the current run (rebuilt from RunState.config each run).
var rules
var layout: Dictionary = {}
var player: Player
var combat: Combat
var renderer: RoomRenderer
var hud: Hud
var broadcast: BroadcastOverlay
var character_menu: CharacterMenu
var title_screen: TitleScreen
var intermission_screen: IntermissionScreen
var summary_screen: SummaryScreen
var settings_screen: SettingsScreen
## Wave 2E children (see the class comment).
var clock: CollapseClock
var services: RoomServices
var floor_map: FloorMap
## Wave 2B child (see the class comment).
var items: ItemSystem
## Shared player settings (Settings.shared()), loaded and applied in _ready.
var settings
## Dungeon-system announcer, achievements, profile and telemetry (Wave 2G).
var announcer: Announcer
## D-07 door lock (Wave 2D).
var door_lock: DoorLock
## Skills and active abilities (Wave 2F).
var skills: SkillSystem
## PR 6: per-frame perk mechanics (orbitals, streaks, magnet, synergies).
var builds: BuildSystem
## ability_N held last frame (press-edge latch for the slot actions).
var _skill_held: Array = [false, false]
## Sound effects, ambience and music on the Events bus (Wave 3A, audio.gd).
var audio: Audio
## Mouse position last frame (screen px), for the aim source rules (3C).
var _last_mouse_screen := Vector2.INF
## Gameplay rework PR 4: spawn waves of the current room (wave_director.gd).
var waves: WaveDirector
## PR 4: destructible props, explosives and secret walls.
var props: PropSystem
## Gameplay rework PR 5: ratings, sponsor drops and challenges (show_director.gd).
var show_director: ShowDirector
## Gameplay rework PR 7: boss intro cards, phase moments, boss-down payouts.
var boss_director: BossDirector
## The run's companion (companion.gd): the royal cat by default, the Scrap
## Hound with the Companion setting "hound"; null unless
## RunState.companion_enabled (Companion setting not "off", prototype_rules
## `companion.enabled`, F8).
var companion: Companion


func _ready() -> void:
    if not RunState.load_config():
        get_tree().quit(1)
        return
    catalogue = Enemies.load_catalogue()
    var problems: Array[String] = Enemies.validate_catalogue(catalogue)
    problems.append_array(BossBrain.validate(catalogue))
    if not problems.is_empty():
        push_error("Invalid enemy definitions: %s" % [problems])
        get_tree().quit(1)
        return
    renderer = _ensure_child("RoomRenderer", RoomRenderer) as RoomRenderer
    player = _ensure_child("Player", Player) as Player
    combat = _ensure_child("Combat", Combat) as Combat
    hud = _ensure_child("Hud", Hud) as Hud
    broadcast = _ensure_child("BroadcastOverlay", BroadcastOverlay) as BroadcastOverlay
    broadcast.hud = hud
    character_menu = _ensure_child("CharacterMenu", CharacterMenu) as CharacterMenu
    title_screen = _ensure_child("TitleScreen", TitleScreen) as TitleScreen
    intermission_screen = _ensure_child("IntermissionScreen", IntermissionScreen) \
        as IntermissionScreen
    summary_screen = _ensure_child("SummaryScreen", SummaryScreen) as SummaryScreen
    settings_screen = _ensure_child("SettingsScreen", SettingsScreen) as SettingsScreen
    clock = _ensure_child("CollapseClock", CollapseClock) as CollapseClock
    services = _ensure_child("RoomServices", RoomServices) as RoomServices
    floor_map = _ensure_child("FloorMap", FloorMap) as FloorMap
    clock.setup(self)
    services.setup(self)
    items = _ensure_child("ItemSystem", ItemSystem) as ItemSystem
    services.modal_opened.connect(func(): _change_state(State.DIALOG))
    services.modal_closed.connect(_on_modal_closed)
    settings = Settings.shared()
    settings.apply_window(get_window())
    # Browser build: the page size picks whole-number or fractional scaling.
    if OS.has_feature("web"):
        get_window().size_changed.connect(func(): Settings.apply_web_stretch(get_window()))
    # Wave 3C: remapped controls apply before anything reads input.
    settings.apply_bindings()
    announcer = _ensure_child("Announcer", Announcer) as Announcer
    audio = _ensure_child("Audio", Audio) as Audio
    combat.setup(player, catalogue)
    # After services (the shop registers there), before Game's own Events hooks.
    items.setup(self)
    player.configure(RunState.config.get("feel", {}))
    player.configure_input(RunState.config.get("input", {}))
    door_lock = _ensure_child("DoorLock", DoorLock) as DoorLock
    door_lock.setup(self)
    waves = _ensure_child("WaveDirector", WaveDirector) as WaveDirector
    waves.setup(self)
    props = _ensure_child("PropSystem", PropSystem) as PropSystem
    props.setup(self)
    combat.props = props
    show_director = _ensure_child("ShowDirector", ShowDirector) as ShowDirector
    show_director.setup(self)
    boss_director = _ensure_child("BossDirector", BossDirector) as BossDirector
    boss_director.setup(self)
    hud.boss_director = boss_director
    hud.fx = combat.fx
    skills = _ensure_child("SkillSystem", SkillSystem) as SkillSystem
    skills.setup(self)
    builds = _ensure_child("BuildSystem", BuildSystem) as BuildSystem
    builds.setup(self)
    renderer.setup(player, combat, null, catalogue)
    renderer.door_lock = door_lock
    renderer.show_director = show_director
    _relayout()
    character_menu.current_resolution = get_window().size
    character_menu.perk_picked.connect(_on_perk_picked)
    character_menu.perk_reroll_requested.connect(_on_perk_reroll)
    character_menu.resume_requested.connect(_on_resume_game)
    character_menu.resolution_requested.connect(_apply_resolution)
    character_menu.settings_requested.connect(open_settings)
    character_menu.abandon_requested.connect(_on_abandon)
    character_menu.skill_learn_requested.connect(_on_skill_learn_requested)
    character_menu.skill_slot_requested.connect(_on_skill_slot_requested)
    title_screen.new_run_requested.connect(func(): start_run(random_seed()))
    title_screen.seeded_run_requested.connect(start_run)
    title_screen.settings_requested.connect(open_settings)
    title_screen.quit_requested.connect(func(): get_tree().quit())
    intermission_screen.descend_requested.connect(descend)
    summary_screen.retry_requested.connect(func(): start_run(RunState.seed))
    summary_screen.new_run_requested.connect(func(): start_run(random_seed()))
    summary_screen.title_requested.connect(show_title)
    settings_screen.setting_changed.connect(_on_setting_changed)
    settings_screen.closed.connect(_on_settings_closed)
    Events.enemy_killed.connect(_on_enemy_killed)
    Events.level_up.connect(_on_level_up)
    Events.player_died.connect(_on_player_died)
    show_title()


func _ensure_child(child_name: String, script: Script) -> Node:
    var node: Node = get_node_or_null(child_name)
    if node == null:
        node = script.new()
        node.name = child_name
        add_child(node)
    return node


## Starts a fresh run on floor 1 from any state (title, summary, mid-run or a
## test). Same seed + same inputs = same run. `clock_mode` ("realtime" or
## "per_room") overrides the `clock_mode` setting for this run (tests and
## tools/room_pace.gd); "" reads the setting. The mode is fixed until the next
## run start. `companion` ("cat", "off", "hound") likewise overrides the
## Companion setting (royal cat rework); "" reads it.
func start_run(new_seed: int, clock_mode: String = "", companion_mode: String = "") -> void:
    var mode: String = clock_mode if clock_mode != "" else String(settings.clock_mode
        if settings != null else "realtime")
    var buddy: String = companion_mode if companion_mode != "" else String(settings.companion
        if settings != null else "")
    RunState.start_run(new_seed, mode, buddy)
    _sync_companion()
    rules = Collapse.new(RunState.config.get("collapse", {}), RunState.clock_mode)
    renderer.rules = rules
    _close_screens()
    character_menu.close_menu()
    floor_map.close()
    if services.is_modal_open():
        services.dialog.close()
    _start_floor(1)
    _change_state(State.RUNNING)


## Returns to the title screen. The finished (or never started) run's data stays
## in RunState until the next start_run.
func show_title() -> void:
    _close_screens()
    character_menu.close_menu()
    title_screen.open()
    _change_state(State.TITLE)


## Intermission -> next floor (the Descend button). Ignored in other states.
func descend() -> void:
    if state != State.INTERMISSION:
        return
    intermission_screen.close()
    _start_floor(RunState.depth + 1)
    _change_state(State.RUNNING)


## Opens the settings page over the title screen or the pause menu.
func open_settings() -> void:
    if state == State.TITLE or state == State.PAUSED:
        settings_screen.open(settings, RunState.clock_mode if state == State.PAUSED else "")


## A positive 31-bit seed for "New run" / N.
static func random_seed() -> int:
    var dice := RandomNumberGenerator.new()
    dice.randomize()
    return dice.randi_range(1, 2147483646)


## Generates floor `depth` (room count from run.rooms_by_depth, seed from
## RunState.floor_seed(depth)), sets its fresh collapse budget, and places the
## player at the centre of its start room.
func _start_floor(depth: int) -> void:
    var room_count: int = RunRules.room_count(depth, RunState.config)
    # Wave 2E: depth drives special-room counts; the generator re-rolls
    # infeasible layouts and records route/budget/feasibility in the floor dict.
    var generated: Dictionary = Generator.generate(RunState.floor_seed(depth), room_count,
        {"depth": depth, "config": RunState.config})
    # PR 5: the clock is real time; its starting seconds come from the
    # mandatory route's expected pace plus slack (CollapsePolicy.start_seconds).
    # Per-room mode: from the route's move costs plus an exploration allowance.
    var budget: float = rules.start_seconds(generated, depth)
    RunState.reset_for_floor(depth, budget)
    RunState.floor = generated
    clock.reset_floor()
    floor_map.close()
    combat.clear_projectiles()
    combat.clear_hazards()
    player.reset(ROOM.get_center(), float(RunState.config.get("player_speed", Player.DEFAULT_SPEED)))
    var text := "Floor %d/%d (%s) | Seed %d | %d rooms | clock %s%s" % [
        depth, RunRules.target_depth(RunState.config), Biomes.display_name(
        String(generated.get("biome", ""))), RunState.seed, room_count, Collapse.format(budget),
        " (%ds per room)" % roundi(rules.move_cost("normal")) if rules.per_room() else ""]
    print(text)
    Events.say(text, "info")
    var start_id: int = int(generated["start_id"])
    RunState.current_room_id = start_id
    RunState.visited[start_id] = true
    _load_room(start_id)
    Events.floor_started.emit(depth, generated)
    Events.room_entered.emit(start_id, String(generated["rooms"][start_id]["kind"]), {}, true)


## Generates (first visit) or restores the persisted contents of room `id`.
func _load_room(id: int) -> void:
    if RunState.room_states.has(id):
        return
    var room: Dictionary = RunState.floor["rooms"][id]
    var floor_seed: int = RunState.floor_seed()
    var kind: String = String(room["kind"])
    # PR 4: a room hiding a secret neighbour keeps that wall's door lane
    # reachable too, so the secret door works once the wall gives way.
    var links: Dictionary = Generator.links_with_secret(room)
    var contents: Dictionary = Contents.generate(floor_seed, id, links,
        kind, int(RunState.config.get("obstacle_count", Contents.DEFAULT_DENSITY)),
        RunState.config.get("room_obstacle_caps", {}),
        RunState.config.get("hazards", {}).get("trap_plates", {}),
        String(room.get("biome", "")))
    # PR 4: trap gauntlets (devices + the far chest), then destructible props;
    # both before the encounter so spawns treat props as obstacles.
    if kind == "trap":
        Gauntlet.build(contents, floor_seed, id, links, RunState.depth, Gauntlet.rules(RunState.config))
    var destructibles: Array = Props.place(floor_seed, id, kind, contents["blocked"], links,
        Props.rules(RunState.config))
    # 2C: depth scales the threat budget; links drive portal-distance and
    # reachability checks. Elite and trap rooms have their own budgets.
    # PR 4: the encounter comes in waves. Wave 1 is present on entry; later
    # waves wait in `waves` for the WaveDirector. A challenge room keeps every
    # wave back (unarmed) until its altar is used.
    var spawned: Dictionary = Enemies.generate_waves(catalogue, kind, floor_seed, id,
        contents["blocked"], RunState.depth, links, String(room.get("biome", "")))
    var pending: Array = Array(spawned["waves"]).filter(func(wave): return not Array(wave).is_empty())
    var armed: bool = kind != "challenge"
    var present: Array = pending.pop_front() if armed and not pending.is_empty() else []
    RunState.room_states[id] = {"blocked": contents["blocked"], "props": contents["props"],
        "enemies": present, "interactables": contents["interactables"],
        "plates": contents["plates"], "patches": contents.get("patches", []),
        "waves": pending, "incoming": [], "armed": armed,
        "wave": 1 if not present.is_empty() else 0, "wave_total": pending.size() + (0 if present.is_empty() else 1),
        "wave_threat": Waves.threat_of(present), "intensity": String(spawned["plan"].get("intensity", "")),
        "destructibles": destructibles, "gauntlet": contents.get("gauntlet", {})}
    if Generator.has_hidden_secret(room):
        RunState.room_states[id]["secret_wall"] = {"direction": String(room["secret"]["direction"]),
            "room": int(room["secret"]["room"]), "hits": 0, "revealed": false}


## Tries the door on side `direction` of the current room: exit gate, room
## swap, then the exit outcome.
## Gameplay rework PR 5 (D-03): doors cost no time; the real-time clock drains
## instead (CollapseClock). Only the sealed exit refuses.
## Wave 2D (D-07): doors sealed by DoorLock also refuse, until the room is
## cleared; the grace unlock wins (DoorLock.is_locked() is false during grace).
## Per-room clock mode: the move costs move_cost(kind, revisit) seconds
## (RunState.add_time reason "transition", so the ledger, the HUD and
## clock_changed see it; reaching 0 starts grace). Moves during grace and
## into the exit are free. A move is never refused for lack of time.
func _enter_neighbor(direction: String) -> void:
    var room: Dictionary = RunState.floor["rooms"][RunState.current_room_id]
    if not room["neighbors"].has(direction):
        return
    if door_lock.is_locked():
        door_lock.bump_door()
        return
    var next_id: int = int(room["neighbors"][direction])
    var next_room: Dictionary = RunState.floor["rooms"][next_id]
    var kind: String = String(next_room["kind"])
    if kind == "exit" and not RunState.boss_defeated:
        Events.say("EXIT SEALED: defeat the boss before descending.", "collapse")
        return
    var first_visit: bool = not RunState.visited.has(next_id)
    var cost: float = move_cost(kind, not first_visit)
    var entry: Dictionary = {"room_id": next_id, "room_kind": kind, "first_visit": first_visit,
        "source": "transition", "clock": RunState.clock, "cost": cost}
    RunState.current_room_id = next_id
    RunState.visited[next_id] = true
    combat.clear_projectiles()
    combat.clear_hazards()
    player.enter_through(direction)
    _load_room(next_id)
    var paid: float = -RunState.add_time(-cost, "transition") if cost > 0.0 else 0.0
    Events.say("Room %d [%s] | %s on the clock" % [next_id, kind.replace("_", " "),
        Collapse.format(RunState.clock)], "collapse")
    Events.room_entered.emit(next_id, kind, entry, first_visit)
    # Per-room mode: a "-10s" pop over the crawler (after room_entered, which
    # clears the room's feedback).
    if paid > 0.0:
        combat.fx.number("clock", player.world_position + Vector2(0, -14), "-%ds" % roundi(paid), "clock")
    # The unsealed exit is a floor success, during grace too (outcome "exit").
    if kind == "exit":
        clock.resolve_exit()
        _complete_floor()


## Seconds a door move into a room of `kind` costs now: CollapsePolicy.move_cost
## in the per-room mode (`revisit` for a visited room), 0 during grace and in
## the real-time mode.
func move_cost(kind: String, revisit: bool) -> float:
    if rules == null or RunState.grace_active():
        return 0.0
    return rules.move_cost(kind, revisit)


## Exit taken: floor_cleared, then victory on target_depth or the intermission.
func _complete_floor() -> void:
    var depth: int = RunState.depth
    Events.floor_cleared.emit(depth)
    var recap: Dictionary = RunState.close_floor("cleared")
    var target: int = RunRules.target_depth(RunState.config)
    if depth >= target:
        _end_run("victory", "VICTORY! Floor %d cleared. R = repeat, N = new seed" % depth)
        return
    combat.clear_projectiles()
    recap["healed"] = RunState.intermission_heal()
    Events.say("FLOOR %d CLEARED. Descend when ready." % depth, "outcome")
    intermission_screen.open(recap, depth + 1, target, RunState.hp, RunState.max_hp)
    _change_state(State.INTERMISSION)


func _end_run(outcome: String, text: String, cause: String = "") -> void:
    character_menu.close_menu()
    floor_map.close()
    if services.is_modal_open():
        services.dialog.close()
    settings_screen.close()
    _change_state(State.SUMMARY)
    Events.say(text, "outcome")
    var result: Dictionary = RunState.end_run(outcome, cause)
    summary_screen.open(result)


func _close_screens() -> void:
    # Settings first: its `closed` handler may reopen the title screen.
    settings_screen.close()
    title_screen.close()
    intermission_screen.close()
    summary_screen.close()


func _change_state(next: State) -> void:
    # The HUD belongs to a run; the title screen has no run to show.
    hud.visible = next != State.TITLE
    if next == state:
        return
    var previous: State = state
    state = next
    state_changed.emit(previous, next)
    Events.game_state_changed.emit(State.keys()[previous], State.keys()[next])


func _physics_process(delta: float) -> void:
    if get_viewport_rect().size != Vector2(layout["viewport"]):
        _relayout()
    # PR 7: the boss card counts down in real time; everything else is frozen.
    if state == State.BOSS_INTRO:
        combat.fx.update(delta, true)
        boss_director.update_intro(delta)
        # The card can be skipped once it has been on screen for a moment.
        if state == State.BOSS_INTRO and boss_director.intro_ratio() > 0.3 \
                and (Input.is_action_just_pressed("ui_accept") or Input.is_action_just_pressed("interact")):
            boss_director.end_intro()
    if state != State.RUNNING:
        _redraw()
        return
    # Wave 2D: a dodge press is buffered first so a press during hit-stop is
    # kept; hit-stop then freezes the simulation and only the rest of the frame runs.
    if Input.is_action_just_pressed("dodge"):
        player.dodge_buffer = float(player.dodge_settings["buffer"])
    # Wave 2F: active skills, polled with an edge latch so the LT axis and a
    # held key fire once per pull (press-edge events do not work for axes).
    for slot in range(SkillSystem.SLOT_ACTIONS.size()):
        var held: bool = Input.is_action_pressed(SkillSystem.SLOT_ACTIONS[slot])
        if held and not bool(_skill_held[slot]):
            skills.use_slot(slot, player.read_move_axis())
        _skill_held[slot] = held
    var step: float = combat.advance_feedback(delta)
    if step <= 0.0:
        _redraw()
        return
    RunState.advance_clock(step)
    RunState.regen_stamina(step)
    player.tick_timers(step)
    # Wave 2B: `stunned` (blocks_actions) stops movement, dodges and attacks
    # (a roll already under way finishes); speed and attack cooldowns come
    # from items (passives, statuses, weapons).
    var can_act: bool = items.player_can_act()
    var axis: Vector2 = player.read_move_axis() if can_act else Vector2.ZERO
    if can_act and player.dodge_buffer > 0.0:
        try_dodge(axis)
    # PR 3: walking eases toward the input (feel.movement); a dash sets its own pace.
    var change: Vector2 = player.step_dash(step) if player.is_dodging() \
        else player.step_move(axis * items.move_speed() * combat.player_move_multiplier(), step)
    var door: String = player.move(change, combat.blocked())
    if door != "":
        _enter_neighbor(door)
    if state != State.RUNNING:
        _redraw()
        return
    _update_aim(axis)
    if can_act and player.try_fire(items.cooldown("ranged")):
        combat.player_fire()
    if can_act and player.try_melee(items.cooldown("melee"),
            String(items.profile("melee").get("pattern", "melee"))):
        combat.player_melee()
    combat.update_projectiles(step)
    # A kill above may have opened the level-up modal; enemies freeze with it.
    if state == State.RUNNING:
        combat.update_enemies(step)
    # PR 4: spawn telegraphs land and the next wave may start.
    if state == State.RUNNING:
        waves.update(step)
    # Wave 3E: the companion moves and bites after the enemies' turn.
    if state == State.RUNNING and companion != null:
        companion.update(step, companion.build_world())
    # Wave 2E: hazards, plates/prompts and the grace timer, each frozen by modals.
    if state == State.RUNNING:
        combat.update_hazards(step)
    # PR 4: fuses burn and explosives blow (after the hazards, like a hazard).
    if state == State.RUNNING:
        props.update(step)
    if state == State.RUNNING:
        items.update(step)
    # PR 6: kill streak, calm, orbitals, dash hits and the magnet.
    if state == State.RUNNING:
        builds.update(step)
    if state == State.RUNNING:
        services.update(step)
    # PR 5: the ratings meter, falling sponsor crates and the challenge timer.
    if state == State.RUNNING:
        show_director.update(step)
    if state == State.RUNNING:
        boss_director.update(step)
    if state == State.RUNNING:
        clock.update(step)
    if state == State.RUNNING:
        door_lock.update(step)
    if state == State.RUNNING:
        skills.update(step)
    _redraw()


## Starts a dodge roll if the crawler can dodge and has the stamina (35 by
## default). `move_axis` picks the direction (the aim when still). Returns true
## when the roll started. Skills that dash call player.start_dash() and then
## combat.on_player_dodged() themselves (see game/README.md "Feel").
func try_dodge(move_axis: Vector2) -> bool:
    if state != State.RUNNING or not player.can_dodge():
        return false
    if not RunState.spend_stamina(player.dodge_cost):
        return false
    combat.on_player_dodged(player.start_dodge(move_axis))
    return true


## Wave 3C (D-02): picks the aim source for this frame (right stick past the
## deadzone, else the mouse, else the held or movement direction) and applies
## gamepad aim assist toward live enemies (Settings.aim_assist).
func _update_aim(move_axis: Vector2) -> void:
    var mouse_screen: Vector2 = get_global_mouse_position()
    var moved: bool = _last_mouse_screen != Vector2.INF \
        and mouse_screen.distance_to(_last_mouse_screen) >= InputBindings.MOUSE_SWITCH_PX
    _last_mouse_screen = mouse_screen
    var targets: Array = []
    for foe in RunState.current_room().get("enemies", []):
        if int(foe.get("hp", 0)) > 0 and float(foe.get("dormant", 0.0)) <= 0.0:
            targets.append(Vector2(foe["pos"]))
    var device: String = player.update_aim(Player.read_aim_axis(),
        Layout.screen_to_world(mouse_screen, layout), moved, InputBindings.device, move_axis,
        targets, bool(settings.aim_assist))
    set_input_device(device)


## Records the last-used input device and announces a change
## (Events.input_device_changed) so hint lines switch wording.
func set_input_device(device: String) -> void:
    if device == "" or device == InputBindings.device:
        return
    InputBindings.device = device
    Events.input_device_changed.emit(device)
    _redraw()


func _redraw() -> void:
    renderer.queue_redraw()
    var shown: String = ""
    if state == State.RUNNING:
        shown = door_lock.prompt() if door_lock.prompt() != "" else (
            items.prompt if items.prompt != "" else services.prompt)
    # Wave 3C: prompts are written with "[E]"; show the live interact binding.
    hud.prompt = shown.replace("[E]", "[%s]" % InputBindings.hint("interact"))
    hud.hover = items.hover if state == State.RUNNING else {}
    # Wave 3C: the gamepad reticle (hidden for mouse aim).
    hud.reticle = player.reticle_point() if state == State.RUNNING \
        and player.aim_device == InputBindings.GAMEPAD else Vector2.INF
    hud.reticle_assisted = player.aim_assisted
    hud.refresh()


func _relayout() -> void:
    layout = Layout.compute(get_viewport_rect().size)
    renderer.layout = layout
    hud.layout = layout
    if broadcast != null:
        broadcast.layout = layout
        broadcast.apply_settings()


func _input(event: InputEvent) -> void:
    # Wave 3C: any key, click, button or stick push sets the hint device.
    set_input_device(InputBindings.classify(event))
    # Wave 2E: the floor map toggles on `map` and also closes on `pause`;
    # a RoomServices choice modal handles its own keys.
    # Wave 3C: B (ui_cancel) also closes the map.
    if event.is_action_pressed("map") or (state == State.MAP and (event.is_action_pressed("pause")
            or event.is_action_pressed("ui_cancel"))):
        if state == State.MAP:
            close_map()
        elif event.is_action_pressed("map"):
            open_map()
        get_viewport().set_input_as_handled()
        return
    if state == State.DIALOG or not event.is_action_pressed("pause"):
        return
    if settings_screen.is_open():
        # Wave 3C: closes the controls screen first when it is open.
        settings_screen.back()
    elif character_menu.mode == "pause":
        character_menu.close_menu()
        _change_state(State.RUNNING)
    elif character_menu.mode == "closed" and state == State.RUNNING:
        character_menu.show_pause(RunState.ability_scores, _character_context())
        _change_state(State.PAUSED)
    get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
    if character_menu != null and character_menu.is_open():
        return
    if settings_screen != null and settings_screen.is_open():
        return
    # Wave 2E: `interact` uses the interactable in reach (RoomServices).
    if event.is_action_pressed("interact"):
        if state == State.RUNNING and not items.try_interact():
            services.try_interact()
        return
    # Wave 2B / PR 6: the one consumable button (the active item lives in an
    # ability slot, polled with the skills in _physics_process).
    if state == State.RUNNING and event.is_action_pressed("use_consumable"):
        items.use_consumable()
        return
    # R / N restart mid-run and on the summary (muscle memory), not on the
    # title or intermission screens.
    if state != State.RUNNING and state != State.SUMMARY:
        return
    if event.is_action_pressed("restart_seed"):
        start_run(RunState.seed)
    elif event.is_action_pressed("new_seed"):
        start_run(random_seed())
    elif event.is_action_pressed("debug_toggle_companion") and state == State.RUNNING:
        # Developer shortcut (F8): companion prototype on/off for this session.
        RunState.toggle_companion()
        _sync_companion()
        if companion != null:
            companion.spawn()
    elif event.is_action_pressed("debug_level_up") and state == State.RUNNING \
            and RunState.level < 20:
        # Prototype playtest shortcut: jump to the next XP threshold.
        RunState.award_xp(maxi(0, RPG.next_level_xp(RunState.level) - RunState.xp))


## PR 7: BossDirector opens the boss card: the world freezes (BOSS_INTRO).
func begin_boss_intro() -> void:
    if state == State.RUNNING:
        _change_state(State.BOSS_INTRO)


## PR 7: the card closed; the fight starts.
func end_boss_intro() -> void:
    if state == State.BOSS_INTRO:
        _change_state(State.RUNNING)


## Opens the floor map overlay (only from RUNNING); the world freezes.
func open_map() -> bool:
    if state != State.RUNNING:
        return false
    floor_map.open(FloorMap.build_model(RunState.floor, RunState.visited,
        RunState.current_room_id, RunState.clock, rules, RunState.room_states,
        RunState.boss_defeated, RunState.grace_active()))
    _change_state(State.MAP)
    return true


func close_map() -> void:
    floor_map.close()
    if state == State.MAP:
        _change_state(State.RUNNING)


func _on_modal_closed() -> void:
    if state == State.DIALOG:
        _change_state(State.RUNNING)


func _character_context() -> Dictionary:
    var context: Dictionary = RunState.progression_context()
    context["window_size"] = get_window().size
    context["inventory"] = Inventory.describe()
    context["skills"] = SkillSystem.describe()
    context["synergies"] = Synergies.describe(RunState.inventory.get("passives", []))
    return context


## Creates or removes the Companion child to match RunState.companion_enabled
## (it spawns on floor_started, or at once from the F8 toggle).
func _sync_companion() -> void:
    if RunState.companion_enabled and companion == null:
        companion = _ensure_child("Companion", Companion) as Companion
        companion.setup(self)
    elif RunState.companion_enabled and companion.companion_id != RunState.companion_id:
        # The Companion setting changed between runs (cat <-> hound).
        companion.setup(self)
    elif not RunState.companion_enabled and companion != null:
        companion.despawn()
        remove_child(companion)
        companion.queue_free()
        companion = null
    combat.companion = companion
    hud.companion = companion


func _on_enemy_killed(definition_id: String, xp: int, _position: Vector2) -> void:
    RunState.award_xp(xp)
    # Data-driven: any enemy flagged "boss" in enemies.json unlocks the exit.
    if Enemies.is_boss(catalogue, definition_id):
        RunState.boss_defeated = true
        Events.boss_defeated.emit(definition_id)
        Events.say("Boss defeated! +%d XP | Exit unlocked." % xp, "progression")


## PR 6: a level-up raises two abilities by itself (RunState) and queues a
## pick 1 of 3; the overlay opens at once and freezes the run.
func _on_level_up(level: int, pending_picks: int) -> void:
    var grown: PackedStringArray = []
    for ability in RunState.auto_stat_names(level):
        grown.append("+1 %s" % String(ability))
    Events.say("LEVEL UP! Level %d (%s). Pick a card." % [level, " ".join(grown)], "progression")
    if pending_picks > 0 and character_menu.mode != "level_up":
        show_perk_offer()


## The level a waiting pick belongs to (the oldest pending level first).
func perk_offer_level() -> int:
    return RunState.level - maxi(1, RunState.pending_perk_picks) + 1


## PerkOffers state for the current pick (also used by tools/room_pace.gd).
func perk_offer_state() -> Dictionary:
    var learnable: Array = []
    for entry in SkillSystem.describe()["skills"]:
        var check: Dictionary = SkillSystem.can_learn(String(entry["id"]))
        if bool(check["ok"]) or String(check["reason"]) == "points":
            learnable.append(entry)
    return {"run_seed": RunState.seed, "level": perk_offer_level(), "depth": RunState.depth,
        "reroll": RunState.perk_rerolls_used, "passives": RunState.inventory.get("passives", []),
        "skills": learnable, "scores": RunState.ability_scores,
        "score_cap": int(RunState.config.get("stat_score_cap", 20))}


## The cards of the current pick.
func current_perk_offer() -> Array:
    return PerkOffers.offer(ContentDB.default_db(), PerkOffers.rules_of(RunState.config),
        perk_offer_state())


## Opens (or refreshes) the level-up pick for the oldest waiting level.
func show_perk_offer() -> void:
    if RunState.pending_perk_picks <= 0:
        return
    var rules: Dictionary = PerkOffers.rules_of(RunState.config)
    var cost: int = PerkOffers.reroll_cost(rules, RunState.depth)
    var left: int = maxi(0, int(rules.get("rerolls_per_level", 1)) - RunState.perk_rerolls_used)
    var grown: PackedStringArray = []
    for ability in RunState.auto_stat_names(perk_offer_level()):
        grown.append("+1 %s" % String(ability))
    var info := {"level": perk_offer_level(), "growth": " ".join(grown) + (" (automatic)"
        if not grown.is_empty() else ""), "picks_left": RunState.pending_perk_picks,
        "reroll_cost": cost, "rerolls_left": left, "credits": Inventory.credits(),
        "can_reroll": left > 0 and Inventory.credits() >= cost}
    character_menu.show_perk_pick(current_perk_offer(), info, _character_context())
    if state != State.LEVEL_UP:
        _change_state(State.LEVEL_UP)


## Applies a level-up card: a perk joins the passives, a stat package raises
## the scores, a skill card learns one free rank. Returns false when the card
## could not be applied (the pick stays open).
func apply_perk_card(card: Dictionary) -> bool:
    var id: String = String(card.get("id", ""))
    match String(card.get("kind", "")):
        "perk":
            if not bool(Inventory.acquire(id)["ok"]):
                return false
        "stats":
            RunState.apply_stat_package(card.get("package", {}))
        "skill":
            if not bool(SkillSystem.learn_free(id)["ok"]):
                return false
        _:
            return false
    Events.perk_chosen.emit(String(card["kind"]), id)
    return true


func _on_perk_picked(index: int) -> void:
    if character_menu.mode != "level_up" or RunState.pending_perk_picks <= 0:
        return
    var offer: Array = current_perk_offer()
    if index < 0 or index >= offer.size() or not apply_perk_card(offer[index]):
        return
    var card: Dictionary = offer[index]
    RunState.pending_perk_picks -= 1
    RunState.perk_rerolls_used = 0
    RunState.count("perks_picked")
    Events.say("Picked %s." % String(card.get("name", "")), "progression")
    if RunState.pending_perk_picks > 0:
        show_perk_offer()
        return
    character_menu.close_menu()
    _change_state(State.RUNNING)


## One reroll per level-up, paid in credits (PerkOffers.reroll_cost).
func _on_perk_reroll() -> bool:
    if character_menu.mode != "level_up":
        return false
    var rules: Dictionary = PerkOffers.rules_of(RunState.config)
    if RunState.perk_rerolls_used >= int(rules.get("rerolls_per_level", 1)):
        return false
    if not Inventory.spend_credits(PerkOffers.reroll_cost(rules, RunState.depth)):
        return false
    RunState.perk_rerolls_used += 1
    Events.say("Rerolled the level-up cards.", "progression")
    show_perk_offer()
    return true


func _on_player_died(cause: String) -> void:
    _end_run("defeated", "YOU DIED! R = retry, N = new seed.", cause)


func _on_abandon() -> void:
    if state == State.PAUSED:
        _end_run("abandoned", "RUN ABANDONED. R = retry, N = new seed.", "abandoned")


## CharacterMenu skill pick (level-up overlay or pause Skills page): learns
## one rank, recomputes passives, and refreshes the menu (staged stat points
## are kept).
func _on_skill_learn_requested(skill_id: String) -> void:
    if character_menu.mode == "closed":
        return
    var result: Dictionary = SkillSystem.learn(skill_id)
    if bool(result["ok"]):
        items.recompute()
        Events.announcement_requested.emit("skill_learned", {"text": "SKILL ACQUIRED: %s, rank %d. %s" % [
            String(ContentDB.skill(skill_id).get("name", skill_id)), int(result["rank"]),
            "The System has updated your threat profile." if int(result["rank"]) == 1
            else "Practice makes slightly less dead."], "priority": 3, "category": "celebration"})
    character_menu.update_context(_character_context())


## CharacterMenu Skills page: binds a learned active skill to a slot.
func _on_skill_slot_requested(skill_id: String, slot: int) -> void:
    if SkillSystem.assign_slot(skill_id, slot):
        character_menu.update_context(_character_context())


func _on_resume_game() -> void:
    _change_state(State.RUNNING)
    _redraw()


## Pause-menu "Apply resolution": windowed at `resolution`, saved to settings.
func _apply_resolution(resolution: Vector2i) -> void:
    if not CharacterMenu.RESOLUTION_PRESETS.has(resolution):
        return
    settings.set_value("fullscreen", false)
    settings.set_value("resolution", resolution)
    _on_setting_changed("resolution", resolution)


## Settings screen (or pause menu) changed `key`: save, apply window settings,
## and announce Events.settings_changed.
func _on_setting_changed(key: String, _value) -> void:
    if key == "input_bindings":
        settings.capture_bindings()
    settings.save_settings()
    if key == "resolution" or key == "fullscreen":
        settings.apply_window(get_window())
        _relayout()
        character_menu.current_resolution = get_window().size
    Events.settings_changed.emit(settings.to_dict())
    _redraw()


func _on_settings_closed() -> void:
    if state == State.TITLE:
        title_screen.open()
    elif state == State.PAUSED and character_menu.mode == "pause":
        character_menu.current_resolution = get_window().size
        character_menu.refresh()
