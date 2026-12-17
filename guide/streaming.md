
## Far ground

Add `far_ground` to a World Prefab to cover squares whose Chunks are not loaded:

```json
"far_ground": { "cell": 8, "image": "image/forest_ground", "tint": [0.3, 0.4, 0.2], "roughness": 0.9 }
```

`cell` defaults to 8 metres. It must divide the Chunk size and be a whole multiple of the Heightfield cell.
The World holds the Image until it unloads. Without an Image, the ground uses `tint` alone.
The Image covers the whole Heightfield area in world x/z coordinates.
Each square has a 4 metre skirt to cover its boundary with the near ground.
Far ground draws with lighting and fog in colour and scene depth passes.
It has no Collider and casts no shadow.

Set the fog end to the last tree tier's `until`, or a little beyond it, when a far layer extends past the load radius.

The host reserves GPU buffers and uniforms for 4096 Far ground pieces across all loaded Worlds.
If a World exceeds the remaining reserve, the host logs a resource error and draws no Far ground for that World.
A GPU allocation failure releases that World's incomplete Far ground.
The reserve does not use `capacity.meshes` or `capacity.draws`.

### Read Scatter points

Each Chunk Manifest entry has `scatters`, grouped by Scatter and mesh asset names.
The Scatter asset's own entry has no points.
`Scatter.find` reads the square by its full Chunk name:

```roc
loaded = |model, _pack, manifest| {
    trees = Scatter.find(manifest, "chunk/forest/0_0")
    { ..model, trees }
}
```

Each mesh group has `points`, with `x`, `y`, `z`, `yaw`, and `scale`.
Use these positions with the collide package and a trunk radius for each mesh.
Points include authored World node and Group poses.
They use the World file's coordinates, as Heightfield tiles do.
Later Scene placement does not rewrite a Manifest that `loaded` already received.
A square includes its lower x/z edges and excludes its upper edges.
