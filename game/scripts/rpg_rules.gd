extends RefCounted
## Six-ability d20 prototype influenced by the D&D 5e SRD's basic conventions.
## Not a claim of complete tabletop rules compatibility.
const ABILITIES := ["STR", "DEX", "CON", "INT", "WIS", "CHA"]
# Cumulative XP to reach levels 1..20.
const XP_THRESHOLDS := [0, 300, 900, 2700, 6500, 14000, 23000, 34000,
    48000, 64000, 85000, 100000, 120000, 140000, 165000, 195000,
    225000, 265000, 305000, 355000]

static func modifier(score: int) -> int:
    return int(floorf((float(score) - 10.0) / 2.0))

static func level_for_xp(total_xp: int) -> int:
    var level := 1
    for index in range(XP_THRESHOLDS.size()):
        if total_xp >= int(XP_THRESHOLDS[index]):
            level = index + 1
    return level

static func next_level_xp(level: int) -> int:
    return int(XP_THRESHOLDS[clampi(level, 1, 19)]) if level < 20 else -1

static func proficiency(level: int) -> int:
    return 2 + int(floorf(float(clampi(level, 1, 20) - 1) / 4.0))

static func armor_class(scores: Dictionary, bonus: int = 0) -> int:
    return 10 + modifier(int(scores.get("DEX", 10))) + bonus

static func attack_bonus(scores: Dictionary, ability: String, level: int, proficient: bool = true) -> int:
    return modifier(int(scores.get(ability, 10))) + (proficiency(level) if proficient else 0)

## Legacy d20-vs-AC check (hit or miss). Player and enemy attacks no longer
## use it (gameplay rework PR 3: hits always land, see resolve_attack); kept
## for content tools and old callers.
static func roll_to_hit(rng: RandomNumberGenerator, bonus: int, target_ac: int) -> Dictionary:
    var d20: int = rng.randi_range(1, 20)
    return {"d20": d20, "total": d20 + bonus,
        "critical": d20 == 20, "hit": d20 == 20 or (d20 != 1 and d20 + bonus >= target_ac)}


## The PR 3 hit rule: an attack whose hitbox touched its target always lands.
## One d20 is rolled (one RNG draw, like roll_to_hit) and decides only how well:
##   critical  natural roll >= 21 - crit_range (crit_range 1 = natural 20 only);
##             the damage dice are doubled;
##   graze     not a critical, and the natural roll is 1 or d20 + bonus < AC:
##             the damage is multiplied by the graze multiplier (minimum 1);
##   full      otherwise.
## Returns {d20, total, critical, graze, hit (always true)}.
static func resolve_attack(rng: RandomNumberGenerator, bonus: int, target_ac: int,
        crit_range: int = 1) -> Dictionary:
    var d20: int = rng.randi_range(1, 20)
    var critical: bool = d20 >= 21 - clampi(crit_range, 1, 20)
    var graze: bool = not critical and (d20 == 1 or d20 + bonus < target_ac)
    return {"d20": d20, "total": d20 + bonus, "critical": critical, "graze": graze, "hit": true}


## Damage after the graze rule: floor(damage x mult), never below 1.
static func graze_damage(damage: int, mult: float = 0.5) -> int:
    return maxi(1, int(floorf(float(damage) * mult)))


## Faces of the d20 that crit: `base` (1 = natural 20) plus `per_mod` per
## positive DEX modifier plus `bonus` (the `crit_range` stat from items),
## clamped to 1..`cap`. DEX 14 (+2) with the defaults crits on 18-20.
static func crit_range(scores: Dictionary, bonus: int = 0, rules: Dictionary = {}) -> int:
    var dex: int = maxi(0, modifier(int(scores.get("DEX", 10))))
    var faces: int = int(rules.get("crit_range_base", 1)) \
        + int(floorf(float(dex) * float(rules.get("crit_range_per_dex_mod", 1.0)))) + bonus
    return clampi(faces, 1, int(rules.get("crit_range_max", 6)))


static func roll_damage(rng: RandomNumberGenerator, die: int, bonus: int, critical: bool) -> int:
    var total: int = rng.randi_range(1, maxi(1, die))
    if critical:
        total += rng.randi_range(1, maxi(1, die))
    return maxi(1, total + bonus)

static func player_base_scores() -> Dictionary:
    return {"STR": 14, "DEX": 14, "CON": 14, "INT": 10, "WIS": 12, "CHA": 10}

static func player_hp_at_level(level: int, scores: Dictionary) -> int:
    var con_mod: int = modifier(int(scores.get("CON", 10)))
    return maxi(1, 10 + con_mod + (clampi(level, 1, 20) - 1) * maxi(1, 6 + con_mod))

static func player_progression(total_xp: int, scores: Dictionary) -> Dictionary:
    var level: int = level_for_xp(total_xp)
    return {"level": level, "xp": total_xp, "next_xp": next_level_xp(level),
        "proficiency": proficiency(level), "max_hp": player_hp_at_level(level, scores),
        "ac": armor_class(scores)}


## Prototype level-up allocation: 2 freely assigned ability points per level by
## default, not the class-specific ASI schedule of tabletop D&D.
static func validate_allocation(scores: Dictionary, allocation: Dictionary,
        available_points: int, score_cap: int = 20) -> bool:
    if available_points < 0:
        return false
    var total := 0
    for key in allocation.keys():
        if not ABILITIES.has(String(key)):
            return false
    for ability in ABILITIES:
        var points: int = int(allocation.get(ability, 0))
        if points < 0 or int(scores.get(ability, 10)) + points > score_cap:
            return false
        total += points
    return total == available_points


static func apply_allocation(scores: Dictionary, allocation: Dictionary,
        available_points: int, score_cap: int = 20) -> Dictionary:
    if not validate_allocation(scores, allocation, available_points, score_cap):
        return {}
    var changed: Dictionary = scores.duplicate(true)
    for ability in ABILITIES:
        changed[ability] = int(changed.get(ability, 10)) + int(allocation.get(ability, 0))
    return changed
