---
name: interview
description: Interview the user when they ask for an interview, ask for questions on a page or in an artifact, or want to answer several open questions in one place.
---

# Interview

The page shows one question at a time or all questions in a list.
The View panel controls the page width, pane sizes, and text sizes.
Copy answers puts numbered answers on the clipboard.

## Steps

1. Write `questions.json` in the session scratchpad. Use the schema and the question rules in this skill.
2. Set `SKILL_DIR` to the directory of this skill. Set `SCRATCHPAD` to the session scratchpad path. Run this command.

   ```sh
   node "$SKILL_DIR/scripts/fill.mjs" "$SCRATCHPAD/questions.json" "$SCRATCHPAD/interview.html"
   ```

3. If the command gives errors, correct the JSON file and run the command again.
4. Publish `interview.html` with the Artifact tool. Use the `survey` icon and a one-sentence description. To update the same link, publish the same path again.
5. Give the developer the link. Tell the developer to select Copy answers and paste the text into the chat.
6. When the pasted text starts with `Answers: ` followed by the title, read the answers by question number. Continue the task.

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

## Question rules

- Give each question all the context it needs. The developer can skip the other questions.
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
