package main

import "core:flags"
import "core:fmt"
import "core:io"
import "core:log"
import "core:os"
import "core:strings"

USAGE :: "usage: odin-agent --url URL [--prompt TEXT] [--model MODEL]"

// Flags parse into cfg. Failures are returned so main picks the exit code.
parse_flags :: proc(cfg: ^Config) -> (ok: bool, failure: string) {
	err := flags.parse(cfg, os.args[1:], flags.Parsing_Style.Unix)
	if err == nil do return true, ""
	switch v in err {
	case flags.Help_Request:
		fmt.println(USAGE)
		os.exit(0)
	case flags.Validation_Error:
		return false, v.message
	case flags.Parse_Error:
		return false, fmt.aprintf("flags: {}", v)
	case flags.Open_File_Error:
		return false, fmt.aprintf("flags: {}", v)
	}
	return false, fmt.aprintf("flags: {}", err)
}

main :: proc() {
	logger := log.create_console_logger(.Info)
	defer log.destroy_console_logger(logger)
	context.logger = logger

	cfg := DEFAULT_CONFIG
	ok, failure := parse_flags(&cfg)
	if !ok {
		if len(failure) > 0 do fmt.eprintf("{}\n", failure)
		fmt.println(USAGE)
		os.exit(2)
	}

	agent := agent_init(cfg, SESSION_DIR)
	agent.url = fmt.aprintf("{}/chat/completions", cfg.url)

	if len(cfg.prompt) > 0 {
		if err := agent_turn(&agent, cfg.prompt); err != nil {
			render_error(err)
			os.exit(1)
		}
		render_done()
		return
	}

	render_banner(agent.url)
	buf := make([dynamic]byte, 0, 256)
	defer delete(buf)
	tmp := make([]byte, 1)
	r := os.stdin

	for {
		render_input()
		clear(&buf)
		for {
			n, rerr := os.read(r, tmp)
			if n == 0 || rerr != nil {
				fmt.println()
				os.exit(0)
			}
			if tmp[0] == '\n' do break
			append(&buf, tmp[0])
		}
		line := strings.trim(string(buf[:]), " \t\r\n")
		if len(line) == 0 do continue
		if line == "quit" || line == "exit" do os.exit(0)

		if strings.has_prefix(line, "/skill:") {
			name := line[7:]
			found := false
			for s in agent.skills {
				if s.name != name do continue
				found = true
				if len(s.body) == 0 {
					render_warn("[skill] empty body")
				} else if err := agent_turn(&agent, s.body); err != nil do render_error(err)
				break
			}
			if !found do render_warn(fmt.aprintf("[skill] not found: {}", name))
			continue
		}

		if err := agent_turn(&agent, line); err != nil do render_error(err)
	}
}

