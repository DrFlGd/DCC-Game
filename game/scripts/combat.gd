extends Node
## Combat: projectiles, melee arcs, d20 hit resolution, enemy AI and attacks.
##
## Enemy turns: update_enemies() steps each enemy's state machine
## (enemy_system.gd step(): dormant -> idle -> winding_up -> resolve ->
## recovery, plus dashing/stunned) and resolves the actions it returns here:
## strikes roll d20 against the crawler, volleys spawn projectiles, puddles and
## death bursts become `hazards`, summons and support casts change the room.
##
## Room data (enemies, obstacles) is read from `RunState.current_room()`; the
## enemy dictionaries are the persisted room state, so HP survives revisits.
## Every point of damage goes through apply_damage(), which is the single place
## that changes HP and emits `Events.enemy_damaged` / `enemy_killed` /
## `player_damaged` / `player_died`. All d20 and damage rolls use `RunState.rng`
## in a fixed order, which keeps seeded runs reproducible.
##
## Wave 2B: the crawler's attacks read the equipped weapon through
## Loadout.attack_profile() (ContentDB.attack_profile + passives + statuses):
## melee arc / thrust / spin, ranged single / spread / burst / beam, with
## pierce. Statuses (status_system.gd) and item triggers (effect_runner.gd)
## run inside apply_damage(); the weapon's knockback rides in the damage
## context (`knockback`, `direction`) and 2D's finalise step applies it.
## Wave 2D (feel): apply_damage() finalises with hit feedback (fx.gd: hit-stop,
## flash, numbers, shake, death bursts) and then knockback; the dodge hook
## on_player_dodged() and the attack movement penalty player_move_multiplier()
## live here too. Feedback never touches RunState.rng.
## Gameplay rework PR 6 (builds): player shots carry the perk projectile
## stats (bounces off walls, homing after HOMING_DELAY s, growth with distance,
## size), Closing Argument marks the last shot of a pull as a forced critical
## (force_crit: the d20 is still rolled, so the RNG order holds), melee swings
## with the `reflect` stat bat enemy bullets back, `on_crit` fires after
## on_hit, spawn_shards() / chain_damage() serve the effect runner, enemy
## strikes pass their attacker and damage_kind to on_damage_taken (thorns), and
## perk_fx holds the blast / bolt / fire presentation the renderer draws.
## Gameplay rework PR 7: scripted enemies (bosses and mini-bosses) are stepped
## by `bosses` (boss_runtime.gd over boss_brain.gd) instead of
## Enemies.step(); elite behaviour modifiers run in `elites`
## (elite_behaviours.gd): both hook into the damage pipeline here.
## Royal cat rework: the caster companion's magic missiles are projectiles
## with owner "companion" (spawn_companion_missile): they home on their
## target, never touch RunState.rng (the Companion node rolls their damage
## with its own RNG in missile_hit()), never hit the crawler and fizzle on
## obstacles without breaking props.
const Contents = preload("res://scripts/room_contents.gd")
const Enemies = preload("res://scripts/enemy_system.gd")
const RPG = preload("res://scripts/rpg_rules.gd")
const Player = preload("res://scripts/player.gd")
const Hazards = preload("res://scripts/hazards.gd")
const Loadout = preload("res://scripts/loadout.gd")
const StatusSystem = preload("res://scripts/status_system.gd")
const EffectRunner = preload("res://scripts/effect_runner.gd")
const Fx = preload("res://scripts/fx.gd")
const Settings = preload("res://scripts/core/settings.gd")
const Waves = preload("res://scripts/waves.gd")
const ShowRules = preload("res://scripts/show/show_rules.gd")
const BossRuntime = preload("res://scripts/boss/boss_runtime.gd")
const EliteBehaviours = preload("res://scripts/boss/elite_behaviours.gd")

## The starting nail pistol's numbers (weapons.json is the source of truth;
## gameplay rework PR 3: 380 px/s over 600 px, every shot that touches lands).
const PLAYER_SHOT_SPEED := 380.0
const PLAYER_SHOT_TTL := 600.0 / 380.0
const PLAYER_SHOT_DIE := 6
const PLAYER_SHOT_SPAWN := 9.0
const MELEE_REACH := 32.0
const MELEE_ARC_DOT := 0.45
const MELEE_DIE := 6
## Default enemy bullet lifetime; `feel.projectiles.enemy_ttl` overrides it.
const ENEMY_SHOT_TTL := 2.6
const PROJECTILE_RADIUS := 2.0
const HIT_SLOP := 3.0
## Half-width of a thrust's hit capsule (COMBAT_AND_RPG §4.1: 10 px wide).
const THRUST_HALF_WIDTH := 5.0
## Seconds a beam tick stays drawn.
const BEAM_FLASH := 0.08
## Damage sources that credit the crawler with a kill (on_kill triggers).
const PLAYER_SOURCES := ["player", "status:", "effect:"]
## PR 4: damage sources that count as environment kills (enemy_killed_by).
const ENVIRONMENT_SOURCES := ["env:", "trap:", "hazard:"]
## PR 6: seconds before a homing shot starts to steer, how far it looks for a
## target, how long perk effects stay drawn, shard and reflect numbers.
const HOMING_DELAY := 0.2
const HOMING_RANGE := 200.0
const PERK_FX_SECONDS := {"blast": 0.3, "bolt": 0.18, "fire": 0.35, "reflect": 0.2,
    "cast": 0.22, "missile_hit": 0.2}
## Royal cat missiles: seconds before they start to home, hit radius slack.
const MISSILE_HOMING_DELAY := 0.05
const MISSILE_HIT_SLOP := 3.0
const SHARD_RADIUS := 1.6
const REFLECT_SPEED := 340.0
## Single shots per Closing Argument crit (every Nth single shot).
const SINGLE_SHOT_CRIT_EVERY := 3
## Enemy puddle colours by status tag (drawn by hazards.gd).
const PUDDLE_COLORS := {"poisoned": Color("#9bd34a"), "burning": Color("#ff7a2e"),
    "slowed": Color("#4fa3ff")}

## Live projectiles: {pos, velocity, ttl, owner ("player"/"enemy"/"companion"),
## die, bonus, attack_bonus, source, mult}; companion missiles carry
## {target_id, speed, turn_rate, attack} instead of dice. Cleared on every
## room transition.
var projectiles: Array[Dictionary] = []
## Live ground hazards of the current room (hazards.gd entry shape: pos, radius,
## telegraph_remaining, damage, duration, source, kind, ...). Shared by grace
## debris, trap plates and enemy puddles. Cleared on every room transition.
var hazards: Array[Dictionary] = []
## Crawler velocity estimated from frame-to-frame movement (twin_shot lead).
var player_velocity := Vector2.ZERO
var _last_player_pos := Vector2.INF
var player: Player
var catalogue: Dictionary = {}
## Wave 2B: queued burst shots {delay, weapon_id} (fired from update_projectiles).
var pending_shots: Array[Dictionary] = []
## Wave 2B: beam ticks for the renderer {from, to, ttl}.
var beams: Array[Dictionary] = []
## Wave 2B: the last player swing for the renderer {pattern, origin, direction,
## reach, arc_degrees, width}; drawn while player.melee_flash > 0.
var last_swing: Dictionary = {}
## Wave 3E: the Companion node while the companion prototype is on, else null.
## Enemy strikes tagged `target: "companion"` and enemy bullets reach it
## through hit_companion(); apply_damage(companion, ...) forwards to
## Companion.take_damage().
var companion = null
## PR 4: PropSystem (set by Game): shots and swings also hit destructible
## props and cracked walls. null in tests that build Combat alone.
var props = null
## instance_id of the enemy the crawler damaged last (source "player"); the
## companion prefers it as a target.
var last_player_target := ""
## PR 6: perk presentation {kind: blast | bolt | fire | reflect, pos, to,
## radius, age, life}; aged in update_projectiles, drawn by RoomRenderer.
var perk_fx: Array[Dictionary] = []
## PR 6: orbiting blade positions (BuildSystem keeps them; the renderer draws).
var orbitals: Array = []
## Hit feedback state (fx.gd); RoomRenderer draws it, Game honours its hit-stop.
var fx = Fx.new()
## PR 5: dodge rolls started this run and the roll that last scored a close
## dodge (one per roll).
var _dodge_serial := 0
var _close_dodge_serial := -1
## Seconds of hit-stop left (the simulation freezes while > 0). Alias of fx.hitstop.
var hitstop: float:
    get:
        return fx.hitstop
    set(value):
        fx.hitstop = maxf(0.0, value)
## `feel` from prototype_rules.json (knockback, attack movement multipliers).
var feel: Dictionary = {}
## PR 7: boss patterns, shockwaves and phases; elite behaviours.
var bosses = null
var elites = null


func _init() -> void:
    bosses = BossRuntime.new(self)
    elites = EliteBehaviours.new(self)


func _ready() -> void:
    Events.room_entered.connect(_on_room_entered)
    Events.settings_changed.connect(_on_settings_changed)
    Events.player_healed.connect(_on_player_healed)
    Events.grace_started.connect(func(_seconds): fx.shake(Fx.SHAKE_HEAVY))


func setup(player_node: Player, enemy_catalogue: Dictionary) -> void:
    player = player_node
    catalogue = enemy_catalogue
    feel = RunState.config.get("feel", {})
    fx.configure(feel.get("hitstop", {}))
    _sync_settings()


## Every room entry (first visit or revisit) puts the room's enemies back on
## their spawn points, dormant for `encounters.dormancy` s. (Game clears
## hazards before the room swap.)
func _on_room_entered(_room_id: int, _kind: String, _entry: Dictionary, _first: bool) -> void:
    fx.clear()
    _last_player_pos = Vector2.INF
    player_velocity = Vector2.ZERO
    var dormancy: float = float(catalogue.get("encounters", {}).get("dormancy", 0.6))
    bosses.clear()
    for foe in enemies():
        Enemies.on_room_entered(foe, dormancy)
        # PR 7: elites announce themselves when they wake (elites.update()).


func enemies() -> Array:
    return RunState.current_room().get("enemies", [])


func blocked() -> Dictionary:
    return RunState.current_room().get("blocked", {})


func definition_of(foe: Dictionary) -> Dictionary:
    return catalogue["enemies"][foe["definition"]]


func clear_projectiles() -> void:
    projectiles.clear()
    if bosses != null:
        bosses.clear()
    pending_shots.clear()
    beams.clear()
    perk_fx.clear()


# --- Ground hazards (Wave 2E) -------------------------------------------------

## Adds a hazard entry (normalised by hazards.gd) and emits `hazard_spawned`.
func spawn_hazard(entry: Dictionary) -> Dictionary:
    Hazards.normalize(entry)
    hazards.append(entry)
    Events.hazard_spawned.emit(entry)
    return entry


func clear_hazards() -> void:
    hazards.clear()


## Steps every hazard and applies its hits: flat damage through apply_damage()
## (i-frames skip the crawler inside hazards.gd) and clock drains (PR 5:
## seconds) through RunState.add_time(-seconds, source).
func update_hazards(delta: float) -> void:
    if hazards.is_empty():
        return
    var hits: Array[Dictionary] = Hazards.step(hazards, delta, {
        "pos": player.world_position, "radius": Player.RADIUS,
        "invulnerable": player.is_invulnerable()}, enemies())
    for hit in hits:
        var source: String = String(hit["entry"]["source"])
        # Wave 2B: a hazard's `status` (spore puddles, firebombs, floods) is applied.
        var status: String = String(hit["entry"].get("status", ""))
        if hit["target"] is String:
            if int(hit["damage"]) > 0 and RunState.hp > 0:
                apply_damage(player, int(hit["damage"]), {"source": source, "status": status,
                    "damage_type": String(hit["entry"].get("damage_type", "physical"))})
            elif status != "" and RunState.hp > 0:
                StatusSystem.apply_default("player", status, source)
            if float(hit["seconds"]) > 0.0:
                RunState.add_time(-float(hit["seconds"]), source)
        elif int(hit["target"]["hp"]) > 0:
            apply_damage(hit["target"], int(hit["damage"]), {"source": source,
                "damage_type": String(hit["entry"].get("damage_type", "physical"))})
            if status != "" and int(hit["target"]["hp"]) > 0:
                StatusSystem.apply_default(hit["target"], status, source)


## Fires the equipped ranged weapon along the current aim (the cooldown is the
## Player's job; Game passes the profile's cooldown to try_fire). Patterns:
## single, spread (projectile_count over spread_degrees), burst (burst_count
## shots burst_interval apart, jittered by spread_degrees), beam (one hitscan
## tick per trigger, i.e. every `cooldown` seconds while held).
## wpn_nail_pistol reproduces the prototype shot exactly.
func player_fire() -> void:
    var profile: Dictionary = Loadout.attack_profile("ranged")
    var aim: Vector2 = player.aim_direction
    _fire_juice(profile, aim)
    elites.on_player_fired()
    # PR 6 Closing Argument (last_shot_crit): the last projectile of a pull crits.
    var closer: bool = int(Loadout.player_stats().get("last_shot_crit", 0)) > 0
    match String(profile.get("pattern", "single")):
        "spread":
            var angles: Array[float] = spread_angles(int(profile["projectile_count"]),
                float(profile["spread_degrees"]))
            for i in range(angles.size()):
                var pellet: Dictionary = _spawn_player_shot(profile, aim.rotated(deg_to_rad(angles[i])))
                pellet["force_crit"] = closer and i == angles.size() - 1
        "burst":
            var total: int = maxi(1, int(profile.get("burst_count", 1)))
            var first: Dictionary = _spawn_player_shot(profile, _jittered(aim, profile))
            first["force_crit"] = closer and total == 1
            for i in range(1, total):
                pending_shots.append({"delay": float(profile["burst_interval"]) * float(i),
                    "weapon_id": String(profile["weapon_id"]), "force_crit": closer and i == total - 1})
        "beam":
            fire_beam(profile, player.world_position, aim, closer and _count_single_shot())
        _:
            # Extra projectiles from modifiers on a no-spread weapon fan 8 degrees apart.
            var count: int = int(profile["projectile_count"])
            var spread: float = float(profile["spread_degrees"])
            if spread <= 0.0 and count > 1:
                spread = 8.0 * float(count - 1)
            var angles: Array[float] = spread_angles(count, spread)
            var crit_pull: bool = closer and _count_single_shot()
            for i in range(angles.size()):
                var shot: Dictionary = _spawn_player_shot(profile, aim.rotated(deg_to_rad(angles[i])))
                shot["force_crit"] = crit_pull and i == angles.size() - 1


## PR 6: counts a single-shot (or beam) trigger pull; true on every
## SINGLE_SHOT_CRIT_EVERY-th one (Closing Argument treats three shots as a burst).
func _count_single_shot() -> bool:
    var shots: int = int(RunState.build.get("shots", 0)) + 1
    RunState.build["shots"] = shots
    return shots % SINGLE_SHOT_CRIT_EVERY == 0


## `feel.juice` from prototype_rules.json (recoil, kicks, low-HP vignette).
func juice() -> Dictionary:
    return feel.get("juice", {})


## Presentation for a trigger pull (PR 3): muzzle flash, a spent casing (not
## for beams) and the recoil kick along the aim. No RNG.
func _fire_juice(profile: Dictionary, aim: Vector2) -> void:
    var muzzle_at: Vector2 = player.world_position + aim * PLAYER_SHOT_SPAWN
    fx.muzzle(muzzle_at, aim)
    if String(profile.get("pattern", "single")) != "beam":
        fx.shell(player.world_position, aim, int(fx.time * 60.0))
    var px: float = float(juice().get("recoil_px", 1.5))
    if int(profile.get("projectile_count", 1)) > 1 or float(profile.get("knockback", 0.0)) >= 30.0:
        px *= float(juice().get("heavy_recoil_mult", 1.8))
    fx.kick(aim, px)


## Fan angles in degrees for `count` projectiles over `spread` degrees total
## (centred on 0; one projectile flies straight).
static func spread_angles(count: int, spread: float) -> Array[float]:
    var angles: Array[float] = []
    if count <= 1:
        angles.append(0.0)
        return angles
    for i in range(count):
        angles.append(-spread * 0.5 + spread * float(i) / float(count - 1))
    return angles


func _jittered(aim: Vector2, profile: Dictionary) -> Vector2:
    var jitter: float = float(profile.get("spread_degrees", 0.0))
    if jitter <= 0.0:
        return aim
    return aim.rotated(deg_to_rad(RunState.rng.randf_range(-jitter * 0.5, jitter * 0.5)))


## One player projectile: the prototype keys (pos, velocity, ttl, owner, die,
## bonus, attack_bonus, source) plus pierce, knockback, effects (the weapon's
## effect ids), weapon_id, slot and hit (instance ids already hit).
func _spawn_player_shot(profile: Dictionary, direction: Vector2) -> Dictionary:
    var shot := {
        "pos": player.world_position + direction * PLAYER_SHOT_SPAWN,
        "velocity": direction * float(profile["projectile_speed"]), "ttl": float(profile["ttl"]),
        "owner": "player", "die": int(profile["die"]), "bonus": int(profile["damage_bonus"]),
        "attack_bonus": int(profile["attack_bonus"]), "source": "player",
        "pierce": int(profile["pierce"]), "knockback": float(profile["knockback"]),
        "effects": Array(profile.get("effects", [])).duplicate(),
        "weapon_id": String(profile["weapon_id"]), "slot": "ranged", "hit": {},
        "crit_range": int(profile.get("crit_range", 1)),
        # PR 6 perk projectile stats (ContentDB.attack_profile).
        "bounces": int(profile.get("bounces", 0)), "homing": float(profile.get("homing", 0.0)),
        "growth": float(profile.get("growth", 0.0)), "size": float(profile.get("projectile_size", 1.0)),
        "age": 0.0, "travelled": 0.0
    }
    projectiles.append(shot)
    Events.projectile_fired.emit("player", shot)
    return shot


## Hitscan beam tick from `origin` along `aim` up to profile.range, stopped by
## obstacles; hits up to 1 + pierce enemies in order along the beam. Returns
## the enemy dictionaries hit (before the rolls).
func fire_beam(profile: Dictionary, origin: Vector2, aim: Vector2, force_crit: bool = false) -> Array:
    var obstacles: Dictionary = blocked()
    var reach: float = float(profile.get("range", 200.0))
    var travelled := PLAYER_SHOT_SPAWN
    while travelled < reach:
        if not Contents.can_occupy(origin + aim * (travelled + 2.0), PROJECTILE_RADIUS, obstacles):
            break
        travelled += 2.0
    var end: Vector2 = origin + aim * travelled
    var candidates: Array = []
    for foe in enemies():
        var along: float = (Vector2(foe["pos"]) - origin).dot(aim)
        if along <= 0.0 or along > travelled + float(foe["radius"]):
            continue
        var side: float = absf((Vector2(foe["pos"]) - origin).cross(aim))
        if side <= float(foe["radius"]) + HIT_SLOP:
            candidates.append([along, foe])
    candidates.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
    var hits: Array = []
    for pair in candidates.slice(0, 1 + int(profile.get("pierce", 0))):
        hits.append(pair[1])
    beams.append({"from": origin + aim * PLAYER_SHOT_SPAWN, "to": end, "ttl": BEAM_FLASH})
    Events.projectile_fired.emit("player", {"pos": origin, "velocity": Vector2.ZERO, "ttl": 0.0,
        "owner": "player", "die": int(profile["die"]), "bonus": int(profile["damage_bonus"]),
        "attack_bonus": int(profile["attack_bonus"]), "source": "player", "beam": true,
        "weapon_id": String(profile["weapon_id"])})
    for foe in hits:
        var index: int = _index_of(foe)
        if index >= 0:
            var context: Dictionary = _attack_context(profile, "ranged", aim)
            context["force_crit"] = force_crit
            hit_enemy(index, int(profile["attack_bonus"]), int(profile["die"]),
                int(profile["damage_bonus"]), context)
    return hits


## Swings the equipped melee weapon (COMBAT_AND_RPG §4.1): arc (sector of
## reach + enemy radius, width arc_degrees), thrust (a 10 px capsule of length
## reach along the aim, 1 + pierce targets nearest first) or spin (circle).
## Resolves instantly as in the prototype; wind-up/active/recovery frames and
## LOS belong to the combat-feel PR. wpn_crowbar reproduces the prototype
## swing (32 px, 0.5 s, d6 STR; 127 degrees = dot 0.446 vs the old 0.45).
func player_melee() -> void:
    Events.melee_swung.emit("player", player.world_position, player.aim_direction)
    fx.kick(player.aim_direction, float(juice().get("melee_kick_px", 1.0)))
    var profile: Dictionary = Loadout.attack_profile("melee")
    var origin: Vector2 = player.world_position
    var aim: Vector2 = player.aim_direction
    last_swing = {"pattern": String(profile["pattern"]), "origin": origin, "direction": aim,
        "reach": float(profile["reach"]), "arc_degrees": float(profile["arc_degrees"]),
        "width": THRUST_HALF_WIDTH * 2.0}
    var targets: Array = []
    for i in melee_hits(profile, origin, aim, enemies()):
        targets.append(enemies()[i])
    for foe in targets:
        var index: int = _index_of(foe)
        if index < 0:
            continue
        var toward: Vector2 = Vector2(foe["pos"]) - origin
        var push: Vector2 = aim if String(profile["pattern"]) == "thrust" else toward.normalized()
        hit_enemy(index, int(profile["attack_bonus"]), int(profile["die"]),
            int(profile["damage_bonus"]), _attack_context(profile, "melee", push))
    if props != null:
        props.on_melee(profile, origin, aim)
    var reflect: float = float(Loadout.player_stats().get("reflect", 0.0))
    if reflect > 0.0:
        reflect_bullets(profile, origin, aim, reflect)


## PR 6 (Return Policy): every enemy bullet inside the swing's hit shape
## (reach + 4 px) turns into a crawler shot flying along the aim at
## REFLECT_SPEED, with its own dice x `mult` (Mirror Ball doubles it) and the
## swing's to-hit. Returns how many were reflected.
func reflect_bullets(profile: Dictionary, origin: Vector2, aim: Vector2, mult: float = 1.0) -> int:
    var reflected := 0
    var ranged_id: String = Loadout.Inventory.weapon_id("ranged")
    for bullet in projectiles:
        if String(bullet["owner"]) != "enemy":
            continue
        var fake := [{"pos": bullet["pos"], "radius": 3.0}]
        if melee_hits(profile, origin, aim, fake).is_empty():
            continue
        bullet["owner"] = "player"
        bullet["source"] = "player"
        bullet["slot"] = "ranged"
        bullet["weapon_id"] = ranged_id
        bullet["velocity"] = aim * REFLECT_SPEED
        bullet["ttl"] = maxf(float(bullet["ttl"]), 1.2)
        bullet["attack_bonus"] = int(profile.get("attack_bonus", 0))
        bullet["damage_mult"] = maxf(1.0, mult)
        bullet["hit"] = {}
        bullet["pierce"] = 0
        bullet["effects"] = []
        bullet["reflected"] = true
        bullet["crit_range"] = int(profile.get("crit_range", 1))
        add_perk_fx("reflect", bullet["pos"], 8.0)
        reflected += 1
    return reflected


## Indices of `foes` a swing hits, in resolution order (pure, for tests).
## Arc and spin keep the prototype's order (highest index first); thrust is
## nearest first and capped at 1 + pierce.
static func melee_hits(profile: Dictionary, origin: Vector2, aim: Vector2, foes: Array) -> Array[int]:
    var result: Array[int] = []
    var reach: float = float(profile.get("reach", MELEE_REACH))
    match String(profile.get("pattern", "arc")):
        "thrust":
            var line: Array = []
            for i in range(foes.size()):
                var toward: Vector2 = Vector2(foes[i]["pos"]) - origin
                var radius: float = float(foes[i]["radius"])
                var along: float = toward.dot(aim)
                if along > 0.0 and along <= reach + radius \
                        and absf(toward.cross(aim)) <= THRUST_HALF_WIDTH + radius:
                    line.append([along, i])
            line.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
            for pair in line.slice(0, 1 + int(profile.get("pierce", 0))):
                result.append(int(pair[1]))
        "spin":
            for i in range(foes.size() - 1, -1, -1):
                var distance: float = (Vector2(foes[i]["pos"]) - origin).length()
                if distance <= reach + float(foes[i]["radius"]):
                    result.append(i)
        _:
            var threshold: float = float(profile.get("dot_threshold", MELEE_ARC_DOT))
            for i in range(foes.size() - 1, -1, -1):
                var toward: Vector2 = Vector2(foes[i]["pos"]) - origin
                if toward.length() <= reach + float(foes[i]["radius"]) and toward.length() > 0.01:
                    if aim.dot(toward.normalized()) > threshold:
                        result.append(i)
    return result


## Damage-context keys for a player weapon hit (merged by hit_enemy).
## Damage context for a player weapon hit. Melee knockback gets the same
## +5 % per positive STR modifier as 2D's default melee shove, so the crowbar
## (knockback 20) matches the prototype swing exactly.
func _attack_context(profile: Dictionary, slot: String, direction: Vector2) -> Dictionary:
    var knockback: float = float(profile.get("knockback", 0.0))
    if slot == "melee" and knockback > 0.0:
        var strength: int = maxi(0, RPG.modifier(int(RunState.ability_scores.get("STR", 10))))
        knockback *= 1.0 + float(feel.get("knockback", {}).get("str_bonus_per_mod", 0.05)) * strength
    return {"slot": slot, "direction": direction, "weapon_id": String(profile["weapon_id"]),
        "knockback": knockback, "knockback_direction": direction,
        "crit_range": int(profile.get("crit_range", 1)),
        "effects": Array(profile.get("effects", [])).duplicate()}


func _index_of(foe: Dictionary) -> int:
    var foes: Array = enemies()
    for i in range(foes.size()):
        if is_same(foes[i], foe):
            return i
    return -1


## Gameplay rework PR 3 hit rule with dice (COMBAT_AND_RPG §6): the hitbox
## already touched, so the attack lands. RPG.resolve_attack() rolls one d20
## that only decides critical (natural >= 21 - crit_range: dice doubled) or
## graze (natural 1, or d20 + to_hit < AC: damage x feel.hit.graze_mult,
## minimum 1); the damage dice follow. Every roll uses `rng` in this order, so
## seeded runs replay. Returns {d20, total, critical, graze, hit, damage}.
func resolve_hit(rng: RandomNumberGenerator, to_hit: int, ac: int, die: int, damage_bonus: int,
        crit_range: int = 1) -> Dictionary:
    var roll: Dictionary = RPG.resolve_attack(rng, to_hit, ac, crit_range)
    var damage: int = RPG.roll_damage(rng, die, damage_bonus, bool(roll["critical"]))
    if bool(roll["graze"]):
        damage = RPG.graze_damage(damage, graze_mult())
    roll["damage"] = damage
    return roll


## `feel.hit.graze_mult` (0.5 by default).
func graze_mult() -> float:
    return float(feel.get("hit", {}).get("graze_mult", 0.5))


## Player attack against enemy `index` of the current room: it always lands
## (resolve_hit decides critical / graze / full). `extra` is merged into the
## apply_damage context (slot, direction, damage_type, crit_range, and from
## Wave 2B weapon_id, knockback, knockback_direction, effects). A graze also
## scales the knockback by graze_mult.
func hit_enemy(index: int, to_hit: int, die: int, damage_bonus: int,
        extra: Dictionary = {}) -> void:
    var foes: Array = enemies()
    if index < 0 or index >= foes.size():
        return
    var foe: Dictionary = foes[index]
    var definition: Dictionary = definition_of(foe)
    var crit_range: int = int(extra.get("crit_range",
        feel.get("hit", {}).get("crit_range_base", 1)))
    # PR 6: a forced critical (Closing Argument) still rolls its one d20.
    if bool(extra.get("force_crit", false)):
        crit_range = 20
    var roll: Dictionary = resolve_hit(RunState.rng, to_hit, int(foe.get("ac", definition["ac"])),
        die, damage_bonus, crit_range)
    var context := {"critical": bool(roll["critical"]), "graze": bool(roll["graze"]),
        "d20": int(roll["d20"]), "source": "player", "index": index}
    context.merge(extra)
    # PR 6: shards hit as their effect ("effect:<id>"), reflected bullets x mult.
    if extra.has("source"):
        context["source"] = String(extra["source"])
    if float(extra.get("damage_mult", 1.0)) != 1.0:
        roll["damage"] = maxi(1, int(floorf(float(roll["damage"]) * float(extra["damage_mult"]))))
    if bool(roll["graze"]) and float(context.get("knockback", 0.0)) > 0.0:
        context["knockback"] = float(context["knockback"]) * graze_mult()
    apply_damage(foe, int(roll["damage"]), context)


## Enemy attack on the crawler: it lands unless the crawler is invulnerable
## (dodge or hit i-frames). The d20 (RunState.rng) picks critical (natural 20,
## or feel.hit.enemy_crit_range faces) / graze (below the crawler's AC) /
## full. `damage_mult` is the elite multiplier (rounded down, minimum 1).
## `source` is the attacker's definition id. Returns true when the attack
## landed. `extra` is merged into the apply_damage context (knockback,
## direction, and Wave 2B's `status`: a status id applied to the crawler).
func hit_player(to_hit: int, die: int, damage_bonus: int, source: String = "enemy",
        damage_mult: float = 1.0, extra: Dictionary = {}) -> bool:
    if player.is_invulnerable():
        # PR 5: an attack eaten by dodge i-frames is a close dodge (ratings).
        if player.dodge_iframes > 0.0:
            _close_dodge(source)
        return false
    var roll: Dictionary = resolve_hit(RunState.rng, to_hit, RunState.ac, die, damage_bonus,
        int(feel.get("hit", {}).get("enemy_crit_range", 1)))
    var damage: int = int(roll["damage"])
    if damage_mult != 1.0:
        damage = maxi(1, int(floorf(float(damage) * damage_mult)))
    var context := {"critical": bool(roll["critical"]), "graze": bool(roll["graze"]),
        "d20": int(roll["d20"]), "source": source}
    context.merge(extra)
    if bool(roll["graze"]) and float(context.get("knockback", 0.0)) > 0.0:
        context["knockback"] = float(context["knockback"]) * graze_mult()
    apply_damage(player, damage, context)
    return true


## Wave 3E: enemy attack on the companion, same rule as hit_player() but
## rolled with the companion's own RNG (never RunState.rng), damage through
## apply_damage(). Ignored while it is downed or in hit i-frames. Returns true
## when the attack landed.
func hit_companion(to_hit: int, die: int, damage_bonus: int, source: String = "enemy",
        damage_mult: float = 1.0) -> bool:
    if companion == null or not companion.is_hittable():
        return false
    var roll: Dictionary = resolve_hit(companion.rng, to_hit, companion.armor_class(), die,
        damage_bonus, int(feel.get("hit", {}).get("enemy_crit_range", 1)))
    var damage: int = int(roll["damage"])
    if damage_mult != 1.0:
        damage = maxi(1, int(floorf(float(damage) * damage_mult)))
    apply_damage(companion, damage, {"critical": bool(roll["critical"]),
        "graze": bool(roll["graze"]), "source": source})
    return true


## The damage pipeline. `target` is the Player node or an enemy dictionary from
## the current room. `context` keys: critical (bool), source (String), index
## (int, optional enemy index hint), damage_type ("physical" default), slot
## ("melee"/"ranged"), direction (Vector2 of travel), knockback (px; melee
## defaults to feel.knockback.default_melee), origin (Vector2, knockback source
## when there is no direction). Returns the damage applied.
## Enemy side, in order: phase-roar invulnerability, Enemies.mitigate()
## (resistances, front guard, DR), then ward and shield pools absorb, then the
## `shielded` status (2B); after the HP change: on_hit (player attacks, i.e.
## source "player"), death, room_cleared, then on_kill (player, status: and
## effect: sources). Player side: dodge i-frames (2D; the `evasive` status
## sets them, 2B) ignore the hit, then damage_taken_mult, then `shielded`
## absorbs; after the HP change the context `status` is applied and
## on_damage_taken fires. Status ticks (source "status:<id>") do not start
## hit i-frames.
## Wave 2B context keys: weapon_id, effects (weapon effect ids), status (to
## apply on the player), triggers (false suppresses item triggers);
## knockback_direction is kept as an alias of direction.
## Finalise (Wave 2D): after HP and signals, _feedback() (hit-stop, flash,
## number, shake, death burst), then knockback (_apply_knockback; no
## wall-slam damage) on a surviving target.
func apply_damage(target, amount: int, context: Dictionary = {}) -> int:
    if amount <= 0:
        return 0
    if target is Dictionary:
        return _damage_enemy(target, amount, context)
    if target == player:
        return _damage_player(amount, context)
    if companion != null and target == companion:
        return companion.take_damage(amount, context)
    push_warning("apply_damage: unsupported target %s" % [target])
    return 0


func _damage_enemy(foe: Dictionary, amount: int, context: Dictionary) -> int:
    var definition: Dictionary = definition_of(foe)
    var label: String = String(foe.get("name", definition["name"]))
    if int(foe["hp"]) <= 0:
        return 0
    if float(foe.get("invulnerable", 0.0)) > 0.0:
        Events.say("%s is busy roaring and ignores that." % label, "combat")
        return 0
    amount = Enemies.mitigate(foe, definition, amount, context)
    # PR 7: a boss stunned by a wall takes stun_vulnerable_mult x damage.
    amount = bosses.adjust_damage(foe, amount)
    if amount <= 0:
        Events.say("%s is immune." % label, "combat")
        return 0
    foe["shield_regen"] = 0.0
    for pool in ["ward", "shield"]:
        var absorbed: int = mini(int(foe.get(pool, 0)), amount)
        foe[pool] = int(foe.get(pool, 0)) - absorbed
        amount -= absorbed
    amount = StatusSystem.absorb(foe, amount)
    if amount <= 0:
        Events.say("%s's shield soaks the hit." % label, "combat")
        return 0
    foe["hp"] = int(foe["hp"]) - amount
    Events.enemy_damaged.emit(String(foe["instance_id"]), amount,
        bool(context.get("critical", false)))
    Events.say("%s %s for %d damage" % [_hit_word(context), label, amount], "combat")
    if String(context.get("source", "")) == "player":
        last_player_target = String(foe["instance_id"])
    var triggers: bool = bool(context.get("triggers", true))
    if triggers and String(context.get("source", "")) == "player":
        var hit_extra := {"target": foe, "slot": String(context.get("slot", "")),
            "weapon_id": String(context.get("weapon_id", "")), "damage": amount,
            "origin": Vector2(foe["pos"])}
        EffectRunner.fire(self, "on_hit", hit_extra, String(context.get("slot", "")),
            String(context.get("weapon_id", "")))
        # PR 6: on_crit after on_hit, for the crawler's own critical hits.
        if bool(context.get("critical", false)):
            EffectRunner.fire(self, "on_crit", hit_extra, String(context.get("slot", "")),
                String(context.get("weapon_id", "")))
    elites.on_enemy_damaged(foe, context)
    if int(foe["hp"]) > 0:
        _feedback(foe, amount, context, false)
        _check_phase(foe, definition)
        _apply_knockback(foe, context, definition)
        return amount
    _feedback(foe, amount, context, true)
    var foes: Array = enemies()
    var index: int = int(context.get("index", -1))
    if index < 0 or index >= foes.size() or not is_same(foes[index], foe):
        index = -1
        for i in range(foes.size()):
            if is_same(foes[i], foe):
                index = i
                break
    if index >= 0:
        foes.remove_at(index)
    Events.enemy_killed.emit(String(foe["definition"]), int(foe.get("xp", definition["xp"])),
        Vector2(foe["pos"]))
    Events.enemy_killed_by.emit(String(foe["definition"]), kill_flavour(foe, context))
    _on_enemy_death(foe)
    # PR 4: the room is clear once its last wave is down (none still to come).
    if foes.is_empty() and Waves.pending(RunState.current_room()) == 0:
        Events.room_cleared.emit(RunState.current_room_id)
    if triggers and _credits_player(context):
        EffectRunner.fire(self, "on_kill", {"target": foe, "slot": String(context.get("slot", "")),
            "weapon_id": String(context.get("weapon_id", "")), "origin": Vector2(foe["pos"])},
            String(context.get("slot", "")), String(context.get("weapon_id", "")))
    return amount


## PR 4: the enemy_killed_by payload (see events.gd) for a kill by `context`.
static func kill_flavour(foe: Dictionary, context: Dictionary) -> Dictionary:
    var source: String = String(context.get("source", ""))
    return {"source": source, "environment_kill": is_environment_source(source),
        "instance_id": String(foe.get("instance_id", "")), "position": Vector2(foe.get("pos", Vector2.ZERO)),
        "room_id": int(RunState.current_room_id),
        "wave": int(foe.get("wave", 0)), "slot": String(context.get("slot", "")),
        "weapon_id": String(context.get("weapon_id", "")), "elite": String(foe.get("elite", "")) != "",
        "boss": bool(foe.get("boss", false)), "critical": bool(context.get("critical", false)),
        "miniboss": bool(foe.get("miniboss", false)), "phase": int(foe.get("phase", 0)),
        "phase_time": float(foe.get("boss_state", {}).get("phase_time", 999.0)),
        "phase_hurt": bool(foe.get("boss_state", {}).get("phase_hurt", true)),
        "overkill": maxi(0, -int(foe.get("hp", 0))), "max_hp": int(foe.get("max_hp", 1))}


## True for damage from the room itself: explosive props ("env:"), trap
## devices ("trap:") and floor hazards or plates ("hazard:").
static func is_environment_source(source: String) -> bool:
    for prefix in ENVIRONMENT_SOURCES:
        if source.begins_with(prefix):
            return true
    return false


## "Crit", "Graze" or "Hit" for the combat log line.
static func _hit_word(context: Dictionary) -> String:
    if bool(context.get("critical", false)):
        return "Crit"
    return "Graze" if bool(context.get("graze", false)) else "Hit"


static func _credits_player(context: Dictionary) -> bool:
    var source: String = String(context.get("source", ""))
    for prefix in PLAYER_SOURCES:
        if source == prefix or (prefix.ends_with(":") and source.begins_with(prefix)):
            return true
    return false


## Death side effects: summons die with their summoner (0 XP), volatile elites
## leave a telegraphed blast that also hits enemies.
func _on_enemy_death(foe: Dictionary) -> void:
    bosses.on_death(foe)
    elites.on_death(foe)
    var foes: Array = enemies()
    for i in range(foes.size() - 1, -1, -1):
        var minion: Dictionary = foes[i]
        if String(minion.get("summoner", "")) == String(foe["instance_id"]):
            minion["hp"] = 0
            foes.remove_at(i)
            Events.enemy_killed.emit(String(minion["definition"]), 0, Vector2(minion["pos"]))
    var mods: Dictionary = catalogue.get("elites", {}).get("modifiers", {})
    for mod_id in foe.get("modifiers", []):
        var burst: Dictionary = mods.get(String(mod_id), {}).get("death_burst", {})
        if burst.is_empty():
            continue
        var damage := 0
        for _i in range(int(burst.get("dice", 1))):
            damage += RunState.rng.randi_range(1, maxi(1, int(burst.get("die", 6))))
        spawn_hazard(Hazards.make("volatile_burst", Vector2(foe["pos"]),
            float(burst.get("radius", 32)), float(burst.get("telegraph", 0.8)), damage, 0.0,
            String(foe["definition"]), {"hits_enemies": bool(burst.get("hits_enemies", true)),
                "damage_type": String(burst.get("damage_type", "fire")),
                "color": Color(String(foe.get("tint", "#ff8a3d")))}))


## Boss phase thresholds: entering a phase roars (1 s invulnerable), clears
## hostile projectiles and announces the phase line.
func _check_phase(foe: Dictionary, definition: Dictionary) -> void:
    # PR 7: scripted bosses take their thresholds from bosses.json.
    if Enemies.is_scripted(definition):
        bosses.check_phase(foe, definition)
        return
    var phases: Array = definition.get("phases", [])
    if phases.is_empty():
        return
    var index: int = Enemies.phase_index(definition, int(foe["hp"]), int(foe["max_hp"]))
    if index <= int(foe.get("phase", 0)):
        return
    Enemies.enter_phase(foe, index)
    for i in range(projectiles.size() - 1, -1, -1):
        if String(projectiles[i]["owner"]) == "enemy":
            projectiles.remove_at(i)
    var line: String = String(phases[index].get("announce", "%s changes tactics." % foe["name"]))
    Events.say(line, "combat")
    fx.hitstop_for("phase")
    fx.shake(Fx.SHAKE_HEAVY)
    Events.announcement_requested.emit("boss_phase_changed", {"text": line, "priority": 4,
        "category": "warning", "enemy": String(foe["name"]), "phase": index + 1})


func _damage_player(amount: int, context: Dictionary) -> int:
    var source: String = String(context.get("source", "enemy"))
    var from_status: bool = source.begins_with("status:")
    # Dodge i-frames (the `evasive` window) block every source, DoT included.
    # ItemSystem mirrors an `evasive` status into dodge_iframes every frame.
    if player.dodge_iframes > 0.0:
        return 0
    var mult: float = float(Loadout.player_stats().get("damage_taken_mult", 1.0))
    if mult != 1.0:
        amount = maxi(0 if mult <= 0.0 else 1, int(floorf(float(amount) * mult)))
    amount = StatusSystem.absorb("player", amount)
    if amount <= 0:
        Events.say("Your shield absorbs the hit.", "combat")
        return 0
    var remaining: int = maxi(0, RunState.hp - amount)
    Events.say("You take %d damage. %d/%d HP." % [amount, remaining, RunState.max_hp], "combat")
    if not from_status:
        player.start_invulnerability()
    var applied: int = RunState.apply_damage_to_player(amount, source)
    if applied > 0:
        bosses.on_player_damaged(source)
        elites.on_player_hit(context.get("attacker"), applied)
        _feedback(player, applied, context, RunState.hp <= 0)
        if RunState.hp > 0:
            _apply_knockback(player, context)
    if applied <= 0 or RunState.hp <= 0:
        return applied
    # A status tick carries its own id in `status`; re-applying it would add a
    # stack and refresh the duration on every tick, so a DoT never ended (PR 8).
    var status: String = String(context.get("status", ""))
    if status != "" and not from_status:
        StatusSystem.apply_default("player", status, source)
    if bool(context.get("triggers", true)):
        # PR 6: thorns read the attacker and the damage kind.
        var kind: String = String(context.get("damage_kind", ""))
        if kind == "":
            kind = "status" if from_status else ("hazard" if source.begins_with("hazard:")
                or source.begins_with("trap:") or source.begins_with("env:") else "")
        EffectRunner.fire(self, "on_damage_taken", {"damage": applied, "source": source,
            "attacker": context.get("attacker"), "damage_kind": kind})
    return applied


func update_projectiles(delta: float) -> void:
    _update_pending_shots(delta)
    _age_perk_fx(delta)
    var obstacles: Dictionary = blocked()
    for i in range(projectiles.size() - 1, -1, -1):
        if i >= projectiles.size():
            continue
        var bullet: Dictionary = projectiles[i]
        if String(bullet["owner"]) == "companion":
            if _step_companion_missile(bullet, delta, obstacles) and i < projectiles.size() \
                    and is_same(projectiles[i], bullet):
                projectiles.remove_at(i)
            continue
        var previous: Vector2 = bullet["pos"]
        if String(bullet["owner"]) == "player":
            _steer(bullet, delta)
        bullet["pos"] = previous + Vector2(bullet["velocity"]) * delta
        bullet["ttl"] = float(bullet["ttl"]) - delta
        bullet["age"] = float(bullet.get("age", 0.0)) + delta
        bullet["travelled"] = float(bullet.get("travelled", 0.0)) + Vector2(bullet["velocity"]).length() * delta
        var position: Vector2 = bullet["pos"]
        if float(bullet["ttl"]) > 0.0 and not Contents.can_occupy(position, PROJECTILE_RADIUS, obstacles) \
                and int(bullet.get("bounces", 0)) > 0:
            # PR 6 (Ricochet Floor Wax): bounce off the blocking axis.
            if props != null:
                props.on_projectile_stopped(position, String(bullet["owner"]))
            _bounce(bullet, previous, delta, obstacles)
            continue
        if float(bullet["ttl"]) <= 0.0 or not Contents.can_occupy(position,
                PROJECTILE_RADIUS, obstacles):
            projectiles.remove_at(i)
            if props != null and float(bullet["ttl"]) > 0.0:
                props.on_projectile_stopped(position, String(bullet["owner"]))
            continue
        var collided := false
        if String(bullet["owner"]) == "player":
            # Wave 2B: a projectile hits each enemy once and passes through
            # `pierce` of them (prototype bolts have no "hit" registry: pierce 0).
            var foes: Array = enemies()
            var struck: Dictionary = bullet.get("hit", {})
            var reach: float = HIT_SLOP + PROJECTILE_RADIUS * (shot_scale(bullet) - 1.0)
            for j in range(foes.size() - 1, -1, -1):
                if struck.has(String(foes[j]["instance_id"])):
                    continue
                if position.distance_to(Vector2(foes[j]["pos"])) < float(foes[j]["radius"]) + reach:
                    struck[String(foes[j]["instance_id"])] = true
                    bullet["hit"] = struck
                    var direction: Vector2 = Vector2(bullet["velocity"]).normalized()
                    var context := {"slot": "ranged", "direction": direction,
                            "weapon_id": String(bullet.get("weapon_id", "")),
                            "knockback": float(bullet.get("knockback", 0.0)),
                            "knockback_direction": direction,
                            "crit_range": int(bullet.get("crit_range", 1)),
                            "effects": bullet.get("effects", []),
                            "force_crit": bool(bullet.get("force_crit", false)),
                            "damage_mult": float(bullet.get("damage_mult", 1.0)),
                            "triggers": bool(bullet.get("triggers", true))}
                    if bullet.has("shard_source"):
                        context["source"] = String(bullet["shard_source"])
                    hit_enemy(j, int(bullet["attack_bonus"]), int(bullet["die"]),
                        int(bullet["bonus"]) + growth_bonus(bullet), context)
                    collided = struck.size() > int(bullet.get("pierce", 0))
                    break
        elif player.dodge_iframes > 0.0 and not bool(bullet.get("grazed", false)) \
                and position.distance_to(player.world_position) < Player.RADIUS + HIT_SLOP \
                + float(ShowRules.default_config().get("style", {}).get("close_dodge_radius", 14.0)) \
                and position.distance_to(player.world_position) >= Player.RADIUS + HIT_SLOP:
            # PR 5: a shot that whistles past a rolling crawler is a close dodge.
            bullet["grazed"] = true
            _close_dodge(String(bullet.get("source", "enemy")))
        elif position.distance_to(player.world_position) < Player.RADIUS + HIT_SLOP:
            hit_player(int(bullet["attack_bonus"]), int(bullet["die"]), int(bullet["bonus"]),
                String(bullet.get("source", "enemy")), float(bullet.get("mult", 1.0)),
                {"status": String(bullet.get("status", "")),
                    "direction": Vector2(bullet["velocity"]).normalized(),
                    "damage_kind": "projectile", "attacker": _attacker(bullet)})
            collided = true
        elif companion != null and companion.is_hittable() and position.distance_to(
                companion.position()) < companion.radius() + HIT_SLOP:
            hit_companion(int(bullet["attack_bonus"]), int(bullet["die"]), int(bullet["bonus"]),
                String(bullet.get("source", "enemy")), float(bullet.get("mult", 1.0)))
            collided = true
        if collided and i < projectiles.size() and is_same(projectiles[i], bullet):
            projectiles.remove_at(i)


# --- Royal cat: companion magic missiles ------------------------------------------

## A homing magic missile from the caster companion at `origin` toward the
## enemy dictionary `target`, with the companions.json missile `attack`
## (missile_speed, turn_rate, missile_ttl). Returns the projectile.
func spawn_companion_missile(origin: Vector2, target: Dictionary, attack: Dictionary) -> Dictionary:
    var aim: Vector2 = Vector2(target["pos"]) - origin
    aim = aim.normalized() if aim.length_squared() > 0.0001 else Vector2.RIGHT
    var speed: float = float(attack.get("missile_speed", 170.0))
    var missile := {"pos": origin, "velocity": aim * speed, "ttl": float(attack.get("missile_ttl", 1.6)),
        "owner": "companion", "source": "companion", "target_id": String(target["instance_id"]),
        "speed": speed, "turn_rate": float(attack.get("turn_rate", 7.0)), "attack": attack,
        "age": 0.0, "travelled": 0.0, "hit": {}}
    projectiles.append(missile)
    Events.projectile_fired.emit("companion", missile)
    return missile


## One step of a companion missile; true when it is spent. It homes on its
## target (or, once that is gone, the nearest live awake enemy), fizzles on
## an obstacle or when its ttl runs out, and hands a hit to
## Companion.missile_hit(), which rolls the damage with its own RNG.
func _step_companion_missile(missile: Dictionary, delta: float, obstacles: Dictionary) -> bool:
    missile["age"] = float(missile["age"]) + delta
    missile["ttl"] = float(missile["ttl"]) - delta
    var at: Vector2 = missile["pos"]
    var target: Dictionary = {}
    for foe in enemies():
        if String(foe["instance_id"]) == String(missile["target_id"]) and int(foe["hp"]) > 0:
            target = foe
            break
    if target.is_empty():
        var best := INF
        for foe in enemies():
            if int(foe["hp"]) <= 0 or float(foe.get("dormant", 0.0)) > 0.0:
                continue
            var distance: float = at.distance_to(Vector2(foe["pos"]))
            if distance < best and distance <= HOMING_RANGE:
                best = distance
                target = foe
        if not target.is_empty():
            missile["target_id"] = String(target["instance_id"])
    var velocity: Vector2 = missile["velocity"]
    if not target.is_empty() and float(missile["age"]) >= MISSILE_HOMING_DELAY:
        var wanted: float = velocity.angle_to(Vector2(target["pos"]) - at)
        var turn: float = float(missile["turn_rate"]) * delta
        velocity = velocity.rotated(clampf(wanted, -turn, turn))
        missile["velocity"] = velocity
    var next: Vector2 = at + velocity * delta
    missile["pos"] = next
    missile["travelled"] = float(missile["travelled"]) + velocity.length() * delta
    if float(missile["ttl"]) <= 0.0:
        return true
    if not Contents.can_occupy(next, PROJECTILE_RADIUS, obstacles):
        fx.sparks(at, -velocity.normalized(), Color("#d23b9a"), 3, int(at.x * 5.0 + at.y * 11.0))
        return true
    for foe in enemies():
        if int(foe["hp"]) <= 0:
            continue
        if next.distance_to(Vector2(foe["pos"])) < float(foe.get("radius", 6.0)) + MISSILE_HIT_SLOP:
            if companion != null and companion.has_method("missile_hit"):
                companion.missile_hit(missile, foe)
            return true
    return false


# --- PR 6: projectile perks, shards, chains and perk presentation ---------------

## Extra damage a growing shot (Snowball Rounds) has earned: +growth per 100 px.
static func growth_bonus(bullet: Dictionary) -> int:
    var growth: float = float(bullet.get("growth", 0.0))
    if growth <= 0.0:
        return 0
    return int(floorf(growth * float(bullet.get("travelled", 0.0)) / 100.0))


## Drawn and hit size multiplier of a shot: its size stat x the growth
## (+25 % per growth per 100 px), capped at 3.
static func shot_scale(bullet: Dictionary) -> float:
    var grown: float = 1.0 + 0.25 * float(bullet.get("growth", 0.0)) \
        * float(bullet.get("travelled", 0.0)) / 100.0
    return clampf(float(bullet.get("size", 1.0)) * grown, 0.3, 3.0)


## Homing (Heat-Seeking Glue): after HOMING_DELAY s the shot turns toward the
## nearest live, awake enemy within HOMING_RANGE at homing x 180 degrees/s.
func _steer(bullet: Dictionary, delta: float) -> void:
    var homing: float = float(bullet.get("homing", 0.0))
    if homing <= 0.0 or float(bullet.get("age", 0.0)) < HOMING_DELAY:
        return
    var at: Vector2 = bullet["pos"]
    var best := Vector2.INF
    var struck: Dictionary = bullet.get("hit", {})
    for foe in enemies():
        if int(foe["hp"]) <= 0 or float(foe.get("dormant", 0.0)) > 0.0 \
                or struck.has(String(foe["instance_id"])):
            continue
        var spot: Vector2 = foe["pos"]
        if at.distance_to(spot) <= HOMING_RANGE and (best == Vector2.INF
                or at.distance_to(spot) < at.distance_to(best)):
            best = spot
    if best == Vector2.INF:
        return
    var velocity: Vector2 = bullet["velocity"]
    var wanted: float = velocity.angle_to(best - at)
    var turn: float = clampf(wanted, -homing * PI * delta, homing * PI * delta)
    bullet["velocity"] = velocity.rotated(turn)


## Ricochet: undo the step, flip the blocked axis (both in a corner), spend a
## bounce and let the shot hit enemies it already hit again.
func _bounce(bullet: Dictionary, previous: Vector2, delta: float, obstacles: Dictionary) -> void:
    var velocity: Vector2 = bullet["velocity"]
    var x_free: bool = Contents.can_occupy(previous + Vector2(velocity.x * delta, 0.0),
        PROJECTILE_RADIUS, obstacles)
    var y_free: bool = Contents.can_occupy(previous + Vector2(0.0, velocity.y * delta),
        PROJECTILE_RADIUS, obstacles)
    if not x_free:
        velocity.x = -velocity.x
    if not y_free:
        velocity.y = -velocity.y
    if x_free and y_free:
        velocity = -velocity
    bullet["velocity"] = velocity
    bullet["pos"] = previous
    bullet["bounces"] = int(bullet["bounces"]) - 1
    bullet["hit"] = {}
    fx.sparks(previous, velocity.normalized(), Color("#9fe8ff"), 3, int(previous.x * 13.0 + previous.y))


## Shards (spawn_projectiles): `count` crawler shots fanned evenly around
## `origin` (the start angle comes from the position, no RNG) with 1d`die`
## damage, flying `travel` px at `speed`. They never fire item triggers
## (no shard chains) and hit as `source`.
func spawn_shards(origin: Vector2, count: int, die: int, speed: float, travel: float,
        source: String) -> Array:
    var spawned: Array = []
    var start: float = fmod(absf(origin.x * 0.37 + origin.y * 0.61), TAU)
    var bonus: int = 0
    for i in range(maxi(1, count)):
        var direction := Vector2.RIGHT.rotated(start + TAU * float(i) / float(maxi(1, count)))
        var shard := {"pos": origin + direction * 4.0, "velocity": direction * speed,
            "ttl": travel / maxf(1.0, speed), "owner": "player", "die": maxi(1, die), "bonus": bonus,
            "attack_bonus": 99, "source": "player", "shard_source": source, "pierce": 0,
            "knockback": 0.0, "effects": [], "weapon_id": "", "slot": "", "hit": {},
            "crit_range": 1, "triggers": false, "size": SHARD_RADIUS / PROJECTILE_RADIUS,
            "shard": true, "age": 0.0, "travelled": 0.0, "bounces": 0, "homing": 0.0, "growth": 0.0}
        projectiles.append(shard)
        spawned.append(shard)
    return spawned


## Chain lightning: from `first` (already hit), `jumps` times to the nearest
## live enemy within `radius` of the last link that the chain has not hit,
## dealing `damage` (auto-hit) as `source`, plus `status` when given. Draws a
## bolt per link. Returns the enemies the chain reached.
func chain_damage(first: Dictionary, jumps: int, radius: float, damage: int, source: String,
        status: String = "") -> Array:
    var reached: Array = []
    var visited: Dictionary = {String(first.get("instance_id", "")): true}
    var from: Vector2 = first["pos"]
    for _jump in range(maxi(0, jumps)):
        var next: Dictionary = {}
        for foe in enemies():
            if int(foe["hp"]) <= 0 or visited.has(String(foe["instance_id"])):
                continue
            var gap: float = from.distance_to(foe["pos"])
            if gap <= radius and (next.is_empty() or gap < from.distance_to(next["pos"])):
                next = foe
        if next.is_empty():
            break
        visited[String(next["instance_id"])] = true
        var to: Vector2 = next["pos"]
        perk_fx.append({"kind": "bolt", "pos": from, "to": to, "radius": 0.0, "age": 0.0,
            "life": PERK_FX_SECONDS["bolt"]})
        reached.append(next)
        apply_damage(next, maxi(1, damage), {"source": source, "damage_type": "arcane",
            "direction": (to - from).normalized()})
        if status != "" and int(next["hp"]) > 0:
            StatusSystem.apply_default(next, status, source)
        from = to
    return reached


## Adds a perk presentation entry (blast, fire, reflect) at `at`.
func add_perk_fx(kind: String, at: Vector2, radius: float) -> void:
    perk_fx.append({"kind": kind, "pos": at, "to": at, "radius": radius, "age": 0.0,
        "life": float(PERK_FX_SECONDS.get(kind, 0.3))})
    if kind == "blast":
        fx.burst(at, Color("#ffb347"), 8, int(at.x * 17.0 + at.y * 3.0))


func _age_perk_fx(delta: float) -> void:
    for i in range(perk_fx.size() - 1, -1, -1):
        perk_fx[i]["age"] = float(perk_fx[i]["age"]) + delta
        if float(perk_fx[i]["age"]) >= float(perk_fx[i]["life"]):
            perk_fx.remove_at(i)


## Fires queued burst shots whose delay elapsed and ages beam flashes.
func _update_pending_shots(delta: float) -> void:
    for i in range(beams.size() - 1, -1, -1):
        beams[i]["ttl"] = float(beams[i]["ttl"]) - delta
        if float(beams[i]["ttl"]) <= 0.0:
            beams.remove_at(i)
    if pending_shots.is_empty():
        return
    var due: Array[Dictionary] = []
    for i in range(pending_shots.size() - 1, -1, -1):
        pending_shots[i]["delay"] = float(pending_shots[i]["delay"]) - delta
        if float(pending_shots[i]["delay"]) <= 0.0:
            due.push_front(pending_shots[i])
            pending_shots.remove_at(i)
    for entry in due:
        var profile: Dictionary = Loadout.attack_profile("ranged", String(entry["weapon_id"]))
        var shot: Dictionary = _spawn_player_shot(profile, _jittered(player.aim_direction, profile))
        shot["force_crit"] = bool(entry.get("force_crit", false))


## Steps every enemy's state machine (dormancy, wind-up, resolution, recovery)
## and resolves the actions it returns. Hazards tick in update_hazards().
func update_enemies(delta: float) -> void:
    _track_player(delta)
    var foes: Array = enemies()
    # Wave 2B: a concealed crawler is replaced by its decoy as the AI target;
    # slowed/hasted scale each enemy's speed for this step only.
    var decoy: Vector2 = StatusSystem.decoy_position()
    var world := {"player_pos": player.world_position if decoy == Vector2.INF else decoy,
        "player_velocity": player_velocity if decoy == Vector2.INF else Vector2.ZERO,
        "blocked": blocked(), "allies": foes, "ai": catalogue.get("ai", {})}
    if companion != null:
        companion.add_to_world(world)
    elites.update(delta)
    for foe in foes.duplicate():
        if int(foe["hp"]) <= 0:
            continue
        var definition: Dictionary = definition_of(foe)
        var speed_mult: float = StatusSystem.speed_multiplier(foe)
        var base_speed = foe.get("speed")
        if speed_mult != 1.0 and base_speed != null:
            foe["speed"] = float(base_speed) * speed_mult
        if Enemies.is_scripted(definition):
            bosses.step(foe, definition, delta, world)
            if speed_mult != 1.0 and base_speed != null:
                foe["speed"] = base_speed
            continue
        var actions: Array[Dictionary] = Enemies.step(foe, definition, delta, world)
        if speed_mult != 1.0 and base_speed != null:
            foe["speed"] = base_speed
        for action in actions:
            _resolve_enemy_action(foe, definition, action)
    bosses.update(delta)


## PR 7: the live enemy that fired `bullet` (its attacker_id), or null.
func _attacker(bullet: Dictionary):
    var id: String = String(bullet.get("attacker_id", ""))
    if id == "":
        return null
    for foe in enemies():
        if String(foe.get("instance_id", "")) == id:
            return foe
    return null


func _track_player(delta: float) -> void:
    var here: Vector2 = player.world_position
    if _last_player_pos != Vector2.INF and delta > 0.0:
        player_velocity = (here - _last_player_pos) / delta
    _last_player_pos = here


func _resolve_enemy_action(foe: Dictionary, definition: Dictionary, action: Dictionary) -> void:
    var attack: Dictionary = action.get("attack", {})
    var source: String = String(foe["definition"])
    match String(action["type"]):
        "strike":
            # Wave 3E: an enemy retargeted to the companion strikes it instead.
            if String(action.get("target", "")) == "companion":
                if bool(action["hit"]) and attack.has("damage_die"):
                    var against: Dictionary = Enemies.attack_numbers(foe, definition, attack)
                    hit_companion(int(against["to_hit"]), int(against["die"]),
                        int(against["bonus"]), source, float(against["mult"]))
                return
            # Wave 2B: while concealed, strikes land on the decoy.
            if not bool(action["hit"]) or StatusSystem.has_flag("player", "untargetable"):
                return
            var landed := true
            # Wave 2D: attack knockback is the last step of apply_damage's finalise.
            var shove := {"knockback": float(attack.get("knockback", 0.0)),
                "direction": action["direction"], "origin": Vector2(foe["pos"]),
                "status": String(attack.get("status", "")),
                "attacker": foe, "damage_kind": "strike"}
            if attack.has("damage_die"):
                var numbers: Dictionary = Enemies.attack_numbers(foe, definition, attack)
                landed = hit_player(int(numbers["to_hit"]), int(numbers["die"]),
                    int(numbers["bonus"]), source, float(numbers["mult"]), shove)
            elif float(shove["knockback"]) > 0.0:
                _apply_knockback(player, shove)
            if not landed:
                return
            var obstacles: Dictionary = blocked()
            if float(attack.get("pull", 0.0)) > 0.0:
                var inward: Vector2 = Vector2(foe["pos"]) - player.world_position
                var room_left: float = maxf(0.0, inward.length() - float(foe["radius"]) - Player.RADIUS)
                player.world_position = Enemies.push(player.world_position, inward,
                    minf(float(attack["pull"]), room_left), Player.RADIUS, obstacles)
        "projectiles":
            var numbers: Dictionary = Enemies.attack_numbers(foe, definition, attack)
            for direction in action["directions"]:
                var shot: Vector2 = direction
                var bullet := {
                    "pos": Vector2(action["origin"]) + shot * (float(foe["radius"]) + 4.0),
                    "velocity": shot * float(attack.get("projectile_speed", 125.0)),
                    "ttl": float(feel.get("projectiles", {}).get("enemy_ttl", ENEMY_SHOT_TTL)),
                    "owner": "enemy", "die": int(numbers["die"]),
                    "bonus": int(numbers["bonus"]), "attack_bonus": int(numbers["to_hit"]),
                    "source": source, "mult": float(numbers["mult"]),
                    "status": String(attack.get("status", "")),
                    "attacker_id": String(foe["instance_id"])
                }
                projectiles.append(bullet)
                Events.projectile_fired.emit("enemy", bullet)
        "hazard":
            var spec: Dictionary = attack.get("hazard", {})
            var damage: int = int(spec.get("damage", 0))
            if attack.has("damage_die"):
                var numbers: Dictionary = Enemies.attack_numbers(foe, definition, attack)
                damage = maxi(1, int(floorf(float(RPG.roll_damage(RunState.rng,
                    int(numbers["die"]), int(numbers["bonus"]), false)) * float(numbers["mult"]))))
            var status: String = String(spec.get("status", ""))
            spawn_hazard(Hazards.make("puddle", action["pos"], float(action["radius"]),
                float(spec.get("telegraph", 0.0)), damage, float(spec.get("duration", 0.0)), source,
                {"interval": float(spec.get("tick", 0.0)), "status": status,
                    "damage_type": String(attack.get("damage_type", "physical")),
                    "color": PUDDLE_COLORS.get(status, Hazards.DEFAULT_COLOR)}))
        "summon":
            _summon(foe, attack)
        "support":
            _support(foe, attack)
        "wall_stun":
            Events.say("%s meets a wall. The wall wins." % foe["name"], "combat")


## Spawns up to `summon.count` minions next to the summoner (or at the corner
## drains with `at_edges`), respecting the per-summoner cap and the room cap.
## Positions come from an RNG seeded by the summoner's rng_seed and serial, so
## a seeded run replays identically.
func _summon(foe: Dictionary, attack: Dictionary) -> void:
    var spec: Dictionary = attack.get("summon", {})
    var minion_id: String = String(spec.get("id", ""))
    if not catalogue["enemies"].has(minion_id):
        return
    var foes: Array = enemies()
    var room_cap: int = int(catalogue.get("encounters", {}).get("summon_room_cap", 6))
    var room_total := 0
    for other in foes:
        if String(other.get("summoner", "")) != "":
            room_total += 1
    var alive: int = Enemies.count_summons(foes, String(foe["instance_id"]))
    var count: int = mini(int(spec.get("count", 1)),
        mini(int(spec.get("cap", 4)) - alive, room_cap - room_total))
    var rng := RandomNumberGenerator.new()
    var obstacles: Dictionary = blocked()
    var radius: float = float(catalogue["enemies"][minion_id].get("collision_radius", 4))
    for _i in range(maxi(0, count)):
        var serial: int = int(foe.get("summon_serial", 0))
        foe["summon_serial"] = serial + 1
        rng.seed = int(foe.get("rng_seed", 0)) + serial * 7919
        var spot := Vector2.INF
        for _attempt in range(12):
            var candidate: Vector2
            if bool(spec.get("at_edges", false)):
                candidate = Enemies.EDGE_POINTS[rng.randi_range(0, Enemies.EDGE_POINTS.size() - 1)]
            else:
                candidate = Vector2(foe["pos"]) + Vector2.RIGHT.rotated(rng.randf() * TAU) \
                    * (float(foe["radius"]) + radius + 6.0)
            if Contents.can_occupy(candidate, radius, obstacles):
                spot = candidate
                break
        if spot == Vector2.INF:
            continue
        var minion: Dictionary = Enemies.make_instance(catalogue, minion_id, spot,
            int(foe.get("band", 1)), "", "%s_s%d" % [foe["instance_id"], serial])
        minion["summoner"] = String(foe["instance_id"])
        minion["wave"] = int(foe.get("wave", 0))
        minion["xp"] = 0
        minion["attack_cooldown"] = 0.4
        minion["dormant"] = 0.3
        minion["rng_seed"] = rng.randi()
        foes.append(minion)


## Support casts: shield (temporary ward pool) or heal every other enemy in range.
func _support(foe: Dictionary, attack: Dictionary) -> void:
    var radius: float = float(attack.get("aoe_radius", 80))
    var amount: int = int(attack.get("amount", 0))
    for ally in enemies():
        if is_same(ally, foe) or int(ally["hp"]) <= 0:
            continue
        if Vector2(ally["pos"]).distance_to(foe["pos"]) > radius:
            continue
        if String(attack.get("effect", "")) == "heal":
            ally["hp"] = mini(int(ally["max_hp"]), int(ally["hp"]) + amount)
        else:
            ally["ward"] = maxi(int(ally.get("ward", 0)), amount)
            ally["ward_time"] = float(attack.get("duration", 6.0))


# --- Combat feel (Wave 2D) -------------------------------------------------------

## Game calls this first in every RUNNING frame: advances the feedback timers
## and returns the seconds the simulation may run (0 while hit-stop freezes it).
func advance_feedback(delta: float) -> float:
    return fx.consume(delta)


## Finalise step 1: hit-stop, flash, squash, floating number, sparks, shake
## and death burst for `amount` damage to `target` (the Player or an enemy
## dictionary). PR 3: grazes get a small grey number, crits a big yellow one
## with a 50 ms stop and Events.critical_hit, kills a 60 ms stop, a bigger
## burst and a kill shake; ordinary hits do not stop time. DoT (`source`
## "status:<id>") gets a small number and no stop or shake.
func _feedback(target, amount: int, context: Dictionary, killed: bool) -> void:
    var source: String = String(context.get("source", ""))
    var dot: bool = source.begins_with("status:")
    var critical: bool = bool(context.get("critical", false))
    var graze: bool = bool(context.get("graze", false))
    var direction: Vector2 = context.get("direction", Vector2.ZERO)
    if target is Dictionary:
        var key: String = String(target["instance_id"])
        var at: Vector2 = target["pos"]
        fx.flash(key, Color(4, 4, 4, 1))
        fx.squash(key)
        var style: String = "dot" if dot else ("crit" if critical else ("graze" if graze else "normal"))
        fx.number(key, at, amount, style)
        if not dot:
            fx.sparks(at - direction.normalized() * float(target.get("radius", 6.0)) * 0.6
                if direction.length_squared() > 0.0001 else at, direction,
                Color("#ffe9a8") if critical else Color("#fff6e0"), 6 if critical else 3,
                key.hash() + int(fx.time * 60.0))
        if killed:
            fx.burst(at, _burst_color(target), 16, key.hash())
            fx.confetti(at, key.hash())
        if critical and _credits_player(context) and not dot:
            Events.critical_hit.emit(String(target.get("definition", "")), amount, killed)
        if dot or source != "player":
            if killed and not dot:
                fx.shake(Fx.SHAKE_KILL)
            return
        fx.hitstop_for("kill" if killed else ("crit" if critical else "hit"))
        if killed:
            fx.shake(Fx.SHAKE_KILL)
        elif critical:
            fx.shake(Fx.SHAKE_CRIT)
        elif String(context.get("slot", "")) == "melee":
            fx.shake(Fx.SHAKE_LIGHT)
        return
    fx.flash("player", Color(4, 0.8, 0.8, 1))
    fx.squash("player")
    fx.number("player", player.world_position, amount, "dot" if dot else
        ("player_crit" if critical else ("player_graze" if graze else "player")))
    if not dot:
        fx.hitstop_for("player_hit")
        fx.shake(Fx.SHAKE_MEDIUM, 0.22 if critical else -1.0)


func _burst_color(foe: Dictionary) -> Color:
    if String(foe.get("tint", "")) != "":
        return Color(String(foe["tint"]))
    return Color("#ff6b5a") if bool(foe.get("boss", false)) else Color("#d8c3a5")


## Finalise step 2: knockback. `context.knockback` (px; a melee hit without one
## uses feel.knockback.default_melee, scaled +5 % per positive STR mod) along
## `context.direction`, or away from `context.origin` / the crawler. Enemies go
## through Enemies.apply_knockback (knockback_resist, walls, interruptible
## wind-ups); bosses take at most `boss_knockback_mult` (definition) or
## feel.knockback.boss_mult (0.25) of it. The crawler is pushed the same way;
## pushes stop at obstacles and the room edge, so they can never carry anyone
## through a doorway, locked or not. Wall slams deal no damage.
## Returns the distance actually moved.
func _apply_knockback(target, context: Dictionary, definition: Dictionary = {}) -> float:
    var rules: Dictionary = feel.get("knockback", {})
    var distance: float = float(context.get("knockback", -1.0))
    if distance < 0.0:
        distance = float(rules.get("default_melee", 20.0)) \
            if String(context.get("slot", "")) == "melee" else 0.0
        if String(context.get("source", "")) == "player" and distance > 0.0:
            var strength: int = maxi(0, RPG.modifier(int(RunState.ability_scores.get("STR", 10))))
            distance *= 1.0 + float(rules.get("str_bonus_per_mod", 0.05)) * strength
    if distance <= 0.0:
        return 0.0
    var at: Vector2 = Vector2(target["pos"]) if target is Dictionary else player.world_position
    var direction: Vector2 = context.get("direction", Vector2.ZERO)
    if direction.length_squared() < 0.0001:
        var origin: Vector2 = context.get("origin",
            player.world_position if target is Dictionary else at)
        direction = at - origin
    if direction.length_squared() < 0.0001:
        return 0.0
    if target is Dictionary:
        if definition.is_empty():
            definition = definition_of(target)
        if bool(target.get("boss", false)):
            var cap: float = float(definition.get("boss_knockback_mult",
                rules.get("boss_mult", 0.25)))
            var keep: float = 1.0 - clampf(float(target.get("knockback_resist", 0.0)), 0.0, 1.0)
            if keep <= 0.0:
                return 0.0
            distance *= minf(1.0, cap / keep)
        return Enemies.apply_knockback(target, direction, distance, blocked(), definition)
    var start: Vector2 = player.world_position
    player.world_position = Enemies.push(start, direction, distance, Player.RADIUS, blocked())
    return start.distance_to(player.world_position)


## Content hook for a dodge (and skill dashes that reuse it): emits
## Events.dodged and is where the `on_dodge` trigger fires.
## Wave 2B: the roll's i-frame window is also the `evasive` status (same
## length as dodge i-frames, so content conditions and the HUD can see it),
## then loadout `on_dodge` effects fire.
func on_player_dodged(direction: Vector2) -> void:
    _dodge_serial += 1
    if player != null:
        fx.dust(player.world_position + Vector2(0.0, 5.0), direction, _dodge_serial)
    Events.dodged.emit(direction)
    var window: float = float(player.dodge_settings.get("iframes", 0.0)) if player != null else 0.0
    if window > 0.0:
        StatusSystem.apply("player", {"status": "evasive", "duration": window}, "dodge")
    EffectRunner.fire(self, "on_dodge", {"direction": direction})


## PR 5: at most one close dodge per roll (Events.close_dodge feeds the ratings).
func _close_dodge(source: String) -> void:
    if _close_dodge_serial == _dodge_serial:
        return
    _close_dodge_serial = _dodge_serial
    Events.close_dodge.emit(source)


## Movement speed multiplier for the attack in progress (COMBAT_AND_RPG §3):
## arc 60 %, thrust 40 %, spin 50 %, ranged 85 % while its wind-up, active or
## recovery frames run; 1.0 otherwise (and during a dash, which sets its own
## speed). The pattern is the player's begin_attack() pattern; the prototype's
## generic "melee" resolves to the equipped melee weapon's attack_pattern when
## RunState.inventory names one, else arc.
func player_move_multiplier() -> float:
    if player == null or player.attack_pattern == "" or player.is_dodging():
        return 1.0
    var multipliers: Dictionary = {"arc": 0.6, "thrust": 0.4, "spin": 0.5, "ranged": 0.85}
    multipliers.merge(feel.get("attack_move_multipliers", {}), true)
    var pattern: String = player.attack_pattern
    if pattern == "melee":
        pattern = _equipped_pattern("melee", "arc")
    elif pattern != "arc" and pattern != "thrust" and pattern != "spin":
        pattern = "ranged"
    return float(multipliers.get(pattern, 1.0))


## attack_pattern of the weapon in `slot`, read defensively from
## RunState.inventory (a weapon record, or a record under "weapons"/"equipped").
func _equipped_pattern(slot: String, fallback: String) -> String:
    var inventory: Dictionary = RunState.inventory
    # Wave 2B: RunState.inventory[slot] is a weapon id.
    if inventory.get(slot) is String and String(inventory[slot]) != "":
        var weapon_pattern: String = String(Loadout.ContentDB.weapon(String(inventory[slot])).get(
            "attack_pattern", ""))
        if weapon_pattern != "":
            return weapon_pattern
    for holder in [inventory, inventory.get("weapons", {}), inventory.get("equipped", {})]:
        if holder is Dictionary and holder.get(slot) is Dictionary:
            var pattern: String = String(holder[slot].get("attack_pattern", ""))
            if pattern != "":
                return pattern
    return fallback


func _sync_settings() -> void:
    var settings = Settings.shared()
    fx.show_numbers = bool(settings.show_damage_numbers)
    fx.shake_scale = clampf(float(settings.screen_shake), 0.0, 1.0)
    fx.reduced_flash = bool(settings.reduced_flash)


func _on_settings_changed(values: Dictionary) -> void:
    fx.show_numbers = bool(values.get("show_damage_numbers", fx.show_numbers))
    fx.shake_scale = clampf(float(values.get("screen_shake", fx.shake_scale)), 0.0, 1.0)
    fx.reduced_flash = bool(values.get("reduced_flash", fx.reduced_flash))


func _on_player_healed(amount: int) -> void:
    if player != null:
        fx.number("player_heal", player.world_position, amount, "heal")
