#!/bin/bash
set -eu
export BLOODDOCKER_ROOT=$(mktemp -d /tmp/bd-window.XXXXXXXX)
trap '[[ $BLOODDOCKER_ROOT == /tmp/bd-window.???????? ]] && rm -rf -- "$BLOODDOCKER_ROOT"' EXIT
export NO_AT_BRIDGE=1
/usr/bin/blooddocker bootstrap
/usr/bin/blooddocker create --name demo busybox true
xvfb-run -a bash -ec '
  /usr/lib/blooddocker/desktop &
  app=$!
  cleanup_app() {
    kill "$app" 2>/dev/null || true
    wait "$app" 2>/dev/null || true
  }
  trap cleanup_app EXIT
  for attempt in {1..150}; do
    kill -0 "$app"
    if xwininfo -root -tree | grep "Blooddocker Desktop"; then exit 0;fi
    sleep .1
  done
  echo "No desktop window within the startup budget" >&2
  exit 1
'
