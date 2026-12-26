package main

// Wire and domain types for an OpenAI-compatible chat completions endpoint,
// including tool calls and tool results.

import "core:encoding/json"
import "core:strings"

Role :: enum {
	System,
	User,
	Assistant,
	Tool,
}

// A tool invocation requested by the assistant. arguments holds the raw JSON
// object text for the tool's parameters.
Tool_Call :: struct {
	id:        string,
	name:      string,
	arguments: string,
}

// A tool the model may call. parameters is a JSON Schema document as text;
// it is decoded at encode time so it lands as a JSON object, not a string.
Tool_Def :: struct {
	name:        string,
	description: string,
	parameters:  string,
}

Chat_Message :: struct {
	role:         Role,
	content:      string,
	tool_calls:   []Tool_Call,
	tool_call_id: string,
}

// Token accounting for one streaming request.
Usage :: struct {
	prompt_tokens:     int,
	completion_tokens: int,
	total_tokens:      int,
}

Chat_Request :: struct {
	model:    string,
	messages: []Chat_Message,
	tools:    []Tool_Def,
	stream:   bool,
}

// Events produced from one SSE line. Tool deltas accumulate in Stream_State;
// the agent reads the completed calls from state after Done.
Stream_Event :: union {
	Delta_Token,
	Tool_Delta,
	Usage_Event,
	Done,
	Malformed,
}

Delta_Token  :: struct { text: string }
Tool_Delta   :: struct { index: int, id: string, name: string, arguments: string }
Usage_Event  :: struct { usage: Usage }
Done         :: struct {}
Malformed   :: struct { line: string }

Connection :: struct  { code: int }
Http_Status :: struct { status: int, body: string }
Json_Encode :: struct { err: json.Marshal_Error }
Json_Decode :: struct { err: json.Unmarshal_Error }
Flag_Failure :: struct { message: string }

Client_Error :: union {
	Connection,
	Http_Status,
	Json_Encode,
	Json_Decode,
	Flag_Failure,
}

role_name :: proc(r: Role) -> string {
	switch r {
	case .System:    return "system";
	case .User:      return "user";
	case .Assistant: return "assistant";
	case .Tool:      return "tool";
	}
	return "user"
}

// ---- wire shapes ----

// Assistant-side tool invocation. The endpoint expects the nested
// "function" object, not flat name/arguments fields.
Wire_Tool_Call :: struct {
	id:       string,
	type:     string,
	function: Wire_Function,
}

Wire_Tool_Result :: struct {
	role:         string,
	content:      string,
	tool_call_id: string,
}

Wire_Assistant :: struct {
	role:       string,
	content:    string,
	tool_calls: []Wire_Tool_Call,
}

Wire_Function_Def :: struct {
	name:        string,
	description: string,
	parameters:  any,
}

Wire_Message :: struct { role: string, content: string }

Wire_Tool_Def :: struct {
	type:     string,
	function: Wire_Function_Def,
}

// One wire message: system/user, assistant with calls, or tool result.
// A union marshals by its active type; []any with cast(any) aliases the loop
// temporary and corrupts every entry to the last message.
Wire_Msg :: union {
	Wire_Message,
	Wire_Assistant,
	Wire_Tool_Result,
}

Wire_Request :: struct {
	model:          string,
	messages:       []Wire_Msg,
	tools:          []Wire_Tool_Def,
	stream:         bool,
	stream_options: Wire_Stream_Options,
}

Wire_Delta :: struct {
	content:    string,
	tool_calls: []Wire_Tool_Delta,
}

Wire_Tool_Delta :: struct {
	index:    int,
	id:       string,
	name:     string,
	function: Wire_Function,
}

Wire_Function :: struct {
	name:      string,
	arguments: string,
}

Wire_Choice :: struct {
	delta: Wire_Delta,
	finish_reason: string,
}

Wire_Choice_List :: struct {
	choices: []Wire_Choice,
	usage:   Wire_Usage,
}

// Streaming responses carry token counts only when the request asks for them.
Wire_Usage :: struct {
	prompt_tokens:     int,
	completion_tokens: int,
	total_tokens:      int,
}

Wire_Stream_Options :: struct { include_usage: bool }

encode_request :: proc(req: Chat_Request) -> ([]byte, json.Marshal_Error) {
	msgs := make([]Wire_Msg, len(req.messages))
	for m, i in req.messages {
		if m.role == .Assistant {
			msgs[i] = Wire_Assistant{
				role = "assistant",
				content = m.content,
				tool_calls = wire_calls(m.tool_calls),
			}
		} else if m.role == .Tool {
			msgs[i] = Wire_Tool_Result{
				role = "tool",
				content = m.content,
				tool_call_id = m.tool_call_id,
			}
		} else {
			msgs[i] = Wire_Message{ role = role_name(m.role), content = m.content }
		}
	}

	tools := make([]Wire_Tool_Def, len(req.tools))
	for t, i in req.tools {
		// Unmarshal into a typed map; `any` yields nothing usable and marshals to {}.
		schema := make(map[string]any)
		if len(t.parameters) > 0 {
			derr := json_unmarshal(t.parameters, &schema)
			if derr != nil do schema = make(map[string]any)
		}
		tools[i] = Wire_Tool_Def{
			type = "function",
			function = Wire_Function_Def{
				name = t.name,
				description = t.description,
				parameters = schema,
			},
		}
	}

	wr := Wire_Request{
		model = req.model,
		messages = msgs,
		tools = tools,
		stream = req.stream,
		stream_options = Wire_Stream_Options{include_usage = req.stream},
	}
	data, merr := json.marshal(wr)
	return data, merr
}

wire_calls :: proc(calls: []Tool_Call) -> []Wire_Tool_Call {
	if len(calls) == 0 do return nil
	out := make([]Wire_Tool_Call, len(calls))
	for c, i in calls {
		out[i] = Wire_Tool_Call{
			id       = c.id,
			type     = "function",
			function = Wire_Function{ name = c.name, arguments = c.arguments },
		}
	}
	return out
}

parse_stream_line :: proc(line: string) -> Stream_Event {
	if len(line) < 5 || line[:5] != "data:" do return Malformed{line = line}
	payload := line[5:]
	if payload == " [DONE]" || payload == "[DONE]" do return Done{}

	list: Wire_Choice_List
	derr := json_unmarshal(payload, &list)
	if derr != nil do return Malformed{line = line}

	if list.usage.total_tokens > 0 || list.usage.prompt_tokens > 0 {
		return Usage_Event{usage = Usage{prompt_tokens = list.usage.prompt_tokens, completion_tokens = list.usage.completion_tokens, total_tokens = list.usage.total_tokens}}
	}

	if len(list.choices) == 0 do return Malformed{line = line}
	ch := list.choices[0]
	if len(ch.delta.content) > 0 do return Delta_Token{text = ch.delta.content}
	for td in ch.delta.tool_calls {
		name := td.name
		args := td.function.arguments
		if len(name) == 0 do name = td.function.name
		return Tool_Delta{ index = td.index, id = td.id, name = name, arguments = args }
	}
	return Malformed{line = line}
}
// JSON helpers: unmarshal into a typed target, tolerant of missing fields.
as_bytes :: proc(s: string) -> []byte {
	return transmute([]byte)(s)
}

json_unmarshal :: proc(s: string, ptr: ^$T) -> json.Unmarshal_Error {
	return json.unmarshal(as_bytes(s), ptr)
}

// Concatenate two strings without the constant-only operator restriction.
concat_str :: proc(a: string, b: string) -> string {
	sb, berr := strings.builder_make()
	if berr != nil do return ""
	strings.write_string(&sb, a)
	strings.write_string(&sb, b)
	out := strings.clone(strings.to_string(sb))
	strings.builder_destroy(&sb)
	return out
}

// Inverse of wire_calls: wire tool calls back to domain tool calls.
calls_from_wire :: proc(w: []Wire_Tool_Call) -> []Tool_Call {
	if len(w) == 0 do return nil
	out := make([]Tool_Call, len(w))
	for c, i in w {
		out[i] = Tool_Call{ id = c.id, name = c.function.name, arguments = c.function.arguments }
	}
	return out
}
