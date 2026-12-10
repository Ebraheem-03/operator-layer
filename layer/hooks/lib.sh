# shellcheck shell=bash
# Shared by the op CLI and the hooks. bash 3.2 (macOS) and bash 5.

OP_HOME=${OP_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)}

op_die() { printf 'op: %s\n' "$*" >&2; exit 1; }

# json_get <dotted.path> : reads JSON on stdin, prints the string value (empty if missing).
json_get() {
  if [ "${OP_JSON_TOOL:-}" != python ] && command -v jq >/dev/null 2>&1; then
    jq -r --arg p "$1" 'getpath($p | split(".")) // empty | if type == "string" then . else tojson end' 2>/dev/null
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c '
import json, sys
try:
    v = json.load(sys.stdin)
    for k in sys.argv[1].split("."):
        v = v.get(k) if isinstance(v, dict) else None
    if v is None: sys.exit(0)
    print(v if isinstance(v, str) else json.dumps(v))
except Exception:
    pass
' "$1"
  else
    return 3
  fi
}

have_json_tool() { command -v jq >/dev/null 2>&1 || command -v python3 >/dev/null 2>&1; }

product_dir() { printf '%s/products/%s' "$OP_HOME" "$1"; }

valid_name() {
  case $1 in ''|*[!a-z0-9-]*|-*) return 1 ;; esac
  return 0
}

# Path of the product repo this product is attached to.
product_repo() {
  local f; f="$(product_dir "$1")/repo"
  [ -f "$f" ] && cat "$f"
}

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# Queue items: products/<p>/queue/Q0001.md with a small header block.
#   id: Q0001
#   status: open | approved | rejected | answered | used
#   kind: approval | question
#   created: <utc>
#   command: <exact command, approvals only>
#   issue: <GitHub issue number, once synced>
# then the question, then "## Answer".
queue_dir() { printf '%s/queue' "$(product_dir "$1")"; }

next_queue_id() {
  local d max=0 f n
  d=$(queue_dir "$1")
  for f in "$d"/Q[0-9][0-9][0-9][0-9].md; do
    [ -e "$f" ] || continue
    n=$(basename "$f" .md | cut -c2- | sed 's/^0*//'); [ -z "$n" ] && n=0
    [ "$n" -gt "$max" ] && max=$n
  done
  printf 'Q%04d' $((max + 1))
}

q_field() { # q_field <file> <field>
  sed -n "s/^$2: //p" "$1" | head -n 1
}

q_set() { # q_set <file> <field> <value>
  local tmp; tmp=$(mktemp)
  if grep -q "^$2: " "$1"; then
    awk -v k="$2" -v v="$3" 'BEGIN{done=0} !done && index($0, k": ")==1 {print k": "v; done=1; next} {print}' "$1" >"$tmp"
  else
    awk -v k="$2" -v v="$3" 'NR==1{print; next} NR==2 && !done {print k": "v; done=1} {print}' "$1" >"$tmp"
  fi
  cat "$tmp" >"$1"; rm -f "$tmp"
}

# queue_add <product> <kind> <question> [command]  -> prints the new id
queue_add() {
  local p=$1 kind=$2 question=$3 cmd=${4:-} d id f
  d=$(queue_dir "$p"); mkdir -p "$d"
  id=$(next_queue_id "$p"); f="$d/$id.md"
  {
    printf 'id: %s\nstatus: open\nkind: %s\ncreated: %s\n' "$id" "$kind" "$(now)"
    [ -n "$cmd" ] && printf 'command: %s\n' "$cmd"
    printf '\n%s\n\n## Answer\n\n' "$question"
  } >"$f"
  printf '%s\n' "$id"
}

ledger_add() { # ledger_add <product> <line>
  local f; f="$(product_dir "$1")/ledger.md"
  [ -f "$f" ] || printf '# Progress ledger: %s\n\nNewest last.\n\n' "$1" >"$f"
  printf -- '- %s %s\n' "$(now)" "$2" >>"$f"
}
