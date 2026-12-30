"""Keep active jobs and current status while removing outdated records."""

import contextlib
import fcntl
import http.client
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path


class Local(http.client.HTTPConnection):
    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.settimeout(5)
        self.sock.connect(str(address))


def request(method, url, body, status):
    with contextlib.closing(Local("localhost", timeout=5)) as conn:
        conn.request(method, url, body)
        r = conn.getresponse()
        assert r.status == status, (r.status, url)
        return json.loads(r.read())


with tempfile.TemporaryDirectory(prefix="bd-gc-") as tmp:
    root = Path(tmp)
    binary = str(Path(sys.argv[1]).resolve(strict=True))
    os.environ["BLOODDOCKER_ROOT"] = tmp
    os.environ["DOCKER_CONFIG"] = str(root / "config")
    os.environ.pop("DOCKER_CONTEXT", None)
    os.environ.pop("DOCKER_HOST", None)
    address = root / "engine.sock"

    def docker(*args):
        return subprocess.check_output(
            ["docker", "--host", "unix://" + str(address), *args], timeout=10
        )

    subprocess.run([binary, "bootstrap"], check=True)
    server = subprocess.Popen([binary, "serve"])
    try:
        for _ in range(100):
            if address.is_socket():
                break
            time.sleep(0.02)
        name = "service"
        identity = (
            docker("run", "-d", "--name", name, "busybox", "sleep", "90")
            .strip()
            .decode()
        )
        records = root / "tmp" / ("exec-" + identity[:32])
        docker("exec", name, "true")
        (old,) = records.glob("*.status")
        docker("exec", name, "true")
        (fresh,) = [p for p in records.glob("*.status") if p != old]

        def ticket():
            key = request(
                "POST", "/containers/service/exec", json.dumps({"Cmd": ["true"]}), 201
            )["Id"]
            return records / key

        unused = ticket()
        busy = ticket()
        # Set mtimes instead of sleeping through the five-minute TTL.
        with busy.open("rb") as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            for p in [old, unused, busy]:
                os.utime(p, (1, 1))
            for _ in range(160):
                if not old.exists() and not unused.exists():
                    break
                time.sleep(0.1)
            assert not old.exists() and not old.with_suffix("").exists()
            assert not unused.exists()
            assert busy.exists()
            assert (
                request("GET", "/exec/" + fresh.stem + "/json", None, 200)["ExitCode"]
                == 0
            )
            request("GET", "/exec/" + old.stem + "/json", None, 404)
        assert docker("exec", name, "echo", "after").strip() == b"after"
        docker("rm", "-f", name)
        assert not records.exists()
        print("Expired jobs reclaimed. Active and recent requests survived.")
    finally:
        if (root / "containers/service").is_dir():
            subprocess.run([binary, "kill", "service"], timeout=5, check=False)
        server.terminate()
        server.wait(5)
