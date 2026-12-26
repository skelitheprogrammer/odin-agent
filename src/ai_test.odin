package main

// Tests for SSE line parsing: token deltas, tool deltas, usage block, DONE.

import "core:testing"
import "core:fmt"

// Renders one event into a comparable string so every union case is handled.
describe :: proc(e: Stream_Event) -> string {
	switch v in e {
	case Delta_Token:  return fmt.aprintf("token:{}", v.text)
	case Tool_Delta:   return fmt.aprintf("tool:{}:{}:{}:{}", v.index, v.id, v.name, v.arguments)
	case Usage_Event:  return fmt.aprintf("usage:{}:{}:{}", v.usage.prompt_tokens, v.usage.completion_tokens, v.usage.total_tokens)
	case Done:         return "done"
	case Malformed:    return fmt.aprintf("malformed:{}", v.line)
	}
	return "?"
}

@(test)
test_parse_delta :: proc(t: ^testing.T) {
	testing.expect(t, describe(parse_stream_line(`data: {"choices":[{"delta":{"content":"hi"}}]}`)) == "token:hi", "content line is a token delta")
}

@(test)
test_parse_tool_delta :: proc(t: ^testing.T) {
	line := `data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"find","arguments":"{\"pat"}}]}}]}`
	testing.expect(t, describe(parse_stream_line(line)) == `tool:0:c1:find:{"pat`, "tool fields land in order")
}

@(test)
test_parse_usage :: proc(t: ^testing.T) {
	line := `data: {"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":3,"total_tokens":13}}`
	testing.expect(t, describe(parse_stream_line(line)) == "usage:10:3:13", "usage counts preserved")
}

@(test)
test_parse_done :: proc(t: ^testing.T) {
	testing.expect(t, describe(parse_stream_line("data: [DONE]")) == "done", "DONE sentinel")
	testing.expect(t, describe(parse_stream_line("junk")) == "malformed:junk", "non-data line is malformed")
}