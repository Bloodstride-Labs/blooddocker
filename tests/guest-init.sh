#!/bin/sh
# Only the initramfs created by rootless-vm.sh should run this file.
test "$$" = 1 || exit 1
export PATH=/usr/bin:/bin:/sbin
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
if [ -f /delegated-fixture ]; then
    # The host cgroup hierarchy is never mounted in this guest.
    mount -t cgroup2 none /sys/fs/cgroup || exit 1
    cg=/sys/fs/cgroup
    echo '+cpu +memory +pids' > "$cg/cgroup.subtree_control" || exit 1
    mkdir "$cg/delegated" || exit 1
    cg="$cg/delegated"
    echo '+cpu +memory +pids' > "$cg/cgroup.subtree_control" || exit 1
    mkdir "$cg/session" || exit 1
    echo $$ > "$cg/session/cgroup.procs" || exit 1
    chown 1000:1000 "$cg" "$cg/cgroup.procs" "$cg/cgroup.subtree_control" "$cg/session" "$cg/session/cgroup.procs" || exit 1
    mount -o bind "$cg" /sys/fs/cgroup || exit 1
fi
mount -t tmpfs tmpfs /tmp
chmod 1777 /tmp
if [ -n "$phase" ]; then
    mount -t ext4 /dev/vda /home/tester || poweroff -f
    export phase
else
    mount -t tmpfs tmpfs /home/tester
fi
chown 1000:1000 /home/tester
echo "Guest $(uname -r)"
# These are the distro-provided mapping helpers, installed only inside
# the guest. The host test never modifies an account or system policy.
chmod 4755 /usr/bin/newuidmap /usr/bin/newgidmap
export HOME=/home/tester USER=tester LOGNAME=tester
cd /home/tester
run_case() {
    /usr/bin/setpriv --reuid=1000 --regid=1000 --clear-groups /bin/sh -e /case.sh "$@"
}
verify() {
    run_case || return 1
    if [ -f /delegated-fixture ]; then
        chown 0:0 /sys/fs/cgroup || return 1
        run_case withdrawn || return 1
        if /usr/bin/setpriv --reuid=1000 --regid=1000 --clear-groups --no-new-privs \
            /usr/bin/blooddocker rootless run --rm busybox true; then
            echo 'Unexpected launch without working mapping helpers'
            return 1
        fi
        echo 'Mapping helper denial was not bypassed'
    fi
}
if verify; then echo "GUEST PASSED";else echo "GUEST FAILED";fi
sync
poweroff -f
