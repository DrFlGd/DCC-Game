extends RefCounted
## Sponsor challenges (gameplay rework PR 5, RATINGS_AND_SPONSORS.md §5):
## pure rules for posting a challenge when the crawler walks into a combat
## room and for validating it against the room's events.
##
## A challenge instance is {id (the type), text, target, progress, status
## ("active" | "success" | "failed"), elapsed, room_id}. observe() folds one
## event into it and returns the new status; a challenge resolves once.
##
## Events (dictionaries with a "type"):
##   kill {melee, explosive, critical}   player_fired   player_damaged
##   dodged   close_dodge   combo {combo}   multi_kill {count}
##   tick {elapsed}   room_cleared {elapsed}   left_room
## Types and their rules:
##   melee_only       fail on player_fired; success on room_cleared
##   no_damage        fail on player_damaged; success on room_cleared
##   no_dodge         fail on dodged; success on room_cleared
##   speed_clear      fail once elapsed > target; success on room_cleared in time
##   explosion_kills  success at `target` explosive kills; fail on room_cleared
##   crit_kills       success at `target` critical kills; fail on room_cleared
##   combo            success at a `target` combo; fail on room_cleared
##   multi_kill       success on a multi-kill of `target`; fail on room_cleared
##   close_calls      success at `target` close dodges; fail on room_cleared
## Any active challenge fails on left_room.
## Gameplay rework PR 7, boss sponsor challenges (posted in every boss room
## from the boss's bosses.json `challenges`, roll_boss()):
##   boss_no_hit_phase   success on boss_phase_end {no_hit}; fail on room_cleared
##   boss_speed_phase    resolves on the first boss_phase_end {phase 0}:
##                       success when its `seconds` <= target
##   boss_dodges         success at `target` boss_pattern {clean} events
##   boss_melee_finish   success on kill {boss, melee}; fail on room_cleared
const BOSS_TYPES := ["boss_no_hit_phase", "boss_speed_phase", "boss_dodges", "boss_melee_finish"]
const TYPES := ["melee_only", "no_damage", "no_dodge", "speed_clear", "explosion_kills",
    "crit_kills", "combo", "multi_kill", "close_calls"]
## Types that only succeed on the room clear (the rest can win mid-fight).
const CLEAR_TYPES := ["melee_only", "no_damage", "no_dodge", "speed_clear"]


## Every problem in the `challenges` block; empty means valid.
static func validate(config: Dictionary) -> Array[String]:
    var problems: Array[String] = []
    var block: Dictionary = config.get("challenges", {})
    var chance: float = float(block.get("chance", -1.0))
    if chance < 0.0 or chance > 1.0:
        problems.append("challenges.chance must be in [0, 1]")
    var ids: Dictionary = {}
    for entry in block.get("types", []):
        var id: String = String(entry.get("id", ""))
        if not TYPES.has(id):
            problems.append("challenges: unknown type '%s'" % id)
        if ids.has(id):
            problems.append("challenges: duplicate type '%s'" % id)
        ids[id] = true
        if String(entry.get("text", "")).is_empty():
            problems.append("challenges.%s needs text" % id)
        if float(entry.get("weight", 0.0)) <= 0.0:
            problems.append("challenges.%s weight must be > 0" % id)
        if "{target}" in String(entry.get("text", "")) and not entry.has("target"):
            problems.append("challenges.%s uses {target} without a target" % id)
    if ids.size() < 6:
        problems.append("challenges: at least 6 types (has %d)" % ids.size())
    return problems


## Seed for the challenge roll of room `room_id` on a floor.
static func seed_for(floor_seed: int, depth: int, room_id: int) -> int:
    return int(hash("challenge:%d:%d:%d" % [floor_seed, depth, room_id]))


## Rolls the challenge for a room (deterministic for floor seed, depth and
## room). `room` describes the room: {kind, explosives (count), foes (total
## enemies across waves)}. Returns {} when no sponsor posts one (the
## `chance` roll fails, the kind is not eligible, or no type fits).
static func roll(config: Dictionary, floor_seed: int, depth: int, room_id: int,
        room: Dictionary) -> Dictionary:
    var block: Dictionary = config.get("challenges", {})
    if not Array(block.get("kinds", [])).has(String(room.get("kind", ""))):
        return {}
    var rng := RandomNumberGenerator.new()
    rng.seed = seed_for(floor_seed, depth, room_id)
    if rng.randf() >= float(block.get("chance", 0.0)):
        return {}
    var pool: Array = []
    var total := 0.0
    for entry in block.get("types", []):
        if not eligible(entry, room):
            continue
        pool.append(entry)
        total += float(entry.get("weight", 1.0))
    if pool.is_empty():
        return {}
    var pick: float = rng.randf() * total
    var chosen: Dictionary = pool.back()
    for entry in pool:
        pick -= float(entry.get("weight", 1.0))
        if pick < 0.0:
            chosen = entry
            break
    return make(chosen, depth, room_id)


## PR 7: the sponsor challenge of a boss room: one of the boss script's
## `challenges` (seeded like roll(), always posted). Carries `sponsor`.
static func roll_boss(entries: Array, floor_seed: int, depth: int, room_id: int) -> Dictionary:
    if entries.is_empty():
        return {}
    var rng := RandomNumberGenerator.new()
    rng.seed = seed_for(floor_seed, depth, room_id) + 7
    var entry: Dictionary = entries[rng.randi_range(0, entries.size() - 1)]
    var made: Dictionary = make(entry, depth, room_id)
    # Boss script entries name their rule with `type` (one of BOSS_TYPES).
    made["id"] = String(entry.get("type", entry.get("id", "")))
    # Boss targets are absolute (seconds, dodges); depth does not scale them.
    if not entry.get("target", 0) is Array:
        made["target"] = int(entry.get("target", 0))
        made["text"] = String(entry.get("text", "")).replace("{target}", str(made["target"]))
    made["sponsor"] = String(entry.get("sponsor", ""))
    made["boss"] = true
    return made


## True when `entry` fits `room`: "explosive" needs an explosive prop,
## "crowd" at least 4 enemies.
static func eligible(entry: Dictionary, room: Dictionary) -> bool:
    match String(entry.get("needs", "")):
        "explosive":
            return int(room.get("explosives", 0)) > 0
        "crowd":
            return int(room.get("foes", 0)) >= 4
    return true


## A fresh instance of challenge type `entry` at `depth`. `target` may be a
## number or [base, per_depth].
static func make(entry: Dictionary, depth: int, room_id: int) -> Dictionary:
    var target := 0
    var raw = entry.get("target", 0)
    if raw is Array and raw.size() >= 2:
        target = int(round(float(raw[0]) + float(raw[1]) * float(maxi(0, depth - 1))))
    else:
        target = int(raw)
    return {"id": String(entry.get("id", "")), "target": target, "progress": 0,
        "status": "active", "elapsed": 0.0, "room_id": room_id,
        "text": String(entry.get("text", "")).replace("{target}", str(target))}


## Folds `event` into `challenge` and returns its status. A resolved
## challenge never changes again.
static func observe(challenge: Dictionary, event: Dictionary) -> String:
    if challenge.is_empty() or String(challenge.get("status", "")) != "active":
        return String(challenge.get("status", ""))
    var type: String = String(event.get("type", ""))
    var id: String = String(challenge["id"])
    var target: int = int(challenge.get("target", 0))
    if type == "left_room":
        return _resolve(challenge, false)
    if type == "tick" or type == "room_cleared":
        challenge["elapsed"] = float(event.get("elapsed", challenge.get("elapsed", 0.0)))
    match id:
        "melee_only":
            if type == "player_fired":
                return _resolve(challenge, false)
        "no_damage":
            if type == "player_damaged":
                return _resolve(challenge, false)
        "no_dodge":
            if type == "dodged":
                return _resolve(challenge, false)
        "speed_clear":
            if float(challenge["elapsed"]) > float(target):
                return _resolve(challenge, false)
        "explosion_kills":
            if type == "kill" and bool(event.get("explosive", false)):
                return _progress(challenge, 1)
        "crit_kills":
            if type == "kill" and bool(event.get("critical", false)):
                return _progress(challenge, 1)
        "close_calls":
            if type == "close_dodge":
                return _progress(challenge, 1)
        "combo":
            if type == "combo":
                challenge["progress"] = maxi(int(challenge["progress"]), int(event.get("combo", 0)))
                if int(challenge["progress"]) >= target:
                    return _resolve(challenge, true)
        "multi_kill":
            if type == "multi_kill":
                challenge["progress"] = maxi(int(challenge["progress"]), int(event.get("count", 0)))
                if int(challenge["progress"]) >= target:
                    return _resolve(challenge, true)
        "boss_no_hit_phase":
            if type == "boss_phase_end" and bool(event.get("no_hit", false)):
                return _resolve(challenge, true)
        "boss_speed_phase":
            if type == "boss_phase_end" and int(event.get("phase", 0)) == 0:
                return _resolve(challenge, float(event.get("seconds", 999.0)) <= float(target))
        "boss_dodges":
            if type == "boss_pattern" and bool(event.get("clean", false)):
                return _progress(challenge, 1)
        "boss_melee_finish":
            if type == "kill" and bool(event.get("boss", false)):
                return _resolve(challenge, bool(event.get("melee", false)))
    if type == "room_cleared":
        return _resolve(challenge, CLEAR_TYPES.has(id))
    return "active"


## "3/4"-style progress text for the HUD ("" for pass/fail types).
static func progress_text(challenge: Dictionary) -> String:
    if challenge.is_empty():
        return ""
    var id: String = String(challenge["id"])
    if id == "speed_clear":
        return "%ds" % maxi(0, int(ceilf(float(challenge["target"]) - float(challenge["elapsed"]))))
    if id == "boss_no_hit_phase" or id == "boss_melee_finish" or id == "boss_speed_phase":
        return ""
    if CLEAR_TYPES.has(id):
        return ""
    return "%d/%d" % [mini(int(challenge["progress"]), int(challenge["target"])), int(challenge["target"])]


static func _progress(challenge: Dictionary, amount: int) -> String:
    challenge["progress"] = int(challenge["progress"]) + amount
    if int(challenge["progress"]) >= int(challenge["target"]):
        return _resolve(challenge, true)
    return "active"


static func _resolve(challenge: Dictionary, success: bool) -> String:
    challenge["status"] = "success" if success else "failed"
    return String(challenge["status"])
