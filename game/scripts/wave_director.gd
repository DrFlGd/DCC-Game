extends Node
## WaveDirector: runs the spawn waves of the current room (gameplay rework PR 4,
## ENCOUNTER_RULES §3.1). Child of Game (created in Game._ready); Game calls
## update() every simulated RUNNING frame after the enemies' turn.
##
## The room's waves are generated with the room (Enemies.generate_waves, Game
## _load_room); the room state keys are described in waves.gd. Each frame:
##   1. spawn telegraphs (`incoming`) count down; a finished one lands: the
##      enemy joins `enemies` at its picked spot with a short dormancy;
##   2. when Waves.should_trigger() says so, the next wave's spawns are picked
##      (Waves.plan_incoming: away from the crawler, never in obstacles) and
##      their telegraphs start: Events.wave_started(room, wave, total);
##   3. Events.wave_cleared(room, wave, total) once every enemy of a wave (and
##      its summons) is dead; Combat emits room_cleared after the last wave.
## A challenge room starts unarmed: its altar calls arm_room(), which sends
## wave 1 in with telegraphs and asks DoorLock to seal the doors.
## Hooks for later PRs: wave_started / wave_cleared (PR 5 ratings), and
## `timers` ({since_wave, since_empty}) for speed-clear scoring.
const Waves = preload("res://scripts/waves.gd")
const Enemies = preload("res://scripts/enemy_system.gd")
const Fx = preload("res://scripts/fx.gd")

## Burst colours when a spawn lands (elites use their tint).
const LAND_COLOR := Color("#ff5a8a")

var game
## encounters.waves from the enemy catalogue.
var config: Dictionary = {}
## Per-room runtime timers, reset on every room entry.
var timers := {"since_wave": 0.0, "since_empty": -1.0}
var room_id := -1


func setup(game_node) -> void:
    game = game_node
    config = Enemies.wave_settings(game.catalogue)
    _connect(Events.room_entered, _on_room_entered)
    _connect(Events.enemy_killed, _on_enemy_killed)


## The current room's state (RunState.current_room()).
func state() -> Dictionary:
    return RunState.current_room()


## "WAVE 2/3" style counter for the HUD ("" when the room has one wave or none).
static func label_for(room_state: Dictionary) -> String:
    var total: int = int(room_state.get("wave_total", 0))
    var wave: int = int(room_state.get("wave", 0))
    if total <= 1 or wave <= 0 or not Waves.armed(room_state):
        return ""
    return "WAVE %d/%d" % [mini(wave, total), total]


## Per-frame step (RUNNING only): telegraphs, triggers and wave clears.
func update(delta: float) -> void:
    var room: Dictionary = state()
    if room.is_empty() or not Waves.armed(room):
        return
    _tick_incoming(room, delta)
    timers["since_wave"] = float(timers["since_wave"]) + delta
    if int(Waves.live(room)["alive"]) == 0 and Array(room.get("incoming", [])).is_empty():
        timers["since_empty"] = maxf(0.0, float(timers["since_empty"])) + delta
    else:
        timers["since_empty"] = -1.0
    if Waves.should_trigger(room, timers, config):
        start_next_wave()
    _report_clears(room)


## Sends the next pending wave in (telegraphs start now). Returns false when
## no wave is left. Tests and the challenge altar call it directly.
func start_next_wave() -> bool:
    var room: Dictionary = state()
    var pending: Array = room.get("waves", [])
    if pending.is_empty():
        return false
    var wave: Array = pending.pop_front()
    var entries: Array = Waves.plan_incoming(wave, game.player.world_position,
        room.get("enemies", []), room.get("blocked", {}), config)
    if not room.has("incoming"):
        room["incoming"] = []
    room["incoming"].append_array(entries)
    room["wave"] = int(room.get("wave", 0)) + 1
    room["wave_threat"] = Waves.threat_of(wave)
    timers["since_wave"] = 0.0
    timers["since_empty"] = -1.0
    _announce(room)
    return true


## Challenge altar: arms the room, sends wave 1 in and seals the doors.
func arm_room() -> void:
    var room: Dictionary = state()
    if Waves.armed(room):
        return
    room["armed"] = true
    start_next_wave()
    if game.door_lock != null:
        game.door_lock.rearm()


## Lands every running telegraph at once (tests and captures).
func land_all_now() -> void:
    var room: Dictionary = state()
    for entry in room.get("incoming", []):
        entry["left"] = 0.0
    _tick_incoming(room, 0.0)


func _tick_incoming(room: Dictionary, delta: float) -> void:
    var incoming: Array = room.get("incoming", [])
    if incoming.is_empty():
        return
    var landed := false
    for i in range(incoming.size() - 1, -1, -1):
        var entry: Dictionary = incoming[i]
        entry["left"] = float(entry["left"]) - delta
        if float(entry["left"]) > 0.0:
            continue
        incoming.remove_at(i)
        _land(room, entry)
        landed = true
    if landed and incoming.is_empty():
        timers["since_wave"] = 0.0


## A telegraph finished: the enemy appears where the sigil was, briefly
## dormant (encounters.waves.spawn_dormancy) so it cannot strike on the frame
## it lands.
func _land(room: Dictionary, entry: Dictionary) -> void:
    var foe: Dictionary = entry["foe"]
    var at: Vector2 = entry["pos"]
    foe["pos"] = at
    foe["spawn_pos"] = at
    foe["state"] = "idle"
    foe["state_time"] = 0.0
    foe["waypoints"] = []
    foe["dormant"] = float(config.get("spawn_dormancy", 0.25))
    if not room.has("enemies"):
        room["enemies"] = []
    room["enemies"].append(foe)
    if game.combat != null:
        var tint: String = String(foe.get("tint", ""))
        game.combat.fx.burst(at, Color(tint) if tint != "" else LAND_COLOR, 10,
            String(foe.get("instance_id", "")).hash())
        game.combat.fx.shake(Fx.SHAKE_LIGHT)


func _announce(room: Dictionary) -> void:
    var wave: int = int(room.get("wave", 0))
    if wave <= int(room.get("announced_wave", 0)):
        return
    room["announced_wave"] = wave
    var total: int = int(room.get("wave_total", 0))
    Events.wave_started.emit(RunState.current_room_id, wave, total)
    if wave > 1 and game.hud != null and game.hud.has_method("show_banner"):
        game.hud.show_banner("WAVE %d/%d" % [wave, total] if wave < total else "FINAL WAVE")


func _report_clears(room: Dictionary) -> void:
    var total: int = int(room.get("wave_total", 0))
    for index in Waves.newly_cleared(room):
        if not room.has("cleared_waves"):
            room["cleared_waves"] = {}
        room["cleared_waves"][index] = true
        Events.wave_cleared.emit(RunState.current_room_id, index + 1, total)


func _on_room_entered(id: int, _kind: String, _entry: Dictionary, _first: bool) -> void:
    room_id = id
    timers = {"since_wave": 0.0, "since_empty": -1.0}
    var room: Dictionary = state()
    if not Waves.armed(room):
        return
    # Spawns that were mid-telegraph when the crawler left re-pick their spot
    # for the crawler's new position and restart their telegraph.
    var incoming: Array = room.get("incoming", [])
    if not incoming.is_empty():
        var foes: Array = []
        for entry in incoming:
            foes.append(entry["foe"])
        room["incoming"] = Waves.plan_incoming(foes, game.player.world_position,
            room.get("enemies", []), room.get("blocked", {}), config)
    if int(room.get("wave_total", 0)) > 0 and Waves.hostiles_remaining(room):
        _announce(room)


## enemy_killed arrives after Combat removed the enemy and before it checks
## for the room clear, so wave_cleared always precedes room_cleared.
func _on_enemy_killed(_definition_id: String, _xp: int, _position: Vector2) -> void:
    var room: Dictionary = state()
    if room.is_empty() or int(room.get("wave_total", 0)) <= 0:
        return
    _report_clears(room)


func _connect(event: Signal, handler: Callable) -> void:
    if not event.is_connected(handler):
        event.connect(handler)
