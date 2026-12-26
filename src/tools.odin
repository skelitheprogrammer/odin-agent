package main

// Tool registry: name, JSON Schema, and a run proc returning a text envelope.

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

Tool_Result :: struct {
	content:  string,
	is_error: bool,
}

Tool :: struct {
	name:        string,
	description: string,
	parameters:  string,
	run:         proc(args: string) -> Tool_Result,
}

MAX_TOOL_OUTPUT :: 120_000
MAX_GREP_MATCHES :: 200

tool_defs :: proc() -> []Tool_Def {
	out := make([]Tool_Def, len(TOOLS))
	for t, i in TOOLS {
		out[i] = Tool_Def{name = t.name, description = t.description, parameters = t.parameters}
	}
	return out
}

dispatch :: proc(name: string, args: string) -> Tool_Result {
	for t in TOOLS {
		if t.name == name do return t.run(args)
	}
	return Tool_Result{content = fmt.aprintf("unknown tool: {}", name), is_error = true}
}

TOOLS :: []Tool{
	Tool{
		name = "bash",
		description = "Run a shell command; returns output and exit code.",
		parameters = `{"type":"object","properties":{"command":{"type":"string"},"timeout_sec":{"type":"integer"}},"required":["command"]}`,
		run = run_bash,
	},
	Tool{
		name = "read",
		description = "Read a text file; optional line offset and limit.",
		parameters = `{"type":"object","properties":{"path":{"type":"string"},"offset":{"type":"integer"},"limit":{"type":"integer"}},"required":["path"]}`,
		run = run_read,
	},
	Tool{
		name = "write",
		description = "Write content to a file, creating parent directories.",
		parameters = `{"type":"object","properties":{"path":{"type":"string"},"content":{"type":"string"}},"required":["path","content"]}`,
		run = run_write,
	},
	Tool{
		name = "edit",
		description = "Replace one exact span of text in a file.",
		parameters = `{"type":"object","properties":{"path":{"type":"string"},"old_text":{"type":"string"},"new_text":{"type":"string"}},"required":["path","old_text","new_text"]}`,
		run = run_edit,
	},
	Tool{
		name = "grep",
		description = "Search files or a directory for a substring; prints path:line matches.",
		parameters = `{"type":"object","properties":{"pattern":{"type":"string"},"path":{"type":"string"}},"required":["pattern"]}`,
		run = run_grep,
	},
	Tool{
		name = "find",
		description = "List paths under a directory whose name contains the pattern.",
		parameters = `{"type":"object","properties":{"pattern":{"type":"string"},"path":{"type":"string"}},"required":["pattern"]}`,
		run = run_find,
	},
	Tool{
		name = "odin",
		description = "Run the Odin CLI: check, build, run, test, doc with optional args.",
		parameters = `{"type":"object","properties":{"command":{"type":"string"},"args":{"type":"array","items":{"type":"string"}},"timeout_sec":{"type":"integer"}},"required":["command"]}`,
		run = run_odin,
	},
}

// ---- implementations ----

run_bash :: proc(args: string) -> Tool_Result {
	a: Args_Cmd
	derr := json_unmarshal(args, &a)
	if derr != nil do return bad(derr)
	if len(a.command) == 0 do return Tool_Result{content = "empty command", is_error = true}

	to := os.TIMEOUT_INFINITE
	if a.timeout_sec > 0 do to = time.Duration(a.timeout_sec) * time.Second

	out, code, perr := exec([]string{"/bin/sh", "-c", a.command}, to)
	if perr != nil do return Tool_Result{content = fmt.aprintf("spawn failed: {}", perr), is_error = true}
	return Tool_Result{content = fmt.aprintf("exit {}\n{}", code, out), is_error = code != 0}
}

run_read :: proc(args: string) -> Tool_Result {
	a: Args_Path_Limit
	derr := json_unmarshal(args, &a)
	if derr != nil do return bad(derr)
	text, err := read_text(a.path)
	if err != nil do return Tool_Result{content = fmt.aprintf("read failed: {}", err), is_error = true}
	lines := strings.split(text, "\n")
	if a.offset > 0 {
		if a.offset >= len(lines) do return Tool_Result{content = "offset past end"}
		lines = lines[a.offset:]
	}
	if a.limit > 0 && len(lines) > a.limit do lines = lines[:a.limit]
	return Tool_Result{content = join(lines, "\n")}
}

run_write :: proc(args: string) -> Tool_Result {
	a: Args_Path_Content
	derr := json_unmarshal(args, &a)
	if derr != nil do return bad(derr)
	err := write_text(a.path, a.content)
	if err != nil do return Tool_Result{content = fmt.aprintf("write failed: {}", err), is_error = true}
	return Tool_Result{content = fmt.aprintf("wrote {} bytes to {}", len(a.content), a.path)}
}

run_edit :: proc(args: string) -> Tool_Result {
	a: Args_Edit
	derr := json_unmarshal(args, &a)
	if derr != nil do return bad(derr)
	text, err := read_text(a.path)
	if err != nil do return Tool_Result{content = fmt.aprintf("read failed: {}", err), is_error = true}
	i := strings.index(text, a.old_text)
	if i < 0 do return Tool_Result{content = "old_text not found", is_error = true}
	next := fmt.aprintf("{}{}{}", text[:i], a.new_text, text[i + len(a.old_text):])
	if werr := write_text(a.path, next); werr != nil do return Tool_Result{content = fmt.aprintf("write failed: {}", werr), is_error = true}
	return Tool_Result{content = fmt.aprintf("edited {}", a.path)}
}

run_grep :: proc(args: string) -> Tool_Result {
	a: Args_Pattern_Path
	derr := json_unmarshal(args, &a)
	if derr != nil do return bad(derr)
	if len(a.path) == 0 do a.path = "."

	matches := make([dynamic]string, 0, 64)
	defer delete(matches)

	grep_file :: proc(file: string, pattern: string) -> [dynamic]string {
		out := make([dynamic]string, 0, 64)
		text, err := read_text(file)
		if err != nil do return out
		lines := strings.split(text, "\n")
		for line, i in lines {
			if strings.index(line, pattern) >= 0 {
				append(&out, fmt.aprintf("{}:{}:{}", file, i + 1, line))
				if len(out) >= MAX_GREP_MATCHES do break
			}
		}
		return out
	}

	if os.is_directory(a.path) {
		w := os.walker_create_path(a.path)
		defer os.walker_destroy(&w)
		for fi, ok := os.walker_walk(&w); ok; fi, ok = os.walker_walk(&w) {
			if os.is_directory(fi.fullpath) do continue
			got := grep_file(fi.fullpath, a.pattern)
			for m in got {
				append(&matches, m)
				if len(matches) >= MAX_GREP_MATCHES do break
			}
			delete(got)
			if len(matches) >= MAX_GREP_MATCHES do break
		}
	} else {
		got := grep_file(a.path, a.pattern)
		for m in got {
			append(&matches, m)
		}
		delete(got)
	}
	res := join(matches[:], "\n")
	for m in matches do delete(m)
	return Tool_Result{content = res}
}

run_find :: proc(args: string) -> Tool_Result {
	a: Args_Pattern_Path
	derr := json_unmarshal(args, &a)
	if derr != nil do return bad(derr)
	if len(a.path) == 0 do a.path = "."

	out := make([dynamic]string, 0, 64)
	defer delete(out)
	w := os.walker_create_path(a.path)
	defer os.walker_destroy(&w)
	for fi, ok := os.walker_walk(&w); ok; fi, ok = os.walker_walk(&w) {
		if strings.index(fi.fullpath, a.pattern) >= 0 {
			// fi.fullpath aliases a buffer the walker reuses on the next
			// call; clone before storing or the entry goes stale/garbled.
			append(&out, strings.clone(fi.fullpath))
			if len(out) >= MAX_GREP_MATCHES do break
		}
	}
	res := join(out[:], "\n")
	for p in out do delete(p)
	return Tool_Result{content = res}
}

run_odin :: proc(args: string) -> Tool_Result {
	a: Args_Odin
	derr := json_unmarshal(args, &a)
	if derr != nil do return bad(derr)
	if len(a.command) == 0 do return Tool_Result{content = "empty command", is_error = true}

	cmd := make([]string, 2 + len(a.args))
	cmd[0] = "odin"
	cmd[1] = a.command
	copy(cmd[2:], a.args)

	to := os.TIMEOUT_INFINITE
	if a.timeout_sec > 0 do to = time.Duration(a.timeout_sec) * time.Second

	out, code, perr := exec(cmd, to)
	if perr != nil do return Tool_Result{content = fmt.aprintf("spawn failed: {}", perr), is_error = true}
	return Tool_Result{content = fmt.aprintf("exit {}\n{}", code, out), is_error = code != 0}
}

bad :: proc(e: json.Unmarshal_Error) -> Tool_Result {
	return Tool_Result{content = fmt.aprintf("bad arguments: {}", e), is_error = true}
}

// ---- helpers ----

// Runs a command with stdout and stderr merged, draining the pipe while
// waiting so a full buffer never deadlocks; kills it when the timeout hits.
POLL :: 50 * time.Millisecond

exec :: proc(cmd: []string, to: time.Duration) -> (out: string, code: int, err: os.Error) {
	r, w, perr := os.pipe()
	if perr != nil do return "", 0, perr
	defer os.close(r)

	p, serr := os.process_start(os.Process_Desc{command = cmd, stdout = w, stderr = w})
	if serr != nil {
		os.close(w)
		return "", 0, serr
	}
	// Close our write end so the read end sees EOF once the child exits.
	os.close(w)

	buf := make([dynamic]byte, 0, 4096)
	defer delete(buf)
	tmp := make([]byte, 4096)
	defer delete(tmp)

	start := time.now()
	for {
		if ok, _ := os.pipe_has_data(r); ok {
			n, rerr := os.read(r, tmp)
			if n > 0 do append_elems(&buf, ..tmp[:n])
			if rerr != nil || len(buf) >= MAX_TOOL_OUTPUT do break
			continue
		}
		state, werr := os.process_wait(p, POLL)
		if state.exited {
			for {
				n, rerr := os.read(r, tmp)
				if n <= 0 || rerr != nil do break
				append_elems(&buf, ..tmp[:n])
				if len(buf) >= MAX_TOOL_OUTPUT do break
			}
			return strings.clone(string(buf[:])), state.exit_code, nil
		}
		if werr != nil && werr != .Timeout do return "", 0, werr
		if werr == .Timeout || (to > 0 && time.since(start) >= to) {
			_ = os.process_kill(p)
			_, _ = os.process_wait(p)
			return strings.clone(string(buf[:])), -1, nil
		}
	}
	return strings.clone(string(buf[:])), -1, nil
}

read_text :: proc(path: string) -> (string, os.Error) {
	f, err := os.open(path, os.File_Flags{.Read})
	if err != nil do return "", err
	defer os.close(f)

	sb, berr := strings.builder_make()
	if berr != nil do return "", berr
	defer strings.builder_destroy(&sb)
	tmp := make([]byte, 4096)
	for {
		n, rerr := os.read(f, tmp)
		if n <= 0 do break
		strings.write_bytes(&sb, tmp[:n])
		if rerr != nil do break
	}
	// to_string views the builder buffer, which the defer below frees.
	out := strings.clone(strings.to_string(sb))
	return out, nil
}

write_text :: proc(path: string, content: string) -> os.Error {
	dir := file_dir(path)
	if len(dir) > 0 && !os.exists(dir) {
		derr := os.make_directory_all(dir)
		if derr != nil do return derr
	}

	f, err := os.open(path, os.File_Flags{.Read, .Write, .Create}, os.Permissions_Default_File)
	if err != nil do return err
	defer os.close(f)

	cb := transmute([]byte)(content)
	_, werr := os.write(f, cb)
	if werr != nil do return werr
	return nil
}

join :: proc(parts: []string, sep: string) -> string {
	sb, berr := strings.builder_make()
	if berr != nil do return ""
	defer strings.builder_destroy(&sb)
	for p, i in parts {
		if i > 0 do strings.write_string(&sb, sep)
		strings.write_string(&sb, p)
	}
	out := strings.clone(strings.to_string(sb))
	return out
}

// Parent directory of a path.
file_dir :: proc(path: string) -> string {
	i := strings.last_index(path, "/")
	if i < 0 do return ""
	return path[:i]
}

// ---- argument shapes ----

Args_Cmd         :: struct { command: string, timeout_sec: int }
Args_Path_Limit  :: struct { path: string, offset: int, limit: int }
Args_Path_Content :: struct { path: string, content: string }
Args_Edit        :: struct { path: string, old_text: string, new_text: string }
Args_Pattern_Path :: struct { pattern: string, path: string }
Args_Odin        :: struct { command: string, args: []string, timeout_sec: int }