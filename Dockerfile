# Plex Media Server on Wolfi, from Plex's official Debian package.
#
# CI resolves the newest public release from plex.tv, checks the package
# against the SHA-1 that Plex publishes (the only checksum Plex offers) and
# passes the package's SHA-256 here, which ADD --checksum enforces. The
# package is unpacked, never installed: no maintainer scripts run, and only
# /usr/lib/plexmediaserver is kept.
#
# Wolfi is glibc-based (Plex is glibc-only) and minimal: the runtime stage
# adds only tzdata to wolfi-base and applies pending package updates.

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:f451ed0bb366a673c00f8c785c525714aee443096c7e2376b7b98aa0b74c88d7 AS unpack

ARG PLEX_URL
ARG PLEX_SHA1
ARG PLEX_SHA256

# Build-stage tools only; none of them reach the final image.
RUN apk add --no-cache "binutils>=2" "tar>=1" "xz>=5" "zstd>=1"

ADD --checksum=sha256:${PLEX_SHA256} ${PLEX_URL} /build/plex.deb

WORKDIR /build
RUN set -eu; \
    echo "${PLEX_SHA1}  plex.deb" | sha1sum -c -; \
    ar x plex.deb; \
    mkdir root; \
    tar -xf data.tar.* -C root ./usr/lib/plexmediaserver; \
    test -x "root/usr/lib/plexmediaserver/Plex Media Server"

FROM cgr.dev/chainguard/wolfi-base:latest@sha256:f451ed0bb366a673c00f8c785c525714aee443096c7e2376b7b98aa0b74c88d7

ARG PLEX_VERSION

# Changes every CI run so the package-update layer is never served stale
# from the build cache.
ARG APK_REFRESH=manual
RUN echo "apk refresh ${APK_REFRESH}" >/dev/null; \
    apk upgrade --no-cache && \
    apk add --no-cache "tzdata>=2024a" && \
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

# Healthy once the local Plex API answers (busybox wget from wolfi-base).
HEALTHCHECK --interval=60s --timeout=10s --start-period=3m --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:32400/identity"]

ENTRYPOINT ["/usr/lib/plexmediaserver/Plex Media Server"]
