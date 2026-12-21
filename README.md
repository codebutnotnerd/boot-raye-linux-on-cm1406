# Raye Linux (Ubuntu 26.04 ARM64) sur l'ASUS Chromebook CM1406

Version 0.1 : **première version, jamais lancée sur un vrai CM1406**. À essayer sur une clé sans importance.

Ce programme fabrique une clé USB qui démarre sur le CM1406 avec :

- Ubuntu 26.04 ARM64 (`ubuntu-base`, téléchargé et vérifié par SHA256 + signature GPG)
- le noyau ChromeOS du Chromebook, re-signé avec les clés développeur (même méthode que le projet Arch du CM1406)
- le **vrai bureau Plasma de Raye** recompilé pour ARM64 (paquets `raye-arm64-debs` de ton GitHub Actions)
- la session **Raye (Hyprland)** à côté de Plasma, choisie dans le menu « Session » de l'écran de connexion

ChromeOS reste sur le stockage interne. Retirer la clé pour redémarrer sous ChromeOS.

## Ce qu'il faut

- CM1406 en Developer Mode, clé USB de 16 Go (10 Go minimum), Wi-Fi WPA2 (un partage de connexion de téléphone convient)
- `boot-raye-ubuntu-cm1406-0.1.zip` (ce dossier) et `raye-arm64-debs.zip` (l'artefact complet : environ 58 `.deb`), tous deux dans le dossier **Téléchargements** de ChromeOS. S'il y a plusieurs `raye-arm64-debs*.zip`, le plus gros est pris.

## Installer

1. Ouvrir crosh (`Ctrl+Alt+T`), taper `shell`, puis :
   ```sh
   cd /var/tmp
   bsdtar -xf ~/MyFiles/Downloads/boot-raye-ubuntu-cm1406-0.1.zip
   cd boot-raye-ubuntu-cm1406
   ```
2. Brancher la clé. Ouvrir VT2 (`Ctrl+Alt+Actualiser`), se connecter en `chronos`, puis :
   ```sh
   cd /var/tmp/boot-raye-ubuntu-cm1406
   sudo bash install.sh --dry-run        # vérifie tout, n'écrit rien sur la clé
   sudo bash install.sh                  # la vraie installation (efface la clé)
   ```
   L'installateur demande le mot de passe de l'utilisateur `raye`, le nom et le mot de passe du Wi-Fi, puis de retaper le chemin de la clé avant de l'effacer.
3. Redémarrer avec la clé branchée, `Ctrl+U` à l'écran « OS verification is OFF ».

Options utiles : `--session hyprland` (démarrer sur Hyprland), `--no-autologin` (afficher l'écran de connexion), `--user`, `--keymap`, `--locale`, `--timezone`, `--debs <zip|dossier>`. `sudo bash install.sh --help` les liste.

## Au démarrage

1. **Premier démarrage (20 à 60 minutes ou plus, Wi-Fi nécessaire)** : un terminal s'affiche et montre l'installation de Plasma Raye, Raye Settings, Raye Files, etc., depuis le dépôt local de la clé et depuis Ubuntu. Ne pas éteindre. La machine redémarre seule. Journal : `/var/log/raye-arm64-firstboot.log`.
2. **Ensuite** : SDDM avec le thème Raye lance Plasma (connexion automatique de `raye`).
3. **Changer de bureau**, comme sur Raye Linux : se déconnecter, puis choisir la session dans le menu de l'écran de connexion (Plasma ou Raye Hyprland). Ou en ligne de commande :
   ```sh
   sudo raye-session plasma | hyprland | login | terminal | status
   ```

## Si le bureau ne s'affiche pas

Je n'ai pas pu tester l'affichage de Plasma sur le GPU Mali-G57 de ce Chromebook : le projet CM1406 n'a prouvé que Hyprland. Plasma tourne probablement en rendu logiciel, donc lentement.

- Si aucun bureau n'apparaît au bout de 3 minutes, un service rend l'écran au terminal et écrit `/var/log/raye-graphics-failure.log`. Après 3 démarrages de suite sans bureau confirmé, SDDM est sauté et le terminal démarre directement.
- Dans le terminal : `raye-arm64 diag` (état de l'écran, de SDDM et du Wi-Fi), `sudo raye-session hyprland` (essayer l'autre session), `sudo raye-session software on` (forcer le rendu logiciel de Plasma), `nmtui` (Wi-Fi).
- Si l'installation du bureau a échoué : `raye-arm64 log`, puis `sudo raye-arm64 firstboot-retry` et `sudo reboot`.
- Envoyer `/var/log/raye-arm64-firstboot.log` et `/var/log/raye-graphics-failure.log` pour corriger.

## Limites connues

- Pas de GPU Mali accéléré dans cette version : le pilote libmali de ChromeOS demande une adaptation à la glibc d'Ubuntu que le projet Arch fait avec un outil dédié. Étape suivante, une fois le bureau démarré.
- Pas de Raye Store, pas de GRUB ni de chiffrement/TPM de Raye (réservés au PC amd64).
- Pas de suspension (désactivée, comme dans le projet CM1406). Pas de décodage vidéo matériel.
- La signature GPG de l'image Ubuntu est vérifiée avec les deux clés publiées de « Ubuntu CD Image Automatic Signing Key ». Si l'installateur refuse la signature alors que le réseau fonctionne, `UBUNTU_SKIP_GPG=1` la saute (à éviter).
- Les noms de paquets Ubuntu 26.04 n'ont pas pu être vérifiés ici : les paquets introuvables sont ignorés et listés dans le journal, et seuls Plasma, SDDM, `raye-shell` et `raye-theme` sont obligatoires.
- Tests faits ici : syntaxe, shellcheck, essai à blanc avec de faux outils ChromeOS. Rien n'a été exécuté sur le matériel.

## Dépannage de la clé

- Écran noir sur le logo plus de 3 minutes : couper (bouton d'alimentation), débrancher la clé, `Ctrl+D` pour ChromeOS.
- Après une mise à jour de ChromeOS, le noyau de la clé peut ne plus démarrer : relancer `sudo bash install.sh` (il refait la clé).
- Journal de l'installation : `/var/tmp/raye-ubuntu-install.log`.
