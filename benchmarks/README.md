# Rootless Blooddocker and Kiri


All three servers used the same Docker CLI 29.1.3 binary. Each cell shows the median / nearest-rank p95 in milliseconds over three 101-sample rounds on a single WSL2 host. Lower values are faster. The benchmark checked both UID and GID mappings on the running Blooddocker servers.

| Workload | Rootless 0.3.1 | Kiri 0.3.0 | Rootless 0.3.0 | Median reduction vs Kiri | Faster pairs |
| --- | ---: | ---: | ---: | ---: | ---: |
| Run true | 49.11 / 67.26 | 53.78 / 68.90 | 57.14 / 75.75 | 8.69% | 218 / 303 |
| Write 1 MiB | 52.19 / 74.17 | 54.64 / 77.01 | 59.56 / 82.47 | 4.48% | 200 / 303 |
| Exec echo | 33.15 / 45.08 | 33.68 / 45.41 | 33.16 / 43.87 | 1.56% | 170 / 303 |

The exec difference was small and the older Blooddocker release had a lower exec p95. The write median favored Kiri in the middle round. These results are specific to this host and image.

[First round](compiled-031-1.json) · [Second round](compiled-031-2.json) · [Third round](compiled-031-3.json) · [Harness](rootless.py)

### How the comparison works

The Linux lab shared Kiri's WSL2 kernel and storage host. Docker CLI 29.1.3 ran as the benchmark driver for every timed command against an explicit local Unix socket. Both Blooddocker daemons started as a dedicated non-root account through the rootless launcher. The driver verified that each socket belonged to this account and that the actual daemon process mapped namespace ID 0 to its caller with 65,536 subordinate UIDs and GIDs. Kiri 0.3.0 identified itself as Kiri 27.5.1 through its Docker API.

The harness preloads one unique local BusyBox archive into all three stores. Timings exclude server startup and image loading. The same workload loop and fixed randomization seed as the previous comparison are used. Three warmups per engine and workload precede each measured round. No measurements are discarded. Faster pairs count a lower time for Blooddocker in the same interleaved iteration. Server state, background activity and scheduling differ. CPU affinity was not pinned.

- **Run true** includes container creation, /bin/true, waiting and removal.
- **Write 1 MiB** includes the same lifecycle and 16 blocks of 65,536 bytes in the temporary filesystem. The command verifies the byte count. It does not request durable storage.
- **Exec echo** issues /bin/echo inside an existing container and checks the output.

### Repeat

Use an isolated Linux lab with a local Kiri Unix socket. Install a dedicated test account with assigned subordinate ranges and a host policy supporting user namespaces. Give the driver permission to select this account and use the Kiri socket. Run only trusted binaries. The test account does not need access to Kiri. The driver removes the generated image and containers at the end.

~~~sh
for i in 1 2 3
do
  sudo python3 benchmarks/rootless.py --account bench --engine "$PWD/out/blooddocker" \
    --baseline /path/to/blooddocker-0.3.0 --kiri /run/kiri/docker.sock \
    --samples 101 --out "rootless-local-$i.json"
done
~~~

### Implementation and earlier measurements

While the client attaches, the server can prepare a private namespace and overlay for eligible auto-removed jobs. The supervisor waits for a start message before launching a workload. It does not publish ports, attach volumes or run image commands early. There are up to eight warm slots, with an ordinary startup fallback when staging is unavailable. Completed exec inspections can read a single status record. The API server also compiles its libseccomp rules once and the child installs the filter after dropping privileges. An installation failure prevents execution.

The earlier staging-only build had a write p95 of 109.15 ms versus 79.67 ms for Kiri in its pooled data. Its samples are kept separate from the final binary. [First run](rootless-031-1.json) · [Second run](rootless-031-2.json) · [Third run](rootless-031-3.json)

# Earlier privileged comparisons

## Blooddocker 0.2.3 with automatic execution history cleanup

The same Docker CLI 29.1.3 ran all timed commands against distinct local Unix sockets. The host, image preparation and workload loop were the same as in the 0.2.2 comparison below. Each cell shows median / nearest-rank p95 in milliseconds. Lower is faster. Three independent 101-sample rounds contribute to each cell. Faster pairs count the rounds of randomized execution in which Blooddocker had a lower time than Kiri for the same workload.

| Workload | Blooddocker 0.2.3 | Kiri 0.3.0 | Blooddocker 0.2.1 | Median reduction vs Kiri | Faster pairs |
| --- | ---: | ---: | ---: | ---: | ---: |
| Run true | 46.52 / 60.35 | 49.15 / 64.23 | 50.71 / 78.42 | 5.35% | 214 / 303 |
| Write 1 MiB | 51.43 / 65.01 | 54.46 / 66.66 | 59.97 / 82.35 | 5.56% | 196 / 303 |
| Exec echo | 28.98 / 38.57 | 29.68 / 40.97 | 31.00 / 40.43 | 2.36% | 181 / 303 |

[Round 1](release-023-1.json) · [Round 2](release-023-2.json) · [Round 3](release-023-3.json) · [Harness](paired.py)

These results measure short commands on one machine. The exec margin in particular is small relative to the spread between commands. Repeat on the target host before choosing an engine. The previous build and the prior development measurements remain below for comparison.

### Sustained local traffic

The optional [mixed workload](../tests/mixed.py) runs two exec streams, two temporary run streams, container listings and HTTP requests to a published port. It samples the API process tree and checks for retained records after teardown. This is a functional stress test. Host load and concurrent activities can affect the work count. Summed resident memory counts shared pages more than once. Detached supervisors can be reparented and leave the sampled process tree.

~~~sh
sudo python3 tests/mixed.py --engine "$PWD/out/blooddocker" --seconds 75 --drain
~~~

A 75-second check of 0.2.2 left 4,888 temporary files while the service was live. A separate 75-second check of 0.2.3 completed 8,949 operations and had 2,394 such files after three seconds of inactivity. Both removed all records after teardown. A follow-up run with --drain completed 9,254 operations in 75 seconds. Its 2,520 recent records expired while the service stayed online. A process tree sample peaked at 18 processes, 37,084 KiB of summed resident memory and 115 open descriptors. Up to two transient zombies were observed while busy, with none after the load ended. Cleanup limits retention time. It does not set a hard quota on concurrent jobs or logs.

## Blooddocker 0.2.2

The Docker 29.1.3 client issued each command against three local Unix sockets. The data covers a release build of Blooddocker 0.2.2, the previous 0.2.1 CI binary and Kiri 0.3.0 (reporting its compatible server version 27.5.1). Times include the client process and its round trips. Lower values are faster.

## Results

Cells show **median / p95 in milliseconds** across 303 measured operations per engine and workload. The percentage compares the two pooled medians.

| Workload | Blooddocker 0.2.2 | Kiri 0.3.0 | Blooddocker 0.2.1 | Lower median than Kiri |
| --- | ---: | ---: | ---: | ---: |
| Run true | 47.14 / 57.02 | 49.49 / 63.13 | 50.23 / 69.84 | 4.75% |
| Write 1 MiB | 50.87 / 63.28 | 53.07 / 68.91 | 56.69 / 77.75 | 4.13% |
| Exec echo | 28.24 / 39.70 | 29.29 / 40.61 | 30.26 / 41.25 | 3.60% |

[Round 1](supervised-022-1.json) · [Round 2](supervised-022-2.json) · [Round 3](supervised-022-3.json)

Each of the three 101-sample rounds had lower medians for Blooddocker on all three jobs. Individual commands varied. In paired rounds, Blooddocker was faster in 214 of 303 launches, 206 writes and 181 execs. The exec difference was small and some individual p95 comparisons favored Kiri. These results describe this shared machine and image. They do not establish a universal speed advantage.

## What changed

- The API starts six workers and adds capacity on demand. Each worker recycles after 256 connections. Detached workloads stay supervised when an API worker is replaced.
- The supervisor notifies the caller through a pipe after execve succeeds. Each command is bound to the original container and process identity.
- For retained API containers, the supervisor can launch a command using its existing namespace membership. Overlapping commands and containers without a local control socket use a pidfd to join the requested namespaces in one operation. Both paths enter the workload root, apply the configured UID and resource controls, drop capabilities and load the seccomp policy.
- Before the supervisor change, a development build measured 28.48 ms for exec versus 28.51 ms for Kiri across three rounds. Kiri won more individual exec pairs. Those samples are separate from the final result.

Earlier development build · [Round 1](shared-022-1.json) · [Round 2](shared-022-2.json) · [Round 3](shared-022-3.json)

## Repeat the comparison

Use disposable local stores. The test creates a unique BusyBox image from the same archive on every endpoint, removes it at the end and never changes the default Docker context. Choose the Kiri Unix socket explicitly. The runner used a 13th Gen Intel Core i5-13420H under WSL2, Linux 6.18.33.2, Ubuntu 24.04 userspace and four available logical CPUs. No per-engine CPU pinning was applied. Background scheduling and the engines' existing state vary.

~~~sh
for i in 1 2 3
do
  sudo python3 benchmarks/paired.py --engine "$PWD/out/blooddocker" \
    --baseline /path/to/blooddocker-0.2.1 --kiri /run/kiri/docker.sock \
    --samples 101 --out "local-$i.json"
done
~~~

The unmodified workload loop in [compare.py](compare.py) warms up three times per job and randomizes engine order within each measured round using a fixed seed. The harness checks exit status and stdout. Each raw report includes binary SHA-256 values. Use all three runs when calculating the median and nearest-rank p95.

- Run true creates a container with --rm --network none, runs /bin/true and waits for removal.
- Write 1 MiB creates an equivalent container, writes 16 blocks of 65,536 bytes to its temporary filesystem and checks the byte count. The write is not a durable storage benchmark.
- Exec echo runs /bin/echo in an already-running container. The initial sleep process is created before timing and cleaned up at the end.

## Previous 0.2.1 comparisons with Docker Engine and Podman


Each cell shows **median / p95 in milliseconds**, lower is faster. The two tables answer different questions. All 31 measured samples and version strings are included. Results describe this host and these commands only.

### How long does each tool take from the terminal?

Blooddocker and Podman used their own CLIs. Docker Engine and Kiri used Docker CLI 29.1.3 with different explicit Unix sockets. The baseline is the earlier Blooddocker 0.1.0 build at 4e9ec66.

| Engine | Run true | Write 1 MiB | Exec echo |
| --- | ---: | ---: | ---: |
| Blooddocker 0.2.1 | 13.29 / 22.23 | 18.56 / 26.93 | 2.95 / 4.19 |
| Docker | 249.34 / 308.88 | 251.08 / 316.65 | 85.74 / 109.63 |
| Podman | 204.23 / 219.26 | 211.22 / 261.18 | 151.92 / 171.86 |
| Kiri | 39.81 / 53.17 | 47.27 / 66.76 | 24.08 / 28.78 |
| Blooddocker 0.1.0 | 51.47 / 60.40 | 53.56 / 68.95 | 12.21 / 20.23 |

[Raw samples](v021.json). The native Blooddocker workflow had the lowest median for all three workloads in this run. Its process startup time includes less client work than a Docker CLI invocation.

### What happens when every engine uses the same client?

Docker CLI 29.1.3 ran the timed operations for all four engines. Podman used its Docker compatibility service. Blooddocker used its serve command.

| Engine | Run true | Write 1 MiB | Exec echo |
| --- | ---: | ---: | ---: |
| Blooddocker 0.2.1 | 42.52 / 61.03 | 48.26 / 76.86 | 25.87 / 30.89 |
| Docker | 251.87 / 345.37 | 262.55 / 358.37 | 89.22 / 111.36 |
| Podman | 340.63 / 383.14 | 338.55 / 383.67 | 108.64 / 132.37 |
| Kiri | 40.98 / 55.58 | 46.84 / 67.20 | 25.81 / 39.21 |

[Raw samples](shared-v021.json). Kiri had the lowest median in each shared-client case. Even with the same client, the results include connection handling and the entire lifecycle. They do not isolate the kernel or predict application throughput.

[Earlier 0.2.0 native samples](wsl2.json) · [Earlier 0.2.0 shared-client samples](shared-wsl2.json)

### Reproduce

The timed binary corresponds to the container execution code at 0bdefa4, before adding the optional private transfer commands. The run used Ubuntu 24.04 userspace under WSL2, Linux 6.18.33.2, Docker Engine 29.1.3 with overlay2, Podman 4.9.3 with crun and overlay, and Kiri 0.3.0 reporting API 1.47. Docker Engine used a dedicated data root without a bridge. The WSL kernel and storage were shared. The local engines and Kiri had separate data stores and different existing state. No CPU pinning or dedicated physical host was used.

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
