#!/bin/bash
# Requires a disposable Linux VM with root and namespaces.
set -euo pipefail
test "$(id -u)" = 0
bd=$(realpath "$1")
test -x "$bd"
sandbox=$(mktemp -d /tmp/blooddocker-check.XXXXXXXX)
export BLOODDOCKER_ROOT="$sandbox/state"
mkdir -m 700 "$BLOODDOCKER_ROOT"
unset DOCKER_CONTEXT DOCKER_HOST
daemon=
cleanup() {
  set +e
  if [[ -n $daemon ]]; then
    kill "$daemon" 2>/dev/null
    wait "$daemon" 2>/dev/null
  fi
  for config in "$BLOODDOCKER_ROOT"/containers/*/config.json; do
    [ -f "$config" ] || continue
    name=$(basename "$(dirname "$config")")
    "$bd" kill "$name" >/dev/null 2>&1
  done
  if [[ $sandbox == /tmp/blooddocker-check.???????? && -d $sandbox ]]; then
    rm -rf -- "$sandbox"
  fi
}
trap cleanup EXIT
cd "$sandbox"
reject() {
  if "$@" >"$sandbox/rejected" 2>&1; then
    echo "Unexpected success for $1 $2" >&2
    exit 1
  fi
}
"$bd" version
"$bd" bootstrap busybox
test "$("$bd" run --rm --name solo -e EXAMPLE=success busybox sh -c 'echo "$EXAMPLE/$(hostname)/$$"')" = 'success/solo/1'
test "$("$bd" run --rm --user 1001 busybox id -u)" = 1001
"$bd" run --rm busybox sh -c 'grep -q "CapEff:.*0000000000000000" /proc/self/status &&
  grep -q "NoNewPrivs:.*1" /proc/self/status &&
  grep -q "Seccomp:.*2" /proc/self/status && test ! -e /lab'
"$bd" run --rm --read-only busybox sh -c '! touch /forbidden'
"$bd" run --rm busybox sh -c 'echo private > /file'
"$bd" run --rm busybox sh -c 'test ! -f /file'
"$bd" run --rm --name transient busybox sleep 20 &
once=$!
for i in {1..200}; do [[ -f "$BLOODDOCKER_ROOT/containers/transient/process" ]] && break; sleep .02; done
reject "$bd" rmi busybox
"$bd" kill transient
wait "$once" || test "$?" = 137
test ! -d "$BLOODDOCKER_ROOT/containers/transient"
reject "$bd" run --pull=never --rm -- unavailable:missing
reject "$bd" create --name ../invalid busybox
reject "$bd" run --rm --name noexec busybox /missing
reject "$bd" create --name noports -p 65536:80 busybox
reject "$bd" create --name badnet --network unknown busybox
reject "$bd" create --name dup -v missing:/outside busybox
"$bd" create --name kept busybox sh -c 'echo saved > /value; cat /value'
reject "$bd" create --name kept busybox true
"$bd" start kept
test "$("$bd" wait kept)" = 0
test "$("$bd" logs kept)" = saved
"$bd" commit kept result
"$bd" export kept fs.tar
tar -xOf fs.tar ./value | grep -q saved
# Hold the supervisor lock briefly *after* the exit file is visible.
# Removal must stop at the lock and then succeed without another command.
python3 - "$bd" "$BLOODDOCKER_ROOT/containers/kept/live.lock" <<'PY'
import fcntl
import subprocess
import sys
import time

with open(sys.argv[2], "r+") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    remove = subprocess.Popen([sys.argv[1], "rm", "kept"])
    time.sleep(.25)
    assert remove.poll() is None, "removal ignored or failed on a finishing supervisor"
assert remove.wait(5) == 0
PY
for i in {1..8}; do
  "$bd" run -d --name quick busybox true >/dev/null
  test "$("$bd" wait quick)" = 0
  "$bd" rm quick >/dev/null
done
"$bd" tag result transfer
"$bd" save -o transfer.tar transfer
"$bd" rmi transfer
"$bd" load -i transfer.tar
test "$("$bd" run --rm transfer cat /value)" = saved
mkdir input
printf 'FROM busybox\nWORKDIR /work\nENV MODE=build\nCOPY note .\nRUN cp note result\nCMD ["sh","-c","cat result; echo $MODE"]\n' > input/Dockerfile
echo built > input/note
"$bd" build -t built:v1 input
test "$("$bd" run --rm built:v1)" = "$(printf 'built\nbuild')"
printf 'FROM busybox\nCOPY ../fs.tar /bad\n' > input/Dockerfile
reject "$bd" build -t unsafe input
printf 'FROM busybox\nRUN exit 9\n' > input/Dockerfile
reject "$bd" build -t failed input
! "$bd" images | grep -q '^failed'
cat > input/Dockerfile <<'DOCKERFILE'
from busybox as Builder
WORKDIR /work
ENV MODE=builder
COPY note .
RUN mkdir output && cp note output/file
FROM builder AS checked
RUN test "$(cat output/file)" = built && echo "$MODE" > /work/verified
FROM busybox
COPY --from=0 /work/output /app
COPY --from=CHECKED /work/verified /app/
CMD ["sh","-c","test -z \"$MODE\" && test ! -f /work/note && cat /app/file /app/verified"]
DOCKERFILE
"$bd" build -t isolated input
test "$("$bd" run --rm isolated)" = "$(printf 'built\nbuilder')"
"$bd" build --target BUILDER -t intermediate input
test "$("$bd" run --rm intermediate sh -c 'test ! -f verified && cat note')" = built
reject "$bd" build -t no-target --target missing input
printf 'FROM busybox AS x\nFROM scratch\nCOPY --from=missing /bin/busybox /app\n' > input/Dockerfile
reject "$bd" build -t badref input
printf 'FROM busybox AS x\nFROM scratch\nCOPY --from=x ../../missing /app\n' > input/Dockerfile
reject "$bd" build -t outside input
printf 'FROM busybox AS x\nFROM busybox AS X\n' > input/Dockerfile
reject "$bd" build -t duplicate input
printf 'FROM busybox AS x\nFROM scratch\nCOPY --from=x /bin/busybox /busybox\nENTRYPOINT ["/busybox","true"]\n' > input/Dockerfile
"$bd" build -t tiny input
"$bd" run --rm tiny
test -z "$(ls -A "$BLOODDOCKER_ROOT/tmp")"
echo 'Image, multi-stage build and isolation checks passed'

cat > compose.yaml <<'YAML'
name: check
services:
  first:
    image: busybox
    volumes: ["work:/data"]
    environment:
      KEY: "first"
    command: ["sh","-c","echo $KEY >/data/key; exec sleep 120"]
  second:
    image: busybox
    command: ["sleep","120"]
volumes:
  work: {}
YAML
"$bd" compose up
"$bd" compose ps | grep -q 'check-second'
reject "$bd" volume rm work
"$bd" exec check-first cat /data/key | grep -q first
"$bd" compose down
"$bd" compose up
"$bd" compose down
"$bd" run --rm -v work:/work:ro busybox sh -c 'test "$(cat /work/key)" = first && ! touch /work/fail'
"$bd" volume rm work
echo 'Project and volume checks passed'

if test -f /sys/fs/cgroup/cgroup.controllers &&
   grep -qw memory /sys/fs/cgroup/cgroup.subtree_control &&
   grep -qw cpu /sys/fs/cgroup/cgroup.subtree_control &&
   grep -qw pids /sys/fs/cgroup/cgroup.subtree_control; then
  "$bd" run --name limited -d --cpus 0.5 --memory 64m --pids-limit 12 busybox sleep 60
  pid=$("$bd" inspect limited | jq -er .pid)
  cg="/sys/fs/cgroup/blooddocker-$pid"
  test "$(cat "$cg/memory.max")" = 67108864
  test "$(cat "$cg/cpu.max")" = '50000 100000'
  test "$(cat "$cg/pids.max")" = 12
  "$bd" stats limited | grep -q 'memory.current'
  "$bd" pause limited
  "$bd" inspect limited | jq -e '.state=="paused"' >/dev/null
  "$bd" unpause limited
  "$bd" kill limited
  test "$("$bd" wait limited)" = 137
  "$bd" rm limited
  test ! -e "$cg"
  echo 'cgroup v2 limits and cleanup passed'
else
  echo 'Skipped cgroup limits because controllers are unavailable'
fi

"$bd" serve > "$sandbox/daemon.log" 2>&1 &
daemon=$!
for i in {1..100}; do
  [[ -S $BLOODDOCKER_ROOT/engine.sock ]] && break
  sleep .05
done
sock=$BLOODDOCKER_ROOT/engine.sock
test -S "$sock"
test "$(curl --silent --show-error --fail --unix-socket "$sock" http://localhost/_ping)" = OK
client() {
  timeout -k 2 20 docker --host "unix://$sock" "$@"
}
python3 - "$sock" <<'PY'
import http.client, socket, sys
conn = http.client.HTTPConnection("localhost", timeout=5)
conn.sock = socket.socket(socket.AF_UNIX)
conn.sock.settimeout(5)
conn.sock.connect(sys.argv[1])
original = conn.sock
for path in ["/_ping", "/version", "/containers/json?all=1", "/images/json"]:
    conn.request("GET", path)
    response = conn.getresponse()
    assert response.status == 200 and response.read()
    assert conn.sock is original
conn.close()
PY
client version --format '{{.Server.Version}}' | grep -q '0.5.6'
client image ls --format '{{.Repository}}' | grep -q busybox
test "$(client run --rm docker.io/library/busybox:latest echo normalized)" = normalized
client create --name batch busybox echo batch-result
client start batch
test "$(client wait batch)" = 0
test "$(client logs batch)" = batch-result
test "$(client inspect --format '{{.State.Status}}' batch)" = exited
python3 - "$bd" "$sock" "$BLOODDOCKER_ROOT/containers/batch/log" <<'PY'
from pathlib import Path
import subprocess, sys
bd, sock, logfile = sys.argv[1:]
for data in [b"", b"one\n\ntwo\n", b"first\n"+b"x"*65545+b"\nlast", b"end"]:
    Path(logfile).write_bytes(data)
    for n in [0,1,2,99]:
        tail = b"".join(data.splitlines(True)[-n:]) if n else b""
        for prefix in [[bd], ["docker", "--host", "unix://"+sock]]:
            result = subprocess.check_output(prefix+["logs","--tail",str(n),"batch"])
            assert result == tail, (prefix,n,len(result),len(tail))
PY
reject "$bd" logs --tail invalid batch
client rm batch
for i in {1..5}; do
  test "$(client run --rm --name attached busybox echo attached-result)" = attached-result
  test ! -e "$BLOODDOCKER_ROOT/containers/attached/config.json"
done
client volume create api-data
client volume inspect api-data | jq -e '.[0].Name=="api-data"' >/dev/null
client volume rm api-data
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
client run -d --name web -p "127.0.0.1:$port:8080" busybox sh -c 'echo connected > index.html; exec httpd -f -p 8080'
client ps --format '{{.Names}}' | grep -q '^web$'
test "$(client exec web hostname)" = web
test "$(client port web 8080)" = "127.0.0.1:$port"
test "$(curl -fsS --retry 3 --retry-connrefused --max-time 4 "http://127.0.0.1:$port/")" = connected
test "$("$bd" run --rm --network container:web busybox wget -qO- http://127.0.0.1:8080/)" = connected
client rm -f web
echo 'Unix socket, Docker client and TCP forwarding passed'
for tool in "$bd" client; do
  for i in {1..4}; do
    "$tool" run -d --name stop-now busybox sleep 120 >/dev/null
    "$tool" kill stop-now >/dev/null
    "$bd" inspect stop-now | jq -e '.pid == 0 and .state == "exited"' >/dev/null
    test "$(cat "$BLOODDOCKER_ROOT/containers/stop-now/exit")" = 137
    "$tool" rm stop-now >/dev/null
  done
done
echo 'Native and Docker immediate inspect and removal after kill passed'
