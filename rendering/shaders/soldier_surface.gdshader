shader_type spatial;
render_mode cull_back, depth_draw_opaque;

uniform vec4 albedo_color : source_color = vec4(0.30, 0.34, 0.38, 1.0);
uniform vec4 dirt_color : source_color = vec4(0.17, 0.15, 0.12, 1.0);
uniform float roughness_val : hint_range(0.0, 1.0) = 0.88;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.0;
uniform float fabric_strength : hint_range(0.0, 1.0) = 0.45;
uniform float dirt_height : hint_range(0.0, 2.0) = 0.85;
uniform float dirt_amount : hint_range(0.0, 1.0) = 0.38;
uniform float rim_strength : hint_range(0.0, 1.5) = 0.28;
uniform vec4 rim_color : source_color = vec4(0.68, 0.74, 0.80, 1.0);
uniform vec4 flash_color : source_color = vec4(0.96, 0.28, 0.16, 1.0);

instance uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
instance uniform float base_y = 0.0;

varying vec3 v_local_pos;
varying vec3 v_local_nrm;
varying vec3 v_world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float vnoise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Ripstop cross-hatch weave evaluated in 2D space.
float ripstop_pattern(vec2 p) {
	vec2 s = p * 85.0;
	float warp = abs(sin(s.x * 3.14159));
	float weft = abs(sin(s.y * 3.14159));
	float grid_x = smoothstep(0.86, 1.0, cos(s.x * 0.523598)); // reinforced ripstop thread every 6th strand
	float grid_y = smoothstep(0.86, 1.0, cos(s.y * 0.523598));
	return (warp * 0.35 + weft * 0.35) + max(grid_x, grid_y) * 0.30;
}

float tri_ripstop(vec3 p, vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	w /= max(w.x + w.y + w.z, 0.0001);
	return ripstop_pattern(p.zy) * w.x + ripstop_pattern(p.xz) * w.y + ripstop_pattern(p.xy) * w.z;
}

void vertex() {
	v_local_pos = VERTEX;
	v_local_nrm = NORMAL;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 nw_local = normalize(v_local_nrm);
	float weave = tri_ripstop(v_local_pos, nw_local);

	// Micro-normal perturbation from ripstop fabric weave.
	if (fabric_strength > 0.01) {
		float eps = 0.0035;
		float wx = tri_ripstop(v_local_pos + vec3(eps, 0.0, 0.0), nw_local);
		float wy = tri_ripstop(v_local_pos + vec3(0.0, eps, 0.0), nw_local);
		float wz = tri_ripstop(v_local_pos + vec3(0.0, 0.0, eps), nw_local);
		vec3 grad_local = vec3(wx - weave, wy - weave, wz - weave) / eps;
		vec3 grad_world = (MODEL_MATRIX * vec4(grad_local, 0.0)).xyz;
		vec3 n_world = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
		grad_world -= n_world * dot(grad_world, n_world);
		vec3 perturbed = normalize(n_world - grad_world * (fabric_strength * 0.0045));
		NORMAL = normalize((VIEW_MATRIX * vec4(perturbed, 0.0)).xyz);
	}

	// Bottom-up dust/dirt wear relative to soldier floor height.
	float h = max(v_world_pos.y - base_y, 0.0);
	float dirt_noise = vnoise2(v_world_pos.xz * 7.5 + v_world_pos.xy * 3.0);
	float dirt_mask = smoothstep(dirt_height, 0.04, h + (dirt_noise - 0.5) * 0.35) * dirt_amount;

	vec3 col = albedo_color.rgb * mix(1.0, 0.88 + weave * 0.24, fabric_strength);
	col = mix(col, dirt_color.rgb, clamp(dirt_mask, 0.0, 0.85));

	// Subtle rim fresnel for silhouette clarity against dusk fog and dark rooms.
	float ndotv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, 3.2);

	// Per-instance hit flash override on impact.
	col = mix(col, flash_color.rgb, hit_flash * 0.52);

	ALBEDO = col;
	ROUGHNESS = clamp(mix(roughness_val, 0.96, dirt_mask) + (0.5 - weave) * 0.06 * fabric_strength, 0.08, 1.0);
	METALLIC = metallic_val * (1.0 - dirt_mask * 0.7);
	EMISSION = rim_color.rgb * (fresnel * rim_strength) + flash_color.rgb * (hit_flash * (0.75 + 0.65 * fresnel));
}
