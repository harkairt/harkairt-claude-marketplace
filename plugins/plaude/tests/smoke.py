import json
import os
import queue
import shutil
import subprocess
import sys
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SERVER = os.path.join(HERE, "..", "server.py")
STUB = os.path.join(HERE, "stub_claude.py")
RULE = "Bash(npm test:*)"
PROMPT = "Say $HOME and `whoami` and 'quotes'"
HOST_A = "aaaaaaaa-0000-4000-8000-00000000000a"
HOST_B = "bbbbbbbb-0000-4000-8000-00000000000b"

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


class Client:
    def __init__(self, env, log_path):
        self.log = open(log_path, "w")
        self.proc = subprocess.Popen([sys.executable, "-I", "-B", SERVER], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=self.log, env=env)
        self.inbox = queue.Queue()
        self.next_id = 0
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.proc.stdout:
            self.inbox.put(json.loads(line))

    def send(self, message):
        self.proc.stdin.write((json.dumps(message) + "\n").encode())
        self.proc.stdin.flush()

    def start(self, method, params):
        self.next_id += 1
        self.send({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params})
        return self.next_id

    def wait(self, request_id, timeout=20):
        notes = []
        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                message = self.inbox.get(timeout=0.2)
            except queue.Empty:
                continue
            if message.get("id") == request_id:
                return message, notes
            notes.append(message)
        return None, notes

    def request(self, method, params, timeout=20):
        return self.wait(self.start(method, params), timeout)

    def run(self, arguments, token=None):
        params = {"name": "run", "arguments": arguments}
        if token:
            params["_meta"] = {"progressToken": token}
        response, notes = self.request("tools/call", params)
        result = (response or {}).get("result") or {}
        text = "".join(item.get("text", "") for item in result.get("content") or [])
        return result, text, notes

    def sessions(self, arguments):
        response, _ = self.request("tools/call", {"name": "sessions", "arguments": arguments})
        result = (response or {}).get("result") or {}
        return "".join(item.get("text", "") for item in result.get("content") or [])

    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=10)


def inner(text):
    return json.loads(text.split("\nresult:\n", 1)[1])


def session_of(text):
    first = text.splitlines()[0] if text else ""
    return first.split(" ")[1] if first.startswith("session_id: ") else None


def listed(text):
    return {line.split(" ")[0] for line in text.splitlines() if " · last use: " in line and not line.startswith(" ")}


def store_file(data):
    with open(os.path.join(data, "sessions.json")) as handle:
        return json.load(handle)


def set_running(data, running):
    stored = store_file(data)
    stored["running"] = running
    with open(os.path.join(data, "sessions.json"), "w") as handle:
        json.dump(stored, handle)


def main():
    work = tempfile.mkdtemp(prefix="plaude-smoke-")
    data = os.path.join(work, "data")
    cwd = os.path.join(work, "project")
    os.makedirs(cwd)
    env = dict(os.environ, PLAUDE_CLAUDE_BIN=STUB, CLAUDE_PLUGIN_DATA=data, PLAUDE_HEARTBEAT_SECONDS="0.5",
               STUB_PID_FILE=os.path.join(work, "stub.pid"))
    client = Client(env, os.path.join(work, "server.log"))

    print("# handshake")
    response, _ = client.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                                "clientInfo": {"name": "smoke", "version": "0"}})
    result = (response or {}).get("result") or {}
    check("initialize answers the client's protocolVersion", result.get("protocolVersion") == "2025-06-18", response)
    check("initialize declares tools", "tools" in (result.get("capabilities") or {}), response)
    client.send({"jsonrpc": "2.0", "method": "notifications/initialized"})
    response, _ = client.request("ping", {})
    check("ping", (response or {}).get("result") == {}, response)
    response, _ = client.request("tools/list", {})
    tools = {tool["name"]: tool for tool in ((response or {}).get("result") or {}).get("tools") or []}
    check("tools/list has run and sessions", sorted(tools) == ["run", "sessions"], response)
    check("run description: one turn on the CLI login, rule only after a yes",
          "one turn of a separate Claude Code process" in tools["run"]["description"]
          and "only after the user said yes to that exact rule" in tools["run"]["description"])
    check("run takes host; sessions takes host and all",
          "host" in tools["run"]["inputSchema"]["properties"]
          and {"host", "all"} <= set(tools["sessions"]["inputSchema"]["properties"]))

    print("# new session")
    result, text, notes = client.run({"prompt": PROMPT, "cwd": cwd}, token="p1")
    first = text.splitlines()[0] if text else ""
    session = first.split(" ")[1] if first.startswith("session_id: ") else None
    check("summary header with defaults",
          first.endswith("cwd: %s · mode: auto · model: sonnet · effort: medium" % cwd), text)
    check("cost, plan usage and denials",
          "cost: $0.01" in text and "plan usage: 5h 0.1 · 7d 0.03" in text
          and '- Bash: {"command": "npm test"}' in text, text)
    seen = inner(text) if "\nresult:\n" in text else {}
    check("prompt went through stdin, not argv", seen.get("prompt") == PROMPT and PROMPT not in seen.get("argv", []),
          seen)
    check("new session uses --session-id and stream-json",
          "--session-id" in seen.get("argv", []) and "stream-json" in seen.get("argv", []), seen)
    progress = [n["params"] for n in notes if n.get("method") == "notifications/progress"]
    check("progress notifications carry the token and increase",
          len(progress) >= 3 and all(p["progressToken"] == "p1" for p in progress)
          and [p["progress"] for p in progress] == sorted(p["progress"] for p in progress), progress)
    check("progress names the tool in use", any(p["message"] == "Bash: Print hi" for p in progress), progress)
    check("heartbeat while nothing arrives", any(p["message"].startswith("running ") for p in progress), progress)

    print("# resume")
    result, text, _ = client.run({"prompt": "next", "session_id": session, "allowed_tools": [RULE],
                                  "effort": "high"})
    argv = inner(text).get("argv", []) if "\nresult:\n" in text else []
    check("resume passes --resume, the approved rule and the new effort",
          argv[argv.index("--resume") + 1:][:1] == [session] and argv[-2:] == ["--allowedTools", RULE]
          and argv[argv.index("--effort") + 1] == "high", argv)
    check("resume shows the session total and this turn's cost", "cost: $0.01 (this turn $0.004)" in text, text)
    result, text, _ = client.run({"prompt": "again", "session_id": session})
    argv = inner(text).get("argv", []) if "\nresult:\n" in text else []
    check("stored rule and effort stay on later turns",
          argv[-2:] == ["--allowedTools", RULE] and argv[argv.index("--effort") + 1] == "high", argv)
    result, text, _ = client.run({"prompt": "branch", "session_id": session, "fork": True})
    check("fork reports the new session id", text.startswith("session_id: f0f0f0f0-"), text)
    response, _ = client.request("tools/call", {"name": "sessions", "arguments": {"cwd": cwd}})
    text = response["result"]["content"][0]["text"] if response else ""
    check("sessions lists turns, rules and the fork",
          "%s · last use:" % session in text and "turns: 3" in text and "allowed_tools: %s" % RULE in text
          and "forked_from: %s" % session in text, text)
    check("sessions.json lands in CLAUDE_PLUGIN_DATA", os.path.isfile(os.path.join(data, "sessions.json")))

    print("# hosts")
    _, text, _ = client.run({"prompt": "one", "cwd": cwd, "host": HOST_A})
    one = session_of(text)
    _, text, _ = client.run({"prompt": "two", "cwd": cwd, "host": HOST_B})
    two = session_of(text)
    own_a, own_b = listed(client.sessions({"host": HOST_A})), listed(client.sessions({"host": HOST_B}))
    check("each host lists only its own sessions", own_a == {one} and own_b == {two}, (own_a, own_b))
    everything = listed(client.sessions({"host": HOST_A, "all": True}))
    check("all: true and a call without host list every session, older ones without hosts too",
          {one, two, session} <= everything and listed(client.sessions({})) == everything, everything)
    text = client.sessions({"host": "cccccccc-0000-4000-8000-00000000000c"})
    check("a new host lists nothing and points to all: true",
          "No stored plaude sessions of this host" in text and "all: true" in text, text)
    _, text, _ = client.run({"prompt": "join", "session_id": one, "host": HOST_B})
    hosts = store_file(data)["sessions"][one].get("hosts")
    own_a, own_b = listed(client.sessions({"host": HOST_A})), listed(client.sessions({"host": HOST_B}))
    check("a second host that resumes a session is added, the first stays",
          session_of(text) == one and hosts == [HOST_A, HOST_B] and own_a == {one} and own_b == {one, two},
          (hosts, own_a, own_b))

    print("# fallback, errors, cancel")
    result, text, _ = client.run({"prompt": "NOAUTO please", "cwd": cwd})
    check("auto unavailable: runs again with acceptEdits and notes it",
          "mode: acceptEdits" in text.splitlines()[0] and "note: auto mode was not available" in text
          and "acceptEdits" in inner(text).get("argv", []), text)
    result, text, _ = client.run({"prompt": "FAIL now", "cwd": cwd})
    check("no result event: isError with the stderr tail",
          result.get("isError") is True and "something broke" in text, text)
    result, text, _ = client.run({"prompt": "hi"})
    check("new session without cwd is refused", result.get("isError") is True and "cwd is required" in text, text)
    result, text, _ = client.run({"prompt": "hi", "cwd": cwd, "extra_flags": ["--dangerously-skip-permissions"]})
    check("--dangerously-skip-permissions in extra_flags is refused", result.get("isError") is True, text)

    other = Client(env, os.path.join(work, "server-other.log"))
    pid_file = env["STUB_PID_FILE"]
    os.unlink(pid_file)
    request_id = client.start("tools/call", {"name": "run", "arguments": {"prompt": "SLEEP", "session_id": session},
                                             "_meta": {"progressToken": "c1"}})
    deadline = time.time() + 10
    while not os.path.exists(pid_file) and time.time() < deadline:
        time.sleep(0.1)
    time.sleep(0.3)
    pid = int(open(pid_file).read())
    result, text, _ = client.run({"prompt": "meanwhile", "session_id": session})
    check("a second turn of a running session is refused",
          result.get("isError") is True and "still running" in text, text)
    marker = store_file(data).get("running", {}).get(session) or {}
    result, text, _ = other.run({"prompt": "meanwhile", "session_id": session})
    check("another server process refuses it too, from the marker in the store",
          result.get("isError") is True and "A turn of session %s is still running" % session in text
          and marker.get("pid") == client.proc.pid, (text, marker))
    client.send({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": request_id}})
    response, _ = client.wait(request_id, timeout=3)
    try:
        os.kill(pid, 0)
        alive = True
    except ProcessLookupError:
        alive = False
    check("cancel kills the inner process and sends no response", response is None and not alive,
          "response=%s alive=%s" % (response, alive))
    check("cancel clears the running marker", store_file(data).get("running") == {}, store_file(data))

    gone = subprocess.Popen([sys.executable, "-c", "pass"])
    gone.wait()
    set_running(data, {session: {"pid": gone.pid, "started": "2026-01-01T00:00:00+00:00"}})
    result, text, _ = other.run({"prompt": "after a crash", "session_id": session})
    check("a marker whose server pid is gone is stale: the turn runs and the marker is cleared",
          not result.get("isError") and session_of(text) == session and store_file(data).get("running") == {},
          (text, store_file(data).get("running")))

    other.close()
    client.close()
    print("\npassed: %d, failed: %d" % (passed, failed))
    if failed:
        print("server log: %s" % os.path.join(work, "server.log"))
        sys.exit(1)
    shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
