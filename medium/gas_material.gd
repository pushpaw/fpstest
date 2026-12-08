class_name GasMaterial
extends Resource

@export var id: StringName = &""
@export var color: Color = Color(0.8, 0.8, 0.8, 1.0)
@export var extinction: float = 0.0
@export var buoyancy: float = 0.0
@export var half_life_seconds: float = 12.0
@export var diffusion_scale: float = 1.0
## When true, grid injection spawns tracer particles that advect and
## deposit concentration (particle-in-cell transport) instead of directly
## depositing into cells. Keeps plumes thin and fast-rising.
@export var particle_transport: bool = false
