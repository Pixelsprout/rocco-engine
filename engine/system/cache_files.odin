package system

import "core:time"

// A file that the program can make again. used is the time of its last write,
// and mark_file_used writes.
Cache_File :: struct {
	name: string,
	size: i64,
	used: time.Time,
}
