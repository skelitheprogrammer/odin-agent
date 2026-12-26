package main

// Skill discovery: scan skill directories, read SKILL.md frontmatter into the
// system prompt, load the full body on demand.

import "core:os"
import "core:fmt"
import "core:strings"

Skill :: struct {
	name:        string,
	description: string,
	path:        string,
	body:        string,
}

SKILL_DIRS :: []string{
	".pi/skills",
	"skills",
	"~/.pi/agent/skills",
}

skills_scan :: proc(dirs: ..string) -> []Skill {
	dyn := make([dynamic]Skill, 0, 16)
	defer delete(dyn)
	for dir in dirs {
		path := expand_home(dir)
		if len(path) == 0 || !os.exists(path) do continue
		w := os.walker_create_path(path)
		for fi, ok := os.walker_walk(&w); ok; fi, ok = os.walker_walk(&w) {
			if fi.name != "SKILL.md" do continue
			text, err := read_text(fi.fullpath)
			if err != nil do continue
			s := parse_skill(text, fi.fullpath)
			if len(s.name) > 0 do append(&dyn, s)
		}
		os.walker_destroy(&w)
	}
	out := make([]Skill, len(dyn))
	copy(out, dyn[:])
	return out
}

// Frontmatter between the first two --- lines; body is everything after.
parse_skill :: proc(text: string, path: string) -> Skill {
	s := Skill{path = path}
	if !strings.has_prefix(text, "---") do return s

	end := strings.index(text[3:], "\n---")
	if end < 0 do return s
	fm := text[3 : 3 + end]
	rest := text[3 + end + 4:]

	for line in strings.split(fm, "\n") {
		t := strings.trim(line, " \t\r\n")
		if strings.has_prefix(t, "name:") {
			s.name = strings.trim(t[5:], " \t\r\n")
		} else if strings.has_prefix(t, "description:") {
			s.description = strings.trim(t[12:], " \t\r\n")
		}
	}
	s.body = strings.trim(rest, " \t\r\n")
	return s
}

// Expand a leading ~ to $HOME; empty when HOME is unset.
expand_home :: proc(dir: string) -> string {
	if !strings.has_prefix(dir, "~") do return dir
	home := os.get_env("HOME", context.temp_allocator)
	if len(home) == 0 do return ""
	if len(dir) > 1 && dir[1] != '/' do return fmt.aprintf("{}/{}", home, dir[1:])
	return fmt.aprintf("{}{}", home, dir[1:])
}

// One line per skill for the system prompt.
skill_listing :: proc(skills: []Skill) -> string {
	out := make([dynamic]string, 0, len(skills))
	defer delete(out)
	for s in skills {
		append(&out, fmt.aprintf("- {}: {}", s.name, s.description))
	}
	return join(out[:], "\n")
}

// Full body of a named skill, empty when absent.
skill_body :: proc(skills: []Skill, name: string) -> string {
	for s in skills {
		if s.name == name do return s.body
	}
	return ""
}