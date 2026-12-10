#!/usr/bin/env bash
# Tests for the op CLI and the operator-layer hooks. Run: bash tests/run.sh
# shellcheck disable=SC2016,SC2034  # check bodies are eval-ed later, so their variables look unused
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
PASS=0 FAIL=0 CURRENT=""
ok()  { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL [%s] %s\n' "$CURRENT" "$*"; }
check() { if eval "$1"; then ok; else bad "$2"; fi; }

setup() { # fresh operator repo copy + product repo
  CURRENT=$1
  T=$(mktemp -d)
  O="$T/ops"; P="$T/My App"
  mkdir -p "$O" "$P"
  O=$(cd "$O" && pwd -P); P=$(cd "$P" && pwd -P); T=$(cd "$T" && pwd -P)  # macOS: /var is a link to /private/var
  cp -R "$SRC/bin" "$SRC/layer" "$O/"; mkdir -p "$O/products"
  ( cd "$P" && git init -q -b main && git config user.email t@t && git config user.name t && echo hi > README.md && git add -A && git commit -q -m init )
  export FAKE_GH="$T/gh"; mkdir -p "$FAKE_GH"
}
op() { ( cd "$T" && "$BASH" "$O/bin/op" "$@" ); }
attach() { op attach "$P" app >/dev/null 2>&1; }
hook() { # hook <name> <json>  -> sets HOUT, HERR, HRC
  local errf; errf=$(mktemp)
  HOUT=$(printf '%s' "$2" | "$BASH" "$O/layer/hooks/$1.sh" app 2>"$errf"); HRC=$?
  HERR=$(cat "$errf"); rm -f "$errf"
}
bashcall() { hook guard "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/^/"/; s/$/"/')}}"; }
q() { cat "$O/products/app/queue/$1.md"; }
qf() { sed -n "s/^$2: //p" "$O/products/app/queue/$1.md" | head -n 1; }

for JSON in jq python; do
export OP_JSON_TOOL=$JSON
if [ "$JSON" = jq ] && ! command -v jq >/dev/null 2>&1; then echo "(jq not installed; skipping jq pass)"; continue; fi
S="[$JSON] "

# --- attach / detach -----------------------------------------------------------
setup "${S}attach links the layer and leaves the product clean"
out=$(op attach "$P" app 2>&1); rc=$?
check '[ $rc -eq 0 ]' "attach failed: $out"
check '[ -L "$P/.claude/agents/op-triage.md" ] && [ -L "$P/.claude/skills/op-ask" ]' "links missing"
check '[ -f "$P/.claude/settings.local.json" ] && grep -q "guard.sh" "$P/.claude/settings.local.json" && grep -q "\"OP_PRODUCT\": \"app\"" "$P/.claude/settings.local.json"' "settings not written"
check '[ -z "$(cd "$P" && git status --porcelain)" ]' "product shows changes: $(cd "$P" && git status --porcelain | tr '\n' ' ')"
check 'grep -q "operator-layer" "$P/.git/info/exclude" && grep -qx ".claude/settings.local.json" "$P/.git/info/exclude"' "exclude block missing"
check '[ "$(cat "$O/products/app/repo")" = "$P" ] && [ -f "$O/products/app/needs-approval" ] && grep -q attached "$O/products/app/ledger.md"' "product state missing"
if command -v jq >/dev/null 2>&1; then check 'jq -e .hooks.PreToolUse "$P/.claude/settings.local.json" >/dev/null' "settings is not valid JSON"; fi

setup "${S}attach works through a symlinked path (like /var on macOS)"
ln -s "$P" "$T/link-to-app"
op attach "$T/link-to-app" app >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(cat "$O/products/app/repo")" = "$P" ] && [ -L "$P/.claude/agents/op-triage.md" ]' "attach via symlink failed ($rc)"

setup "${S}git add -A never picks up the layer"
attach
( cd "$P" && echo x > app.js && git add -A && git commit -q -m work )
check '[ "$(cd "$P" && git show --name-only --format= HEAD)" = "app.js" ]' "commit contained: $(cd "$P" && git show --name-only --format= HEAD | tr '\n' ' ')"

setup "${S}attach is idempotent"
attach; attach
check '[ "$(grep -c "^# >>> operator-layer" "$P/.git/info/exclude")" = 1 ]' "exclude block duplicated"
check '[ "$(sort "$O/products/app/links" | uniq -d | wc -l | tr -d " ")" = 0 ]' "links duplicated"

setup "${S}attach keeps the team's own .claude files"
mkdir -p "$P/.claude/agents"; echo team > "$P/.claude/agents/team.md"; ( cd "$P" && git add -A && git commit -q -m team )
attach; rc=$?
check '[ $rc -eq 0 ] && [ "$(cat "$P/.claude/agents/team.md")" = team ] && [ -z "$(cd "$P" && git status --porcelain)" ]' "team file disturbed or tree dirty"

setup "${S}attach refuses to overwrite settings.local.json"
mkdir -p "$P/.claude"; echo '{"mine":1}' > "$P/.claude/settings.local.json"
op attach "$P" app >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && grep -q mine "$P/.claude/settings.local.json" && [ ! -e "$P/.claude/agents/op-triage.md" ]' "overwrote or half-attached"

setup "${S}attach refuses a tracked file in its way"
mkdir -p "$P/.claude/skills/op-ask"; echo x > "$P/.claude/skills/op-ask/SKILL.md"; ( cd "$P" && git add -A && git commit -q -m t )
op attach "$P" app >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "attached over a tracked path"

setup "${S}attach validates names and targets"
op attach "$P" "Bad Name" >/dev/null 2>&1; r1=$?
op attach "$T" app >/dev/null 2>&1; r2=$?
mkdir -p "$T/other"; ( cd "$T/other" && git init -q ); attach; op attach "$T/other" app >/dev/null 2>&1; r3=$?
check '[ $r1 -ne 0 ] && [ $r2 -ne 0 ] && [ $r3 -ne 0 ]' "r1=$r1 r2=$r2 r3=$r3"

setup "${S}detach removes links and keeps history"
mkdir -p "$P/.claude/agents"; echo team > "$P/.claude/agents/team.md"; ( cd "$P" && git add -A && git commit -q -m team )
attach; op detach app >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ ! -e "$P/.claude/agents/op-triage.md" ] && [ ! -e "$P/.claude/settings.local.json" ] && [ ! -e "$P/.claude/skills" ]' "links left behind"
check '[ -f "$P/.claude/agents/team.md" ] && ! grep -q operator-layer "$P/.git/info/exclude" && grep -q detached "$O/products/app/ledger.md"' "team file, exclude or ledger wrong"

# --- guard: keep the layer out of history ---------------------------------------
setup "${S}guard blocks force-adding layer files"
attach
bashcall 'git add -f .claude'; r1=$HRC
bashcall 'git add --force .claude/agents/op-triage.md'; r2=$HRC
bashcall 'cd app && git add -f .'; r3=$HRC
bashcall 'git add -f dist/bundle.js'; r4=$HRC
bashcall 'git add .claude/agents/team.md'; r5=$HRC
check '[ $r1 -eq 2 ] && [ $r2 -eq 2 ] && [ $r3 -eq 2 ]' "force-add not blocked ($r1 $r2 $r3)"
check '[ $r4 -eq 0 ] && [ $r5 -eq 0 ]' "harmless add blocked ($r4 $r5)"

setup "${S}guard blocks a commit with a layer file staged"
attach
( cd "$P" && git add -f .claude/settings.local.json )
bashcall 'git commit -m "wip"'; r1=$HRC; e1=$HERR
( cd "$P" && git restore --staged .claude/settings.local.json && echo y > b.txt && git add b.txt )
bashcall 'git commit -m "wip"'; r2=$HRC
check '[ $r1 -eq 2 ] && printf "%s" "$e1" | grep -q "git restore --staged"' "staged layer file not caught ($r1)"
check '[ $r2 -eq 0 ]' "clean commit blocked ($r2)"

# --- guard: approval gate --------------------------------------------------------
setup "${S}approval gate holds, then allows once after approval"
attach
bashcall 'git push origin main'; r1=$HRC
check '[ $r1 -eq 2 ] && [ "$(qf Q0001 kind)" = approval ] && [ "$(qf Q0001 command)" = "git push origin main" ] && [ "$(qf Q0001 status)" = open ]' "not held or item wrong (rc=$r1)"
bashcall 'git push origin main'; r2=$HRC
check '[ $r2 -eq 2 ] && printf "%s" "$HERR" | grep -q "waiting for approval as Q0001" && [ ! -e "$O/products/app/queue/Q0002.md" ]' "second try filed a duplicate"
op answer app Q0001 approve "fine, ship it" >/dev/null 2>&1
bashcall 'git push origin main'; r3=$HRC
check '[ $r3 -eq 0 ] && [ "$(qf Q0001 status)" = used ]' "approved command not allowed once (rc=$r3)"
bashcall 'git push origin main'; r4=$HRC
check '[ $r4 -eq 2 ] && [ -e "$O/products/app/queue/Q0002.md" ]' "approval reused"

setup "${S}a gated command inside a chain is held on its own, and its approval works alone"
attach
bashcall 'git add CHANGELOG.md && git commit -m "notes" && git push origin main'; r1=$HRC
check '[ $r1 -eq 2 ] && [ "$(qf Q0001 command)" = "git push origin main" ] && printf "%s" "$HERR" | grep -q "on its own: git push origin main"' "chain not keyed on the push (rc=$r1): $HERR"
op answer app Q0001 approve >/dev/null 2>&1
bashcall 'git commit -m x && git push origin main'; r2=$HRC
check '[ $r2 -eq 2 ] && [ "$(qf Q0001 status)" = approved ] && printf "%s" "$HERR" | grep -q "only as a separate command"' "approval used inside a chain (rc=$r2)"
bashcall 'git push origin main'; r3=$HRC
check '[ $r3 -eq 0 ] && [ "$(qf Q0001 status)" = used ]' "approved push alone not allowed (rc=$r3)"
bashcall 'git push origin main 2>&1'; r5=$HRC
check '[ $r5 -eq 2 ] && [ "$(qf Q0002 command)" = "git push origin main" ]' "redirect kept in the stored command: $(qf Q0002 command)"
op answer app Q0002 approve >/dev/null 2>&1
bashcall 'git   push origin main > /dev/null'; r6=$HRC
check '[ $r6 -eq 0 ] && [ "$(qf Q0002 status)" = used ]' "approval missed because of a redirect (rc=$r6)"
bashcall 'echo done; git status | cat'; r4=$HRC
check '[ $r4 -eq 0 ]' "harmless chain held (rc=$r4)"

setup "${S}approval gate respects a rejection"
attach
bashcall 'npm publish'; op answer app Q0001 reject "not before the release notes" >/dev/null 2>&1
bashcall 'npm publish'; r1=$HRC
check '[ $r1 -eq 2 ] && printf "%s" "$HERR" | grep -q Rejected && [ ! -e "$O/products/app/queue/Q0002.md" ]' "rejection not honoured"

setup "${S}approval gate ignores other commands"
attach
bashcall 'npm test && git status'; r1=$HRC
bashcall 'echo git pushy'; r2=$HRC
check '[ $r1 -eq 0 ] && [ $r2 -eq 0 ] && [ ! -d "$O/products/app/queue" -o -z "$(ls "$O/products/app/queue")" ]' "harmless commands held ($r1 $r2)"

setup "${S}agents can't answer or edit the queue"
attach
bashcall 'git push'
bashcall "\"\$OP_HOME/bin/op\" answer app Q0001 approve"; r1=$HRC
hook guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$O/products/app/queue/Q0001.md\"}}"; r2=$HRC
hook guard "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$O/products/app/needs-approval\"}}"; r3=$HRC
bashcall "sed -i 's/open/approved/' $O/products/app/queue/Q0001.md"; r4=$HRC
bashcall "echo > $O/products/app/needs-approval"; r5=$HRC
bashcall "cat $O/products/app/queue/Q0001.md"; r6=$HRC
hook guard "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$P/app.js\"}}"; r7=$HRC
check '[ $r1 -eq 2 ] && [ $r2 -eq 2 ] && [ $r3 -eq 2 ] && [ $r4 -eq 2 ] && [ $r5 -eq 2 ]' "self-approval path open ($r1 $r2 $r3 $r4 $r5)"
check '[ $r6 -eq 0 ] && [ $r7 -eq 0 ]' "reads or normal edits blocked ($r6 $r7)"
check '[ "$(qf Q0001 status)" = open ]' "queue item changed"

setup "${S}guard tolerates bad input"
attach
hook guard 'not json'; r1=$HRC
hook guard '{}'; r2=$HRC
check '[ $r1 -eq 0 ] && [ $r2 -eq 0 ]' "bad input blocked ($r1 $r2)"

# --- session start and stop ------------------------------------------------------
setup "${S}session start shows progress and the queue"
attach
op note app "built the login form; next: tests" >/dev/null
op ask app "Use Postgres or SQLite for local dev?" >/dev/null
hook session-start '{}'
check 'printf "%s" "$HOUT" | grep -q "built the login form" && printf "%s" "$HOUT" | grep -q "Q0001 (waiting on a human): Use Postgres"' "context missing: $HOUT"
op answer app Q0001 "SQLite for now" >/dev/null
hook session-start '{}'; first=$HOUT
hook session-start '{}'; second=$HOUT
check 'printf "%s" "$first" | grep -q "Q0001 is answered: SQLite for now" && ! printf "%s" "$second" | grep -q "Q0001 is answered"' "answer not shown exactly once"

setup "${S}stop writes the ledger"
attach
( cd "$P" && echo z > new.txt )
hook stop '{"stop_hook_active":false}'
check 'grep -q "session turn ended on main at [0-9a-f]*, 1 uncommitted" "$O/products/app/ledger.md"' "ledger line wrong: $(tail -n1 "$O/products/app/ledger.md")"
n=$(grep -c "session turn ended" "$O/products/app/ledger.md")
hook stop '{"stop_hook_active":true}'
check '[ "$(grep -c "session turn ended" "$O/products/app/ledger.md")" = "$n" ]' "wrote during stop_hook_active"

# --- CLI -------------------------------------------------------------------------
setup "${S}ask, answer, queue and status"
attach
id=$(op ask app "Name the new service?" 2>/dev/null)
check '[ "$id" = Q0001 ] && [ "$(qf Q0001 kind)" = question ]' "ask returned '$id'"
op answer app Q0001 approve >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(qf Q0001 status)" = answered ]' "question answer failed"
op answer app Q0001 "again" >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ]' "answered twice"
bashcall 'git push'
op answer app Q0002 "maybe later" >/dev/null 2>&1; rc=$?
check '[ $rc -ne 0 ] && [ "$(qf Q0002 status)" = open ]' "approval took free text"
out=$(op queue app)
check 'printf "%s" "$out" | grep -q "Q0002 *open *approval"' "queue: $out"
out=$(op status)
check 'printf "%s" "$out" | grep -q "1 open" && printf "%s" "$out" | grep -q "My App"' "status: $out"

setup "${S}sync mirrors the queue to issues and reads answers back"
attach
bashcall 'git push origin main'
op ask app "Which region?" >/dev/null
PATH="$SRC/tests/bin:$PATH" op sync app >/dev/null 2>&1; rc=$?
check '[ $rc -eq 0 ] && [ "$(qf Q0001 issue)" = 42 ] && [ "$(qf Q0002 issue)" = 43 ]' "issues not recorded (rc=$rc)"
check 'grep -q "issue create --title \[app\] Q0001" "$FAKE_GH/calls" && grep -q "label op-queue" "$FAKE_GH/calls"' "create call wrong"
printf 'ebraheem\tApprove, go ahead' > "$FAKE_GH/comment-42"
printf 'ebraheem\teu-central-1' > "$FAKE_GH/comment-43"
PATH="$SRC/tests/bin:$PATH" op sync app >/dev/null 2>&1
check '[ "$(qf Q0001 status)" = approved ] && [ "$(qf Q0002 status)" = answered ] && q Q0002 | grep -q eu-central-1' "answers not read back"
check 'grep -q "issue close 42" "$FAKE_GH/calls" && grep -q "issue close 43" "$FAKE_GH/calls"' "issues not closed"
PATH="$SRC/tests/bin:$PATH" op sync app >/dev/null 2>&1
check '[ "$(grep -c "issue close" "$FAKE_GH/calls")" = 2 ]' "closed twice"

setup "${S}sync ignores comments that aren't a decision"
attach
bashcall 'git push'
PATH="$SRC/tests/bin:$PATH" op sync app >/dev/null 2>&1
printf 'ebraheem\twhat does this push contain?' > "$FAKE_GH/comment-42"
PATH="$SRC/tests/bin:$PATH" op sync app >/dev/null 2>&1
check '[ "$(qf Q0001 status)" = open ]' "a question comment approved the push"

done
printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
