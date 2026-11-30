extends Node3D

const Art = preload("res://scripts/core/art.gd")
const Content = preload("res://scripts/progression/progression_content.gd")
var host:Node
var markers:Dictionary={}
var ground_mesh:=BoxMesh.new()
var materials:Dictionary={}
var sounds:Dictionary={}
var player:AudioStreamPlayer
var last_sound:=-100
var last_shot:=-100
var hurt_until:=-1
var tracer:MeshInstance3D

static func make_tone(hz:float,length:float,fall:float,grain:float) -> AudioStreamWAV:
	var rate:=22050
	var samples:=int(rate*length)
	var bytes:=PackedByteArray()
	bytes.resize(samples*2)
	var signal_phase:=0.0
	var noise:=271
	for i in samples:
		var t:=float(i)/samples
		noise=(noise*1664525+1013904223)&0xffffffff
		signal_phase+=TAU*hz*(1.0-fall*t)/rate
		var wave:=sin(signal_phase)*(1-grain)+(float(noise)/2147483648.0-1.0)*grain
		var env:=minf(1.0,float(i)/36.0)*pow(1.0-t,3.2)
		bytes.encode_s16(i*2,roundi(wave*env*16000))
	var stream:=AudioStreamWAV.new()
	stream.format=AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate=rate
	stream.data=bytes
	return stream

static func sound_bank() -> Dictionary:
	return {"hurt":make_tone(190,.14,.55,.14),"shot":make_tone(230,.09,.8,.7),
		"pickup":make_tone(740,.14,-.55,0),"build":make_tone(320,.17,-.8,.05),
		"kill":make_tone(515,.12,-.42,.08)}

func setup(game:Node) -> void:
	host=game
	ground_mesh.size=Vector3(.25,.18,.28)
	for data in [["blueprint","#81c8ff"],["element","#a7d676"],["module","#db98fc"],["weapon_part","#efd08a"],["other","#dfb483"]]:
		materials[data[0]]=Art.material(Color(data[1]),true)
	player=AudioStreamPlayer.new()
	add_child(player)
	player.volume_db=-13.0
	sounds=game.tones
	tracer=Art.box(self,Vector3(1,1,1),Vector3.ZERO,Art.material(Color("#ffe1a1"),true))
	tracer.visible=false

func sound(id:String) -> void:
	var tick:=int(host.run.tick)
	if not sounds.has(id) or tick-last_sound<4: return
	last_sound=tick
	player.stream=sounds[id]
	player.play()

func _exit_tree() -> void:
	if is_instance_valid(player):
		player.stop()
		player.stream=null

func hurt() -> void:
	hurt_until=int(host.run.tick)+10
	sound("hurt")

func camera_offset() -> Vector3:
	if host.profile.get("options",{}).get("low_shake",false): return Vector3.ZERO
	var left:=clampi(hurt_until-int(host.run.tick),0,10)
	if left==0: return Vector3.ZERO
	return Vector3(sin(left*2.3),cos(left*1.9),0)*(.006*left)

func shot(origin:Vector3,end:Vector3) -> void:
	if int(host.run.tick)==last_shot: return
	last_shot=host.run.tick
	sound("shot")
	var delta:=end-origin
	if delta.length_squared()<.0001: return
	tracer.position=(origin+end)*.5
	tracer.quaternion=Quaternion(Vector3.BACK,delta.normalized())
	tracer.scale=Vector3(.016,.016,delta.length())
	tracer.visible=not host.profile.get("options",{}).get("low_flash",false)

func _process(_delta:float) -> void:
	if not is_instance_valid(host) or host.phase!="FIELD" or host.paused_sim: return
	tracer.visible=tracer.visible and int(host.run.tick)-last_shot<4

func refresh_ground() -> void:
	var pos:Vector3=host.point(host.run.player)
	var active:Dictionary={}
	for item in host.run.items.values():
		if not item.location in ["ground","container_ground"]: continue
		var p:Vector3=host.point(item.position)
		if p.distance_squared_to(pos)>160.0 or not host.world.is_cell_visible(host.world.cell_at(p)): continue
		active[item.id]=true
		if markers.has(item.id): continue
		var mesh:=MeshInstance3D.new()
		mesh.mesh=ground_mesh
		mesh.material_override=materials.get(item.kind,materials.other)
		mesh.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mesh.rotation.y=.55
		add_child(mesh)
		mesh.position=p+Vector3.UP*.18
		if item.location=="container_ground": mesh.scale=Vector3(1.8,1.8,1.8)
		markers[item.id]=mesh
	for id in markers.keys():
		if not active.has(id):
			markers[id].queue_free()
			markers.erase(id)
