#+build !freestanding
#+build !windows
package engine

import "core:thread"

Load_Thread :: ^thread.Thread

load_thread_start :: proc(pool: ^Load_Pool) -> Load_Thread {
	t := thread.create(load_thread_main)
	t.data = pool
	t.init_context = load_pool_context()
	thread.start(t)
	return t
}

load_thread_join :: proc(t: Load_Thread) {
	thread.join(t)
	thread.destroy(t)
}

@(private = "file")
load_thread_main :: proc(t: ^thread.Thread) {
	load_pool_work((^Load_Pool)(t.data))
}
