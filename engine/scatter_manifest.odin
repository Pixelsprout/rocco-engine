package engine

import "core:math"
import "core:math/linalg"

World_Scatter_Points :: struct {
 scatter, mesh: string,
 points: [dynamic]Scatter_Point,
}

world_scatter_points :: proc(p: ^Packs, asset: ^Prefab_Asset, cell: f32, column, row: i32) -> []World_Scatter_Points {
 groups := make([dynamic]World_Scatter_Points, context.temp_allocator)
 spaces := make([]Prefab_Space, len(asset.nodes), context.temp_allocator)
 for node, i in asset.nodes {
  parent := Prefab_Space{rot = 1, scale = PREFAB_SCALE_ONE}
  if node.parent >= 0 { parent = spaces[node.parent] }
  spaces[i] = prefab_compose(parent, {node.pos, quaternion(w=node.rot[3], x=node.rot[0], y=node.rot[1], z=node.rot[2]), node.scale})
  scatter, is_scatter := node.kind.(Prefab_File_Scatter)
  if !is_scatter { continue }
  id, live := scatter_find(p, scatter.scatter)
  if !live { continue }
  space := spaces[i]
  forward := linalg.quaternion128_mul_vector3(space.rot, [3]f32{0, 0, 1})
  for source in p.scatters[id-1].data.points {
   point := source
   point.pos = space.pos + linalg.quaternion128_mul_vector3(space.rot, space.scale * point.pos)
   point.yaw += math.atan2(forward.x, forward.z)
   point.scale *= max(abs(space.scale.x), abs(space.scale.y), abs(space.scale.z))
   if i32(math.floor(point.pos.x/cell)) != column || i32(math.floor(point.pos.z/cell)) != row { continue }
   group := -1
   for candidate, j in groups { if candidate.scatter == scatter.scatter && candidate.mesh == point.mesh { group = j; break } }
   if group < 0 { append(&groups, World_Scatter_Points{scatter=scatter.scatter, mesh=point.mesh, points=make([dynamic]Scatter_Point, context.temp_allocator)}); group = len(groups)-1 }
   append(&groups[group].points, point)
  }
 }
 return groups[:]
}

seam_chunk_scatters :: proc(p: ^Packs, line: Manifest_Line) -> Roc_List(Manifest_Scatter) {
 if pack_kind(line.name) != .Chunk { return {} }
 world, square, ok := world_chunk_square(p, line.id)
 if !ok { return {} }
 asset, live := prefab_lookup(&p.prefabs, world.prefab)
 if !live { return {} }
 groups := world_scatter_points(p, asset, world.size, square.column, square.row)
 entries := make([dynamic]Manifest_Scatter, context.temp_allocator)
 for group, g in groups {
  seen := false
  for previous in groups[:g] { if previous.scatter == group.scatter { seen=true; break } }
  if seen { continue }
  meshes := make([dynamic]Manifest_Scatter_Mesh, context.temp_allocator)
  for source in groups {
   if source.scatter != group.scatter { continue }
   points := make([]Manifest_Scatter_Point, len(source.points), context.temp_allocator)
   for point, i in source.points { points[i] = {x=point.pos.x,y=point.pos.y,z=point.pos.z,yaw=point.yaw,scale=point.scale} }
   append(&meshes, Manifest_Scatter_Mesh{mesh=roc_str_from_slice(source.mesh),points=roc_list_from_slice(points)})
  }
  append(&entries, Manifest_Scatter{scatter=roc_str_from_slice(group.scatter),meshes=roc_list_from_slice(meshes[:])})
 }
 return roc_list_from_slice(entries[:])
}
