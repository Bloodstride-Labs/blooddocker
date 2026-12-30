#!/bin/bash
set -eu
bd=$(realpath "$1")
export BLOODDOCKER_ROOT=$(mktemp -d /tmp/bd-network.XXXXXXXX)
cleanup() {
  set +e
  "$bd" kill private >/dev/null 2>&1
  [[ $BLOODDOCKER_ROOT == /tmp/bd-network.???????? ]] && rm -rf -- "$BLOODDOCKER_ROOT"
}
trap cleanup EXIT
"$bd" bootstrap
"$bd" run --rm busybox sh -c 'test ! -e /etc/resolv.conf && ! ip link show tap0 2>/dev/null'
"$bd" run -d --network slirp --read-only --user 1001 --name private busybox sleep 60
"$bd" exec private grep -q '10.0.2.3' /etc/resolv.conf
"$bd" exec private ip addr show tap0 |grep '10.0.2.100'
timeout 10 "$bd" exec private nslookup example.com | grep -i example.com
"$bd" stop private
"$bd" rm private
echo 'Optional user-mode network and DNS passed'
