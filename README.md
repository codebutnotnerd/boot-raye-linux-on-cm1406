# Raye Linux on ASUS Chromebook CM1406

Raye Linux (Ubuntu 26.04 ARM64-based, KDE Plasma) running from a USB drive on the ASUS CM1406 (`google,tarkin`, MediaTek MT8189).

**Experimental project.** The selected USB drive will be completely erased. Use at your own risk. Tested on only one device.

## Installation

Requirements: a CM1406 in Developer Mode, a USB drive (16 GB recommended), Wi-Fi, and 6 GB of free space on ChromeOS.

1. Download `raye-install.sh` from the [Releases](https://github.com/codebutnotnerd/boot-raye-linux-on-cm1406/releases) page.
2. Plug in the USB drive and open VT2 (`Ctrl`+`Alt`+`Refresh`, user `chronos`).
3. Copy the installer to an executable location and run it (add `--lang en` for an English-language system):
   ```sh
   cp /home/chronos/user/MyFiles/Downloads/raye-install.sh /usr/local/tmp/
   sudo bash /usr/local/tmp/raye-install.sh
   ```
   `--dry-run` checks the machine and prints the plan without downloading anything or writing to the USB drive.
4. Reboot and press `Ctrl`+`U`. Wait for setup to finish and the automatic reboot to complete, then allow 2 minutes at the desktop.

## Commands

| **Command** | **Purpose** |
| ---------------------------------------------- | ---------------------------------------------------- |
| `raye-gpu status` | Check whether KWin is using the Mali-G57 |
| `sudo raye-gpu on` / `off` | Enable or disable the GPU |
| `sudo raye-smooth on` / `off` | Set frequencies to their maximum (increased heat and battery consumption) |
| `sudo raye-gpu apps` then `gpuapp <program>` | Run Wayland applications on the GPU (untested) |
| `raye-diag` | Generate a diagnostic report; review it before sharing |

## Limitations

- The GPU accelerates KWin. Plasmashell and applications use the CPU.
- The prebuilt image and `gpuapp` have not yet been validated on the hardware.
- Internal storage installation is experimental.

## How it works

The Chromebook boots the ChromeOS kernel, re-signed with the developer keys. The kernel, modules, firmware, and `libmali` (proprietary ARM software) are sourced from your own Chromebook and are not distributed here.

The image is built by GitHub Actions (`Image Raye CM1406`) from the `raye-arm64-debs` artifact.

## Credits and License

The EGL shim, RELR fix, and WSI fix are adapted from [zoan37/lenovo-slim3-chromebook-omarchy](https://github.com/zoan37/lenovo-slim3-chromebook-omarchy) (MIT, © 2026 zoan37).

WSI layer: [Mesa vulkan-wsi-layer](https://gitlab.freedesktop.org/mesa/vulkan-wsi-layer) (MIT, Arm Limited and contributors).

See `LICENSE` for this repository's license.

## Install on internal storage (experimental, not tested on hardware)

From the Raye stick: `sudo raye-to-internal --dry-run`, then `sudo raye-to-internal`. This erases ChromeOS. Keep a ChromeOS recovery drive.
