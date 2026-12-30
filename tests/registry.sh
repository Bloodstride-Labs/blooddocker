#!/bin/bash
set -euo pipefail
bd=$(realpath "$1")
export BLOODDOCKER_ROOT=$(mktemp -d /tmp/blooddocker-registry.XXXXXXXX)
daemon=
cleanup() {
  if [[ -n $daemon ]]; then
    kill "$daemon" 2>/dev/null || true
    wait "$daemon" || true
  fi
  [[ $BLOODDOCKER_ROOT == /tmp/blooddocker-registry.???????? ]] && rm -rf -- "$BLOODDOCKER_ROOT"
}
trap cleanup EXIT
"$bd" pull alpine:3.21
"$bd" run --rm alpine:3.21 cat /etc/alpine-release | grep '^3\.21\.'
# Exercise a fresh pull through the stock Docker CLI with no saved auth.
if command -v docker >/dev/null; then
  unset DOCKER_CONTEXT DOCKER_HOST
  export DOCKER_CONFIG="$BLOODDOCKER_ROOT/client-config"
  mkdir -m 700 "$DOCKER_CONFIG"
  "$bd" serve > "$BLOODDOCKER_ROOT/test-output" 2>&1 &
  daemon=$!
  sock=$BLOODDOCKER_ROOT/engine.sock
  for i in {1..100}; do
    [[ -S $sock ]] && break
    sleep .05
  done
  test -S "$sock"
  client() { timeout 120 docker --host "unix://$sock" "$@"; }
  client pull hello-world:latest
  client run --rm --name hello hello-world:latest | grep -F 'Hello from Docker!'
  "$bd" run --rm docker.io/library/hello-world | grep -F 'Hello from Docker!'
  echo 'Docker CLI Hub pull and alias checks passed'
fi
echo 'Registry check passed'
