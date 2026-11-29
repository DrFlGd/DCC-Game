extends RefCounted
## Synergies (gameplay rework PR 6, CONTENT_RULES §9): named bonuses that switch
## on while the crawler holds perks covering every build tag a synergy
## `requires` (data/content/synergies.json). Each required tag must be covered
## by a *different* perk, so one perk tagged projectile + explosive does not
## complete Powder Keg on its own: two perks do. Stacks of one perk count once.
## Pure functions over an owned-passives list ([{id, count}], the inventory
## shape) and a ContentDB database; no autoloads, so tests preload it.
## Active synergies join the loadout as entries with id `syn_...`
## (Loadout.owned), so their effects run through the standard effect model.
const ContentDB = preload("res://scripts/content/content_db.gd")


## Build tags (ContentDB.PERK_TAGS) of each distinct owned perk, in list order.
static func tag_sets(passives: Array, db: Dictionary = {}) -> Array:
    var result: Array = []
    var seen: Dictionary = {}
    for entry in passives:
        var id: String = String(entry.get("id", "")) if entry is Dictionary else String(entry)
        if id == "" or seen.has(id):
            continue
        seen[id] = true
        var tags: Array = []
        for tag in ContentDB.item(id, db).get("tags", []):
            if ContentDB.PERK_TAGS.has(String(tag)):
                tags.append(String(tag))
        if not tags.is_empty():
            result.append(tags)
    return result


## True when every tag in `requires` can be given its own perk from
## `sets` (a tiny bipartite match; requires has at most 3 tags).
static func covers(requires: Array, sets: Array) -> bool:
    return _assign(requires, 0, sets, {})


static func _assign(requires: Array, index: int, sets: Array, used: Dictionary) -> bool:
    if index >= requires.size():
        return true
    for i in range(sets.size()):
        if used.has(i) or not Array(sets[i]).has(String(requires[index])):
            continue
        used[i] = true
        if _assign(requires, index + 1, sets, used):
            return true
        used.erase(i)
    return false


## Ids of the active synergies, in synergies.json order.
static func active(passives: Array, db: Dictionary = {}) -> Array[String]:
    var source: Dictionary = db if not db.is_empty() else ContentDB.default_db()
    var sets: Array = tag_sets(passives, source)
    var result: Array[String] = []
    for record in source.get("synergies", []):
        if covers(Array(record.get("requires", [])), sets):
            result.append(String(record["id"]))
    return result


## Synergies that are off with `passives` and would switch on with perk
## `candidate` added (the level-up card's "completes:" hint).
static func completes(passives: Array, candidate: String, db: Dictionary = {}) -> Array[String]:
    var before: Array[String] = active(passives, db)
    var with_candidate: Array = passives.duplicate(true)
    with_candidate.append({"id": candidate, "count": 1})
    var result: Array[String] = []
    for id in active(with_candidate, db):
        if not before.has(id):
            result.append(id)
    return result


## Synergies the candidate brings within one perk of switching on (it covers
## one more of their tags but they still miss one): the "builds toward:" hint.
static func advances(passives: Array, candidate: String, db: Dictionary = {}) -> Array[String]:
    var source: Dictionary = db if not db.is_empty() else ContentDB.default_db()
    var result: Array[String] = []
    var before: Array = tag_sets(passives, source)
    var after_list: Array = passives.duplicate(true)
    after_list.append({"id": candidate, "count": 1})
    var after: Array = tag_sets(after_list, source)
    for record in source.get("synergies", []):
        var requires: Array = record.get("requires", [])
        if covers(requires, after):
            continue
        if _covered_count(requires, after) > _covered_count(requires, before) \
                and _covered_count(requires, after) == requires.size() - 1:
            result.append(String(record["id"]))
    return result


## The most required tags a distinct-perk assignment can cover.
static func _covered_count(requires: Array, sets: Array) -> int:
    var best := 0
    var count: int = requires.size()
    for mask in range(1, 1 << count):
        var subset: Array = []
        for i in range(count):
            if mask & (1 << i):
                subset.append(requires[i])
        if subset.size() > best and covers(subset, sets):
            best = subset.size()
    return best


## View model for the pause menu's synergy list: one entry per synergy,
## {id, name, description, requires, active, have (tags covered), missing}.
static func describe(passives: Array, db: Dictionary = {}) -> Array:
    var source: Dictionary = db if not db.is_empty() else ContentDB.default_db()
    var sets: Array = tag_sets(passives, source)
    var owned: Dictionary = {}
    for tags in sets:
        for tag in tags:
            owned[tag] = true
    var result: Array = []
    for record in source.get("synergies", []):
        var requires: Array = record.get("requires", [])
        var have: Array = []
        var missing: Array = []
        for tag in requires:
            if owned.has(String(tag)):
                have.append(String(tag))
            else:
                missing.append(String(tag))
        result.append({"id": String(record["id"]), "name": String(record.get("name", "")),
            "description": String(record.get("description", "")), "requires": requires.duplicate(),
            "active": covers(requires, sets), "have": have, "missing": missing})
    return result
