import Vocabulary
import Material

## Places static points from a Scatter asset.
Scatter := [].{

	## Start with a Scatter id from a Manifest.
	default : Vocabulary.Scatter
	default = { id: 0, scatter: 0, pos: { x: 0, y: 0, z: 0 }, rot: { x: 0, y: 0, z: 0, w: 1 }, tint: { r: 1, g: 1, b: 1 }, glow: { r: 0, g: 0, b: 0 }, casts_shadow: Bool.True, material: Material.default, shader_values: [] }
}
