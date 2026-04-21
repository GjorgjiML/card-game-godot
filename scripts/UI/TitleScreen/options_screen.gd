extends Control

@onready var full_screen_check_box: CheckBox = %FullScreenCheckBox
@onready var music_h_slider: HSlider = %MusicHSlider
@onready var sfxh_slider: HSlider = %SFXHSlider


func _ready() -> void:
	full_screen_check_box.button_pressed = (
		get_window().mode == Window.MODE_FULLSCREEN
		or get_window().mode == Window.MODE_EXCLUSIVE_FULLSCREEN
	)


func _on_full_screen_check_box_toggled(value: bool) -> void:
	get_window().mode = (
		Window.MODE_EXCLUSIVE_FULLSCREEN if value else Window.MODE_WINDOWED
	)


func _on_exit_button_pressed() -> void:
	queue_free()
