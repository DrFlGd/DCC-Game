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
##
## PR 5 adds --floors: whole floors on the real-time collapse clock.
##   godot --headless --path game --script ../tools/room_pace.gd -- --floors [--seeds N]
##       [--depths 1-3] [--passive]
## For each seed and depth the bot walks the floor's mandatory route (start ->
## the route rooms -> boss -> exit) through real door transitions, spends
## transit_seconds of clock in each room on the way to the next door, fights
## every combat room with the clock, the ratings meter and the sponsor drops
## running (CollapseClock and ShowDirector step with the world), and records
## the clock left at the exit (or the collapse). --passive plays a cautious
## crawler: it hangs back at 180-260 px and only shoots in short bursts (0.8 s
## of every 2.4 s), which is also what the ratings call passive. Prints one
## line per depth: start seconds, clock left at the exit (mean / min), how many
## floors collapsed or went into grace, the mean peak tier and seconds earned.
##
## PR 6 adds --perks none|greedy (both modes): before each depth the crawler
## is levelled to LEVEL_AT_DEPTH (a typical level on arrival) through the real
## level-up flow (auto stats + one pick per level), and the greedy perk
## picker takes, from each offer, a card that completes a synergy, else the
## perk sharing the most build tags, else the rarest perk, else the first
## card. `none` levels the same way but only takes stat packages (or skips
## the pick), so the two runs differ only by perks. Both step the ratings
## meter and the BuildSystem (orbitals, streaks) with the room.
##   godot --headless --path game --script ../tools/room_pace.gd -- --perks greedy --depths 1-3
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
## --floors (PR 5): whole floors on the real clock; --passive: the cautious bot.
var floors := false
var _room_times: Array = []
var passive := false
var _burst := 0.0
## Degrees of aim error per frame and the retarget delay of the human-ish bot.
const AIM_ERROR := 9.0
const REACTION := 0.3
## --perks: "" (off, the PR 4 / PR 5 numbers), "none" or "greedy".
var perks := ""
## Level on arrival at depth 1..6 for --perks (from PR 5 floor runs: about
## two levels on floor 1, one per floor after).
const LEVEL_AT_DEPTH := [1, 3, 4, 5, 6, 7]
const RARITY_RANK := {"common": 0, "uncommon": 1, "rare": 2, "sponsored": 3, "epic": 3, "legendary": 4}
var _picked: Dictionary = {}


func _initialize() -> void:
    var args := OS.get_cmdline_user_args()
    for i in args.size():
        var has_value := i + 1 < args.size()
        if args[i] == "--seeds" and has_value:
            seeds = maxi(1, int(args[i + 1]))
        elif args[i] == "--perfect":
            human = false
        elif args[i] == "--floors":
            floors = true
        elif args[i] == "--passive":
            passive = true
        elif args[i] == "--perks" and has_value:
            perks = args[i + 1]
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
    if floors:
        _run_floors()
        game.queue_free()
        quit(0)
        return
    print("room pace: kind %s, %d seeds, up to %d rooms per floor, %s bot%s (seconds)" % [kind, seeds,
        rooms_per_floor, "human-ish" if human else "perfect", (", perks " + perks) if perks != "" else ""])
    for depth in depths:
        var times: Array[float] = []
        var waves := 0
        for seed_value in range(1, seeds + 1):
            game.start_run(seed_value * 977)
            if depth > 1:
                game._start_floor(depth)
            _build_up(depth)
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
        print("depth %d: %d rooms, %.1f waves, mean %.1f, median %.1f, p10 %.1f, p90 %.1f%s" % [depth, count,
            float(waves) / float(count), total / float(count), times[count / 2],
            times[int(count * 0.1)], times[mini(count - 1, int(count * 0.9))], _build_note()])
    game.queue_free()
    quit(0)


## PR 5: every depth's floors on the real-time clock (see the class comment).
func _run_floors() -> void:
    print("floor pace: %d seeds, %s bot, real-time clock (seconds)" % [seeds,
        "passive" if passive else "competent"])
    rs.ensure_config()
    var transit: float = float(load("res://scripts/collapse_policy.gd").clock_config(
        rs.config.get("collapse", {})).get("transit_seconds", 4.0))
    for depth in depths:
        var lefts: Array[float] = []
        var starts: Array[float] = []
        var collapsed := 0
        var died := 0
        var graces := 0
        var peaks := 0.0
        var earned := 0.0
        for seed_value in range(1, seeds + 1):
            game.start_run(seed_value * 977)
            if depth > 1:
                game._start_floor(depth)
            _build_up(depth)
            starts.append(rs.clock)
            var route: Array = rs.floor["mandatory_route"]
            var outcome := "exit"
            for index in range(1, route.size()):
                var next_id: int = int(route[index])
                # Walking to the next door costs transit seconds in this room.
                _advance_clock(transit)
                if rs.outcome != "running":
                    outcome = rs.outcome
                    break
                var direction := ""
                var here: Dictionary = rs.floor["rooms"][rs.current_room_id]
                for side in here["neighbors"]:
                    if int(here["neighbors"][side]) == next_id:
                        direction = side
                if direction == "":
                    outcome = "stuck"  # the room hit --cap, so its doors stayed shut
                    break
                if String(rs.floor["rooms"][next_id]["kind"]) == "exit":
                    lefts.append(rs.clock)
                    game._enter_neighbor(direction)
                    break
                game._enter_neighbor(direction)
                var state: Dictionary = rs.current_room()
                if Array(state.get("enemies", [])).is_empty() and Array(state.get("waves", [])).is_empty() \
                        and Array(state.get("incoming", [])).is_empty():
                    continue
                if not bool(state.get("armed", true)):
                    game.waves.arm_room()
                _fight(state)
                if rs.outcome != "running":
                    outcome = rs.outcome
                    break
                if String(rs.floor["rooms"][next_id]["kind"]) == "boss":
                    rs.boss_defeated = true
            if OS.get_environment("PACE_DEBUG") != "":
                print("  seed %d: %s, clock %.1f, grace %d, room times %s" % [seed_value * 977, outcome,
                    rs.clock, int(rs.grace.get("count", 0)), _room_times])
            _room_times = []
            if outcome == "collapsed":
                collapsed += 1
                lefts.append(0.0)
            elif outcome == "defeated":
                # The HP top-up runs once per frame, so a burst bigger than
                # max HP can still kill the bot; such floors are left out of
                # the clock numbers and counted on their own.
                died += 1
            if int(rs.grace.get("count", 0)) > 0:
                graces += 1
            peaks += float(rs.show.get("floor", {}).get("peak_tier", 0))
            earned += float(rs.telemetry.get("time_earned", 0.0))
        var total := 0.0
        var lowest := INF
        for left in lefts:
            total += left
            lowest = minf(lowest, left)
        var count: int = maxi(1, lefts.size())
        print("depth %d: start %.0f s, clock left at exit mean %.1f s, min %.1f s, %d/%d collapsed, %d died, %d graces, peak tier %.1f, earned %.1f s" % [
            depth, starts[0], total / float(count), lowest, collapsed, seeds, died, graces,
            peaks / float(seeds), earned / float(seeds)])
        if perks != "":
            print("  " + _build_note())


## Runs `seconds` of clock-only frames (the walk to a door).
func _advance_clock(seconds: float) -> void:
    var left: float = seconds
    while left > 0.0 and rs.outcome == "running":
        game.clock.update(FRAME)
        game.show_director.update(FRAME)
        game.combat.update_hazards(FRAME)
        left -= FRAME


## Fights the current room with the clock and the show running until it is
## clear, the run ends or `cap` seconds pass.
func _fight(state: Dictionary) -> void:
    cleared = false
    Input.action_press("fire")
    var seconds := 0.0
    while not cleared and seconds < cap and rs.outcome == "running":
        rs.hp = rs.max_hp
        var step: float = game.combat.advance_feedback(FRAME)
        if step <= 0.0:
            continue
        seconds += step
        _bot(step, state)
        game.show_director.update(step)
        game.clock.update(step)
    _room_times.append(snappedf(seconds, 0.1))
    Input.action_release("fire")
    Input.action_release("melee")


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
    # --passive: shoot in short bursts only (0.8 s of every 2.4 s).
    _burst = fmod(_burst + step, 2.4)
    var holding: bool = passive and _burst > 0.8
    if holding:
        Input.action_release("fire")
    if threat != Vector2.INF and human:
        axis = (at - threat).normalized().orthogonal()
        Input.action_release("fire")
    elif not holding:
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
        elif gap < (180.0 if passive else 70.0):
            axis = (at - nearest).normalized()
        elif gap > (260.0 if passive else 150.0):
            axis = (nearest - at).normalized()
        if gap < 36.0 and not holding:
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
    if perks != "":
        game.builds.update(step)
        if not floors:
            game.show_director.update(step)
    game.services.update(step)
    game.door_lock.update(step)


## --perks: levels the crawler to LEVEL_AT_DEPTH[depth - 1] through the real
## level-up flow and picks every card (see the class comment).
func _build_up(depth: int) -> void:
    if perks == "":
        return
    var target: int = int(LEVEL_AT_DEPTH[clampi(depth - 1, 0, LEVEL_AT_DEPTH.size() - 1)])
    var RPG = load("res://scripts/rpg_rules.gd")
    if target > rs.level:
        rs.award_xp(maxi(0, int(RPG.XP_THRESHOLDS[target - 1]) - rs.xp))
    var guard := 0
    while rs.pending_perk_picks > 0 and guard < 20:
        guard += 1
        var offer: Array = game.current_perk_offer()
        var index: int = _greedy(offer) if perks == "greedy" else _stats_only(offer)
        if index < 0:
            rs.pending_perk_picks -= 1
            continue
        var card: Dictionary = offer[index]
        _picked[String(card.get("name", ""))] = int(_picked.get(String(card.get("name", "")), 0)) + 1
        game._on_perk_picked(index)
    game.character_menu.close_menu()
    game._change_state(game.State.RUNNING)
    game.items.recompute()


## Greedy: completes a synergy > most shared build tags > rarest > first.
func _greedy(offer: Array) -> int:
    var owned: Dictionary = {}
    for entry in rs.inventory.get("passives", []):
        for tag in load("res://scripts/content/content_db.gd").item(String(entry["id"])).get("tags", []):
            owned[String(tag)] = true
    var best := -1
    var best_score := -1.0
    for i in range(offer.size()):
        var card: Dictionary = offer[i]
        if String(card.get("kind", "")) != "perk":
            continue
        var score: float = 0.0
        if not Array(card.get("completes", [])).is_empty():
            score += 100.0
        for tag in card.get("tags", []):
            if owned.has(String(tag)):
                score += 10.0
        score += float(RARITY_RANK.get(String(card.get("rarity", "common")), 0))
        if score > best_score:
            best_score = score
            best = i
    return best if best >= 0 else 0


## --perks none: a stat package when one is offered, else no pick.
func _stats_only(offer: Array) -> int:
    for i in range(offer.size()):
        if String(offer[i].get("kind", "")) == "stats":
            return i
    return -1


func _build_note() -> String:
    if perks == "":
        return ""
    var names: Array = _picked.keys()
    names.sort_custom(func(a, b): return int(_picked[a]) > int(_picked[b]))
    var top: PackedStringArray = []
    for name in names.slice(0, 6):
        top.append("%s x%d" % [name, int(_picked[name])])
    _picked.clear()
    return "  | level %d, synergies %s, top picks: %s" % [rs.level, str(rs.build.get("synergies", [])),
        ", ".join(top)]
