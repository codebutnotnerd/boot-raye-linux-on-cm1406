# Raye Linux (vrai code) pour ARM64 — étape 1 : compiler

Raye n'est pas un remake à faire : son code est ouvert (GPL) et presque tout est en `Architecture: any/all`,
donc recompilable pour ARM64. Ce kit recompile **le vrai code de Raye** pour le CM1406 (aarch64).

Ce que ça construit (depuis `github.com/Raye-Linux/*`) : thème (raye-style, raye-shell, raye-hyprland…), Settings,
Files (Raye Explorer), apps (calendrier, horloge, panneau de contrôle…), compte, archive, installateur/premier
démarrage, Raye Update, et **Plasma 6.6 avec les correctifs Raye** (plasma-workspace, plasma-desktop, konsole,
dolphin). Exclus car réservés à amd64 : `raye-store`, `raye-scx`, `raye-proton`, `raye-system` (GRUB, shim,
microcode, noyau x86).

## Lancer

- **GitHub (le plus simple)** : mettez ce dossier dans un dépôt à vous, onglet Actions → « Raye arm64 build » →
  Run workflow. Les `.deb` sortent en artefact `raye-arm64-debs` (compter plusieurs heures).
- **Ou** sur une machine ARM64 Debian 13/Ubuntu : `sudo ./build-raye-arm64.sh`.

## État

Écrit à partir de la lecture du `build.sh` de Raye, **jamais exécuté** : je n'ai pas d'accès arm64 ni à
`ports.ubuntu.com` d'ici. Attendez-vous à devoir corriger des détails au premier passage.

## Étapes suivantes (pas encore faites)

2. Installateur Ubuntu 26.04 arm64 pour la clé (même méthode que le projet CM1406 : tarball + noyau ChromeOS),
   avec un méta-paquet `raye-system-cm1406` à la place de `raye-system` (pas de GRUB/shim/TPM) et `raye-security`.
3. Affichage : KWin/Plasma sur le Mali-G57. Le projet CM1406 n'a prouvé que Hyprland (libmali + shim EGL).
   Plasma démarrerait au pire en rendu logiciel (lent) ; Raye propose aussi une session Hyprland (`raye-hyprland`).
