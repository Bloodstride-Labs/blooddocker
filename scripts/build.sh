#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case "$(blood --version)" in
  'blood 0.0.25 '*) ;;
  *) echo 'Use Blood 0.0.25' >&2; exit 1 ;;
esac
mkdir -p out
blood check
blood lint
blood test
BLOOD_CPU=generic blood build --release -o out/blooddocker
out/blooddocker version
(cd out && sha256sum blooddocker > SHA256SUMS)
