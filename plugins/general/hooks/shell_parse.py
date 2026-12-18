import re

PREFIX_WORDS = {"if", "then", "else", "elif", "do", "while", "until", "!", "time", "{", "command", "exec", "env", "nohup"}
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
_REDIRECT = re.compile(r"&?[<>]+[&|]?")
_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
_REF = re.compile(r"(?<!\\)\$\{?([A-Za-z_][A-Za-z0-9_]*)")


def command_start(values):
    k = 0
    while k < len(values) and (values[k] in PREFIX_WORDS or ASSIGNMENT.match(values[k])):
        k += 1
    return k


class Unparsable(Exception):
    pass


class Word:
    def __init__(self, tilde):
        self.parts = []
        self.segs = []
        self.heredocs = []
        self.refs = []
        self.tilde = tilde

    @property
    def value(self):
        return "".join(self.parts)


class Cmd:
    def __init__(self, pipe):
        self.words = []
        self.heredocs = []
        self.heredoc_quoted = []
        self.redirects = []
        self.pipe = pipe


class Parser:
    def __init__(self, s):
        self.s = s
        self.n = len(s)
        self.pending = []
        self.depth = 0
        self.pipes = 0
        self.commands = []
        self.backtick = False
        self.ansi = set()
        self.heredoc_refs = {}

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
            if cmd.words or cmd.redirects or cmd.heredoc_quoted:
                self.commands.append(cmd)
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
        start = i
        if s.startswith("<<<", i):
            i += 3
        elif s.startswith("<<", i):
            i += 2
            strip_tabs = s.startswith("-", i)
            i = self.skip_blanks(i + strip_tabs)
            word_start = i
            word, i = self.parse_word(i)
            if not word.value:
                raise Unparsable
            quoted = bool(word.segs) or "\\" in s[word_start:i]
            cmd.heredoc_quoted.append(quoted)
            self.pending.append((word.value, strip_tabs, cmd.heredocs, quoted))
            return i
        else:
            i = _REDIRECT.match(s, i).end()
        op = s[start:i]
        i = self.skip_blanks(i)
        target = None
        if i < self.n and s[i] not in "\n;&|()<>":
            word, i = self.parse_word(i)
            target = word.value
        cmd.redirects.append((op, target))
        return i

    def read_heredocs(self, i):
        s, n = self.s, self.n
        pending, self.pending = self.pending, []
        for delim, strip_tabs, owner, quoted in pending:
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
            if not quoted:
                self.heredoc_refs[owner[-1]] = _REF.findall(s, *owner[-1])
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
                self.ansi.add((i + 2, j))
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
                    word.refs.extend(inner.refs)
        elif s.startswith("${", i):
            j = s.find("}", i)
            if j < 0:
                raise Unparsable
            name = _NAME.match(s, i + 2)
            if name:
                word.refs.append(name.group())
            i = j + 1
        elif s[i] == "`":
            self.backtick = True
            j = i + 1
            while j < n and s[j] != "`":
                j += 2 if s[j] == "\\" else 1
            if j >= n:
                raise Unparsable
            i = j + 1
        else:
            name = _NAME.match(s, i + 1)
            if name:
                word.refs.append(name.group())
            i += 1
        word.parts.append(s[start:i])
        return i
