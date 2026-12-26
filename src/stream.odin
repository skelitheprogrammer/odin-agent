package main

// Accumulates response bytes, consumes complete SSE lines, and accumulates
// streaming tool-call arguments by index.

import runtime "base:runtime"
import "core:c/libc"
import "core:fmt"
import "core:log"

DEBUG_DUMP :: false

Stream_State :: struct {
	buf:       [dynamic]byte,
	scan:      int,
	tokens:    int,
	done:      bool,
	calls:     [dynamic]Tool_Call,
	text:      [dynamic]byte,
	usage:     Usage,
	saw_usage: bool,
}

// libcurl write callback: appends every chunk, then consumes complete lines.
write_cb :: proc "c" (data: rawptr, size: libc.size_t, nitems: libc.size_t, user_data: rawptr) -> libc.size_t {
	context = runtime.default_context()
	state := cast(^Stream_State)user_data
	total := int(size * nitems)
	p := cast([^]byte)data
	for i in 0 ..< total do append(&state.buf, p[i])
	drain_lines(state)
	return cast(libc.size_t)total
}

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

handle_event :: proc(state: ^Stream_State, ev: Stream_Event) {
	switch v in ev {
	case Delta_Token:
		state.tokens += 1
		append(&state.text, v.text)
		fmt.print(v.text)
	case Tool_Delta:
		accumulate(state, v)
	case Usage_Event:
		state.usage = v.usage
		state.saw_usage = true
	case Done:
		state.done = true
	case Malformed:
		log.debugf("skipped SSE line: {}", v.line)
	}
}

// Tool-call arguments arrive as deltas keyed by index; merge them into one
// call so the agent can dispatch a complete invocation.
accumulate :: proc(state: ^Stream_State, d: Tool_Delta) {
	for c, i in state.calls {
		if c.id == d.id && i == d.index {
			if len(d.name) > 0 do state.calls[i].name = d.name
			if len(d.id) > 0 do state.calls[i].id = d.id
			state.calls[i].arguments = concat_str(state.calls[i].arguments, d.arguments)
			return
		}
	}
	if d.index >= len(state.calls) {
		for len(state.calls) <= d.index do append(&state.calls, Tool_Call{})
	}
	if len(d.name) > 0 do state.calls[d.index].name = d.name
	if len(d.id) > 0 do state.calls[d.index].id = d.id
	state.calls[d.index].arguments = concat_str(state.calls[d.index].arguments, d.arguments)
}

// Runs one streaming chat request into state. Returns nil on success.
run_stream :: proc(url: string, req: Chat_Request, state: ^Stream_State) -> Client_Error {
	clear(&state.buf)
	clear(&state.calls)
	clear(&state.text)
	state.scan = 0
	state.tokens = 0
	state.done = false
	state.usage = Usage{}
	state.saw_usage = false

	body, merr := encode_request(req)
	if merr != nil do return Json_Encode{err = merr}
	if DEBUG_DUMP do fmt.println(fmt.aprintf("REQ: {}", string(body)))

	code, status := post(url, body, write_cb, state)
	if cast(i32)(code) != 0 do return Connection{code = int(cast(i64)(code))}
	if status < 200 || status >= 300 do return Http_Status{status = int(status), body = tail(string(state.buf[:]))}

	if !state.done && state.scan < len(state.buf) do handle_event(state, parse_stream_line(string(state.buf[state.scan:])))
	return nil
}

tail :: proc(s: string) -> string {
	if len(s) > 512 do return s[len(s) - 512:]
	return s
}