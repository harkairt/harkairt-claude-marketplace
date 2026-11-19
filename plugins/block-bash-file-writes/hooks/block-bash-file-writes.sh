#!/bin/bash
# Blocks file edits made through Bash. All file changes must go through the
# Edit/Write tools. Rule lives in ~/.claude/CLAUDE.md:
# "every file modification goes through Edit/Write".
# Writes that provably stay in a temp location (/tmp, /private/tmp,
# /var/folders, $TMPDIR) are allowed; when unsure, block.


input=$(cat)
cmd=$(printf '%s' "$input" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("tool_input",{}).get("command",""))' 2>/dev/null)


[ -z "$cmd" ] && exit 0


deny() {
  printf '%s\n' "$1" >&2
  exit 2
}


IFS= read -r -d '' TEMP_ONLY_PY <<'PY'
import re, shlex, sys

rule, cmd = sys.argv[1], sys.argv[2]
EXT = r"\.(ts|tsx|js|jsx|vue|json|css|scss|html|md|sql|sh|yml|yaml|env)"
TEMP_ROOTS = ("/tmp/", "/private/tmp/", "/var/folders/")
DEVICES = ("/dev/null", "/dev/stdout", "/dev/stderr")
ARG = r"""("[^"]*"|'[^']*'|[^\s;&|]*)"""

assignments = {}
for m in re.finditer(r"(?:^|[\s;&|(])([A-Za-z_]\w*)=" + ARG, cmd):
    assignments.setdefault(m.group(1), []).append((m.start(1), m.group(2).strip("'\"")))


def has_dotdot(path):
    return re.search(r"(^|/)\.\.(/|$)", path) is not None


def var_is_temp(name, pos):
    values = assignments.get(name)
    if not values:
        return name == "TMPDIR"
    if pos is not None and values[0][0] > pos:
        return False
    return all(is_temp(v, start) for start, v in values)


def is_temp(path, pos=None):
    path = path.strip("'\"")
    if has_dotdot(path):
        return False
    if path.startswith(TEMP_ROOTS) or path in ("/tmp", "/private/tmp"):
        return True
    m = re.match(r"\$(?:\{(\w+)\}|(\w+))(/|$)", path)
    return bool(m) and var_is_temp(m.group(1) or m.group(2), pos)


def redirect_temp_only():
    targets = [
        (m.start(1), m.group(1))
        for m in re.finditer(r">\s*([^|&>\s;]+)", cmd)
        if re.search(EXT, m.group(1))
    ]
    return bool(targets) and all(is_temp(t, pos) for pos, t in targets)


def tokens():
    lexer = shlex.shlex(cmd, posix=True, punctuation_chars=True)
    lexer.whitespace_split = True
    return list(lexer)


def is_operator(tok):
    return tok != "" and all(c in "();<>|&" for c in tok)


def path_candidates(tok):
    yield tok
    for m in re.finditer(r"""['"(,=]([/~$][^'"(),;\s]*)""", tok):
        yield m.group(1)


def is_outside(path):
    if has_dotdot(path) or "`" in path:
        return True
    if path.startswith("/"):
        return not (is_temp(path) or path in DEVICES)
    if path.startswith("~"):
        return True
    if path.startswith("$"):
        return not is_temp(path)
    return False


def cd_scope_temp_only():
    assigns = r"(?:[A-Za-z_]\w*=" + ARG + r"\s*(?:&&|;|\n)\s*)*"
    m = re.match(r"\s*" + assigns + r"cd\s+(?P<dir>" + ARG + r")\s*(&&|;|\n)", cmd)
    if not m or not is_temp(m.group("dir"), m.start("dir")):
        return False
    toks = tokens()
    if any(is_outside(p) for t in toks for p in path_candidates(t)):
        return False
    for i, tok in enumerate(toks):
        if tok in ("cd", "pushd", "popd"):
            nxt = toks[i + 1] if i + 1 < len(toks) else ""
            if nxt in ("", "-") or is_operator(nxt) or tok == "popd":
                return False
    return True


def edit_files(args, perl):
    files, has_code, skip = [], False, False
    for a in args:
        if skip:
            skip = False
        elif a == "":
            continue
        elif a.startswith("-") and len(a) > 1:
            if perl:
                consumes = a.startswith("-") and not a.startswith("--") and a[-1] in "eE"
            else:
                consumes = a in ("-e", "-f", "--expression", "--file")
            if consumes:
                has_code = skip = True
        else:
            files.append(a)
    return files if has_code else files[1:]


def edit_targets_temp_only():
    toks = tokens()
    found = False
    for i, tok in enumerate(toks):
        if tok not in ("sed", "perl"):
            continue
        args = []
        for a in toks[i + 1:]:
            if is_operator(a):
                break
            args.append(a)
        if not any(re.match(r"-[a-zA-Z0-9]*i|--in-place", a) for a in args):
            continue
        files = edit_files(args, tok == "perl")
        if not files or not all(is_temp(f) for f in files):
            return False
        found = True
    return found


LIT = r"""(['"])([^'"]+)\1"""
SCRIPT_WRITES = [
    (r"""open\([^)]*,[^)]*['"][wa]""", r"open\(\s*" + LIT + r"""\s*,[^)]*['"][wa]"""),
    (r"write_text|write_bytes", r"Path\(\s*" + LIT + r"\s*\)\s*\.write_(?:text|bytes)"),
    (r"writeFile|appendFile", r"(?:writeFile|appendFile)(?:Sync)?\(\s*" + LIT),
]


def script_targets_temp_only():
    targets = []
    for any_write, literal_write in SCRIPT_WRITES:
        found = re.findall(literal_write, cmd)
        if len(found) != len(re.findall(any_write, cmd)):
            return False
        targets += [path for _, path in found]
    return bool(targets) and all(is_temp(t) for t in targets)


rules = {
    "redirect": redirect_temp_only,
    "edit": lambda: cd_scope_temp_only() or edit_targets_temp_only(),
    "script": lambda: cd_scope_temp_only() or script_targets_temp_only(),
}
try:
    ok = rules[rule]()
except ValueError:
    ok = False
sys.exit(0 if ok else 1)
PY


temp_only() {
  python3 -c "$TEMP_ONLY_PY" "$1" "$cmd" 2>/dev/null
}


# in-place edits with sed / perl
printf '%s' "$cmd" | grep -qE '(^|[|;&[:space:]])(sed|perl)[[:space:]]+([^|;&]*[[:space:]])?(-[a-zA-Z0-9]*i|--in-place)' &&
  ! temp_only edit &&
  deny "Editing files from Bash is not allowed (sed -i). Use Read + Edit instead."


# writing to a file via redirection or heredoc
printf '%s' "$cmd" | grep -qE '>[[:space:]]*[^|&>[:space:]]*\.(ts|tsx|js|jsx|vue|json|css|scss|html|md|sql|sh|yml|yaml|env)' &&
  ! temp_only redirect &&
  deny "Writing files from Bash is not allowed (> redirection). Use Write or Edit instead."


# opening a file for writing from an inline python/node script
printf '%s' "$cmd" | grep -qE '(^|[|;&[:space:]])(python3?|node)([[:space:]]|$)' &&
  printf '%s' "$cmd" | tr '\n' ' ' | grep -qE "open\([^)]*,[^)]*['\"][wa]|\.write\(|write_text|write_bytes|writeFile|appendFile" &&
  ! temp_only script &&
  deny "Writing files from an inline script is not allowed. Use Write or Edit instead."


exit 0
