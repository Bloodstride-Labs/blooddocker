#!/bin/bash
set -euo pipefail
# Ephemeral initramfs. No network, shared filesystems or host disks.
if [[ $# -lt 2 || $# -gt 3 || ( $# == 3 && $3 != --reboot && $3 != --delegated ) ]]; then
  echo "Usage: bash tests/rootless-vm.sh ENGINE VMLINUZ [--reboot|--delegated]" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
dir=$(mktemp -d /tmp/bd-guest.XXXXXXXX)
cleanup() { [[ $dir == /tmp/bd-guest.???????? ]] && rm -rf -- "$dir"; }
trap cleanup EXIT
mkdir -p "$dir"/{bin,usr/bin,sbin,dev,proc,sys,etc,home/tester,tmp,run,root}
install -m 755 /usr/bin/busybox "$dir/bin/busybox"
ln -s busybox "$dir/bin/sh"
ln -s /bin/busybox "$dir/usr/bin/busybox"
install_program() {
  install -m 755 "$1" "$dir/usr/bin/${2:-$(basename "$1")}"
  { ldd "$1" 2>/dev/null || true; } |awk '/=> \//{print $3} /^\s*\//{print $1}' |while read -r lib; do
    mkdir -p "$dir$(dirname "$lib")"
    cp -L "$lib" "$dir$lib"
  done
}
for cmd in env unshare newuidmap newgidmap setpriv mkdir stat id cat chmod cp realpath du mktemp timeout docker; do install_program /usr/bin/$cmd;done
install_program "$1" blooddocker
mkdir -p "$dir/lib64"
cp -L /lib64/ld-linux-x86-64.so.2 "$dir/lib64/ld-linux-x86-64.so.2"
printf 'root:x:0:0:root:/root:/bin/sh\ntester:x:1000:1000:test:/home/tester:/bin/sh\n' >"$dir/etc/passwd"
printf 'root:x:0:\ntester:x:1000:\n' >"$dir/etc/group"
printf 'tester:100000:65536\n' > "$dir/etc/subuid"
cp "$dir/etc/subuid" "$dir/etc/subgid"
printf 'passwd: files\ngroup: files\nsubid: files\n' > "$dir/etc/nsswitch.conf"
chmod 755 "$dir"
install -m 755 "$here/guest-init.sh" "$dir/init"
if [[ ${3:-} == --reboot ]]; then
  install -m 755 "$here/reboot-case.sh" "$dir/case.sh"
elif [[ ${3:-} == --delegated ]]; then
  install -m 755 "$here/delegated.sh" "$dir/case.sh"
  touch "$dir/delegated-fixture"
else
  install -m 755 "$here/rootless.sh" "$dir/case.sh"
fi
(cd "$dir";find . -print0|cpio --quiet --owner=0:0 -0 -o -H newc |gzip -1) > "$dir.cpio.gz"
trap 'rm -f -- "$dir.cpio.gz";cleanup' EXIT
if [[ ${3:-} == --reboot ]]; then
  # The disk is created outside the archived tree and cannot name a host drive.
  python3 "$here/reboot.py" "$2" "$dir.cpio.gz" "$dir"
  exit
fi
report=$(mktemp)
trap 'rm -f -- "$report" "$dir.cpio.gz";cleanup' EXIT
timeout -k 3 220 qemu-system-x86_64 -nodefaults -display none -serial stdio -no-reboot -accel tcg -cpu max -smp 2 -m 640 -nic none -kernel "$2" -initrd "$dir.cpio.gz" -append 'console=ttyS0 quiet loglevel=3 rdinit=/init panic=-1' |tee "$report"
grep -q '^GUEST PASSED' "$report"
