#!/bin/bash
# Fabrique raye-install.sh : un seul fichier qui telecharge l'image d'une release et ecrit la cle.
# Usage : make-installer.sh <proprietaire/depot> <tag> <sortie>
set -euo pipefail
R="$(cd "$(dirname "$0")/.." && pwd)"
cat > "$3" <<H
#!/bin/bash
set -euo pipefail
URL=https://github.com/$1/releases/download/$2
H
cat >> "$3" <<'B'
[[ $EUID -eq 0 ]] || { echo "Lancer avec sudo, dans VT2"; exit 1; }
compat=$(tr '\0' ' ' < /proc/device-tree/compatible 2>/dev/null || true)
[[ $compat == *google,tarkin* || ${FORCE_BOARD:-0} == 1 ]] || { echo "Ce script est pour le Chromebook ASUS CM1406 (tarkin)."; exit 1; }
W=/var/tmp/raye-image; mkdir -p $W/kit; cd $W
[[ -f raye-cm1406.tar.gz ]] || (( $(df -Pk $W | awk 'NR==2{print $4}') > 6*1048576 )) || { echo "Il faut au moins 6 Go libres dans /var/tmp."; exit 1; }
get(){ curl -fL --retry 3 -C - -o "$1" "$URL/$1"; }
curl -fsSL -o SHA256SUMS $URL/SHA256SUMS || { echo "Release introuvable (depot prive ou pas de reseau)."; exit 1; }
IMG=raye-cm1406.tar.gz
if ! grep " $IMG\$" SHA256SUMS | sha256sum -c --status 2>/dev/null; then
  : > $IMG
  for p in $(awk '/\.part-/{print $2}' SHA256SUMS); do
    get $p; grep " $p\$" SHA256SUMS | sha256sum -c -; cat $p >> $IMG; rm $p
  done
  grep " $IMG\$" SHA256SUMS | sha256sum -c -
fi
sed '1,/^__KIT__$/d' "$SELF" | base64 -d | tar -xz -C kit
exec bash kit/install.sh --image $W/$IMG "$@"
__KIT__
B
sed -i 's|^set -euo pipefail$|set -euo pipefail\nSELF=$(readlink -f "$0")|' "$3"
tar -C "$R" -cz install install.sh scripts rootfs VERSION | base64 >> "$3"
