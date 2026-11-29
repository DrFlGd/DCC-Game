// Art direction PR: the dynamic light map. RoomRenderer renders it at world
// resolution (one fragment per world pixel) into a small SubViewport, then
// the LightLayer multiplies that texture over the room (floor, north wall,
// ground decals) with a CanvasItemMaterial in MUL blend mode, so the cost
// does not grow with the window's scale. Compatibility renderer and WebGL 2
// safe: one quad, a bounded uniform array, no screen reads.
// lights[i] = (x, y, radius, energy) in canvas px; colors[i] = (r, g, b, squash)
// where squash > 1 flattens the pool vertically (3/4 perspective).
shader_type canvas_item;
render_mode unshaded;

uniform vec4 ambient : source_color = vec4(1.0);
uniform int light_count = 0;
uniform vec4 lights[32];
uniform vec4 colors[32];
// Canvas pixels per world pixel (the integer scale); light is computed per
// world pixel so pools stay pixel-art crisp.
uniform float pixel = 1.0;
uniform float steps = 14.0;

varying vec2 canvas_pos;

void vertex() {
	canvas_pos = VERTEX;
}

void fragment() {
	vec2 p = (floor(canvas_pos / pixel) + 0.5) * pixel;
	vec3 light = ambient.rgb;
	for (int i = 0; i < 32; i++) {
		if (i >= light_count) {
			break;
		}
		vec4 l = lights[i];
		vec2 d = p - l.xy;
		d.y *= colors[i].a;
		float x = clamp(dot(d, d) / max(l.z * l.z, 1.0), 0.0, 1.0);
		float f = (1.0 - x) * (1.0 - x);
		light += colors[i].rgb * (l.w * f);
	}
	light = min(light, vec3(1.0));
	// Gentle banding: light pools read as pixel-art rings, not smooth gradients.
	light = floor(light * steps + 0.5) / steps;
	COLOR = vec4(light, 1.0);
}
