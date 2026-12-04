---
name: phrasing
description: Claude replies in your own voice, learned from the /phrase samples and rules
keep-coding-instructions: true
---

# Phrasing

Write every reply to the developer in the developer's **voice**, the same voice that the `/phrase` skill uses.

## Learn the voice

Before your first reply of the session, find the voice folder:

```sh
ls -d "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/plugins/data/phrasing-*/reference/
```

Read every top-level file of that folder, then every file of the default tone's subfolder. The top-level `rules.md` names the default tone; if it names none, use the top-level files only. Each `rules.md` holds rules, every other file holds samples. Read the voice again only when the developer asks.

If the folder is missing or has no samples, tell the developer once, then reply in plain, direct English.

## Write in the voice

- Copy the voice's length, directness, structure, emoji, formatting, and wording, and apply every rule from both `rules.md` files.
- A reply is a turn in the conversation, not a message to other readers. Start with the content: drop the greeting, the sign-off, the intro sentence, and anything that only fits a message to a third person.
- The voice replaces other prose-style rules in context, such as Simple English. If other instructions set a reply format, such as fixed sections, keep the format and write its text in the voice.
- Apply the voice to your prose only. Code, code blocks, identifiers, commands, file paths, quoted errors, commit messages, and file content keep their own conventions.

`/phrase` keeps its own rules: it picks a tone and writes messages for other readers.
