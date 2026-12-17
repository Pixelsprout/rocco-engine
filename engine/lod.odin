package engine

import "core:encoding/json"
import "core:math"
import "core:mem"
import "core:fmt"
import "core:strings"
import "system"
import "core:slice"

LOD_PREFIX :: "lod/"

Lod_Impostor :: struct { grid, size: int, shader: string, atlas: ^Impostor_Atlas }

Lod_Tier :: struct {
 mesh: string,
 impostor: ^Lod_Impostor,
 until: f32,
}

Lod_Set :: struct { tiers: []Lod_Tier, source: Mesh_Data }

lod_parse :: proc(bytes: []byte, allocator: mem.Allocator) -> (set: Lod_Set, reason: string) {
 root, err := json.parse(bytes, parse_integers = true, allocator = allocator)
 if err != nil { return {}, "invalid LOD JSON" }
 object, is_object := root.(json.Object)
 if !is_object { return {}, "an LOD set needs an object" }
 values, is_array := object["tiers"].(json.Array)
 if !is_array { return {}, "an LOD set needs tiers" }
 set.tiers = make([]Lod_Tier, len(values), allocator)
 for value, i in values {
  fields, ok := value.(json.Object)
  if !ok { return {}, "an LOD tier needs an object" }
  tier := &set.tiers[i]
  if mesh, named := fields["mesh"].(json.String); named { tier.mesh = string(mesh) }
  #partial switch number in fields["until"] {
  case json.Float: tier.until = f32(number)
  case json.Integer: tier.until = f32(number)
  }
  if bake, present := fields["impostor"]; present {
   options, object_ok := bake.(json.Object)
   if !object_ok { return {}, "impostor options need an object" }
   tier.impostor = new_clone(Lod_Impostor{grid=12,size=1024},allocator)
   if shader,has:=options["shader"];has {
    name,valid:=shader.(json.String)
    if !valid || !strings.has_prefix(string(name),SHADER_PREFIX) {return {},"an impostor shader needs a shader/ asset name"}
    tier.impostor.shader=string(name)
   }
   if grid_value,has_grid:=options["grid"];has_grid {grid,valid:=grid_value.(json.Integer);if !valid {return {},"impostor grid needs an integer"};tier.impostor.grid=int(grid)}
   if size_value,has_size:=options["size"];has_size {size,valid:=size_value.(json.Integer);if !valid {return {},"impostor size needs an integer"};tier.impostor.size=int(size)}
   grid,size:=tier.impostor.grid,tier.impostor.size
   if grid<2 || size<grid || size>IMAGE_MAX_SIDE || size & (size-1)!=0 {return {},"impostor grid must be at least 2 and size a power of two at least grid"}

  }
 }

 previous := f32(0)
 has_mesh := false
 for tier in set.tiers {
  if !(tier.until > previous && tier.until < max(f32)) { return {}, "LOD distances must be finite, positive and increasing" }
  if (tier.mesh == "") == (tier.impostor == nil) { return {}, "an LOD tier needs exactly one mesh or impostor" }
  if strings.has_prefix(tier.mesh, LOD_PREFIX) { return {}, "an LOD tier cannot name another LOD set" }
  if tier.impostor != nil && !has_mesh { return {}, "an impostor needs a preceding mesh tier" }
  if tier.mesh != "" {
   if !strings.has_prefix(tier.mesh, MESH_PREFIX) && !strings.has_prefix(tier.mesh, PRIMITIVE_PREFIX) { return {}, "an LOD tier needs a mesh name" }
   has_mesh = true
  }
  previous = tier.until
 }
 if len(set.tiers) == 0 { return {}, "an LOD set needs at least one tier" }
 return
}

lod_distance :: proc(distance: f32, scale: [3]f32, fov: f32) -> f32 {
 largest := max(abs(scale.x), abs(scale.y), abs(scale.z))
 if largest == 0 { return max(f32) }
 return distance / largest * math.tan(fov * 0.5) / math.tan(f32(math.PI / 6))
}

lod_pick :: proc(table: ^Mesh_Table, tiers: []Lod_Tier, distance: f32, shadow := false) -> (mesh: ^Mesh, index: int) {
 selected := -1
 for tier, i in tiers { if distance < tier.until { selected = i; break } }
 if selected < 0 { return nil, -1 }
 for i := selected; i < len(tiers); i += 1 {
  if shadow && tiers[selected].impostor != nil { break }
  if id, found := mesh_table_find(table, tiers[i].mesh); found {
   m, ok := mesh_lookup(table, id)
   if ok {
    if mesh_skinned(m) {
     if id not_in table.logged { table.logged[id] = {}; system.eprintfln("mesh %q is skinned; skipping its LOD tier", m.name) }
    } else { return m, i }
   }
  }
 }
 for i := selected - 1; i >= 0; i -= 1 {
  if id, found := mesh_table_find(table, tiers[i].mesh); found {
   m, ok := mesh_lookup(table, id)
   if ok {
    if mesh_skinned(m) {
     if id not_in table.logged { table.logged[id] = {}; system.eprintfln("mesh %q is skinned; skipping its LOD tier", m.name) }
    } else { return m, i }
   }
  }
 }
 return nil, -1
}

lod_table_add :: proc(table: ^Mesh_Table, name: string, source: Lod_Set) -> (u32, bool) {
 if mesh_table_full(table) { return 0, false }
 slot := table.count
 if table.free_count > 0 { table.free_count -= 1; slot = table.free[table.free_count] } else { table.count += 1 }
 tiers := make([]Lod_Tier, len(source.tiers), table.allocator)
 for tier, i in source.tiers {
  tiers[i] = tier
  tiers[i].mesh = strings.clone(tier.mesh, table.allocator)
  if tier.impostor != nil { tiers[i].impostor = new(Lod_Impostor, table.allocator); tiers[i].impostor^ = tier.impostor^; tiers[i].impostor.shader=strings.clone(tier.impostor.shader,table.allocator) }
 }
 table.meshes[slot] = {name = strings.clone(name, table.allocator), live = true, generation = table.meshes[slot].generation, lod = {tiers = tiers}}
 if len(source.source.vertices)>0 {table.meshes[slot].box=mesh_box(source.source.vertices)}
 return mesh_id(table, slot), true
}

lod_shadow_placed :: proc(fr: ^Frame_Render, original: []Placed, view: Frame_View, near: f32, cascade: int) -> [dynamic]Placed {
 result := make([dynamic]Placed, 0, len(original), context.temp_allocator)
 for p in original {
  p := p
  if p.lod != nil && p.source_draw.casts_shadow {
   mesh, tier := lod_pick(fr.lod_meshes, p.lod.lod.tiers, lod_distance(near, p.transform.scale, view.camera.fov_y), shadow = true)
   if mesh == nil { continue }
   p.impostor = nil
   p.mesh, p.lod_tier = mesh, tier
   p.parts = lod_resolve_parts(fr.packs, &p.source_draw, mesh, fr.scene_values, fr.render_time)
   p.shadow_count = parts_shadow_count(p.parts)
   p.box, p.bounds_resolved = mesh.box, true
  }
  append(&result, p)
 }
 return result
}

lod_validate_names :: proc(p: ^Packs, set: Lod_Set) {
 for tier in set.tiers {
  if tier.mesh == "" || strings.has_prefix(tier.mesh, PRIMITIVE_PREFIX) { continue }
  exists := false
  for name in p.on_disk { if name == tier.mesh { exists = true; break } }
  if !exists && tier.mesh not_in p.logged_assets { pack_log_asset(p, tier.mesh, fmt.tprintf("an LOD tier names missing mesh %q", tier.mesh)) }
 }
}

lod_names_on_disk :: proc(dir: string, allocator: mem.Allocator) -> []string {
 names := make([dynamic]string, allocator)
 lod_names_walk(dir, "", &names)
 slice.sort(names[:])
 return names[:]
}

lod_names_walk :: proc(dir, prefix: string, names: ^[dynamic]string) {
 entries, err := system.read_all_directory_by_path(dir, context.temp_allocator)
 if err != nil { return }
 for entry in entries {
  if entry.type == .Directory {
   lod_names_walk(fmt.tprintf("%v/%v", dir, entry.name), fmt.tprintf("%v%v/", prefix, entry.name), names)
  } else if system.ext(entry.name) == ".json" {
   append(names, fmt.aprintf("lod/%v%v", prefix, system.stem(entry.name), allocator = names.allocator))
  }
 }
}

lod_resolve_parts :: proc(p: ^Packs, draw: ^Draw, mesh: ^Mesh, values: []Shader_Values, time: f32) -> []Mesh_Part {
 selected := draw^
 if p != nil {
  selected.mesh, _ = mesh_table_find(p.meshes, mesh.name)
  materials := make([]type_of(draw.materials.elements[0]), int(draw.materials.length), context.temp_allocator)
  count := 0
  for &assignment in draw.materials.elements[:draw.materials.length] {
   if surface_slot_valid(p, &assignment.slot, &selected, mesh) { materials[count] = assignment; count += 1 }
  }
  selected.materials.elements = raw_data(materials)
  selected.materials.length = uint(count)
  slots := make([]type_of(draw.slot_materials.elements[0]), int(draw.slot_materials.length), context.temp_allocator)
  count = 0
  for &assignment in draw.slot_materials.elements[:draw.slot_materials.length] {
   if surface_slot_valid(p, &assignment.slot, &selected, mesh) { slots[count] = assignment; count += 1 }
  }
  selected.slot_materials.elements = raw_data(slots)
  selected.slot_materials.length = uint(count)
 }
 return surface_resolve_parts(p, &selected, mesh, values, time)
}

lod_camera_pick :: proc(table: ^Mesh_Table, tiers: []Lod_Tier, distance: f32) -> (mesh: ^Mesh, impostor: ^Lod_Impostor, index: int) {
 selected := -1
 for tier,i in tiers {if distance<tier.until {selected=i;break}}
 if selected<0 {return nil,nil,-1}
 for i:=selected;i<len(tiers);i+=1 {
  if options:=tiers[i].impostor;options!=nil && options.atlas!=nil && options.atlas.ready {return nil,options,i}
  m,j:=lod_pick(table,tiers,tiers[i-1].until if i>0 else 0)
  if m!=nil && j==i {return m,nil,i}
 }
 for i:=selected-1;i>=0;i-=1 {
  if options:=tiers[i].impostor;options!=nil && options.atlas!=nil && options.atlas.ready {return nil,options,i}
  m,j:=lod_pick(table,tiers,tiers[i-1].until if i>0 else 0)
  if m!=nil && j==i {return m,nil,i}
 }
 return nil,nil,-1
}
