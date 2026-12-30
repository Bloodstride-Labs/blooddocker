"""A stalled log reader and a disconnected observer must release API workers."""

import os
import socket
import subprocess
import sys
import tempfile
import time
from contextlib import closing
from pathlib import Path


def wait(predicate, timeout=10):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if predicate():
            return
        time.sleep(0.05)
    raise TimeoutError(f"timed out waiting for {predicate.__name__}")


def run(root):
    env = dict(os.environ, BLOODDOCKER_ROOT=str(root))
    path = root / "engine.sock"
    binary = Path(sys.argv[1]).resolve(strict=True)

    def bd(*args):
        return subprocess.check_output([binary, *args], env=env, timeout=30)

    def request(method, endpoint):
        stream = socket.socket(socket.AF_UNIX)
        stream.settimeout(10)
        stream.connect(str(path))
        stream.sendall(
            f"{method} {endpoint} HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".encode()
        )
        headers = b""
        while b"\r\n\r\n" not in headers:
            buf = stream.recv(1)
            assert buf and len(headers) < 4096
            headers += buf
        assert headers.startswith((b"HTTP/1.1 200", b"HTTP/1.1 101")), headers
        return stream

    bd("bootstrap")
    bd("run", "-d", "--name", "quiet", "busybox", "sleep", "180")
    bd(
        "run",
        "-d",
        "--name",
        "bulk",
        "busybox",
        "sh",
        "-ec",
        "head -c 4194304 /dev/zero",
    )
    assert bd("wait", "bulk").strip() == b"0"
    assert (root / "containers/bulk/log").stat().st_size == 4194304
    proc = subprocess.Popen([binary, "serve"], env=env)

    def workers():
        return Path(f"/proc/{proc.pid}/task/{proc.pid}/children").read_text().split()

    def holding(name):
        number = 0
        target = root / "containers" / name / "log"
        for worker in workers():
            for fd in Path(f"/proc/{worker}/fd").glob("*"):
                try:
                    if fd.readlink() == target:
                        number += 1
                except (FileNotFoundError, ProcessLookupError):
                    continue
        return number

    try:
        wait(lambda: path.is_socket() and len(workers()) >= 6)
        with closing(request("POST", "/containers/quiet/attach")):
            wait(lambda: holding("quiet") == 1)
        wait(lambda: holding("quiet") == 0, 5)
        for _ in range(12):
            request("POST", "/containers/quiet/wait").close()
        wait(lambda: len(workers()) <= 8, 20)
        with closing(request("GET", "/containers/bulk/logs")) as reader:
            wait(lambda: holding("bulk") == 1)
            with closing(request("GET", "/_ping")) as ping:
                assert ping.recv(8) == b"OK"
            # Stop consuming this stream. The sender must release the file
            # on its own while our end remains open.
            wait(lambda: holding("bulk") == 0, 18)
            assert reader.fileno() >= 0
        with closing(request("GET", "/containers/bulk/logs")) as stream:
            content = stream.makefile("rb")
            total = 0
            while header := content.read(8):
                assert len(header) == 8 and header[0] == 1
                size = int.from_bytes(header[4:], "big")
                assert content.read(size) == bytes(size)
                total += size
            assert total == 4194304
            content.close()
        assert bd("exec", "quiet", "echo", "alive") == b"alive\n"
        print(
            "Abandoned attach/wait, stalled log reader and complete 4 MiB replay passed"
        )
    finally:
        proc.terminate()
        proc.wait(10)
        bd("kill", "quiet")
        bd("rm", "quiet")
        bd("rm", "bulk")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="bd-disconnect-") as tmp:
        run(Path(tmp))
