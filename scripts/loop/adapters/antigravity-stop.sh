#!/usr/bin/env bash
# Antigravity Stop hook adapter (camelCase protojson contract).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

if ! command -v python3 >/dev/null 2>&1; then
  printf '{"decision":"allow"}\n'
  exit 0
fi

PAYLOAD="$(cat || true)"

python3 - "$DEFAULT_REPO_ROOT" "$PAYLOAD" <<'PY'
import hashlib, json, os, re, subprocess, sys, tempfile

default_repo_root, raw_payload = sys.argv[1], sys.argv[2]

def emit_allow(msg=None):
    if msg:
        print(msg, file=sys.stderr)
    print(json.dumps({"decision": "allow"}))
    sys.exit(0)

def emit_continue(reason):
    print(json.dumps({"decision": "continue", "reason": reason}))
    sys.exit(0)

if os.environ.get("LOOP_SKIP") == "1":
    emit_allow("[loop] WARN: Stop verification skipped via LOOP_SKIP=1")

try:
    data = json.loads(raw_payload) if raw_payload.strip() else {}
except json.JSONDecodeError:
    emit_allow("[loop] WARN: invalid Stop hook JSON payload; allowing stop")

term_reason = data.get("terminationReason", "NO_TOOL_CALL")
fully_idle = data.get("fullyIdle", True)
continuation_active = bool(data.get("continuationActive", False))
session_id = str(data.get("conversationId") or "default")
cwd = data.get("cwd") or default_repo_root

if term_reason != "NO_TOOL_CALL" or fully_idle is False:
    emit_allow()

verify_script = os.path.join(cwd, "scripts", "loop", "verify.sh")
if not os.path.isfile(verify_script):
    verify_script = os.path.join(default_repo_root, "scripts", "loop", "verify.sh")
    cwd = default_repo_root
if not os.path.isfile(verify_script):
    emit_allow()

try:
    max_attempts = max(1, int(os.environ.get("LOOP_MAX_ATTEMPTS", "3")))
except ValueError:
    max_attempts = 3

state_dir = os.path.join(os.environ.get("TMPDIR") or tempfile.gettempdir(), "loop-state")
os.makedirs(state_dir, exist_ok=True)
repo_hash = hashlib.sha256(os.path.realpath(cwd).encode("utf-8")).hexdigest()[:12]
safe_sid = re.sub(r"[^A-Za-z0-9._-]", "_", session_id)[:48]
state_file = os.path.join(state_dir, f"agy-{repo_hash}-{safe_sid}.json")

def load_attempts():
    if not continuation_active:
        return 0
    try:
        with open(state_file, "r", encoding="utf-8") as fh:
            return int(json.load(fh).get("attempts", 0))
    except (OSError, ValueError, json.JSONDecodeError):
        return 0

def save_attempts(n):
    try:
        with open(state_file, "w", encoding="utf-8") as fh:
            json.dump({"attempts": n}, fh)
    except OSError:
        pass

def clear_attempts():
    try:
        if os.path.exists(state_file):
            os.remove(state_file)
    except OSError:
        pass

attempts = load_attempts()
proc = subprocess.run(["bash", verify_script, "fast"], cwd=cwd, capture_output=True, text=True)

if proc.returncode == 0:
    clear_attempts()
    for line in proc.stdout.splitlines():
        if line.startswith("[loop] review recommended"):
            print(line, file=sys.stderr)
    emit_allow()

attempts += 1
save_attempts(attempts)
combined = "\n".join(p.strip() for p in (proc.stderr, proc.stdout) if p.strip())
if len(combined) > 3000:
    combined = combined[:2900] + "\n... (truncated)"

if attempts >= max_attempts:
    clear_attempts()
    emit_allow(f"[loop] ESCALATION: verification still failing after {attempts}/{max_attempts} attempts; stopping auto-continuation.\n{combined}")

emit_continue(f"Loop verification failed (attempt {attempts}/{max_attempts}). Fix the issues below:\n\n{combined}")
PY
