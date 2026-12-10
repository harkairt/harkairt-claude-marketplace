import argparse
import base64
import contextlib
import datetime
import fcntl
import getpass
import hashlib
import hmac
import json
import os
import re
import signal
import struct
import sys
import tempfile
import threading
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.abspath(__file__)
PROTOCOLS = ("2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05")
ALGORITHMS = {"SHA1": hashlib.sha1, "SHA256": hashlib.sha256, "SHA512": hashlib.sha512}
DIGITS = (6, 7, 8)
MIN_PERIOD, MAX_PERIOD = 15, 120
MAX_WAIT = 25
DEFAULT_MIN_SECONDS = 5
NAME = re.compile(r"^[a-z0-9][a-z0-9._-]{0,63}$")
PLUGIN_DATA_NAME = "totp-harkairt-claude-marketplace"

INSTRUCTIONS = (
    "TOTP codes for internal test accounts only: the 2FA, MFA or two-factor code, one-time password (OTP), "
    "authenticator app code, verification code or security code that a login or a step-up check asks for. When a "
    "test account asks for such a code, call list for the entry names, then code for the current code of the "
    "matching entry. When you turn on 2FA for a test account and the site shows a base32 secret (the setup key next "
    "to the QR code), call add to store it. If no entry matches the account, ask the user. This server never "
    "returns a secret."
)

LIST_TOOL = {
    "name": "list",
    "title": "List TOTP entries",
    "description": "Lists the test-account entries of the TOTP store (2FA, MFA, one-time password, authenticator and "
    "verification codes) with name, label, digits, period, algorithm and who added each one. Call it first to find "
    "the entry of an account. Never returns a secret.",
    "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
    "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True, "openWorldHint": False},
}

CODE_TOOL = {
    "name": "code",
    "title": "Get a TOTP code",
    "description": "Returns the current TOTP code of one test-account entry (the 2FA, MFA, one-time password, OTP, "
    "authenticator, verification or security code that a login asks for) and how long it stays valid. If fewer "
    "than min_seconds are left, waits for the next time window and returns that code. Never returns the secret.",
    "inputSchema": {
        "type": "object",
        "properties": {
            "name": {"type": "string", "description": "Entry name, from list."},
            "min_seconds": {
                "type": "integer",
                "minimum": 0,
                "maximum": MAX_WAIT,
                "description": "The code must stay valid for at least this many seconds. Default %d."
                % DEFAULT_MIN_SECONDS,
            },
        },
        "required": ["name"],
        "additionalProperties": False,
    },
    "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": False, "openWorldHint": False},
}

ADD_TOOL = {
    "name": "add",
    "title": "Add a TOTP entry",
    "description": "Stores the base32 secret of a test account that you set up 2FA, MFA or an authenticator app for "
    "(the setup key that the site shows next to the QR code), under a new name, and returns its current code to "
    "finish the setup. Only for test accounts. Spaces and dashes in the secret are ignored (sites often show it in "
    "groups of 4). Refuses a name that exists: only the user can replace or remove an entry, in a terminal. Never "
    "returns the secret.",
    "inputSchema": {
        "type": "object",
        "properties": {
            "name": {
                "type": "string",
                "pattern": NAME.pattern,
                "description": "New entry name: lowercase letters, digits, '.', '_' and '-', such as staging-admin.",
            },
            "secret": {"type": "string", "description": "The base32 secret that the site shows next to the QR code."},
            "label": {"type": "string", "description": "Optional note, such as the site and the account."},
            "digits": {"type": "integer", "enum": list(DIGITS), "description": "Code length. Default 6."},
            "period": {
                "type": "integer",
                "minimum": MIN_PERIOD,
                "maximum": MAX_PERIOD,
                "description": "Time window in seconds. Default 30.",
            },
            "algorithm": {"type": "string", "enum": list(ALGORITHMS), "description": "HMAC algorithm. Default SHA1."},
        },
        "required": ["name", "secret"],
        "additionalProperties": False,
    },
    "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": False, "openWorldHint": False},
}

TOOLS = {tool["name"]: tool for tool in (LIST_TOOL, CODE_TOOL, ADD_TOOL)}


class TotpError(Exception):
    pass


def log(message):
    try:
        sys.stderr.write("totp: %s\n" % message)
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


def default_store_path():
    config = os.environ.get("CLAUDE_CONFIG_DIR") or "~/.claude"
    return os.path.join(os.path.expanduser(config), "plugins", "data", PLUGIN_DATA_NAME, "store.json")


def store_path(override=None):
    for value in (override, os.environ.get("TOTP_STORE")):
        if value:
            return os.path.abspath(os.path.expanduser(value))
    data = os.environ.get("CLAUDE_PLUGIN_DATA")
    if data:
        return os.path.join(data, "store.json")
    return default_store_path()


def normalize_secret(secret):
    if not isinstance(secret, str):
        raise TotpError("the secret must be a string")
    cleaned = re.sub(r"[\s-]", "", secret).upper().rstrip("=")
    if not cleaned:
        raise TotpError("the secret is empty")
    try:
        key = base64.b32decode(cleaned + "=" * (-len(cleaned) % 8))
    except ValueError:
        raise TotpError("the secret is not valid base32 (letters A-Z and digits 2-7)") from None
    if not key:
        raise TotpError("the secret is empty")
    return cleaned, key


def check_name(name):
    if not isinstance(name, str) or not NAME.match(name):
        raise TotpError("the name must match %s, such as staging-admin" % NAME.pattern)
    return name


def check_options(digits=None, period=None, algorithm=None):
    digits = 6 if digits is None else digits
    period = 30 if period is None else period
    algorithm = "SHA1" if algorithm is None else algorithm
    if type(digits) is not int or digits not in DIGITS:
        raise TotpError("digits must be 6, 7 or 8")
    if type(period) is not int or not MIN_PERIOD <= period <= MAX_PERIOD:
        raise TotpError("period must be an integer from %d to %d" % (MIN_PERIOD, MAX_PERIOD))
    if not isinstance(algorithm, str) or algorithm.upper().replace("-", "") not in ALGORITHMS:
        raise TotpError("algorithm must be SHA1, SHA256 or SHA512")
    return digits, period, algorithm.upper().replace("-", "")


def check_label(label):
    if label is None:
        return ""
    if not isinstance(label, str):
        raise TotpError("the label must be a string")
    return " ".join(label.split())[:200]


def totp(key, at, digits=6, period=30, algorithm="SHA1"):
    counter = int(at // period)
    digest = hmac.new(key, struct.pack(">Q", counter), ALGORITHMS[algorithm]).digest()
    offset = digest[-1] & 0x0F
    value = struct.unpack(">I", digest[offset:offset + 4])[0] & 0x7FFFFFFF
    return str(value % 10 ** digits).zfill(digits)


def current_code(entry, min_seconds=0, clock=time.time, sleep=time.sleep):
    _, key = normalize_secret(entry.get("secret"))
    digits, period, algorithm = check_options(entry.get("digits"), entry.get("period"), entry.get("algorithm"))
    min_seconds = min(min_seconds, period - 1)
    now = clock()
    left = period - now % period
    if left < min_seconds:
        sleep(left + 0.05)
        now = clock()
        left = period - now % period
    return totp(key, now, digits, period, algorithm), now, left


def format_code(name, code, now, left):
    until = datetime.datetime.fromtimestamp(now + left).astimezone().strftime("%H:%M:%S")
    return "%s: %s (valid for %d s, until %s)" % (name, code, int(left), until)


def describe(name, entry):
    label = entry.get("label") or ""
    added = (entry.get("added") or "")[:10]
    return "- %s%s (%s digits, %s s, %s, added by %s%s)" % (
        name,
        ": " + label if label else "",
        entry.get("digits", 6),
        entry.get("period", 30),
        entry.get("algorithm", "SHA1"),
        entry.get("added_by") or "?",
        " on " + added if added else "",
    )


def unknown_name(name, entries):
    known = ", ".join(sorted(entries)) or "none"
    return 'no entry named "%s". Known entries: %s' % (name, known)


class Store:
    def __init__(self, path):
        self.path = path
        self.directory = os.path.dirname(path)
        self.mutex = threading.Lock()

    @contextlib.contextmanager
    def locked(self):
        os.makedirs(self.directory, exist_ok=True)
        os.chmod(self.directory, 0o700)
        with contextlib.suppress(FileNotFoundError):
            os.chmod(self.path, 0o600)
        fd = os.open(self.path + ".lock", os.O_WRONLY | os.O_CREAT, 0o600)
        with self.mutex, os.fdopen(fd, "w") as handle:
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
            return {}
        except ValueError:
            raise TotpError("the store file %s is not valid JSON; fix or move it" % self.path) from None
        entries = data.get("entries") if isinstance(data, dict) else None
        if not isinstance(entries, dict):
            raise TotpError("the store file %s has no entries object; fix or move it" % self.path)
        return entries

    def _write(self, entries):
        fd, temp = tempfile.mkstemp(prefix=".store-", suffix=".tmp", dir=self.directory)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump({"version": 1, "entries": entries}, handle, indent=2, sort_keys=True)
                handle.write("\n")
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temp, self.path)
        except BaseException:
            with contextlib.suppress(OSError):
                os.unlink(temp)
            raise

    def entries(self):
        with self.locked():
            return self._read()

    def get(self, name):
        entries = self.entries()
        if name not in entries:
            raise TotpError(unknown_name(name, entries))
        return entries[name]

    def add(self, name, secret, label=None, digits=None, period=None, algorithm=None, added_by="terminal",
            replace=False):
        check_name(name)
        cleaned, _ = normalize_secret(secret)
        digits, period, algorithm = check_options(digits, period, algorithm)
        entry = {
            "secret": cleaned,
            "label": check_label(label),
            "digits": digits,
            "period": period,
            "algorithm": algorithm,
            "added": now_iso(),
            "added_by": added_by,
        }
        with self.locked():
            entries = self._read()
            existed = name in entries
            if existed and not replace:
                raise TotpError('an entry named "%s" exists. Pick another name; only the user can replace it, in a '
                                "terminal" % name)
            entries[name] = entry
            self._write(entries)
        return entry, existed

    def remove(self, name):
        with self.locked():
            entries = self._read()
            if name not in entries:
                raise TotpError(unknown_name(name, entries))
            del entries[name]
            self._write(entries)


def list_text(store):
    entries = store.entries()
    if not entries:
        command = "python3 %s add <name>" % SCRIPT
        if store.path != default_store_path():
            command += " --store '%s'" % store.path
        return ("The TOTP store has no entries. The user can add one in a terminal with:\n  %s\n"
                "An agent can add the base32 secret of a test account that it set up 2FA for with the add tool."
                % command)
    lines = ["%d TOTP %s:" % (len(entries), "entry" if len(entries) == 1 else "entries")]
    lines.extend(describe(name, entries[name]) for name in sorted(entries))
    return "\n".join(lines)


def min_seconds_arg(args):
    value = args.get("min_seconds", DEFAULT_MIN_SECONDS)
    if type(value) is not int or not 0 <= value <= MAX_WAIT:
        raise TotpError("min_seconds must be an integer from 0 to %d" % MAX_WAIT)
    return value


def code_text(store, args):
    name = args.get("name")
    if not isinstance(name, str):
        raise TotpError("name is required")
    code, now, left = current_code(store.get(name), min_seconds_arg(args))
    return format_code(name, code, now, left)


def add_text(store, args):
    name = args.get("name")
    entry, _ = store.add(name, args.get("secret"), label=args.get("label"), digits=args.get("digits"),
                         period=args.get("period"), algorithm=args.get("algorithm"), added_by="agent")
    code, now, left = current_code(entry, DEFAULT_MIN_SECONDS)
    return 'Added "%s". %s\nIf the site asks for a code to finish the 2FA setup, enter this one.' % (
        name, format_code(name, code, now, left))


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


class Server:
    def __init__(self, store):
        self.wire = Wire()
        self.store = store
        self.version = plugin_version()

    def dispatch(self, message):
        if not isinstance(message, dict):
            self.wire.error(None, -32600, "Invalid request")
            return
        method = message.get("method")
        if not isinstance(method, str) or "id" not in message:
            return
        params = message.get("params") if isinstance(message.get("params"), dict) else {}
        request_id = message["id"]
        if method == "initialize":
            requested = params.get("protocolVersion")
            version = requested if requested in PROTOCOLS else PROTOCOLS[0]
            self.wire.result(request_id, {
                "protocolVersion": version,
                "capabilities": {"tools": {"listChanged": False}},
                "serverInfo": {"name": "totp", "version": self.version},
                "instructions": INSTRUCTIONS,
            })
        elif method == "ping":
            self.wire.result(request_id, {})
        elif method == "tools/list":
            self.wire.result(request_id, {"tools": list(TOOLS.values())})
        elif method == "tools/call":
            threading.Thread(target=self.call_tool, args=(request_id, params), daemon=True).start()
        else:
            self.wire.error(request_id, -32601, "Method not found: %s" % method)

    def call_tool(self, request_id, params):
        name = params.get("name")
        args = params.get("arguments") if isinstance(params.get("arguments"), dict) else {}
        if name not in TOOLS:
            self.wire.error(request_id, -32602, "Unknown tool")
            return
        log("tools/call %s" % name)
        try:
            if name == "list":
                result = text_result(list_text(self.store))
            elif name == "code":
                result = text_result(code_text(self.store, args))
            else:
                result = text_result(add_text(self.store, args))
        except TotpError as error:
            result = text_result("totp: %s" % error, True)
        except Exception as error:
            log("%s in tools/call %s:\n%s" % (type(error).__name__, name, "".join(traceback.format_tb(error.__traceback__))))
            result = text_result("totp failed: %s" % type(error).__name__, True)
        self.wire.result(request_id, result)


def serve():
    server = Server(Store(store_path()))
    signal.signal(signal.SIGTERM, lambda signum, frame: os._exit(0))
    signal.signal(signal.SIGINT, lambda signum, frame: os._exit(0))
    log("started, version %s, store %s" % (server.version, server.store.path))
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


def read_secret():
    if sys.stdin.isatty():
        return getpass.getpass("Base32 secret (spaces allowed, input hidden): ")
    return sys.stdin.readline().strip("\r\n")


def parse_args(argv):
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--store", help="Store file. Default: the installed plugin's data folder.")
    parser = argparse.ArgumentParser(prog="totp.py", description="TOTP codes for internal test accounts.")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("serve", help="Run the stdio MCP server.")
    add = commands.add_parser("add", parents=[common], help="Add an entry. The secret is read at a hidden prompt.")
    add.add_argument("name")
    add.add_argument("--label")
    add.add_argument("--digits", type=int)
    add.add_argument("--period", type=int)
    add.add_argument("--algorithm")
    add.add_argument("--replace", action="store_true", help="Replace an entry that exists.")
    commands.add_parser("list", parents=[common], help="List the entries, without secrets.")
    code = commands.add_parser("code", parents=[common], help="Print the current code of an entry.")
    code.add_argument("name")
    remove = commands.add_parser("remove", parents=[common], help="Remove an entry.")
    remove.add_argument("name")
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(argv)
    if args.command == "serve":
        serve()
        return 0
    store = Store(store_path(args.store))
    try:
        if args.command == "add":
            check_name(args.name)
            check_options(args.digits, args.period, args.algorithm)
            entry, existed = store.add(args.name, read_secret(), label=args.label, digits=args.digits,
                                       period=args.period, algorithm=args.algorithm, replace=args.replace)
            code, now, left = current_code(entry)
            print('%s "%s" in %s.' % ("Replaced" if existed else "Added", args.name, store.path))
            print(format_code(args.name, code, now, left))
            print("If the site asks for a code to finish the 2FA setup, enter this one.")
        elif args.command == "list":
            print(list_text(store))
            print("Store: %s" % store.path)
        elif args.command == "code":
            code, now, left = current_code(store.get(args.name))
            print(format_code(args.name, code, now, left))
        elif args.command == "remove":
            store.remove(args.name)
            print('Removed "%s" from %s.' % (args.name, store.path))
    except TotpError as error:
        print("totp: %s" % error, file=sys.stderr)
        return 1
    except (KeyboardInterrupt, EOFError):
        print("", file=sys.stderr)
        return 130
    return 0


if __name__ == "__main__":
    sys.exit(main())
