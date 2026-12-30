#!/bin/bash
set -euo pipefail
bd=$(realpath "$1")
export BLOODDOCKER_ROOT=$(mktemp -d /tmp/blooddocker-registry.XXXXXXXX)
cleanup() {
  [[ $BLOODDOCKER_ROOT == /tmp/blooddocker-registry.???????? ]] && rm -rf -- "$BLOODDOCKER_ROOT"
}
trap cleanup EXIT
"$bd" pull alpine:3.21
"$bd" run --rm alpine:3.21 cat /etc/alpine-release | grep '^3\.21\.'
echo 'Registry check passed'
