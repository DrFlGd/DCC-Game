extends RefCounted
## Level-up perk offers (gameplay rework PR 6, COMBAT_AND_RPG §11): the
## pick-1-of-3 cards that replaced the stat allocation screen. Pure static
## rules over plain data, no autoloads, so tests and tools call them directly.
##
## offer(db, rules, state) -> Array of cards, seeded only by (run seed, level,
## reroll index) through seed_for(): never RunState.rng, so a reroll or a
## different pick never shifts combat dice, and a replayed run sees the same
## cards for the same choices.
##
## `rules` is prototype_rules.json `perks`; `state` holds:
##   run_seed, level, depth, reroll (0 for the first offer), passives
##   ([{id, count}]), skills ([{id, name, rank, next}] learnable now),
##   scores ({STR..CHA}), score_cap.
##
## Card shapes (every card has kind, id, name, rarity, tags, lines):
##   perk:  id (a passive item), description, completes / advances (synergy
##          names), stack (owned count after the pick) and stack_max
##   stats: package ({ability: points}), id "stats:<index>"
##   skill: id (skill id), rank (the rank it grants)
## Card rolls, per card: r < stat_card_chance -> a stat package (one per
## offer), r < stat + skill_card_chance -> a skill rank (one per offer, only
## when one is learnable), otherwise a perk drawn without replacement with
## weight = rarity_weights[rarity] x (1 + tag_match x matching owned tags) x
## synergy_complete (completes a synergy) or synergy_advance (brings one
## within a perk). No perk left: a stat package instead.
const ContentDB = preload("res://scripts/content/content_db.gd")
const Synergies = preload("res://scripts/content/synergies.gd")

const ABILITIES := ["STR", "DEX", "CON", "INT", "WIS", "CHA"]
const DEFAULTS := {"cards": 3, "stat_card_chance": 0.12, "skill_card_chance": 0.12,
    "rarity_weights": {"common": 6.0, "uncommon": 4.0, "rare": 2.0, "sponsored": 0.6,
        "epic": 0.5, "legendary": 0.2},
    "tag_match": 1.0, "synergy_complete": 2.5, "synergy_advance": 1.3, "reroll_cost": 10,
    "reroll_cost_per_depth": 5, "rerolls_per_level": 1,
    "stat_packages": [{"STR": 2, "CON": 1}, {"DEX": 2, "CON": 1}]}


static func rules_of(config: Dictionary) -> Dictionary:
    var result: Dictionary = DEFAULTS.duplicate(true)
    result.merge(config.get("perks", {}), true)
    return result


## The offer seed for (run seed, level, reroll index).
static func seed_for(run_seed: int, level: int, reroll: int) -> int:
    return hash("perk:%d:%d:%d" % [run_seed, level, reroll])


## Credits one reroll costs at `depth`.
static func reroll_cost(rules: Dictionary, depth: int) -> int:
    return maxi(0, int(rules.get("reroll_cost", 10))
        + int(rules.get("reroll_cost_per_depth", 5)) * maxi(0, depth - 1))


## Owned count of passive `id` in `passives`.
static func owned_count(passives: Array, id: String) -> int:
    for entry in passives:
        var key: String = String(entry.get("id", "")) if entry is Dictionary else String(entry)
        if key == id:
            return int(entry.get("count", 1)) if entry is Dictionary else 1
    return 0


## Every perk that could be offered at `depth`: lootable passives (PERK_TAGS
## tags, not no_loot) at or below their min_depth and under stack_max.
static func candidates(db: Dictionary, passives: Array, depth: int) -> Array[String]:
    var result: Array[String] = []
    for record in db.get("items", []):
        if String(record.get("kind", "")) != "passive" or Array(record.get("tags", [])).has("no_loot"):
            continue
        if int(record.get("min_depth", 1)) > depth:
            continue
        var id: String = String(record["id"])
        if owned_count(passives, id) >= maxi(1, int(record.get("stack_max", 1))):
            continue
        result.append(id)
    return result


## Build tags (ContentDB.PERK_TAGS) of the owned passives, with counts.
static func owned_tags(passives: Array, db: Dictionary) -> Dictionary:
    var result: Dictionary = {}
    for entry in passives:
        var id: String = String(entry.get("id", "")) if entry is Dictionary else String(entry)
        var record: Dictionary = ContentDB.item(id, db)
        for tag in record.get("tags", []):
            if ContentDB.PERK_TAGS.has(String(tag)):
                result[String(tag)] = int(result.get(String(tag), 0)) + 1
    return result


## Offer weight of perk `id` for the owned `passives` (see the class comment).
static func weight(db: Dictionary, rules: Dictionary, passives: Array, id: String,
        tags_owned: Dictionary = {}) -> float:
    var record: Dictionary = ContentDB.item(id, db)
    var rarity: String = String(record.get("rarity", "common"))
    var value: float = maxf(0.0, float(rules.get("rarity_weights", {}).get(rarity, 1.0)))
    if tags_owned.is_empty():
        tags_owned = owned_tags(passives, db)
    var matches := 0
    for tag in record.get("tags", []):
        if tags_owned.has(String(tag)):
            matches += 1
    value *= 1.0 + float(rules.get("tag_match", 1.0)) * float(matches)
    if not Synergies.completes(passives, id, db).is_empty():
        value *= float(rules.get("synergy_complete", 2.5))
    elif not Synergies.advances(passives, id, db).is_empty():
        value *= float(rules.get("synergy_advance", 1.3))
    return value


## The cards for `state` (see the class comment).
static func offer(db: Dictionary, rules: Dictionary, state: Dictionary) -> Array:
    var rng := RandomNumberGenerator.new()
    rng.seed = seed_for(int(state.get("run_seed", 0)), int(state.get("level", 1)),
        int(state.get("reroll", 0)))
    var passives: Array = state.get("passives", [])
    var pool: Array[String] = candidates(db, passives, int(state.get("depth", 1)))
    var tags_owned: Dictionary = owned_tags(passives, db)
    var skills: Array = state.get("skills", [])
    var cards: Array = []
    var stat_used := false
    var skill_used := false
    var stat_chance: float = float(rules.get("stat_card_chance", 0.12))
    var skill_chance: float = float(rules.get("skill_card_chance", 0.12))
    for _i in range(maxi(1, int(rules.get("cards", 3)))):
        var roll: float = rng.randf()
        if roll < stat_chance and not stat_used:
            cards.append(_stat_card(rules, state, rng))
            stat_used = true
            continue
        if roll < stat_chance + skill_chance and not skill_used and not skills.is_empty():
            cards.append(_skill_card(skills[rng.randi_range(0, skills.size() - 1)]))
            skill_used = true
            continue
        var id: String = _draw(db, rules, passives, pool, tags_owned, rng)
        if id == "":
            cards.append(_stat_card(rules, state, rng, stat_used))
            stat_used = true
            continue
        pool.erase(id)
        cards.append(perk_card(db, passives, id))
    return cards


static func _draw(db: Dictionary, rules: Dictionary, passives: Array, pool: Array[String],
        tags_owned: Dictionary, rng: RandomNumberGenerator) -> String:
    var total := 0.0
    var weights: Array[float] = []
    for id in pool:
        var w: float = weight(db, rules, passives, id, tags_owned)
        weights.append(w)
        total += w
    if total <= 0.0:
        return ""
    var pick: float = rng.randf() * total
    for i in range(pool.size()):
        pick -= weights[i]
        if pick < 0.0:
            return pool[i]
    return pool[pool.size() - 1]


## The card view of perk `id` for the owned `passives`.
static func perk_card(db: Dictionary, passives: Array, id: String) -> Dictionary:
    var record: Dictionary = ContentDB.item(id, db)
    var completes: Array = []
    for syn in Synergies.completes(passives, id, db):
        completes.append(String(ContentDB.synergy(syn, db).get("name", syn)))
    var advances: Array = []
    if completes.is_empty():
        for syn in Synergies.advances(passives, id, db):
            advances.append(String(ContentDB.synergy(syn, db).get("name", syn)))
    var tags: Array = []
    for tag in record.get("tags", []):
        if ContentDB.PERK_TAGS.has(String(tag)):
            tags.append(String(tag))
    var lines: Array = []
    for effect_id in record.get("effects", []):
        var text: String = String(ContentDB.effect(String(effect_id), db).get("description", ""))
        if text != "":
            lines.append(text)
    return {"kind": "perk", "id": id, "name": String(record.get("name", id)),
        "rarity": String(record.get("rarity", "common")), "tags": tags,
        "description": String(record.get("description", "")), "lines": lines,
        "completes": completes, "advances": advances,
        "stack": owned_count(passives, id) + 1, "stack_max": maxi(1, int(record.get("stack_max", 1)))}


static func _stat_card(rules: Dictionary, state: Dictionary, rng: RandomNumberGenerator,
        fallback_used: bool = false) -> Dictionary:
    var packages: Array = rules.get("stat_packages", [])
    if packages.is_empty():
        packages = DEFAULTS["stat_packages"]
    var index: int = rng.randi_range(0, packages.size() - 1)
    var package: Dictionary = packages[index]
    var scores: Dictionary = state.get("scores", {})
    var cap: int = int(state.get("score_cap", 20))
    var parts: PackedStringArray = []
    var lines: Array = []
    for ability in ABILITIES:
        if not package.has(ability):
            continue
        parts.append("+%d %s" % [int(package[ability]), ability])
        var now: int = int(scores.get(ability, 10))
        lines.append("%s %d -> %d" % [ability, now, mini(cap, now + int(package[ability]))])
    return {"kind": "stats", "id": "stats:%d" % index, "name": "Training Montage",
        "rarity": "common", "tags": [], "package": package.duplicate(),
        "description": "  ".join(parts), "lines": lines, "completes": [], "advances": [],
        "fallback": fallback_used}


static func _skill_card(entry: Dictionary) -> Dictionary:
    var rank: int = int(entry.get("rank", 0)) + 1
    return {"kind": "skill", "id": String(entry["id"]), "name": String(entry.get("name", entry["id"])),
        "rarity": "uncommon", "tags": [], "rank": rank,
        "description": String(entry.get("description", "")),
        "lines": Array(entry.get("next", [])).duplicate(), "completes": [], "advances": []}
