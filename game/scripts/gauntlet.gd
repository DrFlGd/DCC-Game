extends RefCounted
## Trap gauntlets (gameplay rework PR 4): the devices of a trap room and the
## reward chest at its far end. prototype_rules.json `gauntlet` holds the
## numbers; RoomServices runs the devices every frame (`room_state.gauntlet`).
##
## build() places, on its own RNG stream, after the obstacle map and plates:
## - the chest on the walkable cell farthest (4-neighbour path length) from
##   every linked door, so the crawler has to cross the room to reach it;
## - spike lines: whole columns (or rows, when the doors and the chest line up
##   vertically) between the doors and the chest. Each runs its own cycle:
##   idle, `warn` s of warning, then `active` s of spikes;
## - rolling debris: a boulder rolling along a lane between the lines,
##   bouncing off walls and obstacles, knocking the crawler back on contact;
## - timed plates: single cells near the chest on their own cycles.
## Devices never block movement, so the chest stays reachable (the chest cell
## itself is checked like every other feature).
##
## Device shapes:
##   {kind: "spike_line" | "timed_plate", cells: [Vector2i], period, phase,
##    warn, active, damage, hit_cycle}
##   {kind: "roller", pos: Vector2, velocity: Vector2, radius, damage,
##    knockback, cooldown, cooldown_left}
## Pure module: no autoload references, safe to preload from tests.
const Contents = preload("res://scripts/room_contents.gd")
const Interactables = preload("res://scripts/interactables.gd")
const Layout = preload("res://scripts/room_layout.gd")

const DEFAULTS := {
    "table": "trap_room", "spike_lines": [2, 3], "rollers": [1, 2], "timed_plates": [3, 5],
    "period": [2.2, 3.0], "warn": 0.6, "active": 0.35, "damage": 3, "damage_per_depth": 3,
    "roller_speed": [70, 105], "roller_radius": 7, "roller_knockback": 34, "roller_cooldown": 0.8
}


static func rules(config: Dictionary) -> Dictionary:
    var merged: Dictionary = DEFAULTS.duplicate(true)
    merged.merge(config.get("gauntlet", {}), true)
    return merged


## Adds the gauntlet to a generated trap room `contents` (Contents.generate):
## the chest joins interactables and blocked, `contents.gauntlet` gets
## {devices, clock, chest_cell}. Deterministic for (seed, room, links, contents).
static func build(contents: Dictionary, seed_value: int, room_id: int, links: Dictionary,
        depth: int, gauntlet_rules: Dictionary) -> Dictionary:
    var rng := RandomNumberGenerator.new()
    rng.seed = int(seed_value) + int(room_id) * 7919 + 27449
    var blocked: Dictionary = contents["blocked"]
    var taken: Dictionary = {}
    for plate in contents.get("plates", []):
        taken[Vector2i(plate["cell"])] = true
    var distance: Dictionary = door_distances(blocked, links)
    var chest_cell: Vector2i = _chest_cell(distance, blocked, taken, links)
    var chest: Dictionary = Interactables.make("chest", chest_cell, room_id,
        {"table": String(gauntlet_rules.get("table", "trap_room")), "salt": 3})
    blocked[chest_cell] = true
    if not Contents.exits_reachable(blocked, links):
        blocked.erase(chest_cell)
    contents["interactables"].append(chest)
    var damage: int = int(gauntlet_rules.get("damage", 3)) \
        + int(maxi(0, depth - 1) / maxi(1, int(gauntlet_rules.get("damage_per_depth", 3))))
    var entry: Vector2 = _entry_point(links)
    var goal: Vector2 = Contents.cell_center(chest_cell)
    var horizontal: bool = absf(goal.x - entry.x) >= absf(goal.y - entry.y) * 0.9
    var entry_cell: Vector2i = Contents.cell_of(entry.clamp(Vector2(8, 8), Layout.ARENA.size - Vector2(8, 8)))
    var start: int = entry_cell.x if horizontal else entry_cell.y
    var finish: int = chest_cell.x if horizontal else chest_cell.y
    var devices: Array = []
    # Spike lines, evenly between the entry and the chest (never on the chest's
    # own line or the entry's), with staggered cycles.
    var lines: int = rng.randi_range(int(gauntlet_rules["spike_lines"][0]), int(gauntlet_rules["spike_lines"][1]))
    var line_at: Array[int] = []
    for i in range(lines):
        var t: float = float(i + 1) / float(lines + 1)
        var at: int = int(round(lerpf(float(start), float(finish), t))) + rng.randi_range(-1, 1)
        if absi(at - finish) < 1 or absi(at - start) < 2 or line_at.has(at):
            # Too close to the doors or the chest: the middle of the run instead,
            # so every gauntlet keeps at least one line.
            at = int(round(lerpf(float(start), float(finish), 0.5)))
            if line_at.has(at) or at == finish:
                continue
        var cells: Array[Vector2i] = []
        var span: int = Contents.ROWS if horizontal else Contents.COLUMNS
        for k in range(span):
            var cell := Vector2i(at, k) if horizontal else Vector2i(k, at)
            if Contents.is_walkable(cell, blocked) and not taken.has(cell):
                cells.append(cell)
        if cells.is_empty():
            continue
        line_at.append(at)
        var period: float = rng.randf_range(float(gauntlet_rules["period"][0]), float(gauntlet_rules["period"][1]))
        devices.append({"kind": "spike_line", "cells": cells, "period": period,
            "phase": fmod(float(i) * period * 0.41, period), "warn": float(gauntlet_rules["warn"]),
            "active": float(gauntlet_rules["active"]), "damage": damage, "hit_cycle": -1})
        for cell in cells:
            taken[cell] = true
    # Rolling debris on lanes between the lines, rolling across the route.
    var rollers: int = rng.randi_range(int(gauntlet_rules["rollers"][0]), int(gauntlet_rules["rollers"][1]))
    var lanes: Array[int] = []
    var bounds: Array = [mini(start, finish) + 2, maxi(start, finish) - 2]
    for _n in range(rollers):
        for _attempt in range(12):
            var lane: int = rng.randi_range(int(bounds[0]), maxi(int(bounds[0]), int(bounds[1])))
            if line_at.has(lane) or lanes.has(lane) or lane == finish:
                continue
            var free: Array[Vector2i] = []
            var span: int = Contents.ROWS if horizontal else Contents.COLUMNS
            for k in range(1, span - 1):
                var cell := Vector2i(lane, k) if horizontal else Vector2i(k, lane)
                if Contents.can_occupy(Contents.cell_center(cell), float(gauntlet_rules["roller_radius"]), blocked):
                    free.append(cell)
            if free.size() < 4:
                continue
            lanes.append(lane)
            var speed: float = rng.randf_range(float(gauntlet_rules["roller_speed"][0]),
                float(gauntlet_rules["roller_speed"][1]))
            var sign: float = -1.0 if rng.randf() < 0.5 else 1.0
            devices.append({"kind": "roller", "pos": Contents.cell_center(free[rng.randi_range(0, free.size() - 1)]),
                "velocity": (Vector2(0, sign) if horizontal else Vector2(sign, 0)) * speed,
                "radius": float(gauntlet_rules["roller_radius"]), "damage": damage,
                "knockback": float(gauntlet_rules["roller_knockback"]),
                "cooldown": float(gauntlet_rules["roller_cooldown"]), "cooldown_left": 0.0, "spin": 0.0})
            break
    # Timed plates on the approach to the chest.
    var reach: int = int(distance.get(chest_cell, 0))
    var approach: Array[Vector2i] = []
    for cell in distance.keys():
        var steps: int = int(distance[cell])
        if steps < int(reach * 0.45) or steps > reach - 2 or taken.has(cell) or blocked.has(cell):
            continue
        if Contents.SPAWN_CENTRE.has_point(cell) or Contents.in_door_lane(cell, 1, 3):
            continue
        approach.append(cell)
    approach.sort()
    for i in range(approach.size() - 1, 0, -1):
        var j: int = rng.randi_range(0, i)
        var temp: Vector2i = approach[i]
        approach[i] = approach[j]
        approach[j] = temp
    var plates: int = rng.randi_range(int(gauntlet_rules["timed_plates"][0]), int(gauntlet_rules["timed_plates"][1]))
    var placed: Array[Vector2i] = []
    for cell in approach:
        if placed.size() >= plates:
            break
        var crowded := false
        for other in placed:
            if absi(other.x - cell.x) <= 1 and absi(other.y - cell.y) <= 1:
                crowded = true
                break
        if crowded:
            continue
        placed.append(cell)
        taken[cell] = true
        var period: float = rng.randf_range(float(gauntlet_rules["period"][0]) * 0.8,
            float(gauntlet_rules["period"][1]) * 0.8)
        devices.append({"kind": "timed_plate", "cells": [cell], "period": period,
            "phase": rng.randf_range(0.0, period), "warn": float(gauntlet_rules["warn"]),
            "active": float(gauntlet_rules["active"]), "damage": damage, "hit_cycle": -1})
    var gauntlet := {"devices": devices, "clock": 0.0, "chest_cell": chest_cell, "horizontal": horizontal}
    contents["gauntlet"] = gauntlet
    return gauntlet


## Path length (cells) from the nearest linked door to every reachable cell.
static func door_distances(blocked: Dictionary, links: Dictionary) -> Dictionary:
    var distance: Dictionary = {}
    var queue: Array[Vector2i] = []
    for key in links.keys():
        for cell in Contents.portal_cells(String(key)):
            if Contents.is_walkable(cell, blocked) and not distance.has(cell):
                distance[cell] = 0
                queue.append(cell)
    var index := 0
    while index < queue.size():
        var cell: Vector2i = queue[index]
        index += 1
        for step in Contents.DIRECTIONS:
            var next: Vector2i = cell + step
            if Contents.is_walkable(next, blocked) and not distance.has(next):
                distance[next] = int(distance[cell]) + 1
                queue.append(next)
    return distance


## The farthest reachable cell from every door with room around it (not on
## the room's edge, at least two open neighbours, not in a door lane).
static func _chest_cell(distance: Dictionary, blocked: Dictionary, taken: Dictionary,
        links: Dictionary) -> Vector2i:
    var best := Layout.CENTER_CELL + Vector2i(4, 0)
    var best_steps := -1
    for y in range(2, Contents.ROWS - 2):
        for x in range(2, Contents.COLUMNS - 2):
            var cell := Vector2i(x, y)
            if not distance.has(cell) or taken.has(cell) or Contents.in_door_lane(cell, 2, 3):
                continue
            var open := 0
            for step in Contents.DIRECTIONS:
                if Contents.is_walkable(cell + step, blocked):
                    open += 1
            if open < 2:
                continue
            var steps: int = int(distance[cell])
            if steps > best_steps:
                best_steps = steps
                best = cell
    if links.is_empty():
        return Layout.CENTER_CELL
    return best


## Mean of the linked doors' centres (the room's way in).
static func _entry_point(links: Dictionary) -> Vector2:
    if links.is_empty():
        return Layout.MID
    var total := Vector2.ZERO
    for key in links.keys():
        total += Vector2(Layout.DOOR_CENTERS[String(key)])
    return total / float(links.size())


## "idle", "warn" or "active" for a spike line / timed plate at `clock` s.
static func cycle_state(device: Dictionary, clock: float) -> String:
    var period: float = maxf(0.1, float(device.get("period", 2.5)))
    var t: float = fmod(clock + float(device.get("phase", 0.0)), period)
    var active: float = float(device.get("active", 0.35))
    var warn: float = float(device.get("warn", 0.6))
    if t >= period - active:
        return "active"
    if t >= period - active - warn:
        return "warn"
    return "idle"


## Which cycle `clock` falls in (one hit per device per cycle).
static func cycle_index(device: Dictionary, clock: float) -> int:
    var period: float = maxf(0.1, float(device.get("period", 2.5)))
    return int(floor((clock + float(device.get("phase", 0.0))) / period))


## 0..1 through the warning (1 = strikes now); 0 outside it.
static func warn_ratio(device: Dictionary, clock: float) -> float:
    var period: float = maxf(0.1, float(device.get("period", 2.5)))
    var t: float = fmod(clock + float(device.get("phase", 0.0)), period)
    var active: float = float(device.get("active", 0.35))
    var warn: float = maxf(0.01, float(device.get("warn", 0.6)))
    var begin: float = period - active - warn
    if t < begin or t >= period - active:
        return 0.0
    return clampf((t - begin) / warn, 0.0, 1.0)


## True when a circle at `point` (`radius`) touches one of `device`'s cells.
static func touches(device: Dictionary, point: Vector2, radius: float) -> bool:
    for cell in device.get("cells", []):
        var rect := Rect2(Vector2(Vector2i(cell)) * Contents.TILE, Vector2.ONE * Contents.TILE).grow(radius - 2.0)
        if rect.has_point(point):
            return true
    return false


## Moves a roller by `delta`, bouncing off walls and obstacles.
static func step_roller(device: Dictionary, delta: float, blocked: Dictionary) -> void:
    var velocity: Vector2 = device["velocity"]
    var radius: float = float(device.get("radius", 7.0))
    var next: Vector2 = Vector2(device["pos"]) + velocity * delta
    if not Contents.can_occupy(next, radius, blocked):
        device["velocity"] = -velocity
        return
    device["pos"] = next
    device["spin"] = float(device.get("spin", 0.0)) + velocity.length() * delta / maxf(1.0, radius)
