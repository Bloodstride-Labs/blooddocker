#!/bin/sh
# Build the optional GTK app separately so the CLI stays headless.
set -eu
cd "$(dirname "$0")/.."
version=$(out/blooddocker version | cut -d' ' -f2)
test -n "$version"
(cd desktop && blood check && blood lint && blood test && BLOOD_CPU=generic blood build --release -o ../out/blooddocker-desktop)
package="blooddocker-desktop_${version}_amd64.deb"
root=$(mktemp -d /tmp/bd-desktop.XXXXXXXX)
trap 'rm -rf -- "$root"' EXIT
share="$root/usr/share/blooddocker/desktop"
install -d "$root/DEBIAN" "$root/usr/bin" "$root/usr/lib/blooddocker" "$share" "$root/usr/share/applications" "$root/usr/share/doc/blooddocker-desktop"
install -m 644 brand/blooddocker.png desktop/style.css "$share/"
install -m 755 out/blooddocker-desktop "$root/usr/lib/blooddocker/desktop"
install -m 755 desktop/launch.sh "$root/usr/bin/blooddocker-desktop"
install -m 644 desktop/blooddocker.desktop "$root/usr/share/applications/"
install -m 644 LICENSE "$root/usr/share/doc/blooddocker-desktop/copyright"
cat > "$root/DEBIAN/control" <<EOF
Package: blooddocker-desktop
Version: $version
Architecture: amd64
Maintainer: harshitgupta31415 <harshitgupta31415@users.noreply.github.com>
Section: utils
Priority: optional
Homepage: https://github.com/Bloodstride-Labs/blooddocker
Depends: blooddocker (= $version), sudo, libgtk-3-0t64, libgdk-pixbuf-2.0-0, libglib2.0-0t64
Recommends: fonts-inter
Description: Native GTK 3 manager for a local Blooddocker engine
 Inspect local resources, start and stop workloads, and read logs.
EOF
dpkg-deb --build --root-owner-group "$root" "out/$package"
(cd out && sha256sum blooddocker blooddocker-desktop "blooddocker_${version}_amd64.deb" "$package" > SHA256SUMS && sha256sum -c SHA256SUMS)
