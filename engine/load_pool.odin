package engine

import "core:strconv"

LOAD_WORKERS_ENV :: "ROCCO_LOAD_WORKERS"
// ROCCO_LOAD_WORKERS takes 0 to this many workers.
LOAD_WORKERS_MAX :: 64
// The pool size the host picks is the core count minus 2, from 1 to 6.
LOAD_WORKERS_DEFAULT_MIN :: 1
LOAD_WORKERS_DEFAULT_MAX :: 6

// A FIFO of jobs, linked through Load_Job.next, so a push allocates nothing.
Load_Queue :: struct {
	head, tail: ^Load_Job,
}

// value is the ROCCO_LOAD_WORKERS text. An empty value gives the default for
// the core count. 0 runs the jobs on the main thread.
load_workers_parse :: proc(value: string, cores: int) -> (workers: int, ok: bool) {
	if value == "" {
		return clamp(cores - 2, LOAD_WORKERS_DEFAULT_MIN, LOAD_WORKERS_DEFAULT_MAX), true
	}
	count, parsed := strconv.parse_int(value, 10)
	if !parsed || count < 0 || count > LOAD_WORKERS_MAX {
		return 0, false
	}
	return count, true
}

load_queue_push :: proc(q: ^Load_Queue, job: ^Load_Job) {
	job.next = nil
	if q.tail == nil {
		q.head = job
	} else {
		q.tail.next = job
	}
	q.tail = job
}

load_queue_pop :: proc(q: ^Load_Queue) -> ^Load_Job {
	job := q.head
	if job == nil {
		return nil
	}
	q.head = job.next
	if q.head == nil {
		q.tail = nil
	}
	job.next = nil
	return job
}

// True when the job was in the queue.
load_queue_remove :: proc(q: ^Load_Queue, job: ^Load_Job) -> bool {
	prev: ^Load_Job
	for each := q.head; each != nil; each = each.next {
		if each != job {
			prev = each
			continue
		}
		if prev == nil {
			q.head = each.next
		} else {
			prev.next = each.next
		}
		if q.tail == each {
			q.tail = prev
		}
		each.next = nil
		return true
	}
	return false
}
