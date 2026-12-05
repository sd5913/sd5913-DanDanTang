extends RefCounted

const HOLD_TICKS := 12000
const RETURN_TICKS := 1000
const BOARDING_WINDOW := 3000
const BOARD_TICKS := 300
const BOARD_RADIUS := 1.25
const HOLD_RADIUS := 5.0
const SIGNAL_RADIUS := 1.5
const DEMON_DELAY := 18000
const LEGACY_DEMON_DELAY := 30000
const WARNING_TICKS := 500
const PIONEERS := 14
const MAIN_WAVE := 46

var s: Dictionary = {}

func reset(map_id: String) -> void:
	s = {"version":1,"map_id":map_id,"event_id":"","flight":"IDLE","landing":[],
		"attempt":0,"first_signal":-1,"first_attempt":-1,"grace_end":-1,
		"revoked":false,"delay_applied":false,"camp_tick":-1,"due":-1,
		"demon":"WAIT","warning_cell":[],"warning_tick":-1,
		"hold":0,"outside":0,"window_end":-1,"board":0}

static func _clock(value:Variant,minimum:int,maximum:int=9007199254740991) -> bool:
	return typeof(value) in [TYPE_INT,TYPE_FLOAT] and value>=minimum and value<=maximum and float(value)==floor(float(value))

static func _cell(value:Variant) -> bool:
	return value is Array and value.size()==2 and _clock(value[0],0,63) and _clock(value[1],0,127)

static func validate_snapshot(data:Dictionary,map_id:String) -> bool:
	if data.get("version",1)!=1 or map_id.is_empty() or data.get("map_id")!=map_id: return false
	if data.get("flight") not in ["IDLE","CALLED","DEFENDING","BOARDING_WINDOW","ABORTED","COMMIT"] or data.get("demon") not in ["WAIT","WARNING","LANDING","LANDED"]: return false
	for key in ["first_signal","first_attempt","grace_end","camp_tick","due","warning_tick","window_end"]:
		if not _clock(data.get(key),-1): return false
	for key in ["attempt","hold","outside","board"]:
		if not _clock(data.get(key),0): return false
	if not data.get("revoked") is bool or not data.get("delay_applied") is bool: return false
	if data.has("retry_entrance_at") and not _clock(data.retry_entrance_at,0): return false
	if not data.get("warning_cell") is Array or not data.get("landing") is Array: return false
	if not data.warning_cell.is_empty() and not _cell(data.warning_cell): return false
	if (data.camp_tick<0)!=(data.due<0) or data.board>BOARD_TICKS or data.hold>HOLD_TICKS or data.outside>RETURN_TICKS: return false
	if data.has("camp_base_due"):
		if data.camp_tick < 0 or not _clock(data.camp_base_due, data.camp_tick + DEMON_DELAY, data.camp_tick + DEMON_DELAY):
			return false
	if data.demon!="WAIT" and (data.warning_tick<0 or data.due<0): return false
	if data.flight=="IDLE":
		return data.get("event_id")=="" and data.landing.is_empty() and data.attempt==0 and data.first_signal==-1
	if data.get("event_id")!=map_id+"/radio" or not _cell(data.landing): return false
	if data.flight=="CALLED": return data.attempt==0 and data.first_signal==-1
	if data.attempt<1 or data.first_attempt!=1 or data.first_signal<0 or data.grace_end!=data.first_signal+HOLD_TICKS+BOARDING_WINDOW: return false
	if data.flight in ["BOARDING_WINDOW","COMMIT"] and (data.hold!=HOLD_TICKS or data.window_end<0): return false
	return data.flight!="COMMIT" or data.board==BOARD_TICKS

func radio(landing: Array) -> bool:
	if not s.event_id.is_empty() or landing.size() != 2:
		return false
	s.event_id = str(s.map_id) + "/radio"
	s.landing = landing.duplicate()
	s.flight = "CALLED"
	return true

func can_signal() -> bool:
	return s.flight == "CALLED" or s.flight == "ABORTED"

func signal_flare(tick: int) -> bool:
	if not can_signal():
		return false
	s.attempt += 1
	s.flight = "DEFENDING"
	s.erase("abort_reason")
	s.hold = 0
	s.outside = 0
	s.board = 0
	if s.first_signal < 0:
		s.first_signal = tick
		s.first_attempt = s.attempt
		s.grace_end = tick + HOLD_TICKS + BOARDING_WINDOW
		_update_due()
	return true

func _update_due() -> void:
	if s.camp_tick < 0:
		return
	# Older active maps promised the original deadline. Keep that baseline even after signal or abort.
	var base_due := int(s.get("camp_base_due", int(s.camp_tick) + LEGACY_DEMON_DELAY))
	s.due = base_due
	if s.demon == "WAIT" and not s.revoked and s.first_attempt == s.attempt and s.first_signal >= 0 and s.first_signal < base_due and s.grace_end > base_due:
		s.due = s.grace_end
		s.delay_applied = true

func abandon_flight(reason: String = "manual") -> void:
	if s.flight not in ["DEFENDING","BOARDING_WINDOW"]:
		return
	if s.attempt == s.first_attempt:
		s.revoked = true
	s.flight = "ABORTED"
	s.abort_reason = reason
	s.hold = 0
	s.board = 0
	_update_due()

func camp_fell(tick: int) -> void:
	if s.camp_tick == -1:
		s.camp_tick = tick
		s.camp_base_due = tick + DEMON_DELAY
		_update_due()

# Effects are requested exactly on transitions. Combat runs before this step.
func step(tick: int, distance: float, wounded: bool, alive: bool, boarding: bool) -> Array[String]:
	var effects: Array[String] = []
	if not alive:
		effects.append("death")
		return effects
	if s.flight == "DEFENDING":
		if distance <= HOLD_RADIUS:
			s.outside = 0
			s.hold += 1
			if s.hold >= HOLD_TICKS:
				s.flight = "BOARDING_WINDOW"
				s.window_end = tick + BOARDING_WINDOW
				effects.append("arrived")
		else:
			s.outside += 1
			if s.outside >= RETURN_TICKS:
				abandon_flight("left_area")
				effects.append("aborted")
	elif s.flight == "BOARDING_WINDOW":
		if tick >= s.window_end:
			abandon_flight("missed_window")
			effects.append("aborted")
		elif boarding and distance <= BOARD_RADIUS and not wounded:
			s.board += 1
			if s.board >= BOARD_TICKS:
				s.flight = "COMMIT"
				effects.append("extract")
				return effects
		else:
			s.board = 0
	if s.demon == "WAIT" and s.due >= 0 and tick >= s.due:
		s.demon = "WARNING"
		s.warning_tick = tick
		effects.append("warning")
	elif s.demon == "WARNING" and tick >= int(s.warning_tick) + WARNING_TICKS:
		s.demon = "LANDING"
		effects.append("demon")
	return effects

func confirm_demon_birth() -> void:
	if s.demon=="LANDING": s.demon="LANDED"
