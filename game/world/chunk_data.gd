class_name ChunkData
extends Resource
## One baked 256 m chunk. Vertex positions are relative to the chunk's north-west corner (y absolute).

@export var coord := Vector2i.ZERO
@export var meshes := {}                      ## name -> ArrayMesh (ground, marks, water, shell, detail, ...)
@export var col: ConcavePolygonShape3D        ## layer 1: everything rideable, kerbs chamfered
@export var col_solid: ConcavePolygonShape3D  ## layer 2: buildings and landmarks
@export var occluder: ArrayOccluder3D
@export var height := PackedByteArray()       ## 129x129 float32 ground heights, 2 m grid, row = z
@export var surface := PackedByteArray()      ## 256x256 surface class per square metre
@export var inst_ids := PackedStringArray()   ## prop ids, one block of instances each
@export var inst_counts := PackedInt32Array()
@export var inst := PackedByteArray()         ## float32 x, y, z, yaw, scale, seed per instance
@export var info := {}
