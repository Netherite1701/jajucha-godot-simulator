shader_type canvas_item;
render_mode unshaded;

uniform vec2 image_size = vec2(640.0, 400.0);
uniform vec2 focal_length = vec2(310.70, 309.58);
uniform vec2 principal_point = vec2(309.52, 222.31);
uniform vec3 radial = vec3(0.084568, -0.072728, 0.0);
uniform vec2 tangential = vec2(-0.000606, 0.004212);
uniform float exposure_gain = 1.0;
uniform float noise_amount = 0.0;
uniform float noise_seed = 0.0;
uniform float motion_px = 0.0;
// The sensor renders slightly wider than the lens sees, so undistortion has no black rim.
uniform float overscan = 0.9;
uniform float softness_px = 0.6; // the real lens is slightly soft

float hash(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

void fragment() {
	// For each raw sensor pixel, invert Brown-Conrady distortion and sample
	// the ideal pinhole render. The user's OpenCV undistortion then recovers
	// the calibrated image instead of undistorting an already ideal render.
	vec2 distorted = (UV * image_size - principal_point) / focal_length;
	vec2 point = distorted;
	for (int i = 0; i < 8; i++) {
		float r2 = dot(point, point);
		float scale = 1.0 + r2 * (radial.x + r2 * (radial.y + r2 * radial.z));
		vec2 tangent = vec2(
			2.0 * tangential.x * point.x * point.y + tangential.y * (r2 + 2.0 * point.x * point.x),
			tangential.x * (r2 + 2.0 * point.y * point.y) + 2.0 * tangential.y * point.x * point.y);
		point = (distorted - tangent) / scale;
	}
	// Godot's frustum uses square pixels with fy. This sample conversion also
	// preserves the small fx/fy difference in the supplied intrinsic matrix.
	vec2 half_size = image_size * 0.5;
	vec2 source_uv = (point * focal_length.y * overscan + half_size + (principal_point - half_size) * overscan) / image_size;
	if (any(lessThan(source_uv, vec2(0.0))) || any(greaterThan(source_uv, vec2(1.0)))) {
		COLOR = vec4(0.0, 0.0, 0.0, 1.0);
	} else {
		vec2 texel = 1.0 / image_size;
		vec3 color = vec3(0.0);
		for (int i = -2; i <= 2; i++) {
			vec2 p = source_uv + vec2(float(i) * 0.25 * motion_px, 0.0) * texel;
			color += texture(TEXTURE, p + vec2(softness_px, softness_px) * 0.5 * texel).rgb;
			color += texture(TEXTURE, p - vec2(softness_px, softness_px) * 0.5 * texel).rgb;
		}
		color *= 0.1 * exposure_gain;
		if (noise_amount > 0.0) {
			vec3 cell = vec3(floor(UV * image_size), noise_seed);
			vec3 n = vec3(hash(cell), hash(cell + 17.0), hash(cell + 43.0)) - 0.5;
			vec3 n2 = vec3(hash(cell + 71.0), hash(cell + 97.0), hash(cell + 131.0)) - 0.5;
			float grain = (n.x + n2.x) * 1.7;
			color += (vec3(grain) + (n + n2 - vec3(n.x + n2.x)) * 0.9) * 1.6 * noise_amount;
		}
		COLOR = vec4(clamp(color, 0.0, 1.0), 1.0);
	}
}
