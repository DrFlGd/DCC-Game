extends RefCounted
## Pure rules of the show layer's ratings meter (gameplay rework PR 5,
## docs/design/RATINGS_AND_SPONSORS.md): tiers, style-event gains with the
## combo multiplier, decay (faster while passive), the drop on damage, the
## seconds a room clear earns by tier and the end-of-floor bonus.
##
## The state lives in RunState.show (new_state()); the ShowDirector node
## feeds it events and frames. No nodes, no autoloads, no RNG: tests preload
## this file and drive it directly.
##
## State shape:
##   rating (0..max), tier (0..4, with tier_down_margin hysteresis), combo,
##   combo_left (seconds until the combo resets), since_style (seconds since
##   the last style event), floor / run records (record_template(): peak_tier,
##   peak_rating, best_combo, counts {style kind: n}, styles, time_earned,
##   drops, challenges_won, challenges_failed, room_ratings [{room, rating,
##   tier}], score, bonus_credits, bonus_pick), room (per-room drop and
##   challenge bookkeeping, ShowDirector), challenge (the active challenge or
##   {}), pending_pick ({} or the ratings-bonus pick for the next floor).
const PATH := "res://data/show.json"
const SCHEMA_VERSION := 1
## The record kept per floor and per run.
const RECORD_KEYS := ["peak_tier", "peak_rating", "best_combo", "counts", "styles",
    "time_earned", "drops", "challenges_won", "challenges_failed", "room_ratings", "score",
    "bonus_credits", "bonus_pick"]

static var _cache: Dictionary = {}


## The shipped show.json, parsed once.
static func default_config() -> Dictionary:
    if _cache.is_empty():
        _cache = load_config()
    return _cache


static func load_config(path: String = PATH) -> Dictionary:
    if not FileAccess.file_exists(path):
        return {}
    var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
    return parsed if parsed is Dictionary else {}


## Every problem in `config`; empty means valid.
static func validate(config: Dictionary) -> Array[String]:
    var problems: Array[String] = []
    if int(config.get("schema_version", -1)) != SCHEMA_VERSION:
        problems.append("schema_version must be %d" % SCHEMA_VERSION)
    var ratings: Dictionary = config.get("ratings", {})
    var tiers: Array = ratings.get("tiers", [])
    if tiers.size() < 2:
        problems.append("ratings.tiers needs at least 2 tiers")
    var previous := -1.0
    for tier in tiers:
        if float(tier.get("min", -1)) <= previous:
            problems.append("ratings.tiers mins must ascend from 0")
        previous = float(tier.get("min", -1))
        if String(tier.get("name", "")).is_empty():
            problems.append("ratings.tiers: every tier needs a name")
    if not tiers.is_empty() and float(tiers[0].get("min", -1)) != 0.0:
        problems.append("ratings.tiers[0].min must be 0")
    var events: Dictionary = config.get("style", {}).get("events", {})
    for kind in events:
        if float(events[kind]) < 0.0:
            problems.append("style.events.%s must be >= 0" % kind)
    var rewards: Dictionary = config.get("rewards", {})
    for key in ["room_clear_seconds"]:
        if Array(rewards.get(key, [])).size() != tiers.size():
            problems.append("rewards.%s needs one value per tier" % key)
    if Array(rewards.get("floor_bonus", {}).get("credits_by_tier", [])).size() != tiers.size():
        problems.append("rewards.floor_bonus.credits_by_tier needs one value per tier")
    if Array(rewards.get("drops", {}).get("contents", [])).size() != tiers.size():
        problems.append("rewards.drops.contents needs one row per tier")
    return problems


## A fresh record (floor or run).
static func record_template() -> Dictionary:
    return {"peak_tier": 0, "peak_rating": 0.0, "best_combo": 0, "counts": {}, "styles": 0,
        "time_earned": 0.0, "drops": 0, "challenges_won": 0, "challenges_failed": 0,
        "room_ratings": [], "score": 0.0, "bonus_credits": 0, "bonus_pick": false}


## A fresh run state at the floor-start rating.
static func new_state(config: Dictionary) -> Dictionary:
    var state := {"rating": 0.0, "tier": 0, "combo": 0, "combo_left": 0.0, "since_style": 0.0,
        "floor": record_template(), "run": record_template(), "room": {}, "challenge": {},
        "pending_pick": {}}
    start_floor(state, config)
    return state


## Resets the meter and the floor record for a new floor (run record kept).
static func start_floor(state: Dictionary, config: Dictionary) -> void:
    state["rating"] = clampf(float(config.get("ratings", {}).get("floor_start", 0.0)), 0.0,
        max_rating(config))
    state["tier"] = tier_for(float(state["rating"]), config)
    state["combo"] = 0
    state["combo_left"] = 0.0
    state["since_style"] = 0.0
    state["floor"] = record_template()
    state["room"] = {}
    state["challenge"] = {}
    _peaks(state)


static func max_rating(config: Dictionary) -> float:
    return maxf(1.0, float(config.get("ratings", {}).get("max", 100.0)))


static func tiers(config: Dictionary) -> Array:
    return config.get("ratings", {}).get("tiers", [])


## The tier of `value` with no history (highest tier whose min <= value).
static func tier_for(value: float, config: Dictionary) -> int:
    var result := 0
    var list: Array = tiers(config)
    for i in range(list.size()):
        if value >= float(list[i].get("min", 0)):
            result = i
    return result


## The tier after a change to `value` from `current`: rising follows the
## mins; falling waits until the value is `tier_down_margin` below the
## current tier's min (no flicker at a boundary).
static func next_tier(value: float, current: int, config: Dictionary) -> int:
    var raw: int = tier_for(value, config)
    if raw >= current:
        return raw
    var margin: float = float(config.get("ratings", {}).get("tier_down_margin", 0.0))
    var list: Array = tiers(config)
    var tier: int = current
    while tier > raw and value < float(list[tier].get("min", 0)) - margin:
        tier -= 1
    return tier


static func tier_name(index: int, config: Dictionary) -> String:
    var list: Array = tiers(config)
    if list.is_empty():
        return ""
    return String(list[clampi(index, 0, list.size() - 1)].get("name", ""))


static func tier_color(index: int, config: Dictionary) -> Color:
    var list: Array = tiers(config)
    if list.is_empty():
        return Color.WHITE
    return Color(String(list[clampi(index, 0, list.size() - 1)].get("color", "#ffffff")))


## Gain multiplier for `combo` style events in a row.
static func multiplier(combo: int, config: Dictionary) -> float:
    var settings: Dictionary = config.get("ratings", {}).get("combo", {})
    var mult: float = 1.0 + float(settings.get("step", 0.1)) * float(maxi(0, combo - 1))
    return clampf(mult, 1.0, float(settings.get("max_mult", 2.5)))


## Base points of style `kind` (0 when unknown).
static func points_for(kind: String, config: Dictionary) -> float:
    return maxf(0.0, float(config.get("style", {}).get("events", {}).get(kind, 0.0)))


## Scores one style event of `kind` (`scale` multiplies its base points, e.g.
## extra kills of a multi-kill): the combo grows by 1 and its timer restarts,
## the gain is points x multiplier, the meter clamps at max. Returns
## {kind, points, combo, multiplier, before, after, tier_before, tier}.
static func score(state: Dictionary, kind: String, config: Dictionary, scale: float = 1.0) -> Dictionary:
    var combo: int = int(state.get("combo", 0)) + 1
    state["combo"] = combo
    state["combo_left"] = float(config.get("ratings", {}).get("combo", {}).get("window", 2.5))
    state["since_style"] = 0.0
    var mult: float = multiplier(combo, config)
    var points: float = points_for(kind, config) * maxf(0.0, scale) * mult
    var result: Dictionary = _set_rating(state, float(state["rating"]) + points, config)
    result.merge({"kind": kind, "points": points, "combo": combo, "multiplier": mult})
    for record in [state["floor"], state["run"]]:
        record["counts"][kind] = int(record["counts"].get(kind, 0)) + 1
        record["styles"] = int(record["styles"]) + 1
        record["best_combo"] = maxi(int(record["best_combo"]), combo)
    return result


## Taking `amount` damage: the meter drops (base + per_hp x amount, at most
## max; status ticks per_hp x amount only) and the combo resets. Returns the
## same shape as score() plus `drop`.
static func take_damage(state: Dictionary, amount: int, from_status: bool,
        config: Dictionary) -> Dictionary:
    var settings: Dictionary = config.get("ratings", {}).get("damage", {})
    var drop: float = float(settings.get("per_hp", 1.0)) * float(maxi(0, amount))
    if not from_status:
        drop += float(settings.get("base", 0.0))
    drop = minf(drop, float(settings.get("max", 999.0)))
    state["combo"] = 0
    state["combo_left"] = 0.0
    var result: Dictionary = _set_rating(state, float(state["rating"]) - drop, config)
    result["drop"] = drop
    return result


## Decay per second for the situation: calm (no hostiles) or combat, x
## passive_mult while passive. 0 within `delay` seconds of a style event.
static func decay_rate(state: Dictionary, in_combat: bool, passive: bool, config: Dictionary) -> float:
    var settings: Dictionary = config.get("ratings", {}).get("decay", {})
    if float(state.get("since_style", 0.0)) < float(settings.get("delay", 2.0)):
        return 0.0
    var rate: float = float(settings.get("combat_per_second" if in_combat else "calm_per_second", 1.0))
    if in_combat and passive:
        rate *= float(settings.get("passive_mult", 1.0))
    return rate


## True when the crawler plays passively in a fight: no attack for
## passive_idle_seconds while standing still, or no attack while every enemy
## is farther than passive_far_px (`nearest` = distance to the nearest enemy).
static func is_passive(since_attack: float, speed: float, nearest: float, config: Dictionary) -> bool:
    var settings: Dictionary = config.get("ratings", {}).get("decay", {})
    var idle: bool = since_attack >= float(settings.get("passive_idle_seconds", 2.0))
    if not idle:
        return false
    return speed <= float(settings.get("still_speed", 12.0)) \
        or nearest >= float(settings.get("passive_far_px", 180.0))


## One frame: the combo timer runs down (a reset when it expires), then the
## meter decays. Returns the same shape as score() plus `combo_reset`.
static func advance(state: Dictionary, delta: float, in_combat: bool, passive: bool,
        config: Dictionary) -> Dictionary:
    state["since_style"] = float(state.get("since_style", 0.0)) + delta
    var reset := false
    if int(state.get("combo", 0)) > 0:
        state["combo_left"] = float(state["combo_left"]) - delta
        if float(state["combo_left"]) <= 0.0:
            state["combo"] = 0
            state["combo_left"] = 0.0
            reset = true
    var rate: float = decay_rate(state, in_combat, passive, config)
    var result: Dictionary = _set_rating(state, float(state["rating"]) - rate * delta, config)
    result["combo_reset"] = reset
    return result


## A flat change to the meter (challenge boost); same shape as score().
static func boost(state: Dictionary, amount: float, config: Dictionary) -> Dictionary:
    return _set_rating(state, float(state["rating"]) + amount, config)


## Seconds a room clear earns at `tier` (rewards.room_clear_seconds).
static func clear_seconds(tier: int, config: Dictionary) -> float:
    var table: Array = config.get("rewards", {}).get("room_clear_seconds", [])
    if table.is_empty():
        return 0.0
    return maxf(0.0, float(table[clampi(tier, 0, table.size() - 1)]))


## Notes a combat-room clear in the floor record (the show score is the mean).
static func record_room(state: Dictionary, room_id: int) -> void:
    for record in [state["floor"], state["run"]]:
        record["room_ratings"].append({"room": room_id, "rating": snappedf(float(state["rating"]), 0.1),
            "tier": int(state["tier"])})
    var total := 0.0
    var rooms: Array = state["floor"]["room_ratings"]
    for entry in rooms:
        total += float(entry["rating"])
    state["floor"]["score"] = total / float(maxi(1, rooms.size()))


## The end-of-floor ratings bonus for a floor `score`: {tier, credits, pick}.
static func floor_bonus(floor_score: float, config: Dictionary) -> Dictionary:
    var bonus: Dictionary = config.get("rewards", {}).get("floor_bonus", {})
    var tier: int = tier_for(floor_score, config)
    var credits: Array = bonus.get("credits_by_tier", [])
    return {"tier": tier,
        "credits": int(credits[clampi(tier, 0, credits.size() - 1)]) if not credits.is_empty() else 0,
        "pick": tier >= int(bonus.get("pick_min_tier", 99)),
        "table": String(bonus.get("pick_table", ""))}


## Adds `amount` to a numeric key of the floor and run records.
static func bump(state: Dictionary, key: String, amount: float = 1.0) -> void:
    for record in [state["floor"], state["run"]]:
        if record.get(key) is float:
            record[key] = float(record[key]) + amount
        else:
            record[key] = int(record.get(key, 0)) + int(amount)


static func _set_rating(state: Dictionary, value: float, config: Dictionary) -> Dictionary:
    var before: float = float(state["rating"])
    var tier_before: int = int(state["tier"])
    state["rating"] = clampf(value, 0.0, max_rating(config))
    state["tier"] = next_tier(float(state["rating"]), tier_before, config)
    _peaks(state)
    return {"before": before, "after": float(state["rating"]), "tier_before": tier_before,
        "tier": int(state["tier"])}


static func _peaks(state: Dictionary) -> void:
    for record in [state["floor"], state["run"]]:
        record["peak_rating"] = maxf(float(record["peak_rating"]), float(state["rating"]))
        record["peak_tier"] = maxi(int(record["peak_tier"]), int(state["tier"]))
