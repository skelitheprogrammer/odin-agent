package main

import "core:testing"
import "core:fmt"
import "core:time"

@(test)
test_exec_echo :: proc(t: ^testing.T) {
	out, code, err := exec([]string{"/bin/sh", "-c", "echo hello from tool"}, 10 * time.Second)
	testing.expect(t, err == nil, fmt.aprintf("err: {}", err))
	testing.expect(t, code == 0, fmt.aprintf("code: {}", code))
	testing.expect(t, out == "hello from tool\n", fmt.aprintf("out: {:?}", out))
}

@(test)
test_exec_big :: proc(t: ^testing.T) {
	cmd := "for i in $(seq 1 100); do echo abcdefghij; done"
	out, code, err := exec([]string{"/bin/sh", "-c", cmd}, 10 * time.Second)
	testing.expect(t, err == nil, fmt.aprintf("err: {}", err))
	testing.expect(t, code == 0, fmt.aprintf("code: {}", code))
	testing.expect(t, len(out) == 1100, fmt.aprintf("len: {}", len(out)))
	if len(out) >= 22 {
		testing.expect(t, out[:22] == "abcdefghij\nabcdefghij\n", fmt.aprintf("head: {:?}", out[:22]))
	} else do testing.expect(t, false, fmt.aprintf("head too short: {:?}", out))
}

@(test)
test_find :: proc(t: ^testing.T) {
	res := run_find(`{"pattern": ".odin", "path": "src"}`)
	if DEBUG_DUMP do fmt.eprint("find out:\n{}\n", res.content)
	testing.expect(t, !res.is_error, "find errored")
	testing.expect(t, len(res.content) > 0, "find empty")
}

@(test)
test_join :: proc(t: ^testing.T) {
	parts := make([dynamic]string)
	append(&parts, "src/agent.odin")
	append(&parts, "src/ai.odin")
	got := join(parts[:], "\n")
	testing.expect(t, got == "src/agent.odin\nsrc/ai.odin", fmt.aprintf("got: {:?}", got))
	delete(parts)
}