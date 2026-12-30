#!/bin/sh
# Executed only inside the offline QEMU fixture.
set -eu
test -f /delegated-fixture && test "$(id -u)" = 1000 || exit 1
bd=/usr/bin/blooddocker
export BLOODDOCKER_ROOT=/home/tester/store
if [ "${1:-}" = withdrawn ];then
    if "$bd" rootless run --rm --memory 64m -v proof:/data busybox touch /data/unlimited; then
        echo 'Loss of delegation must prevent the requested workload'
        exit 1
    fi
    test ! -e "$BLOODDOCKER_ROOT/volumes/proof/unlimited"
    "$bd" rootless run --rm -v proof:/data busybox touch /data/ordinary
    test -e "$BLOODDOCKER_ROOT/volumes/proof/ordinary"
    "$bd" rootless volume rm proof
    echo 'Loss of delegation refused resource-limited startup before exec'
    exit
fi
"$bd" rootless bootstrap
"$bd" rootless volume create proof
"$bd" rootless shell <<'TEST'
set -eu
bd=/usr/bin/blooddocker
"$bd" run --name limited -d --cpus 0.5 --memory 64m --pids-limit 12 busybox sleep 180
pid=$(cut -d' ' -f1 "$BLOODDOCKER_ROOT/containers/limited/process")
cg="/sys/fs/cgroup/blooddocker-$pid"
test "$(cat "$cg/memory.max")" = 67108864
test "$(cat "$cg/pids.max")" = 12
test "$(cat "$cg/cpu.max")" = "50000 100000"
"$bd" exec limited sh -ec 'grep -q blooddocker /proc/self/cgroup'
"$bd" stats limited | grep -q 'memory.current'
"$bd" pause limited
"$bd" unpause limited
"$bd" kill limited
test "$("$bd" wait limited)" = 137
"$bd" rm limited
test ! -e "$cg"

# A one-process budget leaves no slot for the exec child.
"$bd" run --name single -d --pids-limit 1 -v proof:/data busybox sleep 180
pid=$(cut -d' ' -f1 "$BLOODDOCKER_ROOT/containers/single/process")
cg="/sys/fs/cgroup/blooddocker-$pid"
if "$bd" exec single touch /data/unexpected; then exit 1; fi
test ! -e "$BLOODDOCKER_ROOT/volumes/proof/unexpected"
test "$(cat "$cg/pids.current")" = 1
grep -Eq '^max [1-9]' "$cg/pids.events"
"$bd" kill single
test "$("$bd" wait single)" = 137
"$bd" rm single
test ! -e "$cg"
echo 'Delegation, resource values, exec membership, PID denial and cleanup passed'
TEST
