shader_type canvas_item;
render_mode unshaded, blend_add;

varying float pulse;
varying float warmth;

void vertex() {
	float phase = INSTANCE_CUSTOM.r * TAU;
	float pace = mix(0.48, 1.05, INSTANCE_CUSTOM.g);
	float t = TIME * pace;
	vec2 drift = vec2(39.0 * sin(t + phase) + 24.0 * sin(t * 0.49 - phase),
			20.0 * cos(t * 0.81 + phase) + 12.0 * sin(t * 1.37 + phase));
	pulse = smoothstep(0.12, 0.95, 0.5 + 0.5 * sin(t * 2.1 + phase));
	warmth = INSTANCE_CUSTOM.b;
	VERTEX = VERTEX * mix(18.0, 34.0, INSTANCE_CUSTOM.a) + drift;
}

void fragment() {
	float radius = length(UV * 2.0 - 1.0);
	float core = 1.0 - smoothstep(0.07, 0.26, radius);
	float halo = exp(-5.0 * radius * radius) * (1.0 - smoothstep(0.75, 1.0, radius));
	vec3 tint = mix(vec3(0.51, 0.94, 0.26), vec3(1.0, 0.73, 0.16), warmth);
	COLOR = vec4(mix(tint, vec3(1.0, 0.96, 0.48), 0.22 * core),
			(core * 0.88 + halo * 0.16) * mix(0.12, 1.0, pulse));
}
