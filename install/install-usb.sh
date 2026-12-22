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
    echo "[-] Installation stopped (code $rc). Log: $LOG" >&2
    echo "    Fix the problem shown above, then run again: sudo bash install.sh" >&2
    echo "    (downloaded files are kept in $STATE_DIR)" >&2
  fi
}
trap cleanup EXIT
trap 'echo "[-] Error on line $LINENO (code $?): $BASH_COMMAND" >&2' ERR

usage() {
cat <<'USAGE'
Usage: sudo bash install.sh [options] [/dev/sdX]

Creates a Raye Linux USB stick (Ubuntu 26.04 ARM64 + Plasma) for the ASUS CM1406.
The stick is erased. ChromeOS stays on the internal drive.

  --image <file>          ready-made Raye image
  --debs <zip|folder>     Raye arm64 .deb packages (raye-arm64-debs artifact)
  --rootfs <file|url>     ubuntu-base arm64 image (default: downloaded and verified)
  --session plasma|hyprland
  --no-autologin          show the login screen
  --user NAME             default: raye
  --lang fr|en            language and keyboard of the installed system (default: fr)
  --keymap xx             --locale xx_XX.UTF-8   --timezone Area/City
  --wifi-ssid NAME        Wi-Fi network (the password is asked)
  --dry-run               check and print the plan, write nothing
Environment: CONFIRM_ERASE, RAYE_PASSWORD_FILE, RAYE_WIFI_PASS_FILE, ALLOW_NO_WIFI,
             UBUNTU_SKIP_GPG, FORCE_BOARD
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debs)         DEBS_SRC="${2:?missing value for $1}"; shift 2 ;;
    --image)        ROOTFS_SRC="${2:?missing value for $1}"; PREBUILT=1; shift 2 ;;
    --rootfs)       ROOTFS_SRC="${2:?missing value for $1}"; shift 2 ;;
    --session)      SESSION="${2:?missing value for $1}"; shift 2 ;;
    --no-autologin) AUTOLOGIN=0; shift ;;
    --user)         USERNAME="${2:?missing value for $1}"; shift 2 ;;
    --keymap|-k)    KEYMAP="${2:?missing value for $1}"; shift 2 ;;
    --lang)         case "${2:?missing value for $1}" in
                      fr) LOCALE=fr_FR.UTF-8; KEYMAP=fr ;;
                      en) LOCALE=en_US.UTF-8; KEYMAP=us ;;
                      *) die "--lang: fr or en." ;;
                    esac; shift 2 ;;
    --locale)       LOCALE="${2:?missing value for $1}"; shift 2 ;;
    --timezone)     TZONE="${2:?missing value for $1}"; shift 2 ;;
    --wifi-ssid|-s) WIFI_SSID="${2:?missing value for $1}"; shift 2 ;;
    --wifi-pass|-w) die "Do not pass the Wi-Fi password as an argument: you will be asked for it." ;;
    --dry-run)      DRY_RUN=1; shift ;;
    -h|--help)      usage; exit 0 ;;
    -*)             die "Unknown option: $1" ;;
    *)              [[ -z "$DEV" ]] || die "Unknown argument: $1"; DEV="$1"; shift ;;
  esac
done

case "$SESSION" in plasma|hyprland) ;; *) die "--session must be plasma or hyprland." ;; esac
[[ "$USERNAME" =~ ^[a-z][a-z0-9_-]{1,30}$ ]] || die "--user: invalid name (lowercase letters, digits, - and _)."
[[ "$USERNAME" != root ]] || die "--user cannot be root."
[[ "$KEYMAP" =~ ^[a-z0-9_+-]{2,20}$ ]] || die "--keymap: expected an xkb name (fr, us, de...)."
[[ "$LOCALE" =~ ^[A-Za-z_]+\.UTF-8$ ]] || die "--locale: expected a format like en_US.UTF-8."
[[ "$TZONE" =~ ^[A-Za-z_+/-]+$ ]] || die "--timezone: expected a format like Europe/Paris."
[[ "$EUID" -eq 0 ]] || die "Run as root: sudo bash install.sh"

exec > >(tee -a "$LOG") 2>&1
echo "=== Raye Linux (Ubuntu ARM64) on CM1406 v$VERSION  -  $(date -u +%FT%TZ) ==="
(( DRY_RUN )) && echo "=== DRY RUN: nothing is written to the stick or to ChromeOS ==="

command -v rootdev >/dev/null 2>&1 || die "rootdev not found: run this on the Chromebook, in ChromeOS developer mode."
if [[ "${FORCE_BOARD:-0}" != 1 ]]; then
  compat="$(tr '\0' ' ' 2>/dev/null < /proc/device-tree/compatible || true)"
  [[ "$compat" == *google,tarkin* ]] || die "Not a google,tarkin board (compatible: ${compat:-unreadable}). Use FORCE_BOARD=1 to override."
fi

if [[ -z "$DEV" ]]; then
  mapfile -t usb < <(tarkin_usb_disks)
  (( ${#usb[@]} >= 1 )) || die "No USB stick detected. Plug it in and run again."
  if (( ${#usb[@]} == 1 )); then DEV="${usb[0]}"
  else
    echo "Several USB disks:"; for d in "${usb[@]}"; do echo "   $d  $(( $(blockdev --getsz "$d") / 2097152 )) GB"; done
    die "Choose one: sudo bash install.sh /dev/sdX"
  fi
fi
name="$(basename "$DEV")"
[[ -b "$DEV" ]] || die "$DEV is not a block device."
[[ "$DEV" =~ mmcblk ]] && die "$DEV looks like the internal eMMC: only USB sticks are accepted."
[[ -d "/sys/block/$name" ]] || die "$DEV is not a whole disk (use /dev/sda, not /dev/sda1)."
safe_why="$(tarkin_is_safe_usb_disk "$DEV" 2>&1)" || die "Refusing $DEV: $safe_why"

for c in cgpt futility blockdev mkfs.ext4 bsdtar blkid dd findmnt mountpoint chroot crossystem curl unshare awk od sha256sum; do
  command -v "$c" >/dev/null 2>&1 || die "Required command missing: $c"
done
KB=/usr/share/vboot/devkeys/kernel.keyblock
SK=/usr/share/vboot/devkeys/kernel_data_key.vbprivk
[[ -f "$KB" && -f "$SK" ]] || die "ChromeOS developer signing keys are missing ($KB, $SK)."

running_disk="$(rootdev -s -d)"; running_root="$(rootdev -s)"; root_num="${running_root##*[!0-9]}"
[[ "$root_num" == 3 || "$root_num" == 5 ]] || die "Unexpected ChromeOS root partition: $running_root (p3 or p5 expected)."
part_kern="$(tarkin_part "$running_disk" $((root_num - 1)))"
[[ -b "$part_kern" ]] || die "Active ChromeOS kernel partition not found: $part_kern"
KVER="$(uname -r)"
[[ -d "/lib/modules/$KVER" ]] || die "ChromeOS kernel modules missing: /lib/modules/$KVER."
[[ -d /lib/firmware ]]        || die "/lib/firmware is missing."
part1="$(tarkin_part "$DEV" 1)"; part2="$(tarkin_part "$DEV" 2)"
total_sectors="$(blockdev --getsz "$DEV")"
(( total_sectors > 139264 + 10 * 2097152 )) || die "Stick too small: 10 GB minimum, 16 GB recommended."

extract_archive() {
  if tar --version 2>/dev/null | grep -q 'GNU tar'; then
    tar --numeric-owner --xattrs -xpf "$1" -C "$2"
    return
  fi
  local l err=/var/tmp/raye-extract.err bad
  for l in C.UTF-8 en_US.UTF-8 C; do
    if LC_ALL="$l" bsdtar -xpf "$1" -C "$2" 2>"$err"; then return 0; fi
    grep -q "can't be converted" "$err" || break
  done
  bad="$(grep -vE "can't be converted|Error exit delayed" "$err" || true)"
  [[ -z "$bad" ]] || { cat "$err" >&2; return 1; }
  warn "Some accented file names could not be converted; continuing."
}

find_debs() {
  local c f best="" bs=0 sz
  if [[ -n "$DEBS_SRC" ]]; then
    [[ -e "$DEBS_SRC" ]] || die "--debs: not found: $DEBS_SRC"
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
  [[ -n "$best" ]] || die "Raye packages not found. Download the raye-arm64-debs artifact (GitHub Actions) or pass --debs <zip|folder>."
  DEBS_SRC="$best"
}
prepare_debs() {
  info "Raye packages: $DEBS_SRC"
  if [[ -d "$DEBS_SRC" ]]; then
    DEBS_DIR="$DEBS_SRC"
  else
    rm -rf "$DEBS_DIR"; mkdir -p "$DEBS_DIR"
    LC_ALL=C.UTF-8 bsdtar -xf "$DEBS_SRC" -C "$DEBS_DIR"
    if ! ls "$DEBS_DIR"/*.deb >/dev/null 2>&1; then
      local sub; sub="$(dirname "$(find "$DEBS_DIR" -name '*.deb' | head -n 1)")"
      [[ -n "$sub" && "$sub" != "." ]] && DEBS_DIR="$sub"
    fi
  fi
  local n; n="$(find "$DEBS_DIR" -maxdepth 1 -name '*.deb' | wc -l)"
  (( n >= 20 )) || die "Only $n .deb packages in $DEBS_SRC: the full raye-arm64-debs artifact is required."
  local need
  for need in plasma-workspace plasma-desktop raye-shell raye-theme raye-style sddm-theme-raye; do
    ls "$DEBS_DIR/${need}_"*.deb >/dev/null 2>&1 || die "Package missing in $DEBS_SRC: $need"
  done
  ls "$DEBS_DIR"/raye-hyprland_*.deb >/dev/null 2>&1 || warn "raye-hyprland is missing: the Raye (Hyprland) session will not be offered."
  echo "   $n .deb packages, $(du -sm "$DEBS_DIR" | awk '{print $1}') MB"
}

ARCHIVE=""
verify_sums_gpg() {
  local sums="$1" sig="$2" gh fpr ks status ok=0
  if [[ "${UBUNTU_SKIP_GPG:-0}" == 1 ]]; then warn "UBUNTU_SKIP_GPG=1: the Ubuntu image signature is NOT checked."; return 0; fi
  command -v gpg >/dev/null 2>&1 || die "gpg is missing: cannot verify the Ubuntu signature. (UBUNTU_SKIP_GPG=1 skips it at your own risk)"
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
  (( ok )) || die "GPG signature of SHA256SUMS could not be verified. UBUNTU_SKIP_GPG=1 skips it."
  echo "   Ubuntu GPG signature verified."
}
get_rootfs() {
  local base="https://cdimage.ubuntu.com/ubuntu-base/releases/$UBUNTU_REL/release" fname want got
  mkdir -p "$DL_DIR"
  if [[ -n "$ROOTFS_SRC" && "$ROOTFS_SRC" != http* ]]; then
    [[ -f "$ROOTFS_SRC" ]] || die "--rootfs: file not found: $ROOTFS_SRC"
    ARCHIVE="$ROOTFS_SRC"; return 0
  fi
  if [[ -n "$ROOTFS_SRC" ]]; then
    ARCHIVE="$DL_DIR/$(basename "$ROOTFS_SRC")"
    curl "${CURL_OPTS[@]}" -C - "$ROOTFS_SRC" -o "$ARCHIVE" || die "Download failed: $ROOTFS_SRC"
    warn "Image given with --rootfs: no signature check."
    return 0
  fi
  info "Ubuntu $UBUNTU_REL arm64 image ($base)"
  curl "${CURL_OPTS[@]}" "$base/SHA256SUMS" -o "$DL_DIR/SHA256SUMS" || die "Cannot read $base/SHA256SUMS (network?)."
  curl "${CURL_OPTS[@]}" "$base/SHA256SUMS.gpg" -o "$DL_DIR/SHA256SUMS.gpg" || die "Cannot read SHA256SUMS.gpg."
  verify_sums_gpg "$DL_DIR/SHA256SUMS" "$DL_DIR/SHA256SUMS.gpg"
  fname="$(grep -oE 'ubuntu-base-[0-9.]+-base-arm64\.tar\.gz' "$DL_DIR/SHA256SUMS" | sort -uV | tail -n 1)"
  [[ -n "$fname" ]] || die "No ubuntu-base arm64 image in $base/SHA256SUMS."
  want="$(awk -v f="$fname" '{n=$2; sub(/^\*/,"",n)} n==f {print $1}' "$DL_DIR/SHA256SUMS" | head -n 1)"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || die "No SHA256 sum found for $fname."
  ARCHIVE="$DL_DIR/$fname"
  if [[ -s "$ARCHIVE" ]] && [[ "$(sha256sum "$ARCHIVE" | awk '{print $1}')" == "$want" ]]; then
    echo "   $fname already downloaded and correct."; return 0
  fi
  curl "${CURL_OPTS[@]}" -C - "$base/$fname" -o "$ARCHIVE" || die "Download failed: $base/$fname"
  got="$(sha256sum "$ARCHIVE" | awk '{print $1}')"
  [[ "$got" == "$want" ]] || { rm -f "$ARCHIVE"; die "Wrong SHA256 for $fname: download deleted, run again."; }
  echo "   $fname downloaded, SHA256 verified."
}
CURL_OPTS=(--fail --location --show-error --connect-timeout 20 --retry 3 --retry-delay 3 --speed-time 45 --speed-limit 2000)

password_problem() {
  local p="$1" lower; lower="$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')"
  (( ${#p} >= 8 )) || { echo "8 characters minimum."; return 0; }
  case "$lower" in "$USERNAME"*|root*|password*|motdepasse*|12345678*|azerty*|qwerty*) echo "password too easy to guess."; return 0 ;; esac
  return 1
}
read_secret() { local v; IFS= read -r -s -p "$1" v </dev/tty || true; echo >&2; printf '%s' "$v"; }
get_credentials() {
  local p1 p2 why
  if [[ -n "${RAYE_PASSWORD_FILE:-}" ]]; then
    [[ -f "$RAYE_PASSWORD_FILE" && ! -L "$RAYE_PASSWORD_FILE" && "$(stat -c %u "$RAYE_PASSWORD_FILE")" == 0 ]] || die "RAYE_PASSWORD_FILE must be a regular file owned by root."
    USER_PASS="$(head -n 1 "$RAYE_PASSWORD_FILE")"
    why="$(password_problem "$USER_PASS")" && die "Password from file rejected: $why"
  else
    [[ -t 0 ]] || die "Password required: interactive terminal or RAYE_PASSWORD_FILE."
    echo "== Choose the password for user '$USERNAME' (also used for sudo; root is locked)."
    while :; do
      p1="Password: "
      if why="$(password_problem "$p1")"; then echo "   $why"; continue; fi
      p2="Again: "
      [[ "$p1" == "$p2" ]] || { echo "   The two do not match."; continue; }
      USER_PASS="$p1"; break
    done
  fi
  if [[ "${ALLOW_NO_WIFI:-0}" == 1 && -z "$WIFI_SSID" ]]; then return 0; fi
  if [[ -z "$WIFI_SSID" ]]; then
    [[ -t 0 ]] || die "Wi-Fi required: --wifi-ssid (and RAYE_WIFI_PASS_FILE), or ALLOW_NO_WIFI=1."
    read -r -p "Wi-Fi network name (WPA2, a phone hotspot works): " WIFI_SSID </dev/tty
    [[ -n "$WIFI_SSID" ]] || die "Empty network name."
  fi
  if [[ -n "${RAYE_WIFI_PASS_FILE:-}" ]]; then
    [[ -f "$RAYE_WIFI_PASS_FILE" && ! -L "$RAYE_WIFI_PASS_FILE" ]] || die "Invalid RAYE_WIFI_PASS_FILE."
    WIFI_PASS="$(head -n 1 "$RAYE_WIFI_PASS_FILE")"
  else
    [[ -t 0 ]] || die "Wi-Fi password required: RAYE_WIFI_PASS_FILE."
    WIFI_PASS="Password for Wi-Fi '$WIFI_SSID': "
  fi
  (( ${#WIFI_PASS} >= 8 && ${#WIFI_PASS} <= 63 )) || die "A WPA2 password has 8 to 63 characters."
}

(( PREBUILT )) || find_debs
echo "Target stick    : $DEV  ($(( total_sectors / 2097152 )) GB)  $(cat "/sys/block/$name/device/model" 2>/dev/null | tr -s ' ')"
echo "ChromeOS kernel : $part_kern ($KVER)"
echo "Session         : $SESSION$( (( AUTOLOGIN )) && echo ' (autologin)' || echo ' (login screen)')   user: $USERNAME   keyboard: $KEYMAP"
if (( DRY_RUN )); then
  if (( PREBUILT )); then
    cat <<EOF

Plan (nothing is written):
  1. use the ready-made Raye image $ROOTFS_SRC
  2. re-sign the current ChromeOS kernel with developer keys
  3. partition $DEV (p1 kernel, p2 ext4 system) - ERASES the stick
  4. extract the image, copy the ChromeOS modules and firmware
  5. create user $USERNAME, set up Wi-Fi and first boot
EOF
  else
    cat <<EOF

Plan (nothing is written):
  1. download and verify the Ubuntu $UBUNTU_REL arm64 image
  2. re-sign the current ChromeOS kernel with developer keys
  3. partition $DEV (p1 kernel, p2 ext4 system) - ERASES the stick
  4. extract Ubuntu, copy the ChromeOS modules and firmware
  5. install the base system in a chroot
  6. create user $USERNAME, set up Wi-Fi and the local Raye repository
  7. first boot installs Plasma Raye (Wi-Fi, 20 to 60 min)
EOF
  fi
  (( PREBUILT )) || prepare_debs
  exit 0
fi
(( PREBUILT )) || prepare_debs
get_credentials
if [[ "${CONFIRM_ERASE:-}" != "$DEV" ]]; then
  [[ -t 0 ]] || die "No terminal: set CONFIRM_ERASE=$DEV to confirm erasing."
  echo
  echo "!!! EVERYTHING on $DEV will be erased. Current partitions:"
  cgpt show "$DEV" 2>/dev/null | sed 's/^/      /' || true
  read -r -p "Type the disk path ($DEV) to confirm: " ans </dev/tty
  [[ "$ans" == "$DEV" ]] || die "Confirmation does not match: nothing was erased."
fi

get_rootfs
save_sysctl
throttle_writeback

info "Re-signing the ChromeOS kernel with developer keys..."
KERNEL_TMP_DIR="$(mktemp -d /var/tmp/raye-kernel.XXXXXX)"
dd if="$part_kern" of="$KERNEL_TMP_DIR/stock.bin" bs=1M status=none
printf '%s\n' "$CMDLINE" > "$KERNEL_TMP_DIR/cmdline"
futility vbutil_kernel --repack "$KERNEL_TMP_DIR/kernel.bin" --oldblob "$KERNEL_TMP_DIR/stock.bin" \
  --keyblock "$KB" --signprivate "$SK" --config "$KERNEL_TMP_DIR/cmdline" --flags 0
futility vbutil_kernel --verify "$KERNEL_TMP_DIR/kernel.bin"
(( $(stat -c %s "$KERNEL_TMP_DIR/kernel.bin") <= 64 * 1024 * 1024 )) || die "The signed kernel is too large for the 64 MB partition."

info "Enabling USB boot in developer mode..."
tarkin_enable_usb_boot || die "crossystem did not enable USB boot (see above)."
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
info "Unmounting the partitions of $DEV..."
unmount_all; settle
info "Partitioning $DEV (ChromeOS GPT: p1 kernel, p2 system)..."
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
[[ -b "$part1" && -b "$part2" ]] || die "$part1 / $part2 did not appear. Replug the stick (without opening Files) and run again."
(( size2 >= expected2 - 4096 )) || die "The kernel still sees the OLD partition table. Replug the stick and run again."

info "Formatting $part2 as ext4 (label RAYE)..."
mkfs.ext4 -F -L RAYE "$part2" || die "mkfs.ext4 refused $part2: replug the stick and run again."
mkdir -p "$MNT"; mount "$part2" "$MNT"
avail_kb="$(df -Pk "$MNT" | awk 'NR==2 {print $4}')"
(( avail_kb >= 8 * 1048576 )) || die "Only $((avail_kb / 1024)) MB free on the formatted stick (8 GB needed)."

info "Extracting the system..."
extract_archive "$ARCHIVE" "$MNT"
sync
[[ -x "$MNT/usr/bin/apt-get" && -x "$MNT/usr/bin/dpkg" ]] || die "The extracted image is not a complete Ubuntu (apt/dpkg missing)."

ROOT_PARTUUID="$(blkid -s PARTUUID -o value "$part2")"
[[ -n "$ROOT_PARTUUID" ]] || die "Cannot read the PARTUUID of $part2."
printf 'PARTUUID=%s / ext4 defaults,noatime 0 1\n' "$ROOT_PARTUUID" > "$MNT/etc/fstab"
echo "asus-cm1406" > "$MNT/etc/hostname"

info "Copying the Raye configuration..."
cp -R --no-preserve=ownership "$REPO_ROOT/rootfs/." "$MNT/"
( cd "$REPO_ROOT/rootfs" && find . -type f ) | while read -r f; do
  chown 0:0 "$MNT/$f"
  case "$f" in ./usr/local/bin/*|./usr/local/libexec/*) chmod 755 "$MNT/$f" ;; *) chmod 644 "$MNT/$f" ;; esac
done
sed -i "s/@USER@/$USERNAME/g" "$MNT/etc/systemd/system/raye-terminal.service"
sed -i "s/@KEYMAP@/$KEYMAP/g" "$MNT/etc/raye-arm64/console.env"
mkdir -p "$MNT/var/lib/raye-arm64"

info "ChromeOS kernel modules ($KVER) and firmware..."
mkdir -p "$MNT/usr/lib/modules" "$MNT/usr/lib/firmware/updates"
cp -a "/lib/modules/$KVER" "$MNT/usr/lib/modules/"
cp -a /lib/firmware/. "$MNT/usr/lib/firmware/updates/"
sync
FW_DIR="$MNT/usr/lib/firmware/updates/mediatek/mt7925"
mkdir -p "$FW_DIR"
FW_URL="https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/mediatek/mt7925"
for blob in WIFI_MT7925_PATCH_MCU_1_1_hdr.bin WIFI_RAM_CODE_MT7925_1_1.bin BT_RAM_CODE_MT7925_1_1_hdr.bin; do
  if [[ ! -s "$FW_DIR/$blob" ]]; then
    echo "   [!] $blob missing from ChromeOS, downloading..."
    curl "${CURL_OPTS[@]}" --max-time 90 "$FW_URL/$blob" -o "$FW_DIR/$blob" || { rm -f "$FW_DIR/$blob"; warn "$blob unavailable: Wi-Fi may not start."; }
  fi
done

info "Configuring apt (Ubuntu $SUITE, $UBUNTU_MIRROR)..."
rm -f "$MNT/etc/apt/sources.list" "$MNT/etc/apt/sources.list.d/"*.sources "$MNT/etc/apt/sources.list.d/"*.list
cat > "$MNT/etc/apt/sources.list.d/ubuntu.sources" <<EOF
Types: deb
URIs: $UBUNTU_MIRROR
Suites: $SUITE $SUITE-updates $SUITE-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
[[ -f "$MNT/usr/share/keyrings/ubuntu-archive-keyring.gpg" ]] || die "ubuntu-archive-keyring.gpg is missing from the image."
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
info "Installing the base system in the chroot (needs network, several minutes)..."
sync
in_chroot DEBIAN_FRONTEND=noninteractive apt-get update
in_chroot DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef "${PKGS[@]}" \
  || die "Could not install the base packages (network? $UBUNTU_MIRROR $SUITE?)."
sync
[[ -x "$MNT/usr/bin/cage" && -x "$MNT/usr/bin/foot" && -x "$MNT/usr/bin/sudo" && -x "$MNT/usr/sbin/NetworkManager" ]] \
  || die "A base package is not installed (cage, foot, sudo or NetworkManager)."
[[ -e "$MNT/usr/sbin/seatd" || -e "$MNT/usr/bin/seatd" ]] || die "seatd is not installed."
fi

sed -i "s/^# *\($LOCALE UTF-8\)/\1/" "$MNT/etc/locale.gen" 2>/dev/null || true
grep -q "^$LOCALE UTF-8" "$MNT/etc/locale.gen" 2>/dev/null || echo "$LOCALE UTF-8" >> "$MNT/etc/locale.gen"
in_chroot locale-gen || warn "locale-gen failed: the language stays C.UTF-8."
rm -f "$MNT/etc/machine-id"
in_chroot systemd-firstboot --force --locale="$LOCALE" --timezone="$TZONE" --hostname=asus-cm1406 --setup-machine-id \
  || warn "systemd-firstboot failed; set timezone and language by hand."
[[ -s "$MNT/etc/machine-id" ]] || in_chroot systemd-machine-id-setup || warn "machine-id was not created."
mkdir -p "$MNT/etc/X11/xorg.conf.d"
printf 'XKBLAYOUT="%s"\nXKBMODEL="pc105"\nXKBVARIANT=""\nXKBOPTIONS=""\n' "$KEYMAP" > "$MNT/etc/default/keyboard"
cat > "$MNT/etc/X11/xorg.conf.d/00-keyboard.conf" <<EOF
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "$KEYMAP"
EndSection
EOF

info "User $USERNAME..."
for g in video input render audio seat sudo; do
  in_chroot getent group "$g" >/dev/null 2>&1 || in_chroot groupadd -r "$g" 2>/dev/null || true
done
in_chroot id "$USERNAME" >/dev/null 2>&1 || in_chroot useradd -m -s /bin/bash -G sudo,video,input,render,audio,seat "$USERNAME" \
  || die "Could not create user $USERNAME."
in_chroot usermod -aG sudo,video,input,render,audio,seat "$USERNAME" || warn "Could not add $USERNAME to some groups."
mkdir -p "$MNT/var/lib/systemd/linger"; : > "$MNT/var/lib/systemd/linger/$USERNAME"
printf '%s:%s\n' "$USERNAME" "$USER_PASS" | in_chroot chpasswd || die "Could not set the password of $USERNAME."
USER_PASS=""
in_chroot visudo -c >/dev/null 2>&1 || die "Invalid sudoers in the image."
in_chroot passwd -l root >/dev/null 2>&1 || die "Could not lock the root account."
echo "   $USERNAME is in the sudo group; the root account is locked."

if (( ! PREBUILT )); then
info "Local Raye package repository..."
mkdir -p "$MNT/var/lib/raye-arm64/debs"
cp "$DEBS_DIR"/*.deb "$MNT/var/lib/raye-arm64/debs/"
in_chroot /bin/sh -c 'cd /var/lib/raye-arm64/debs && dpkg-scanpackages --multiversion . /dev/null > Packages 2>/dev/null && gzip -9kf Packages' \
  || die "Could not create the local repository index."
[[ -s "$MNT/var/lib/raye-arm64/debs/Packages.gz" ]] || die "The local repository index is empty."
fi
if (( PREBUILT )); then
  [[ -f "$MNT/var/lib/raye-arm64/prebuilt" ]] || die "--image: this file is not a Raye image."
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
  if [[ -f "$MNT$unit" ]]; then ln -sfn "$unit" "$WANTS/$link"; else warn "Service missing from the image: $unit"; fi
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

info "Writing the signed kernel to $part1..."
dd if="$KERNEL_TMP_DIR/kernel.bin" of="$part1" bs=1M conv=fsync status=progress
sync
info "Checking what was written to $part1..."
ksize="$(stat -c %s "$KERNEL_TMP_DIR/kernel.bin")"
dd if="$part1" of="$KERNEL_TMP_DIR/readback.bin" bs=1M count=$(( (ksize + 1048575) / 1048576 )) status=none
head -c "$ksize" "$KERNEL_TMP_DIR/readback.bin" > "$KERNEL_TMP_DIR/readback.trim"
[[ "$(md5sum < "$KERNEL_TMP_DIR/readback.trim" | awk '{print $1}')" == "$(md5sum < "$KERNEL_TMP_DIR/kernel.bin" | awk '{print $1}')" ]] \
  || die "The kernel read back from $part1 differs. Try another USB port or stick."
futility vbutil_kernel --verify "$KERNEL_TMP_DIR/readback.trim" >/dev/null || die "The kernel on $part1 does not verify."
cgpt add -i 1 -S 1 -T 1 -P 15 "$DEV"
cgpt show "$DEV"
sync

cat <<EOF

==========================================================
[+] Stick written: $DEV   (Raye Linux, installer v$VERSION)

 1. Leave the stick plugged in and restart the Chromebook.
 2. On "OS verification is OFF", press Ctrl+U.
 3. Wait while the first boot finishes; the machine restarts by itself.
    Then it starts $SESSION.

User: $USERNAME (sudo; root is locked)
If stuck: hold the power button, unplug the stick, press Ctrl+D for ChromeOS.
To replace ChromeOS later, from Raye: sudo raye-to-internal --dry-run
Log: $LOG
==========================================================
EOF
