# Raye Linux (Ubuntu 26.04 ARM64) for the ASUS Chromebook CM1406

Version 0.2. It has never been run on a real CM1406, so try it on a USB stick you don't care about.

The installer builds a bootable USB stick for the CM1406 containing:

- Ubuntu 26.04 ARM64 (`ubuntu-base`, downloaded and checked against its SHA256 sums and GPG signature)
- the ChromeOS kernel from the Chromebook, re-signed with the developer keys (same method as the CM1406 Arch project)
- the Raye Plasma desktop rebuilt for ARM64 (the `raye-arm64-debs` packages from GitHub Actions)
- a Raye (Hyprland) session next to Plasma, selectable from the "Session" menu on the login screen

ChromeOS stays on the internal storage. Unplug the stick to boot back into it.

## Requirements

- A CM1406 in Developer Mode
- A USB stick, 16 GB recommended (10 GB minimum)
- Wi-Fi with WPA2 (a phone hotspot works)
- `boot-raye-ubuntu-cm1406-0.2.zip` and `raye-arm64-debs.zip` (the full artifact, about 58 `.deb` files), both in the ChromeOS Downloads folder. If there are several `raye-arm64-debs*.zip` files, the largest one is used.

## Install

1. Open crosh (`Ctrl+Alt+T`), type `shell`, then:
   ```sh
   cd /var/tmp
   bsdtar -xf ~/MyFiles/Downloads/boot-raye-ubuntu-cm1406-0.2.zip
   cd boot-raye-ubuntu-cm1406
   ```
2. Plug in the stick. Switch to VT2 (`Ctrl+Alt+Refresh`), log in as `chronos`, then:
   ```sh
   cd /var/tmp/boot-raye-ubuntu-cm1406
   sudo bash install.sh --dry-run
   sudo bash install.sh
   ```
   The dry run checks everything and writes nothing to the stick. The second command does the real install and erases the stick. It asks for the password of the `raye` user, the Wi-Fi name and password, and makes you retype the device path before wiping it.
3. Reboot with the stick plugged in and press `Ctrl+U` at the "OS verification is OFF" screen.

Other options: `--session hyprland`, `--no-autologin`, `--user`, `--keymap`, `--locale`, `--timezone`, `--debs <zip|dir>`. `sudo bash install.sh --help` lists them.

## What happens at boot

1. First boot takes 20 to 60 minutes or more and needs Wi-Fi. A terminal shows Plasma, Raye Settings, Raye Files and the rest being installed from the stick's local package repo and from Ubuntu. Don't power off. The machine reboots by itself when it's done. The log is `/var/log/raye-arm64-firstboot.log`.
2. After that, SDDM with the Raye theme starts Plasma and logs `raye` in automatically.
3. To switch desktops, log out and pick a session from the login screen menu, or run:
   ```sh
   sudo raye-session plasma | hyprland | login | terminal | status
   ```

## If no desktop shows up

From 0.4 on, KWin runs on the Mali-G57 (confirmed on one CM1406 with manual scripts; this integrated installer is not yet tested on hardware).

- If there is no desktop after 3 minutes, a service hands the screen back to the terminal and writes `/var/log/raye-graphics-failure.log`. After 3 boots in a row without a working desktop, SDDM is skipped and the terminal starts directly.
- In the terminal you have `raye-arm64 diag` (screen, SDDM and Wi-Fi state), `sudo raye-session hyprland` to try the other session, `sudo raye-session software on` to force software rendering in Plasma, and `nmtui` for Wi-Fi.
- If the desktop install itself failed, check `raye-arm64 log`, then run `sudo raye-arm64 firstboot-retry` and `sudo reboot`.
- To report a problem, send `/var/log/raye-arm64-firstboot.log` and `/var/log/raye-graphics-failure.log`.

## Known limitations

- No Raye Store, and no GRUB or TPM encryption from Raye (those are amd64 only).
- Suspend is disabled, as in the CM1406 project. No hardware video decoding.
- The Ubuntu image signature is checked against the two published "Ubuntu CD Image Automatic Signing Key" keys. If the installer rejects the signature while your network works, `UBUNTU_SKIP_GPG=1` skips the check. Avoid it if you can.
- I couldn't verify the Ubuntu 26.04 package names. Packages that can't be found are skipped and listed in the log. Only Plasma, SDDM, `raye-shell` and `raye-theme` are required.
- What was tested: syntax, shellcheck, and a dry run with fake ChromeOS tools. Nothing has run on the hardware.

## Troubleshooting

- Black screen on the logo for more than 3 minutes: hold the power button, unplug the stick, and press `Ctrl+D` to boot ChromeOS.
- After a ChromeOS update the stick's kernel may stop booting. Run `sudo bash install.sh` again to rebuild the stick.
- Install log: `/var/tmp/raye-ubuntu-install.log`.

## 0.4 : GPU, smooth mode, DNS
- Le premier démarrage active le Mali-G57 pour KWin (libmali copié depuis le ChromeOS de la machine, non redistribué). Plasmashell et les applications restent sur le CPU. `sudo raye-gpu on|off`, `raye-gpu status`.
- Retour automatique au rendu d'origine si le démarrage précédent n'a pas tenu 90 s.
- Smooth mode (désactivé par défaut) : `sudo raye-smooth on|off|status`.
- DNS corrigé (systemd-resolved, repli sur 1.1.1.1).
- Shim EGL et correctif RELR adaptés de github.com/zoan37/lenovo-slim3-chromebook-omarchy (MIT, Copyright (c) 2026 zoan37).

## 0.5 (experimental, non teste sur materiel)
- `gpuapp <programme>` apres `sudo raye-gpu apps` : applications Wayland sur le Mali (pas les snaps ni X11).
- `raye-diag` : rapport unique, informations sensibles masquees.
- `--lang fr|en` : langue et clavier du systeme installe (l'installateur reste en francais).
- `sudo bash update.sh` sur une cle existante : mise a jour sans effacer.

## 0.6 (experimental) : image prete
- GitHub > Actions > "Image Raye CM1406" construit l'image et la publie en release.
- Sur le Chromebook (VT2) : `sudo bash raye-install.sh`. Bureau directement, sans installation au premier demarrage.
- Le noyau et libmali viennent du Chromebook ; ils ne sont pas dans l'image.
