shader_type canvas_item;
render_mode unshaded;

uniform float activity : hint_range(0.0, 1.0) = 0.0;

float ring(vec2 p, float radius, float width) {
	return 1.0 - smoothstep(width * 0.25, width, abs(length(p) - radius));
}

void fragment() {
	vec2 p = (UV - vec2(0.5, 0.46)) * vec2(1.34, 1.0);
	float t = TIME * (0.32 + activity * 0.12);
	float halo = exp(-7.0 * dot(p, p));
	vec3 color = mix(vec3(0.049, 0.076, 0.067), vec3(0.099, 0.202, 0.161), halo);
	vec2 grid = abs(fract((UV + vec2(0.001)) * vec2(27.0, 22.0)) - 0.5);
	float point = 1.0 - smoothstep(0.014, 0.064, length(grid));
	color += vec3(0.29, 0.44, 0.35) * point * (0.16 + 0.13 * halo);

	float orbit = ring(p, 0.296, 0.003) + 0.7 * ring(p, 0.355, 0.0025);
	float angle = atan(p.y, p.x);
	orbit += ring(p, 0.414, 0.0025) * (0.6 + 0.4 * cos(15.0 * angle));
	color += orbit * vec3(0.095, 0.153, 0.099);
	float orbit_light = ring(p, 0.355, 0.004) * pow(max(0.0, cos(angle - t)), 14.0);
	color += orbit_light * vec3(0.43, 0.62, 0.27) * (0.58 + 0.42 * activity);
	vec2 dot_pos = 0.355 * vec2(cos(t), sin(t));
	color += vec3(0.67, 0.81, 0.32) * exp(-3900.0 * dot(p - dot_pos, p - dot_pos));
	COLOR = vec4(color, 1.0);
}
