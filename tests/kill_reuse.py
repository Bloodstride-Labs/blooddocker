"""Race immediate inspection and reuse after kill across four independent lifecycles."""

import concurrent.futures as cf
import json
import os
import subprocess as sp
import sys
import tempfile
import time
from pathlib import Path

engine = Path(sys.argv[1]).resolve(strict=True)
with tempfile.TemporaryDirectory() as home:
    root = Path(home)
    env = dict(os.environ, BLOODDOCKER_ROOT=str(root / "store"))

    def invoke(*a):
        cp = sp.run(
            [engine, *a],
            env=env,
            text=True,
            capture_output=True,
            timeout=25,
            check=False,
        )
        if cp.returncode:
            raise RuntimeError(cp.stderr.strip(), a)
        return cp.stdout.strip()

    invoke("bootstrap")

    def job(i):
        name = f"client{i}"
        invoke("create", "--name", name, "busybox", "sleep", "120")
        failures = []
        for n in range(24):
            invoke("start", name)
            path = root / "store" / "containers" / name
            old = (path / "process").read_text()
            try:
                invoke("kill", name)
                assert json.loads(invoke("inspect", name))["state"] == "exited"
                assert int((path / "exit").read_text()) == 137
            except (RuntimeError, AssertionError, FileNotFoundError, ValueError) as e:
                print(
                    "race",
                    name,
                    n,
                    repr(e),
                    old,
                    (path / "process").read_text(),
                    (path / "exit").exists(),
                    flush=True,
                )
                failures.append(n)
                for _ in range(300):
                    if (path / "exit").exists():
                        break
                    time.sleep(0.01)
                if not (path / "exit").exists():
                    invoke("stop", name)
        invoke("rm", name)
        return failures

    try:
        with cf.ThreadPoolExecutor(4) as pool:
            results = list(pool.map(job, range(4)))
        print("96 immediate unmanaged kills and restarts, failed cycles", results)
        assert not any(results)
    finally:
        for c in (root / "store/containers").iterdir():
            invoke("stop", c.name)
            invoke("rm", c.name)
