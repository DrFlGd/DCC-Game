extends RefCounted
## Pure, configuration-driven collapse rules (COLLAPSE_SYSTEM.md, clock v2).
##
## Gameplay rework PR 5: the collapse clock is real time, in seconds. This
## module holds the clock's numbers (starting time from the floor's route and
## the room pace, per-kind drain rates, time bought back by clears, door
## labels) and the zero-clock grace period (D-05). It also keeps the
## generator's *route weights* (the PR 4 tick costs, renamed): the cheapest
## start -> boss -> exit route by those weights is the floor's mandatory
## route, which keeps special rooms optional and the guild hall reachable.
## Route weights never touch the clock.
## No autoload references: tests may preload this script.
## No number is a claim about the book canon. They are prototype defaults.

const RunRules = preload("res://scripts/core/run_rules.gd")
## Kinds that must never lie on the cheapest mandatory route (COLLAPSE_SYSTEM §9.3).
const OPTIONAL_KINDS := ["elite", "trap", "shrine", "challenge"]
## OPTIONAL_KINDS plus the guild hall, which is kept off the cheapest route too
## (§9.4 "not on the spine").
const OFF_ROUTE_KINDS := ["elite", "trap", "shrine", "challenge", "guild_hall"]
## Tie-break weight so the route search prefers routes without optional kinds.
const _SPECIAL_PENALTY := 1
const _COST_SCALE := 1000
## Route weights used when `collapse.route.weights` is missing (PR 4 costs).
const DEFAULT_WEIGHTS := {"default": 2, "start": 0, "boss": 3, "guild_hall": 0, "exit": 1,
    "treasure": 2, "elite": 3, "trap": 1, "shrine": 1, "challenge": 2, "secret": 0}
## `collapse.clock` defaults (prototype_rules.json overrides each key); PR 8
## re-derived the pace and gains from bot runs (docs/design/BALANCE.md).
const CLOCK_DEFAULTS := {
    "pace": {"default": [18, 3.5], "normal": [18, 3.5], "elite": [30, 4], "challenge": [30, 4],
        "boss": [45, 3], "exit": [0, 0]},
    "transit_seconds": 4.0, "route_factor": 1.08, "slack_seconds": 0.0, "slack_per_room": 0.0,
    "round_to": 5.0, "max_start_seconds": 600.0,
    "room_rates": {"default": 1.0, "start": 0.0, "guild_hall": 0.0, "shrine": 0.5},
    "gains": {"room_clear": {"default": 5, "elite": 10, "challenge": 10, "boss": 0},
        "wave_clear": 1, "secret_found": 8},
    "earned_cap": {"ratio": 0.2, "reasons": ["room_clear", "wave_clear", "secret_found", "ratings", "perk:"]},
    "amber_seconds": 60.0, "low_seconds": [30, 10]
}
## Kinds whose clear buys time back (rooms with enemies).
const COMBAT_KINDS := ["normal", "elite", "challenge", "boss"]

var settings: Dictionary
## `settings.clock` merged over CLOCK_DEFAULTS.
var clock: Dictionary


func _init(config: Dictionary = {}) -> void:
    settings = config
    clock = clock_config(config)


## `collapse.clock` with every default filled in.
static func clock_config(collapse: Dictionary) -> Dictionary:
    var result: Dictionary = CLOCK_DEFAULTS.duplicate(true)
    var raw: Dictionary = collapse.get("clock", {})
    for key in raw:
        if String(key).begins_with("_"):
            continue
        if result.get(key) is Dictionary and raw[key] is Dictionary:
            var merged: Dictionary = result[key].duplicate(true)
            merged.merge(raw[key], true)
            result[key] = merged
        else:
            result[key] = raw[key]
    return result


# --- Real-time clock (PR 5) -----------------------------------------------------

## Expected seconds to clear a room of `kind` on floor `depth` (ENCOUNTER_RULES
## §3.2 pace, a typical player): base + per_depth x (depth - 1).
func pace_seconds(kind: String, depth: int) -> float:
    var table: Dictionary = clock["pace"]
    var row = table.get(kind, table.get("default", [22, 4]))
    if not row is Array or row.size() < 2:
        return 0.0
    return float(row[0]) + float(row[1]) * float(maxi(0, depth - 1))


## The drain multiplier in a room of `kind`: 0 pauses the clock (start room,
## guild hall and its shop), 0.5 slows it (shrine), 1 elsewhere.
func room_rate(kind: String) -> float:
    var rates: Dictionary = clock["room_rates"]
    return maxf(0.0, float(rates.get(kind, rates.get("default", 1.0))))


## Seconds bought back by clearing a room of `kind` (0 for kinds without a fight).
func clear_seconds(kind: String) -> float:
    if not COMBAT_KINDS.has(kind):
        return 0.0
    var table: Dictionary = clock["gains"].get("room_clear", {})
    return maxf(0.0, float(table.get(kind, table.get("default", 0))))


## Seconds bought back by clearing a wave that is not the room's last.
func wave_seconds() -> float:
    return maxf(0.0, float(clock["gains"].get("wave_clear", 0)))


## Seconds bought back by opening a secret wall.
func secret_seconds() -> float:
    return maxf(0.0, float(clock["gains"].get("secret_found", 0)))


## Starting seconds for floor `floor_data` at `depth` (COLLAPSE_SYSTEM §4):
##   expected = sum over the mandatory route (start excluded) of
##              pace(kind, depth) + transit_seconds
##   start    = round_up(route_factor x expected + slack_seconds
##                       + slack_per_room x visible rooms, round_to)
## clamped to max_start_seconds. Uses floor_data.mandatory_route when the
## generator set it, else recomputes the route.
func start_seconds(floor_data: Dictionary, depth: int) -> float:
    var rooms: Array = floor_data.get("rooms", [])
    if rooms.is_empty():
        return float(clock["slack_seconds"])
    var route: Array = floor_data.get("mandatory_route", [])
    if route.is_empty():
        route = mandatory_route(floor_data, self)["rooms"]
    var start_id: int = int(floor_data.get("start_id", 0))
    var expected := 0.0
    for id in route:
        if int(id) == start_id:
            continue
        expected += pace_seconds(String(rooms[int(id)]["kind"]), depth) + float(clock["transit_seconds"])
    var raw: float = float(clock["route_factor"]) * expected + float(clock["slack_seconds"]) \
        + float(clock["slack_per_room"]) * float(RunRules.visible_rooms(floor_data))
    var step: float = maxf(1.0, float(clock["round_to"]))
    return minf(float(clock["max_start_seconds"]), ceilf(snappedf(raw / step, 0.0001)) * step)


## The amber / red colour band of `seconds` left: "normal", "amber" (<= 60 s)
## or "red" (<= the first low threshold, 30 s).
func band(seconds: float) -> String:
    var lows: Array = clock["low_seconds"]
    if not lows.is_empty() and seconds <= float(lows[0]):
        return "red"
    if seconds <= float(clock["amber_seconds"]):
        return "amber"
    return "normal"


## The low-time thresholds (descending) that `before` -> `after` crossed downward.
func crossed_low(before: float, after: float) -> Array:
    var crossed: Array = []
    for threshold in clock["low_seconds"]:
        if before > float(threshold) and after <= float(threshold):
            crossed.append(float(threshold))
    return crossed


## Door preview text for a room of `kind` (COLLAPSE_SYSTEM §8): what it does
## to the clock. Rooms whose fight is still ahead show the seconds their clear
## buys back ("+8s"); the start room and guild hall show "II" (paused), a
## shrine "1/2" (half speed); everything else "" (no label).
func door_label(kind: String, cleared: bool) -> String:
    if room_rate(kind) <= 0.0:
        return "II"
    if room_rate(kind) < 1.0:
        return "1/2"
    var gain: float = clear_seconds(kind)
    if gain > 0.0 and not cleared:
        return "+%ds" % int(gain)
    return ""


## "m:ss" for `seconds` (rounded up, so 0.2 s shows 0:01 until it is really 0).
static func format(seconds: float) -> String:
    var whole: int = int(ceilf(maxf(0.0, seconds) - 0.0001))
    return "%d:%02d" % [whole / 60, whole % 60]


# --- Generator route weights (D-04 budget, generator checks only) ---------------

## The route weight of `room_kind` (`collapse.route.weights`, `default` as
## fallback). Never negative.
func route_weight(room_kind: String) -> int:
    var weights: Dictionary = settings.get("route", {}).get("weights", DEFAULT_WEIGHTS)
    return maxi(0, int(weights.get(room_kind, weights.get("default", 2))))


## Route weight of the cheapest mandatory route start -> boss -> exit
## (RunRules.mandatory_route_cost).
static func mandatory_route_cost(floor: Dictionary, policy) -> int:
    return RunRules.mandatory_route_cost(floor, policy)


## The generator's route budget for a floor: route weight + slack(rooms).
## Feasibility asserts budget - route >= min_slack, budget <= max_route_budget
## and a guild hall within guild_max_ratio of it.
static func budget_for(floor: Dictionary, room_count: int, policy) -> int:
    var count: int = room_count if room_count > 0 else Array(floor.get("rooms", [])).size()
    return mandatory_route_cost(floor, policy) + slack_for(count, policy)


## `max(min_slack, ceil(slack_ratio x room_count))` (RunRules.slack).
static func slack_for(room_count: int, policy) -> int:
    return RunRules.slack(room_count, {"collapse": policy.settings})


static func floor_generator_path(rooms: Array, start_id: int, end_id: int) -> Array[int]:
    # Loaded at call time: floor_generator.gd preloads this script.
    return load("res://scripts/floor_generator.gd").path_between(rooms, start_id, end_id)


## The rooms of the cheapest mandatory route, for the generator's checks and
## the clock's starting time: {cost, rooms (ids, start first)}. Among equally
## cheap routes it prefers ones without elite/trap/shrine/guild rooms.
## Empty `rooms` means no route exists.
static func mandatory_route(floor: Dictionary, policy) -> Dictionary:
    var rooms: Array = floor.get("rooms", [])
    var start_id: int = int(floor.get("start_id", 0))
    var boss_id: int = int(floor.get("boss_id", -1))
    var exit_id: int = int(floor.get("exit_id", -1))
    if rooms.is_empty() or boss_id < 0 or exit_id < 0:
        return {"cost": 0, "rooms": []}
    var weights: Array[int] = _route_weights(rooms, policy)
    weights[start_id] = 0
    var first: Dictionary = RunRules.cheapest_path(rooms, weights, start_id, boss_id,
        {exit_id: true})
    if first.is_empty():
        return {"cost": 0, "rooms": []}
    var paid: Array[int] = weights.duplicate()
    for id in first["path"]:
        paid[int(id)] = 0
    var second: Dictionary = RunRules.cheapest_path(rooms, paid, boss_id, exit_id)
    if second.is_empty():
        return {"cost": 0, "rooms": []}
    var route: Array[int] = []
    for id in first["path"]:
        route.append(int(id))
    for id in second["path"]:
        if not route.has(int(id)):
            route.append(int(id))
    return {"cost": _route_cost(rooms, route, start_id, policy), "rooms": route}


## Cheapest route weight from `from_id` to `to_id` as {cost, rooms}
## (`from_id` is free, `to_id` is paid). `blocked` ids are never entered.
## Empty `rooms` means unreachable.
static func cheapest_path(rooms: Array, from_id: int, to_id: int, policy,
        blocked: Dictionary = {}) -> Dictionary:
    var found: Dictionary = RunRules.cheapest_path(rooms, _route_weights(rooms, policy),
        from_id, to_id, blocked)
    if found.is_empty():
        return {"cost": 0, "rooms": []}
    return {"cost": _route_cost(rooms, found["path"], from_id, policy), "rooms": found["path"]}


## Per-room Dijkstra weights: route weight x 1000, +1 for OFF_ROUTE_KINDS so
## ties avoid them without ever changing which route is cheapest.
static func _route_weights(rooms: Array, policy) -> Array[int]:
    var weights: Array[int] = []
    for room in rooms:
        var kind: String = String(room["kind"])
        weights.append(policy.route_weight(kind) * _COST_SCALE
            + (_SPECIAL_PENALTY if OFF_ROUTE_KINDS.has(kind) else 0))
    return weights


static func _route_cost(rooms: Array, route: Array, free_id: int, policy) -> int:
    var cost: int = 0
    for id in route:
        if int(id) != free_id:
            cost += policy.route_weight(String(rooms[int(id)]["kind"]))
    return cost


# --- Grace period (D-05) -------------------------------------------------------

## Fresh per-floor grace record (stored in RunState.grace).
## active: grace running. remaining / duration: seconds. count: graces started
## on this floor. wave_timer: seconds until the next debris wave. elapsed:
## seconds of grace used in total. outcome: "", "stabilised", "exit",
## "collapse" or "death" (the last grace's resolution, for telemetry).
static func grace_initial() -> Dictionary:
    return {"active": false, "remaining": 0.0, "duration": 0.0, "count": 0,
        "wave_timer": 0.0, "elapsed": 0.0, "outcome": "", "waves_spawned": 0}


## `collapse.grace` with defaults filled in.
static func grace_config(collapse: Dictionary) -> Dictionary:
    var grace: Dictionary = collapse.get("grace", {})
    var waves: Array = grace.get("waves", [
        {"above": 7.0, "interval": 1.5, "markers": 1, "shake": 1},
        {"above": 3.5, "interval": 1.0, "markers": 2, "shake": 2},
        {"above": 0.0, "interval": 0.6, "markers": 3, "shake": 3}])
    return {
        "seconds": float(grace.get("seconds", 10.0)),
        "repeat_seconds": float(grace.get("repeat_seconds", 5.0)),
        "max_per_floor": int(grace.get("max_per_floor", 2)),
        "waves": waves,
        "debris": grace.get("debris", {})
    }


## What a zero-clock event does to `state`: "grace" (a grace starts, `state` is
## updated) or "collapse" (the per-floor limit is used up).
static func grace_on_zero(state: Dictionary, config: Dictionary) -> String:
    if int(state.get("count", 0)) >= int(config["max_per_floor"]):
        state["active"] = false
        state["outcome"] = "collapse"
        return "collapse"
    var seconds: float = float(config["seconds"]) if int(state.get("count", 0)) == 0 \
        else float(config["repeat_seconds"])
    state["active"] = true
    state["count"] = int(state.get("count", 0)) + 1
    state["duration"] = seconds
    state["remaining"] = seconds
    state["wave_timer"] = 0.0
    state["outcome"] = ""
    return "grace"


## Ends an active grace with `outcome` ("stabilised", "exit", "collapse", "death").
static func grace_finish(state: Dictionary, outcome: String) -> void:
    state["active"] = false
    state["outcome"] = outcome
    state["remaining"] = 0.0


## The wave row for `remaining` seconds: the first row whose `above` is below it.
static func grace_wave(remaining: float, config: Dictionary) -> Dictionary:
    var waves: Array = config["waves"]
    for wave in waves:
        if remaining > float(wave.get("above", 0.0)):
            return wave
    return waves.back() if not waves.is_empty() else {}


## Advances an active grace by `delta`. Returns {markers, wave, expired}:
## `markers` debris markers to spawn this step (0 if no wave fired), and
## `expired` true when the timer reached 0 (hard collapse).
static func grace_advance(state: Dictionary, delta: float, config: Dictionary) -> Dictionary:
    var result := {"markers": 0, "wave": {}, "expired": false}
    if not bool(state.get("active", false)):
        return result
    var remaining: float = float(state["remaining"])
    var wave: Dictionary = grace_wave(remaining, config)
    var timer: float = float(state["wave_timer"]) - delta
    if timer <= 0.0:
        result["markers"] = int(wave.get("markers", 1))
        result["wave"] = wave
        timer += float(wave.get("interval", 1.0))
        state["waves_spawned"] = int(state.get("waves_spawned", 0)) + 1
    state["wave_timer"] = maxf(0.0, timer)
    remaining -= delta
    state["elapsed"] = float(state.get("elapsed", 0.0)) + delta
    state["remaining"] = maxf(0.0, remaining)
    if remaining <= 0.0:
        result["expired"] = true
        grace_finish(state, "collapse")
    return result
