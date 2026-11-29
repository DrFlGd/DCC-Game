extends RefCounted
## Companion catalogue (res://data/companions.json, schema v1) for the Wave 3E
## follower prototype (D-10, COMBAT_AND_RPG §13). Static loader and validator
## in the style of content/content_db.gd.
##
## Pure logic: no autoloads and no nodes, so tests may preload this script.
## A companion record (keyed by a `cmp_` id):
##   name, description, adaptation_type ("original"), sprite (res:// sheet of
##   5 frames E, S, W, N, downed), frame [w, h], render [w, h], radius (px),
##   hp, hp_per_level (added per crawler level above 1), ac, speed (px/s),
##   return_speed_mult, follow_distance, leash_distance, engage_radius (px from
##   the crawler), stuck_seconds, hit_iframes, scores (six abilities),
##   attacks (enemies.json schema v2 attack records; the prototype supports
##   type "melee": id, telegraph, arc, ability, proficient, range, cooldown,
##   wind_up, recovery, damage_die, damage_bonus, damage_type, knockback),
##   revive {radius, channel_seconds, hp_ratio, auto_seconds (0 = never),
##   on_floor_start}, crawler_buffs {pickup_radius}, lines {spawned, downed,
##   revived, stay, follow} (original announcer text).
## Royal cat rework (companion setting): optional keys, with their defaults
## in code:
##   behaviour       "melee" (default: chase and bite, the Scrap Hound) or
##                   "caster" (follow, perch, fire `missile` attacks at the
##                   nearest visible enemy; companion_ai.gd step_caster)
##   sheet           res:// folder of a generated sprite sheet (sheet.json +
##                   sheet.png); default the hound's characters/companion.
##                   With `sheet` set, `sprite` may be left out.
##   targetable      true (default): enemies may retarget it, bullets hit it,
##                   it can be downed. false: enemies never target it, nothing
##                   damages it, it is never downed (no HP bar, no revive
##                   lines needed).
##   commandable     true (default): hold `interact` toggles stay / follow.
##   perch           {enabled, delay (s the crawler stands still), height (px
##                   above the crawler's feet), side (px toward its right
##                   shoulder)}: casters sit on the crawler's shoulder.
## Attack type "missile" (casters): id, cooldown (s between casts), wind_up
## (cast pose, s), recovery, first_delay (s after a room entry), range (px
## from the companion), damage_min / damage_max (rolled with the companion's
## own RNG), damage_per_depth (added x (depth - 1), floored), damage_type,
## missile_speed (px/s), turn_rate (radians/s of homing), missile_ttl (s),
## max_targets (missiles per volley, one per target).
const RPG = preload("res://scripts/rpg_rules.gd")

const SCHEMA_VERSION := 1
const CATALOGUE_PATH := "res://data/companions.json"
## The default companion (the Companion setting's "cat").
const DEFAULT_ID := "cmp_royal_cat"
const REQUIRED_NUMBERS := ["hp", "ac", "speed", "follow_distance", "leash_distance",
    "engage_radius", "radius"]
const ATTACK_TYPES := ["melee", "missile"]
## Companion behaviours (companion_ai.gd): "melee" chases and bites, "caster"
## follows and fires missiles.
const BEHAVIOURS := ["melee", "caster"]
## The hound's sheet folder, used when a record names no `sheet`.
const DEFAULT_SHEET := "res://assets/characters/companion"
const DAMAGE_TYPES := ["physical", "fire", "toxic", "arcane"]
const LINE_KEYS := ["downed", "revived"]

static var _cache: Dictionary = {}


static func load_catalogue(path: String = CATALOGUE_PATH) -> Dictionary:
    if path == CATALOGUE_PATH and not _cache.is_empty():
        return _cache
    var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
    var result: Dictionary = parsed if parsed is Dictionary else {}
    if path == CATALOGUE_PATH:
        _cache = result
    return result


## The record for `companion_id` (read-only; duplicate to edit), or {}.
static func definition(companion_id: String = DEFAULT_ID) -> Dictionary:
    return load_catalogue().get("companions", {}).get(companion_id, {})


## "melee" (default) or "caster".
static func behaviour(record: Dictionary) -> String:
    return String(record.get("behaviour", "melee"))


## False when enemies never target it and nothing can damage or down it.
static func is_targetable(record: Dictionary) -> bool:
    var value = record.get("targetable", true)
    return not (value is bool) or bool(value)


## Hold-`interact` stay / follow command available (default true).
static func is_commandable(record: Dictionary) -> bool:
    var value = record.get("commandable", true)
    return not (value is bool) or bool(value)


## res:// folder of the record's generated sprite sheet.
static func sheet_path(record: Dictionary) -> String:
    return String(record.get("sheet", DEFAULT_SHEET))


## First attack record (the prototype companion has one bite).
static func primary_attack(record: Dictionary) -> Dictionary:
    var attacks: Array = record.get("attacks", [])
    return attacks[0] if not attacks.is_empty() else {}


## Human-readable problems; empty means valid.
static func validate(catalogue: Dictionary) -> Array[String]:
    var problems: Array[String] = []
    if int(catalogue.get("schema_version", 0)) != SCHEMA_VERSION:
        problems.append("schema_version must be %d" % SCHEMA_VERSION)
    var records = catalogue.get("companions", {})
    if not records is Dictionary or records.is_empty():
        problems.append("companions must be a non-empty dictionary")
        return problems
    for id in records.keys():
        _validate_record(String(id), records[id], problems)
    return problems


static func _validate_record(id: String, data, problems: Array[String]) -> void:
    if not id.begins_with("cmp_"):
        problems.append("%s: ids start with cmp_" % id)
    if not data is Dictionary:
        problems.append("%s: record must be a dictionary" % id)
        return
    for key in ["name", "description"]:
        if String(data.get(key, "")).strip_edges() == "":
            problems.append("%s: %s is required" % [id, key])
    if String(data.get("sprite", "")).strip_edges() == "" and String(data.get("sheet", "")).strip_edges() == "":
        problems.append("%s: sprite or sheet is required" % id)
    var sheet: String = String(data.get("sheet", ""))
    if sheet != "" and not FileAccess.file_exists(sheet.path_join("sheet.json")):
        problems.append("%s: sheet %s has no sheet.json" % [id, sheet])
    if not BEHAVIOURS.has(String(data.get("behaviour", "melee"))):
        problems.append("%s: behaviour must be one of %s" % [id, BEHAVIOURS])
    for key in ["targetable", "commandable"]:
        if data.has(key) and not data[key] is bool:
            problems.append("%s: %s must be true or false" % [id, key])
    var perch = data.get("perch", {})
    if not perch is Dictionary:
        problems.append("%s: perch must be a dictionary" % id)
    elif bool(perch.get("enabled", false)) and (float(perch.get("delay", 0)) <= 0.0
            or float(perch.get("height", -1)) < 0.0):
        problems.append("%s: perch.delay must be positive and perch.height >= 0" % id)
    if String(data.get("adaptation_type", "original")) != "original":
        problems.append("%s: companions must be original content" % id)
    var sprite: String = String(data.get("sprite", ""))
    if sprite != "" and not FileAccess.file_exists(sprite):
        problems.append("%s: sprite %s does not exist" % [id, sprite])
    for key in REQUIRED_NUMBERS:
        if not (data.get(key) is float or data.get(key) is int) or float(data[key]) <= 0.0:
            problems.append("%s: %s must be a positive number" % [id, key])
    if float(data.get("leash_distance", 0)) <= float(data.get("follow_distance", 0)):
        problems.append("%s: leash_distance must exceed follow_distance" % id)
    var scores = data.get("scores", {})
    if not scores is Dictionary:
        problems.append("%s: scores must be a dictionary" % id)
    else:
        for ability in RPG.ABILITIES:
            if not scores.has(ability):
                problems.append("%s: scores.%s is missing" % [id, ability])
    var attacks = data.get("attacks", [])
    if not attacks is Array or attacks.is_empty():
        problems.append("%s: needs at least one attack" % id)
    else:
        for attack in attacks:
            _validate_attack(id, attack, problems)
        var first = attacks[0]
        var caster: bool = String(data.get("behaviour", "melee")) == "caster"
        if first is Dictionary and caster != (String(first.get("type", "")) == "missile"):
            problems.append("%s: a caster's first attack is a missile, a melee companion's is not" % id)
    var revive = data.get("revive", {})
    if not revive is Dictionary:
        problems.append("%s: revive must be a dictionary" % id)
    else:
        if float(revive.get("radius", 0)) <= 0.0 or float(revive.get("channel_seconds", 0)) <= 0.0:
            problems.append("%s: revive.radius and revive.channel_seconds must be positive" % id)
        var ratio: float = float(revive.get("hp_ratio", 0))
        if ratio <= 0.0 or ratio > 1.0:
            problems.append("%s: revive.hp_ratio must be in (0, 1]" % id)
        if float(revive.get("auto_seconds", 0)) < 0.0:
            problems.append("%s: revive.auto_seconds must be >= 0" % id)
    var lines = data.get("lines", {})
    # An untargetable companion is never downed: it needs a spawn line instead.
    var needed: Array = ["spawned"] if data.get("targetable", true) is bool \
        and not bool(data.get("targetable", true)) else LINE_KEYS
    for key in needed:
        var entries = lines.get(key, []) if lines is Dictionary else []
        if not entries is Array or entries.is_empty():
            problems.append("%s: lines.%s needs at least one line" % [id, key])
            continue
        for line in entries:
            if not line is String or String(line).strip_edges() == "":
                problems.append("%s: lines.%s holds an empty line" % [id, key])


static func _validate_attack(id: String, attack, problems: Array[String]) -> void:
    if not attack is Dictionary:
        problems.append("%s: attacks hold dictionaries" % id)
        return
    var label: String = "%s.%s" % [id, String(attack.get("id", "?"))]
    if String(attack.get("id", "")) == "":
        problems.append("%s: attack id is required" % label)
    if not ATTACK_TYPES.has(String(attack.get("type", ""))):
        problems.append("%s: type must be one of %s" % [label, ATTACK_TYPES])
    if not RPG.ABILITIES.has(String(attack.get("ability", "STR"))):
        problems.append("%s: unknown ability" % label)
    if not DAMAGE_TYPES.has(String(attack.get("damage_type", "physical"))):
        problems.append("%s: unknown damage_type" % label)
    var positive: Array = ["range", "cooldown", "damage_die"]
    if String(attack.get("type", "")) == "missile":
        positive = ["range", "cooldown", "damage_max", "missile_speed", "missile_ttl"]
        for key in ["damage_min", "damage_per_depth", "turn_rate", "first_delay"]:
            if float(attack.get(key, 0)) < 0.0:
                problems.append("%s: %s must be >= 0" % [label, key])
        if float(attack.get("damage_min", 0)) > float(attack.get("damage_max", 0)):
            problems.append("%s: damage_min must not exceed damage_max" % label)
        if not (attack.get("max_targets", 1) is float or attack.get("max_targets", 1) is int) \
                or int(attack.get("max_targets", 1)) < 1:
            problems.append("%s: max_targets must be at least 1" % label)
    for key in positive:
        if float(attack.get(key, 0)) <= 0.0:
            problems.append("%s: %s must be positive" % [label, key])
    for key in ["wind_up", "recovery", "knockback"]:
        if float(attack.get(key, 0)) < 0.0:
            problems.append("%s: %s must be >= 0" % [label, key])
