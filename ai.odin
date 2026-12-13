package main

import c "core:c/libc"
import json "core:encoding/json"
import flags "core:flags"
import strings "core:strings"
import curl "vendor:curl"

// --- Conversation types ---

Role :: enum {
	system,
	user,
	assistant,
}

ChatMessage :: struct {
	role:    Role,
	content: string,
}

ChatRequest :: struct {
	model:    string, // empty = omit from wire format
	messages: []ChatMessage,
	stream:   bool,
}

// --- SSE decode result: one member per case ---

StreamEvent :: union {
	DeltaToken,
	Done,
	Malformed,
}

DeltaToken :: struct {
	text: string,
}
Done :: struct {}
Malformed :: struct {
	line: string,
}

// --- Unified error union: every failure from curl, JSON, and flags ---

ClientError :: union {
	Connection,
	HttpStatus,
	JsonEncode,
	JsonDecode,
	FlagFailure,
}

Connection :: struct {
	code: curl.code,
}
HttpStatus :: struct {
	status: c.long,
	body:   string,
}
JsonEncode :: struct {
	err: json.Marshal_Error,
}
JsonDecode :: struct {
	err: json.Unmarshal_Error,
}
FlagFailure :: struct {
	err: flags.Error,
}

// Wire chunk shape of an OpenAI-compatible streaming response.

ChatChunk :: struct {
	choices: []Choice,
}

Choice :: struct {
	delta: Delta,
}

Delta :: struct {
	content: string,
}

// --- Helpers ---

role_name :: proc(r: Role) -> string {
	switch r {
	case .system:
		return "system"
	case .user:
		return "user"
	case .assistant:
		return "assistant"
	}
	return "user"
}

// Wire messages: role as plain string, matching the OpenAI JSON shape.
WireMessage :: struct {
	role:    string,
	content: string,
}
WireWithModel :: struct {
	model:    string,
	messages: []WireMessage,
	stream:   bool,
}
WireNoModel :: struct {
	messages: []WireMessage,
	stream:   bool,
}

// Encode the request to the OpenAI wire format. Empty model is omitted.
encode_request :: proc(req: ChatRequest) -> ([]byte, json.Marshal_Error) {
	msgs := make([]WireMessage, len(req.messages))
	for m, i in req.messages {
		msgs[i] = WireMessage{role_name(m.role), m.content}
	}
	if req.model == "" {
		return json.marshal(WireNoModel{messages = msgs, stream = req.stream})
	}
	return json.marshal(WireWithModel{model = req.model, messages = msgs, stream = req.stream})
}

// Parse one SSE data line into a StreamEvent.
parse_stream_line :: proc(line: string) -> StreamEvent {
	if len(line) > 5 && line[:5] == "data:" {
		payload := line[5:]
		if strings.trim(payload, " \t\r\n") == "[DONE]" {
			return Done{}
		}
		chunk: ChatChunk
		if err := json.unmarshal_string(payload, &chunk); err == nil {
			if len(chunk.choices) > 0 && chunk.choices[0].delta.content != "" {
				return DeltaToken{chunk.choices[0].delta.content}
			}
		}
		return Malformed{line}
	}
	return Malformed{line}
}

