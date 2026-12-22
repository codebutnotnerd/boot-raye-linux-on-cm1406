#!/bin/bash
# Met a jour une cle Raye existante vers 0.5 sans l'effacer. A lancer SUR LA CLE : sudo bash update.sh
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")/rootfs"
[[ $EUID -eq 0 && -n ${SUDO_USER:-} && -d /var/lib/raye-arm64 ]] || { echo "a lancer sur la cle Raye avec sudo" >&2; exit 1; }
for f in usr/local/bin/{raye-gpu,raye-smooth,raye-diag,gpuapp} usr/local/libexec/raye-arm64/{gpu-build,gpuapp-build}; do
  install -D -m755 $f /$f
done
for f in usr/local/libexec/raye-arm64/wsi.patch etc/systemd/system/raye-gpu-guard.service etc/apt/apt.conf.d/99-raye-gpu; do
  install -D -m644 $f /$f
done
H=$(getent passwd "$SUDO_USER" | cut -d: -f6)
rm -f "$H/.config/systemd/user/plasma-kwin_wayland.service.d/gpu.conf" "$H/.config/systemd/user/plasma-plasmashell.service.d/cpu.conf"
systemctl daemon-reload
[[ -e /opt/raye-gpu/lib/libEGL.so.1 ]] || raye-gpu install
raye-gpu on
echo "[+] mise a jour installee. sudo reboot, attendre 2 minutes, puis : sudo raye-gpu apps"
