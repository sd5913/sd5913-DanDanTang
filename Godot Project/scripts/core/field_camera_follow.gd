extends RefCounted

const HALF_LIFE_SECONDS := 0.050
const MAX_PLANAR_LAG := 0.45

var base_position := Vector3.INF
var _was_paused := false
var _previous_target := Vector2.ZERO


func reset(rendered_actor: Vector3) -> void:
	base_position = rendered_actor
	_previous_target = Vector2(rendered_actor.x, rendered_actor.z)
	_was_paused = false


func smooth_follow(rendered_actor: Vector3, delta: float, paused: bool) -> Vector3:
	if not base_position.is_finite():
		reset(rendered_actor)
	var target := Vector2(rendered_actor.x, rendered_actor.z)
	var previous_base := Vector2(base_position.x, base_position.z)
	var lag := previous_base - target
	# Integrate the damped camera against linear target travel between draws.
	# The rendered actor is already interpolated by Main.
	if delta > 0.0 and not paused and not _was_paused:
		var exponent := log(2.0) * delta / HALF_LIFE_SECONDS
		var decay := exp(-exponent)
		var travel_weight := (1.0 - decay) / exponent if exponent > 0.000001 else 1.0
		lag = (previous_base - _previous_target) * decay - (target - _previous_target) * travel_weight
	lag = lag.limit_length(MAX_PLANAR_LAG)
	base_position = rendered_actor + Vector3(lag.x, 0.0, lag.y)
	_previous_target = target
	_was_paused = paused
	return base_position
