extends RefCounted
## Wave rules on a room state (gameplay rework PR 4, ENCOUNTER_RULES §3.1).
##
## A combat room's encounter is generated as waves (Enemies.generate_waves).
## The room state (RunState.room_states[id]) keeps:
##   enemies     the live enemies (wave 1 is present on entry in normal, elite
##               and boss rooms)
##   waves       the waves still to come: [Array of enemy dictionaries]
##   incoming    enemies whose spawn telegraph is running: {foe, pos, left,
##               total}. They are not in `enemies`, so nothing can hit them and
##               they cannot act: harmless and invulnerable by construction.
##   wave        waves started so far (1-based; 0 before the first)
##   wave_total  waves in the room
##   wave_threat threat of the current wave's non-summon enemies
##   armed       false while a challenge room waits for its altar
##   cleared_waves  {wave index: true} for wave_cleared bookkeeping
## WaveDirector (wave_director.gd) drives these each frame; this module holds
## the pure decisions so tests can check them without a Game.
## Pure module: no autoload references, safe to preload from tests.
const Contents = preload("res://scripts/room_contents.gd")


## Enemies still to come: pending waves' enemies plus spawns in telegraph.
static func pending(state: Dictionary) -> int:
    var count: int = Array(state.get("incoming", [])).size()
    for wave in state.get("waves", []):
        count += Array(wave).size()
    return count


## False while a challenge room's altar has not been used.
static func armed(state: Dictionary) -> bool:
    return bool(state.get("armed", true))


## True while the room still has hostiles: live enemies, telegraphs or armed
## waves to come.
static func hostiles_remaining(state: Dictionary) -> bool:
    for foe in state.get("enemies", []):
        if int(foe.get("hp", 0)) > 0:
            return true
    return armed(state) and pending(state) > 0


## {alive, threat} of the live non-summon enemies.
static func live(state: Dictionary) -> Dictionary:
    var alive := 0
    var threat := 0
    for foe in state.get("enemies", []):
        if int(foe.get("hp", 0)) <= 0 or String(foe.get("summoner", "")) != "":
            continue
        alive += 1
        threat += int(foe.get("threat", 0))
    return {"alive": alive, "threat": threat}


## Threat of the non-summon enemies in `foes`.
static func threat_of(foes: Array) -> int:
    var total := 0
    for foe in foes:
        if String(foe.get("summoner", "")) == "":
            total += int(foe.get("threat", 0))
    return total


## Whether the next wave may start. `timers`: {since_wave (s since the current
## wave landed), since_empty (s since the last live enemy died; -1 while some
## are alive)}. `cfg` is encounters.waves. Rules: nothing while a wave is still
## landing or none is left; a wiped-out wave waits `breather` s; otherwise at
## least `min_gap` s after landing, and then when the wave is mostly dead (at
## most trigger_alive alive, OR their remaining threat <= trigger_threat_ratio
## of the wave's) or trigger_seconds have passed.
static func should_trigger(state: Dictionary, timers: Dictionary, cfg: Dictionary) -> bool:
    if not armed(state) or Array(state.get("waves", [])).is_empty():
        return false
    if not Array(state.get("incoming", [])).is_empty():
        return false
    var now: Dictionary = live(state)
    if int(now["alive"]) == 0:
        return float(timers.get("since_empty", 0.0)) >= float(cfg.get("breather", 0.6))
    var since: float = float(timers.get("since_wave", 0.0))
    if since < float(cfg.get("min_gap", 1.0)):
        return false
    if since >= float(cfg.get("trigger_seconds", 12.0)):
        return true
    var wave_threat: int = maxi(1, int(state.get("wave_threat", 1)))
    return int(now["alive"]) <= int(cfg.get("trigger_alive", 1)) \
        or float(now["threat"]) <= float(cfg.get("trigger_threat_ratio", 0.25)) * float(wave_threat)


## Where `foe` lands: its first spawn candidate that is at least
## `crawler_distance` px from `player_pos`, fits the current obstacle map and
## keeps the S2 gap from `others` (live enemies and earlier picks of this
## wave, dictionaries with pos and radius). Without one, the fitting candidate
## farthest from the crawler. Deterministic for the same inputs.
static func pick_spawn(foe: Dictionary, player_pos: Vector2, others: Array, blocked: Dictionary,
        crawler_distance: float, gap: float = 11.0) -> Vector2:
    var candidates: Array = foe.get("spawn_candidates", [foe.get("pos", Vector2.ZERO)])
    var radius: float = float(foe.get("radius", 6.0))
    var best := Vector2.INF
    var best_distance := -1.0
    for candidate in candidates:
        var point: Vector2 = candidate
        if not Contents.can_occupy(point, radius, blocked):
            continue
        var crowded := false
        for other in others:
            if point.distance_to(Vector2(other["pos"])) < radius + float(other.get("radius", 6.0)) + gap:
                crowded = true
                break
        var distance: float = point.distance_to(player_pos)
        if not crowded and distance >= crawler_distance:
            return point
        # Fallback ranking: uncrowded first, then the farthest from the crawler.
        var score: float = distance + (0.0 if crowded else 10000.0)
        if score > best_distance:
            best_distance = score
            best = point
    return best if best != Vector2.INF else Vector2(candidates[0])


## The next wave's spawns: pick_spawn for each enemy in order (each later pick
## also avoids the earlier ones). Returns the incoming entries {foe, pos, left,
## total}; the caller moves them out of `waves`.
static func plan_incoming(wave: Array, player_pos: Vector2, live_foes: Array,
        blocked: Dictionary, cfg: Dictionary) -> Array:
    var entries: Array = []
    var others: Array = []
    for foe in live_foes:
        if int(foe.get("hp", 0)) > 0:
            others.append(foe)
    for foe in wave:
        var pos: Vector2 = pick_spawn(foe, player_pos, others, blocked,
            float(cfg.get("crawler_distance", 96.0)))
        var seconds: float = float(foe.get("telegraph", 0.75))
        entries.append({"foe": foe, "pos": pos, "left": seconds, "total": seconds})
        others.append({"pos": pos, "radius": float(foe.get("radius", 6.0))})
    return entries


## 0..1 progress of an incoming spawn's telegraph (1 = landing).
static func telegraph_ratio(entry: Dictionary) -> float:
    var total: float = float(entry.get("total", 0.0))
    if total <= 0.0:
        return 1.0
    return clampf(1.0 - float(entry.get("left", 0.0)) / total, 0.0, 1.0)


## Wave indices (0-based) that have started and have nobody left (live,
## incoming or summoned) and were not reported yet.
static func newly_cleared(state: Dictionary) -> Array[int]:
    var result: Array[int] = []
    var started: int = int(state.get("wave", 0))
    var done: Dictionary = state.get("cleared_waves", {})
    for index in range(started):
        if done.has(index):
            continue
        var remaining := false
        for foe in state.get("enemies", []):
            if int(foe.get("wave", 0)) == index and int(foe.get("hp", 0)) > 0:
                remaining = true
                break
        if not remaining:
            for entry in state.get("incoming", []):
                if int(entry["foe"].get("wave", 0)) == index:
                    remaining = true
                    break
        if not remaining:
            result.append(index)
    return result
