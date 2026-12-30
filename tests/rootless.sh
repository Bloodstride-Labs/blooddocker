#!/bin/sh
# Run as an ordinary user on a Linux installation with an assigned subuid
# and subgid range. The VM test provisions those ranges in its guest only.
set -eu
test "$(id -u)" -ne 0
bd=${1:-/usr/bin/blooddocker}
work=$(mktemp -d /tmp/bd-user.XXXXXXXX)
export BLOODDOCKER_ROOT="$work/store" DOCKER_CONFIG="$work/client"
unset DOCKER_CONTEXT DOCKER_HOST
engine=
cleanup(){
    set +e
    if test -n "$engine"; then kill "$engine";wait "$engine";fi
    case "$work" in /tmp/bd-user.????????) rm -rf -- "$work";; esac
}
trap cleanup EXIT
"$bd" rootless bootstrap
test "$(stat -c %u "$BLOODDOCKER_ROOT")" = "$(id -u)"
test "$(stat -c %a "$BLOODDOCKER_ROOT")" = 700
"$bd" rootless run --rm busybox sh -ec '
    test "$$" = 1
    cat /proc/self/uid_map
    cat /proc/self/gid_map
    grep -q "NoNewPrivs:.*1" /proc/self/status
    grep -q "CapEff:.*0000000000000000" /proc/self/status
    grep -q "Seccomp:.*2" /proc/self/status
'
test "$("$bd" rootless run --rm --user 1001 busybox id -u)" = 1001
"$bd" rootless run --rm --read-only busybox sh -ec '! touch /bad'
"$bd" rootless volume create files
"$bd" rootless run --rm -v files:/data busybox sh -c 'echo mapped >/data/file'
test "$(stat -c %u "$BLOODDOCKER_ROOT/volumes/files/file")" = "$(id -u)"
test "$("$bd" rootless run --rm -v files:/data:ro busybox cat /data/file)" = mapped
"$bd" rootless volume rm files
printf '%s\n' 'Rootless UID, GID, PID 1, privilege drops, read-only root and volume checks passed'
"$bd" rootless serve &
engine=$!
for n in $(seq 1 120); do test -S "$BLOODDOCKER_ROOT/engine.sock" && break; sleep 0.1; done
test -S "$BLOODDOCKER_ROOT/engine.sock"
test "$(stat -c %u "$BLOODDOCKER_ROOT/engine.sock")" = "$(id -u)"
client(){ docker --host "unix://$BLOODDOCKER_ROOT/engine.sock" "$@"; }
client version --format '{{.Server.Platform.Name}}'
client run -d --name guest --user 1001 busybox sleep 120
test "$(client exec guest id -u)" = 1001
client rm -f guest
test "$(client run --rm busybox echo rootless)" = rootless
echo "Rootless Docker client checks passed"
