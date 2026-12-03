#!/bin/zsh
# The blast-radius engine in shadow mode, for .github/workflows/qa.yml (step "Engine shadow").
# The cases that run are decided by qa/run/ci.sh exactly as before; this only ranks the same change
# with ocean-platform's engine and logs both lists side by side, for the comparison the owner reads
# before any switch to union or rank (scripts/qa-engine.ts).
#
#   qa/run/engine-shadow.sh <base>
#   OCEAN_PLATFORM_PIN     the ocean-platform commit to build the engine from (set in qa.yml)
#   OCEAN_PLATFORM_DEPLOY_KEY  a read-only deploy key for the private ocean-platform repository (the
#                          Actions secret of the same name). With it the fetch goes over SSH; without it,
#                          over HTTPS with whatever git sign-in the runner has (the runner service has none:
#                          `could not read Username`, measured 4 Dec 2026)
#   OCEAN_PLATFORM_REPO    where to fetch it from (default: GitHub)
#   QA_ENGINE_DIR, QA_ENGINE_LOG_DIR   the build cache and the log folder (defaults below)
#
# It never fails the job: every failure prints a warning and exits 0. The engine is built once per
# pinned commit into ~/ambient-qa/engine/ and reused; the log is ~/ambient-qa/engine-shadow/log.jsonl.
set -uo pipefail
cd "$(dirname "$0")/../.."

pin=${OCEAN_PLATFORM_PIN:-}
repo_url=${OCEAN_PLATFORM_REPO:-https://github.com/viveky259259/ocean-platform.git}
if [[ -n ${OCEAN_PLATFORM_DEPLOY_KEY:-} ]]; then
  # The key lives only in a private temporary file, removed when this script exits.
  key_dir=$(mktemp -d) && chmod 700 "$key_dir"
  trap 'rm -rf "$key_dir"' EXIT
  print -r -- "$OCEAN_PLATFORM_DEPLOY_KEY" >"$key_dir/id" && chmod 600 "$key_dir/id"
  export GIT_SSH_COMMAND="ssh -i $key_dir/id -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
  [[ -n ${OCEAN_PLATFORM_REPO:-} ]] || repo_url=git@github.com:viveky259259/ocean-platform.git
fi
[[ -n $pin ]] || { echo "warning: OCEAN_PLATFORM_PIN is not set; no engine shadow"; exit 0; }

# ocean-platform builds with Node 24 (its .nvmrc); this Mac's Homebrew Node is newer.
node24=$HOME/.nvm/versions/node/v24.20.0/bin
[[ -x $node24/node ]] || { echo "warning: Node 24 is not at $node24; no engine shadow"; exit 0; }
export PATH="$node24:/opt/homebrew/bin:$PATH"

cache=${QA_ENGINE_DIR:-$HOME/ambient-qa/engine}
src=$cache/ocean-platform-$pin
cli=$src/packages/repository-analysis/scripts/blast-radius.mjs
zmodload zsh/datetime
seconds() { printf '%.1f' $(( EPOCHREALTIME - $1 )); }

if [[ ! -f $src/.built ]]; then
  started=$EPOCHREALTIME
  rm -rf "$src.partial" && mkdir -p "$src.partial"
  if ! { git -C "$src.partial" init -q &&
    git -C "$src.partial" fetch -q --depth 1 "$repo_url" "$pin" &&
    git -C "$src.partial" checkout -q FETCH_HEAD; }; then
    echo "warning: could not fetch ocean-platform $pin from $repo_url; no engine shadow"
    rm -rf "$src.partial"
    exit 0
  fi
  if ! (cd "$src.partial" &&
    corepack pnpm install --frozen-lockfile --ignore-scripts --filter "@ocean/repository-analysis..." >/dev/null &&
    corepack pnpm --filter "@ocean/repository-analysis..." build >/dev/null); then
    echo "warning: the engine at $pin did not build; no engine shadow"
    rm -rf "$src.partial"
    exit 0
  fi
  rm -rf "$src" && mv "$src.partial" "$src" && touch "$src/.built"
  echo "engine: built ocean-platform ${pin:0:10} in $(seconds $started) s"
fi

base=${1:-}
if [[ -z $base || $base == 0000000000000000000000000000000000000000 ]] || ! git rev-parse -q --verify "$base^{commit}" >/dev/null; then
  base=$(git rev-parse HEAD~1)
fi

log_dir=${QA_ENGINE_LOG_DIR:-$HOME/ambient-qa/engine-shadow}
mkdir -p "$log_dir"
started=$EPOCHREALTIME
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
if node scripts/qa-cases.ts select --base "$base" --engine shadow --engine-cli "$cli" \
  --engine-log "$log_dir/log.jsonl" --format markdown >>"$summary"; then
  echo "engine: shadow ranking took $(seconds $started) s in all"
else
  echo "warning: the engine shadow did not finish"
fi
exit 0
