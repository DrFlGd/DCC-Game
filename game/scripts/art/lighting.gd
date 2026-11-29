extends RefCounted
## Dynamic 2D lighting (art direction PR; docs/art/STYLE_GUIDE.md §4).
##
## Each frame the renderer gathers a context (torches, the crawler, muzzle
## flashes, shots, explosions, sponsor crates, show spotlights, hazards) and
## calls `build(ctx)`. That fills `lights` ([{pos, radius, color, energy,
## squash, kind}], world px, at most the mode's budget) and `ambient`. Then:
##   - the ground (floor, north wall) is multiplied by the light map in
##     assets/shaders/light_mul.gdshader (`shader_params(layout)`), one quad,
##     at most MAX_SHADER_LIGHTS uniforms: it works in the Compatibility
##     renderer and the single-threaded web export;
##   - standing things (actors, props, side and south walls) are tinted on the
##     CPU by `sample(pos)` with the same falloff, never below
##     `actor_min` for enemies and the crawler, so nothing hides in the dark;
##   - emissive glows (`glows`) are drawn additively by the renderer.
## Modes follow the Lighting setting: "full", "reduced" (brighter ambient,
## 12 lights, no flicker, no sweeping, no shot lights) and "off" (no lights,
## white ambient: the renderer then skips the light and glow passes).
## High contrast lifts the ambient further. Presentation only: no RNG, no
## gameplay state is read back.

const PATH := "res://data/lighting.json"
const MAX_SHADER_LIGHTS := 32
## Light priority: lower is kept first when the budget is short.
const PRIORITY := {"crawler": 0, "spotlight": 1, "explosion": 1, "torch": 2, "stairs": 2,
    "muzzle": 3, "sconce": 4, "hazard": 4, "sponsor_crate": 4, "boss_eyes": 4, "feature": 5,
    "kill": 5, "pickup": 6, "enemy_shot": 6, "player_shot": 7, "companion_shot": 7}

static var _config: Dictionary = {}

var mode := "full"
var high_contrast := false
var reduced_flash := false
var ambient := Color.WHITE
## Extra ambient from explosions this frame (the "screen-space flash").
var flash := 0.0
var lights: Array[Dictionary] = []
var glows: Array[Dictionary] = []


static func config() -> Dictionary:
    if _config.is_empty():
        var parsed = JSON.parse_string(FileAccess.get_file_as_string(PATH)) \
            if FileAccess.file_exists(PATH) else null
        _config = parsed if parsed is Dictionary else {}
    return _config


## Problems in lighting.json; [] when valid.
static func validate(data: Dictionary = {}) -> Array[String]:
    var cfg: Dictionary = data if not data.is_empty() else config()
    var problems: Array[String] = []
    for name in ["full", "reduced", "off"]:
        if not cfg.get("modes", {}).has(name):
            problems.append("modes.%s missing" % name)
    if int(cfg.get("modes", {}).get("full", {}).get("max_lights", 0)) > MAX_SHADER_LIGHTS:
        problems.append("full max_lights exceeds the shader's %d" % MAX_SHADER_LIGHTS)
    for name in cfg.get("biomes", {}).keys():
        if not String(cfg["biomes"][name].get("ambient", "")).is_valid_html_color():
            problems.append("biomes.%s.ambient is not a colour" % name)
    return problems


func mode_config() -> Dictionary:
    return config().get("modes", {}).get(mode, config().get("modes", {}).get("full", {}))


func enabled() -> bool:
    return mode != "off"


func budget() -> int:
    return mini(MAX_SHADER_LIGHTS, int(mode_config().get("max_lights", 0)))


func source(kind: String) -> Dictionary:
    return config().get("sources", {}).get(kind, {})


## The ambient multiply colour for a room of `kind` in `biome`.
func ambient_for(biome: String, kind: String) -> Color:
    var base := Color(String(config().get("biomes", {}).get(biome, {}).get("ambient", "#8a86a0")))
    var scale: float = float(config().get("room_kinds", {}).get(kind, {}).get("ambient_scale", 1.0))
    base = Color(base.r * scale, base.g * scale, base.b * scale)
    var mix: float = float(mode_config().get("ambient_mix", 0.0))
    if high_contrast:
        mix = maxf(mix, float(config().get("high_contrast_mix", 0.6)))
    return base.lerp(Color.WHITE, clampf(mix, 0.0, 1.0))


## Builds this frame's lights. `ctx` keys (all optional): biome, kind, time,
## crawler (Vector2), torches / sconces ([Vector2]), torch_color, spotlights
## (int), muzzles ([{pos, age, life}]), shots ([{pos, owner}]), blasts
## ([{pos, radius, t}]), kills ([{pos, color, t}]), crates / pickups
## ([{pos, color}]), hazards ([{pos, color, radius}]), features ([Vector2]),
## stairs (Vector2), boss ([Vector2]).
func build(ctx: Dictionary) -> void:
    lights.clear()
    glows.clear()
    flash = 0.0
    ambient = ambient_for(String(ctx.get("biome", "stone_crypt")), String(ctx.get("kind", "normal")))
    if not enabled():
        ambient = Color.WHITE
        return
    var cfg: Dictionary = mode_config()
    var t: float = float(ctx.get("time", 0.0))
    var flicker: bool = bool(cfg.get("flicker", true)) and not reduced_flash
    var torch_color := Color(String(ctx.get("torch_color", "#ffb23e")))
    if ctx.has("crawler"):
        _add("crawler", ctx["crawler"], Color(String(source("crawler").get("color", "#fff0d6"))))
    var index := 0
    for pos in ctx.get("torches", []):
        var wobble: float = 1.0 + (0.08 * sin(t * 9.0 + float(index) * 1.7) + 0.05 * sin(t * 23.0 + float(index)) if flicker else 0.0)
        _add("torch", pos, torch_color, wobble)
        glows.append({"pos": pos, "radius": 6.0, "color": torch_color, "energy": 0.55 * wobble})
        index += 1
    for pos in ctx.get("sconces", []):
        _add("sconce", pos, torch_color)
        glows.append({"pos": pos, "radius": 4.0, "color": torch_color, "energy": 0.45})
    for spot in spotlights(int(ctx.get("spotlights", 0)), t, bool(cfg.get("sweep", true)) and not reduced_flash):
        _add("spotlight", spot, Color(String(source("spotlight").get("color", "#fff0c8"))))
    if ctx.has("stairs"):
        _add("stairs", ctx["stairs"], Color(String(source("stairs").get("color", "#ffe58a"))))
    for pos in ctx.get("boss", []):
        _add("boss_eyes", pos, Color(String(source("boss_eyes").get("color", "#ea4a4a"))))
    for flash_entry in ctx.get("muzzles", []):
        var k: float = 1.0 - clampf(float(flash_entry.get("age", 0.0)) / maxf(0.001, float(flash_entry.get("life", 0.06))), 0.0, 1.0)
        _add("muzzle", flash_entry["pos"], Color(String(source("muzzle").get("color", "#ffc65c"))), k)
        glows.append({"pos": flash_entry["pos"], "radius": 7.0, "color": Color("#ffc65c"), "energy": 0.8 * k})
    var flash_cfg: Dictionary = config().get("flash", {})
    for blast in ctx.get("blasts", []):
        var k: float = 1.0 - clampf(float(blast.get("t", 0.0)), 0.0, 1.0)
        _add("explosion", blast["pos"], Color(String(source("explosion").get("color", "#ffb23e"))), k,
            float(blast.get("radius", 46.0)) / 46.0)
        glows.append({"pos": blast["pos"], "radius": float(blast.get("radius", 46.0)) * 0.5,
            "color": Color("#ffb23e"), "energy": 0.7 * k})
        flash = maxf(flash, float(flash_cfg.get("explosion", 0.18)) * k)
    if reduced_flash:
        flash *= float(flash_cfg.get("reduced_flash_scale", 0.3))
    for kill in ctx.get("kills", []):
        var k: float = 1.0 - clampf(float(kill.get("t", 0.0)), 0.0, 1.0)
        _add("kill", kill["pos"], kill.get("color", Color.WHITE), k)
    for crate in ctx.get("crates", []):
        _add("sponsor_crate", crate["pos"], Color(String(source("sponsor_crate").get("color", "#d23b9a"))))
    for hazard in ctx.get("hazards", []):
        _add("hazard", hazard["pos"], hazard.get("color", Color("#ea4a4a")), 1.0,
            float(hazard.get("radius", 30.0)) / 30.0)
    for pos in ctx.get("features", []):
        _add("feature", pos, ctx.get("feature_color", torch_color))
    for pickup in ctx.get("pickups", []):
        _add("pickup", pickup["pos"], pickup.get("color", Color.WHITE))
    if bool(cfg.get("projectiles", true)):
        for shot in ctx.get("shots", []):
            var shot_owner: String = String(shot.get("owner", ""))
            var kind: String = "player_shot" if shot_owner == "player" else \
                ("companion_shot" if shot_owner == "companion" else "enemy_shot")
            _add(kind, shot["pos"], Color(String(source(kind).get("color", "#ffffff"))))
    _trim()
    var glow_scale: float = float(cfg.get("glow", 1.0))
    for entry in glows:
        entry["energy"] = float(entry["energy"]) * glow_scale
    ambient = Color(minf(1.0, ambient.r + flash), minf(1.0, ambient.g + flash), minf(1.0, ambient.b + flash))


## Show spotlights sweeping the room (world px): `count` pools on slow
## Lissajous paths, or parked on fixed marks when `sweep` is off.
static func spotlights(count: int, time: float, sweep: bool) -> Array:
    var out: Array = []
    for k in range(count):
        var phase: float = float(k) * 2.3
        var t: float = time if sweep else 0.0
        out.append(Vector2(272.0 + cos(t * 0.41 + phase) * 190.0, 140.0 + sin(t * 0.63 + phase * 1.3) * 92.0))
    return out


func _add(kind: String, pos: Vector2, color: Color, energy_scale: float = 1.0, radius_scale: float = 1.0) -> void:
    var spec: Dictionary = source(kind)
    var energy: float = float(spec.get("energy", 0.5)) * energy_scale
    if energy <= 0.01:
        return
    lights.append({"kind": kind, "pos": pos, "radius": float(spec.get("radius", 40.0)) * radius_scale,
        "color": color, "energy": energy, "squash": float(spec.get("squash", 1.15))})


## Keeps the `budget()` most important lights (priority, then energy x radius).
func _trim() -> void:
    var cap: int = budget()
    if lights.size() <= cap:
        return
    lights.sort_custom(func(a, b):
        var pa: int = int(PRIORITY.get(a["kind"], 9))
        var pb: int = int(PRIORITY.get(b["kind"], 9))
        if pa != pb:
            return pa < pb
        return float(a["energy"]) * float(a["radius"]) > float(b["energy"]) * float(b["radius"]))
    lights.resize(cap)


## Light colour at world point `p` (ambient + every light, clamped at 1); the
## same falloff as the shader.
func sample(p: Vector2) -> Color:
    if not enabled():
        return Color.WHITE
    var r: float = ambient.r
    var g: float = ambient.g
    var b: float = ambient.b
    for light in lights:
        var d: Vector2 = p - Vector2(light["pos"])
        d.y *= float(light["squash"])
        var radius: float = float(light["radius"])
        var x: float = clampf(d.length_squared() / maxf(1.0, radius * radius), 0.0, 1.0)
        var f: float = (1.0 - x) * (1.0 - x) * float(light["energy"])
        var c: Color = light["color"]
        r += c.r * f
        g += c.g * f
        b += c.b * f
    return Color(minf(r, 1.0), minf(g, 1.0), minf(b, 1.0))


## `sample(p)` lifted so its brightest channel is at least `floor_value`
## (keeps hue): what enemies (actor_min.enemy) and the crawler are drawn with.
func actor_tint(p: Vector2, who: String = "enemy") -> Color:
    if not enabled():
        return Color.WHITE
    var c: Color = sample(p)
    var floor_value: float = float(config().get("actor_min", {}).get(who, 0.85))
    if high_contrast:
        floor_value = maxf(floor_value, 0.95)
    var top: float = maxf(c.r, maxf(c.g, c.b))
    if top < floor_value:
        var lift: float = floor_value / maxf(0.001, top)
        c = Color(c.r * lift, c.g * lift, c.b * lift)
    return Color(minf(c.r, 1.0), minf(c.g, 1.0), minf(c.b, 1.0))


## Shader uniforms for the light map, in canvas px through `layout`
## ({offset, scale}).
func shader_params(layout: Dictionary) -> Dictionary:
    var offset: Vector2 = layout.get("offset", Vector2.ZERO)
    var scale: float = float(layout.get("scale", 1.0))
    var positions := PackedVector4Array()
    var colors := PackedVector4Array()
    positions.resize(MAX_SHADER_LIGHTS)
    colors.resize(MAX_SHADER_LIGHTS)
    for i in range(mini(lights.size(), MAX_SHADER_LIGHTS)):
        var light: Dictionary = lights[i]
        var at: Vector2 = offset + Vector2(light["pos"]) * scale
        positions[i] = Vector4(at.x, at.y, float(light["radius"]) * scale, float(light["energy"]))
        var c: Color = light["color"]
        colors[i] = Vector4(c.r, c.g, c.b, float(light["squash"]))
    return {"ambient": ambient, "light_count": mini(lights.size(), MAX_SHADER_LIGHTS),
        "lights": positions, "colors": colors, "pixel": scale}
