#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(cat "$REPO_ROOT/VERSION" 2>/dev/null || echo unknown)"
. "$REPO_ROOT/scripts/lib-chromeos.sh"

DEV=""
DEBS_SRC="${RAYE_DEBS:-}"
ROOTFS_SRC="${RAYE_ROOTFS:-}"
WIFI_SSID="${WIFI_SSID:-}"
KEYMAP="fr"
LOCALE="fr_FR.UTF-8"
TZONE="Europe/Paris"
USERNAME="raye"
SESSION="plasma"
AUTOLOGIN=1
DRY_RUN=0
PREBUILT=0
UBUNTU_REL="${UBUNTU_REL:-26.04}"
UBUNTU_MIRROR="${UBUNTU_MIRROR:-http://ports.ubuntu.com/ubuntu-ports}"
SUITE="${UBUNTU_SUITE:-resolute}"
MNT="/usr/local/raye_ubuntu_root"
STATE_DIR="${RAYE_STATE_DIR:-/var/tmp/raye-ubuntu}"
DL_DIR="$STATE_DIR/download"
DEBS_DIR="$STATE_DIR/debs"
LOG="/var/tmp/raye-ubuntu-install.log"
KERNEL_TMP_DIR=""
USER_PASS=""
WIFI_PASS=""
CMDLINE='console= loglevel=7 init=/sbin/init root=PARTUUID=%U/PARTNROFF=1 rootwait rw noinitrd net.ifnames=0 lsm=capability,landlock,yama,bpf cpuidle.governor=teo irqchip.gicv3_pseudo_nmi=1'
UBUNTU_CD_FPRS=(843938DF228D22F7B3742BC0D94AA3F0EFE21092 C5986B4F1257FFA86632CBA746181433FBB75451)

die()  { echo "[-] $*" >&2; exit 1; }
warn() { echo "[!] $*" >&2; }
info() { echo "== $*"; }

SAVED_SYSCTL=()
save_sysctl() {
  local f
  for f in kernel/panic kernel/panic_on_oops kernel/panic_on_warn kernel/softlockup_panic \
           kernel/hung_task_panic kernel/watchdog vm/dirty_bytes vm/dirty_background_bytes \
           vm/dirty_ratio vm/dirty_background_ratio vm/swappiness vm/overcommit_memory; do
    [[ -r /proc/sys/$f ]] && SAVED_SYSCTL+=("$f=$(cat /proc/sys/$f)")
  done
}
restore_sysctl() {
  local kv f v
  for kv in "${SAVED_SYSCTL[@]:-}"; do
    [[ -n "$kv" ]] || continue
    f="${kv%%=*}"; v="${kv#*=}"
    [[ "$(cat /proc/sys/$f 2>/dev/null)" == "$v" ]] || { echo "$v" > /proc/sys/$f 2>/dev/null || true; }
  done
}
throttle_writeback() {
  echo 0 > /proc/sys/vm/dirty_bytes 2>/dev/null || true
  echo 8388608  > /proc/sys/vm/dirty_background_bytes 2>/dev/null || true
  echo 33554432 > /proc/sys/vm/dirty_bytes 2>/dev/null || true
}

in_chroot() {
  unshare --mount --pid --fork --propagation private bash -c '
    set -e
    M="$1"; shift
    mount -t proc proc "$M/proc"
    for x in sys sysrq-trigger; do
      mount --bind "$M/proc/$x" "$M/proc/$x"
      mount -o remount,bind,ro "$M/proc/$x"
    done
    mount --rbind /sys "$M/sys";  mount -o remount,bind,ro "$M/sys" 2>/dev/null || true
    mount --rbind /dev "$M/dev"
    mount -t tmpfs tmpfs "$M/tmp"
    exec chroot "$M" /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root TERM=dumb LANG=C "$@"
  ' _ "$MNT" "$@"
}

cleanup() {
  local rc=$?
  restore_sysctl
  for d in tmp dev sys proc; do
    mountpoint -q "$MNT/$d" 2>/dev/null && umount "$MNT/$d" 2>/dev/null || true
  done
  mountpoint -q "$MNT" 2>/dev/null && { umount "$MNT" || true; }
  rmdir "$MNT" 2>/dev/null || true
  [[ -z "$KERNEL_TMP_DIR" ]] || rm -rf "$KERNEL_TMP_DIR"
  USER_PASS=""; WIFI_PASS=""
  if (( rc != 0 )); then
    echo >&2
    echo "[-] L'installation s'est arretee (code $rc). Journal : $LOG" >&2
    echo "    Corriger le probleme affiche plus haut puis relancer : sudo bash install.sh" >&2
    echo "    (le telechargement d'Ubuntu et les paquets .deb deja prepares sont gardes dans $STATE_DIR)" >&2
  fi
}
trap cleanup EXIT
trap 'echo "[-] Erreur ligne $LINENO (code $?): $BASH_COMMAND" >&2' ERR

usage() {
cat <<'USAGE'
Usage : sudo bash install.sh [options] [/dev/sdX]

Fait la cle Raye Linux (Ubuntu 26.04 ARM64 + bureau Plasma Raye) pour l'ASUS CM1406.
La cle est effacee. ChromeOS reste sur le stockage interne.

  --debs <zip|dossier>   paquets .deb arm64 de Raye (l'artefact raye-arm64-debs de GitHub).
                         Cherche tout seul raye-arm64-debs*.zip dans le dossier courant,
                         /var/tmp, ~/MyFiles/Downloads et /home/chronos/user/MyFiles/Downloads.
  --rootfs <fichier|url> image ubuntu-base arm64 (.tar.gz). Par defaut : telechargee et verifiee.
  --session plasma|hyprland   session lancee toute seule apres l'installation (defaut : plasma)
  --no-autologin         afficher l'ecran de connexion Raye (menu Session) au lieu de se connecter
  --user NOM             utilisateur (defaut : raye)
  --lang fr|en           langue et clavier du systeme installe (defaut : fr)
  --keymap xx            clavier (defaut : fr)
  --locale xx_XX.UTF-8   langue (defaut : fr_FR.UTF-8)
  --timezone Zone/Ville  fuseau horaire (defaut : Europe/Paris)
  --wifi-ssid NOM        reseau Wi-Fi (le mot de passe est demande)
  --dry-run              verifie et affiche le plan, n'ecrit rien
Environnement :
  CONFIRM_ERASE=/dev/sdX     confirme l'effacement sans question
  RAYE_PASSWORD_FILE=F       mot de passe de l'utilisateur = 1re ligne de ce fichier (root seulement)
  RAYE_WIFI_PASS_FILE=F      mot de passe Wi-Fi = 1re ligne de ce fichier
  ALLOW_NO_WIFI=1            installer sans Wi-Fi (le bureau ne pourra pas s'installer au 1er demarrage)
  UBUNTU_SKIP_GPG=1          ne pas verifier la signature GPG de l'image Ubuntu (a eviter)
  FORCE_BOARD=1              ne pas exiger une carte google,tarkin
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debs)         DEBS_SRC="${2:?valeur manquante pour $1}"; shift 2 ;;
    --image)        ROOTFS_SRC="${2:?valeur manquante pour $1}"; PREBUILT=1; shift 2 ;;
    --rootfs)       ROOTFS_SRC="${2:?valeur manquante pour $1}"; shift 2 ;;
    --session)      SESSION="${2:?valeur manquante pour $1}"; shift 2 ;;
    --no-autologin) AUTOLOGIN=0; shift ;;
    --user)         USERNAME="${2:?valeur manquante pour $1}"; shift 2 ;;
    --keymap|-k)    KEYMAP="${2:?valeur manquante pour $1}"; shift 2 ;;
    --lang)         case "${2:?valeur manquante pour $1}" in
                      fr) LOCALE=fr_FR.UTF-8; KEYMAP=fr ;;
                      en) LOCALE=en_US.UTF-8; KEYMAP=us ;;
                      *) die "--lang : fr ou en." ;;
                    esac; shift 2 ;;
    --locale)       LOCALE="${2:?valeur manquante pour $1}"; shift 2 ;;
    --timezone)     TZONE="${2:?valeur manquante pour $1}"; shift 2 ;;
    --wifi-ssid|-s) WIFI_SSID="${2:?valeur manquante pour $1}"; shift 2 ;;
    --wifi-pass|-w) die "Ne pas passer le mot de passe Wi-Fi en argument : il est demande pendant l'installation." ;;
    --dry-run)      DRY_RUN=1; shift ;;
    -h|--help)      usage; exit 0 ;;
    -*)             die "Option inconnue : $1" ;;
    *)              [[ -z "$DEV" ]] || die "Argument inconnu : $1"; DEV="$1"; shift ;;
  esac
done

case "$SESSION" in plasma|hyprland) ;; *) die "--session doit etre plasma ou hyprland." ;; esac
[[ "$USERNAME" =~ ^[a-z][a-z0-9_-]{1,30}$ ]] || die "--user : nom invalide (minuscules, chiffres, - et _)."
[[ "$USERNAME" != root ]] || die "--user ne peut pas etre root."
[[ "$KEYMAP" =~ ^[a-z0-9_+-]{2,20}$ ]] || die "--keymap : nom xkb attendu (fr, us, de...)."
[[ "$LOCALE" =~ ^[A-Za-z_]+\.UTF-8$ ]] || die "--locale : format attendu fr_FR.UTF-8."
[[ "$TZONE" =~ ^[A-Za-z_+/-]+$ ]] || die "--timezone : format attendu Europe/Paris."
[[ "$EUID" -eq 0 ]] || die "Lancer ce script en root : sudo bash install.sh"

exec > >(tee -a "$LOG") 2>&1
echo "=== Raye Linux (Ubuntu ARM64) sur CM1406 v$VERSION  -  $(date -u +%FT%TZ) ==="
(( DRY_RUN )) && echo "=== DRY RUN : rien n'est ecrit sur la cle ni dans ChromeOS ==="

command -v rootdev >/dev/null 2>&1 || die "rootdev introuvable : a lancer sur le Chromebook, dans ChromeOS en Developer Mode."
if [[ "${FORCE_BOARD:-0}" != 1 ]]; then
  compat="$(tr '\0' ' ' 2>/dev/null < /proc/device-tree/compatible || true)"
  [[ "$compat" == *google,tarkin* ]] || die "Ce n'est pas une carte google,tarkin (compatible : ${compat:-illisible}). FORCE_BOARD=1 pour forcer."
fi

if [[ -z "$DEV" ]]; then
  mapfile -t usb < <(tarkin_usb_disks)
  (( ${#usb[@]} >= 1 )) || die "Aucune cle USB detectee. Brancher la cle puis relancer."
  if (( ${#usb[@]} == 1 )); then DEV="${usb[0]}"
  else
    echo "Plusieurs disques USB :"; for d in "${usb[@]}"; do echo "   $d  $(( $(blockdev --getsz "$d") / 2097152 )) Go"; done
    die "Preciser lequel : sudo bash install.sh /dev/sdX"
  fi
fi
name="$(basename "$DEV")"
[[ -b "$DEV" ]] || die "$DEV n'est pas un peripherique bloc."
[[ "$DEV" =~ mmcblk ]] && die "$DEV ressemble a l'eMMC interne : seules les cles USB sont acceptees."
[[ -d "/sys/block/$name" ]] || die "$DEV n'est pas un disque entier (donner /dev/sda, pas /dev/sda1)."
safe_why="$(tarkin_is_safe_usb_disk "$DEV" 2>&1)" || die "Refus de $DEV : $safe_why"

for c in cgpt futility blockdev mkfs.ext4 bsdtar blkid dd findmnt mountpoint chroot crossystem curl unshare awk od sha256sum locale; do
  command -v "$c" >/dev/null 2>&1 || die "Commande necessaire absente : $c"
done
KB=/usr/share/vboot/devkeys/kernel.keyblock
SK=/usr/share/vboot/devkeys/kernel_data_key.vbprivk
[[ -f "$KB" && -f "$SK" ]] || die "Cles de signature developpeur ChromeOS absentes ($KB, $SK)."

running_disk="$(rootdev -s -d)"; running_root="$(rootdev -s)"; root_num="${running_root##*[!0-9]}"
[[ "$root_num" == 3 || "$root_num" == 5 ]] || die "Partition racine ChromeOS inattendue : $running_root (p3 ou p5 attendues)."
part_kern="$(tarkin_part "$running_disk" $((root_num - 1)))"
[[ -b "$part_kern" ]] || die "Partition noyau ChromeOS active introuvable : $part_kern"
KVER="$(uname -r)"
[[ -d "/lib/modules/$KVER" ]] || die "Modules du noyau ChromeOS absents : /lib/modules/$KVER."
[[ -d /lib/firmware ]]        || die "/lib/firmware absent."
part1="$(tarkin_part "$DEV" 1)"; part2="$(tarkin_part "$DEV" 2)"
total_sectors="$(blockdev --getsz "$DEV")"
(( total_sectors > 139264 + 10 * 2097152 )) || die "Cle trop petite : 10 Go minimum, 16 Go conseilles (Plasma + Raye pesent plusieurs Go)."

UTF8_LOCALE=""
pick_utf8_locale() {
  local l cm
  for l in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8; do
    cm="$(LC_ALL="$l" locale charmap 2>/dev/null || true)"
    if [[ "$cm" == "UTF-8" ]]; then UTF8_LOCALE="$l"; return 0; fi
  done
  while IFS= read -r l; do
    [[ -n "$l" ]] || continue
    cm="$(LC_ALL="$l" locale charmap 2>/dev/null || true)"
    if [[ "$cm" == "UTF-8" ]]; then UTF8_LOCALE="$l"; return 0; fi
  done < <(locale -a 2>/dev/null || true)
  return 1
}
bsdtar_utf8() {
  if [[ -n "$UTF8_LOCALE" ]]; then
    LC_ALL="$UTF8_LOCALE" bsdtar "$@"
  else
    bsdtar "$@"
  fi
}

pick_utf8_locale || true

find_debs() {
  local c f best="" bs=0 sz
  if [[ -n "$DEBS_SRC" ]]; then
    [[ -e "$DEBS_SRC" ]] || die "--debs : introuvable : $DEBS_SRC"
    return 0
  fi
  for c in "$PWD" "$REPO_ROOT" /var/tmp /home/chronos/user/MyFiles/Downloads /home/chronos/user/Downloads "$HOME/MyFiles/Downloads"; do
    for f in "$c"/raye-arm64-debs*.zip; do
      [[ -f "$f" ]] || continue
      sz="$(stat -c %s "$f")"
      if (( sz > bs )); then best="$f"; bs="$sz"; fi
    done
  done
  if [[ -z "$best" ]]; then
    for c in "$PWD" "$REPO_ROOT"; do [[ -d "$c/debs" ]] && { best="$c/debs"; break; }; done
  fi
  [[ -n "$best" ]] || die "Paquets Raye introuvables. Telecharger l'artefact raye-arm64-debs (GitHub > Actions) dans Telechargements, ou donner --debs <zip|dossier>."
  DEBS_SRC="$best"
}
prepare_debs() {
  info "Paquets Raye : $DEBS_SRC"
  if [[ -d "$DEBS_SRC" ]]; then
    DEBS_DIR="$DEBS_SRC"
  else
    rm -rf "$DEBS_DIR"; mkdir -p "$DEBS_DIR"
    bsdtar_utf8 -xf "$DEBS_SRC" -C "$DEBS_DIR"
    if ! ls "$DEBS_DIR"/*.deb >/dev/null 2>&1; then
      local sub; sub="$(dirname "$(find "$DEBS_DIR" -name '*.deb' | head -n 1)")"
      [[ -n "$sub" && "$sub" != "." ]] && DEBS_DIR="$sub"
    fi
  fi
  local n; n="$(find "$DEBS_DIR" -maxdepth 1 -name '*.deb' | wc -l)"
  (( n >= 20 )) || die "Seulement $n paquets .deb dans $DEBS_SRC : il en faut une cinquantaine (artefact raye-arm64-debs complet)."
  local need
  for need in plasma-workspace plasma-desktop raye-shell raye-theme raye-style sddm-theme-raye; do
    ls "$DEBS_DIR/${need}_"*.deb >/dev/null 2>&1 || die "Paquet manquant dans $DEBS_SRC : $need"
  done
  ls "$DEBS_DIR"/raye-hyprland_*.deb >/dev/null 2>&1 || warn "raye-hyprland absent : la session Raye (Hyprland) ne sera pas proposee."
  echo "   $n paquets .deb, $(du -sm "$DEBS_DIR" | awk '{print $1}') Mo"
}

ARCHIVE=""
verify_sums_gpg() {
  local sums="$1" sig="$2" gh fpr ks status ok=0
  if [[ "${UBUNTU_SKIP_GPG:-0}" == 1 ]]; then warn "UBUNTU_SKIP_GPG=1 : signature de l'image Ubuntu NON verifiee."; return 0; fi
  command -v gpg >/dev/null 2>&1 || die "gpg absent : impossible de verifier la signature d'Ubuntu. (UBUNTU_SKIP_GPG=1 pour passer outre, a vos risques)"
  gh="$(mktemp -d "$STATE_DIR/gpg.XXXXXX")"
  for fpr in "${UBUNTU_CD_FPRS[@]}"; do
    for ks in hkps://keyserver.ubuntu.com hkps://keys.openpgp.org; do
      gpg --homedir "$gh" --batch --keyserver "$ks" --recv-keys "$fpr" >/dev/null 2>&1 && break
    done
  done
  status="$(gpg --homedir "$gh" --batch --status-fd 1 --verify "$sig" "$sums" 2>/dev/null || true)"
  rm -rf "$gh"
  for fpr in "${UBUNTU_CD_FPRS[@]}"; do
    grep -q "^\[GNUPG:\] VALIDSIG .*$fpr" <<<"$status" && ok=1
  done
  (( ok )) || die "Signature GPG de SHA256SUMS non verifiee (cle Ubuntu CD Image introuvable ou signature invalide). UBUNTU_SKIP_GPG=1 pour passer outre."
  echo "   signature GPG d'Ubuntu verifiee."
}
get_rootfs() {
  local base="https://cdimage.ubuntu.com/ubuntu-base/releases/$UBUNTU_REL/release" fname want got
  mkdir -p "$DL_DIR"
  if [[ -n "$ROOTFS_SRC" && "$ROOTFS_SRC" != http* ]]; then
    [[ -f "$ROOTFS_SRC" ]] || die "--rootfs : fichier introuvable : $ROOTFS_SRC"
    ARCHIVE="$ROOTFS_SRC"; return 0
  fi
  if [[ -n "$ROOTFS_SRC" ]]; then
    ARCHIVE="$DL_DIR/$(basename "$ROOTFS_SRC")"
    curl "${CURL_OPTS[@]}" -C - "$ROOTFS_SRC" -o "$ARCHIVE" || die "Telechargement impossible : $ROOTFS_SRC"
    warn "Image donnee par --rootfs : aucune verification de signature."
    return 0
  fi
  info "Image Ubuntu $UBUNTU_REL arm64 ($base)"
  curl "${CURL_OPTS[@]}" "$base/SHA256SUMS" -o "$DL_DIR/SHA256SUMS" || die "Impossible de lire $base/SHA256SUMS (reseau ?)."
  curl "${CURL_OPTS[@]}" "$base/SHA256SUMS.gpg" -o "$DL_DIR/SHA256SUMS.gpg" || die "Impossible de lire SHA256SUMS.gpg."
  verify_sums_gpg "$DL_DIR/SHA256SUMS" "$DL_DIR/SHA256SUMS.gpg"
  fname="$(grep -oE 'ubuntu-base-[0-9.]+-base-arm64\.tar\.gz' "$DL_DIR/SHA256SUMS" | sort -uV | tail -n 1)"
  [[ -n "$fname" ]] || die "Pas d'image ubuntu-base arm64 dans $base/SHA256SUMS."
  want="$(awk -v f="$fname" '{n=$2; sub(/^\*/,"",n)} n==f {print $1}' "$DL_DIR/SHA256SUMS" | head -n 1)"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || die "Somme SHA256 introuvable pour $fname."
  ARCHIVE="$DL_DIR/$fname"
  if [[ -s "$ARCHIVE" ]] && [[ "$(sha256sum "$ARCHIVE" | awk '{print $1}')" == "$want" ]]; then
    echo "   $fname deja telecharge et correct."; return 0
  fi
  curl "${CURL_OPTS[@]}" -C - "$base/$fname" -o "$ARCHIVE" || die "Telechargement impossible : $base/$fname"
  got="$(sha256sum "$ARCHIVE" | awk '{print $1}')"
  [[ "$got" == "$want" ]] || { rm -f "$ARCHIVE"; die "Somme SHA256 incorrecte pour $fname : telechargement efface, relancer."; }
  echo "   $fname telecharge, SHA256 verifie."
}
CURL_OPTS=(--fail --location --show-error --connect-timeout 20 --retry 3 --retry-delay 3 --speed-time 45 --speed-limit 2000)

password_problem() {
  local p="$1" lower; lower="$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')"
  (( ${#p} >= 8 )) || { echo "8 caracteres minimum."; return 0; }
  case "$lower" in "$USERNAME"*|root*|password*|motdepasse*|12345678*|azerty*|qwerty*) echo "mot de passe trop previsible."; return 0 ;; esac
  return 1
}
read_secret() { local v; IFS= read -r -s -p "$1" v </dev/tty || true; echo >&2; printf '%s' "$v"; }
get_credentials() {
  local p1 p2 why
  if [[ -n "${RAYE_PASSWORD_FILE:-}" ]]; then
    [[ -f "$RAYE_PASSWORD_FILE" && ! -L "$RAYE_PASSWORD_FILE" && "$(stat -c %u "$RAYE_PASSWORD_FILE")" == 0 ]] || die "RAYE_PASSWORD_FILE doit etre un fichier normal appartenant a root."
    USER_PASS="$(head -n 1 "$RAYE_PASSWORD_FILE")"
    why="$(password_problem "$USER_PASS")" && die "Mot de passe du fichier refuse : $why"
  else
    [[ -t 0 ]] || die "Mot de passe requis : terminal interactif ou RAYE_PASSWORD_FILE."
    echo "== Choisir le mot de passe de l'utilisateur '$USERNAME' (sert aussi pour sudo ; le compte root est verrouille)."
    while :; do
      p1="$(read_secret "Mot de passe : ")"
      if why="$(password_problem "$p1")"; then echo "   $why"; continue; fi
      p2="$(read_secret "Encore une fois : ")"
      [[ "$p1" == "$p2" ]] || { echo "   Les deux ne correspondent pas."; continue; }
      USER_PASS="$p1"; break
    done
  fi
  if [[ "${ALLOW_NO_WIFI:-0}" == 1 && -z "$WIFI_SSID" ]]; then return 0; fi
  if [[ -z "$WIFI_SSID" ]]; then
    [[ -t 0 ]] || die "Wi-Fi requis : --wifi-ssid (et RAYE_WIFI_PASS_FILE), ou ALLOW_NO_WIFI=1."
    read -r -p "Nom du reseau Wi-Fi (WPA2, un partage de connexion de telephone convient) : " WIFI_SSID </dev/tty
    [[ -n "$WIFI_SSID" ]] || die "Nom de reseau vide."
  fi
  if [[ -n "${RAYE_WIFI_PASS_FILE:-}" ]]; then
    [[ -f "$RAYE_WIFI_PASS_FILE" && ! -L "$RAYE_WIFI_PASS_FILE" ]] || die "RAYE_WIFI_PASS_FILE invalide."
    WIFI_PASS="$(head -n 1 "$RAYE_WIFI_PASS_FILE")"
  else
    [[ -t 0 ]] || die "Mot de passe Wi-Fi requis : RAYE_WIFI_PASS_FILE."
    WIFI_PASS="$(read_secret "Mot de passe du Wi-Fi '$WIFI_SSID' : ")"
  fi
  (( ${#WIFI_PASS} >= 8 && ${#WIFI_PASS} <= 63 )) || die "Un mot de passe WPA2 fait 8 a 63 caracteres."
}

(( PREBUILT )) || find_debs
echo "Cle cible        : $DEV  ($(( total_sectors / 2097152 )) Go)  $(cat "/sys/block/$name/device/model" 2>/dev/null | tr -s ' ')"
echo "Noyau ChromeOS   : $part_kern ($KVER)"
echo "Session          : $SESSION$( (( AUTOLOGIN )) && echo ' (connexion automatique)' || echo ' (ecran de connexion)')   utilisateur : $USERNAME   clavier : $KEYMAP"
if (( DRY_RUN )); then
  if (( PREBUILT )); then
    cat <<EOF

Plan (rien n'est ecrit sur la cle) :
  1. utiliser l'image Raye prete $ROOTFS_SRC (SHA256 verifie par l'installateur)
  2. re-signer le noyau ChromeOS actuel avec les cles developpeur
  3. partitionner $DEV (p1 noyau, p2 systeme ext4) - EFFACE la cle
  4. extraire l'image Raye, copier les modules et le firmware du noyau ChromeOS
  5. creer l'utilisateur $USERNAME, regler le Wi-Fi et le premier demarrage
  6. au redemarrage : bureau Plasma Raye directement (pas d'installation de 20 a 60 min)
EOF
  else
    cat <<EOF

Plan (rien n'est ecrit sur la cle) :
  1. telecharger et verifier l'image Ubuntu $UBUNTU_REL arm64 (SHA256 + signature GPG)
  2. re-signer le noyau ChromeOS actuel avec les cles developpeur
  3. partitionner $DEV (p1 noyau, p2 systeme ext4) - EFFACE la cle
  4. extraire Ubuntu, copier les modules et le firmware du noyau ChromeOS
  5. installer dans un chroot : systemd, NetworkManager, sudo, cage + foot (terminal a l'ecran)
  6. creer l'utilisateur $USERNAME, regler le Wi-Fi, poser les paquets Raye comme depot local
  7. au premier demarrage (Wi-Fi, 20 a 60 min) : Plasma Raye + session Raye Hyprland + SDDM, puis redemarrage
EOF
  fi
  (( PREBUILT )) || prepare_debs
  exit 0
fi
(( PREBUILT )) || prepare_debs
get_credentials
if [[ "${CONFIRM_ERASE:-}" != "$DEV" ]]; then
  [[ -t 0 ]] || die "Pas de terminal : definir CONFIRM_ERASE=$DEV pour confirmer l'effacement."
  echo
  echo "!!! TOUT le contenu de $DEV sera efface. Les partitions actuelles :"
  cgpt show "$DEV" 2>/dev/null | sed 's/^/      /' || true
  read -r -p "Retaper le chemin du disque ($DEV) pour confirmer : " ans </dev/tty
  [[ "$ans" == "$DEV" ]] || die "Confirmation differente : rien n'a ete efface."
fi

get_rootfs
save_sysctl
throttle_writeback

info "Re-signature du noyau ChromeOS avec les cles developpeur..."
KERNEL_TMP_DIR="$(mktemp -d /var/tmp/raye-kernel.XXXXXX)"
dd if="$part_kern" of="$KERNEL_TMP_DIR/stock.bin" bs=1M status=none
printf '%s\n' "$CMDLINE" > "$KERNEL_TMP_DIR/cmdline"
futility vbutil_kernel --repack "$KERNEL_TMP_DIR/kernel.bin" --oldblob "$KERNEL_TMP_DIR/stock.bin" \
  --keyblock "$KB" --signprivate "$SK" --config "$KERNEL_TMP_DIR/cmdline" --flags 0
futility vbutil_kernel --verify "$KERNEL_TMP_DIR/kernel.bin"
(( $(stat -c %s "$KERNEL_TMP_DIR/kernel.bin") <= 64 * 1024 * 1024 )) || die "Noyau signe trop gros pour la partition de 64 Mo."

info "Activation du demarrage USB en mode developpeur..."
tarkin_enable_usb_boot || die "crossystem n'a pas active le demarrage USB (voir la ligne au-dessus)."
echo "   $(tarkin_usb_boot_state) dev_boot_signed_only=$(crossystem dev_boot_signed_only)"

settle() { command -v udevadm >/dev/null 2>&1 && udevadm settle 2>/dev/null || true; sleep 1; }
unmount_all() {
  local p _
  for p in "$DEV"?*; do
    [[ -b "$p" ]] || continue
    for _ in 1 2 3; do
      findmnt -rn -S "$p" >/dev/null 2>&1 || break
      umount "$p" 2>/dev/null || { command -v udisksctl >/dev/null 2>&1 && udisksctl unmount -b "$p" >/dev/null 2>&1; } || sleep 1
    done
  done
  return 0
}
reread_table() {
  sync; blockdev --flushbufs "$DEV" 2>/dev/null || true
  if command -v partx >/dev/null 2>&1 && partx -u "$DEV" 2>/dev/null; then :
  elif command -v partprobe >/dev/null 2>&1 && partprobe "$DEV" 2>/dev/null; then :
  else blockdev --rereadpt "$DEV" 2>/dev/null || true; fi
  settle
}
wipe_old_signatures() {
  local start p
  for p in "$TARKIN_SYS/block/$name/$name"*; do
    start="$(cat "$p/start" 2>/dev/null || true)"
    [[ "$start" =~ ^[0-9]+$ ]] || continue
    dd if=/dev/zero of="$DEV" bs=512 seek="$start" count=8192 conv=notrunc,fsync status=none 2>/dev/null || true
  done
  dd if=/dev/zero of="$DEV" bs=512 seek=139264 count=8192 conv=notrunc,fsync status=none
}
info "Demontage des partitions de $DEV..."
unmount_all; settle
info "Partitionnement de $DEV (GPT ChromeOS : p1 noyau, p2 systeme)..."
wipe_old_signatures
cgpt create "$DEV"
cgpt boot -p "$DEV"
cgpt add -i 1 -t kernel -b 8192 -s 131072 -l KERN-A -S 1 -T 1 -P 15 "$DEV"
cgpt add -i 2 -t data -b 139264 -s $((total_sectors - 139264 - 2048)) -l RAYE "$DEV"
expected2=$((total_sectors - 139264 - 2048)); size2=0
for _ in 1 2 3 4 5; do
  reread_table
  size2="$(blockdev --getsz "$part2" 2>/dev/null || echo 0)"
  (( size2 >= expected2 - 4096 )) && break
  unmount_all; sleep 2
done
cgpt show "$DEV"
[[ -b "$part1" && -b "$part2" ]] || die "Les noeuds $part1 / $part2 n'apparaissent pas. Debrancher et rebrancher la cle (sans ouvrir Fichiers), puis relancer."
(( size2 >= expected2 - 4096 )) || die "Le noyau voit encore l'ANCIENNE table de partitions. Debrancher, rebrancher la cle sans ouvrir Fichiers, relancer."

info "Formatage de $part2 en ext4 (etiquette RAYE)..."
mkfs.ext4 -F -L RAYE "$part2" || die "mkfs.ext4 refuse $part2 : debrancher/rebrancher la cle et relancer."
mkdir -p "$MNT"; mount "$part2" "$MNT"
avail_kb="$(df -Pk "$MNT" | awk 'NR==2 {print $4}')"
(( avail_kb >= 8 * 1048576 )) || die "Seulement $((avail_kb / 1024)) Mo libres sur la cle formatee (8 Go necessaires)."

info "Extraction d'Ubuntu..."
if [[ -n "$UTF8_LOCALE" ]]; then
  info "Locale UTF-8 utilisee pour l'extraction : $UTF8_LOCALE"
else
  warn "Aucune locale UTF-8 disponible : l'extraction peut echouer sur les noms de fichiers non ASCII."
fi
bsdtar_utf8 -xpf "$ARCHIVE" -C "$MNT"
sync
[[ -x "$MNT/usr/bin/apt-get" && -x "$MNT/usr/bin/dpkg" ]] || die "L'image extraite n'est pas un Ubuntu complet (apt/dpkg absents)."

ROOT_PARTUUID="$(blkid -s PARTUUID -o value "$part2")"
[[ -n "$ROOT_PARTUUID" ]] || die "PARTUUID de $part2 illisible."
printf 'PARTUUID=%s / ext4 defaults,noatime 0 1\n' "$ROOT_PARTUUID" > "$MNT/etc/fstab"
echo "asus-cm1406" > "$MNT/etc/hostname"

info "Pose de la configuration Raye (services, terminal, bureau)..."
cp -R --no-preserve=ownership "$REPO_ROOT/rootfs/." "$MNT/"
( cd "$REPO_ROOT/rootfs" && find . -type f ) | while read -r f; do
  chown 0:0 "$MNT/$f"
  case "$f" in ./usr/local/bin/*|./usr/local/libexec/*) chmod 755 "$MNT/$f" ;; *) chmod 644 "$MNT/$f" ;; esac
done
sed -i "s/@USER@/$USERNAME/g" "$MNT/etc/systemd/system/raye-terminal.service"
sed -i "s/@KEYMAP@/$KEYMAP/g" "$MNT/etc/raye-arm64/console.env"
mkdir -p "$MNT/var/lib/raye-arm64"

info "Modules du noyau ChromeOS ($KVER) et firmware..."
mkdir -p "$MNT/usr/lib/modules" "$MNT/usr/lib/firmware/updates"
cp -a "/lib/modules/$KVER" "$MNT/usr/lib/modules/"
cp -a /lib/firmware/. "$MNT/usr/lib/firmware/updates/"
sync
FW_DIR="$MNT/usr/lib/firmware/updates/mediatek/mt7925"
mkdir -p "$FW_DIR"
FW_URL="https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/mediatek/mt7925"
for blob in WIFI_MT7925_PATCH_MCU_1_1_hdr.bin WIFI_RAM_CODE_MT7925_1_1.bin BT_RAM_CODE_MT7925_1_1_hdr.bin; do
  if [[ ! -s "$FW_DIR/$blob" ]]; then
    echo "   [!] $blob absent de ChromeOS, telechargement..."
    curl "${CURL_OPTS[@]}" --max-time 90 "$FW_URL/$blob" -o "$FW_DIR/$blob" || { rm -f "$FW_DIR/$blob"; warn "$blob indisponible : le Wi-Fi peut ne pas demarrer."; }
  fi
done

info "Configuration d'apt (Ubuntu $SUITE, $UBUNTU_MIRROR)..."
rm -f "$MNT/etc/apt/sources.list" "$MNT/etc/apt/sources.list.d/"*.sources "$MNT/etc/apt/sources.list.d/"*.list
cat > "$MNT/etc/apt/sources.list.d/ubuntu.sources" <<EOF
Types: deb
URIs: $UBUNTU_MIRROR
Suites: $SUITE $SUITE-updates $SUITE-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
[[ -f "$MNT/usr/share/keyrings/ubuntu-archive-keyring.gpg" ]] || die "ubuntu-archive-keyring.gpg absent de l'image."
mkdir -p "$MNT/etc/initramfs-tools"
echo 'update_initramfs=no' > "$MNT/etc/initramfs-tools/update-initramfs.conf"
printf '#!/bin/sh\nexit 101\n' > "$MNT/usr/sbin/policy-rc.d"; chmod 755 "$MNT/usr/sbin/policy-rc.d"
resolv_saved=0
if [[ -e "$MNT/etc/resolv.conf" || -L "$MNT/etc/resolv.conf" ]]; then mv -f "$MNT/etc/resolv.conf" "$MNT/etc/resolv.conf.orig"; resolv_saved=1; fi
cp /etc/resolv.conf "$MNT/etc/resolv.conf" || true
printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' >> "$MNT/etc/resolv.conf"

PKGS=(systemd-sysv systemd-timesyncd udev dbus dbus-user-session libpam-systemd polkitd sudo
      network-manager wpasupplicant iw rfkill kmod iproute2 iputils-ping curl ca-certificates gnupg
      locales tzdata less nano bash-completion pciutils usbutils dpkg-dev apt-utils
      systemd-resolved cage foot seatd fonts-dejavu-core xkb-data libgl1-mesa-dri libgbm1)
if (( ! PREBUILT )); then
info "Installation du systeme de base dans le chroot (reseau necessaire, plusieurs minutes)..."
sync
in_chroot DEBIAN_FRONTEND=noninteractive apt-get update
in_chroot DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef "${PKGS[@]}" \
  || die "Installation des paquets de base impossible (reseau ? depot $UBUNTU_MIRROR $SUITE ?)."
sync
[[ -x "$MNT/usr/bin/cage" && -x "$MNT/usr/bin/foot" && -x "$MNT/usr/bin/sudo" && -x "$MNT/usr/sbin/NetworkManager" ]] \
  || die "Un des paquets de base n'est pas installe (cage, foot, sudo ou NetworkManager)."
[[ -e "$MNT/usr/sbin/seatd" || -e "$MNT/usr/bin/seatd" ]] || die "seatd n'est pas installe."
fi

sed -i "s/^# *\($LOCALE UTF-8\)/\1/" "$MNT/etc/locale.gen" 2>/dev/null || true
grep -q "^$LOCALE UTF-8" "$MNT/etc/locale.gen" 2>/dev/null || echo "$LOCALE UTF-8" >> "$MNT/etc/locale.gen"
in_chroot locale-gen || warn "locale-gen a echoue : la langue restera C.UTF-8."
rm -f "$MNT/etc/machine-id"
in_chroot systemd-firstboot --force --locale="$LOCALE" --timezone="$TZONE" --hostname=asus-cm1406 --setup-machine-id \
  || warn "systemd-firstboot a echoue ; reglage manuel du fuseau et de la langue."
[[ -s "$MNT/etc/machine-id" ]] || in_chroot systemd-machine-id-setup || warn "machine-id non cree."
mkdir -p "$MNT/etc/X11/xorg.conf.d"
printf 'XKBLAYOUT="%s"\nXKBMODEL="pc105"\nXKBVARIANT=""\nXKBOPTIONS=""\n' "$KEYMAP" > "$MNT/etc/default/keyboard"
cat > "$MNT/etc/X11/xorg.conf.d/00-keyboard.conf" <<EOF
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "$KEYMAP"
EndSection
EOF

info "Utilisateur $USERNAME..."
for g in video input render audio seat sudo; do
  in_chroot getent group "$g" >/dev/null 2>&1 || in_chroot groupadd -r "$g" 2>/dev/null || true
done
in_chroot id "$USERNAME" >/dev/null 2>&1 || in_chroot useradd -m -s /bin/bash -G sudo,video,input,render,audio,seat "$USERNAME" \
  || die "Creation de l'utilisateur $USERNAME impossible."
in_chroot usermod -aG sudo,video,input,render,audio,seat "$USERNAME" || warn "Ajout de $USERNAME a certains groupes impossible."
mkdir -p "$MNT/var/lib/systemd/linger"; : > "$MNT/var/lib/systemd/linger/$USERNAME"
printf '%s:%s\n' "$USERNAME" "$USER_PASS" | in_chroot chpasswd || die "Mot de passe de $USERNAME impossible a regler."
USER_PASS=""
in_chroot visudo -c >/dev/null 2>&1 || die "sudoers invalide dans l'image."
in_chroot passwd -l root >/dev/null 2>&1 || die "Verrouillage du compte root impossible."
echo "   $USERNAME est dans le groupe sudo ; le compte root est verrouille."

if (( ! PREBUILT )); then
info "Depot local des paquets Raye..."
mkdir -p "$MNT/var/lib/raye-arm64/debs"
cp "$DEBS_DIR"/*.deb "$MNT/var/lib/raye-arm64/debs/"
in_chroot /bin/sh -c 'cd /var/lib/raye-arm64/debs && dpkg-scanpackages --multiversion . /dev/null > Packages 2>/dev/null && gzip -9kf Packages' \
  || die "Index du depot local impossible a creer."
[[ -s "$MNT/var/lib/raye-arm64/debs/Packages.gz" ]] || die "Index du depot local vide."
fi
if (( PREBUILT )); then
  [[ -f "$MNT/var/lib/raye-arm64/prebuilt" ]] || die "--image : ce fichier n'est pas une image Raye."
  printf 'deb [trusted=yes] file:/var/lib/raye-arm64/debs ./\n' > "$MNT/etc/apt/sources.list.d/raye-local.list"
fi
sync

if [[ -n "$WIFI_SSID" ]]; then
  info "Wi-Fi '$WIFI_SSID'..."
  ssid_bytes="$(printf '%s' "$WIFI_SSID" | od -An -tu1 -v | tr -s ' \n' ';' | sed 's/^;//')"
  mkdir -p "$MNT/etc/NetworkManager/system-connections"
  ( umask 077
    cat > "$MNT/etc/NetworkManager/system-connections/raye-wifi.nmconnection" <<EOF
[connection]
id=raye-wifi
uuid=$(cat /proc/sys/kernel/random/uuid)
type=wifi
autoconnect=true
interface-name=wlan0

[wifi]
mode=infrastructure
ssid=$ssid_bytes

[wifi-security]
key-mgmt=wpa-psk
psk=$WIFI_PASS

[ipv4]
method=auto

[ipv6]
method=auto
EOF
  )
  chmod 600 "$MNT/etc/NetworkManager/system-connections/raye-wifi.nmconnection"
  chown 0:0 "$MNT/etc/NetworkManager/system-connections/raye-wifi.nmconnection"
  WIFI_PASS=""
fi

cat > "$MNT/etc/raye-arm64/firstboot.conf" <<EOF
RAYE_USER=$USERNAME
RAYE_SESSION=$SESSION
RAYE_AUTOLOGIN=$AUTOLOGIN
RAYE_LANG=${LOCALE%%_*}
EOF
date -u +%FT%TZ > "$MNT/var/lib/raye-arm64/firstboot.pending"
rm -f "$MNT/var/lib/raye-arm64/firstboot.done" "$MNT/var/lib/raye-arm64/firstboot.failed"

WANTS="$MNT/etc/systemd/system/multi-user.target.wants"
mkdir -p "$WANTS"
enable_unit() {
  local unit="$1" link="${2:-$(basename "$1")}"
  if [[ -f "$MNT$unit" ]]; then ln -sfn "$unit" "$WANTS/$link"; else warn "Service absent de l'image : $unit"; fi
}
enable_unit /usr/lib/systemd/system/NetworkManager.service
enable_unit /usr/lib/systemd/system/seatd.service
enable_unit /usr/lib/systemd/system/systemd-timesyncd.service
enable_unit /etc/systemd/system/raye-touchpad.service
enable_unit /etc/systemd/system/raye-terminal.service
enable_unit /etc/systemd/system/raye-firstboot.service
mkdir -p "$MNT/etc/systemd/system/network-online.target.wants"
[[ -f "$MNT/usr/lib/systemd/system/NetworkManager-wait-online.service" ]] \
  && ln -sfn /usr/lib/systemd/system/NetworkManager-wait-online.service "$MNT/etc/systemd/system/network-online.target.wants/NetworkManager-wait-online.service"
ln -sfn /usr/lib/systemd/system/multi-user.target "$MNT/etc/systemd/system/default.target"

rm -f "$MNT/usr/sbin/policy-rc.d"
rm -f "$MNT/etc/resolv.conf"
(( resolv_saved == 0 )) || rm -f "$MNT/etc/resolv.conf.orig"
if [[ -f "$MNT/usr/lib/systemd/system/systemd-resolved.service" ]]; then
  enable_unit /usr/lib/systemd/system/systemd-resolved.service
  ln -sfn /run/systemd/resolve/stub-resolv.conf "$MNT/etc/resolv.conf"
else
  printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' > "$MNT/etc/resolv.conf"
fi
in_chroot apt-get clean || true
restore_sysctl; throttle_writeback
sync

info "Ecriture du noyau signe sur $part1..."
dd if="$KERNEL_TMP_DIR/kernel.bin" of="$part1" bs=1M conv=fsync status=progress
sync
info "Verification de ce qui a ete ecrit sur $part1..."
ksize="$(stat -c %s "$KERNEL_TMP_DIR/kernel.bin")"
dd if="$part1" of="$KERNEL_TMP_DIR/readback.bin" bs=1M count=$(( (ksize + 1048575) / 1048576 )) status=none
head -c "$ksize" "$KERNEL_TMP_DIR/readback.bin" > "$KERNEL_TMP_DIR/readback.trim"
[[ "$(md5sum < "$KERNEL_TMP_DIR/readback.trim" | awk '{print $1}')" == "$(md5sum < "$KERNEL_TMP_DIR/kernel.bin" | awk '{print $1}')" ]] \
  || die "Le noyau relu sur $part1 differe de celui ecrit. Essayer un autre port USB ou une autre cle."
futility vbutil_kernel --verify "$KERNEL_TMP_DIR/readback.trim" >/dev/null || die "Le noyau sur $part1 ne se verifie pas."
cgpt add -i 1 -S 1 -T 1 -P 15 "$DEV"
cgpt show "$DEV"
sync

cat <<EOF

==========================================================
[+] Cle ecrite : $DEV   (Raye Linux Ubuntu ARM64, installateur v$VERSION)

Demarrer dessus :
 1. Laisser la cle branchee, eteindre puis rallumer le Chromebook.
 2. A l'ecran "OS verification is OFF" : Ctrl+U (ou "Boot from external disk").
 3. Patienter 1 a 2 minutes : un terminal apparait a l'ecran (le logo peut rester un moment).
    Il affiche l'installation du bureau Raye : 20 a 60 minutes, Wi-Fi necessaire, ne pas eteindre.
    La machine redemarre toute seule, puis lance $SESSION$( (( AUTOLOGIN )) || echo ' apres choix sur l ecran de connexion').
 4. Changer de bureau : deconnexion, puis menu "Session" de l'ecran de connexion
    (Plasma / Raye Hyprland), ou  sudo raye-session plasma|hyprland|login|terminal

Utilisateur : $USERNAME   (mot de passe choisi ; sudo ; root verrouille)
Si l'ecran reste noir plus de 3 minutes apres le redemarrage final : le terminal revient tout seul.
En cas de blocage : maintenir le bouton d'alimentation, debrancher la cle, Ctrl+D pour ChromeOS.
Journal de cette installation : $LOG
==========================================================
EOF
