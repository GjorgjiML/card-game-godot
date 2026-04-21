extends Control

@onready var full_screen_check_box: CheckBox = %FullScreenCheckBox
@onready var music_h_slider: HSlider = %MusicHSlider
@onready var sfxh_slider: HSlider = %SFXHSlider

var _music_bus_idx: int
var _sfx_bus_idx: int


func _ready() -> void:
	_music_bus_idx = AudioServer.get_bus_index("Music")
	_sfx_bus_idx = AudioServer.get_bus_index("SFX")

	music_h_slider.value = db_to_linear(AudioServer.get_bus_volume_db(_music_bus_idx))
	sfxh_slider.value = db_to_linear(AudioServer.get_bus_volume_db(_sfx_bus_idx))

	full_screen_check_box.button_pressed = (
		get_window().mode == Window.MODE_FULLSCREEN
		or get_window().mode == Window.MODE_EXCLUSIVE_FULLSCREEN
	)


func _on_music_h_slider_value_changed(value: float) -> void:
	AudioServer.set_bus_volume_db(_music_bus_idx, linear_to_db(value))


func _on_sfx_h_slider_value_changed(value: float) -> void:
	AudioServer.set_bus_volume_db(_sfx_bus_idx, linear_to_db(value))


func _on_full_screen_check_box_toggled(value: bool) -> void:
	get_window().mode = (
		Window.MODE_EXCLUSIVE_FULLSCREEN if value else Window.MODE_WINDOWED
	)


func _on_exit_button_pressed() -> void:
	queue_free()
