"""Hard-stop one private QEMU guest and boot its disposable ext4 volume again."""

import os
import selectors
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def boot(kernel, initrd, image, phase, marker):
    cmd = [
        "qemu-system-x86_64",
        "-nodefaults",
        "-display",
        "none",
        "-serial",
        "stdio",
        "-no-reboot",
        "-accel",
        "tcg",
        "-cpu",
        "max",
        "-smp",
        "2",
        "-m",
        "640",
        "-nic",
        "none",
        "-kernel",
        kernel,
        "-initrd",
        initrd,
        "-drive",
        f"if=virtio,cache=none,format=raw,file={image}",
        "-append",
        f"console=ttyS0 quiet loglevel=3 rdinit=/init panic=-1 phase={phase}",
    ]
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as vm:
        try:
            with selectors.DefaultSelector() as selector:
                selector.register(vm.stdout, selectors.EVENT_READ)
                deadline = time.monotonic() + 240
                output = b""
                while selector.select(max(0, deadline - time.monotonic())):
                    chunk = os.read(vm.stdout.fileno(), 4096)
                    if not chunk:
                        break
                    sys.stdout.buffer.write(chunk)
                    sys.stdout.buffer.flush()
                    output = (output + chunk)[-8192:]
                    if marker in output:
                        if phase == "first":
                            vm.kill()
                        vm.wait(timeout=20)
                        return
            raise RuntimeError(f"Guest did not reach {phase} checkpoint")
        finally:
            if vm.poll() is None:
                vm.kill()
                vm.wait(timeout=10)


if __name__ == "__main__":
    kernel, initrd, scratch = sys.argv[1:]
    with tempfile.TemporaryDirectory(dir=scratch) as tmp:
        disk = Path(tmp) / "test.ext4"
        with disk.open("xb") as f:
            f.truncate(256 * 1024 * 1024)
        subprocess.run(["mkfs.ext4", "-q", "-F", disk], check=True)
        boot(kernel, initrd, disk, "first", b"READY FOR POWER CUT")
        boot(kernel, initrd, disk, "second", b"GUEST PASSED")
