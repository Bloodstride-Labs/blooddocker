#!/bin/bash
set -euo pipefail
bd=$(realpath "$1")
export BLOODDOCKER_ROOT=$(mktemp -d /tmp/blooddocker-sample.XXXXXXXX)
cleanup() {
  set +e
  "$bd" compose -f examples/compose.yaml down
  [[ $BLOODDOCKER_ROOT == /tmp/blooddocker-sample.???????? ]] && rm -rf -- "$BLOODDOCKER_ROOT"
}
trap cleanup EXIT
"$bd" bootstrap
"$bd" build -t landing examples/web
"$bd" compose -f examples/compose.yaml up --wait
"$bd" compose -f examples/compose.yaml ps
test "$("$bd" exec demo-web id -u)" = 1001
curl --max-time 6 --retry 3 --retry-connrefused -fsS http://127.0.0.1:18080/ | grep -q 'Running in Blooddocker'
"$bd" exec demo-counter cat /data/starts
echo 'Sample services passed'
