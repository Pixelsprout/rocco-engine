package engine

import "core:fmt"
import "core:mem"
import "core:strings"
import "core:time"
import "system"

SPANS :: #config(ROCCO_SPANS, false)
SPANS_CSV_ENV :: "ROCCO_SPANS_CSV"
// Enough closes that the clock resolution does not dominate the mean.
SPAN_COST_SAMPLES :: 100_000

// Only the Span code uses time, so -vet needs this when Spans are off.
_ :: time

// The CSV columns follow this order, which is the order of a Frame.
SPAN_NAMES :: [Span]string {
	.Upload        = "upload",
	.Input         = "input",
	.Step          = "step",
	.Commands      = "commands",
	.View          = "view",
	.Prefab_Expand = "prefab_expand",
	.Queries       = "queries",
	.Query_Results = "query_results",
	.Interpolation = "interpolation",
	.Ui_Layout     = "ui_layout",
	.Cluster_Build = "cluster_build",
	.Render_Submit = "render_submit",
	.Commit        = "commit",
}

// Input to Query_Results run once per fixed step. The rest run once per Frame.
Span :: enum u8 {
	Upload,
	Input,
	Step,
	Commands,
	View,
	Prefab_Expand,
	Queries,
	Query_Results,
	Interpolation,
	Ui_Layout,
	Cluster_Build,
	Render_Submit,
	Commit,
}

// One Frame. A Span sums over the fixed steps of the Frame. closes is not in
// the CSV; it shows which Spans the Frame ran.
// upload_peak_bytes is the most Load job memory that waited for its upload
// during the Frame's upload pass. load_jobs_us is how long the Load jobs
// whose results the pass took ran: on workers, or with 0 workers inside the
// upload Span. So it is not a Span, and no Frame total adds it.
Span_Row :: struct {
	stats: Frame_Stats,
	frame:  int,
	steps:  int,
	us:     [Span]f64,
	closes: [Span]int,
	upload_peak_bytes: int,
	load_jobs_us: f64,
}

// A build without Spans has an empty sink and an empty tick, so the Span calls
// compile to nothing.
when SPANS {
	Span_Sink :: struct {
		path:    string,
		row:     Span_Row,
		rows:    [dynamic]Span_Row,
		cost_us: f64,
	}
	Span_Tick :: time.Tick
} else {
	Span_Sink :: struct {}
	Span_Tick :: struct {}
}

// Exits the process when the settings and the build disagree, so a bench run
// cannot end with no CSV and the sink cannot grow during a run.
spans_csv_from_env :: proc(exit_after_frames: int) -> string {
	path := system.get_env(SPANS_CSV_ENV, context.temp_allocator)
	if problem := spans_env_problem(SPANS, path, exit_after_frames); problem != "" {
		system.eprintln(problem)
		system.exit(1)
	}
	return path
}

// Returns "" when a run can start.
spans_env_problem :: proc(spans: bool, path: string, exit_after_frames: int) -> string {
	if !spans {
		return "" if path == "" else SPANS_CSV_ENV + " is set, but this build has no Spans. Build the host with --spans."
	}
	if path == "" {
		return "this build records Spans, so set " + SPANS_CSV_ENV + " to the CSV path"
	}
	if exit_after_frames == 0 {
		return "this build records Spans, so set " + EXIT_AFTER_FRAMES_ENV + ". The sink holds one row per Frame of the limit."
	}
	return ""
}

// Reserves one row per Frame of the Frame limit, so recording does not
// allocate during the run. spans_csv_from_env makes sure a Spans run has a limit.
span_sink_init :: proc(sink: ^Span_Sink, path: string, frames: int, allocator: mem.Allocator) {
	when SPANS {
		sink.path = strings.clone(path, allocator)
		sink.rows = make([dynamic]Span_Row, 0, frames, allocator)
		sink.cost_us = span_cost_measure()
	}
}

span_sink_destroy :: proc(sink: ^Span_Sink) {
	when SPANS {
		delete(sink.path, sink.rows.allocator)
		for row in sink.rows { delete(row.stats.lod, sink.rows.allocator) }
		delete(sink.rows)
	}
}

span_open :: #force_inline proc() -> Span_Tick {
	when SPANS {
		return time.tick_now()
	} else {
		return {}
	}
}

// Returns the close time, which opens the next Span. A nil sink records nothing.
span_close :: #force_inline proc(sink: ^Span_Sink, span: Span, opened: Span_Tick) -> Span_Tick {
	when SPANS {
		now := time.tick_now()
		if sink != nil {
			sink.row.us[span] += time.duration_microseconds(time.tick_diff(opened, now))
			sink.row.closes[span] += 1
		}
		return now
	} else {
		return {}
	}
}

// Moves the open time of a Span forward by the time since waited, so a wait
// between waited and now does not count in the Span.
span_skip :: #force_inline proc(opened, waited: Span_Tick) -> Span_Tick {
	when SPANS {
		return time.tick_add(opened, time.tick_since(waited))
	} else {
		return {}
	}
}

span_upload_peak :: #force_inline proc(sink: ^Span_Sink, bytes: int) {
	when SPANS {
		if sink != nil {
			sink.row.upload_peak_bytes = max(sink.row.upload_peak_bytes, bytes)
		}
	}
}

span_load_jobs :: #force_inline proc(sink: ^Span_Sink, ran: time.Duration) {
	when SPANS {
		if sink != nil {
			sink.row.load_jobs_us += time.duration_microseconds(ran)
		}
	}
}

span_frame_end :: #force_inline proc(sink: ^Span_Sink, frame, steps: int, stats: Frame_Stats = {}) {
	when SPANS {
		sink.row.stats = stats
 sink.row.stats.lod = make([]Lod_Counts, len(stats.lod), sink.rows.allocator)
 copy(sink.row.stats.lod, stats.lod)
		sink.row.frame = frame
		sink.row.steps = steps
		append(&sink.rows, sink.row)
		sink.row = {}
	}
}

span_rows :: proc(sink: ^Span_Sink) -> []Span_Row {
	when SPANS {
		return sink.rows[:]
	} else {
		return nil
	}
}

// The time one span_close adds to a Frame: the mean over back-to-back closes
// of an empty Span.
span_cost_us :: proc(sink: ^Span_Sink) -> f64 {
	when SPANS {
		return sink.cost_us
	} else {
		return 0
	}
}

// Writes nothing in a build without Spans.
span_sink_write :: proc(sink: ^Span_Sink) -> system.Error {
	when SPANS {
		return system.write_entire_file(sink.path, span_csv(span_rows(sink), sink.cost_us, context.temp_allocator))
	} else {
		return nil
	}
}

// Every row repeats the Span cost of the run, so one file holds the run.
span_csv :: proc(rows: []Span_Row, cost_us: f64, allocator: mem.Allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, "frame,steps")
	for name in SPAN_NAMES {
		fmt.sbprintf(&b, ",%v_us", name)
	}
	strings.write_string(&b, ",span_cost_us,upload_peak_bytes,load_jobs_us")
	for name in FRAME_COUNT_NAMES { fmt.sbprintf(&b, ",%v", name) }
	tiers := 0
 for row in rows { tiers = max(tiers, len(row.stats.lod)) }
 for i in 0 ..< tiers {
  fmt.sbprintf(&b, ",scatter_points_%v",i)
  for c in 0..<MAX_CASCADES {fmt.sbprintf(&b,",scatter_casters_%v_%v,scatter_shadow_triangles_%v_%v",c,i,c,i)}
  fmt.sbprintf(&b, ",lod_draws_%v", i)
  for c in 0 ..< MAX_CASCADES { fmt.sbprintf(&b, ",lod_casters_%v_%v,lod_shadow_triangles_%v_%v", c, i, c, i) }
 }
 strings.write_byte(&b, '\n')
 for row in rows {
		fmt.sbprintf(&b, "%v,%v", row.frame, row.steps)
		for us in row.us {
			fmt.sbprintf(&b, ",%.3f", us)
		}
		fmt.sbprintf(&b, ",%.4f,%v,%.3f", cost_us, row.upload_peak_bytes, row.load_jobs_us)
		for count in row.stats.counts { fmt.sbprintf(&b, ",%v", count) }
 for i in 0 ..< tiers {
  count: Lod_Counts
  if i < len(row.stats.lod) { count = row.stats.lod[i] }
  fmt.sbprintf(&b,",%v",count.scatter_points)
  for c in 0..<MAX_CASCADES {fmt.sbprintf(&b,",%v,%v",count.scatter_casters[c],count.scatter_triangles[c])}
  fmt.sbprintf(&b, ",%v", count.draws)
  for caster, c in count.casters { fmt.sbprintf(&b, ",%v,%v", caster, count.triangles[c]) }
 }
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

@(private = "file")
span_cost_measure :: proc() -> f64 {
	when SPANS {
		scratch: Span_Sink
		start := span_open()
		t := start
		for _ in 0 ..< SPAN_COST_SAMPLES {
			t = span_close(&scratch, .Step, t)
		}
		return time.duration_microseconds(time.tick_diff(start, t)) / SPAN_COST_SAMPLES
	} else {
		return 0
	}
}
