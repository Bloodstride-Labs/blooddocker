#!/bin/sh
# Build an amd64 package without modifying the host or registering a service.
set -eu
cd "$(dirname "$0")/.."
test "$(dpkg --print-architecture)" = amd64
version=$(./out/blooddocker version | awk '$1 == "blooddocker" { print $2 }')
test -n "$version"
package="blooddocker_${version}_amd64.deb"
root=$(mktemp -d /tmp/blooddocker-deb.XXXXXXXX)
trap 'rm -rf -- "$root"' EXIT
docs="$root/usr/share/doc/blooddocker"
shared="$root/usr/share/blooddocker"
install -d "$root/DEBIAN" "$root/usr/bin" "$docs" "$shared/examples/web"
install -m 755 out/blooddocker "$root/usr/bin/blooddocker"
install -m 644 LICENSE "$docs/copyright"
install -m 644 README.md SECURITY.md "$docs/"
install -m 644 examples/compose.yaml "$shared/examples/"
install -m 644 examples/web/Dockerfile examples/web/index.html "$shared/examples/web/"
cat > "$root/DEBIAN/control" <<EOF
Package: blooddocker
Version: $version
Architecture: amd64
Maintainer: harshitgupta31415 <harshitgupta31415@users.noreply.github.com>
Section: admin
Priority: optional
Homepage: https://github.com/Bloodstride-Labs/blooddocker
Depends: libc6 (>= 2.36), libseccomp2, busybox-static, coreutils, iproute2, tar, libarchive-tools, umoci, curl, ca-certificates, yq
Recommends: uidmap, util-linux (>= 2.39), slirp4netns, skopeo
Description: Experimental Linux container engine written in Blood
 Build and run trusted images in a disposable Linux VM.
 This package does not start a daemon or change Docker contexts.
EOF
dpkg-deb --build --root-owner-group "$root" "out/$package"
test "$(dpkg-deb -f "out/$package" Version)" = "$version"
dpkg-deb -x "out/$package" "$root/check"
cmp "$root/check/usr/bin/blooddocker" out/blooddocker
"$root/check/usr/bin/blooddocker" version
(cd out && sha256sum blooddocker "$package" > SHA256SUMS && sha256sum -c SHA256SUMS)
