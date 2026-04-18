extends StaticBody3D

## A standard playing card with suit + rank.
## Suit indexes follow the project tier:
##   0 = Club (♣, value 1)
##   1 = Heart (♥, value 2)
##   2 = Diamond (♦, value 3)
##   3 = Spade (♠, value 4)

const SUIT_SYMBOLS := ["♣", "♥", "♦", "♠"]
const SUIT_VALUES := [1, 2, 3, 4]
const SPECIAL_NAMES := {
	1: "Ace — Golden Shark",
	11: "Jack — Shuffle",
	12: "Queen — Mind Bender",
	13: "King — Royal Decree",
}

@export var rank: int = 1   # 1=A, 2..10, 11=J, 12=Q, 13=K
@export var suit: int = 0   # 0..3 (Club..Spade)
@export var face_up: bool = true

@onready var _label: Label3D = $Label3D
@onready var _back: MeshInstance3D = $Back


func _ready() -> void:
	_apply()


func set_card(p_rank: int, p_suit: int) -> void:
	rank = clampi(p_rank, 1, 13)
	suit = clampi(p_suit, 0, 3)
	_apply()


func set_face_up(v: bool) -> void:
	face_up = v
	_apply()


func suit_value() -> int:
	return SUIT_VALUES[suit]


func is_special() -> bool:
	return rank == 1 or rank >= 11


## Point value used by the game logic:
##   2..10  -> rank + suit_value
##   J/Q/K  -> 10 + suit_value
##   A      -> 12 + suit_value
func point_value() -> int:
	var base: int
	if rank == 1:
		base = 12
	elif rank >= 11:
		base = 10
	else:
		base = rank
	return base + suit_value()


func ability_name() -> String:
	if SPECIAL_NAMES.has(rank):
		return SPECIAL_NAMES[rank]
	return ""


func _apply() -> void:
	if _label:
		_label.text = _rank_text() + SUIT_SYMBOLS[suit]
		_label.modulate = _label_color()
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


func _label_color() -> Color:
	# Hearts and Diamonds in red; Clubs and Spades in dark navy.
	if suit == 1 or suit == 2:
		return Color(0.85, 0.10, 0.12, 1)
	return Color(0.08, 0.08, 0.18, 1)
