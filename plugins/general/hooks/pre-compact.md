Add a section named `Open items` to the summary.

Why: the developer's replies follow the "Reply format" of their AGENTS.md. The developer answers by number ("61 A, 67 yes"), often much later, and never scrolls back. A reply repeats an older open item only as one 🧷 line, so its context, options and draft text exist only in the reply that first asked it. That text is lost unless the summary keeps it. Then a short answer such as "68 B" has no meaning, and nobody can ask the question again.

What the sections of a reply mean:
- 🎯 Goal: the final target of the work.
- 🧩 Gaps: what must still happen to reach the goal. Each gap names the item that closes it.
- 🪓 Compromises: what was left out on purpose, and what it costs.
- 📥 Captured: already written to the cortex store.
- 🔷 Q&A: questions that only the developer can decide. `🔹 <n>` is the number. The `>` lines are the context, the table holds the options, and `A🔸` is the recommendation. A note is `🔹 <n>: <problem>` with `🔸 <suggested fix>`.
- 🦾 Shall I?: steps the agent does only after a yes, some with a draft message.
- 💪 Please: steps only the developer can do.
- 📜 Legend: the quoted text of the artifacts that the items refer to.
- 🧭 Brief: what the developer needs to know now.
- 🧷 marks an open item of an earlier reply. `🔹 <n>: 🧷 <question>? → A🔸 <answer>` is still open: the part after `→` is the agent's recommendation. Only a message from the developer answers an item.

What `Open items` must hold:
- Every 🔹, 🦾 and 💪 item that has no answer yet and still applies, from all replies and from an earlier summary, not only from the last reply. Keep its number and its section.
- For a 🔹: the question, its context, each option with its description and consequences, and the recommended option. For a note: the problem and the suggested fix.
- For a 🦾 or 💪: the full step. For a draft: its exact text and its recipient.
- When only the 🧷 line of an item is near, take the full text from the reply that first asked it.
- The Legend text that an open item needs, and the gaps and compromises that still apply.
- Answers of the developer that are not carried out yet, in the developer's words.
- The highest number used so far. New items continue after it.

Copy the text of the items, do not shorten it to a title. Leave out items that are answered and done. Do not write an open question as decided. When there are no open items, write `none`.

End the section with this line: "The next reply repeats each open item with its number."
