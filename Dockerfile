# Plex Media Server on Wolfi, from Plex's official Debian package.
#
# CI resolves the newest public release from plex.tv, checks the package
# against the SHA-1 that Plex publishes (the only checksum Plex offers) and
# passes the package's SHA-256 here, which ADD --checksum enforces. The
# package is unpacked, never installed: no maintainer scripts run, and only
# /usr/lib/plexmediaserver is kept.
#
# Wolfi is glibc-based (Plex is glibc-only) and minimal: the runtime stage
# adds only tzdata, wget (for the healthcheck) and tini (as PID 1) to
# wolfi-base and applies pending package updates.

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:cc7d4006ee760d035bbfb8475cabbed324d2ee400bfce8972742a318608d31fd AS unpack

ARG PLEX_VERSION
ARG PLEX_SHA1
ARG PLEX_SHA256
ARG TARGETARCH

# Build-stage tools only; none of them reach the final image.
RUN apk add --no-cache "binutils>=2" "xz>=5"

# Plex's download host is fixed here; only the version and architecture vary.
ADD --checksum=sha256:${PLEX_SHA256} \
    https://downloads.plex.tv/plex-media-server-new/${PLEX_VERSION}/debian/plexmediaserver_${PLEX_VERSION}_${TARGETARCH}.deb \
    /build/plex.deb

WORKDIR /build
RUN set -eu; \
    printf '%s  plex.deb\n' "${PLEX_SHA1}" > plex.deb.sha1; \
    sha1sum -c plex.deb.sha1; \
    ar x plex.deb data.tar.xz; \
    xz -d data.tar.xz; \
    mkdir root; \
    tar -xf data.tar -C root ./usr/lib/plexmediaserver; \
    test -x "root/usr/lib/plexmediaserver/Plex Media Server"

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:cc7d4006ee760d035bbfb8475cabbed324d2ee400bfce8972742a318608d31fd

ARG PLEX_VERSION

# Changes every CI run so the package-update layer is never served stale
# from the build cache. wolfi-base pins each package it ships to an exact
# version in /etc/apk/world, which turns "apk upgrade" into a no-op; the
# pins are dropped first so fixes published since the base image apply.
ARG APK_REFRESH=manual
RUN echo "apk refresh ${APK_REFRESH}" >/dev/null; \
    sed -i -E 's/[=<>~].*$//' /etc/apk/world && \
    apk upgrade --no-cache && \
    apk add --no-cache "tzdata>=2024a" "wget>=1.21" "tini>=0.19" && \
    install -d -m 1777 /config /transcode

# Owned by root and read-only for the user Plex runs as.
COPY --from=unpack /build/root/usr/lib/plexmediaserver /usr/lib/plexmediaserver

ENV PLEX_VERSION=${PLEX_VERSION} \
    PLEX_MEDIA_SERVER_HOME=/usr/lib/plexmediaserver \
    PLEX_MEDIA_SERVER_APPLICATION_SUPPORT_DIR="/config/Library/Application Support" \
    PLEX_MEDIA_SERVER_MAX_PLUGIN_PROCS=6 \
    PLEX_MEDIA_SERVER_INFO_VENDOR=Docker \
    PLEX_MEDIA_SERVER_INFO_DEVICE="Docker Container" \
    TMPDIR=/tmp \
    HOME=/tmp \
    LANG=C.UTF-8

VOLUME ["/config", "/transcode"]

EXPOSE 32400/tcp 1900/udp 32410/udp 32412/udp 32413/udp 32414/udp 32469/tcp 8324/tcp

# Any UID/GID works (docker run --user); this is only the default.
USER 65532:65532

# Healthy once the local Plex API answers. wolfi-base has no HTTP client, so
# GNU wget (about 0.5 MB, no new libraries) is the one addition for this.
HEALTHCHECK --interval=60s --timeout=10s --start-period=3m --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:32400/identity"]

# tini (57 KB) is PID 1 so Plex is not: Plex's helpers (Plex Tuner Service,
# used for DVR and /dev/dvb tuners) exit when their parent PID is 1, taking
# it to mean Plex has died. tini also reaps zombies and forwards signals.
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/lib/plexmediaserver/Plex Media Server"]
