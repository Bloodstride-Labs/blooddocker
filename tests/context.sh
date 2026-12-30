#!/bin/bash
set -euo pipefail
bd=$(realpath "$1")
work=$(mktemp -d /tmp/bd-context.XXXXXXXX)
export BLOODDOCKER_ROOT=$work/store
trap '[[ $work == /tmp/bd-context.???????? ]] && rm -rf -- "$work"' EXIT
cd "$work"
"$bd" bootstrap
mkdir -p demo/{.git,logs/public,build/a/b,nested}
printf 'FROM busybox\nCOPY . /src\n' > demo/Dockerfile
echo wanted >demo/logs/public/report.txt
echo wanted >demo/nested/keep.md
for f in .env .git/config logs/private.log logs/public/bad.txt root.tmp nested/test.tmp build/a/b/junk; do echo excluded > "demo/$f";done
cat >demo/.dockerignore <<'RULES'
.env
.git
logs
!logs/public/*.txt
logs/public/bad.txt
**/*.tmp
build/**/junk
RULES
"$bd" build -t filtered demo
"$bd" run --rm filtered sh -ec '
  cd /src
  test "$(cat logs/public/report.txt)" = wanted
  test "$(cat nested/keep.md)" = wanted
  test "$(find . -type f | wc -l)" = 2
'
printf 'FROM busybox\nCOPY nested/test.tmp /file\n' > demo/Dockerfile
if "$bd" build -t excluded demo;then exit 1;fi
ln -s nested/test.tmp demo/alias
printf 'FROM busybox\nCOPY alias /file\n' > demo/Dockerfile
if "$bd" build -t symlink demo;then exit 1;fi
printf 'FROM busybox\nCOPY nested/keep.md /file\n' > demo/Dockerfile
echo '**/keep.md' > demo/Dockerfile.dockerignore
if "$bd" build -t override demo;then exit 1;fi
echo 'bad[syntax]' > demo/Dockerfile.dockerignore
if "$bd" build -t unsupported demo;then exit 1;fi
echo 'Context, direct COPY, symlink, precedence, exception and rejection checks passed'
