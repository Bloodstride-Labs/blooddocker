#!/bin/bash
# Run in a disposable Linux guest. Never fill the machine's real storage.
set -euo pipefail
bd=$(realpath "$1")
if [[ ${2:-} != --isolated ]];then
    exec unshare -m --propagation private bash "$0" "$bd" --isolated
fi
temp=$(mktemp -d /tmp/bd-space.XXXXXXXX)
export BLOODDOCKER_ROOT="$temp/store"
base=$BLOODDOCKER_ROOT
cleanup(){
    set +e
    umount "$base/by-id" 2>/dev/null
    umount "$base" 2>/dev/null
    [[ $temp == /tmp/bd-space.???????? ]] && rmdir "$base" "$temp"
}
trap cleanup EXIT
mkdir -m 700 "$base"
mount -t tmpfs -o size=32m,mode=0700 tmpfs "$base"
"$bd" bootstrap
"$bd" volume create orders
printf 'committed\n' >"$base/volumes/orders/receipt"
before=$(sha256sum "$base/images/busybox=latest/rootfs/bin/busybox")
check_orders(){
    test "$(sha256sum "$base/images/busybox=latest/rootfs/bin/busybox")" = "$before"
    test "$(cat "$base/volumes/orders/receipt")" = committed
    test -s "$base/images/busybox=latest/config.json"
    test -z "$(ls -A "$base/containers")"
    test -z "$(ls -A "$base/tmp")"
}
# Fill a tiny disposable ID index. Inode creation is possible but even
# one byte of data must fail. Do not leave an empty index record.
mount -t tmpfs -o size=4096,mode=0700 tmpfs "$base/by-id"
dd if=/dev/zero of="$base/by-id/full" bs=4096 count=1 status=none
if "$bd" create --name customer -v orders:/data busybox true;then exit 1;fi
test "$(ls -A "$base/by-id")" = full || { echo 'Partial ID record after ENOSPC' >&2;exit 1; }
check_orders
umount "$base/by-id"

# Exhaust space while copying a retained root filesystem and an image.
# Bound the write even if the test fixture is changed.
if dd if=/dev/zero of="$base/fixture" bs=1M count=33 status=none 2>/dev/null;then exit 1;fi
if "$bd" create --name customer -v orders:/data busybox true;then exit 1;fi
if "$bd" bootstrap extra;then exit 1;fi
test ! -e "$base/images/extra=latest"
test -z "$(ls -A "$base/by-id")"
check_orders
rm "$base/fixture"
"$bd" create --name customer -v orders:/data busybox true
if "$bd" volume rm orders;then exit 1;fi
"$bd" rm customer
"$bd" bootstrap extra
"$bd" rmi extra
check_orders
"$bd" volume rm orders
echo 'Index exhaustion, failed copies, retained data, reference checks and retries passed'
