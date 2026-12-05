#!/bin/bash
# Wizz - désinstalleur macOS "tout retirer d'un coup" (bash 3.2 + outils BSD ; UTF-8, fins de ligne LF).
#
# Lancé par Wizz-Mac.command (ou directement dans le Terminal). Retire :
#   - BetterDiscord de Discord.app (stable) : si resources est "injecté", supprime Contents/Resources/app puis
#     renomme betterdiscord.app.asar en app.asar (jamais de suppression d'un .asar) ;
#   - le plugin Wizz (plugins/Wizz.plugin.js, et son fichier de réglages Wizz.config.json s'il existe) ;
#   - la clé "Wizz" de data/stable/plugins.json (comparaison EXACTE, sensible à la casse comme BetterDiscord : une clé
#     "wizz" est un autre plugin et reste ; les autres clés sont préservées) ;
#   - UNIQUEMENT data/betterdiscord.asar (le moteur de BetterDiscord), et les dossiers plugins/, themes/ et data/
#     s'ils sont vides, SEULEMENT s'il ne reste plus aucun autre plugin / thème, si aucun Discord n'est resté non
#     restauré ET si aucune autre installation de BetterDiscord n'est détectée.
# Il ne supprime JAMAIS les réglages de l'utilisateur (data/stable/*.json) : ils sont conservés et le script dit
# où. Il n'utilise PAS bdcli et n'accède PAS au réseau.
#
# AUTRES INSTALLATIONS (lecture seule) : "betterdiscord" (sans tenir compte de la casse) est cherché dans
# Contents/Resources/app/index.js et Contents/Resources/app.asar de Discord Canary, Discord PTB et Discord Development
# (et app/index.js d'un Discord.app non traité), dans betterdiscord.app.asar, ainsi que dans
# ~/Library/Application Support/discord*/*/modules/discord_desktop_core*/discord_desktop_core/index.js ; et les
# sous-dossiers de data/ autres que "stable" CONTENANT AU MOINS UN FICHIER ou un lien sont listés (les dossiers de
# canal vides créés par BetterDiscord sont ignorés). Si l'un d'eux compte : betterdiscord.asar et le dossier
# BetterDiscord sont CONSERVÉS et le résultat est "partiel" (code 2).
#
# DÉPENDANCE : /usr/bin/perl (ou perl du PATH) lit/écrit plugins.json. Sans perl, le plan dit « impossible de vérifier
# plugins.json (perl absent) » et la clé Wizz n'est pas retirée (retire-la à la main si elle existe) ; en mode test le script
# refuse de s'exécuter.
#
# INTERRUPTION : Ctrl+C / kill / fermeture du Terminal = sortie en code 130 (Discord est relancé s'il tournait, le verrou est
# libéré). Pendant la restauration d'un Discord.app (entre le renommage de app/ en app.wizz-old-XXXXXXXX et le renommage de
# betterdiscord.app.asar en app.asar : quelques millisecondes) INT, TERM et HUP sont masqués pour que la restauration aille
# au bout. ÉTAT RÉSIDUEL si le script est quand même tué de force (kill -9, coupure de courant) à cet instant : Contents/Resources
# contient app.wizz-old-XXXXXXXX et betterdiscord.app.asar mais ni app.asar ni app (Discord ne démarre pas). Réparation :
# renomme betterdiscord.app.asar en app.asar (sans rien supprimer), supprime le dossier app.wizz-old-XXXXXXXX (jamais un .asar),
# puis relance Discord. Relancé, ce script signale ce dossier dans son message « ÉTAT INCONNU ».
#
# Options :
#   --plan-only  affiche le plan (lecture seule, aucun effet de bord, aucun processus touché) puis des lignes
#                "PLAN-xxx=valeur" lisibles par le lanceur, et sort (code 0).
#   --yes        saute la confirmation (le lanceur la passe : il a déjà demandé confirmation). Sans --yes, le
#                script demande de taper OUI. WIZZ_NO_PAUSE n'implique PAS la confirmation.
#
# Variables d'environnement de TEST (sans effet par défaut) : WIZZ_APPS_DIR, WIZZ_HOME, WIZZ_NO_PROCESS=1,
# WIZZ_NO_NETWORK=1, WIZZ_NO_PAUSE=1, WIZZ_LIB_ONLY=1, WIZZ_TEST_ALLOW_NONMAC=1 (voir wizz-mac-install.sh).
# GARDE-FOU (liste blanche) : WIZZ_APPS_DIR et WIZZ_HOME doivent être définis ENSEMBLE, ne jamais désigner le vrai
# /Applications, ~/Applications ou $HOME, et contenir le fichier marqueur ".wizz-fake-root".
#
# Code de sortie : 0 = succès (ou rien à faire), 1 = échec, annulation ou refus (Discord est quand même relancé
# s'il tournait), 2 = désinstallation PARTIELLE (rien d'irréparable, mais BetterDiscord peut rester actif quelque part).

set -u

WZ_SELF_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd) || WZ_SELF_DIR=""

# ---- BEGIN COMMON (bloc identique dans wizz-mac-install.sh et wizz-mac-uninstall.sh ; un test le compare) ----

WZ_TAB=$'\t'
WZ_TEST_MODE=0
WZ_APPS_ROOT1=""
WZ_APPS_ROOT2=""
WZ_HOME=""
WZ_BD=""
WZ_APP=""
WZ_RES=""
WZ_TICK=1
WZ_QUIT_TICKS=15
WZ_BDCLI_TICKS=180
WZ_TMPWORK=""
WZ_EXTRA_ROOT=""
WZ_LOCKDIR=""
WZ_LOCK_HELD=0
WZ_MATCHED_ROOT=""
WZ_DISCORD_WAS_RUNNING=0
WZ_DISCORD_RESTARTED=0
WZ_RELAUNCH_APP=""
WZ_JSON_STATUS=""
WZ_JSON_MSG=""
SC_ITEMS=""
WZ_PERL=/usr/bin/perl
if [ ! -x "$WZ_PERL" ]; then WZ_PERL=$(command -v perl 2>/dev/null || true); fi

say() { printf '%s\n' "$*"; }

# Ajoute une ligne a une variable multi-lignes (jamais de tableau vide : bash 3.2 + set -u).
wz_append() {
  local _cur="${!1}"
  if [ -z "$_cur" ]; then printf -v "$1" '%s' "$2"; else printf -v "$1" '%s\n%s' "$_cur" "$2"; fi
}

wz_count_lines() {
  if [ -z "${1-}" ]; then printf '0'; return 0; fi
  printf '%s\n' "$1" | wc -l | tr -d ' '
}

# Retire les "/" de fin (sans jamais vider "/").
wz_strip_slash() {
  local p=${1-}
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do p=${p%/}; done
  printf '%s' "$p"
}

# Chemin absolu, sans segment vide, "." ni "..".
wz_is_clean_abs() {
  case "${1-}" in
    /?*) ;;
    *) return 1 ;;
  esac
  case "$1" in
    *//*|*/./*|*/../*|*/.|*/..) return 1 ;;
  esac
  return 0
}

wz_real_home() {
  [ -n "$WZ_PERL" ] || return 0
  "$WZ_PERL" -e 'my @p = getpwuid($<); print defined $p[7] ? $p[7] : ""' 2>/dev/null
}

wz_phys() {
  ( cd "$1" 2>/dev/null && pwd -P )
}

wz_is_marked_root() {
  [ -n "${1-}" ] && [ -f "$1/.wizz-fake-root" ] && [ ! -L "$1/.wizz-fake-root" ]
}

# ---------- Garde-fous d'environnement ----------
# $1 = install | uninstall. Renvoie 0 si on peut continuer, 1 sinon (message deja affiche, rien n'a ete touche).
wz_init_env() {
  local kind=${1-install}
  WZ_TEST_MODE=0
  if [ -n "${WIZZ_APPS_DIR:-}" ] || [ -n "${WIZZ_HOME:-}" ] || [ -n "${WIZZ_BDCLI_PATH:-}" ]; then WZ_TEST_MODE=1; fi

  if [ "$(id -u)" = "0" ]; then
    say "ERREUR : ce programme est lancé en administrateur (root)."
    say "BetterDiscord se trouve dans ton profil utilisateur normal. Relance-le sans sudo."
    return 1
  fi

  if [ "$(uname -s)" != "Darwin" ]; then
    if [ "${WIZZ_TEST_ALLOW_NONMAC:-}" = "1" ] && [ "$WZ_TEST_MODE" = "1" ]; then
      :
    else
      say "ERREUR : ce programme est réservé à macOS (système détecté : $(uname -s)). Rien n'a été touché."
      return 1
    fi
  fi

  if [ "$WZ_TEST_MODE" = "1" ]; then
    local hasA=0 hasH=0 hasB=0
    [ -n "${WIZZ_APPS_DIR:-}" ] && hasA=1
    [ -n "${WIZZ_HOME:-}" ] && hasH=1
    [ -n "${WIZZ_BDCLI_PATH:-}" ] && hasB=1
    if [ "$hasA" = 0 ] || [ "$hasH" = 0 ]; then
      say "Mode test incohérent : WIZZ_APPS_DIR et WIZZ_HOME doivent être définis ENSEMBLE. Abandon, rien n'a été touché."
      return 1
    fi
    if [ "$kind" = "install" ] && [ "$hasB" = 0 ]; then
      say "Mode test incohérent : WIZZ_APPS_DIR / WIZZ_HOME sans WIZZ_BDCLI_PATH (le vrai bdcli pourrait être téléchargé et lancé). Abandon, rien n'a été touché."
      return 1
    fi
    if ! wz_is_clean_abs "$WIZZ_APPS_DIR" || ! wz_is_clean_abs "$WIZZ_HOME"; then
      say "Mode test refusé : WIZZ_APPS_DIR et WIZZ_HOME doivent être des chemins absolus sans « .. ». Abandon, rien n'a été touché."
      return 1
    fi
    local apps home realhome a_norm h_norm
    apps=$(wz_strip_slash "$WIZZ_APPS_DIR")
    home=$(wz_strip_slash "$WIZZ_HOME")
    realhome=$(wz_strip_slash "$(wz_real_home)")
    a_norm=$(wz_phys "$apps" || true)
    h_norm=$(wz_phys "$home" || true)
    if [ "$apps" = "/" ] || [ "$home" = "/" ] || [ "$apps" = "/Applications" ] || [ "$a_norm" = "/Applications" ]; then
      say "Mode test refusé : WIZZ_APPS_DIR désigne le VRAI dossier des applications (donc le vrai Discord). Abandon, rien n'a été touché."
      return 1
    fi
    if [ -z "$realhome" ]; then
      say "Mode test refusé : le vrai dossier personnel est introuvable (perl absent ?) : le garde-fou ne peut pas vérifier que WIZZ_HOME/WIZZ_APPS_DIR sont factices. Abandon, rien n'a été touché."
      return 1
    fi
    if [ -n "$realhome" ]; then
      if [ "$apps" = "$realhome/Applications" ] || [ "$a_norm" = "$realhome/Applications" ]; then
        say "Mode test refusé : WIZZ_APPS_DIR désigne le VRAI dossier ~/Applications (donc le vrai Discord). Abandon, rien n'a été touché."
        return 1
      fi
      if [ "$home" = "$realhome" ] || [ "$h_norm" = "$realhome" ]; then
        say "Mode test refusé : WIZZ_HOME désigne le VRAI dossier personnel (donc le vrai BetterDiscord). Abandon, rien n'a été touché."
        return 1
      fi
    fi
    if ! wz_is_marked_root "$apps"; then
      say "Mode test refusé : WIZZ_APPS_DIR ne contient pas le fichier marqueur .wizz-fake-root (seuls les dossiers factices du harnais de test sont acceptés). Abandon, rien n'a été touché."
      return 1
    fi
    if ! wz_is_marked_root "$home"; then
      say "Mode test refusé : WIZZ_HOME ne contient pas le fichier marqueur .wizz-fake-root (seuls les dossiers factices du harnais de test sont acceptés). Abandon, rien n'a été touché."
      return 1
    fi
    WZ_APPS_ROOT1=$apps
    WZ_APPS_ROOT2=""
    WZ_HOME=$home
    # Réglages de vitesse : honorés UNIQUEMENT en mode test.
    case "${WIZZ_TICK:-}" in 0.1|0.2|0.5|1) WZ_TICK=$WIZZ_TICK ;; esac
    case "${WIZZ_QUIT_TICKS:-}" in ''|*[!0-9]*) ;; *) WZ_QUIT_TICKS=$WIZZ_QUIT_TICKS ;; esac
    case "${WIZZ_BDCLI_TICKS:-}" in ''|*[!0-9]*) ;; *) WZ_BDCLI_TICKS=$WIZZ_BDCLI_TICKS ;; esac
  else
    local h=${HOME:-}
    if ! wz_is_clean_abs "$h" || [ "$h" = "/" ] || [ ! -d "$h" ]; then
      say "ERREUR : le dossier personnel (\$HOME) est introuvable ou invalide. Rien n'a été touché."
      return 1
    fi
    h=$(wz_strip_slash "$h")
    WZ_APPS_ROOT1="/Applications"
    WZ_APPS_ROOT2="$h/Applications"
    WZ_HOME=$h
  fi
  WZ_BD="$WZ_HOME/Library/Application Support/BetterDiscord"
  return 0
}

# ---------- Suppression récursive gardée (SEULE façon de supprimer un arbre) ----------
# Accepte uniquement :
#   - le dossier de travail temporaire de cette exécution (wizz-mac.XXXXXX) et son contenu ;
#   - <dossier des applications>/Discord[ Canary| PTB| Development].app/Contents/Resources/app  (ou app.wizz-old-XXXXXXXX) ;
#   - (harnais de test seulement) la racine enregistrée par wz_register_extra_root et son contenu.
# L'arbre BetterDiscord n'est PLUS dans la liste blanche : son nettoyage se fait par rm -f / rmdir, jamais récursivement.
# Refuse : chemin vide, "/", $HOME, chemin relatif ou avec "..", lien symbolique (lui-même ou un parent
# sous la racine), élément qui n'est pas un dossier, tout chemin hors de ces racines.
# Renvoie 0 (supprimé ou déjà absent), 1 (refusé ou échec).
wz_safe_rm_tree() {
  local p=${1-}
  if [ -z "$p" ]; then say "safe_rm_tree : chemin vide refusé." >&2; return 1; fi
  if ! wz_is_clean_abs "$p"; then say "safe_rm_tree : chemin non absolu ou avec « .. » refusé : $p" >&2; return 1; fi
  p=$(wz_strip_slash "$p")
  if [ "$p" = "/" ]; then say "safe_rm_tree : « / » refusé." >&2; return 1; fi
  local h
  for h in "${HOME:-}" "${WZ_HOME:-}" "$(wz_real_home)"; do
    if [ -n "$h" ] && [ "$p" = "$(wz_strip_slash "$h")" ]; then say "safe_rm_tree : dossier personnel refusé : $p" >&2; return 1; fi
  done
  if [ -L "$p" ]; then say "safe_rm_tree : lien symbolique refusé : $p" >&2; return 1; fi
  if [ ! -e "$p" ]; then return 0; fi
  if [ ! -d "$p" ]; then say "safe_rm_tree : ce n'est pas un dossier, refusé : $p" >&2; return 1; fi
  if ! wz_path_allowed "$p"; then say "safe_rm_tree : hors des racines autorisées, refusé : $p" >&2; return 1; fi
  if ! wz_no_symlink_below "$WZ_MATCHED_ROOT" "$p"; then say "safe_rm_tree : un parent est un lien symbolique, refusé : $p" >&2; return 1; fi
  rm -rf -- "$p"
}

wz_path_allowed() {
  local p=$1 root rest name tail
  WZ_MATCHED_ROOT=""
  if [ -n "$WZ_TMPWORK" ]; then
    case "${WZ_TMPWORK##*/}" in
      wizz-mac.?*)
        case "$p" in
          "$WZ_TMPWORK"|"$WZ_TMPWORK"/*) WZ_MATCHED_ROOT=$WZ_TMPWORK; return 0 ;;
        esac ;;
    esac
  fi
  if [ -n "$WZ_EXTRA_ROOT" ]; then
    case "$p" in
      "$WZ_EXTRA_ROOT"|"$WZ_EXTRA_ROOT"/*) WZ_MATCHED_ROOT=$WZ_EXTRA_ROOT; return 0 ;;
    esac
  fi
  for root in "$WZ_APPS_ROOT1" "$WZ_APPS_ROOT2"; do
    [ -n "$root" ] || continue
    case "$p" in
      "$root"/?*)
        rest=${p#"$root"/}
        name=${rest%%/*}
        tail=${rest#*/}
        if [ "$tail" != "$rest" ]; then
          case "$name" in
            "Discord.app"|"Discord Canary.app"|"Discord PTB.app"|"Discord Development.app")
              case "$tail" in
                Contents/Resources/app|Contents/Resources/app.wizz-old-????????) WZ_MATCHED_ROOT=$root; return 0 ;;
              esac ;;
          esac
        fi ;;
    esac
  done
  return 1
}

# Aucun lien symbolique entre la racine (exclue) et le chemin (inclus).
wz_no_symlink_below() {
  local root=$1 p=$2 cur rest comp
  [ -n "$root" ] || return 1
  cur=$root
  rest=${p#"$root"}
  rest=${rest#/}
  while [ -n "$rest" ]; do
    comp=${rest%%/*}
    cur="$cur/$comp"
    if [ -L "$cur" ]; then return 1; fi
    case "$rest" in
      */*) rest=${rest#*/} ;;
      *) rest="" ;;
    esac
  done
  return 0
}

# Réservé au harnais de test : enregistre une racine supplémentaire (marqueur .wizz-test-root obligatoire).
wz_register_extra_root() {
  local r=${1-}
  [ "$WZ_TEST_MODE" = "1" ] || return 1
  wz_is_clean_abs "$r" || return 1
  [ -d "$r" ] && [ ! -L "$r" ] || return 1
  [ -f "$r/.wizz-test-root" ] || return 1
  WZ_EXTRA_ROOT=$(wz_strip_slash "$r")
  return 0
}

# ---------- Dossier de travail temporaire ----------
wz_make_work() {
  local base=${TMPDIR:-/tmp}
  base=$(wz_strip_slash "$base")
  WZ_TMPWORK=""
  local d
  d=$(mktemp -d "$base/wizz-mac.XXXXXX") || return 1
  if [ -z "$d" ] || ! wz_is_clean_abs "$d" || [ -L "$d" ] || [ ! -d "$d" ]; then return 1; fi
  case "${d##*/}" in wizz-mac.?*) ;; *) return 1 ;; esac
  chmod 700 "$d" 2>/dev/null || true
  WZ_TMPWORK=$d
  return 0
}

wz_cleanup_work() {
  [ -n "$WZ_TMPWORK" ] || return 0
  local d=$WZ_TMPWORK
  wz_safe_rm_tree "$d" || say "Avertissement : le dossier temporaire n'a pas pu être supprimé : $d"
  WZ_TMPWORK=""
}

# ---------- Verrou exclusif (commun à l'installateur et au désinstalleur) ----------
# Le détenteur est reconnu à son pid ET à sa ligne de commande (ps -p <pid> -o command=) : elle doit contenir
# « wizz-mac » (sinon le pid a été réattribué à un autre programme : verrou périmé). Si ps ne répond rien alors
# que le pid vit, on le considère comme détenteur (prudence). Un verrou périmé est repris ATOMIQUEMENT : le
# dossier est d'abord renommé (mv) en wizz-mac-installer.lock.stale.<pid>, puis un verrou neuf est créé.
# 0 = verrou pris ; 1 = déjà pris par un processus vivant ; 2 = erreur.
wz_lock_holder_alive() {
  local pid=$1 cmd
  kill -0 "$pid" 2>/dev/null || return 1
  cmd=$(ps -p "$pid" -o command= 2>/dev/null) || cmd=""
  if [ -z "$cmd" ]; then return 0; fi
  case "$cmd" in *wizz-mac*) return 0 ;; esac
  return 1
}

wz_lock_enter() {
  local base=${TMPDIR:-/tmp}
  base=$(wz_strip_slash "$base")
  WZ_LOCKDIR="$base/wizz-mac-installer.lock"
  local try=0 pid seen stale
  while [ "$try" -lt 3 ]; do
    if mkdir "$WZ_LOCKDIR" 2>/dev/null; then
      if printf '%s\n' "$$" > "$WZ_LOCKDIR/pid" 2>/dev/null; then WZ_LOCK_HELD=1; return 0; fi
      rmdir "$WZ_LOCKDIR" 2>/dev/null || true
      return 2
    fi
    if [ -L "$WZ_LOCKDIR" ]; then
      say "ERREUR : le verrou $WZ_LOCKDIR est un lien symbolique : refusé (je ne le suis jamais). Supprime ce lien à la main, puis relance."
      return 2
    fi
    if [ ! -d "$WZ_LOCKDIR" ]; then return 2; fi
    pid=""
    if [ -f "$WZ_LOCKDIR/pid" ]; then read -r pid < "$WZ_LOCKDIR/pid" || true; fi
    if [ -z "$pid" ]; then
      # le détenteur vient peut-être de créer le dossier : on lui laisse un instant
      sleep "$WZ_TICK"
      if [ -f "$WZ_LOCKDIR/pid" ]; then read -r pid < "$WZ_LOCKDIR/pid" || true; fi
    fi
    case "$pid" in
      ''|*[!0-9]*) pid="" ;;
    esac
    if [ -n "$pid" ] && wz_lock_holder_alive "$pid"; then return 1; fi
    # verrou périmé : reprise atomique (renommage du dossier de verrou), puis on réessaie
    seen=$pid
    stale="$WZ_LOCKDIR.stale.$$"
    # un reste portant déjà ce nom (pid réattribué après un plantage) : sans cela mv déplacerait le verrou DANS ce dossier
    if [ -e "$stale" ] || [ -L "$stale" ]; then
      if [ -L "$stale" ]; then
        rm -f "$stale" 2>/dev/null || true
      else
        rm -f "$stale/pid" 2>/dev/null || true
        rmdir "$stale" 2>/dev/null || true
      fi
      if [ -e "$stale" ] || [ -L "$stale" ]; then
        say "ERREUR : un reste d'ancien verrou ne peut pas être supprimé automatiquement : $stale (supprime-le à la main, puis relance)."
        return 2
      fi
    fi
    if mv "$WZ_LOCKDIR" "$stale" 2>/dev/null; then
      pid=""
      if [ -f "$stale/pid" ]; then read -r pid < "$stale/pid" || true; fi
      case "$pid" in ''|*[!0-9]*) pid="" ;; esac
      if [ "$pid" != "$seen" ]; then
        # ce n'était pas le verrou périmé observé : un autre processus venait d'en créer un neuf. On le remet.
        if mv "$stale" "$WZ_LOCKDIR" 2>/dev/null; then return 1; fi
        return 2
      fi
      rm -f "$stale/pid" 2>/dev/null || true
      rmdir "$stale" 2>/dev/null || true
    fi
    try=$((try + 1))
  done
  return 2
}

wz_lock_exit() {
  [ "$WZ_LOCK_HELD" = "1" ] || return 0
  local pid=""
  if [ -f "$WZ_LOCKDIR/pid" ]; then read -r pid < "$WZ_LOCKDIR/pid" || true; fi
  if [ "$pid" = "$$" ]; then
    rm -f "$WZ_LOCKDIR/pid" 2>/dev/null || true
    rmdir "$WZ_LOCKDIR" 2>/dev/null || true
  fi
  WZ_LOCK_HELD=0
}

# ---------- Outils fichiers ----------
wz_sha256() {
  local out=""
  if command -v shasum >/dev/null 2>&1; then
    out=$(shasum -a 256 "$1" 2>/dev/null) || return 1
  elif command -v sha256sum >/dev/null 2>&1; then
    out=$(sha256sum "$1" 2>/dev/null) || return 1
  else
    return 1
  fi
  printf '%s' "${out%% *}"
}

wz_size() {
  local n
  n=$(wc -c < "$1" 2>/dev/null) || return 1
  printf '%s' "$((n + 0))"
}

# Test d'écriture : crée puis supprime un fichier sonde dans le dossier.
wz_dir_writable() {
  local probe="$1/.wizz-write-test-$$-$RANDOM"
  if ( printf 'x' > "$probe" ) 2>/dev/null; then
    rm -f "$probe" 2>/dev/null || true
    return 0
  fi
  rm -f "$probe" 2>/dev/null || true
  return 1
}

say_write_denied() {
  say "ERREUR : impossible d'écrire dans le dossier de Discord :"
  say "  $1"
  say "Deux causes possibles :"
  say "  1) macOS bloque la modification des applications (permission « Gestion des apps »)."
  say "     À faire : Réglages Système > Confidentialité et sécurité > Gestion des apps > autorise l'application Terminal"
  say "     (ajoute-la avec le bouton + si elle n'est pas dans la liste), puis RELANCE le Terminal et ce programme."
  say "     Aucun script ne peut accorder cette permission à ta place."
  say "  2) ce Discord.app appartient à un autre compte ou à un administrateur (il l'a installé) : ton compte ne peut pas le modifier."
  say "     À faire : réinstalle Discord depuis discord.com avec TON compte (ou fais-t'en donner la propriété), puis relance."
  say "Discord n'a pas été fermé ni modifié."
}

# Lit un fichier (2 Mo max) : yes / no / unreadable pour "betterdiscord" (sans tenir compte de la casse).
wz_bd_mention() {
  local f=$1
  if [ ! -f "$f" ]; then printf 'no'; return 0; fi
  if [ ! -r "$f" ]; then printf 'unreadable'; return 0; fi
  if head -c 2097152 "$f" 2>/dev/null | LC_ALL=C grep -qai 'betterdiscord'; then printf 'yes'; else printf 'no'; fi
}

wz_in_lines() {
  [ -n "${1-}" ] || return 1
  printf '%s\n' "$1" | grep -Fxq -- "$2"
}

# ---------- Autres installations de BetterDiscord (lecture seule) ----------
# $1 = dossiers Resources à ignorer (un par ligne : ceux qu'on restaure déjà, ou déjà signalés comme inconnus).
# Remplit SC_ITEMS (une phrase par ligne).
wz_scan_injections() {
  local skip=${1-} ch root app res v f base
  SC_ITEMS=""
  for ch in "Discord Canary.app" "Discord PTB.app" "Discord Development.app" "Discord.app"; do
    for root in "$WZ_APPS_ROOT1" "$WZ_APPS_ROOT2"; do
      [ -n "$root" ] || continue
      app="$root/$ch"
      [ -d "$app" ] || continue
      res="$app/Contents/Resources"
      if wz_in_lines "$skip" "$res"; then continue; fi
      v=$(wz_bd_mention "$res/app/index.js")
      if [ "$v" = "yes" ]; then wz_append SC_ITEMS "BetterDiscord est aussi présent dans $res/app/index.js (autre installation : je n'y touche pas)"
      elif [ "$v" = "unreadable" ]; then wz_append SC_ITEMS "Fichier illisible, je ne peux pas vérifier s'il contient BetterDiscord : $res/app/index.js"; fi
      if [ -f "$res/betterdiscord.app.asar" ]; then
        wz_append SC_ITEMS "BetterDiscord est aussi présent dans $res/betterdiscord.app.asar (autre installation : je n'y touche pas)"
      fi
      if [ "$ch" != "Discord.app" ]; then
        v=$(wz_bd_mention "$res/app.asar")
        if [ "$v" = "yes" ]; then wz_append SC_ITEMS "BetterDiscord est aussi présent dans $res/app.asar (autre installation : je n'y touche pas)"
        elif [ "$v" = "unreadable" ]; then wz_append SC_ITEMS "Fichier illisible, je ne peux pas vérifier s'il contient BetterDiscord : $res/app.asar"; fi
      fi
    done
  done
  # Injection de l'installateur officiel : modules/discord_desktop_core*/discord_desktop_core/index.js
  base="$WZ_HOME/Library/Application Support"
  for ch in discord discordcanary discordptb discorddevelopment; do
    for f in "$base/$ch"/*/modules/discord_desktop_core*/discord_desktop_core/index.js; do
      [ -f "$f" ] || continue
      v=$(wz_bd_mention "$f")
      if [ "$v" = "yes" ]; then wz_append SC_ITEMS "BetterDiscord est aussi présent dans $f (autre installation : je n'y touche pas)"
      elif [ "$v" = "unreadable" ]; then wz_append SC_ITEMS "Fichier illisible, je ne peux pas vérifier s'il contient BetterDiscord : $f"; fi
    done
  done
  return 0
}

# Inventaire d'un arbre : une ligne "relatif<TAB>type<TAB>taille<TAB>sha256" par élément (type d, f ou l).
# Ne descend jamais dans un lien. $2 = "hash" : calcule le SHA256 des plugins, thèmes, betterdiscord.asar et plugins.json.
# Si find échoue (dossier illisible...) : message sur la sortie d'erreur et code 1 (jamais d'inventaire incomplet en silence).
wz_inventory() {
  local root=$1 hm=${2-} p rel kind size sha list rc
  [ -d "$root" ] || return 0
  list=$(find "$root" -print 2>&1)
  rc=$?
  if [ "$rc" -ne 0 ]; then
    say "Lecture impossible de $root (find a échoué, code $rc) : $(printf '%s\n' "$list" | grep "^find" | head -n 2 | tr '\n' ' ')" >&2
    return 1
  fi
  printf '%s\n' "$list" | LC_ALL=C sort | while IFS= read -r p; do
    [ "$p" = "$root" ] && continue
    rel=${p#"$root"/}
    if [ -L "$p" ]; then kind=l; size=-1
    elif [ -d "$p" ]; then kind=d; size=-1
    else kind=f; size=$(wz_size "$p" || printf '%s' '-1')
    fi
    sha=""
    if [ "$kind" = "f" ] && [ -n "$hm" ]; then
      case "$rel" in
        plugins/*|themes/*|data/betterdiscord.asar|data/stable/plugins.json) sha=$(wz_sha256 "$p" || true) ;;
      esac
    fi
    printf '%s\t%s\t%s\t%s\n' "$rel" "$kind" "$size" "$sha"
  done
}

# Compare deux inventaires (avant, maintenant) : lignes MISSING / CHANGED / ADDED (+ type).
wz_inv_diff() {
  awk -F'\t' '
    FILENAME == ARGV[1] { k[$1] = $2; s[$1] = $3; h[$1] = $4; next }
    { seen[$1] = 1
      if (!($1 in k)) { print "ADDED\t" $1 "\t" $2; next }
      if (k[$1] != $2) { print "CHANGED\t" $1; next }
      if ($2 == "f") {
        if (s[$1] != $3) { print "CHANGED\t" $1 }
        else if (h[$1] != "" && h[$1] != $4) { print "CHANGED\t" $1 }
      } }
    END { for (x in k) if (!(x in seen)) print "MISSING\t" x }
  ' "$1" "$2"
}

# ---------- plugins.json (perl + JSON::PP, jamais python ni jq) ----------
# wz_json <fichier> <clé> <probe|add|remove> [liens à vérifier...] -> WZ_JSON_STATUS / WZ_JSON_MSG
# La clé est comparée de façon EXACTE (sensible à la casse, comme BetterDiscord : "wizz" et "Wizz" sont deux plugins).
#   probe : nofile | present | absent | unreadable | noperl
#   add   : added | already | unreadable | failed | link | noperl
#   remove: removed | absent | unreadable | failed | link | noperl
# "noperl" : perl est introuvable (ni /usr/bin/perl ni dans le PATH) : plugins.json n'est ni lu ni écrit.
IFS= read -r -d '' WZ_PERL_JSON <<'PERLEOF' || true
use strict; use warnings; use JSON::PP;
my ($file, $key, $mode, @links) = @ARGV;
$| = 1;
sub out { my ($s, $m) = @_; $m = '' unless defined $m; $m =~ s/[\r\n\t]+/ /g; print "$s\t$m\n"; exit 0; }
my $obj = {};
my $exists = 0;
if (-e $file || -l $file) {
  $exists = 1;
  out('unreadable', 'ce n\'est pas un fichier ordinaire') unless -f $file;
  open(my $fh, '<:raw', $file) or out('unreadable', "lecture impossible : $!");
  my $raw = do { local $/; <$fh> };
  close($fh);
  $raw = '' unless defined $raw;
  $raw =~ s/\A\xEF\xBB\xBF//;
  my $t = $raw;
  $t =~ s/\A\s+//; $t =~ s/\s+\z//;
  if ($t ne '') {
    out('unreadable', 'le fichier n\'est pas un objet JSON') unless substr($t, 0, 1) eq '{';
    my $d = eval { JSON::PP->new->utf8->decode($t) };
    out('unreadable', ($@ ? $@ : 'JSON invalide')) if $@ || ref($d) ne 'HASH';
    $obj = $d;
  }
}
my @hits = grep { $_ eq $key } keys %$obj;
if ($mode eq 'probe') {
  out('nofile', '') unless $exists;
  out(@hits ? 'present' : 'absent', '');
} elsif ($mode eq 'add') {
  out('already', '') if @hits;
  for my $l (@links, $file) { out('link', $l) if -l $l; }
  $obj->{$key} = JSON::PP::true;
} elsif ($mode eq 'remove') {
  out('absent', '') if !$exists || !@hits;
  for my $l (@links, $file) { out('link', $l) if -l $l; }
  delete $obj->{$_} for @hits;
} else {
  out('failed', 'mode inconnu');
}
my $tmp = $file . '.wizz-tmp-' . $$;
my $json = eval { JSON::PP->new->utf8->canonical->pretty->encode($obj) };
out('failed', ($@ ? $@ : 'encodage impossible')) unless defined $json;
open(my $o, '>:raw', $tmp) or out('failed', "écriture impossible : $!");
if (!(print {$o} $json)) { close($o); unlink $tmp; out('failed', 'écriture impossible'); }
if (!close($o)) { unlink $tmp; out('failed', 'fermeture impossible'); }
my $chk = eval {
  open(my $c, '<:raw', $tmp) or die "relecture impossible";
  my $x = do { local $/; <$c> };
  close($c);
  JSON::PP->new->utf8->decode($x);
};
if (!$chk || ref($chk) ne 'HASH') { unlink $tmp; out('failed', 'vérification : relecture impossible'); }
my $n = scalar(grep { $_ eq $key } keys %$chk);
if (($mode eq 'add' && $n != 1) || ($mode eq 'remove' && $n != 0)) { unlink $tmp; out('failed', 'vérification : contenu inattendu'); }
if (!rename($tmp, $file)) { my $e = "$!"; unlink $tmp; out('failed', "remplacement impossible : $e"); }
out($mode eq 'add' ? 'added' : 'removed', '');
PERLEOF

wz_json() {
  WZ_JSON_STATUS="noperl"
  WZ_JSON_MSG="perl introuvable"
  [ -n "$WZ_PERL" ] && [ -x "$WZ_PERL" ] || return 0
  WZ_JSON_STATUS="failed"
  WZ_JSON_MSG="perl indisponible"
  local out
  out=$("$WZ_PERL" -e "$WZ_PERL_JSON" -- "$@" 2>&1) || true
  out=$(printf '%s' "$out" | tail -n 1)
  WZ_JSON_STATUS=${out%%"$WZ_TAB"*}
  if [ "$WZ_JSON_STATUS" = "$out" ]; then WZ_JSON_MSG=$out; WZ_JSON_STATUS="failed"; else WZ_JSON_MSG=${out#*"$WZ_TAB"}; fi
}

# ---------- Processus Discord (uniquement ceux dont le chemin est sous le .app détecté) ----------
wz_discord_pids() {
  local app=$1
  [ "${WIZZ_NO_PROCESS:-}" = "1" ] && return 0
  [ -n "$app" ] || return 0
  ps -axww -o pid= -o command= 2>/dev/null | while IFS= read -r line; do
    line=${line#"${line%%[![:space:]]*}"}
    pid=${line%%[[:space:]]*}
    cmd=${line#*[[:space:]]}
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    [ "$pid" = "$$" ] && continue
    case "$cmd" in
      "$app"/Contents/*) printf '%s\n' "$pid" ;;
    esac
  done
}

wz_discord_running() {
  local n
  n=$(wz_discord_pids "$1" | wc -l | tr -d ' ')
  [ "${n:-0}" -gt 0 ]
}

# Appel de kill pour les processus Discord ; en mode test, un exécutable espion peut le remplacer.
wz_do_kill() {
  if [ "$WZ_TEST_MODE" = "1" ] && [ -n "${WIZZ_TEST_KILL_BIN:-}" ]; then
    "$WIZZ_TEST_KILL_BIN" "$@"
  else
    kill "$@"
  fi
}

# Ferme Discord proprement (osascript), puis en dernier recours kill ; attend au plus WZ_QUIT_TICKS.
# Renvoie 0 si plus aucun processus Discord sous ce .app, 1 sinon.
wz_stop_discord() {
  local app=$1 t=0 pid sent=0
  [ "${WIZZ_NO_PROCESS:-}" = "1" ] && return 0
  wz_discord_running "$app" || return 0
  osascript -e 'quit app "Discord"' >/dev/null 2>&1 &
  local osapid=$!
  local soft=$((WZ_QUIT_TICKS / 2))
  local hard=$(( (WZ_QUIT_TICKS * 3) / 4 ))
  while [ "$t" -lt "$WZ_QUIT_TICKS" ]; do
    wz_discord_running "$app" || break
    if [ "$t" -ge "$soft" ] && [ "$sent" -lt 1 ]; then
      for pid in $(wz_discord_pids "$app"); do wz_do_kill -TERM "$pid" 2>/dev/null || true; done
      sent=1
    fi
    if [ "$t" -ge "$hard" ] && [ "$sent" -lt 2 ]; then
      for pid in $(wz_discord_pids "$app"); do wz_do_kill -KILL "$pid" 2>/dev/null || true; done
      sent=2
    fi
    sleep "$WZ_TICK"
    t=$((t + 1))
  done
  kill "$osapid" 2>/dev/null || true
  wait "$osapid" 2>/dev/null || true
  if wz_discord_running "$app"; then return 1; fi
  return 0
}

wz_start_discord() {
  local app=$1
  [ "${WIZZ_NO_PROCESS:-}" = "1" ] && return 0
  if [ -z "$app" ]; then say "ATTENTION : Discord n'a pas pu être relancé automatiquement. Lance-le à la main."; return 0; fi
  say "Relance de Discord..."
  if ! open -a "$app" >/dev/null 2>&1; then
    say "ATTENTION : Discord n'a pas pu être relancé automatiquement. Lance-le à la main."
  fi
  return 0
}

# Relance Discord UNE seule fois, seulement s'il tournait au départ (idempotent ; appelé aussi par le trap).
wz_finalize_discord() {
  if [ "$WZ_DISCORD_WAS_RUNNING" = "1" ] && [ "$WZ_DISCORD_RESTARTED" = "0" ]; then
    WZ_DISCORD_RESTARTED=1
    wz_start_discord "$WZ_RELAUNCH_APP"
  fi
}

# ---------- Localisation de Discord stable ----------
# Remplit WZ_APP / WZ_RES avec le premier Discord.app stable qui a app.asar ou betterdiscord.app.asar.
wz_find_discord() {
  local root app res
  WZ_APP=""; WZ_RES=""
  for root in "$WZ_APPS_ROOT1" "$WZ_APPS_ROOT2"; do
    [ -n "$root" ] || continue
    app="$root/Discord.app"
    res="$app/Contents/Resources"
    if [ -d "$res" ] && { [ -f "$res/app.asar" ] || [ -f "$res/betterdiscord.app.asar" ]; }; then
      WZ_APP=$app; WZ_RES=$res
      return 0
    fi
  done
  return 1
}

# ---- END COMMON ----


WZ_OWN_FILES="Wizz.plugin.js Wizz.config.json"
WZ_STATE_KEY="Wizz"

# État d'un dossier Contents/Resources
RS_STATE=""
RS_REASON=""
RS_REPAIR=""
RS_SIZE=-1
# Analyse du dossier BetterDiscord
AN_EXISTS=0
AN_ERROR=""
AN_OTHERS=""
AN_ASAR=0
AN_DATA_OTHER=""
AN_STABLE=0
AN_EMPTYOWN=0
AN_ROOTEMPTY=0
AN_ELIGIBLE=0
# Plan
PL_N=0
PL_INJECTED=0
PL_UNKNOWN=0
PL_DISCORD_FOUND=0
PL_WIZZ=0
PL_WIZZ_CFG=0
PL_STATE_STATUS=""
PL_KEY=0
PL_OTHERS=""
PL_OTHERUSE=""
PL_REMAINING=""
PL_SETTINGS=""
PL_WARN=""
PL_NOTHING=0
PL_BDWORK=0
# Résultat
R_REMOVED=""
R_KEPT=""
R_WARN=""
R_FAIL=""
R_PARTIAL=""
RM_RESULT=""
WZ_LEFTOVER=""
OU_ITEMS=""

wz_add_failure() { wz_append R_FAIL "$1$WZ_TAB$2"; }

wz_add_partial() {
  if ! wz_in_lines "$R_PARTIAL" "$1"; then wz_append R_PARTIAL "$1"; fi
}

# "betterdiscord" (sans tenir compte de la casse) dans un fichier : 0 si oui.
wz_mentions_bd() { [ "$(wz_bd_mention "$1")" = "yes" ]; }

# LISTE BLANCHE EXACTE du contenu de Contents/Resources/app écrit par BetterDiscord : index.js et package.json
# (fichiers ordinaires), rien d'autre. Tout autre contenu (autre nom, sous-dossier, lien) -> faux.
wz_injection_appdir_ok() {
  local inv rel kind rest
  inv=$(wz_inventory "$1" "") || return 1
  while IFS="$WZ_TAB" read -r rel kind rest; do
    [ -n "$rel" ] || continue
    [ "$kind" = "f" ] || return 1
    case "$rel" in
      index.js|package.json) ;;
      *) return 1 ;;
    esac
  done <<EOF
$inv
EOF
  return 0
}

# État d'un dossier Contents/Resources (LECTURE SEULE) :
#   injecte : app/index.js (mentionne BetterDiscord) + betterdiscord.app.asar, app.asar absent, et app/ ne contient
#             QUE index.js et package.json -> à restaurer
#   propre  : app.asar présent, ni betterdiscord.app.asar ni app/ -> rien à faire
#   vide    : ni app.asar, ni betterdiscord.app.asar, ni app/ -> rien à faire
#   inconnu : tout le reste -> on ne touche à rien, on prévient
#   absent  : pas de dossier Resources
# Ajoute à un état « inconnu » la mention des dossiers app.wizz-old-* (restes d'une désinstallation interrompue).
wz_res_state() {
  local old="" d
  wz_res_state_core "$1"
  if [ "$RS_STATE" = "inconnu" ]; then
    for d in "$1"/app.wizz-old-*; do
      if [ -e "$d" ] || [ -L "$d" ]; then wz_append old "$d"; fi
    done
    if [ -n "$old" ]; then
      RS_REASON="$RS_REASON. De plus un dossier résiduel app.wizz-old-* est présent (reste d'une désinstallation interrompue) : $(printf '%s\n' "$old" | paste -sd, - | sed 's/,/, /g')"
      RS_REPAIR="$RS_REPAIR Supprime ensuite à la main le(s) dossier(s) app.wizz-old-* (jamais un .asar)."
    fi
  fi
  return 0
}

wz_res_state_core() {
  local res=$1 appasar="$1/app.asar" bdasar="$1/betterdiscord.app.asar" appdir="$1/app" index="$1/app/index.js"
  local hasapp=0 hasbd=0 hasdir=0 p leave
  RS_STATE="absent"; RS_REASON=""; RS_REPAIR=""; RS_SIZE=-1
  if [ ! -d "$res" ] && [ ! -L "$res" ]; then RS_REASON="dossier Resources absent"; return 0; fi
  [ -f "$appasar" ] && hasapp=1
  [ -f "$bdasar" ] && hasbd=1
  if [ -e "$appdir" ] || [ -L "$appdir" ]; then hasdir=1; fi
  leave="Je ne touche à rien dans $res. Si Discord ne démarre plus, réinstalle Discord depuis discord.com (tes réglages BetterDiscord sont conservés) ; sinon laisse tel quel."
  for p in "$res" "$appasar" "$bdasar" "$appdir"; do
    if [ -L "$p" ]; then
      RS_STATE="inconnu"; RS_REASON="un élément est un lien symbolique : $p"; RS_REPAIR=$leave
      return 0
    fi
  done
  if [ "$hasapp" = "1" ] && [ "$hasbd" = "1" ]; then
    RS_STATE="inconnu"; RS_REASON="app.asar ET betterdiscord.app.asar sont présents ensemble"
    RS_REPAIR="Dans $res : si le dossier \"app\" existe, il est à BetterDiscord. Ne supprime jamais un .asar. $leave"
    return 0
  fi
  if [ "$hasapp" = "1" ]; then
    if [ "$hasdir" = "0" ]; then RS_STATE="propre"; RS_REASON="app.asar présent, aucune injection"; return 0; fi
    RS_STATE="inconnu"; RS_REASON="un dossier \"app\" est présent à côté de app.asar mais betterdiscord.app.asar est absent"; RS_REPAIR=$leave
    return 0
  fi
  if [ "$hasbd" = "1" ]; then
    if [ "$hasdir" = "1" ] && [ -d "$appdir" ] && [ -f "$index" ] && wz_mentions_bd "$index"; then
      if ! wz_injection_appdir_ok "$appdir"; then
        RS_STATE="inconnu"; RS_REASON="le dossier \"app\" contient autre chose que index.js et package.json (ou un lien) : ce n'est pas l'injection BetterDiscord attendue"; RS_REPAIR=$leave
        return 0
      fi
      RS_STATE="injecte"; RS_REASON="BetterDiscord injecté"
      RS_SIZE=$(wz_size "$bdasar") || RS_SIZE=-1
      return 0
    fi
    RS_STATE="inconnu"; RS_REASON="betterdiscord.app.asar est présent mais app.asar est absent et Contents/Resources/app n'a pas la marque BetterDiscord"
    RS_REPAIR="Dans $res : si Discord ne démarre plus, renomme betterdiscord.app.asar en app.asar (sans rien supprimer), puis relance Discord."
    return 0
  fi
  if [ "$hasdir" = "1" ]; then
    RS_STATE="inconnu"; RS_REASON="un dossier \"app\" est présent mais ni app.asar ni betterdiscord.app.asar"; RS_REPAIR=$leave
    return 0
  fi
  RS_STATE="vide"; RS_REASON="ni app.asar ni injection"
  return 0
}

# ---------- Analyse du dossier BetterDiscord (lecture seule) ----------
# $1 = racine ; $2 = noms de fichiers de plugins/ à considérer comme déjà retirés (Wizz), un par ligne.
wz_bd_analysis() {
  local bd=$1 ign=${2-} inv k rel kind rest leaf lower d n
  AN_EXISTS=0; AN_ERROR=""; AN_OTHERS=""; AN_ASAR=0; AN_DATA_OTHER=""; AN_STABLE=0; AN_EMPTYOWN=0; AN_ROOTEMPTY=0; AN_ELIGIBLE=0
  if [ -L "$bd" ]; then AN_EXISTS=1; AN_ERROR="le dossier est un lien symbolique : je n'y touche pas"; return 0; fi
  [ -d "$bd" ] || return 0
  AN_EXISTS=1
  inv=$(wz_inventory "$bd" "") || { AN_ERROR="le dossier n'a pas pu être lu entièrement (permission ?) : je n'y touche pas"; return 0; }
  for d in data data/stable; do
    k=$(printf '%s\n' "$inv" | awk -F'\t' -v r="$d" '$1 == r { print $2; exit }')
    if [ -n "$k" ] && [ "$k" != "d" ]; then
      AN_ERROR="le dossier $d est un lien ou n'est pas un dossier : je n'y touche pas"
      return 0
    fi
  done
  k=$(printf '%s\n' "$inv" | awk -F'\t' '$1 == "data/betterdiscord.asar" { print $2; exit }')
  if [ -n "$k" ]; then
    if [ "$k" != "f" ]; then AN_ERROR="data/betterdiscord.asar est un lien ou un dossier : je n'y touche pas"; return 0; fi
    AN_ASAR=1
  fi
  k=$(printf '%s\n' "$inv" | awk -F'\t' '$1 == "data/stable" { print $2; exit }')
  [ -n "$k" ] && AN_STABLE=1
  # autres plugins / thèmes
  local top
  top=$(printf '%s\n' "$inv" | awk -F'\t' '$1 ~ /^(plugins|themes)\/[^\/]+$/ { print }')
  while IFS="$WZ_TAB" read -r rel kind rest; do
    [ -n "$rel" ] || continue
    leaf=${rel#*/}
    lower=$(printf '%s' "$leaf" | tr 'A-Z' 'a-z')
    case "$rel" in
      plugins/*) if wz_in_lines "$ign" "$lower"; then continue; fi ;;
    esac
    wz_append AN_OTHERS "$rel"
  done <<EOF
$top
EOF
  for d in plugins themes; do
    k=$(printf '%s\n' "$inv" | awk -F'\t' -v r="$d" '$1 == r { print $2; exit }')
    if [ -n "$k" ] && [ "$k" != "d" ]; then wz_append AN_OTHERS "$d (lien ou élément inattendu)"; fi
  done
  # dossiers de canal (data/<autre>) contenant au moins un fichier ou un lien
  AN_DATA_OTHER=$(printf '%s\n' "$inv" | awk -F'\t' '
    NF >= 2 { n++; name[n] = $1; kind[$1] = $2 }
    END {
      for (i = 1; i <= n; i++) {
        r = name[i]
        if (r ~ /^data\/[^\/]+$/ && r != "data/stable") {
          if (kind[r] == "l") { print r; continue }
          if (kind[r] == "d") {
            pre = r "/"
            for (j = 1; j <= n; j++) { s = name[j]; if (index(s, pre) == 1 && kind[s] != "d") { print r; break } }
          }
        }
      }
    }' | LC_ALL=C sort)
  # dossiers plugins / themes / data vides (hors fichiers Wizz ignorés)
  for d in plugins themes data; do
    k=$(printf '%s\n' "$inv" | awk -F'\t' -v r="$d" '$1 == r { print $2; exit }')
    [ "$k" = "d" ] || continue
    n=0
    while IFS="$WZ_TAB" read -r rel kind rest; do
      [ -n "$rel" ] || continue
      case "$rel" in
        "$d"/*) ;;
        *) continue ;;
      esac
      leaf=${rel#*/}
      if [ "$d" = "plugins" ]; then
        case "$leaf" in
          */*) ;;
          *) lower=$(printf '%s' "$leaf" | tr 'A-Z' 'a-z'); if wz_in_lines "$ign" "$lower"; then continue; fi ;;
        esac
      fi
      n=$((n + 1))
    done <<EOF
$inv
EOF
    [ "$n" -eq 0 ] && AN_EMPTYOWN=$((AN_EMPTYOWN + 1))
  done
  if [ -z "$inv" ]; then AN_ROOTEMPTY=1; fi
  if [ -z "$AN_OTHERS" ]; then AN_ELIGIBLE=1; fi
  return 0
}

# Raisons de NE PAS toucher à la racine BetterDiscord : injections des autres canaux / de l'installateur
# officiel, et sous-dossiers de data/ autres que "stable". Utilise AN_DATA_OTHER (wz_bd_analysis déjà appelé).
wz_bd_other_use() {
  local bd=$1 skip=${2-} x
  OU_ITEMS=""
  wz_scan_injections "$skip"
  OU_ITEMS=$SC_ITEMS
  while IFS= read -r x; do
    [ -n "$x" ] || continue
    wz_append OU_ITEMS "Dossier de données BetterDiscord d'un autre canal : $bd/$x"
  done <<EOF
$AN_DATA_OTHER
EOF
  return 0
}

# ---------- Plan (lecture seule, aucun effet de bord) ----------
wz_build_plan() {
  local i=0 root app res skipres="" line leaf lower
  PL_N=0; PL_INJECTED=0; PL_UNKNOWN=0; PL_DISCORD_FOUND=0
  PL_WARN=""; PL_OTHERS=""; PL_OTHERUSE=""; PL_REMAINING=""; PL_SETTINGS=""
  PL_NAME=(); PL_RES=(); PL_STATE=(); PL_REASON=(); PL_REPAIR=()
  for root in "$WZ_APPS_ROOT1" "$WZ_APPS_ROOT2"; do
    [ -n "$root" ] || continue
    app="$root/Discord.app"
    if [ ! -d "$app" ] && [ ! -L "$app" ]; then continue; fi
    PL_DISCORD_FOUND=1
    res="$app/Contents/Resources"
    PL_NAME[$i]=$app
    PL_RES[$i]=$res
    if [ -L "$app" ]; then
      PL_STATE[$i]="inconnu"
      PL_REASON[$i]="$app est un lien symbolique"
      PL_REPAIR[$i]="Je ne touche à rien dans $app."
    else
      wz_res_state "$res"
      PL_STATE[$i]=$RS_STATE
      PL_REASON[$i]=$RS_REASON
      PL_REPAIR[$i]=$RS_REPAIR
    fi
    case "${PL_STATE[$i]}" in
      injecte) PL_INJECTED=$((PL_INJECTED + 1)); wz_append skipres "$res" ;;
      inconnu) PL_UNKNOWN=$((PL_UNKNOWN + 1)); wz_append skipres "$res" ;;
    esac
    i=$((i + 1))
  done
  PL_N=$i
  local bd=$WZ_BD pdir="$WZ_BD/plugins"
  PL_WIZZ=0; PL_WIZZ_CFG=0
  [ -f "$pdir/Wizz.plugin.js" ] && PL_WIZZ=1
  [ -f "$pdir/Wizz.config.json" ] && PL_WIZZ_CFG=1
  wz_json "$bd/data/stable/plugins.json" "$WZ_STATE_KEY" probe
  PL_STATE_STATUS=$WZ_JSON_STATUS
  PL_KEY=0
  [ "$PL_STATE_STATUS" = "present" ] && PL_KEY=1
  if [ "$PL_STATE_STATUS" = "unreadable" ]; then
    wz_append PL_WARN "plugins.json illisible ($WZ_JSON_MSG) : la clé Wizz ne sera pas retirée, le fichier ne sera pas modifié."
  elif [ "$PL_STATE_STATUS" = "noperl" ]; then
    wz_append PL_WARN "impossible de vérifier plugins.json (perl absent) : la clé Wizz ne sera pas retirée, le fichier ne sera pas modifié (retire la clé « Wizz » à la main si elle existe)."
  fi
  wz_bd_analysis "$bd" "wizz.plugin.js
wizz.config.json"
  if [ -n "$AN_ERROR" ]; then wz_append PL_WARN "Dossier BetterDiscord : $AN_ERROR"; fi
  wz_bd_other_use "$bd" "$skipres"
  PL_OTHERUSE=$OU_ITEMS
  PL_BDWORK=0
  if [ "$AN_EXISTS" = "1" ] && [ -z "$AN_ERROR" ] && [ "$AN_ELIGIBLE" = "1" ] && [ "$PL_UNKNOWN" -eq 0 ] && [ -z "$PL_OTHERUSE" ]; then
    if [ "$AN_ASAR" = "1" ] || [ "$AN_EMPTYOWN" -gt 0 ] || [ "$AN_ROOTEMPTY" = "1" ]; then PL_BDWORK=1; fi
  fi
  PL_NOTHING=0
  if [ "$PL_INJECTED" -eq 0 ] && [ "$PL_WIZZ" = "0" ] && [ "$PL_WIZZ_CFG" = "0" ] && [ "$PL_KEY" = "0" ] && [ "$PL_BDWORK" = "0" ]; then PL_NOTHING=1; fi
  i=0
  while [ "$i" -lt "$PL_N" ]; do
    if [ "${PL_STATE[$i]}" = "inconnu" ]; then
      wz_append PL_REMAINING "${PL_NAME[$i]} : ${PL_REASON[$i]} -> ${PL_REPAIR[$i]}"
    fi
    i=$((i + 1))
  done
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    wz_append PL_REMAINING "$line"
  done <<EOF
$PL_OTHERUSE
EOF
  # noms (feuilles) des autres plugins / thèmes
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    wz_append PL_OTHERS "${line##*/}"
  done <<EOF
$AN_OTHERS
EOF
  if [ "$AN_EXISTS" = "1" ] && [ -z "$AN_ERROR" ] && [ "$AN_STABLE" = "1" ]; then PL_SETTINGS="$bd/data/stable"; fi
  return 0
}

wz_print_plan() {
  local i=0 line
  say "Plan (lecture seule, rien n'est encore modifié) :"
  if [ "$PL_DISCORD_FOUND" = "0" ]; then
    say "  Discord : introuvable (Discord.app dans /Applications ou ~/Applications) : aucune restauration à faire."
  else
    say "  Discord : $PL_N installation(s) de Discord.app"
    while [ "$i" -lt "$PL_N" ]; do
      case "${PL_STATE[$i]}" in
        injecte) say "    ${PL_NAME[$i]} : BetterDiscord injecté -> sera restauré (app.asar remis en place)" ;;
        propre) say "    ${PL_NAME[$i]} : propre -> rien à faire" ;;
        inconnu)
          say "    ${PL_NAME[$i]} : ÉTAT INCONNU -> je ne touche à rien"
          say "      ATTENTION : ${PL_REASON[$i]}"
          say "      Réparation manuelle : ${PL_REPAIR[$i]}" ;;
        *) say "    ${PL_NAME[$i]} : ${PL_REASON[$i]} -> rien à faire" ;;
      esac
      i=$((i + 1))
    done
  fi
  if [ "$PL_WIZZ" = "1" ]; then say "  Wizz : plugin présent ($WZ_BD/plugins/Wizz.plugin.js) -> sera retiré"; else say "  Wizz : plugin absent"; fi
  if [ "$PL_WIZZ_CFG" = "1" ]; then say "  Wizz : fichier de réglages du plugin (Wizz.config.json) présent -> sera retiré"; fi
  if [ "$PL_KEY" = "1" ]; then
    say "  plugins.json : clé \"Wizz\" présente -> sera retirée (les autres clés restent)"
  elif [ "$PL_STATE_STATUS" = "unreadable" ]; then
    say "  plugins.json : illisible -> non modifié"
  elif [ "$PL_STATE_STATUS" = "noperl" ]; then
    say "  plugins.json : impossible de vérifier plugins.json (perl absent) -> non modifié"
  else
    say "  plugins.json : pas de clé \"Wizz\""
  fi
  if [ -n "$PL_OTHERS" ]; then
    say "  Autres plugins / thèmes : $(printf '%s\n' "$PL_OTHERS" | paste -sd, - | sed 's/,/, /g')"
    say "  ATTENTION : ils seront CONSERVÉS dans $WZ_BD (BetterDiscord sera retiré de Discord, mais tes fichiers restent)."
  else
    say "  Autres plugins / thèmes : aucun"
  fi
  if [ -n "$PL_OTHERUSE" ]; then
    say "  Autres installations / utilisations de BetterDiscord détectées (je n'y touche pas) :"
    while IFS= read -r line; do [ -n "$line" ] && say "    - $line"; done <<EOF
$PL_OTHERUSE
EOF
    say "  ATTENTION : data/betterdiscord.asar et le dossier BetterDiscord seront donc CONSERVÉS, et le résultat sera \"partiel\" (code 2)."
  else
    say "  Autres installations de BetterDiscord : aucune détectée (Canary, PTB, Development, installateur officiel)"
  fi
  if [ -n "$PL_SETTINGS" ]; then say "  Tes réglages BetterDiscord seront conservés dans $PL_SETTINGS"; fi
  while IFS= read -r line; do [ -n "$line" ] && say "  ATTENTION : $line"; done <<EOF
$PL_WARN
EOF
  return 0
}

wz_print_plan_machine() {
  local others=""
  if [ -n "$PL_OTHERS" ]; then others=$(printf '%s\n' "$PL_OTHERS" | paste -sd'|' -); fi
  say "PLAN-INJECTED=$PL_INJECTED"
  say "PLAN-UNKNOWN=$PL_UNKNOWN"
  if [ "$PL_WIZZ" = "1" ] || [ "$PL_KEY" = "1" ]; then say "PLAN-WIZZ=1"; else say "PLAN-WIZZ=0"; fi
  say "PLAN-OTHERS=$others"
  say "PLAN-OTHERUSE=$(wz_count_lines "$PL_OTHERUSE")"
  say "PLAN-NOTHING=$PL_NOTHING"
}

# ---------- Actions ----------
# Supprime Contents/Resources/app SANS jamais laisser Discord à moitié cassé : le dossier est d'abord RENOMMÉ
# (opération atomique), puis le dossier renommé est supprimé (wz_safe_rm_tree). RM_RESULT :
# removed | leftover | refused | failed | none.
wz_remove_injected_appdir() {
  local res=$1 app="$1/app" old
  RM_RESULT="refused"
  WZ_LEFTOVER=""
  [ "${res##*/}" = "Resources" ] || return 0
  if [ ! -e "$app" ] && [ ! -L "$app" ]; then RM_RESULT="none"; return 0; fi
  if [ -L "$app" ] || [ ! -d "$app" ] || [ -L "$res" ]; then return 0; fi
  if ! wz_injection_appdir_ok "$app"; then return 0; fi
  old="$res/app.wizz-old-$(printf '%04x%04x' "$RANDOM" "$RANDOM")"
  if [ -e "$old" ] || [ -L "$old" ]; then RM_RESULT="failed"; return 0; fi
  if ! mv "$app" "$old" 2>/dev/null; then RM_RESULT="failed"; return 0; fi
  if [ -e "$app" ]; then RM_RESULT="failed"; return 0; fi
  if wz_safe_rm_tree "$old" && [ ! -e "$old" ]; then RM_RESULT="removed"; return 0; fi
  WZ_LEFTOVER=$old
  RM_RESULT="leftover"
  return 0
}

# Restaure UN dossier Resources injecté. Renvoie 0 si tout est en ordre.
wz_restore_injected() {
  local res=$1 appasar="$1/app.asar" bdasar="$1/betterdiscord.app.asar" appdir="$1/app" size ok=0
  wz_res_state "$res"
  if [ "$RS_STATE" != "injecte" ]; then
    wz_add_failure "L'état de $res a changé depuis le plan ($RS_STATE) : je n'y touche pas." "Relance ce programme."
    return 1
  fi
  size=$(wz_size "$bdasar") || size=-1
  wz_remove_injected_appdir "$res"
  case "$RM_RESULT" in
    removed|leftover|none) ;;
    *)
      wz_add_failure "Impossible de supprimer le dossier $appdir ($RM_RESULT) : Discord n'a pas été modifié dans ce dossier." "Quitte Discord complètement, supprime à la main le dossier $appdir (jamais un .asar), puis renomme $bdasar en app.asar."
      return 1 ;;
  esac
  if [ "$RM_RESULT" = "leftover" ]; then
    wz_append R_WARN "Un dossier résiduel n'a pas pu être supprimé entièrement (Discord ne l'utilise plus) : $WZ_LEFTOVER . Supprime-le à la main."
  fi
  if [ -e "$appasar" ] || [ -L "$appasar" ]; then
    wz_add_failure "Impossible de renommer $bdasar en app.asar : app.asar existe déjà (je ne l'écrase pas)." "Dans $res renomme le fichier betterdiscord.app.asar en app.asar (sans rien supprimer), puis relance Discord. Tant que ce n'est pas fait, Discord peut ne pas démarrer."
    return 1
  fi
  if ! mv "$bdasar" "$appasar" 2>/dev/null; then
    wz_add_failure "Impossible de renommer $bdasar en app.asar." "Dans $res renomme le fichier betterdiscord.app.asar en app.asar (sans rien supprimer), puis relance Discord. Tant que ce n'est pas fait, Discord peut ne pas démarrer."
    return 1
  fi
  if [ -f "$appasar" ] && [ ! -L "$appasar" ] && [ "$(wz_size "$appasar")" = "$size" ] && [ ! -e "$appdir" ] && [ ! -e "$bdasar" ]; then ok=1; fi
  if [ "$ok" != "1" ]; then
    wz_add_failure "Vérification en échec dans $res (app.asar absent ou de taille différente, ou app/ encore là)." "Contrôle à la main dans $res : app.asar présent ($size octets), dossier app absent. Sinon réinstalle Discord depuis discord.com (tes réglages BetterDiscord sont conservés)."
    return 1
  fi
  wz_append R_REMOVED "BetterDiscord retiré de $res (app.asar restauré, $size octets, dossier app supprimé)"
  return 0
}

wz_remove_wizz_files() {
  local pd="$WZ_BD/plugins" n f present=""
  [ -d "$pd" ] || return 0
  for n in $WZ_OWN_FILES; do
    if [ -f "$pd/$n" ] || [ -L "$pd/$n" ]; then wz_append present "$n"; fi
  done
  [ -n "$present" ] || return 0
  if [ -L "$WZ_BD" ]; then
    wz_add_failure "Le dossier BetterDiscord est un lien symbolique : je n'y touche pas : $WZ_BD" "Supprime à la main : $pd/Wizz.plugin.js"
    return 0
  fi
  if [ -L "$pd" ]; then
    wz_add_failure "Le dossier plugins est un lien symbolique : je n'y touche pas : $pd" "Supprime à la main : $pd/Wizz.plugin.js"
    return 0
  fi
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    f="$pd/$n"
    if [ -L "$f" ]; then
      wz_add_failure "Le fichier est un lien symbolique : je n'y touche pas : $f" "Supprime-le à la main : $f"
      continue
    fi
    if rm -f "$f" 2>/dev/null && [ ! -e "$f" ]; then
      wz_append R_REMOVED "Fichier supprimé : $f"
    else
      wz_add_failure "Impossible de supprimer $f." "Quitte Discord complètement puis supprime ce fichier à la main : $f"
    fi
  done <<EOF
$present
EOF
  return 0
}

# Nettoyage des données de BetterDiscord : JAMAIS destructif pour l'utilisateur.
wz_bd_cleanup() {
  local unresolved=$1 bd=$WZ_BD asar="$WZ_BD/data/betterdiscord.asar" rel p stable u
  if [ "$bd" != "$WZ_HOME/Library/Application Support/BetterDiscord" ]; then
    wz_append R_WARN "Dossier BetterDiscord inattendu, rien touché : $bd"
    return 0
  fi
  wz_bd_analysis "$bd" ""
  [ "$AN_EXISTS" = "1" ] || return 0
  if [ -n "$AN_ERROR" ]; then wz_append R_WARN "Dossier BetterDiscord conservé ($AN_ERROR) : $bd"; return 0; fi
  if [ "$AN_ELIGIBLE" != "1" ]; then
    wz_append R_KEPT "Tes autres plugins et thèmes sont conservés dans $bd ($(printf '%s\n' "$AN_OTHERS" | paste -sd, - | sed 's/,/, /g')). Tout le dossier BetterDiscord est laissé en place."
    return 0
  fi
  if [ "$unresolved" -gt 0 ]; then
    wz_append R_KEPT "Dossier BetterDiscord conservé : une version de Discord n'a pas pu être restaurée (BetterDiscord peut encore y être actif) : $bd"
    return 0
  fi
  wz_bd_other_use "$bd" ""
  if [ -n "$OU_ITEMS" ]; then
    wz_append R_KEPT "data/betterdiscord.asar et le dossier BetterDiscord sont CONSERVÉS : BetterDiscord est encore utilisé ailleurs ($bd)."
    while IFS= read -r u; do [ -n "$u" ] && wz_add_partial "$u"; done <<EOF
$OU_ITEMS
EOF
    return 0
  fi
  if [ "$AN_ASAR" = "1" ]; then
    if [ -L "$asar" ] || [ -L "$bd/data" ]; then
      wz_append R_WARN "Impossible de supprimer $asar : lien symbolique, je n'y touche pas."
    elif rm -f "$asar" 2>/dev/null && [ ! -e "$asar" ]; then
      wz_append R_REMOVED "Fichier de BetterDiscord supprimé : $asar"
    else
      wz_append R_WARN "Impossible de supprimer $asar."
    fi
  fi
  for rel in plugins themes data; do
    p="$bd/$rel"
    [ -d "$p" ] || continue
    if [ -L "$p" ]; then wz_append R_KEPT "Dossier conservé (lien) : $p"; continue; fi
    if [ -z "$(ls -A "$p" 2>/dev/null)" ]; then
      if rmdir "$p" 2>/dev/null; then wz_append R_REMOVED "Dossier vide supprimé : $p"; else wz_append R_WARN "Impossible de supprimer $p."; fi
    else
      wz_append R_KEPT "Dossier conservé (non vide) : $p"
    fi
  done
  stable="$bd/data/stable"
  if [ -d "$stable" ]; then wz_append R_KEPT "Tes réglages BetterDiscord sont conservés dans $stable"; fi
  if [ -d "$bd" ]; then
    if [ -z "$(ls -A "$bd" 2>/dev/null)" ]; then
      if rmdir "$bd" 2>/dev/null; then wz_append R_REMOVED "Dossier BetterDiscord vide supprimé : $bd"; else wz_append R_WARN "Impossible de supprimer $bd."; fi
    else
      wz_append R_KEPT "Dossier BetterDiscord conservé (il contient encore des éléments) : $bd"
    fi
  fi
  return 0
}

# Section critique de la restauration d'un Discord.app : INT/TERM/HUP sont ignorés (sinon un Ctrl+C entre le renommage de
# app/ et celui de betterdiscord.app.asar laisserait Discord sans app.asar), puis les traps de wz_uninstall_main sont remis.
wz_mask_signals() { trap '' INT TERM HUP; }
wz_unmask_signals() { trap 'exit 130' INT TERM HUP; }

# Exécute le plan. Ne s'arrête jamais sur une erreur : tout est consigné dans R_*.
wz_run_uninstall_actions() {
  local i=0 unresolved=0 sf="$WZ_BD/data/stable/plugins.json" k line
  R_REMOVED=""; R_KEPT=""; R_WARN=""; R_FAIL=""; R_PARTIAL=""
  while [ "$i" -lt "$PL_N" ]; do
    case "${PL_STATE[$i]}" in
      injecte)
        wz_mask_signals
        if ! wz_restore_injected "${PL_RES[$i]}"; then unresolved=$((unresolved + 1)); fi
        wz_unmask_signals ;;
      propre)
        wz_append R_KEPT "Discord ${PL_NAME[$i]} : déjà propre, rien à faire." ;;
      inconnu)
        unresolved=$((unresolved + 1))
        wz_append R_KEPT "Discord ${PL_NAME[$i]} : état inconnu, RIEN touché (${PL_RES[$i]})."
        wz_append R_WARN "${PL_NAME[$i]} : ${PL_REASON[$i]}. Réparation manuelle : ${PL_REPAIR[$i]}"
        wz_add_partial "${PL_NAME[$i]} : ${PL_REASON[$i]} -> ${PL_REPAIR[$i]}" ;;
    esac
    i=$((i + 1))
  done
  wz_remove_wizz_files
  wz_json "$sf" "$WZ_STATE_KEY" remove "$WZ_BD" "$WZ_BD/data" "$WZ_BD/data/stable"
  case "$WZ_JSON_STATUS" in
    removed) wz_append R_REMOVED "Clé \"Wizz\" retirée de $sf (les autres clés sont intactes)" ;;
    noperl) wz_append R_WARN "plugins.json non vérifié (perl absent) : $sf laissé intact. Retire à la main la clé \"Wizz\" si elle existe (une clé orpheline est ignorée)." ;;
    unreadable) wz_append R_WARN "plugins.json illisible, laissé intact : $sf ($WZ_JSON_MSG). Retire à la main la ligne \"Wizz\" si elle existe." ;;
    link) wz_append R_WARN "plugins.json non modifié : $WZ_JSON_MSG est un lien symbolique (je n'écris jamais à travers un lien). Retire à la main la ligne \"Wizz\" si elle existe." ;;
    failed) wz_append R_WARN "Impossible de retirer la clé \"Wizz\" de $sf (fichier laissé intact) : $WZ_JSON_MSG. C'est sans gravité : une clé orpheline est ignorée." ;;
  esac
  wz_bd_cleanup "$unresolved"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    wz_add_partial "$line"
  done <<EOF
$PL_OTHERUSE
EOF
  k=""
  return 0
}

wz_print_uninstall_report() {
  local l dmsg drep
  say ""
  say "=== Bilan ==="
  say "Ce qui a été retiré :"
  if [ -z "$R_REMOVED" ]; then say "  (rien)"; fi
  while IFS= read -r l; do [ -n "$l" ] && say "  - $l"; done <<EOF
$R_REMOVED
EOF
  say "Ce qui a été conservé :"
  if [ -z "$R_KEPT" ]; then say "  (rien de particulier)"; fi
  while IFS= read -r l; do [ -n "$l" ] && say "  - $l"; done <<EOF
$R_KEPT
EOF
  while IFS= read -r l; do [ -n "$l" ] && say "ATTENTION : $l"; done <<EOF
$R_WARN
EOF
  if [ -n "$R_FAIL" ]; then
    say "ÉCHEC : réparation manuelle à faire :"
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      dmsg=${l%%"$WZ_TAB"*}
      drep=${l#*"$WZ_TAB"}
      say "  - $dmsg"
      say "    -> $drep"
    done <<EOF
$R_FAIL
EOF
  fi
}

# Message du résultat "partiel" (code 2). Le lanceur relit les lignes "  - xxx" qui suivent la première ligne.
wz_print_partial() {
  local lead=${2-} l
  if [ -z "$lead" ]; then lead="Désinstallation partielle: ce qui pouvait être retiré l'a été, mais il reste à faire à la main :"; fi
  say "$lead"
  while IFS= read -r l; do [ -n "$l" ] && say "  - $l"; done <<EOF
$1
EOF
}

# ---------- Programme principal ----------
wz_uninstall_core() {
  local plan_only=$1 assume_yes=$2 code=1 acting=0 ans app root closed_fail=0 i=0 blocked=0 running_apps=""
  say ""
  say "=== Désinstallation de Wizz et de BetterDiscord ==="
  say ""
  wz_build_plan
  wz_print_plan
  if [ "$plan_only" = "1" ]; then
    wz_print_plan_machine
    return 0
  fi
  if [ "$PL_NOTHING" = "1" ]; then
    say ""
    if [ -n "$PL_REMAINING" ]; then
      say "Rien n'a pu être désinstallé automatiquement. Aucun fichier n'a été modifié."
      wz_print_partial "$PL_REMAINING" "Désinstallation partielle: il reste à faire à la main :"
      if [ -n "$PL_OTHERS" ]; then say "Tes autres plugins et thèmes sont conservés dans $WZ_BD"; fi
      return 2
    fi
    say "Rien à désinstaller : Discord est déjà dans son état d'origine et Wizz est absent."
    if [ -n "$PL_OTHERS" ]; then say "Tes autres plugins et thèmes sont conservés dans $WZ_BD"; fi
    return 0
  fi
  # Confirmation (le lanceur passe --yes : il a déjà demandé confirmation)
  if [ "$assume_yes" != "1" ]; then
    say ""
    say "Discord va être fermé puis relancé s'il tourne. Rien n'est modifié tant que tu ne confirmes pas."
    say "Pour désinstaller, tape OUI puis Entrée. Tout autre texte annule."
    printf 'Confirmer : '
    ans=""
    read -r ans || ans=""
    ans=$(printf '%s' "$ans" | tr -d '[:space:]' | tr 'A-Z' 'a-z')
    if [ "$ans" != "oui" ]; then
      say "Annulé : rien n'a été modifié."
      return 1
    fi
  fi
  # Test d'écriture AVANT de fermer Discord (permission « Gestion des apps » de macOS)
  while [ "$i" -lt "$PL_N" ]; do
    if [ "${PL_STATE[$i]}" = "injecte" ] && ! wz_dir_writable "${PL_RES[$i]}"; then
      say_write_denied "${PL_RES[$i]}"
      blocked=1
      break
    fi
    i=$((i + 1))
  done
  if [ "$blocked" = "1" ]; then return 1; fi
  # Discord tourne-t-il ? (uniquement les processus sous un Discord.app détecté)
  for root in "$WZ_APPS_ROOT1" "$WZ_APPS_ROOT2"; do
    [ -n "$root" ] || continue
    app="$root/Discord.app"
    [ -d "$app" ] || continue
    if wz_discord_running "$app"; then
      WZ_DISCORD_WAS_RUNNING=1
      if [ -z "$WZ_RELAUNCH_APP" ]; then WZ_RELAUNCH_APP=$app; fi
      wz_append running_apps "$app"
    fi
  done
  if [ -n "$running_apps" ]; then
    say ""
    say "Fermeture de Discord..."
    while IFS= read -r app; do
      [ -n "$app" ] || continue
      if ! wz_stop_discord "$app"; then closed_fail=1; fi
    done <<EOF
$running_apps
EOF
    if [ "$closed_fail" = "1" ]; then
      say "ERREUR : Discord ne s'est pas fermé en ${WZ_QUIT_TICKS} s. Quitte-le (clic droit sur l'icône du Dock > Quitter) puis relance ce programme. Rien n'a été modifié."
      return 1
    fi
  fi
  acting=1
  say "Désinstallation en cours, ne ferme pas cette fenêtre..."
  wz_run_uninstall_actions
  wz_print_uninstall_report
  if [ -n "$R_FAIL" ]; then
    say ""
    say "ERREUR : la désinstallation n'est pas complète (voir \"ÉCHEC\" ci-dessus)."
    if [ -n "$R_PARTIAL" ]; then wz_print_partial "$R_PARTIAL"; fi
    say "Si Discord ne s'est pas relancé, lance-le à la main."
    code=1
  elif [ -n "$R_PARTIAL" ]; then
    say ""
    wz_print_partial "$R_PARTIAL"
    say "Wizz est retiré ; BetterDiscord peut rester actif là où c'est indiqué ci-dessus."
    code=2
  else
    say ""
    say "=== Terminé ==="
    say "Relance Discord si besoin : Wizz et BetterDiscord n'y sont plus."
    code=0
  fi
  [ "$acting" = "1" ] || true
  return "$code"
}

wz_on_exit() {
  wz_finalize_discord
  wz_lock_exit
}

wz_uninstall_main() {
  local plan_only=0 assume_yes=0 arg code=1
  for arg in "$@"; do
    case "$arg" in
      --plan-only) plan_only=1 ;;
      --yes|-y) assume_yes=1 ;;
      *) say "Option inconnue : $arg"; say "Usage : wizz-mac-uninstall.sh [--plan-only] [--yes]"; return 1 ;;
    esac
  done
  wz_init_env uninstall || return 1
  if [ "$plan_only" = "0" ]; then
    wz_lock_enter
    case $? in
      0) ;;
      1)
        say "ERREUR : Une installation ou désinstallation est déjà en cours (une autre fenêtre ou un autre script Wizz)."
        say "Verrou : $WZ_LOCKDIR"
        say "Attends qu'elle se termine (ou ferme-la), puis relance. Rien n'a été modifié."
        say "(Si aucune fenêtre Wizz n'est ouverte et que ce message persiste, supprime ce dossier de verrou à la main.)"
        return 1 ;;
      *)
        say "ERREUR : impossible de vérifier qu'aucune installation ou désinstallation n'est déjà en cours (verrou : $WZ_LOCKDIR). Rien n'a été modifié."
        return 1 ;;
    esac
    trap 'wz_on_exit' EXIT
    trap 'exit 130' INT TERM HUP
  fi
  wz_uninstall_core "$plan_only" "$assume_yes"
  code=$?
  wz_finalize_discord
  wz_lock_exit
  return "$code"
}

if [ "${WIZZ_LIB_ONLY:-}" = "1" ]; then
  return 0 2>/dev/null || exit 0
fi

wz_uninstall_main "$@"
exit $?
