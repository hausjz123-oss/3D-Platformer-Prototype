extends Control

func _ready() -> void:
	hide()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		$Settings_Menu.hide()
		toggle_pause()

func toggle_pause() -> void:
	var next_paused := !get_tree().paused
	get_tree().paused = next_paused
	visible = next_paused


func _on_button_continue_pressed() -> void:
	get_tree().paused = false
	hide()


func _on_button_settings_pressed() -> void:
	$Settings_Menu.show()


func _on_button_quit_pressed() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file("res://Scenes/menus/menu_title.tscn")


func _on_button_cancel_pressed() -> void:
	$Settings_Menu.hide()
