shader_type canvas_item;
// The car body: repainted in the player's colour, then lit by a fixed sun.
//
// Paint: wherever paint_mask is white, the sprite's brightness is kept but the colour becomes
// paint_color. Light: normal_map says which way each bit of the body faces (x = forward,
// y = the car's left, z = up; see tools/render_sprites.py), sun_local is the sun's direction
// in the car's own frame (game turns it every frame as the car turns, and tilts it for body
// roll and pitch), so highlights stay put while the car rotates underneath them.

uniform sampler2D paint_mask : filter_linear;
uniform sampler2D normal_map : filter_linear;
uniform vec4 paint_color : source_color = vec4(1.0, 0.75, 0.1, 1.0);
uniform float paint_luma = 0.76;        // typical brightness of the original paint (car.json)
uniform vec3 sun_local = vec3(0.0, 0.0, 1.0);
uniform float use_normals = 1.0;        // 0 for a body without a normal map

void fragment() {
	vec4 c = COLOR;
	float m = texture(paint_mask, UV).r;
	float l = dot(c.rgb, vec3(0.299, 0.587, 0.114));
	vec3 tinted = clamp(paint_color.rgb * (l / paint_luma), 0.0, 1.0);
	vec3 base = mix(c.rgb, tinted, m);
	if (use_normals > 0.5) {
		vec3 nc = texture(normal_map, UV).rgb * 2.0 - 1.0;
		// image up is the car's left; the sprite's local y points to the car's right
		vec3 n = normalize(vec3(nc.x, -nc.y, nc.z));
		vec3 L = normalize(sun_local);
		float lambert = max(dot(n, L), 0.0);
		// a part facing straight up comes out about as it was rendered (lit from above)
		float shade = mix(0.5, 1.32, lambert) / mix(0.5, 1.32, max(L.z, 0.0));
		vec3 h = normalize(L + vec3(0.0, 0.0, 1.0));
		float spec = pow(max(dot(n, h), 0.0), 48.0) * mix(0.18, 0.6, m);
		base = base * shade + vec3(spec);
	}
	COLOR = vec4(clamp(base, 0.0, 1.0), c.a);
}
