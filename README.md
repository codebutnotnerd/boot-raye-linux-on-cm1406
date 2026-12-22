# Raye Linux sur ASUS Chromebook CM1406

Raye Linux (base Ubuntu 26.04 ARM64, KDE Plasma) sur une clé USB, pour l'ASUS CM1406 (`google,tarkin`, MediaTek MT8189).

**Projet expérimental.** La clé USB choisie est entièrement effacée. À utiliser à vos risques. Essayé sur une seule machine.

## Installation

Il faut : un CM1406 en mode développeur, une clé USB de 16 Go conseillée, le Wi-Fi et 6 Go libres sous ChromeOS.

1. Téléchargez `raye-install.sh` depuis la page [Releases](../../releases).
2. Branchez la clé, ouvrez VT2 (`Ctrl`+`Alt`+`Actualiser`, utilisateur `chronos`).
3. Lancez `sudo bash /home/chronos/user/MyFiles/Downloads/raye-install.sh` (ajoutez `--lang en` pour un système en anglais).
4. Redémarrez et appuyez sur `Ctrl`+`U`. Attendez la fin de la configuration et le redémarrage automatique, puis 2 minutes sur le bureau.

## Commandes

| Commande | Rôle |
|---|---|
| `raye-gpu status` | vérifier que KWin utilise le Mali-G57 |
| `sudo raye-gpu on` / `off` | activer ou désactiver le GPU |
| `sudo raye-smooth on` / `off` | fréquences au maximum (chauffe et batterie) |
| `sudo raye-gpu apps` puis `gpuapp <programme>` | applications Wayland sur le GPU (non testé) |
| `raye-diag` | rapport de diagnostic, à relire avant de le partager |

## Limites

- Le GPU accélère KWin. Plasmashell et les applications utilisent le CPU.
- L'image prête et `gpuapp` ne sont pas encore validés sur le matériel.
- Pas d'installation sur la mémoire interne.

## Fonctionnement

Le Chromebook démarre le noyau ChromeOS re-signé avec les clés développeur. Le noyau, les modules, le firmware et `libmali` (propriétaire, ARM) viennent de votre propre Chromebook et ne sont pas distribués ici.

L'image est construite par GitHub Actions (`Image Raye CM1406`) à partir de l'artefact `raye-arm64-debs`.

## Crédits et licence

Shim EGL, correctif RELR et correctif WSI adaptés de [zoan37/lenovo-slim3-chromebook-omarchy](https://github.com/zoan37/lenovo-slim3-chromebook-omarchy) (MIT, © 2026 zoan37). Couche WSI : [Mesa vulkan-wsi-layer](https://gitlab.freedesktop.org/mesa/vulkan-wsi-layer) (MIT, Arm Limited et contributeurs). Voir `LICENSE` pour ce dépôt.
