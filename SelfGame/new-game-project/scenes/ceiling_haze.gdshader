shader_type fog;

uniform float haze_density = 0.58;
uniform float ceiling_radiance = 1.29;

void fog() {
	DENSITY = haze_density * smoothstep(0.0, 0.85, UVW.y);
	ALBEDO = vec3(0.35);
	EMISSION = vec3(ceiling_radiance);
}
