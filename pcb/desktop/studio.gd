extends RefCounted

# The board and the thumbnail camera use the same finish and lighting rig.
static var plastic := finish(0.0,0.62,0.10)
static var plating := finish(0.78,0.27,0.022)
static var mask := finish(0.04,0.34,0.045)

static func finish(metal: float, roughness: float, grain: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader=preload("res://studio_finish.gdshader")
	mat.set_shader_parameter("metal",metal)
	mat.set_shader_parameter("roughness",roughness)
	mat.set_shader_parameter("grain",grain)
	return mat

static func illuminate(stage: Node3D, camera: Camera3D, shadows := true) -> void:
	var env := Environment.new()
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color=Color("deebff")
	env.ambient_light_energy=0.24
	camera.environment=env
	light(stage,Vector3(-0.7,1,-0.42),Color("fff0d8"),0.83,shadows)
	light(stage,Vector3(0.87,0.42,0.52),Color("bcd9ff"),0.49,false)
	light(stage,Vector3(-0.4,-1,0.6),Color("dee9ff"),0.63,false)

static func light(stage: Node3D, direction: Vector3, color: Color, energy: float, shadows: bool) -> void:
	var lamp := DirectionalLight3D.new()
	stage.add_child(lamp)
	lamp.look_at(-direction,Vector3.UP)
	lamp.light_color=color
	lamp.light_energy=energy
	lamp.shadow_enabled=shadows
	lamp.shadow_bias=0.25
	lamp.shadow_normal_bias=0.55
	lamp.shadow_opacity=0.86
	lamp.directional_shadow_max_distance=600
	lamp.directional_shadow_mode=DirectionalLight3D.SHADOW_ORTHOGONAL
