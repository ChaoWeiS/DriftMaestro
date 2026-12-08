shader_type spatial;
// A 3D car body repainted in the player's colour (the 3D view's car_paint.gdshader).
// paint_uv is white where the model's own texture is body paint (tools/make_model_mask.py);
// there the texture's brightness is kept but the colour becomes paint_color.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D rm_tex : hint_default_white, filter_linear_mipmap;   // glTF: G roughness, B metal
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform sampler2D paint_uv : hint_default_black, filter_linear_mipmap;
uniform vec4 paint_color : source_color = vec4(1.0, 0.75, 0.1, 1.0);
uniform float paint_luma = 0.5;      // typical brightness of the original paint (linear, model.json)
uniform float has_rm = 1.0;
uniform float has_normal = 1.0;

void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb;
	float m = texture(paint_uv, UV).r;
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	// keep the shading of the original paint, but never brighten it past ~1.3x (dark paints blow out)
	vec3 tinted = paint_color.rgb * clamp(l / paint_luma, 0.15, 1.3);
	ALBEDO = mix(c, tinted, m);
	vec4 rm = texture(rm_tex, UV);
	ROUGHNESS = has_rm > 0.5 ? mix(rm.g, 0.28, m * 0.6) : 0.5;   // paint a bit glossier
	METALLIC = has_rm > 0.5 ? rm.b * (1.0 - m) : 0.0;
	if (has_normal > 0.5) {
		NORMAL_MAP = texture(normal_tex, UV).rgb;
	}
}
