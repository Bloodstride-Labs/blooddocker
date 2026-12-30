"""Measure the same stock Docker CLI against an existing Kiri Unix socket
and one or two isolated rootless Blooddocker engines. Run as an administrator
in a disposable Linux lab with a dedicated unprivileged benchmark account.
"""

import argparse
import hashlib
import json
import os
import platform
import pwd
import shutil
import subprocess
import tempfile
import time
import uuid
from contextlib import ExitStack
from pathlib import Path

from compare import call, measure


def as_user(cmd, user, home, **kwargs):
    return subprocess.Popen(
        cmd,
        cwd=home,
        user=user.pw_uid,
        group=user.pw_gid,
        extra_groups=[],
        start_new_session=True,
        umask=0o077,
        env={
            "HOME": str(home),
            "PATH": "/usr/sbin:/usr/bin:/bin",
            "BLOODDOCKER_ROOT": str(home / "state"),
        },
        stdout=subprocess.DEVNULL,
        **kwargs,
    )


def stop(proc):
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(6)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def mapping(pid, kind, outer):
    entries = [
        list(map(int, row.split()))
        for row in Path(f"/proc/{pid}/{kind}_map").read_text().splitlines()
    ]
    if not any(row == [0, outer, 1] for row in entries) or not any(
        inner == 1 and first > 0 and count >= 65535 for inner, first, count in entries
    ):
        raise RuntimeError(f"unexpected {kind} mapping")
    return {
        "mapped_caller": True,
        "range": sum(item[2] for item in entries if item[0] > 0),
    }


def start(binary, root, archive, user, label, cleanup, versions, docker):
    home = root / label
    home.mkdir(mode=0o700)
    shutil.copyfile(binary, home / "engine")
    os.chmod(home / "engine", 0o755)
    shutil.copyfile(archive, home / "image.tar")
    os.chmod(home / "image.tar", 0o644)
    os.chown(home, user.pw_uid, user.pw_gid)
    cli = [str(home / "engine"), "rootless"]
    load = as_user([*cli, "load", "-i", "image.tar"], user, home)
    if load.wait(60):
        raise RuntimeError("rootless image load failed")
    proc = as_user([*cli, "serve"], user, home)
    cleanup.callback(stop, proc)
    path = home / "state" / "engine.sock"
    for _ in range(250):
        if proc.poll() is not None:
            raise RuntimeError("rootless server exited")
        if path.is_socket():
            break
        time.sleep(0.02)
    if path.stat().st_uid != user.pw_uid or not path.is_socket():
        raise RuntimeError("wrong socket owner")
    endpoint = [docker, "--host", "unix://" + str(path)]
    identity = call(
        endpoint, "version", "--format", "{{.Server.Platform.Name}} {{.Server.Version}}"
    ).decode()
    if "Blooddocker" not in identity:
        raise RuntimeError("wrong endpoint")
    versions[label] = {
        "server": identity,
        "sha256": hashlib.sha256(Path(binary).read_bytes()).hexdigest(),
        "uid": mapping(proc.pid, "uid", user.pw_uid),
        "gid": mapping(proc.pid, "gid", user.pw_gid),
    }
    return endpoint


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--engine", required=True)
    parser.add_argument("--baseline")
    parser.add_argument("--account", required=True)
    parser.add_argument("--kiri", required=True)
    parser.add_argument("--samples", type=int, default=101)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    user = pwd.getpwnam(args.account)
    if user.pw_uid == 0 or user.pw_gid == 0 or os.getuid() != 0:
        parser.error("run the harness as root and choose a non-root test account")
    if args.samples < 3 or not Path(args.kiri).is_socket() or Path(args.out).exists():
        parser.error("check sample count, local Kiri socket and new report path")
    docker = shutil.which("docker")
    with tempfile.TemporaryDirectory(prefix="bd-rl-") as tmp, ExitStack() as cleanup:
        root = Path(tmp)
        os.chmod(tmp, 0o711)
        os.environ.pop("DOCKER_CONTEXT", None)
        os.environ.pop("DOCKER_HOST", None)
        os.environ["DOCKER_CONFIG"] = tmp + "/client"
        os.environ["BLOODDOCKER_ROOT"] = tmp + "/origin"
        tag = "localhost/bd-" + uuid.uuid4().hex + ":perf"
        archive = root / "image.tar"
        kiri = [docker, "--host", "unix://" + args.kiri]
        identity = call(
            kiri, "version", "--format", "{{.Server.Platform.Name}} {{.Server.Version}}"
        ).decode()
        if "kiri" not in identity.lower():
            raise RuntimeError("wrong Kiri endpoint")
        versions = {
            "Kiri": identity,
            "kernel": platform.release(),
            "client": call([docker], "--version").decode(),
            "client_sha256": hashlib.sha256(Path(docker).read_bytes()).hexdigest(),
        }
        call([args.engine], "bootstrap", tag)
        call([args.engine], "save", "-o", str(archive), tag)
        call(kiri, "load", "-i", str(archive))
        cleanup.callback(call, kiri, "rmi", tag)
        commands = {"Kiri": kiri}
        for label, binary in [
            ("Blooddocker", args.engine),
            ("Baseline", args.baseline),
        ]:
            if binary:
                commands[label] = start(
                    binary, root, archive, user, label, cleanup, versions, docker
                )
        for key, cmd in commands.items():
            result = call(
                cmd,
                "run",
                "--rm",
                "--network",
                "none",
                tag,
                "/bin/sh",
                "-ec",
                'test "$$" = 1; echo checked',
            )
            if result != b"checked":
                raise RuntimeError((key, "preflight", result))
        print(versions, flush=True)
        result = measure(commands, tag, args.samples)
        with open(args.out, "x") as out:
            json.dump({"versions": versions, "elapsed_ms": result}, out, indent=2)
            out.write("\n")


if __name__ == "__main__":
    main()
