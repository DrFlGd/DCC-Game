extends RefCounted
## Hit feedback state (COMBAT_AND_RPG §8): hit-stop, screen shake, sprite
## flashes, floating damage numbers and death bursts.
##
## Pure state, no nodes and no autoloads, so tests may preload it. Combat owns
## one instance (`combat.fx`) and feeds it from the damage pipeline; Game
## honours `hitstop` (the simulation freezes while it runs); RoomRenderer
## reads the rest and draws it. Nothing here touches `RunState.rng`, so
## feedback never changes a seeded run.
##
## Skills and items can trigger the same cues through Combat:
##   combat.fx.request_hitstop(0.06)            # capped per window unless forced
##   combat.fx.shake(Fx.SHAKE_MEDIUM)           # [amplitude px, seconds]
##   combat.fx.number(key, world_pos, 12, "crit")
##   combat.fx.flash(key, Color.WHITE)
##   combat.fx.burst(world_pos, Color("#9bd34a"))
## `key` is an enemy instance_id or "player".
##
## Wave 3C: `reduced_flash` (the accessibility setting, synced by Combat) turns
## flashes into a short subtle tint (no HDR white), caps every hit-stop at
## REDUCED_HITSTOP_MAX and caps the shake multiplier at REDUCED_SHAKE_CAP.
##
## Gameplay rework PR 3 (juice): hits always land, so there is no MISS style;
## grazes get a small grey number and crits a big yellow one. New cues, all
## pure and RNG-free (patterns come from a `salt`, never from RunState.rng):
##   squash(key)                hit squash on a sprite (squash_scale(key))
##   sparks(pos, dir, color)    short spark streaks where a hit lands
##   shell(pos, aim, salt)      a spent casing ejected sideways from a shot
##   muzzle(pos, aim)           a muzzle flash for MUZZLE_SECONDS
##   kick(aim, px)              recoil: a small camera nudge along the aim
## The kick rides in shake_offset(), so the screen-shake slider (and the
## reduced-flash cap) scale it like any shake; squash is halved and muzzle
## flashes are dimmed with reduced_flash.
##
## Gameplay rework PR 7 (bosses):
##   slowmo(seconds, scale)     the simulation runs at `scale` for `seconds`
##                              of real time (the boss-down moment)
##   screen_flash(color, s)     a full-screen flash (phase roars); with
##                              reduced_flash it is a faint, short tint
##
## Art direction PR (palette particles, still RNG-free):
##   confetti(pos, salt)        blood-free kill confetti in the show colours
##   dust(pos, direction, salt) puffs kicked up behind a dodge
##   smoke(pos, radius, salt)   slow rising smoke after an explosion
## Particles may carry `gravity` (px/s^2, added to vel.y) and `grow` (size
## gained per second).

## Number styles: colour, font size, rise (px) and lifetime (s).
const STYLES := {
    "normal": {"color": Color("#ffffff"), "size": 11, "rise": 12.0, "life": 0.6},
    "crit": {"color": Color("#ffd84a"), "size": 18, "rise": 20.0, "life": 0.85},
    "graze": {"color": Color("#9aa3ad"), "size": 8, "rise": 8.0, "life": 0.45},
    "dot": {"color": Color("#d9e6a8"), "size": 8, "rise": 8.0, "life": 0.45},
    "player": {"color": Color("#ff5a5a"), "size": 12, "rise": 12.0, "life": 0.6},
    "player_graze": {"color": Color("#c98f8f"), "size": 9, "rise": 9.0, "life": 0.5},
    "player_crit": {"color": Color("#ff3b3b"), "size": 16, "rise": 16.0, "life": 0.8},
    "heal": {"color": Color("#7cf08a"), "size": 11, "rise": 12.0, "life": 0.6},
    # Per-room clock mode: the "-10s" a door move cost, over the crawler.
    "clock": {"color": Color("#ff8a7a"), "size": 12, "rise": 14.0, "life": 1.0},
}
## [amplitude px, duration s]. Translation only, never rotation.
const SHAKE_LIGHT := [0.6, 0.06]
const SHAKE_CRIT := [1.2, 0.09]
const SHAKE_KILL := [1.8, 0.12]
const SHAKE_MEDIUM := [2.0, 0.15]
const SHAKE_HEAVY := [4.0, 0.25]
const FLASH_SECONDS := 0.08
const MERGE_WINDOW := 0.1
const BURST_LIFE := 0.45
const MAX_NUMBERS := 40
## Juice (gameplay rework PR 3).
const SQUASH_SECONDS := 0.14
const SQUASH_AMOUNT := Vector2(0.3, -0.24)
const MUZZLE_SECONDS := 0.06
const KICK_SECONDS := 0.09
const SPARK_LIFE := 0.18
const SHELL_LIFE := 0.5
const MAX_PARTICLES := 160
## Reduced-flash limits (Wave 3C).
const REDUCED_FLASH_SECONDS := 0.05
const REDUCED_FLASH_STRENGTH := 0.3
const REDUCED_HITSTOP_MAX := 0.03
const REDUCED_SHAKE_CAP := 0.25
## Hit-stop defaults; Combat passes `feel.hitstop` from prototype_rules.json.
## PR 3: ordinary hits do not stop time (shots land five times a second);
## crits and kills give the 40-60 ms punctuation.
const HITSTOP_DEFAULTS := {"hit": 0.0, "crit": 0.05, "kill": 0.06, "phase": 0.09,
    "player_hit": 0.05, "room_clear": 0.12, "window": 0.5, "window_budget": 0.12}

## Seconds of simulation freeze left. Game skips gameplay while it is > 0.
var hitstop := 0.0
## Seconds of feedback time (advances during hit-stop too).
var time := 0.0
var config: Dictionary = HITSTOP_DEFAULTS.duplicate()
## Mirrors Settings.show_damage_numbers / screen_shake (Combat keeps them in sync).
var show_numbers := true
var shake_scale := 1.0
## Mirrors Settings.reduced_flash (Combat keeps it in sync).
var reduced_flash := false
var shake_amplitude := 0.0
var shake_left := 0.0
var shake_length := 0.0
## key -> {left: float, color: Color}
var flashes: Dictionary = {}
## {key, pos, text, value, style, age, life, rise, size, color}
var numbers: Array[Dictionary] = []
## {pos, color, age, life, particles: [{dir: Vector2, speed: float, size: float}]}
var bursts: Array[Dictionary] = []
## key -> {left: float, length: float}
var squashes: Dictionary = {}
## Sparks and shells: {kind ("spark"/"shell"), pos, vel, age, life, size, color, drag}
var particles: Array[Dictionary] = []
## {pos, dir, age, life}
var muzzles: Array[Dictionary] = []
## Recoil kick: direction x px, decaying linearly over KICK_SECONDS.
var kick_vector := Vector2.ZERO
var kick_left := 0.0
## [time, seconds] of granted hit-stop inside the budget window.
var _stops: Array = []
## PR 7: slow motion (real seconds left, simulation scale).
var slowmo_left := 0.0
var slowmo_scale := 1.0
## PR 7: full-screen flash {color, left, length}.
var screen: Dictionary = {}


func configure(hitstop_config: Dictionary) -> void:
    config = HITSTOP_DEFAULTS.duplicate()
    config.merge(hitstop_config, true)


## Clears transient visuals (room change). Hit-stop and shake keep running;
## PR 7: slow motion and the screen flash end here.
func clear() -> void:
    slowmo_left = 0.0
    slowmo_scale = 1.0
    screen = {}
    flashes.clear()
    numbers.clear()
    bursts.clear()
    squashes.clear()
    particles.clear()
    muzzles.clear()


## Advances every timer. While `frozen` (hit-stop) only the hit-stop timer, the
## shake and the clock move; flashes, numbers and bursts hold their frame.
func update(delta: float, frozen: bool = false) -> void:
    time += delta
    hitstop = maxf(0.0, hitstop - delta)
    shake_left = maxf(0.0, shake_left - delta)
    kick_left = maxf(0.0, kick_left - delta)
    if frozen:
        return
    for key in squashes.keys():
        squashes[key]["left"] = float(squashes[key]["left"]) - delta
        if float(squashes[key]["left"]) <= 0.0:
            squashes.erase(key)
    for i in range(particles.size() - 1, -1, -1):
        var particle: Dictionary = particles[i]
        particle["age"] = float(particle["age"]) + delta
        if float(particle["age"]) >= float(particle["life"]):
            particles.remove_at(i)
            continue
        particle["pos"] = Vector2(particle["pos"]) + Vector2(particle["vel"]) * delta
        particle["vel"] = Vector2(particle["vel"]) * maxf(0.0, 1.0 - float(particle["drag"]) * delta) \
            + Vector2(0.0, float(particle.get("gravity", 0.0)) * delta)
        if particle.has("grow"):
            particle["size"] = float(particle["size"]) + float(particle["grow"]) * delta
    for i in range(muzzles.size() - 1, -1, -1):
        muzzles[i]["age"] = float(muzzles[i]["age"]) + delta
        if float(muzzles[i]["age"]) >= float(muzzles[i]["life"]):
            muzzles.remove_at(i)
    for key in flashes.keys():
        flashes[key]["left"] = float(flashes[key]["left"]) - delta
        if float(flashes[key]["left"]) <= 0.0:
            flashes.erase(key)
    for i in range(numbers.size() - 1, -1, -1):
        numbers[i]["age"] = float(numbers[i]["age"]) + delta
        if float(numbers[i]["age"]) >= float(numbers[i]["life"]):
            numbers.remove_at(i)
    for i in range(bursts.size() - 1, -1, -1):
        bursts[i]["age"] = float(bursts[i]["age"]) + delta
        if float(bursts[i]["age"]) >= float(bursts[i]["life"]):
            bursts.remove_at(i)


# --- Hit-stop --------------------------------------------------------------------

## Asks for `seconds` of freeze. Overlapping requests take the longest, not the
## sum, and at most `window_budget` (120 ms) is granted inside any `window`
## (0.5 s) unless `force`. Returns the seconds actually added.
func request_hitstop(seconds: float, force: bool = false) -> float:
    if seconds <= 0.0:
        return 0.0
    if reduced_flash:
        seconds = minf(seconds, REDUCED_HITSTOP_MAX)
    var window: float = float(config["window"])
    for i in range(_stops.size() - 1, -1, -1):
        if time - float(_stops[i][0]) > window:
            _stops.remove_at(i)
    var wanted: float = maxf(0.0, seconds - hitstop)
    if not force:
        var used := 0.0
        for stop in _stops:
            used += float(stop[1])
        wanted = minf(wanted, maxf(0.0, float(config["window_budget"]) - used))
    if wanted <= 0.0:
        return 0.0
    hitstop += wanted
    _stops.append([time, wanted])
    return wanted


## Hit-stop for a named cue ("hit", "crit", "kill", "phase", "player_hit",
## "room_clear"); room_clear is forced past the budget.
func hitstop_for(cue: String) -> float:
    return request_hitstop(float(config.get(cue, 0.0)), cue == "room_clear")


## Splits a frame of `delta` s into the frozen part and the part the simulation
## may still use. Returns the simulated seconds (0 when the whole frame is frozen).
## PR 7: during slowmo() the simulated part is scaled by slowmo_scale.
func consume(delta: float) -> float:
    _age_screen(delta)
    var scale := 1.0
    if slowmo_left > 0.0:
        slowmo_left = maxf(0.0, slowmo_left - delta)
        scale = slowmo_scale
    if hitstop <= 0.0:
        update(delta * scale)
        return delta * scale
    var frozen: float = minf(delta, hitstop)
    update(frozen, true)
    var rest: float = delta - frozen
    if rest > 0.0:
        update(rest * scale)
    return rest * scale


## PR 7: runs the simulation at `scale` for `seconds` of real time.
func slowmo(seconds: float, scale: float = 0.3) -> void:
    slowmo_left = maxf(slowmo_left, seconds)
    slowmo_scale = clampf(scale, 0.05, 1.0)


## PR 7: a full-screen flash; reduced_flash keeps it a faint 0.12 s tint.
func screen_flash(color: Color, seconds: float = 0.25) -> void:
    if reduced_flash:
        color.a = minf(color.a, REDUCED_FLASH_STRENGTH * 0.5)
        seconds = minf(seconds, 0.12)
    screen = {"color": color, "left": seconds, "length": maxf(0.01, seconds)}


## The screen flash colour now (alpha fades out); transparent when none.
func screen_flash_color() -> Color:
    if screen.is_empty():
        return Color.TRANSPARENT
    var color: Color = screen["color"]
    color.a *= clampf(float(screen["left"]) / float(screen["length"]), 0.0, 1.0)
    return color


func _age_screen(delta: float) -> void:
    if screen.is_empty():
        return
    screen["left"] = float(screen["left"]) - delta
    if float(screen["left"]) <= 0.0:
        screen = {}


# --- Shake -----------------------------------------------------------------------

## Starts a shake; a weaker request never cuts a stronger one short.
## `cue` is one of the SHAKE_* pairs, or pass amplitude and duration.
func shake(cue: Array, duration_override: float = -1.0) -> void:
    var amplitude: float = float(cue[0])
    var duration: float = float(cue[1]) if duration_override < 0.0 else duration_override
    if shake_left > 0.0 and current_shake() > amplitude:
        return
    shake_amplitude = amplitude
    shake_left = duration
    shake_length = maxf(0.001, duration)


## Current amplitude in px (linear decay), already scaled by the setting.
func current_shake() -> float:
    if shake_left <= 0.0:
        return 0.0
    return shake_amplitude * (shake_left / shake_length) * shake_multiplier()


## The shake-setting multiplier (capped with reduced_flash).
func shake_multiplier() -> float:
    return minf(shake_scale, REDUCED_SHAKE_CAP) if reduced_flash else shake_scale


## World-space renderer offset for this frame: the shake plus the recoil kick
## (the camera moves along the aim, so the world shifts the other way).
func shake_offset() -> Vector2:
    var offset: Vector2 = -current_kick()
    var amount: float = current_shake()
    if amount <= 0.0:
        return offset
    return offset + Vector2(sin(time * 71.0), cos(time * 59.0)) * amount


# --- Recoil kick (PR 3) ------------------------------------------------------------

## Nudges the camera `px` along `direction` (recoil); decays over KICK_SECONDS.
## A new kick replaces the old one. Scaled by the screen-shake setting.
func kick(direction: Vector2, px: float) -> void:
    if direction.length_squared() < 0.0001 or px <= 0.0:
        return
    kick_vector = direction.normalized() * px
    kick_left = KICK_SECONDS


## Current kick offset in world px (already scaled by the setting).
func current_kick() -> Vector2:
    if kick_left <= 0.0:
        return Vector2.ZERO
    return kick_vector * (kick_left / KICK_SECONDS) * shake_multiplier()


# --- Flash -----------------------------------------------------------------------

## Starts `key`'s hit flash. With reduced_flash it is a short tint instead:
## at most REDUCED_FLASH_SECONDS, colour clamped to 0..1 (no overbright white)
## and strength capped at REDUCED_FLASH_STRENGTH.
func flash(key: String, color: Color = Color.WHITE, duration: float = FLASH_SECONDS) -> void:
    if reduced_flash:
        duration = minf(duration, REDUCED_FLASH_SECONDS)
        color = Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0),
            clampf(color.b, 0.0, 1.0), color.a)
    flashes[key] = {"left": duration, "color": color}


## 0..1 strength of `key`'s flash (1 right after the hit; at most
## REDUCED_FLASH_STRENGTH with reduced_flash).
func flash_amount(key: String) -> float:
    if not flashes.has(key):
        return 0.0
    var amount: float = clampf(float(flashes[key]["left"]) / FLASH_SECONDS, 0.0, 1.0)
    return minf(amount, REDUCED_FLASH_STRENGTH) if reduced_flash else amount


func flash_color(key: String) -> Color:
    return flashes[key]["color"] if flashes.has(key) else Color.WHITE


# --- Damage numbers ----------------------------------------------------------------

## Spawns a floating number (or text such as "MISS") above `pos`. Numbers on
## the same key within MERGE_WINDOW merge into one. Returns the entry, or {}
## when numbers are switched off in the settings.
func number(key: String, pos: Vector2, value, style: String = "normal") -> Dictionary:
    if not show_numbers:
        return {}
    var look: Dictionary = STYLES.get(style, STYLES["normal"])
    if value is int or value is float:
        for entry in numbers:
            if String(entry["key"]) == key and float(entry["age"]) <= MERGE_WINDOW \
                    and entry["value"] is int and String(entry["style"]) == style:
                entry["value"] = int(entry["value"]) + int(value)
                entry["text"] = str(entry["value"])
                entry["age"] = 0.0
                return entry
    var entry := {"key": key, "pos": pos, "value": int(value) if (value is int or value is float) else null,
        "text": str(int(value)) if (value is int or value is float) else String(value),
        "style": style, "age": 0.0, "life": float(look["life"]), "rise": float(look["rise"]),
        "size": int(look["size"]), "color": look["color"]}
    numbers.append(entry)
    if numbers.size() > MAX_NUMBERS:
        numbers.remove_at(0)
    return entry


## Where `entry` is drawn now (rises with ease-out) and its alpha.
static func number_pose(entry: Dictionary) -> Dictionary:
    var t: float = clampf(float(entry["age"]) / maxf(0.001, float(entry["life"])), 0.0, 1.0)
    var rise: float = float(entry["rise"]) * (1.0 - (1.0 - t) * (1.0 - t))
    return {"pos": Vector2(entry["pos"]) + Vector2(0, -rise), "alpha": 1.0 - t * t}


# --- Death bursts --------------------------------------------------------------------

## A death burst: `count` (6-18) square particles flying out of `pos` in
## `color` for BURST_LIFE s, plus a white pop ring. `salt` (e.g. a hash of
## the instance id) varies the pattern without any RNG state.
func burst(pos: Vector2, color: Color, count: int = 14, salt: int = 0) -> Dictionary:
    var list: Array = []
    var total: int = clampi(count, 6, 18)
    for i in range(total):
        var jitter: float = float(posmod(salt * 31 + i * 17, 13)) / 13.0
        var angle: float = TAU * (float(i) + jitter * 0.6) / float(total)
        list.append({"dir": Vector2.RIGHT.rotated(angle), "speed": 55.0 + 95.0 * jitter,
            "size": 2.0 + float(posmod(salt + i, 3))})
    var entry := {"pos": pos, "color": color, "age": 0.0, "life": BURST_LIFE,
        "particles": list, "ring": true}
    bursts.append(entry)
    return entry


# --- Squash, sparks, shells, muzzle flashes (PR 3) --------------------------------------

## Starts `key`'s hit squash (wider and flatter, easing back over SQUASH_SECONDS).
func squash(key: String, length: float = SQUASH_SECONDS) -> void:
    squashes[key] = {"left": length, "length": maxf(0.001, length)}


## Scale to draw `key`'s sprite with (Vector2.ONE when not squashed). Halved
## with reduced_flash.
func squash_scale(key: String) -> Vector2:
    if not squashes.has(key):
        return Vector2.ONE
    var t: float = clampf(float(squashes[key]["left"]) / float(squashes[key]["length"]), 0.0, 1.0)
    var amount: Vector2 = SQUASH_AMOUNT * t * t * (0.5 if reduced_flash else 1.0)
    return Vector2.ONE + amount


## `count` short spark streaks bouncing back from a hit at `pos` (the shot
## travelled along `direction`), spread over +-55 degrees around -direction.
func sparks(pos: Vector2, direction: Vector2, color: Color, count: int = 4, salt: int = 0) -> void:
    var back: Vector2 = -direction.normalized() if direction.length_squared() > 0.0001 else Vector2.UP
    for i in range(clampi(count, 1, 8)):
        var jitter: float = float(posmod(salt * 13 + i * 29, 17)) / 17.0
        var angle: float = deg_to_rad(-55.0 + 110.0 * (float(i) + jitter) / float(maxi(1, count)))
        _add_particle({"kind": "spark", "pos": pos, "vel": back.rotated(angle) * (90.0 + 80.0 * jitter),
            "age": 0.0, "life": SPARK_LIFE * (0.7 + 0.6 * jitter), "size": 1.0, "color": color,
            "drag": 6.0})


## A spent casing flipped out to the right of the aim (screen-handed), slowing down.
func shell(pos: Vector2, aim: Vector2, salt: int = 0) -> void:
    var side: Vector2 = aim.normalized().orthogonal() if aim.length_squared() > 0.0001 else Vector2.DOWN
    var jitter: float = float(posmod(salt * 7, 11)) / 11.0
    _add_particle({"kind": "shell", "pos": pos, "vel": (side * (55.0 + 30.0 * jitter)
        - aim.normalized() * 20.0), "age": 0.0, "life": SHELL_LIFE, "size": 1.5,
        "color": Color("#d9a441"), "drag": 5.0})


## A muzzle flash at `pos` pointing along `aim`.
func muzzle(pos: Vector2, aim: Vector2) -> void:
    muzzles.append({"pos": pos, "dir": aim.normalized(), "age": 0.0, "life": MUZZLE_SECONDS})
    if muzzles.size() > 8:
        muzzles.remove_at(0)


## Kill confetti (master palette show colours): bits thrown up and out that
## tumble down, instead of gore.
const CONFETTI := [Color("#ff86c8"), Color("#ffe58a"), Color("#6fe0c0"), Color("#8fc4ff"),
    Color("#ffb23e"), Color("#d23b9a")]


func confetti(pos: Vector2, salt: int = 0, count: int = 10) -> void:
    var total: int = clampi(count, 4, 16)
    for i in range(total):
        var jitter: float = float(posmod(salt * 23 + i * 37, 19)) / 19.0
        var angle: float = deg_to_rad(-150.0 + 120.0 * (float(i) + jitter * 0.8) / float(total))
        _add_particle({"kind": "confetti", "pos": pos + Vector2(0.0, -4.0),
            "vel": Vector2.RIGHT.rotated(angle) * (60.0 + 70.0 * jitter), "age": 0.0,
            "life": 0.7 + 0.4 * jitter, "size": 1.0 + float(posmod(salt + i, 2)),
            "color": CONFETTI[posmod(salt + i * 5, CONFETTI.size())], "drag": 3.0, "gravity": 160.0,
            "spin": float(posmod(salt + i, 4))})


## Dust puffs at the crawler's feet, kicked back against the dodge direction.
func dust(pos: Vector2, direction: Vector2, salt: int = 0) -> void:
    var back: Vector2 = -direction.normalized() if direction.length_squared() > 0.0001 else Vector2.UP
    for i in range(5):
        var jitter: float = float(posmod(salt * 11 + i * 7, 13)) / 13.0
        _add_particle({"kind": "dust", "pos": pos + back.orthogonal() * (float(i) - 2.0) * 2.0,
            "vel": back.rotated(deg_to_rad(-40.0 + 20.0 * float(i))) * (18.0 + 22.0 * jitter),
            "age": 0.0, "life": 0.3 + 0.15 * jitter, "size": 1.5, "grow": 6.0,
            "color": Color("#9e98ad"), "drag": 5.0})


## Smoke after an explosion: dark puffs spread over `radius`, rising and
## swelling as they fade.
func smoke(pos: Vector2, radius: float, salt: int = 0) -> void:
    for i in range(8):
        var jitter: float = float(posmod(salt * 17 + i * 13, 23)) / 23.0
        var offset: Vector2 = Vector2.RIGHT.rotated(TAU * (float(i) + jitter) / 8.0) * radius * (0.2 + 0.35 * jitter)
        _add_particle({"kind": "smoke", "pos": pos + offset, "vel": Vector2(offset.x * 0.3, -10.0 - 12.0 * jitter),
            "age": 0.0, "life": 0.9 + 0.5 * jitter, "size": 3.0 + 2.0 * jitter, "grow": 7.0,
            "color": Color("#423d52"), "drag": 1.2})


func _add_particle(entry: Dictionary) -> void:
    particles.append(entry)
    if particles.size() > MAX_PARTICLES:
        particles.remove_at(0)
