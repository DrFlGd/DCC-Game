extends Node
## ShowDirector: the show layer at run time (gameplay rework PR 5,
## docs/design/RATINGS_AND_SPONSORS.md). Child of Game (created in Game._ready);
## Game calls update(step) every RUNNING frame outside hit-stop, so menus,
## level-up, dialogs and the intermission freeze the meter, the combo, the
## drop telegraphs and the challenge timer.
##
## - Ratings: listens to combat, wave and room events, scores style events
##   (show_rules.gd) into RunState.show, drops the meter on damage, decays it
##   every frame (x3 while passive) and announces tier changes
##   (Events.ratings_tier_changed, a HUD banner, an announcer line).
## - Sponsor drops: when the meter rises past a threshold mid-fight a crate
##   falls (0.8 s shadow telegraph) at a seeded spot near the crawler
##   (sponsor_drops.gd); it lands as a `sponsor_crate` pickup taken on contact:
##   health, credits, a consumable or a 10 s buff status.
## - Time: a room clear earns rewards.room_clear_seconds[tier] on the clock.
## - Floor bonus: at the exit, credits by the floor's show score and, at
##   Must-See or better, a pick 1 of 2 waiting in the next start room.
## - Sponsor challenges (challenges.gd): ~35 % of combat rooms post one on
##   entry; success drops a prize crate and scores challenge_won.
## Determinism: no RunState.rng use; drops and challenges seed their own RNGs
## from the floor seed, the room and a serial.
const ShowRules = preload("res://scripts/show/show_rules.gd")
const Challenges = preload("res://scripts/show/challenges.gd")
const SponsorDrops = preload("res://scripts/show/sponsor_drops.gd")
const Waves = preload("res://scripts/waves.gd")
const Pickups = preload("res://scripts/pickups.gd")
const Inventory = preload("res://scripts/inventory.gd")
const ContentDB = preload("res://scripts/content/content_db.gd")
const LootRules = preload("res://scripts/content/loot_rules.gd")
const StatusSystem = preload("res://scripts/status_system.gd")
const Loadout = preload("res://scripts/loadout.gd")
const Layout = preload("res://scripts/room_layout.gd")
const Fx = preload("res://scripts/fx.gd")
const BossBrain = preload("res://scripts/boss/boss_brain.gd")

## Pickup id of a landed sponsor crate (taken on contact, ItemSystem).
const CRATE := "sponsor_crate"
## Damage sources that credit a kill to the crawler's show.
const CREDITED_PREFIXES := ["player", "status:", "effect:", "env:", "trap:", "hazard:", "companion"]
## Where the ratings-bonus pick waits in the next start room.
const BONUS_SPOT := Layout.MID + Vector2(0, 44)

var game
## show.json (ShowRules.default_config()).
var config: Dictionary = {}
## Falling crates: [{pos, left, total, contents, room_id, reason}].
var drops: Array[Dictionary] = []
## Seconds of RUNNING time since the run started (the show's own clock).
var now := 0.0
var _last_attack := -100.0
var _kill_times: Array[float] = []
var _multi := 0


func setup(game_node) -> void:
    game = game_node
    config = ShowRules.default_config()
    for pair in [[Events.run_started, _on_run_started], [Events.floor_started, _on_floor_started],
            [Events.floor_cleared, _on_floor_cleared], [Events.room_entered, _on_room_entered],
            [Events.room_cleared, _on_room_cleared], [Events.wave_started, _on_wave_started],
            [Events.wave_cleared, _on_wave_cleared], [Events.enemy_killed_by, _on_enemy_killed_by],
            [Events.critical_hit, _on_critical_hit], [Events.close_dodge, _on_close_dodge],
            [Events.prop_exploded, _on_prop_exploded], [Events.player_damaged, _on_player_damaged],
            [Events.projectile_fired, _on_projectile_fired], [Events.melee_swung, _on_melee_swung],
            [Events.dodged, _on_dodged], [Events.challenge_started, _on_challenge_started]]:
        var event: Signal = pair[0]
        if not event.is_connected(pair[1]):
            event.connect(pair[1])


## RunState.show, created on first use.
func state() -> Dictionary:
    if RunState.show.is_empty():
        RunState.show = ShowRules.new_state(config)
    return RunState.show


## The active challenge of the current room ({} when none).
func challenge() -> Dictionary:
    return state().get("challenge", {})


# --- Frame step -------------------------------------------------------------------

## One RUNNING frame: the combo timer, decay (x passive_mult while passive),
## the challenge timer and the falling crates.
func update(delta: float) -> void:
    if RunState.outcome != "running" or RunState.floor.is_empty():
        return
    now += delta
    var show: Dictionary = state()
    var fighting: bool = in_fight()
    var result: Dictionary = ShowRules.advance(show, delta, fighting, is_passive(), config)
    if bool(result.get("combo_reset", false)):
        Events.combo_changed.emit(0, 1.0)
    _after_change(_ratings_floor(result))
    var active: Dictionary = challenge()
    if not active.is_empty() and String(active["status"]) == "active" \
            and bool(show["room"].get("fighting", false)):
        _observe({"type": "tick", "elapsed": float(active["elapsed"]) + delta})
    _update_drops(delta)


## True while the current room still has hostiles (alive, landing or to come)
## and is armed.
func in_fight() -> bool:
    var room: Dictionary = RunState.current_room()
    return not room.is_empty() and Waves.armed(room) and Waves.hostiles_remaining(room)


## Passive play in a fight (ShowRules.is_passive): no attack lately while
## standing still or hiding far from every enemy.
func is_passive() -> bool:
    if not in_fight() or game == null:
        return false
    var nearest := INF
    for foe in RunState.current_room().get("enemies", []):
        if int(foe.get("hp", 0)) > 0:
            nearest = minf(nearest, Vector2(foe["pos"]).distance_to(game.player.world_position))
    var speed: float = game.combat.player_velocity.length() if game.combat != null else 0.0
    return ShowRules.is_passive(now - _last_attack, speed, nearest, config)


# --- Scoring ---------------------------------------------------------------------

## Scores style `kind` (see show.json style.events). `chain` adds to the
## current combo step instead of starting a new one (extra kinds of one kill).
func score(kind: String, info: Dictionary = {}, scale: float = 1.0, chain: bool = false) -> Dictionary:
    var show: Dictionary = state()
    var result: Dictionary
    if chain and int(show.get("combo", 0)) > 0:
        var mult: float = ShowRules.multiplier(int(show["combo"]), config)
        var points: float = ShowRules.points_for(kind, config) * scale * mult
        result = ShowRules.boost(show, points, config)
        result.merge({"kind": kind, "points": points, "combo": int(show["combo"]), "multiplier": mult})
        for record in [show["floor"], show["run"]]:
            record["counts"][kind] = int(record["counts"].get(kind, 0)) + 1
            record["styles"] = int(record["styles"]) + 1
    else:
        result = ShowRules.score(show, kind, config, scale)
        Events.combo_changed.emit(int(result["combo"]), float(result["multiplier"]))
        _observe({"type": "combo", "combo": int(result["combo"])})
    RunState.count("style_events")
    var payload: Dictionary = info.duplicate()
    payload["combo"] = int(result["combo"])
    Events.style_scored.emit(kind, float(result["points"]), payload)
    _after_change(result)
    return result


## PR 6 perk hook (add_ratings): a flat meter gain that reacts like a
## style event (tier banner, mid-fight drops) without touching the combo.
func boost(points: float) -> Dictionary:
    if points <= 0.0 or RunState.outcome != "running":
        return {}
    var result: Dictionary = ShowRules.boost(state(), points, config)
    _after_change(result)
    return result


## PR 6 ratings_floor stat (Syndication Deal): the meter never sinks below
## the min of tier `ratings_floor`. Lifts the meter in place and patches
## `result` (score()'s shape) so _after_change sees the final tier.
func _ratings_floor(result: Dictionary) -> Dictionary:
    var floor_tier: int = int(Loadout.player_stats().get("ratings_floor", 0))
    var list: Array = ShowRules.tiers(config)
    if floor_tier <= 0 or list.is_empty():
        return result
    var low: float = float(list[clampi(floor_tier, 0, list.size() - 1)].get("min", 0))
    var show: Dictionary = state()
    if float(show["rating"]) >= low:
        return result
    var lifted: Dictionary = ShowRules.boost(show, low - float(show["rating"]), config)
    result["after"] = lifted["after"]
    result["tier"] = lifted["tier"]
    return result


## Reacts to a meter change: tier events, the banner and mid-fight drops.
func _after_change(result: Dictionary) -> void:
    var before: int = int(result.get("tier_before", 0))
    var tier: int = int(result.get("tier", before))
    if tier != before:
        Events.ratings_tier_changed.emit(tier, before)
        if tier > before and game != null and game.hud != null and game.hud.has_method("show_banner"):
            game.hud.show_banner(ShowRules.tier_name(tier, config) + "!", ShowRules.tier_color(tier, config),
                "RATINGS UP")
    var low: float = float(result.get("before", 0.0))
    var high: float = float(result.get("after", low))
    if high <= low or not in_fight():
        return
    var drop_rules: Dictionary = SponsorDrops.drop_config(config)
    if tier < int(drop_rules.get("min_tier", 1)):
        return
    for threshold in drop_rules.get("thresholds", []):
        if low < float(threshold) and high >= float(threshold):
            if _try_drop("tier_up" if tier > before else "threshold", float(threshold)):
                return


# --- Sponsor drops ----------------------------------------------------------------

## Starts a crate's fall for a crossed `threshold` if the room's limits allow
## (max_per_room, cooldown, each threshold once). Returns true when it fell.
func _try_drop(reason: String, threshold: float) -> bool:
    var room: Dictionary = state()["room"]
    var rules: Dictionary = SponsorDrops.drop_config(config)
    var hit: Dictionary = room.get("thresholds", {})
    # PR 6 sponsor_drop_rate (Sponsor Hotline): +1 crate per room and the
    # cooldown shrinks to 1 / (1 + rate) per point.
    var rate: float = maxf(0.0, float(Loadout.player_stats().get("sponsor_drop_rate", 0.0)))
    var cap: int = int(rules.get("max_per_room", 2)) + int(ceilf(rate))
    if hit.has(str(threshold)) or int(room.get("drops", 0)) >= cap:
        return false
    if now - float(room.get("last_drop", -100.0)) < float(rules.get("cooldown", 5.0)) / (1.0 + rate):
        return false
    hit[str(threshold)] = true
    room["thresholds"] = hit
    return drop_crate(reason, false)


## Drops a crate near the crawler now (contents by the current tier, or the
## challenge prize table). Returns false when no spot fits.
func drop_crate(reason: String, prize: bool) -> bool:
    if game == null or RunState.floor.is_empty():
        return false
    var show: Dictionary = state()
    var room: Dictionary = show["room"]
    var serial: int = int(room.get("serial", 0))
    room["serial"] = serial + 1
    var room_id: int = RunState.current_room_id
    var seed_value: int = SponsorDrops.seed_for(RunState.floor_seed(), RunState.depth, room_id, serial)
    var foes: Array = []
    for foe in RunState.current_room().get("enemies", []):
        if int(foe.get("hp", 0)) > 0:
            foes.append(Vector2(foe["pos"]))
    var avoid: Array = []
    for feature in RunState.current_room().get("interactables", []):
        avoid.append(Vector2(feature["pos"]))
    for entry in Pickups.current():
        avoid.append(Vector2(entry["pos"]))
    for falling in drops:
        avoid.append(Vector2(falling["pos"]))
    var spot: Vector2 = SponsorDrops.place(seed_value, game.player.world_position,
        game.combat.blocked(), foes, avoid, config)
    if spot == Vector2.INF:
        return false
    var contents: Dictionary = SponsorDrops.roll_contents(seed_value, int(show["tier"]),
        RunState.depth, room_id, RunState.max_hp, config, ContentDB.default_db(), prize)
    var telegraph: float = float(SponsorDrops.drop_config(config).get("telegraph", 0.8))
    drops.append({"pos": spot, "left": telegraph, "total": telegraph, "contents": contents,
        "room_id": room_id, "reason": reason})
    room["drops"] = int(room.get("drops", 0)) + 1
    room["last_drop"] = now
    ShowRules.bump(show, "drops")
    RunState.count("sponsor_drops")
    Events.sponsor_drop_incoming.emit(spot, reason)
    return true


func _update_drops(delta: float) -> void:
    for i in range(drops.size() - 1, -1, -1):
        var entry: Dictionary = drops[i]
        entry["left"] = float(entry["left"]) - delta
        if float(entry["left"]) > 0.0:
            continue
        drops.remove_at(i)
        Pickups.spawn(CRATE, entry["pos"], int(entry["room_id"]), {"contents": entry["contents"]})
        if game != null and game.combat != null and int(entry["room_id"]) == RunState.current_room_id:
            game.combat.fx.burst(entry["pos"], Color("#ffd86b"), 12, int(entry["pos"].x * 31 + entry["pos"].y))
            game.combat.fx.shake(Fx.SHAKE_LIGHT)
        Events.sponsor_drop_landed.emit(entry["pos"], entry["contents"])


## Lands every falling crate at once (tests and captures).
func land_all_now() -> void:
    for entry in drops:
        entry["left"] = 0.0
    _update_drops(0.0)


## The crawler touched a sponsor crate: applies its contents and removes it.
## Returns the contents.
func open_crate(entry: Dictionary) -> Dictionary:
    var contents: Dictionary = entry.get("contents", {})
    Pickups.remove(entry)
    match String(contents.get("kind", "")):
        "health":
            RunState.heal_player(int(contents.get("amount", 0)))
        "credits":
            Inventory.add_credits(int(contents.get("amount", 0)))
        "consumable":
            var id: String = String(contents.get("id", ""))
            var taken: Dictionary = Inventory.acquire(id, Vector2(entry["pos"]))
            if not bool(taken.get("ok", false)):
                Pickups.spawn(id, Vector2(entry["pos"]), int(entry.get("room_id", RunState.current_room_id)))
        "buff":
            StatusSystem.apply("player", {"status": String(contents.get("status", "")),
                "duration": float(contents.get("seconds", 10.0))}, "sponsor")
        "perk":
            # PR 6: a sponsored perk (the sponsor_perk table) joins the passives.
            var perk: String = String(contents.get("id", ""))
            var given: Dictionary = Inventory.acquire(perk, Vector2(entry["pos"]))
            if not bool(given.get("ok", false)):
                Inventory.add_credits(int(SponsorDrops.drop_config(config).get("credits", [5, 10])[1]))
    var text: String = SponsorDrops.label(contents,
        String(ContentDB.status(String(contents.get("status", ""))).get("name", "")),
        String(Inventory.label(String(contents.get("id", "")))["name"]) if contents.has("id") else "")
    Events.say("SPONSOR CRATE: %s" % text, "progression")
    if game != null and game.combat != null:
        game.combat.fx.burst(Vector2(entry["pos"]), Color("#d2b6ff"), 10, String(entry.get("uid", "")).hash())
    var payload: Dictionary = contents.duplicate()
    payload["label"] = text
    Events.sponsor_crate_opened.emit(payload)
    return contents


# --- Challenges -------------------------------------------------------------------

func _observe(event: Dictionary) -> void:
    var active: Dictionary = challenge()
    if active.is_empty() or String(active["status"]) != "active":
        return
    var status: String = Challenges.observe(active, event)
    if status == "active":
        return
    var won: bool = status == "success"
    var show: Dictionary = state()
    ShowRules.bump(show, "challenges_won" if won else "challenges_failed")
    RunState.count("challenges_won" if won else "challenges_failed")
    Events.challenge_resolved.emit(int(active["room_id"]), active.duplicate(), won)
    # A win is a big moment (banner); a failure is only the announcer's toast.
    if won and game != null and game.hud != null and game.hud.has_method("show_banner"):
        game.hud.show_banner("CHALLENGE WON", Color("#d2b6ff"), String(active["text"]).to_upper())
    if won:
        score("challenge_won", {"challenge": String(active["id"])})
        drop_crate("challenge", true)


func _post_challenge(room_id: int, kind: String) -> void:
    var room_state: Dictionary = RunState.room_states.get(room_id, {})
    var explosives := 0
    for prop in room_state.get("destructibles", []):
        if String(prop.get("kind", "")) == "explosive" and int(prop.get("hp", 0)) > 0:
            explosives += 1
    var foes: int = Array(room_state.get("enemies", [])).size() + Array(room_state.get("incoming", [])).size()
    for wave in room_state.get("waves", []):
        foes += Array(wave).size()
    var posted: Dictionary = Challenges.roll(config, RunState.floor_seed(), RunState.depth, room_id,
        {"kind": kind, "explosives": explosives, "foes": foes})
    # PR 7: a boss room always posts one of its boss's sponsor challenges.
    if kind == "boss":
        posted = Challenges.roll_boss(boss_challenges(room_state), RunState.floor_seed(), RunState.depth,
            room_id)
    state()["challenge"] = posted
    if posted.is_empty():
        return
    Events.challenge_posted.emit(room_id, posted.duplicate())


## PR 7: the boss script challenges of the boss in `room_state` ([] when none).
func boss_challenges(room_state: Dictionary) -> Array:
    if game == null:
        return []
    for foe in room_state.get("enemies", []):
        if bool(foe.get("boss", false)) and int(foe.get("hp", 0)) > 0:
            var definition: Dictionary = game.catalogue.get("enemies", {}).get(String(foe["definition"]), {})
            return BossBrain.script_for(game.catalogue, definition).get("challenges", [])
    return []


## PR 7: folds a boss event into the room's challenge (BossDirector).
func observe(event: Dictionary) -> void:
    _observe(event)


# --- Event handlers -----------------------------------------------------------------

func _on_run_started(_seed: int) -> void:
    RunState.show = ShowRules.new_state(config)
    drops.clear()
    now = 0.0
    _last_attack = -100.0
    _kill_times.clear()


func _on_floor_started(depth: int, _floor: Dictionary) -> void:
    var show: Dictionary = state()
    ShowRules.start_floor(show, config)
    drops.clear()
    var pick: Dictionary = show.get("pending_pick", {})
    show["pending_pick"] = {}
    if pick.is_empty():
        return
    var start_id: int = int(RunState.floor.get("start_id", RunState.current_room_id))
    var ids: Array[String] = LootRules.roll(ContentDB.default_db(), String(pick.get("table", "")),
        RunState.floor_seed(), depth, start_id, 7)
    for i in range(ids.size()):
        var offset := Vector2(-14.0 + 28.0 * float(i) / float(maxi(1, ids.size() - 1)), 0.0)
        Pickups.spawn(ids[i], BONUS_SPOT + offset, start_id,
            {"choice_group": "ratings_bonus" if ids.size() > 1 else ""})
    if not ids.is_empty():
        Events.say("RATINGS BONUS: the sponsors left you a pick (1 of %d) by the stairs." % ids.size(),
            "progression")


## The exit: the floor's show score buys the ratings bonus (credits now, a
## pick on the next floor). Runs before RunState.close_floor() snapshots it.
func _on_floor_cleared(_depth: int) -> void:
    var show: Dictionary = state()
    var record: Dictionary = show["floor"]
    var bonus: Dictionary = ShowRules.floor_bonus(float(record.get("score", 0.0)), config)
    record["bonus_tier"] = int(bonus["tier"])
    record["bonus_credits"] = int(bonus["credits"])
    var last_floor: bool = RunState.depth >= int(RunState.config.get("run", {}).get("target_depth", 6))
    record["bonus_pick"] = bool(bonus["pick"]) and not last_floor
    if int(bonus["credits"]) > 0:
        Inventory.add_credits(int(bonus["credits"]))
        show["run"]["bonus_credits"] = int(show["run"].get("bonus_credits", 0)) + int(bonus["credits"])
    if bool(record["bonus_pick"]):
        show["pending_pick"] = {"table": String(bonus["table"])}
    drops.clear()


func _on_room_entered(room_id: int, kind: String, _entry: Dictionary, first_visit: bool) -> void:
    _observe({"type": "left_room"})
    var show: Dictionary = state()
    show["room"] = {"id": room_id, "drops": 0, "last_drop": -100.0, "thresholds": {}, "serial": 0,
        "fighting": false, "fight_start": now, "damage_start": int(RunState.telemetry.get("damage_taken", 0)),
        "waves": {}}
    show["challenge"] = {}
    _kill_times.clear()
    var room_state: Dictionary = RunState.room_states.get(room_id, {})
    if first_visit and (Waves.hostiles_remaining(room_state) or Waves.pending(room_state) > 0):
        _post_challenge(room_id, kind)
    if in_fight():
        _begin_fight()
        # WaveDirector announced the room's current wave before this handler ran.
        show["room"]["waves"][maxi(1, int(room_state.get("wave", 1)))] = {"start": now,
            "damage": int(RunState.telemetry.get("damage_taken", 0))}


func _begin_fight() -> void:
    var room: Dictionary = state()["room"]
    if bool(room.get("fighting", false)):
        return
    room["fighting"] = true
    room["fight_start"] = now
    room["damage_start"] = int(RunState.telemetry.get("damage_taken", 0))
    var active: Dictionary = challenge()
    if not active.is_empty():
        active["elapsed"] = 0.0


func _on_challenge_started(_room_id: int) -> void:
    _begin_fight()


func _on_wave_started(_room_id: int, wave: int, _total: int) -> void:
    if wave == 1:
        _begin_fight()
    state()["room"]["waves"][wave] = {"start": now,
        "damage": int(RunState.telemetry.get("damage_taken", 0))}


func _on_wave_cleared(_room_id: int, wave: int, total: int) -> void:
    if total <= 1 or wave >= total:
        return
    var record: Dictionary = state()["room"].get("waves", {}).get(wave, {})
    if record.is_empty():
        return
    if int(RunState.telemetry.get("damage_taken", 0)) == int(record["damage"]):
        score("no_hit_wave", {"wave": wave})
    if now - float(record["start"]) <= _speed_seconds("wave_seconds"):
        score("speed_wave", {"wave": wave, "seconds": now - float(record["start"])})


func _on_room_cleared(room_id: int) -> void:
    if RunState.floor.is_empty() or RunState.outcome != "running":
        return
    var show: Dictionary = state()
    var room: Dictionary = show["room"]
    var kind: String = String(RunState.floor["rooms"][room_id]["kind"])
    if bool(room.get("fighting", false)):
        var elapsed: float = now - float(room.get("fight_start", now))
        if int(RunState.telemetry.get("damage_taken", 0)) == int(room.get("damage_start", 0)):
            score("no_hit_room", {"room": room_id})
        if elapsed <= _speed_seconds("room_seconds"):
            score("speed_room", {"room": room_id, "seconds": elapsed})
        _observe({"type": "room_cleared", "elapsed": elapsed})
        room["fighting"] = false
    if kind == "boss" or ["normal", "elite", "challenge"].has(kind):
        ShowRules.record_room(show, room_id)
    var seconds: float = ShowRules.clear_seconds(int(show["tier"]), config)
    if seconds > 0.0 and RunState.outcome == "running":
        var earned: float = RunState.add_time(seconds, "ratings")
        ShowRules.bump(show, "time_earned", earned)


func _on_enemy_killed_by(definition_id: String, flavour: Dictionary) -> void:
    if not _credited(String(flavour.get("source", ""))):
        return
    var info := {"source": String(flavour.get("source", "")), "enemy": definition_id,
        "instance": String(flavour.get("instance_id", ""))}
    score("kill", info)
    if String(flavour.get("slot", "")) == "melee" and String(flavour.get("source", "")) == "player":
        score("melee_kill", info, 1.0, true)
    if bool(flavour.get("critical", false)):
        score("crit_kill", info, 1.0, true)
    if bool(flavour.get("environment_kill", false)):
        score("environment_kill", info, 1.0, true)
    var max_hp: int = maxi(1, int(flavour.get("max_hp", 1)))
    if float(flavour.get("overkill", 0)) >= float(config.get("style", {}).get("overkill_fraction", 0.5)) * max_hp:
        score("overkill", info, 1.0, true)
    if float(RunState.hp) <= float(config.get("style", {}).get("low_hp_fraction", 0.3)) * float(RunState.max_hp):
        score("low_hp_kill", info, 1.0, true)
    if bool(flavour.get("boss", false)):
        score("boss_kill", info, 1.0, true)
    elif bool(flavour.get("miniboss", false)):
        score("miniboss_kill", info, 1.0, true)
    elif bool(flavour.get("elite", false)):
        score("elite_kill", info, 1.0, true)
    # Multi-kills: kills within multi_kill_window of the previous one.
    var window: float = float(config.get("style", {}).get("multi_kill_window", 0.6))
    if not _kill_times.is_empty() and now - _kill_times.back() <= window:
        _multi += 1
        score("multi_kill", {"count": _multi}, 1.0, true)
        _observe({"type": "multi_kill", "count": _multi})
    else:
        _multi = 1
    _kill_times.append(now)
    if _kill_times.size() > 8:
        _kill_times.pop_front()
    _observe({"type": "kill", "melee": String(flavour.get("slot", "")) == "melee",
        "boss": bool(flavour.get("boss", false)),
        "explosive": String(flavour.get("source", "")) == "env:explosive",
        "critical": bool(flavour.get("critical", false))})


func _on_critical_hit(_definition_id: String, _amount: int, killed: bool) -> void:
    if not killed:
        score("crit")


func _on_close_dodge(source: String) -> void:
    score("close_dodge", {"source": source})
    _observe({"type": "close_dodge"})


func _on_prop_exploded(_position: Vector2, chained: bool) -> void:
    if chained:
        score("chain_explosion")


func _on_player_damaged(amount: int, source: String) -> void:
    if RunState.show.is_empty():
        return
    var result: Dictionary = ShowRules.take_damage(state(), amount, source.begins_with("status:"), config)
    Events.combo_changed.emit(0, 1.0)
    _after_change(_ratings_floor(result))
    _observe({"type": "player_damaged", "amount": amount})


func _on_projectile_fired(owner_kind: String, _data: Dictionary) -> void:
    if owner_kind != "player":
        return
    _last_attack = now
    _observe({"type": "player_fired"})


func _on_melee_swung(owner_kind: String, _position: Vector2, _direction: Vector2) -> void:
    if owner_kind == "player":
        _last_attack = now


func _on_dodged(_direction: Vector2) -> void:
    _observe({"type": "dodged"})


func _speed_seconds(key: String) -> float:
    var row: Array = config.get("style", {}).get("speed", {}).get(key, [0, 0])
    return float(row[0]) + float(row[1]) * float(maxi(0, RunState.depth - 1))


static func _credited(source: String) -> bool:
    for prefix in CREDITED_PREFIXES:
        if source == prefix or (prefix.ends_with(":") and source.begins_with(prefix)):
            return true
    return false
