extends SceneTree
## Pace and balance probe (gameplay rework PRs 4–8; docs/design/BALANCE.md).
## A headless bot plays the real game code (Combat, waves, bosses, the clock,
## the ratings meter, level-ups) at a fixed 1/60 s step. No window needed:
##   godot --headless --path game --script ../tools/room_pace.gd -- [mode] [options]
##
## Modes
##   (default)     room pace: up to --rooms rooms of --kind (normal, elite,
##                 challenge or boss) per floor and depth; HP is topped up, so a
##                 room always ends in a clear. Prints clear times per depth
##                 (mean, median, p10, p90), and for bosses hits and damage taken.
##   --floors      whole floors on the real-time clock (PR 5): the bot walks the
##                 mandatory route (start -> route rooms -> boss -> exit) through
##                 real doors, spends transit_seconds in each room on the way to
##                 the next door and fights every room with the clock, the
##                 ratings and the sponsor drops running. HP is topped up.
##                 Prints the clock left at the exit per depth.
##   --run         (PR 8) full runs, floors 1-6 end to end, nothing topped up:
##                 XP and level-ups (cards picked by --perks greedy|random), the
##                 intermission heal, the guild rest when hurt, health orbs and
##                 contact pickups, optional side rooms while the clock allows
##                 (--explore N per floor), the clock, grace and ratings live.
##                 Prints the clear rate, deaths by floor and per depth the floor
##                 time, clock left at the exit, HP at the boss, boss time, level
##                 and peak tier.
##
## Options
##   --seeds N            seeds 977 x 1..N (default 8); --first K starts at 977 x K
##   --depths A-B         depths to probe (default 1-6; --run always plays 1-6)
##   --kind K             room kind for the room mode (default normal)
##   --rooms N --cap S    rooms per floor (3) and the per-room time cap (120 s)
##   --profile P          competent (default), average or passive (below)
##   --passive            alias of --profile passive (PR 5)
##   --no-dodge           never dodge-roll (the PR 7 bot, for comparison)
##   --perfect            no aim error, no reaction delay, no sidestep (PR 4)
##   --perks M            none | greedy | random. Room / floor / boss modes level
##                        the crawler to a typical level on arrival (LEVEL_AT_DEPTH,
##                        BOSS_LEVEL_AT_DEPTH) through the real level-up flow;
##                        `none` takes only stat packages. In --run the crawler
##                        levels from real XP and `none` behaves like greedy.
##   --explore N          --run: at most N optional combat rooms per floor (2)
##   --json PATH          also write the results as JSON (for BALANCE.md tables)
##
## Profiles (PROFILES below). Every profile aims at the nearest awake enemy
## with an aim error, re-picks its target every `retarget` s, steps sideways
## without firing while a nearby enemy winds up, swings at close range, keeps
## a preferred distance and walks the grid path when an obstacle blocks the
## shot. It steps out of telegraphed boss shapes, ground hazards and bullets
## (`avoid` scales that push) and, PR 8, dodge-rolls: each frame it predicts
## what would hit it within `reaction` + 0.25 s (enemy bullets on a collision
## course, enemy wind-ups and dashes, hazard and debris telegraphs about to
## land, boss swipes, slams, charges, beams and shockwave rings outside their
## gap). It notices a threat with probability `dodge_skill` (a missed read
## blinds it for 0.45 s), and rolls no sooner than `reaction` s later, timed
## to the impact with a `timing_sd` s error, in the direction (of 8, plus the
## escape direction) whose landing spot is safest and open. Stamina, the
## dodge cooldown and recovery are the real ones.
##   competent  reaction 0.2 s, aim +-9 deg, retarget 0.3 s, dodge skill 0.8,
##              timing error 0.05 s, avoid 0.85
##   average    reaction 0.3 s, aim +-14 deg, retarget 0.45 s, dodge skill 0.6,
##              timing error 0.08 s, avoid 0.7 (a newer player: misses more,
##              rolls late or not at all)
##   passive    the PR 5 cautious bot: hangs back at 180-260 px and only shoots
##              0.8 s of every 2.4 s (what the ratings call passive), reaction
##              0.3 s, aim +-12 deg, dodge skill 0.5, avoid 0.7
## Game scripts use autoloads, so everything is load()ed at runtime.

const FRAME := 1.0 / 60.0
const Contents = preload("res://scripts/room_contents.gd")
const PLAYER_RADIUS := 5.5
## Bullet hit slop (Combat.HIT_SLOP) plus a small margin the bot keeps.
const THREAT_SLOP := 5.0
## The bot aims to start its roll this long before the predicted impact.
const LEAD := 0.09

const PROFILES := {
    "competent": {"reaction": 0.2, "aim_error": 9.0, "retarget": 0.3, "dodge_skill": 0.8,
        "timing_sd": 0.05, "avoid": 0.85, "passive": false},
    "average": {"reaction": 0.3, "aim_error": 14.0, "retarget": 0.45, "dodge_skill": 0.6,
        "timing_sd": 0.08, "avoid": 0.7, "passive": false},
    "passive": {"reaction": 0.3, "aim_error": 12.0, "retarget": 0.4, "dodge_skill": 0.5,
        "timing_sd": 0.07, "avoid": 0.7, "passive": true},
}

var seeds := 8
## --first K: start at seed 977 x K (to replay one seed).
var first := 1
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
var floors := false
var full_run := false
var _room_times: Array = []
var profile_name := "competent"
var profile: Dictionary = PROFILES["competent"]
var passive := false
var dodging := true
var explore := 2
var json_path := ""
var _burst := 0.0
## --perks: "" (off, the PR 4 / PR 5 numbers), "none", "greedy" or "random".
var perks := ""
## Level on arrival at depth 1..6 for --perks in the room and floor modes,
## from PR 8 full runs (competent bot, greedy perks; BALANCE.md).
const LEVEL_AT_DEPTH := [1, 2, 3, 4, 5, 5]
## The level a crawler usually has at the floor's boss (PR 8 full runs).
const BOSS_LEVEL_AT_DEPTH := [2, 3, 4, 5, 5, 6]
## Hits and damage the crawler took in the current room (--kind boss).
var _hits := 0
var _damage := 0
const RARITY_RANK := {"common": 0, "uncommon": 1, "rare": 2, "sponsored": 3, "epic": 3, "legendary": 4}
var _picked: Dictionary = {}
## Dodge state: simulated time, the planned roll's time (-1 = none), the
## blind spell after a missed read, rolls made.
var _now := 0.0
var _dodge_at := -1.0
var _blind := 0.0
var _rolls := 0
var _topped := true
var _last_plan := ""
var _dbg_stacks := 0
## Seconds since the bot last damaged an enemy: past FRUSTRATED it walks
## through status patches to reach the last enemies (a player would too).
var _since_hit := 0.0
const FRUSTRATED := 3.0
## --run: fight seconds seen so far by room kind (the explore budget).
var _seen_pace: Dictionary = {}
var BossBrain
var Enemies
var Hazards


func _initialize() -> void:
    var args := OS.get_cmdline_user_args()
    for i in args.size():
        var has_value := i + 1 < args.size()
        if args[i] == "--seeds" and has_value:
            seeds = maxi(1, int(args[i + 1]))
        elif args[i] == "--first" and has_value:
            first = maxi(1, int(args[i + 1]))
        elif args[i] == "--perfect":
            human = false
        elif args[i] == "--floors":
            floors = true
        elif args[i] == "--run":
            full_run = true
        elif args[i] == "--passive":
            profile_name = "passive"
        elif args[i] == "--profile" and has_value:
            profile_name = args[i + 1]
        elif args[i] == "--no-dodge":
            dodging = false
        elif args[i] == "--explore" and has_value:
            explore = maxi(0, int(args[i + 1]))
        elif args[i] == "--json" and has_value:
            json_path = args[i + 1]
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
    if not PROFILES.has(profile_name):
        push_error("room_pace: unknown profile '%s' (competent, average, passive)" % profile_name)
        profile_name = "competent"
    profile = PROFILES[profile_name]
    passive = bool(profile["passive"])
    if not human:
        dodging = false
    call_deferred("_run")


func _run() -> void:
    rs = get_root().get_node("RunState")
    events = get_root().get_node("Events")
    BossBrain = load("res://scripts/boss/boss_brain.gd")
    Enemies = load("res://scripts/enemy_system.gd")
    Hazards = load("res://scripts/hazards.gd")
    game = load("res://scenes/Main.tscn").instantiate()
    get_root().add_child(game)
    events.room_cleared.connect(func(_id): cleared = true)
    events.enemy_damaged.connect(func(_id, _amount, _crit): _since_hit = 0.0)
    events.player_damaged.connect(func(amount, source):
        _hits += 1
        _damage += int(amount)
        if OS.get_environment("PACE_HITS") != "":
            print("    hit %s %d at %.2f, planned %.2f, stamina %.0f, dodging %s, blind %.2f, %s" % [source, amount, _now,
                _dodge_at, rs.stamina, game.player.is_dodging(), _blind, _last_plan])
            if String(source).begins_with("status:") or String(source).begins_with("hazard"):
                for entry in game.combat.hazards:
                    print("      hz %s %s r %.0f d %.0f tel %.2f" % [entry.get("kind", ""), entry.get("source", ""),
                        float(entry.get("radius", 0)), Vector2(entry["pos"]).distance_to(game.player.world_position),
                        float(entry.get("telegraph_remaining", 0))]))
    # PR 7: no intro card (the bot walks straight into the fight).
    game.boss_director.intro_enabled = false
    _rng.seed = 1
    if full_run:
        _run_full()
        game.queue_free()
        quit(0)
        return
    # Kills award XP; level-ups would open a modal, so XP is not awarded here.
    events.enemy_killed.disconnect(game._on_enemy_killed)
    if floors:
        _run_floors()
        game.queue_free()
        quit(0)
        return
    print("room pace: kind %s, %d seeds, up to %d rooms per floor, %s bot%s%s (seconds)" % [kind, seeds,
        rooms_per_floor, profile_name if human else "perfect", "" if dodging else ", no dodge",
        (", perks " + perks) if perks != "" else ""])
    var report: Array = []
    for depth in depths:
        var times: Array[float] = []
        var waves := 0
        var hits := 0
        var damage := 0
        var rolls := 0
        var per_fight: Array = []
        for seed_value in range(first, first + seeds):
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
                hits += int(result["hits"])
                damage += int(result["damage"])
                rolls += int(result["rolls"])
                per_fight.append(int(result["damage"]))
        times.sort()
        var total := 0.0
        for t in times:
            total += t
        var count: int = times.size()
        if count == 0:
            print("depth %d: no %s rooms" % [depth, kind])
            continue
        var extra: String = ""
        if kind == "boss":
            per_fight.sort()
            extra = ", hits %.1f, damage %.1f (median %d, max %d; max HP %d)" % [float(hits) / float(count),
                float(damage) / float(count), int(per_fight[count / 2]), int(per_fight[-1]), rs.max_hp]
        if dodging:
            extra += ", rolls %.1f" % (float(rolls) / float(count))
        print("depth %d: %d rooms, %.1f waves, mean %.1f, median %.1f, p10 %.1f, p90 %.1f%s%s" % [depth, count,
            float(waves) / float(count), total / float(count), times[count / 2],
            times[int(count * 0.1)], times[mini(count - 1, int(count * 0.9))], extra, _build_note()])
        report.append({"depth": depth, "rooms": count, "mean": total / float(count), "median": times[count / 2],
            "p10": times[int(count * 0.1)], "p90": times[mini(count - 1, int(count * 0.9))],
            "hits": float(hits) / float(count), "damage": float(damage) / float(count), "max_hp": rs.max_hp})
    _write_json({"mode": "rooms", "kind": kind, "profile": profile_name, "dodge": dodging, "perks": perks,
        "seeds": seeds, "depths": report})
    game.queue_free()
    quit(0)


## PR 5: every depth's floors on the real-time clock (see the class comment).
func _run_floors() -> void:
    print("floor pace: %d seeds, %s bot%s, real-time clock (seconds)" % [seeds, profile_name,
        "" if dodging else ", no dodge"])
    rs.ensure_config()
    var report: Array = []
    for depth in depths:
        var lefts: Array[float] = []
        var starts: Array[float] = []
        var collapsed := 0
        var died := 0
        var graces := 0
        var peaks := 0.0
        var earned := 0.0
        for seed_value in range(first, first + seeds):
            game.start_run(seed_value * 977)
            if depth > 1:
                game._start_floor(depth)
            _build_up(depth)
            starts.append(rs.clock)
            var outcome: String = _walk_route(true)
            if outcome == "exit":
                lefts.append(float(rs.floor_history[-1]["clock_left"]) if not rs.floor_history.is_empty() \
                    else rs.clock)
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
            var record: Dictionary = rs.floor_history[-1] if not rs.floor_history.is_empty() else {}
            if int(record.get("grace_triggered", rs.grace.get("count", 0))) > 0:
                graces += 1
            peaks += float(record.get("show", rs.show.get("floor", {})).get("peak_tier", 0))
            earned += float(record.get("time_earned", 0.0))
        var total := 0.0
        var lowest := INF
        for left in lefts:
            total += left
            lowest = minf(lowest, left)
        var count: int = maxi(1, lefts.size())
        print("depth %d: start %.0f s, clock left at exit mean %.1f s (%.0f%%), min %.1f s, %d/%d collapsed, %d died, %d graces, peak tier %.1f, earned %.1f s" % [
            depth, starts[0], total / float(count), 100.0 * total / float(count) / starts[0], lowest,
            collapsed, seeds, died, graces, peaks / float(seeds), earned / float(seeds)])
        if perks != "":
            print("  " + _build_note())
        report.append({"depth": depth, "start": starts[0], "left_mean": total / float(count), "left_min": lowest,
            "collapsed": collapsed, "died": died, "graces": graces, "peak_tier": peaks / float(seeds),
            "earned": earned / float(seeds)})
    _write_json({"mode": "floors", "profile": profile_name, "dodge": dodging, "perks": perks, "seeds": seeds,
        "depths": report})


## Walks the mandatory route of the current floor (--floors) and returns
## "exit", "collapsed", "defeated" or "stuck".
func _walk_route(top_up: bool) -> String:
    var route: Array = rs.floor["mandatory_route"]
    for index in range(1, route.size()):
        var outcome: String = _step_to(int(route[index]), top_up)
        if outcome != "":
            return outcome
    return "exit" if rs.outcome == "running" or rs.outcome == "victory" else rs.outcome


## Leaves the current room for its neighbour `next_id`: transit seconds in this
## room, the door, then the fight (and, in --run, the pickups) in the next room.
## Returns "" to carry on, or "exit", "collapsed", "defeated", "stuck".
func _step_to(next_id: int, top_up: bool) -> String:
    var transit: float = float(load("res://scripts/collapse_policy.gd").clock_config(
        rs.config.get("collapse", {})).get("transit_seconds", 4.0))
    _advance_clock(transit)
    if rs.outcome != "running":
        return rs.outcome
    var direction := ""
    var here: Dictionary = rs.floor["rooms"][rs.current_room_id]
    for side in here["neighbors"]:
        if int(here["neighbors"][side]) == next_id:
            direction = side
    if direction == "":
        return "stuck"
    var next_kind: String = String(rs.floor["rooms"][next_id]["kind"])
    game._enter_neighbor(direction)
    if next_kind == "exit":
        return "exit" if rs.current_room_id == next_id else "stuck"
    if rs.current_room_id != next_id:
        return "stuck"  # a sealed door: the room before hit the cap
    var state: Dictionary = rs.current_room()
    if Array(state.get("enemies", [])).is_empty() and Array(state.get("waves", [])).is_empty() \
            and Array(state.get("incoming", [])).is_empty():
        if full_run:
            _collect(state)
        return ""
    if not bool(state.get("armed", true)):
        game.waves.arm_room()
    var seconds: float = _fight(state, top_up)
    if not _seen_pace.has(next_kind):
        _seen_pace[next_kind] = []
    _seen_pace[next_kind].append(seconds)
    if rs.outcome != "running":
        return rs.outcome
    if not cleared and seconds >= cap:
        return "stuck"
    if next_kind == "boss":
        rs.boss_defeated = true
    if full_run:
        _collect(state)
    return ""


## Runs `seconds` of clock-only frames (the walk to a door).
func _advance_clock(seconds: float) -> void:
    var left: float = seconds
    while left > 0.0 and rs.outcome == "running":
        game.clock.update(FRAME)
        game.show_director.update(FRAME)
        game.combat.update_hazards(FRAME)
        rs.regen_stamina(FRAME)
        if full_run:
            game.items.update(FRAME)
        left -= FRAME
        _now += FRAME


## Fights the current room with the clock and the show running until it is
## clear, the run ends or `cap` seconds pass. Returns the seconds it took.
func _fight(state: Dictionary, top_up: bool = true) -> float:
    cleared = false
    _topped = top_up
    Input.action_press("fire")
    var seconds := 0.0
    while not cleared and seconds < cap and rs.outcome == "running":
        if top_up:
            rs.hp = rs.max_hp
        var step: float = game.combat.advance_feedback(FRAME)
        if step <= 0.0:
            continue
        seconds += step
        _bot(step, state)
        if rs.outcome != "running":
            break
        if full_run:
            _handle_modals()
            game.show_director.update(step)
            game.boss_director.update(step)
            game.skills.update(step)
            rs.advance_clock(step)
        else:
            game.show_director.update(step)
        game.clock.update(step)
    _room_times.append(snappedf(seconds, 0.1))
    if OS.get_environment("PACE_ROOMS") != "":
        print("    room %d [%s] %.1f s, hp %d/%d, clock %.0f" % [rs.current_room_id,
            String(rs.current_room().get("kind", "")), seconds, rs.hp, rs.max_hp, rs.clock])
    if not cleared and rs.outcome == "running":
        _debug_capped(rs.current_room_id, state)
    Input.action_release("fire")
    Input.action_release("melee")
    return seconds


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
    _hits = 0
    _damage = 0
    _rolls = 0
    _dodge_at = -1.0
    _blind = 0.0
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
    if not cleared:
        _debug_capped(id, state)
    return {"seconds": seconds, "waves": int(state.get("wave_total", 0)), "hits": _hits, "damage": _damage,
        "rolls": _rolls}


## PACE_DEBUG=1: what was left in a room that hit the time cap.
func _debug_capped(id: int, state: Dictionary) -> void:
    if OS.get_environment("PACE_DEBUG") == "":
        return
    var alive: Array = []
    for foe in state.get("enemies", []):
        if int(foe.get("hp", 0)) > 0:
            alive.append([foe["definition"], int(foe["hp"]), Vector2(foe["pos"]).round(), foe.get("state", ""),
                float(foe.get("dormant", 0.0)), foe.get("elite", ""),
                _clear_line(game.player.world_position, foe["pos"], game.combat.blocked()),
                Contents.find_path(game.combat.blocked(), Contents.cell_of(game.player.world_position),
                    Contents.cell_of(foe["pos"])).size()])
    print("  capped room %d: alive %s, waves %d, incoming %d, crawler %s, armed %s" % [id, alive,
        Array(state.get("waves", [])).size(), Array(state.get("incoming", [])).size(),
        game.player.world_position.round(), state.get("armed", true)])


## True when a shot from `from` would reach `to` without hitting an obstacle.
static func _clear_line(from: Vector2, to: Vector2, blocked: Dictionary) -> bool:
    var steps: int = int(from.distance_to(to) / 4.0)
    for k in range(1, steps):
        if not Contents.can_occupy(from.lerp(to, float(k) / float(steps)), 2.0, blocked):
            return false
    return true


## One simulated frame: the bot's move, aim, dodge and attacks, then the world
## in the same order as Game._physics_process.
func _bot(step: float, state: Dictionary) -> void:
    var player = game.player
    var at: Vector2 = player.world_position
    _now += step
    _since_hit += step
    # Human-ish: the target is re-picked every `retarget` s, not every frame.
    _retarget -= step
    if _retarget <= 0.0 or _target.is_empty() or int(_target.get("hp", 0)) <= 0:
        _retarget = float(profile["retarget"]) if human else 0.0
        _target = {}
        for foe in state.get("enemies", []):
            if int(foe.get("hp", 0)) > 0 and float(foe.get("dormant", 0.0)) <= 0.0:
                if _target.is_empty() or at.distance_to(foe["pos"]) < at.distance_to(_target["pos"]):
                    _target = foe
    var nearest: Vector2 = Vector2(_target["pos"]) if not _target.is_empty() else Vector2.INF
    # A wind-up within reach: step sideways and hold fire (what a player does
    # instead of trading hits).
    var threat := Vector2.INF
    for foe in state.get("enemies", []):
        if int(foe.get("hp", 0)) > 0 and String(foe.get("state", "")) == "winding_up" \
                and at.distance_to(foe["pos"]) < 90.0 and not foe.has("boss_state"):
            threat = foe["pos"]
    if OS.get_environment("PACE_POISON") != "":
        var stacks: int = int(rs.statuses.get("poisoned", {}).get("stacks", 0))
        if stacks > _dbg_stacks:
            var near: Array = []
            for foe in state.get("enemies", []):
                if int(foe.get("hp", 0)) > 0:
                    near.append("%s %s %.0f" % [foe["definition"], foe.get("state", ""), at.distance_to(foe["pos"])])
            var pd := INF
            for patch in state.get("patches", []):
                for cell in patch.get("cells", []):
                    pd = minf(pd, at.distance_to(Contents.cell_center(cell)))
            var hz: Array = []
            for entry in game.combat.hazards:
                hz.append("%s %.0f" % [entry.get("source", ""), at.distance_to(entry["pos"])])
            print("   +poison %d at %.2f: foes %s patch %.0f hz %s" % [stacks, _now, near, pd, hz])
        _dbg_stacks = stacks
    rs.regen_stamina(step)
    player.tick_timers(step)
    var axis := Vector2.ZERO
    # passive: shoot in short bursts only (0.8 s of every 2.4 s).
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
        var aim_error: float = float(profile["aim_error"])
        var jitter: float = deg_to_rad(_rng.randf_range(-aim_error, aim_error)) if human else 0.0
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
    elif nearest == Vector2.INF:
        axis = (Vector2(272, 144) - at).normalized() if at.distance_to(Vector2(272, 144)) > 24.0 else Vector2.ZERO
    if human:
        var away: Vector2 = _avoid(at, state) * float(profile["avoid"])
        if away != Vector2.ZERO:
            # Far from the boss (out of its shots' reach) the approach weighs
            # more, or tracking hazards can pin the bot in a corner for good.
            var far: bool = nearest != Vector2.INF and at.distance_to(nearest) > 190.0
            var pull: float = 0.9 if far else 0.25
            if _since_hit >= FRUSTRATED:
                pull = 2.0
            axis = (away + axis * pull).normalized()
    if dodging:
        _plan_dodge(at, state)
    var can_act: bool = game.items.player_can_act()
    if can_act and dodging and _dodge_at >= 0.0 and _now >= _dodge_at:
        _dodge_at = -1.0
        var roll: Vector2 = _dodge_direction(at, state)
        if roll != Vector2.ZERO and game.try_dodge(roll):
            _rolls += 1
    var change: Vector2 = player.step_dash(step) if player.is_dodging() \
        else player.step_move(axis * game.items.move_speed() * game.combat.player_move_multiplier(), step)
    player.move(change, game.combat.blocked())
    if can_act and player.try_fire(game.items.cooldown("ranged")):
        game.combat.player_fire()
    if can_act and player.try_melee(game.items.cooldown("melee"), String(game.items.profile("melee").get("pattern", "melee"))):
        game.combat.player_melee()
    game.combat.update_projectiles(step)
    game.combat.update_enemies(step)
    game.waves.update(step)
    game.combat.update_hazards(step)
    game.props.update(step)
    game.items.update(step)
    if perks != "" or full_run:
        game.builds.update(step)
        if not floors and not full_run:
            game.show_director.update(step)
    game.services.update(step)
    game.door_lock.update(step)
    # --run: drink the consumable when low (a heal, most of the time).
    if full_run and rs.hp * 3 < rs.max_hp and can_act:
        game.items.use_consumable()


# --- PR 8: the dodge roll -------------------------------------------------------

## Notices a threat (with the profile's skill) and schedules a roll for it.
## A roll already planned moves earlier when a sooner threat shows up.
func _plan_dodge(at: Vector2, state: Dictionary) -> void:
    _blind -= FRAME
    if _blind > 0.0 or game.player.is_dodging():
        return
    var reaction: float = float(profile["reaction"])
    var danger: Dictionary = _danger(at, reaction + 0.25, state)
    var t: float = float(danger["t"])
    if t == INF:
        return
    # Roll just before the impact (the i-frames cover it), never sooner than
    # the reaction time allows.
    _last_plan = "%s t=%.2f at %.2f" % [danger["what"], t, _now]
    var when: float = _now + maxf(reaction, t - LEAD) + _rng.randfn(0.0, float(profile["timing_sd"]))
    if _dodge_at >= 0.0:
        if when < _dodge_at - 0.05:
            _dodge_at = maxf(_now, when)
        return
    if _rng.randf() > float(profile["dodge_skill"]):
        _blind = 0.45
        return
    _dodge_at = maxf(_now, when)


## The roll direction: of the 8 directions and the escape direction, the one
## whose landing spot is open and safest, preferring the escape direction.
func _dodge_direction(at: Vector2, state: Dictionary) -> Vector2:
    var danger: Dictionary = _danger(at, 0.6, state)
    var escape: Vector2 = danger["away"]
    var distance: float = float(game.player.dodge_settings.get("distance", 64.0))
    var blocked: Dictionary = game.combat.blocked()
    var options: Array = [escape] if escape != Vector2.ZERO else []
    for k in 8:
        options.append(Vector2.RIGHT.rotated(TAU * float(k) / 8.0))
    var best := Vector2.ZERO
    var best_score := -INF
    for option in options:
        var dir: Vector2 = option
        var land: Vector2 = at + dir * distance
        if not Contents.can_occupy(land, PLAYER_RADIUS, blocked) \
                or not Contents.can_occupy(at + dir * distance * 0.5, PLAYER_RADIUS, blocked):
            continue
        var safe: float = minf(0.6, float(_danger(land, 0.6, state)["t"]))
        var score: float = safe * 4.0 + (dir.dot(escape) if escape != Vector2.ZERO else 0.0)
        if not _target.is_empty():
            # Keep fighting range: do not roll into the enemy's face.
            score -= 0.6 if land.distance_to(_target["pos"]) < 40.0 else 0.0
        if score > best_score:
            best_score = score
            best = dir
    return best


## What would hit a crawler standing at `pos` within `horizon` s: {t: seconds
## to the first hit (INF when safe), away: the escape direction}.
func _danger(pos: Vector2, horizon: float, state: Dictionary) -> Dictionary:
    var best := INF
    var away := Vector2.ZERO
    var what := ""
    var reach: float = PLAYER_RADIUS + THREAT_SLOP
    for bullet in game.combat.projectiles:
        if String(bullet["owner"]) != "enemy":
            continue
        var v: Vector2 = bullet["velocity"]
        var vv: float = v.length_squared()
        if vv < 1.0:
            continue
        var rel: Vector2 = pos - Vector2(bullet["pos"])
        var along: float = rel.dot(v) / vv
        if along < -0.03 or along > horizon:
            continue
        var miss: Vector2 = rel - v * along
        if miss.length() > reach:
            continue
        var t: float = maxf(0.0, along - sqrt(maxf(0.0, reach * reach - miss.length_squared())) / sqrt(vv))
        if t < best:
            best = t
            what = "bullet"
            var side: Vector2 = v.normalized().orthogonal()
            away = side * (1.0 if side.dot(miss) >= 0.0 else -1.0)
    for entry in game.combat.hazards:
        var left: float = float(entry.get("telegraph_remaining", 0.0))
        if left <= 0.0 or left > horizon or (int(entry.get("damage", 0)) <= 0 and String(entry.get("status", "")) == ""):
            continue
        if Vector2(entry["pos"]).distance_to(pos) <= float(entry.get("radius", 10.0)) + reach and left < best:
            best = left
            what = "hazard"
            away = (pos - Vector2(entry["pos"])).normalized()
    for foe in state.get("enemies", []):
        if int(foe.get("hp", 0)) <= 0 or float(foe.get("dormant", 0.0)) > 0.0:
            continue
        var found: Dictionary = _boss_danger(foe, pos, horizon) if foe.has("boss_state") \
            else _foe_danger(foe, pos, horizon)
        if float(found["t"]) < best:
            best = float(found["t"])
            what = "foe"
            away = found["away"]
    if game.combat.bosses != null:
        for wave in game.combat.bosses.shockwaves:
            if float(wave.get("delay", 0.0)) > 0.0 or bool(wave.get("hit", false)):
                continue
            var offset: Vector2 = pos - Vector2(wave["center"])
            var band: float = float(wave["thickness"]) * 0.5 + PLAYER_RADIUS + 2.0
            var ahead: float = offset.length() - float(wave["radius"])
            if ahead < -band or BossBrain.in_gap(wave, offset.angle()):
                continue
            var t: float = maxf(0.0, (ahead - band) / maxf(1.0, float(wave["speed"])))
            if t <= horizon and t < best:
                best = t
                what = "ring"
                # Through the ring (i-frames) beats outrunning it.
                away = -offset.normalized()
    return {"t": best, "away": away, "what": what}


## A normal enemy's wind-up or dash that would land on `pos`.
func _foe_danger(foe: Dictionary, pos: Vector2, horizon: float) -> Dictionary:
    var none := {"t": INF, "away": Vector2.ZERO}
    var fstate: String = String(foe.get("state", ""))
    if fstate != "winding_up" and fstate != "dashing":
        return none
    var attack: Dictionary = Enemies.attack_by_id(game.combat.definition_of(foe), String(foe.get("attack", "")))
    if attack.is_empty():
        return none
    var here: Vector2 = foe["pos"]
    var left: float = 0.0 if fstate == "dashing" else float(foe["state_length"]) - float(foe["state_time"])
    if left > horizon:
        return none
    match String(attack.get("type", "")):
        "melee":
            if Enemies.melee_hits(foe, attack, pos, PLAYER_RADIUS + 4.0):
                return {"t": left, "away": (pos - here).normalized()}
        "area":
            var center: Vector2 = foe.get("target_point", here)
            if center.distance_to(pos) <= float(attack.get("aoe_radius", 24)) + PLAYER_RADIUS + 4.0:
                return {"t": left, "away": (pos - center).normalized()}
        "dash":
            var aim: Vector2 = foe.get("aim", Vector2.RIGHT)
            var length: float = float(foe.get("dash_left", attack.get("dash_distance", 64))) \
                if fstate == "dashing" else float(attack.get("dash_distance", 64))
            var end: Vector2 = here + aim * length
            var closest: Vector2 = Geometry2D.get_closest_point_to_segment(pos, here, end)
            if closest.distance_to(pos) <= float(foe.get("radius", 8.0)) + PLAYER_RADIUS + 4.0:
                var t: float = left + here.distance_to(closest) / maxf(1.0, float(attack.get("dash_speed", 200)))
                if t <= horizon:
                    var side: Vector2 = aim.orthogonal()
                    return {"t": t, "away": side * (1.0 if side.dot(pos - closest) >= 0.0 else -1.0)}
    return none


## A boss's telegraphed swipe, slam or charge, a running charge or a beam that
## would land on `pos`.
func _boss_danger(foe: Dictionary, pos: Vector2, horizon: float) -> Dictionary:
    var st: Dictionary = foe["boss_state"]
    var best := INF
    var away := Vector2.ZERO
    var here: Vector2 = foe["pos"]
    var radius: float = float(foe.get("radius", 12.0))
    var mode: String = String(st.get("mode", ""))
    var base: float = INF
    if mode == "telegraph":
        base = float(st["length"]) - float(st["t"])
    elif mode == "active":
        base = -float(st["t"])
    for segment in st.get("beams", []):
        var closest: Vector2 = Geometry2D.get_closest_point_to_segment(pos, segment["from"], segment["to"])
        if closest.distance_to(pos) <= float(segment.get("width", 8.0)) * 0.5 + PLAYER_RADIUS + 6.0:
            best = 0.0
            var line: Vector2 = (Vector2(segment["to"]) - Vector2(segment["from"])).normalized()
            away = line.orthogonal() * (1.0 if line.orthogonal().dot(pos - closest) >= 0.0 else -1.0)
    for plan in st.get("plans", []):
        if String(plan.get("type", "")) != "charge" or String(plan.get("status", "")) != "running":
            continue
        var path: Array = plan.get("path", [])
        var from: Vector2 = here
        var travelled := 0.0
        for k in range(int(plan.get("segment", 0)) + 1, path.size()):
            var to: Vector2 = path[k]
            var closest: Vector2 = Geometry2D.get_closest_point_to_segment(pos, from, to)
            if closest.distance_to(pos) <= radius + PLAYER_RADIUS + 6.0:
                var t: float = (travelled + from.distance_to(closest)) / 320.0
                if t <= horizon and t < best:
                    best = t
                    var side: Vector2 = (to - from).normalized().orthogonal()
                    away = side * (1.0 if side.dot(pos - closest) >= 0.0 else -1.0)
                break
            travelled += from.distance_to(to)
            from = to
    if base == INF:
        return {"t": best, "away": away}
    for shape in st.get("telegraphs", []):
        if String(shape.get("status", "pending")) != "pending" or str(shape.get("at", 0.0)) == "after":
            continue
        var t: float = base + float(shape.get("at", 0.0))
        if t < 0.0 or t > horizon or t >= best:
            continue
        match String(shape.get("kind", "")):
            "swipe":
                var spec := {"reach": float(shape.get("reach", 34.0)) + 4.0, "arc": float(shape.get("arc", 120.0))}
                if BossBrain.swipe_hits(here, shape.get("aim", Vector2.RIGHT), spec, pos):
                    best = t
                    away = (pos - here).normalized()
            "slam":
                var center: Vector2 = shape.get("center", here)
                var slam_radius: float = float(shape.get("radius", 40.0))
                var offset: Vector2 = pos - center
                if offset.length() <= slam_radius + PLAYER_RADIUS + 4.0:
                    best = t
                    away = offset.normalized()
                elif shape.has("gap_center"):
                    # The first shockwave leaves the slam at 0.6 x its radius.
                    var gap_wave := {"gap_center": shape["gap_center"], "gap": shape.get("gap", 1.0)}
                    if not BossBrain.in_gap(gap_wave, offset.angle()):
                        var arrive: float = t + maxf(0.0, offset.length() - slam_radius * 0.6
                            - PLAYER_RADIUS - 7.0) / 125.0
                        if arrive <= horizon and arrive < best:
                            best = arrive
                            away = -offset.normalized()
            "charge":
                var path: Array = shape.get("path", [])
                var travelled := 0.0
                for k in range(path.size() - 1):
                    var closest: Vector2 = Geometry2D.get_closest_point_to_segment(pos, path[k], path[k + 1])
                    if closest.distance_to(pos) <= float(shape.get("width", 24.0)) * 0.5 + PLAYER_RADIUS + 4.0:
                        var arrive: float = t + (travelled + Vector2(path[k]).distance_to(closest)) / 320.0
                        if arrive <= horizon and arrive < best:
                            best = arrive
                            var side: Vector2 = (Vector2(path[k + 1]) - Vector2(path[k])).normalized().orthogonal()
                            away = side * (1.0 if side.dot(pos - closest) >= 0.0 else -1.0)
                        break
                    travelled += Vector2(path[k]).distance_to(path[k + 1])
    return {"t": best, "away": away}


## PR 7: where a competent player steps to stay out of the boss's attacks
## (ZERO when nothing threatens): out of hazard circles and telegraphed
## swipes / slams / charge lanes, sideways off bullets closing in, toward the
## gap of a shockwave ring about to reach it, off a beam's line.
func _avoid(at: Vector2, state: Dictionary) -> Vector2:
    var push := Vector2.ZERO
    for entry in game.combat.hazards:
        var center: Vector2 = entry["pos"]
        var reach: float = float(entry.get("radius", 10.0)) + 9.0
        if at.distance_to(center) < reach and (int(entry.get("damage", 0)) > 0 \
                or (String(entry.get("status", "")) != "" and _since_hit < FRUSTRATED)):
            push += (at - center).normalized() * (1.5 if at.distance_to(center) > 0.5 else 0.0) \
                + (Vector2.RIGHT if at.distance_to(center) <= 0.5 else Vector2.ZERO)
    # Biome floor patches (spore clouds, puddles) are visible: stay off them.
    for patch in state.get("patches", []):
        if not bool(patch.get("armed", true)) or _since_hit >= FRUSTRATED:
            continue
        for cell in patch.get("cells", []):
            var middle: Vector2 = Contents.cell_center(cell)
            if at.distance_to(middle) < 18.0:
                push += (at - middle).normalized() * 1.2
    for bullet in game.combat.projectiles:
        if String(bullet["owner"]) != "enemy":
            continue
        var offset: Vector2 = at - Vector2(bullet["pos"])
        var velocity: Vector2 = bullet["velocity"]
        if offset.length() > 48.0 or velocity.dot(offset) <= 0.0:
            continue
        var side: Vector2 = velocity.normalized().orthogonal()
        push += side * signf(side.dot(offset) + 0.001) * 1.2
    if game.combat.bosses == null:
        return push
    for wave in game.combat.bosses.shockwaves:
        if float(wave.get("delay", 0.0)) > 0.0:
            continue
        var offset: Vector2 = at - Vector2(wave["center"])
        var ahead: float = offset.length() - float(wave["radius"])
        if ahead < -4.0 or ahead > 40.0:
            continue
        var gap_point: Vector2 = Vector2(wave["center"]) + Vector2.RIGHT.rotated(float(wave["gap_center"])) \
            * offset.length()
        push += (gap_point - at).normalized() * 2.0
    for foe in state.get("enemies", []):
        if not foe.has("boss_state") or int(foe.get("hp", 0)) <= 0:
            continue
        var st: Dictionary = foe["boss_state"]
        for segment in st.get("beams", []):
            var closest: Vector2 = Geometry2D.get_closest_point_to_segment(at, segment["from"], segment["to"])
            if closest.distance_to(at) < 30.0:
                push += (at - closest).normalized() * 1.5
        for shape in st.get("telegraphs", []):
            match String(shape.get("kind", "")):
                "swipe", "slam":
                    var center: Vector2 = shape.get("center", foe["pos"])
                    var reach: float = float(shape.get("radius", shape.get("reach", 36.0))) + 12.0
                    if at.distance_to(center) < reach:
                        push += (at - center).normalized() * 2.0
                "charge":
                    var path: Array = shape.get("path", [])
                    for k in range(path.size() - 1):
                        var closest: Vector2 = Geometry2D.get_closest_point_to_segment(at, path[k], path[k + 1])
                        if closest.distance_to(at) < float(shape.get("width", 24.0)) * 0.5 + 10.0:
                            push += (at - closest).normalized() * 2.0 if closest.distance_to(at) > 0.5 \
                                else (Vector2(path[k + 1]) - Vector2(path[k])).normalized().orthogonal() * 2.0
    return push


# --- PR 8: full runs --------------------------------------------------------------

## Full runs (--run): floors 1-6 for each seed, see the class comment.
func _run_full() -> void:
    rs.ensure_config()
    var picker: String = "random" if perks == "random" else "greedy"
    print("full run: %d seeds, %s bot%s, %s perks, up to %d side rooms per floor" % [seeds, profile_name,
        "" if dodging else ", no dodge", picker, explore])
    cap = 150.0
    var runs: Array = []
    for seed_value in range(first, first + seeds):
        var run_seed: int = seed_value * 977
        game.start_run(run_seed)
        # The bot's own dice restart per seed, so one seed replays alone
        # (--seeds 1 --first K) exactly as it played in a batch.
        _rng.seed = run_seed
        _dodge_at = -1.0
        _blind = 0.0
        _since_hit = 0.0
        _retarget = 0.0
        _target = {}
        _burst = 0.0
        _seen_pace.clear()
        var record := {"seed": run_seed, "outcome": "running", "death_depth": 0, "death_room": "",
            "floors": []}
        var floor_start := _now
        while true:
            var floor_record: Dictionary = _play_floor()
            floor_record["time"] = _now - floor_start
            record["floors"].append(floor_record)
            if OS.get_environment("PACE_DEBUG") != "":
                print("  seed %d floor %d: %s" % [run_seed, rs.depth, floor_record])
            if String(floor_record["result"]) != "exit":
                record["outcome"] = String(floor_record["result"])
                record["death_depth"] = rs.depth
                record["death_room"] = String(floor_record.get("room", ""))
                break
            if rs.outcome == "victory":
                record["outcome"] = "victory"
                break
            if game.state != game.State.INTERMISSION:
                record["outcome"] = "stuck"
                record["death_depth"] = rs.depth
                break
            game.descend()
            floor_start = _now
        record["level"] = rs.level
        record["synergies"] = Array(rs.build.get("synergies", [])).duplicate()
        runs.append(record)
        print("seed %d: %s on floor %d%s, level %d, synergies %s" % [run_seed, record["outcome"], rs.depth,
            (" (" + String(record["death_room"]) + ")") if String(record["death_room"]) != "" else "",
            rs.level, str(record["synergies"])])
    _report_runs(runs)


## Plays the current floor: optional side rooms while the clock allows, the
## guild rest when hurt, then the boss and the exit. Returns the floor record.
func _play_floor() -> Dictionary:
    var depth: int = rs.depth
    var record := {"depth": depth, "start": rs.clock, "side_rooms": 0, "hp_boss_in": -1.0,
        "hp_boss_out": -1.0, "boss_time": 0.0, "level_boss": 0, "result": "exit", "room": "", "rolls": 0}
    var rolls_before: int = _rolls
    var boss_id: int = int(rs.floor["boss_id"])
    var exit_id: int = int(rs.floor["exit_id"])
    var guild_id: int = int(rs.floor.get("guild_id", -1))
    var rested := false
    _collect(rs.current_room())
    while true:
        var target := -1
        if not rs.boss_defeated:
            if not rested and guild_id >= 0 and rs.hp * 10 < rs.max_hp * 7 and _affordable(guild_id, 0.0):
                target = guild_id
            elif int(record["side_rooms"]) < explore:
                target = _side_room()
            if target < 0:
                target = boss_id
        else:
            target = exit_id
        var path: Array = _path_to(target)
        if path.is_empty():
            record["result"] = "stuck"
            break
        var outcome := ""
        for next_id in path:
            var kind_next: String = String(rs.floor["rooms"][int(next_id)]["kind"])
            var fresh: bool = not rs.visited.has(int(next_id))
            if kind_next == "boss" and not rs.boss_defeated:
                record["hp_boss_in"] = float(rs.hp) / float(rs.max_hp)
                record["level_boss"] = rs.level
            var started: float = _now
            outcome = _step_to(int(next_id), false)
            if kind_next == "boss" and record["boss_time"] == 0.0:
                record["boss_time"] = _now - started
                record["hp_boss_out"] = float(rs.hp) / float(rs.max_hp)
            if outcome != "":
                record["room"] = kind_next
                break
            if fresh and int(next_id) == target and ["normal", "elite", "challenge"].has(kind_next):
                record["side_rooms"] = int(record["side_rooms"]) + 1
        if target == guild_id and outcome == "":
            rested = true
            for entry in rs.current_room().get("interactables", []):
                if String(entry.get("kind", "")) == "rest" and not bool(entry.get("used", false)):
                    game.services.rest(entry)
        if outcome == "exit":
            break
        if outcome != "":
            record["result"] = outcome
            break
    var last: Dictionary = rs.floor_history[-1] if not rs.floor_history.is_empty() \
        and int(rs.floor_history[-1].get("depth", 0)) == depth else rs.floor_stats()
    record["clock_left"] = float(last.get("clock_left", rs.clock)) if String(record["result"]) == "exit" else 0.0
    record["graces"] = int(last.get("grace_triggered", 0))
    record["peak_tier"] = int(last.get("show", {}).get("peak_tier", 0))
    record["earned"] = float(last.get("time_earned", 0.0))
    record["capped"] = float(last.get("time_capped", 0.0))
    var by_reason := {}
    for entry in rs.clock_ledger:
        if float(entry.get("amount", 0.0)) > 0.0:
            var why: String = String(entry.get("reason", "")).split(":")[0]
            by_reason[why] = snappedf(float(by_reason.get(why, 0.0)) + float(entry["amount"]), 0.1)
    record["earned_by"] = by_reason
    record["hp_exit"] = float(rs.hp) / float(rs.max_hp)
    record["level"] = rs.level
    record["rolls"] = _rolls - rolls_before
    return record


## Nearest unvisited optional combat room the clock can afford, or -1.
func _side_room() -> int:
    var best := -1
    var best_hops := 999
    for room in rs.floor["rooms"]:
        var id: int = int(room["id"])
        if rs.visited.has(id) or not ["normal", "elite", "challenge"].has(String(room["kind"])):
            continue
        if rs.floor["mandatory_route"].has(id):
            continue
        var hops: int = _path_to(id).size()
        if hops > 0 and hops < best_hops and _affordable(id, _pace(String(room["kind"]))):
            best = id
            best_hops = hops
    return best


## True when going to `id` (and fighting there for `cost` s) still leaves the
## time the rest of the route needs plus a margin.
func _affordable(id: int, cost: float) -> bool:
    var transit: float = float(load("res://scripts/collapse_policy.gd").clock_config(
        rs.config.get("collapse", {})).get("transit_seconds", 4.0))
    var there: Array = _path_to(id)
    var spend: float = cost + transit * float(there.size())
    var clears := 1
    for step_id in there.slice(0, there.size() - 1):
        if not rs.visited.has(int(step_id)):
            spend += _pace(String(rs.floor["rooms"][int(step_id)]["kind"]))
            clears += 1
    # From there to the boss: the unvisited rooms on the way and the boss.
    var route: Array = rs.floor["mandatory_route"]
    var reserve: float = 0.0
    for step_id in route:
        if not rs.visited.has(int(step_id)) and int(step_id) != id:
            reserve += transit + _pace(String(rs.floor["rooms"][int(step_id)]["kind"]))
            if ["normal", "elite", "challenge"].has(String(rs.floor["rooms"][int(step_id)]["kind"])):
                clears += 1
    # A player learns that clears buy time back: about 6 s a room, up to the
    # floor's earned-time cap (PR 8).
    var cap_left: float = rs.earned_cap_left() if rs.has_method("earned_cap_left") else INF
    var gains: float = minf(cap_left, 6.0 * float(clears))
    return rs.clock - spend - reserve + gains > 20.0


## Expected fight length of a room kind for the explore budget: the bot's own
## mean so far this run (what a player learns), else a rough default.
func _pace(room_kind: String) -> float:
    var seen: Array = _seen_pace.get(room_kind, [])
    if seen.size() >= 2:
        return _mean_of(seen) * 1.2
    match room_kind:
        "normal":
            return 20.0 + 3.0 * float(rs.depth)
        "elite", "challenge":
            return 32.0 + 4.0 * float(rs.depth)
        "boss":
            return 60.0
    return 0.0


## Shortest door path (room ids, the current room excluded) to `target`.
func _path_to(target: int) -> Array:
    var start: int = rs.current_room_id
    if start == target:
        return []
    var previous := {start: -1}
    var queue: Array = [start]
    while not queue.is_empty():
        var id: int = queue.pop_front()
        if id == target:
            break
        var room: Dictionary = rs.floor["rooms"][id]
        for side in room["neighbors"]:
            var next: int = int(room["neighbors"][side])
            if previous.has(next):
                continue
            var next_kind: String = String(rs.floor["rooms"][next]["kind"])
            # The exit only as the target; the boss only once it is the target or dead.
            if next_kind == "exit" and next != target:
                continue
            if next_kind == "boss" and next != target and not rs.boss_defeated:
                continue
            if next_kind == "secret":
                continue
            previous[next] = id
            queue.append(next)
    if not previous.has(target):
        return []
    var path: Array = []
    var at: int = target
    while at != start:
        path.push_front(at)
        at = int(previous[at])
    return path


## Walks to the room's contact pickups (health orbs, credits, perks, crates)
## with the clock running, up to 6 s; HP orbs first when hurt.
func _collect(state: Dictionary) -> void:
    var Pickups = load("res://scripts/pickups.gd")
    var Inventory = load("res://scripts/inventory.gd")
    var spent := 0.0
    while spent < 6.0 and rs.outcome == "running" and game.state == game.State.RUNNING:
        var goal := Vector2.INF
        for entry in Pickups.current():
            var id: String = String(entry["id"])
            if id == Pickups.LOOT_BOX or Inventory.needs_interact(id) or String(entry.get("choice_group", "")) != "":
                continue
            if id == Pickups.HEALTH_ORB and rs.hp >= rs.max_hp:
                continue
            var spot: Vector2 = entry["pos"]
            if goal == Vector2.INF or game.player.world_position.distance_to(spot) \
                    < game.player.world_position.distance_to(goal):
                goal = spot
        if goal == Vector2.INF:
            break
        var blocked: Dictionary = game.combat.blocked()
        var at: Vector2 = game.player.world_position
        var axis: Vector2 = (goal - at).normalized()
        if not _clear_line(at, goal, blocked):
            var path: Array = Contents.find_path(blocked, Contents.cell_of(at), Contents.cell_of(goal))
            if path.size() > 1:
                axis = (Contents.cell_center(path[1]) - at).normalized()
        game.player.tick_timers(FRAME)
        game.player.move(game.player.step_move(axis * game.items.move_speed(), FRAME), blocked)
        game.items.update(FRAME)
        game.show_director.update(FRAME)
        game.clock.update(FRAME)
        game.combat.update_hazards(FRAME)
        rs.regen_stamina(FRAME)
        _handle_modals()
        spent += FRAME
        _now += FRAME


## --run: answers the level-up pick (greedy or random) when it opens.
func _handle_modals() -> void:
    if game.state != game.State.LEVEL_UP:
        return
    var guard := 0
    while rs.pending_perk_picks > 0 and game.state == game.State.LEVEL_UP and guard < 20:
        guard += 1
        var offer: Array = game.current_perk_offer()
        var index: int = _rng.randi_range(0, offer.size() - 1) if perks == "random" else _greedy(offer)
        var before: int = rs.pending_perk_picks
        game._on_perk_picked(index)
        if rs.pending_perk_picks == before:
            game._on_perk_picked(0)
            if rs.pending_perk_picks == before:
                rs.pending_perk_picks -= 1
    if game.state == game.State.LEVEL_UP:
        game.character_menu.close_menu()
        game._change_state(game.State.RUNNING)
    game.items.recompute()


func _report_runs(runs: Array) -> void:
    var wins := 0
    var deaths: Dictionary = {}
    var outcomes: Dictionary = {}
    for run in runs:
        outcomes[String(run["outcome"])] = int(outcomes.get(String(run["outcome"]), 0)) + 1
        if String(run["outcome"]) == "victory":
            wins += 1
        elif int(run["death_depth"]) > 0:
            deaths[int(run["death_depth"])] = int(deaths.get(int(run["death_depth"]), 0)) + 1
    var death_text: PackedStringArray = []
    for d in range(1, 7):
        death_text.append("%d:%d" % [d, int(deaths.get(d, 0))])
    print("cleared %d/%d (%.0f%%); outcomes %s; losses by floor %s" % [wins, runs.size(),
        100.0 * float(wins) / float(runs.size()), str(outcomes), " ".join(death_text)])
    var table: Array = []
    for d in range(1, 7):
        var rows: Array = []
        for run in runs:
            for floor_record in run["floors"]:
                if int(floor_record["depth"]) == d:
                    rows.append(floor_record)
        if rows.is_empty():
            continue
        var exits: Array = rows.filter(func(r): return String(r["result"]) == "exit")
        var bosses: Array = rows.filter(func(r): return float(r["hp_boss_in"]) >= 0.0)
        var killed: Array = bosses.filter(func(r): return float(r["hp_boss_out"]) > 0.0 \
            and (String(r["result"]) == "exit" or String(r["room"]) != "boss"))
        var line := {"depth": d, "reached": rows.size(), "cleared": exits.size(),
            "start": float(rows[0]["start"]),
            "floor_time": _mean(exits, "time"),
            "clock_left": _mean(exits, "clock_left"),
            "clock_left_min": _min(exits, "clock_left"),
            "graces": rows.filter(func(r): return int(r["graces"]) > 0).size(),
            "hp_boss_in": _mean(bosses, "hp_boss_in"),
            "hp_boss_out": _mean(killed, "hp_boss_out"),
            "boss_time": _mean(killed, "boss_time"),
            "level_boss": _mean(bosses, "level_boss"),
            "peak_tier": _mean(rows, "peak_tier"),
            "side_rooms": _mean(rows, "side_rooms"),
            "rolls": _mean(rows, "rolls")}
        table.append(line)
        print("depth %d: reached %d, cleared %d, floor %.0f s, start %.0f s, clock left %.0f s (%.0f%%, min %.0f), graces %d, HP at boss %.0f%% -> %.0f%%, boss %.0f s, level %.1f, peak tier %.1f, side rooms %.1f, rolls %.0f" % [
            d, line["reached"], line["cleared"], line["floor_time"], line["start"], line["clock_left"],
            100.0 * float(line["clock_left"]) / maxf(1.0, float(line["start"])), line["clock_left_min"],
            line["graces"], 100.0 * float(line["hp_boss_in"]), 100.0 * float(line["hp_boss_out"]),
            line["boss_time"], line["level_boss"], line["peak_tier"], line["side_rooms"], line["rolls"]])
    _write_json({"mode": "run", "profile": profile_name, "dodge": dodging, "perks": perks, "seeds": seeds,
        "explore": explore, "cleared": wins, "outcomes": outcomes, "losses_by_floor": deaths,
        "depths": table, "runs": runs})


static func _mean_of(values: Array) -> float:
    var total := 0.0
    for value in values:
        total += float(value)
    return total / float(maxi(1, values.size()))


static func _mean(rows: Array, key: String) -> float:
    if rows.is_empty():
        return 0.0
    var total := 0.0
    for row in rows:
        total += float(row[key])
    return total / float(rows.size())


static func _min(rows: Array, key: String) -> float:
    var lowest := INF
    for row in rows:
        lowest = minf(lowest, float(row[key]))
    return 0.0 if lowest == INF else lowest


func _write_json(data: Dictionary) -> void:
    if json_path == "":
        return
    var file := FileAccess.open(json_path, FileAccess.WRITE)
    if file != null:
        file.store_string(JSON.stringify(data, "  "))


## --perks: levels the crawler to LEVEL_AT_DEPTH[depth - 1] through the real
## level-up flow and picks every card (see the class comment).
func _build_up(depth: int) -> void:
    if perks == "":
        return
    var table: Array = BOSS_LEVEL_AT_DEPTH if kind == "boss" else LEVEL_AT_DEPTH
    var target: int = int(table[clampi(depth - 1, 0, table.size() - 1)])
    var RPG = load("res://scripts/rpg_rules.gd")
    if target > rs.level:
        rs.award_xp(maxi(0, int(RPG.XP_THRESHOLDS[target - 1]) - rs.xp))
    var guard := 0
    while rs.pending_perk_picks > 0 and guard < 20:
        guard += 1
        var offer: Array = game.current_perk_offer()
        var index: int = _stats_only(offer)
        if perks == "greedy":
            index = _greedy(offer)
        elif perks == "random":
            index = _rng.randi_range(0, offer.size() - 1)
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
