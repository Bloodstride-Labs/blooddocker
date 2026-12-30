#!/bin/sh
set -eu
if [ "$(id -u)" = 0 ]; then
  echo "Run the desktop from an unprivileged login with sudo access." >&2
  exit 1
fi
if [ "${1:-}" = --rootless ]; then
  export BLOODDOCKER_DESKTOP_ROOTLESS=1
  exec /usr/lib/blooddocker/desktop
fi
unset BLOODDOCKER_DESKTOP_ROOTLESS
echo "Blooddocker needs administrator access in this disposable VM."
echo "Only use images and programs you trust. Keep this terminal open."
sudo -v
exec /usr/lib/blooddocker/desktop
