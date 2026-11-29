// Art direction PR: the optional broadcast look over the world (not the HUD):
// faint scanlines on whole canvas pixels, a soft vignette and a chromatic
// fringe that grows toward the screen edge. Compatibility / WebGL 2 safe (one
// screen read). Off in high contrast; static with reduced flash.
shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen : hint_screen_texture, filter_nearest;
uniform float scanline = 0.07;
uniform float vignette = 0.32;
uniform float fringe = 1.2;
uniform float pixel = 2.0;
uniform float roll = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - 0.5;
	float edge = dot(c, c) * 4.0;
	vec2 shift = c * SCREEN_PIXEL_SIZE * fringe * edge * 2.0;
	vec3 color;
	color.r = texture(screen, uv + shift).r;
	color.g = texture(screen, uv).g;
	color.b = texture(screen, uv - shift).b;
	float row = floor(FRAGCOORD.y / max(pixel, 1.0));
	float line = mod(row + floor(roll), 2.0) < 1.0 ? 1.0 - scanline : 1.0;
	float vig = 1.0 - vignette * smoothstep(0.35, 1.25, edge);
	COLOR = vec4(color * line * vig, 1.0);
}
