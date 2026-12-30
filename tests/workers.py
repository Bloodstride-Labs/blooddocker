"""Test API process recycling, client separation, recovery and exec binding."""
import contextlib
import http.client
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import tempfile
import time

class Conn(http.client.HTTPConnection):
    def __init__(self, path):
        super().__init__("localhost",timeout=6)
        self.path=path
    def connect(self):
        self.sock=socket.socket(socket.AF_UNIX)
        self.sock.settimeout(6)
        self.sock.connect(str(self.path))

def request(conn, method, path, params=None, status=200):
    conn.request(method, path, None if params is None else json.dumps(params))
    r=conn.getresponse()
    data=r.read()
    assert r.status==status, (path,r.status,data[:160])
    return data

def children(pid):
    return [int(x) for x in Path(f"/proc/{pid}/task/{pid}/children").read_text().split()]

def eventually(check):
    for _ in range(100):
        if check():
            return
        time.sleep(.05)
    raise AssertionError("timeout")

with tempfile.TemporaryDirectory(prefix="bd-pool-") as home:
    binary=str(Path(sys.argv[1]).resolve(strict=True))
    os.environ["BLOODDOCKER_ROOT"]=home
    path=Path(home)/"engine.sock"
    def run(*args):
        return subprocess.check_output([binary,*args],timeout=15)
    run("bootstrap")
    server=subprocess.Popen([binary,"serve"],start_new_session=True)
    try:
        eventually(lambda: path.is_socket() and len(children(server.pid))>=6)
        with contextlib.ExitStack() as clients:
            for _ in range(14):
                c=clients.enter_context(contextlib.closing(Conn(path)))
                assert request(c,"GET","/_ping")==b"OK"
            assert len(children(server.pid))>=14
            for conn in (Conn(path),Conn(path)):
                with contextlib.closing(conn):
                    assert request(conn,"GET","/_ping")==b"OK"
        eventually(lambda:len(children(server.pid))==6)
        victim=children(server.pid)[0]
        handle=os.pidfd_open(victim)
        try:
            assert victim in children(server.pid) and os.getpgid(victim)==server.pid
            signal.pidfd_send_signal(handle,signal.SIGTERM)
        finally:
            os.close(handle)
        eventually(lambda:victim not in children(server.pid) and len(children(server.pid))==6)
        for _ in range(1600):
            with contextlib.closing(Conn(path)) as c:
                assert request(c,"GET","/_ping")==b"OK"
        print("Worker expansion, recovery and 1,600 short connections passed")
        run("run","-d","--name","unit","busybox","sleep","120")
        with contextlib.closing(Conn(path)) as c:
            command={"Cmd":["sh","-c","echo stale >/ran"]}
            job=json.loads(request(c,"POST","/containers/unit/exec",command,201))["Id"]
            run("kill","unit")
            run("wait","unit")
            run("start","unit")
            with contextlib.closing(Conn(path)) as retry:
                body=request(retry,"POST","/exec/"+job+"/start",{},400)
                assert b"stale" in body
            run("exec","unit","test","!","-f","/ran")
            run("exec","unit","sh","-c","grep -q 'NoNewPrivs:.*1' /proc/self/status && grep -q 'Seccomp:.*2' /proc/self/status")
        run("kill","unit")
        run("wait","unit")
        run("rm","unit")
        print("Stale exec rejected after restart. Namespace and process restrictions verified.")
        assert not list((Path(home)/"tmp").iterdir())
    finally:
        if (Path(home)/"containers/unit").exists():
            subprocess.run([binary,"kill","unit"],timeout=5,check=False)
        server.terminate()
        server.wait(5)
