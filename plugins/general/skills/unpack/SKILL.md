---
name: unpack
description: Unpack a subject into one numbered list in dependency order, for a reader at a given familiarity. Use when the user says "unpack X", or asks to explain a subject from the ground up or exhaustively.
argument-hint: "<subject | item number> [fam:0-10]"
---

# Unpack

To **unpack** a subject, explain it exhaustively in one numbered list in **dependency order**: each item uses only terms that the reader knows, or that an earlier item defines. A **term** is a word or a name with a special meaning in the field.

Input: the subject, and an optional `fam:<0-10>`, the reader's familiarity with the subject.

To **drill down**, the input is the number of an item in an earlier 📦 list of this session (`unpack 7`). Unpack that item as a new list numbered 7.1, 7.2, …. The earlier list counts as known, so the new list builds on it.

## Familiarity

The fam level sets which terms the reader knows:

- **0**: has no background in the field. Define the basics of the field too (for OAuth: what a server, a browser request and a login are).
- **3**: knows the field, not the subject (knows HTTP and logins, has never heard of OAuth).
- **5**: knows the name and the purpose of the subject, cannot explain how it works.
- **7**: uses the subject and knows its main parts, has gaps in the internals and the edge cases.
- **10**: knows the subject fully. The list only aligns vocabulary: precise definitions, and the points where people use a term in different ways.

Without `fam`, infer the level from the conversation, and pick 10 only on request. With no signal, use 3.

## The list

Each item has one of three kinds:

- ✨ **Fact**: a thing. A term and its definition, or a fact about it.
- 💫 **Action**: who acts, on what, and what changes after the action.
- 🌟 **Composite**: combines 2 or more earlier items (🌟 items included) and names them: `(← 1, 2)`. This kind wins: an item that combines 2 or more earlier items is 🌟, even if it is also a fact or an action.

```
📦 Unpacking <subject>

1. ✨ **<subject>**: <what problem it solves, and for whom>
2. ✨ **<term>**: <fact or definition>
3. 💫 **<action>**: <who acts, on what, and what changes after>
4. 🌟 **<composite>** (← 2, 3): <how it combines the earlier items>
5. 🌟 **<subject> as a whole** (← 1–4): <the whole subject, explained with the items above>
```

Item 1 and the last item always have this shape.

Write one list with continuous numbers. The order is the learning order, not the time order: the dependencies set it, so the kinds mix. When the subject has a real sequence, the items say so in words ("first", "then", "after <step>").

When people commonly confuse an item with a similar thing, end the item with one line: "Not the same as <X>, because <difference>."

If the subject lives in the repo, the session or a library, take each fact from there and cite it (`file:line`, doc link). Mark a fact with no source as unverified.

If the session has its own reply format, put the 📦 block into that reply as one section.

## Done

Before you send, check the list item by item. The list is done when both checks pass:

1. **Grounded**: every term in every item is known at the fam level, or an earlier item defines it. Each 🌟 item names every item that it builds on, all with lower numbers.
2. **Teach-back**: a reader at the fam level can explain the subject back from the list alone: its parts, what each part does, and how the parts combine. The last item is this explanation.

Keep an item only if the teach-back needs it or a later item builds on it. Fix each miss, then send.
