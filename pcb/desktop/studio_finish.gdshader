shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform float metal = 0.0;
uniform float roughness = 0.68;
uniform float grain = 0.03;
varying vec3 position_mm;

void vertex() {
	position_mm = VERTEX;
}

void fragment() {
	// Filter the mould texture away below pixel resolution.
	vec3 p = position_mm * 22.0;
	float detail = 1.0 - smoothstep(0.4, 2.0, length(fwidth(p)));
	vec3 cell = fract(floor(p) * vec3(0.1031, 0.1030, 0.0973));
	cell += dot(cell, cell.yzx + 33.33);
	float noise = (fract((cell.x + cell.y) * cell.z) - 0.5) * grain * detail;
	vec3 base = COLOR.rgb * (1.0 + noise);
	ALBEDO = base;
	METALLIC = metal;
	ROUGHNESS = clamp(roughness + noise, 0.12, 1.0);

	// Two broad photographic strip lights reflected by the plating. Use the
	// world-space reflection vector so the highlights follow camera motion.
	vec3 r = mat3(INV_VIEW_MATRIX) * reflect(-VIEW, NORMAL);
	vec3 panel_normal = normalize(vec3(0.45, 0.24, 1.0));
	float strip = abs(dot(r + position_mm / 64.0, panel_normal));
	float panels = 1.0 - smoothstep(0.12, 0.32, strip);
	panels += smoothstep(0.65, 0.84, r.y) * 0.55;
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	EMISSION = base * metal * (0.18 + 0.44 * panels + 0.16 * r.y)
		+ vec3(0.74, 0.85, 1.0) * (0.13 * rim + 0.078 * panels) * (1.0 - roughness);
}
