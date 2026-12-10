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
# The resumed launches talk to the loopback model stub (`scripts/model-stub`):
# the stub provider is written to the isolated OpenCode config before each
# stop, so the next launch carries it.
#
# - With the shell tool allowed, a long-running shell call starts the PTY
#   daemon `opencode-pty`; it must run below the private server (the owned
#   helper rule covers it) and placement must stay `clean` while it runs.
# - With the shell tool asking for permission, the session reads `blocked` on
#   the permission dialog, and `session input` to it is refused with
#   `session_input_blocked` (`[input] refuse_while_blocked`).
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

# The stub provider the configured launches use: the provider and model ids
# the OpenCode config names, and the placeholder key the stub never checks.
stub_provider_id=stub
stub_model_id=stub-model
stub_key=smoke-placeholder-key
# The typed prompt that starts the stub's turn.
stub_prompt="run a command"
# The stub's scripts: the title request (no shell tool offered) gets text, the
# turn that offers the shell tool gets one shell call. The first call runs for
# `pty_sleep_s` seconds, long enough to outlast the placement check; the
# second one is the call the permission dialog asks about.
pty_sleep_s=300
pty_script='[{"text": "smoke title", "unless_tool": "shell"}, {"tool": "shell", "args": {"command": "sleep '"$pty_sleep_s"'"}}, {"text": "smoke done"}]'
ask_script='[{"text": "smoke title", "unless_tool": "shell"}, {"tool": "shell", "args": {"command": "echo smoke-tool"}}]'
# The activity the detector must read on the permission dialog, and the typed
# text the refused input carries.
blocked_activity=blocked
refused_text="smoke-refused-input"

script_dir="$(cd "$(dirname "$0")" && pwd)"
stub_dir=""
stub_pid=""
stop_stub() {
  [ -z "$stub_pid" ] || kill "$stub_pid" 2> /dev/null || true
  [ -z "$stub_dir" ] || rm -rf "$stub_dir"
  stub_pid=""
  stub_dir=""
}
trap stop_stub EXIT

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

# placement_outcome: the outcome the daemon's last placement check recorded.
placement_outcome() {
  local placement
  placement="$(inspect_field placement)"
  python3 -I -c 'import json,sys; print((json.loads(sys.argv[1]) or {}).get("outcome"))' "$placement"
}

# check_launch <label> <reference>: the checks of one live launch. Prints the
# agent and server pids as `<agent> <server>`.
check_launch() {
  local label="$1" reference="$2" agent server deadline args pid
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
  [ "$(placement_outcome)" = clean ] || fail "$label: placement" "$(inspect_field placement)"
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

# wait_activity <activity>: polls until the session's detected activity is
# <activity>.
wait_activity() {
  local deadline=$((SECONDS + wait_s)) activity
  while [ $SECONDS -lt $deadline ]; do
    activity="$(inspect_field activity)"
    [ "$activity" = "\"$1\"" ] && return
    sleep 1
  done
  fail "activity $1" "session activity is $activity after ${wait_s}s"
}

# agent_env <pid> <name>: the value of one variable of a live process's
# environment (only that variable is read).
agent_env() {
  tr '\0' '\n' < "/proc/$1/environ" | sed -n "s/^$2=//p" | head -n 1
}

# configure_stub <agent pid> <stub script> <permission effect>: (re)starts the
# loopback model stub with the script and writes an OpenCode config, under the
# agent's own XDG config home, that routes the default model to it and gives
# the shell tool the permission effect (`allow` or `ask`).
configure_stub() {
  local agent="$1" script="$2" effect="$3" config_home home port deadline
  config_home="$(agent_env "$agent" XDG_CONFIG_HOME)"
  if [ -z "$config_home" ]; then
    home="$(agent_env "$agent" HOME)"
    [ -n "$home" ] || fail "stub config" "the agent has neither XDG_CONFIG_HOME nor HOME"
    config_home="$home/.config"
  fi
  stop_stub
  stub_dir="$(mktemp -d)"
  printf '%s\n' "$script" > "$stub_dir/script.json"
  port="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  python3 -I "$script_dir/model-stub" --port "$port" --script "$stub_dir/script.json" \
    --log "$stub_dir/requests.jsonl" 2> "$stub_dir/stub.err" &
  stub_pid=$!
  deadline=$((SECONDS + wait_s))
  until (exec 3<>"/dev/tcp/127.0.0.1/$port") 2> /dev/null; do
    [ $SECONDS -lt $deadline ] || fail "stub" "the model stub did not accept a connection on 127.0.0.1:$port"
    kill -0 "$stub_pid" 2> /dev/null || fail "stub" "the model stub exited: $(cat "$stub_dir/stub.err")"
    sleep 0.2
  done
  mkdir -p "$config_home/opencode"
  cat > "$config_home/opencode/opencode.json" << JSON
{
  "\$schema": "https://opencode.ai/config.json",
  "providers": {
    "$stub_provider_id": {
      "name": "Stub",
      "package": "aisdk:@ai-sdk/openai-compatible",
      "settings": { "baseURL": "http://127.0.0.1:$port/v1", "apiKey": "$stub_key" },
      "models": { "$stub_model_id": { "name": "Stub model" } }
    }
  },
  "model": "$stub_provider_id/$stub_model_id",
  "permissions": [{ "action": "shell", "resource": "*", "effect": "$effect" }]
}
JSON
}

# stop_launch <agent pid> <server pid>: stops the session and waits for the
# agent and the server of that launch to be gone. The stop signals the PTY's
# process group; the server, in a session of its own, exits by itself once the
# TUI's end closes its stdin lease.
stop_launch() {
  local out deadline pid
  out="$(pohunek session stop "$session" 2>&1)" || fail "stop" "$out"
  wait_state stopped
  deadline=$((SECONDS + wait_s))
  for pid in "$1" "$2"; do
    while [ -d "/proc/$pid" ] && [ $SECONDS -lt $deadline ]; do sleep 1; done
    [ ! -d "/proc/$pid" ] || fail "stop" "pid $pid of the stopped launch still runs after ${wait_s}s"
  done
}

# resume_launch <reference>: resumes the session and checks it keeps the
# reference.
resume_launch() {
  local out resumed
  out="$(pohunek session resume "$session" --json 2>&1)" || fail "resume" "$out"
  wait_state running
  resumed="$(inspect_field native_session_id | python3 -I -c 'import json,sys; print(json.load(sys.stdin) or "")')"
  [ "$resumed" = "$1" ] || fail "resume reference" "resumed as '$resumed', launched as '$1'"
}

# pty_daemon_of <server pid>: the pid of the `opencode-pty daemon` process
# below the server, empty while there is none.
pty_daemon_of() {
  local pid
  for pid in $(descendants "$1"); do
    if [ "$(cmdline "$pid" 2> /dev/null | sed -n '1p' | xargs -r basename)" = opencode-pty ] &&
      [ "$(cmdline "$pid" 2> /dev/null | sed -n '2p')" = daemon ]; then
      printf '%s' "$pid"
      return
    fi
  done
}

# check_pty <server pid>: runs the stub's long shell call and checks that the
# PTY daemon it starts sits below the private server and that placement stays
# clean while it runs. Prints the daemon pid and its parent as `<pid> <ppid>`.
check_pty() {
  local server="$1" out deadline daemon parent
  wait_activity idle
  out="$(pohunek session input "$session" "$stub_prompt" --json 2>&1)" || fail "pty: prompt" "$out"
  deadline=$((SECONDS + wait_s))
  daemon=""
  while [ -z "$daemon" ] && [ $SECONDS -lt $deadline ]; do
    daemon="$(pty_daemon_of "$server")"
    [ -n "$daemon" ] || sleep 1
  done
  [ -n "$daemon" ] ||
    fail "pty: daemon" "no \`opencode-pty daemon\` below the server pid $server after ${wait_s}s"
  parent="$(ps -o ppid= -p "$daemon" | tr -d ' ')"
  sleep "$placement_settle_s"
  [ -d "/proc/$daemon" ] || fail "pty: daemon exited" "pid $daemon is gone before the placement check"
  [ "$(placement_outcome)" = clean ] ||
    fail "pty: placement" "placement is not clean with the PTY daemon running: $(inspect_field placement)"
  printf '%s %s' "$daemon" "$parent"
}

# check_blocked: drives the stub-backed session to the permission dialog and
# checks that `session input` is refused while it reads blocked.
check_blocked() {
  local out code
  wait_activity idle
  out="$(pohunek session input "$session" "$stub_prompt" --json 2>&1)" || fail "blocked: prompt" "$out"
  wait_activity "$blocked_activity"
  if out="$(pohunek session input "$session" "$refused_text" --json 2>&1)"; then
    fail "blocked: input accepted" "session input succeeded on a blocked session: $out"
  fi
  code="$(python3 -I -c 'import json,sys; print((json.loads(sys.argv[1]).get("err") or {}).get("code"))' "$out" 2> /dev/null || true)"
  [ "$code" = session_input_blocked ] || fail "blocked: refusal code" "want session_input_blocked, got: $out"
  [ "$(inspect_field activity)" = "\"$blocked_activity\"" ] ||
    fail "blocked: still blocked" "the session left $blocked_activity after the refused input"
  if pohunek session screen "$session" 2>&1 | grep -q -- "$refused_text"; then
    fail "blocked: text delivered" "the refused text reached the terminal"
  fi
}

reference="$(inspect_field native_session_id | python3 -I -c 'import json,sys; print(json.load(sys.stdin) or "")')"
printf '%s' "$reference" | grep -Eqx 'ses_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' ||
  fail "reference" "native_session_id is '$reference', want ses_<hyphenated UUID>"
ok "reference ($reference)"

pids="$(check_launch launch "$reference")" || exit 1
read -r agent server <<<"$pids"
ok "launch (standalone, server pid $server in its own session, placement clean)"

configure_stub "$agent" "$pty_script" allow
stop_launch "$agent" "$server"
ok "stop (agent and server gone)"

resume_launch "$reference"
pids="$(check_launch resume "$reference")" || exit 1
read -r agent server <<<"$pids"
ok "resume (same reference, standalone, server pid $server, placement clean)"

pty="$(check_pty "$server")" || exit 1
read -r pty_pid pty_parent <<<"$pty"
ok "pty (opencode-pty daemon pid $pty_pid below the server, parent pid $pty_parent, placement clean)"

configure_stub "$agent" "$ask_script" ask
stop_launch "$agent" "$server"
deadline=$((SECONDS + wait_s))
while [ -d "/proc/$pty_pid" ] && [ $SECONDS -lt $deadline ]; do sleep 1; done
[ ! -d "/proc/$pty_pid" ] || fail "stop" "the PTY daemon pid $pty_pid of the stopped launch still runs after ${wait_s}s"
resume_launch "$reference"
check_blocked
ok "blocked ($blocked_activity on the permission dialog, session input refused with session_input_blocked)"
