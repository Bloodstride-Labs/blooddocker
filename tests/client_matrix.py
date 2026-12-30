"""Exercise the installed Docker CLI and SDK against a throwaway private daemon."""

import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import docker


def verify(home):
    engine = Path(sys.argv[1]).resolve(strict=True)
    store = home / "store"
    address = f"unix://{store}/engine.sock"
    env = dict(
        os.environ, BLOODDOCKER_ROOT=str(store), DOCKER_CONFIG=str(home / "config")
    )
    for key in (
        "DOCKER_HOST",
        "DOCKER_CONTEXT",
        "DOCKER_TLS_VERIFY",
        "DOCKER_CERT_PATH",
        "DOCKER_API_VERSION",
    ):
        env.pop(key, None)

    def bd(*args):
        return subprocess.check_output([engine, *args], env=env, timeout=30)

    def cli(*args, version="auto"):
        scoped = env.copy()
        if version != "auto":
            scoped["DOCKER_API_VERSION"] = version
        return subprocess.check_output(
            ["docker", "--host", address, *args], env=scoped, timeout=30
        )

    bd("bootstrap")
    daemon = subprocess.Popen([engine, "serve"], env=env)
    try:
        for _ in range(200):
            if (store / "engine.sock").is_socket():
                break
            time.sleep(0.05)
        print(
            "Engine",
            bd("version").decode().strip(),
            "Python SDK",
            docker.__version__,
            "CLI",
            cli("--version").decode().strip(),
            flush=True,
        )
        for index, version in enumerate(["1.44", "1.47", "auto"]):
            name = f"client-{index}"
            volume = f"ledger-{index}"
            api = docker.APIClient(base_url=address, version=version, timeout=15)
            try:
                assert api.ping()
                assert api.version()["ApiVersion"] == "1.47"
                assert api.info()["OSType"] == "linux"
                assert "busybox:latest" in api.inspect_image("busybox")["RepoTags"]
                assert api.create_volume(name=volume)["Name"] == volume
                assert (
                    cli(
                        "volume",
                        "inspect",
                        "--format",
                        "{{.Name}}",
                        volume,
                        version=version,
                    ).strip()
                    == volume.encode()
                )
                writer = api.create_container(
                    "busybox",
                    name=name,
                    command=[
                        "sh",
                        "-ec",
                        "echo paid >/orders/status; echo saved; exit 7",
                    ],
                    host_config=api.create_host_config(
                        binds=[volume + ":/orders"], network_mode="none"
                    ),
                )["Id"]
                api.start(writer)
                assert api.wait(writer)["StatusCode"] == 7
                assert api.logs(writer) == b"saved\n"
                assert [entry["Id"] for entry in api.containers(all=True)] == [writer]
                assert (
                    cli(
                        "inspect",
                        "--format",
                        "{{.State.ExitCode}}",
                        name,
                        version=version,
                    ).strip()
                    == b"7"
                )
                api.remove_container(writer)
                reader = (
                    cli(
                        "run",
                        "-d",
                        "--read-only",
                        "-v",
                        volume + ":/orders:ro",
                        "--name",
                        name,
                        "busybox",
                        "sleep",
                        "120",
                        version=version,
                    )
                    .decode()
                    .strip()
                )
                spec=api.inspect_container(reader)
                assert spec["State"]["Running"]
                assert spec["Config"]["Tty"] is False and spec["HostConfig"]["ReadonlyRootfs"] is True
                job = api.exec_create(reader, ["cat", "/orders/status"])["Id"]
                assert api.exec_start(job) == b"paid\n"
                assert api.exec_inspect(job)["ExitCode"] == 0
                assert (
                    cli("exec", name, "cat", "/orders/status", version=version)
                    == b"paid\n"
                )
                api.pause(reader)
                assert api.inspect_container(reader)["State"]["Paused"]
                api.unpause(reader)
                api.remove_container(reader, force=True)
                api.remove_volume(volume)
                assert not api.containers(all=True)
                for options in (
                    {"tty": True},
                    {"host_config": api.create_host_config(network_mode="bridge")},
                ):
                    try:
                        api.create_container(
                            "busybox", name=name, command=["true"], **options
                        )
                    except docker.errors.APIError as err:
                        assert err.status_code == 400, err
                    else:
                        raise AssertionError("unsupported option was silently accepted")
                assert not api.containers(all=True)
                print(
                    "API",
                    version,
                    "passed both directions, logs, exit, volume, exec, pause and unsupported requests",
                    flush=True,
                )
            finally:
                api.close()
        assert not list((store / "volumes").iterdir())
        assert not list((store / "containers").iterdir())
    finally:
        daemon.terminate()
        daemon.wait(10)
        for item in (store / "containers").iterdir():
            subprocess.run(
                [engine, "kill", item.name], env=env, check=False, timeout=15
            )
            bd("rm", item.name)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="bd-matrix-") as tmp:
        verify(Path(tmp))
