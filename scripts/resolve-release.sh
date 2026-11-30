#!/usr/bin/env bash
# Ask Plex's public download API for the newest Plex Media Server release
# (public channel, Debian package) for one architecture, download the
# package, verify it against the SHA-1 that Plex publishes (the only checksum
# Plex offers), compute its SHA-256, and print everything as GitHub Actions
# outputs. The SHA-256 is what the Dockerfile pins with ADD --checksum.
# Usage: resolve-release.sh linux-x86_64|linux-aarch64
set -euo pipefail

build="${1:-linux-x86_64}"
case "$build" in
  linux-x86_64) deb_arch=amd64 ;;
  linux-aarch64) deb_arch=arm64 ;;
  *) echo "unsupported build: $build" >&2; exit 2 ;;
esac

API="https://plex.tv/api/downloads/5.json"
json="$(curl -fsS --proto '=https' --retry 5 --retry-delay 5 "$API")"

version="$(jq -r '.computer.Linux.version // empty' <<<"$json")"
release="$(jq -c --arg b "$build" '[.computer.Linux.releases[]? | select(.distro == "debian" and .build == $b)]' <<<"$json")"
[ "$(jq length <<<"$release")" -eq 1 ] || { echo "expected exactly one debian $build release" >&2; exit 1; }
url="$(jq -r '.[0].url // empty' <<<"$release")"
sha1="$(jq -r '.[0].checksum // empty' <<<"$release")"
rel_version="$(jq -r '.[0].version // empty' <<<"$release")"

# Refuse anything unexpected before it reaches a shell, a build or a tag.
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+-[0-9a-f]{7,40}$ ]] || { echo "bad version: $version" >&2; exit 1; }
[ "$rel_version" = "$version" ] || { echo "release version $rel_version differs from $version" >&2; exit 1; }
prefix="https://downloads.plex.tv/plex-media-server-new/"
[[ "$url" == "$prefix"* ]] || { echo "unexpected download URL: $url" >&2; exit 1; }
[ "$url" = "${prefix}${version}/debian/plexmediaserver_${version}_${deb_arch}.deb" ] || { echo "unexpected download URL: $url" >&2; exit 1; }
[[ "$sha1" =~ ^[0-9a-f]{40}$ ]] || { echo "missing or bad sha1: $sha1" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --proto '=https' --retry 5 --retry-delay 10 -o "$tmp/plex.deb" "$url"
echo "${sha1}  $tmp/plex.deb" | sha1sum -c - >&2
sha256="$(sha256sum "$tmp/plex.deb" | cut -d' ' -f1)"
size="$(stat -c %s "$tmp/plex.deb")"

numeric="${version%%-*}"
major="${version%%.*}"

{
  echo "version=$version"
  echo "numeric=$numeric"
  echo "major=$major"
  echo "url=$url"
  echo "sha1=$sha1"
  echo "sha256=$sha256"
  echo "size=$size"
} | tee -a "${GITHUB_OUTPUT:-/dev/stdout}"
