#!/usr/bin/env bash
# SessionStart: give the agent the product's recent progress and any decisions waiting on a human.
# Usage (from settings.local.json): session-start.sh <product>
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=layer/hooks/lib.sh
. "$HERE/lib.sh"
p=${1:-}
valid_name "$p" || exit 0
cat >/dev/null 2>&1 || true
dir=$(product_dir "$p")
[ -d "$dir" ] || exit 0

echo "Operator layer for '$p'. Its files live outside this repo; never add them to a commit."
if [ -f "$dir/ledger.md" ]; then
  echo
  echo "Recent progress (from the operator ledger):"
  grep '^- ' "$dir/ledger.md" | tail -n 8
fi
open=""
for f in "$dir"/queue/Q[0-9][0-9][0-9][0-9].md; do
  [ -e "$f" ] || continue
  st=$(q_field "$f" status)
  case $st in
    open) open="$open
- $(q_field "$f" id) (waiting on a human): $(sed -n '/^$/,/^## Answer/p' "$f" | sed -e '/^$/d' -e '/^## Answer/d' | head -n 1)" ;;
    approved|rejected|answered)
      if [ -z "$(q_field "$f" seen)" ]; then
        open="$open
- $(q_field "$f" id) is $st: $(sed -n '/^## Answer/,$p' "$f" | sed -e '1d' -e '/^$/d' | head -n 3 | tr '\n' ' ')"
        q_set "$f" seen "$(now)"
      fi ;;
  esac
done
if [ -n "$open" ]; then
  echo
  echo "Decision queue:$open"
fi
echo
echo "If you need a human decision, use the op-ask skill and carry on with other work; don't wait."
exit 0
