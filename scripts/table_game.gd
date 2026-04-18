extends Node3D

const CARD_SCENE := preload("res://scenes/card_3d.tscn")
const CARD_SPACING := 0.18
const CARD_LIFT := 0.0015

@onready var camera: Camera3D = $Camera3D
@onready var player_hand: Node3D = $PlayerHand
@onready var dealer_hand: Node3D = $DealerHand
@onready var deck_visual: Node3D = $Deck
@onready var discard: Node3D = $Discard

@onready var deck_marker: Marker3D = $Table/DeckMarker
@onready var player_slot: Marker3D = $Table/PlayerSlot
@onready var dealer_slot: Marker3D = $Table/DealerSlot

@onready var hint_label: Label = $UILayer/HintLabel
@onready var status_label: Label = $UILayer/StatusLabel
@onready var hit_button: Button = $UILayer/ButtonRow/HitButton
@onready var stand_button: Button = $UILayer/ButtonRow/StandButton
@onready var deal_button: Button = $UILayer/ButtonRow/DealButton

var _deck: Array[int] = []
var _player_cards: Array = []
var _dealer_cards: Array = []
var _state: String = "idle"
var _hover_card: Node3D = null
var _hover_base_y: float = 0.0


func _ready() -> void:
	_setup_camera()
	_build_deck_visual()
	hit_button.pressed.connect(_on_hit_pressed)
	stand_button.pressed.connect(_on_stand_pressed)
	deal_button.pressed.connect(_on_deal_pressed)
	_set_state("idle")
	hint_label.text = "Blackjack — beat the dealer without going over 21. Aces = 11 or 1, J/Q/K = 10. Hover your cards to lift them; press Deal to start."
	status_label.text = "Press Deal to start a hand."


func _setup_camera() -> void:
	camera.current = true
	# Seated POV — eye height above the player edge of the table.
	camera.global_position = Vector3(0.0, 1.30, 1.05)
	camera.look_at(Vector3(0.0, 0.78, -0.10), Vector3.UP)
	camera.fov = 56.0
	camera.near = 0.05


func _build_deck_visual() -> void:
	# A small stack of red-backed cards next to the dealer.
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(0.24, 0.018, 0.34)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.07, 0.08)
	mat.roughness = 0.55
	for i in 8:
		var m := MeshInstance3D.new()
		m.mesh = box_mesh
		m.material_override = mat
		deck_visual.add_child(m)
		m.global_position = deck_marker.global_position + Vector3(0, i * 0.019, 0)


func _set_state(s: String) -> void:
	_state = s
	match s:
		"idle":
			hit_button.disabled = true
			stand_button.disabled = true
			deal_button.disabled = false
			deal_button.text = "Deal"
		"dealing":
			hit_button.disabled = true
			stand_button.disabled = true
			deal_button.disabled = true
		"player":
			hit_button.disabled = false
			stand_button.disabled = false
			deal_button.disabled = true
		"dealer":
			hit_button.disabled = true
			stand_button.disabled = true
			deal_button.disabled = true
		"ended":
			hit_button.disabled = true
			stand_button.disabled = true
			deal_button.disabled = false
			deal_button.text = "New Hand"


# --- Deck ---

func _build_deck() -> void:
	_deck.clear()
	# 4 suits × ranks 1..13 (A,2..10,J,Q,K)
	for r in range(1, 14):
		for _suit in 4:
			_deck.append(r)
	_deck.shuffle()


# --- Round flow ---

func _on_deal_pressed() -> void:
	if _state == "player" or _state == "dealing" or _state == "dealer":
		return
	_set_state("dealing")
	_clear_hands()
	_build_deck()

	await _deal_card(_player_cards, player_hand, player_slot, true)
	await _deal_card(_dealer_cards, dealer_hand, dealer_slot, true)
	await _deal_card(_player_cards, player_hand, player_slot, true)
	await _deal_card(_dealer_cards, dealer_hand, dealer_slot, false)

	var p := _hand_total(_player_cards)
	if p == 21:
		_reveal_dealer()
		var d := _hand_total(_dealer_cards)
		if d == 21:
			_end_round("Push — both have blackjack (21).")
		else:
			_end_round("Blackjack! You win with 21.")
		return
	_set_state("player")
	_update_status()


func _on_hit_pressed() -> void:
	if _state != "player":
		return
	_set_state("dealing")
	await _deal_card(_player_cards, player_hand, player_slot, true)
	var t := _hand_total(_player_cards)
	if t > 21:
		_reveal_dealer()
		_end_round("Bust! You went over with %d. Dealer wins." % t)
	elif t == 21:
		await _dealer_play()
	else:
		_set_state("player")
		_update_status()


func _on_stand_pressed() -> void:
	if _state != "player":
		return
	await _dealer_play()


func _dealer_play() -> void:
	_set_state("dealer")
	_reveal_dealer()
	_update_status()
	while _hand_total(_dealer_cards) < 17:
		await get_tree().create_timer(0.6).timeout
		await _deal_card(_dealer_cards, dealer_hand, dealer_slot, true)
		_update_status()
	var p := _hand_total(_player_cards)
	var d := _hand_total(_dealer_cards)
	var msg := "You: %d   Dealer: %d. " % [p, d]
	if d > 21:
		msg += "Dealer busts — you win!"
	elif p > d:
		msg += "You win!"
	elif p < d:
		msg += "Dealer wins."
	else:
		msg += "Push."
	_end_round(msg)


func _end_round(msg: String) -> void:
	status_label.text = msg
	_set_state("ended")


# --- Helpers ---

func _clear_hands() -> void:
	for c in player_hand.get_children():
		c.queue_free()
	for c in dealer_hand.get_children():
		c.queue_free()
	for c in discard.get_children():
		c.queue_free()
	_player_cards.clear()
	_dealer_cards.clear()
	_hover_card = null


func _deal_card(arr: Array, hand_node: Node3D, slot: Marker3D, face_up: bool) -> void:
	if _deck.is_empty():
		_build_deck()
	var rank: int = _deck.pop_back()
	var card: Node3D = CARD_SCENE.instantiate()
	hand_node.add_child(card)
	card.set_rank(rank)
	card.set_face_up(face_up)
	arr.append(card)

	var idx := arr.size() - 1
	var start := deck_marker.global_position + Vector3(0, 0.18 + idx * 0.005, 0)
	var target := slot.global_position + Vector3((idx - 1) * CARD_SPACING, 0.005 + idx * CARD_LIFT, 0)

	card.global_position = start
	card.rotation = Vector3(0, deg_to_rad(-25.0), 0)

	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(card, "global_position", target, 0.36).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(card, "rotation", Vector3.ZERO, 0.36)
	await tw.finished
	await get_tree().create_timer(0.06).timeout


func _card_value(rank: int) -> int:
	if rank == 1:
		return 11
	if rank >= 10:
		return 10
	return rank


func _hand_total(arr: Array) -> int:
	var total := 0
	var aces := 0
	for c in arr:
		var r: int = c.rank
		total += _card_value(r)
		if r == 1:
			aces += 1
	while total > 21 and aces > 0:
		total -= 10
		aces -= 1
	return total


func _visible_dealer_total() -> int:
	var visible: Array = []
	for c in _dealer_cards:
		if c.face_up:
			visible.append(c)
	return _hand_total(visible)


func _reveal_dealer() -> void:
	for c in _dealer_cards:
		c.set_face_up(true)


func _update_status() -> void:
	var p := _hand_total(_player_cards)
	if _state == "player":
		var dv := _visible_dealer_total()
		status_label.text = "Your hand: %d   Dealer shows: %d" % [p, dv]
	else:
		var d := _hand_total(_dealer_cards)
		status_label.text = "Your hand: %d   Dealer: %d" % [p, d]


# --- Card hover (interaction with cards in hand) ---

func _process(_delta: float) -> void:
	if _state != "player":
		_clear_hover()
		return
	var c := _ray_pick_card(get_viewport().get_mouse_position())
	if c != null and c.get_parent() == player_hand:
		_set_hover(c)
	else:
		_clear_hover()


func _set_hover(card: Node3D) -> void:
	if _hover_card == card:
		return
	_clear_hover()
	_hover_card = card
	_hover_base_y = card.position.y
	var tw := create_tween()
	tw.tween_property(card, "position:y", _hover_base_y + 0.05, 0.12)


func _clear_hover() -> void:
	if _hover_card == null:
		return
	if is_instance_valid(_hover_card):
		var tw := create_tween()
		tw.tween_property(_hover_card, "position:y", _hover_base_y, 0.12)
	_hover_card = null


func _ray_pick_card(screen_pos: Vector2) -> Node3D:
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
	return hit.get("collider") as Node3D


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_R:
		if _state == "ended" or _state == "idle":
			_on_deal_pressed()
