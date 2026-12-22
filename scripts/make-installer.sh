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

# /usr/local est monte executable en mode developpeur ChromeOS (contrairement a
# /home/chronos/.../Downloads et /var/tmp, en noexec).
W=/usr/local/tmp/raye-image
IMG=raye-cm1406.tar.gz
KIT=$W/kit
die(){ echo "[-] $*" >&2; exit 1; }
info(){ echo "== $*"; }
CURL=(curl --fail --location --show-error --connect-timeout 20 --retry 3 --retry-delay 3 --speed-time 45 --speed-limit 2000)

DRY=0
for a in "$@"; do
  case "$a" in --dry-run|-h|--help) DRY=1 ;; esac
done

mkdir -p "$W"
cd "$W"
info "Extraction de l'installateur Raye..."
rm -rf "$KIT"; mkdir -p "$KIT"
sed '1,/^__KIT__$/d' "$SELF" | base64 -d | tar -xz -C "$KIT" \
  || die "Installateur corrompu (partie kit illisible)."
if (( DRY )); then
  exec bash "$KIT/install.sh" --image "$W/$IMG" "$@"
fi

if [[ ! -s "$IMG" ]]; then
  avail_kb=$(df -Pk "$W" | awk 'NR==2 {print $4}')
  (( avail_kb > 3 * 1048576 )) || die "Il faut au moins 3 Go libres dans $W (actuellement $((avail_kb / 1024)) Mo)."
fi

info "Recuperation des sommes SHA256 de la release..."
"${CURL[@]}" --silent --retry 1 --max-time 45 -o SHA256SUMS.tmp "$URL/SHA256SUMS" \
  || die "Release introuvable ou pas de reseau (GitHub inaccessible). Verifier le Wi-Fi dans ChromeOS, puis relancer."
mv -f SHA256SUMS.tmp SHA256SUMS

if grep " $IMG\$" SHA256SUMS | sha256sum -c --status 2>/dev/null; then
  info "Image deja telechargee et verifiee : $IMG"
else
  mapfile -t parts < <(awk '/\.part-/{print $2}' SHA256SUMS)
  (( ${#parts[@]} > 0 )) || die "SHA256SUMS ne contient aucun morceau $IMG.part-*."
  : > "$IMG"
  for p in "${parts[@]}"; do
    info "Telechargement de $p (reprise possible si interrompu)..."
    ok=0
    for _ in 1 2; do
      "${CURL[@]}" -C - -o "$p" "$URL/$p" \
        || die "Telechargement interrompu : $p. Relancer la commande pour reprendre."
      if grep " $p\$" SHA256SUMS | sha256sum -c --status; then ok=1; break; fi
      rm -f "$p"
      echo "[!] Somme SHA256 incorrecte pour $p, nouvel essai..."
    done
    (( ok )) || die "Somme SHA256 incorrecte pour $p apres deux essais."
    cat "$p" >> "$IMG"
    rm -f "$p"
  done
  if ! grep " $IMG\$" SHA256SUMS | sha256sum -c -; then
    rm -f "$IMG"
    die "Image $IMG corrompue (SHA256 incorrect) : image effacee, relancer."
  fi
  info "Image verifiee : $IMG"
fi

exec bash "$KIT/install.sh" --image "$W/$IMG" "$@"
__KIT__
B
sed -i 's|^set -euo pipefail$|set -euo pipefail\nSELF=$(readlink -f "$0")|' "$3"
tar -C "$R" -cz install install.sh scripts rootfs VERSION | base64 >> "$3"
