"""Run in a disposable VM. A non-root caller uses the rootless launcher."""

import contextlib
import http.client
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

binary = str(Path(sys.argv[1]).resolve(strict=True))
engine = [binary] if os.getuid() == 0 else [binary, "rootless"]


class Local(http.client.HTTPConnection):
    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.settimeout(8)
        self.sock.connect(str(address))


def call(method, path, data=None, expected=200):
    with contextlib.closing(Local("localhost")) as c:
        c.request(method, path, None if data is None else json.dumps(data))
        result = c.getresponse()
        content = result.read()
        assert result.status == expected, (path, result.status, content[:200])
        return content


def create(name):
    payload = {
        "Image": "busybox",
        "AttachStdout": True,
        "AttachStderr": True,
        "Cmd": ["sh", "-c", "echo ran; exec sleep 30"],
        "HostConfig": {"NetworkMode": "none", "AutoRemove": True},
    }
    return json.loads(call("POST", "/containers/create?name=" + name, payload, 201))[
        "Id"
    ]


def assert_created(identity, name):
    state = json.loads(call("GET", "/containers/" + identity + "/json"))["State"]
    assert state["Status"] == "created" and state["Pid"] == 0, state
    assert not (root / "containers" / name / "log").exists()
    assert not (root / "containers" / name / "process").exists()


with tempfile.TemporaryDirectory(prefix="staged-") as tmp:
    root = Path(tmp) / "store"
    address = root / "engine.sock"
    os.environ["BLOODDOCKER_ROOT"] = str(root)
    subprocess.run([*engine, "bootstrap"], check=True)
    daemon = subprocess.Popen([*engine, "serve"])
    active = []
    try:
        for _ in range(150):
            if address.is_socket():
                break
            time.sleep(0.03)
        for i in range(12):
            name = f"standby-{i}"
            ident = create(name)
            active.append(ident)
            assert_created(ident, name)
        assert len(list((root / "containers").glob("*/start.sock"))) <= 8
        for ident in active[1:]:
            call("DELETE", "/containers/" + ident, expected=204)
        active = active[:1]
        time.sleep(2)
        ident = active[0]
        assert_created(ident, "standby-0")
        assert not list((root / "containers").glob("*/start.sock"))
        call("POST", "/containers/" + ident + "/start", expected=204)
        for _ in range(100):
            if b"ran" in call("GET", "/containers/" + ident + "/logs?stdout=1"):
                break
            time.sleep(0.01)
        else:
            raise AssertionError("start after timeout failed")
        call("DELETE", "/containers/" + ident + "?force=1", expected=204)
        active.clear()
        for _ in range(12):
            ident = create("reused")
            active.append(ident)
            call("DELETE", "/containers/" + ident, expected=204)
            active.clear()
        assert not list((root / "containers").iterdir())
        assert not list((root / "tmp").iterdir())
        assert not list((root / "by-id").iterdir())
        print(
            "Lifecycle staging, cancellation, timeout, eight-slot bound, fallback and reuse passed"
        )
    finally:
        for ident in active:
            with contextlib.suppress(
                OSError, AssertionError, http.client.HTTPException
            ):
                call("DELETE", "/containers/" + ident + "?force=1", expected=204)
        daemon.terminate()
        daemon.wait(5)
