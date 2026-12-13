# Plan: Odin one-shot AI caller for RustingStrata

## Context

You want a simple AI caller in Odin. It sends one prompt to your RustingStrata inference engine and prints the streamed answer. The engine runs locally and exposes an OpenAI-compatible API on `http://127.0.0.1:8080/v1` (per RustingStudio/RustingStrata docs). Scope is a POC: one prompt in, streamed answer out.

## Decisions made

- Transport: `vendor:curl` (libcurl 8.24.0, present at `/usr/lib/odin/vendor/curl`).
- CLI parsing: `core:flags` with `flags.parse` (errors return, not exit).
- Logging: `core:log` console logger, level `.Info`.
- Endpoint: OpenAI-compatible `POST /v1/chat/completions` with `stream: true`.
- Run mode: one-shot. No chat loop, no history.
- Output: print tokens as they stream (SSE lines).
- Repo not initialized yet: `git init` is the first step.

## Approach

- One package, split into modules. `main.odin` is only the composition root: parse flags, wire modules, call one entry procedure.
- Type-first API layer (`ai.odin`):
  - `ChatRequest :: struct` with `model: string` (empty = omit), `messages: []ChatMessage`, `stream: bool`.
  - `ChatMessage :: struct { role: Role, content: string }` with `Role :: enum { system, user, assistant }`.
  - SSE decode result as a union: `StreamEvent :: union { DeltaToken, Done, Malformed }` — one member per case, no string comparisons.
  - `ClientError :: union { Connection(curl.code), HttpStatus(int, string), Json(string), Flag(flags.Error) }` — one union holds every error from curl, JSON, and flags.
- Stream layer (`stream.odin`): owns the curl easy handle and the write callback; feeds lines into `StreamEvent` parsing; prints deltas.
- Transport layer (`transport.odin`): thin wrapper over curl setup/teardown; returns curl codes into `ClientError.Connection`.
- Config (`config.odin`): flags struct plus defaults (`--url` = `http://127.0.0.1:8080/v1`, `--prompt` required, `--model` optional); parse via `flags.parse`.
- Logging: `main.odin` creates one console logger (`log.create_console_logger`, level `.Info`); modules log request start, parse failures, and errors with `log.infof`/`log.errorf`. Token printing stays separate from logs.
- Errors flow upward as `ClientError`; only `main.odin` catches it, logs it, and exits.

## Files to modify

- `main.odin` — composition root only: flags, wiring, exit code.
- `config.odin` — flags struct and defaults.
- `ai.odin` — request/response types, enums, unions.
- `stream.odin` — curl handle, write callback, SSE parsing to `StreamEvent`.
- `transport.odin` — curl init/perform/cleanup wrapper.
- `PLAN.md` — this plan.

## Reuse

- `vendor:curl`: `easy_init`, `easy_setopt`, `easy_perform`, `easy_cleanup`, `easy_getinfo`.
- `core:flags`: `parse`, `write_usage`.
- `core:encoding/json`: `decode_into`, encode request body.
- `core:log`: `create_console_logger`, `infof`, `errorf`, `destroy_console_logger`.

## Steps

- [x] `git init` and add `.gitignore` (binary output).
- [x] Write `ai.odin`: types, enums, unions.
- [x] Write `transport.odin` and `stream.odin`.
- [x] Write `config.odin`, then `main.odin` as the entry.
- [x] `odin check .` then `odin build .`.
- [ ] Manual run against the local RustingStrata server.

## Verification

- Start RustingStrata with its server enabled.
- `odin run . --prompt "Hello"` prints streamed tokens.
- Wrong URL: `ClientError` logged with `log.errorf`, exit non-zero.
- Bad flag: parse error logged, usage printed, exit non-zero.