"""Verify the two command paths against one isolated service."""
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

binary = str(Path(sys.argv[1]).resolve(strict=True))
with tempfile.TemporaryDirectory(prefix="bd-worker-") as home:
    os.environ.pop("DOCKER_CONTEXT", None)
    os.environ.pop("DOCKER_HOST", None)
    os.environ["DOCKER_CONFIG"]=home+"/client"
    os.environ["BLOODDOCKER_ROOT"]=home
    sock=Path(home)/"engine.sock"
    client=["docker","--host","unix://"+str(sock)]
    name="checked"
    def control(*args):
        return subprocess.check_output([*client,*args],timeout=20)
    def run(*args):
        return control("exec",name,*args)

    subprocess.run([binary,"bootstrap"],check=True)
    server=subprocess.Popen([binary,"serve"])
    try:
        for _ in range(100):
            if sock.is_socket():
                break
            time.sleep(.02)
        control("run","--read-only","--user","1001","-d","--name",name,
                "--network","none","busybox","sleep","90")
        root=Path(home)/"containers"/name
        assert (root/"command.sock").is_socket()
        checks = """test "$(id -u)" = 1001 && test "$(hostname)" = checked &&
          test ! -e /lab && ! touch /test 2>/dev/null &&
          grep -q 'NoNewPrivs:.*1' /proc/self/status &&
          grep -q 'CapEff:.*0000000000000000' /proc/self/status &&
          grep -q 'Seccomp:.*2' /proc/self/status &&
          cat /proc/1/comm"""
        assert run("sh","-c",checks).strip() in [b"sleep",b"busybox"]
        assert run("head","-c","131072","/dev/zero")==b"\0"*131072
        error=subprocess.run([*client,"exec",name,"sh","-c","exit 42"],timeout=8)
        assert error.returncode==42
        with ThreadPoolExecutor(9) as pool:
            slow=pool.submit(run,"sh","-c","sleep 2; echo done")
            time.sleep(.25)
            jobs=[pool.submit(run,"sh","-c",checks) for _ in range(8)]
            assert all(job.result().strip() in [b"busybox",b"sleep"] for job in jobs)
            assert not slow.done()
            assert slow.result().strip()==b"done"
        control("rm","-f",name)
        assert not root.exists()
        assert not list((Path(home)/"tmp").iterdir())
        print("Supervised and overlapping commands passed user, mount, output, exit and seccomp checks")
    finally:
        if (Path(home)/"containers"/name).exists():
            subprocess.run([binary,"kill",name],timeout=5)
        server.terminate()
        server.wait(5)
