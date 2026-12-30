# Security and trust model

Blooddocker is an experimental Linux engine for a dedicated, disposable development VM. Run only software, images, build contexts and Compose files that you trust. The default system engine runs as VM root. The explicit rootless mode runs as an ordinary account with a mapped user namespace. Do not offer the socket or CLI to untrusted users. Control access grants the privileges of the engine account, including VM root for the system engine. There is no production security or multi-tenant isolation guarantee.

## Boundaries

- The supervisor uses new mount, PID, IPC and UTS namespaces. The default network is a separate namespace with loopback. Published TCP ports bind to host loopback. The explicit host mode shares host networking. The slirp mode grants outbound connectivity through a per-container slirp4netns process with its seccomp option enabled. It can reach DNS, external destinations, LAN addresses and any other services routable through the VM. Disabling the helper’s host loopback mapping is not a network access policy. Use it only in a VM with appropriate external network restrictions.
- The child mounts a private root tree, a read-only proc filesystem and a small set of devices. It changes root, clears supplementary groups and drops the capability bounding set. It applies no-new-privileges and a limited seccomp denylist before replacing itself with the requested program.
- A privileged system engine maps UID 0 to the VM root UID. The rootless launcher requests an assigned subordinate UID/GID range using util-linux unshare, newuidmap and newgidmap. It checks the maps and clears supplementary groups. All containers in one rootless server share this user namespace. Do not treat them as separate tenants. There is no AppArmor or SELinux policy bundled here. The seccomp list does not attempt the coverage of a mature container platform. Use a VM with no secrets or valuable data. Do not expose host directories to that VM.
- Resource controls require a writable cgroup v2 hierarchy with the requested controllers available. A missing requested control fails startup. There is no quota on image downloads after decompression, volume growth, retained logs or aggregate disk use. Keep the VM's storage bounded.
- Use a dedicated state directory owned by the engine account on Linux storage, with mode 0700 and trusted ancestors. Image metadata and environment entries are stored as plaintext. Do not pass secrets. Named volumes persist until explicitly removed. Do not edit state or run simultaneous destructive operations.
- The built-in pull command is for public Docker Hub images. The downloader verifies descriptor hashes and lengths before passing an OCI layout to umoci. Tags can change. A digest match authenticates bytes against the fetched manifest and does not establish publisher trust. Archive loading and directory import are for trusted local inputs only.
- The HTTP control server supports local development clients only. Leave the socket inside the private state directory. Never expose it over a network, bind-mount it into a container or override its file permissions. There is no TLS, access control beyond the Unix directory permissions, or remote-client rate limiting.

## Optional private registry support

Login accepts a password on stdin and delegates TLS transport to Skopeo. It stores a root-readable auth file under the private engine store in registry/auth.json. Its encoding is reversible. Use a narrowly scoped, temporary credential, log out after use, and revoke it at the registry when finished. Never commit or back up this store with source code. Only install trusted CA files. The transport requires TLS verification. Login and logout are serialized with private transfers.

A push publishes the entire image filesystem and its metadata as a single layer. Inspect it for secrets first. Do not push an image built from an untrusted context. A fetch still requires a trusted registry and image author. Digest checks do not prove publisher identity.

## Reporting

For a suspected security problem, contact the maintainer privately using the contact method on [Harshit Gupta's GitHub profile](https://github.com/harshitgupta31415). Include the commit, Linux kernel version, Blood version, expected behavior and a minimal synthetic reproduction. Do not attach credentials, private images or confidential logs to public issues.

## Command execution

The local API uses up to 128 workers. Each control connection has a receive timeout. Completed command records may include arguments. Recent records stay on disk until the next eligible cleanup pass. There is no hard storage quota. Do not put secrets in command arguments. A retained API workload can have a second Unix socket in its private host-side container directory. This socket receives opaque execution IDs, never shell strings or host paths. Keep the entire state directory private. A live command uses the same mount tree, numeric user, privilege restrictions and cgroup membership as the workload. The main process may outlive the API. Stop workloads explicitly before removing or upgrading the engine.

## Restart and build operations

The always and unless-stopped policies can launch previously started workloads when serve starts. Only use a trusted store. Stop and remove services that should never run again. Unbounded retries can grow logs and consume storage. Use a retry limit for a failing job. Review the supported ignore-file subset in the README. An ignore list is not a secret-management mechanism. Keep credentials outside the build directory.
