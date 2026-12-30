# Blooddocker 0.5.4 compatibility

The client matrix uses an empty private store, a local BusyBox image and the engine's Unix socket. It does not use a system Docker daemon. Results describe the tested subset on Ubuntu 24.04 x86-64. Re-run them before deploying on other kernels or with other clients.

| Client | API version selection tested | Privileged VM | Mapped rootless session |
| --- | --- | --- | --- |
| Docker CLI 29.1.3 | 1.44, 1.47, automatic | Passed | Passed |
| Docker SDK for Python 5.0.3, low-level APIClient | 1.44, 1.47, automatic | Passed | Passed |

One client creates a resource and the other observes it. The [client test](tests/client_matrix.py) checks image inspection, volume creation and lookup, writing through a named volume, exit code 7, log retrieval, stopped-container listing, read-only roots, exec output, pause, resume and forced removal. The test verifies HTTP 400 for TTY and bridge requests and checks that neither leaves a container. Inspect reports the effective Tty and ReadonlyRootfs values. The query flags for all and force accept the capitalized boolean strings used by the Python SDK.

| Area | Tested behavior | Limits |
| --- | --- | --- |
| Logs and exec | Binary framing, tail selection, exec output and exit code | Combined output, no interactive PTY |
| Volumes | Persistent named data and read-only mounts | No arbitrary host bind mounts |
| Networking | Loopback TCP port publishing and explicit user-mode egress | No bridge network, cross-service DNS or UDP publishing |
| Health | Failure streak, recovery and bounded probe lifetime | No probe history, start period or auto-removed service checks |
| Access | Private Unix socket and numeric non-root workloads | Trusted images only. Do not expose the socket to untrusted callers. |

## Resource delegation

The [delegated guest](tests/delegated.sh) runs in a private, diskless QEMU VM with no network. Guest PID 1 creates a test-only cgroup v2 subtree and assigns it to UID 1000. The application launches through the unprivileged rootless entry point. The host's controller hierarchy and ID mappings are left untouched.

The test checks a 0.5 CPU quota, 64 MiB memory limit, 12-process budget, exec group membership and cleanup. A second service has one PID slot. The kernel must reject an additional exec and increment its PID-limit event counter. After delegation is withdrawn the limited command must fail before writing a marker. An ordinary mapped job can still run. The guest also checks refusal when mapping helpers cannot acquire privileges.

## Reproduce

Use a disposable VM with the build dependencies in the [README](README.md), Docker CLI, python3-docker and a rootless account with valid subordinate UID and GID ranges. For the guest add qemu-system-x86, cpio, busybox-static and a Linux kernel with the required built-in controllers. These commands use a freshly built checkout.

~~~sh
sh scripts/build.sh
sudo /usr/bin/python3 tests/client_matrix.py "$PWD/out/blooddocker"
bash tests/rootless-vm.sh "$PWD/out/blooddocker" /path/to/vmlinuz --delegated
~~~

From an ordinary account, repeat the client test in a mapped shell.

~~~sh
printf '%s\n' '/usr/bin/python3 tests/client_matrix.py out/blooddocker' | out/blooddocker rootless shell
~~~

The tests cover process and resource behavior on the listed configuration. Independent review, multiple physical machines and longer endurance runs remain open.
