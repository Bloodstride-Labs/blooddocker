"""Race short jobs with each other inside one disposable store."""
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

def main():
    binary = str(Path(sys.argv[1]).resolve(strict=True))
    with tempfile.TemporaryDirectory(prefix="bd-stress-") as folder:
        root = Path(folder)
        os.environ["BLOODDOCKER_ROOT"] = folder
        os.environ["DOCKER_CONFIG"] = folder + "/client"
        os.environ.pop("DOCKER_CONTEXT", None)
        os.environ.pop("DOCKER_HOST", None)
        subprocess.run([binary, "bootstrap"], check=True)
        sock = root / "engine.sock"
        server = subprocess.Popen([binary, "serve"])
        try:
            for _ in range(100):
                if sock.is_socket():
                    break
                time.sleep(.02)
            assert sock.is_socket()
            for label, prefix in [
                ("native", [binary]),
                ("docker", ["docker", "--host", "unix://" + str(sock)]),
            ]:
                def run_one(i):
                    cmd = [*prefix, "run", "--rm", "--name", f"{label}-{i}",
                           "busybox", "sh", "-c", f"echo {i} >/value && cat /value"]
                    result = subprocess.run(cmd, capture_output=True, timeout=20)
                    if result.returncode or result.stdout != f"{i}\n".encode():
                        return (i, result.returncode, result.stdout[:128], result.stderr[:256])
                with ThreadPoolExecutor(max_workers=8) as pool:
                    failures = [r for r in pool.map(run_one, range(128)) if r]
                assert not failures, (len(failures), failures[:5])
                for name in ["containers", "tmp", "by-id"]:
                    assert not list((root/name).iterdir()), name
                print(f"{label} passed 128 jobs with eight workers and no leftover records")
        finally:
            server.terminate()
            server.wait(5)

if __name__ == "__main__":
    main()
