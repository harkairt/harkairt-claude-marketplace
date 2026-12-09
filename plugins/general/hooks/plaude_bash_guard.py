import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from shell_parse import Parser, Unparsable, command_start  # noqa: E402

HELPERS = {"uuidgen", "tr", "jq", "cd", "sleep", "kill", "echo"}
CLOSERS = {"done", "fi", "}"}
CLAUDE_INFO = (["--help"], ["-h"], ["--version"], ["-v"])


def is_plaude(agent_type):
    return agent_type == "plaude" or agent_type.endswith(":plaude")


def claude_ok(args):
    return args[:1] in (["-p"], ["--print"]) or args in CLAUDE_INFO


def redirect_ok(op, target):
    if op == "<<<" or target is None or target == "/dev/null":
        return True
    return op.endswith("&") and (target.isdigit() or target == "-")


def problems(command):
    parser = Parser(command)
    try:
        parser.parse_list(0)
    except Unparsable:
        return ["the command does not parse"]
    found = []
    if parser.backtick:
        found.append("a backtick substitution (quote the prompt with <<'PROMPT' so backticks stay text)")
    for cmd in parser.commands:
        values = [w.value for w in cmd.words]
        rest = values[command_start(values):]
        name = os.path.basename(rest[0]) if rest else ""
        if not all(cmd.heredoc_quoted):
            found.append("an unquoted heredoc delimiter (write <<'PROMPT')")
        if name == "claude":
            if not claude_ok(rest[1:]):
                found.append("`claude` without -p as its first flag")
            continue
        if rest and name not in HELPERS and not (len(rest) == 1 and name in CLOSERS):
            found.append("`%s`" % rest[0])
        for op, target in cmd.redirects:
            if not redirect_ok(op, target):
                found.append("the redirect `%s %s` (only claude may write files)" % (op, target))
    return list(dict.fromkeys(found))


def main():
    data = json.loads(sys.stdin.buffer.read().decode("utf-8"))
    if data.get("tool_name") != "Bash" or not is_plaude(data.get("agent_type") or ""):
        return 0
    command = (data.get("tool_input") or {}).get("command")
    found = problems(command) if isinstance(command, str) else ["a missing command"]
    if not found:
        return 0
    sys.stderr.write(
        "Blocked: plaude runs only `claude -p ...` and the helpers %s. This command has %s. "
        "Ask the inner session to do this work.\n" % (", ".join(sorted(HELPERS)), "; ".join(found))
    )
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        sys.stderr.write("Blocked: the plaude Bash guard failed (%s).\n" % error)
        sys.exit(2)
