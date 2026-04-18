extends StaticBody3D

## Standard playing card 1..13. 1=A, 11=J, 12=Q, 13=K. 10/J/Q/K all worth 10 in blackjack.
@export var rank: int = 1
@export var face_up: bool = true

@onready var _label: Label3D = $Label3D
@onready var _back: MeshInstance3D = $Back


func _ready() -> void:
	_apply()


func set_rank(value: int) -> void:
	rank = clampi(value, 1, 13)
	_apply()


func set_face_up(v: bool) -> void:
	face_up = v
	_apply()


func _apply() -> void:
	if _label:
		_label.text = _rank_text()
		_label.visible = face_up
	if _back:
		_back.visible = not face_up


func _rank_text() -> String:
	match rank:
		1:
			return "A"
		11:
			return "J"
		12:
			return "Q"
		13:
			return "K"
		_:
			return str(rank)
