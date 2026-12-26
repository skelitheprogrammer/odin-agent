package main

// Colored terminal output: one block per turn, labels in ANSI color, tool
// output indented and capped so long results stay readable. No cursor
// control, no alternate screen. Color auto-detects the terminal and honors
// NO_COLOR / TERM=dumb through core:terminal.

import "core:fmt"
import "core:os"
import "core:strings"
import "core:terminal"
import "core:terminal/ansi"

Palette :: struct {
	reset: string,
	dim:   string,
	you:   string,
	tool:  string,
	ok:    string,
	er:    string,
	warn:  string,
}

MAX_LINES :: 40
MAX_CHARS :: 4000
MAX_ARGS :: 240


sgr :: proc(codes: string) -> string {
	return fmt.aprintf("{}{}m", ansi.CSI, codes)
}

color_on :: proc() -> bool {
	return terminal.is_terminal(os.stdout) && terminal.color_enabled && !terminal.is_dumb
}

pal: Palette
pal_built: bool

palette :: proc() -> ^Palette {
	if !pal_built {
		pal_built = true
		if color_on() {
			pal = Palette {
				reset = sgr(ansi.RESET),
				dim   = sgr(ansi.FAINT),
				you   = sgr(ansi.BOLD + ";" + ansi.FG_BRIGHT_CYAN),
				tool  = sgr(ansi.BOLD + ";" + ansi.FG_BRIGHT_YELLOW),
				ok    = sgr(ansi.FG_BRIGHT_GREEN),
				er    = sgr(ansi.BOLD + ";" + ansi.FG_BRIGHT_RED),
				warn  = sgr(ansi.FG_YELLOW),
			}
		}
	}
	return &pal
}

// Wraps text in one SGR code, then resets. Plain text when color is off.
paint :: proc(code: string, s: string) -> string {
	p := palette()
	if len(p.reset) == 0 do return s
	return fmt.aprintf("{}{}{}", code, s, p.reset)
}

// Collapses newlines and truncates, for one-line previews.
one_line :: proc(s: string, max: int) -> string {
	out := make([dynamic]u8, 0, min(len(s), max))
	defer delete(out)
	for i := 0; i < len(s) && len(out) < max; i += 1 {
		c := s[i]
		if c == '\n' || c == '\r' do c = ' '
		append(&out, c)
	}
	if len(s) > max do append(&out, '.')
	return strings.clone(string(out[:]))
}

// Caps a multi-line body to MAX_LINES / MAX_CHARS and notes what was dropped.
cap_text :: proc(s: string) -> string {
	lines := strings.split(s, "\n")
	if len(lines) <= MAX_LINES && len(s) <= MAX_CHARS do return s
	out := make([dynamic]string, 0, min(len(lines), MAX_LINES))
	defer delete(out)
	used := 0
	kept := 0
	for l, i in lines {
		if i >= MAX_LINES || used + len(l) + 1 > MAX_CHARS do break
		append(&out, l)
		used += len(l) + 1
		kept += 1
	}
	append(&out, fmt.aprintf("... {} more lines", len(lines) - kept))
	return join(out[:], "\n")
}

// Prefixes every line with a gutter so nested output reads as a block.
indent :: proc(s: string, pad: string) -> string {
	out := make([dynamic]u8, 0, len(s) + 64)
	defer delete(out)
	at_line := true
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if at_line {
			append(&out, pad)
			at_line = false
		}
		append(&out, c)
		if c == '\n' do at_line = true
	}
	return strings.clone(string(out[:]))
}

render_banner :: proc(url: string) {
	p := palette()
	fmt.println(paint(p.dim, fmt.aprintf("odin-agent url {}", url)))
}

render_prompt :: proc(user: string) {
	p := palette()
	fmt.println()
	fmt.println(fmt.aprintf("{} {}", paint(p.you, "[you]"), user))
}

render_input :: proc() {
	p := palette()
	fmt.print(paint(p.you, "> "))
}

render_tool :: proc(name: string, args: string) {
	p := palette()
	fmt.println()
	fmt.println(fmt.aprintf("{} {}", paint(p.tool, "[tool]"), name))
	if len(args) > 0 do fmt.println(paint(p.dim, indent(one_line(args, MAX_ARGS), "  ")))
}

render_result :: proc(content: string, is_error: bool) {
	body := indent(cap_text(strings.trim(content, "\n")), "  ")
	if is_error {
		fmt.println(paint(palette().er, body))
	} else {
		fmt.println(body)
	}
}

render_warn :: proc(msg: string) {
	fmt.println(paint(palette().warn, msg))
}

// Per-round token counts. Skipped when the endpoint sent no usage block.
render_usage :: proc(u: Usage) {
	p := palette()
	fmt.println(
		paint(
			p.dim,
			fmt.aprintf(
				"[ctx] in={} out={} total={}",
				u.prompt_tokens,
				u.completion_tokens,
				u.total_tokens,
			),
		),
	)
}

// Running totals for one turn, across every round.
render_ctx :: proc(u: Usage) {
	p := palette()
	fmt.println(
		paint(
			p.dim,
			fmt.aprintf(
				"[ctx total] in={} out={} total={}",
				u.prompt_tokens,
				u.completion_tokens,
				u.total_tokens,
			),
		),
	)
	fmt.println()
}

render_done :: proc() {
	p := palette()
	fmt.println(paint(p.ok, "[done]"))
	fmt.println()
}

render_error :: proc(err: Client_Error) {
	p := palette()
	switch v in err {
	case Connection:
		fmt.println(paint(p.er, fmt.aprintf("[error] connection failed: {}", v.code)))
	case Http_Status:
		fmt.println(paint(p.er, fmt.aprintf("[error] HTTP {}: {}", v.status, v.body)))
	case Json_Encode:
		fmt.println(paint(p.er, fmt.aprintf("[error] encode failed: {}", v.err)))
	case Json_Decode:
		fmt.println(paint(p.er, fmt.aprintf("[error] decode failed: {}", v.err)))
	case Flag_Failure:
		fmt.println(paint(p.er, fmt.aprintf("[error] {}", v.message)))
	}
	fmt.println()
}

