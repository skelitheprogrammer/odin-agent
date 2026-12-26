package main

// Runtime configuration, filled by core:flags from CLI arguments.
Config :: struct {
	url:    string, // OpenAI-compatible base URL
	prompt: string, // required; checked in main
	model:  string, // optional; omitted from wire format when empty
}

// Defaults. Missing flags keep these values; flags.parse overrides them.
DEFAULT_CONFIG :: Config{
	url    = "http://127.0.0.1:9931/v1",
	prompt = "",
	model  = "",
}