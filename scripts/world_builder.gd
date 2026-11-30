class_name WorldBuilder
extends Node3D
## Builds an area (the meadow, Winter Wonderland, the forest...) from its
## areas/<id>.json file: ground, sky, trees, props and weather.
##
## The look comes from the area's "theme". Anything left out falls back to the
## meadow's look, so a new area only needs to say what's different about it.

const DEFAULT_THEME := {
	"ground": "#5ca84d",
	"ground_variation": 0.12,
	"border": "#2e6b33",
	"sky_top": "#5294f2",
	"sky_horizon": "#c7e6ff",
	"tree_style": "round",
	"trunk": "#73492e",
	"leaves": ["#408c40", "#4d9e47"],
	"snowy_trees": false,
	"pond": "#4d99e6",
	"pond_edge": "#80735a",
	"flower_colors": ["#ffd933", "#ff80b3", "#b399ff", "#ffffff"],
	"flower_style": "flower",
	"underwater": false,
	"weather": "",
	"fog": 0.0,
	"fog_color": "#c7e6ff",
	"sun": 0.9,
	"ambient": "#bfccE6",
}

var area := {}
var theme := {}
## Molehills in this area: [{name, position}]
var molehills: Array[Dictionary] = []

var _materials := {}
var _weather: CPUParticles3D


func build(area_data: Dictionary) -> void:
	area = area_data
	theme = DEFAULT_THEME.duplicate()
	theme.merge(area.get("theme", {}), true)
	_build_sky()
	_build_ground()
	_build_trees()
	_build_props()
	_build_weather()


## Keeps snow (or fireflies) falling around wherever you are.
func follow(point: Vector3) -> void:
	if _weather:
		_weather.global_position = Vector3(point.x, _weather.global_position.y, point.z)


func material(color: Color, glow := false) -> StandardMaterial3D:
	var key := [color, glow]
	if not _materials.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 1.0
		if glow:
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_materials[key] = m
	return _materials[key]


func ground_point(xz: Array) -> Vector3:
	return Vector3(float(xz[0]), 0, float(xz[1]))


# --- Sky, ground, border ------------------------------------------------------

func _build_sky() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = _c("sky_top")
	sky_mat.sky_horizon_color = _c("sky_horizon")
	sky_mat.ground_horizon_color = _c("sky_horizon")
	sky_mat.ground_bottom_color = _c("ground").darkened(0.3)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = _c("ambient")
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	if float(theme.fog) > 0.0:
		env.fog_enabled = true
		env.fog_light_color = _c("fog_color")
		env.fog_density = float(theme.fog)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -30, 0)
	sun.light_energy = float(theme.sun)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 40.0
	add_child(sun)


func _build_ground() -> void:
	var size := float(area.get("size", 40))
	var half := size / 2.0
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for y in 16:
		for x in 16:
			img.set_pixel(x, y, _c("ground").darkened(rng.randf_range(0.0, float(theme.ground_variation))))
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.uv1_scale = Vector3(size, size, 1)
	mat.roughness = 1.0
	var plane := PlaneMesh.new()
	plane.size = Vector2(size, size)
	var ground := MeshInstance3D.new()
	ground.mesh = plane
	ground.material_override = mat
	add_child(ground)
	_collider(Vector3(0, -1, 0), Vector3(size, 2, size))

	# A border all the way around so nobody wanders off the edge of the world.
	for side in [-1.0, 1.0]:
		block(Vector3(0, 0.6, side * (half + 0.5)), Vector3(size + 2, 1.2, 1), _c("border"), true)
		block(Vector3(side * (half + 0.5), 0.6, 0), Vector3(1, 1.2, size), _c("border"), true)


# --- Trees ----------------------------------------------------------------------

func _build_trees() -> void:
	var leaves: Array = theme.leaves
	for i in area.get("trees", []).size():
		var pos := ground_point(area.trees[i])
		var vary := fmod(absf(pos.x * 7.3 + pos.z * 3.1), 1.0)  # same tree every time
		var leaf := Color.html(str(leaves[i % leaves.size()]))
		match str(theme.tree_style):
			"pine":
				_pine(pos, vary, leaf)
			"lollipop":
				_lollipop(pos, vary, leaf)
			"kelp":
				_kelp(pos, vary, leaf)
			"acacia":
				_acacia(pos, vary, leaf)
			_:
				_round_tree(pos, vary, leaf)
	for m: Array in area.get("giant_mushrooms", []):
		_giant_mushroom(ground_point(m), fmod(absf(float(m[0]) * 3.7 + float(m[1])), 1.0))


func _round_tree(pos: Vector3, vary: float, leaf: Color) -> void:
	var tall := 1.6 + vary * 1.2
	block(pos + Vector3(0, tall / 2, 0), Vector3(0.5, tall, 0.5), _c("trunk"), true)
	block(pos + Vector3(0, tall + 0.6, 0), Vector3(2.2, 1.4, 2.2), leaf, false)
	block(pos + Vector3(0, tall + 1.5, 0), Vector3(1.3, 0.6, 1.3), leaf.lightened(0.08), false)


func _pine(pos: Vector3, vary: float, leaf: Color) -> void:
	var snowy := bool(theme.snowy_trees)
	block(pos + Vector3(0, 0.5, 0), Vector3(0.45, 1.0, 0.45), _c("trunk"), true)
	var tiers := 3 + int(vary * 2.0)
	for t in tiers:
		var w := 2.6 - t * (2.0 / tiers)
		var y := 1.0 + t * 0.8
		block(pos + Vector3(0, y + 0.35, 0), Vector3(w, 0.7, w), leaf, false)
		if snowy:
			block(pos + Vector3(0, y + 0.73, 0), Vector3(w * 0.85, 0.08, w * 0.85), Color(0.96, 0.97, 1.0), false)
	block(pos + Vector3(0, 1.0 + tiers * 0.8 + 0.2, 0), Vector3(0.35, 0.4, 0.35), Color(0.96, 0.97, 1.0) if snowy else leaf, false)


## Round treetops on tall thin trunks, like the forest drawing.
func _lollipop(pos: Vector3, vary: float, leaf: Color) -> void:
	var tall := 2.8 + vary * 1.8
	block(pos + Vector3(0, tall / 2, 0), Vector3(0.35, tall, 0.35), _c("trunk"), true)
	var top := pos + Vector3(0, tall + 0.9, 0)
	block(top, Vector3(2.6, 1.6, 2.6), leaf, false)
	block(top, Vector3(1.8, 2.4, 1.8), leaf.lightened(0.06), false)
	block(top, Vector3(3.2, 1.0, 1.8), leaf.darkened(0.05), false)
	block(top, Vector3(1.8, 1.0, 3.2), leaf.darkened(0.05), false)


## Wavy stacks of seaweed swaying up from the sea floor.
func _kelp(pos: Vector3, vary: float, leaf: Color) -> void:
	var tall := 6 + int(vary * 5.0)
	for i in tall:
		var sway := sin(i * 0.9 + vary * 6.0) * 0.18
		var col := leaf if i % 2 == 0 else leaf.lightened(0.08)
		block(pos + Vector3(sway, i * 0.55 + 0.27, sway * 0.5), Vector3(0.35, 0.55, 0.12), col, false)
		if i % 3 == 1:
			block(pos + Vector3(sway + 0.25, i * 0.55 + 0.3, 0), Vector3(0.35, 0.2, 0.1), col.lightened(0.1), false)
	_collider(pos + Vector3(0, 0.5, 0), Vector3(0.3, 1.0, 0.3))


## Savanna trees: a thin trunk with a wide flat top.
func _acacia(pos: Vector3, vary: float, leaf: Color) -> void:
	var tall := 2.4 + vary * 1.2
	block(pos + Vector3(0, tall / 2, 0), Vector3(0.35, tall, 0.35), _c("trunk"), true)
	block(pos + Vector3(0.4, tall + 0.1, 0), Vector3(0.25, 0.6, 0.25), _c("trunk"), false)
	block(pos + Vector3(0, tall + 0.45, 0), Vector3(4.2, 0.35, 3.2), leaf, false)
	block(pos + Vector3(0.3, tall + 0.75, 0.2), Vector3(2.8, 0.3, 2.2), leaf.lightened(0.07), false)


func _giant_mushroom(pos: Vector3, vary: float) -> void:
	var tall := 1.6 + vary * 1.4
	var caps := [Color(0.85, 0.25, 0.22), Color(0.55, 0.35, 0.75), Color(0.9, 0.55, 0.2)]
	var cap: Color = caps[int(vary * 10.0) % caps.size()]
	block(pos + Vector3(0, tall / 2, 0), Vector3(0.5, tall, 0.5), Color(0.94, 0.9, 0.8), true)
	block(pos + Vector3(0, tall + 0.2, 0), Vector3(2.6, 0.5, 2.6), cap, false)
	block(pos + Vector3(0, tall + 0.55, 0), Vector3(1.7, 0.3, 1.7), cap.lightened(0.05), false)
	for spot in [Vector3(0.7, 0, 0.5), Vector3(-0.6, 0, -0.3), Vector3(0.1, 0, -0.8), Vector3(-0.8, 0, 0.7)]:
		block(pos + Vector3(spot.x, tall + 0.47, spot.z), Vector3(0.3, 0.06, 0.3), Color(1, 1, 1), false)


# --- Props ----------------------------------------------------------------------

func _build_props() -> void:
	var pond: Dictionary = area.get("pond", {})
	if not pond.is_empty():
		var p := ground_point(pond["center"])
		var ps: Array = pond["size"]
		block(p + Vector3(0, 0.02, 0), Vector3(float(ps[0]) + 0.6, 0.04, float(ps[1]) + 0.6), _c("pond_edge"), false)
		block(p + Vector3(0, 0.03, 0), Vector3(float(ps[0]), 0.05, float(ps[1])), _c("pond"), false)
		if pond.get("lily_pad", false):
			block(p + Vector3(0, 0.07, 0), Vector3(1.4, 0.04, 1.4), Color(0.3, 0.6, 0.25), false)

	for s: Array in area.get("stumps", []):
		block(ground_point(s) + Vector3(0, 0.3, 0), Vector3(0.9, 0.6, 0.9), Color(0.5, 0.35, 0.2), true)

	for r: Array in area.get("rocks", []):
		var pos := ground_point(r)
		block(pos + Vector3(0, 0.35, 0), Vector3(1.2, 0.7, 1.0), Color(0.55, 0.57, 0.6), true)
		block(pos + Vector3(0.2, 0.75, 0.1), Vector3(0.7, 0.3, 0.6), Color(0.62, 0.64, 0.67), true)

	for l: Array in area.get("logs", []):
		var pos := ground_point(l)
		var turn := float(l[2]) if l.size() > 2 else 0.0
		var log_mesh := _box(Vector3(2.4, 0.5, 0.5), Color(0.45, 0.3, 0.18))
		log_mesh.position = pos + Vector3(0, 0.25, 0)
		log_mesh.rotation_degrees.y = turn
		add_child(log_mesh)
		var body := _collider(pos + Vector3(0, 0.25, 0), Vector3(2.4, 0.5, 0.5))
		body.rotation_degrees.y = turn

	for s: Array in area.get("snowmen", []):
		_snowman(ground_point(s))

	var coral_colors := [Color(1.0, 0.45, 0.55), Color(1.0, 0.6, 0.25), Color(0.65, 0.45, 0.95), Color(0.3, 0.85, 0.8)]
	var coral: Array = area.get("coral", [])
	for i in coral.size():
		_coral(ground_point(coral[i]), coral_colors[i % coral_colors.size()])

	var wreck: Array = area.get("shipwreck", [])
	if wreck.size() >= 2:
		_shipwreck(ground_point(wreck))

	var airship: Dictionary = area.get("airship", {})
	if not airship.is_empty():
		_dock_tower(ground_point(airship["dock"]), float(airship.get("height", 9)))

	for m: Variant in area.get("molehills", []):
		var hill := {"name": "Molehill %d" % (molehills.size() + 1), "position": Vector3.ZERO}
		if m is Dictionary:
			hill["name"] = str(m.get("name", hill["name"]))
			hill["position"] = ground_point(m.get("at", [0, 0]))
		else:
			hill["position"] = ground_point(m)
		molehills.append(hill)
		var pos: Vector3 = hill["position"]
		var dirt := Color(0.42, 0.3, 0.2)
		block(pos + Vector3(0, 0.12, 0), Vector3(1.4, 0.24, 1.4), dirt, true)
		block(pos + Vector3(0, 0.3, 0), Vector3(0.9, 0.16, 0.9), dirt.lightened(0.06), true)
		block(pos + Vector3(0, 0.385, 0), Vector3(0.45, 0.02, 0.45), Color(0.08, 0.05, 0.03), false)

	var stall: Dictionary = area.get("stall", {})
	if not stall.is_empty():
		var pos := ground_point(stall["position"])
		block(pos + Vector3(0, 0.45, 0), Vector3(2.4, 0.9, 0.8), Color(0.7, 0.5, 0.3), true)
		for x in [-1.1, 1.1]:
			block(pos + Vector3(x, 1.1, 0.25), Vector3(0.15, 2.2, 0.15), Color(0.6, 0.42, 0.25), true)
		for i in 6:
			var col := Color(0.85, 0.3, 0.45) if i % 2 == 0 else Color(1, 0.95, 0.9)
			block(pos + Vector3(-1.25 + i * 0.5, 2.25, 0.1), Vector3(0.5, 0.12, 1.4), col, false)

	var size := float(area.get("size", 40))
	var half := size / 2.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var colors: Array = theme.flower_colors
	for i in int(area.get("flowers", 0)):
		var pos := Vector3(rng.randf_range(-half + 1, half - 1), 0, rng.randf_range(-half + 1, half - 1))
		var col := Color.html(str(colors[i % colors.size()]))
		match str(theme.flower_style):
			"shell":
				block(pos + Vector3(0, 0.04, 0), Vector3(0.22, 0.08, 0.16), col, false)
			"grass":
				for g in 3:
					block(pos + Vector3(g * 0.08 - 0.08, 0.25 + g * 0.05, 0), Vector3(0.05, 0.5 + g * 0.1, 0.05), col, false)
			_:
				block(pos + Vector3(0, 0.1, 0), Vector3(0.05, 0.2, 0.05), Color(0.2, 0.5, 0.2), false)
				block(pos + Vector3(0, 0.22, 0), Vector3(0.16, 0.08, 0.16), col, false)


func _coral(pos: Vector3, col: Color) -> void:
	block(pos + Vector3(0, 0.3, 0), Vector3(0.5, 0.6, 0.5), col, true)
	block(pos + Vector3(0.3, 0.7, 0), Vector3(0.2, 0.8, 0.2), col.lightened(0.1), false)
	block(pos + Vector3(-0.25, 0.6, 0.15), Vector3(0.2, 0.6, 0.2), col.darkened(0.1), false)
	block(pos + Vector3(0.05, 0.9, -0.2), Vector3(0.18, 0.7, 0.18), col, false)
	block(pos + Vector3(0.3, 1.15, 0), Vector3(0.3, 0.12, 0.3), col.lightened(0.2), false)


## A sunken ship on its side, half buried in sand.
func _shipwreck(pos: Vector3) -> void:
	var wood := Color(0.4, 0.28, 0.18)
	var hull := Node3D.new()
	hull.position = pos
	hull.rotation_degrees = Vector3(0, 25, 12)
	add_child(hull)
	for part: Array in [
		[Vector3(0, 0.6, 0), Vector3(6.5, 1.2, 2.6), wood],
		[Vector3(0, 1.3, 0), Vector3(5.5, 0.3, 2.2), wood.lightened(0.1)],
		[Vector3(3.6, 0.8, 0), Vector3(1.0, 1.0, 1.6), wood.darkened(0.1)],
		[Vector3(-0.5, 3.0, 0), Vector3(0.3, 3.6, 0.3), wood.darkened(0.15)],
		[Vector3(-0.5, 3.6, 0), Vector3(0.15, 0.15, 2.2), wood.darkened(0.15)],
		[Vector3(-0.2, 3.2, 0.5), Vector3(0.05, 1.4, 1.2), Color(0.85, 0.82, 0.72)],
		[Vector3(-1.8, 0.9, 1.31), Vector3(0.5, 0.5, 0.05), Color(0.1, 0.1, 0.12)],
		[Vector3(0.6, 0.9, 1.31), Vector3(0.5, 0.5, 0.05), Color(0.1, 0.1, 0.12)],
	]:
		var mi := _box(part[1], part[2])
		mi.position = part[0]
		hull.add_child(mi)
	var hull_body := _collider(pos + Vector3(0, 0.6, 0), Vector3(6.0, 1.2, 2.6))
	hull_body.rotation_degrees.y = 25
	# a treasure chest spilled out the side
	block(pos + Vector3(1.5, 0.25, 2.4), Vector3(0.8, 0.5, 0.55), Color(0.55, 0.35, 0.15), true)
	block(pos + Vector3(1.5, 0.53, 2.4), Vector3(0.82, 0.08, 0.57), Color(0.95, 0.78, 0.25), false)


## A wooden tower with a ladder, where the airship ties up.
func _dock_tower(pos: Vector3, height: float) -> void:
	var wood := Color(0.55, 0.38, 0.22)
	for corner in [Vector3(-0.8, 0, -0.8), Vector3(0.8, 0, -0.8), Vector3(-0.8, 0, 0.8), Vector3(0.8, 0, 0.8)]:
		block(pos + corner + Vector3(0, height / 2, 0), Vector3(0.25, height, 0.25), wood, true)
	for y in range(1, int(height), 2):
		block(pos + Vector3(0, y, -0.8), Vector3(1.8, 0.12, 0.12), wood.darkened(0.1), false)
		block(pos + Vector3(0, y, 0.8), Vector3(1.8, 0.12, 0.12), wood.darkened(0.1), false)
	for y in range(1, int(height) * 2):
		block(pos + Vector3(-1.0, y * 0.5, 0), Vector3(0.08, 0.06, 1.0), wood.lightened(0.15), false)  # ladder rungs
	block(pos + Vector3(0, height, 0), Vector3(2.4, 0.2, 2.4), wood.lightened(0.05), true)
	block(pos + Vector3(0, height + 1.4, 0), Vector3(0.1, 2.6, 0.1), wood.darkened(0.2), false)
	block(pos + Vector3(0.45, height + 2.4, 0), Vector3(0.8, 0.5, 0.05), Color(0.9, 0.3, 0.3), false)  # flag


## Things quests can have you fix. Returns a node holding the whole thing, so
## the broken version can be swapped for the fixed one. Add new kinds here.
func structure(kind: String, pos: Vector3, facing: float, fixed: bool) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.rotation_degrees.y = facing
	add_child(root)
	match kind:
		"bridge":
			_bridge(root, fixed)
		"well":
			_well(root, fixed)
		_:
			block(Vector3(0, 0.3, 0), Vector3(1, 0.6, 1), Color(0.6, 0.4, 0.25), true, root)
	return root


## A little wooden footbridge (runs along X), with ramps at both ends.
func _bridge(root: Node3D, fixed: bool) -> void:
	var wood := Color(0.6, 0.42, 0.25)
	var length := 6.0
	var rise := 0.5
	for x in [-length / 2 - 0.4, length / 2 + 0.4]:
		for z in [-0.75, 0.75]:
			block(Vector3(x, 0.5, z), Vector3(0.2, 1.0, 0.2), wood.darkened(0.2), true, root)
	if not fixed:
		# Just the posts, and planks floating around where the bridge should be.
		for p in [[-1.5, -0.3, 20.0], [0.8, 0.4, -35.0]]:
			var plank := _box(Vector3(1.6, 0.08, 0.35), wood)
			plank.position = Vector3(p[0], 0.1, p[1])
			plank.rotation_degrees.y = p[2]
			root.add_child(plank)
		return
	block(Vector3(0, rise, 0), Vector3(length, 0.15, 1.5), wood, true, root)
	for i in 8:
		block(Vector3(-length / 2 + 0.4 + i * (length - 0.8) / 7.0, rise + 0.08, 0), Vector3(0.08, 0.02, 1.5), wood.darkened(0.15), false, root)
	for side in [-1.0, 1.0]:
		block(Vector3(0, rise + 0.45, side * 0.72), Vector3(length, 0.08, 0.08), wood.darkened(0.1), false, root)
		for i in 5:
			block(Vector3(-length / 2 + i * length / 4.0, rise + 0.25, side * 0.72), Vector3(0.08, 0.4, 0.08), wood.darkened(0.1), false, root)
		# Ramp down to the ground at each end.
		var ramp_len := 1.6
		var angle := atan2(rise, ramp_len)
		var ramp := _box(Vector3(ramp_len / cos(angle), 0.15, 1.5), wood.lightened(0.05))
		ramp.position = Vector3(side * (length / 2 + ramp_len / 2), rise / 2, 0)
		ramp.rotation.z = -side * angle
		root.add_child(ramp)
		var ramp_body := _collider(ramp.position, Vector3(ramp_len / cos(angle), 0.15, 1.5), root)
		ramp_body.rotation.z = -side * angle


func _well(root: Node3D, fixed: bool) -> void:
	var stone := Color(0.6, 0.6, 0.62)
	for p in [[0, 0.95], [0, -0.95], [0.95, 0], [-0.95, 0]]:
		var horizontal: bool = p[0] == 0
		block(Vector3(p[0], 0.4, p[1]), Vector3(2.0 if horizontal else 0.3, 0.8, 0.3 if horizontal else 2.0), stone, true, root)
	block(Vector3(0, 0.05, 0), Vector3(1.6, 0.1, 1.6), Color(0.2, 0.35, 0.6), false, root)
	if fixed:
		for x in [-0.95, 0.95]:
			block(Vector3(x, 1.4, 0), Vector3(0.15, 1.3, 0.15), Color(0.5, 0.35, 0.2), false, root)
		block(Vector3(0, 2.15, 0), Vector3(2.4, 0.15, 1.4), Color(0.75, 0.3, 0.25), false, root)
		block(Vector3(0, 1.6, 0), Vector3(1.8, 0.1, 0.1), Color(0.5, 0.35, 0.2), false, root)
		block(Vector3(0, 1.0, 0), Vector3(0.35, 0.35, 0.35), Color(0.55, 0.4, 0.25), false, root)  # bucket


func _snowman(pos: Vector3) -> void:
	var snow := Color(0.97, 0.98, 1.0)
	block(pos + Vector3(0, 0.4, 0), Vector3(0.9, 0.8, 0.9), snow, true)
	block(pos + Vector3(0, 1.05, 0), Vector3(0.7, 0.55, 0.7), snow, false)
	block(pos + Vector3(0, 1.55, 0), Vector3(0.5, 0.45, 0.5), snow, false)
	for x in [-0.1, 0.1]:
		block(pos + Vector3(x, 1.62, -0.26), Vector3(0.06, 0.06, 0.04), Color(0.1, 0.1, 0.1), false)
	block(pos + Vector3(0, 1.53, -0.35), Vector3(0.08, 0.08, 0.22), Color(0.95, 0.5, 0.15), false)  # carrot
	block(pos + Vector3(0, 1.32, 0), Vector3(0.55, 0.1, 0.55), Color(0.8, 0.2, 0.25), false)  # scarf
	block(pos + Vector3(0, 1.84, 0), Vector3(0.45, 0.12, 0.45), Color(0.15, 0.15, 0.18), false)  # hat brim
	block(pos + Vector3(0, 2.0, 0), Vector3(0.3, 0.25, 0.3), Color(0.15, 0.15, 0.18), false)


# --- Weather ----------------------------------------------------------------------

func _build_weather() -> void:
	match str(theme.weather):
		"snow":
			_weather = _particles(500, 7.0, Vector3(16, 0.5, 16), 7.0, Color(1, 1, 1), 0.07)
			_weather.gravity = Vector3(0, -1.2, 0)
			_weather.initial_velocity_max = 0.4
		"bubbles":
			_weather = _particles(160, 6.0, Vector3(14, 0.3, 14), 0.2, Color(0.85, 0.95, 1.0), 0.09)
			_weather.gravity = Vector3(0, 1.2, 0)
			_weather.initial_velocity_max = 0.3
		"fireflies":
			_weather = _particles(70, 5.0, Vector3(14, 1.2, 14), 1.4, Color(1.0, 0.95, 0.45), 0.06)
			_weather.gravity = Vector3.ZERO
			_weather.spread = 180.0
			_weather.initial_velocity_min = 0.1
			_weather.initial_velocity_max = 0.4
	if _weather:
		_weather.preprocess = 6.0  # start mid-snowfall, not with an empty sky
		_weather.emitting = true


func _particles(amount: int, lifetime: float, extents: Vector3, height: float, color: Color, size: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE * size
	p.mesh = mesh
	p.material_override = material(color, true)
	p.amount = amount
	p.lifetime = lifetime
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = extents
	p.position = Vector3(0, height, 0)
	add_child(p)
	return p


# --- Building blocks -----------------------------------------------------------

func block(center: Vector3, size: Vector3, color: Color, solid: bool, parent: Node3D = null) -> void:
	var mi := _box(size, color)
	mi.position = center
	(parent if parent else self).add_child(mi)
	if solid:
		_collider(center, size, parent)


func _box(size: Vector3, color: Color) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material(color)
	return mi


func _collider(center: Vector3, size: Vector3, parent: Node3D = null) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = center
	(parent if parent else self).add_child(body)
	return body


func _c(key: String) -> Color:
	return Color.html(str(theme[key]))
