---
name: unpack
description: Unpack a subject into one numbered list in dependency order, for a reader at a given familiarity. Use when the user says "unpack X", or asks to explain a subject from the ground up or exhaustively.
argument-hint: "<subject> [fam:0-10]"
---

# Unpack

To **unpack** a subject, explain it exhaustively in one numbered list in **dependency order**: each item uses only terms that the reader knows, or that an earlier item defines. A **term** is a word or a name with a special meaning in the field.

Input: the subject, and an optional `fam:<0-10>`, the reader's familiarity with the subject.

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
- 💫 **Action**: a verb. What acts on what, and the result.
- 🌟 **Composite**: builds on earlier items, earlier 🌟 items included. It names each item that it builds on: `(← 1, 2)`.

```
📦 Unpacking <subject>

1. ✨ **<term>**: <fact or definition>
2. 💫 **<verb>**: <what acts on what, and the result>
3. 🌟 **<composite>** (← 1, 2): <how it combines the earlier items>
```

Write one list with continuous numbers. The dependencies set the order, so the kinds mix.

If the subject lives in the repo, the session or a library, take each fact from there and cite it (`file:line`, doc link). Mark a fact with no source as unverified.

If the session has its own reply format, put the 📦 block into that reply as one section.

## Done

Before you send, check the list item by item. The list is done when both checks pass:

1. **Grounded**: every term in every item is known at the fam level, or an earlier item defines it. Each 🌟 item names every item that it builds on, all with lower numbers.
2. **Teach-back**: a reader at the fam level can explain the subject back from the list alone: its parts, what each part does, and how the parts combine.

Keep an item only if the teach-back needs it or a later item builds on it. Fix each miss, then send.
