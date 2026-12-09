import json
import os
import re
import sys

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

_PREFIX_WORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "time", "{", "command", "exec", "env", "nohup"}
_ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
_REDIRECT = re.compile(r"&?[<>]+[&|]?")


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


class Unparsable(Exception):
    pass


class Word:
    def __init__(self, tilde):
        self.parts = []
        self.segs = []
        self.heredocs = []
        self.tilde = tilde

    @property
    def value(self):
        return "".join(self.parts)


class Cmd:
    def __init__(self, pipe):
        self.words = []
        self.heredocs = []
        self.pipe = pipe


class Parser:
    def __init__(self, s):
        self.s = s
        self.n = len(s)
        self.pending = []
        self.depth = 0
        self.pipes = 0

    def new_pipe(self):
        self.pipes += 1
        return self.pipes

    def skip_blanks(self, i):
        while i < self.n and self.s[i] in " \t":
            i += 1
        return i

    def parse_list(self, i, closer=False):
        s, n = self.s, self.n
        cmds = []
        cmd = Cmd(self.new_pipe())

        def finish(same_pipe=False):
            nonlocal cmd
            if cmd.words:
                cmds.append(cmd)
            cmd = Cmd(cmd.pipe if same_pipe else self.new_pipe())

        while i < n:
            c = s[i]
            if c in " \t":
                i += 1
            elif s.startswith("\\\n", i):
                i += 2
            elif c == "\n":
                finish()
                i = self.read_heredocs(i + 1)
            elif c == "#":
                j = s.find("\n", i)
                i = n if j < 0 else j
            elif c == ")" and closer:
                finish()
                return cmds, i + 1
            elif s.startswith("&>", i) or c in "<>":
                i = self.redirect(i, cmd)
            elif s.startswith(("&&", "||", ";;"), i):
                finish()
                i += 2
            elif s.startswith("|&", i):
                finish(True)
                i += 2
            elif c == "|":
                finish(True)
                i += 1
            elif c in ";&()":
                finish()
                i += 1
            else:
                word, i = self.parse_word(i)
                cmd.words.append(word)
        if closer:
            raise Unparsable
        finish()
        return cmds, i

    def redirect(self, i, cmd):
        s = self.s
        if s.startswith("<<<", i):
            i += 3
        elif s.startswith("<<", i):
            i += 2
            strip_tabs = s.startswith("-", i)
            i = self.skip_blanks(i + strip_tabs)
            word, i = self.parse_word(i)
            if not word.value:
                raise Unparsable
            self.pending.append((word.value, strip_tabs, cmd.heredocs))
            return i
        else:
            i = _REDIRECT.match(s, i).end()
        i = self.skip_blanks(i)
        if i < self.n and s[i] not in "\n;&|()<>":
            _, i = self.parse_word(i)
        return i

    def read_heredocs(self, i):
        s, n = self.s, self.n
        pending, self.pending = self.pending, []
        for delim, strip_tabs, owner in pending:
            start = i
            while i < n:
                j = s.find("\n", i)
                end = n if j < 0 else j
                line = s[i:end]
                check = line.lstrip("\t") if strip_tabs else line
                if check == delim:
                    owner.append((start, i))
                    i = end + 1 if j >= 0 else n
                    break
                if self.depth and check.startswith(delim) and check[len(delim):].lstrip().startswith(")"):
                    owner.append((start, i))
                    i += len(line) - len(check) + len(delim)
                    break
                i = end + 1 if j >= 0 else n
            else:
                owner.append((start, n))
        return i

    def parse_word(self, i):
        s, n = self.s, self.n
        word = Word(s.startswith("~", i))
        while i < n:
            c = s[i]
            if c in " \t\n;&|()<>":
                break
            if c == "\\":
                if not s.startswith("\n", i + 1):
                    word.parts.append(s[i + 1:i + 2])
                i += 2
            elif c == "'":
                j = s.find("'", i + 1)
                if j < 0:
                    raise Unparsable
                word.segs.append((i + 1, j))
                word.parts.append(s[i + 1:j])
                i = j + 1
            elif s.startswith("$'", i):
                j = i + 2
                while j < n and s[j] != "'":
                    j += 2 if s[j] == "\\" else 1
                if j >= n:
                    raise Unparsable
                word.segs.append((i + 2, j))
                word.parts.append(s[i + 2:j])
                i = j + 1
            elif c == '"':
                i = self.parse_dquote(i + 1, word)
            elif c in "$`":
                i = self.parse_dollar(i, word)
            else:
                word.parts.append(c)
                i += 1
        return word, i

    def parse_dquote(self, i, word):
        s, n = self.s, self.n
        start = i
        while i < n:
            c = s[i]
            if c == '"':
                word.segs.append((start, i))
                return i + 1
            if c == "\\":
                nxt = s[i + 1:i + 2]
                if nxt in ('"', "\\", "$", "`"):
                    word.parts.append(nxt)
                elif nxt != "\n":
                    word.parts.append(c + nxt)
                i += 2
            elif c in "$`":
                i = self.parse_dollar(i, word)
            else:
                word.parts.append(c)
                i += 1
        raise Unparsable

    def parse_dollar(self, i, word):
        s, n = self.s, self.n
        start = i
        if s.startswith("$((", i):
            depth, i = 0, i + 1
            while i < n:
                depth += {"(": 1, ")": -1}.get(s[i], 0)
                i += 1
                if depth == 0:
                    break
            if depth:
                raise Unparsable
        elif s.startswith("$(", i):
            self.depth += 1
            cmds, i = self.parse_list(i + 2, closer=True)
            self.depth -= 1
            for cmd in cmds:
                word.heredocs.extend(cmd.heredocs)
                for inner in cmd.words:
                    word.heredocs.extend(inner.heredocs)
        elif s.startswith("${", i):
            j = s.find("}", i)
            if j < 0:
                raise Unparsable
            i = j + 1
        elif s[i] == "`":
            j = i + 1
            while j < n and s[j] != "`":
                j += 2 if s[j] == "\\" else 1
            if j >= n:
                raise Unparsable
            i = j + 1
        else:
            i += 1
        word.parts.append(s[start:i])
        return i


def gh_comment_args(cmd):
    values = [w.value for w in cmd.words]
    k = 0
    while k < len(values) and (values[k] in _PREFIX_WORDS or _ASSIGNMENT.match(values[k])):
        k += 1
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
