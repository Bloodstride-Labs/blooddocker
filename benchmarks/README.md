# CLI timings on WSL2

Each cell shows **median / p95 in milliseconds**, lower is faster. The two tables answer different questions. All 31 measured samples and version strings are included. Results describe this host and these commands only.

## How long does each tool take from the terminal?

Blooddocker and Podman used their own CLIs. Docker Engine and Kiri used Docker CLI 29.1.3 with different explicit Unix sockets. The baseline is the earlier Blooddocker 0.1.0 build at 4e9ec66.

| Engine | Run true | Write 1 MiB | Exec echo |
| --- | ---: | ---: | ---: |
| Blooddocker 0.2.1 | 12.87 / 14.87 | 18.76 / 26.33 | 3.20 / 5.16 |
| Docker | 242.86 / 328.76 | 265.55 / 467.29 | 97.69 / 116.58 |
| Podman | 200.85 / 233.74 | 205.46 / 313.75 | 160.96 / 191.31 |
| Kiri | 40.96 / 51.58 | 47.99 / 80.86 | 27.96 / 33.87 |
| Blooddocker 0.1.0 | 51.49 / 62.02 | 53.79 / 74.34 | 14.04 / 21.52 |

[Raw samples](v021.json). The native Blooddocker workflow had the lowest median for all three workloads in this run. Its process startup time includes less client work than a Docker CLI invocation.

## What happens when every engine uses the same client?

Docker CLI 29.1.3 ran the timed operations for all four engines. Podman used its Docker compatibility service. Blooddocker used its serve command.

| Engine | Run true | Write 1 MiB | Exec echo |
| --- | ---: | ---: | ---: |
| Blooddocker 0.2.1 | 48.27 / 89.43 | 47.71 / 63.56 | 25.24 / 38.51 |
| Docker | 291.75 / 413.24 | 247.26 / 354.70 | 90.88 / 103.65 |
| Podman | 352.82 / 429.25 | 334.55 / 366.78 | 104.64 / 126.07 |
| Kiri | 45.53 / 85.85 | 46.50 / 57.72 | 24.72 / 36.23 |

[Raw samples](shared-v021.json). Kiri had the lowest median in each shared-client case. Even with the same client, the results include connection handling and the entire lifecycle. They do not isolate the kernel or predict application throughput.

[Earlier 0.2.0 native samples](wsl2.json) · [Earlier 0.2.0 shared-client samples](shared-wsl2.json)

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
