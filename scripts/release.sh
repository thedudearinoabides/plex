#!/usr/bin/env bash
# Newest Plex Media Server (public channel) release in the shape container-ci's image.yaml expects:
# version, tags, summary and build arguments, written to $GITHUB_OUTPUT
# (stdout when run by hand). See
# https://github.com/thedudearinoabides/container-ci#using-it
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# One output, single- or multi-line (heredoc form with a random delimiter).
emit() {
  local d
  d="EOF_$(od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
  printf '%s<<%s\n%s\n%s\n' "$1" "$d" "$2" "$d" >> "${GITHUB_OUTPUT:-/dev/stdout}"
}
# Value of key $2 in the outputs file $1 written by resolve-release.sh.
get() { sed -n "s/^$2=//p" "$1" | tail -n 1; }

# Plex publishes each architecture separately; both must be the same release.
GITHUB_OUTPUT="$work/amd64" bash "$here/resolve-release.sh" linux-x86_64 >/dev/null
GITHUB_OUTPUT="$work/arm64" bash "$here/resolve-release.sh" linux-aarch64 >/dev/null
version="$(get "$work/amd64" version)"
other="$(get "$work/arm64" version)"
if [ "$version" != "$other" ]; then
  echo "linux-x86_64 is $version but linux-aarch64 is $other; waiting until Plex publishes both" >&2
  exit 1
fi

emit version "$version"
emit tags "$(get "$work/amd64" numeric) $(get "$work/amd64" major)"
emit summary "Debian packages checked against Plex's SHA-1; the build pins their SHA-256."
emit build_args "PLEX_VERSION=$version"
emit build_args_amd64 "PLEX_SHA1=$(get "$work/amd64" sha1)
PLEX_SHA256=$(get "$work/amd64" sha256)"
emit build_args_arm64 "PLEX_SHA1=$(get "$work/arm64" sha1)
PLEX_SHA256=$(get "$work/arm64" sha256)"
