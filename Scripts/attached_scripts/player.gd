extends CharacterBody3D

@export var top_speed := 5.0
@export var move_speed_ground := 50.0
@export var move_speed_air := 15.0
@export var move_deceleration_ground := 14
@export var move_deceleration_air := 3.5
@export var instant_turn_threshold := 2.0
const DEFAULT_GRIP := 1.0
@export var grip_air := 0.3
@export var JUMP_VELOCITY := 5.0
@export var turn_speed_ground := 10
@export var turn_speed_air := 10
@export var turnaround_turn_speed_penalty := 1.0
@export var turnaround_move_speed_penalty := 1.0

enum MoveState {NORMAL, SKID, TURN_AROUND, CROUCH}
var move_state := MoveState.NORMAL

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

	print (input_dir)
	
	# handle animations:
	if !is_on_floor() and velocity.dot(get_gravity()) >= 0.0 and !falling:
		#TODO fix this animation by changing it to new falling animation and only use this animation her as a transition
		$AnimationPlayer.play("Bunny-Version-1/jump_simple_down")
	elif is_on_floor() and move_state == MoveState.NORMAL:
		if input_dir != Vector2.ZERO:
			if move_state == MoveState.NORMAL: $AnimationPlayer.play("Bunny-Version-1/run")
			elif move_state == MoveState.CROUCH: $AnimationPlayer.play("Bunny-Version-1/crawl")
		elif input_dir == Vector2.ZERO:
			$AnimationPlayer.play("Bunny-Version-1/idle")
	
	# Add the gravity.
	velocity += get_gravity() * delta
	# moving in stick direction
	if direction:
		##############
		if Input.is_action_just_pressed("dev_boost"): 
			velocity += direction*top_speed*2
			print("BOOST")
		##############
		
		var n := get_floor_normal() if is_on_floor() else up_direction
		var velocity_normal := velocity.project(n)        # "vertical" part
		var velocity_plane := velocity - velocity_normal  # part along floor / horizontal
		var turn_speed : float
		var move_speed : float
		var direction_plane := direction.slide(n).normalized()
		
		
		
		# regular running
		if move_state == MoveState.NORMAL:
			if velocity_plane.length() <= instant_turn_threshold and is_on_floor(): turn_speed = PI*2
			elif (is_on_floor()):
				turn_speed = turn_speed_ground*delta
			else: turn_speed = turn_speed_air*delta
			if is_on_floor():
				move_speed = move_speed_ground * delta
			else: move_speed = move_speed_air * delta
			
			forward_rotation = rotate_toward(rotation.y, -PI/2 - Vector2(direction.x,direction.z).angle(), turn_speed)
			forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)
			var forward_direction_plane := forward_direction.slide(n).normalized()
			
			# transition from run to skid
			if direction_plane.dot(velocity_plane) <= skid_threshold and is_on_floor() and velocity_plane.length() >= skid_min_speed:
				move_state = MoveState.SKID
				$AnimationPlayer.play("Bunny-Version-1/skid")
				forward_rotation += forward_direction_plane.signed_angle_to(velocity_plane, Vector3.UP)
				forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)
				forward_direction_plane = forward_direction.slide(n).normalized()
				
				if velocity_plane.length() > skid_end_speed:
					velocity_plane = velocity_plane.move_toward(Vector3.ZERO, skid_decel * get_grip() * delta)
				elif direction_plane.dot(forward_direction_plane) <= skid_threshold: 
					move_state = MoveState.TURN_AROUND
					forward_rotation += PI
					forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)
					rotation.y = forward_rotation
					$AnimationPlayer.play("Bunny-Version-1/skid_to_turnAround")
				else:
					move_state = MoveState.NORMAL
					$AnimationPlayer.play("Bunny-Version-1/run")
					velocity_plane = Vector3.ZERO
					
			# keep running from running
			else:
				velocity_plane = (velocity_plane.rotated(n, velocity_plane.signed_angle_to(forward_direction_plane, n) * get_grip()* delta))
				var target : Vector3
				if velocity_plane == Vector3.ZERO: target = forward_direction_plane * top_speed
				else: target = velocity_plane.normalized() * top_speed
				
				if velocity_plane.length() <= top_speed:
					velocity_plane = velocity_plane.move_toward(target, move_speed * get_grip())
					print(velocity_plane.length())
				else:
					# over top speed bleed off slowly
					velocity_plane = velocity_plane.move_toward(target, 2.0 * delta)
					print(velocity_plane.length())
		# holding stick back to skid
		elif move_state == MoveState.SKID:
			forward_rotation += forward_direction.slide(n).normalized().signed_angle_to(velocity_plane, Vector3.UP)
			forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)
			$AnimationPlayer.play("Bunny-Version-1/skid")
			if velocity_plane.length() > skid_end_speed:
				if direction.slide(n).normalized().dot(velocity_plane) <= skid_threshold and is_on_floor(): 
					velocity_plane = velocity_plane.move_toward(Vector3.ZERO, skid_decel * get_grip() * delta)
				else: 
					move_state = MoveState.NORMAL
					$AnimationPlayer.play("Bunny-Version-1/run")
			elif direction.slide(n).normalized().dot(forward_direction.slide(n).normalized()) <= skid_threshold: 
				move_state = MoveState.TURN_AROUND
				forward_rotation += PI
				forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)
				rotation.y = forward_rotation
				$AnimationPlayer.play("Bunny-Version-1/skid_to_turnAround")
			else:
				move_state = MoveState.NORMAL
				$AnimationPlayer.play("Bunny-Version-1/run")
				velocity_plane = Vector3.ZERO
		# turning around 
		elif move_state == MoveState.TURN_AROUND:
			turn_speed = turn_speed_ground*delta * turnaround_turn_speed_penalty
			move_speed = move_speed_ground * delta * turnaround_move_speed_penalty
			
			forward_rotation = rotate_toward(rotation.y, -PI/2 - Vector2(direction.x,direction.z).angle(), turn_speed)
			forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)
			var forward_direction_plane := forward_direction.slide(n).normalized()
			
			velocity_plane = (velocity_plane.rotated(n, velocity_plane.signed_angle_to(forward_direction_plane, n) * get_grip() * delta)) * input_dir.length()
			var target := direction_plane * top_speed
			if velocity_plane.length() <= top_speed:
				velocity_plane = velocity_plane.move_toward(target, move_speed * get_grip())
			else:
				# over top speed bleed off slowly
				velocity_plane = velocity_plane.move_toward(target, 2.0 * delta)
		velocity = velocity_plane + velocity_normal
		rotation.y = forward_rotation
		
		
	# holding neutral
	else:
		var n := get_floor_normal() if is_on_floor() else up_direction
		var velocity_normal := velocity.project(n)        # "vertical" part
		var velocity_plane := velocity - velocity_normal  # part along floor / horizontal
		if (is_on_floor()):
			if move_state == MoveState.NORMAL and velocity_plane.length() >= skid_min_speed:
				move_state = MoveState.SKID
				$AnimationPlayer.play("Bunny-Version-1/skid")
			elif move_state == MoveState.NORMAL:
				velocity_plane = velocity_plane.move_toward(Vector3.ZERO, move_deceleration_ground*delta)
				
			
			if move_state == MoveState.SKID and velocity_plane.length() > skid_end_speed:
				forward_rotation += forward_direction.slide(n).normalized().signed_angle_to(velocity_plane, Vector3.UP)
				forward_direction = Vector3.FORWARD.rotated(Vector3.UP,forward_rotation)
				velocity_plane = velocity_plane.move_toward(velocity_plane.normalized()*skid_end_speed, skid_decel*delta)
			elif (move_state == MoveState.SKID) and velocity.slide(up_direction).length() <= skid_end_speed:
				$AnimationPlayer.play("Bunny-Version-1/skid_to_idle")
				velocity_plane = Vector3.ZERO
		else:
			move_state = MoveState.NORMAL
			velocity_plane = velocity_plane.move_toward(Vector3.ZERO, move_deceleration_air * delta)
		velocity = velocity_normal + velocity_plane
		rotation.y = forward_rotation
	
	align_with_floor()
	
	# Handle jump.
	handle_jump(delta, direction)

	#update ear position
	handle_ear_physics()
	
	# handle camera
	handle_camera()
	
	move_and_slide()
	
	print(move_state)

func align_with_floor():
	xForm = global_transform
	if (is_on_floor()):
		xForm.basis.y = get_floor_normal()
		xForm.basis.x = -xForm.basis.z.cross(get_floor_normal())
		xForm.basis = xForm.basis.orthonormalized()
	$CollisionShape3D.global_transform = $CollisionShape3D.global_transform.interpolate_with(xForm, 0.5)
	$CollisionShape3D.position = Vector3(0,0.5,0)

func handle_jump(delta, direction):
	# falling := airborne and moving down
	if !is_on_floor() and velocity.dot(get_gravity()) >= 0.0:
		falling = true
	else: falling = false
	
	# jumping := state after jumping
	if is_on_floor(): 
		jumping = false
	
	# different jumps
	if (move_state == MoveState.NORMAL):
		jump_single(delta)
	elif (move_state == MoveState.SKID):
		if direction.normalized().dot(forward_direction.normalized()) <= skid_threshold:
			jump_sideFlip(delta)
		else: jump_single(delta)
	elif (move_state == MoveState.TURN_AROUND):
		jump_sideFlip(delta)


func get_grip() -> float:
	if !is_on_floor(): return grip_air
	for i in get_slide_collision_count():
		var c := get_slide_collision(i)
		if c.get_normal().dot(up_direction) < 0.7:
			continue  # wall or ceiling, skip
		var body := c.get_collider()
		if body == null:
			continue
		var mat = body.get("physics_material_override")  # Static/Rigid bodies
		if mat == null:
			mat = body.get("physics_material")           # GridMap
		if mat is PhysicsMaterial:
			return mat.friction
		return DEFAULT_GRIP
	return DEFAULT_GRIP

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
		$AnimationPlayer.play("Bunny-Version-1/death")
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
	$AnimationPlayer.play("Bunny-Version-1/jump_simple_up")
	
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
	if Input.is_action_just_pressed("jump") and is_on_floor():
		move_state = MoveState.NORMAL
		jumping = true
		$Sound_Jump.play()
		jump_init_speed = velocity.slide(Vector3.UP).length() * 0.25 + 4.0 #change the 42.0 if it's a double jump
		
		velocity = velocity.slide(Vector3.UP)
		velocity += jump_init_speed * up_direction
		$AnimationPlayer.play("Bunny-Version-1/jump_simple_up")
	# rising higher when holding jump after initial jump
	elif Input.is_action_pressed("jump") and jumping and !falling:
		jump_init_speed = clamp(jump_init_speed-jump_speed_deceleration*delta, 0.0, jump_init_speed)
		velocity += jump_init_speed*delta * up_direction
	# releasing jump during the jump-rising
	elif jumping and !falling:
			velocity.y = move_toward(velocity.y, 0, velocity.y*(jump_release_deceleration-1)/jump_release_deceleration*delta)

func jump_sideFlip(_delta: float):
	# TODO: change code to not scale with horizontal speed and instaed be a set jump height
	if Input.is_action_just_pressed("jump") and is_on_floor():
		move_state = MoveState.NORMAL
		jumping = true
		$Sound_Jump.play()
		jump_init_speed = velocity.slide(Vector3.UP).length() * 0.25 + 8.0 #change the 42.0 if it's a double jump
		
		velocity = velocity.slide(Vector3.UP)
		velocity += jump_init_speed * up_direction
		$AnimationPlayer.play("Bunny-Version-1/jump_sideFlip")
		var input_dir := Input.get_vector("left", "right", "forward", "backward")
		var direction := (camera_controller.transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()

		rotation.y = rotate_toward(rotation.y,forward_direction.signed_angle_to(direction, Vector3.UP), PI*2)
		var velocity_v = velocity.project(Vector3.UP)
		#var velocity_h = velocity.slide(Vector3.UP)
		velocity = velocity_v + Vector3.FORWARD.rotated(Vector3.UP, Vector3.FORWARD.signed_angle_to(direction, Vector3.UP)) * 3.0 # 3.0 := side_flip_horizontal_speed

func _on_animation_player_animation_finished(anim_name: StringName) -> void:
	if anim_name == "Bunny-Version-1/skid_to_turnAround":
		move_state = MoveState.NORMAL
	if anim_name == "Bunny-Version-1/skid_to_idle":
		move_state = MoveState.NORMAL
	if anim_name == "Bunny-Version-1/death":
		get_tree().paused = false
		get_tree().change_scene_to_file("res://Scenes/menus/menu_game_over.tscn")
