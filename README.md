# Plex Media Server for Docker (hardened, minimal)

A small multi-arch (linux/amd64, linux/arm64) image of Plex Media Server on
[Wolfi](https://wolfi.dev), built on native runners (no emulation) from
Plex's official package, vulnerability-scanned, signed and published to GHCR.
It runs as any non-root user with a read-only root filesystem and no
capabilities. Not affiliated with or supported by Plex.

```
ghcr.io/thedudearinoabides/plex
```

## How the image is made

The [build workflow](.github/workflows/build.yaml), which calls the shared
[container-ci](https://github.com/thedudearinoabides/container-ci) pipeline, runs on every push and
pull request, daily, and on demand:

1. Asks Plex's public download API (`plex.tv/api/downloads/5.json`) for the
   newest Plex Media Server release (public channel) and picks the Debian
   packages for `linux-x86_64` and `linux-aarch64`. Version, URL (must be on
   `https://downloads.plex.tv/plex-media-server-new/`) and checksum are
   validated strictly.
2. Downloads each package and verifies it against the SHA-1 that Plex
   publishes. **Plex only publishes SHA-1 checksums**, so the pipeline also
   computes the package's SHA-256 and the [Dockerfile](Dockerfile) pins it
   with `ADD --checksum=sha256:...` (and checks the SHA-1 again). Both are
   recorded in the image labels `tv.plex.deb.sha1` and `tv.plex.deb.sha256`.
3. Unpacks the package with `ar` and `tar` in a throwaway build stage. **The
   package is never installed and no maintainer scripts run.** Only
   `/usr/lib/plexmediaserver` is kept.
4. Copies it onto `cgr.dev/chainguard/wolfi-base` (pinned by digest, kept
   current by Dependabot), applies pending Wolfi package updates and adds
   `tzdata`, `wget` (for the health check) and `tini` (PID 1, see below).
   Nothing else is installed: Plex bundles its own libraries and
   only needs glibc, which Wolfi provides.
5. **Fails the run if Trivy finds any fixable vulnerability rated MEDIUM or
   higher outside Plex's own files.** Plex's files (listed in
   [.trivy-vendor-paths](.trivy-vendor-paths)) only change with a new Plex
   release, so they do not block the build; they are still scanned and every
   finding is published.
6. Starts the image with the hardened options below (`--read-only
   --cap-drop ALL --security-opt no-new-privileges`, non-root user, empty
   `/config`) and waits for `GET /identity` on port 32400. A runtime report
   (processes and their user, listening sockets, setuid files, image size)
   goes to the run summary and the `trivy-report-*` artifact.
7. On `main` only, in the protected `registry` environment: pushes each
   architecture by digest with an SPDX SBOM attestation and a signed
   vulnerability attestation, then creates the multi-arch manifest, tags it
   and signs it with Sigstore (keyless, tied to this repository's workflow).

On the daily schedule, if the newest Plex release is already published,
nothing is rebuilt: the published image is rescanned against the latest
vulnerability data instead. A failed run never touches the tags already
published.

## Tags

| Tag | Meaning |
|---|---|
| `latest` | newest Plex Media Server release (public channel) |
| `1` | newest release in major version 1 |
| `1.43.5.11079` | that Plex release (numeric version) |
| `1.43.5.11079-b3b13e506` | that Plex release (full version as Plex names it) |
| `<version>-<yyyymmdd>` | immutable build from that day, for pinning and rollback |

This is the public channel; Plex Pass beta builds are not published here.
Plex Pass features still work once the server is signed in to an account
that has Plex Pass.

## Verify before running

```sh
cosign verify ghcr.io/thedudearinoabides/plex:latest \
  --certificate-identity-regexp '^https://github\.com/thedudearinoabides/container-ci/\.github/workflows/image\.yaml@' \
  --certificate-github-workflow-repository thedudearinoabides/plex \
  --certificate-github-workflow-ref refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

gh attestation verify oci://ghcr.io/thedudearinoabides/plex:latest \
  --owner thedudearinoabides --predicate-type https://spdx.dev/Document/v2.3
```

## Run

```sh
docker run -d --name plex \
  --user 911:911 \
  --read-only \
  --cap-drop ALL \
  --security-opt no-new-privileges \
  --tmpfs /tmp \
  -p 32400:32400/tcp \
  -e TZ=America/New_York \
  -v /path/to/config:/config \
  -v /path/to/transcode:/transcode \
  -v /path/to/data:/data:ro \
  -v /path/to/movies:/movies:ro \
  -v /path/to/shows:/shows:ro \
  --restart unless-stopped \
  ghcr.io/thedudearinoabides/plex:latest
```

The same as Compose:

```yaml
services:
  plex:
    image: ghcr.io/thedudearinoabides/plex:latest
    user: "911:911"
    read_only: true
    cap_drop: [ALL]
    security_opt: [no-new-privileges:true]
    tmpfs: [/tmp]
    ports: ["32400:32400/tcp"]
    environment:
      TZ: America/New_York
    volumes:
      - /path/to/config:/config
      - /path/to/transcode:/transcode
      - /path/to/data:/data:ro
      - /path/to/movies:/movies:ro
      - /path/to/shows:/shows:ro
    restart: unless-stopped
```

- **User:** any UID/GID works with `--user`; the image default is
  `65532:65532`. The config directory must be writable by that user. Plex
  data created by other images (for example linuxserver/plex, which uses
  911:911) works unchanged when you run with the same UID/GID.
- **Writable paths:** only `/config`, `/transcode` and `/tmp`. Everything
  else, including Plex itself, is read-only and owned by root.
- **Media:** mount libraries read-only unless you want Plex to delete media
  or write files next to it.
- **Transcoder temp directory:** set *Settings > Transcoder > Transcoder
  temporary directory* to `/transcode`. Put `/transcode` on a fast disk or
  a tmpfs (`--tmpfs /transcode:size=8g`).

### Volumes

| Path | Purpose |
|---|---|
| `/config` | Plex data: `/config/Library/Application Support/Plex Media Server` (database, metadata, `Preferences.xml`, logs) |
| `/transcode` | transcoder temporary files |
| `/data`, `/movies`, `/shows` | media libraries (any paths you like) |

### Ports

| Port | Purpose |
|---|---|
| 32400/tcp | Plex web app and API (required) |
| 1900/udp | DLNA discovery (optional) |
| 32410, 32412-32414/udp | GDM local network discovery (optional) |
| 32469/tcp | DLNA server (optional) |
| 8324/tcp | Roku companion control (optional) |

With bridge networking, set *Settings > Network > LAN Networks* (and, for
remote access, a manual public port) so Plex knows which clients are local.
`--network host` also works with every option above.

### Environment

| Variable | Default | Meaning |
|---|---|---|
| `TZ` | `UTC` | time zone (tzdata is included) |
| `PLEX_MEDIA_SERVER_APPLICATION_SUPPORT_DIR` | `/config/Library/Application Support` | where Plex keeps its data |
| `PLEX_MEDIA_SERVER_MAX_PLUGIN_PROCS` | `6` | Plex's own setting |
| `PLEX_MEDIA_SERVER_INFO_VENDOR`, `PLEX_MEDIA_SERVER_INFO_DEVICE` | `Docker`, `Docker Container` | shown in Plex's server info |

### Claiming a new server

There is no `PLEX_CLAIM` variable: claiming needs a privileged wrapper
script that edits `Preferences.xml` before Plex starts, and this image runs
Plex directly with no wrapper. An existing server keeps its claim in
`Preferences.xml`, so moving existing data needs nothing. For a brand new
server, open `http://<host>:32400/web` from the same local network (or
through an SSH tunnel: `ssh -L 32400:localhost:32400 <host>`, then
`http://localhost:32400/web`) and sign in; Plex claims an unclaimed server
for the first account that signs in from the local network.

### Hardware transcoding

**NVIDIA.** Use the NVIDIA container runtime; it injects the driver
libraries (`libcuda`, `libnvcuvid`, `libnvidia-encode`) at start-up and
updates the library cache, so nothing NVIDIA-specific is in the image. Wolfi
is a glibc distribution, so the injected libraries load normally, including
with `--read-only` and `--cap-drop ALL`:

```sh
docker run ... \
  --runtime nvidia \
  -e NVIDIA_VISIBLE_DEVICES=all \
  -e NVIDIA_DRIVER_CAPABILITIES=all \
  ghcr.io/thedudearinoabides/plex:latest
```

`NVIDIA_DRIVER_CAPABILITIES` needs at least `compute,video,utility`.
Hardware transcoding requires Plex Pass and *Use hardware acceleration when
available* in the transcoder settings.

**Intel/AMD (VAAPI/QSV)** and **DVB tuners:** pass the devices and add the
devices' groups, because the container user is not root:

```sh
docker run ... \
  --device /dev/dri --group-add "$(stat -c %g /dev/dri/renderD128)" \
  --device /dev/dvb --group-add "$(stat -c %g /dev/dvb/adapter0/frontend0)" \
  ghcr.io/thedudearinoabides/plex:latest
```

### PID 1

The entrypoint is `tini -- "/usr/lib/plexmediaserver/Plex Media Server"`.
Plex's helper processes, notably Plex Tuner Service (DVR and DVB tuners, on
127.0.0.1:32600), exit as soon as their parent is PID 1 because they take
that to mean Plex has died. With tini as PID 1 they stay up; tini also reaps
zombie transcoder processes and forwards stop signals to Plex. You do not
need `--init`.

### Health check

The image has a JSON-form `HEALTHCHECK` that requests
`http://127.0.0.1:32400/identity` with GNU `wget`, the only package added
for it (wolfi-base has no HTTP client).

## Known vulnerabilities

Every image is scanned in full, including Plex's own files, and the results
are published so you can decide for yourself:

- each run's summary has a table of findings by severity, split into Plex's
  files and everything else;
- the repository's **Security** tab lists every finding;
- every published image carries a signed vulnerability attestation:

  ```sh
  cosign verify-attestation --type vuln \
    --certificate-identity-regexp '^https://github\.com/thedudearinoabides/container-ci/\.github/workflows/image\.yaml@' \
    --certificate-github-workflow-repository thedudearinoabides/plex \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com \
    ghcr.io/thedudearinoabides/plex:latest | jq -r .payload | base64 -d | jq .predicate
  ```

Findings in Plex's files (Plex Media Server and the libraries it bundles in
`/usr/lib/plexmediaserver`) can only be fixed by Plex, so they are reported
but do not block a release. Fixable findings in Wolfi packages or this
repository's layer do.

## Security

See [SECURITY.md](SECURITY.md), including the note on Plex's SHA-1
checksums.

## Disclaimer

Plex and Plex Media Server are trademarks of Plex, Inc. This project is not
affiliated with, endorsed by or supported by Plex. It only repackages Plex's
publicly downloadable Linux package; Plex's own terms apply to its use.
