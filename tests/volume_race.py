"""Pause a local publication and try to remove its named volume."""

import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

engine = Path(sys.argv[1]).resolve(strict=True)
with tempfile.TemporaryDirectory(prefix="bd-vol-") as temp:
    base = Path(temp) / "store"
    env = dict(
        os.environ, BLOODDOCKER_ROOT=str(base), DOCKER_CONFIG=str(Path(temp) / "client")
    )

    def bd(*args):
        return subprocess.check_output([engine, *args], env=env, timeout=30)

    bd("bootstrap")
    # An invalid second mount must release every earlier reservation.
    bd("volume", "create", "first")
    failure = subprocess.run(
        [
            engine,
            "create",
            "--name",
            "missing",
            "-v",
            "first:/data",
            "-v",
            "absent:/other",
            "busybox",
            "true",
        ],
        env=env,
        capture_output=True,
        timeout=15,
        check=False,
    )
    assert failure.returncode != 0
    bd("volume", "rm", "first")
    bd("volume", "create", "orders")
    bd("volume", "create", "unrelated")
    receipt = base / "volumes" / "orders" / "receipt"
    receipt.write_bytes(b"saved\n")
    trace = Path(temp) / "publish.trace"
    publish = [
        "strace",
        "-e",
        "trace=rename",
        "-o",
        trace,
        "-e",
        "inject=rename:delay_enter=1800ms:when=1",
        engine,
        "create",
        "--name",
        "shop",
        "-v",
        "orders:/data:ro",
        "busybox",
        "cat",
        "/data/receipt",
    ]
    with subprocess.Popen(
        publish, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE
    ) as proc:
        for _ in range(250):
            if any((base / "by-id").iterdir()) or proc.poll() is not None:
                break
            time.sleep(0.005)
        assert not (base / "containers/shop").exists() and any(
            (base / "by-id").iterdir()
        ), trace.read_text()
        removal = subprocess.run(
            [engine, "volume", "rm", "orders"],
            env=env,
            capture_output=True,
            timeout=5,
            check=False,
        )
        bd("volume", "rm", "unrelated")
        assert not (base / "volumes" / "unrelated").exists()
        output, errors = proc.communicate(timeout=8)
        assert proc.returncode == 0 and b"shop" in output, errors
        assert "DELAYED" in trace.read_text(), trace.read_text()
        assert (
            removal.returncode != 0 and b"busy" in removal.stderr and receipt.exists()
        ), "removed the volume during publication"
    bd("start", "shop")
    assert bd("wait", "shop").strip() == b"0"
    assert bd("logs", "shop") == b"saved\n"
    bd("rm", "shop")
    bd("volume", "rm", "orders")
    print("Concurrent removal refused until the referencing container was removed")
