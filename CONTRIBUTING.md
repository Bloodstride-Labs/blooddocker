# Contributing

Start with an open issue or describe a small reproducible use case. Read [the trust model](SECURITY.md) before running a workload. Coding agents should read [AGENTS.md](AGENTS.md).

Keep engine behavior in Blood. Use a feature branch, the [PR template](.github/pull_request_template.md) and a short verification section. State which Docker client and Linux environment you used. For the repository's disclosure requirements see AGENTS.md. Do not publish tokens or real customer workloads.

## Local checks

With the dependencies from the [README](README.md) installed, run from the checkout.

~~~sh
sh scripts/build.sh
sudo bash tests/linux.sh "$PWD/out/blooddocker"
sudo bash tests/example.sh "$PWD/out/blooddocker"
~~~

The first command checks types, lints, runs Blood tests and builds the executable. The integration checks use private stores and a test socket. The Docker executable is a client for that socket. No existing daemon is needed. Run them in a disposable VM.

Include a negative case for each new lifecycle transition. Check output, exit status and cleanup. If you add compatibility, include a test against the stock Docker client. Document unsupported combinations and reject unsafe options clearly. Keep generated binaries, image data and secret configuration out of commits.

## Working together

For a shared change, agree on an interface and an independent test fixture on the issue. Credit each person's changes under their own identity. Confirm both authors' preferred attribution for jointly written commits.
