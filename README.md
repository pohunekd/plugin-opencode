# plugin-opencode

Pohunek plugin for [OpenCode](https://github.com/anomalyco/opencode), a PTY
runtime package that runs `opencode --standalone`.

| | |
|---|---|
| Repository | `pohunekd/plugin-opencode` |
| Package id | `pohunek.runtime.opencode` |
| Runtime id (`--agent`) | `opencode` |
| Upstream | OpenCode release pinned in `compat/RELEASE` (`2.4.3`, older `2.2.5`) |
| Core | `zajca/pohunek` at the tag in `CORE_TAG` |
| Status | **bootstrap and capture kit**: slice 4 adds `requires`, `[placement]` with `owned_helpers`, the `ses_` assigned prefix and the smoke, and waits for the core release that carries them |

Install by id (after admission): `pohunek plugin install pohunek.runtime.opencode`.

## What is here

| Path | What it holds |
|---|---|
| `compat/RELEASE` | the pinned OpenCode releases, the npm integrity of their platform packages and the sha256 of the binaries those packages ship |
| `compat/compatibility-lock.json` | what the last capture saw: releases, digests, scenarios, widths and the isolation it ran under |
| `compat/capture/` | the committed evidence of the capture, per release, width and scenario: screens, process trees, terminal analysis and the stub's request log |
| `corpus/` | the detection corpus: one committed screen per state and width, with `cases.toml` naming the activity each must classify as |
| `package/` | the runtime descriptor (`runtime.toml`) and the detection manifest (`detect.toml`) |
| `scripts/install-upstream.sh` | installs the pinned release from the npm registry into `$UPSTREAM_BIN`, checking the registry integrity and the binary digest |
| `scripts/capture` | the capture kit, which produced `compat/capture/` and `corpus/` |
| `scripts/capture-analysis` | the analyzer the kit uses for terminal bytes, process tables and the lock |
| `scripts/check-lock` | checks that the descriptor's version range, `compat/RELEASE` and the compatibility lock agree, and that every recorded release was captured |
| `scripts/check-evidence` | checks that no committed screen, analysis or process table names the host layout |
| `scripts/model-stub` | the loopback OpenAI-compatible model stub the captures talk to |

## Detection

`package/detect.toml` carries two layers. The screen rules read the captured
screens (`corpus/screens/`): the composer is idle, the progress bar with the
interrupt hint is working, and the permission dialog, the question form and the
release-highlights dialog are blocked. Above them the manifest opts into the
OSC 7501 program-status protocol (`[program_status] app = "opencode"`,
`answer_probe = true`), because the TUI asks the terminal for that protocol
before its first frame and waits for the echo
(`packages/tui/src/context/program-status.ts`): a worker that does not answer
leaves the TUI writing its capability probes and nothing else, which is what
the generic smoke caught before the manifest declared the protocol. Once the
probe is answered, OpenCode reports `state=idle|working|blocked` about itself
and those records decide the activity; the screen rules stay as the fallback
for a record that stops matching the screen.

## Capture

`scripts/capture` needs `bash` 4+, `tmux`, `curl`, `openssl`, `tar`, `git`,
`ps`, `python3`, `unshare` and `ip`. It runs each release of `compat/RELEASE`
at widths 20, 60 and 100:

```sh
scripts/capture                       # both releases, every width, into .capture/
scripts/capture --root /var/tmp/ocap  # a scratch root of your choice
scripts/capture --widths 60 --only '2.4.3/idle'
scripts/capture --corpus-only         # re-derive corpus/ and the lock from the evidence on disk
```

Every scenario starts the pane as `/usr/bin/env -i /bin/bash --noprofile
--norc`, so neither the caller's environment nor a shell startup file reaches
the CLI, in an unprivileged user, mount, network and PID namespace with
loopback only. Inside the namespace a private tmpfs at `/tmp` carries the whole
scenario: the workspace at `/tmp/capture/ws`, the CLI at `/tmp/capture/bin`,
the model stub at `/tmp/capture/stub`, the status files at
`/tmp/capture/status`, and the `HOME`, `XDG_*` and `TMPDIR` roots below `/tmp`. The
scenario and the CLI are bound into that tree *before* the host `HOME`,
`/run/user` and `/opt` are masked, so a scratch root below `/home` - the default
`.capture` of a checkout there - binds like any other.
The environment the CLI runs with is exactly `HOME`, `XDG_CONFIG_HOME`,
`XDG_DATA_HOME`, `XDG_CACHE_HOME`, `XDG_STATE_HOME`, `XDG_RUNTIME_DIR`,
`TMPDIR`, `OPENCODE_DISABLE_AUTOUPDATE`, `TERM`, `LANG`, `USER`, `LOGNAME` and
`PATH`; the names are written to `env-names.txt` in every scenario and a
further name fails the run. Every setup step is fatal and names itself: a
failed `ip link`, `/proc` or `/tmp` mount, bind mount or missing prerequisite
ends the scenario with `capture: setup failed: <step>` and a non-zero exit, and
the run stops, so a setup defect is never kept as evidence or mistaken for
captured output. A connect to `1.1.1.1:443` also fails the scenario, which is
recorded as `network.txt`. The model is `scripts/model-stub` on `127.0.0.1` with a
placeholder key, so no real OpenCode configuration, credential or provider key
is read, and the stub never logs message content.

The scenarios are: `version` (`--version`, kept as its stdout), `first-start`
(no provider configured), `idle` (the drawn composer), `working` and
`after-turn` (a turn against the stub, during and after it), `permission` (the
stub returns a `shell` tool call with `effect = "ask"`), `question` (the stub
returns a `question` tool call, which draws the question form), `release-highlights`
(the dialog the TUI draws over the composer once after an update, and the
composer after it is dismissed; the scenario records an older version as seen,
which is what an installation that updated carries), `new-session` (`/new`),
`exit`, `session-create`/`session-resume`/`session-unhyphenated` (the `ses_` shapes
the 0.46 `assigned-reference-prefix-v1` feature generates, created and resumed)
and `session-bare-create`/`session-bare-resume` (a bare UUID, the shape a
v0.44.0 core generates; OpenCode answers `Expected a string starting with
"ses"` and the descriptor therefore declares no native reference yet).

Each scenario keeps its screens (`screen-*.txt`, with the tmux dead-pane banner
removed so no wall clock reaches the corpus), the analysis of the terminal bytes
it wrote (`raw-*.json`: byte count, BEL count, OSC kinds and titles, DEC private
modes), its process tree (`processes-*.json`, from `ps` filtered to the pane's
descendants), the environment names and network probe it ran with, its stub
request log and a `meta.json`. Every scenario ends with the shared-daemon check:
the package runs the CLI with `--standalone`, so a `serve --service` in the
tree is a defect the capture fails on.

Because the scenario lives below a fixed `/tmp`, no captured screen or process
argument shows the host layout at all. The redaction pass is the second line of
defence: it rewrites the scratch root to `$CAPTURE`, the repository root to
`$REPO`, and the bare names of both to `capture` and `repository`, in every
committed screen and record. `--corpus-only` re-derives `corpus/cases.toml` and
`compat/compatibility-lock.json` from the evidence already on disk, which is
what a run that only added a scenario needs.

## Local checks

Run these from the repository root. A checkout of the core tag under `../core`
provides the kit and the daemon binaries the smoke reads; build them first, as
the CI does:

```sh
(cd ../core && cargo build --locked -p pohunek-plugin-kit --features daemon)
(cd ../core && cargo build --locked -p pohunek-cli -p pohunek-daemon -p pohunek-session-worker)
export UPSTREAM_BIN="$PWD/upstream-bin"
bash scripts/install-upstream.sh
../core/target/debug/pohunek-plugin-kit lint --dir package
rm -rf build-one build-two dist release-dir
mkdir -p build-one build-two dist
../core/target/debug/pohunek-plugin-kit build --dir package --output-dir build-one
../core/target/debug/pohunek-plugin-kit build --dir package --output-dir build-two
cmp build-one/*.tar.zst build-two/*.tar.zst
cp build-one/*.tar.zst dist/
archive="$(echo dist/*.tar.zst)"
../core/target/debug/pohunek-plugin-kit verify --dir package --archive "$archive" \
  --sha256 "sha256:$(sha256sum "$archive" | cut -d' ' -f1)"
../core/target/debug/pohunek-plugin-kit detect-check --dir package --corpus corpus
scripts/check-lock
scripts/check-evidence
scripts/check-evidence-selftest
scripts/check-capture-isolation
mkdir -p release-dir
cp ../core/target/debug/pohunek ../core/target/debug/pohunekd \
  ../core/target/debug/pohunek-sessiond release-dir/
../core/target/debug/pohunek-plugin-kit smoke --dir package --release-dir release-dir \
  --upstream "$UPSTREAM_BIN" --json
```

`OPENCODE_RELEASE=2.2.5 bash scripts/install-upstream.sh` installs the older
release instead.

## CI

`ci.yml` calls `zajca/pohunek/.github/workflows/plugin-ci.yml` at the core main
commit `19bd06c673abfe31b778f21b407f787796be3f16`, with `core-tag: v0.44.0` for
the `release` row, and passes `corpus-dir: corpus` and
`upstream-install: scripts/install-upstream.sh`. The workflow ref is a commit,
not the core tag, because v0.45.0 predates the step that builds and exports
`LIBGHOSTTY_VT_DIR`; the nightly row builds core main, whose default product
links libghostty. Move the workflow ref and `core-tag` together to the next
core release that carries that step. A second job, `evidence`,
checks out the repository and runs `scripts/check-evidence`,
`scripts/check-lock` and `scripts/check-evidence-selftest`, so a host path or a
drifted lock fails the run even when the build rows pass:

- pull requests and the daily schedule run the `release` and `nightly` rows;
- `evidence` runs on every pull request, push to `main` and the daily schedule;
- a failing daily run opens or updates one issue `daily CI failing`;
- Linux jobs run on `ubuntu-24.04` and the token is read-only except
  `issues: write` in the `daily-failure` job;
- the `release` row restores no cache: it builds the kit from `CORE_TAG` and
  smokes that tag's attested daemon archive;
- the `nightly` row's `libghostty-vt` action restores the built library entry.
  On a library-cache miss it also restores the pinned Zig and tarballs from
  their own entries (or downloads them, saving what it downloaded), builds the
  library and saves the library entry. The restored `.a` is linked into the
  kit and the daemon binaries. The action's `--verify` checks the directory's
  `BUILD_INFO` against the pin's library version, Zig version, target and
  tarball digests, and the `.a` size and sha256 against the `BUILD_INFO` in
  that same cache entry. It does not rebuild the library, so it proves the
  restored directory is internally consistent with its recorded build
  metadata; it does not prove that the cached archive came from the pinned
  sources.

`release.yml` runs on `v*` tags and calls
`zajca/pohunek/.github/workflows/plugin-release.yml@<core tag>`; only the
release job holds `contents: write`, `id-token: write` and
`attestations: write`.

## Settings checklist

Apply these repository settings before the first release (all are owner
actions):

- branch protection on the default branch with these required checks (one per
  pull request row, x86_64 Linux):
  `plugin-ci / plugin ci (release, x86_64-unknown-linux-gnu)`,
  `plugin-ci / plugin ci (nightly, x86_64-unknown-linux-gnu)` and
  `evidence / evidence gates`;
- a `release` environment gating `v*` tags, with the tag rule `v*`;
- immutable releases on;
- the `.gitignore` entries for the local check artefacts;
- no secrets in the repository.
