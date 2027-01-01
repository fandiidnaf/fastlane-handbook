#!/usr/bin/env bash
# Compacts noisy command output to preserve context window and developer focus.
# Usage: scripts/loop/compact.sh <label> -- <command> [args...]
set -uo pipefail

if [ "$#" -lt 3 ]; then
  echo "Usage: $0 <label> -- <command> [args...]" >&2
  exit 2
fi

LABEL="$1"
shift
if [ "$1" != "--" ]; then
  echo "Usage: $0 <label> -- <command> [args...]" >&2
  exit 2
fi
shift

LOG_DIR="${TMPDIR:-/tmp}/loop-logs"
mkdir -p "$LOG_DIR"
SAFE_LABEL="$(printf '%s' "$LABEL" | tr -c 'A-Za-z0-9._-' '_')"
LOG_FILE="${LOG_DIR}/${SAFE_LABEL}-$$.log"

if [ "${LOOP_VERBOSE:-0}" = "1" ]; then
  "$@"
  RC=$?
  if [ "$RC" -eq 0 ]; then
    echo "[loop] PASS: $LABEL"
  else
    echo "[loop] FAIL: $LABEL (exit $RC)" >&2
  fi
  exit "$RC"
fi

"$@" >"$LOG_FILE" 2>&1
RC=$?

if [ "$RC" -eq 0 ]; then
  rm -f "$LOG_FILE"
  echo "[loop] PASS: $LABEL"
  exit 0
fi

echo "[loop] FAIL: $LABEL (exit $RC)" >&2
if command -v python3 >/dev/null 2>&1; then
  python3 - "$LOG_FILE" <<'PY' >&2
import re
import sys

path = sys.argv[1]
ansi_re = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
max_lines = 80
max_bytes = 4096

with open(path, "r", encoding="utf-8", errors="replace") as fh:
    raw_lines = [ansi_re.sub("", line.rstrip("\r\n")) for line in fh]

filtered = []
for line in raw_lines:
    stripped = line.strip()
    if not stripped and (not filtered or not filtered[-1].strip()):
        continue
    if stripped.startswith(("Downloading ", "Installing ", "Resolving ", "Saved lockfile")):
        continue
    filtered.append(line)

if not filtered:
    print("  (no output captured)")
    sys.exit(0)

if len(filtered) > max_lines:
    head = filtered[:20]
    tail = filtered[-40:]
    shown = head + [f"  ... ({len(filtered) - 60} lines omitted) ..."] + tail
else:
    shown = filtered

out_bytes = 0
for line in shown:
    chunk = line + "\n"
    if out_bytes + len(chunk.encode("utf-8")) > max_bytes:
        print("  ... (output capped at 4 KB) ...")
        break
    print(chunk, end="")
    out_bytes += len(chunk.encode("utf-8"))
PY
else
  tail -n 60 "$LOG_FILE" >&2
fi

echo "  full log: $LOG_FILE" >&2
exit "$RC"
