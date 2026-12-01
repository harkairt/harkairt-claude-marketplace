# usage-awareness

This plugin tells Claude when the plan usage of your account is high. It reads the 5-hour limit and the 7-day limit, the same numbers that `/usage` shows. When a limit gets to a threshold, the plugin adds your rule text to the session.

## Rules

Your rules are in `${CLAUDE_PLUGIN_DATA}/rules/`. On the first run, the plugin copies the default rules into this directory. After that, the plugin does not change the files.

The filename gives the limit and the threshold: `<limit>_<threshold>.md`.

- `5h_` is the 5-hour limit. `7d_` is the 7-day limit.
- The number is the threshold in percent.
- The file text is the rule.

Examples: `5h_80.md`, `5h_95.md`, `7d_90.md`.

The plugin examines each limit separately. For each limit, it uses the file with the highest threshold that is equal to or less than the current percent. Thus, a maximum of 2 rules apply at the same time: 1 for the 5-hour limit and 1 for the 7-day limit.

To change a threshold, rename the file. To change a rule, edit the file. To add a stricter rule, add a file with a higher threshold. The plugin ignores files with other names.

The default rules are `5h_80.md` and `7d_90.md`. They tell Claude to send the work to the Codex plugin.

## When Claude gets a notice

- A rule starts to apply, or a different rule of the same limit starts to apply.
- All rules of a limit stop applying, for example after the limit resets. The notice tells Claude that the earlier rules of that limit do not apply.
- The context is compacted. The notice gives all rules that apply again.

Each session keeps its own state. Subagents do not get notices.

## Data source

Each session has its own usage file: `/tmp/claude_usage_awareness/sessions/<session id>.usage.json`. Thus each session sees only the usage of its own account, also when the desktop app and the terminal use different accounts.

- The mod (`hooks/register.ts`) writes the file. It reads the usage from the Claude Code session (`$.session.usage()`): the same numbers that each reply of the model gives. It writes the file when the session starts, after each reply of the model, and after each turn. It sends no request. The mod runs in the terminal and in the Code tab of the desktop app.
- The shell hook reads only the file of its own session.
- Before the first reply of the model, the session has no file. Then the hook does nothing.
- When the session ends, the mod deletes the file.

The plugin does not call the usage API and does not read a token.

## Test

```sh
./test.sh
claude plugin test .
```

`test.sh` tests the shell hook. `claude plugin test` tests the mod.
