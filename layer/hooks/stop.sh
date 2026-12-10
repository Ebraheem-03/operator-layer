#!/usr/bin/env bash
# Stop: append one line to the product's progress ledger (branch, commit, files changed).
# Usage: stop.sh <product>
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=layer/hooks/lib.sh
. "$HERE/lib.sh"
p=${1:-}
valid_name "$p" || exit 0
input=$(cat 2>/dev/null || true)
[ "$(printf '%s' "$input" | json_get stop_hook_active)" = "true" ] && exit 0
repo=$(product_repo "$p"); [ -n "$repo" ] && [ -d "$repo" ] || exit 0
branch=$(git -C "$repo" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "?")
commit=$(git -C "$repo" rev-parse --short HEAD 2>/dev/null || echo "none")
changed=$(git -C "$repo" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
ledger_add "$p" "session turn ended on $branch at $commit, $changed uncommitted file(s)"
exit 0
