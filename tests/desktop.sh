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
  trap "kill $app 2>/dev/null || true" EXIT
  sleep 2
  kill -0 "$app"
  xwininfo -root -tree | grep "Blooddocker Desktop"
'
