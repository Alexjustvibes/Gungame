shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled;

uniform vec4 core_color : source_color = vec4(1.0, 0.88, 0.52, 1.0);
uniform vec4 trail_color : source_color = vec4(1.0, 0.44, 0.12, 1.0);
uniform float hdr_intensity : hint_range(0.5, 16.0) = 4.5;

instance uniform float fade : hint_range(0.0, 1.0) = 1.0;

void fragment() {
	// UV.x: 0..1 across ribbon width, UV.y: 0=tail -> 1=bullet tip.
	float edge = clamp(1.0 - abs(UV.x * 2.0 - 1.0), 0.0, 1.0);
	float edge_soft = pow(edge, 1.75);

	float tail_fade = smoothstep(0.0, 0.55, UV.y);
	float tip_fade = smoothstep(1.0, 0.86, UV.y);
	float length_mask = tail_fade * tip_fade;

	float hot_core = smoothstep(0.45, 0.95, UV.y) * pow(edge, 2.4);
	vec3 col = mix(trail_color.rgb, core_color.rgb, clamp(UV.y * 1.15, 0.0, 1.0));
	col += vec3(1.0, 0.96, 0.86) * (hot_core * 0.75);

	float alpha = clamp(length_mask * edge_soft * fade, 0.0, 1.0);
	ALBEDO = col * (hdr_intensity * alpha);
	ALPHA = alpha;
}
