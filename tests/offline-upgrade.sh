#!/bin/bash
# Run in a disposable Linux VM or mapped rootless shell.
set -euo pipefail
test "$#" -eq 2
old=$(realpath "$1")
new=$(realpath "$2")
test -x "$old" && test -x "$new"
dir=$(mktemp -d /tmp/bd-upgrade.XXXXXXXX)
export BLOODDOCKER_ROOT="$dir/store"
cleanup() {
    set +e
    "$bin" stop checkout >/dev/null 2>&1
    "$bin" rm checkout >/dev/null 2>&1
    [[ $dir == /tmp/bd-upgrade.???????? ]] && rm -rf -- "$dir"
}
bin=$old
trap cleanup EXIT
"$old" bootstrap
"$old" volume create orders
"$old" create --name checkout --restart unless-stopped --read-only -v orders:/data \
    --health-cmd 'test -s /data/orders' busybox sh -ec \
    'echo order >>/data/orders; exec sleep 180'
for round in 1 2 3 4; do
    case $round in
        1|3) bin=$old ;;
        2|4) bin=$new ;;
    esac
    "$bin" version
    "$bin" start checkout
    for _ in $(seq 1 120); do
        if "$bin" inspect checkout | jq -e '.health=="healthy"' >/dev/null; then break; fi
        sleep .1
    done
    "$bin" inspect checkout | jq -e '.health=="healthy" and .restarts==0' >/dev/null
    test "$("$bin" exec checkout cat /data/orders | grep -c '^order$')" = "$round"
    "$bin" stop checkout
    # Earlier versions can return after removing the manager marker
    # while exit publication is still pending. Wait on those versions.
    if [[ $bin == "$old" ]]; then timeout 10 "$bin" wait checkout >/dev/null;fi
    "$bin" inspect checkout | jq -e '.pid==0 and .state=="exited"' >/dev/null
done
"$new" rm checkout
"$new" volume rm orders
test -z "$(ls -A "$BLOODDOCKER_ROOT/containers")"
test -z "$(ls -A "$BLOODDOCKER_ROOT/volumes")"
echo "Offline upgrade, rollback and re-upgrade preserved the retained workload and four records"
