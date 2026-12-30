import argparse
import concurrent.futures as cf
import http.client
import os
import socket
import subprocess as s
import tempfile
import time
from pathlib import Path

p = argparse.ArgumentParser(description="Mixed loopback traffic in a temporary store")
p.add_argument("--engine", required=True)
p.add_argument("--seconds", type=int, default=75)
p.add_argument(
    "--drain", action="store_true", help="Wait for recent execution records to expire"
)
opts = p.parse_args()
binary = str(Path(opts.engine).resolve(strict=True))
if opts.seconds < 1:
    raise ValueError("use a positive duration")
os.environ.pop("DOCKER_HOST", None)
os.environ.pop("DOCKER_CONTEXT", None)
with tempfile.TemporaryDirectory(prefix="bd-soak-") as home:
    os.environ.update(BLOODDOCKER_ROOT=home, DOCKER_CONFIG=home + "/config")
    sock = Path(home) / "engine.sock"

    def run(prefix, *args):
        return s.check_output(prefix + list(args), timeout=15, stderr=s.STDOUT).strip()

    def cli(*args):
        return run(["docker", "-H", "unix://" + str(sock)], *args)

    def native(*args):
        return run([binary], *args)

    native("bootstrap")
    with socket.socket() as q:
        q.bind(("127.0.0.1", 0))
        port = q.getsockname()[1]
    srv = s.Popen([binary, "serve"], start_new_session=True)
    limit = opts.seconds

    def operate(kind):
        i = 0
        while time.monotonic() - start < limit:
            name = "test" + str(kind) + "-" + str(i)
            if kind < 2:
                assert cli("exec", "api", "echo", name) == name.encode()
            elif kind < 4:
                command = [cli, native][kind - 2]
                assert (
                    command(
                        "run",
                        "--rm",
                        "--network",
                        "none",
                        "--name",
                        name,
                        "busybox",
                        "sh",
                        "-c",
                        "echo " + name + " >/value && cat /value",
                    )
                    == name.encode()
                )
            elif kind == 4:
                assert b"api" in cli("ps", "--format", "{{.Names}}")
            else:
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
                conn.request("GET", "/")
                r = conn.getresponse()
                assert r.status == 200 and r.read() == b"alive\n"
                conn.close()
                time.sleep(0.04)
            i += 1
        return i

    def inspect():
        todo = [srv.pid]
        rss = fds = zombies = 0
        for pid in todo:
            p = Path("/proc") / str(pid)
            try:
                for line in (p / "status").read_text().splitlines():
                    if line.startswith("VmRSS:"):
                        rss += int(line.split()[1])
                    if line.startswith("State:") and "Z" in line:
                        zombies += 1
                fds += len(list((p / "fd").iterdir()))
                todo.extend(
                    map(int, (p / "task" / str(pid) / "children").read_text().split())
                )
            except (OSError, ValueError):
                continue
        return [len(todo), rss, fds, zombies]

    try:
        for _ in range(200):
            if sock.is_socket():
                break
            time.sleep(0.02)
        cli(
            "run",
            "-d",
            "--name",
            "api",
            "--network",
            "none",
            "-p",
            f"127.0.0.1:{port}:8080",
            "busybox",
            "sh",
            "-c",
            "echo alive >index.html;exec httpd -f -p 8080",
        )
        cli("exec", "api", "true")
        before = inspect()
        start = time.monotonic()
        stats = []
        with cf.ThreadPoolExecutor(6) as pool:
            jobs = [pool.submit(operate, n) for n in range(6)]
            while any(not j.done() for j in jobs):
                stats.append(inspect())
                time.sleep(0.5)
            counts = [job.result() for job in jobs]
        print("jobs", counts, "elapsed", round(time.monotonic() - start, 2), flush=True)
        time.sleep(3)
        print(
            "process tree counts, summed RSS KiB, descriptors, zombies",
            before,
            [max(v) for v in zip(*stats)],
            inspect(),
            flush=True,
        )
        print(
            "tmp before removal",
            sum(1 for p in (Path(home) / "tmp").rglob("*") if p.is_file()),
        )
        if opts.drain:
            for _ in range(50):
                if not any(p.is_file() for p in (Path(home) / "tmp").rglob("*")):
                    break
                time.sleep(1)
            assert not any(p.is_file() for p in (Path(home) / "tmp").rglob("*"))
            assert b"api" in cli("ps", "--format", "{{.Names}}")
            print("History drained with the service still running", flush=True)
        cli("rm", "-f", "api")
        time.sleep(3)
        print("after removal", inspect())
        for name in ["containers", "by-id", "tmp"]:
            assert not list((Path(home) / name).iterdir()), name
        print("No active container records, indices or temporary paths")
    finally:
        if (Path(home) / "containers/api").is_dir():
            try:
                cli("rm", "-f", "api")
            except (s.CalledProcessError, s.TimeoutExpired) as error:
                print("Test cleanup failed", error)
        srv.terminate()
        srv.wait(5)
