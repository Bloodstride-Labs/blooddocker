#!/bin/bash
set -euo pipefail
bd=$(realpath "$1")
tmp=$(mktemp -d /tmp/bd-health.XXXXXXXX)
export BLOODDOCKER_ROOT="$tmp/store" DOCKER_CONFIG="$tmp/client"
unset DOCKER_CONTEXT DOCKER_HOST
cd "$tmp"
server=
cleanup() {
    set +e
    for name in service wedged shop-http; do
        "$bd" stop "$name" >/dev/null 2>&1
        "$bd" rm "$name" >/dev/null 2>&1
    done
    if [[ -n "$server" ]]; then kill "$server"; wait "$server"; fi
    [[ $tmp == /tmp/bd-health.???????? ]] && rm -rf -- "$tmp"
}
trap cleanup EXIT
"$bd" bootstrap
await_health() {
    for _ in $(seq 1 140); do
        if "$bd" inspect "$1" | jq -e --arg wanted "$2" '.health==$wanted' >/dev/null; then return; fi
        sleep 0.1
    done
    "$bd" inspect "$1" >&2
    return 1
}
for bad in "--health-timeout 0s" "--health-retries 31" "--health-interval 1ms"; do
    if "$bd" run --name bad -d --health-cmd true $bad busybox sleep 90; then exit 1; fi
    test ! -e "$BLOODDOCKER_ROOT/containers/bad"
done
"$bd" run -d --name service --health-cmd 'test -f /ready' --health-retries 2 \
    --restart on-failure:2 busybox sh -c 'touch /ready; while [ ! -f /exit ]; do sleep .1; done; rm /exit; exit 1'
await_health service healthy
# Preserve a matching PID and start tick but simulate a previous boot.
# The stored process must be ignored even though it is still alive.
record="$BLOODDOCKER_ROOT/containers/service/process"
original=$(cat "$record")
test "${original##*:}" = "$(cat /proc/sys/kernel/random/boot_id)"
printf '%s' "${original%:*}:00000000-0000-0000-0000-000000000000" >"$record"
stale=$("$bd" inspect service)
printf '%s' "$original" >"$record"
jq -e '.pid==0 and .health=="stopped"' <<<"$stale" >/dev/null
"$bd" exec service rm /ready
await_health service unhealthy
"$bd" inspect service | jq -e '.restarts==0 and .failing_streak>=2' >/dev/null
"$bd" exec service touch /ready
await_health service healthy
"$bd" inspect service | jq -e '.failing_streak==0' >/dev/null
"$bd" pause service
before=$("$bd" inspect service |jq .checks)
sleep 1.3
test "$before" = "$("$bd" inspect service |jq .checks)"
"$bd" unpause service
"$bd" exec service touch /exit
for _ in $(seq 1 100); do
    if "$bd" inspect service |jq -e '.restarts==1' >/dev/null;then break;fi
    sleep .1
done
await_health service healthy
"$bd" inspect service |jq -e '.restarts==1 and .checks>=1' >/dev/null
"$bd" stop service
await_health service stopped
"$bd" rm service
"$bd" run -d --name wedged --health-cmd 'sleep 30' --health-timeout 1s --health-retries 1 busybox sleep 90
await_health wedged unhealthy
"$bd" exec wedged true
"$bd" stop wedged
"$bd" rm wedged
echo "Native health, thresholds, recovery, pause, restart and timeout passed"
"$bd" serve &
server=$!
api(){ docker --host "unix://$BLOODDOCKER_ROOT/engine.sock" "$@"; }
for _ in $(seq 1 150); do test -S "$BLOODDOCKER_ROOT/engine.sock" && break; sleep .05;done
api run -d --name shop-http --health-cmd 'wget -qO- http://127.0.0.1:8080/ | grep -qx running' \
    --health-interval 1s --health-timeout 2s --health-retries 2 busybox sh -ec \
    'echo running >index.html; exec httpd -f -p 8080'
await_health shop-http healthy
test "$(api inspect --format '{{.State.Health.Status}}' shop-http)" = healthy
api exec shop-http rm index.html
await_health shop-http unhealthy
api inspect shop-http |jq -e '.[0]|.State.Health.FailingStreak>=2 and .Config.Healthcheck.Retries==2 and .State.Running' >/dev/null
api exec shop-http sh -c 'echo running >index.html'
await_health shop-http healthy
api stop shop-http
api rm shop-http
test -z "$(ls -A "$BLOODDOCKER_ROOT/containers")"
echo "Docker CLI, HTTP failure, recovery and teardown passed"
