extends Node3D

@export var enemies : Array[CharacterBody3D]
var kills := 0
@export var door : Node3D

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(delta: float) -> void:
	#print(kills)
	#print(enemies.size())
	pass

func inc():
	kills += 1
	if (kills >= enemies.size()):
		print("yay")
		if door: door.open()
