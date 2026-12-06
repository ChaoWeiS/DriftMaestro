extends Node3D
## Drift test ground: lays out cones (a donut circle and a slalom) and shows
## a simple HUD so the car's feel can be tuned before phones are wired up.

@onready var car: DriftCar = $Car
@onready var hud: Label = $HUD/Info

var _best := 0.0


func _ready() -> void:
	_build_cones()


func _process(_dt: float) -> void:
	_best = maxf(_best, car.drift_score)
	hud.text = "%d km/h   slip %+.0f°   %s\nDrift score %d   (best %d)\n\nW/↑ throttle   S/↓ brake·reverse   A D/← → steer   Space handbrake   R reset" % [
		roundi(car.speed * 3.6), car.slip_deg, "DRIFT" if car.drifting else "grip",
		roundi(car.drift_score), roundi(_best)]


func _build_cones() -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.04
	mesh.bottom_radius = 0.22
	mesh.height = 0.6
	mesh.radial_segments = 12
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.42, 0.05)
	mesh.material = mat

	var spots: Array[Vector3] = []
	# donut circle ahead of the start
	var centre := Vector3(0, 0, 70)
	for i in 24:
		var a := TAU * i / 24.0
		spots.append(centre + Vector3(cos(a), 0, sin(a)) * 14.0)
	spots.append(centre)
	# slalom off to the side
	for i in 10:
		spots.append(Vector3(-40, 0, 10 + i * 14))
	# outer boundary markers every 20 m
	for i in range(-6, 7):
		for edge in [-120.0, 120.0]:
			spots.append(Vector3(i * 20, 0, edge))
			spots.append(Vector3(edge, 0, i * 20))

	for p in spots:
		var cone := MeshInstance3D.new()
		cone.mesh = mesh
		cone.position = p + Vector3(0, 0.3, 0)
		add_child(cone)
