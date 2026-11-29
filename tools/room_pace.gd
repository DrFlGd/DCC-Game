extends SceneTree
## Room pace probe (gameplay rework PR 4, ENCOUNTER_RULES §3.2): how long a
## combat room takes a steady bot, per depth. Headless, no window needed:
##   godot --headless --path game --script ../tools/room_pace.gd -- [--seeds N] [--depths 1-6]
##       [--kind normal] [--rooms N] [--cap S] [--perfect]
## For each seed and depth it walks into up to --rooms rooms of --kind (default
## normal, 3 per floor) and plays them with a simple bot: it aims at the
## nearest awake enemy (re-picked every 0.3 s, +-9 degrees of aim error) and
## fires, steps sideways without firing while an enemy within 90 px winds up,
## swings when one is within 36 px, keeps
## 70-150 px away (backs off when crowded), walks the grid path toward its
## target when an obstacle blocks the line of fire, and never dodges. Its HP is topped
## up, so a room always ends in a clear; the time is the simulated seconds
## from walking in to Events.room_cleared (hit-stop frames excluded), capped
## at --cap seconds. Prints one line per depth: rooms, waves, mean, median,
## p10 and p90 seconds. The starting loadout and level 1 stats are used at
## every depth, so deeper numbers are an upper bound on a real run.
## Game scripts use autoloads, so everything is load()ed at runtime.

const FRAME := 1.0 / 60.0
const Contents = preload("res://scripts/room_contents.gd")

var seeds := 8
var depths: Array[int] = [1, 2, 3, 4, 5, 6]
var kind := "normal"
var rooms_per_floor := 3
var cap := 120.0
var game
var rs: Node
var events: Node
var cleared := false
## --perfect turns off the human-ish handicaps (aim error, reaction, sidestep).
var human := true
var _rng := RandomNumberGenerator.new()
var _retarget := 0.0
var _target: Dictionary = {}
## Degrees of aim error per frame and the retarget delay of the human-ish bot.
const AIM_ERROR := 9.0
const REACTION := 0.3


func _initialize() -> void:
    var args := OS.get_cmdline_user_args()
    for i in args.size():
        var has_value := i + 1 < args.size()
        if args[i] == "--seeds" and has_value:
            seeds = maxi(1, int(args[i + 1]))
        elif args[i] == "--perfect":
            human = false
        elif args[i] == "--kind" and has_value:
            kind = args[i + 1]
        elif args[i] == "--rooms" and has_value:
            rooms_per_floor = maxi(1, int(args[i + 1]))
        elif args[i] == "--cap" and has_value:
            cap = maxf(10.0, float(args[i + 1]))
        elif args[i] == "--depths" and has_value:
            var parts: PackedStringArray = args[i + 1].split("-")
            depths.clear()
            for d in range(int(parts[0]), int(parts[-1]) + 1):
                depths.append(d)
    call_deferred("_run")


func _run() -> void:
    rs = get_root().get_node("RunState")
    events = get_root().get_node("Events")
    game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    events.room_cleared.connect(func(_id): cleared = true)
    # Kills award XP; level-ups would open a modal, so XP is not awarded here.
    events.enemy_killed.disconnect(game._on_enemy_killed)
    _rng.seed = 1
    print("room pace: kind %s, %d seeds, up to %d rooms per floor, %s bot (seconds)" % [kind, seeds,
        rooms_per_floor, "human-ish" if human else "perfect"])
    for depth in depths:
        var times: Array[float] = []
        var waves := 0
        for seed_value in range(1, seeds + 1):
            game.start_run(seed_value * 977)
            if depth > 1:
                game._start_floor(depth)
            var played := 0
            for room in rs.floor["rooms"]:
                if played >= rooms_per_floor:
                    break
                if String(room["kind"]) != kind:
                    continue
                played += 1
                var result: Dictionary = _play(int(room["id"]))
                times.append(float(result["seconds"]))
                waves += int(result["waves"])
        times.sort()
        var total := 0.0
        for t in times:
            total += t
        var count: int = times.size()
        if count == 0:
            print("depth %d: no %s rooms" % [depth, kind])
            continue
        print("depth %d: %d rooms, %.1f waves, mean %.1f, median %.1f, p10 %.1f, p90 %.1f" % [depth, count,
            float(waves) / float(count), total / float(count), times[count / 2],
            times[int(count * 0.1)], times[mini(count - 1, int(count * 0.9))]])
    game.queue_free()
    quit(0)


## Plays room `id` with the bot until it is cleared (or `cap` s pass).
func _play(id: int) -> Dictionary:
    var room: Dictionary = rs.floor["rooms"][id]
    var door: String = String(room["neighbors"].keys()[0])
    rs.current_room_id = id
    rs.visited[id] = true
    game.combat.clear_projectiles()
    game.combat.clear_hazards()
    game.player.enter_through({"N": "S", "S": "N", "E": "W", "W": "E"}[door])
    game._load_room(id)
    cleared = false
    events.room_entered.emit(id, String(room["kind"]), {}, true)
    var state: Dictionary = rs.current_room()
    if not bool(state.get("armed", true)):
        game.waves.arm_room()
    Input.action_press("fire")
    var seconds := 0.0
    while not cleared and seconds < cap:
        rs.hp = rs.max_hp
        var step: float = game.combat.advance_feedback(FRAME)
        if step <= 0.0:
            continue
        seconds += step
        _bot(step, state)
    Input.action_release("fire")
    Input.action_release("melee")
    if OS.get_environment("PACE_DEBUG") != "" and not cleared:
        var alive: Array = []
        for foe in state.get("enemies", []):
            if int(foe.get("hp", 0)) > 0:
                alive.append([foe["definition"], int(foe["hp"]), Vector2(foe["pos"]).round(), foe.get("state", ""), float(foe.get("dormant", 0.0))])
        print("  capped room %d: alive %s, waves %d, incoming %d, crawler %s" % [id, alive,
            Array(state.get("waves", [])).size(), Array(state.get("incoming", [])).size(), game.player.world_position.round()])
    return {"seconds": seconds, "waves": int(state.get("wave_total", 0))}


## True when a shot from `from` would reach `to` without hitting an obstacle.
static func _clear_line(from: Vector2, to: Vector2, blocked: Dictionary) -> bool:
    var steps: int = int(from.distance_to(to) / 4.0)
    for k in range(1, steps):
        if not Contents.can_occupy(from.lerp(to, float(k) / float(steps)), 2.0, blocked):
            return false
    return true


## One simulated frame: the bot's move, aim and attacks, then the world.
func _bot(step: float, state: Dictionary) -> void:
    var player = game.player
    var at: Vector2 = player.world_position
    # Human-ish: the target is re-picked every REACTION s, not every frame.
    _retarget -= step
    if _retarget <= 0.0 or _target.is_empty() or int(_target.get("hp", 0)) <= 0:
        _retarget = REACTION
        _target = {}
        for foe in state.get("enemies", []):
            if int(foe.get("hp", 0)) > 0 and float(foe.get("dormant", 0.0)) <= 0.0:
                if _target.is_empty() or at.distance_to(foe["pos"]) < at.distance_to(_target["pos"]):
                    _target = foe
    var nearest: Vector2 = Vector2(_target["pos"]) if not _target.is_empty() else Vector2.INF
    # A wind-up within reach: step sideways and hold fire (what a player does
    # instead of trading hits; the bot never dodge-rolls).
    var threat := Vector2.INF
    for foe in state.get("enemies", []):
        if int(foe.get("hp", 0)) > 0 and String(foe.get("state", "")) == "winding_up" \
                and at.distance_to(foe["pos"]) < 90.0:
            threat = foe["pos"]
    player.tick_timers(step)
    var axis := Vector2.ZERO
    if threat != Vector2.INF and human:
        axis = (at - threat).normalized().orthogonal()
        Input.action_release("fire")
    else:
        Input.action_press("fire")
    if nearest != Vector2.INF and axis == Vector2.ZERO:
        var gap: float = at.distance_to(nearest)
        var jitter: float = deg_to_rad(_rng.randf_range(-AIM_ERROR, AIM_ERROR)) if human else 0.0
        player.aim_direction = (nearest - at).normalized().rotated(jitter) if gap > 0.5 else player.aim_direction
        var blocked: Dictionary = game.combat.blocked()
        if not _clear_line(at, nearest, blocked):
            # No line of fire: walk the grid path toward the target.
            var path: Array = Contents.find_path(blocked, Contents.cell_of(at), Contents.cell_of(nearest))
            if path.size() > 1:
                axis = (Contents.cell_center(path[1]) - at).normalized()
        elif gap < 70.0:
            axis = (at - nearest).normalized()
        elif gap > 150.0:
            axis = (nearest - at).normalized()
        if gap < 36.0:
            Input.action_press("melee")
        else:
            Input.action_release("melee")
    else:
        axis = (Vector2(272, 144) - at).normalized() if at.distance_to(Vector2(272, 144)) > 24.0 else Vector2.ZERO
    var change: Vector2 = player.step_move(axis * game.items.move_speed(), step)
    player.move(change, game.combat.blocked())
    if player.try_fire(game.items.cooldown("ranged")):
        game.combat.player_fire()
    if player.try_melee(game.items.cooldown("melee"), String(game.items.profile("melee").get("pattern", "melee"))):
        game.combat.player_melee()
    game.combat.update_projectiles(step)
    game.combat.update_enemies(step)
    game.waves.update(step)
    game.combat.update_hazards(step)
    game.props.update(step)
    game.items.update(step)
    game.services.update(step)
    game.door_lock.update(step)
