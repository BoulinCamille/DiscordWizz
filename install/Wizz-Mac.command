#!/bin/bash
# Wizz - lanceur macOS (double-clic). bash 3.2, UTF-8, fins de ligne LF.
#
# Affiche des boîtes de dialogue natives (osascript) : choix Installer / Désinstaller / Annuler, confirmation
# explicite (la désinstallation montre d'abord son plan en lecture seule), puis lance le moteur
# (wizz-mac-install.sh ou wizz-mac-uninstall.sh --yes) dans le Terminal, avec un journal, et affiche le résultat.
# Si osascript est absent ou échoue : repli en mode texte (menu 1/2/3 dans le Terminal).
#
# Variables : WIZZ_NO_DIALOGS=1 (force le mode texte), WIZZ_NO_PAUSE=1 (pas de pause finale).
# Code de sortie : celui du moteur (0 succès, 1 échec, 2 partiel, 130/143/129 interrompu) ; 0 si tu annules ; 1 si un fichier manque.
# Ctrl+C pendant l'exécution : le moteur remet les choses en ordre, son rapport arrive dans le Terminal ET dans le journal,
# puis le lanceur affiche quand même la boîte de résultat et la pause finale.

cd "$(dirname "$0")" || { echo "ERREUR : impossible d'ouvrir le dossier du script."; exit 1; }
DIR=$(pwd)
INSTALL="$DIR/wizz-mac-install.sh"
UNINSTALL="$DIR/wizz-mac-uninstall.sh"
PLUGIN="$DIR/Wizz.plugin.js"
TITLE="Wizz"
DIALOGS_OK=1
LOG=""
ERRF=""

cleanup() {
  if [ -n "$ERRF" ] && [ -f "$ERRF" ]; then rm -f "$ERRF" 2>/dev/null; fi
}
trap cleanup EXIT

tmpbase() {
  local b=${TMPDIR:-/tmp}
  while [ "${#b}" -gt 1 ] && [ "${b%/}" != "$b" ]; do b=${b%/}; done
  printf '%s' "$b"
}

# Fichier d'erreurs d'osascript, créé UNE fois ici (pas dans une substitution de commande : la variable serait perdue).
ERRF=$(mktemp "$(tmpbase)/wizz-mac-dlg.XXXXXX" 2>/dev/null) || { ERRF=""; DIALOGS_OK=0; }

pause_end() {
  if [ "${WIZZ_NO_PAUSE:-}" = "1" ]; then return 0; fi
  echo
  read -n 1 -s -r -p "Appuie sur une touche pour fermer cette fenêtre..." || true
  echo
}

use_dialogs() {
  [ "${WIZZ_NO_DIALOGS:-}" != "1" ] && [ "$DIALOGS_OK" = "1" ] && command -v osascript >/dev/null 2>&1
}

# dialog3 <texte> <icône note|caution|stop> <bouton1> <bouton2> <bouton3> <bouton par défaut>
# Affiche le nom du bouton choisi. Renvoie 0, 1 (annulé) ou 2 (osascript en échec).
dialog3() {
  local out rc
  [ -n "$ERRF" ] || return 2
  out=$(osascript -e 'on run argv' \
    -e "set r to display dialog (item 1 of argv) with title (item 7 of argv) buttons {item 3 of argv, item 4 of argv, item 5 of argv} default button (item 6 of argv) cancel button (item 3 of argv) with icon $2" \
    -e 'return button returned of r' \
    -e 'end run' "$1" "$2" "$3" "$4" "$5" "$6" "$TITLE" 2>"$ERRF")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    if grep -q -- '-128' "$ERRF" 2>/dev/null; then return 1; fi
    return 2
  fi
  printf '%s\n' "$out"
  return 0
}

# dialog2 <texte> <icône> <bouton annuler> <bouton OK>
dialog2() {
  local out rc
  [ -n "$ERRF" ] || return 2
  out=$(osascript -e 'on run argv' \
    -e "set r to display dialog (item 1 of argv) with title (item 5 of argv) buttons {item 3 of argv, item 4 of argv} default button (item 4 of argv) cancel button (item 3 of argv) with icon $2" \
    -e 'return button returned of r' \
    -e 'end run' "$1" "$2" "$3" "$4" "$TITLE" 2>"$ERRF")
  rc=$?
  if [ "$rc" -ne 0 ]; then
    if grep -q -- '-128' "$ERRF" 2>/dev/null; then return 1; fi
    return 2
  fi
  printf '%s\n' "$out"
  return 0
}

# info <texte> <icône> : boîte d'information avec un seul bouton (sans effet si les dialogues sont indisponibles)
info() {
  use_dialogs || return 0
  dialog2 "$1" "$2" "Fermer" "OK" >/dev/null 2>&1 || true
}

fail_missing() {
  echo "ERREUR : $1"
  echo "Dézippe TOUT le contenu de l'archive dans un même dossier, puis relance ce fichier."
  info "$1"$'\n\n'"Dézippe TOUT le contenu de l'archive dans un même dossier, puis relance Wizz-Mac.command." stop
  pause_end
  exit 1
}

echo
echo "=== Wizz pour macOS ==="
echo

[ -f "$INSTALL" ] || fail_missing "Le moteur d'installation (wizz-mac-install.sh) est introuvable dans : $DIR"
[ -f "$UNINSTALL" ] || fail_missing "Le moteur de désinstallation (wizz-mac-uninstall.sh) est introuvable dans : $DIR"
[ -f "$PLUGIN" ] || fail_missing "Wizz.plugin.js est introuvable dans : $DIR"

# ---------- Choix de l'action ----------
ACTION=""
if use_dialogs; then
  choice=$(dialog3 "Que veux-tu faire ?"$'\n\n'"Installer : installe BetterDiscord si besoin (Discord est fermé puis relancé s'il tourne), puis le plugin Wizz."$'\n'"Désinstaller : retire Wizz et BetterDiscord (après un plan, et ta confirmation)." note "Annuler" "Désinstaller" "Installer" "Installer")
  rc=$?
  if [ "$rc" -eq 1 ]; then echo "Annulé : rien n'a été modifié."; pause_end; exit 0; fi
  if [ "$rc" -eq 2 ]; then
    DIALOGS_OK=0
    echo "(Les boîtes de dialogue ne sont pas disponibles : mode texte.)"
  else
    case "$choice" in
      I*) ACTION=install ;;
      D*) ACTION=uninstall ;;
      *) echo "Annulé : rien n'a été modifié."; pause_end; exit 0 ;;
    esac
  fi
fi
if [ -z "$ACTION" ]; then
  echo "Que veux-tu faire ?"
  echo "  1) Installer Wizz (installe BetterDiscord si besoin)"
  echo "  2) Désinstaller (Wizz + BetterDiscord)"
  echo "  3) Annuler"
  printf 'Ton choix (1, 2 ou 3) : '
  n=3
  read -r n || n=3
  case "$n" in
    1) ACTION=install ;;
    2) ACTION=uninstall ;;
    *) echo "Annulé : rien n'a été modifié."; pause_end; exit 0 ;;
  esac
fi

# ---------- Confirmation ----------
if [ "$ACTION" = "install" ]; then
  ENGINE=$INSTALL
  ARGS=()
  if use_dialogs; then
    dialog2 "Installer Wizz ?"$'\n\n'"Si BetterDiscord manque, il sera téléchargé (CLI officielle bdcli, vérifiée par SHA256) et installé. Discord sera fermé puis relancé s'il tourne."$'\n\n'"macOS peut demander la permission « Gestion des apps » pour le Terminal." caution "Annuler" "Installer" >/dev/null
    rc=$?
    if [ "$rc" -eq 1 ]; then echo "Annulé : rien n'a été modifié."; pause_end; exit 0; fi
    if [ "$rc" -eq 2 ]; then DIALOGS_OK=0; fi
  fi
  if ! use_dialogs; then
    echo
    echo "Wizz va être installé. Si BetterDiscord manque, il sera téléchargé et installé ; Discord sera fermé puis relancé s'il tourne."
    printf 'Continuer ? (o/N) : '
    a=""
    read -r a || a=""
    case "$a" in
      o|O|oui|OUI|Oui|y|Y|yes) ;;
      *) echo "Annulé : rien n'a été modifié."; pause_end; exit 0 ;;
    esac
  fi
  LOGNAME_PART=install
else
  ENGINE=$UNINSTALL
  ARGS=(--yes)
  echo
  echo "--- Plan de désinstallation (lecture seule) ---"
  PLAN=$(/bin/bash "$UNINSTALL" --plan-only 2>&1)
  prc=$?
  printf '%s\n' "$PLAN"
  echo "-----------------------------------------------"
  if [ "$prc" -ne 0 ]; then
    echo "ERREUR : le plan n'a pas pu être établi (code $prc). Rien n'a été modifié."
    info "Le plan de désinstallation n'a pas pu être établi."$'\n\n'"$(printf '%s\n' "$PLAN" | grep -v '^PLAN-' | tail -n 8)" stop
    pause_end
    exit 1
  fi
  PLAN_TEXT=$(printf '%s\n' "$PLAN" | grep -v '^PLAN-')
  if printf '%s\n' "$PLAN" | grep -q '^PLAN-NOTHING=1' && printf '%s\n' "$PLAN" | grep -q '^PLAN-OTHERUSE=0'; then
    echo "Rien à désinstaller : Discord est déjà dans son état d'origine et Wizz est absent."
    info "Rien à désinstaller : Discord est déjà dans son état d'origine et Wizz est absent." note
    pause_end
    exit 0
  fi
  WARN=""
  if ! printf '%s\n' "$PLAN" | grep -q '^PLAN-OTHERS=$'; then
    WARN=$'\n\n'"ATTENTION : d'autres plugins ou thèmes existent : ils seront CONSERVÉS (BetterDiscord sera seulement retiré de Discord)."
  fi
  if ! printf '%s\n' "$PLAN" | grep -q '^PLAN-OTHERUSE=0'; then
    WARN="$WARN"$'\n\n'"ATTENTION : BetterDiscord semble utilisé ailleurs (autre canal ou installateur officiel) : le résultat sera « partiel »."
  fi
  if use_dialogs; then
    # Coupe à 1500 CARACTÈRES (jamais au milieu d'un caractère UTF-8 : pas de « head -c »). Repli : 20 lignes.
    SHORT=$(printf '%s\n' "$PLAN_TEXT" | /usr/bin/perl -CS -0777 -ne 'print substr($_, 0, 1500)' 2>/dev/null) || SHORT=""
    if [ -z "$SHORT" ]; then SHORT=$(printf '%s\n' "$PLAN_TEXT" | head -n 20); fi
    dialog2 "Désinstaller Wizz et BetterDiscord ?"$'\n\n'"$SHORT$WARN"$'\n\n'"Discord sera fermé puis relancé s'il tourne." caution "Annuler" "Désinstaller" >/dev/null
    rc=$?
    if [ "$rc" -eq 1 ]; then echo "Annulé : rien n'a été modifié."; pause_end; exit 0; fi
    if [ "$rc" -eq 2 ]; then DIALOGS_OK=0; fi
  fi
  if ! use_dialogs; then
    echo
    printf '%s\n' "$WARN" | sed '/^$/d'
    printf 'Pour désinstaller, tape OUI puis Entrée (tout autre texte annule) : '
    a=""
    read -r a || a=""
    a=$(printf '%s' "$a" | tr -d '[:space:]' | tr 'A-Z' 'a-z')
    if [ "$a" != "oui" ]; then echo "Annulé : rien n'a été modifié."; pause_end; exit 0; fi
  fi
  LOGNAME_PART=uninstall
fi

# ---------- Exécution (sortie affichée dans le Terminal ET journalisée) ----------
LOG="$(tmpbase)/wizz-mac-$LOGNAME_PART-$(date +%Y%m%d-%H%M%S).log"
echo
echo "Journal : $LOG"
# CTRL+C : le terminal envoie SIGINT à tout le groupe (lanceur, moteur ET tee). Sans précaution tee meurt, le rapport de
# remise en état du moteur part dans un tube sans lecteur et le lanceur meurt aussi. Donc :
#  - tee ignore INT et HUP (sous-shell « trap '' INT HUP; exec tee », l'ignorance survit à exec) ;
#  - le lanceur pose un trap NON VIDE (« : ») : il survit au SIGINT et affiche ensuite le résultat. Surtout PAS « trap '' INT » :
#    une disposition « ignoré » est héritée par le moteur, qui ne pourrait plus piéger SIGINT (un trap non vide, lui, est remis
#    à la valeur par défaut dans le moteur, qui peut donc le piéger et remettre Discord en état).
trap ':' INT
if [ "${#ARGS[@]}" -gt 0 ]; then
  /bin/bash "$ENGINE" "${ARGS[@]}" 2>&1 | (trap '' INT HUP; exec tee "$LOG")
else
  /bin/bash "$ENGINE" 2>&1 | (trap '' INT HUP; exec tee "$LOG")
fi
CODE=${PIPESTATUS[0]}
trap - INT

# ---------- Résultat ----------
echo
case "$CODE" in
  0)
    echo "Terminé."
    if [ "$ACTION" = "install" ]; then
      info "Terminé."$'\n\n'"Dans Discord : Paramètres > Plugins > vérifie que Wizz est actif (Cmd+R si le plugin n'apparaît pas)." note
    else
      info "Terminé : Wizz et BetterDiscord sont retirés."$'\n\n'"Relance Discord si besoin." note
    fi ;;
  2)
    REST=$(sed -n '/Désinstallation partielle/,$p' "$LOG" 2>/dev/null | grep '^  - ' | head -n 10)
    echo "Désinstallation PARTIELLE : voir la liste ci-dessus (reste à faire à la main)."
    info "Désinstallation partielle : Wizz est retiré, mais il reste à faire à la main :"$'\n\n'"$REST"$'\n\n'"Journal : $LOG" caution ;;
  130|143|129)
    echo "INTERROMPU (code $CODE) : le moteur a remis les choses en ordre (voir ci-dessus). Journal : $LOG"
    info "Interrompu (code $CODE)."$'\n\n'"Le détail est dans le journal :"$'\n'"$LOG" caution ;;
  *)
    echo "ÉCHEC (code $CODE). Journal : $LOG"
    info "Échec (code $CODE)."$'\n\n'"Le détail est dans le journal :"$'\n'"$LOG" stop
    if use_dialogs; then open "$LOG" >/dev/null 2>&1; fi ;;
esac
pause_end
exit "$CODE"
