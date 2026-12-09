extends Control

func _ready() -> void:
	if !SoundManager.get_node("Music_TitleScreen").playing:
		SoundManager.play_music_titleScreen()
	preload("res://Scenes/levels/main_level.tscn")

func _on_button_dev_pressed() -> void:
	SoundManager.play_sound_ButtonPress()
	SoundManager.stop_music_titleScreen()
	get_tree().change_scene_to_file("res://Scenes/levels/main_level.tscn")


func _on_button_back_to_title_pressed() -> void:
	SoundManager.play_sound_ButtonPress()
	SoundManager.stop_music_titleScreen()
	get_tree().change_scene_to_file("res://Scenes/menus/menu_title.tscn")
