shader_type spatial;
render_mode unshaded;
// Glossy floor. Each sensor camera has its own planar-mirror image of the room
// (see main.gd _build_reflections) and is told apart by the cull-mask bit it owns.
// Colours here are sRGB values as sampled from the real frames.

uniform sampler2D albedo_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool use_texture = false;
uniform bool panel_art = false; // recolour the manual's panel print to how it photographs
uniform vec2 uv_scale = vec2(1.0);
uniform vec3 tint : source_color = vec3(1.0);
uniform float light = 1.0; // room light level; the mirror image already carries it
uniform float sensor_scale = 1.0; // scene brightness before the car camera's own exposure gain
uniform float reflect_near = 0.04;
uniform float reflect_graze = 0.62;
uniform float reflect_blur_px = 1.6;

uniform sampler2D mirror_left : source_color, filter_linear, repeat_disable;
uniform sampler2D mirror_center : source_color, filter_linear, repeat_disable;
uniform sampler2D mirror_right : source_color, filter_linear, repeat_disable;

vec3 to_linear(vec3 c) {
	return mix(pow((c + vec3(0.055)) / 1.055, vec3(2.4)), c / 12.92, vec3(lessThan(c, vec3(0.04045))));
}

vec3 photographed(vec3 c) {
	float red = smoothstep(0.08, 0.2, c.r - c.g);
	float green = smoothstep(0.04, 0.11, c.g - c.r) * smoothstep(0.02, 0.08, c.g - c.b);
	float bright = smoothstep(0.12, 0.55, dot(c, vec3(0.3, 0.59, 0.11)));
	vec3 grey = mix(vec3(0.355, 0.378, 0.42), vec3(0.93, 0.94, 0.97), bright);
	vec3 result = mix(grey, vec3(0.55, 0.30, 0.30), red * (1.0 - smoothstep(0.35, 0.55, c.g)));
	return mix(result, vec3(0.41, 0.53, 0.43), green);
}

void fragment() {
	vec3 base = tint;
	if (use_texture) {
		vec3 texel = texture(albedo_tex, UV * uv_scale).rgb;
		base = panel_art ? photographed(texel) : texel;
		if (!OUTPUT_IS_SRGB) {
			base = to_linear(base);
		}
	}
	base *= light;
	uint mask = CAMERA_VISIBLE_LAYERS;
	vec3 color = base;
	if ((mask & 7168u) != 0u) {
		base *= sensor_scale;
		float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
		float amount = reflect_near + reflect_graze * pow(1.0 - facing, 5.0);
		vec2 uv = vec2(SCREEN_UV.x, 1.0 - SCREEN_UV.y);
		// Glossy, not mirror-sharp: highlights smear mostly vertically.
		vec2 px = vec2(reflect_blur_px) / vec2(320.0, 200.0);
		vec3 sum = vec3(0.0);
		float total = 0.0;
		for (int ix = -1; ix <= 1; ix++) {
			for (int iy = -3; iy <= 3; iy++) {
				float w = exp(-float(ix * ix) * 0.7 - float(iy * iy) * 0.18);
				vec2 p = uv + px * vec2(float(ix), float(iy) * 1.3);
				vec3 s;
				if ((mask & 1024u) != 0u) {
					s = textureLod(mirror_left, p, 0.0).rgb;
				} else if ((mask & 2048u) != 0u) {
					s = textureLod(mirror_center, p, 0.0).rgb;
				} else {
					s = textureLod(mirror_right, p, 0.0).rgb;
				}
				sum += s * w;
				total += w;
			}
		}
		color = mix(base, sum / total, amount);
	}
	ALBEDO = color;
}
