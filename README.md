# Wizz

Plugin [BetterDiscord](https://betterdiscord.app) qui reproduit le « wizz » de MSN Messenger dans les messages privés Discord.

Quand un contact t'envoie le mot-clé (par défaut `[WIZZ]`) en message privé ou en groupe privé, l'interface Discord tremble pendant environ 0,8 s et un son est joué.

Tous les participants qui veulent envoyer ou recevoir des wizz ont besoin de BetterDiscord et de la **dernière version** du plugin : le bouton envoie le mot-clé accompagné d'une marque invisible, que seule la dernière version reconnaît (voir « Envoyer » et « Limites »).

## Installation

### 1. Installer BetterDiscord

> **Windows** : tu peux sauter cette étape si tu utilises l'installateur facile de la section 2 : la fenêtre `Wizz-Installateur.bat` (ou `install-windows.bat` en console) installe BetterDiscord lui-même s'il manque. Cette étape concerne macOS, ou Windows si tu préfères tout faire à la main (installation manuelle).

- Télécharge l'installateur sur le site officiel, et uniquement là : <https://betterdiscord.app>.
- Ferme Discord pendant l'installation.
- Choisis la variante de Discord que tu utilises (Stable, PTB ou Canary).

### 2. Installer le plugin

#### Installation facile (double-clic)

Récupère `Wizz-installateur.zip` (généré par `node package.mjs`, dossier `release/`), dézippe-le, puis double-clique sur le script de ton système :

- Windows : `Wizz-Installateur.bat` (fenêtre, moyen principal ; repli console : `install-windows.bat`)
- macOS : `install-mac.command`

**Windows, la fenêtre** : `Wizz-Installateur.bat` appelle `Wizz-Installateur.vbs`, qui lance `wizz-installer-gui.ps1` (Windows Forms, PowerShell 5.1) avec une fenêtre **cachée** (`WScript.Shell.Run … , 0`) : Windows Terminal, terminal par défaut de Windows 11, ignore `-WindowStyle Hidden` et laissait la console PowerShell visible. Sans `wscript` ni `.vbs`, le `.bat` se rabat sur un PowerShell intermédiaire qui lance la fenêtre avec `CreateNoWindow` ; la fenêtre masque et détache aussi sa propre console (`ShowWindow` + `FreeConsole`, seulement si elle est seule sur cette console ; inopérant en test via `WIZZ_LIB_ONLY`). Le `.bat` ouvre malgré tout sa propre petite console une fraction de seconde (double-clique sur le `.vbs` pour l'éviter). Les textes de la fenêtre portent des accents (le script est en UTF-8 avec BOM, CRLF ; moteurs, `.bat` et `.vbs` restent en ASCII pur, donc le journal affiche la sortie des moteurs sans accents). Si la fenêtre ne démarre pas, une boîte de dialogue donne le détail et `%TEMP%\wizz-gui-erreur.log` est écrit. Les chemins avec espaces, accents, parenthèses ou `&` sont gérés (testé avec un faux moteur et une fausse fenêtre). La fenêtre : une fenêtre « Wizz - Installateur » avec deux boutons, « Installer Wizz » et « Désinstaller (Wizz + BetterDiscord) », un journal en lecture seule (Consolas), une barre de progression, un libellé d'état (« Terminé » en vert / « Partiel (voir le journal) » en orange / « Échec (voir le journal) » en rouge) et un bouton Fermer. Avant chaque action, une confirmation (« Discord va être fermé puis relancé s'il tourne ») ; pour la désinstallation, le plan (lecture seule, `uninstall-windows.ps1 -PlanOnly`) est lu d'abord et la confirmation nomme les autres plugins/thèmes détectés. La fenêtre ne contient aucune logique d'installation : elle lance le moteur (toujours celui qui est dans son propre dossier, jamais ailleurs) dans un processus enfant `powershell.exe -NoProfile -ExecutionPolicy Bypass -File …` (avec `WIZZ_NO_PAUSE=1` ; toutes les autres variables `WIZZ_*` sont retirées de son environnement), lit sa sortie sans bloquer l'interface (file thread-safe vidée par un Timer), détecte la fin du moteur par `HasExited` (jamais par un `WaitForExit` sans délai : un Discord relancé peut garder les tubes ouverts) et refuse la fermeture tant qu'il tourne. Une seule opération à la fois : les moteurs prennent le mutex nommé `Local\Wizz-Installer` (un second programme s'arrête avec « Une installation ou désinstallation est déjà en cours », code 1, sans rien modifier) ; la fenêtre ne le garde pas (son enfant doit pouvoir le prendre), elle refuse de lancer un 2ᵉ moteur tant que le sien tourne et vérifie qu'aucun autre processus ne le tient. Le repli du `.bat` vérifie d'abord que Windows Forms se charge (sinon message et code non nul) ; si la fenêtre échoue au démarrage, une boîte d'erreur s'affiche. `install-windows.bat` et `desinstaller-windows.bat` restent disponibles comme repli en console, avec les mêmes moteurs.

**Windows, l'installation** : `install-windows.ps1` fait tout. Il localise Discord (stable, hors Microsoft Store). Si BetterDiscord manque (ou n'est pas injecté dans la version courante de Discord), il vérifie le réseau, **télécharge la CLI officielle `bdcli` v1.0.0 depuis GitHub** (version figée, SHA256 vérifié avant extraction), **ferme Discord**, exécute `bdcli install --channel stable`, vérifie sur disque que l'installation a réussi, puis **relance Discord** s'il tournait au départ (même en cas d'échec de l'installation, mais pas si tu fermes de force la fenêtre du script : relance-le alors à la main). `bdcli` a 3 minutes maximum, puis il est arrêté. **Si l'installation plante** (`bdcli` en erreur, délai dépassé, fichiers absents à la vérification, Discord qui ne se ferme pas), le script remet Discord dans l'état d'avant la tentative **puis** le relance. Il mémorise d'abord, en lecture seule et avant toute fermeture de Discord, l'état de `resources\app.asar` (taille + SHA256), `betterdiscord.app.asar`, `resources\app` (liste des fichiers) et de `%appdata%\BetterDiscord` (racine, `data\`, `data\betterdiscord.asar`, `plugins\`, `themes\` et leur contenu, SHA256 de `data\stable\plugins.json`) ; si cet état ne peut pas être relevé, l'installation ne commence pas. En cas d'échec, dans cet ordre : (a) `resources\app` est supprimé s'il n'existait pas avant ; (b) si `app.asar` a été renommé en `betterdiscord.app.asar`, il est remis en place (renommage sans écrasement, après contrôle de taille + SHA256) ; (c) `%appdata%\BetterDiscord` est supprimé s'il n'existait pas avant et ne contient que ce que `bdcli` crée (`data\betterdiscord.asar`, `data\stable\*.json`, dossiers vides), sinon il est laissé et signalé ; s'il existait, seuls les ajouts de `bdcli` sont retirés ; (d) le résultat est vérifié contre l'état mémorisé (« OK » ou liste des écarts avec la réparation manuelle), puis (e) Discord est relancé s'il tournait. **Ce qu'elle ne fait jamais** : supprimer `app.asar` ou `betterdiscord.app.asar`, toucher un plugin, un thème, `plugins.json` ou tout autre fichier préexistant, supprimer quoi que ce soit hors de `resources\app` et de l'arbre `BetterDiscord` décrit ci-dessus, agir si l'état constaté ne correspond à aucun scénario connu (elle le signale à la place). Pas de remise en état si BetterDiscord est bien installé et que seule la copie du plugin ou la pré-activation échoue, ni si BetterDiscord était déjà installé. En cas d'écart, le message donne la réparation manuelle précise (par exemple : supprimer `resources\app` à la main, ou renommer `betterdiscord.app.asar` en `app.asar`). Si la fenêtre du script est fermée de force, aucune remise en état n'a lieu. Le script refuse de tourner en administrateur. Si BetterDiscord est déjà en place, rien n'est téléchargé et Discord n'est pas fermé. Ensuite il copie `Wizz.plugin.js` dans `%appdata%\BetterDiscord\plugins` (copie vérifiée par taille et SHA256). Quand Discord est fermé à ce moment, il ajoute aussi `"Wizz": true` à `data\stable\plugins.json` (fusion sans rien écraser ; JSON illisible : fichier laissé intact) ; sinon, active Wizz dans Paramètres ▸ Plugins. **Cette pré-activation n'a pas été vérifiée sur un vrai Discord** : si Wizz n'est pas actif, active-le à la main. Seul l'installateur utilise Internet : le plugin reste sans accès réseau.

**Windows, la désinstallation** (`uninstall-windows.ps1`, bouton « Désinstaller » ou `desinstaller-windows.bat`) retire Wizz et BetterDiscord d'un coup, sans menu, sans Internet et sans `bdcli`. Il affiche d'abord un plan en lecture seule, puis examine **tous** les dossiers `app-*` de Discord. Un dossier est « injecté » si `resources\app\index.js` existe et mentionne BetterDiscord, si `betterdiscord.app.asar` existe, si `app.asar` est absent **et** si `resources\app` ne contient que `index.js` et `package.json` (liste blanche exacte) : le script supprime alors `resources\app` (renommé d'abord, puis supprimé : si le renommage échoue, rien n'a changé), puis renomme `betterdiscord.app.asar` en `app.asar` sans écraser, et vérifie (présence, même taille, `app\` disparu). Il retire ensuite `plugins\Wizz.plugin.js` (et `Wizz.config.json`, les réglages de Wizz, seulement s'il existe), puis la clé `Wizz` (toute casse) de `data\stable\plugins.json` en préservant les autres clés (lecture tolérante au BOM, écriture sans BOM par fichier temporaire voisin puis `[IO.File]::Replace(…, [NullString]::Value)` ; JSON illisible, non objet ou **lien/jonction** : rien n'est écrit, avertissement).

**Ce qu'il ne retire jamais** : tes **réglages BetterDiscord** (`data\stable\*.json`, écrits par BetterDiscord lui-même : le bilan dit « Tes réglages BetterDiscord sont conservés dans … ») ; tes **autres plugins et thèmes** (s'il en reste, il ne touche à rien dans le dossier BetterDiscord, pas même `betterdiscord.asar`) ; un fichier `.asar` ; quoi que ce soit à travers un lien ou une jonction (racine BetterDiscord, `data`, `data\stable`, `plugins.json`, `plugins` : jamais suivis) ; un `app-*` dont l'état est inconnu. Il ne supprime que `data\betterdiscord.asar`, puis les dossiers `plugins\`, `themes\` et `data\` **vides** (sans `-Recurse`), et la racine `BetterDiscord` seulement si elle est devenue entièrement vide (en pratique rarement : les réglages restent). **Les autres installations de BetterDiscord sont respectées** : avant tout nettoyage de données BetterDiscord, il cherche en lecture seule « betterdiscord » (sans tenir compte de la casse) dans `resources\app\index.js` et `modules\discord_desktop_core-*\discord_desktop_core\index.js` (installateur officiel de BetterDiscord) de chaque `app-*` de `Discord`, `DiscordCanary`, `DiscordPTB` et `DiscordDevelopment`, et liste les sous-dossiers de `data\` autres que `stable` (autres canaux) **qui contiennent au moins un fichier ou un lien** : les dossiers de canal vides (`data\canary`, `data\ptb`, `data\development`), que BetterDiscord crée lui-même au démarrage même si tu n'as que Discord stable, sont ignorés (et laissés en place, sans rien supprimer). Si l'un d'eux compte, `betterdiscord.asar` et la racine sont conservés et le plan l'affiche.

**Confirmation et exclusion mutuelle** : en console (`desinstaller-windows.bat` ou `uninstall-windows.ps1`), après le plan, le script demande de taper `OUI` (`Read-Host`) ; tout autre texte annule (code 1, rien modifié) ; `WIZZ_NO_PAUSE` n'implique **pas** la confirmation ; le paramètre `-Yes` la saute (la fenêtre le passe, car elle a déjà confirmé et ferme l'entrée standard de son enfant) ; `-PlanOnly` ne demande rien et ne prend pas le mutex. Le mutex `Local\Wizz-Installer` est pris (`WaitOne(0)`, mutex abandonné repris), libéré dans un `finally`, ré-acquérable dans le même processus.

**Codes de sortie** : 0 = succès (ou « Rien à désinstaller » à la 2ᵉ exécution) ; 1 = échec (réparation manuelle exacte, chemins complets), annulation ou refus ; **2 = désinstallation partielle** (rien d'irréparable, mais BetterDiscord peut rester actif : version de Discord à l'état inconnu, autre canal, installateur officiel) avec le message « Désinstallation partielle: … reste à faire à la main : » suivi de la liste ; la fenêtre affiche alors « Partiel » en orange et la liste. Un état inconnu n'est jamais présenté comme « déjà dans son état d'origine ». Discord est fermé (15 s maximum, sinon rien n'est modifié) puis relancé s'il tournait, même en cas d'échec (le message de relance est lui-même dans un `try`). Il refuse de tourner en administrateur et reprend les mêmes garde-fous de test que l'installateur (`WIZZ_LOCALAPPDATA` / `WIZZ_APPDATA` ensemble, jamais les vrais dossiers, marqueur `.wizz-fake-root`).

> **Honnêteté, désinstalleur et fenêtre** : l'installation Windows a été essayée **une fois** sur un vrai PC Windows. Le **désinstalleur** et la **fenêtre** n'ont **pas encore été essayés sur un vrai Discord**, et la fenêtre n'a **jamais été vue à l'œil** : son affichage (fenêtre « Wizz - Installateur » présente et qui répond) et l'absence de console visible ont seulement été **mesurés automatiquement** (liste des processus et des fenêtres visibles, sous Windows 11 + Windows Terminal), sans clic sur les boutons. Leurs tests (`node test/uninstall-windows.test.mjs`, `node test/gui.test.mjs`) travaillent sur des arborescences factices, avec de faux moteurs et un crochet qui remplace toutes les boîtes de dialogue, sans jamais afficher de fenêtre ; `node test/gui.test.mjs` a été exécuté après ce tour de correction (76 assertions, toutes passées) ; la suite du désinstalleur n'a pas été relancée dans ce tour. Rendu visuel, mise à l'échelle DPI, vraie boucle de messages, Timer réel et apparence des boîtes de dialogue ne sont pas testés. Ce que fait réellement `bdcli` (donc la forme exacte de `resources\app` : `index.js` + `package.json` ?, et du dossier BetterDiscord) et le nom du fichier de réglages du plugin (`Wizz.config.json`) restent des hypothèses non vérifiées : en cas de doute, le désinstalleur ne touche à rien et le dit.

> **Honnêteté** : l'installation Windows a été essayée **une fois** sur un vrai PC Windows. Sa **remise en état** (rollback) n'a, en revanche, été vérifiée que sur des arborescences factices, avec de faux `bdcli` et des fonctions espionnes pour les processus. Ce que fait réellement `bdcli` sur un vrai Discord reste en partie une hypothèse ; si la réalité diffère, le script signale un écart avec la réparation manuelle au lieu de deviner. Tests : `node test/install-windows.test.mjs` (nécessite `powershell.exe`, aucun argument) ; ils sont conçus pour ne jamais toucher au vrai Discord (dossiers factices à marqueur `.wizz-fake-root` en liste blanche, stub piège, réseau coupé, témoin de non-contamination).

**macOS** : le script vérifie que BetterDiscord est installé (sinon il l'indique et ne copie rien), crée le dossier `plugins` si besoin, copie `Wizz.plugin.js` (en écrasant l'ancienne version), vérifie la copie, puis te rappelle de recharger Discord (Cmd+R). Il ne ferme jamais Discord et ne touche à rien d'autre.

En cas de blocage (SmartScreen, Gatekeeper), lis `LISEZ-MOI.txt` inclus dans le zip. Un lien direct vers le seul fichier du plugin est aussi produit : `release/Wizz.plugin.js`.

#### Installation manuelle (alternative)

1. Copie `Wizz.plugin.js` (le fichier généré dans `dist/`) dans le dossier des plugins :
   - Windows : `%appdata%\BetterDiscord\plugins`
   - macOS : `~/Library/Application Support/BetterDiscord/plugins`
     Le dossier Library est caché : dans le Finder, utilise Aller ▸ Aller au dossier… (ou Cmd+Maj+G) et colle le chemin.
2. Ouvre Discord, puis Réglages utilisateur ▸ Plugins, et active **Wizz**.
3. Si le plugin n'apparaît pas, recharge Discord avec Ctrl+R (Cmd+R sur Mac).

### Dépannage macOS

L'installateur BetterDiscord v2 peut afficher « Not Found » pour Discord. Quelques pistes, sans garantie :

- Lance Discord au moins une fois avant d'installer.
- Vérifie que `/Applications/Discord.app/Contents/Resources/app.asar` existe.
- Dans l'installateur, utilise Browse et saisis `/Applications/Discord.app/Contents/Resources` (Cmd+Maj+G dans le sélecteur de fichiers).
- Donne l'accès complet au disque à l'installateur (Réglages Système ▸ Confidentialité et sécurité).
- Essaie l'installateur v1.3.0.

Pour aller plus loin : <https://github.com/BetterDiscord/Installer/issues> et <https://docs.betterdiscord.app/users/getting-started/installation>.

## Utilisation

**Recevoir** : rien à faire une fois le plugin activé. Quand un message correspond aux conditions ci-dessous, la fenêtre tremble et le son joue.

**Envoyer** : utilise le bouton Wizz (icône d'éclair, infobulle « Envoyer un wizz ») ajouté dans la barre de saisie des messages privés et des groupes.

- Le bouton envoie le mot-clé suivi d'une **marque invisible** (quatre caractères de largeur nulle), puis **supprime son propre message environ 1 s après** : le chat reste propre. Le message est supprimé après ce court délai pour que tes amis aient le temps de le recevoir.
- Il envoie **ton** mot-clé (réglé dans le plugin, `[WIZZ]` par défaut). Pour que le wizz marche chez un ami, son mot-clé doit être le même que le tien.
- Après un envoi réussi, le bouton est grisé pendant 10 s ; un clic pendant ce délai affiche un toast « patiente encore N s ». Un envoi qui échoue n'enclenche pas le délai.
- Par défaut, le réglage « Wizz uniquement via le bouton » est **activé** : seul un message portant la marque invisible déclenche un wizz chez toi. Taper `[WIZZ]` à la main ne déclenche donc plus rien chez toi (ni chez un ami qui a ce réglage). Désactive-le pour que le texte tapé à la main déclenche aussi un wizz.
- **Conséquence** : tes amis doivent avoir la dernière version du plugin. Une ancienne version ne reconnaît plus les wizz marqués : elle ne voit qu'un message qui disparaît.

Le bouton peut être masqué dans les réglages. Tu ne déclenches jamais un wizz sur toi-même : tes propres messages sont ignorés.

## Conditions exactes de déclenchement

Un wizz est déclenché seulement si **toutes** les conditions suivantes sont réunies :

- Le message arrive dans un message privé (type 1) ou un groupe privé (type 3). Jamais dans un salon de serveur.
- Le message n'est pas envoyé par toi.
- Le contenu est exactement égal au mot-clé, après retrait des caractères invisibles (largeur nulle) et des espaces autour du contenu. La comparaison est sensible à la casse (`[wizz]` ne déclenche pas `[WIZZ]`). Un mot-clé vide ou une marque seule ne déclenche jamais rien.
- Si « Wizz uniquement via le bouton » est activé (par défaut) : le message porte au moins un des quatre caractères de la marque invisible. Sans cette marque, le message tapé à la main est ignoré.
- Le cooldown de réception de cet expéditeur est écoulé (10 s par défaut, réglable ; le cooldown est suivi séparément pour chaque expéditeur).
- L'expéditeur n'est pas bloqué. Si le plugin ne peut pas consulter la liste des utilisateurs bloqués, il ne filtre pas.
- Le message a moins de 2 minutes (un message plus ancien est ignoré, par exemple un rejeu après une mise en veille). Si l'horodatage est absent ou illisible, ce filtre n'est pas appliqué.
- Si le tremblement est désactivé et le son coupé en même temps, il n'y a rien à jouer : le wizz n'est pas compté.

La conversation n'a pas besoin d'être ouverte : le plugin écoute tous les nouveaux messages.

## Réglages

Dans Réglages utilisateur ▸ Plugins ▸ Wizz (roue crantée). Les réglages sont enregistrés automatiquement.

| Nom affiché | Rôle | Défaut | Bornes |
|---|---|---|---|
| Volume | Volume du son du wizz | 50 % | 0 à 100 % |
| Son coupé | Coupe le son du wizz | désactivé | oui / non |
| Intensité du tremblement | Amplitude du tremblement : Faible (4 px), Moyenne (8 px), Forte (16 px) | Moyenne | Faible / Moyenne / Forte |
| Tremblement désactivé | Son seul, sans tremblement de l'écran | désactivé | oui / non |
| Mot-clé de réception | Contenu exact qui déclenche un wizz chez toi (vide = `[WIZZ]`) | `[WIZZ]` | 64 caractères maximum, caractères invisibles et espaces de début et de fin retirés |
| Délai entre deux wizz reçus | Cooldown de réception, par expéditeur (0 = aucun délai) | 10 s | 0 à 300 s |
| Afficher le bouton Wizz dans la barre de saisie | Affiche le bouton d'envoi dans les messages privés et groupes | activé | oui / non |
| Wizz uniquement via le bouton (ignorer le texte tapé à la main) | Exige la marque invisible à la réception : taper le mot-clé à la main ne déclenche plus rien chez toi | activé | oui / non |
| Tester (bouton « Tester le wizz ») | Déclenche un wizz tout de suite | | |

Le délai de 10 s entre deux envois du bouton n'est pas réglable.

Si Discord retire la marque invisible, le toast « Discord a retiré la marque invisible… » s'affiche une fois ; désactive alors « Wizz uniquement via le bouton ».

## Le son

Au build, le plugin intègre `assets/wizz.mp3` dans le fichier généré. Si ce fichier est absent au moment du build, un son de remplacement est utilisé : un « bzzzt » d'environ 0,5 s généré avec Web Audio. Ce son de remplacement prend aussi le relais si Discord bloque la lecture du mp3 ; dans ce cas, un toast d'avertissement s'affiche une seule fois.

Pour changer le son : remplace `assets/wizz.mp3`, puis relance `node build.mjs` et recopie `dist/Wizz.plugin.js` dans le dossier des plugins.

## Développement

```
assets/        wizz.mp3 (son intégré au build)
src/           meta.txt, plugin.js, sendbutton.js, style.css
build.mjs      assemble src/ et assets/ en un seul fichier
dist/          Wizz.plugin.js (fichier généré, à installer)
test/          smoke.mjs, install-windows.test.mjs / .ps1, uninstall-windows.test.mjs / .ps1, gui.test.mjs / .ps1
install/       installateurs (fenêtre Windows, moteurs .ps1, repli .bat, macOS) copiés par package.mjs
```

- `node build.mjs` génère `dist/Wizz.plugin.js` (Node 18 ou plus récent, aucune dépendance).
- `node test/smoke.mjs` lance le test de fumée avec des stubs de Discord et de BetterDiscord. Il reconstruit d'abord le fichier.

Pour déclencher un wizz à la main depuis la console de Discord (DevTools) : `window.WizzPlugin.triggerWizz()`.

## Limites

- Le plugin dépend de modules internes de Discord, qui changent souvent. Une mise à jour de Discord peut casser la réception ou le bouton. Dans ce cas un toast d'erreur s'affiche et seul l'élément concerné est désactivé (la réception d'un côté, le bouton de l'autre).
- Les tests automatiques utilisent des simulations, pas un vrai Discord : l'envoi, la marque invisible et la suppression du message n'ont jamais été essayés dans un vrai Discord.
- Un ami **hors ligne** ne verra jamais le wizz : le message est supprimé environ 1 s après l'envoi, avant sa reconnexion.
- Une **notification** (bureau, mobile) du message peut rester visible même après sa suppression.
- Discord peut retirer les caractères invisibles. Le plugin le détecte (message conservé sans marque) et prévient par un toast unique : dans ce cas, désactive « Wizz uniquement via le bouton » dans les réglages (le texte tapé à la main redéclenche alors des wizz).
- L'envoi puis la suppression automatiques de message sont des actions automatisées par un client modifié : risque supplémentaire vis-à-vis des conditions d'utilisation de Discord. Le délai de 10 s entre deux envois limite la cadence.
- Si le plugin est arrêté dans la seconde qui suit l'envoi, le message reste visible.
- BetterDiscord est un client modifié, ce qui va à l'encontre des conditions d'utilisation de Discord. À utiliser en connaissance de cause.
- Hors périmètre : bot, serveur, déplacement de la fenêtre au niveau de l'OS (le tremblement est un effet visuel dans l'interface Discord), Vencord et autres clients modifiés.

## Confidentialité

Aucune requête réseau, aucune collecte. Le contenu des messages est seulement comparé au mot-clé ; il n'est ni stocké ni journalisé. Seuls tes réglages sont enregistrés, localement, par BetterDiscord.

## Licence

Licence : à définir.
