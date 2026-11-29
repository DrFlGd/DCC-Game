extends RefCounted
## Drawing for bosses, mini-bosses and elites (gameplay rework PR 7).
## RoomRenderer calls these from its _draw() with itself as `canvas`
## (already transformed to world pixels). Pure drawing: reads the state that
## BossBrain / BossRuntime / EliteBehaviours keep, changes nothing.
##
## Every telegraph primitive has its own shape and colour (bosses.json
## `primitives`), so attacks read by shape first and colour second:
##   ring      a dotted ring at each bullet angle; the gaps are lit lanes
##   fan       spokes along each bullet direction
##   spiral    curled arms in the spin direction
##   beam      the start line plus a faint sweep wedge and a direction tick
##   slam      a filling disc and the first shockwave ring with its gap open
##   swipe     a filling arc wedge
##   charge    the lane (with every bounce) as a hatched corridor
## Boss bullets have a dark rim, a saturated body, a pale core and a faint
## dark halo so they read on every biome floor (styles in bosses.json).
const BossBrain = preload("res://scripts/boss/boss_brain.gd")
const Hazards = preload("res://scripts/hazards.gd")
const Accessibility = preload("res://scripts/core/accessibility.gd")

const DARK := Color(0.02, 0.01, 0.03, 0.85)
const SAFE := Color("#bfffe9")
const HALO := Color(0.0, 0.0, 0.0, 0.35)


static func primitive_color(catalogue: Dictionary, kind: String) -> Color:
    var entry = BossBrain.data_of(catalogue).get("primitives", {}).get(kind, {})
    return Color(String(entry.get("color", "#ff6fb5"))) if entry is Dictionary else Color("#ff6fb5")


## The telegraph shapes of a scripted enemy's pending steps.
static func draw_telegraphs(canvas: CanvasItem, foe: Dictionary, catalogue: Dictionary, script: Dictionary) -> void:
    var st: Dictionary = foe.get("boss_state", {})
    var mode: String = String(st.get("mode", ""))
    if mode != "telegraph" and mode != "active":
        return
    var spec: Dictionary = BossBrain.pattern(script, String(st.get("pattern", "")))
    if spec.is_empty():
        return
    var here: Vector2 = foe["pos"]
    for shape in st.get("telegraphs", []):
        if String(shape.get("status", "pending")) != "pending" and String(shape["kind"]) != "charge":
            continue
        if String(shape.get("status", "pending")) == "done":
            continue
        var index: int = int(shape.get("index", 0))
        var progress: float = BossBrain.step_progress(foe, spec, index)
        if mode == "active" and str(shape.get("at", 0.0)) == "after" and progress <= 0.0:
            continue
        var color: Color = primitive_color(catalogue, String(shape["kind"]))
        _draw_shape(canvas, here, shape, color, progress, float(foe.get("radius", 12.0)))
    # The beam in flight.
    for segment in st.get("beams", []):
        draw_beam(canvas, segment, primitive_color(catalogue, "beam"))


static func _draw_shape(canvas: CanvasItem, here: Vector2, shape: Dictionary, color: Color,
        progress: float, radius: float) -> void:
    var faint := Color(color, 0.18 + 0.22 * progress)
    var line := Color(color, 0.55 + 0.4 * progress)
    match String(shape["kind"]):
        "ring":
            var ring_radius: float = float(shape.get("radius", radius + 16.0)) + 10.0 * progress
            for angle in shape.get("angles", []):
                var point: Vector2 = here + Vector2.RIGHT.rotated(deg_to_rad(float(angle))) * ring_radius
                canvas.draw_circle(point, 2.4, DARK)
                canvas.draw_circle(point, 1.6, line)
            # Safe lanes: bright wedges through each gap.
            for window in shape.get("gaps", []):
                var a: float = deg_to_rad(float(window[0]))
                var b: float = deg_to_rad(float(window[1]))
                var mid: float = (a + b) * 0.5
                canvas.draw_arc(here, ring_radius, a + 0.08, b - 0.08, 8, Color(SAFE, 0.5 + 0.4 * progress), 2.0)
                canvas.draw_line(here + Vector2.RIGHT.rotated(mid) * (ring_radius + 4.0),
                    here + Vector2.RIGHT.rotated(mid) * (ring_radius + 16.0), Color(SAFE, 0.7), 1.5)
        "fan":
            var length: float = float(shape.get("length", 70.0)) * (0.4 + 0.6 * progress)
            for dir in shape.get("dirs", []):
                var tip: Vector2 = here + Vector2(dir) * (radius + length)
                canvas.draw_line(here + Vector2(dir) * radius, tip, DARK, 3.0)
                canvas.draw_line(here + Vector2(dir) * radius, tip, line, 1.2)
                canvas.draw_circle(tip, 2.0, line)
        "spiral":
            var arms: int = int(shape.get("arms", 2))
            var spin: float = signf(float(shape.get("spin", 60.0)))
            var base: float = deg_to_rad(float(shape.get("base", 0.0)))
            var outer: float = float(shape.get("radius", radius + 18.0)) + 8.0 * progress
            for arm in range(arms):
                var points := PackedVector2Array()
                for k in range(9):
                    var f: float = float(k) / 8.0
                    var angle: float = base + TAU * float(arm) / float(arms) + spin * f * 1.4
                    points.append(here + Vector2.RIGHT.rotated(angle) * (radius + (outer - radius) * f))
                canvas.draw_polyline(points, DARK, 3.0)
                canvas.draw_polyline(points, line, 1.4)
        "beam":
            var angles: Array = shape.get("angles", [])
            var sweep: float = deg_to_rad(float(shape.get("sweep", 90.0)))
            var length: float = minf(float(shape.get("length", 240.0)), 220.0)
            var aim: Vector2 = shape.get("aim", Vector2.RIGHT)
            var directions: Array = [1.0]
            if bool(shape.get("mirror", false)):
                directions.append(-1.0)
            for sign in directions:
                var from: float = aim.angle() - sweep * 0.5 * sign
                var wedge := PackedVector2Array([here])
                for k in range(13):
                    wedge.append(here + Vector2.RIGHT.rotated(from + sweep * sign * float(k) / 12.0) * length)
                canvas.draw_colored_polygon(wedge, Color(color, 0.07 + 0.08 * progress))
                var start: Vector2 = Vector2.RIGHT.rotated(from)
                canvas.draw_line(here, here + start * length, DARK, 4.0)
                canvas.draw_line(here, here + start * length, line, 2.0)
                # Sweep direction tick.
                var tick_at: Vector2 = here + start * (length * 0.55)
                canvas.draw_line(tick_at, tick_at + start.rotated(sign * PI * 0.5) * 10.0, line, 1.5)
        "slam":
            var center: Vector2 = shape.get("center", here)
            var slam_radius: float = float(shape.get("radius", 40.0))
            canvas.draw_circle(center, slam_radius * progress, faint)
            canvas.draw_arc(center, slam_radius, 0.0, TAU, 32, line, 1.5)
            if shape.has("wave_radius"):
                var gap: float = float(shape.get("gap", 1.0))
                var mid: float = float(shape.get("gap_center", 0.0))
                var wave_r: float = float(shape["wave_radius"])
                canvas.draw_arc(center, wave_r, mid + gap * 0.5, mid - gap * 0.5 + TAU, 40, Color(color, 0.35 + 0.3 * progress), 2.0)
                canvas.draw_arc(center, wave_r, mid - gap * 0.5, mid + gap * 0.5, 10, Color(SAFE, 0.7), 1.5)
        "swipe":
            var aim: Vector2 = shape.get("aim", Vector2.RIGHT)
            var half: float = deg_to_rad(float(shape.get("arc", 120.0))) * 0.5
            var reach: float = float(shape.get("reach", 34.0)) + 5.5
            var fan := PackedVector2Array([here])
            for k in range(13):
                fan.append(here + aim.rotated(-half + 2.0 * half * float(k) / 12.0) * reach * progress)
            if progress > 0.05:
                canvas.draw_colored_polygon(fan, faint)
            canvas.draw_arc(here, reach, aim.angle() - half, aim.angle() + half, 14, line, 2.0)
        "charge":
            var path: Array = shape.get("path", [])
            var width: float = float(shape.get("width", 24.0))
            for i in range(path.size() - 1):
                var a: Vector2 = path[i]
                var b: Vector2 = path[i + 1]
                if a.distance_to(b) < 1.0:
                    continue
                var side: Vector2 = (b - a).normalized().orthogonal() * width * 0.5
                canvas.draw_colored_polygon(PackedVector2Array([a + side, b + side, b - side, a - side]), faint)
                canvas.draw_line(a + side, b + side, line, 1.0)
                canvas.draw_line(a - side, b - side, line, 1.0)
                # Hatching across the lane.
                var step := 10.0
                var length: float = a.distance_to(b)
                var along := step
                while along < length:
                    var p: Vector2 = a + (b - a).normalized() * along
                    canvas.draw_line(p - side * 0.7, p + side * 0.7, Color(color, 0.35), 1.0)
                    along += step
            if path.size() > 2:
                for k in range(1, path.size() - 1):
                    canvas.draw_circle(Vector2(path[k]), 3.0, line)


## A beam segment in flight: dark outline, bright body, white core.
static func draw_beam(canvas: CanvasItem, segment: Dictionary, color: Color) -> void:
    var from: Vector2 = segment["from"]
    var to: Vector2 = segment["to"]
    var width: float = float(segment.get("width", 8.0))
    canvas.draw_line(from, to, DARK, width + 3.0)
    canvas.draw_line(from, to, Color(color, 0.9), width)
    canvas.draw_line(from, to, Color(1, 1, 1, 0.85), maxf(1.0, width * 0.3))
    canvas.draw_circle(to, width * 0.6, Color(color, 0.9))


## Live shockwave rings: a thick ring with its gap left open (and lit).
static func draw_shockwaves(canvas: CanvasItem, waves: Array, color: Color) -> void:
    for wave in waves:
        if float(wave.get("delay", 0.0)) > 0.0:
            # A delayed ring shows a faint preview at the slam.
            canvas.draw_arc(Vector2(wave["center"]), float(wave["radius"]), 0.0, TAU, 24, Color(color, 0.25), 1.0)
            continue
        var center: Vector2 = wave["center"]
        var r: float = float(wave["radius"])
        var gap: float = float(wave["gap"])
        var mid: float = float(wave["gap_center"])
        var thick: float = float(wave.get("thickness", 10.0))
        var fade: float = clampf(1.0 - r / maxf(1.0, float(wave.get("max_radius", 220.0))), 0.25, 1.0)
        var segments: int = maxi(16, int(r * 0.4))
        canvas.draw_arc(center, r, mid + gap * 0.5, mid - gap * 0.5 + TAU, segments, DARK, thick + 2.0)
        canvas.draw_arc(center, r, mid + gap * 0.5, mid - gap * 0.5 + TAU, segments, Color(color, 0.85 * fade), thick)
        canvas.draw_arc(center, r, mid + gap * 0.5, mid - gap * 0.5 + TAU, segments, Color(1, 1, 1, 0.5 * fade), 1.5)
        canvas.draw_arc(center, r, mid - gap * 0.5, mid + gap * 0.5, 8, Color(SAFE, 0.45 * fade), 1.0)


## A boss bullet in its bosses.json style (orb / venom / star / shard) or an
## elite copycat shot (mirror).
static func draw_bullet(canvas: CanvasItem, projectile: Dictionary, styles: Dictionary) -> void:
    var point: Vector2 = projectile["pos"]
    var velocity: Vector2 = projectile.get("velocity", Vector2.ZERO)
    var name: String = String(projectile.get("style", "orb"))
    if name == "mirror":
        canvas.draw_circle(point, 5.0, HALO)
        canvas.draw_circle(point, 4.0, Color("#1a0418"))
        canvas.draw_circle(point, 3.0, Color("#ff6fd8"))
        canvas.draw_line(point - Vector2(2, 0), point + Vector2(2, 0), Color.WHITE, 1.0)
        return
    var style: Dictionary = styles.get(name, styles.get("orb", {}))
    var rim := Color(String(style.get("rim", "#16040f")))
    var body := Color(String(style.get("body", "#ff3fa0")))
    var core := Color(String(style.get("core", "#ffd2ec")))
    var r: float = float(style.get("radius", 4.5))
    canvas.draw_circle(point, r + 1.5, HALO)
    match name:
        "star":
            var spin: float = float(projectile.get("age", 0.0)) * 8.0
            var outer := PackedVector2Array()
            var inner := PackedVector2Array()
            for k in range(10):
                var radius: float = (r + 0.8 if k % 2 == 0 else r * 0.5)
                outer.append(point + Vector2.RIGHT.rotated(spin + TAU * float(k) / 10.0) * (radius + 1.0))
                inner.append(point + Vector2.RIGHT.rotated(spin + TAU * float(k) / 10.0) * radius)
            canvas.draw_colored_polygon(outer, rim)
            canvas.draw_colored_polygon(inner, body)
            canvas.draw_circle(point, 1.3, core)
        "shard":
            var dir: Vector2 = velocity.normalized() if velocity.length_squared() > 1.0 else Vector2.RIGHT
            var side: Vector2 = dir.orthogonal()
            var tip: Vector2 = point + dir * (r + 2.0)
            var tail: Vector2 = point - dir * (r + 1.0)
            canvas.draw_colored_polygon(PackedVector2Array([tip + dir, point + side * (r + 0.5), tail - dir,
                point - side * (r + 0.5)]), rim)
            canvas.draw_colored_polygon(PackedVector2Array([tip, point + side * (r - 1.0), tail,
                point - side * (r - 1.0)]), body)
            canvas.draw_circle(point, 1.2, core)
        _:
            canvas.draw_circle(point, r, rim)
            canvas.draw_circle(point, r - 1.1, body)
            canvas.draw_circle(point, maxf(1.0, r * 0.32), core)
            if name == "venom" and velocity.length_squared() > 1.0:
                canvas.draw_line(point - velocity.normalized() * (r + 3.0), point - velocity.normalized() * r,
                    Color(body, 0.6), 2.0)


## Boss ground hazards: debris shows a falling shadow with a crosshair,
## spotlights a soft lit disc that sharpens, pyro a flame column base,
## puddles a sloshing pool; everything active flashes like any hazard.
static func draw_hazard(canvas: CanvasItem, entry: Dictionary, time: float, font: Font = null) -> void:
    var center: Vector2 = entry["pos"]
    var radius: float = float(entry.get("radius", 12.0))
    var color: Color = entry.get("color", Hazards.DEFAULT_COLOR)
    var ratio: float = Hazards.telegraph_ratio(entry)
    var active: bool = Hazards.is_active(entry)
    match String(entry.get("kind", "")):
        "boss_debris":
            if active:
                canvas.draw_circle(center, radius, Color(color, 0.8))
                canvas.draw_arc(center, radius, 0.0, TAU, 24, Color.WHITE, 2.0)
                return
            canvas.draw_circle(center, radius * (0.4 + 0.6 * ratio), Color(0, 0, 0, 0.25 + 0.3 * ratio))
            canvas.draw_arc(center, radius, 0.0, TAU, 24, Color(color, 0.9), 1.5)
            canvas.draw_line(center - Vector2(radius * 0.6, 0), center + Vector2(radius * 0.6, 0), Color(color, 0.8), 1.0)
            canvas.draw_line(center - Vector2(0, radius * 0.6), center + Vector2(0, radius * 0.6), Color(color, 0.8), 1.0)
            # The rock falling in from above.
            var drop: Vector2 = center - Vector2(0, (1.0 - ratio) * 40.0)
            canvas.draw_circle(drop, 3.5 + 2.0 * ratio, DARK)
            canvas.draw_circle(drop, 2.5 + 2.0 * ratio, Color(color, 0.95))
        "boss_spotlight":
            if active:
                # Burning: bright but see-through, so bullets and the crawler read inside it.
                canvas.draw_circle(center, radius, Color(1.0, 0.92, 0.6, 0.42))
                canvas.draw_circle(center, radius * 0.55, Color(1.0, 0.98, 0.85, 0.25))
                canvas.draw_arc(center, radius, 0.0, TAU, 28, Color("#ff8a3d"), 2.5)
                return
            canvas.draw_circle(center, radius, Color(color, 0.1 + 0.25 * ratio))
            canvas.draw_arc(center, radius, 0.0, TAU, 28, Color(color, 0.5 + 0.5 * ratio), 1.0 + 1.5 * ratio)
            var tracking: bool = float(entry.get("track", 0.0)) > 0.0
            if not tracking:
                canvas.draw_arc(center, radius * (1.0 - ratio) + 2.0, 0.0, TAU, 20, Color("#ff8a3d"), 1.5)
        "boss_pyro":
            if active:
                var flicker: float = 0.75 + 0.25 * sin(time * 30.0 + center.x)
                canvas.draw_circle(center, radius, Color(1.0, 0.45, 0.1, 0.85))
                canvas.draw_circle(center, radius * 0.6 * flicker, Color(1.0, 0.9, 0.5, 0.95))
                return
            canvas.draw_circle(center, radius * ratio, Color(color, 0.3))
            canvas.draw_arc(center, radius, 0.0, TAU, 18, Color(color, 0.85), 1.5)
            canvas.draw_line(center + Vector2(0, -radius * 0.5), center + Vector2(0, radius * 0.5), Color(color, 0.6), 1.0)
        "boss_puddle":
            # A long-lived pool: a dim, translucent fill so bullets (even the
            # green venom ones, which carry a dark rim) stay readable on it.
            if active:
                canvas.draw_circle(center, radius, Color(color.darkened(0.45), 0.42))
                canvas.draw_arc(center, radius, 0.0, TAU, 32, Color(color, 0.8), 1.5)
                canvas.draw_arc(center, radius * 0.7 + sin(time * 3.0 + center.x) * 2.0, 0.6, 2.2, 10,
                    Color(1, 1, 1, 0.22), 1.0)
                return
            canvas.draw_circle(center, radius * ratio, Color(color, 0.22))
            canvas.draw_arc(center, radius, 0.0, TAU, 32, Color(color, 0.85), 1.5)
            canvas.draw_arc(center, radius * ratio, 0.0, TAU, 24, Color(color, 0.6), 1.0)
        _:
            Hazards.draw_telegraph(canvas, entry, font)


# --- Elites -------------------------------------------------------------------------

## The elite's aura, its icon above the head and its modifier visuals.
static func draw_elite_under(canvas: CanvasItem, foe: Dictionary, size: Vector2, time: float) -> void:
    var tint := Color(String(foe.get("tint", "#ffffff")))
    var point: Vector2 = foe["pos"]
    var pulse: float = Accessibility.steady(0.5 + 0.5 * sin(time * 5.0), 0.6)
    canvas.draw_circle(point, size.x * 0.5 + 3.0, Color(tint, 0.10 + 0.08 * pulse))
    canvas.draw_arc(point, size.x * 0.5 + 2.0, 0.0, TAU, 28, Color(tint, 0.85), 1.5)
    var trail: Array = foe.get("trail", [])
    for i in range(trail.size()):
        canvas.draw_circle(Vector2(trail[i]), size.x * 0.35, Color(tint, 0.12 + 0.08 * float(i)))
    var blink: Dictionary = foe.get("blink_to", {})
    if not blink.is_empty():
        var ratio: float = clampf(1.0 - float(blink["left"]) / maxf(0.01, float(blink["total"])), 0.0, 1.0)
        var at: Vector2 = blink["pos"]
        canvas.draw_circle(at, size.x * 0.5 * ratio, Color(tint, 0.35))
        canvas.draw_arc(at, size.x * 0.5 + 2.0, time * 4.0, time * 4.0 + TAU * 0.75, 18, Color(tint, 0.95), 1.5)
        canvas.draw_line(point, at, Color(tint, 0.25), 1.0)


static func draw_elite_over(canvas: CanvasItem, foe: Dictionary, size: Vector2, links: Array) -> void:
    var tint := Color(String(foe.get("tint", "#ffffff")))
    var point: Vector2 = foe["pos"]
    if not Dictionary(foe.get("guard", {})).is_empty():
        var aim: Vector2 = foe.get("guard_aim", foe.get("aim", Vector2.LEFT))
        var half: float = deg_to_rad(float(foe["guard"].get("arc", 140))) * 0.5
        var r: float = size.x * 0.5 + 4.0
        canvas.draw_arc(point, r, aim.angle() - half, aim.angle() + half, 16, DARK, 5.0)
        canvas.draw_arc(point, r, aim.angle() - half, aim.angle() + half, 16, tint, 3.0)
        canvas.draw_arc(point, r + 1.5, aim.angle() - half, aim.angle() + half, 16, Color(1, 1, 1, 0.6), 1.0)
    if float(foe.get("mirror_tell", 0.0)) > 0.0:
        canvas.draw_arc(point, size.x * 0.5 + 5.0, 0.0, TAU, 20, Color(tint, 0.9), 2.0)
    for other in links:
        canvas.draw_line(point, Vector2(other), Color(tint, 0.35), 1.0)
    draw_icon(canvas, String(foe.get("icon", "")), point + Vector2(0, -size.y * 0.5 - 13.0), tint)


## A small vector glyph per modifier, on a dark disc.
static func draw_icon(canvas: CanvasItem, icon: String, at: Vector2, tint: Color) -> void:
    if icon == "":
        return
    canvas.draw_circle(at, 5.5, DARK)
    canvas.draw_arc(at, 5.5, 0.0, TAU, 16, tint, 1.0)
    match icon:
        "flame":
            canvas.draw_colored_polygon(PackedVector2Array([at + Vector2(0, -4), at + Vector2(3, 1),
                at + Vector2(0, 4), at + Vector2(-3, 1)]), tint)
            canvas.draw_circle(at + Vector2(0, 1.5), 1.3, Color("#fff2b0"))
        "split":
            canvas.draw_circle(at + Vector2(-2, 0), 1.8, tint)
            canvas.draw_circle(at + Vector2(2, 0), 1.8, tint)
            canvas.draw_line(at + Vector2(0, -3.5), at + Vector2(0, 3.5), DARK, 1.0)
        "bolt":
            canvas.draw_polyline(PackedVector2Array([at + Vector2(1.5, -4), at + Vector2(-1.5, 0),
                at + Vector2(1.5, 0), at + Vector2(-1.5, 4)]), tint, 1.5)
        "shield":
            canvas.draw_colored_polygon(PackedVector2Array([at + Vector2(-3, -3), at + Vector2(3, -3),
                at + Vector2(3, 0), at + Vector2(0, 4), at + Vector2(-3, 0)]), tint)
        "fang":
            canvas.draw_colored_polygon(PackedVector2Array([at + Vector2(-3, -3), at + Vector2(-1, -3),
                at + Vector2(-2, 3)]), tint)
            canvas.draw_colored_polygon(PackedVector2Array([at + Vector2(1, -3), at + Vector2(3, -3),
                at + Vector2(2, 3)]), tint)
        "blink":
            canvas.draw_arc(at, 3.0, 0.3, TAU - 0.9, 10, tint, 1.5)
            canvas.draw_circle(at + Vector2(2.5, -2.0), 1.0, tint)
        "mirror":
            canvas.draw_line(at + Vector2(0, -4), at + Vector2(0, 4), tint, 1.0)
            canvas.draw_colored_polygon(PackedVector2Array([at + Vector2(-1, -2), at + Vector2(-4, 0),
                at + Vector2(-1, 2)]), tint)
            canvas.draw_colored_polygon(PackedVector2Array([at + Vector2(1, -2), at + Vector2(4, 0),
                at + Vector2(1, 2)]), tint)
        "banner":
            canvas.draw_line(at + Vector2(-2.5, -4), at + Vector2(-2.5, 4), tint, 1.0)
            canvas.draw_colored_polygon(PackedVector2Array([at + Vector2(-2, -4), at + Vector2(3.5, -2.5),
                at + Vector2(-2, -0.5)]), tint)


## Boss presence: a pulsing roar ring while invulnerable, stars while stunned.
static func draw_boss_state(canvas: CanvasItem, foe: Dictionary, size: Vector2, time: float) -> void:
    var st: Dictionary = foe.get("boss_state", {})
    var point: Vector2 = foe["pos"]
    match String(st.get("mode", "")):
        "roar":
            var t: float = clampf(float(st.get("t", 0.0)) / maxf(0.01, float(st.get("length", 1.0))), 0.0, 1.0)
            for k in range(3):
                var r: float = size.x * 0.5 + fmod(t * 60.0 + float(k) * 20.0, 60.0)
                canvas.draw_arc(point, r, 0.0, TAU, 32, Color(1, 1, 1, 0.5 * (1.0 - r / (size.x * 0.5 + 60.0))), 2.0)
        "stunned":
            for k in range(3):
                var angle: float = time * 4.0 + TAU * float(k) / 3.0
                var at: Vector2 = point + Vector2(cos(angle) * size.x * 0.35, -size.y * 0.5 - 4.0 + sin(angle) * 3.0)
                canvas.draw_circle(at, 2.0, Color("#ffe78b"))
