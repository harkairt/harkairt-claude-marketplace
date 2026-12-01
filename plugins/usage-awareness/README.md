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

The `config` file in the plugin has these keys:

- `MOD_FRESH_SECONDS` (default `600`): while the cache from the mod is younger than this, the plugin uses it and does not call the API.
- `FETCH_INTERVAL_SECONDS` (default `300`): when the mod cache is older, the plugin calls the API a maximum of 1 time in this period. This limit applies also to a failed call.

All sessions of the same config dir use the same cache.

## Data source

Each Claude Code config dir has its own cache, because each config dir can use a different account. The cache is `/tmp/claude_usage_awareness/<key>/usage.json`. The key is the first 8 hex digits of the SHA-256 of the config dir path: `CLAUDE_CONFIG_DIR`, or `$HOME/.claude` when it is not set. The plugin uses the path exactly as it is in the variable. To find the key of a config dir:

```sh
printf '%s' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" | shasum -a 256 | cut -c1-8
```

1. The mod (`hooks/register.ts`) writes the cache. It reads the usage from the Claude Code session (`$.session.usage()`): the same numbers that each reply of the model gives. It writes the cache when the session starts and after each turn. It sends no request. The mod runs in the terminal and in the Code tab of the desktop app.
2. The API is the fallback. When the mod cache is old, the plugin sends `GET https://api.anthropic.com/api/oauth/usage` with the OAuth token of Claude Code. It reads the token from the macOS keychain item of the config dir, or from `<config dir>/.credentials.json`. The keychain item is the same item that Claude Code uses: `Claude Code-credentials` when `CLAUDE_CONFIG_DIR` is not set, and `Claude Code-credentials-<key>` when it is set. The plugin does not write the token to the output, a log, or a file.

The API can reply with HTTP 429 (too many requests). Then the plugin keeps the time from the `retry-after` header in `/tmp/claude_usage_awareness/<key>/api_retry_until`. Until that time, the plugin does not call the API for that config dir.

If a request fails, the plugin uses the last cache and does not stop the session.

## Test

```sh
./test.sh
claude plugin test .
```

`test.sh` tests the shell hooks against a local fake API. `claude plugin test` tests the mod.
