# Claude Code hooks: facts for three guard plugins

Date: 2026-12-09. Installed CLI: `claude --version` = 2.1.334.

Sources:

- Docs: https://code.claude.com/docs/en/hooks (fetched as `hooks.md`; it is newer than 2.1.334, see "Version note"), and https://code.claude.com/docs/en/tools-reference (section "Agent tool behavior").
- Changelog: https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md (top entry 2.1.341).
- Empirical: runs of `claude -p --model haiku` on 2.1.334 with logging hooks (settings file, and one scratch plugin loaded with `--plugin-dir`). Logs are cited as "empirical, 2.1.334". In the JSON samples, `<S>` stands for the scratchpad path and long fields are trimmed with `...`.

Version note: the docs and the changelog describe 2.1.341, which is newer than the installed 2.1.334. Where a doc claim is newer than 2.1.334 the text says so. Every behavior that matters for design was also checked on 2.1.334.

Where the docs and the test disagree: no disagreement was found on the points below. One doc gap is noted in Q1 (Stop hook inside auto mode with `SubagentHandback`, SubagentStop only).

## Summary

1. Stop: a Stop hook can block the stop. Both forms work and Claude sees the text: exit 2 with the reason on stderr, or JSON `{"decision":"block","reason":"..."}` on stdout with exit 0. The stdin has `last_assistant_message` (no transcript read needed), `stop_hook_active`, `transcript_path`. Guard against loops with `stop_hook_active`; Claude Code also ends the turn after 8 blocks in a row.
2. Agent tool: the matcher name is `Agent` (the tool_name in 2.1.334 is `Agent`; `Task` never appeared). `tool_input` has `description`, `prompt`, `subagent_type`, `model` (only if Claude set it) and `run_in_background`. `permissionDecision:"deny"` with a reason works and Claude sees the reason. `updatedInput` works and REPLACES the whole input (a partial object fails schema validation).
3. Main vs subagent: PreToolUse and PostToolUse stdin carries `agent_id` and `agent_type` only when the call is made inside a subagent. A main-agent call has no `agent_id` key. Caveat: with `claude --agent X`, the main agent has `agent_type` but still no `agent_id`. So "is a subagent" means "`agent_id` is present".
4. Plugin hooks fire for tool calls inside subagents (checked with a real plugin hooks.json), so the plugin must filter by `agent_id` itself.

## Q1. Stop hook (reply-lint)

### Short answer

- Block and continue: yes. Two equal forms, in both Claude sees the text:
  - Exit code 2, reason on stderr. Claude receives the stderr as the reason.
  - Exit code 0, JSON on stdout: `{"decision":"block","reason":"<text>"}`. `reason` is required with `block`.
  - A third form: `{"hookSpecificOutput":{"hookEventName":"Stop","additionalContext":"<text>"}}` keeps the turn going without being labeled a hook error (changelog 2.1.163).
- Stdin: the last assistant message is directly available as `last_assistant_message` (string, text content of Claude's final reply). No transcript parsing is needed. The docs say not to rely on `transcript_path` for this because the transcript is written asynchronously and may lag.
- `stop_hook_active` is `true` when Claude is already continuing because of a stop hook. Return without blocking when it is `true`. Claude Code also has a hard cap of 8 consecutive continuations (count resets when Claude calls a tool; env `CLAUDE_CODE_STOP_HOOK_BLOCK_CAP` changes it).
- SubagentStop: same output shape. Stdin adds `agent_id`, `agent_type`, `agent_transcript_path`; `last_assistant_message` is the subagent's final reply; `transcript_path` is still the main session's. Stop does NOT fire for subagents (only one Stop line was logged in a run with a subagent).

### Evidence

Docs (https://code.claude.com/docs/en/hooks):

- Section "Stop input": "`stop_hook_active` field is `true` when Claude Code is already continuing as a result of a stop hook. Check this value or process the transcript to avoid blocking on a condition that will never resolve." Also the 8-continuation cap and "`last_assistant_message` ... so hooks can access it without parsing the transcript file."
- Section "Stop decision control": `decision: "block"` prevents Claude from stopping, `reason` required; "A hook that blocks by exiting 2 routes the same way as `reason`: Claude receives the stderr message as the explanation".
- Section "Exit code 2 behavior per event": Stop = "Prevents Claude from stopping, continues the conversation"; SubagentStop = "Prevents the subagent from stopping".
- Section "SubagentStop input": fields listed above, plus `background_tasks` and `session_crons`.
- Section "Stop": does not run when the stop came from a user interrupt; API errors fire StopFailure instead.

Changelog:

- `last_assistant_message` added to Stop and SubagentStop: 2.1.47.
- `agent_id` and `agent_transcript_path` added to SubagentStop: 2.0.42.
- Stop and SubagentStop `hookSpecificOutput.additionalContext`: 2.1.163.
- Blocking loop cap of 8: 2.1.143.
- `background_tasks` and `session_crons` in Stop and SubagentStop input: 2.1.145.
- Bug fixed in 2.1.339 (newer than the installed CLI): "Stop hooks receiving an earlier turn's reply in `last_assistant_message` when a turn ended with no text". On 2.1.334 a final turn with no text (only tool calls) may give a stale value. Not reproduced, so unverified on 2.1.334.

Empirical, 2.1.334, plain Stop stdin (trimmed):

```json
{"session_id":"80a5aabe-...","transcript_path":"~/.claude/projects/.../80a5aabe-....jsonl","cwd":"<S>/work","permission_mode":"acceptEdits","effort":{"level":"medium"},"hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"FINISHED","background_tasks":[],"session_crons":[]}
```

Empirical, 2.1.334, block once with JSON (hook returns `{"decision":"block","reason":"LINT: your reply did not end with the token LINT-OK. Reply again and end with LINT-OK."}` when `stop_hook_active` is false, and exits 0 silently when it is true). The hook was called twice:

```json
{"hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"hello"}
{"hook_event_name":"Stop","stop_hook_active":true,"last_assistant_message":"hello\nLINT-OK"}
```

What Claude saw (session transcript): a user turn `Stop hook feedback:\nLINT: your reply did not end with the token LINT-OK. Reply again and end with LINT-OK.`, plus, in the API request, "Stop hook blocking error from command: ...: LINT: your reply did not end ...". Claude answered `hello\nLINT-OK`. Result: the block worked and the reason reached Claude.

Empirical, 2.1.334, block once with exit 2 and stderr text. Claude saw: `Stop hook feedback:\n[<hook command>]: LINT-EXIT2: your reply did not end with the token LINT-OK. Reply again and end with LINT-OK.` Claude answered `hello\n\nLINT-OK`. The text is prefixed with the hook command in square brackets (long, with the full path). The JSON form shows the reason without the command in the user-visible line.

Empirical, 2.1.334, `additionalContext` form: the hook returned `{"hookSpecificOutput":{"hookEventName":"Stop","additionalContext":"LINT-CTX: end your reply with the token LINT-OK."}}`. The transcript records `hook_additional_context` for event Stop with that text, and Claude's final reply was `hello\n\nLINT-OK`. It works without the "hook error" label.

Empirical, 2.1.334, SubagentStop with `acceptEdits` mode (blocks once with JSON). Two calls:

```json
{"hook_event_name":"SubagentStop","permission_mode":"acceptEdits","stop_hook_active":false,"agent_id":"ae7647b96083d4db3","agent_type":"general-purpose","last_assistant_message":"done"}
{"hook_event_name":"SubagentStop","permission_mode":"acceptEdits","stop_hook_active":true,"agent_id":"ae7647b96083d4db3","agent_type":"general-purpose","last_assistant_message":"done\n\nSUB-OK"}
```

The parent got the subagent's final reply `done\nSUB-OK`. Block works for subagents.

Empirical, 2.1.334, SubagentStop in `auto` permission mode (my user settings make `-p` start in auto mode when no `--permission-mode` is given): the subagent delivers its report through the `SubagentHandback` tool, so the SubagentStop input had NO `last_assistant_message` key at all, and the block was logged in the subagent transcript (`hook_blocking_error`) but the subagent did not run another turn: the parent got `done` without `SUB-OK`. This matches the doc note (hooks page, "SubagentStop input": with `SubagentHandback` (v2.1.271+), `last_assistant_message` is "the subagent's closing text, if any, which is not the delivered report"; the report is in `tool_input.message` of a PreToolUse/PostToolUse hook matched on `SubagentHandback`). The docs do not say that a block is ineffective there; that part is only observed once, in one run.

### Open points for Q1

- Stop hook on a reply made only of tool calls (no text): unverified on 2.1.334 (see 2.1.339 fix above).
- Exact length limits of `reason`: not found in the docs, not tested.

## Q2. PreToolUse on the Agent tool (agent-guard)

### Short answer

- Matcher: `Agent`. The official hooks page lists `Agent` among the PreToolUse matcher names and the tools reference names the tool `Agent`. In 2.1.334 the logged `tool_name` was `Agent` in all runs, and a matcher `Agent|Task` fired. `Task` is the old name; I found no changelog line that says when it was renamed, and I did not test a `Task`-only matcher, so whether `Task` still works as an alias is unverified. Use `Agent` (optionally `Agent|Task` for old CLIs).
- `tool_input` fields seen: `description`, `prompt`, `subagent_type`, `model`, `run_in_background`. `model` is present only if Claude set it. `run_in_background` appeared in some runs and not in others (Claude's choice). The docs table lists `prompt`, `description`, `subagent_type`, `model`. A call can also carry `name` (agent teams). Other optional fields (for example worktree isolation) were not seen and are unverified.
- Deny: yes. `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"..."}}` with exit 0. Claude sees the reason as a tool error. Exit 2 with stderr works the same way.
- `updatedInput`: yes, works for the Agent tool, and it REPLACES the whole input object (not a merge). A partial object `{"model":"sonnet"}` made the call fail schema validation. Send `{**tool_input, "model": "sonnet"}`. It works with `permissionDecision:"allow"` and also with no `permissionDecision` (tested in `acceptEdits` mode; in `auto` mode the docs say the changed call can be denied unless `permissionDecision` is set, see "PreToolUse updatedInput in auto mode").

### Evidence

Docs (hooks page): "PreToolUse" intro lists `Agent` as a matcher name. Section "PreToolUse input", subsection "Agent": fields `prompt`, `description`, `subagent_type`, `model` ("Optional model alias to override the default"). Section "PreToolUse decision control": `updatedInput` "Replaces the entire input object, so include unchanged fields alongside modified ones"; `permissionDecisionReason` "For `"deny"`, shown to Claude"; "A hook that blocks by exiting 2 routes the same way as `"deny"`: Claude sees the stderr message as the denial reason." The docs also say `resolvedModel` in the PostToolUse `tool_response` "names the model the subagent started on, which can differ from the `model` value in `tool_input`, such as when `availableModels` or another override applies": so a pure input check does not prove the final model.

Changelog: `updatedInput` allowed with `ask`: 2.1.0. `updatedInput` validated like Claude's own input, unknown keys dropped, input the tool rejects denies the call: 2.1.300. `permissions.deny` rules now override a hook's `ask`: 2.1.101.

Empirical, 2.1.334, PreToolUse stdin for Agent (trimmed):

```json
{"session_id":"80a5aabe-...","cwd":"<S>/work","permission_mode":"acceptEdits","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"description":"Write sub output file","prompt":"Read ./input2.txt, then write ./out-sub.txt containing sub, then reply done.","subagent_type":"general-purpose","model":"haiku","run_in_background":false},"tool_use_id":"toolu_01Y3..."}
```

The same call made by the main agent has no `agent_id` and no `agent_type`.

Empirical, 2.1.334, deny (hook denies when `tool_input.model != "sonnet"`). Claude asked for haiku. The hook ran, the Agent call did not run, and PostToolUse did not fire. The tool result Claude got was an error:

```
PreToolUse:Agent hook error: agent-guard: reviewer subagents must set model sonnet. Call Agent again with model: sonnet.
```

Claude then told the user "A PreToolUse hook blocked it with this error..." and did not retry (the prompt had insisted on haiku). In the exit-2 variant the error text was `PreToolUse:Agent hook error: [<hook command>]: agent-guard (exit 2): reviewer subagents must set model sonnet.` (the JSON deny form omits the command prefix, so it is cleaner).

Empirical, 2.1.334, `updatedInput`, full input with model changed (`permissionDecision:"allow"`, `updatedInput` = original input plus `"model":"sonnet"`). PreToolUse saw `model:"haiku"`; PostToolUse (same call) saw the rewritten input and the subagent ran on Sonnet:

```json
{"hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"description":"check","prompt":"Reply with the word done.","subagent_type":"general-purpose","model":"sonnet"},"tool_response":{"status":"async_launched","resolvedModel":"claude-sonnet-5-5", ...}}
```

The same result with no `permissionDecision` (only `updatedInput`): `tool_input.model` = `"sonnet"`, `resolvedModel` = `"claude-sonnet-5-5"`, `status` = `"completed"`.

Empirical, 2.1.334, partial `updatedInput` `{"model":"sonnet"}` with `allow`: the call failed and Claude saw:

```
PreToolUse hook for Agent returned updatedInput that failed schema validation: Agent failed due to the following issues:
The required parameter `description` is missing
The required parameter `prompt` is missing
The tool input from the model was valid; the hook's rewrite of it was not.
```

So the input is replaced, not merged, and the call is lost on a partial rewrite (it is not silently merged).

### Open points for Q2

- A subagent type whose definition (frontmatter) sets its own `model`, with no `model` in `tool_input`: the hook sees no `model` key, and the real model comes from the agent definition or from inheritance. Not tested. A "reject if model != sonnet" rule must decide what to do for a missing `model`: deny, or rewrite to add it.
- Model values: the test used the alias `"sonnet"`. A guard should also decide on full ids such as `claude-sonnet-5-5`. Not tested.
- `updatedInput` does not need to be requested in `auto` mode with `allow`; the docs describe a risk of denial in `auto` mode when `permissionDecision` is absent. Not tested here (the test sessions used `acceptEdits`).

## Q3. Main agent vs subagent (orchestrator-guard)

### Short answer

- Yes, the stdin tells them apart, with two common input fields:
  - `agent_id`: present only when the hook fires inside a subagent (or an in-process teammate). Absent on the main agent, also absent with `--agent`.
  - `agent_type`: the agent name, for example `general-purpose`, `Explore`, or `my-plugin:reviewer`. Present inside a subagent, and also present on the main agent when the session was started with `--agent` or the `agent` setting. For subagents, the subagent's type wins over the session's `--agent`.
  - So the reliable test for "this call is by a subagent" is `"agent_id" in input`. Do not use `agent_type` alone.
- Yes, plugin hooks fire for tool calls inside subagents. The same hooks run as in the main conversation, and the input carries `agent_id` and `agent_type`.
- Not covered by hooks: files that the user adds with `@` in the prompt are inserted without a Read call, so no PreToolUse/PostToolUse (Read) fires for them. Reads that Claude makes through Bash (`cat`) are Bash calls, not Read calls (this happened in my first test run: Haiku used `cat` and `printf >` instead of Read/Write until Bash was disallowed).

### Evidence

Docs (hooks page): section "Common input fields", table for `agent_id` and `agent_type` (text quoted above), "`agent_type` ... Present when the session uses `--agent` or the hook fires inside a subagent." Section "Hook locations": "Hooks from settings files, managed policy settings, and plugins also run inside subagents. When a subagent calls a tool, tool events such as `PreToolUse` and `PostToolUse` fire the same configured hooks as in the main conversation, and the input carries the `agent_id` and `agent_type` common input fields that identify the subagent." PreToolUse intro: `@`-mentioned files give no PreToolUse hook.

Changelog: `agent_id` (for subagents) and `agent_type` (for subagents and `--agent`) added to hook events: 2.1.69. `agent_type` in SessionStart input: 2.1.2. Later fixes added the two fields to PreCompact/PostCompact (2.1.323) and InstructionsLoaded.

Empirical, 2.1.334, settings-file hooks, main agent then subagent in the same session (Bash disallowed so Haiku used Read and Write). Reduced to key fields:

```
PreToolUse  Read  agent_id=null  agent_type=null  input.txt     <- main
PreToolUse  Write agent_id=null  agent_type=null  out-main.txt  <- main
PreToolUse  Read  agent_id=abce6455ae0536aaa agent_type=general-purpose input2.txt   <- subagent
PreToolUse  Write agent_id=abce6455ae0536aaa agent_type=general-purpose out-sub.txt  <- subagent
PreToolUse  Read  agent_id=null  agent_type=null  out-sub.txt   <- main (checking)
```

PostToolUse for Read and Write had the same field pattern. The raw main-agent line had no `agent_id` key and no `agent_type` key (`null` above is jq output for a missing key). A subagent line:

```json
{"session_id":"80a5aabe-...","cwd":"<S>/work","permission_mode":"acceptEdits","agent_id":"acdb73899fa332494","agent_type":"general-purpose","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"<S>/work/out-sub.txt","content":"sub\n"},"tool_use_id":"toolu_01A5..."}
```

Note: the Agent tool call itself is a main-agent call (PreToolUse and PostToolUse for `Agent` carry no `agent_id`), and a subagent that starts another subagent would show its own `agent_id` (not tested).

Empirical, 2.1.334, session started with `claude --agent general-purpose` (main agent, no subagent): `PreToolUse Read` had `agent_id` absent and `agent_type = "general-purpose"`. This proves `agent_type` alone cannot separate main from subagent in an `--agent` session.

Empirical, 2.1.334, plugin hooks: a scratch plugin (`--plugin-dir`, `hooks/hooks.json` with a PreToolUse `Read|Write` command hook) logged both calls of a run with a subagent:

```
Read  agent_id=null                 agent_type=null              input.txt   (main)
Read  agent_id=ae4ded9d28f3c71a1    agent_type=general-purpose   input2.txt  (subagent)
```

So a plugin hook fires inside subagents and gets the same fields.

### Open points for Q3

- Teammates (agent teams): the doc says `agent_id` also marks an in-process teammate. Not tested.
- A subagent that starts another subagent: not tested.
- Background subagents: in one run the Agent call returned `status: "async_launched"` (a background subagent), and its Read and Write calls still carried `agent_id` and `agent_type` (empirical, 2.1.334). The foreground case was seen in other runs. Both carry the fields.

## Design impact

- reply-lint: can read the final reply from `last_assistant_message` of a Stop hook and force a rewrite with `{"decision":"block","reason":...}` (or exit 2); it must return without blocking when `stop_hook_active` is true and expect a hard stop after 8 blocks; it cannot lint a reply that ended by a user interrupt or an API error, may see a stale reply on 2.1.334 when the last turn had no text, and a SubagentStop lint must not rely on `last_assistant_message` or on a block in auto mode, where the report goes through `SubagentHandback`.
- agent-guard: can match `Agent` on PreToolUse, read `subagent_type`, `model`, `prompt` and deny with a reason that Claude sees, or rewrite with `updatedInput` (send the whole input plus `model:"sonnet"`; a partial object breaks the call); it cannot see the final model (only `resolvedModel` later in PostToolUse), must handle a missing `model` (agent-definition default), and its `updatedInput` may be denied in auto mode unless it also sets `permissionDecision`.
- orchestrator-guard: can count main-agent Edit, Write and Read calls by testing that `agent_id` is absent in PreToolUse/PostToolUse stdin (hooks from plugins also fire inside subagents, so the filter is required); it cannot use `agent_type` for this (it is set on the main agent with `--agent`), cannot see `@`-mentioned file reads or file changes made through Bash, and counts only in-session calls (the Agent call itself counts as main).
