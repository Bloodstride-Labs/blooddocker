#!/bin/sh
# Run only under guest-init.sh in the private VM.
set -eu
test "$(id -u)" = 1000
export BLOODDOCKER_ROOT=/home/tester/store
test "$phase" = first || test "$phase" = second
# Use one mapped session for all operations on each boot.
printf 'phase=%s\n' "$phase" > /home/tester/check.sh
cat >> /home/tester/check.sh <<'EOF'
set -eu
bd=/usr/bin/blooddocker
test "$(id -u)" = 0
boot=$(cat /proc/sys/kernel/random/boot_id)
if [ "$phase" = first ]; then
    "$bd" bootstrap
    "$bd" volume create records
    "$bd" run -d --name cart --restart always --read-only -v records:/data \
        --health-cmd 'test -s /data/starts' busybox sh -ec 'echo started >>/data/starts; exec sleep 360'
    "$bd" run -d --name enabled --restart unless-stopped busybox sleep 360
    "$bd" run -d --name disabled --restart unless-stopped busybox sleep 360
    "$bd" stop disabled
    "$bd" run -d --name manual busybox sleep 360
    echo "$boot" > /home/tester/boot
else
    test "$boot" != "$(cat /home/tester/boot)"
    "$bd" serve &
    server=$!
    for i in $(seq 1 300); do
        if "$bd" inspect enabled | grep -q '"state":"running"'; then break; fi
        sleep .1
    done
fi
for i in $(seq 1 300); do
    if "$bd" inspect cart | grep -q '"health":"healthy"'; then break; fi
    sleep .1
done
"$bd" inspect cart | grep -q '"health":"healthy"'
"$bd" inspect enabled | grep -q '"state":"running"'
"$bd" inspect disabled | grep -q '"pid":0'
if [ "$phase" = first ]; then
    test "$("$bd" exec cart cat /data/starts)" = started
    # Flush the fixture so this is a restart-policy test, not an assertion
    # that unflushed application data is durable.
    sync
    echo "READY FOR POWER CUT"
    sleep 180
    exit 1
fi
"$bd" inspect manual | grep -q '"pid":0'
test "$("$bd" exec cart cat /data/starts)" = "$(printf 'started\nstarted')"
"$bd" exec enabled true
for c in enabled cart;do "$bd" stop "$c";done
for c in enabled cart manual disabled;do "$bd" rm "$c";done
"$bd" volume rm records
kill "$server"
wait "$server" || true
echo "Healthy service restored exactly once and stopped workloads stayed down"
EOF
blooddocker rootless shell </home/tester/check.sh
