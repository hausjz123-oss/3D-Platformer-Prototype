extends PhysicsMaterial
class_name SurfaceMaterial

# Use this Resource instead of PhysicsMaterial if surface has special movement properties

@export var slippery := false   # true = thrust model, false = instant model
@export var can_skid := true    # true = skid + side-flip, false = no skid, no side-flip
