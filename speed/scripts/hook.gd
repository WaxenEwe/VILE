extends Area3D

# --------------------------------------------------
# CONSTANTS
# --------------------------------------------------
const TRAVEL_SPEED  = 100.0
const MAX_RANGE     = 40.0

# --------------------------------------------------
# STATE
# --------------------------------------------------
var _attached       : bool    = false
var _distance_traveled : float = 0.0

# Emitted signals — player.gd listens to these
signal hook_attached(at_position)
signal hook_missed()

func _ready():
	# Connect the Area3D's own body_entered signal to our handler
	body_entered.connect(_on_body_entered)

func _physics_process(delta):
	if _attached:
		return  # hook is stuck, stop moving

	# Travel forward in local space (along -Z, Godot's forward)
	var step = -global_basis.z * TRAVEL_SPEED * delta
	
	# Tunneling check — did we pass through anything this frame?
	var ray := $RayCast3D
	if ray.is_colliding():
		_stick_to_surface(ray.get_collision_point())
		return

	global_position += step
	_distance_traveled += step.length()

	# Missed — travelled too far with no hit
	if _distance_traveled >= MAX_RANGE:
		hook_missed.emit()
		queue_free()

func _on_body_entered(_body):
	print("hook hit: ", _body.name)
	if _attached:
		return
	_stick_to_surface(global_position)

func _stick_to_surface(pos: Vector3):
	_attached = true
	global_position = pos
	hook_attached.emit(pos)
	
	
	
	
	
	
	
