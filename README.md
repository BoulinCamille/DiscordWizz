# Wizz

Plugin [BetterDiscord](https://betterdiscord.app) qui reproduit le « wizz » de MSN Messenger dans les messages privés Discord.

Quand un contact t'envoie le mot-clé (par défaut `[WIZZ]`) en message privé ou en groupe privé, l'interface Discord tremble pendant environ 0,8 s et un son est joué.

Tous les participants qui veulent envoyer ou recevoir des wizz ont besoin de BetterDiscord et de la **dernière version** du plugin : le bouton envoie le mot-clé accompagné d'une marque invisible, que seule la dernière version reconnaît (voir « Envoyer » et « Limites »).

## Installation

### 1. Installer BetterDiscord

- Télécharge l'installateur sur le site officiel, et uniquement là : <https://betterdiscord.app>.
- Ferme Discord pendant l'installation.
- Choisis la variante de Discord que tu utilises (Stable, PTB ou Canary).

### 2. Installer le plugin

#### Installation facile (double-clic)

Récupère `Wizz-installateur.zip` (généré par `node package.mjs`, dossier `release/`), dézippe-le, puis double-clique sur le script de ton système :

- Windows : `install-windows.bat`
- macOS : `install-mac.command`

Le script vérifie que BetterDiscord est installé (sinon il l'indique et ne copie rien), crée le dossier `plugins` si besoin, copie `Wizz.plugin.js` (en écrasant l'ancienne version), vérifie la copie, puis te rappelle de recharger Discord (Ctrl+R, Cmd+R sur Mac). Il ne ferme jamais Discord et ne touche à rien d'autre. En cas de blocage (SmartScreen, Gatekeeper), lis `LISEZ-MOI.txt` inclus dans le zip. Un lien direct vers le seul fichier du plugin est aussi produit : `release/Wizz.plugin.js`.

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
test/          smoke.mjs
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
