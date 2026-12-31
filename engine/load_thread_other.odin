#+build !freestanding
#+build !windows
package engine

import "core:thread"

Load_Thread :: ^thread.Thread

load_thread_start :: proc(data: ^$T, $work: proc(data: ^T)) -> Load_Thread {
	t := thread.create(proc(t: ^thread.Thread) {work((^T)(t.data))})
	t.data = data
	t.init_context = load_pool_context()
	thread.start(t)
	return t
}

load_thread_join :: proc(t: Load_Thread) {
	thread.join(t)
	thread.destroy(t)
}
