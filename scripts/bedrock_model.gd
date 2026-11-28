class_name BedrockModel
extends Node3D
## Builds a blocky model from a Minecraft Bedrock ".geo.json" file, the format
## Blockbench calls "Bedrock Entity" and Minecraft add-ons use for mobs.
##
## A model folder holds `model.geo.json` + `texture.png`. 16 model units = 1 meter.
## Bones named like Minecraft's (head, leftLeg, rightArm, leg0..leg3, tail, ...)
## get simple procedural animation, and hats attach to the "head" bone.

const UNITS := 1.0 / 16.0
const FACES := ["north", "south", "east", "west", "up", "down"]
const NORMALS := {
	"north": Vector3(0, 0, -1), "south": Vector3(0, 0, 1),
	"east": Vector3(1, 0, 0), "west": Vector3(-1, 0, 0),
	"up": Vector3(0, 1, 0), "down": Vector3(0, -1, 0),
}

## Bones by lowercase name.
var bones := {}
## The "head" bone, or null if the model doesn't have one.
var head: Node3D
## Top-centre of the head in head-bone space, and the head's width (meters).
var hat_anchor := Vector3.ZERO
var head_width := 0.5
## Bounding box of the whole model at rest, in model space (meters).
var aabb := AABB()

var rig := Node3D.new()
var _swing: Array[Dictionary] = []
var _wag: Array[Dictionary] = []
var _spin: Array[Node3D] = []
var _hat: Node3D
var _hat_bone: Node3D  ## where hats attach: the head, or failing that the top-front cube's bone
var _cube_boxes: Array[Dictionary] = []  ## {node, box} per cube, bone-local
var _t := randf() * TAU


static func from_folder(dir: String, geometry_id := "") -> BedrockModel:
	var m := BedrockModel.new()
	m.name = dir.get_file().to_pascal_case()
	m.build(dir.path_join("model.geo.json"), dir.path_join("texture.png"), geometry_id)
	return m


func build(geo_path: String, texture_path: String, geometry_id := "") -> bool:
	rig.name = "Rig"
	add_child(rig)
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(geo_path))
	if typeof(data) != TYPE_DICTIONARY:
		push_error("BedrockModel: couldn't read %s" % geo_path)
		return false
	var geo := _pick_geometry(data, geometry_id)
	if geo.is_empty():
		push_error("BedrockModel: no geometry in %s" % geo_path)
		return false

	var texture: Texture2D = null
	if ResourceLoader.exists(texture_path):
		texture = load(texture_path)
	var tex_size := Vector2(float(geo["tw"]), float(geo["th"]))
	if tex_size.x <= 0 or tex_size.y <= 0:
		tex_size = Vector2(texture.get_size()) if texture else Vector2(64, 64)

	var material := StandardMaterial3D.new()
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.5
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.roughness = 1.0
	if texture:
		material.albedo_texture = texture
	else:
		material.albedo_color = Color(1, 0, 1)

	# First pass: one Node3D per bone, positioned at its pivot.
	var pivots := {}
	var parents := {}
	for b: Dictionary in geo["bones"]:
		var bone_name := str(b.get("name", "bone"))
		var key := bone_name.to_lower()
		var node := Node3D.new()
		node.name = bone_name
		node.basis = _rotation(b.get("rotation", [0, 0, 0]))
		var pivot := _point(b.get("pivot", [0, 0, 0]))
		pivots[key] = pivot
		parents[key] = str(b.get("parent", "")).to_lower()
		bones[key] = node
		if b.get("neverRender", false):
			continue
		var cubes: Array = b.get("cubes", [])
		if cubes.is_empty():
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var box := AABB()
		var first := true
		for c: Dictionary in cubes:
			var points := _add_cube(st, c, pivot, bool(b.get("mirror", false)), tex_size)
			if points.is_empty():
				continue
			var cube_box := AABB(points[0], Vector3.ZERO)
			for v: Vector3 in points:
				cube_box = cube_box.expand(v)
			_cube_boxes.append({"node": node, "box": cube_box})
			box = cube_box if first else box.merge(cube_box)
			first = false
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.mesh = st.commit()
		mesh_instance.material_override = material
		node.add_child(mesh_instance)
		node.set_meta("box", box)

	# Second pass: build the hierarchy. Bedrock pivots are absolute, so each
	# bone's local position is its pivot relative to its parent's pivot.
	for key: String in bones:
		var node: Node3D = bones[key]
		var parent_key: String = parents[key]
		if bones.has(parent_key) and parent_key != key:
			bones[parent_key].add_child(node)
			node.position = (pivots[key] - pivots[parent_key]) * UNITS
		else:
			rig.add_child(node)
			node.position = pivots[key] * UNITS
		_classify(node, key)

	# Measure the whole model and the head.
	var measured := false
	for key: String in bones:
		var node: Node3D = bones[key]
		if not node.has_meta("box"):
			continue
		var box: AABB = _to_rig(node) * (node.get_meta("box") as AABB)
		aabb = aabb.merge(box) if measured else box
		measured = true
	head = bones.get("head")
	if head and head.has_meta("box"):
		var hb: AABB = head.get_meta("box")
		_hat_bone = head
		hat_anchor = Vector3(hb.get_center().x, hb.end.y + 0.002, hb.get_center().z)
		head_width = hb.size.x
	else:
		_pick_hat_spot()
	return true


## No head bone with blocks in it (some apps put everything in "body"), so
## hats go on the highest cube, preferring the one furthest forward.
func _pick_hat_spot() -> void:
	var best := {}
	var best_top := -INF
	var best_front := INF
	for entry in _cube_boxes:
		var b: AABB = _to_rig(entry["node"]) * (entry["box"] as AABB)
		var front := b.get_center().z
		if b.end.y > best_top + 0.01 or (absf(b.end.y - best_top) <= 0.01 and front < best_front):
			best = entry
			best_top = b.end.y
			best_front = front
	if best.is_empty():
		return
	var box: AABB = best["box"]
	_hat_bone = best["node"]
	hat_anchor = Vector3(box.get_center().x, box.end.y + 0.002, box.get_center().z)
	head_width = minf(box.size.x, box.size.z)


## Call every frame. `moving` is 0 (standing) .. 1 (full speed).
func animate(delta: float, moving: float) -> void:
	_t += delta * (2.0 + 8.0 * moving)
	for s in _swing:
		var node: Node3D = s["node"]
		var rest: Basis = s["rest"]
		node.basis = rest * Basis(Vector3.RIGHT, sin(_t + float(s["phase"])) * 0.8 * moving)
	for w in _wag:
		var node: Node3D = w["node"]
		var rest: Basis = w["rest"]
		node.basis = rest * Basis(Vector3.UP, sin(_t * 1.7) * 0.35)
	for node in _spin:
		node.rotate_y(delta * 12.0)
	if _hat is BedrockModel:
		(_hat as BedrockModel).animate(delta, 0.0)
	if _swing.is_empty():
		# No legs: scrunch and stretch like an inchworm.
		var s := absf(sin(_t * 0.6)) * moving
		rig.scale = Vector3(1.0, 1.0 + 0.15 * s, 1.0 - 0.12 * s)
		rig.position.y = sin(_t * 0.5) * 0.005
	else:
		rig.position.y = absf(sin(_t)) * 0.03 * moving + sin(_t * 0.5) * 0.005


## Put a hat model on the head (or remove it with null). Hats are built for
## an 8-unit-wide head and scale to fit.
func wear(hat_model: Node3D) -> void:
	if _hat:
		_hat.queue_free()
		_hat = null
	if hat_model == null:
		return
	_hat = hat_model
	_hat.scale = Vector3.ONE * (head_width / 0.5)
	_hat.position = hat_anchor
	(_hat_bone if _hat_bone else rig).add_child(_hat)


func _classify(node: Node3D, key: String) -> void:
	if key.contains("leg") or key.contains("arm") or key.contains("wing"):
		var phase := 0.0
		var digit := _last_digit(key)
		if key.contains("right"):
			phase = PI
		elif not key.contains("left") and digit >= 0:
			phase = 0.0 if digit == 0 or digit == 3 else PI
		if not key.contains("leg"):
			phase += PI  # arms swing opposite to the leg on the same side
		_swing.append({"node": node, "rest": node.basis, "phase": phase})
	elif key.contains("tail"):
		_wag.append({"node": node, "rest": node.basis})
	elif key.contains("propeller") or key.contains("spin"):
		_spin.append(node)


func _last_digit(s: String) -> int:
	for i in range(s.length() - 1, -1, -1):
		if s[i].is_valid_int():
			return s[i].to_int()
	return -1


func _to_rig(node: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n and n != rig:
		t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## Adds a cube's faces to `st`, in bone-local meters. Returns the corners used.
func _add_cube(st: SurfaceTool, c: Dictionary, bone_pivot: Vector3, mirror_default: bool, tex_size: Vector2) -> Array[Vector3]:
	var o: Array = c.get("origin", [0, 0, 0])
	var s: Array = c.get("size", [0, 0, 0])
	var grow := float(c.get("inflate", 0.0))
	# Bedrock mirrors the X axis.
	var lo := Vector3(-(float(o[0]) + float(s[0])), float(o[1]), float(o[2])) - Vector3.ONE * grow
	var hi := Vector3(-float(o[0]), float(o[1]) + float(s[1]), float(o[2]) + float(s[2])) + Vector3.ONE * grow
	var rotated := c.has("rotation")
	var basis := _rotation(c.get("rotation", [0, 0, 0]))
	var pivot := _point(c.get("pivot", [0, 0, 0]))
	var rects := _face_rects(c, s, bool(c.get("mirror", mirror_default)))
	var points: Array[Vector3] = []
	for face: String in FACES:
		if not rects.has(face):
			continue
		var corners := _corners(face, lo, hi)
		var normal: Vector3 = NORMALS[face]
		if rotated:
			normal = basis * normal
			for i in 4:
				corners[i] = pivot + basis * (corners[i] - pivot)
		var uvs := _corner_uvs(face, rects[face])
		for i: int in [0, 1, 2, 0, 2, 3]:
			var p: Vector3 = (corners[i] - bone_pivot) * UNITS
			st.set_normal(normal)
			st.set_uv(uvs[i] / tex_size)
			st.add_vertex(p)
			points.append(p)
	return points


## Texture rectangles [u0, v0, u1, v1] per face, Blockbench-style.
func _face_rects(c: Dictionary, s: Array, mirror: bool) -> Dictionary:
	var uv: Variant = c.get("uv", [0, 0])
	var rects := {}
	if uv is Dictionary:  # per-face UV
		for face: String in uv:
			var f: Dictionary = uv[face]
			var p: Array = f.get("uv", [0, 0])
			var size: Array = f.get("uv_size", [0, 0])
			rects[face] = [float(p[0]), float(p[1]), float(p[0]) + float(size[0]), float(p[1]) + float(size[1])]
		return rects
	# Box UV, the classic Minecraft layout.
	var u := float(uv[0])
	var v := float(uv[1])
	var w := float(s[0])
	var h := float(s[1])
	var d := float(s[2])
	rects = {
		"east": [u, v + d, u + d, v + d + h],
		"north": [u + d, v + d, u + d + w, v + d + h],
		"west": [u + d + w, v + d, u + 2 * d + w, v + d + h],
		"south": [u + 2 * d + w, v + d, u + 2 * d + 2 * w, v + d + h],
		"up": [u + d + w, v + d, u + d, v],
		"down": [u + d + 2 * w, v, u + d + w, v + d],
	}
	if mirror:
		var east: Array = rects["east"]
		rects["east"] = rects["west"]
		rects["west"] = east
		for face: String in rects:
			var r: Array = rects[face]
			rects[face] = [r[2], r[1], r[0], r[3]]
	return rects


## Corners in order top-left, top-right, bottom-right, bottom-left, as seen
## from outside the face (that's how the texture appears on it).
func _corners(face: String, a: Vector3, b: Vector3) -> Array[Vector3]:
	match face:
		"north":
			return [Vector3(b.x, b.y, a.z), Vector3(a.x, b.y, a.z), Vector3(a.x, a.y, a.z), Vector3(b.x, a.y, a.z)]
		"south":
			return [Vector3(a.x, b.y, b.z), Vector3(b.x, b.y, b.z), Vector3(b.x, a.y, b.z), Vector3(a.x, a.y, b.z)]
		"east":
			return [Vector3(b.x, b.y, b.z), Vector3(b.x, b.y, a.z), Vector3(b.x, a.y, a.z), Vector3(b.x, a.y, b.z)]
		"west":
			return [Vector3(a.x, b.y, a.z), Vector3(a.x, b.y, b.z), Vector3(a.x, a.y, b.z), Vector3(a.x, a.y, a.z)]
		"up":
			return [Vector3(b.x, b.y, b.z), Vector3(a.x, b.y, b.z), Vector3(a.x, b.y, a.z), Vector3(b.x, b.y, a.z)]
		_:
			return [Vector3(b.x, a.y, a.z), Vector3(a.x, a.y, a.z), Vector3(a.x, a.y, b.z), Vector3(b.x, a.y, b.z)]


func _corner_uvs(face: String, r: Array) -> Array[Vector2]:
	var u0 := float(r[0])
	var v0 := float(r[1])
	var u1 := float(r[2])
	var v1 := float(r[3])
	match face:
		"up":
			return [Vector2(u1, v1), Vector2(u0, v1), Vector2(u0, v0), Vector2(u1, v0)]
		"down":
			return [Vector2(u1, v0), Vector2(u0, v0), Vector2(u0, v1), Vector2(u1, v1)]
		_:
			return [Vector2(u0, v0), Vector2(u1, v0), Vector2(u1, v1), Vector2(u0, v1)]


## Bedrock point (units, mirrored X) -> Godot model units.
func _point(a: Array) -> Vector3:
	return Vector3(-float(a[0]), float(a[1]), float(a[2]))


## Bedrock rotation (degrees) -> Basis, matching Blockbench.
func _rotation(r: Array) -> Basis:
	var e := Vector3(-float(r[0]), -float(r[1]), float(r[2])) * (PI / 180.0)
	return Basis.from_euler(e, EULER_ORDER_ZYX)


## Accepts both the modern ("minecraft:geometry") and the old 1.8 format.
func _pick_geometry(data: Dictionary, wanted: String) -> Dictionary:
	var found: Array[Dictionary] = []
	for g: Dictionary in data.get("minecraft:geometry", []):
		var desc: Dictionary = g.get("description", {})
		found.append({"id": str(desc.get("identifier", "")), "tw": desc.get("texture_width", 0),
			"th": desc.get("texture_height", 0), "bones": g.get("bones", [])})
	for key: String in data:
		if key.begins_with("geometry."):
			var g: Dictionary = data[key]
			found.append({"id": key.get_slice(":", 0), "tw": g.get("texturewidth", 0),
				"th": g.get("textureheight", 0), "bones": g.get("bones", [])})
	for g in found:
		if g["id"] == wanted:
			return g
	return found[0] if not found.is_empty() else {}
