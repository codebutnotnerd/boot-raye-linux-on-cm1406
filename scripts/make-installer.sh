#!/bin/bash
set -euo pipefail
R="$(cd "$(dirname "$0")/.." && pwd)"
cat > "$3" <<H
#!/bin/bash
set -euo pipefail
URL=https://github.com/$1/releases/download/$2
H
cat >> "$3" <<'B'
[[ $EUID -eq 0 ]] || { echo "Run with sudo, in VT2"; exit 1; }
compat=$(tr '\0' ' ' < /proc/device-tree/compatible 2>/dev/null || true)
[[ $compat == *google,tarkin* || ${FORCE_BOARD:-0} == 1 ]] || { echo "This script is for the ASUS CM1406 Chromebook (tarkin)."; exit 1; }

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
info "Unpacking the Raye installer..."
rm -rf "$KIT"; mkdir -p "$KIT"
sed '1,/^__KIT__$/d' "$SELF" | base64 -d | tar -xz -C "$KIT" \
  || die "Corrupt installer (cannot read the kit)."
if (( DRY )); then
  exec bash "$KIT/install.sh" --image "$W/$IMG" "$@"
fi

if [[ ! -s "$IMG" ]]; then
  avail_kb=$(df -Pk "$W" | awk 'NR==2 {print $4}')
  (( avail_kb > 3 * 1048576 )) || die "At least 3 GB free required in $W (currently $((avail_kb / 1024)) MB)."
fi

info "Downloading the release checksums..."
"${CURL[@]}" --silent --retry 1 --max-time 45 -o SHA256SUMS.tmp "$URL/SHA256SUMS" \
  || die "Release not found or no network. Check Wi-Fi in ChromeOS and run again."
mv -f SHA256SUMS.tmp SHA256SUMS

if grep " $IMG\$" SHA256SUMS | sha256sum -c --status 2>/dev/null; then
  info "Image already downloaded and verified: $IMG"
else
  mapfile -t parts < <(awk '/\.part-/{print $2}' SHA256SUMS)
  (( ${#parts[@]} > 0 )) || die "SHA256SUMS lists no $IMG.part-* file."
  : > "$IMG"
  for p in "${parts[@]}"; do
    info "Downloading $p (resumes if interrupted)..."
    ok=0
    for _ in 1 2; do
      "${CURL[@]}" -C - -o "$p" "$URL/$p" \
        || die "Download interrupted: $p. Run the command again to resume."
      if grep " $p\$" SHA256SUMS | sha256sum -c --status; then ok=1; break; fi
      rm -f "$p"
      echo "[!] Wrong SHA256 for $p, retrying..."
    done
    (( ok )) || die "Wrong SHA256 for $p after two attempts."
    cat "$p" >> "$IMG"
    rm -f "$p"
  done
  if ! grep " $IMG\$" SHA256SUMS | sha256sum -c -; then
    rm -f "$IMG"
    die "Image $IMG is corrupt (wrong SHA256): deleted, run again."
  fi
  info "Image verified: $IMG"
fi

exec bash "$KIT/install.sh" --image "$W/$IMG" "$@"
__KIT__
B
sed -i 's|^set -euo pipefail$|set -euo pipefail\nSELF=$(readlink -f "$0")|' "$3"
tar -C "$R" -cz install install.sh scripts rootfs VERSION | base64 >> "$3"
