"""Compare local Docker endpoints. This creates and removes a disposable image on Kiri."""
from compare import call, measure
from contextlib import ExitStack
from pathlib import Path
import argparse
import hashlib
import json
import os
import platform
import subprocess
import tempfile
import time
import uuid

def compare():
    parser = argparse.ArgumentParser()
    parser.add_argument("--engine", required=True)
    parser.add_argument("--baseline")
    parser.add_argument("--kiri", required=True)
    parser.add_argument("--samples", type=int, default=101)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    if args.samples < 3 or not Path(args.kiri).is_socket():
        parser.error("provide the local Kiri socket and at least three samples")
    if Path(args.out).exists():
        parser.error("choose a new report name")
    with tempfile.TemporaryDirectory(prefix="bd-pair-") as tmp, ExitStack() as cleanup:
        os.environ.pop("DOCKER_CONTEXT", None)
        os.environ.pop("DOCKER_HOST", None)
        os.environ["DOCKER_CONFIG"] = tmp + "/config"
        os.environ["BLOODDOCKER_ROOT"] = tmp + "/initial"
        tag = "localhost/bd-" + uuid.uuid4().hex + ":perf"
        archive = tmp + "/test.tar"
        cli = ["docker", "-H"]
        kiri = [*cli, "unix://" + args.kiri]
        info = call(kiri, "version", "--format", "{{.Server.Version}} {{.Server.Platform.Name}}")
        if b"kiri" not in info.lower():
            raise ValueError("wrong Kiri endpoint")
        versions = {"Kiri":info.decode(), "client":call(["docker"], "--version").decode(),
                    "kernel":platform.release()}
        call([args.engine], "bootstrap", tag)
        call([args.engine], "save", "-o", archive, tag)
        call(kiri, "load", "-i", archive)
        cleanup.callback(call, kiri, "rmi", tag)
        commands = {"Kiri":kiri}
        for key, executable in [("Blooddocker", args.engine), ("Baseline", args.baseline)]:
            if not executable:
                continue
            versions[key] = call([executable], "version").decode()
            versions[key+" SHA256"] = hashlib.sha256(Path(executable).read_bytes()).hexdigest()
            store = tmp + "/" + key.lower()
            os.environ["BLOODDOCKER_ROOT"] = store
            call([executable], "load", "-i", archive)
            proc = subprocess.Popen([executable, "serve"], stdout=subprocess.DEVNULL)
            cleanup.callback(proc.wait, 8)
            cleanup.callback(proc.terminate)
            socket = Path(store)/"engine.sock"
            for i in range(120):
                if socket.is_socket():
                    break
                time.sleep(.02)
            endpoint = [*cli, "unix://" + str(socket)]
            if b"Blooddocker" not in call(endpoint, "version", "--format", "{{.Server.Platform.Name}}"):
                raise ValueError("wrong engine endpoint")
            commands[key] = endpoint
        print(versions, flush=True)
        results = measure(commands, tag, args.samples)
        with open(args.out, "x") as report:
            json.dump({"versions":versions, "elapsed_ms":results}, report, indent=2)
            report.write("\n")

if __name__ == "__main__":
    compare()
