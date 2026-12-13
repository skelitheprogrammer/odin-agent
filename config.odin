package main

// Runtime configuration, filled by core:flags from CLI arguments.
// Missing flags leave zero values; defaults are applied in main.
Config :: struct {
	url:    string, // OpenAI-compatible base URL
	prompt: string, // required; checked in main
	model:  string, // optional; omitted from wire format when empty
}

