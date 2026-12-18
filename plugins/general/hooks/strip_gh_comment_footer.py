import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shell_parse import ASSIGNMENT, PREFIX_WORDS, Parser, command_start  # noqa: E402

_LINK = r"(?:https?://)?(?:www\.)?(?:claude\.com/claude-code|claude\.ai/code)(?![\w-])[^\s)\]>]*"
_LINK_LINE = re.compile(
    r"^.{0,60}?(?:\[[^\]]*\]\(\s*<?" + _LINK + r">?\s*\)|\(\s*<?" + _LINK + r">?\s*\)|<?" + _LINK + r">?)\s*[.!]?$",
    re.I,
)
_ROBOT_LINE = re.compile(r"^🤖.*\bclaude\b", re.I)
_COAUTHOR_LINE = re.compile(r"^co-authored-by:\s*claude\b", re.I)
_WRAP = r"(?:\s|[_*]|</?(?:sub|sup|small|em|i|b|strong)>)+"
_WRAPPERS = re.compile(r"^" + _WRAP + r"|" + _WRAP + r"$", re.I)
_SEPARATOR = re.compile(r"^\s*([-_*])(?:\s*\1){2,}\s*$")
_ANSI_TOKEN = re.compile(r"\\.|\n", re.S)
_SHEBANG = re.compile(r"#![^\n]*\b(?:ba|z)?sh\b")
_SHELLS = {"sh", "bash", "zsh"}
_DECLARE = {"export", "local", "readonly", "declare", "typeset"}
_MAX_FILE = 1_000_000


def is_footer(line):
    if "claude" not in line.lower():
        return False
    text = _WRAPPERS.sub("", line)
    return bool(_LINK_LINE.match(text) or _ROBOT_LINE.match(text) or _COAUTHOR_LINE.match(text))


def _split_lines(text, ansi):
    if not ansi:
        lines = text.split("\n")
        return lines, ["\n"] * (len(lines) - 1)
    lines, seps, start = [], [], 0
    for token in _ANSI_TOKEN.finditer(text):
        if token.group() in ("\n", "\\n"):
            lines.append(text[start:token.start()])
            seps.append(token.group())
            start = token.end()
    lines.append(text[start:])
    return lines, seps


def _trim_blank(kept, lines):
    while kept and not lines[kept[-1]].strip():
        kept.pop()


def strip_footer(text, ansi=False, allow_empty=False):
    lines, seps = _split_lines(text, ansi)
    tail = ""
    if len(lines) > 1 and not lines[-1]:
        lines.pop()
        tail = seps.pop()
    footer = [is_footer(line) for line in lines]
    if not any(footer):
        return None
    kept = [i for i, f in enumerate(footer) if not f]
    if [f for line, f in zip(lines, footer) if line.strip()][-1]:
        _trim_blank(kept, lines)
        if kept and _SEPARATOR.match(lines[kept[-1]]):
            kept.pop()
            _trim_blank(kept, lines)
    if not any(lines[i].strip() for i in kept):
        return "" if allow_empty else None
    return "".join(lines[i] + seps[i] for i in kept[:-1]) + lines[kept[-1]] + tail


def gh_comment_args(cmd):
    values = [w.value for w in cmd.words]
    k = command_start(values)
    if k >= len(values) or os.path.basename(values[k]) != "gh":
        return None, []
    head = values[k + 1:k + 3]
    if head[:1] == ["api"]:
        return "api", cmd.words[k + 2:]
    if head in (["pr", "comment"], ["issue", "comment"], ["pr", "review"]):
        return "comment", cmd.words[k + 3:]
    return None, []


def comment_targets(words, inline, body_file):
    i = 0
    while i < len(words):
        v = words[i].value
        nxt = words[i + 1] if i + 1 < len(words) else None
        if v in ("-b", "--body") and nxt:
            inline(nxt)
            i += 2
            continue
        if v in ("-F", "--body-file") and nxt:
            body_file(nxt.value, nxt.tilde)
            i += 2
            continue
        if v.startswith("--body-file="):
            body_file(v[len("--body-file="):], False)
        elif v.startswith("--body=") or (v.startswith("-b") and len(v) > 2):
            inline(words[i])
        elif v.startswith("-F") and len(v) > 2:
            body_file(v[2:].lstrip("="), False)
        i += 1


def api_targets(words, inline, body_file):
    i = 0
    while i < len(words):
        v = words[i].value
        word = None
        if v in ("-f", "--raw-field", "-F", "--field") and i + 1 < len(words):
            word, field, typed = words[i + 1], words[i + 1].value, v in ("-F", "--field")
            i += 2
        else:
            for flag, flag_typed in (("--raw-field=", False), ("--field=", True), ("-f", False), ("-F", True)):
                if v.startswith(flag) and len(v) > len(flag):
                    word, field, typed = words[i], v[len(flag):], flag_typed
                    break
            i += 1
        if word is None or not field.startswith("body="):
            continue
        value = field[len("body="):]
        if typed and value.startswith("@"):
            body_file(value[1:], False)
        else:
            inline(word)


def assignments(cmd):
    values = [w.value for w in cmd.words]
    k = 0
    while k < len(values) and values[k] in PREFIX_WORDS:
        k += 1
    if k < len(values) and values[k] in _DECLARE:
        k += 1
        while k < len(values) and values[k].startswith("-"):
            k += 1
    words = cmd.words[k:]
    if words and all(ASSIGNMENT.match(w.value) for w in words):
        return [(w.value.split("=", 1)[0], w) for w in words]
    return []


def script_run(cmd):
    values = [w.value for w in cmd.words]
    k = command_start(values)
    if k >= len(values):
        return None, False
    name = values[k]
    if name in ("source", "."):
        return (cmd.words[k + 1] if k + 1 < len(values) else None), False
    if os.path.basename(name) in _SHELLS:
        i = k + 1
        while i < len(values) and len(values[i]) > 1 and values[i][0] in "-+":
            option = values[i]
            i += 1
            if option == "--":
                break
            if not option.startswith("--") and ("c" in option or "s" in option):
                return None, False
            if option in ("-o", "+o", "-O", "+O"):
                i += 1
        return (cmd.words[i] if i < len(values) else None), False
    if "/" in name:
        return cmd.words[k], True
    return None, False


def resolve(path, cwd, tilde):
    if not path or "$(" in path or "`" in path:
        return None
    if tilde:
        path = os.path.expanduser(path)
    path = os.path.expandvars(path)
    if "$" in path:
        return None
    if not os.path.isabs(path):
        if not cwd:
            return None
        path = os.path.join(cwd, path)
    return os.path.normpath(path)


def read_text(path):
    if not os.path.isfile(path) or os.path.getsize(path) > _MAX_FILE:
        return None
    try:
        with open(path, encoding="utf-8", newline="") as f:
            return f.read()
    except UnicodeDecodeError:
        return None


def write_text(path, text):
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)


def strip_file(path):
    text = read_text(path)
    stripped = None if text is None else strip_footer(text)
    if stripped is not None:
        write_text(path, stripped)


def plan(command, cwd, follow_scripts=True):
    parser = Parser(command)
    cmds, _ = parser.parse_list(0)
    edits, files, scripts, refs, assigned = {}, [], [], [], {}

    def add(span, allow_empty):
        edits[span] = edits.get(span, allow_empty) and allow_empty
        refs.extend(parser.heredoc_refs.get(span, ()))

    def body(word, allow_empty):
        for span in word.heredocs or word.segs:
            add(span, allow_empty)
        refs.extend(word.refs)

    for cmd in cmds:
        values = [w.value for w in cmd.words]
        if values[0] == "cd":
            target = resolve(values[1], cwd, cmd.words[1].tilde) if len(values) > 1 else os.path.expanduser("~")
            cwd = target if target and os.path.isdir(target) else None
            continue
        for name, word in assignments(cmd):
            assigned.setdefault(name, []).append(word)
        kind, args = gh_comment_args(cmd)
        if not kind:
            if follow_scripts:
                word, shell_only = script_run(cmd)
                path = word and resolve(word.value, cwd, word.tilde)
                if path:
                    scripts.append((path, shell_only, cwd))
            continue
        stdin = []

        def body_file(path, tilde):
            if path == "-":
                stdin.append(True)
                return
            resolved = resolve(path, cwd, tilde)
            if resolved:
                files.append(resolved)

        (api_targets if kind == "api" else comment_targets)(args, lambda word: body(word, False), body_file)
        if stdin:
            for other in cmds:
                if other.pipe == cmd.pipe:
                    for span in other.heredocs:
                        add(span, False)

    # Position does not count: a function defined above an assignment can run after it.
    seen = set()
    while refs:
        name = refs.pop()
        if name not in seen:
            seen.add(name)
            for word in assigned.get(name, ()):
                body(word, True)
    return {span: (span in parser.ansi, allow) for span, allow in edits.items()}, files, scripts


def apply(text, edits):
    new = text
    for (start, end), (ansi, allow_empty) in sorted(edits.items(), reverse=True):
        stripped = strip_footer(text[start:end], ansi, allow_empty)
        if stripped is not None:
            new = new[:start] + stripped + new[end:]
    return new


def strip_script(path, cwd, shell_only):
    text = read_text(path)
    if text is None or shell_only and not (path.endswith((".sh", ".bash", ".zsh")) or _SHEBANG.match(text)):
        return
    edits, files, _ = plan(text, cwd, follow_scripts=False)
    for file in dict.fromkeys(files):
        strip_file(file)
    new = apply(text, edits)
    if new != text:
        write_text(path, new)


def main():
    data = json.loads(sys.stdin.buffer.read().decode("utf-8"))
    if data.get("tool_name", "Bash") != "Bash":
        return
    tool_input = data.get("tool_input") or {}
    command = tool_input.get("command")
    if not isinstance(command, str):
        return
    edits, files, scripts = plan(command, data.get("cwd"))
    for path in dict.fromkeys(files):
        strip_file(path)
    for path, shell_only, cwd in dict.fromkeys(scripts):
        try:
            strip_script(path, cwd, shell_only)
        except Exception:
            pass
    new = apply(command, edits)
    if new != command:
        output = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "updatedInput": dict(tool_input, command=new)}}
        sys.stdout.write(json.dumps(output))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
