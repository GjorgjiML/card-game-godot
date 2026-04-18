extends Node3D

const CARD_SCENE := preload("res://scenes/card_3d.tscn")
const HAND_SIZE := 5
const MAX_SLOTS := 3
const MAX_SPECIALS_PER_TURN := 3

@onready var camera: Camera3D = $Camera3D
@onready var player_hand: Node3D = $PlayerHand
@onready var played: Node3D = $Played

@onready var slots: Array = [
	$Mat/Slot1,
	$Mat/Slot2,
	$Mat/Slot3,
]

@onready var hint_label: Label = $UILayer/HintLabel
@onready var status_label: Label = $UILayer/StatusLabel
@onready var deal_button: Button = $UILayer/ButtonRow/DealButton
@onready var end_button: Button = $UILayer/ButtonRow/EndTurnButton

var _deck: Array = []           # Array of {rank:int, suit:int}
var _hand: Array = []           # Card3D instances (untyped to avoid strict issues)
var _played_cards: Array = []   # Card3D instances in play order
var _selected: Node = null
var _selected_base_y: float = 0.0
var _state: String = "idle"
var _turn_score: int = 0
var _hover: Node = null
var _hover_base_y: float = 0.0


# --- Setup ---

func _ready() -> void:
	_setup_camera()
	deal_button.pressed.connect(_on_deal_pressed)
	end_button.pressed.connect(_on_end_turn_pressed)
	_set_state("idle")
	hint_label.text = (
		"Click a card in your hand, then click a slot on the mat. "
		+ "Up to 3 cards per turn (max 3 specials). Same suit twice in a row = +suit bonus. "
		+ "Suit values: ♠=4 ♦=3 ♥=2 ♣=1.   A 7 will never come right after a 6."
	)
	status_label.text = "Press Deal to draw your hand."


func _setup_camera() -> void:
	camera.current = true
	# Mostly top-down view, tilted ~40% toward the player seat (+Z).
	# Pitch is ~55° down from horizontal so the mat reads top-down,
	# while still angled enough to see the hand fan in front of the player.
	camera.global_position = Vector3(0.0, 2.45, 1.20)
	camera.look_at(Vector3(0.0, 0.78, 0.0), Vector3.UP)
	camera.fov = 60.0
	camera.near = 0.02


func _set_state(s: String) -> void:
	_state = s
	match s:
		"idle":
			deal_button.disabled = false
			deal_button.text = "Deal"
			end_button.disabled = true
		"playing":
			deal_button.disabled = true
			end_button.disabled = false
		"ended":
			deal_button.disabled = false
			deal_button.text = "New Hand"
			end_button.disabled = true


# --- Deck building ---

func _build_and_shuffle_deck() -> void:
	_deck.clear()
	for r in range(1, 14):
		for s in 4:
			_deck.append({"rank": r, "suit": s})
	_deck.shuffle()
	_enforce_no_six_then_seven()


## Guarantees: nowhere in the deck is a 6 immediately followed by a 7.
## After the initial shuffle, repeatedly find any (6, 7) adjacent pair and
## swap the offending 7 with a later non-7 card. A handful of passes is more
## than enough for a 52-card deck (worst case ~16 violations).
func _enforce_no_six_then_seven() -> void:
	var max_passes := 12
	for _p in max_passes:
		var swapped := false
		var i := 0
		while i < _deck.size() - 1:
			if _deck[i].rank == 6 and _deck[i + 1].rank == 7:
				var found := false
				for j in range(i + 2, _deck.size()):
					if _deck[j].rank != 7:
						var tmp = _deck[i + 1]
						_deck[i + 1] = _deck[j]
						_deck[j] = tmp
						found = true
						swapped = true
						break
				if not found:
					# Try earlier in the deck (pre-i) as a fallback.
					for j in range(0, i):
						if _deck[j].rank != 7 and (j == 0 or _deck[j - 1].rank != 6):
							var tmp = _deck[i + 1]
							_deck[i + 1] = _deck[j]
							_deck[j] = tmp
							swapped = true
							break
			i += 1
		if not swapped:
			return


# --- Round flow ---

func _on_deal_pressed() -> void:
	if _state == "playing":
		return
	_clear_table()
	_build_and_shuffle_deck()
	for _i in HAND_SIZE:
		var d = _deck.pop_back()
		var card := CARD_SCENE.instantiate()
		player_hand.add_child(card)
		card.set_card(int(d.rank), int(d.suit))
		card.set_face_up(true)
		_hand.append(card)
	_layout_hand()
	_turn_score = 0
	_set_state("playing")
	_update_status()


func _on_end_turn_pressed() -> void:
	if _state != "playing":
		return
	_set_state("ended")
	if _played_cards.is_empty():
		status_label.text = "Turn ended. No cards played — score 0. Press 'New Hand' to deal."
	else:
		status_label.text = "Turn ended. Score: %d. Press 'New Hand' to deal." % _turn_score


func _clear_table() -> void:
	for c in player_hand.get_children():
		c.queue_free()
	for c in played.get_children():
		c.queue_free()
	_hand.clear()
	_played_cards.clear()
	_selected = null
	_hover = null


func _layout_hand() -> void:
	var n: int = _hand.size()
	if n == 0:
		return
	for i in n:
		var c: Node3D = _hand[i]
		var t: float = float(i) - float(n - 1) * 0.5
		# Cards stand up nearly vertical and tip back toward the player (+Z),
		# so the face is visible only to YOU and hidden from the opponent.
		# Slight Y-yaw + Z-roll fan, and outer cards inch forward for the fan curve.
		c.position = Vector3(0.115 * t, 0.0, abs(t) * 0.006)
		c.rotation = Vector3(
			deg_to_rad(70.0),         # tilt back toward player
			deg_to_rad(7.0 * t),      # yaw spread
			deg_to_rad(6.0 * t),      # fan roll
		)


# --- Click handling ---

func _unhandled_input(event: InputEvent) -> void:
	if _state != "playing":
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_handle_click(get_viewport().get_mouse_position())


func _process(_delta: float) -> void:
	if _state != "playing":
		_set_hover(null)
		return
	var c: Node = _ray_pick_card(get_viewport().get_mouse_position())
	if c != null and c.get_parent() == player_hand and c != _selected:
		_set_hover(c)
	else:
		_set_hover(null)


func _handle_click(screen_pos: Vector2) -> void:
	var card: Node = _ray_pick_card(screen_pos)
	if card != null and card.get_parent() == player_hand:
		_select_card(card)
		return
	var slot_idx: int = _ray_pick_slot(screen_pos)
	if slot_idx >= 0 and _selected != null:
		_play_to_slot(_selected, slot_idx)


func _select_card(card: Node) -> void:
	if _selected == card:
		return
	if _selected != null and is_instance_valid(_selected):
		_selected.position.y = _selected_base_y
	if _hover == card:
		_set_hover(null)
	_selected = card
	_selected_base_y = card.position.y
	var tw := create_tween()
	tw.tween_property(card, "position:y", _selected_base_y + 0.07, 0.14)


func _set_hover(card: Node) -> void:
	if _hover == card:
		return
	if _hover != null and is_instance_valid(_hover) and _hover != _selected:
		var tw0 := create_tween()
		tw0.tween_property(_hover, "position:y", _hover_base_y, 0.10)
	_hover = card
	if card == null:
		return
	_hover_base_y = card.position.y
	var tw := create_tween()
	tw.tween_property(card, "position:y", _hover_base_y + 0.035, 0.10)


func _play_to_slot(card: Node, slot_idx: int) -> void:
	# Slot already used?
	for c in _played_cards:
		if c.get_meta("slot", -1) == slot_idx:
			return
	# Slot cap.
	if _played_cards.size() >= MAX_SLOTS:
		return
	# Special-card cap.
	if card.is_special() and _count_specials_played() >= MAX_SPECIALS_PER_TURN:
		status_label.text = "You can play at most %d special cards per turn." % MAX_SPECIALS_PER_TURN
		return

	_selected = null
	_hand.erase(card)
	card.set_meta("slot", slot_idx)
	card.set_meta("play_order", _played_cards.size())
	_played_cards.append(card)

	var slot: Marker3D = slots[slot_idx]
	var target: Vector3 = slot.global_position

	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(card, "global_position", target, 0.32).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(card, "rotation", Vector3.ZERO, 0.32)
	await tw.finished

	card.reparent(played)
	_layout_hand()
	_score_card(card)
	_update_status()


# --- Scoring ---

func _score_card(card: Node) -> void:
	var v: int = card.point_value()
	var bonus: int = 0
	var idx: int = _played_cards.size() - 1
	if idx > 0:
		var prev: Node = _played_cards[idx - 1]
		# Same-suit consecutive: extra suit-value bonus on this card.
		if prev.suit == card.suit:
			bonus = card.suit_value()
	_turn_score += v + bonus


func _count_specials_played() -> int:
	var n := 0
	for c in _played_cards:
		if c.is_special():
			n += 1
	return n


func _update_status() -> void:
	var n: int = _played_cards.size()
	var specials: int = _count_specials_played()
	var last_info: String = ""
	if n > 0:
		var last: Node = _played_cards[n - 1]
		var ability: String = last.ability_name()
		if ability != "":
			last_info = "   Last: %s" % ability
	status_label.text = "Cards: %d/%d   Specials: %d/%d   Score: %d%s" % [
		n, MAX_SLOTS, specials, MAX_SPECIALS_PER_TURN, _turn_score, last_info,
	]


# --- Picking ---

func _ray_pick_card(screen_pos: Vector2) -> Node:
	var w3 := get_world_3d()
	if w3 == null:
		return null
	var space := w3.direct_space_state
	var from := camera.project_ray_origin(screen_pos)
	var to := from + camera.project_ray_normal(screen_pos) * 25.0
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 2
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return null
	return hit.get("collider") as Node


## Project the mouse ray to the mat plane and return the index of the closest
## slot within range, or -1.
func _ray_pick_slot(screen_pos: Vector2) -> int:
	var origin := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	if absf(dir.y) < 0.0001:
		return -1
	var first_slot: Marker3D = slots[0]
	var plane_y: float = first_slot.global_position.y
	var t: float = (plane_y - origin.y) / dir.y
	if t < 0.0:
		return -1
	var hit_point: Vector3 = origin + dir * t
	var hit2: Vector2 = Vector2(hit_point.x, hit_point.z)
	var best: int = -1
	var best_d: float = 0.27   # max click radius around a slot center
	for i in slots.size():
		var s: Marker3D = slots[i]
		var sp: Vector2 = Vector2(s.global_position.x, s.global_position.z)
		var d: float = hit2.distance_to(sp)
		if d < best_d:
			best_d = d
			best = i
	return best


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_R:
		if _state != "playing":
			_on_deal_pressed()
