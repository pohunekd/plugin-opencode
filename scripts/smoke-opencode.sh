#!/usr/bin/env bash
# OpenCode smoke script: runs inside the kit's live isolated root after the
# generic smoke passed (`smoke-script` in .github/workflows/ci.yml). Bare
# `pohunek` reaches the isolated daemon and `POHUNEK_SMOKE_SESSION` names the
# live session. It checks, on the launch and again after a stop and a resume:
#
# - the assigned reference is `ses_<hyphenated UUID>` and the agent runs as
#   `opencode --standalone --session <reference>`;
# - the private server `opencode serve --stdio` runs below the agent, in a
#   POSIX session of its own, and no `serve --service` runs in the tree;
# - placement reads `clean` once a full check interval has passed with the
#   server running, so the declared owned helper is what keeps it clean;
# - the resumed session keeps the same reference, and the processes of the
#   stopped launch are gone.
#
# The session is left running for the kit's own stop and removal.
set -euo pipefail

if [ -z "${POHUNEK_SMOKE_SESSION:-}" ]; then
  echo "smoke-opencode: POHUNEK_SMOKE_SESSION is unset" >&2
  exit 1
fi
session="$POHUNEK_SMOKE_SESSION"

# The daemon runs the placement check every 30 s (core
# `DEFAULT_PLACEMENT_CHECK_INTERVAL`) and once right at launch, before the
# TUI has started its server. Waiting one interval plus a margin after the
# server appears guarantees a check that saw it.
placement_settle_s=40
# Bound for the server to appear, and for a stop or a resume to land.
wait_s=60

fail() { echo "smoke-opencode: FAIL $1" >&2; [ -n "${2:-}" ] && printf '%s\n' "$2" >&2; exit 1; }
ok() { echo "smoke-opencode: ok $1"; }

# inspect_field <field>: one top-level field of `session inspect --json`,
# JSON-encoded (`null` when absent).
inspect_field() {
  local out
  out="$(pohunek session inspect "$session" --json 2>&1)" || fail "inspect" "$out"
  python3 -I -c 'import json,sys; print(json.dumps(json.loads(sys.argv[1])["ok"].get(sys.argv[2])))' "$out" "$1"
}

# cmdline <pid>: the argument vector of a live process, one argument per line.
cmdline() { tr '\0' '\n' < "/proc/$1/cmdline"; }

# server_of <pid>: the pid of the `opencode serve --stdio` child of the agent,
# empty while it has not started.
server_of() {
  local child
  for child in $(pgrep -P "$1" || true); do
    if [ "$(cmdline "$child" | sed -n '2p;3p' | tr '\n' ' ')" = "serve --stdio " ]; then
      printf '%s' "$child"
      return
    fi
  done
}

# descendants <pid>: every process below <pid>.
descendants() {
  local child
  for child in $(pgrep -P "$1" || true); do
    printf '%s\n' "$child"
    descendants "$child"
  done
}

# check_launch <label> <reference>: the checks of one live launch. Prints the
# agent and server pids as `<agent> <server>`.
check_launch() {
  local label="$1" reference="$2" agent server deadline args placement pid
  agent="$(inspect_field pid)"
  [ "$agent" != null ] || fail "$label: pid" "inspect reports no pid"
  args="$(cmdline "$agent" | tr '\n' ' ')"
  case "$args" in
    *" --standalone "*) ;;
    *) fail "$label: standalone" "agent argv: $args" ;;
  esac
  case "$args" in
    *" --session $reference "*) ;;
    *) fail "$label: session argument" "agent argv: $args" ;;
  esac

  deadline=$((SECONDS + wait_s))
  server=""
  while [ -z "$server" ] && [ $SECONDS -lt $deadline ]; do
    server="$(server_of "$agent")"
    [ -n "$server" ] || sleep 1
  done
  [ -n "$server" ] || fail "$label: server" "no \`opencode serve --stdio\` below pid $agent after ${wait_s}s"
  [ "$(ps -o sid= -p "$server" | tr -d ' ')" != "$(ps -o sid= -p "$agent" | tr -d ' ')" ] ||
    fail "$label: server session" "the server shares the agent's POSIX session"
  for pid in $(descendants "$agent"); do
    if cmdline "$pid" 2>/dev/null | grep -qx -- '--service'; then
      fail "$label: shared service" "pid $pid runs $(cmdline "$pid" | tr '\n' ' ')"
    fi
  done

  sleep "$placement_settle_s"
  [ -d "/proc/$server" ] || fail "$label: server exited" "pid $server is gone"
  placement="$(inspect_field placement)"
  [ "$(python3 -I -c 'import json,sys; print((json.loads(sys.argv[1]) or {}).get("outcome"))' "$placement")" = clean ] ||
    fail "$label: placement" "$placement"
  printf '%s %s' "$agent" "$server"
}

# wait_state <state>: polls until the session reports <state>.
wait_state() {
  local deadline=$((SECONDS + wait_s)) state
  while [ $SECONDS -lt $deadline ]; do
    state="$(inspect_field state)"
    [ "$state" = "\"$1\"" ] && return
    sleep 1
  done
  fail "state $1" "session state is $state after ${wait_s}s"
}

reference="$(inspect_field native_session_id | python3 -I -c 'import json,sys; print(json.load(sys.stdin) or "")')"
printf '%s' "$reference" | grep -Eqx 'ses_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' ||
  fail "reference" "native_session_id is '$reference', want ses_<hyphenated UUID>"
ok "reference ($reference)"

pids="$(check_launch launch "$reference")" || exit 1
read -r agent server <<<"$pids"
ok "launch (standalone, server pid $server in its own session, placement clean)"

out="$(pohunek session stop "$session" 2>&1)" || fail "stop" "$out"
wait_state stopped
# The stop signals the PTY's process group; the server, in a session of its
# own, exits by itself once the TUI's end closes its stdin lease.
deadline=$((SECONDS + wait_s))
for pid in "$agent" "$server"; do
  while [ -d "/proc/$pid" ] && [ $SECONDS -lt $deadline ]; do sleep 1; done
  [ ! -d "/proc/$pid" ] || fail "stop" "pid $pid of the stopped launch still runs after ${wait_s}s"
done
ok "stop (agent and server gone)"

out="$(pohunek session resume "$session" --json 2>&1)" || fail "resume" "$out"
wait_state running
resumed="$(inspect_field native_session_id | python3 -I -c 'import json,sys; print(json.load(sys.stdin) or "")')"
[ "$resumed" = "$reference" ] || fail "resume reference" "resumed as '$resumed', launched as '$reference'"
pids="$(check_launch resume "$reference")" || exit 1
read -r agent server <<<"$pids"
ok "resume (same reference, standalone, server pid $server, placement clean)"
