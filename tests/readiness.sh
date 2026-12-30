#!/bin/bash
set -euo pipefail
bd=$(realpath "$1")
sandbox=$(mktemp -d /tmp/bd-order.XXXXXXXX)
export BLOODDOCKER_ROOT="$sandbox/store"
cd "$sandbox"
cleanup() {
  set +e
  for file in *.json; do
    [[ -f $file ]] && "$bd" compose -f "$file" down >/dev/null 2>&1
  done
  [[ $sandbox == /tmp/bd-order.???????? ]] && rm -rf -- "$sandbox"
}
trap cleanup EXIT
"$bd" bootstrap
cat > ok.json <<'EOF'
{"name":"checks","services":{
  "client":{"image":"busybox","command":["sleep","90"],"depends_on":{"server":{"condition":"service_healthy"}}},
  "server":{"image":"busybox","command":["sh","-c","sleep 1; touch /ready; exec sleep 90"],"healthcheck":{"test":["CMD-SHELL","test -f /ready"],"timeout":"2s","interval":"1s","retries":5},"depends_on":{"setup":{"condition":"service_completed_successfully"}}},
  "setup":{"image":"busybox","command":["true"]}
}}
EOF
"$bd" compose -f ok.json up
"$bd" exec checks-server test -f /ready
"$bd" exec checks-client true
"$bd" inspect checks-server | jq -e '.health=="healthy"' >/dev/null
"$bd" exec checks-server rm /ready
for i in $(seq 1 150);do
  if "$bd" inspect checks-server | jq -e '.health=="unhealthy"' >/dev/null;then break;fi
  sleep .1
done
"$bd" inspect checks-server | jq -e '.health=="unhealthy"' >/dev/null
"$bd" exec checks-client true
order=$("$bd" compose -f ok.json down)
test "$order" = "$(printf 'checks-client\nchecks-server\nchecks-setup')"
cat > fail.json <<'EOF'
{"name":"bad","services":{
  "client":{"image":"busybox","depends_on":{"db":{"condition":"service_healthy"}}},
  "db":{"image":"busybox","command":["sleep","90"],"healthcheck":{"test":["CMD","sleep","60"],"timeout":"1s","retries":1}}
}}
EOF
if timeout 10 "$bd" compose -f fail.json up > failure 2>&1; then exit 1;fi
grep -q 'readiness check failed' failure
test ! -e "$BLOODDOCKER_ROOT/containers/bad-client"
"$bd" exec bad-db true
"$bd" compose -f fail.json down
printf '%s\n' '{"name":"loop","services":{"a":{"depends_on":["b"]},"b":{"depends_on":["a"]}}}' > cycle.json
if "$bd" compose -f cycle.json up > failure 2>&1;then exit 1;fi
grep -q 'cycle' failure
test -z "$(ls -A "$BLOODDOCKER_ROOT/containers")"
echo 'Dependency ordering, health, timeout, cycle and teardown passed'
