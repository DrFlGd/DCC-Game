extends RefCounted
## Room-clear rewards (gameplay rework PR 4): one seeded roll per cleared
## combat room on top of the flat credits.room_clear grant. prototype_rules.json
## `room_rewards` holds the weights per room kind (nothing, credits, health,
## consumable, choice) and the amounts; ItemSystem places the result where the
## last enemy fell.
##
## roll() returns {reward, credits, health, ids}:
##   nothing     -
##   credits     credits [min, max] + credits_per_depth per floor below 1
##   health      a health orb of health_ratio x max HP (at least health_min)
##   consumable  ids = one roll of consumable_table
##   choice      ids = two different items of choice_table ("pick 1 of 2")
## Seeded by LootRules.seed_for("room_reward", floor seed, depth, room id), so
## the same room always yields the same reward; never touches RunState.rng.
## Pure module: no autoload references, safe to preload from tests.
const LootRules = preload("res://scripts/content/loot_rules.gd")

const REWARDS := ["nothing", "credits", "health", "consumable", "choice"]
const DEFAULTS := {
    "kinds": {"normal": {"nothing": 30, "credits": 30, "health": 17, "consumable": 15, "choice": 8}},
    "credits": [4, 8], "credits_per_depth": 2, "health_ratio": 0.3, "health_min": 4,
    "consumable_table": "room_consumable", "choice_table": "room_choice"
}


static func rules(config: Dictionary) -> Dictionary:
    var merged: Dictionary = DEFAULTS.duplicate(true)
    merged.merge(config.get("room_rewards", {}), true)
    return merged


## The reward of clearing room `room_id` of `kind` (see the header).
static func roll(db: Dictionary, reward_rules: Dictionary, kind: String, seed_value: int,
        depth: int, room_id: int, max_hp: int) -> Dictionary:
    var result := {"reward": "nothing", "credits": 0, "health": 0, "ids": []}
    var weights: Dictionary = reward_rules.get("kinds", {}).get(kind, {})
    var total := 0.0
    for key in REWARDS:
        total += maxf(0.0, float(weights.get(key, 0.0)))
    if total <= 0.0:
        return result
    var rng := RandomNumberGenerator.new()
    rng.seed = LootRules.seed_for("room_reward", seed_value, depth, room_id, 0)
    var pick: float = rng.randf() * total
    var reward := "nothing"
    for key in REWARDS:
        var weight: float = maxf(0.0, float(weights.get(key, 0.0)))
        if weight <= 0.0:
            continue
        reward = key
        if pick < weight:
            break
        pick -= weight
    result["reward"] = reward
    match reward:
        "credits":
            var span: Array = reward_rules.get("credits", [4, 8])
            result["credits"] = rng.randi_range(int(span[0]), int(span[1])) \
                + maxi(0, depth - 1) * int(reward_rules.get("credits_per_depth", 2))
        "health":
            result["health"] = maxi(int(reward_rules.get("health_min", 4)),
                int(ceil(float(max_hp) * float(reward_rules.get("health_ratio", 0.3)))))
        "consumable":
            result["ids"] = Array(LootRules.roll(db, String(reward_rules.get("consumable_table",
                "room_consumable")), seed_value, depth, room_id, 0))
        "choice":
            result["ids"] = Array(LootRules.roll(db, String(reward_rules.get("choice_table",
                "room_choice")), seed_value, depth, room_id, 0))
    if (reward == "consumable" or reward == "choice") and Array(result["ids"]).is_empty():
        result["reward"] = "nothing"
    return result
