extends RefCounted
## Destructible props (gameplay rework PR 4): crates, wooden barrels and
## explosive barrels. Placed per room kind on their own RNG stream after the
## obstacle map (prototype_rules.json `props`), stored in
## `RunState.room_states[id]["destructibles"]` and counted in `blocked` until
## destroyed, so movement, shots, spawns and pathing treat them as obstacles.
## Placement keeps every door reachable with every prop still standing
## (Contents.exits_reachable), so nothing ever has to be broken.
##
## Entry: {id, kind ("crate" | "barrel" | "explosive"), cell: Vector2i,
##   pos: Vector2, hp, max_hp, fuse (s left once lit; -1 unlit), chained}
## PropSystem (prop_system.gd) runs hits, fuses, blasts and drops.
## Pure module: no autoload references, safe to preload from tests.
const Contents = preload("res://scripts/room_contents.gd")

const KINDS := ["explosive", "crate", "barrel"]
## Defaults for every key of prototype_rules.json `props` (merged under it).
const DEFAULTS := {
    "kinds": {},
    "hp": {"crate": 1, "barrel": 2, "explosive": 1},
    "drops": {"credits_chance": 0.3, "credits": [2, 5], "health_chance": 0.12, "health": 3},
    "fuse": 0.5, "chain_fuse": 0.22, "radius": 46.0,
    "enemy_damage": 14, "enemy_damage_per_depth": 3,
    "player_damage": 4, "player_damage_per_depth": 0.5,
    "knockback": 48.0, "min_door_distance": 5
}
## Hit radius of a prop for shots, swings and blasts (a 16 px cell).
const RADIUS := 7.0


## `config.props` merged over DEFAULTS.
static func rules(config: Dictionary) -> Dictionary:
    var merged: Dictionary = DEFAULTS.duplicate(true)
    merged.merge(config.get("props", {}), true)
    return merged


## Places the props of a `kind` room: [min, max] of each prop kind from
## rules.kinds[kind], on free cells outside the staging area, the spawn centre
## and the door lanes. Adds every placed cell to `blocked` (in place) and
## keeps `links` reachable. Deterministic for (seed, room, kind, blocked).
static func place(seed_value: int, room_id: int, kind: String, blocked: Dictionary,
        links: Dictionary, prop_rules: Dictionary) -> Array[Dictionary]:
    var placed: Array[Dictionary] = []
    var spec: Dictionary = prop_rules.get("kinds", {}).get(kind, {})
    if spec.is_empty():
        return placed
    var rng := RandomNumberGenerator.new()
    rng.seed = int(seed_value) + int(room_id) * 7919 + 52361
    var lane: int = int(prop_rules.get("min_door_distance", 5))
    var candidates: Array[Vector2i] = []
    for y in range(2, Contents.ROWS - 2):
        for x in range(2, Contents.COLUMNS - 2):
            var cell := Vector2i(x, y)
            if blocked.has(cell) or Contents.STAGING.has_point(cell) \
                    or Contents.in_door_lane(cell, 3, lane):
                continue
            candidates.append(cell)
    for i in range(candidates.size() - 1, 0, -1):
        var j: int = rng.randi_range(0, i)
        var temp: Vector2i = candidates[i]
        candidates[i] = candidates[j]
        candidates[j] = temp
    var hp: Dictionary = prop_rules.get("hp", {})
    var cursor := 0
    for prop_kind in KINDS:
        var span: Array = spec.get(prop_kind, [0, 0])
        var wanted: int = rng.randi_range(int(span[0]), int(span[1]))
        var made := 0
        while made < wanted and cursor < candidates.size():
            var cell: Vector2i = candidates[cursor]
            cursor += 1
            if blocked.has(cell):
                continue
            blocked[cell] = true
            if not Contents.exits_reachable(blocked, links):
                blocked.erase(cell)
                continue
            var health: int = maxi(1, int(hp.get(prop_kind, 1)))
            placed.append({"id": "prop_%d_%d" % [room_id, placed.size()], "kind": prop_kind,
                "cell": cell, "pos": Contents.cell_center(cell), "hp": health, "max_hp": health,
                "fuse": -1.0, "chained": false})
            made += 1
    return placed


## The standing prop on `cell`, or {}.
static func at_cell(props: Array, cell: Vector2i) -> Dictionary:
    for prop in props:
        if Vector2i(prop["cell"]) == cell and int(prop["hp"]) > 0:
            return prop
    return {}


## The standing prop whose hit circle (RADIUS + `slop`) contains `point`, or {}.
static func at_point(props: Array, point: Vector2, slop: float = 2.0) -> Dictionary:
    var best: Dictionary = {}
    var best_distance := INF
    for prop in props:
        if int(prop["hp"]) <= 0:
            continue
        var distance: float = Vector2(prop["pos"]).distance_to(point)
        if distance <= RADIUS + slop and distance < best_distance:
            best = prop
            best_distance = distance
    return best


## True once an explosive's fuse is burning.
static func is_lit(prop: Dictionary) -> bool:
    return String(prop.get("kind", "")) == "explosive" and float(prop.get("fuse", -1.0)) >= 0.0


## Blast damage at `depth`: {enemy, player}.
static func blast_damage(prop_rules: Dictionary, depth: int) -> Dictionary:
    var below: int = maxi(0, depth - 1)
    return {"enemy": int(prop_rules.get("enemy_damage", 14)) + below * int(prop_rules.get("enemy_damage_per_depth", 3)),
        "player": int(prop_rules.get("player_damage", 4)) + int(floor(float(below) * float(prop_rules.get("player_damage_per_depth", 0.5))))}


## The seeded drop of a broken crate or barrel: {credits, health} (0 = none).
## Explosives drop nothing.
static func drop_for(prop: Dictionary, prop_rules: Dictionary, seed_value: int, room_id: int) -> Dictionary:
    var result := {"credits": 0, "health": 0}
    if String(prop.get("kind", "")) == "explosive":
        return result
    var drops: Dictionary = prop_rules.get("drops", {})
    var rng := RandomNumberGenerator.new()
    rng.seed = int(seed_value) * 31 + int(room_id) * 7919 + String(prop.get("id", "")).hash()
    var roll: float = rng.randf()
    var credits_chance: float = float(drops.get("credits_chance", 0.3))
    if roll < credits_chance:
        var span: Array = drops.get("credits", [2, 5])
        result["credits"] = rng.randi_range(int(span[0]), int(span[1]))
    elif roll < credits_chance + float(drops.get("health_chance", 0.12)):
        result["health"] = int(drops.get("health", 3))
    return result
