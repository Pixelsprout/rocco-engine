package system

Folder_Look :: struct {
	holds: Folder_Holds,
	// The path with no link and no .. in it, in the letter case of the disk. It
	// lives in the temp allocator, and is "" for Missing.
	real:  string,
}

// Missing is also a path that is not a folder.
Folder_Holds :: enum {
	Missing,
	Nothing,
	Assets,
	Files,
}
