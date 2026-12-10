#!/usr/bin/env bash
# PreToolUse (Bash): two jobs.
#  1. Keep the operator layer out of the product's history: block force-adding excluded
#     operator files and block a commit while any of them is staged.
#  2. Approval gate: a command matching a pattern in products/<p>/needs-approval is held.
#     The hook files an approval item in the queue and tells the agent to move on.
#     Once a human approves that exact command, the next identical run is allowed once.
# Usage: guard.sh <product>. Exit 2 blocks the call; stderr goes to Claude.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=layer/hooks/lib.sh
. "$HERE/lib.sh"
p=${1:-}
valid_name "$p" || exit 0
input=$(cat 2>/dev/null || true)
tool=$(printf '%s' "$input" | json_get tool_name)
dir=$(product_dir "$p")
repo=$(product_repo "$p")

block() { printf '%s\n' "$*" >&2; exit 2; }

# --- 0. agents never answer the queue or change what needs approval ---------------
case $tool in
  Edit|Write|MultiEdit|NotebookEdit)
    fp=$(printf '%s' "$input" | json_get tool_input.file_path)
    [ -z "$fp" ] && fp=$(printf '%s' "$input" | json_get tool_input.notebook_path)
    case $fp in
      "$OP_HOME"/products/*/queue/*|"$OP_HOME"/products/*/needs-approval|"$OP_HOME"/layer/*|"$OP_HOME"/bin/*)
        block "Blocked: agents can't edit the operator layer's queue, approval list, hooks or CLI. Only a human answers queue items." ;;
    esac
    exit 0 ;;
  Bash) ;;
  *) exit 0 ;;
esac
cmd=$(printf '%s' "$input" | json_get tool_input.command)
[ -n "$cmd" ] || exit 0
if printf '%s' "$cmd" | grep -Eq "(^|[/[:space:];&|])op[\"']?[[:space:]]+answer([[:space:]]|$)"; then
  block "Blocked: only a human answers queue items. Tell the user the item id and carry on with other work."
fi
if printf '%s' "$cmd" | grep -Eq 'needs-approval|/queue/Q[0-9]|layer/hooks/|_operator_layer|settings\.local\.json' &&
   printf '%s' "$cmd" | grep -Eq '(>|sed[[:space:]]+-i|perl[[:space:]]+-[a-z]*i|[[:space:]](mv|cp|rm|tee|truncate|ln|chmod)[[:space:]]|^(mv|cp|rm|tee|truncate|ln|chmod)[[:space:]])'; then
  block "Blocked: that command would change the operator layer's queue, approval list, hooks or settings. Agents can read them but not change them."
fi

# --- 1. operator files never enter the product's git history --------------------
links="$dir/links"
if [ -f "$links" ] && printf '%s' "$cmd" | grep -Eq '(^|[;&|[:space:]])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+add([[:space:]]|$)'; then
  if printf '%s' "$cmd" | grep -Eq '[[:space:]](-f|--force|-[a-zA-Z]*f[a-zA-Z]*)([[:space:]]|$)'; then
    set -f
    # shellcheck disable=SC2086
    set -- $cmd
    set +f
    for t in "$@"; do
      t=${t%/}; t=${t#./}
      while IFS= read -r l; do
        [ -n "$l" ] || continue
        case $t in
          "$l"|.|-A|--all|:/) hit=1 ;;
          *) case $l in "$t"/*) hit=1 ;; *) hit=0 ;; esac ;;
        esac
        if [ "$hit" = 1 ]; then
          block "Blocked: force-adding '$t' would pull in '$l', which belongs to the operator layer and is excluded from this repo on purpose. Add the files you mean by name, without -f."
        fi
      done <"$links"
    done
  fi
fi
if [ -f "$links" ] && [ -n "$repo" ] && printf '%s' "$cmd" | grep -Eq '(^|[;&|[:space:]])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit([[:space:]]|$)'; then
  staged=$(git -C "$repo" diff --cached --name-only 2>/dev/null || true)
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    if printf '%s\n' "$staged" | grep -Fxq -- "$l" || printf '%s\n' "$staged" | grep -q "^$l/"; then
      block "Blocked: '$l' is staged, and it belongs to the operator layer. Unstage it with: git restore --staged '$l'"
    fi
  done <"$links"
fi

# --- 2. approval gate ------------------------------------------------------------
# A command line can chain several commands (a && b; c | d). Approval covers one
# command at a time, so find the part that matches and key the queue item on it.
pats="$dir/needs-approval"
[ -f "$pats" ] || exit 0
parts=$(printf '%s\n' "$cmd" | awk '{ gsub(/&&|\|\||;|\|/, "\n"); print }' |
  sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' || true)
nparts=$(printf '%s\n' "$parts" | grep -c . || true)
matched="" gated=""
while IFS= read -r part; do
  [ -n "$part" ] || continue
  while IFS= read -r pat; do
    case $pat in ''|'#'*) continue ;; esac
    if printf '%s' "$part" | grep -Eq -- "$pat"; then matched=$pat; gated=$part; break; fi
  done <"$pats"
  [ -n "$matched" ] && break
done <<EOF_PARTS
$parts
EOF_PARTS
[ -n "$matched" ] || exit 0
# Output redirects (2>&1, >/dev/null, > log) don't change what a command does, so
# drop them before storing or comparing: 'git push 2>&1' and 'git push' are one approval.
gated=$(printf '%s' "$gated" | sed -E -e ':a' -e 's/[[:space:]]+[0-9]*(>>?|<)[[:space:]]*(&[0-9]+|[^[:space:]]+)[[:space:]]*$//' -e 'ta' -e 's/[[:space:]]+/ /g')

alone="Run it as a command on its own: $gated"
qd=$(queue_dir "$p")
for f in "$qd"/Q[0-9][0-9][0-9][0-9].md; do
  [ -e "$f" ] || continue
  [ "$(q_field "$f" kind)" = approval ] || continue
  [ "$(q_field "$f" command)" = "$gated" ] || continue
  case $(q_field "$f" status) in
    approved)
      if [ "$nparts" -gt 1 ]; then
        block "Approved as $(q_field "$f" id), but only as a separate command, not inside a chain. Do the other steps first, then: $alone"
      fi
      q_set "$f" status used
      q_set "$f" used "$(now)"
      ledger_add "$p" "ran approved command ($(q_field "$f" id)): $gated"
      exit 0 ;;
    open) block "Held: '$gated' is waiting for approval as $(q_field "$f" id). Work on something else; the next session start shows the answer." ;;
    rejected) block "Rejected by a human ($(q_field "$f" id)): don't run '$gated'. Read the answer in the queue item and take another approach." ;;
  esac
done
id=$(queue_add "$p" approval "An agent wants to run a command that matches '$matched'. Approve or reject it." "$gated")
ledger_add "$p" "held command for approval ($id): $gated"
extra=""
[ "$nparts" -gt 1 ] && extra=" Nothing in this command line ran. Run the other steps without it; once approved, $(printf '%s' "$alone" | sed 's/^R/r/')."
block "Held for human approval as $id: '$gated' matches '$matched' in the operator layer's needs-approval list. Don't retry it or find a way around it. Carry on with other work; the decision will appear at the next session start.$extra"
