# CLI timings on WSL2

Each cell shows **median / p95 in milliseconds**, lower is faster. The two tables answer different questions. All 31 measured samples and version strings are included. Results describe this host and these commands only.

## How long does each tool take from the terminal?

Blooddocker and Podman used their own CLIs. Docker Engine and Kiri used Docker CLI 29.1.3 with different explicit Unix sockets. The baseline is the earlier Blooddocker 0.1.0 build at 4e9ec66.

| Engine | Run true | Write 1 MiB | Exec echo |
| --- | ---: | ---: | ---: |
| Blooddocker 0.2.0 | 14.92 / 19.46 | 18.39 / 27.14 | 3.76 / 7.33 |
| Docker | 267.49 / 326.95 | 250.86 / 327.52 | 107.53 / 136.35 |
| Podman | 217.14 / 256.09 | 206.31 / 261.89 | 157.98 / 208.27 |
| Kiri | 41.73 / 52.98 | 45.32 / 58.72 | 31.74 / 41.81 |
| Blooddocker 0.1.0 | 56.18 / 67.30 | 54.05 / 71.59 | 17.07 / 25.91 |

[Raw samples](wsl2.json). The native Blooddocker workflow had the lowest median for all three workloads in this run. Its process startup time includes less client work than a Docker CLI invocation.

## What happens when every engine uses the same client?

Docker CLI 29.1.3 ran the timed operations for all four engines. Podman used its Docker compatibility service. Blooddocker used its serve command.

| Engine | Run true | Write 1 MiB | Exec echo |
| --- | ---: | ---: | ---: |
| Blooddocker 0.2.0 | 48.81 / 73.42 | 52.75 / 81.84 | 25.02 / 33.71 |
| Docker | 292.19 / 364.88 | 277.82 / 367.40 | 87.09 / 101.29 |
| Podman | 347.86 / 378.49 | 348.37 / 387.78 | 104.09 / 114.55 |
| Kiri | 44.16 / 57.35 | 49.93 / 74.41 | 23.35 / 31.91 |

[Raw samples](shared-wsl2.json). Kiri had the lowest median in each shared-client case. Even with the same client, the results include connection handling and the entire lifecycle. They do not isolate the kernel or predict application throughput.

## Reproduce

The run used Ubuntu 24.04 userspace under WSL2, Linux 6.18.33.2, Docker Engine 29.1.3 with overlay2, Podman 4.9.3 with crun and overlay, and Kiri 0.3.0 reporting API 1.47. Docker Engine used a dedicated data root without a bridge. The WSL kernel and storage were shared. The local engines and Kiri had separate data stores and different existing state. No CPU pinning or dedicated physical host was used.

Use a disposable Linux environment. The harness creates random temporary image names and removes the test workloads and images. It requires explicit Docker and Kiri socket paths. Adjust these examples to the sockets in your VM.

~~~sh
python3 benchmarks/compare.py --docker /run/docker.sock --kiri /run/kiri/docker.sock \
  --engine "$PWD/out/blooddocker" --samples 31 --out terminal.json

# Start the Podman compatibility service separately
podman --cgroup-manager cgroupfs system service --time=0 unix:///run/podman-bench.sock
# In another terminal
python3 benchmarks/compare.py --docker /run/docker.sock --kiri /run/kiri/docker.sock \
  --engine "$PWD/out/blooddocker" --podman-socket /run/podman-bench.sock \
  --samples 31 --out shared.json
~~~

Add --baseline /path/to/v0.1.0 to the first command for the historical comparison. A single BusyBox image is built locally, saved once and loaded into the other engines before timing. Each job uses three warmups per engine and then 31 interleaved rounds in a seeded randomized order. The Python timer includes launching the client, waiting for termination and capturing output. Outputs and exit codes are checked. p95 uses the nearest rank.

- **Run true** creates, runs and removes a container with --network none and /bin/true.
- **Write 1 MiB** runs a shell in an auto-removed container. It writes 16 blocks of 65536 zero bytes and verifies the byte count. No sync to persistent storage is requested.
- **Exec echo** runs /bin/echo inside an already-running container. Startup and removal of the long-lived container are excluded.

The engine keeps retained containers on independent copies. For ephemeral containers it uses a private OverlayFS upper layer when available and a filesystem copy otherwise. Live locks protect the active image. Temporary control records use exclusive creation and atomic rename. The retained-container write path remains separate.
