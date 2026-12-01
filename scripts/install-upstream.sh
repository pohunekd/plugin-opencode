#!/usr/bin/env bash
# Upstream install of the OpenCode runtime plugin.
#
# Installs the release pinned in `compat/RELEASE` from the npm registry of the
# platform package, checks the registry's sha512 integrity of the tarball and
# the sha256 of the binary the tarball ships against the lock, and leaves the
# binary as `$UPSTREAM_BIN/opencode`. The binary answers
# `opencode --version` with `opencode v<release>`.
#
#   UPSTREAM_BIN   absolute directory the binary is installed into (required)
#   OPENCODE_RELEASE  the release to install (optional; defaults to `release` of
#                     the lock, and the capture kit passes `old_release` for the
#                     older release)
#
# The CI smoke step runs this script with the repository root as the working
# directory and `UPSTREAM_BIN` set to an absolute directory. No network access
# beyond the npm registry, no package manager and no node runtime: the
# platform package ships the binary itself.
set -euo pipefail

if [ -z "${UPSTREAM_BIN:-}" ]; then
  echo "install-upstream.sh: UPSTREAM_BIN is unset" >&2
  exit 1
fi

lock="compat/RELEASE"
registry="https://registry.npmjs.org"

field() {
  # field <key>: the value of one lock line, without its trailing comment.
  sed -e 's/#.*//' "$lock" | grep -E "^[[:space:]]*$1=" | tail -n 1 | cut -d= -f2- | tr -d '[:space:]'
}

release="$(field release)"
old_release="$(field old_release)"
if [ -z "$release" ] || [ -z "$old_release" ]; then
  echo "install-upstream.sh: $lock holds no release and old_release" >&2
  exit 1
fi
OPENCODE_RELEASE="${OPENCODE_RELEASE:-$release}"
case "$OPENCODE_RELEASE" in
  "$release") prefix="" ;;
  "$old_release") prefix="old_" ;;
  *)
    echo "install-upstream.sh: $OPENCODE_RELEASE is neither release $release nor old_release $old_release" >&2
    exit 1
    ;;
esac
if ! [[ "$OPENCODE_RELEASE" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "install-upstream.sh: invalid release '$OPENCODE_RELEASE' (want MAJOR.MINOR.PATCH)" >&2
  exit 1
fi

case "$(uname -s):$(uname -m)" in
  Linux:x86_64) package="@opencode/cli-linux-x64" ;;
  Linux:aarch64 | Linux:arm64) package="@opencode/cli-linux-arm64" ;;
  *)
    echo "install-upstream.sh: no pinned platform package for $(uname -s):$(uname -m)" >&2
    exit 1
    ;;
esac
integrity="$(field "$prefix$package.integrity")"
binary_sha="$(field "$prefix$package.bin.sha256")"
if [ -z "$integrity" ] || [ -z "$binary_sha" ]; then
  echo "install-upstream.sh: $lock holds no integrity and binary digest for $package at $OPENCODE_RELEASE" >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
tarball="$work/package.tgz"
url="$registry/${package}/-/${package##*/}-$OPENCODE_RELEASE.tgz"
echo "install-upstream.sh: fetching $package@$OPENCODE_RELEASE"
curl -fsSL --retry 3 --proto '=https' -o "$tarball" "$url"

got="sha512-$(openssl dgst -sha512 -binary "$tarball" | openssl base64 -A)"
if [ "$got" != "$integrity" ]; then
  echo "install-upstream.sh: integrity mismatch for $package@$OPENCODE_RELEASE" >&2
  echo "  want $integrity" >&2
  echo "  got  $got" >&2
  exit 1
fi

mkdir -p "$work/unpacked"
tar -xzf "$tarball" -C "$work/unpacked"
shipped="$work/unpacked/package/bin/opencode"
if [ ! -f "$shipped" ]; then
  echo "install-upstream.sh: $package@$OPENCODE_RELEASE ships no package/bin/opencode" >&2
  exit 1
fi
shipped_sha="$(sha256sum "$shipped" | cut -d' ' -f1)"
if [ "$shipped_sha" != "$binary_sha" ]; then
  echo "install-upstream.sh: binary digest mismatch for $package@$OPENCODE_RELEASE" >&2
  echo "  want $binary_sha" >&2
  echo "  got  $shipped_sha" >&2
  exit 1
fi

mkdir -p "$UPSTREAM_BIN"
# Install beside the target and rename only after every check passed, so a
# failed run never leaves a binary the next run would trust.
staged="$UPSTREAM_BIN/opencode.part"
install -m 0755 "$shipped" "$staged"
version_line="$("$staged" --version 2>&1 | head -n 1)"
case "$version_line" in
  "opencode v$OPENCODE_RELEASE") ;;
  *)
    rm -f "$staged"
    echo "install-upstream.sh: installed binary reports '$version_line', want 'opencode v$OPENCODE_RELEASE'" >&2
    exit 1
    ;;
esac
mv -f "$staged" "$UPSTREAM_BIN/opencode"
echo "install-upstream.sh: installed opencode $OPENCODE_RELEASE ($package, integrity and sha256 verified) into $UPSTREAM_BIN"
