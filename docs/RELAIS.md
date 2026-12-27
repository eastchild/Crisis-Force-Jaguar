# Relais : état du projet au 2026-12-27

Pour reprendre le travail sans relire tout l'historique. Le détail de chaque étape est dans `PHASE4_PROGRESS.md` (la dernière : « Vingt-neuvième retour »).

## Où on en est

- Branche `feat/upgrade`. `dist/` et `output/` ne sont pas dans git.
- Les quatre cartouches de `dist/` (normale, perfhud, diagol, nodraw) sont construites avec ce code.
- Vitesse en jeu (NTSC, jagrun, 20000 images par niveau) : 89 à 99 % des images de jeu selon le niveau (tableau dans `PHASE4_PROGRESS.md`). La musique garde son tempo même quand le jeu ralentit.
- L'introduction (animation après l'écran titre) a été comparée image par image à la NES. Les défauts trouvés sont corrigés, elle tourne à 99-100 % de la vitesse NTSC. Validée à la main par l'utilisateur le 2026-12-26 (émulateur non précisé).
- Autour de l'image, tout est noir en NTSC et en PAL : haut et bas (`strip_obj`), côtés (`HDB` / `HDE` dans `InitVideo`).
- Dans l'introduction seulement, les gros sprites passent devant les petits (`.lintro` dans `nes_hle.s`). Coût en NTSC (JagMCP, 3000 images) : 2164 images affichées contre 2172 avant, surtout dans la scène des ennemis.
- Liste d'objets : écrite par le GPU à la fin de chaque rendu (`gpu_ol`), et non plus par le 68000. Elle est donc prête dès que l'image l'est.
- Son : deux voies de plus que la NES, la musique et les bruitages ne se coupent plus (`_sound_patches` dans `rom_patches.py`, registres fictifs `$4018`-`$401C`, `dsp.s`). Deux bruitages en même temps se coupent toujours, selon la priorité du jeu.
- Glissements et enveloppes des bruitages : corrigés le 2026-12-27 (25 % trop rapides avant), à réécouter.
- Derniers contrôles : `recomp_test` à 0 échec, `ol_test` et `sound_test` à 0 écart, `jagrun_stages` niveaux 1 à 7 sans erreur en NTSC et PAL. Cette version n'a pas été essayée dans l'interface de jagemu, Virtual Jaguar ni BigPEmu.

## À faire

1. **Essai à la main** dans Virtual Jaguar et BigPEmu avec les cartouches actuelles de `dist/`. Le son a été validé à l'oreille par l'utilisateur le 2026-12-26 (émulateur non précisé). S'il faut le retoucher : tous les carrés partagent `MIX_PULSE`, tous les bruits `MIX_NOISE` (`dsp.s`) : pour régler les bruitages ou la batterie à part, leur donner leur propre coefficient dans l'interruption I2S.
2. **Matériel réel** : jamais essayé.
3. **Mode 2 joueurs avec deux manettes** : seul le banc de test l'a couvert.
4. **Retard restant en jeu** (NTSC) : 1 à 11 % des images de jeu sur 20000 images, le niveau 5 étant le pire (gros vaisseau, vers le champ 8500). La NES n'y ralentit presque pas. Le reste est réparti sur beaucoup de petites routines : plus de gros gain en vue.

## Pièges à connaître

- **Banques PRG :** le jeu commute toujours `$8000` et `$A000` ensemble (N et N + 1). `recomp6502.py` s'en sert (`bank_for`) pour les sauts et les instructions à cheval sur deux fenêtres.
- **Ordre NMI / IRQ :** la première IRQ d'une image ne doit jamais passer avant la remise en place du défilement et des banques CHR par le NMI. Elle reste masquée de `hle_nmi_cli` (`$EB08`) à la fin de `hle_chr_all` (`$EBBB`). Sinon, des lettres remplacent les visages.
- **RAM du GPU presque pleine :** 40 octets libres (20 avec `--perfhud`, 0 avec `--jagdebug`). `build.py` échoue si elle déborde.
- **Registres :** le code 68000 interruptible (`hle_*`) garde a2, a4, a5 et a6 au contexte 6502. Une IRQ les reprend ; un oubli a déjà figé le jeu.
- **NMI en retard :** en jeu, le NMI ne part jamais par-dessus un autre, une IRQ ou un tour du pilote son (fin de `jag_int`) ; sinon le pilote son est corrompu et le jeu se fige. Il part au plus tard `NMI_LATE_MAX` lignes après la VBL. Dans les autres scènes, le NMI abrégé de la NES (`$24` ≠ 0) reste, et son image n'est pas affichée (`nmi_late`).
- **FIRSTPIX :** l'OP ignore le bit 0 sans mise à l'échelle.
- **Coût de l'OP :** un objet de plus sur toute l'image ralentit le jeu (essaims : 146 → 127 pas pour 150 champs). Le cache noir (`strip_obj`) ne sert donc que hors de l'image.
- **JagMCP est en PAL :** `CONFIG` y vaut PAL, donc ses mesures sont celles du PAL (20 % de temps en plus par image). Pour le NTSC, construire dans une copie du projet une cartouche dont `InitVideo` ignore `CONFIG` et écrit `VP` = 523 et `HP` = 844.
- **Hasard :** le générateur du jeu (`$2A`, `$4F`) avance pendant le temps libre du processeur. Un petit objet de l'introduction peut donc s'arrêter ailleurs dès que la vitesse change un peu : ce n'est pas un bug.
- **`--perfhud` :** le ciel de l'introduction est noir dans cette variante, depuis longtemps. Juger les couleurs sur la cartouche normale.
- **Registres `$4018`-`$401D` :** ils n'existent pas sur la NES. Le pilote modifié y écrit (`$401D` = sans effet), et `nes_probe`, `rt_wr_ind` et `dsp.s` doivent rester d'accord.
- **Son `$69` :** il lance une musique en finissant. Une musique qui démarre doit donc continuer de l'arrêter.
- **`recomp_test` ne refait pas `nes_code.s` :** après une retouche de `recomp6502.py`, lancer d'abord `python build.py`, sinon l'ancien code est testé.
- **Pointeurs :** ne rien ranger dans l'octet haut. Le 68000 l'ignore, Unicorn (`recomp_test`) non.
- **rmac :** pas de priorité des opérateurs, tout est calculé de gauche à droite.

## Construire et tester

Il faut la ROM d'origine (`CRISIS_FORCE_ROM`, dossier du projet ou dossier parent).

| But | Commande |
|---|---|
| Cartouche normale (`output/CrisisForce.j64`) | `python build.py` |
| Variantes de `dist/` | `python build.py --perfhud`, `--diagol` ou `--nodraw` |
| Code recompilé contre la NES | `python tools/recomp_test.py 900 [niveau]`, avec `--2p`, `--options` ou `--interp` |
| Même contrôle loin dans un niveau, avant chaque version (4 à 5 min par niveau) | `python tools/recomp_test.py 4000 [niveau] --lives`, pour les niveaux 1 à 7 |
| Liste d'objets écrite par le GPU | `python tools/ol_test.py`, après `python build.py` |
| Son : musique et bruitages indépendants | `python tools/sound_test.py` |
| Son : cadences du DSP | `python tools/dsp_test.py`, après `python build.py` |
| Dessin du GPU, à chaque retouche de `gpu.s` | `python build.py --autotest --stage 5` puis `python tools/gpu_regress.py 700 avant.txt` ; pareil après la retouche avec `apres.txt` ; puis `python tools/gpu_regress.py --cmp avant.txt apres.txt`. À la fin : effacer les deux fichiers et refaire `python build.py` |
| Son de la console en WAV | `jagrun --frames 1500 --wav son.wav output/CrisisForce.j64` (jaguar-tools), après `python build.py --autotest --stage 1` |
| Tous les niveaux, NTSC et PAL | `python tools/jagrun_stages.py` |
| Contrôle dans MAME | `python tools/mame_stages.py 1,2,5` |

- `jagrun_stages` et `mame_stages` refont la cartouche normale à la fin.
- Pour lancer plusieurs tests à la fois, copier le projet dans des dossiers séparés : ils écrivent tous dans `output/`.

## Refaire la comparaison avec la NES

Les scripts utilisés étaient temporaires et ne sont pas dans le dépôt. La méthode :

1. **NES :** MAME (`nes crisisf`), avec chaque image et les 2 Ko de RAM enregistrés par un script Lua.
2. **Jaguar :** `jagrun --shot-every 1`, et la RAM du jeu lue à chaque champ avec `--pad-pipe`.
3. **Alignement :** cumul du compteur d'images du jeu (`$23`) depuis le début de la ville, puis la meilleure image voisine. La capture Jaguar est décalée d'un pixel à gauche et d'une ligne vers le bas.
4. **Couleurs :** les deux palettes diffèrent ; associer chaque couleur NES à la couleur Jaguar la plus fréquente aux mêmes pixels.

Les lignes rouges juste au-dessus et juste au-dessous du portrait de la fille existent sur la NES ; elles sont corrigées exprès dans `tools/rom_patches.py`, donc cet écart est normal. De même, l'ordre des sprites de l'introduction (gros devant les petits) diffère exprès de la NES. Limite connue : un sprite coupé par le bord haut ou gauche reste derrière les autres.

Ne pas corriger : les limites entre zones que MAME montre une ligne plus tôt, les débris de l'explosion (hasard), les sprites coupés au bord de l'écran (voulu), la fine ligne bleue sous la ville (lignes 236 à 239, présente sur la NES).
