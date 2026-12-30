#!/bin/bash
set -euo pipefail
bd=$(realpath "$1")
export BLOODDOCKER_ROOT=$(mktemp -d /tmp/bd-restart.XXXXXXXX)
unset DOCKER_CONTEXT DOCKER_HOST
export DOCKER_CONFIG=$BLOODDOCKER_ROOT/client
socket=$BLOODDOCKER_ROOT/engine.sock
api=
cleanup() {
    set +e
    if [[ -n $api ]];then kill "$api";wait "$api";fi
    for config in "$BLOODDOCKER_ROOT"/containers/*/config.json;do
        [ -f "$config" ] || continue
        name=$(basename "$(dirname "$config")")
        "$bd" kill "$name" >/dev/null 2>&1
        "$bd" rm "$name" >/dev/null 2>&1
    done
    [[ $BLOODDOCKER_ROOT == /tmp/bd-restart.???????? ]] && rm -rf -- "$BLOODDOCKER_ROOT"
}
trap cleanup EXIT
client() { timeout -k 1 15 docker --host "unix://$socket" "$@"; }
start_api() {
    "$bd" serve &
    api=$!
    for i in {1..150}; do
        if curl -fs --unix-socket "$socket" http://localhost/_ping >/dev/null; then return; fi
        sleep .05
    done
    echo "API unavailable";exit 1
}
stop_api() { kill "$api";wait "$api" || true;api=; }
state() { "$bd" inspect "$1" |jq -r .state; }
expect() {
    for i in {1..200}; do
        [[ $(state "$1") == "$2" ]] && return
        sleep .05
    done
    "$bd" inspect "$1"
    "$bd" logs "$1"
    exit 1
}
"$bd" bootstrap
# Model the interval after the monitor has removed its marker but
# before its parent publishes exit and releases the supervisor lock.
"$bd" create --name handoff --restart always busybox true
dir="$BLOODDOCKER_ROOT/containers/handoff"
(
    exec 9>"$dir/live.lock"
    flock -x 9
    touch "$dir/locked"
    for i in {1..500};do [[ -f "$dir/manual-stop" ]] && break;sleep .01;done
    test -f "$dir/manual-stop"
    sleep 2.7
    printf '0' >"$dir/exit"
) &
publisher=$!
for i in {1..100};do [[ -f "$dir/locked" ]] && break;sleep .01;done
test -f "$dir/locked"
"$bd" stop handoff
if [[ ! -f "$dir/exit" ]];then
    wait "$publisher"
    echo "stop returned before exit publication" >&2
    exit 1
fi
wait "$publisher"
test "$(state handoff)" = exited
"$bd" rm handoff
echo 'Managed stop waited for terminal state'
if "$bd" run -d --restart bad busybox true;then exit 1;fi
if "$bd" run --rm --restart always busybox true;then exit 1;fi
"$bd" run -d --name retry --restart=on-failure:2 busybox sh -c 'echo failed; exit 23'
test "$(timeout 15 "$bd" wait retry)" = 23
test "$("$bd" logs retry|grep -c failed)" = 3
"$bd" inspect retry | jq -e '.restarts==2 and .state=="exited" and .restart=="on-failure:2"'
"$bd" rm retry
"$bd" run -d --name recover --restart on-failure:4 busybox sh -c 'if ! test -e /first; then echo first; touch /first; exit 7; fi; echo recovered'
test "$(timeout 15 "$bd" wait recover)" = 0
test "$("$bd" logs recover)" = "$(printf 'first\nrecovered')"
"$bd" rm recover
"$bd" run -d --name backoff --restart always busybox sh -c 'echo retry; exit 1'
expect backoff restarting
"$bd" stop backoff
expect backoff exited
count=$("$bd" logs backoff|wc -l)
sleep .6
test "$count" = "$("$bd" logs backoff|wc -l)"
"$bd" rm backoff
start_api
client run -d --restart=on-failure:2 --name service busybox sh -c 'echo boot; exit 8'
test "$(client wait service)" = 8
client inspect service |jq -e '.[0].RestartCount==2 and .[0].HostConfig.RestartPolicy.MaximumRetryCount==2 and .[0].HostConfig.RestartPolicy.Name=="on-failure"'
client rm service
client run -d --restart=unless-stopped --name pausedjob busybox sleep 180
client run -d --restart=always --name restored busybox sh -c 'echo boot; exec sleep 180'
client stop pausedjob restored
stop_api
start_api
expect pausedjob exited
expect restored running
test "$(client logs restored|grep -c boot)" = 2
client rm -f pausedjob restored
cat > "$BLOODDOCKER_ROOT/project.json" <<'JSON'
{"name":"demo","services":{"service":{"image":"busybox","command":["sh","-c","echo crashed;exit 4"],"restart":"on-failure:1"}}}
JSON
"$bd" compose -f "$BLOODDOCKER_ROOT/project.json" up
test "$(timeout 12 "$bd" wait demo-service)" = 4
test "$("$bd" logs demo-service |wc -l)" = 2
"$bd" compose -f "$BLOODDOCKER_ROOT/project.json" down
test -z "$(ls -A "$BLOODDOCKER_ROOT/containers")"
echo 'Restart limits, success, retry cancellation, API recovery and Compose teardown passed'
