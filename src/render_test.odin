package main

// Tests for the display helpers: truncation, indenting, one-line collapse.

import "core:testing"
import "core:strings"
import "core:terminal/ansi"

@(test)
test_one_line :: proc(t: ^testing.T) {
	testing.expect(t, one_line("a\nb\r\nc", 100) == "a b  c", "newlines collapse to spaces")
	testing.expect(t, len(one_line(strings.repeat("x", 500), 20)) == 21, "truncation adds one marker")
	testing.expect(t, one_line("", 10) == "", "empty stays empty")
}

@(test)
test_cap_text :: proc(t: ^testing.T) {
	small := strings.repeat("l\n", 5)
	testing.expect(t, cap_text(strings.trim(small, "\n")) == "l\nl\nl\nl\nl", "short bodies pass through")

	big := make([dynamic]string, 0, MAX_LINES + 200)
	defer delete(big)
	for i := 0; i < MAX_LINES + 200; i += 1 do append(&big, "line")
	joined := join(big[:], "\n")
	out := cap_text(joined)
	lines := strings.split(out, "\n")
	testing.expect(t, len(lines) == MAX_LINES + 1, "capped to MAX_LINES plus the dropped note")
	testing.expect(t, strings.has_prefix(lines[MAX_LINES], "... 200 more lines"), "note states the count")
}

@(test)
test_sgr :: proc(t: ^testing.T) {
	testing.expect(t, sgr(ansi.FG_RED) == ansi.CSI + ansi.FG_RED + ansi.SGR, "single code wraps cleanly")
	testing.expect(t, sgr(ansi.BOLD + ";" + ansi.FG_BRIGHT_CYAN) == ansi.CSI + "1;96m", "joined codes stay one sequence")
}

@(test)
test_indent :: proc(t: ^testing.T) {
	testing.expect(t, indent("a\nb", "  ") == "  a\n  b", "every line gets the gutter")
	testing.expect(t, indent("", "  ") == "", "empty stays empty")
	testing.expect(t, indent("a\n\nb", "  ") == "  a\n  \n  b", "blank lines keep the gutter")
}