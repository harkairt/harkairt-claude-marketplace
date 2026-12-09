#!/usr/bin/env python3
import json
import os
import sys
import time


def emit(event):
    sys.stdout.write(json.dumps(event) + "\n")
    sys.stdout.flush()


def flag(name):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else None


prompt = sys.stdin.read()
mode = flag("--permission-mode")
session = flag("--session-id") or flag("--resume")
if "--fork-session" in sys.argv:
    session = "f0f0f0f0-0000-4000-8000-000000000000"

if "FAIL" in prompt:
    sys.stderr.write("Error: something broke before the turn started\n")
    sys.exit(1)

pid_file = os.environ.get("STUB_PID_FILE")
if pid_file:
    with open(pid_file, "w") as handle:
        handle.write(str(os.getpid()))

emit({"type": "system", "subtype": "init", "session_id": session, "model": flag("--model"),
      "permissionMode": "default" if "NOAUTO" in prompt and mode == "auto" else mode})
emit({"type": "assistant", "session_id": session, "message": {"content": [
    {"type": "tool_use", "name": "Bash", "input": {"command": "echo hi", "description": "Print hi"}}]}})
time.sleep(30 if "SLEEP" in prompt else 1.5)
emit({"type": "rate_limit_event", "session_id": session,
      "rate_limit_info": {"unifiedWindows": {"five_hour": {"utilization": 0.1}, "seven_day": {"utilization": 0.03}}}})
emit({"type": "result", "subtype": "success", "is_error": False, "num_turns": 2, "total_cost_usd": 0.01,
      "model_usage_since_last_result": {"sonnet": {"costUSD": 0.004 if "--resume" in sys.argv else 0.01}},
      "session_id": session, "permission_denials": [
          {"tool_name": "Bash", "tool_use_id": "t1", "tool_input": {"command": "npm test"}}],
      "result": json.dumps({"argv": sys.argv[1:], "prompt": prompt, "cwd": os.getcwd()})})
