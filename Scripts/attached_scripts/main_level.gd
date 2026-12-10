extends Node3D
@onready var enemies: Node3D = $Enemies
@onready var num_enemies := enemies.get_children().size()

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	preload("res://Scenes/menus/menu_win.tscn")
	GlobalScript.enemies = num_enemies
	$AudioStreamPlayer.play()

func win():
	get_tree().change_scene_to_file("res://Scenes/menus/menu_win.tscn")
