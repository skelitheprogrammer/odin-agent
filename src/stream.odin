package main

import runtime "base:runtime"
import "core:c/libc"
import "core:fmt"
import "core:log"

// Accumulates response bytes and processes complete SSE lines as they arrive.
Stream_State :: struct {
	buf:    [dynamic]byte,
	scan:   int,
	tokens: int,
	done:   bool,
}

// libcurl write callback: appends every chunk, then consumes complete lines.
// user_data carries the caller's Stream_State.
write_cb :: proc "c" (data: rawptr, size: libc.size_t, nitems: libc.size_t, user_data: rawptr) -> libc.size_t {
	context = runtime.default_context()
	state := cast(^Stream_State)user_data
	total := int(size * nitems)
	p := cast([^]byte)data
	for i in 0 ..< total do append(&state.buf, p[i])
	drain_lines(state)
	return cast(libc.size_t)total
}

// Parses and prints every complete line that has arrived so far.
drain_lines :: proc(state: ^Stream_State) {
	start := state.scan
	for i in start ..< len(state.buf) {
		if state.buf[i] == '\n' {
			handle_event(state, parse_stream_line(string(state.buf[start:i])))
			start = i + 1
		}
	}
	state.scan = start
}

handle_event :: proc(state: ^Stream_State, ev: StreamEvent) {
	switch v in ev {
	case DeltaToken:
		state.tokens += 1
		fmt.print(v.text)
	case Done:
		state.done = true
	case Malformed:
		log.debugf("skipped SSE line: {}", v.line)
	}
}

// Runs one streaming chat request into state. Returns nil on success,
// a ClientError on failure.
run_stream :: proc(url: string, req: ChatRequest, state: ^Stream_State) -> Maybe(ClientError) {
	clear(&state.buf)
	state.scan = 0
	state.tokens = 0
	state.done = false

	body, merr := encode_request(req)
	if merr != nil do return JsonEncode{err = merr}

	code, status := post(url, body, write_cb, state)
	if code != .E_OK do return Connection{code = code}
	if status < 200 || status >= 300 do return HttpStatus{status = status, body = tail(string(state.buf[:]))}

	// Best effort: a trailing event without a final newline.
	if !state.done && state.scan < len(state.buf) do handle_event(state, parse_stream_line(string(state.buf[state.scan:])))
	fmt.println()
	return nil
}

// Last 512 bytes of s, for error snippets.
tail :: proc(s: string) -> string {
	if len(s) > 512 do return s[len(s) - 512:]
	return s
}