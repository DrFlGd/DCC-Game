extends RefCounted
## Sponsor drops (gameplay rework PR 5, RATINGS_AND_SPONSORS.md §4): pure
## rules for where a sponsor crate lands and what it holds. Seeded by
## (floor seed, depth, room, drop serial), so a replayed run drops the same
## crates in the same spots with the same contents. No autoloads.
##
## Placement: a spot `distance` px (seeded in [min, max]) from the crawler,
## on a walkable cell centre (never in obstacles or props, which are in
## `blocked`), at least `min_enemy_distance` px from every enemy and every
## `avoid` point (interactables, pickups), and never closer than half the
## minimum distance to the crawler. Vector2.INF when no spot fits.
## Contents: one of health / credits / consumable / buff, weighted by the
## tier at the drop (`contents[tier]`, or `challenge_contents` for a
## challenge prize).
const Contents = preload("res://scripts/room_contents.gd")
const LootRules = preload("res://scripts/content/loot_rules.gd")

const KINDS := ["health", "credits", "consumable", "buff", "perk"]
const ATTEMPTS := 32


static func drop_config(config: Dictionary) -> Dictionary:
    return config.get("rewards", {}).get("drops", {})


## Seed of drop `serial` in a room.
static func seed_for(floor_seed: int, depth: int, room_id: int, serial: int) -> int:
    return LootRules.seed_for("sponsor_drop", floor_seed, depth, room_id, serial)


## The landing spot (see the class comment). `enemies` are world positions.
static func place(seed_value: int, crawler: Vector2, blocked: Dictionary, enemies: Array,
        avoid: Array, config: Dictionary) -> Vector2:
    var drops: Dictionary = drop_config(config)
    var span: Array = drops.get("distance", [36, 84])
    var low: float = float(span[0])
    var high: float = maxf(low, float(span[1]))
    var keep_out: float = float(drops.get("min_enemy_distance", 20.0))
    var rng := RandomNumberGenerator.new()
    rng.seed = seed_value
    for _attempt in range(ATTEMPTS):
        var angle: float = rng.randf() * TAU
        var distance: float = rng.randf_range(low, high)
        var cell: Vector2i = Contents.cell_of(crawler + Vector2.RIGHT.rotated(angle) * distance)
        if cell.x < 1 or cell.y < 1 or cell.x > Contents.COLUMNS - 2 or cell.y > Contents.ROWS - 2:
            continue
        if not Contents.is_walkable(cell, blocked):
            continue
        var spot: Vector2 = Contents.cell_center(cell)
        if spot.distance_to(crawler) < low * 0.5:
            continue
        if _near_any(spot, enemies, keep_out) or _near_any(spot, avoid, keep_out):
            continue
        return spot
    return Vector2.INF


## True when `spot` is a valid landing for the rules above (tests).
static func valid_spot(spot: Vector2, crawler: Vector2, blocked: Dictionary, enemies: Array,
        avoid: Array, config: Dictionary) -> bool:
    var drops: Dictionary = drop_config(config)
    var low: float = float(drops.get("distance", [36, 84])[0])
    var cell: Vector2i = Contents.cell_of(spot)
    return Contents.is_walkable(cell, blocked) and spot.distance_to(crawler) >= low * 0.5 \
        and not _near_any(spot, enemies, float(drops.get("min_enemy_distance", 20.0))) \
        and not _near_any(spot, avoid, float(drops.get("min_enemy_distance", 20.0)))


## The crate's contents: {kind, amount (health HP / credits), id (a
## consumable), status and seconds (a buff)}. `db` is ContentDB.default_db()
## (only read for a consumable roll).
static func roll_contents(seed_value: int, tier: int, depth: int, room_id: int, max_hp: int,
        config: Dictionary, db: Dictionary, challenge: bool = false) -> Dictionary:
    var drops: Dictionary = drop_config(config)
    var weights: Dictionary
    if challenge:
        weights = drops.get("challenge_contents", {})
    else:
        var rows: Array = drops.get("contents", [])
        weights = rows[clampi(tier, 0, rows.size() - 1)] if not rows.is_empty() else {}
    var rng := RandomNumberGenerator.new()
    rng.seed = seed_value ^ 0x5A17
    var total := 0.0
    for kind in KINDS:
        total += maxf(0.0, float(weights.get(kind, 0.0)))
    var kind: String = "health"
    var pick: float = rng.randf() * total
    for option in KINDS:
        pick -= maxf(0.0, float(weights.get(option, 0.0)))
        if pick < 0.0:
            kind = option
            break
    match kind:
        "health":
            return {"kind": "health", "amount": maxi(int(drops.get("health_min", 4)),
                int(round(float(max_hp) * float(drops.get("health_ratio", 0.25)))))}
        "credits":
            var span: Array = drops.get("credits", [5, 10])
            return {"kind": "credits", "amount": rng.randi_range(int(span[0]), int(span[1]))
                + int(drops.get("credits_per_depth", 0)) * maxi(0, depth - 1)}
        "consumable":
            var ids: Array[String] = LootRules.roll(db, String(drops.get("consumable_table",
                "sponsor_drop")), seed_value, depth, room_id, 0)
            if not ids.is_empty():
                return {"kind": "consumable", "id": ids[0]}
            return {"kind": "credits", "amount": int(drops.get("credits", [5, 10])[0])}
        "perk":
            # PR 6: a passive from the perk table (sponsored perks weigh most).
            var perks: Array[String] = LootRules.roll(db, String(drops.get("perk_table",
                "sponsor_perk")), seed_value, depth, room_id, 0)
            if not perks.is_empty():
                return {"kind": "perk", "id": perks[0]}
            return {"kind": "credits", "amount": int(drops.get("credits", [5, 10])[1])}
        _:
            var buffs: Array = drops.get("buffs", [])
            if buffs.is_empty():
                return {"kind": "credits", "amount": int(drops.get("credits", [5, 10])[0])}
            return {"kind": "buff", "status": String(buffs[rng.randi_range(0, buffs.size() - 1)]),
                "seconds": float(drops.get("buff_seconds", 10.0))}


## A short label for the crate's contents ("+6 HP", "+9 cr", "Rapid Fire").
static func label(contents: Dictionary, status_name: String = "", item_name: String = "") -> String:
    match String(contents.get("kind", "")):
        "health":
            return "+%d HP" % int(contents.get("amount", 0))
        "credits":
            return "+%d credits" % int(contents.get("amount", 0))
        "consumable", "perk":
            return item_name if item_name != "" else String(contents.get("id", ""))
        "buff":
            return "%s %ds" % [status_name if status_name != "" else String(contents.get("status", "")),
                int(contents.get("seconds", 0))]
    return ""


static func _near_any(spot: Vector2, points: Array, radius: float) -> bool:
    for point in points:
        if spot.distance_to(Vector2(point)) < radius:
            return true
    return false
