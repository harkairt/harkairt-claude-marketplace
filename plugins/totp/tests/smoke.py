import base64
import importlib.util
import json
import os
import queue
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.abspath(os.path.join(HERE, "..", "totp.py"))
RAW_SECRET = "jbsw Y3DP-ehpk 3PXP"
SECRET = "JBSWY3DPEHPK3PXP"
CLI_SECRET = "GEZD GNBV GY3T QOJQ"

passed = failed = 0


def check(name, condition, detail=""):
    global passed, failed
    if condition:
        passed += 1
        print("ok   %s" % name)
    else:
        failed += 1
        print("FAIL %s" % name)
        if detail:
            print("     | %s" % str(detail).replace("\n", "\n     | "))


def load_module():
    spec = importlib.util.spec_from_file_location("totp_under_test", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def leaks(text):
    lowered = text.lower()
    forms = (SECRET, RAW_SECRET, CLI_SECRET, CLI_SECRET.replace(" ", ""))
    return [form for form in forms if form.lower() in lowered]


class Client:
    def __init__(self, env, log_path):
        self.log = open(log_path, "w")
        self.proc = subprocess.Popen([sys.executable, "-I", "-B", SCRIPT, "serve"], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=self.log, env=env)
        self.inbox = queue.Queue()
        self.next_id = 0
        self.texts = []
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.proc.stdout:
            self.inbox.put(json.loads(line))

    def request(self, method, params, timeout=40):
        self.next_id += 1
        message = {"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params}
        self.proc.stdin.write((json.dumps(message) + "\n").encode())
        self.proc.stdin.flush()
        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                reply = self.inbox.get(timeout=0.5)
            except queue.Empty:
                continue
            if reply.get("id") == self.next_id:
                self.texts.append(json.dumps(reply))
                return reply
        raise TimeoutError(method)

    def call(self, name, arguments):
        result = self.request("tools/call", {"name": name, "arguments": arguments})["result"]
        return result["content"][0]["text"], result.get("isError")

    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=5)
        self.log.close()


def cli(store, *args, stdin=""):
    return subprocess.run([sys.executable, "-I", "-B", SCRIPT, *args, "--store", store], input=stdin,
                          capture_output=True, text=True, timeout=40)


def rfc_vectors(module):
    keys = {
        "SHA1": b"12345678901234567890",
        "SHA256": b"12345678901234567890123456789012",
        "SHA512": b"1234567890123456789012345678901234567890123456789012345678901234",
    }
    expected = {
        59: {"SHA1": "94287082", "SHA256": "46119246", "SHA512": "90693936"},
        1111111109: {"SHA1": "07081804", "SHA256": "68084774", "SHA512": "25091201"},
    }
    for at, codes in expected.items():
        for algorithm, code in codes.items():
            got = module.totp(keys[algorithm], at, 8, 30, algorithm)
            check("RFC 6238 %s at T=%d" % (algorithm, at), got == code, "got %s, want %s" % (got, code))


def mcp_round_trip(module, store, log_path):
    env = {k: v for k, v in os.environ.items() if k != "CLAUDE_PLUGIN_DATA"}
    env["TOTP_STORE"] = store
    client = Client(env, log_path)
    try:
        init = client.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                             "clientInfo": {"name": "smoke", "version": "0"}})
        check("initialize", init["result"]["serverInfo"]["name"] == "totp", init)
        names = {tool["name"] for tool in client.request("tools/list", {})["result"]["tools"]}
        check("tools/list has list, code, add", names == {"list", "code", "add"}, names)

        text, error = client.call("list", {})
        check("empty list names the terminal command", not error and "add <name>" in text, text)

        text, error = client.call("add", {"name": "staging-admin", "secret": RAW_SECRET, "label": "Staging admin"})
        check("add returns a code", not error and re.search(r"staging-admin: \d{6} ", text), text)

        text, error = client.call("list", {})
        check("list shows the entry", not error and "staging-admin: Staging admin" in text, text)

        key = base64.b32decode(SECRET)
        before = time.time()
        text, error = client.call("code", {"name": "staging-admin", "min_seconds": 0})
        after = time.time()
        match = re.search(r"staging-admin: (\d{6}) \(valid for \d+ s", text)
        expected = {module.totp(key, before), module.totp(key, after)}
        check("code matches RFC 6238", not error and match and match.group(1) in expected, text)

        text, error = client.call("add", {"name": "staging-admin", "secret": SECRET})
        check("add refuses an existing name", error and "exists" in text, text)

        text, error = client.call("add", {"name": "bad-secret", "secret": "0189!!"})
        check("add refuses an invalid secret", error and "not valid base32" in text and "0189" not in text, text)

        text, error = client.call("code", {"name": "nope"})
        check("unknown name lists the known names", error and "staging-admin" in text, text)
    finally:
        client.close()

    with open(log_path) as handle:
        log_text = handle.read()
    check("no secret in responses", not leaks("\n".join(client.texts)), leaks("\n".join(client.texts)))
    check("no secret in the server log", not leaks(log_text), log_text)
    check("store file mode 600", stat.S_IMODE(os.stat(store).st_mode) == 0o600, oct(os.stat(store).st_mode))
    folder_mode = stat.S_IMODE(os.stat(os.path.dirname(store)).st_mode)
    check("store folder mode 700", folder_mode == 0o700, oct(folder_mode))


def terminal(store):
    result = cli(store, "add", "cli-entry", "--digits", "8", "--label", "From the terminal", stdin=CLI_SECRET + "\n")
    check("terminal add prints an 8-digit code", result.returncode == 0 and re.search(r"cli-entry: \d{8} ",
                                                                                     result.stdout), result)
    check("terminal add does not print the secret", not leaks(result.stdout + result.stderr), result)

    result = cli(store, "add", "cli-entry", stdin=CLI_SECRET + "\n")
    check("terminal add refuses an existing name without --replace", result.returncode == 1, result)

    result = cli(store, "list")
    check("terminal list shows both entries", "cli-entry" in result.stdout and "staging-admin" in result.stdout
          and not leaks(result.stdout), result.stdout)

    result = cli(store, "remove", "cli-entry")
    after = cli(store, "list")
    check("terminal remove", result.returncode == 0 and "cli-entry" not in after.stdout, after.stdout)


def main():
    module = load_module()
    temp = tempfile.mkdtemp(prefix="totp-smoke-")
    try:
        store = os.path.join(temp, "data", "store.json")
        rfc_vectors(module)
        mcp_round_trip(module, store, os.path.join(temp, "server.log"))
        terminal(store)
    finally:
        shutil.rmtree(temp, ignore_errors=True)
    print("\n%d passed, %d failed" % (passed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
