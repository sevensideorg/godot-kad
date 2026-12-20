shader_type canvas_item;
render_mode unshaded;

// MultiMesh dimensions in display pixels. Other canvas commands have no
// instance data and keep Godot's normal color and texture sampling.
varying vec2 local_px;
varying flat vec3 box;

void vertex() {
	box = vec3(0.0, 0.0, -1.0);
	if (INSTANCE_CUSTOM.w > 0.0) {
		mat4 m = CANVAS_MATRIX * MODEL_MATRIX;
		vec2 size_px = vec2(length(m[0].xy), length(m[1].xy));
		float width = min(size_px.x, size_px.y);
		vec2 span = size_px + max(0.0, INSTANCE_CUSTOM.y - width);
		box = vec3(span * 0.5, INSTANCE_CUSTOM.x * min(span.x, span.y));
		local_px = VERTEX * (span + 2.0);
		VERTEX = local_px / max(size_px, vec2(0.000001));
	}
}

void fragment() {
	if (box.z >= 0.0) {
		vec2 d = abs(local_px) - box.xy + box.z;
		float distance_px = length(max(d, vec2(0.0))) + min(max(d.x, d.y), 0.0) - box.z;
		COLOR.a *= clamp(0.5 - distance_px, 0.0, 1.0);
	}
}
