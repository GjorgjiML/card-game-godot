extends Control


func _on_start_button_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/main_3d.tscn")


func _on_exit_button_pressed() -> void:
	get_tree().quit()


func _on_options_button_pressed() -> void:
	var settings_menu :Node = preload("res://scenes/UI/OptionsScreen/options_screen.tscn").instantiate()
	add_child(settings_menu)
