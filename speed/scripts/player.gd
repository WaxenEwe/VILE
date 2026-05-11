extends CharacterBody3D

# --------------------------------------------------
# MOVEMENT CONSTANTS
# --------------------------------------------------
const RUN_SPEED             = 20.0
const JUMP_VELOCITY         = 15.0
const GRAVITY               = 40.0
const GROUND_ACCEL          = 90.0
const GROUND_BRAKE          = 40.0
const AIR_ACCEL             = 15.0
const MOUSE_SENS            = 0.002

# --------------------------------------------------
# DASH CONSTANTS
# --------------------------------------------------
const DASH_SPEED            = 35.0
const DASH_DURATION         = 0.15
const DASH_MAX_CHARGES      = 2
const DASH_RECHARGE_TIME    = 1.5

# --------------------------------------------------
# CROUCH / SLIDE CONSTANTS
# --------------------------------------------------
const SLIDE_SPEED_THRESHOLD = 8.0     # minimum speed to trigger slide vs crouch
const SLIDE_FRICTION        = 20.0     # how fast slide bleeds speed
const CROUCH_HEIGHT         = 0.5     # capsule half-height when crouched
const STAND_HEIGHT          = 1.0     # capsule half-height when standing
const CROUCH_SPEED          = 5.0     # max speed while crouch-walking
const HEAD_CROUCH_Y         = 0.2     # head Y position when crouched
const HEAD_STAND_Y          = 0.75    # head Y position when standing
const CROUCH_LERP_SPEED 	= 12.0


# --------------------------------------------------
# WALL RUN CONSTANTS
# --------------------------------------------------
const WALL_RUN_SPEED         = 20.0   # slightly faster than running feels great
const WALL_RUN_GRAVITY       = 25.0    # small downward pull, not full gravity
const WALL_RUN_MIN_SPEED     = 5.0    # fall off wall below this horizontal speed
const WALL_RUN_STICK_FORCE   = 10.0    # inward force to keep player pressed to wall
const WALL_JUMP_VELOCITY     = 9.0    # upward force, slightly more than regular jump
const WALL_JUMP_PUSH         = 10.0   # horizontal force away from the wall\
const WALL_RUN_COOLDOWN_TIME = 0.3

# --------------------------------------------------
# HANDS
# --------------------------------------------------
const HANDS_SPEED            = 8.0


# --------------------------------------------------
# GRAPPLE CONSTANTS
# --------------------------------------------------
const HOOK_PULL_SPEED_BASE  = 5.0
const HOOK_PULL_ACCEL       = 15.0
const HOOK_SLINGSHOT_MULT   = 1.5
const MIN_HOOK_DIST         = 5.0
const HOOK_SCENE = preload("res://scenes/hook.tscn")

# State

# --------------------------------------------------
# NODE REFERENCES
# --------------------------------------------------
@onready var collision_shape: CollisionShape3D = $CollisionShape3D
@onready var head: Node3D = $head
@onready var hands: Node3D = $hands

# this is raycasting for wallrunning
@onready var wall_ray_left: RayCast3D = $WallRayLeft
@onready var wall_ray_right: RayCast3D = $WallRayRight



# --------------------------------------------------
# STATE
# --------------------------------------------------
var _mouse_delta        := Vector2.ZERO

# Dash
var _dash_charges       : int   = DASH_MAX_CHARGES
var _dash_timer         : float = 0.0
var _recharge_timers    : Array = []
var _is_dashing         : bool  = false

# Crouch / Slide
var _is_crouching       : bool  = false
var _is_sliding         : bool  = false

# Momentum tracking
var _peak_horizontal_speed  : float = 0.0   # highest speed recorded this airtime
var _is_airborne            : bool  = false  # tracks whether we were just in the air

# Wall run
var _is_wall_running  : bool      = false
var _wall_normal      : Vector3   = Vector3.ZERO   # normal of the current wall
var _wall_side        : String    = ""              # "left" or "right"
var _wall_run_cooldown : float    = 0.0 

# Grapple
var _hook_instance      = null
var _hook_point         : Vector3 = Vector3.ZERO
var _grapple_state      : String  = "idle"   # idle / fired / attached
var _current_pull_speed : float   = 0.0




func _track_momentum():
	var horizontal_speed := Vector2(velocity.x, velocity.z).length()

	if not is_on_floor():
		_is_airborne = true
		# Record the fastest we've moved horizontally this jump
		_peak_horizontal_speed = max(_peak_horizontal_speed, horizontal_speed)
	else:
		# Just landed
		if _is_airborne:
			_is_airborne = false
			# If CTRL is held on landing, use peak speed to decide slide
			if Input.is_action_pressed("crouch") and _peak_horizontal_speed >= SLIDE_SPEED_THRESHOLD:
				_is_sliding   = true
				_is_crouching = true
				# Restore the momentum we had at peak into current velocity
				var current_dir := Vector2(velocity.x, velocity.z).normalized()
				velocity.x = current_dir.x * _peak_horizontal_speed
				velocity.z = current_dir.y * _peak_horizontal_speed
		_peak_horizontal_speed = 0.0


func _ready():
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_recharge_timers.resize(DASH_MAX_CHARGES)
	_recharge_timers.fill(0.0)

func _unhandled_input(event):
	if event is InputEventMouseMotion:
		_mouse_delta = event.relative
	if event.is_action_pressed("ui_cancel"):
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func _physics_process(delta):
	_track_momentum() 
	_handle_look()
	_handle_hands(delta)
	_handle_dash(delta)
	_handle_wall_run(delta)
	_handle_crouch_and_slide(delta)
	_handle_grapple(delta)
	_handle_movement(delta)
	move_and_slide()
# --------------------------------------------------
# LOOK
# --------------------------------------------------
func _handle_look():
	rotate_y(-_mouse_delta.x * MOUSE_SENS)
	head.rotate_x(-_mouse_delta.y * MOUSE_SENS)
	head.rotation.x = clamp(head.rotation.x, deg_to_rad(-89), deg_to_rad(89))
	_mouse_delta = Vector2.ZERO
	
# --------------------------------------------------
# hand movment
# --------------------------------------------------
func _handle_hands(delta):
	hands.rotation.x = lerp_angle(hands.rotation.x, head.rotation.x, HANDS_SPEED * delta)
	hands.rotation.y = lerp_angle(hands.rotation.y, head.rotation.y, HANDS_SPEED * delta)

# --------------------------------------------------
# DASH
# --------------------------------------------------
func _handle_dash(delta):
	if _is_dashing:
		_dash_timer -= delta
		if _dash_timer <= 0.0:
			_is_dashing = false

	for i in range(_recharge_timers.size()):
		if _recharge_timers[i] > 0.0:
			_recharge_timers[i] -= delta
			if _recharge_timers[i] <= 0.0 and _dash_charges < DASH_MAX_CHARGES:
				_dash_charges += 1

	if Input.is_action_just_pressed("dash") and _dash_charges > 0 and not _is_dashing:
		_start_dash()

func _start_dash():
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var dash_dir  := (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()

	if dash_dir == Vector3.ZERO:
		dash_dir = -transform.basis.z

	velocity.x = dash_dir.x * DASH_SPEED
	velocity.z = dash_dir.z * DASH_SPEED

	_dash_charges -= 1
	_is_dashing    = true
	_dash_timer    = DASH_DURATION

	for i in range(_recharge_timers.size()):
		if _recharge_timers[i] <= 0.0:
			_recharge_timers[i] = DASH_RECHARGE_TIME
			break

# --------------------------------------------------
# CROUCH & SLIDE
# --------------------------------------------------
func _handle_crouch_and_slide(delta):
	var crouch_pressed  := Input.is_action_pressed("crouch")
	var horizontal_speed := Vector2(velocity.x, velocity.z).length()

	# --- CTRL pressed ---
	if Input.is_action_just_pressed("crouch"):
		if horizontal_speed >= SLIDE_SPEED_THRESHOLD and is_on_floor() and not _is_dashing:
			# Fast enough — initiate slide
			_is_sliding  = true
			_is_crouching = true
		else:
			# Too slow — just crouch
			_is_crouching = true
			_is_sliding   = false

	# --- Slide tick ---
	if _is_sliding:
		# Bleed speed over time using friction
		var slide_dir := Vector2(velocity.x, velocity.z).normalized()
		var new_speed : float = max(horizontal_speed - SLIDE_FRICTION * delta, 0.0)
		velocity.x = slide_dir.x * new_speed
		velocity.z = slide_dir.y * new_speed

		# End slide if speed drops below threshold OR ctrl released
		if new_speed < SLIDE_SPEED_THRESHOLD or not crouch_pressed:
			_is_sliding = false

	# --- CTRL released — stand up if clear overhead ---
	if not crouch_pressed and _is_crouching:
		if _can_stand_up():
			_is_crouching = false

	# --- Resize capsule and move head smoothly ---
	_update_crouch_shape(delta)

func _can_stand_up() -> bool:
	# Cast a ray upward from the player's center to check for ceiling
	var space := get_world_3d().direct_space_state
	var ray   := PhysicsRayQueryParameters3D.create(
		global_position,
		global_position + Vector3.UP * (STAND_HEIGHT * 2.0 + 0.1),
		collision_mask
	)
	var result := space.intersect_ray(ray)
	return result.is_empty()   # clear overhead = safe to stand

func _update_crouch_shape(delta):
	var capsule     := collision_shape.shape as CapsuleShape3D
	var target_h    := CROUCH_HEIGHT if _is_crouching else STAND_HEIGHT
	var target_head := HEAD_CROUCH_Y if _is_crouching else HEAD_STAND_Y

	# Lerp both for smooth visual transition
	capsule.height          = lerp(capsule.height, target_h * 2.0, CROUCH_LERP_SPEED * delta)
	collision_shape.position.y = lerp(collision_shape.position.y, target_h - STAND_HEIGHT, CROUCH_LERP_SPEED * delta)
	head.position.y         = lerp(head.position.y, target_head, 0.2)
	hands.position.y         = lerp(hands.position.y, target_head, 0.2)

# --------------------------------------------------
# MOVEMENT
# --------------------------------------------------
func _handle_movement(delta):
	# --- Gravity ---
	if not is_on_floor() and not _is_wall_running:
		velocity.y -= GRAVITY * delta

	# --- Jump ---
	if (Input.is_action_just_pressed("jump") and is_on_floor()):
		velocity.y = JUMP_VELOCITY
		# Stand up on jump if crouching and ceiling is clear
		if _is_crouching and _can_stand_up():
			_is_crouching = false
			_is_sliding   = false
			

	# --- Skip normal accel during dash or slide ---
	if _is_dashing or _is_sliding or _is_wall_running or _grapple_state == "attached":
		return

	# --- Input direction ---
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var wish_dir  := (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()

	# Clamp max speed while crouch walking
	var target_speed := CROUCH_SPEED if _is_crouching else RUN_SPEED

	var accel : float
	if is_on_floor():
		accel = GROUND_ACCEL if input_dir != Vector2.ZERO else GROUND_BRAKE
	else:
		accel = AIR_ACCEL

	velocity.x = move_toward(velocity.x, wish_dir.x * target_speed, accel * delta)
	velocity.z = move_toward(velocity.z, wish_dir.z * target_speed, accel * delta)

# --------------------------------------------------
# WALL RUN (jesus fuck this is gonna be a lot of math)
# --------------------------------------------------
func _handle_wall_run(delta):
	if _wall_run_cooldown > 0.0:
		_wall_run_cooldown -= delta
	var on_left := wall_ray_left.is_colliding() 
	var on_right := wall_ray_right.is_colliding() 
	
	# --- Conditions to START wall running ---
	# Must be: airborne, moving fast enough, and touching a wall
	var horizontal_speed := Vector2(velocity.x, velocity.z).length()
	# this is finsding the length of the 
	# vector in which we are traveling horizontally
	var can_wall_run := not is_on_floor() and horizontal_speed >= WALL_RUN_MIN_SPEED and _wall_run_cooldown <= 0.0
	
	if can_wall_run and (on_left or on_right) and not _is_wall_running: 
		_is_wall_running = true
		if on_left:
			_wall_normal = wall_ray_left.get_collision_normal()
			_wall_side = "left"
		else: 
			_wall_normal = wall_ray_right.get_collision_normal()
			_wall_side = "right"
			
	# --- Conditions to STOP wall running ---
	# Stop if: hit the floor, no longer touching a wall, or speed too low
	if _is_wall_running:
		var still_on_wall := (wall_ray_left.is_colliding() if _wall_side == "left" else wall_ray_right.is_colliding())
		if is_on_floor() or not still_on_wall or horizontal_speed < WALL_RUN_MIN_SPEED:
			_is_wall_running = false
			_wall_normal     = Vector3.ZERO
			_wall_side       = ""
			
	 # --- Wall run physics tick ---
	if _is_wall_running:
		var along_wall := _wall_normal.cross(Vector3.UP).normalized()
		if along_wall.dot(velocity) < 0: 
			along_wall = -along_wall
		# Cancel velocity pushing away from wall FIRST, before anything else
		if Input.is_action_just_pressed("jump"):
			var wall_jump_dir := _wall_normal
			wall_jump_dir += along_wall * 1.0
			wall_jump_dir = wall_jump_dir.normalized()
			# Launch up and away from the wall using the stored normal
			velocity.x = wall_jump_dir.x * WALL_RUN_SPEED
			velocity.z = wall_jump_dir.z * WALL_RUN_SPEED
			velocity.y = JUMP_VELOCITY
			_wall_run_cooldown = WALL_RUN_COOLDOWN_TIME
			
			# End the wall run cleanly
			_is_wall_running = false
			_wall_normal     = Vector3.ZERO
			_wall_side       = ""
			return   # skip the rest of the physics tick this frame
		
		# --- Cancel outward velocity ---
		var normal_velocity := velocity.dot(_wall_normal)
		if normal_velocity > 0:
			velocity -= _wall_normal * normal_velocity
		
		if normal_velocity > 0: 
			velocity -= _wall_normal * normal_velocity
		velocity.x = move_toward(velocity.x, along_wall.x * WALL_RUN_SPEED, GROUND_ACCEL * delta)
		velocity.z = move_toward(velocity.z, along_wall.z * WALL_RUN_SPEED, GROUND_ACCEL * delta)
		velocity.y -= WALL_RUN_GRAVITY * delta
		
# --------------------------------------------------
# GRAPPLE
# --------------------------------------------------
func _handle_grapple(delta):
	# --- Fire ---
	if Input.is_action_just_pressed("grapple"):
		if _grapple_state == "idle":
			_hook_instance = HOOK_SCENE.instantiate()
			get_tree().current_scene.add_child(_hook_instance)
			_hook_instance.global_position = head.global_position + (-global_basis.z * 1.0)
			_hook_instance.global_basis = head.global_basis
			_hook_instance.hook_attached.connect(_on_hook_attached)
			_hook_instance.hook_missed.connect(_on_hook_missed)
			_grapple_state = "fired"
			
		elif _grapple_state == "fired" or _grapple_state == "attached":
			_release_grapple()
	# --- Pull tick ---
	if _grapple_state == "attached": 
		var to_hook := _hook_point - global_position
		var distance := to_hook.length()
		_current_pull_speed = min(_current_pull_speed + HOOK_PULL_ACCEL * delta, 50.0) # cap so it doesn't go infinite
		var pull_dir := to_hook.normalized()
		
		var velocity_toward := velocity.dot(pull_dir)
		if velocity_toward < _current_pull_speed:
			velocity += pull_dir * (_current_pull_speed - velocity_toward)
		
		var new_distance : float = max(distance - _current_pull_speed * delta, 0.0)
		if distance > new_distance:
			var velocity_away := velocity.dot(-pull_dir)
			if velocity_away > 0:
				velocity += pull_dir * velocity_away
			
		# Auto release when very close to the hook point
		if distance < MIN_HOOK_DIST: 
			_release_grapple()
			
func _on_hook_attached(pos: Vector3):
	_hook_point = pos
	_grapple_state = "attached"
	_current_pull_speed = HOOK_PULL_SPEED_BASE

func _on_hook_missed():
	_hook_instance = null
	_grapple_state = "idle"
	
func _release_grapple(): 
	# --- Slingshot ---
	# If player is moving fast and away from hook, apply burst
	if _grapple_state == "attached":
		var away_from_hook := (global_position - _hook_point).normalized()
		var speed := Vector2(velocity.x, velocity.y).length()
		var  moving_away := velocity.normalized().dot(away_from_hook) > 0.4
		
		if moving_away and speed > RUN_SPEED: 
			velocity *= HOOK_SLINGSHOT_MULT
			
		if _hook_instance: 
			_hook_instance.queue_free()
			_hook_instance = null 
			
		_hook_point = Vector3.ZERO
		_grapple_state = "idle"
		_current_pull_speed = 0.0
