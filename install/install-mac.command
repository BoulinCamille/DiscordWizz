#!/bin/bash
# Installe le plugin Wizz pour BetterDiscord (macOS). Ne ferme jamais Discord.

DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$DIR/Wizz.plugin.js"
BD="$HOME/Library/Application Support/BetterDiscord"
DEST="$BD/plugins"

echo
echo "=== Installation de Wizz ==="
echo

attendre() {
  echo
  read -n 1 -s -r -p "Appuie sur une touche pour fermer cette fenêtre..." || true
  echo
}

fin_erreur() {
  attendre
  exit 1
}

if [ ! -f "$SRC" ]; then
  echo "ERREUR : le fichier Wizz.plugin.js est introuvable."
  echo "Il doit se trouver dans le même dossier que ce script :"
  echo "  $DIR"
  echo "Dézippe d'abord tout le contenu de l'archive, puis relance ce fichier."
  fin_erreur
fi

if [ ! -d "$BD" ]; then
  echo "BetterDiscord n'est pas installé."
  echo "Installe-le d'abord depuis https://betterdiscord.app puis relance ce fichier."
  echo "Rien n'a été copié."
  fin_erreur
fi

if ! mkdir -p "$DEST"; then
  echo "ERREUR : impossible de créer le dossier :"
  echo "  $DEST"
  fin_erreur
fi

if ! cp -f "$SRC" "$DEST/Wizz.plugin.js"; then
  echo "ERREUR : la copie a échoué."
  fin_erreur
fi

if [ ! -f "$DEST/Wizz.plugin.js" ] || ! cmp -s "$SRC" "$DEST/Wizz.plugin.js"; then
  echo "ERREUR : le fichier copié est absent ou différent de l'original. Relance l'installation."
  fin_erreur
fi

echo "Wizz installé. Recharge Discord avec Cmd+R, puis active Wizz dans Réglages utilisateur > Plugins."
echo
echo "Fichier installé : $DEST/Wizz.plugin.js"
echo "(Discord n'a pas été fermé : s'il est ouvert, recharge-le simplement avec Cmd+R.)"
attendre
exit 0
