shader_type spatial;
render_mode cull_back, depth_draw_opaque;

uniform int mode : hint_range(0, 4) = 0; // 0=concrete, 1=brick, 2=corrugated_metal, 3=wood, 4=ground_cinder
uniform vec4 albedo_tint : source_color = vec4(0.46, 0.45, 0.42, 1.0);
uniform vec4 accent_tint : source_color = vec4(0.24, 0.22, 0.20, 1.0);
uniform float scale = 1.0;
uniform float roughness_base : hint_range(0.0, 1.0) = 0.90;
uniform float metallic_base : hint_range(0.0, 1.0) = 0.0;
uniform float damp_amount : hint_range(0.0, 1.0) = 0.28;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.44;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.65;
uniform float detail_strength : hint_range(0.0, 1.0) = 0.55;

varying vec3 v_world_pos;
varying vec3 v_world_nrm;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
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

float fbm2(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * vnoise2(p);
		p = rot * p * 2.07 + vec2(13.1, 7.7);
		a *= 0.5;
	}
	return v;
}

vec3 tri_weights(vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	return w / max(w.x + w.y + w.z, 0.0001);
}

float tri_fbm(vec3 p, vec3 w, float freq) {
	float x = fbm2(p.zy * freq);
	float y = fbm2(p.xz * freq);
	float z = fbm2(p.xy * freq);
	return x * w.x + y * w.y + z * w.z;
}

// Procedural brick pattern on 2D coordinates (u horizontal, v vertical).
// Returns vec2(mortar_mask [0=mortar, 1=brick], brick_id_rand).
vec2 brick_uv(vec2 uv) {
	vec2 st = uv * vec2(3.6, 8.5);
	float row = floor(st.y);
	st.x += mod(row, 2.0) * 0.5;
	vec2 cell = floor(st);
	vec2 f = fract(st);
	float mx = smoothstep(0.0, 0.06, f.x) * smoothstep(1.0, 0.94, f.x);
	float my = smoothstep(0.0, 0.11, f.y) * smoothstep(1.0, 0.89, f.y);
	float edge_jitter = (vnoise2(uv * 24.0) - 0.5) * 0.12;
	float mask = clamp(mx * my + edge_jitter * 0.25, 0.0, 1.0);
	return vec2(mask, hash21(cell));
}

// Returns vec4(height, albedo_variation, damp_or_rust, metal_mod)
vec4 eval_surface(vec3 wp, vec3 w, vec3 wn) {
	vec3 p = wp * scale;
	float macro = tri_fbm(p, w, 0.42);
	float micro = tri_fbm(p + vec3(5.2, 1.7, 3.9), w, 3.8);
	float grain = vnoise2(p.xz * 22.0) * w.y + vnoise2(p.xy * 22.0) * w.z + vnoise2(p.zy * 22.0) * w.x;

	float height = (macro - 0.5) * 0.35 + (micro - 0.5) * 0.45 + (grain - 0.5) * 0.20;
	float var_mix = macro * 0.55 + micro * 0.45;
	float extra = 0.0;
	float metal_mod = 0.0;

	if (mode == 0) {
		// Concrete: formwork seams, aggregate pitting, vertical weather streaks.
		float seam_x = 1.0 - smoothstep(0.0, 0.035, abs(fract(p.y * 0.75) - 0.5));
		float seam_h = 1.0 - smoothstep(0.0, 0.025, abs(fract((p.x + p.z) * 0.35) - 0.5));
		float seams = max(seam_x * (1.0 - w.y), seam_h * 0.5);
		float streak = fbm2(vec2((p.x + p.z) * 1.9, p.y * 0.32));
		height = height * 0.7 - seams * 0.45 + (grain - 0.5) * 0.25;
		var_mix = clamp(var_mix * 0.75 + streak * 0.35 - seams * 0.35, 0.0, 1.0);
	} else if (mode == 1) {
		// Brick: staggered masonry courses on walls, running pavers on flat faces.
		vec2 bx = brick_uv(vec2(p.z, p.y));
		vec2 bz = brick_uv(vec2(p.x, p.y));
		vec2 by = brick_uv(vec2(p.x, p.z));
		vec2 b = bx * w.x + by * w.y + bz * w.z;
		height = (b.x - 0.5) * 0.85 + (micro - 0.5) * 0.3;
		var_mix = b.x * (0.55 + 0.45 * b.y) * (0.75 + 0.3 * macro);
		extra = 1.0 - b.x; // mortar mask
	} else if (mode == 2) {
		// Corrugated metal: rib wave + brushed metal + rust blotches.
		float rib_x = sin(p.z * 26.0);
		float rib_z = sin(p.x * 26.0);
		float rib_y = sin(p.x * 22.0);
		float rib = (rib_x * w.x + rib_y * w.y + rib_z * w.z) * 0.5 + 0.5;
		float rust_mask = smoothstep(0.46, 0.72, macro * 0.7 + micro * 0.35);
		height = (rib - 0.5) * 0.75 + rust_mask * (micro - 0.5) * 0.4;
		var_mix = clamp(rib * 0.35 + (1.0 - rust_mask) * 0.65, 0.0, 1.0);
		extra = rust_mask;
		metal_mod = 1.0 - rust_mask * 0.85;
	} else if (mode == 3) {
		// Wood: elongated planks with grain rings & plank gaps.
		vec2 wx = vec2(p.z * 0.65, p.y * 5.0);
		vec2 wy = vec2(p.x * 0.65, p.z * 5.0);
		vec2 wz = vec2(p.x * 0.65, p.y * 5.0);
		vec2 wuv = wx * w.x + wy * w.y + wz * w.z;
		float plank_id = hash21(vec2(floor(wuv.y), floor(wuv.x * 0.25)));
		float gap = smoothstep(0.0, 0.06, fract(wuv.y)) * smoothstep(1.0, 0.94, fract(wuv.y));
		float fiber = sin(wuv.y * 14.0 + fbm2(wuv * vec2(1.4, 3.2)) * 8.0) * 0.5 + 0.5;
		height = (fiber - 0.5) * 0.25 + (gap - 1.0) * 0.65 + (grain - 0.5) * 0.15;
		var_mix = clamp(gap * (0.45 + 0.35 * fiber + 0.25 * plank_id), 0.0, 1.0);
		extra = 1.0 - gap;
	} else {
		// Ground cinder: coarse ash, crushed stone & tire/boot tracks.
		float grit = vnoise2(p.xz * 18.0);
		float stones = smoothstep(0.66, 0.86, vnoise2(p.xz * 7.5));
		float puddle_noise = fbm2(p.xz * 0.28 + vec2(2.4, -1.3));
		height = (grit - 0.5) * 0.55 + stones * 0.45 + (macro - 0.5) * 0.3;
		var_mix = clamp(macro * 0.6 + stones * 0.3 + grit * 0.15, 0.0, 1.0);
		extra = smoothstep(0.54, 0.72, puddle_noise); // damp ash patches
	}

	return vec4(height, var_mix, extra, metal_mod);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 nw = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 w = tri_weights(nw);
	vec4 surf = eval_surface(v_world_pos, w, nw);

	// Central world-space height gradient projected onto tangent plane for micro-normal.
	float eps = 0.025;
	float h0 = surf.x;
	float hx = eval_surface(v_world_pos + vec3(eps, 0.0, 0.0), w, nw).x;
	float hy = eval_surface(v_world_pos + vec3(0.0, eps, 0.0), w, nw).x;
	float hz = eval_surface(v_world_pos + vec3(0.0, 0.0, eps), w, nw).x;
	vec3 grad = vec3(hx - h0, hy - h0, hz - h0) / eps;
	grad -= nw * dot(grad, nw);
	vec3 perturbed_world = normalize(nw - grad * (normal_strength * 0.06));
	NORMAL = normalize((VIEW_MATRIX * vec4(perturbed_world, 0.0)).xyz);

	// Albedo blending between accent and main tint with macro/micro FBM variation.
	float tone = mix(0.5, surf.y, detail_strength);
	vec3 base_col = mix(accent_tint.rgb, albedo_tint.rgb, clamp(tone, 0.0, 1.0));
	if (mode == 1) {
		// Mortar slightly paler & desaturated gray-brown.
		base_col = mix(base_col, vec3(0.35, 0.33, 0.30), surf.z * 0.72);
	} else if (mode == 2) {
		// Rust patina tint.
		base_col = mix(base_col, vec3(0.32, 0.16, 0.10), surf.z * 0.78);
	}

	// Dampness patches (concentrated near ground and low-frequency FBM pockets).
	float damp_fbm = tri_fbm(v_world_pos * 0.32 + vec3(9.1, 0.0, 4.7), w, 1.0);
	float low_y = 1.0 - smoothstep(0.0, 1.25, max(v_world_pos.y, 0.0));
	float damp = smoothstep(0.50, 0.74, damp_fbm + low_y * 0.25) * damp_amount;
	if (mode == 4) {
		damp = clamp(damp + surf.z * damp_amount * 0.9, 0.0, 1.0);
	}

	// Ground-contact AO darkening on vertical/sloped walls meeting y=0 (leaves flat ground intact).
	float vertical_mask = 1.0 - smoothstep(0.55, 0.92, nw.y);
	float ground_prox = smoothstep(0.0, 0.65, max(v_world_pos.y, 0.0));
	float contact_ao = mix(1.0 - ao_strength, 1.0, ground_prox);
	float ao = mix(1.0, contact_ao, vertical_mask);
	ao *= mix(1.0 - ao_strength * 0.35, 1.0, clamp(surf.x + 0.5, 0.0, 1.0));

	base_col *= mix(1.0, 0.72, damp);
	base_col *= ao;

	float rough = roughness_base + (0.5 - surf.y) * 0.14 * detail_strength;
	if (mode == 2) {
		rough = mix(rough + 0.22, roughness_base * 0.85, surf.w);
	}
	rough = mix(rough, max(0.24, rough * 0.45), damp);

	float metal = metallic_base;
	if (mode == 2) {
		metal = metallic_base * surf.w;
	}

	ALBEDO = base_col;
	ROUGHNESS = clamp(rough, 0.08, 1.0);
	METALLIC = clamp(metal, 0.0, 1.0);
	AO = ao;
	AO_LIGHT_AFFECT = 0.45;
}
