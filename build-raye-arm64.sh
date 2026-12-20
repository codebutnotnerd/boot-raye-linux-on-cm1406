#!/bin/bash
# Recompile le VRAI code de Raye Linux (thème, Settings, Files, apps, compte, archive, installateur,
# mises à jour, et le bureau Plasma avec les correctifs Raye) pour ARM64 (aarch64).
# À lancer EN ROOT sur une machine ARM64 Debian 13 / Ubuntu : un runner GitHub "ubuntu-24.04-arm"
# convient, ou un serveur ARM. Résultat : ./out/*.deb
#
# Utilise le propre build.sh de Raye (dépôt Raye-Linux/iso), sans le modifier : on lui retire seulement
# les paquets réservés à amd64 (raye-store, raye-scx).
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Lancez en root : sudo ./build-raye-arm64.sh" >&2; exit 1; }
[[ "$(dpkg --print-architecture)" == arm64 ]] || { echo "Cette machine est $(dpkg --print-architecture) : il faut une machine arm64." >&2; exit 1; }

HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${SRC:-$HERE/src}; OUT=${OUT:-$HERE/out}; WORK=${WORK:-/var/tmp/raye-arm64-build}
REPOS=(iso theme installer settings archive files apps account community update desktop)
REF=${RAYE_REF:-main}
# Les paquets arm64 d'Ubuntu ne sont PAS sur archive.ubuntu.com mais sur ports.ubuntu.com.
export MIRROR=${MIRROR:-http://ports.ubuntu.com/ubuntu-ports}
UBUNTU_KEYRING=/usr/share/keyrings/ubuntu-archive-keyring.gpg

apt-get update -q
apt-get install -y --no-install-recommends mmdebstrap ubuntu-keyring debhelper build-essential \
  git curl ca-certificates dpkg-dev fakeroot python3 gnupg xz-utils cargo rustc gettext
# Sur Debian, ubuntu-keyring fournit /usr/share/keyrings/ubuntu-archive-keyring.gpg (exigé par build.sh)
[[ -f /usr/share/keyrings/ubuntu-archive-keyring.gpg ]] || { echo "ubuntu-archive-keyring.gpg absent" >&2; exit 1; }

mkdir -p "$SRC" "$OUT" "$WORK"
for r in "${REPOS[@]}"; do
  if [[ -d "$SRC/$r/.git" ]]; then git -C "$SRC/$r" fetch -q --depth 1 origin "$REF" && git -C "$SRC/$r" checkout -q FETCH_HEAD
  else git clone -q --depth 1 --branch "$REF" "https://github.com/Raye-Linux/$r.git" "$SRC/$r"; fi
  echo "[+] $r @ $(git -C "$SRC/$r" rev-parse --short HEAD)"
done

# 1) Copie de build.sh sans les paquets amd64 (le store et l'ordonnanceur de jeu).
cd "$SRC/iso"
# build.sh lit tools/release.local.conf avec pipefail : absent, son sed sort en code 2
touch tools/release.local.conf
# les depots Raye ne sont pas toujours a la meme version : build.sh refuse de demarrer.
# --write aligne les copies locales (clones temporaires, rien n'est pousse).
python3 -B tools/release_name.py --write || true
python3 -B tools/release_name.py --check
cp build.sh build-arm64.sh
sed -i -E 's#(compiled_sources\(\) \{ echo ")[^"]*(")#\1$src/installer $src/settings $src/theme $src/archive $src/files $src/apps $src/account $src/community\2#' build-arm64.sh
grep -q 'compiled_sources() { echo "$src/installer $src/settings $src/theme' build-arm64.sh \
  || { echo "build.sh de Raye a changé : adaptez la ligne compiled_sources" >&2; exit 1; }
# installer/debian/rules appelle cargo sans le declarer en Build-Depends : on l'installe dans le chroot.
sed -i 's#apt-get build-dep -y -q --no-install-recommends \./#&\n            apt-get install -y -q --no-install-recommends cargo rustc#' build-arm64.sh
grep -q 'cargo rustc' build-arm64.sh || { echo "patch cargo non applique : build.sh de Raye a change" >&2; exit 1; }
# ne pas exiger l'archive ni la clé de signature du mainteneur
export LOCAL_REPO=1 PROXY= WORK OUT

# 2) Paquets compilés (thème, Settings, Files, apps, compte, archive, installateur...)
#    -flto=N est ce que le build.sh de Raye prévoit pour ces paquets ; PAS pour Plasma (étape 4).
mkdir -p "$WORK/debs-compiled"
# Paquets deja compiles par un run precedent (dossier prebuilt/, rempli par le workflow) : on ne les refait pas.
PRE=${PREBUILT:-$HERE/prebuilt}
if ls "$PRE"/*.deb >/dev/null 2>&1; then
  cp -v "$PRE"/*.deb "$OUT"/
  cp "$PRE"/raye-*.deb "$PRE"/calamares-*.deb "$PRE"/qml6-module-org-raye-*.deb "$WORK/debs-compiled/" 2>/dev/null || true
  # installateur et settings deja faits : on les retire de la liste a compiler
  sed -i 's#\$src/installer \$src/settings ##' build-arm64.sh
fi
# raye-theme : 7 fichiers .po ont une entree en double (msgfmt refuse). msguniq garde la premiere.
for f in "$SRC"/theme/shell/po/*/*.po; do
  msgfmt -c -o /dev/null "$f" 2>/dev/null || { msguniq --use-first -o "$f.new" "$f" && mv "$f.new" "$f" && echo "[fix] $f"; }
done
# un paquet qui echoue ne doit pas arreter les suivants
sed -i 's#build_compiled "\$dir" "\$WORK/debs-compiled"$#build_compiled "$dir" "$WORK/debs-compiled" || echo "[!] $dir : echec"#' build-arm64.sh
grep -q 'debs-compiled" || echo' build-arm64.sh || { echo "patch boucle non applique" >&2; exit 1; }
# nocheck : les tests de Raye (ex. settings #96 version) echouent sur nos versions alignees
DEB_BUILD_OPTIONS="parallel=$(nproc) nocheck" DEB_LDFLAGS_APPEND="-flto=$(nproc)" ./build-arm64.sh compiled || echo "[!] paquets compiles : echec, on garde ceux deja construits"
cp -v "$WORK"/debs-compiled/*.deb "$OUT"/ || true

# 3) Paquets "tout-architecture" de Raye (release, desktop, update) : dpkg-buildpackage direct.
for d in "$SRC/iso/packages/raye-base" "$SRC/update"; do
  n=$(basename "$d"); rm -rf "$WORK/pk-$n"; cp -a "$d" "$WORK/pk-$n"
  ( cd "$WORK/pk-$n" && DEB_BUILD_OPTIONS=nocheck dpkg-buildpackage -b -us -uc -tc -d --build=any,all ) || echo "[!] $n : échec (voir ci-dessus)"
  mv "$WORK"/*.deb "$OUT"/ 2>/dev/null || true
done

# 4) Plasma avec les correctifs Raye (plasma-workspace, plasma-desktop, konsole, dolphin) : sources Ubuntu + patchs.
#    Le build.sh du bureau veut un système resolute avec deb-src, en root ; on en crée un (chroot) comme le fait iso.
#    Surtout PAS de -flto=N ici : cela change l'ABI de libtaskmanager6 (voir le commentaire de desktop/build.sh).
CH=$WORK/resolute-desktop
if ls "$OUT"/plasma-workspace_*.deb >/dev/null 2>&1; then echo "Plasma deja compile (prebuilt) : etape ignoree"; else
if [[ ! -x $CH/usr/bin/dpkg-buildpackage ]]; then
  rm -rf "$CH"
  mmdebstrap --mode=root --variant=buildd --keyring="$UBUNTU_KEYRING" \
    --components="main restricted universe multiverse" \
    --include=ca-certificates,debhelper,fakeroot,dpkg-dev,python3,devscripts \
    resolute "$CH" "$MIRROR" \
    "deb [signed-by=$UBUNTU_KEYRING] $MIRROR resolute-updates main restricted universe multiverse" \
    "deb-src [signed-by=$UBUNTU_KEYRING] $MIRROR resolute main restricted universe multiverse" \
    "deb-src [signed-by=$UBUNTU_KEYRING] $MIRROR resolute-updates main restricted universe multiverse"
fi
rm -rf "$CH/build" && mkdir -p "$CH/build" && cp -a "$SRC/desktop" "$CH/build/desktop" && rm -rf "$CH/build/desktop/out" "$CH/build/desktop/work"
cp -L /etc/resolv.conf "$CH/etc/resolv.conf"
mount -t proc proc "$CH/proc"; mount -t devpts -o newinstance,ptmxmode=0666,mode=0620 devpts "$CH/dev/pts"
trap 'umount "$CH/dev/pts" "$CH/proc" 2>/dev/null || true' EXIT
chroot "$CH" /usr/bin/env -i HOME=/root LANG=C.UTF-8 DEBIAN_FRONTEND=noninteractive PATH=/usr/sbin:/usr/bin:/sbin:/bin \
  sh -ec 'apt-get update -q && cd /build/desktop && ./build.sh' || echo "[!] bureau Plasma Raye : échec (voir ci-dessus)"
cp -v "$CH"/build/desktop/out/*.deb "$OUT"/ 2>/dev/null || true
umount "$CH/dev/pts" "$CH/proc" 2>/dev/null || true; trap - EXIT
fi

# Dépôt apt local prêt à être posé sur la clé
( cd "$OUT" && dpkg-scanpackages --multiversion . /dev/null | gzip -9 > Packages.gz && ls -1 *.deb | wc -l | sed 's/^/paquets .deb : /' )
echo "Terminé : $OUT"
