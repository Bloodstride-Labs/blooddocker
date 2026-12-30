"""Measure local CLI elapsed time with a single, unique BusyBox archive.
Use only disposable development engines. No Docker defaults are changed.
"""
import argparse
import json
import math
import os
from pathlib import Path
import random
import statistics
import subprocess
import tempfile
import time
import uuid

def call(cmd, *rest, limit=40):
    p = subprocess.run([*cmd, *rest], capture_output=True, timeout=limit)
    if p.returncode:
        raise RuntimeError((cmd, rest, p.returncode, p.stderr.decode(errors="replace")[:350]))
    return p.stdout.strip()

def measure(commands, tag, count):
    samples = {}
    jobs = {
        "true": ["/bin/true"],
        "write": ["/bin/sh", "-c", "dd if=/dev/zero of=/data bs=65536 count=16 2>/dev/null && wc -c </data"],
        "exec": ["/bin/echo", "running"],
    }
    expected = {"true": b"", "write": b"1048576", "exec": b"running"}
    rng = random.Random(20261230)
    for task, payload in jobs.items():
        samples[task] = {key: [] for key in commands}
        live = {}
        try:
            if task == "exec":
                for key, cmd in commands.items():
                    name = "bdtest-" + uuid.uuid4().hex[:14]
                    call(cmd, "run", "-d", "--network", "none", "--name", name, tag, "/bin/sleep", "300")
                    live[key] = name
            order = list(commands)
            for i in range(-3, count):
                rng.shuffle(order)
                for key in order:
                    run = (["exec", live[key]] if task == "exec" else
                           ["run", "--rm", "--network", "none", tag])
                    before = time.perf_counter_ns()
                    actual = call(commands[key], *run, *payload)
                    ms = (time.perf_counter_ns() - before) / 1e6
                    if actual != expected[task]:
                        raise ValueError((key, task, actual[:100]))
                    if i >= 0:
                        samples[task][key].append(ms)
        finally:
            for key, name in live.items():
                cmd = commands[key]
                if Path(cmd[0]).name == "docker" or cmd[0] == "podman":
                    call(cmd, "rm", "-f", name)
                else:
                    call(cmd, "kill", name)
                    call(cmd, "wait", name)
                    call(cmd, "rm", name)
        for key, times in samples[task].items():
            print(task, key, len(times), round(statistics.median(times), 3),
                  round(sorted(times)[math.ceil(.95*len(times))-1], 3), flush=True)
    return samples

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--docker", required=True, help="explicit local Docker Unix socket")
    parser.add_argument("--kiri", required=True, help="explicit local Kiri Unix socket")
    parser.add_argument("--engine", required=True)
    parser.add_argument("--baseline")
    parser.add_argument("--podman-socket", help="use Docker CLI for ALL engines")
    parser.add_argument("--samples", type=int, default=31)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    if args.samples < 3 or not all(Path(path).is_socket() for path in [args.docker, args.kiri]):
        parser.error("use two local sockets and at least three samples")
    if os.path.samefile(args.docker, args.kiri):
        parser.error("the two sockets must be distinct")

    with tempfile.TemporaryDirectory(prefix="bd-compare-") as tmp:
        os.environ.pop("DOCKER_CONTEXT", None)
        os.environ.pop("DOCKER_HOST", None)
        os.environ["DOCKER_CONFIG"] = tmp + "/client"
        os.environ["BLOODDOCKER_ROOT"] = tmp + "/store"
        docker = ["docker", "-H", "unix://" + args.docker]
        kiri = ["docker", "-H", "unix://" + args.kiri]
        podman = ["podman", "--cgroup-manager", "cgroupfs"]
        bd = [args.engine]
        commands = {"Blooddocker": bd, "Docker": docker, "Podman": podman, "Kiri": kiri}
        if args.baseline:
            commands["Blooddocker-base"] = [args.baseline]
        versions = {name: call(cmd, "version", "--format", "{{.Server.Version}} {{.Server.Platform.Name}}").decode()
                    for name, cmd in [("Kiri", kiri), ("Docker", docker)]}
        versions["Podman"] = call(podman, "--version").decode()
        versions["Docker CLI"] = call(["docker"], "--version").decode()
        versions["Blooddocker"] = call(bd, "version").decode()
        if "kiri" not in versions["Kiri"].lower() or "kiri" in versions["Docker"].lower():
            raise ValueError("Check the selected engines")
        print(versions, flush=True)
        tag = "localhost/bd-" + uuid.uuid4().hex + ":perf"
        archive = tmp + "/image.tar"
        call(bd, "bootstrap", tag)
        call(bd, "save", "-o", archive, tag)
        loaded = []
        try:
            for cmd in [docker, podman, kiri]:
                call(cmd, "load", "-i", archive)
                loaded.append(cmd)
            if args.podman_socket:
                if not Path(args.podman_socket).is_socket() or args.baseline:
                    raise ValueError("provide a Podman socket and omit --baseline")
                proc = subprocess.Popen([*bd, "serve"], stdout=subprocess.DEVNULL)
                try:
                    sock = os.environ["BLOODDOCKER_ROOT"] + "/engine.sock"
                    for i in range(100):
                        if Path(sock).is_socket():
                            break
                        time.sleep(.02)
                    commands["Blooddocker"] = ["docker", "-H", "unix://" + sock]
                    commands["Podman"] = ["docker", "-H", "unix://" + args.podman_socket]
                    results = measure(commands, tag, args.samples)
                finally:
                    proc.terminate()
                    proc.wait(5)
            else:
                results = measure(commands, tag, args.samples)
            Path(args.out).write_text(json.dumps({"versions": versions, "elapsed_ms": results}, indent=2)+"\n")
        finally:
            for cmd in reversed(loaded):
                call(cmd, "rmi", tag)


if __name__ == "__main__":
    main()
