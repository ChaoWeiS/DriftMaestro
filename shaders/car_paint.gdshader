shader_type canvas_item;
// Repaints the car body: wherever paint_mask is white, the sprite's shading
// (its brightness) is kept but the colour becomes paint_color.

uniform sampler2D paint_mask : filter_linear;
uniform vec4 paint_color : source_color = vec4(1.0, 0.75, 0.1, 1.0);
uniform float paint_luma = 0.76; // typical brightness of the original paint (car.json)

void fragment() {
	vec4 c = COLOR;
	float m = texture(paint_mask, UV).r;
	float l = dot(c.rgb, vec3(0.299, 0.587, 0.114));
	vec3 tinted = clamp(paint_color.rgb * (l / paint_luma), 0.0, 1.0);
	COLOR = vec4(mix(c.rgb, tinted, m), c.a);
}
