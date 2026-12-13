package engine

import "core:time"
import "system"

Pack_Stage :: enum {
	Read,
	Parse,
	Json,
	Png,
	Mip,
	Add,
	Hash,
	Ordinary,
	Gpu_Image,
	Gpu_Buffer,
}

Pack_Profile :: struct {
	stages:     [Pack_Stage]time.Duration,
	file_bytes: int,
	textures:   int,
	texels:     int,
}

g_pack_profile: Pack_Profile

pack_profile_begin :: proc() -> time.Tick {
	return time.tick_now()
}

pack_profile_end :: proc(stage: Pack_Stage, start: time.Tick) {
	g_pack_profile.stages[stage] += time.tick_since(start)
}

pack_profile_print_header :: proc() {
	system.eprintfln("pack-profile-header,mesh,file_bytes,textures,texels,total_us,read_us,json_us,geometry_us,png_us,mip_us,table_us,hash_us,ordinary_us,gpu_image_us,gpu_buffer_us")
}

pack_profile_print :: proc(name: string, total: time.Duration) {
	@(static) printed_header: bool
	if !printed_header {
		pack_profile_print_header()
		printed_header = true
	}
	s := g_pack_profile.stages
	us :: proc(d: time.Duration) -> i64 { return i64(time.duration_microseconds(d)) }
	geometry := s[.Parse] - s[.Json] - s[.Png] - s[.Mip]
	table := s[.Add] - s[.Hash] - s[.Ordinary] - s[.Gpu_Image] - s[.Gpu_Buffer]
	system.eprintfln(
		"pack-profile,%v,%v,%v,%v,%v,%v,%v,%v,%v,%v,%v,%v,%v,%v,%v",
		name, g_pack_profile.file_bytes, g_pack_profile.textures, g_pack_profile.texels,
		us(total), us(s[.Read]), us(s[.Json]), us(geometry), us(s[.Png]), us(s[.Mip]),
		us(table), us(s[.Hash]), us(s[.Ordinary]), us(s[.Gpu_Image]), us(s[.Gpu_Buffer]),
	)
}
