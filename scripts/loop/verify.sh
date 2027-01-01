#!/usr/bin/env bash
# Core agent-agnostic verification entrypoint for fastlane-handbook (Standard tier).
# Usage: scripts/loop/verify.sh [fast | commit | full | status]
set -euo pipefail

MODE="${1:-fast}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$REPO_ROOT"

DEFAULT_MAX_ATTEMPTS=3

if [ "${LOOP_SKIP:-0}" = "1" ] && [ "$MODE" != "status" ]; then
  echo "[loop] WARN: verification skipped via LOOP_SKIP=1 (CI will still enforce full checks)" >&2
  exit 0
fi

list_changed_files() {
  local scope="$1"
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    return 0
  fi

  if [ "$scope" = "staged" ]; then
    git diff --name-only --cached --diff-filter=ACMRD 2>/dev/null || true
    return 0
  fi

  {
    if git rev-parse --verify HEAD^{commit} >/dev/null 2>&1; then
      git diff --name-only --diff-filter=ACMRD HEAD 2>/dev/null || true
    else
      git diff --name-only --cached --diff-filter=ACMRD 2>/dev/null || true
    fi
    git ls-files --others --exclude-standard 2>/dev/null || true
  } | sort -u
}

is_relevant_fast_file() {
  local f="$1"
  case "$f" in
    *.md|*.png|*.jpg|*.jpeg|*.webp|*.gif|*.ico|*.pdf) return 1 ;;
    *) return 0 ;;
  esac
}

validate_json_files() {
  local label="$1"
  shift
  if [ "$#" -eq 0 ]; then
    return 0
  fi
  bash "$SCRIPT_DIR/compact.sh" "$label" -- python3 - "$@" <<'PY'
import json
import sys

for path in sys.argv[1:]:
    with open(path, "r", encoding="utf-8") as fh:
        data = json.load(fh)
    if path.endswith("fastlane-version.json"):
        for key in ("fastlane_version", "min_ruby_version", "active_actions", "total_actions"):
            if key not in data:
                raise ValueError(f"{path}: missing required key '{key}'")
    elif path.endswith("fastlane-actions.json"):
        if not isinstance(data, (list, dict)) or len(data) == 0:
            raise ValueError(f"{path}: expected non-empty JSON structure")
print(f"Validated {len(sys.argv) - 1} JSON file(s)")
PY
}

run_typecheck() {
  local label="$1"
  if [ ! -f "$REPO_ROOT/.astro/types.d.ts" ]; then
    echo "[loop] SKIP: $label (.astro/types.d.ts missing; run 'bunx astro sync' or 'verify.sh full')"
    return 0
  fi
  if [ -x "$REPO_ROOT/node_modules/.bin/tsc" ]; then
    bash "$SCRIPT_DIR/compact.sh" "$label" -- "$REPO_ROOT/node_modules/.bin/tsc" --noEmit --skipLibCheck
  elif command -v bunx >/dev/null 2>&1; then
    bash "$SCRIPT_DIR/compact.sh" "$label" -- bunx --no-install tsc --noEmit --skipLibCheck
  else
    echo "[loop] ERROR: tsc not found; run 'bun install'" >&2
    return 1
  fi
}

check_shell_scripts() {
  local label="$1"
  shift
  [ "$#" -eq 0 ] && return 0
  bash "$SCRIPT_DIR/compact.sh" "$label" -- bash -n "$@"
}

check_ruby_scripts() {
  local label="$1"
  shift
  [ "$#" -eq 0 ] && return 0
  local ruby_bin=""
  if command -v ruby >/dev/null 2>&1 && ruby -e '' >/dev/null 2>&1; then
    ruby_bin="$(command -v ruby)"
  elif [ -x /usr/bin/ruby ] && /usr/bin/ruby -e '' >/dev/null 2>&1; then
    ruby_bin="/usr/bin/ruby"
  else
    echo "[loop] SKIP: $label (working ruby binary not available)"
    return 0
  fi
  local rc=0
  for rb in "$@"; do
    bash "$SCRIPT_DIR/compact.sh" "$label ($rb)" -- "$ruby_bin" -c "$rb" || rc=1
  done
  return "$rc"
}

check_dist_smoke() {
  local label="dist smoke check"
  bash "$SCRIPT_DIR/compact.sh" "$label" -- python3 - <<'PY'
import os
for req in (
    "dist/index.html",
    "dist/favicon.svg",
    "dist/robots.txt",
    "dist/google0f28e4ba386520d1.html",
    "dist/actions-by-platform/index.html",
):
    if not os.path.isfile(req):
        raise FileNotFoundError(f"missing built output: {req}")
with open("dist/index.html", "r", encoding="utf-8") as fh:
    html = fh.read()
if "/oss/fastlane-handbook/" not in html:
    raise ValueError("dist/index.html missing /oss/fastlane-handbook/ base path")
print("dist smoke check OK")
PY
}

print_review_reminder() {
  local scope="$1"
  command -v python3 >/dev/null 2>&1 || return 0
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0

  python3 - "$scope" <<'PY'
import re
import subprocess
import sys

scope = sys.argv[1]

def git_out(args):
    p = subprocess.run(["git", *args], capture_output=True, text=True)
    return p.stdout if p.returncode == 0 else ""

if scope == "staged":
    numstat = git_out(["diff", "--cached", "--numstat"])
    untracked = []
else:
    numstat = git_out(["diff", "--numstat", "HEAD"])
    untracked = [l.strip() for l in git_out(["ls-files", "--others", "--exclude-standard"]).splitlines() if l.strip()]

logic_re = re.compile(r"^(src/(components|styles|content\.config\.ts)|scripts/|astro\.config\.mjs$|\.github/)")
sensitive_re = re.compile(r"^(astro\.config\.mjs$|\.github/|scripts/loop/)")

logic_lines = 0
logic_files = set()
sensitive_hits = set()

for line in numstat.splitlines():
    parts = line.split("\t")
    if len(parts) < 3:
        continue
    added, deleted, path = parts[0], parts[1], parts[2]
    if not logic_re.search(path):
        continue
    logic_files.add(path)
    if sensitive_re.search(path):
        sensitive_hits.add(path)
    if added.isdigit():
        logic_lines += int(added)
    if deleted.isdigit():
        logic_lines += int(deleted)

for path in untracked:
    if not logic_re.search(path):
        continue
    logic_files.add(path)
    if sensitive_re.search(path):
        sensitive_hits.add(path)
    try:
        with open(path, "r", encoding="utf-8", errors="ignore") as fh:
            logic_lines += sum(1 for _ in fh)
    except OSError:
        pass

reasons = []
if logic_lines >= 80:
    reasons.append(f"{logic_lines} logic lines (>= 80)")
if len(logic_files) >= 3:
    reasons.append(f"{len(logic_files)} logic files (>= 3)")
if sensitive_hits:
    reasons.append(f"sensitive path(s): {', '.join(sorted(sensitive_hits)[:3])}")

if reasons:
    print(f"[loop] review recommended: {'; '.join(reasons)} — run fresh-context review using scripts/loop/review-prompt.md")
PY
}

run_status() {
  echo "Loop Engineering status (tier: Standard)"
  echo "  repo: $REPO_ROOT"
  echo "  max_attempts: ${LOOP_MAX_ATTEMPTS:-$DEFAULT_MAX_ATTEMPTS}"
  echo "  hooksPath: $(git config --get core.hooksPath 2>/dev/null || echo '<not set>')"
  for tool in bash python3 jq git bun node ruby; do
    if command -v "$tool" >/dev/null 2>&1; then
      echo "  tool $tool: OK"
    else
      echo "  tool $tool: MISSING"
    fi
  done
  for bin in astro tsc; do
    if [ -x "$REPO_ROOT/node_modules/.bin/$bin" ]; then
      echo "  local bin $bin: OK"
    else
      echo "  local bin $bin: MISSING"
    fi
  done
  echo "  overrides: LOOP_SKIP=${LOOP_SKIP:-0} LOOP_ALLOW_SUPPRESS=${LOOP_ALLOW_SUPPRESS:-0} LOOP_ALLOW_TEST_REMOVAL=${LOOP_ALLOW_TEST_REMOVAL:-0} LOOP_ALLOW_SECRET_FP=${LOOP_ALLOW_SECRET_FP:-0} LOOP_VERBOSE=${LOOP_VERBOSE:-0}"
}

case "$MODE" in
  status)
    run_status
    ;;

  fast)
    CHANGED="$(list_changed_files working)"
    RELEVANT=()
    SHELL_FILES=()
    RUBY_FILES=()
    JSON_FILES=()
    NEED_TYPECHECK=0

    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if is_relevant_fast_file "$f"; then
        RELEVANT+=("$f")
      fi
      [ -f "$f" ] || continue
      case "$f" in
        *.sh|.githooks/*) SHELL_FILES+=("$f") ;;
        *.rb) RUBY_FILES+=("$f") ;;
        *.json) JSON_FILES+=("$f") ;;
      esac
      case "$f" in
        *.ts|*.tsx|*.mts|*.astro|tsconfig.json|astro.config.mjs) NEED_TYPECHECK=1 ;;
      esac
    done <<< "$CHANGED"

    if [ "${#RELEVANT[@]}" -eq 0 ]; then
      exit 0
    fi

    RC=0
    bash "$SCRIPT_DIR/anti_gaming.sh" --mode fast || RC=1
    if [ "${#SHELL_FILES[@]}" -gt 0 ]; then
      check_shell_scripts "bash -n (changed)" "${SHELL_FILES[@]}" || RC=1
    fi
    if [ "${#RUBY_FILES[@]}" -gt 0 ]; then
      check_ruby_scripts "ruby -c" "${RUBY_FILES[@]}" || RC=1
    fi
    if [ "${#JSON_FILES[@]}" -gt 0 ]; then
      validate_json_files "json check (changed)" "${JSON_FILES[@]}" || RC=1
    fi
    if [ "$NEED_TYPECHECK" -eq 1 ]; then
      run_typecheck "typecheck (tsc --noEmit)" || RC=1
    fi
    if [ "$RC" -eq 0 ]; then
      print_review_reminder working
    fi
    exit "$RC"
    ;;

  commit)
    SCOPE="working"
    if git rev-parse --is-inside-work-tree >/dev/null 2>&1 && ! git diff --cached --quiet --ignore-submodules -- 2>/dev/null; then
      SCOPE="staged"
    fi

    RC=0
    bash "$SCRIPT_DIR/anti_gaming.sh" --mode commit || RC=1
    check_shell_scripts "bash -n (loop & hooks)" \
      .githooks/pre-commit .githooks/pre-push \
      scripts/loop/verify.sh scripts/loop/anti_gaming.sh scripts/loop/compact.sh \
      scripts/loop/adapters/antigravity-stop.sh scripts/loop/adapters/claude-stop.sh || RC=1
    JSON_ALL=(package.json tsconfig.json src/data/*.json .agents/hooks.json .claude/settings.json)
    JSON_EXISTING=()
    for jf in "${JSON_ALL[@]}"; do
      [ -f "$jf" ] && JSON_EXISTING+=("$jf")
    done
    validate_json_files "json check" "${JSON_EXISTING[@]}" || RC=1
    run_typecheck "typecheck (tsc --noEmit)" || RC=1
    if [ "$RC" -eq 0 ]; then
      print_review_reminder "$SCOPE"
    fi
    exit "$RC"
    ;;

  full)
    RC=0
    bash "$SCRIPT_DIR/anti_gaming.sh" --mode full || RC=1
    check_shell_scripts "bash -n (loop & hooks)" \
      .githooks/pre-commit .githooks/pre-push \
      scripts/loop/verify.sh scripts/loop/anti_gaming.sh scripts/loop/compact.sh \
      scripts/loop/adapters/antigravity-stop.sh scripts/loop/adapters/claude-stop.sh || RC=1
    if [ -f scripts/extract-actions.rb ]; then
      check_ruby_scripts "ruby -c" scripts/extract-actions.rb || RC=1
    fi
    JSON_ALL=(package.json tsconfig.json src/data/*.json .agents/hooks.json .claude/settings.json)
    JSON_EXISTING=()
    for jf in "${JSON_ALL[@]}"; do
      [ -f "$jf" ] && JSON_EXISTING+=("$jf")
    done
    validate_json_files "json check" "${JSON_EXISTING[@]}" || RC=1
    bash "$SCRIPT_DIR/compact.sh" "astro sync" -- bunx --no-install astro sync || RC=1
    run_typecheck "typecheck (tsc --noEmit)" || RC=1
    bash "$SCRIPT_DIR/compact.sh" "astro build" -- bun run build || RC=1
    if [ "$RC" -eq 0 ]; then
      check_dist_smoke || RC=1
    fi
    exit "$RC"
    ;;

  *)
    echo "Usage: $0 [fast | commit | full | status]" >&2
    exit 2
    ;;
esac
