#!/bin/bash
# Construit l'image Raye prete a demarrer. A lancer en root sur Ubuntu ARM64.
# Usage : build-image.sh <dossier-des-debs> <sortie.tar.gz>
set -euo pipefail
R="$(cd "$(dirname "$0")/.." && pwd)"; DEBS=$(readlink -f "$1"); OUT=$(readlink -f "$2")
[[ $EUID -eq 0 && $(uname -m) == aarch64 ]] || { echo "root sur ARM64 requis" >&2; exit 1; }
BASE=https://cdimage.ubuntu.com/ubuntu-base/releases/26.04/release
W=$(mktemp -d); M=$W/root; mkdir -p $M
trap 'for d in dev/pts dev sys proc; do umount -l $M/$d 2>/dev/null || true; done; rm -rf "$W"' EXIT
curl -fsSL $BASE/SHA256SUMS -o $W/SUMS
F=$(awk '/ubuntu-base-.*-base-arm64.tar.gz/{sub(/^\*/,"",$2); print $2}' $W/SUMS | sort -V | tail -1)
curl -fsSL $BASE/$F -o $W/$F
(cd $W && grep "$F\$" SUMS | sha256sum -c -)
tar -xpzf $W/$F -C $M --numeric-owner
mount -t proc proc $M/proc; mount --rbind /sys $M/sys; mount --make-rslave $M/sys
mount --rbind /dev $M/dev; mount --make-rslave $M/dev
rm -f $M/etc/resolv.conf; cp /etc/resolv.conf $M/etc/resolv.conf
printf '#!/bin/sh\nexit 101\n' > $M/usr/sbin/policy-rc.d; chmod 755 $M/usr/sbin/policy-rc.d
rm -f $M/etc/apt/sources.list.d/*
cat > $M/etc/apt/sources.list.d/ubuntu.sources <<S
Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports
Suites: resolute resolute-updates resolute-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
S
run(){ chroot $M /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin:/usr/local/bin HOME=/root DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 "$@"; }
eval "$(sed -n '/^PKGS=(/,/)$/p' $R/install/install-usb.sh)"
run apt-get update
run apt-get install -y --no-install-recommends "${PKGS[@]}" \
  gcc libc6-dev libegl-dev libgles-dev libgbm-dev libdrm-dev python3-venv libc++1 libc++abi1 libcap2-bin patchelf \
  language-pack-fr language-pack-en language-pack-kde-fr language-pack-kde-en
run python3 -m venv /opt/raye-gpu/venv
run /opt/raye-gpu/venv/bin/pip install -q lief
cp -R --no-preserve=ownership $R/rootfs/. $M/
chmod 755 $M/usr/local/bin/* $M/usr/local/libexec/raye-arm64/*
mkdir -p $M/var/lib/raye-arm64/debs; cp $DEBS/*.deb $M/var/lib/raye-arm64/debs/
run sh -c 'cd /var/lib/raye-arm64/debs && dpkg-scanpackages --multiversion . /dev/null > Packages && gzip -9kf Packages'
run env RAYE_BUILD=1 /usr/local/libexec/raye-arm64/firstboot || { cat $M/var/log/raye-arm64-firstboot.log; exit 1; }
for p in plasma-workspace raye-shell sddm; do run dpkg -s $p >/dev/null || { echo "manque : $p"; exit 1; }; done
date -u +%FT%TZ > $M/var/lib/raye-arm64/prebuilt
rm -f $M/usr/sbin/policy-rc.d $M/var/lib/raye-arm64/firstboot.{attempts,failed,reason} $M/var/log/raye-arm64-firstboot.log $M/etc/machine-id
run apt-get clean
rm -f $M/etc/resolv.conf; ln -s /run/systemd/resolve/stub-resolv.conf $M/etc/resolv.conf
for d in dev sys proc; do umount -R -l $M/$d; done
tar -C $M --numeric-owner --xattrs -czf "$OUT" .
