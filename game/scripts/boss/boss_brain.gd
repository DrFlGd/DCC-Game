extends RefCounted
## Boss and mini-boss framework (gameplay rework PR 7, ENEMY_TIERS.md §7).
##
## Pure logic: no autoloads and no nodes, so tests may preload it. A scripted
## enemy (an enemies.json entry with `script`, a key of data/bosses.json
## `scripts`) is stepped here instead of by the attack state machine in
## enemy_system.gd. Combat calls step() every frame and resolves the actions
## it returns; everything the boss remembers lives in `foe.boss_state`.
##
## Script shape (bosses.json): {title, epithet, sponsor, phases: [{below, name,
## announce, arena {crumble, steps}, patterns: [{id, weight, cooldown?}]}],
## patterns: {id: {name, telegraph, recovery, cooldown, move, range?, steps}},
## challenges}. A pattern is a telegraph followed by timed steps; each step is
## one attack primitive (PRIMITIVES):
##   ring      radial bullet ring with `gaps` windows of `gap_slots` missing slots
##   fan       aimed fan of `count` bullets over `spread` degrees
##   spiral    `arms` bullet arms emitted `rate` times a second while spinning
##   beam      a sweeping beam (`sweep` degrees over `duration`), `mirror` adds a twin
##   slam      a ground slam (`radius`) and expanding shockwave rings with a gap
##   swipe     a melee arc in front of the boss
##   charge    a dash along a lane that bounces off walls `bounces` times
##   summon    adds through the wave system (spawn sigils, then they land)
##   debris    falling debris markers (one on the crawler with `on_player`)
##   puddle    spreading puddles that grow from `radius` to `grow_to`
##   spotlight circles that follow the crawler for `follow` s, then burn
##   pyro      lines of flame columns across the arena, each with a gap
##   move      a reposition to the centre / the stage / a corner
## Boss state machine (boss_state.mode): idle (moving, `pause` until the next
## pattern) -> telegraph (the pattern's shapes are drawn; the aim tracks the
## crawler for the first TRACK of it) -> active (steps fire at their `at`)
## -> recovery -> idle. A phase change (enter_phase) puts the boss in "roar"
## for roar_seconds: invulnerable, every pattern cancelled. A charge that ends
## in a wall with `stun` leaves the boss "stunned" (and vulnerable).
## Pattern choice: weighted over the current phase's list, skipping patterns on
## cooldown, the pattern just used (never twice in a row) and patterns whose
## `range` does not fit the crawler's distance (for at most range_wait s).
## Every random choice comes from an RNG seeded by the boss's rng_seed, its
## pattern serial and a salt, never RunState.rng, so seeded runs replay.
## Actions returned by step() (every action has "type"):
##   pattern_start {pattern, name}         pattern_end {pattern, name}
##   bullets {bullets: [{origin, dir, speed, style}], spec, pattern}
##   boss_strike {hit, direction, spec, kind, pull}
##   shockwaves {waves: [...], spec}       beam {segments: [{from, to, width}], spec}
##   hazards {entries: [Hazards entries]}  summon_wave {spec}
##   wall_stun {}                          roar_end {phase}
const Enemies = preload("res://scripts/enemy_system.gd")
const Room = preload("res://scripts/room_contents.gd")
const Layout = preload("res://scripts/room_layout.gd")
const Hazards = preload("res://scripts/hazards.gd")
const RPG = preload("res://scripts/rpg_rules.gd")

const PATH := "res://data/bosses.json"
const PRIMITIVES := ["ring", "fan", "spiral", "beam", "slam", "swipe", "charge", "summon",
    "debris", "puddle", "spotlight", "pyro", "move"]
## Primitives that can hurt the crawler (the rest only shape the fight).
const DAMAGING := ["ring", "fan", "spiral", "beam", "slam", "swipe", "charge", "debris",
    "puddle", "spotlight", "pyro"]
## Bullet primitives (their gaps are checked by gap_report()).
const BULLETS := ["ring", "fan", "spiral"]
const MOVES := ["hold", "track", "chase"]
const MODES := ["idle", "telegraph", "active", "recovery", "roar", "stunned"]
## Fraction of a telegraph during which the aim follows the crawler.
const TRACK := 0.6
## A step with a later `at` keeps re-aiming until LOCK s before it fires, so
## its telegraph shape is where it lands; an `after` step gets AFTER_TELL s of
## its own tell once the previous step is done.
const LOCK := 0.3
const AFTER_TELL := 0.4
## Crawler hit radius + Combat.HIT_SLOP: a bullet whose centre comes this
## close lands. A dodgeable gap must be wider than twice this.
const CRAWLER_HIT := 8.5
const DEFAULT_ROAR := 1.2
## Stage movement (the Grand Marquee keeps to the north "stage").
const STAGE_Y := 64.0
const STAGE_X := [96.0, 448.0]


# --- Data ---------------------------------------------------------------------

static func load_data(path: String = PATH) -> Dictionary:
    if not FileAccess.file_exists(path):
        return {}
    var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
    return parsed if parsed is Dictionary else {}


## bosses.json as merged into the enemy catalogue (Enemies.load_catalogue).
static func data_of(catalogue: Dictionary) -> Dictionary:
    return catalogue.get("boss_scripts", {})


static func defaults(catalogue: Dictionary) -> Dictionary:
    return data_of(catalogue).get("defaults", {})


## The script of an enemy definition ({} when it has none).
static func script_for(catalogue: Dictionary, definition: Dictionary) -> Dictionary:
    var id: String = String(definition.get("script", ""))
    if id == "":
        return {}
    return data_of(catalogue).get("scripts", {}).get(id, {})


static func is_scripted(definition: Dictionary) -> bool:
    return String(definition.get("script", "")) != ""


static func pattern(script: Dictionary, pattern_id: String) -> Dictionary:
    return script.get("patterns", {}).get(pattern_id, {})


static func style(catalogue: Dictionary, style_id: String) -> Dictionary:
    var styles: Dictionary = defaults(catalogue).get("styles", {})
    return styles.get(style_id, styles.get("orb", {}))


## Index of the phase for this HP: the last phase whose `below` the HP fraction
## is under (phase 0 has below 1.0 and always applies).
static func phase_index(script: Dictionary, hp: int, max_hp: int) -> int:
    var phases: Array = script.get("phases", [])
    var fraction: float = float(hp) / float(maxi(1, max_hp))
    var index := 0
    for i in range(1, phases.size()):
        if fraction < float(phases[i].get("below", 0.0)):
            index = i
    return index


# --- State --------------------------------------------------------------------

static func state(foe: Dictionary) -> Dictionary:
    if not foe.has("boss_state"):
        foe["boss_state"] = {"mode": "idle", "t": 0.0, "length": 0.0, "pattern": "", "last": "",
            "cooldowns": {}, "serial": 0, "pause": 0.6, "waited": 0.0, "telegraphs": [],
            "plans": [], "aim": Vector2.LEFT, "forced": "", "beams": [], "history": [],
            "phase_time": 0.0, "pattern_damaged": false, "pattern_close": false,
            "pattern_danger": false, "phase_hurt": false}
    return foe["boss_state"]


## Forces the next pattern (tests, captures). "" clears it.
static func force_pattern(foe: Dictionary, pattern_id: String) -> void:
    var st: Dictionary = state(foe)
    st["forced"] = pattern_id
    if String(st["mode"]) == "idle":
        st["pause"] = 0.0


## Starts phase `index`: `roar` seconds of invulnerability, the pattern in
## flight is cancelled (its shapes vanish), the next one waits for the roar.
static func enter_phase(foe: Dictionary, index: int, roar: float = DEFAULT_ROAR) -> void:
    var st: Dictionary = state(foe)
    foe["phase"] = index
    foe["invulnerable"] = roar
    foe["state"] = "roar"
    st["mode"] = "roar"
    st["t"] = 0.0
    st["length"] = roar
    st["pattern"] = ""
    st["last"] = ""
    st["telegraphs"] = []
    st["plans"] = []
    st["beams"] = []
    st["phase_time"] = 0.0


## A deterministic RNG for one decision of this boss.
static func rng_for(foe: Dictionary, salt: String) -> RandomNumberGenerator:
    var rng := RandomNumberGenerator.new()
    rng.seed = hash("%d|%s|%d" % [int(foe.get("rng_seed", 0)), salt, int(state(foe).get("serial", 0))])
    return rng


# --- Pattern choice -----------------------------------------------------------

## The phase entries ({id, weight, cooldown}) the boss may draw right now.
## Skips patterns on cooldown, the last pattern (no immediate repeats, unless
## the phase has a single pattern) and, while `waited` < range_wait, patterns
## whose `range` [min, max] excludes `distance`.
static func candidates(foe: Dictionary, script: Dictionary, distance: float,
        waited: float = 0.0, range_wait: float = 1.5) -> Array:
    var st: Dictionary = state(foe)
    var phases: Array = script.get("phases", [])
    if phases.is_empty():
        return []
    var phase: Dictionary = phases[clampi(int(foe.get("phase", 0)), 0, phases.size() - 1)]
    var entries: Array = phase.get("patterns", [])
    var result: Array = []
    for entry in entries:
        var id: String = String(entry.get("id", ""))
        if entries.size() > 1 and id == String(st.get("last", "")):
            continue
        if float(st["cooldowns"].get(id, 0.0)) > 0.0:
            continue
        var bounds: Array = pattern(script, id).get("range", [])
        if bounds.size() == 2 and waited < range_wait and (distance < float(bounds[0])
                or distance > float(bounds[1])):
            continue
        result.append(entry)
    return result


## Weighted pick over candidates() with the boss's seeded RNG; "" when none.
static func choose_pattern(foe: Dictionary, script: Dictionary, distance: float,
        waited: float = 0.0, range_wait: float = 1.5) -> String:
    var st: Dictionary = state(foe)
    if String(st.get("forced", "")) != "" and not pattern(script, String(st["forced"])).is_empty():
        var forced: String = String(st["forced"])
        st["forced"] = ""
        return forced
    var options: Array = candidates(foe, script, distance, waited, range_wait)
    if options.is_empty():
        return ""
    var total := 0.0
    for entry in options:
        total += maxf(0.0, float(entry.get("weight", 1.0)))
    var roll: float = rng_for(foe, "pick").randf() * total
    for entry in options:
        roll -= maxf(0.0, float(entry.get("weight", 1.0)))
        if roll < 0.0:
            return String(entry["id"])
    return String(options.back()["id"])


## Cooldown of `pattern_id` in the current phase (the phase entry wins).
static func cooldown_of(foe: Dictionary, script: Dictionary, pattern_id: String) -> float:
    var phases: Array = script.get("phases", [])
    if not phases.is_empty():
        var phase: Dictionary = phases[clampi(int(foe.get("phase", 0)), 0, phases.size() - 1)]
        for entry in phase.get("patterns", []):
            if String(entry.get("id", "")) == pattern_id and entry.has("cooldown"):
                return float(entry["cooldown"])
    return float(pattern(script, pattern_id).get("cooldown", 2.0))


# --- Step -----------------------------------------------------------------------

## Advances the boss by `delta` and returns its actions (see the class
## comment). `world`: player_pos, player_velocity, blocked, allies, ai and
## `defaults` (bosses.json defaults); optional `props` (obstacle list).
static func step(foe: Dictionary, definition: Dictionary, script: Dictionary, delta: float,
        world: Dictionary) -> Array[Dictionary]:
    var actions: Array[Dictionary] = []
    var st: Dictionary = state(foe)
    Enemies._tick_timers(foe, delta)
    for key in st["cooldowns"].keys():
        st["cooldowns"][key] = maxf(0.0, float(st["cooldowns"][key]) - delta)
    if float(foe.get("dormant", 0.0)) > 0.0:
        foe["dormant"] = maxf(0.0, float(foe["dormant"]) - delta)
        return actions
    st["phase_time"] = float(st.get("phase_time", 0.0)) + delta
    var cfg: Dictionary = world.get("defaults", {})
    var player: Vector2 = world["player_pos"]
    var here: Vector2 = foe["pos"]
    st["t"] = float(st["t"]) + delta
    match String(st["mode"]):
        "roar":
            foe["state"] = "roar"
            if float(st["t"]) >= float(st["length"]):
                _set_mode(foe, "idle", 0.0)
                st["pause"] = 0.35
                actions.append({"type": "roar_end", "phase": int(foe.get("phase", 0))})
        "stunned":
            foe["state"] = "stunned"
            if float(st["t"]) >= float(st["length"]):
                _set_mode(foe, "recovery", 0.25)
        "idle":
            foe["state"] = "idle"
            _move(foe, definition, delta, world, "track")
            st["pause"] = float(st.get("pause", 0.0)) - delta
            if float(st["pause"]) <= 0.0:
                st["waited"] = float(st.get("waited", 0.0)) + delta
                var pick: String = choose_pattern(foe, script, here.distance_to(player),
                    float(st["waited"]), float(cfg.get("range_wait", 1.5)))
                if pick != "":
                    _begin(foe, script, pick, world)
                    actions.append({"type": "pattern_start", "pattern": pick,
                        "name": String(pattern(script, pick).get("name", pick))})
        "telegraph":
            foe["state"] = "winding_up"
            var spec: Dictionary = pattern(script, String(st["pattern"]))
            _move(foe, definition, delta, world, String(spec.get("move", "hold")))
            if float(st["t"]) <= float(st["length"]) * TRACK:
                _aim_at(foe, player)
                for plan in st["plans"]:
                    plan["aim"] = st["aim"]
                _plan_shapes(foe, spec, world)
            if float(st["t"]) >= float(st["length"]):
                _set_mode(foe, "active", 0.0)
                foe["state"] = "attacking"
                _advance_steps(foe, definition, script, spec, 0.0, world, actions)
        "active":
            foe["state"] = "attacking"
            var spec: Dictionary = pattern(script, String(st["pattern"]))
            var charging: bool = false
            for plan in st["plans"]:
                if String(plan["type"]) == "charge" and String(plan["status"]) == "running":
                    charging = true
            if not charging:
                _move(foe, definition, delta, world, String(spec.get("move", "hold")))
            _advance_steps(foe, definition, script, spec, delta, world, actions)
            if String(st["mode"]) == "active":
                _retarget_pending(foe, spec, player)
                _plan_shapes(foe, spec, world)
        "recovery":
            foe["state"] = "recovery"
            if float(st["t"]) >= float(st["length"]):
                _finish(foe, script, actions)
    return actions


## Pending steps with a later `at` aim at the crawler until LOCK s before
## they fire (then their telegraph holds still).
static func _retarget_pending(foe: Dictionary, spec: Dictionary, player: Vector2) -> void:
    var st: Dictionary = state(foe)
    var steps: Array = spec.get("steps", [])
    var toward: Vector2 = player - Vector2(foe["pos"])
    if toward.length_squared() < 0.0001:
        return
    for i in range(mini(steps.size(), st["plans"].size())):
        var plan: Dictionary = st["plans"][i]
        if String(plan["status"]) != "pending":
            continue
        var at = steps[i].get("at", 0.0)
        if str(at) == "after":
            if float(plan.get("tell_left", AFTER_TELL)) > LOCK:
                plan["aim"] = toward.normalized()
        elif float(st["t"]) < float(at) - LOCK:
            plan["aim"] = toward.normalized()


## Telegraph progress 0..1 of step `index` (for the renderer): the pattern
## telegraph while it runs, then the step's own `at` or `after` tell.
static func step_progress(foe: Dictionary, spec: Dictionary, index: int) -> float:
    var st: Dictionary = state(foe)
    if String(st["mode"]) == "telegraph":
        var whole: float = maxf(0.01, float(st["length"]) + _numeric_at(spec, index))
        return clampf(float(st["t"]) / whole, 0.0, 1.0)
    if index >= st["plans"].size():
        return 1.0
    var plan: Dictionary = st["plans"][index]
    var at = Array(spec.get("steps", []))[index].get("at", 0.0)
    if str(at) == "after":
        if not plan.has("tell_left"):
            return 0.0
        return clampf(1.0 - float(plan["tell_left"]) / AFTER_TELL, 0.0, 1.0)
    return clampf(float(st["t"]) / maxf(0.01, float(at)), 0.0, 1.0)


static func _numeric_at(spec: Dictionary, index: int) -> float:
    var at = Array(spec.get("steps", []))[index].get("at", 0.0)
    return 0.0 if str(at) == "after" else float(at)


static func _set_mode(foe: Dictionary, mode: String, length: float) -> void:
    var st: Dictionary = state(foe)
    st["mode"] = mode
    st["t"] = 0.0
    st["length"] = length


static func _aim_at(foe: Dictionary, point: Vector2) -> void:
    var toward: Vector2 = point - Vector2(foe["pos"])
    if toward.length_squared() > 0.0001:
        state(foe)["aim"] = toward.normalized()
        foe["aim"] = toward.normalized()
        foe["facing"] = Enemies.facing_of(toward)


## Starts pattern `pattern_id`: telegraph mode, per-step plans (seeded angles,
## gap windows) and the telegraph shapes.
static func _begin(foe: Dictionary, script: Dictionary, pattern_id: String, world: Dictionary) -> void:
    var st: Dictionary = state(foe)
    var spec: Dictionary = pattern(script, pattern_id)
    st["serial"] = int(st.get("serial", 0)) + 1
    st["pattern"] = pattern_id
    st["waited"] = 0.0
    st["pattern_damaged"] = false
    st["pattern_close"] = false
    st["pattern_danger"] = false
    st["history"].append(pattern_id)
    if st["history"].size() > 32:
        st["history"].pop_front()
    _aim_at(foe, world["player_pos"])
    var rng: RandomNumberGenerator = rng_for(foe, "plan")
    var plans: Array = []
    for step_spec in spec.get("steps", []):
        var kind: String = String(step_spec.get("type", ""))
        var plan := {"type": kind, "status": "pending", "t": 0.0, "volley": 0, "emitted": 0,
            "base": rng.randf_range(0.0, 360.0), "salt": rng.randi()}
        plans.append(plan)
    st["plans"] = plans
    _set_mode(foe, "telegraph", maxf(0.0, float(spec.get("telegraph", 0.5))))
    _plan_shapes(foe, spec, world)


## The pattern's telegraph shapes for the renderer, recomputed while the aim
## tracks: one entry per step, by primitive (see the class comment).
static func _plan_shapes(foe: Dictionary, spec: Dictionary, world: Dictionary) -> void:
    var st: Dictionary = state(foe)
    var shapes: Array = []
    var here: Vector2 = foe["pos"]
    var aim: Vector2 = st["aim"]
    var steps: Array = spec.get("steps", [])
    for i in range(steps.size()):
        var step_spec: Dictionary = steps[i]
        var plan: Dictionary = st["plans"][i] if i < st["plans"].size() else {}
        var kind: String = String(step_spec.get("type", ""))
        var shape := {"kind": kind, "at": step_spec.get("at", 0.0), "index": i,
            "status": String(plan.get("status", "pending"))}
        aim = plan.get("aim", st["aim"])
        match kind:
            "ring":
                shape["angles"] = ring_angles(step_spec, float(plan.get("base", 0.0)), 0)
                shape["gaps"] = ring_gap_windows(step_spec, float(plan.get("base", 0.0)), 0)
                shape["radius"] = float(foe.get("radius", 12.0)) + 16.0
            "fan":
                shape["dirs"] = fan_dirs(step_spec, aim, 0)
                shape["length"] = 70.0
            "spiral":
                shape["arms"] = int(step_spec.get("arms", 2))
                shape["base"] = float(plan.get("base", 0.0))
                shape["spin"] = float(step_spec.get("spin", 60.0))
                shape["radius"] = float(foe.get("radius", 12.0)) + 18.0
            "beam":
                shape["angles"] = beam_angles(step_spec, aim, 0.0)
                shape["sweep"] = float(step_spec.get("sweep", 90.0))
                shape["length"] = float(step_spec.get("length", 240.0))
                shape["mirror"] = bool(step_spec.get("mirror", false))
                shape["aim"] = aim
            "slam":
                shape["center"] = here
                shape["radius"] = float(step_spec.get("radius", 40.0))
                var waves: Array = step_spec.get("waves", [])
                if not waves.is_empty():
                    shape["wave_radius"] = minf(float(waves[0].get("max_radius", 200.0)), 96.0)
                    shape["gap_center"] = wave_gap_center(waves[0], aim)
                    shape["gap"] = deg_to_rad(float(waves[0].get("gap", 60.0)))
            "swipe":
                shape["aim"] = aim
                shape["arc"] = float(step_spec.get("arc", 120.0))
                shape["reach"] = float(step_spec.get("reach", 34.0))
            "charge":
                shape["path"] = charge_path(here, aim, float(step_spec.get("distance", 200.0)),
                    int(step_spec.get("bounces", 0)), float(foe.get("radius", 12.0)),
                    world.get("blocked", {}))
                shape["width"] = float(step_spec.get("width", 24.0))
        shapes.append(shape)
    st["telegraphs"] = shapes


## Fires due steps and updates running ones; ends the pattern once every step
## is done.
static func _advance_steps(foe: Dictionary, definition: Dictionary, script: Dictionary,
        spec: Dictionary, delta: float, world: Dictionary, actions: Array[Dictionary]) -> void:
    var st: Dictionary = state(foe)
    var steps: Array = spec.get("steps", [])
    var now: float = float(st["t"])
    var previous_done := true
    for i in range(steps.size()):
        var step_spec: Dictionary = steps[i]
        var plan: Dictionary = st["plans"][i]
        var status: String = String(plan["status"])
        if status == "pending":
            var at = step_spec.get("at", 0.0)
            var due: bool = now >= float(at) if str(at) != "after" else false
            if str(at) == "after" and previous_done:
                # The step after a charge or a slam gets its own short tell.
                if not plan.has("tell_left"):
                    plan["tell_left"] = AFTER_TELL
                plan["tell_left"] = float(plan["tell_left"]) - delta
                due = float(plan["tell_left"]) <= 0.0
            if due:
                plan["status"] = "running"
                plan["t"] = 0.0
                _start_step(foe, definition, step_spec, plan, world, actions)
        elif status == "running":
            plan["t"] = float(plan["t"]) + delta
            _update_step(foe, definition, step_spec, plan, delta, world, actions)
        previous_done = String(plan["status"]) == "done"
    var all_done := true
    for plan in st["plans"]:
        if String(plan["status"]) != "done":
            all_done = false
    if all_done and String(st["mode"]) == "active":
        st["telegraphs"] = []
        st["beams"] = []
        _set_mode(foe, "recovery", float(spec.get("recovery", 0.5)))


static func _finish(foe: Dictionary, script: Dictionary, actions: Array[Dictionary]) -> void:
    var st: Dictionary = state(foe)
    var id: String = String(st["pattern"])
    if id != "":
        st["cooldowns"][id] = cooldown_of(foe, script, id)
        st["last"] = id
        actions.append({"type": "pattern_end", "pattern": id,
            "name": String(pattern(script, id).get("name", id)),
            "damaged": bool(st.get("pattern_damaged", false)),
            "close": bool(st.get("pattern_close", false)),
            "danger": bool(st.get("pattern_danger", false))})
    st["pattern"] = ""
    st["plans"] = []
    st["telegraphs"] = []
    var pause: Array = script.get("pause", [0.45, 0.8])
    st["pause"] = rng_for(foe, "pause").randf_range(float(pause[0]), float(pause[1])) \
        * float(foe.get("pause_mult", 1.0))
    _set_mode(foe, "idle", 0.0)
    foe["state"] = "idle"


# --- Primitives -------------------------------------------------------------------

static func _start_step(foe: Dictionary, definition: Dictionary, spec: Dictionary, plan: Dictionary,
        world: Dictionary, actions: Array[Dictionary]) -> void:
    var st: Dictionary = state(foe)
    var here: Vector2 = foe["pos"]
    var player: Vector2 = world["player_pos"]
    var kind: String = String(spec.get("type", ""))
    if DAMAGING.has(kind):
        st["pattern_danger"] = true
    match kind:
        "ring", "fan", "spiral":
            _update_step(foe, definition, spec, plan, 0.0, world, actions)
        "beam":
            plan["aim"] = plan.get("aim", state(foe)["aim"])
            _update_step(foe, definition, spec, plan, 0.0, world, actions)
        "swipe":
            # A later swipe re-aimed until LOCK s before it lands (see
            # _retarget_pending): the swing goes where its arc was shown.
            var aim: Vector2 = plan.get("aim", state(foe)["aim"])
            foe["aim"] = aim
            foe["facing"] = Enemies.facing_of(aim)
            actions.append({"type": "boss_strike", "kind": "swipe", "spec": spec, "direction": aim,
                "hit": swipe_hits(here, aim, spec, player)})
            plan["status"] = "done"
        "slam":
            var center: Vector2 = here
            var aim: Vector2 = plan.get("aim", state(foe)["aim"])
            var radius: float = float(spec.get("radius", 40.0))
            actions.append({"type": "boss_strike", "kind": "slam", "spec": spec,
                "direction": (player - center).normalized(), "pull": float(spec.get("pull", 0.0)),
                "hit": center.distance_to(player) <= radius + Enemies.PLAYER_RADIUS, "center": center})
            var waves: Array = []
            for wave in spec.get("waves", []):
                waves.append({"center": center, "radius": radius * 0.6,
                    "speed": float(wave.get("speed", 120.0)),
                    "max_radius": float(wave.get("max_radius", 220.0)),
                    "thickness": float(wave.get("thickness", 10.0)),
                    "gap_center": wave_gap_center(wave, aim),
                    "gap": deg_to_rad(float(wave.get("gap", 60.0))),
                    "delay": float(wave.get("delay", 0.0)), "hit": false})
            if not waves.is_empty():
                actions.append({"type": "shockwaves", "waves": waves, "spec": spec})
            plan["status"] = "done"
        "charge":
            var aim: Vector2 = plan.get("aim", state(foe)["aim"])
            plan["path"] = charge_path(here, aim, float(spec.get("distance", 200.0)),
                int(spec.get("bounces", 0)), float(foe.get("radius", 12.0)), world.get("blocked", {}))
            plan["segment"] = 0
            plan["hit"] = false
            foe["state"] = "dashing"
            _update_step(foe, definition, spec, plan, 0.0, world, actions)
        "summon":
            actions.append({"type": "summon_wave", "spec": spec})
            plan["status"] = "done"
        "debris", "puddle", "spotlight", "pyro":
            var rng := RandomNumberGenerator.new()
            rng.seed = int(plan.get("salt", 0))
            actions.append({"type": "hazards", "entries": hazard_entries(spec, here, player,
                world.get("blocked", {}), rng, String(foe.get("definition", "boss")))})
            plan["status"] = "done"
        "move":
            plan["target"] = move_target(spec, here, player)
            _update_step(foe, definition, spec, plan, 0.0, world, actions)
        _:
            plan["status"] = "done"


static func _update_step(foe: Dictionary, _definition: Dictionary, spec: Dictionary, plan: Dictionary,
        delta: float, world: Dictionary, actions: Array[Dictionary]) -> void:
    var here: Vector2 = foe["pos"]
    var player: Vector2 = world["player_pos"]
    var radius: float = float(foe.get("radius", 12.0))
    match String(spec.get("type", "")):
        "ring":
            var repeat: int = maxi(1, int(spec.get("repeat", 1)))
            var interval: float = float(spec.get("interval", 0.5))
            while int(plan["volley"]) < repeat and float(plan["t"]) >= interval * float(plan["volley"]) - 0.0001:
                var bullets: Array = []
                for angle in ring_angles(spec, float(plan["base"]), int(plan["volley"])):
                    var dir: Vector2 = Vector2.RIGHT.rotated(deg_to_rad(float(angle)))
                    bullets.append({"origin": here + dir * (radius + 4.0), "dir": dir,
                        "speed": float(spec.get("speed", 110.0)), "style": String(spec.get("style", "orb"))})
                actions.append({"type": "bullets", "bullets": bullets, "spec": spec})
                plan["volley"] = int(plan["volley"]) + 1
            if int(plan["volley"]) >= repeat:
                plan["status"] = "done"
        "fan":
            var repeat: int = maxi(1, int(spec.get("repeat", 1)))
            var interval: float = float(spec.get("interval", 0.4))
            while int(plan["volley"]) < repeat and float(plan["t"]) >= interval * float(plan["volley"]) - 0.0001:
                # The first volley goes where the telegraph showed; repeats
                # re-aim unless the step says `track: false`.
                if int(plan["volley"]) > 0 and bool(spec.get("track", true)):
                    _aim_at(foe, player)
                    plan["aim"] = state(foe)["aim"]
                var bullets: Array = []
                for dir in fan_dirs(spec, plan.get("aim", state(foe)["aim"]), int(plan["volley"])):
                    bullets.append({"origin": here + dir * (radius + 4.0), "dir": dir,
                        "speed": float(spec.get("speed", 140.0)), "style": String(spec.get("style", "orb"))})
                actions.append({"type": "bullets", "bullets": bullets, "spec": spec})
                plan["volley"] = int(plan["volley"]) + 1
            if int(plan["volley"]) >= repeat:
                plan["status"] = "done"
        "spiral":
            var rate: float = maxf(0.5, float(spec.get("rate", 6.0)))
            var duration: float = float(spec.get("duration", 2.0))
            var total: int = maxi(1, int(floorf(duration * rate)))
            while int(plan["volley"]) < total and float(plan["t"]) >= float(plan["volley"]) / rate - 0.0001:
                var bullets: Array = []
                for angle in spiral_angles(spec, float(plan["base"]), int(plan["volley"])):
                    var dir: Vector2 = Vector2.RIGHT.rotated(deg_to_rad(float(angle)))
                    bullets.append({"origin": here + dir * (radius + 4.0), "dir": dir,
                        "speed": float(spec.get("speed", 100.0)), "style": String(spec.get("style", "orb"))})
                actions.append({"type": "bullets", "bullets": bullets, "spec": spec})
                plan["volley"] = int(plan["volley"]) + 1
            if int(plan["volley"]) >= total:
                plan["status"] = "done"
        "beam":
            var duration: float = maxf(0.05, float(spec.get("duration", 1.5)))
            var progress: float = clampf(float(plan["t"]) / duration, 0.0, 1.0)
            var segments: Array = []
            for angle in beam_angles(spec, plan.get("aim", state(foe)["aim"]), progress):
                var dir: Vector2 = Vector2.RIGHT.rotated(float(angle))
                var length: float = beam_length(here, dir, float(spec.get("length", 240.0)),
                    world.get("blocked", {}))
                segments.append({"from": here + dir * (radius * 0.6), "to": here + dir * length,
                    "width": float(spec.get("width", 8.0))})
            state(foe)["beams"] = segments
            actions.append({"type": "beam", "segments": segments, "spec": spec})
            if float(plan["t"]) >= duration:
                state(foe)["beams"] = []
                plan["status"] = "done"
        "charge":
            var path: Array = plan.get("path", [])
            var travel: float = float(spec.get("speed", 300.0)) * delta
            var position: Vector2 = foe["pos"]
            var segment: int = int(plan.get("segment", 0))
            while travel > 0.0 and segment < path.size() - 1:
                var target: Vector2 = path[segment + 1]
                var gap: float = position.distance_to(target)
                if gap <= travel:
                    position = target
                    travel -= gap
                    segment += 1
                else:
                    position += (target - position).normalized() * travel
                    travel = 0.0
            if segment < path.size() - 1:
                var heading: Vector2 = Vector2(path[segment + 1]) - position
                if heading.length_squared() > 0.0001:
                    foe["facing"] = Enemies.facing_of(heading)
                    foe["aim"] = heading.normalized()
            foe["pos"] = position
            plan["segment"] = segment
            if not bool(plan["hit"]) and position.distance_to(player) <= radius + Enemies.PLAYER_RADIUS + 2.0:
                plan["hit"] = true
                actions.append({"type": "boss_strike", "kind": "charge", "spec": spec, "hit": true,
                    "direction": Vector2(foe.get("aim", Vector2.RIGHT))})
            if segment >= path.size() - 1:
                plan["status"] = "done"
                var stun: float = float(spec.get("stun", 0.0))
                if stun > 0.0:
                    actions.append({"type": "wall_stun", "spec": spec})
                    var st: Dictionary = state(foe)
                    st["telegraphs"] = []
                    # The rest of the pattern is skipped: the boss is open.
                    for other in st["plans"]:
                        other["status"] = "done"
                    _set_mode(foe, "stunned", stun)
                    foe["state"] = "stunned"
        "move":
            var target: Vector2 = plan.get("target", here)
            var speed: float = float(spec.get("speed", 140.0))
            if bool(spec.get("teleport", false)):
                foe["pos"] = target
                plan["status"] = "done"
                return
            Enemies._step_toward(foe, target, speed * delta, world.get("blocked", {}))
            if Vector2(foe["pos"]).distance_to(target) < 4.0 or float(plan["t"]) >= float(spec.get("duration", 1.2)):
                plan["status"] = "done"


# --- Geometry (pure; the gap tests read these) --------------------------------------

## Bullet angles (degrees) of ring volley `volley`: `count` slots from `base`
## (+ `rotate` per volley) minus the gap windows.
static func ring_angles(spec: Dictionary, base: float, volley: int) -> Array:
    var count: int = maxi(1, int(spec.get("count", 16)))
    var step_deg: float = 360.0 / float(count)
    var start: float = base + float(spec.get("rotate", 0.0)) * float(volley)
    var skipped: Dictionary = {}
    for slot in ring_gap_slots(spec):
        skipped[slot] = true
    var angles: Array = []
    for i in range(count):
        if not skipped.has(i):
            angles.append(fposmod(start + step_deg * float(i), 360.0))
    return angles


## Slot indices left empty: `gaps` windows of `gap_slots` slots, evenly spread.
static func ring_gap_slots(spec: Dictionary) -> Array:
    var count: int = maxi(1, int(spec.get("count", 16)))
    var gaps: int = maxi(0, int(spec.get("gaps", 1)))
    var width: int = maxi(1, int(spec.get("gap_slots", 2)))
    var slots: Array = []
    for g in range(gaps):
        var first: int = int(floorf(float(g) * float(count) / float(maxi(1, gaps))))
        for k in range(width):
            slots.append((first + k) % count)
    return slots


## Gap windows of ring volley `volley` as [from_deg, to_deg] (the empty arc
## between the bullets on either side), for the telegraph.
static func ring_gap_windows(spec: Dictionary, base: float, volley: int) -> Array:
    var count: int = maxi(1, int(spec.get("count", 16)))
    var step_deg: float = 360.0 / float(count)
    var start: float = base + float(spec.get("rotate", 0.0)) * float(volley)
    var gaps: int = maxi(0, int(spec.get("gaps", 1)))
    var width: int = maxi(1, int(spec.get("gap_slots", 2)))
    var windows: Array = []
    for g in range(gaps):
        var first: int = int(floorf(float(g) * float(count) / float(maxi(1, gaps))))
        windows.append([start + step_deg * float(first - 1), start + step_deg * float(first + width)])
    return windows


## Bullet directions of fan volley `volley`: `count` over `spread` degrees
## around `aim`, alternately shifted by ±stagger/2 on repeats.
static func fan_dirs(spec: Dictionary, aim: Vector2, volley: int) -> Array:
    var count: int = maxi(1, int(spec.get("count", 5)))
    var spread: float = deg_to_rad(float(spec.get("spread", 45.0)))
    var shift: float = deg_to_rad(float(spec.get("stagger", 0.0))) * (0.5 if volley % 2 == 1 else 0.0)
    var dirs: Array = []
    for i in range(count):
        var t: float = 0.0 if count == 1 else float(i) / float(count - 1) - 0.5
        dirs.append(aim.rotated(spread * t + shift))
    return dirs


## Bullet angles (degrees) of spiral volley `volley`.
static func spiral_angles(spec: Dictionary, base: float, volley: int) -> Array:
    var arms: int = maxi(1, int(spec.get("arms", 2)))
    var rate: float = maxf(0.5, float(spec.get("rate", 6.0)))
    var angle: float = base + float(spec.get("spin", 60.0)) * float(volley) / rate
    var result: Array = []
    for arm in range(arms):
        result.append(fposmod(angle + 360.0 * float(arm) / float(arms), 360.0))
    return result


## Beam angles (radians) at `progress` 0..1 of the sweep: from aim - sweep/2
## to aim + sweep/2; a mirrored twin sweeps the other way.
static func beam_angles(spec: Dictionary, aim: Vector2, progress: float) -> Array:
    var sweep: float = deg_to_rad(float(spec.get("sweep", 90.0)))
    var centre: float = aim.angle()
    var angle: float = centre - sweep * 0.5 + sweep * progress
    var angles: Array = [angle]
    if bool(spec.get("mirror", false)):
        angles.append(centre + sweep * 0.5 - sweep * progress)
    return angles


## Length of a beam from `origin` along `dir`, stopped by obstacles and walls.
static func beam_length(origin: Vector2, dir: Vector2, length: float, blocked: Dictionary) -> float:
    var travelled := 0.0
    while travelled < length:
        var point: Vector2 = origin + dir * (travelled + 4.0)
        if not Layout.ARENA.has_point(point) or blocked.has(Room.cell_of(point)):
            break
        travelled += 4.0
    return travelled


## Centre angle (radians) of a shockwave's gap: opposite the crawler's side
## rotated by the wave's `gap_offset` (so the first wave opens toward the
## crawler's flank, never straight at it: you have to move to use it).
static func wave_gap_center(wave: Dictionary, aim: Vector2) -> float:
    return aim.angle() + deg_to_rad(90.0 + float(wave.get("gap_offset", 0.0)))


## A charge lane from `start` along `dir`: straight until an obstacle or wall
## would stop an actor of `radius`, then reflected off the blocking axis while
## `bounces` remain, at most `distance` px. Returns the corner points.
static func charge_path(start: Vector2, dir: Vector2, distance: float, bounces: int, radius: float,
        blocked: Dictionary) -> Array:
    var points: Array = [start]
    var position: Vector2 = start
    var heading: Vector2 = dir.normalized() if dir.length_squared() > 0.0001 else Vector2.RIGHT
    var left: float = distance
    var bounces_left: int = bounces
    var step := 3.0
    var guard := 0
    while left > 0.0 and guard < 2000:
        guard += 1
        var next: Vector2 = position + heading * minf(step, left)
        if Room.can_occupy(next, radius, blocked):
            left -= position.distance_to(next)
            position = next
            continue
        if bounces_left <= 0:
            break
        var x_free: bool = Room.can_occupy(position + Vector2(heading.x * step, 0.0), radius, blocked)
        var y_free: bool = Room.can_occupy(position + Vector2(0.0, heading.y * step), radius, blocked)
        if not x_free:
            heading.x = -heading.x
        if not y_free:
            heading.y = -heading.y
        if x_free and y_free:
            heading = -heading
        points.append(position)
        bounces_left -= 1
    points.append(position)
    return points


## True when a swipe from `origin` along `aim` reaches `target`.
static func swipe_hits(origin: Vector2, aim: Vector2, spec: Dictionary, target: Vector2) -> bool:
    var toward: Vector2 = target - origin
    var distance: float = toward.length()
    if distance > float(spec.get("reach", 34.0)) + Enemies.PLAYER_RADIUS:
        return false
    if distance < 0.01:
        return true
    var half: float = deg_to_rad(float(spec.get("arc", 120.0))) * 0.5
    return absf(aim.angle_to(toward)) <= half + atan2(Enemies.PLAYER_RADIUS, distance)


## Where a `move` step goes: centre, stage (north strip above the crawler),
## the far corner from the crawler, or the crawler's side.
static func move_target(spec: Dictionary, here: Vector2, player: Vector2) -> Vector2:
    match String(spec.get("to", "center")):
        "stage":
            return Vector2(clampf(player.x, STAGE_X[0], STAGE_X[1]), STAGE_Y)
        "far":
            return Vector2(504.0 if player.x < Layout.MID.x else 40.0,
                248.0 if player.y < Layout.MID.y else 40.0)
        "player":
            return player + (here - player).normalized() * 48.0
    return Layout.MID


# --- Hazard primitives --------------------------------------------------------------

## Hazard entries (hazards.gd shape) for a debris / puddle / spotlight / pyro
## step. Positions come from `rng` (seeded by the step plan) on walkable cells.
static func hazard_entries(spec: Dictionary, here: Vector2, player: Vector2, blocked: Dictionary,
        rng: RandomNumberGenerator, source: String) -> Array:
    var kind: String = String(spec.get("type", "debris"))
    var color: Color = Color(String(spec.get("color", {"debris": "#d9a066", "puddle": "#9bd34a",
        "spotlight": "#fff3b0", "pyro": "#ff6a2a"}.get(kind, "#ff9c5a"))))
    var entries: Array = []
    match kind:
        "pyro":
            for line in spec.get("lines", []):
                entries.append_array(pyro_line(spec, line, player, blocked, rng, source, color))
        _:
            var count: int = maxi(1, int(spec.get("count", 1)))
            var radius: float = float(spec.get("radius", 16.0))
            var spots: Array = []
            if bool(spec.get("on_player", false)):
                spots.append(player)
            if bool(spec.get("at_corners", false)):
                var corners: Array = [Vector2(56, 56), Vector2(488, 56), Vector2(488, 232), Vector2(56, 232)]
                var first: int = rng.randi_range(0, 3)
                for k in range(count):
                    spots.append(corners[(first + k * 2 + k / 2) % 4])
            var spread: float = float(spec.get("spread", 0.0))
            for _attempt in range(count * 30):
                if spots.size() >= count:
                    break
                var point: Vector2
                if spread > 0.0:
                    point = player + Vector2.RIGHT.rotated(rng.randf() * TAU) * rng.randf_range(spread * 0.5, spread)
                else:
                    point = Room.cell_center(Vector2i(rng.randi_range(1, Room.COLUMNS - 2),
                        rng.randi_range(1, Room.ROWS - 2)))
                if not Layout.ARENA.grow(-radius).has_point(point) or blocked.has(Room.cell_of(point)):
                    continue
                var crowded := false
                for other in spots:
                    if point.distance_to(other) < radius * 1.8:
                        crowded = true
                        break
                if not crowded:
                    spots.append(point)
            for point in spots:
                var extra := {"color": color, "boss_hazard": true}
                if spec.has("label"):
                    extra["label"] = String(spec["label"])
                var duration: float = float(spec.get("duration", 0.2 if kind == "debris" else 0.5))
                if kind == "puddle":
                    extra["interval"] = float(spec.get("tick", 1.0))
                    extra["status"] = String(spec.get("status", ""))
                    extra["grow_to"] = float(spec.get("grow_to", radius))
                    extra["grow_rate"] = (float(spec.get("grow_to", radius)) - radius) \
                        / maxf(0.1, float(spec.get("grow_time", 2.0)))
                if kind == "spotlight":
                    # The first light hunts the crawler; the others flank it.
                    var index: int = entries.size()
                    var offset: Vector2 = Vector2.ZERO
                    if index > 0:
                        offset = Vector2.RIGHT.rotated(rng.randf() * TAU + TAU * float(index) / float(count)) \
                            * float(spec.get("spread", 60.0))
                    extra["track"] = float(spec.get("follow", 1.0))
                    extra["track_speed"] = float(spec.get("follow_speed", 110.0))
                    extra["track_offset"] = offset
                    point = (point + offset * 0.5).clamp(Vector2(radius, radius), Layout.ARENA.size - Vector2(radius, radius))
                entries.append(Hazards.make("boss_" + kind, point, radius,
                    float(spec.get("telegraph", 0.9)), int(spec.get("damage", 2)), duration, source, extra))
    return entries


## One pyro line: flame columns every 2 x radius across the room along `axis`
## (row or column) through the crawler (or `offset` px from it), leaving a
## gap of at least `gap` px at a seeded place. Columns on obstacles are skipped.
static func pyro_line(spec: Dictionary, line: Dictionary, player: Vector2, blocked: Dictionary,
        rng: RandomNumberGenerator, source: String, color: Color) -> Array:
    var radius: float = float(spec.get("radius", 12.0))
    var row: bool = String(line.get("axis", "row")) == "row"
    var fixed: float = player.y if row else player.x
    if String(line.get("at", "player")) == "offset":
        fixed += float(line.get("offset", 64.0))
    var span: float = Layout.ARENA.size.x if row else Layout.ARENA.size.y
    var limit: float = Layout.ARENA.size.y if row else Layout.ARENA.size.x
    if fixed < radius or fixed > limit - radius:
        return []
    var gap: float = float(spec.get("gap", 56.0))
    var gap_start: float = rng.randf_range(radius * 2.0, span - gap - radius * 2.0)
    var entries: Array = []
    var along: float = radius
    while along <= span - radius:
        if along + radius > gap_start and along - radius < gap_start + gap:
            along += radius * 2.0
            continue
        var point: Vector2 = Vector2(along, fixed) if row else Vector2(fixed, along)
        if not blocked.has(Room.cell_of(point)):
            entries.append(Hazards.make("boss_pyro", point, radius, float(spec.get("telegraph", 1.0)),
                int(spec.get("damage", 4)), float(spec.get("duration", 0.5)), source,
                {"color": color, "boss_hazard": true, "pyro_gap": [gap_start, gap_start + gap],
                    "pyro_axis": "row" if row else "column"}))
        along += radius * 2.0
    return entries


# --- Shockwaves (moving rings; Combat keeps the list) -----------------------------

## Grows every shockwave by `delta` and returns the ones that reach the
## crawler (`player_pos`, `radius`, `invulnerable`): the crawler is inside
## the ring band and not in its gap. Each wave hits at most once; expired
## waves are removed in place.
static func step_waves(waves: Array, delta: float, player_pos: Vector2, player_radius: float,
        invulnerable: bool) -> Array:
    var hits: Array = []
    for i in range(waves.size() - 1, -1, -1):
        var wave: Dictionary = waves[i]
        if float(wave.get("delay", 0.0)) > 0.0:
            wave["delay"] = float(wave["delay"]) - delta
            continue
        wave["radius"] = float(wave["radius"]) + float(wave["speed"]) * delta
        if float(wave["radius"]) > float(wave["max_radius"]):
            waves.remove_at(i)
            continue
        if bool(wave.get("hit", false)) or invulnerable:
            continue
        if wave_touches(wave, player_pos, player_radius):
            wave["hit"] = true
            hits.append(wave)
    return hits


## True when `point` (radius `size`) is in the ring band and outside the gap.
static func wave_touches(wave: Dictionary, point: Vector2, size: float) -> bool:
    var offset: Vector2 = point - Vector2(wave["center"])
    if absf(offset.length() - float(wave["radius"])) > float(wave["thickness"]) * 0.5 + size:
        return false
    return not in_gap(wave, offset.angle())


static func in_gap(wave: Dictionary, angle: float) -> bool:
    return absf(angle_difference(float(wave["gap_center"]), angle)) <= float(wave["gap"]) * 0.5


# --- Beams ---------------------------------------------------------------------------

## True when a circle at `point` (radius `size`) touches a beam segment.
static func beam_touches(segment: Dictionary, point: Vector2, size: float) -> bool:
    var from: Vector2 = segment["from"]
    var to: Vector2 = segment["to"]
    var closest: Vector2 = Geometry2D.get_closest_point_to_segment(point, from, to)
    return closest.distance_to(point) <= float(segment.get("width", 8.0)) * 0.5 + size


# --- Movement ---------------------------------------------------------------------

## Movement for this frame: `hold` stands still, `chase` walks at the
## crawler, `track` follows the boss's behaviour (chase / kite / stage).
static func _move(foe: Dictionary, definition: Dictionary, delta: float, world: Dictionary,
        how: String) -> void:
    if how == "hold":
        _aim_face(foe, world["player_pos"])
        return
    var mode: String = String(definition.get("behavior", {}).get("mode", "chase"))
    if how == "chase":
        mode = "chase"
    if mode == "stage":
        var target: Vector2 = move_target({"to": "stage"}, foe["pos"], world["player_pos"])
        Enemies._step_toward(foe, target, Enemies.move_speed(foe, definition) * delta, world.get("blocked", {}))
        _aim_face(foe, world["player_pos"])
        return
    var view: Dictionary = definition
    if how == "chase" and String(definition.get("behavior", {}).get("mode", "chase")) != "chase":
        view = definition.duplicate()
        view["behavior"] = definition.get("behavior", {}).duplicate()
        view["behavior"]["mode"] = "chase"
    Enemies.advance(foe, view, delta, world["player_pos"], world.get("blocked", {}), world)


static func _aim_face(foe: Dictionary, point: Vector2) -> void:
    var toward: Vector2 = point - Vector2(foe["pos"])
    if toward.length_squared() > 0.0001:
        foe["facing"] = Enemies.facing_of(toward)


# --- Damage numbers -----------------------------------------------------------------

## {to_hit, die, bonus, mult} for a damaging step of a scripted enemy: the
## step's `die` and `bonus` (default d6 + 0) with the boss's ability modifier
## (`ability`, STR for swipes/slams/charges, else DEX) and veteran scaling.
static func numbers(foe: Dictionary, definition: Dictionary, spec: Dictionary) -> Dictionary:
    var kind: String = String(spec.get("type", ""))
    var ability: String = String(spec.get("ability", "STR" if ["swipe", "slam", "charge"].has(kind) else "DEX"))
    var scores: Dictionary = definition.get("scores", {})
    return {
        "to_hit": RPG.attack_bonus(scores, ability, int(definition.get("level", 1)), true)
            + int(foe.get("attack_bonus_add", 0)),
        "die": int(spec.get("die", 6)),
        "bonus": int(spec.get("bonus", 0)) + int(foe.get("damage_bonus_add", 0)),
        "mult": float(foe.get("damage_mult", 1.0))
    }


## Highest non-critical hit of a step (die + bonus + ability modifier), or the
## flat damage of a hazard step. Used by the validator against the band cap.
static func max_hit(definition: Dictionary, spec: Dictionary) -> int:
    var kind: String = String(spec.get("type", ""))
    if ["debris", "puddle", "spotlight", "pyro"].has(kind):
        return int(spec.get("damage", 0))
    if not DAMAGING.has(kind):
        return 0
    var ability: String = String(spec.get("ability", "STR" if ["swipe", "slam", "charge"].has(kind) else "DEX"))
    return int(spec.get("die", 6)) + int(spec.get("bonus", 0)) \
        + RPG.modifier(int(definition.get("scores", {}).get(ability, 10)))


# --- Gaps and validation -------------------------------------------------------------

## Dodge-gap report of one step: {ok, min_gap_px, detail}. Bullet primitives
## need, in every volley, an empty arc of at least `min_gap` px at `radius`
## px from the boss (rings: the widest gap; fans: outside the fan, which is
## always open while spread < 360; spirals: between arms); slams need a
## shockwave gap that wide at the wave's start radius; beams must leave at
## least 60 degrees unswept; charges must be narrower than the room; pyro
## lines must keep their `gap`; ground hazards may cover at most 35 % of the
## arena per step.
static func gap_report(spec: Dictionary, min_gap: float = 24.0, radius: float = 60.0) -> Dictionary:
    var kind: String = String(spec.get("type", ""))
    var arena: float = Layout.ARENA.size.x * Layout.ARENA.size.y
    match kind:
        "ring":
            var widest := 0.0
            for volley in range(maxi(1, int(spec.get("repeat", 1)))):
                widest = maxf(widest, widest_gap_px(ring_angles(spec, 0.0, volley), radius))
            return {"ok": widest >= min_gap, "min_gap_px": widest, "detail": "ring widest gap"}
        "fan":
            var spread: float = float(spec.get("spread", 45.0)) + float(spec.get("stagger", 0.0))
            var open: float = deg_to_rad(360.0 - spread) * radius
            return {"ok": spread < 300.0 and open >= min_gap, "min_gap_px": open, "detail": "fan open arc"}
        "spiral":
            var arms: int = maxi(1, int(spec.get("arms", 2)))
            var between: float = deg_to_rad(360.0 / float(arms)) * radius - 2.0 * CRAWLER_HIT
            return {"ok": arms <= 6 and between >= min_gap, "min_gap_px": between, "detail": "spiral arm gap"}
        "beam":
            var sweep: float = float(spec.get("sweep", 90.0)) * (2.0 if bool(spec.get("mirror", false)) else 1.0)
            var open: float = deg_to_rad(maxf(0.0, 360.0 - sweep)) * radius
            return {"ok": sweep <= 300.0, "min_gap_px": open, "detail": "beam unswept arc"}
        "slam":
            var narrowest := INF
            for wave in spec.get("waves", []):
                var start: float = float(spec.get("radius", 40.0)) * 0.6
                narrowest = minf(narrowest, deg_to_rad(float(wave.get("gap", 0.0))) * maxf(start, radius)
                    - float(wave.get("thickness", 10.0)))
            if narrowest == INF:
                narrowest = 999.0
            return {"ok": narrowest >= min_gap, "min_gap_px": narrowest, "detail": "shockwave gap"}
        "charge":
            var width: float = float(spec.get("width", 24.0))
            return {"ok": width <= 48.0, "min_gap_px": Layout.ARENA.size.y - width, "detail": "charge lane"}
        "pyro":
            var gap: float = float(spec.get("gap", 0.0))
            return {"ok": gap >= maxf(min_gap, 2.0 * CRAWLER_HIT + 16.0), "min_gap_px": gap, "detail": "pyro gap"}
        "debris", "puddle", "spotlight":
            var size: float = maxf(float(spec.get("radius", 16.0)), float(spec.get("grow_to", 0.0)))
            var covered: float = float(maxi(1, int(spec.get("count", 1)))) * PI * size * size
            return {"ok": covered <= 0.35 * arena, "min_gap_px": arena - covered, "detail": "ground cover"}
    return {"ok": true, "min_gap_px": 999.0, "detail": "no hit shape"}


## Widest empty arc (px) between consecutive bullet angles (degrees) at
## `radius`, minus the room each bullet takes (CRAWLER_HIT on both sides).
static func widest_gap_px(angles: Array, radius: float) -> float:
    if angles.size() <= 1:
        return TAU * radius
    var sorted: Array = angles.duplicate()
    sorted.sort()
    var widest := 0.0
    for i in range(sorted.size()):
        var a: float = float(sorted[i])
        var b: float = float(sorted[(i + 1) % sorted.size()]) + (360.0 if i == sorted.size() - 1 else 0.0)
        widest = maxf(widest, deg_to_rad(b - a) * radius - 2.0 * CRAWLER_HIT)
    return widest


## Every problem in the boss scripts of `catalogue`; empty means valid.
## Checks: each `script` exists; bosses have 2-3 phases and mini-bosses 1-2,
## `below` starts at 1.0 and decreases; every phase lists >= 2 known patterns
## (so the no-repeat rule can hold); patterns have a telegraph >= the area
## minimum and known primitives with a dodge gap (gap_report); bullet speed
## within the band's projectile max; every hit within the boss cap (50 % of
## the band's reference HP, mini-bosses the band max hit + 50 %); summons name
## summon-capable, non-boss enemies; challenges use known types.
static func validate(catalogue: Dictionary) -> Array[String]:
    var problems: Array[String] = []
    var data: Dictionary = data_of(catalogue)
    var scripts: Dictionary = data.get("scripts", {})
    var area_min: float = float(catalogue.get("ai", {}).get("area_min_wind_up", 0.4))
    var min_gap: float = float(data.get("defaults", {}).get("min_gap_px", 24.0))
    var challenge_types: Array = ["boss_no_hit_phase", "boss_speed_phase", "boss_dodges", "boss_melee_finish"]
    for enemy_id in catalogue.get("enemies", {}).keys():
        var definition: Dictionary = catalogue["enemies"][enemy_id]
        if not is_scripted(definition):
            continue
        var script_id: String = String(definition["script"])
        if not scripts.has(script_id):
            problems.append("%s: unknown boss script '%s'" % [enemy_id, script_id])
            continue
        var script: Dictionary = scripts[script_id]
        var boss: bool = bool(definition.get("boss", false))
        var phases: Array = script.get("phases", [])
        var low: int = 2 if boss else 1
        var high: int = 3 if boss else 2
        if phases.size() < low or phases.size() > high:
            problems.append("%s: %s needs %d-%d phases (has %d)" % [script_id,
                "a boss" if boss else "a mini-boss", low, high, phases.size()])
        var band: Dictionary = Enemies.band_rules(catalogue, int(definition.get("band", 1)))
        var cap: int = int(floorf(float(band.get("ref_hp", 20)) * 0.5)) if boss \
            else int(ceilf(float(band.get("max_hit", 7)) * 1.5))
        var speed_cap: float = float(band.get("projectile_max", 200))
        var previous := 2.0
        for i in range(phases.size()):
            var phase: Dictionary = phases[i]
            var below: float = float(phase.get("below", -1.0))
            if (i == 0 and below != 1.0) or below <= 0.0 or below >= previous:
                problems.append("%s: phase %d 'below' must start at 1.0 and decrease" % [script_id, i])
            previous = below
            var entries: Array = phase.get("patterns", [])
            if entries.size() < 2:
                problems.append("%s: phase %d needs at least two patterns" % [script_id, i])
            for entry in entries:
                if not script.get("patterns", {}).has(String(entry.get("id", ""))):
                    problems.append("%s: phase %d uses unknown pattern '%s'" % [script_id, i, entry.get("id", "")])
                elif float(entry.get("weight", 1.0)) <= 0.0:
                    problems.append("%s: phase %d pattern '%s' needs a positive weight" % [script_id, i, entry["id"]])
            for arena_step in phase.get("arena", {}).get("steps", []):
                problems.append_array(_validate_step(catalogue, script_id + ".arena", definition,
                    arena_step, cap, speed_cap, min_gap))
        for pattern_id in script.get("patterns", {}).keys():
            var spec: Dictionary = script["patterns"][pattern_id]
            var label: String = "%s.%s" % [script_id, pattern_id]
            if float(spec.get("telegraph", 0.0)) < area_min - 0.0001:
                problems.append("%s: telegraph %.2f s is below %.2f s" % [label,
                    float(spec.get("telegraph", 0.0)), area_min])
            if not MOVES.has(String(spec.get("move", "hold"))):
                problems.append("%s: unknown move '%s'" % [label, spec.get("move", "")])
            if Array(spec.get("steps", [])).is_empty():
                problems.append("%s: needs at least one step" % label)
            for step_spec in spec.get("steps", []):
                problems.append_array(_validate_step(catalogue, label, definition, step_spec, cap,
                    speed_cap, min_gap))
        for challenge in script.get("challenges", []):
            if not challenge_types.has(String(challenge.get("type", ""))):
                problems.append("%s: unknown boss challenge type '%s'" % [script_id, challenge.get("type", "")])
            if String(challenge.get("text", "")).is_empty() or String(challenge.get("text", "")).length() > 72:
                problems.append("%s: boss challenge text must be 1-72 characters" % script_id)
        if boss and Array(script.get("challenges", [])).is_empty():
            problems.append("%s: bosses need at least one sponsor challenge" % script_id)
        for key in ["title", "sponsor"]:
            if String(script.get(key, "")).is_empty():
                problems.append("%s: missing %s" % [script_id, key])
    return problems


static func _validate_step(catalogue: Dictionary, label: String, definition: Dictionary,
        spec: Dictionary, cap: int, speed_cap: float, min_gap: float) -> Array[String]:
    var problems: Array[String] = []
    var kind: String = String(spec.get("type", ""))
    if not PRIMITIVES.has(kind):
        problems.append("%s: unknown primitive '%s' (expected one of %s)" % [label, kind, ", ".join(PRIMITIVES)])
        return problems
    var report: Dictionary = gap_report(spec, min_gap)
    if not bool(report["ok"]):
        problems.append("%s: %s leaves no dodgeable gap (%s %.1f px)" % [label, kind,
            report["detail"], float(report["min_gap_px"])])
    if BULLETS.has(kind) and (float(spec.get("speed", 0.0)) <= 0.0 or float(spec.get("speed", 0.0)) > speed_cap):
        problems.append("%s: bullet speed must be within 0..%s" % [label, speed_cap])
    if max_hit(definition, spec) > cap:
        problems.append("%s: max hit %d exceeds the cap %d" % [label, max_hit(definition, spec), cap])
    if ["debris", "puddle", "spotlight", "pyro"].has(kind) and float(spec.get("telegraph", 0.0)) < 0.6:
        problems.append("%s: ground hazards need a telegraph of at least 0.6 s" % label)
    if kind == "summon":
        var minion: Dictionary = catalogue.get("enemies", {}).get(String(spec.get("id", "")), {})
        if minion.is_empty() or bool(minion.get("boss", false)) or NON_SUMMONABLE.has(String(minion.get("role", ""))):
            problems.append("%s: summon id '%s' must be a normal enemy" % [label, spec.get("id", "")])
        if int(spec.get("count", 0)) < 1 or int(spec.get("cap", 0)) < 1:
            problems.append("%s: summon count and cap must be at least 1" % label)
    if kind == "charge" and float(spec.get("speed", 0.0)) > Enemies.MAX_CHARGE_SPEED + 0.01:
        problems.append("%s: charge speed must be at most %.0f" % [label, Enemies.MAX_CHARGE_SPEED])
    return problems


const NON_SUMMONABLE := ["boss", "miniboss", "elite"]
