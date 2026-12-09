# Choose the derivatives folder

The plugin's script exits 0 when the folder setting is a valid template. On another exit code, it prints why:

- **3, not set** or **4, not valid**: ask the developer for a template. Offer the `Suggested:` line of the output, which also shows the folder it gives for this repo. Run the skill's command again with `--template '<template>'` until it exits 0. Pass that template for the rest of this session: the saved setting reaches the skills only after a restart.
- **5, not in a git repo**: ask the developer which repo the items belong to, and run the command again with `--cwd <repo path>`.

## Template

A template gives each repo its own folder outside the repo, the same folder for all worktrees of the repo.

- `<REPO_NAME>`: the repo name from the `origin` remote URL, else the folder name of `<REPO_ROOT>`.
- `<REPO_ROOT>`: the root of the main worktree, the same for all worktrees.
- `~` at the start: the home folder.

A template is valid when it has `<REPO_NAME>` as a whole folder name, such as `~/derivatives/<REPO_NAME>`, or starts with `<REPO_ROOT>/../..` and has `<REPO_NAME>` in it, such as `<REPO_ROOT>/../../<REPO_NAME>-notes`.

## Save it

Offer to save the template for later sessions. After the developer's yes, run this with the plugin id from the `Plugin id:` line of the output:

```sh
printf '{"path": "%s"}' '<template>' | claude plugin configure <plugin id> --values-stdin
```

It applies after Claude Code restarts. The developer can also set it with `/plugin configure <plugin id>`.
