#!/usr/bin/env bash
# Start the built image with the hardened runtime options from the README
# (read-only root filesystem, no capabilities, no-new-privileges, arbitrary
# non-root user, empty /config and /transcode) and wait for the Plex API to
# answer. Then write a runtime report: what runs and as whom, what listens,
# what has elevated rights, how big the image is.
# Usage: smoke-test.sh <image>
set -euo pipefail

image="$1"
name="plex-smoke"
report="runtime-report.md"
uid=1000
gid=1000

work="$(mktemp -d)"
sudo install -d -o "$uid" -g "$gid" -m 0750 "$work/config" "$work/transcode"

cleanup() {
  docker rm -f "$name" >/dev/null 2>&1 || true
  sudo rm -rf "$work"
}
trap cleanup EXIT

docker rm -f "$name" >/dev/null 2>&1 || true
docker run -d --name "$name" \
  --read-only \
  --cap-drop ALL \
  --security-opt no-new-privileges \
  --user "${uid}:${gid}" \
  --tmpfs /tmp \
  -v "$work/config:/config" \
  -v "$work/transcode:/transcode" \
  -p 127.0.0.1:32400:32400 \
  "$image" >/dev/null

start=$SECONDS
deadline=$((SECONDS + 180))
code=""
until code="$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:32400/identity)" && [ "$code" = 200 ]; do
  if ! docker inspect -f '{{.State.Running}}' "$name" | grep -q true; then
    echo "container exited" >&2; docker logs --tail 200 "$name" >&2; exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "Plex API did not answer within 3 minutes (last HTTP code: ${code:-none})" >&2
    docker logs --tail 200 "$name" >&2
    exit 1
  fi
  sleep 3
done
elapsed=$((SECONDS - start))
echo "Plex API answered HTTP $code after ${elapsed}s"
identity="$(curl -s http://127.0.0.1:32400/identity)"

pid="$(docker inspect -f '{{.State.Pid}}' "$name")"

# Plex starts its tuner service (DVR, /dev/dvb) on 127.0.0.1:32600 shortly
# after the API is up; it must stay up.
tuner=down
for _ in $(seq 1 30); do
  if sudo nsenter -t "$pid" -n ss -Hltn 'sport = :32600' | grep -q .; then tuner=up; break; fi
  sleep 2
done
sleep 15
sudo nsenter -t "$pid" -n ss -Hltn 'sport = :32600' | grep -q . || tuner=down
echo "Plex Tuner Service: $tuner"

# The built-in healthcheck command must work inside the container too.
health=ok
docker exec "$name" wget -q -O /dev/null http://127.0.0.1:32400/identity || health=failed
x() { docker exec "$name" sh -c "$1" 2>/dev/null || true; }
{
  echo "### Runtime report ($(docker exec "$name" uname -m))"
  echo
  echo "- run as: \`--read-only --cap-drop ALL --security-opt no-new-privileges --user ${uid}:${gid} --tmpfs /tmp\`, empty /config and /transcode"
  echo "- \`GET /identity\`: HTTP ${code} after ${elapsed}s; in-image healthcheck command: ${health}; Plex Tuner Service (127.0.0.1:32600): ${tuner}"
  echo "- image size (uncompressed): $(( $(docker image inspect -f '{{.Size}}' "$image") / 1024 / 1024 )) MiB"
  echo
  echo "<details><summary>/identity</summary>"; echo; echo '```'; echo "$identity"; echo '```'; echo "</details>"
  echo "<details><summary>Processes (uid, gid, command)</summary>"; echo; echo '```'
  docker top "$name" -eo pid,uid,gid,args | cut -c1-160
  echo '```'; echo "</details>"
  echo "<details><summary>Capabilities and no_new_privs of the main process</summary>"; echo; echo '```'
  sudo grep -E '^(Cap(Prm|Eff|Bnd|Amb)|NoNewPrivs|Seccomp):' "/proc/$pid/status"
  echo '```'; echo "</details>"
  echo "<details><summary>Listening sockets</summary>"; echo; echo '```'
  sudo nsenter -t "$pid" -n ss -Hlntup | awk '{print $1, $5, $7}' | sort -u
  echo '```'; echo "</details>"
  echo "<details><summary>setuid / setgid files</summary>"; echo; echo '```'
  docker export "$name" | tar -tvf - | awk '$1 ~ /^-.*[sS]/ {print $1, $NF}'
  echo "(end of list)"
  echo '```'; echo "</details>"
  echo "<details><summary>Writable locations seen by the container user</summary>"; echo; echo '```'
  x "for d in / /usr /usr/lib/plexmediaserver /etc /var /config /transcode /tmp; do if touch \"\$d/.w\" 2>/dev/null; then rm -f \"\$d/.w\"; echo \"\$d writable\"; else echo \"\$d read-only\"; fi; done"
  echo '```'; echo "</details>"
  echo "<details><summary>Installed Wolfi packages</summary>"; echo; echo '```'
  x "apk info -v 2>/dev/null | sort"
  echo '```'; echo "</details>"
  echo "<details><summary>Disk use</summary>"; echo; echo '```'
  x "du -sh /usr/lib/plexmediaserver /usr/lib /usr/share /etc 2>/dev/null"
  echo '```'; echo "</details>"
  logs="$work/config/Library/Application Support/Plex Media Server/Logs"
  echo "<details><summary>Plex warnings and errors</summary>"; echo; echo '```'
  sudo grep -hE ' (WARN|ERROR) - ' "$logs/Plex Media Server.log" 2>/dev/null | cut -c1-300 | tail -n 40 || echo "none"
  echo '```'; echo "</details>"
  echo "<details><summary>Plex Tuner Service log</summary>"; echo; echo '```'
  sudo sh -c 'ls "$1"; tail -n 30 "$1"/Plex\ Tuner\ Service*.log' _ "$logs" 2>/dev/null | cut -c1-300 || echo "no log"
  echo '```'; echo "</details>"
} > "$report"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$report" >> "$GITHUB_STEP_SUMMARY"; fi

if [ "$tuner" != up ]; then
  echo "Plex Tuner Service is not listening on 127.0.0.1:32600" >&2
  exit 1
fi
if [ "$health" != ok ]; then
  echo "healthcheck command failed inside the container" >&2
  exit 1
fi
