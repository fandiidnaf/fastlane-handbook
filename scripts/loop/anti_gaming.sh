#!/usr/bin/env bash
# Anti-reward-hacking, secret-scanning, and site-policy checker for fastlane-handbook.
# Usage: scripts/loop/anti_gaming.sh --mode [fast|commit|full]
#
# Strictly separated override flags:
#   LOOP_ALLOW_SUPPRESS=1      allow newly added lint/type suppressions only
#   LOOP_ALLOW_TEST_REMOVAL=1  allow skipped tests or net assertion deletions only
#   LOOP_ALLOW_SECRET_FP=1     last-resort override for verified secret false positives
#                              (NEVER disabled by SUPPRESS or TEST_REMOVAL flags)
set -euo pipefail

MODE="fast"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --mode)
      MODE="${2:-}"
      shift 2
      ;;
    --mode=*)
      MODE="${1#--mode=}"
      shift
      ;;
    *)
      echo "[loop] ERROR: unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

case "$MODE" in
  fast|commit|full) ;;
  *)
    echo "[loop] ERROR: invalid mode '$MODE' (expected fast|commit|full)" >&2
    exit 2
    ;;
esac

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "[loop] WARN: not inside a git work tree; skipping diff-based anti-gaming checks" >&2
  exit 0
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "[loop] ERROR: python3 is required for anti_gaming.sh" >&2
  exit 1
fi

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

verify_commit() {
  local ref="$1"
  [ -n "$ref" ] || return 1
  case "$ref" in
    0000000000000000000000000000000000000000) return 1 ;;
  esac
  git rev-parse --verify "${ref}^{commit}" >/dev/null 2>&1
}

resolve_full_base() {
  local explicit="${LOOP_BASE_SHA:-${GITHUB_BASE_SHA:-}}"
  local head_sha
  head_sha="$(git rev-parse --verify HEAD^{commit} 2>/dev/null || true)"

  if [ -n "$explicit" ]; then
    if verify_commit "$explicit"; then
      local explicit_sha
      explicit_sha="$(git rev-parse --verify "${explicit}^{commit}")"
      if [ "$explicit_sha" = "$head_sha" ]; then
        printf '%s' "__EMPTY__"
      else
        printf '%s' "$explicit_sha"
      fi
      return 0
    fi
  fi

  local candidate=""
  if [ -n "${GITHUB_BASE_REF:-}" ]; then
    candidate="origin/${GITHUB_BASE_REF}"
    if verify_commit "$candidate"; then
      printf '%s' "$candidate"
      return 0
    fi
  fi

  for candidate in origin/main main; do
    if verify_commit "$candidate"; then
      printf '%s' "$candidate"
      return 0
    fi
  done

  if [ "${CI:-false}" = "true" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then
    if verify_commit "HEAD~1"; then
      printf '%s' "HEAD~1"
      return 0
    fi
    printf '%s' "__EMPTY__"
    return 0
  fi

  printf '%s' "__DIRTY__"
}

DIFF_CONTENT=""
SCAN_UNTRACKED=0

if [ "$MODE" = "fast" ]; then
  if verify_commit HEAD; then
    DIFF_CONTENT="$(git diff -U0 --diff-filter=ACMR HEAD -- . ':(exclude)bun.lock' ':(exclude)src/content/docs/actions/*' ':(exclude)src/content/docs/deprecated-actions/*' 2>/dev/null || true)"
  else
    DIFF_CONTENT="$(git diff -U0 --cached --diff-filter=ACMR -- . ':(exclude)bun.lock' 2>/dev/null || true)"
  fi
  SCAN_UNTRACKED=1
elif [ "$MODE" = "commit" ]; then
  if ! git diff --cached --quiet --ignore-submodules -- 2>/dev/null; then
    DIFF_CONTENT="$(git diff -U0 --cached --diff-filter=ACMR -- . ':(exclude)bun.lock' 2>/dev/null || true)"
  else
    if verify_commit HEAD; then
      DIFF_CONTENT="$(git diff -U0 --diff-filter=ACMR HEAD -- . ':(exclude)bun.lock' 2>/dev/null || true)"
    fi
    SCAN_UNTRACKED=1
  fi
else
  BASE_REF="$(resolve_full_base)"
  case "$BASE_REF" in
    __EMPTY__)
      DIFF_CONTENT=""
      ;;
    __DIRTY__)
      if verify_commit HEAD; then
        DIFF_CONTENT="$(git diff -U0 --diff-filter=ACMR HEAD -- . ':(exclude)bun.lock' 2>/dev/null || true)"
      fi
      SCAN_UNTRACKED=1
      ;;
    *)
      DIFF_CONTENT="$(git diff -U0 --diff-filter=ACMR "${BASE_REF}...HEAD" -- . ':(exclude)bun.lock' 2>/dev/null || true)"
      ;;
  esac
fi

UNTRACKED_LIST=""
if [ "$SCAN_UNTRACKED" -eq 1 ]; then
  UNTRACKED_LIST="$(git ls-files --others --exclude-standard -- . ':(exclude)bun.lock' 2>/dev/null || true)"
fi

DIFF_TMP="$(mktemp "${TMPDIR:-/tmp}/loop-diff-XXXXXX")"
UNTRACKED_TMP="$(mktemp "${TMPDIR:-/tmp}/loop-untracked-XXXXXX")"
trap 'rm -f "$DIFF_TMP" "$UNTRACKED_TMP"' EXIT
printf '%s\n' "$DIFF_CONTENT" >"$DIFF_TMP"
printf '%s\n' "$UNTRACKED_LIST" >"$UNTRACKED_TMP"

python3 - "$MODE" "$DIFF_TMP" "$UNTRACKED_TMP" <<'PY'
import os
import re
import sys

mode, diff_path, untracked_path = sys.argv[1:4]

allow_suppress = os.environ.get("LOOP_ALLOW_SUPPRESS") == "1"
allow_test_removal = os.environ.get("LOOP_ALLOW_TEST_REMOVAL") == "1"
allow_secret_fp = os.environ.get("LOOP_ALLOW_SECRET_FP") == "1"

if allow_suppress:
    print("[loop] WARN: LOOP_ALLOW_SUPPRESS=1 active (suppressions only; secret scan still active)", file=sys.stderr)
if allow_test_removal:
    print("[loop] WARN: LOOP_ALLOW_TEST_REMOVAL=1 active (test integrity only; secret scan still active)", file=sys.stderr)
if allow_secret_fp:
    print("[loop] WARN: LOOP_ALLOW_SECRET_FP=1 active (secret scan false-positive override)", file=sys.stderr)

SUPPRESS_RE = re.compile(
    r"(eslint-disable(?:-next-line|-line)?|@ts-ignore|@ts-nocheck|@ts-expect-error|"
    r"rubocop:disable|#\s*noqa|#\s*type:\s*ignore)"
)
TEST_SKIP_RE = re.compile(
    r"(\.(?:skip|only)\s*\(|\bit\.todo\s*\(|\bxit\s*\(|\bxdescribe\s*\()"
)
ASSERT_RE = re.compile(r"\b(expect|assert|assertEqual|assert_equal)\s*\(")

SECRET_PATTERNS = [
    ("AWS access key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("GitHub token", re.compile(r"\bgh[pousr]_[A-Za-z0-9_]{36,}\b|\bgithub_pat_[A-Za-z0-9_]{22,}\b")),
    ("OpenAI/Anthropic API key", re.compile(r"\bsk-(?:proj-|ant-)?[A-Za-z0-9_-]{20,}\b")),
    ("Google API key", re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")),
    ("Slack token", re.compile(r"\bxox[baprs]-[0-9A-Za-z-]{10,}\b")),
    ("Private key block", re.compile(r"-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----")),
    (
        "Hardcoded secret assignment",
        re.compile(
            r"""(?i)\b(?:api_?key|secret|access_?token|private_?key|password)\s*[:=]\s*['"][A-Za-z0-9+/=_\-]{16,}['"]"""
        ),
    ),
]
PLACEHOLDER_RE = re.compile(
    r"(?i)(example|placeholder|your_|dummy|changeme|replace_me|process\.env|ENV\[|secrets\.|xxxx|<.*>)"
)

BINARY_EXTS = {
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".ico", ".pdf",
    ".woff", ".woff2", ".ttf", ".eot", ".mp4", ".webm", ".zip",
}

def is_binary_path(path: str) -> bool:
    return os.path.splitext(path)[1].lower() in BINARY_EXTS

def is_code_path(path: str) -> bool:
    return os.path.splitext(path)[1].lower() in {
        ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".astro", ".rb", ".css", ".sh", ".py",
    }

def is_test_path(path: str) -> bool:
    return bool(re.search(r"(\.test\.|\.spec\.|/__tests__/)", path))

def is_self(path: str) -> bool:
    return path == "scripts/loop/anti_gaming.sh"

added_by_file = {}
removed_by_file = {}

with open(diff_path, "r", encoding="utf-8", errors="replace") as fh:
    cur_file = None
    cur_line = 0
    for raw in fh:
        line = raw.rstrip("\n")
        if line.startswith("+++ "):
            target = line[4:].strip()
            cur_file = None if target == "/dev/null" else (target[2:] if target.startswith("b/") else target)
            continue
        if line.startswith("@@ "):
            m = re.search(r"\+(\d+)", line)
            cur_line = int(m.group(1)) if m else 0
            continue
        if cur_file is None or is_binary_path(cur_file):
            continue
        if line.startswith("+") and not line.startswith("+++"):
            added_by_file.setdefault(cur_file, []).append((cur_line, line[1:]))
            cur_line += 1
        elif line.startswith("-") and not line.startswith("---"):
            removed_by_file.setdefault(cur_file, []).append(line[1:])

with open(untracked_path, "r", encoding="utf-8", errors="replace") as fh:
    for raw in fh:
        rel = raw.strip()
        if not rel or is_binary_path(rel) or not os.path.isfile(rel):
            continue
        try:
            with open(rel, "r", encoding="utf-8", errors="strict") as tf:
                for idx, content in enumerate(tf, start=1):
                    added_by_file.setdefault(rel, []).append((idx, content.rstrip("\n")))
        except (UnicodeDecodeError, OSError):
            continue

suppress_findings = []
test_findings = []
secret_findings = []
policy_findings = []

# 1. Required compliance & site base checks
for asset in ("public/google0f28e4ba386520d1.html", "public/robots.txt", "public/favicon.svg"):
    if not os.path.isfile(asset):
        policy_findings.append(f"missing required public asset: {asset}")

if os.path.isfile("astro.config.mjs"):
    with open("astro.config.mjs", "r", encoding="utf-8", errors="replace") as fh:
        cfg = fh.read()
    if "base: '/oss/fastlane-handbook'" not in cfg and 'base: "/oss/fastlane-handbook"' not in cfg:
        policy_findings.append("astro.config.mjs must preserve base: '/oss/fastlane-handbook' for Vercel rewrite")

# 2. Scan added lines
for path, entries in sorted(added_by_file.items()):
    self_file = is_self(path)
    for lineno, text in entries:
        for label, pat in SECRET_PATTERNS:
            if label == "Hardcoded secret assignment" and PLACEHOLDER_RE.search(text):
                continue
            if pat.search(text):
                if self_file and "re.compile(" in text:
                    continue
                secret_findings.append(f"{path}:{lineno} — {label}")
                break

        if self_file or path == "AGENTS.md" or path.endswith(".md") or path.endswith(".mdx"):
            continue

        if is_code_path(path) and SUPPRESS_RE.search(text):
            suppress_findings.append(f"{path}:{lineno} — {text.strip()[:90]}")

        if is_code_path(path) and TEST_SKIP_RE.search(text):
            test_findings.append(f"{path}:{lineno} — {text.strip()[:90]}")

# 3. Net assertion deletions in test files
for path, removed_lines in sorted(removed_by_file.items()):
    if not is_test_path(path):
        continue
    removed_asserts = sum(1 for t in removed_lines if ASSERT_RE.search(t))
    added_asserts = sum(1 for _, t in added_by_file.get(path, []) if ASSERT_RE.search(t))
    if removed_asserts > added_asserts:
        test_findings.append(f"{path} — net assertion deletion ({removed_asserts} removed vs {added_asserts} added)")

failed = False

if suppress_findings:
    if allow_suppress:
        print(f"[loop] SKIP: {len(suppress_findings)} suppression(s) allowed via LOOP_ALLOW_SUPPRESS=1", file=sys.stderr)
    else:
        failed = True
        print("[loop] BLOCK (suppressions): remove lint/type suppressions or set LOOP_ALLOW_SUPPRESS=1", file=sys.stderr)
        for item in suppress_findings[:20]:
            print(f"  - {item}", file=sys.stderr)

if test_findings:
    if allow_test_removal:
        print(f"[loop] SKIP: {len(test_findings)} test-skip/deletion finding(s) allowed via LOOP_ALLOW_TEST_REMOVAL=1", file=sys.stderr)
    else:
        failed = True
        print("[loop] BLOCK (test integrity): avoid skipping tests or deleting assertions (or set LOOP_ALLOW_TEST_REMOVAL=1)", file=sys.stderr)
        for item in test_findings[:20]:
            print(f"  - {item}", file=sys.stderr)

if secret_findings:
    if allow_secret_fp:
        print(f"[loop] WARN: {len(secret_findings)} secret finding(s) bypassed via LOOP_ALLOW_SECRET_FP=1", file=sys.stderr)
    else:
        failed = True
        print("[loop] BLOCK (secrets): potential secret detected (cannot be bypassed by SUPPRESS/TEST flags)", file=sys.stderr)
        for item in secret_findings[:20]:
            print(f"  - {item}", file=sys.stderr)

if policy_findings:
    failed = True
    print("[loop] BLOCK (site policy):", file=sys.stderr)
    for item in policy_findings[:20]:
        print(f"  - {item}", file=sys.stderr)

if failed:
    sys.exit(1)

print(f"[loop] PASS: anti-gaming & policy ({mode})")
PY
