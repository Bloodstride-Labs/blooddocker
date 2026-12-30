#!/bin/sh
export PATH=/usr/bin:/bin:/sbin
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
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
if /usr/bin/setpriv --reuid=1000 --regid=1000 --clear-groups /bin/sh -e /case.sh;then echo "GUEST PASSED";else echo "GUEST FAILED";fi
sync
poweroff -f
