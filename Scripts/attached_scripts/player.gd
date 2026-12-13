extends CharacterBody3D


@export var top_speed = 5.0
@export var move_speed_ground := 20.0
@export var move_speed_air := 15.0
@export var move_deceleration_ground := 14
@export var move_deceleration_air := 3.5
@export var instant_turn_threshold := 2.0
@export var JUMP_VELOCITY = 7
@export var turn_speed_ground := 10
@export var turn_speed_air := 20
@onready var camera_controller_target_rotation_y := 0.0
var cam_up_pos := Vector3(0,1,1.2)
var cam_middle_pos := Vector3(0,2,4)
var cam_down_pos := Vector3(0,4,6)
@onready var camera_target_target_position := cam_middle_pos

@onready var camera_controller: Node3D = $Camera_Controller
var forward_rotation := rotation.y
var forward_direction := Vector3.FORWARD
var health := 8
#TODO: do all the cam_up etc. stuff with ENUMS instead?
var is_cam_up := false
var is_cam_down := false
var is_cam_middle := true
@onready var health_bar_bg: ColorRect = $Hud/HealthBar_BG
@onready var health_bar_meter: ColorRect = $Hud/HealthBar_Meter

var falling : bool
var jump_direction := up_direction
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

func _physics_process(delta: float) -> void:
	var input_dir := Input.get_vector("left", "right", "forward", "backward")
	
	# handle animations:
	if is_on_floor() and Input.is_action_just_pressed("jump"):
		$AnimationPlayer.play("Bunny-Version-1/jump_simple_up")
	elif !is_on_floor() and velocity.dot(get_gravity()) >= 0.0 and !falling:
		$AnimationPlayer.play("Bunny-Version-1/jump_simple_down")
	elif is_on_floor() and input_dir != Vector2.ZERO:
		$AnimationPlayer.play("Bunny-Version-1/run")
	elif is_on_floor() and input_dir == Vector2.ZERO:
		$AnimationPlayer.play("Bunny-Version-1/idle")
	
	# handle camera
	handle_camera()
	
	# Add the gravity.
	if not is_on_floor():
		velocity += get_gravity() * delta
	
	# Get the input direction and handle the movement/deceleration.
	var direction := (camera_controller.transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
	if direction:
		if Input.is_action_just_pressed("dev_boost"): 
			velocity += direction*top_speed*2
			print("BOOST")
		var vertical_velocity = velocity.y
		var horizontal_velocity = velocity.slide(get_floor_normal())
		if (is_on_floor()):
			var turn_speed : float
			if horizontal_velocity.length() <= instant_turn_threshold: turn_speed = PI*2
			else: turn_speed = turn_speed_ground*delta
			forward_rotation = rotate_toward(rotation.y, -PI/2 - Vector2(direction.x,direction.z).angle(), turn_speed)
			forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)
			velocity = velocity.rotated(get_floor_normal(), velocity.signed_angle_to(forward_direction, Vector3.UP) * 1.0) # TODO: replace 1.0 by floor_traction
			velocity = velocity.move_toward(direction*top_speed, move_speed_ground*delta)
		else:
			forward_rotation = rotate_toward(rotation.y, -PI/2 - Vector2(direction.x,direction.z).angle(), turn_speed_air*delta)
			velocity.x = move_toward(velocity.x, direction.x*top_speed, move_speed_air*delta)
			velocity.z = move_toward(velocity.z, direction.z*top_speed, move_speed_air*delta)
		velocity.y = vertical_velocity
	else:
		if (is_on_floor()):
			velocity.x = move_toward(velocity.x, 0, move_deceleration_ground*delta)
			velocity.z = move_toward(velocity.z, 0, move_deceleration_ground*delta)
		if (!is_on_floor()):
			velocity.x = move_toward(velocity.x, 0, move_deceleration_air*delta)
			velocity.z = move_toward(velocity.z, 0, move_deceleration_air*delta)
	rotation.y = forward_rotation
	
	align_with_floor()
	
	# Handle jump.
	handle_jump(delta)
	
	move_and_slide()
	
	#update ear position
	if ceiling_ear_ray_l.is_colliding():
		ceiling_ear_col_l.global_position = ceiling_ear_ray_l.get_collision_point() + Vector3(0,-0.066,0)
	else: ceiling_ear_col_l.position.y = 2
	if ceiling_ear_ray_r.is_colliding():
		ceiling_ear_col_r.global_position = ceiling_ear_ray_r.get_collision_point() + Vector3(0,-0.066,0)
	else: ceiling_ear_col_r.position.y = 2
	
func align_with_floor():
	xForm = global_transform
	if (is_on_floor()):
		xForm.basis.y = get_floor_normal()
		xForm.basis.x = -xForm.basis.z.cross(get_floor_normal())
		xForm.basis = xForm.basis.orthonormalized()
	$CollisionShape3D.global_transform = $CollisionShape3D.global_transform.interpolate_with(xForm, 0.5)
	$CollisionShape3D.position = Vector3(0,0.5,0)

func handle_jump(delta):
	# falling := airborne and moving down
	if !is_on_floor() and velocity.dot(get_gravity()) >= 0.0:
		falling = true
	else: falling = false
	
	# jumping := state after jumping
	if is_on_floor(): 
		jumping = false
	
	# initial jump from floor
	if Input.is_action_just_pressed("jump") and is_on_floor():
		jumping = true
		$Sound_Jump.play()
		if velocity.dot(Vector3.DOWN) > 0.0: jump_direction = Vector3.UP
		else: jump_direction = get_floor_normal().normalized()
		jump_init_speed = velocity.slide(Vector3.UP).length() * 0.25 + 4.0 #change the 42.0 if it's a double jump
		
		velocity = velocity.slide(Vector3.UP)
		velocity += jump_init_speed * jump_direction
		
	# rising higher when holding jump after initial jump
	elif Input.is_action_pressed("jump") and jumping:
		print("rising")
		print(jump_init_speed)
		jump_init_speed = clamp(jump_init_speed-jump_speed_deceleration*delta, 0.0, jump_init_speed)
		velocity += jump_init_speed*delta * jump_direction
	# releasing jump during the jump-rising
	elif jumping and !falling:
		velocity.y = move_toward(velocity.y, 0, velocity.y*(jump_release_deceleration-1)/jump_release_deceleration*delta)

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
	#TODO: clamp the camera distance from player so player is still in view even when going super fast
	# TODO: possibly make camera snap and stop when it lerps close enough, so we don't move infinitessimally small
func kill():
	$Sound_Death.play()
	await get_tree().create_timer(1).timeout
	get_tree().paused = false
	get_tree().change_scene_to_file("res://Scenes/menus/menu_game_over.tscn")

func hurt(damage : int):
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
	$AnimationPlayer.play("Bunny-Version-1/jump_simple_up")
	
func update_healthbar():
	health_bar_meter.size.x = remap(health, 0, 8, 0, health_bar_bg.size.x)
