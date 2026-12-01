# Changelog

All notable changes to this plugin repository are recorded here.

## Unreleased

- Bootstrap from the `runtime/` variant of `pohunek-plugin-template`:
  package id `pohunek.runtime.opencode`, runtime id `opencode`, program
  `opencode`, the index claim and the topics of a runtime plugin.
- `scripts/install-upstream.sh` installs the OpenCode release pinned in
  `compat/RELEASE` from the npm registry of its platform package, checks the
  registry's sha512 integrity and the sha256 of the binary it ships, and
  installs it as `$UPSTREAM_BIN/opencode`.
- `scripts/capture`, the capture kit: runs each release in unprivileged user,
  mount, network and PID namespaces with loopback only, a private `HOME` and
  `XDG_*` roots, `env -i`, `OPENCODE_DISABLE_AUTOUPDATE=1` and a loopback
  model stub, at three widths, and commits the screens, process trees,
  terminal analysis and session ids it saw under `compat/capture/`.
- `compat/RELEASE` and `compat/compatibility-lock.json` pin the two captured
  releases and record what the capture saw.
- `corpus/` holds the captured detection corpus of the two releases, and
  `package/detect.toml` is written from it: blocked for the permission dialog,
  the question form and the release-highlights dialog, working for the turn's
  interrupt bar, idle for the composer.

## 0.1.0

- Planned: the runtime package of slice 4 of the OpenCode design.
