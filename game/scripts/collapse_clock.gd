extends Node
## CollapseClock: the real-time collapse clock and its zero-clock outcome
## (COLLAPSE_SYSTEM.md clock v2, gameplay rework PR 5; D-03, D-04, D-05).
##
## Child of Game (created by Game._ready). Game calls update(step) only while
## RUNNING and outside hit-stop, so pause, level-up, the map, choice dialogs,
## the intermission and every other screen freeze the clock with the world.
##
## - Drain: RunState.clock loses `step x room rate` seconds per frame. The rate
##   comes from the room kind (CollapsePolicy.room_rate): 0 in the start room
##   and the guild hall (shop), 0.5 in a shrine, 1 elsewhere.
## - Time bought back: a room clear (`gains.room_clear` by kind), every wave
##   but a room's last (`gains.wave_clear`) and an opened secret wall
##   (`gains.secret_found`), through RunState.add_time. Ratings add their own
##   seconds on room clears (ShowDirector).
## - Low time: Events.clock_low(threshold) when the drain crosses 30 s / 10 s.
## - Reaching 0 starts grace: 10 s, then 5 s for the second on a floor; a third
##   zero collapses at once (`collapse.grace.*`). The clock does not drain
##   during grace. Any time gained during grace stabilises the floor (the
##   clock restarts from the gain). The grace timer reaching 0 is a hard
##   collapse: Game ends the run "collapsed". The exit resolves first.
## - Per-room clock mode (RunState.clock_mode "per_room", COLLAPSE_SYSTEM §14):
##   update() skips the drain (clock_rate 0) but still runs grace. Game charges
##   each door move through RunState.add_time(-cost, "transition"); a loss that
##   crosses a low threshold fires Events.clock_low here, a loss to 0 starts
##   grace as above. Room rates do not apply.
## The rules themselves are pure functions in collapse_policy.gd.
const Collapse = preload("res://scripts/collapse_policy.gd")
const Hazards = preload("res://scripts/hazards.gd")
const Contents = preload("res://scripts/room_contents.gd")
const Biomes = preload("res://scripts/biomes.gd")

const COLLAPSE_TEXT := "THE FLOOR COLLAPSED! R = repeat, N = new seed"

var game
## collapse.grace with defaults (CollapsePolicy.grace_config).
var config: Dictionary = Collapse.grace_config({})
## Debris placement RNG, reseeded at each grace start from the floor seed.
var rng := RandomNumberGenerator.new()
## Shake amplitude (px) of the current wave, for the renderer. 0 outside grace.
var shake := 0.0


func setup(game_node) -> void:
    game = game_node
    _connect(Events.clock_changed, _on_clock_changed)
    _connect(Events.player_died, _on_player_died)
    _connect(Events.room_cleared, _on_room_cleared)
    _connect(Events.wave_cleared, _on_wave_cleared)
    _connect(Events.secret_revealed, _on_secret_revealed)


## Called by Game at every floor start (after RunState.reset_for_floor()).
func reset_floor() -> void:
    config = Collapse.grace_config(RunState.config.get("collapse", {}))
    RunState.grace = Collapse.grace_initial()
    shake = 0.0


## The exit was reached: an active grace ends without stabilising.
func resolve_exit() -> void:
    if RunState.grace_active():
        _finish("exit", false)


## Doors stay unlocked during grace (hook for the D-07 door lock, Wave 2D).
func doors_unlocked() -> bool:
    return RunState.grace_active()


## The drain multiplier of the current room (CollapsePolicy.room_rate).
func current_rate() -> float:
    if policy() == null or RunState.floor.is_empty():
        return 1.0
    return policy().room_rate(RunState.current_room_kind())


func policy():
    return game.rules if game != null else null


## True when this run uses the per-room clock mode (fixed at run start).
func per_room() -> bool:
    return RunState.clock_mode == "per_room"


## One RUNNING frame: drains the clock (or advances grace), fires low-time and
## zero-clock events, spawns debris waves.
func update(delta: float) -> void:
    if RunState.outcome != "running":
        return
    if RunState.grace_active():
        _update_grace(delta)
        return
    # Per-room mode: time does not drain; door moves cost it instead.
    if per_room():
        RunState.clock_rate = 0.0
        return
    var rate: float = current_rate()
    RunState.clock_rate = rate
    if rate <= 0.0 or RunState.clock <= 0.0:
        return
    var before: float = RunState.clock
    var after: float = RunState.drain_clock(delta * rate)
    if policy() != null:
        for threshold in policy().crossed_low(before, after):
            Events.clock_low.emit(float(threshold))
    if before > 0.0 and after <= 0.0:
        _on_zero()


func _update_grace(delta: float) -> void:
    var remaining_before: float = float(RunState.grace["remaining"])
    var step: Dictionary = Collapse.grace_advance(RunState.grace, delta, config)
    var wave: Dictionary = step["wave"]
    if not wave.is_empty():
        shake = float(wave.get("shake", 0.0))
    for index in range(int(step["markers"])):
        _spawn_debris(index == 0, {"wave_markers": int(step["markers"]),
            "grace_remaining": remaining_before})
    if bool(step["expired"]):
        shake = 0.0
        Events.grace_ended.emit(false)
        _hard_collapse()


## A one-step change (add_time): a drain that hits 0 starts grace; a gain
## during grace stabilises the floor. In the per-room mode every loss (door
## moves, drain plates) is a step, so the low-time thresholds fire here too.
func _on_clock_changed(before: float, after: float, reason: String) -> void:
    if RunState.outcome != "running":
        return
    if per_room() and after < before and policy() != null and not reason.begins_with("floor "):
        for threshold in policy().crossed_low(before, after):
            Events.clock_low.emit(float(threshold))
    if before > 0.0 and after <= 0.0:
        _on_zero()
    elif after > before and RunState.grace_active():
        _finish("stabilised", true)
        Events.say("Clock stabilised: %s. The ceiling reconsiders." % Collapse.format(after),
            "collapse")


func _on_zero() -> void:
    if RunState.outcome != "running" or RunState.grace_active():
        return
    if Collapse.grace_on_zero(RunState.grace, config) == "collapse":
        _hard_collapse()
        return
    var seconds: float = float(RunState.grace["duration"])
    rng.seed = int(RunState.floor_seed()) * 31 + int(RunState.grace["count"]) * 7349 + 977
    Events.grace_started.emit(seconds)
    Events.say("COLLAPSE IMMINENT: %d seconds. Doors unlocked. Run." % int(seconds), "collapse")


func _finish(outcome: String, stabilised: bool) -> void:
    Collapse.grace_finish(RunState.grace, outcome)
    shake = 0.0
    Events.grace_ended.emit(stabilised)


func _hard_collapse() -> void:
    RunState.grace["outcome"] = "collapse"
    RunState.grace["active"] = false
    if game != null:
        game._end_run("collapsed", COLLAPSE_TEXT, "collapse on floor %d" % RunState.depth)


func _on_player_died(_cause: String) -> void:
    if RunState.grace_active():
        _finish("death", false)


## A cleared combat room buys time back (`gains.room_clear` by kind).
func _on_room_cleared(room_id: int) -> void:
    if policy() == null or RunState.floor.is_empty() or RunState.outcome != "running":
        return
    var kind: String = String(RunState.floor["rooms"][room_id]["kind"])
    var amount: float = policy().clear_seconds(kind)
    if amount > 0.0:
        RunState.add_time(amount, "room_clear")


## Every wave but the room's last buys `gains.wave_clear` seconds (the last is
## paid by the room clear).
func _on_wave_cleared(_room_id: int, wave: int, total: int) -> void:
    if policy() == null or wave >= total or RunState.outcome != "running":
        return
    var amount: float = policy().wave_seconds()
    if amount > 0.0:
        RunState.add_time(amount, "wave_clear")


func _on_secret_revealed(_room_id: int, _secret_id: int) -> void:
    if policy() == null or RunState.outcome != "running":
        return
    var amount: float = policy().secret_seconds()
    if amount > 0.0:
        RunState.add_time(amount, "secret_found")


## One debris marker: the first of a wave lands on the crawler, the rest on
## random walkable cells of the current room.
func _spawn_debris(on_player: bool, extra: Dictionary) -> void:
    if game == null:
        return
    var settings: Dictionary = config.get("debris", {})
    var position: Vector2 = game.player.world_position
    if not on_player:
        var blocked: Dictionary = game.combat.blocked()
        for _attempt in range(40):
            var cell := Vector2i(rng.randi_range(1, Contents.COLUMNS - 2),
                rng.randi_range(1, Contents.ROWS - 2))
            if Contents.is_walkable(cell, blocked):
                position = Contents.cell_center(cell)
                break
    extra.merge({"hits_enemies": bool(settings.get("hits_enemies", true)),
        "color": Color("#d9a066")}, true)
    # Wave 3B: the room's biome recolours and renames the debris (and may add a
    # status); numbers, timing and the "debris" source stay the same.
    var flavour: Dictionary = Biomes.grace_hazard(String(RunState.current_room_biome()))
    var kind: String = String(flavour.get("kind", "debris"))
    flavour.erase("kind")
    extra.merge(flavour, true)
    game.combat.spawn_hazard(Hazards.make(kind, position,
        float(settings.get("radius", 14.0)), float(settings.get("telegraph", 0.8)),
        int(settings.get("damage", 2)), float(settings.get("duration", 0.15)),
        "hazard:debris", extra))


func _connect(event: Signal, handler: Callable) -> void:
    if not event.is_connected(handler):
        event.connect(handler)
