#+test
package engine

import "core:testing"
import "core:strings"

SPAN_CSV_HEADER :: "frame,steps,upload_us,input_us,step_us,commands_us,view_us,prefab_expand_us,queries_us,query_results_us,interpolation_us,ui_layout_us,cluster_build_us,render_submit_us,commit_us,span_cost_us,upload_peak_bytes,load_jobs_us\n"

@(test)
test_span_csv_has_a_header_then_one_row_per_frame_in_frame_order :: proc(t: ^testing.T) {
	rows := []Span_Row{{frame = 1, steps = 1, us = #partial {.Upload = 2, .Input = 1, .Step = 12.5, .View = 3, .Commit = 0.25}, upload_peak_bytes = 4096, load_jobs_us = 1500.5}, {frame = 2, steps = 0, us = {}}}

	csv := span_csv_timing_only(span_csv(rows, 0.0215, context.temp_allocator))

	testing.expect_value(
		t,
		csv,
		SPAN_CSV_HEADER +
		"1,1,2.000,1.000,12.500,0.000,3.000,0.000,0.000,0.000,0.000,0.000,0.000,0.000,0.250,0.0215,4096,1500.500\n" +
		"2,0,0.000,0.000,0.000,0.000,0.000,0.000,0.000,0.000,0.000,0.000,0.000,0.000,0.000,0.0215,0,0.000\n",
	)
}

@(test)
test_span_csv_with_no_frames_is_only_the_header :: proc(t: ^testing.T) {
	testing.expect_value(t, span_csv_timing_only(span_csv(nil, 0, context.temp_allocator)), SPAN_CSV_HEADER)
}

@(test)
test_span_cost_is_measured_once_per_run_only_in_a_spans_build :: proc(t: ^testing.T) {
	sink: Span_Sink
	span_sink_init(&sink, "", 0, context.allocator)
	defer span_sink_destroy(&sink)

	when SPANS {
		testing.expect(t, span_cost_us(&sink) > 0)
	} else {
		testing.expect_value(t, span_cost_us(&sink), 0)
	}
}

@(test)
test_a_spans_build_needs_a_csv_path_and_a_frame_limit :: proc(t: ^testing.T) {
	testing.expect_value(t, spans_env_problem(true, "out.csv", 2120), "")
	testing.expect(t, spans_env_problem(true, "", 2120) != "")
	testing.expect(t, spans_env_problem(true, "out.csv", 0) != "")
}

@(test)
test_a_build_without_spans_refuses_a_csv_path :: proc(t: ^testing.T) {
	testing.expect_value(t, spans_env_problem(false, "", 0), "")
	testing.expect_value(t, spans_env_problem(false, "", 2120), "")
	testing.expect(t, spans_env_problem(false, "out.csv", 2120) != "")
}

@(test)
test_span_sink_write_to_a_missing_directory_fails_only_in_a_spans_build :: proc(t: ^testing.T) {
	sink: Span_Sink
	span_sink_init(&sink, "no-such-directory/spans.csv", 1, context.allocator)
	defer span_sink_destroy(&sink)

	err := span_sink_write(&sink)

	when SPANS {
		testing.expect(t, err != nil)
	} else {
		testing.expect_value(t, err, nil)
	}
}

span_csv_timing_only :: proc(csv: string) -> string {
 b := strings.builder_make(context.temp_allocator)
 for line in strings.split_lines(csv, context.temp_allocator) {
  if line == "" { continue }
  fields := strings.split(line, ",", context.temp_allocator)
  strings.write_string(&b, strings.join(fields[:18], ",", context.temp_allocator))
  strings.write_byte(&b, '\n')
 }
 return strings.to_string(b)
}
