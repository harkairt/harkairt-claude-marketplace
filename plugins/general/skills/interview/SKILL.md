---
name: interview
description: Interview the user when they ask for an interview, ask for questions on a page, or want to answer several open questions in one place.
---

# Interview

The page shows one question at a time or all questions in a list.
The `intro` shows above both panes.
The View panel controls the page width, pane sizes, text sizes, and the intro font.
Copy answers puts numbered answers on the clipboard.
Do not read `interview.html` or `template.html`. They are large. The scripts read them.

## Steps

1. Write `questions.json` in the session scratchpad. Use the schema and the question rules in this skill.
2. Set `SKILL_DIR` to the directory of this skill. Set `SCRATCHPAD` to the session scratchpad path. Run this command.

   ```sh
   node "$SKILL_DIR/scripts/fill.mjs" "$SCRATCHPAD/questions.json" "$SCRATCHPAD/interview.html"
   ```

3. If the command gives errors, correct the JSON file and run the command again.
4. Run this command with Bash `run_in_background`. It serves the page on 127.0.0.1 and prints one line: the URL.

   ```sh
   node "$SKILL_DIR/scripts/serve.mjs" "$SCRATCHPAD/interview.html"
   ```

5. Read the URL from the output. Open it with `mcp__Claude_Browser__preview_start` and `url`. If that tool is not available, run `open <url>`.
6. Give the developer the URL. Tell the developer to select Copy answers and paste the text into the chat. If the clipboard is blocked, the page selects the text: the developer presses Command C.
7. To change the questions, run step 2 again. The server reads the file on each request. The developer reloads the page.
8. When the pasted text starts with `Answers: ` followed by the title, read the answers by question number. Continue the task.

## JSON schema

A question mark shows an optional field. Use text for all fields except the arrays and boolean fields shown here.

```text
{
  title, intro?,
  questions: [{
    id, context?, question, multiple?: boolean,
    options: [{ id, label, detail?, recommended?: boolean }],
    notePlaceholder?
  }]
}
```

## Audience

Write each question for a **cold reader**: a person who knows the product and the feature from the user's side, but not the code, the backend, the handover files, or this session, and who sees only this one question.

## Question rules

- Make each question self-contained. The cold reader can skip the other questions.
- In `context`, give the current state and the facts the decision depends on.
- Dereference each name at first use in each question (code identifier, file, handover doc, card, comment, earlier decision): put an italic bracket after it that says what it is and why it matters for this decision.
- In the `detail` of each option, give its cost and its consequences: effort, risk, and what it blocks or makes possible later.
- Put background text in `context`. It shows in the left pane. Markdown works there: bold, italic, code, links, lists, tables and `###` headings.
- Write one question sentence. Give 2 to 5 options. Keep the labels short.
- Set `recommended` to `true` for the option you recommend. Put the reason in its `detail`.
- Set `multiple` to `true` only if each option is independent.
- Use only facts from the available sources.

## Template changes

A change to the title resets the saved answers.
To change the template, edit the files in `src/`.
From the skill directory, run `node --test src/core.test.js`.
If the tests pass, run `node scripts/build.mjs`.
