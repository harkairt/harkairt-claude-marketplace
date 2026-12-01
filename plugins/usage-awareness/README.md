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

## Config

The `config` file in the plugin has this key:

- `FETCH_INTERVAL_SECONDS` (default `120`): the plugin gets the usage from the API again only when the cache is older than this. All sessions use the same cache.

## Data source

The plugin sends `GET https://api.anthropic.com/api/oauth/usage` with the OAuth token of Claude Code. It reads the token from the macOS keychain (`Claude Code-credentials`), or from `~/.claude/.credentials.json`. The cache is `/tmp/claude_usage_awareness/usage.json`. If the request fails, the plugin uses the last cache and does not stop the session.

## Test

```sh
./test.sh
```
