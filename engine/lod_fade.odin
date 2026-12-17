package engine

import "core:math"

lod_fade_weight :: proc(tiers: []Lod_Tier, tier: int, distance: f32) -> f32 {
 end := tiers[tier].until
 start := end * 0.9
 if tier > 0 { start = max(start, tiers[tier - 1].until) }
 if distance < start || distance >= end { return 0 }
 return clamp(math.round((end - distance) / (end - start) * 16), 1, 16) / 16
}

lod_camera_fades :: proc(fr: ^Frame_Render, view: Frame_View, values: []Shader_Values = nil) {
 count := len(fr.placed)
 for i in 0 ..< count {
  p := fr.placed[i]
  if p.lod == nil || p.lod_hidden { continue }
  distance := p.lod_scaled_distance
  selected := -1
  for tier, index in p.lod.lod.tiers { if distance < tier.until { selected = index; break } }
  if selected != p.lod_tier { continue }
  weight := lod_fade_weight(p.lod.lod.tiers, selected, distance)
  if weight == 0 { continue }
  coarse: ^Mesh
  coarse_imp: ^Lod_Impostor
  if selected + 1 < len(p.lod.lod.tiers) {
   index: int
   coarse, coarse_imp, index = lod_camera_pick(fr.lod_meshes, p.lod.lod.tiers, p.lod.lod.tiers[selected].until)
   if coarse == nil && coarse_imp==nil || index != selected + 1 { continue }
  }
  fr.stats.counts[.Draws_In_Band] += 1
  fr.placed[i].lod_weight = weight
  fr.placed[i].selected = p.selected && lod_depth_tier(weight)
  if coarse != nil || coarse_imp!=nil {
   p.impostor=coarse_imp
   if coarse!=nil {p.mesh = coarse}
   p.lod_tier += 1
   p.lod_weight = -weight
   p.selected = p.selected && lod_depth_tier(-weight)
   if coarse!=nil {p.parts = lod_resolve_parts(fr.packs, &p.source_draw, coarse, values, fr.render_time);p.box = coarse.box}
   append(&fr.placed, p)
  }
 }
}

lod_colour_pipeline :: proc(p: ^Placed, material: Material) -> (Mesh_Pipeline, bool) {
 if p.lod_weight != 0 && material.alpha_mode == .Opaque { return .Mask, true }
 return part_pipeline(material)
}

lod_depth_tier :: proc(weight: f32) -> bool {
 return weight == 0 || weight >= 0.5 || weight < 0 && -weight < 0.5
}
