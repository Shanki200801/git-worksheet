# Git Worksheet Hooks

Global Git hooks that generate AI summaries for pushes and commits, saved as JSON worksheets.

## Folder layout
- `scripts/worksheet_on_push.sh`
- `scripts/worksheet_on_commit.sh`
- `hooks/pre-push`
- `hooks/post-commit`

## Output location
Worksheets are written to:
- `~/Documents/Worksheets/{repo-name}/{YYYY-MM-DD}/{HHMMSS}.json` (push)
- `~/Documents/Worksheets/{repo-name}/{YYYY-MM-DD}/{HHMMSS}-commit.json` (commit)

## Requirements
- `git`
- `python3`
- One AI CLI: `gemini` (default), or `claude`, or `codex`

## Install (global)
This installs hooks for all repos on this machine.

1) Create the global hooks directory:
```sh
mkdir -p ~/.config/git/hooks/scripts
```

2) Copy scripts and hook shims:
```sh
cp scripts/worksheet_on_push.sh ~/.config/git/hooks/scripts/worksheet_on_push.sh
cp scripts/worksheet_on_commit.sh ~/.config/git/hooks/scripts/worksheet_on_commit.sh

cp hooks/pre-push ~/.config/git/hooks/pre-push
cp hooks/post-commit ~/.config/git/hooks/post-commit

chmod +x ~/.config/git/hooks/scripts/worksheet_on_push.sh
chmod +x ~/.config/git/hooks/scripts/worksheet_on_commit.sh
chmod +x ~/.config/git/hooks/pre-push
chmod +x ~/.config/git/hooks/post-commit
```

3) Tell git to use the global hooks path:
```sh
git config --global core.hooksPath ~/.config/git/hooks
```

## AI provider configuration
Default provider is Gemini. Override per command:
```sh
AI_PROVIDER=gemini AI_BIN=gemini git push
AI_PROVIDER=gemini AI_BIN=gemini git commit -m "..."
```

Examples for other CLIs:
```sh
AI_PROVIDER=claude AI_BIN=claude git push
AI_PROVIDER=codex AI_BIN=codex git commit -m "..."
```

If your CLI needs flags (model, format, etc.), edit the script and add them to the `AI_BIN` invocation.

## JSON schema
Both scripts ask the AI to return strict JSON with these keys:
- `repoName`
- `branchName`
- `date`
- `time`
- `sameBranchAsPrevious`
- `previousBranchName`
- `sameFeatureAsPrevious`
- `featureSummary`
- `description`
- `relevant`
- `refs`
- `stats`

## Notes
- The scripts load the most recent worksheet for the repo and ask the AI to decide if the new work is on the same branch/feature.
- If the AI output is missing or invalid JSON, a fallback JSON file is written instead.
- Large diffs are trimmed before sending to the AI.
