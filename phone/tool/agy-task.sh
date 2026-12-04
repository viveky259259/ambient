#!/usr/bin/env bash
# Hands one task to an Antigravity agent, headless, inside a graft session.
#
#   phone/tool/agy-task.sh TASK.md [FEEDBACK_FILE]
#
# Run it from the session's root. agy runs in its default mode: it edits files, its safety monitor approves ordinary
# commands, and dart, flutter, falcon and the gate are pre-approved. A command the monitor refuses ends the turn
# (headless agy can't ask), and the gate catches whatever is left unfinished. FEEDBACK_FILE, when given, holds the last gate's
# failures and falcon review findings, and the agent continues its previous conversation to fix them.
# Prints agy's JSON result and saves it to phone/.loop/agy-<task>.json.
set -euo pipefail

# Bash reads a script as it runs, so editing this file mid-run breaks every agent using it. Run a frozen copy.
if [[ -z "${AGY_TASK_FROZEN:-}" ]]; then
  frozen="$(mktemp -t agy-task)"
  cp "$0" "$frozen"
  AGY_TASK_FROZEN=1 exec bash "$frozen" "$@"
fi

TASK="$1"
FEEDBACK="${2:-}"
MODEL="${AGY_MODEL:-gemini-4-neon-high}"
NAME="$(basename "$TASK" .md)"
OUT="phone/.loop"
mkdir -p "$OUT"

ALLOW='{"permissions":{"allow":["command(dart)","command(flutter)","command(falcon)","command(phone/tool/gate.sh)"]}}'

read -r -d '' RULES <<'EOF' || true
You are building part of Ambient Review, a Flutter phone and web app (phone/app), its Dart relay (phone/relay) and
Ambient's macOS side. Ground rules:
- Read phone/PROTOCOL.md and phone/DESIGN.md first. They are the contract and the design; don't change them.
- Change only the files the task names, plus new files it asks for. Never touch files outside phone/ unless the task says so.
- Keep code formatted (dart format), analyzer-clean, and covered by tests in the package's test/ folder.
- When you think you're done, run: phone/tool/gate.sh <app|relay> and fix what it reports. dart, flutter, falcon
  and the gate are pre-approved; keep other commands to ordinary read-only ones (ls, cat, grep).
- Never run git commands that change history, and never delete anything outside the session.
- End with a short list of what you changed and anything you couldn't finish.
EOF

if [[ -n "$FEEDBACK" ]]; then
  CONV="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["conversation_id"])' "$OUT/agy-$NAME.json")"
  PROMPT="The gate failed or falcon review found problems. Fix them, then run the gate again.

$(cat "$FEEDBACK")"
  agy --model "$MODEL" --settings "$ALLOW" --print-timeout 1500s --output-format json \
    --conversation "$CONV" -p "$PROMPT" | tee "$OUT/agy-$NAME.json"
else
  PROMPT="$RULES

# Task

$(cat "$TASK")"
  agy --model "$MODEL" --settings "$ALLOW" --print-timeout 1500s --output-format json \
    -p "$PROMPT" | tee "$OUT/agy-$NAME.json"
fi
