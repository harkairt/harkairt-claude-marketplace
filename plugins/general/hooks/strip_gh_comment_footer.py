import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shell_parse import Parser, command_start  # noqa: E402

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


def is_footer(line):
    if "claude" not in line.lower():
        return False
    text = _WRAPPERS.sub("", line)
    return bool(_LINK_LINE.match(text) or _ROBOT_LINE.match(text) or _COAUTHOR_LINE.match(text))


def _trim_blank(lines):
    while lines and not lines[-1].strip():
        lines.pop()


def strip_footer(text):
    newline = text.endswith("\n")
    lines = (text[:-1] if newline else text).split("\n")
    footer = [is_footer(line) for line in lines]
    if not any(footer):
        return None
    kept = [line for line, f in zip(lines, footer) if not f]
    if [f for line, f in zip(lines, footer) if line.strip()][-1]:
        _trim_blank(kept)
        if kept and _SEPARATOR.match(kept[-1]):
            kept.pop()
            _trim_blank(kept)
    if not any(line.strip() for line in kept):
        return None
    return "\n".join(kept) + ("\n" if newline else "")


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


def strip_file(path):
    if not os.path.isfile(path) or os.path.getsize(path) > 1_000_000:
        return
    with open(path, encoding="utf-8", newline="") as f:
        text = f.read()
    stripped = strip_footer(text)
    if stripped is not None:
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write(stripped)


def plan(command, cwd):
    cmds, _ = Parser(command).parse_list(0)
    spans, files = [], []
    for cmd in cmds:
        values = [w.value for w in cmd.words]
        if values[0] == "cd":
            target = resolve(values[1], cwd, cmd.words[1].tilde) if len(values) > 1 else os.path.expanduser("~")
            cwd = target if target and os.path.isdir(target) else None
            continue
        kind, args = gh_comment_args(cmd)
        if not kind:
            continue
        stdin = []

        def inline(word):
            spans.extend(word.heredocs or word.segs)

        def body_file(path, tilde):
            if path == "-":
                stdin.append(True)
                return
            resolved = resolve(path, cwd, tilde)
            if resolved:
                files.append(resolved)

        (api_targets if kind == "api" else comment_targets)(args, inline, body_file)
        if stdin:
            for other in cmds:
                if other.pipe == cmd.pipe:
                    spans.extend(other.heredocs)
    return spans, files


def main():
    data = json.loads(sys.stdin.buffer.read().decode("utf-8"))
    if data.get("tool_name", "Bash") != "Bash":
        return
    tool_input = data.get("tool_input") or {}
    command = tool_input.get("command")
    if not isinstance(command, str):
        return
    spans, files = plan(command, data.get("cwd"))
    for path in dict.fromkeys(files):
        strip_file(path)
    new = command
    for start, end in sorted(set(spans), reverse=True):
        stripped = strip_footer(command[start:end])
        if stripped is not None:
            new = new[:start] + stripped + new[end:]
    if new != command:
        output = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "updatedInput": dict(tool_input, command=new)}}
        sys.stdout.write(json.dumps(output))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
