extends Node

var host:Node
var target: String
var workload_detail := "--frame-capture-workload-detail" in OS.get_cmdline_user_args()
var stamps:=PackedInt64Array()
var frames:=PackedInt32Array()
var segments:=PackedByteArray()
var logic_us:=PackedInt32Array()
var entities:=PackedInt32Array()
var memory_mb:=PackedFloat32Array()
var node_count:=PackedInt32Array()
var count:=0
var last_logic:=0
var last_nav:=0
var last_combat:=0
var last_observer:=0
var last_hud:=0
var observer_us:=PackedInt32Array()
var hud_us:=PackedInt32Array()
var nav_us:=PackedInt32Array()
var combat_us:=PackedInt32Array()
var cpu_render_us:=PackedInt32Array()
var gpu_render_us:=PackedInt32Array()
var physics_us:=PackedInt32Array()
var calls:=PackedInt32Array()
var simulated_ticks:=PackedInt64Array()
var annotations:Array[Dictionary]=[]
var last_sample_tick:=-1
var cached_memory:=0.0
var cached_nodes:=0
const COMBAT_PHASES := ["forces_us","structures_us","weapons_us","recoveries_us","actors_visual_us","fx_visual_us"]
# The first four phases run inside Main's physics step. The visual phases run separately.
const RULE_PHASE_COUNT := 4
const RULE_STEP_LIMIT := 128
enum RuleStep {
	TICK, ENGINE_STEP, START_US, END_US, NAV_US, COMBAT_US,
	FORCES_US, STRUCTURES_US, WEAPONS_US, RECOVERIES_US, SIZE,
}
var last_totals:=PackedInt64Array()
var rule_samples := PackedInt64Array()
var rule_sample_count := 0
var rule_combat_id := 0
var rule_phase_totals := PackedInt64Array()
var rule_nav_total := 0
var rule_combat_total := 0
var tracked_combat:int=0
var first_physics_at:=0
var idle_at:=0
var draw_at:=0
var last_capture_end:=0
var frame_steps:=0
var field_view_us:=0
var terrain_view_us:=0
var range_view_us:=0
var minimap_view_us:=0
var presented_phase: String = ""
var presented_commit := false

func setup(owner_node:Node,destination:String) -> void:
	host=owner_node
	target=destination
	last_totals.resize(COMBAT_PHASES.size())
	rule_phase_totals.resize(RULE_PHASE_COUNT)
	rule_samples.resize(RULE_STEP_LIMIT * RuleStep.SIZE)
	grow_buffers(1500000)
	RenderingServer.viewport_set_measure_render_time(host.get_viewport().get_viewport_rid(),true)
	get_tree().physics_frame.connect(begin_physics)
	get_tree().process_frame.connect(begin_idle)
	RenderingServer.frame_pre_draw.connect(begin_draw)
	RenderingServer.frame_post_draw.connect(record_drawn_frame)

func begin_physics() -> void:
	if frame_steps==0: first_physics_at=Time.get_ticks_usec()
	frame_steps+=1

func begin_rule_step() -> int:
	var combat_id: int = host.combat.get_instance_id()
	if rule_combat_id != combat_id:
		rule_combat_id = combat_id
		if workload_detail: host.combat.profile_workload_detail = true
		for phase in RULE_PHASE_COUNT:
			rule_phase_totals[phase] = int(host.combat.metrics.get(COMBAT_PHASES[phase], 0))
	return Time.get_ticks_usec()

func record_rule_step(tick: int, started_us: int, finished_us: int) -> void:
	var offset := (rule_sample_count % RULE_STEP_LIMIT) * RuleStep.SIZE
	rule_samples[offset + RuleStep.TICK] = tick
	rule_samples[offset + RuleStep.ENGINE_STEP] = frame_steps
	rule_samples[offset + RuleStep.START_US] = started_us
	rule_samples[offset + RuleStep.END_US] = finished_us
	rule_samples[offset + RuleStep.NAV_US] = last_nav - rule_nav_total
	rule_samples[offset + RuleStep.COMBAT_US] = last_combat - rule_combat_total
	for phase in RULE_PHASE_COUNT:
		var total: int = int(host.combat.metrics.get(COMBAT_PHASES[phase], 0))
		rule_samples[offset + RuleStep.FORCES_US + phase] = total - rule_phase_totals[phase]
		rule_phase_totals[phase] = total
	rule_sample_count += 1
	rule_nav_total = last_nav
	rule_combat_total = last_combat
	last_logic += finished_us - started_us

func rule_steps_for_frame(previous_tick: int, last_tick: int) -> Dictionary:
	var expected := last_tick - previous_tick
	var overwritten := maxi(0, rule_sample_count - RULE_STEP_LIMIT)
	var complete := overwritten == 0 and rule_sample_count == expected
	var steps: Array[Dictionary] = []
	for index in range(overwritten, rule_sample_count):
		var offset := (index % RULE_STEP_LIMIT) * RuleStep.SIZE
		var tick := rule_samples[offset + RuleStep.TICK]
		var started := rule_samples[offset + RuleStep.START_US]
		var finished := rule_samples[offset + RuleStep.END_US]
		var inclusive := finished - started
		var nav := rule_samples[offset + RuleStep.NAV_US]
		var combat := rule_samples[offset + RuleStep.COMBAT_US]
		var forces := rule_samples[offset + RuleStep.FORCES_US]
		var structures := rule_samples[offset + RuleStep.STRUCTURES_US]
		var weapons := rule_samples[offset + RuleStep.WEAPONS_US]
		var recoveries := rule_samples[offset + RuleStep.RECOVERIES_US]
		complete = complete and tick == previous_tick + index + 1
		steps.append({
			"tick": tick, "engine_step": rule_samples[offset + RuleStep.ENGINE_STEP],
			"start_us": started, "end_us": finished, "main_physics_inclusive_us": inclusive,
			"navigation_and_visibility_us": nav, "combat_section_inclusive_us": combat,
			"main_minus_timed_children_us": inclusive - nav - combat,
			"forces_inclusive_us": forces, "structures_inclusive_us": structures,
			"weapons_inclusive_us": weapons, "recoveries_inclusive_us": recoveries,
			"combat_minus_timed_phases_us": combat - forces - structures - weapons - recoveries,
		})
	return {"complete": complete, "expected": expected, "overwritten": overwritten, "steps": steps}

func begin_idle() -> void:
	idle_at=Time.get_ticks_usec()

func begin_draw() -> void:
	draw_at=Time.get_ticks_usec()

func engine_intervals(previous:int,now:int) -> Dictionary:
	var tree_begin:=first_physics_at if frame_steps>0 else idle_at
	if previous>last_capture_end or last_capture_end>tree_begin or tree_begin>idle_at or idle_at>draw_at or draw_at>now:
		return {"ordered":false,"physics_steps":frame_steps}
	return {"ordered":true,"physics_steps":frame_steps,"previous_sampler_us":last_capture_end-previous,
		"before_tree_us":tree_begin-last_capture_end,"physics_tree_us":idle_at-tree_begin,
		"idle_tree_us":draw_at-idle_at,"draw_us":now-draw_at}

func record_workload_sample(tick: int, stamp: int) -> void:
	var by_kind: Dictionary[String, int] = {}
	for structure: Dictionary in host.combat.structures.by_id.values():
		var kind: String = structure["kind"]
		by_kind[kind] = int(by_kind.get(kind, 0)) + 1
	var terrain: Node = host.world.get_node_or_null("Terrain")
	var visible_veil: int = terrain.profile_visible_veil_cells() if terrain != null else 0
	var camera := host.get_viewport().get_camera_3d()
	var view := host.get_viewport().get_visible_rect()
	var onscreen_scouted := 0
	if camera != null:
		for point: Vector3 in host.combat.visuals.occlusion_targets:
			var center := point + Vector3.UP * 0.45
			if not camera.is_position_behind(center) and view.has_point(camera.unproject_position(center)):
				onscreen_scouted += 1
	var attacks_by_target: Dictionary[String, int] = {}
	for unit: Dictionary in host.combat.forces.units.values():
		var swing: Dictionary = unit["swing"]
		if float(unit["hp"]) > 0.0 and not swing.is_empty():
			var kind: String = swing["kind"]
			attacks_by_target[kind] = int(attacks_by_target.get(kind, 0)) + 1
	annotations.append({"operation": "frame workload sample", "time_us": stamp, "tick": tick,
		"map": host.run.get("map_instance_id", ""), "structures_by_kind": by_kind,
		"visible_veil_cells": visible_veil, "terrain_present": terrain != null,
		"onscreen_scouted_actor_centers": onscreen_scouted, "active_windups_by_target": attacks_by_target,
		"tower_first_fire_tick_by_id": host.combat.profile_tower_fires.duplicate()})
	host.combat.profile_tower_fires.clear()


func grow_buffers(capacity:int) -> void:
	stamps.resize(capacity)
	frames.resize(capacity)
	segments.resize(capacity)
	logic_us.resize(capacity)
	entities.resize(capacity)
	memory_mb.resize(capacity)
	node_count.resize(capacity)
	nav_us.resize(capacity)
	combat_us.resize(capacity)
	observer_us.resize(capacity)
	hud_us.resize(capacity)
	cpu_render_us.resize(capacity)
	gpu_render_us.resize(capacity)
	physics_us.resize(capacity)
	calls.resize(capacity)
	simulated_ticks.resize(capacity)

func record_drawn_frame() -> void:
	if not is_instance_valid(host): return
	if count>=stamps.size(): grow_buffers(count+100000)
	stamps[count]=Time.get_ticks_usec()
	frames[count]=Engine.get_frames_drawn()
	var committing:bool=host.hud.commit_overlay.is_visible_in_tree()
	if host.phase!=presented_phase or committing!=presented_commit:
		presented_phase=host.phase
		presented_commit=committing
		annotations.append({"time_us":stamps[count],"phase":presented_phase,"commit_visible":committing,
			"tick":host.run.get("tick",0),"map":host.run.get("map_instance_id",""),"operation":"presented phase"})
	segments[count]=1 if host.phase=="FIELD" and not host.paused_sim and host.warming_frames==0 else 0
	logic_us[count]=last_logic
	last_logic=0
	nav_us[count]=last_nav
	combat_us[count]=last_combat
	observer_us[count]=last_observer
	hud_us[count]=last_hud
	last_observer=0
	last_hud=0
	last_nav=0
	last_combat=0
	var viewport:RID=host.get_viewport().get_viewport_rid()
	cpu_render_us[count]=roundi(RenderingServer.viewport_get_measured_render_time_cpu(viewport)*1000.0)
	gpu_render_us[count]=roundi(RenderingServer.viewport_get_measured_render_time_gpu(viewport)*1000.0)
	physics_us[count]=roundi(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)*1000000.0)
	calls[count]=RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	simulated_ticks[count]=int(host.run.get("tick",0))
	if count%30==0:
		cached_nodes=int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
		cached_memory=OS.get_static_memory_usage()/1048576.0
	memory_mb[count]=cached_memory
	node_count[count]=cached_nodes
	entities[count]=int(host.run.get("combat_status",{}).get("active",0))
	if segments[count]==1 and is_instance_valid(host.combat):
		var combat_id:int=host.combat.get_instance_id()
		var same_scene:bool=tracked_combat==combat_id
		if not same_scene: last_sample_tick=simulated_ticks[count]-100
		var slow:bool=same_scene and count>0 and segments[count-1]==1 and stamps[count]-stamps[count-1]>16670
		var phase_delta:Dictionary={}
		for i:int in COMBAT_PHASES.size():
			var total:int=int(host.combat.metrics.get(COMBAT_PHASES[i],0))
			if slow: phase_delta[COMBAT_PHASES[i]]=total-last_totals[i]
			last_totals[i]=total
		if slow:
			annotations.append({"time_us":stamps[count],"tick":simulated_ticks[count],"duration_us":stamps[count]-stamps[count-1],
				"work":phase_delta,"engine":engine_intervals(stamps[count-1],stamps[count]),
				"rule_steps":rule_steps_for_frame(simulated_ticks[count-1],simulated_ticks[count]),
				"scene_work_us":{"field":field_view_us,"terrain":terrain_view_us,"range_overlay":range_view_us,"minimap":minimap_view_us}})
		tracked_combat=combat_id
	if segments[count]==1 and simulated_ticks[count]>=last_sample_tick+100 and is_instance_valid(host.combat):
		last_sample_tick=simulated_ticks[count]
		var submitted_bodies := 0
		for appearance in host.combat.visuals.appearance_list:
			submitted_bodies += int(appearance.count)
		if workload_detail: record_workload_sample(last_sample_tick, stamps[count])
		annotations.append({"time_us":stamps[count],"tick":last_sample_tick,"map":host.run.get("map_instance_id",""),
			"wall_seconds":Time.get_unix_time_from_system(),"clock_us":Time.get_ticks_usec(),
			"metrics":host.combat.metrics_snapshot(),"status":host.run.get("combat_status",{}).duplicate(true),
			"submitted_actor_bodies":submitted_bodies})
	count+=1
	frame_steps=0
	rule_sample_count=0
	rule_nav_total=0
	rule_combat_total=0
	field_view_us=0
	terrain_view_us=0
	range_view_us=0
	minimap_view_us=0
	last_capture_end=Time.get_ticks_usec()

func _exit_tree() -> void:
	if get_tree().physics_frame.is_connected(begin_physics): get_tree().physics_frame.disconnect(begin_physics)
	if get_tree().process_frame.is_connected(begin_idle): get_tree().process_frame.disconnect(begin_idle)
	if RenderingServer.frame_pre_draw.is_connected(begin_draw): RenderingServer.frame_pre_draw.disconnect(begin_draw)
	if RenderingServer.frame_post_draw.is_connected(record_drawn_frame):
		RenderingServer.frame_post_draw.disconnect(record_drawn_frame)
	flush()

func mark(label: String) -> void:
	var entry := {"time_us": Time.get_ticks_usec(), "phase": host.phase,
		"map": host.run.get("map_instance_id", ""), "tick": host.run.get("tick", 0), "operation": label}
	if label == "playable map":
		var viewport := host.get_viewport()
		var pixels := Vector2i(viewport.get_texture().get_size())
		var logical := viewport.get_visible_rect().size
		entry["viewport_texture_px"] = [pixels.x, pixels.y]
		entry["viewport_logical_size"] = [logical.x, logical.y]
		entry["physics_ticks_per_second"] = Engine.physics_ticks_per_second
	annotations.append(entry)

func flush() -> void:
	if target.is_empty() or count<2: return
	var f:=FileAccess.open(target,FileAccess.WRITE)
	if not f:
		push_error("Frame capture write failed: "+error_string(FileAccess.get_open_error()))
		return
	f.store_line("time_us,drawn_frame,field,simulation_us,live_entities,engine_static_mb,nodes,nav_us,combat_us,render_cpu_us,render_gpu_us,engine_physics_us,draw_calls,simulation_tick,observer_us,hud_us")
	for i in count:
		f.store_line("%d,%d,%d,%d,%d,%.2f,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d"%[stamps[i],frames[i],segments[i],logic_us[i],entities[i],memory_mb[i],node_count[i],nav_us[i],combat_us[i],cpu_render_us[i],gpu_render_us[i],physics_us[i],calls[i],simulated_ticks[i],observer_us[i],hud_us[i]])
	f.close()
	var notes:=FileAccess.open(target+".events.json",FileAccess.WRITE)
	if notes: notes.store_string(JSON.stringify(annotations))
