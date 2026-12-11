#!/bin/sh
set -e

# Global pre-push worksheet generator using AI CLI.
# Runs in any repo with git.

# Configure provider via env var: AI_PROVIDER=gemini|claude|codex
AI_PROVIDER="${AI_PROVIDER:-gemini}"

# Default binaries (override with AI_BIN if needed)
# Gemini example:
#   AI_PROVIDER=gemini AI_BIN=gemini git push
AI_BIN="${AI_BIN:-gemini}"

# Claude example (uncomment and adjust if you prefer Claude CLI):
# AI_PROVIDER=claude
# AI_BIN="claude"

# Codex example (uncomment and adjust if you prefer Codex CLI):
# AI_PROVIDER=codex
# AI_BIN="codex"

ROOT=$(git rev-parse --show-toplevel 2>/dev/null || true)
if [ -z "$ROOT" ]; then
  exit 0
fi

REPO_NAME=$(basename "$ROOT")
export REPO_NAME
BRANCH_NAME=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "HEAD")
DATE_STR=$(date +%Y-%m-%d)
TIME_STR=$(date +%H%M%S)
OUT_DIR="$HOME/Documents/Worksheets/$REPO_NAME/$DATE_STR"
OUT_FILE="$OUT_DIR/$TIME_STR.json"

mkdir -p "$OUT_DIR"

# Read stdin lines from pre-push (local_ref local_sha remote_ref remote_sha)
INPUT=$(cat || true)
if [ -z "$INPUT" ]; then
  if [ "${WORKSHEET_DEBUG:-0}" = "1" ]; then
    DEBUG_DIR="$HOME/Documents/Worksheets/_debug"
    mkdir -p "$DEBUG_DIR"
    printf "%s\n" "$(date +%Y-%m-%dT%H:%M:%S) empty pre-push stdin" >> "$DEBUG_DIR/push.log"
  fi
  exit 0
fi

# Determine default remote branch if needed
DEFAULT_REMOTE_REF=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)
if [ -n "$DEFAULT_REMOTE_REF" ]; then
  DEFAULT_REMOTE_REF=${DEFAULT_REMOTE_REF#origin/}
fi

# Collect ranges, logs, stats, and diff
RANGES=""
LOGS=""
STATS=""
DIFFS=""
REFS=""

printf "%s\n" "$INPUT" | while IFS=' ' read -r local_ref local_sha remote_ref remote_sha; do
  if [ -z "$local_ref" ]; then
    continue
  fi

  REFS="$REFS\n$local_ref $local_sha $remote_ref $remote_sha"

  ZERO_SHA="0000000000000000000000000000000000000000"
  RANGE=""
  if [ "$remote_sha" = "$ZERO_SHA" ]; then
    if [ -n "$DEFAULT_REMOTE_REF" ] && git show-ref --verify --quiet "refs/remotes/origin/$DEFAULT_REMOTE_REF"; then
      BASE=$(git merge-base "$local_sha" "origin/$DEFAULT_REMOTE_REF" 2>/dev/null || true)
      if [ -n "$BASE" ]; then
        RANGE="$BASE..$local_sha"
      else
        RANGE="$local_sha"
      fi
    else
      RANGE="$local_sha"
    fi
  else
    RANGE="$remote_sha..$local_sha"
  fi

  RANGES="$RANGES\n$RANGE"

  LOGS="$LOGS\n### $local_ref ($RANGE)\n$(git log --oneline "$RANGE" 2>/dev/null || true)"
  STATS="$STATS\n### $local_ref ($RANGE)\n$(git diff --stat "$RANGE" 2>/dev/null || true)"
  DIFFS="$DIFFS\n### $local_ref ($RANGE)\n$(git diff "$RANGE" 2>/dev/null || true)"

done

# Find most recent worksheet for this repo (any branch)
PREV_FILE=$(python3 - <<'PY'
import os
import glob

repo = os.environ.get('REPO_NAME')
root = os.path.expanduser(os.path.join('~/Documents/Worksheets'))
if not repo:
    print("")
    raise SystemExit

repo_dir = os.path.join(root, repo)
if not os.path.isdir(repo_dir):
    print("")
    raise SystemExit

files = glob.glob(os.path.join(repo_dir, '**', '*.json'), recursive=True)
if not files:
    print("")
    raise SystemExit

files.sort(key=lambda p: os.path.getmtime(p), reverse=True)
print(files[0])
PY
)

PREV_JSON=""
if [ -n "$PREV_FILE" ] && [ -f "$PREV_FILE" ]; then
  PREV_JSON=$(cat "$PREV_FILE" 2>/dev/null || true)
fi

# Trim diff to avoid huge prompts
TRIMMED_DIFF=$(printf "%s" "$DIFFS" | python3 -c "$(cat <<'PY'
import sys
text = sys.stdin.read()
max_len = 20000
if len(text) <= max_len:
    print(text)
else:
    head = text[:14000]
    tail = text[-4000:]
    print(head + "\n...\n[diff truncated]\n...\n" + tail)
PY
)"
)

PROMPT_FILE=$(mktemp)
cat <<EOF > "$PROMPT_FILE"
You are analyzing a git push. Produce STRICT JSON only (no markdown, no prose) with the following keys:
- repoName (string)
- branchName (string)
- date (YYYY-MM-DD)
- time (HH:MM:SS 24h)
- sameBranchAsPrevious (boolean)
- previousBranchName (string or empty)
- sameFeatureAsPrevious (boolean)
- featureSummary (string)
- description (string summary of what changed)
- relevant (array of short strings)
- refs (array of objects: {local_ref, local_sha, remote_ref, remote_sha, range})
- stats (string)

Use previous worksheet (if provided) to assess sameBranchAsPrevious and sameFeatureAsPrevious.
Be conservative for sameFeatureAsPrevious unless there is clear continuity.

Context:
Repo: $REPO_NAME
Branch: $BRANCH_NAME
Date: $DATE_STR
Time: $(date +%H:%M:%S)
Refs:$REFS
Ranges:$RANGES

Previous worksheet JSON (may be empty):
$PREV_JSON

Git log:
$LOGS

Git diff stats:
$STATS

Git diff (trimmed):
$TRIMMED_DIFF
EOF

# Build refs JSON for fallback
REFS_JSON=$(printf "%s" "$REFS" | python3 -c "$(cat <<'PY'
import sys
import json
refs = []
for line in sys.stdin.read().strip().splitlines():
    parts = line.strip().split()
    if len(parts) != 4:
        continue
    local_ref, local_sha, remote_ref, remote_sha = parts
    refs.append({
        "local_ref": local_ref,
        "local_sha": local_sha,
        "remote_ref": remote_ref,
        "remote_sha": remote_sha,
        "range": ""
    })
print(json.dumps(refs))
PY
)"
)

# Call AI provider
AI_OUTPUT=""
if command -v "$AI_BIN" >/dev/null 2>&1; then
  # For most CLIs, piping the prompt to stdin is enough.
  # If your CLI requires flags, add them here.
  AI_OUTPUT=$($AI_BIN < "$PROMPT_FILE" 2>/dev/null || true)
fi

rm -f "$PROMPT_FILE"

# If AI output looks like JSON, store it. Otherwise, write fallback JSON.
if printf "%s" "$AI_OUTPUT" | python3 -c "$(cat <<'PY'
import json, sys
try:
    json.loads(sys.stdin.read())
except Exception:
    sys.exit(1)
sys.exit(0)
PY
)"
then
  printf "%s" "$AI_OUTPUT" > "$OUT_FILE"
else
  if [ "${WORKSHEET_DEBUG:-0}" = "1" ]; then
    DEBUG_DIR="$HOME/Documents/Worksheets/_debug"
    mkdir -p "$DEBUG_DIR"
    {
      printf "---- %s ----\n" "$(date +%Y-%m-%dT%H:%M:%S)"
      printf "AI_BIN=%s\n" "$AI_BIN"
      printf "AI_OUTPUT:\n%s\n" "$AI_OUTPUT"
      printf "INPUT:\n%s\n" "$INPUT"
      printf "REFS:\n%s\n" "$REFS"
      printf "RANGES:\n%s\n" "$RANGES"
    } >> "$DEBUG_DIR/push.log"
  fi
  python3 - <<PY
import json

fallback = {
  "repoName": "$REPO_NAME",
  "branchName": "$BRANCH_NAME",
  "date": "$DATE_STR",
  "time": "$(date +%H:%M:%S)",
  "sameBranchAsPrevious": False,
  "previousBranchName": "",
  "sameFeatureAsPrevious": False,
  "featureSummary": "",
  "description": "AI output missing or invalid JSON; stored fallback summary.",
  "relevant": ["Worksheet generated without AI"],
  "refs": json.loads('''$REFS_JSON'''),
  "stats": """$STATS""".strip()
}

with open("$OUT_FILE", "w") as f:
  json.dump(fallback, f, indent=2)
PY
fi

exit 0
