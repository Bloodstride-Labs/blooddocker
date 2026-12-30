#!/bin/bash
# Only localhost. Credentials, the test CA and the registry vanish on exit.
set -euo pipefail
bd=$(realpath "$1")
home=$(mktemp -d /tmp/bd-hub.XXXXXXXX)
export BLOODDOCKER_ROOT="$home/store"
port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
host="127.0.0.1:$port"
remote="$host/team/demo:checked"
pid=
cleanup() {
  if [[ -n $pid ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" || true;fi
  [[ $home == /tmp/bd-hub.???????? ]] && rm -rf -- "$home"
}
trap cleanup EXIT
cd "$home"
umask 077
openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out test.crt -days 1 -subj /CN=localhost -addext "subjectAltName=IP:127.0.0.1" 2>/dev/null
secret=$(openssl rand -hex 20)
printf '%s\n' "$secret" | htpasswd -iBc passwords testuser >/dev/null 2>&1
cat > config.yml <<EOF
version: 0.1
storage:
  filesystem:
    rootdirectory: $home/registry
http:
  addr: $host
  tls:
    certificate: $home/test.crt
    key: $home/key.pem
auth:
  htpasswd:
    realm: local
    path: $home/passwords
EOF
"${2:-docker-registry}" serve config.yml >reg-output 2>&1 &
pid=$!
for i in {1..80}; do
  if [[ $(curl -s --cacert test.crt -o /dev/null -w "%{http_code}" "https://$host/v2/" || true) == 401 ]]; then break;fi
  sleep .1
done
kill -0 "$pid"
"$bd" bootstrap
if printf '%s\n' "$secret" | "$bd" login "$host" --username testuser --password-stdin >/dev/null 2>&1; then echo 'Untrusted certificate accepted';exit 1;fi
certs="$BLOODDOCKER_ROOT/registry/certs/$host"
mkdir -p "$certs"
cp test.crt "$certs/ca.crt"
printf '%s\n' "$secret" | "$bd" login "$host" --username testuser --password-stdin
unset secret
test "$(stat -c %a "$BLOODDOCKER_ROOT/registry/auth.json")" = 600
"$bd" push busybox "$remote"
"$bd" fetch "$remote" restored:v1
test "$("$bd" run --rm --pull=never restored:v1 echo recovered)" = recovered
"$bd" logout "$host"
if "$bd" fetch "$remote" logged-out >/dev/null 2>&1; then exit 1;fi
test ! -e "$BLOODDOCKER_ROOT/images/logged-out=latest"
echo 'TLS, authenticated push and pull, execution and logout passed'
