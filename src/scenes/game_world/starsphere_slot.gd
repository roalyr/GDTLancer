# StarsphereSlot: keeps the starsphere centred on the main camera.

extends Spatial
const Interp = preload("res://src/core/utils/interp.gd")


var main_camera : Camera = null


# Called when the node enters the scene tree for the first time.
func _ready():
	Interp.keep_out(self)


# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta):
	if is_instance_valid(GlobalRefs.main_camera):
		self.global_position = GlobalRefs.main_camera.global_position
