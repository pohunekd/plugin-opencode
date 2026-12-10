# Changelog

All notable changes to this plugin repository are recorded here.

## Unreleased

- Detection no longer follows quoted text. Each rule in `package/detect.toml`
  now pairs its phrase with the structure of the real state: the permission
  and question dialogs replace the composer (no run of `▀` border on screen)
  and start their rows at the frame edge, the release-highlights dialog ends
  its title row in the `esc` close hint, the turn indicator is read from the
  bottom rows only, and `Ask anything` must start a row. A transcript that
  quotes `Permission required`, `Allow once`, `Ask anything` or `esc interrupt`
  (a `cat` of the manifest, a pasted log) keeps the state of the screen.
  `corpus/cases.toml` carries nine negative cases for it, derived from the
  captured screens by `scripts/negative-corpus` (called by `scripts/capture`)
  and checked by `scripts/check-negative-corpus`.
- `[input] refuse_while_blocked = true` (`input-refuse-while-blocked-v1`) with
  `ready = "screen_idle"`: `session input` to a session that reads `blocked`
  fails with `session_input_blocked` instead of typing into a dialog. The smoke
  script routes a resumed session to the loopback model stub with an `ask`
  permission, waits for the permission dialog and checks the refusal.
- The smoke script also runs a permitted long shell call under the stub and
  checks that the `opencode-pty daemon` it starts is a child of the private
  `opencode serve --stdio` (so the owned-helper descendant rule covers it, and
  no second descriptor entry is needed), that placement stays `clean` while it
  runs, and that it is gone after the stop. `smoke-script-timeout` is 420.
- The `evidence` job shellchecks `scripts/capture` and the new check script,
  and the capture kit's findings are fixed.
- `CORE_TAG` and both reusable workflow calls pin the released core
  `v0.46.1`, the first release line with `placement-owned-helper-v1` and
  `assigned-reference-prefix-v1`. `scripts/check-lock` fails when a workflow
  call or its `core-tag` names another tag. There is no `previous-minor` CI
  row, because a 0.45 kit refuses a package that requires those features.
- The descriptor assigns the OpenCode session id: `[native_reference]
  strategy = "assigned"` with `assigned_prefix = "ses_"`, so core launches
  `opencode --session ses_<hyphenated UUIDv7>`. Resume is supported and
  relaunches with the same id. `existence.check = "none"`, because OpenCode
  keeps its sessions in one SQLite database.
- `[placement]`: core adds `--standalone` to every launch
  (`keep_local_args`), and the private `opencode serve --stdio` server, which
  runs in a POSIX session of its own, is declared as an owned helper
  (`executable = "opencode"`, `argv1 = "serve"`). Placement reads `clean`;
  without the declaration the worker reports the server as escaped.
- `scripts/smoke-opencode.sh`, the CI smoke script: checks the `ses_`
  reference, the standalone launch, the server and its own POSIX session, the
  absence of `serve --service` and a `clean` placement after a full check
  interval. It then stops and resumes the session and repeats the checks with
  the same reference. The `evidence` job shellchecks it.
- README: sessions, resume, placement, the shared OpenCode data and the
  automations caveat; local checks against the tag's attested daemon archive.

- The `nightly` CI row builds libghostty-vt from core main: the reusable
  workflow is pinned to the core main commit that provides the pinned library
  and exports `LIBGHOSTTY_VT_DIR`, as the core CI does. The `release` row keeps
  building and smoking `CORE_TAG`.
- Bootstrap from the `runtime/` variant of `pohunek-plugin-template`:
  package id `pohunek.runtime.opencode`, runtime id `opencode`, program
  `opencode`, the index claim and the topics of a runtime plugin.
- `scripts/install-upstream.sh` installs the OpenCode release pinned in
  `compat/RELEASE` from the npm registry of its platform package, checks the
  registry's sha512 integrity and the sha256 of the binary it ships, and
  installs it as `$UPSTREAM_BIN/opencode`.
- `scripts/capture`, the capture kit: runs each release as `/usr/bin/env -i`
  with a `bash` that reads no startup file, in unprivileged user, mount,
  network and PID namespaces with loopback only, masks the host `HOME`,
  `/run/user` and `/opt`, and puts the workspace, the CLI, the stub and the
  `HOME`/`XDG_*` roots below a private `/tmp`, at three widths; it records the
  environment names it saw, the loopback-only probe and the process trees, and
  commits them beside the screens and session ids under `compat/capture/`.
- `scripts/check-lock` checks that the descriptor's version range,
  `compat/RELEASE` and `compat/compatibility-lock.json` agree.
- `scripts/capture` binds the scenario and the CLI into the private `/tmp`
  before it masks `/home`, `/run/user` and `/opt`, so the default `.capture` of
  a checkout below `/home` runs, and every setup step is fatal and names itself
  (`capture: setup failed: <step>`) instead of leaving an error screen.
  `scripts/check-capture-isolation` checks both: a plain and a `/home`-rooted
  scratch root reach the CLI, and a broken setup fails loudly.
- `scripts/check-evidence` also refuses the TUI's abbreviated host paths
  (`/…/m2…/t/...`, `/…/2.2.5/...`), with `scripts/check-evidence-selftest`
  proving the round-1 evidence fails the new scanner while the container's own
  `/…/capt…/ws` still passes. The CI `evidence` job runs both checks.
- The bare-UUID scenarios record that OpenCode 2.x refuses an id without the
  `ses` prefix, which is why the descriptor declares `assigned_prefix = "ses_"`.
- The detection manifest opts into the OSC 7501 program-status protocol
  (`[program_status] app = "opencode"`, `answer_probe = true`): the TUI waits
  for the terminal's echo of that probe before it draws, and reports its own
  `idle`/`working`/`blocked` records afterwards.
- `compat/RELEASE` and `compat/compatibility-lock.json` pin the two captured
  releases and record what the capture saw.
- `corpus/` holds the captured detection corpus of the two releases, and
  `package/detect.toml` is written from it: blocked for the permission dialog,
  the question form and the release-highlights dialog, working for the turn's
  interrupt bar, idle for the composer.

## 0.1.0

- Planned: the runtime package of slice 4 of the OpenCode design.
