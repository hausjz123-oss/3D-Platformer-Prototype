extends CharacterBody3D

@export var top_speed := 5.0
@export var move_speed_ground := 50.0
@export var move_deceleration_ground := 14.0
@export var instant_turn_threshold := 2.0
@export var long_jump_velocity_threshold := 4.0
@export var long_jump_speed_bonus := 2.0
@export var long_jump_max_speed := 10
@export var over_top_speed_decel := 2.0
const DEFAULT_GRIP := 1.0
@export var JUMP_VELOCITY := 5.0
@export var turn_speed_ground := 10.0
@export var turn_speed_air := 10.0
@export var turnaround_turn_speed_penalty := 0.5
@export var turnaround_move_speed_penalty := 0.5
@export var side_friction_low_grip := 6.0 # will be multiplied by grip

@export var air_accel_forward := 10.5
@export var air_accel_side := 6.5
@export var air_accel_brake := 21.0

@export var maxzone := 0.8

@export var jump_buffer_time := 0.1 # time jump input is remembered
@export var landing_jump_window := 0.1 # time until we start sliding with losing speed in neural, or until we snap in facing direction when holding stick in a direction.
@export var landing_slide_time := 0.25 # time until we slide to a stand-still in neutral
@export var bunny_hop_window := 0.2  # time until we start decelerating on the ground
const MIN_AIR_TIME := 0.1 # being in the air for less than this doesn't count as landing (prevents weird behavior when walking over small gaps in floor where is_on_floor() return false for a few frames.
var jump_buffer_timer := 0.0
var landing_timer := 0.0
var landing_slide_timer := 0.0
var bunny_hop_timer := 0.0
var air_time := 0.0

enum MoveState {REGULAR, SKID, TURN_AROUND, CROUCH}
var move_state := MoveState.REGULAR

enum JumpState {NONE, SINGLE, SIDE_FLIP, LONG_JUMP}
var jump_state := JumpState.NONE # NONE = on the floor, or fell off a ledge

@export var skid_min_speed := 4.0       # need at least this speed to skid
@export var skid_threshold := -0.5      # input·velocity below this = "opposite" (-0.5 ≈ >120°)
@export var skid_decel := 25.0          # braking while skidding
@export var skid_end_speed := 0.5       # skid ends below this speed

@onready var camera_controller_target_rotation_y := 0.0
var cam_up_pos := Vector3(0,1,1.2)
var cam_middle_pos := Vector3(0,2,4)
var cam_down_pos := Vector3(0,4,6)
@onready var camera_target_target_position := cam_middle_pos
@onready var camera_controller: Node3D = $Camera_Controller
var forward_rotation := rotation.y
var forward_direction := Vector3.FORWARD
var health := 8
var alive := true
#TODO: do all the cam_up etc. stuff with ENUMS instead?
var is_cam_up := false
var is_cam_down := false
var is_cam_middle := true
@onready var health_bar_bg: ColorRect = $Hud/HealthBar_BG
@onready var health_bar_meter: ColorRect = $Hud/HealthBar_Meter

@onready var animation_tree: AnimationTree = $AnimationTree

var falling : bool
var jump_init_speed : float
var jump_speed_deceleration := 9.81
var jump_release_deceleration := 4 # what we divide by (default: 4)
var jumping : bool
var xForm : Transform3D = global_transform

# ear variables
@onready var ceiling_ear_col_l: SpringBoneCollisionPlane3D = $CollisionShape3D/Armature/Skeleton3D/ear_spring_sim_L/ceiling_ear_col_L
@onready var ceiling_ear_ray_l: RayCast3D = $CollisionShape3D/Armature/Skeleton3D/ear_spring_sim_L/ceiling_ear_ray_L
@onready var ceiling_ear_col_r: SpringBoneCollisionPlane3D = $CollisionShape3D/Armature/Skeleton3D/ear_spring_sim_R/ceiling_ear_col_R
@onready var ceiling_ear_ray_r: RayCast3D = $CollisionShape3D/Armature/Skeleton3D/ear_spring_sim_R/ceiling_ear_ray_R



func _ready() -> void:
	preload("res://Scenes/menus/menu_game_over.tscn")
	update_healthbar()
	$Death_Transition_FX/CanvasLayer/ColorRect.hide()

func _physics_process(delta: float) -> void:
	if !alive: return
	var input_dir := Input.get_vector("left", "right", "forward", "backward")
	var direction := (camera_controller.transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()

	# computations we need
	var n := get_floor_normal() if is_on_floor() else up_direction
	var velocity_normal := velocity.project(n)        # "vertical" part
	var velocity_plane := velocity - velocity_normal  # part along floor / horizontal
	var grip = get_grip()
	var high_grip = is_on_floor() and !is_slippery()
	var skid_allowed = is_on_floor() and can_skid()
	if !skid_allowed and (move_state == MoveState.SKID or move_state == MoveState.TURN_AROUND):
		move_state = MoveState.REGULAR
	var just_landed := _update_jump_timers(delta)
	
	# deadzone calculations
	var map_deadzone := InputMap.action_get_deadzone("left") # same for all four directions
	var full_tilt := remap(maxzone, map_deadzone, 1.0, 0.0, 1.0) # maxzone as get_vector sees it (since get_vector is already deadzone'd)
	var input_strength := minf(input_dir.length() / full_tilt, 1.0) # translate it so maxzone 0.8 actually means stick tilt  0.8 out of 1.0
	
	# Add the gravity.
	#velocity += get_gravity() * delta
	var gravity_vector = get_gravity() * delta
	velocity_normal += gravity_vector.project(n)
	if !high_grip: velocity_plane += gravity_vector.slide(n)
	
	# moving in stick direction
	if direction:
		##############
		if Input.is_action_just_pressed("dev_boost"): 
			velocity_plane += direction*top_speed*2
			print("BOOST")
		##############

		var direction_plane := direction.slide(n).normalized()
		if landing_timer <= 0.0: # landing timer has run out
			landing_slide_timer = 0.0 # cancel landing slide.
		
		# regular running
		if move_state == MoveState.REGULAR:
			# transition from run to skid
			if direction_plane.dot(velocity_plane.normalized()) <= skid_threshold \
				and is_on_floor() and velocity_plane.length() >= skid_min_speed \
				and skid_allowed:
				move_state = MoveState.SKID
			# transition from Regular to Crouch/crawl
			elif Input.is_action_just_pressed("crouch"):
				move_state = MoveState.CROUCH
			# keep running from running
			else:
				velocity_plane = _steer(delta, direction, input_strength, n, velocity_plane, grip, high_grip, 1.0, 1.0, true)
		# holding stick back to skid
		if move_state == MoveState.SKID:
			if Input.is_action_just_pressed("crouch"):
				move_state = MoveState.CROUCH
			else:
				velocity_plane = skid_step(delta, direction_plane, n, velocity_plane, grip)
		# turning around 
		elif move_state == MoveState.TURN_AROUND:
			if Input.is_action_just_pressed("crouch"):
				move_state = MoveState.CROUCH
			else:
				velocity_plane = _steer(delta, direction, input_strength, n, velocity_plane, grip, high_grip, turnaround_turn_speed_penalty, turnaround_move_speed_penalty, false)
		# crouching / crawling
		if move_state == MoveState.CROUCH:
			if !Input.is_action_pressed("crouch"):
				move_state = MoveState.REGULAR
			else:
				velocity_plane = _steer(delta, direction, input_strength, n, velocity_plane, grip, high_grip, 1.0, 1.0, true)
		
	# holding neutral
	else:
		# landing neutral
		if high_grip and landing_slide_timer > 0.0:
			move_state = MoveState.REGULAR
			if landing_timer <= 0.0: # landing timer is the time window with full speed
				# after that we start losing speed down to 0.0
				var time_left = maxf(landing_slide_timer-delta, 0.0)
				# remaps speed: as the time left goes down to 0, speed goes down to 0 with it
				velocity_plane *= time_left / landing_slide_timer # don't worry about landing_slide_tiemr == 0.0 since code will not reach here in that case.
				landing_slide_timer = time_left
		# on floor braking sequence 
		elif (is_on_floor()):
			if move_state == MoveState.REGULAR and velocity_plane.length() >= skid_min_speed and skid_allowed:
				move_state = MoveState.SKID
			elif move_state == MoveState.REGULAR or move_state == MoveState.TURN_AROUND:
				if Input.is_action_pressed("crouch"):
					move_state = MoveState.CROUCH
				velocity_plane = velocity_plane.move_toward(Vector3.ZERO, move_deceleration_ground*grip*delta)
			elif move_state == MoveState.CROUCH:
				if !Input.is_action_pressed("crouch"):
					move_state = MoveState.REGULAR
				velocity_plane = velocity_plane.move_toward(Vector3.ZERO, move_deceleration_ground*grip*delta)
			
			if move_state == MoveState.SKID and velocity_plane.length() > skid_end_speed:
				set_facing(forward_rotation + forward_direction.slide(n).normalized().signed_angle_to(velocity_plane, Vector3.UP))
				velocity_plane = velocity_plane.move_toward(velocity_plane.normalized()*skid_end_speed, skid_decel*grip*delta)
			elif (move_state == MoveState.SKID) and velocity.slide(up_direction).length() <= skid_end_speed:
				velocity_plane = Vector3.ZERO
		# in air, no brake
		else:
			move_state = MoveState.REGULAR
	
	# apply our calculations
	velocity = velocity_plane + velocity_normal 
	rotation.y = forward_rotation 
	
	align_with_floor()
	
	# Handle jump.
	handle_jump(delta, direction, velocity_plane)

	#update ear position
	handle_ear_physics()
	
	# handle camera
	handle_camera()
	
	move_and_slide()
	
	update_animation_parameters(input_strength)

func align_with_floor():
	xForm = global_transform
	if (is_on_floor()):
		xForm.basis.y = get_floor_normal()
		xForm.basis.x = -xForm.basis.z.cross(get_floor_normal())
		xForm.basis = xForm.basis.orthonormalized()
	$CollisionShape3D.global_transform = $CollisionShape3D.global_transform.interpolate_with(xForm, 0.5)
	$CollisionShape3D.position = Vector3(0,0.5,0)

func handle_jump(delta, direction, velocity_plane):
	# falling := airborne and moving down
	if !is_on_floor() and velocity.dot(get_gravity()) >= 0.0:
		falling = true
	else: falling = false
	
	# jumping := state after jumping
	if is_on_floor(): 
		jumping = false
	
	# different jumps
	if move_state == MoveState.REGULAR:
		jump_single(delta)
	elif move_state == MoveState.SKID:
		if direction.normalized().dot(forward_direction.normalized()) <= skid_threshold:
			jump_sideFlip(delta, direction, velocity_plane)
		else: jump_single(delta)
	elif move_state == MoveState.TURN_AROUND:
		jump_sideFlip(delta, direction, velocity_plane)
	elif move_state == MoveState.CROUCH:
		if velocity_plane.length() >= long_jump_velocity_threshold:
			jump_longJump(delta,direction,velocity_plane)
		#else: TODO, whatever I decide to put here


func get_floor_material() -> PhysicsMaterial:
	for i in get_slide_collision_count():
		var c := get_slide_collision(i)
		if c.get_normal().dot(up_direction) < 0.7:
			continue  # wall or ceiling
		var body := c.get_collider()
		if body == null:
			continue
		var mat = body.get("physics_material_override")
		if mat == null:
			mat = body.get("physics_material")  # GridMap
		return mat as PhysicsMaterial
	return null

func get_grip() -> float:
	if !is_on_floor(): return 0.0
	var mat := get_floor_material()
	return mat.friction if mat else DEFAULT_GRIP

func is_slippery() -> bool:
	var mat := get_floor_material() as SurfaceMaterial
	return mat.slippery if mat else false

func can_skid() -> bool:
	var mat := get_floor_material() as SurfaceMaterial
	return mat.can_skid if mat else true

func handle_camera():
	if (Input.is_action_just_pressed("cam_left")):
		camera_controller_target_rotation_y = (camera_controller_target_rotation_y - deg_to_rad(45))
	
	if (Input.is_action_just_pressed("cam_right")):
		camera_controller_target_rotation_y = (camera_controller_target_rotation_y + deg_to_rad(45))
	
	if (Input.is_action_just_pressed("cam_up")):
		if is_cam_middle:
			camera_target_target_position = cam_up_pos
			is_cam_up = true
			is_cam_middle = false
		if is_cam_down:
			is_cam_middle = true
			is_cam_down = false
			camera_target_target_position = cam_middle_pos
	
	if (Input.is_action_just_pressed("cam_down")):
		if is_cam_middle:
			camera_target_target_position = cam_down_pos
			is_cam_down = true
			is_cam_middle = false
		if is_cam_up:
			is_cam_middle = true
			is_cam_up = false
			camera_target_target_position = cam_middle_pos
	
	$Camera_Controller.rotation.y = lerp($Camera_Controller.rotation.y, camera_controller_target_rotation_y, 0.15)
	$Camera_Controller/Camera_Target.position = lerp($Camera_Controller/Camera_Target.position, camera_target_target_position, 0.15)
	
	# update camera position
	$Camera_Controller.position = lerp($Camera_Controller.position, position, 0.15)

func kill():
	if alive:
		alive = false
		start_anim("death")
		$Camera_Controller.position = position
		$Sound_Death.play()
		$Death_Transition_FX/CanvasLayer/ColorRect.show()
		$Death_Transition_FX/CanvasLayer/ColorRect.fade_in()

func hurt(damage : int):
	if !alive: return
	$Sound_Hurt.play()
	health -= damage
	health = clamp(health, 0, 8)
	update_healthbar()
	if health <= 0: kill()

func coin_collect():
	health += 1
	health = clamp(health, 0, 8)
	update_healthbar()

func _on_death_plane_body_entered(body: Node3D) -> void:
	print("death")
	if body == self:
		kill()

func bounce_off_enemy(_enemy : CharacterBody3D, direction : Vector3):
	# TODO maybe add parameter "bounce_strength" or something and incorporate that.
	var vel_h_before := velocity.slide(direction)
	if Input.is_action_pressed("jump"):
		velocity = direction*JUMP_VELOCITY * 1.2
	else:
		velocity = direction*JUMP_VELOCITY * 0.7
	velocity += vel_h_before
	start_anim("jump_simple_up")
	
func update_healthbar():
	health_bar_meter.size.x = remap(health, 0, 8, 0, health_bar_bg.size.x)

func handle_ear_physics():
	$CollisionShape3D/Armature/Skeleton3D/ear_spring_sim_L.external_force.y = remap(health, 8, 0, 0.0, -4.0)
	$CollisionShape3D/Armature/Skeleton3D/ear_spring_sim_R.external_force.y = remap(health, 8, 0, 0.0, -4.0)
	if ceiling_ear_ray_l.is_colliding():
		ceiling_ear_col_l.global_position = ceiling_ear_ray_l.get_collision_point() + Vector3(0,-0.066,0)
	else: ceiling_ear_col_l.position.y = 2
	if ceiling_ear_ray_r.is_colliding():
		ceiling_ear_col_r.global_position = ceiling_ear_ray_r.get_collision_point() + Vector3(0,-0.066,0)
	else: ceiling_ear_col_r.position.y = 2

func jump_single(delta : float):
	if _jump_wanted() and is_on_floor():
		jump_buffer_timer = 0.0 # reset jump buffer when jump actually fires
		move_state = MoveState.REGULAR
		jumping = true
		$Sound_Jump.play()
		jump_init_speed = velocity.slide(Vector3.UP).length() * 0.25 + 4.0 #change the 42.0 if it's a double jump
		
		velocity = velocity.slide(Vector3.UP)
		velocity += jump_init_speed * up_direction
		start_anim("jump_simple_up")
	# rising higher when holding jump after initial jump
	elif Input.is_action_pressed("jump") and jumping and !falling:
		jump_init_speed = clamp(jump_init_speed-jump_speed_deceleration*delta, 0.0, jump_init_speed)
		velocity += jump_init_speed*delta * up_direction
	# releasing jump during the jump-rising
	elif jumping and !falling:
			velocity.y = move_toward(velocity.y, 0, velocity.y*(jump_release_deceleration-1)/jump_release_deceleration*delta)

func jump_sideFlip(_delta: float, direction : Vector3, velocity_plane : Vector3):
	# TODO: change code to not scale with horizontal speed and instaed be a set jump height
	if _jump_wanted() and is_on_floor():
		jump_buffer_timer = 0.0 # reset jump buffer when jump actually fires
		move_state = MoveState.REGULAR
		jumping = true
		$Sound_Jump.play()
		jump_init_speed = 8.0 # does not scale with move speed
		if direction: set_facing(yaw_of(direction))
		else: direction = forward_direction
		rotation.y = forward_rotation
		var directional_speed : float
		if velocity_plane.dot(direction) >= 0.0: 
			directional_speed = clampf(velocity_plane.project(direction).length(), 0.0, INF)
		velocity = velocity.slide(Vector3.UP)
		velocity += jump_init_speed * up_direction
		velocity = velocity.project(Vector3.UP) + forward_direction * directional_speed
		start_anim("jump_sideFlip")

func jump_longJump(delta: float, direction : Vector3, velocity_plane : Vector3):
	if _jump_wanted() and is_on_floor():
		jump_buffer_timer = 0.0 # reset jump buffer when jump actually fires
		move_state = MoveState.REGULAR
		jumping = true
		$Sound_Jump.play()
		jump_init_speed = 3.0 # does not scale with move speed
		var directional_speed := clampf(velocity_plane.project(forward_direction).length() * long_jump_speed_bonus, -long_jump_max_speed, long_jump_max_speed) 
		velocity = velocity.slide(Vector3.UP)
		velocity += jump_init_speed * up_direction
		velocity = velocity.project(Vector3.UP) + forward_direction * directional_speed
		# TODO: set gravity lower during slide_flip
		#start_anim("jump_longJump") #TODO: make the actual animation
		#TODO fix the direction the longJump goes to be more in the direction you're holding the stick, like mario 64

func yaw_of(direction: Vector3) -> float:
	return -PI/2 - Vector2(direction.x,direction.z).angle()

func set_facing(yaw : float):
	forward_rotation = yaw
	forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)

func _steer(delta, direction, input_strength, n, velocity_plane: Vector3, grip, high_grip,
		  turn_mult, accel_mult, allow_instant_turn) -> Vector3: # returns velocity_plane
	
	var turn_rate : float
	var over_top_decel = over_top_speed_decel
	if bunny_hop_timer> 0.0: over_top_decel = 0.0 # don't lose speed for a little window to allow for bunny-hopping to preserve speed
	
	# instant turn from stand-still
	if allow_instant_turn and is_on_floor() \
		and velocity_plane.length() <= instant_turn_threshold:
		turn_rate = 2*PI
	
	# else we turn normally
	else: 
		if is_on_floor():
			turn_rate = turn_speed_ground * delta * turn_mult
		else: turn_rate = turn_speed_air * delta
	
	set_facing(rotate_toward(rotation.y, yaw_of(direction), turn_rate))
	
	if !is_on_floor():
		return _air_move(delta, direction*input_strength, velocity_plane)
	
	var forward_plane := forward_direction.slide(n).normalized()
	
	# target_speed depends on how strong we push the stick
	var target_speed = top_speed * input_strength * accel_mult
	
	if high_grip:
		var speed = velocity_plane.length()
		if speed < target_speed: 
			speed = move_toward(speed, target_speed, move_speed_ground * grip * accel_mult * delta)
		elif speed > top_speed: 
			speed = move_toward(speed, top_speed, over_top_decel * delta)
		else: # when partially holding stick
			speed = move_toward(speed, target_speed, move_deceleration_ground * grip * delta)
		
		if landing_timer > 0.0 and velocity_plane.length() > instant_turn_threshold:
			return velocity_plane.normalized() * speed
		return forward_plane * speed
	else: # low grip
		var push_dir = direction.slide(n).normalized() # we're gonna wanna move in stick direction
		var accel = move_speed_ground * grip * accel_mult
		var side_friction = side_friction_low_grip * grip
		var forward_speed = velocity_plane.dot(push_dir) # float
		var side_speed = velocity_plane - push_dir * forward_speed # vector
		
		if forward_speed < target_speed:
			forward_speed = move_toward(forward_speed, target_speed, accel*delta)
		side_speed = side_speed.move_toward(Vector3.ZERO, side_friction * delta)
		velocity_plane = push_dir * forward_speed + side_speed
		if velocity_plane.length() > top_speed:
			velocity_plane = velocity_plane.limit_length(maxf(top_speed, velocity_plane.length() - over_top_decel*delta))
		return velocity_plane
		
	# should never reach here
	#return Vector3.ZERO

func _air_move(delta : float, stick : Vector3, velocity_plane : Vector3) \
				-> Vector3: #returns velocity_plane
	var target_speed := top_speed * stick.length()
	var speed := velocity_plane.length()
	var move_dir : Vector3
	if speed > 0.1: move_dir = velocity_plane.normalized() # the 0.1 just means if we're sufficiently slow we'll use stick instead of velocity since velocity might be pointing stupid directions when getting close to 0.0.
	else:           move_dir = stick.normalized()
	
	var along := stick.dot(move_dir) # how much we are holding stick along (and is it forwards or backwards) (as a float)
	var across := stick - move_dir * along # how we're holding it across (as a vector)
	
	if along < 0.0: # holding stick back along (braking)
		speed += along * air_accel_brake * delta
	elif speed < target_speed: # in this case along >= 0.0
		speed = move_toward(speed, target_speed, along*air_accel_forward*delta) 
	
	# we scale side_accel with our speed so we don't appear to turn slower at high speeds.
	# the 1.0 is there so we don't turn ultra slow when we're at low speeds
	var side_accel := air_accel_side * maxf(speed/top_speed, 1.0)
	
	var new_velocity_plane := move_dir * speed + across*side_accel * delta
	
	# sideways pushes add velocity (Vectoring). we eliminate it by limiting length.
	return new_velocity_plane.limit_length(max(speed, target_speed))

func start_turn_around():
	move_state = MoveState.TURN_AROUND
	set_facing(forward_rotation + PI)
	rotation.y = forward_rotation
	start_anim("skid_to_turnAround")

func skid_step(delta, direction_plane, n, velocity_plane, grip:float) -> Vector3: # returns velocity_plane
	forward_rotation += forward_direction.slide(n).normalized().signed_angle_to(velocity_plane, Vector3.UP)
	forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)
	if velocity_plane.length() > skid_end_speed:
		if direction_plane.slide(n).normalized().dot(velocity_plane.normalized()) <= skid_threshold and is_on_floor(): 
			velocity_plane = velocity_plane.move_toward(Vector3.ZERO, skid_decel * grip * delta)
		else: 
			move_state = MoveState.REGULAR
	elif direction_plane.slide(n).normalized().dot(forward_direction.slide(n).normalized()) <= skid_threshold: 
		start_turn_around()
	else:
		move_state = MoveState.REGULAR
		velocity_plane = Vector3.ZERO
	return velocity_plane

func _update_jump_timers(delta : float) -> bool: # returns if we landed on that frame
	jump_buffer_timer = move_toward(jump_buffer_timer, 0.0, delta)
	landing_timer = move_toward(landing_timer, 0.0, delta)
	bunny_hop_timer = move_toward(bunny_hop_timer, 0.0, delta)
	
	if Input.is_action_just_pressed("jump"):
		jump_buffer_timer = jump_buffer_time
	
	if !is_on_floor():
		air_time += delta
		landing_timer = 0.0
		landing_slide_timer = 0.0
		bunny_hop_timer = 0.0
		return false
	
	else: # on floor
		var just_landed := air_time >= MIN_AIR_TIME
		air_time = 0.0
		if just_landed:
			landing_timer = landing_jump_window
			landing_slide_timer = landing_slide_time
			bunny_hop_timer = bunny_hop_window
		return just_landed

func _jump_wanted() -> bool:
	return Input.is_action_just_pressed("jump") or jump_buffer_timer > 0.0

func set_anim_condition(cond: String, value: bool) -> void:
	animation_tree["parameters/conditions/" + cond] = value

func start_anim(anim: String) -> void:
	animation_tree["parameters/playback"].start("Bunny-Version-1_" + anim)

func update_animation_parameters(input_strength: float) -> void:
	var on_floor := is_on_floor()
	var holding := input_strength > 0.0
	var regular := on_floor and move_state == MoveState.REGULAR
	var skid := on_floor and move_state == MoveState.SKID
	var stopped := !holding and velocity.length() <= skid_end_speed

	# set conditions
	set_anim_condition("idle", regular and !holding)
	set_anim_condition("running", regular and holding)
	set_anim_condition("skidding", skid and !stopped)
	set_anim_condition("skid_stopped", skid and stopped)
	set_anim_condition("falling", air_time >= MIN_AIR_TIME and !on_floor and velocity.dot(up_direction) <= 0.0)
	
	# set BlendSpace blend_positions
	animation_tree["parameters/walking/blend_position"] = velocity.slide(up_direction).length() / top_speed


func _on_animation_tree_animation_finished(anim_name: StringName) -> void:
	if anim_name == "Bunny-Version-1/skid_to_turnAround":
		move_state = MoveState.REGULAR
	if anim_name == "Bunny-Version-1/skid_to_idle":
		move_state = MoveState.REGULAR
	if anim_name == "Bunny-Version-1/death":
		get_tree().paused = false
		get_tree().change_scene_to_file("res://Scenes/menus/menu_game_over.tscn")
