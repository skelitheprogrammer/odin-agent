package main

// Agent loop: send, stream, execute tools, feed results, repeat until the
// reply carries no tool calls.

import "core:fmt"
import "core:log"
import "core:strings"
import "core:time"

Agent :: struct {
	url:     string,
	model:   string,
	state:   Stream_State,
	session: Session,
	skills:  []Skill,
	system:  string,
	tools:   []Tool_Def,
	used:    Usage, // cumulative token counts for the whole run
}

MAX_TOOL_ROUNDS :: 12
MAX_RETRIES     :: 3

agent_init :: proc(cfg: Config, dir: string) -> Agent {
	s := session_open(dir)
	sk := skills_scan(..SKILL_DIRS)
	return Agent{
		url = cfg.url, model = cfg.model, session = s, skills = sk,
		tools = tool_defs(), system = build_system_prompt(sk),
	}
}

build_system_prompt :: proc(skills: []Skill) -> string {
	out := make([dynamic]string, 0, 8)
	defer delete(out)
	append(&out, "You are a terminal coding assistant. Use tools to inspect and change files; finish with a short report.")
	if len(skills) > 0 do append(&out, fmt.aprintf("Skills:\n{}", skill_listing(skills)))
	return join(out[:], "\n")
}

// One user turn: stream the reply, run any tools it asks for, repeat.
agent_turn :: proc(a: ^Agent, user: string) -> Client_Error {
	append_entry(&a.session, .User, user, nil, "")
	render_prompt(user)

	for round in 0 ..< MAX_TOOL_ROUNDS {
		if DEBUG_DUMP do fmt.println(fmt.aprintf("DBG round={} entries={} calls={}", round, len(a.session.entries), len(a.state.calls)))
		if DEBUG_DUMP do fmt.println(fmt.aprintf("DBG msgs={}", messages_dbg(a^)))
		err := send_with_retry(a)
		if err != nil do return err

		text := strings.trim(string(a.state.text[:]), " \r\n\t")
		calls := a.state.calls

		// Close the streamed reply line before any marker lands on it.
		if len(text) > 0 && text[len(text) - 1] != '\n' do fmt.println()

		if a.state.saw_usage {
			a.used.prompt_tokens += a.state.usage.prompt_tokens
			a.used.completion_tokens += a.state.usage.completion_tokens
			a.used.total_tokens += a.state.usage.total_tokens
			render_usage(a.state.usage)
		}

		if len(calls) == 0 {
			append_entry(&a.session, .Assistant, text, nil, "")
			render_ctx(a.used)
			break
		}

		append_entry(&a.session, .Assistant, text, calls[:], "")
		for c, _ in calls {
			render_tool(c.name, c.arguments)
			res := dispatch(c.name, c.arguments)
			render_result(res.content, res.is_error)
			append_entry(&a.session, .Tool, res.content, nil, c.id)
		}
	}
	return nil
}

send_with_retry :: proc(a: ^Agent) -> Client_Error {
	for attempt in 0 ..< MAX_RETRIES {
		req := Chat_Request{
			model = a.model,
			messages = messages_for(a^),
			tools = a.tools,
			stream = true,
		}
		err := run_stream(a.url, req, &a.state)
		if err == nil do return nil
		switch v in err {
		case Connection:
			log.warnf("connection failed ({}), retrying", v.code)
			time.sleep(time.Duration(500 * (attempt + 1)) * time.Millisecond)
			continue
		case Http_Status:
			return err
		case Json_Encode:
			return err
		case Json_Decode:
			return err
		case Flag_Failure:
			return err
		}
		return err
	}
	return Connection{code = -1}
}

messages_for :: proc(a: Agent) -> []Chat_Message {
	out := make([]Chat_Message, 1 + len(a.session.entries))
	out[0] = Chat_Message{role = .System, content = a.system}
	n := 1
	for e in a.session.entries {
		out[n] = Chat_Message{
			role = e.role, content = e.content,
			tool_calls = e.tool_calls, tool_call_id = e.tool_call_id,
		}
		n += 1
	}
	return out
}
messages_dbg :: proc(a: Agent) -> string {
	out := make([dynamic]string, 0, 8)
	defer delete(out)
	msgs := messages_for(a)
	for m, _ in msgs {
		append(&out, fmt.aprintf("{}={}", role_name(m.role), m.content))
	}
	return join(out[:], " | ")
}
