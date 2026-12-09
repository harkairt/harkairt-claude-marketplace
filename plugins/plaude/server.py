import collections
import contextlib
import datetime
import fcntl
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
PROTOCOLS = ("2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05")
MODES = ("auto", "acceptEdits", "manual", "dontAsk", "plan", "bypassPermissions")
EFFORTS = ("low", "medium", "high", "xhigh", "max")
DEFAULTS = {"mode": "auto", "model": "sonnet", "effort": "medium"}
OWN_FLAGS = {
    "-p", "--print", "--output-format", "--input-format", "--permission-mode", "--model", "--effort",
    "--session-id", "-r", "--resume", "-c", "--continue", "--fork-session", "--allowedTools", "--allowed-tools",
}
DANGEROUS_FLAGS = {"--dangerously-skip-permissions", "--allow-dangerously-skip-permissions"}
CLAUDE_PATHS = ("~/.local/bin/claude", "~/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude")
# The desktop app may start MCP servers without the login shell's PATH; the inner session's hooks need one.
EXTRA_PATH = ("~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin")
AUTO_OFF = re.compile(r"auto mode (is )?(unavailable|disabled|not available|turned off)", re.I)
KILL_GRACE = 5.0

ONE_TURN = (
    "Each run call is one turn of a separate Claude Code process (claude -p) on the CLI's own login and its plan "
    "limits (5-hour and 7-day). Pass a rule in allowed_tools only after the user said yes to that exact rule."
)

RUN_TOOL = {
    "name": "run",
    "title": "Run one plaude turn",
    "description": (
        ONE_TURN + " Omit session_id to start a new session in cwd; pass the session_id of an earlier result to "
        "continue that session. A resumed session keeps its stored cwd, mode, model, effort, approved rules and "
        "extra flags; inputs given here override them and are stored. New-session defaults: mode auto, model "
        "sonnet, effort medium. Use mode bypassPermissions only when the user asked for it, on each call. Pass "
        "host on each call: the session keeps a list of the host sessions that ran it, and sessions lists a host's "
        "own by default. Returns the result, session id, permission denials, cost and plan usage as text."
    ),
    "inputSchema": {
        "type": "object",
        "properties": {
            "prompt": {"type": "string", "description": "The prompt of this turn, as the inner session reads it."},
            "host": {
                "type": "string",
                "description": "The id of the Claude Code session that makes this call. Added to the inner "
                "session's hosts when it is not there yet; a host that continues another host's session is added, "
                "the others stay.",
            },
            "cwd": {
                "type": "string",
                "description": "Absolute working directory. Required for a new session; a stored session uses its own.",
            },
            "session_id": {"type": "string", "description": "Inner session to continue, from an earlier result."},
            "mode": {
                "type": "string",
                "enum": list(MODES),
                "description": "Permission mode. Default: the stored mode, else auto. When auto is not available, "
                "the turn runs again with acceptEdits.",
            },
            "model": {"type": "string", "description": "Inner model. Default: the stored model, else sonnet."},
            "effort": {
                "type": "string",
                "enum": list(EFFORTS),
                "description": "Effort level. Default: the stored effort, else medium.",
            },
            "allowed_tools": {
                "type": "array",
                "items": {"type": "string"},
                "description": "Permission rules such as Bash(npm test:*), added to the session's approved rules "
                "and passed on every later turn. Only rules the user said yes to.",
            },
            "extra_flags": {
                "type": "array",
                "items": {"type": "string"},
                "description": "More claude CLI flags, such as [\"--add-dir\", \"/path\"]. Replaces the stored list.",
            },
            "fork": {
                "type": "boolean",
                "description": "With session_id: branch the session (--fork-session). The result holds the new id.",
            },
        },
        "required": ["prompt"],
        "additionalProperties": False,
    },
    "annotations": {"readOnlyHint": False, "destructiveHint": True, "openWorldHint": True},
}

SESSIONS_TOOL = {
    "name": "sessions",
    "title": "List plaude sessions",
    "description": (
        "Lists the inner sessions that run started, newest first, with cwd, mode, model, effort, approved rules, "
        "extra flags, turns and last use. With host: only the sessions that this host ran, unless all is true. "
        "Without host, or with all: every stored session, older ones without hosts included. " + ONE_TURN
    ),
    "inputSchema": {
        "type": "object",
        "properties": {
            "host": {
                "type": "string",
                "description": "The id of the Claude Code session that makes this call. Lists only the sessions "
                "whose hosts hold it.",
            },
            "all": {
                "type": "boolean",
                "description": "List every stored session, those of other hosts and older ones without hosts too.",
            },
            "cwd": {"type": "string", "description": "Only sessions with this absolute working directory."},
            "limit": {"type": "integer", "minimum": 1, "description": "Most sessions to list. Default 20."},
        },
        "additionalProperties": False,
    },
    "annotations": {"readOnlyHint": True, "openWorldHint": False},
}


class ToolError(Exception):
    pass


def log(message):
    try:
        sys.stderr.write("plaude: %s\n" % message)
        sys.stderr.flush()
    except (OSError, ValueError):
        pass


def plugin_version():
    try:
        with open(os.path.join(HERE, ".claude-plugin", "plugin.json"), encoding="utf-8") as handle:
            return str(json.load(handle).get("version") or "0")
    except (OSError, ValueError):
        return "0"


def now_iso():
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def clip(text, limit=100):
    text = " ".join(str(text).split())
    return text if len(text) <= limit else text[: limit - 1] + "…"


def text_result(text, is_error=False):
    return {"content": [{"type": "text", "text": text}], "isError": is_error}


class Wire:
    def __init__(self):
        self.lock = threading.Lock()
        self.out = sys.stdout.buffer

    def send(self, message):
        data = json.dumps(message, ensure_ascii=False, separators=(",", ":")).encode("utf-8") + b"\n"
        with self.lock:
            try:
                self.out.write(data)
                self.out.flush()
            except (BrokenPipeError, ValueError, OSError):
                pass

    def result(self, request_id, result):
        self.send({"jsonrpc": "2.0", "id": request_id, "result": result})

    def error(self, request_id, code, message):
        self.send({"jsonrpc": "2.0", "id": request_id, "error": {"code": code, "message": message}})


class Store:
    def __init__(self, directory):
        self.directory = directory
        self.path = os.path.join(directory, "sessions.json")
        self.mutex = threading.Lock()

    @contextlib.contextmanager
    def locked(self):
        os.makedirs(self.directory, exist_ok=True)
        with self.mutex, open(self.path + ".lock", "a") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(handle, fcntl.LOCK_UN)

    def _read(self):
        try:
            with open(self.path, encoding="utf-8") as handle:
                data = json.load(handle)
        except FileNotFoundError:
            return {}, {}
        except ValueError:
            backup = "%s.corrupt-%d" % (self.path, int(time.time()))
            os.replace(self.path, backup)
            log("sessions.json was not valid JSON; moved it to %s" % backup)
            return {}, {}
        data = data if isinstance(data, dict) else {}
        sessions, running = data.get("sessions"), data.get("running")
        return (sessions if isinstance(sessions, dict) else {}), (running if isinstance(running, dict) else {})

    def _write(self, sessions, running):
        fd, temp = tempfile.mkstemp(dir=self.directory, prefix=".sessions-", suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump({"version": 1, "sessions": sessions, "running": running}, handle, indent=2,
                          ensure_ascii=False)
                handle.write("\n")
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temp, self.path)
        except BaseException:
            with contextlib.suppress(OSError):
                os.unlink(temp)
            raise

    def all(self):
        with self.locked():
            return self._read()[0]

    def get(self, session_id):
        return self.all().get(session_id)

    def record(self, session_id, settings, forked_from=None, host=None):
        with self.locked():
            sessions, running = self._read()
            old = sessions.get(session_id) or {}
            parent = (sessions.get(forked_from) or {}) if forked_from else {}
            stamp = now_iso()
            entry = dict(settings)
            entry["turns"] = int(old.get("turns") or parent.get("turns") or 0) + 1
            entry["created"] = old.get("created") or stamp
            entry["last_use"] = stamp
            if forked_from or old.get("forked_from"):
                entry["forked_from"] = forked_from or old.get("forked_from")
            hosts = [item for item in old.get("hosts") or [] if isinstance(item, str)]
            if host and host not in hosts:
                hosts.append(host)
            if hosts:
                entry["hosts"] = hosts
            sessions[session_id] = entry
            self._write(sessions, running)

    def claim(self, session_id):
        marker = {"pid": os.getpid(), "started": now_iso()}
        with self.locked():
            sessions, running = self._read()
            held = running.get(session_id)
            if isinstance(held, dict) and pid_alive(held.get("pid")):
                return None
            running = {sid: item for sid, item in running.items()
                       if isinstance(item, dict) and pid_alive(item.get("pid"))}
            running[session_id] = marker
            self._write(sessions, running)
        return marker

    def release(self, session_id, marker):
        with self.locked():
            sessions, running = self._read()
            if running.get(session_id) == marker:
                del running[session_id]
                self._write(sessions, running)


def pid_alive(pid):
    if not isinstance(pid, int) or isinstance(pid, bool) or pid <= 0:
        return False
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def data_dir():
    configured = os.environ.get("CLAUDE_PLUGIN_DATA")
    if configured:
        return configured
    state = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
    return os.path.join(state, "plaude")


def find_claude():
    configured = os.environ.get("PLAUDE_CLAUDE_BIN")
    if configured:
        if os.path.isfile(configured) and os.access(configured, os.X_OK):
            return configured
        raise ToolError("PLAUDE_CLAUDE_BIN is set to %s, which is not an executable file." % configured)
    found = shutil.which("claude")
    if found:
        return found
    for candidate in CLAUDE_PATHS:
        path = os.path.expanduser(candidate)
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return path
    raise ToolError(
        "The claude CLI was not found on PATH (%s) or in %s. Install Claude Code, or set PLAUDE_CLAUDE_BIN to the "
        "claude binary in the environment that starts Claude Code."
        % (os.environ.get("PATH", ""), ", ".join(CLAUDE_PATHS))
    )


def child_env(claude):
    env = dict(os.environ)
    for key in ("CLAUDE_PLUGIN_ROOT", "CLAUDE_PLUGIN_DATA", "CLAUDE_PROJECT_DIR"):
        env.pop(key, None)
    paths = [p for p in env.get("PATH", "").split(os.pathsep) if p]
    for extra in (os.path.dirname(claude),) + EXTRA_PATH:
        extra = os.path.expanduser(extra)
        if extra not in paths:
            paths.append(extra)
    env["PATH"] = os.pathsep.join(paths)
    return env


def kill_group(proc, hard=False):
    try:
        os.killpg(proc.pid, signal.SIGKILL if hard else signal.SIGTERM)
    except (ProcessLookupError, PermissionError):
        return
    if hard:
        return

    def force():
        with contextlib.suppress(ProcessLookupError, PermissionError):
            os.killpg(proc.pid, signal.SIGKILL)

    timer = threading.Timer(KILL_GRACE, force)
    timer.daemon = True
    timer.start()


class Call:
    def __init__(self):
        self.cancelled = threading.Event()
        self.lock = threading.Lock()
        self.proc = None

    def attach(self, proc):
        with self.lock:
            self.proc = proc
        if self.cancelled.is_set():
            kill_group(proc)

    def cancel(self):
        self.cancelled.set()
        with self.lock:
            proc = self.proc
        if proc is not None and proc.poll() is None:
            kill_group(proc)


class Progress:
    def __init__(self, wire, token, interval):
        self.wire = wire
        self.token = token
        self.interval = interval
        self.lock = threading.Lock()
        self.count = 0
        self.started = time.monotonic()
        self.sent = self.started
        self.last_event = "starting"

    def send(self, message, event=True):
        with self.lock:
            if event:
                self.last_event = message
            if self.token is None:
                return
            self.count += 1
            self.sent = time.monotonic()
            self.wire.send({
                "jsonrpc": "2.0",
                "method": "notifications/progress",
                "params": {"progressToken": self.token, "progress": self.count, "message": message},
            })

    def heartbeat(self, done):
        if self.token is None:
            return
        while not done.wait(max(0.2, min(5.0, self.interval / 2))):
            if time.monotonic() - self.sent >= self.interval:
                elapsed = int(time.monotonic() - self.started)
                self.send("running %dm %02ds · last: %s" % (elapsed // 60, elapsed % 60, self.last_event), False)


def describe(event):
    kind = event.get("type")
    if kind == "system" and event.get("subtype") == "init":
        return "session %s started (%s, %s)" % (event.get("session_id"), event.get("permissionMode"), event.get("model"))
    if kind == "system" and event.get("subtype") == "task_summary" and event.get("detail"):
        return clip(event["detail"])
    if kind == "assistant":
        content = (event.get("message") or {}).get("content") or []
        for item in reversed(content):
            if not isinstance(item, dict):
                continue
            if item.get("type") == "tool_use":
                data = item.get("input") if isinstance(item.get("input"), dict) else {}
                detail = next(
                    (data[k] for k in ("description", "command", "file_path", "path", "pattern", "url", "query", "skill")
                     if isinstance(data.get(k), str)),
                    "",
                )
                return clip("%s: %s" % (item.get("name"), detail) if detail else str(item.get("name")))
            if item.get("type") == "text" and (item.get("text") or "").strip():
                return clip(item["text"])
    if kind == "result":
        return "turn finished (%s)" % event.get("subtype")
    return None


class Outcome:
    def __init__(self):
        self.session_id = None
        self.init_mode = None
        self.result = None
        self.windows = None
        self.returncode = None
        self.stderr = collections.deque(maxlen=40)
        self.stray = collections.deque(maxlen=10)
        self.auto_unavailable = None


def run_turn(claude, prompt, settings, resume, fork, call, progress):
    outcome = Outcome()
    cmd = [claude, "-p", "--output-format", "stream-json", "--verbose",
           "--permission-mode", settings["mode"], "--model", settings["model"], "--effort", settings["effort"]]
    cmd += settings["extra_flags"]
    if resume:
        cmd += ["--resume", resume] + (["--fork-session"] if fork else [])
    else:
        outcome.session_id = str(uuid.uuid4())
        cmd += ["--session-id", outcome.session_id]
    if settings["allowed_tools"]:
        cmd += ["--allowedTools"] + settings["allowed_tools"]
    log("run in %s: %s" % (settings["cwd"], shlex.join(cmd[1:])))
    try:
        proc = subprocess.Popen(
            cmd, cwd=settings["cwd"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            env=child_env(claude), start_new_session=True,
        )
    except OSError as error:
        raise ToolError("Could not start %s: %s" % (claude, error))
    call.attach(proc)

    def feed():
        with contextlib.suppress(BrokenPipeError, OSError):
            proc.stdin.write(prompt.encode("utf-8"))
        with contextlib.suppress(BrokenPipeError, OSError):
            proc.stdin.close()

    def drain():
        for raw in proc.stderr:
            line = raw.decode("utf-8", "replace").rstrip()
            if line:
                outcome.stderr.append(line)

    helpers = [threading.Thread(target=feed, daemon=True), threading.Thread(target=drain, daemon=True)]
    for helper in helpers:
        helper.start()
    for raw in proc.stdout:
        line = raw.decode("utf-8", "replace").strip()
        if not line:
            continue
        try:
            event = json.loads(line)
        except ValueError:
            outcome.stray.append(line)
            continue
        if not isinstance(event, dict):
            continue
        if isinstance(event.get("session_id"), str):
            outcome.session_id = event["session_id"]
        kind = event.get("type")
        if kind == "system" and event.get("subtype") == "init":
            outcome.init_mode = event.get("permissionMode")
            if settings["mode"] == "auto" and outcome.init_mode and outcome.init_mode != "auto":
                outcome.auto_unavailable = "the session started in %s mode" % outcome.init_mode
                progress.send("auto mode is not available; stopping this attempt")
                kill_group(proc, hard=True)
                continue
        elif kind == "result":
            outcome.result = event
        elif kind == "rate_limit_event":
            windows = (event.get("rate_limit_info") or {}).get("unifiedWindows")
            if isinstance(windows, dict):
                outcome.windows = windows
        message = describe(event)
        if message:
            progress.send(message)
    outcome.returncode = proc.wait()
    for helper in helpers:
        helper.join(timeout=5)
    if settings["mode"] == "auto" and not outcome.auto_unavailable:
        failed = outcome.result is None or outcome.result.get("is_error")
        texts = list(outcome.stderr)
        if failed and outcome.result is not None:
            texts.append(str(outcome.result.get("result") or ""))
        matches = [match for match in map(AUTO_OFF.search, texts) if match]
        if failed and matches:
            outcome.auto_unavailable = "the CLI said %r" % matches[0].group(0)
    return outcome


def string_list(args, key):
    value = args.get(key)
    if value is None:
        return None
    if not isinstance(value, list) or not all(isinstance(item, str) and item.strip() for item in value):
        raise ToolError("%s must be a list of non-empty strings." % key)
    return value


def check_extra_flags(flags):
    if flags and not flags[0].startswith("-"):
        raise ToolError("extra_flags must start with a flag, such as --add-dir; got %r." % flags[0])
    for flag in flags:
        name = flag.split("=", 1)[0]
        if name in DANGEROUS_FLAGS:
            raise ToolError("Pass mode bypassPermissions instead of %s, and only when the user asked for it." % name)
        if name in OWN_FLAGS:
            raise ToolError("%s is set by plaude itself; use the matching input of run instead." % name)


def resolve_settings(args, stored, notes):
    resume = args.get("session_id")
    cwd = args.get("cwd") or stored.get("cwd")
    if not cwd:
        if resume:
            raise ToolError("Session %s is not stored by plaude; pass cwd, the directory it was started in." % resume)
        raise ToolError("cwd is required for a new session.")
    if not isinstance(cwd, str) or not os.path.isabs(cwd):
        raise ToolError("cwd must be an absolute path; got %r." % cwd)
    if not os.path.isdir(cwd):
        raise ToolError("cwd %s is not a directory." % cwd)
    mode = args.get("mode") or stored.get("mode") or DEFAULTS["mode"]
    if mode == "bypassPermissions" and args.get("mode") != "bypassPermissions":
        mode = DEFAULTS["mode"]
        notes.append("bypassPermissions runs only when a call passes it; this turn ran in %s." % mode)
    if mode not in MODES:
        raise ToolError("mode must be one of %s; got %r." % (", ".join(MODES), mode))
    model = args.get("model") or stored.get("model") or DEFAULTS["model"]
    if not isinstance(model, str) or model.startswith("-"):
        raise ToolError("model must be a model name or alias; got %r." % model)
    effort = args.get("effort") or stored.get("effort") or DEFAULTS["effort"]
    if effort not in EFFORTS:
        raise ToolError("effort must be one of %s; got %r." % (", ".join(EFFORTS), effort))
    rules = list(stored.get("allowed_tools") or [])
    for rule in string_list(args, "allowed_tools") or []:
        if rule not in rules:
            rules.append(rule)
    extra = string_list(args, "extra_flags")
    extra = list(stored.get("extra_flags") or []) if extra is None else extra
    check_extra_flags(extra)
    return {
        "cwd": os.path.normpath(cwd), "mode": mode, "model": model, "effort": effort,
        "allowed_tools": rules, "extra_flags": extra,
    }


def plan_usage(windows):
    windows = windows or {}
    five = (windows.get("five_hour") or {}).get("utilization")
    seven = (windows.get("seven_day") or {}).get("utilization")
    if five is None and seven is None:
        return "not reported"
    return "5h %s · 7d %s" % (
        "not reported" if five is None else five, "not reported" if seven is None else seven)


def money(value):
    if not isinstance(value, (int, float)) or isinstance(value, bool):
        return "not reported"
    return "$" + ("%.6f" % value).rstrip("0").rstrip(".")


def cost_text(result):
    total = result.get("total_cost_usd")
    since = result.get("model_usage_since_last_result")
    if not isinstance(since, dict) or not since:
        return money(total)
    turn = sum(usage.get("costUSD") or 0 for usage in since.values() if isinstance(usage, dict))
    if money(turn) == money(total):
        return money(total)
    return "%s (this turn %s)" % (money(total), money(turn))


def header(session_id, settings):
    return "session_id: %s · cwd: %s · mode: %s · model: %s · effort: %s" % (
        session_id or "unknown", settings["cwd"], settings["mode"], settings["model"], settings["effort"])


def report(outcome, settings, notes):
    result = outcome.result
    if result is None:
        lines = ["plaude: the inner session ended without a result (exit code %s)." % outcome.returncode,
                 header(outcome.session_id, settings)]
        lines += ["note: %s" % note for note in notes]
        if outcome.stray:
            lines += ["stdout (last lines):"] + list(outcome.stray)
        lines += ["stderr (last lines):"] + (list(outcome.stderr) or ["(empty)"])
        return text_result("\n".join(lines), True)
    lines = [
        header(result.get("session_id") or outcome.session_id, settings),
        "is_error: %s (%s) · turns: %s · cost: %s" % (
            json.dumps(result.get("is_error")), result.get("subtype"), result.get("num_turns"), cost_text(result)),
        "plan usage: %s" % plan_usage(outcome.windows),
    ]
    denials = result.get("permission_denials") or []
    if denials:
        lines.append("permission_denials:")
        for denial in denials:
            denial = denial if isinstance(denial, dict) else {"tool_name": str(denial)}
            lines.append("- %s: %s" % (denial.get("tool_name"), json.dumps(denial.get("tool_input"), ensure_ascii=False)))
    else:
        lines.append("permission_denials: none")
    lines += ["note: %s" % note for note in notes]
    lines += ["result:", str(result.get("result") if result.get("result") is not None else "")]
    return text_result("\n".join(lines))


def run_tool(args, call, progress, store):
    prompt = args.get("prompt")
    if not isinstance(prompt, str) or not prompt.strip():
        raise ToolError("prompt is required.")
    resume = args.get("session_id") or None
    if resume is not None and not isinstance(resume, str):
        raise ToolError("session_id must be a string.")
    fork = args.get("fork") is True
    if fork and not resume:
        raise ToolError("fork needs the session_id of the session to branch.")
    host = host_arg(args)
    notes = []
    settings = resolve_settings(args, (store.get(resume) or {}) if resume else {}, notes)
    claude = find_claude()
    progress.send("starting claude -p in %s (%s, %s, %s)" % (
        settings["cwd"], settings["mode"], settings["model"], settings["effort"]))
    outcome = run_turn(claude, prompt, settings, resume, fork, call, progress)
    if outcome.auto_unavailable and not call.cancelled.is_set():
        reason, dropped = outcome.auto_unavailable, outcome.session_id
        settings["mode"] = "acceptEdits"
        outcome = run_turn(claude, prompt, settings, resume, fork, call, progress)
        if resume and not fork:
            notes.append("auto mode was not available (%s); ran the turn again with acceptEdits." % reason)
        else:
            notes.append("auto mode was not available (%s); ran the turn again with acceptEdits in a new session "
                         "and dropped %s." % (reason, dropped))
    if outcome.session_id and (outcome.result is not None or outcome.init_mode is not None):
        store.record(outcome.session_id, settings, resume if fork else None, host)
    if call.cancelled.is_set():
        return None
    return report(outcome, settings, notes)


def host_arg(args):
    host = args.get("host")
    if host is not None and (not isinstance(host, str) or not host.strip()):
        raise ToolError("host must be a non-empty string: the id of the calling Claude Code session.")
    return host or None


def sessions_tool(args, store):
    cwd = args.get("cwd")
    limit = args.get("limit") or 20
    if not isinstance(limit, int) or limit < 1:
        raise ToolError("limit must be a positive integer.")
    show_all = args.get("all", False)
    if not isinstance(show_all, bool):
        raise ToolError("all must be true or false.")
    host = None if show_all else host_arg(args)
    items = list(store.all().items())
    if host:
        items = [(sid, entry) for sid, entry in items if host in (entry.get("hosts") or [])]
    if cwd:
        items = [(sid, entry) for sid, entry in items if entry.get("cwd") == os.path.normpath(cwd)]

    def stamp(item):
        try:
            return datetime.datetime.fromisoformat(item[1].get("last_use") or "").timestamp()
        except (TypeError, ValueError):
            return 0.0

    items.sort(key=stamp, reverse=True)
    scope = ("" if not host else " of this host") + (" in %s" % cwd if cwd else "")
    if not items:
        hint = "; pass all: true for the sessions of other hosts" if host else ""
        return text_result("No stored plaude sessions%s%s." % (scope, hint))
    lines = ["%d of %d stored sessions%s, newest first:" % (min(limit, len(items)), len(items), scope)]
    for sid, entry in items[:limit]:
        lines.append("%s · last use: %s · turns: %s" % (sid, entry.get("last_use"), entry.get("turns")))
        lines.append("  cwd: %s · mode: %s · model: %s · effort: %s" % (
            entry.get("cwd"), entry.get("mode"), entry.get("model"), entry.get("effort")))
        lines.append("  allowed_tools: %s" % (", ".join(entry.get("allowed_tools") or []) or "none"))
        lines.append("  extra_flags: %s" % (shlex.join(entry.get("extra_flags") or []) or "none"))
        if entry.get("forked_from"):
            lines.append("  forked_from: %s" % entry["forked_from"])
    return text_result("\n".join(lines))


class Server:
    def __init__(self):
        self.wire = Wire()
        self.store = Store(data_dir())
        self.version = plugin_version()
        self.calls = {}
        self.calls_lock = threading.Lock()
        try:
            self.heartbeat = float(os.environ.get("PLAUDE_HEARTBEAT_SECONDS") or 30)
        except ValueError:
            self.heartbeat = 30.0

    def dispatch(self, message):
        if not isinstance(message, dict):
            self.wire.error(None, -32600, "Invalid request")
            return
        method = message.get("method")
        if not isinstance(method, str):
            return
        params = message.get("params") if isinstance(message.get("params"), dict) else {}
        if "id" not in message:
            if method == "notifications/cancelled":
                self.cancel(params.get("requestId"))
            return
        request_id = message["id"]
        if method == "initialize":
            requested = params.get("protocolVersion")
            version = requested if requested in PROTOCOLS else PROTOCOLS[0]
            client = params.get("clientInfo") or {}
            log("initialize from %s %s, protocol %s, answered %s" % (
                client.get("name"), client.get("version"), requested, version))
            self.wire.result(request_id, {
                "protocolVersion": version,
                "capabilities": {"tools": {"listChanged": False}},
                "serverInfo": {"name": "plaude", "version": self.version},
                "instructions": ONE_TURN,
            })
        elif method == "ping":
            self.wire.result(request_id, {})
        elif method == "tools/list":
            self.wire.result(request_id, {"tools": [RUN_TOOL, SESSIONS_TOOL]})
        elif method == "tools/call":
            threading.Thread(target=self.call_tool, args=(request_id, params), daemon=True).start()
        else:
            self.wire.error(request_id, -32601, "Method not found: %s" % method)

    def cancel(self, request_id):
        with self.calls_lock:
            call = self.calls.get(json.dumps(request_id))
        if call is not None:
            log("cancel request %s" % json.dumps(request_id))
            call.cancel()

    def call_tool(self, request_id, params):
        key = json.dumps(request_id)
        call = Call()
        with self.calls_lock:
            self.calls[key] = call
        name = params.get("name")
        args = params.get("arguments") if isinstance(params.get("arguments"), dict) else {}
        meta = params.get("_meta") if isinstance(params.get("_meta"), dict) else {}
        log("tools/call %s %s, progress token: %s" % (key, name, json.dumps(meta.get("progressToken"))))
        progress = Progress(self.wire, meta.get("progressToken"), self.heartbeat)
        done = threading.Event()
        threading.Thread(target=progress.heartbeat, args=(done,), daemon=True).start()
        claimed = None
        try:
            if name == "run":
                claimed = self.claim(args)
                result = run_tool(args, call, progress, self.store)
            elif name == "sessions":
                result = sessions_tool(args, self.store)
            else:
                self.wire.error(request_id, -32602, "Unknown tool: %s" % name)
                return
        except ToolError as error:
            result = text_result("plaude: %s" % error, True)
        except Exception as error:
            log(traceback.format_exc())
            result = text_result("plaude failed: %s: %s" % (type(error).__name__, error), True)
        finally:
            done.set()
            with self.calls_lock:
                self.calls.pop(key, None)
            if claimed is not None:
                try:
                    self.store.release(*claimed)
                except Exception:
                    log("could not clear the running marker of %s:\n%s" % (claimed[0], traceback.format_exc()))
        if result is not None and not call.cancelled.is_set():
            self.wire.result(request_id, result)

    def claim(self, args):
        session_id = args.get("session_id")
        if not isinstance(session_id, str) or not session_id or args.get("fork") is True:
            return None
        marker = self.store.claim(session_id)
        if marker is None:
            raise ToolError("A turn of session %s is still running; wait for its result." % session_id)
        return session_id, marker

    def shutdown(self):
        acquired = self.calls_lock.acquire(timeout=1)
        try:
            calls = list(self.calls.values())
        finally:
            if acquired:
                self.calls_lock.release()
        procs = [call.proc for call in calls if call.proc is not None and call.proc.poll() is None]
        for proc in procs:
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.killpg(proc.pid, signal.SIGTERM)
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline and any(proc.poll() is None for proc in procs):
            time.sleep(0.1)
        for proc in procs:
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.killpg(proc.pid, signal.SIGKILL)


def main():
    server = Server()

    def stop(signum, frame):
        server.shutdown()
        os._exit(0)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    log("started, version %s, data %s, heartbeat %ss" % (server.version, server.store.directory, server.heartbeat))
    for raw in sys.stdin.buffer:
        line = raw.strip()
        if not line:
            continue
        try:
            message = json.loads(line.decode("utf-8"))
        except ValueError:
            server.wire.error(None, -32700, "Parse error")
            continue
        server.dispatch(message)
    server.shutdown()


if __name__ == "__main__":
    main()
