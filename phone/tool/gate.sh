#!/usr/bin/env bash
# The loop's gate: every check a change must pass before it lands.
#
#   phone/tool/gate.sh app|relay|swift|all [BASE_REF]
#
# BASE_REF (default: the merge base with feat/phone-review, else HEAD~1) is what `falcon review` compares against.
# Prints one line per step and writes phone/.loop/gate-<target>.json. Exits non-zero on the first failing step.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TARGET="${1:-all}"
BASE="${2:-$(git -C "$ROOT" merge-base HEAD feat/phone-review 2>/dev/null || echo HEAD~1)}"
MIN_SCORE="${FALCON_MIN_SCORE:-80}"
OUT="$ROOT/phone/.loop"
mkdir -p "$OUT"

# Swift needs Xcode's toolchain for its macro plugins.
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

steps=()
fail() {
  steps+=("{\"step\":\"$1\",\"ok\":false}")
  printf '✗ %s\n' "$1"
  printf '{"target":"%s","base":"%s","ok":false,"steps":[%s]}\n' "$TARGET" "$BASE" "$(IFS=,; echo "${steps[*]}")" \
    >"$OUT/gate-$TARGET.json"
  exit 1
}
pass() {
  steps+=("{\"step\":\"$1\",\"ok\":true}")
  printf '✓ %s\n' "$1"
}
run() { # run NAME COMMAND...
  local name="$1"; shift
  local log="$OUT/$(echo "$name" | tr ' /' '__').log"
  if "$@" >"$log" 2>&1; then pass "$name"; else tail -n 60 "$log"; fail "$name"; fi
}

dart_package() { # dart_package DIR PRESET TEST_CMD...
  local dir="$1" preset="$2"; shift 2
  cd "$ROOT/$dir" || fail "cd $dir"
  run "$dir: pub get" "$@" pub get
  run "$dir: format" dart format --output=none --set-exit-if-changed lib test $( [[ -d bin ]] && echo bin )
  run "$dir: analyze" dart analyze --fatal-warnings
  run "$dir: falcon check" falcon check . --preset "$preset" --semantic --fail-on error
  # Warnings and review findings are advice for the next agy round, not a gate: falcon 0.6 measures top-level
  # functions (main() included) to the end of the file, and prefer-trailing-comma contradicts dart format.
  falcon check . --preset "$preset" --semantic --fail-on error --format json >"$OUT/warnings-$(basename "$dir").json" 2>/dev/null || true
  falcon review . --diff "$BASE" --strictness thorough --format json >"$OUT/review-$(basename "$dir").json" 2>/dev/null || true
  local score
  score="$(falcon score . --json 2>/dev/null | python3 -c 'import json,sys; print(int(json.load(sys.stdin).get("overall",0)))' 2>/dev/null || echo 0)"
  if (( score >= MIN_SCORE )); then pass "$dir: falcon score $score ≥ $MIN_SCORE"; else fail "$dir: falcon score $score < $MIN_SCORE"; fi
}

case "$TARGET" in
  app|relay|swift|all) ;;
  *) echo "usage: gate.sh app|relay|swift|all [BASE_REF]" >&2; exit 2 ;;
esac
# macOS ships bash 3.2, so no `;;&`: one `if` per target.
if [[ "$TARGET" == app || "$TARGET" == all ]]; then
  dart_package phone/app flutter flutter
  run "phone/app: test" flutter test
  run "phone/app: build web" flutter build web --release --no-tree-shake-icons
fi
if [[ "$TARGET" == relay || "$TARGET" == all ]]; then
  dart_package phone/relay recommended dart
  run "phone/relay: test" dart test
fi
if [[ "$TARGET" == swift || "$TARGET" == all ]]; then
  cd "$ROOT" || fail "cd root"
  run "swift: build" swift build
  run "swift: phone tests" swift test --filter 'Phone'
fi

printf '{"target":"%s","base":"%s","ok":true,"steps":[%s]}\n' "$TARGET" "$BASE" "$(IFS=,; echo "${steps[*]}")" \
  >"$OUT/gate-$TARGET.json"
echo "gate $TARGET: all green"
