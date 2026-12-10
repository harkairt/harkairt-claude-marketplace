# totp

This plugin gives Claude the TOTP codes of your internal test accounts. A TOTP code is the 6-digit code that an authenticator app shows for 2FA or MFA. The plugin keeps its own store of base32 secrets. Your other TOTP codes stay in your authenticator app.

## Security model

The plugin protects your important TOTP codes by separation. Their secrets never go into this store, so an agent cannot get them from the plugin. No MCP tool returns a secret, and the server log does not contain tool arguments.

Agents run as your operating-system user. An agent with the Bash tool can read the store file if it tries. Thus the store is for test accounts only.

> **CAUTION:** Do not add the secret of a real or important account. An agent with Bash access can read the store file.

## Requirements

- macOS or Linux. Windows does not work, because the file lock uses `fcntl`.
- `python3` on the `PATH`. The plugin uses only the Python standard library.

## Install

1. Add the marketplace:
   ```bash
   claude plugin marketplace add harkairt/harkairt-claude-marketplace
   ```
2. Install the plugin:
   ```bash
   claude plugin install totp@harkairt-claude-marketplace
   ```
3. Start a new Claude Code session.
4. In the Claude Code terminal, run `/mcp`. Make sure that `totp` shows as connected.

## Add a test account

When you turn on 2FA, most sites show a QR code and a text key, for example `JBSW Y3DP EHPK 3PXP`. The plugin uses the text key. This key is the base32 secret.

1. On the site, turn on 2FA for the test account.
2. If the site shows only a QR code, look for a link such as "Can't scan it?". Copy the text key.
3. In a terminal, run the `add` command with a name for the entry:
   ```bash
   python3 <path to totp.py> add staging-admin --label "Staging, admin user"
   ```
4. At the hidden prompt, paste the secret and push Enter.
5. If the site asks for a code to finish the setup, enter the code that the command prints.

Claude Code installs the script in `~/.claude/plugins/cache/harkairt-claude-marketplace/totp/<version>/totp.py`. When the store is empty, the `list` tool gives the full command with this path. Thus you can also ask Claude to list the TOTP entries.

### Secret format

- The plugin ignores spaces and dashes, and accepts lowercase letters.
- The valid characters are the letters A to Z and the digits 2 to 7.
- The defaults are 6 digits, a period of 30 seconds and SHA1. Most sites use these values.
- If the site gives other values, add `--digits`, `--period` or `--algorithm` to the `add` command.

### Entry names

An entry name has lowercase letters, digits, `.`, `_` and `-`, with a maximum of 64 characters. For example: `staging-admin`, `qa.billing-user`.

## Use it with Claude

The server tells Claude to use these tools when a test login asks for a 2FA, MFA, OTP, authenticator, verification or security code. You can also ask for a code, for example:

- "Log in to staging as the admin test user. Get the 2FA code from the totp tools."
- "Give me the current TOTP code for staging-admin."

| Tool | What it does |
|---|---|
| `list` | Lists the entries: name, label, digits, period, algorithm, and who added the entry. |
| `code` | Returns the current code of one entry and how long it stays valid. If fewer than `min_seconds` (default 5) are left, it waits for the next code. |
| `add` | Stores the secret of a test account under a new name and returns the first code. Claude uses it when it turns on 2FA for a test account. It cannot replace an entry that exists. |

No tool returns a secret, replaces an entry or removes an entry. Only the terminal commands replace or remove entries.

## Terminal commands

| Command | What it does |
|---|---|
| `add <name>` | Adds an entry. Reads the secret at a hidden prompt, or one line from stdin. Prints the first code. |
| `add <name> --replace` | Replaces an entry that exists. Without `--replace`, `add` refuses a name that exists. |
| `list` | Lists the entries without their secrets, and shows the path of the store. |
| `code <name>` | Prints the current code of an entry. |
| `remove <name>` | Removes an entry. |

Each of these commands accepts `--store <path>` for a different store file. The `serve` command starts the MCP server. Claude Code runs it, so you do not.

## Store

The store is `~/.claude/plugins/data/totp-harkairt-claude-marketplace/store.json`.

- The file is JSON. The secrets in it are not encrypted.
- Only your user can read the file (mode 600) and its folder (mode 700).
- The file is not in the repository. Your secrets never go into git.
- Backups of your home folder, for example Time Machine, contain the file.

The plugin uses the first of these that is set:

1. The `--store` option. Only the terminal commands have it.
2. The `TOTP_STORE` environment variable.
3. `store.json` in `CLAUDE_PLUGIN_DATA`. Claude Code sets this variable for the MCP server.
4. The default path above.

## Uninstall

> **CAUTION:** To keep your secrets, uninstall with `--keep-data`. Without this flag, Claude Code deletes the store folder.

```bash
claude plugin uninstall totp --keep-data
```

## Optional: block the Read tool

To stop the Read tool from opening the store, add this deny rule to `~/.claude/settings.json`:

```json
{
  "permissions": {
    "deny": ["Read(~/.claude/plugins/data/totp-harkairt-claude-marketplace/**)"]
  }
}
```

This rule does not stop the Bash tool.

## Test

```bash
python3 tests/smoke.py
```

The smoke tests use a temporary store. They cover the RFC 6238 test values, the MCP tools, the terminal commands and the file modes. They also make sure that no secret goes into a reply or into the server log.
