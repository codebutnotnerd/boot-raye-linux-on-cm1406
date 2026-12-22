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

**This erases ChromeOS and every file on the internal drive.** There is no dual boot.

Before you start:

1. **Create a ChromeOS recovery drive first** (see below). It is the only way back.
2. Back up your files from ChromeOS.
3. Check that the Raye USB stick boots, with Wi-Fi and GPU working (`raye-gpu status`).

Then, from the Raye USB stick:

```bash
sudo raye-to-internal --dry-run
sudo raye-to-internal
```

Power off, unplug the USB drives, power on and press `Ctrl`+`D` at "OS verification is OFF". Do **not** turn OS verification back on: Raye would stop booting. Keep the Raye stick as a rescue system (`Ctrl`+`U`).

## Restore ChromeOS

### 1. Create the recovery drive

You need an empty USB stick or SD card of 8 GB or more (it will be erased) and a ChromeOS, Windows or Mac computer with Chrome.

1. Install the **Chromebook Recovery Utility** extension in Chrome and open it.
2. Select your model (`CM1406`, or the hardware ID shown on the recovery screen).
3. Select the USB stick and click **Create now**.

On a Linux computer, use Google's recovery script instead: <https://dl.google.com/dl/edgedl/chromeos/recovery/linux_recovery.sh>

### 2. Recover the Chromebook

1. Plug in the charger and unplug every USB device, including the Raye stick.
2. Hold `Esc`+`Refresh`, press `Power`, then release.
3. Insert the recovery drive (or choose internet recovery if it is offered) and follow the instructions. Do not power off.

Recovery reinstalls ChromeOS and recreates its partitions. Raye and its files on the internal drive are deleted. To leave developer mode afterwards, press `Space` on the "OS verification is OFF" screen and confirm.

Official guide: <https://support.google.com/chromebook/answer/1080595>
