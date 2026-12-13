package main

import runtime "base:runtime"
import c "core:c/libc"
import "core:fmt"
import "core:log"

// Accumulates response bytes and processes complete SSE lines as they arrive.
Stream_State :: struct {
	buf:    [dynamic]byte,
	scan:   int,
	tokens: int,
	done:   bool,
}

// Package-level mutable state for the in-flight stream (colon declaration).
sse: Stream_State

// libcurl write callback: appends every chunk, then consumes complete lines.
write_cb :: proc "c" (data: rawptr, size: c.size_t, nitems: c.size_t) -> c.size_t {
	context = runtime.default_context()
	total := int(size * nitems)
	p := cast([^]byte)data
	for i in 0 ..< total {
		append(&sse.buf, p[i])
	}
	drain_lines()
	return cast(c.size_t)total
}

// Parses and prints every complete line that has arrived so far.
drain_lines :: proc() {
	start := sse.scan
	for i in start ..< len(sse.buf) {
		if sse.buf[i] == '\n' {
			handle_event(parse_stream_line(string(sse.buf[start:i])))
			start = i + 1
		}
	}
	sse.scan = start
}

handle_event :: proc(ev: StreamEvent) {
	switch v in ev {
	case DeltaToken:
		sse.tokens += 1
		fmt.print(v.text)
	case Done:
		sse.done = true
	case Malformed:
		log.debugf("skipped SSE line: {}", v.line)
	}
}

// Runs one streaming chat request. Returns nil on success, a ClientError on failure.
run_stream :: proc(url: string, req: ChatRequest) -> Maybe(ClientError) {
	clear(&sse.buf)
	sse.scan = 0
	sse.tokens = 0
	sse.done = false

	body, merr := encode_request(req)
	if merr != nil {
		return JsonEncode{err = merr}
	}

	code, status := post(url, body, write_cb)
	if code != .E_OK {
		return Connection{code = code}
	}
	if status < 200 || status >= 300 {
		full := string(sse.buf[:])
		snippet := full
		if len(snippet) > 512 {
			snippet = snippet[len(snippet) - 512:]
		}
		return HttpStatus{status = status, body = snippet}
	}

	// Best effort: a trailing event without a final newline.
	if !sse.done && sse.scan < len(sse.buf) {
		handle_event(parse_stream_line(string(sse.buf[sse.scan:])))
	}
	fmt.println()
	return nil
}

