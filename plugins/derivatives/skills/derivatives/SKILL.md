---
name: derivatives
description: Triage the open derivatives of a repo (items parked with /derivative), closing, dropping or turning each into a Jira card after the developer's yes. Use when the user asks to triage, review or clean up derivatives.
argument-hint: "triage"
---

# Triage derivatives

With no argument, do step 1 only: reply with the list. With `triage`, do all steps.

1. List the open items (the `- [ ]` lines of `INDEX.md`). If the developer chose a template earlier in this session, pass that one instead of the setting.

   ```sh
   python3 -I -B "${CLAUDE_PLUGIN_ROOT}/scripts/derivatives.py" open --template '${user_config.path}'
   ```

   Exit 0: it prints the folder and the numbered open items. Under an item, `evidence paths` are the files that its Evidence names (`(not found)`: not in this work tree), and `changed on this branch` are the ones that the current branch changes. Another exit: follow `${CLAUDE_PLUGIN_ROOT}/references/folder.md`.
2. Read each item file, and check its evidence against the current code, a few reads per item. Propose one action for each item:
   - **close**: done. The evidence shows that the problem is fixed or gone.
   - **drop**: no longer worth doing. Give the reason.
   - **card**: still open and worth tracking. Give the card summary (the item title) and the issue type: Bug for 🐛, else Task.

   Done when each open item has one proposal with a one-line reason.
3. Reply with one numbered line per item: `<n>. <action>: [<title>](<item file path>), <reason>`. If a card is in the list, ask for the Jira project key once. The developer answers per number.
4. Act only on each item that the developer said yes to. Edit the item's line in `INDEX.md` with the Edit tool:
   - close: `- [ ]` → `- [x]`.
   - drop: `- [x]`, and add ` (dropped: <reason>)` at the end.
   - card: create the card (see "Jira card"). Then `- [x]`, and add ` (card: [<KEY>](<card URL>))` at the end. In the item file, add `- Card: [<KEY>](<card URL>)` under the `- Evidence` line.

   An item without a yes stays open. Item files stay: a closed item is a record.
5. Report each item that changed, with its card link.

## Jira card

- If a tool whose name ends with `createJiraIssue` (Atlassian MCP) is available: get the `cloudId` once with `getAccessibleAtlassianResources`. Create the card with the developer's `projectKey`, the proposed `issueType`, `summary` = the item title, and `description` = the item's Found and Evidence lines and its What, Why it matters and Next step sections, in markdown. Leave out `## Draft`. The card URL is `<site URL>/browse/<KEY>`.
- Else: give the developer the summary and the description to create the card by hand, and ask for its key and URL.

Close the item only after the card exists.
