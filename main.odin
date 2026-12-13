package main

import flags "core:flags"
import "core:fmt"
import "core:log"
import "core:os"

USAGE :: "usage: odin-agent --url URL --prompt TEXT [--model MODEL]"

main :: proc() {
	logger := log.create_console_logger(.Info)
	defer log.destroy_console_logger(logger)
	context.logger = logger

	cfg: Config
	if err := flags.parse(&cfg, os.args[1:], flags.Parsing_Style.Unix); err != nil {
		switch v in err {
		case flags.Parse_Error:
			log.errorf("flags: {}", err)
			fmt.println(USAGE)
			os.exit(2)
		case flags.Open_File_Error:
			log.errorf("flags: {}", err)
			fmt.println(USAGE)
			os.exit(2)
		case flags.Validation_Error:
			log.errorf("flags: {}", err)
			fmt.println(USAGE)
			os.exit(2)
		case flags.Help_Request:
			fmt.println(USAGE)
			os.exit(0)
		}
	}

	if cfg.url == "" {
		cfg.url = "http://127.0.0.1:8080/v1"
	}
	if cfg.prompt == "" {
		log.errorf("--prompt is required")
		fmt.println(USAGE)
		os.exit(2)
	}

	url := fmt.aprintf("%s/chat/completions", cfg.url)
	req := ChatRequest {
		model    = cfg.model,
		messages = {ChatMessage{role = .user, content = cfg.prompt}},
		stream   = true,
	}

	if e := run_stream(url, req); e != nil {
		switch v in e.? {
		case Connection:
			log.errorf("connection failed: {}", v.code)
			os.exit(1)
		case HttpStatus:
			log.errorf("HTTP {} from server: {}", v.status, v.body)
			os.exit(1)
		case JsonEncode:
			log.errorf("request encode failed: {}", v.err)
			os.exit(3)
		case JsonDecode:
			log.errorf("response decode failed: {}", v.err)
			os.exit(3)
		case FlagFailure:
			log.errorf("flag failure: {}", v.err)
			os.exit(2)
		}
	}
	log.infof("stream complete: {} tokens", sse.tokens)
}

