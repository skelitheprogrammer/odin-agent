package main

// JSONL session tree: one entry per line with a parent link. The active branch
// is the entry chain in the file; compaction appends a summary entry and
// leaves the originals in place.

import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:os"
import "core:strings"
import "core:time"

Session :: struct {
	path:    string,
	id:      string,
	entries: [dynamic]Session_Entry,
}

Session_Entry :: struct {
	id:           string,
	parent:       string,
	role:         Role,
	content:      string,
	tool_calls:   []Tool_Call,
	tool_call_id: string,
	ts:           i64,
}

Wire_Entry :: struct {
	id:           string,
	parent:       string,
	role:         string,
	content:      string,
	tool_calls:   []Wire_Tool_Call,
	tool_call_id: string,
	ts:           i64,
}

SESSION_DIR :: ".sessions"

session_open :: proc(dir: string) -> Session {
	if !os.exists(dir) do os.make_directory_all(dir)

	newest := ""
	w := os.walker_create_path(dir)
	defer os.walker_destroy(&w)
	for fi, ok := os.walker_walk(&w); ok; fi, ok = os.walker_walk(&w) {
		if os.is_directory(fi.fullpath) do continue
		if strings.index(fi.fullpath, ".jsonl") < 0 do continue
		if len(fi.fullpath) > len(newest) {
			delete(newest)
			newest = strings.clone(fi.fullpath)
		}
	}

	if len(newest) == 0 {
		id := fmt.aprintf("session-{}", time.to_unix_seconds(time.now()))
		return Session{id = id, path = fmt.aprintf("{}/{}.jsonl", dir, id)}
	}
	_, base := os.split_path(newest)
	s := Session{id = strings.trim_suffix(base, ".jsonl"), path = newest}
	load_session(&s)
	return s
}

load_session :: proc(s: ^Session) {
	text, err := read_text(s.path)
	if err != nil do return
	for line in strings.split(text, "\n") {
		if len(strings.trim(line, " \t\r\n")) == 0 do continue
		we: Wire_Entry
			derr := json_unmarshal(line, &we)
		if derr != nil do continue
		append(&s.entries, Session_Entry{
			id = we.id, parent = we.parent, role = role_from_name(we.role),
			content = we.content, tool_calls = calls_from_wire(we.tool_calls),
			tool_call_id = we.tool_call_id, ts = we.ts,
		})
	}
}

role_from_name :: proc(name: string) -> Role {
	if name == "system" do return .System
	if name == "assistant" do return .Assistant
	if name == "tool" do return .Tool
	return .User
}

append_entry :: proc(s: ^Session, role: Role, content: string, calls: []Tool_Call, tool_call_id: string) {
	if DEBUG_DUMP do fmt.eprintfln("DBG append path={}", s.path)
	id := fmt.aprintf("{}-{}", s.id, len(s.entries) + 1)
	parent := ""
	if len(s.entries) > 0 do parent = s.entries[len(s.entries) - 1].id

	append(&s.entries, Session_Entry{
		id = id, parent = parent, role = role, content = content,
		tool_calls = calls, tool_call_id = tool_call_id, ts = time.to_unix_seconds(time.now()),
	})

	we := Wire_Entry{
		id = id, parent = parent, role = role_name(role), content = content,
		tool_calls = wire_calls(calls), tool_call_id = tool_call_id, ts = time.to_unix_seconds(time.now()),
	}
	data, merr := json.marshal(we)
	if merr != nil do return
	line := strings.trim(string(data), " \r\n")

	f, err := os.open(s.path, os.File_Flags{.Read, .Write, .Create}, os.Permissions_Default)
	if err != nil {
		if DEBUG_DUMP do fmt.eprintfln("DBG append open err={}", err)
		return
	}
	defer os.close(f)
	os.seek(f, 0, .End)
	os.write(f, transmute([]byte)(line))
	nl: string = "\n"
	os.write(f, transmute([]byte)(nl))
}

// Rebuild the conversation from the active branch.
session_messages :: proc(s: Session) -> []Chat_Message {
	out := make([]Chat_Message, len(s.entries))
	for e, i in s.entries {
		out[i] = Chat_Message{
			role = e.role, content = e.content,
			tool_calls = e.tool_calls, tool_call_id = e.tool_call_id,
		}
	}
	return out
}

session_compact :: proc(s: ^Session, summary: string) {
	append_entry(s, .System, summary, nil, "")
}