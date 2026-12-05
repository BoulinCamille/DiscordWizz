#!/bin/bash
# Wizz - installateur macOS "tout-en-un" (bash 3.2 + outils BSD ; UTF-8, fins de ligne LF).
#
# Lancé par Wizz-Mac.command (ou directement dans le Terminal). Installe BetterDiscord s'il manque (CLI
# officielle bdcli v1.0.0, téléchargée depuis GitHub et vérifiée par SHA256 AVANT extraction), puis copie
# Wizz.plugin.js (placé à côté de ce script) dans ~/Library/Application Support/BetterDiscord/plugins.
#
# DÉPENDANCE : /usr/bin/perl (fourni avec macOS, ou perl du PATH) sert à lire/écrire plugins.json et à connaître le vrai
# $HOME. Sans perl : la pré-activation de Wizz est ignorée avec le message « perl introuvable » (active le plugin à la main),
# et en mode test le script refuse de s'exécuter (garde-fou impossible à vérifier).
#
# Variables d'environnement de TEST (sans effet par défaut) :
#   WIZZ_APPS_DIR       remplace /Applications et ~/Applications (dossier contenant Discord.app)
#   WIZZ_HOME           remplace $HOME (dossier contenant Library/Application Support/BetterDiscord)
#   WIZZ_BDCLI_PATH     utilise cet exécutable au lieu de télécharger bdcli (saute téléchargement + hash + réseau)
#   WIZZ_NO_PROCESS=1   ne touche à aucun processus Discord (ni fermeture, ni relance, ni osascript)
#   WIZZ_NO_NETWORK=1   toute tentative réseau est une erreur
#   WIZZ_NO_PAUSE=1     (lu par le lanceur) pas de pause finale
#   WIZZ_LIB_ONLY=1     charge uniquement les fonctions, sans rien exécuter
#   WIZZ_TEST_ALLOW_NONMAC=1  autorise l'exécution hors macOS (UNIQUEMENT avec les variables de chemin ci-dessus)
#   (mode test seulement) WIZZ_TICK, WIZZ_QUIT_TICKS, WIZZ_BDCLI_TICKS, WIZZ_TEST_KILL_BIN : délais et espion de kill.
# GARDE-FOU (liste blanche) : si l'une des variables WIZZ_APPS_DIR / WIZZ_HOME / WIZZ_BDCLI_PATH est définie,
# les TROIS doivent l'être ; elles ne doivent jamais désigner le vrai /Applications, ~/Applications ou $HOME ;
# et WIZZ_APPS_DIR et WIZZ_HOME doivent contenir un fichier marqueur ".wizz-fake-root" (créé uniquement par le
# harnais de test). Sinon : arrêt immédiat (code 1), rien n'est touché. Sans variable WIZZ_* de chemin : chemins réels.
#
# REMISE À L'ÉTAT INITIAL : si la phase d'installation (fermeture de Discord, bdcli, vérification sur disque)
# échoue, le script remet Discord et BetterDiscord dans l'état mémorisé AVANT la tentative, PUIS relance Discord.
#
# VERROU : un dossier de verrou exclusif (partagé avec le désinstalleur) est pris pendant toute l'opération.
#
# ÉTAT RÉSIDUEL après un SIGKILL (kill -9) ou une coupure de courant : bdcli renomme app.asar en betterdiscord.app.asar
# puis crée Contents/Resources/app ; si le script est tué de force entre les deux, Discord peut ne plus démarrer (app.asar
# renommé sans dossier app/). Réparation : dans Contents/Resources de Discord.app, renomme betterdiscord.app.asar en
# app.asar (sans rien supprimer), puis relance Discord et ce script.
#
# Code de sortie : 0 = succès, 1 = échec (Discord remis en l'état et relancé s'il tournait).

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

# ---------- bdcli (version figée, SHA256 vérifié avant extraction) ----------
WZ_BDCLI_BASE='https://github.com/BetterDiscord/cli/releases/download/v1.0.0/'
WZ_BDCLI_FILE_ARM64='bdcli_1.0.0_darwin_arm64.tar.gz'
WZ_BDCLI_SHA_ARM64='78abaa9ba6a9428b0cbd6eea10cc2e2a9f7f48aa5c9aa773a42ae26aa92ea76f'
WZ_BDCLI_FILE_AMD64='bdcli_1.0.0_darwin_amd64.tar.gz'
WZ_BDCLI_SHA_AMD64='a69ab1f1e3b5faeded11b033f47008825c3e45243801c555046dc86c1998d560'

WZ_BDCLI_BIN=""
WZ_BDCLI_CODE=""
WZ_BDCLI_TIMEDOUT=0
WZ_PREACT=0
WZ_LOGFILE=""
WZ_BDCLI_PID=""
WZ_PHASE_ACTIVE=0

# Snapshot (état AVANT toute fermeture de Discord et tout appel à bdcli)
SN_RES=""
SN_APPASAR=""
SN_BDASAR=""
SN_APPDIR_EX=0
SN_BD_EX=0
SN_RUNNING=0
SN_APPINV=""
SN_BDINV=""
SN_DCINV=""
RB_RES=""
RB_KEPT_ASAR=0
RB_ACTIONS=""
RB_WARNINGS=""
RB_DIFFS=""
RB_OK=0

wz_network_ok() {
  if [ "${WIZZ_NO_NETWORK:-}" = "1" ]; then say "Réseau interdit (WIZZ_NO_NETWORK=1, mode test)."; return 1; fi
  curl -sS -I --max-time 8 -o /dev/null https://github.com >/dev/null 2>&1
}

# Télécharge, vérifie le SHA256 AVANT extraction, extrait, localise bdcli. Remplit WZ_BDCLI_BIN.
wz_get_bdcli() {
  local work=$1 m arch file sha url archive actual sub found
  WZ_BDCLI_BIN=""
  if [ "${WIZZ_NO_NETWORK:-}" = "1" ]; then say "Téléchargement interdit (WIZZ_NO_NETWORK=1, mode test)."; return 1; fi
  m=$(uname -m)
  case "$m" in
    arm64|aarch64) arch=arm64; file=$WZ_BDCLI_FILE_ARM64; sha=$WZ_BDCLI_SHA_ARM64 ;;
    x86_64|amd64) arch=amd64; file=$WZ_BDCLI_FILE_AMD64; sha=$WZ_BDCLI_SHA_AMD64 ;;
    *) say "ERREUR : architecture non supportée par bdcli ($m). Installe BetterDiscord à la main : https://betterdiscord.app"; return 1 ;;
  esac
  url="$WZ_BDCLI_BASE$file"
  archive="$work/$file"
  say "Téléchargement de bdcli v1.0.0 ($arch) depuis GitHub..."
  if ! curl -fL -sS --max-time 120 -o "$archive" "$url"; then
    rm -f "$archive" 2>/dev/null || true
    say "ERREUR : le téléchargement de bdcli a échoué. Vérifie ta connexion puis relance. Rien n'a été installé."
    return 1
  fi
  actual=$(wz_sha256 "$archive") || actual=""
  if [ -z "$actual" ] || [ "$actual" != "$sha" ]; then
    rm -f "$archive" 2>/dev/null || true
    say "ERREUR : vérification SHA256 de bdcli ÉCHOUÉE : le fichier téléchargé est corrompu ou modifié. Abandon, rien n'a été installé."
    return 1
  fi
  say "Vérification SHA256 : OK."
  sub="$work/bdcli-extract"
  mkdir "$sub" || { say "ERREUR : impossible de créer le dossier d'extraction."; return 1; }
  if ! tar -xzf "$archive" -C "$sub"; then
    say "ERREUR : l'archive de bdcli n'a pas pu être extraite."
    return 1
  fi
  found=$(find "$sub" -type f -name bdcli 2>/dev/null | head -n 1)
  if [ -z "$found" ]; then say "ERREUR : bdcli est introuvable dans l'archive téléchargée."; return 1; fi
  chmod +x "$found" || { say "ERREUR : impossible de rendre bdcli exécutable."; return 1; }
  WZ_BDCLI_BIN=$found
  return 0
}

wz_children() {
  ps -A -o pid= -o ppid= 2>/dev/null | while read -r a b; do
    if [ "$b" = "$1" ]; then printf '%s\n' "$a"; fi
  done
}

# Tue un processus et tous ses descendants (enfants d'abord).
wz_kill_tree() {
  local pid=$1 c
  for c in $(wz_children "$pid"); do wz_kill_tree "$c"; done
  kill -TERM "$pid" 2>/dev/null || true
  sleep "$WZ_TICK"
  kill -KILL "$pid" 2>/dev/null || true
}

# Lance bdcli, journalise sortie standard + erreur, délai maximal (WZ_BDCLI_TICKS ticks, 180 s par défaut).
# Remplit WZ_BDCLI_CODE et WZ_BDCLI_TIMEDOUT.
wz_run_bdcli() {
  local exe=$1 log=$2 pid t=0
  WZ_BDCLI_TIMEDOUT=0
  WZ_BDCLI_CODE=""
  "$exe" install --channel stable >"$log" 2>&1 </dev/null &
  pid=$!
  WZ_BDCLI_PID=$pid
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$t" -ge "$WZ_BDCLI_TICKS" ]; then
      WZ_BDCLI_TIMEDOUT=1
      wz_kill_tree "$pid"
      break
    fi
    sleep "$WZ_TICK"
    t=$((t + 1))
  done
  wait "$pid" 2>/dev/null
  WZ_BDCLI_CODE=$?
  WZ_BDCLI_PID=""
  if [ -s "$log" ]; then cat "$log"; fi
  return 0
}

# BetterDiscord installé = app/index.js ET betterdiscord.app.asar ET data/betterdiscord.asar non vide.
wz_bd_installed() {
  local res=$1
  [ -f "$res/app/index.js" ] || return 1
  [ -f "$res/betterdiscord.app.asar" ] || return 1
  [ -f "$WZ_BD/data/betterdiscord.asar" ] || return 1
  [ -s "$WZ_BD/data/betterdiscord.asar" ] || return 1
  return 0
}

# ---------- Instantané et remise à l'état initial ----------
# "existe|taille|sha256" d'un fichier ordinaire ("0||" s'il n'existe pas).
wz_file_snap() {
  local f=$1 s h
  if [ -f "$f" ] && [ ! -L "$f" ]; then
    s=$(wz_size "$f") || return 1
    h=$(wz_sha256 "$f") || return 1
    printf '1|%s|%s' "$s" "$h"
  else
    printf '0||'
  fi
}

# Inventaire des index.js de l'injection « installateur officiel » (existence, taille, SHA256), au même format que
# wz_inventory (chemin complet<TAB>type<TAB>taille<TAB>sha256). Échec (fichier illisible) -> code 1.
wz_desktop_core_inventory() {
  local base="$WZ_HOME/Library/Application Support" f size sha lines=""
  for f in "$base"/discord*/*/modules/discord_desktop_core*/discord_desktop_core/index.js; do
    if [ -L "$f" ]; then wz_append lines "$f${WZ_TAB}l${WZ_TAB}-1${WZ_TAB}"; continue; fi
    [ -f "$f" ] || continue
    size=$(wz_size "$f") || return 1
    sha=$(wz_sha256 "$f") || return 1
    wz_append lines "$f${WZ_TAB}f${WZ_TAB}$size${WZ_TAB}$sha"
  done
  if [ -n "$lines" ]; then printf '%s\n' "$lines" | LC_ALL=C sort; fi
  return 0
}

wz_take_snapshot() {
  local res=$1
  SN_RES=$res
  SN_APPASAR=$(wz_file_snap "$res/app.asar") || return 1
  SN_BDASAR=$(wz_file_snap "$res/betterdiscord.app.asar") || return 1
  SN_APPDIR_EX=0
  if [ -e "$res/app" ] || [ -L "$res/app" ]; then SN_APPDIR_EX=1; fi
  SN_BD_EX=0
  if [ -d "$WZ_BD" ]; then SN_BD_EX=1; fi
  SN_APPINV="$WZ_TMPWORK/snap-app.inv"
  SN_BDINV="$WZ_TMPWORK/snap-bd.inv"
  wz_inventory "$res/app" "" > "$SN_APPINV" || return 1
  wz_inventory "$WZ_BD" hash > "$SN_BDINV" || return 1
  SN_DCINV="$WZ_TMPWORK/snap-dc.inv"
  wz_desktop_core_inventory > "$SN_DCINV" || return 1
  return 0
}

wz_add_diff() { wz_append RB_DIFFS "$1$WZ_TAB$2"; }

# Compare l'état ACTUEL au snapshot : remplit RB_DIFFS ("message<TAB>réparation" par ligne ; vide = identique).
wz_compare_snapshot() {
  local res=$1
  local reinstall='Réinstalle Discord depuis discord.com (ton dossier BetterDiscord est conservé), puis relance wizz-mac-install.sh.'
  local a0ex a0size a0sha a1 a1ex a1size a1sha b0ex b0size b0sha b1 b1ex b1size b1sha fix
  RB_DIFFS=""
  IFS='|' read -r a0ex a0size a0sha <<EOF
$SN_APPASAR
EOF
  a1=$(wz_file_snap "$res/app.asar") || a1="0||"
  IFS='|' read -r a1ex a1size a1sha <<EOF
$a1
EOF
  if [ "$a0ex" != "$a1ex" ]; then
    if [ "$a0ex" = "1" ]; then
      fix=$reinstall
      if [ -f "$res/betterdiscord.app.asar" ]; then fix="Dans $res renomme le fichier betterdiscord.app.asar en app.asar (sans rien supprimer), puis relance Discord."; fi
      wz_add_diff "app.asar a disparu : $res/app.asar" "$fix"
    else
      wz_add_diff "app.asar est apparu alors qu'il n'existait pas avant : $res/app.asar" "Laisse ce fichier (ce script ne supprime jamais un .asar de Discord). Si Discord ne démarre plus, réinstalle Discord depuis discord.com."
    fi
  elif [ "$a0ex" = "1" ]; then
    if [ "$a0size" != "$a1size" ] || [ "$a0sha" != "$a1sha" ]; then
      wz_add_diff "app.asar a été modifié (taille ou SHA256 différent) : $res/app.asar" "$reinstall"
    fi
  fi

  IFS='|' read -r b0ex b0size b0sha <<EOF
$SN_BDASAR
EOF
  b1=$(wz_file_snap "$res/betterdiscord.app.asar") || b1="0||"
  IFS='|' read -r b1ex b1size b1sha <<EOF
$b1
EOF
  if [ "$b0ex" != "$b1ex" ]; then
    if [ "$b1ex" = "1" ]; then
      fix="Laisse ce fichier : ce script ne supprime jamais un .asar de Discord."
      if [ "$a1ex" != "1" ]; then fix="Dans $res renomme ce fichier en app.asar (sans rien supprimer), puis relance Discord."; fi
      wz_add_diff "betterdiscord.app.asar est présent alors qu'il n'existait pas avant : $res/betterdiscord.app.asar" "$fix"
    else
      wz_add_diff "betterdiscord.app.asar a disparu : $res/betterdiscord.app.asar" "$reinstall"
    fi
  elif [ "$b0ex" = "1" ] && [ "$b0size" != "$b1size" ]; then
    wz_add_diff "betterdiscord.app.asar a été modifié (taille différente) : $res/betterdiscord.app.asar" "$reinstall"
  fi

  local e1=0
  if [ -e "$res/app" ] || [ -L "$res/app" ]; then e1=1; fi
  if [ "$SN_APPDIR_EX" != "$e1" ]; then
    if [ "$e1" = "1" ]; then
      wz_add_diff "Le dossier Contents/Resources/app (créé par la tentative) est encore là : $res/app" "Supprime ce dossier à la main (jamais app.asar) : $res/app puis relance Discord."
    else
      wz_add_diff "Le dossier Contents/Resources/app a disparu : $res/app" "Relance wizz-mac-install.sh : BetterDiscord le recrée."
    fi
  elif [ "$e1" = "1" ]; then
    if ! wz_inventory "$res/app" "" > "$WZ_TMPWORK/now-app.inv"; then
      wz_add_diff "Le dossier $res/app n'a pas pu être relu pour être comparé à l'état d'avant." "Contrôle-le à la main (jamais app.asar)."
    elif [ -n "$(wz_inv_diff "$SN_APPINV" "$WZ_TMPWORK/now-app.inv")" ]; then
      wz_add_diff "Le contenu du dossier $res/app a changé pendant la tentative (il existait déjà avant)." "Si Discord ne démarre plus correctement, supprime ce dossier à la main ($res/app, jamais app.asar), puis relance Discord et wizz-mac-install.sh."
    fi
  fi

  local bdnow=0 line tag rel kind n
  if [ -d "$WZ_BD" ]; then bdnow=1; fi
  if [ "$SN_BD_EX" = "0" ]; then
    if [ "$bdnow" = "1" ]; then
      wz_add_diff "Le dossier BetterDiscord (absent avant la tentative) est encore là : $WZ_BD" "Si tu n'y as rien mis toi-même, supprime ce dossier : $WZ_BD"
    fi
  elif [ "$bdnow" = "0" ]; then
    wz_add_diff "Le dossier BetterDiscord a disparu : $WZ_BD" "Ce script ne supprime jamais un dossier BetterDiscord préexistant : restaure-le depuis une sauvegarde."
  else
    if ! wz_inventory "$WZ_BD" hash > "$WZ_TMPWORK/now-bd.inv"; then
      wz_add_diff "Le dossier BetterDiscord n'a pas pu être relu pour être comparé à l'état d'avant : $WZ_BD" "Contrôle-le à la main."
      : > "$WZ_TMPWORK/bd.diff"
    else
      wz_inv_diff "$SN_BDINV" "$WZ_TMPWORK/now-bd.inv" > "$WZ_TMPWORK/bd.diff"
    fi
    n=0
    while IFS="$WZ_TAB" read -r tag rel kind; do
      [ -n "$tag" ] || continue
      n=$((n + 1))
      [ "$n" -le 15 ] || break
      case "$tag" in
        MISSING) wz_add_diff "Élément de BetterDiscord disparu : $rel" "Ce script ne peut pas le restaurer : remets-le depuis ta sauvegarde." ;;
        CHANGED) wz_add_diff "Élément de BetterDiscord modifié par la tentative : $rel" "Ce script ne peut pas restaurer l'ancien contenu : remets-le depuis ta sauvegarde." ;;
        ADDED)
          if [ "$rel" = "data/betterdiscord.asar" ] && [ "$RB_KEPT_ASAR" = "1" ]; then
            wz_add_diff "data/betterdiscord.asar (créé par la tentative) est CONSERVÉ volontairement : BetterDiscord est encore référencé par une autre installation de Discord : $WZ_BD/$rel" "Réparation manuelle : si cette autre installation n'est plus utilisée, supprime ce fichier à la main ($WZ_BD/$rel). Sinon laisse-le : elle en a besoin."
          else
            wz_add_diff "Élément créé par la tentative et laissé en place : $rel" "Supprime-le à la main s'il ne t'appartient pas : $WZ_BD/$rel"
          fi ;;
      esac
    done < "$WZ_TMPWORK/bd.diff"
  fi
  # index.js de desktop_core (installateur officiel) : ils ne doivent pas avoir changé
  if wz_desktop_core_inventory > "$WZ_TMPWORK/now-dc.inv"; then
    wz_inv_diff "$SN_DCINV" "$WZ_TMPWORK/now-dc.inv" > "$WZ_TMPWORK/dc.diff"
    while IFS="$WZ_TAB" read -r tag rel kind; do
      [ -n "$tag" ] || continue
      case "$tag" in
        MISSING) wz_add_diff "Un index.js de desktop_core (installateur officiel de BetterDiscord) a disparu : $rel" "Ce script ne l'a pas touché : restaure-le depuis une sauvegarde, ou réinstalle Discord depuis discord.com." ;;
        CHANGED) wz_add_diff "Un index.js de desktop_core (installateur officiel de BetterDiscord) a changé pendant la tentative : $rel" "Ce script ne peut pas restaurer l'ancien contenu : réinstalle Discord depuis discord.com (ton dossier BetterDiscord est conservé)." ;;
        ADDED) wz_add_diff "Un index.js de desktop_core est apparu pendant la tentative : $rel" "Ce script ne l'a pas créé : si Discord ne démarre plus, réinstalle Discord depuis discord.com." ;;
      esac
    done < "$WZ_TMPWORK/dc.diff"
  else
    wz_add_diff "Impossible de relire les index.js de desktop_core pour les comparer à l'état d'avant." "Vérifie à la main ~/Library/Application Support/discord*/*/modules/discord_desktop_core*/discord_desktop_core/index.js."
  fi
  return 0
}

# Fichiers que bdcli crée dans le dossier BetterDiscord (seuls fichiers que la remise à l'état initial peut supprimer).
wz_bd_own_file() {
  case "$1" in
    data/betterdiscord.asar) return 0 ;;
    data/stable/*/*) return 1 ;;
    data/stable/*.json) return 0 ;;
  esac
  return 1
}

wz_bd_own_dir() {
  case "$1" in
    data|data/stable|data/canary|data/ptb|data/development|plugins|themes) return 0 ;;
  esac
  return 1
}

# Ne supprime QUE des éléments absents du snapshot ET reconnus comme créés par bdcli. Jamais récursif.
wz_restore_bd_tree() {
  local bd=$WZ_BD
  if [ "$bd" != "$WZ_HOME/Library/Application Support/BetterDiscord" ]; then
    wz_append RB_WARNINGS "Dossier BetterDiscord inattendu, rien touché : $bd"
    return 0
  fi
  if [ -L "$bd" ]; then wz_append RB_WARNINGS "Le dossier BetterDiscord est un lien, rien touché : $bd"; return 0; fi
  [ -d "$bd" ] || return 0
  if ! wz_inventory "$bd" "" > "$WZ_TMPWORK/rb-now.inv"; then
    wz_append RB_WARNINGS "Le dossier BetterDiscord n'a pas pu être relu entièrement : rien supprimé dedans ($bd)."
    return 0
  fi
  # Le snapshot contient des SHA256 : on ne compare ici que la présence (colonnes 1 et 2).
  awk -F'\t' 'FILENAME == ARGV[1] { k[$1] = 1; next } !($1 in k) { print $1 "\t" $2 }' "$SN_BDINV" "$WZ_TMPWORK/rb-now.inv" > "$WZ_TMPWORK/rb-added.txt"
  local own_files="" own_dirs="" foreign="" rel kind rootnew=0
  [ "$SN_BD_EX" = "0" ] && rootnew=1
  while IFS="$WZ_TAB" read -r rel kind; do
    [ -n "$rel" ] || continue
    case "$kind" in
      l) wz_append foreign "$rel (lien)" ;;
      d) if wz_bd_own_dir "$rel"; then wz_append own_dirs "$rel"; else wz_append foreign "$rel"; fi ;;
      *) if wz_bd_own_file "$rel"; then wz_append own_files "$rel"; else wz_append foreign "$rel"; fi ;;
    esac
  done < "$WZ_TMPWORK/rb-added.txt"
  if [ "$rootnew" = "1" ] && [ -n "$foreign" ]; then
    local fshow
    fshow=$(printf '%s\n' "$foreign" | head -n 5 | tr '\n' ',')
    wz_append RB_WARNINGS "Le dossier $bd n'existait pas avant, mais il contient des éléments que cette tentative n'a pas créés ($fshow) : je le laisse en place, sans rien supprimer dedans."
    return 0
  fi
  local f p
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    p="$bd/$f"
    if [ "$f" = "data/betterdiscord.asar" ]; then
      # Le moteur de BetterDiscord ne part pas s'il est référencé par une autre injection (desktop_core, autre Discord).
      wz_scan_injections "$RB_RES"
      if [ -n "$SC_ITEMS" ]; then
        RB_KEPT_ASAR=1
        wz_append RB_WARNINGS "$p CONSERVÉ : BetterDiscord est encore référencé ailleurs ($(printf '%s\n' "$SC_ITEMS" | head -n 3 | tr '\n' ';'))."
        continue
      fi
    fi
    if [ -L "$p" ] || [ ! -f "$p" ]; then wz_append RB_WARNINGS "Impossible de supprimer $p (pas un fichier ordinaire)."; continue; fi
    if rm -f "$p"; then wz_append RB_ACTIONS "Fichier créé par la tentative supprimé : $p"; else wz_append RB_WARNINGS "Impossible de supprimer $p."; fi
  done <<EOF
$own_files
EOF
  # dossiers les plus profonds d'abord, uniquement s'ils sont VIDES (rmdir : jamais récursif)
  local d sorted
  sorted=$(printf '%s\n' "$own_dirs" | awk 'NF { print length($0) "\t" $0 }' | LC_ALL=C sort -rn | cut -f2-)
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    p="$bd/$d"
    if [ -L "$p" ] || [ ! -d "$p" ]; then continue; fi
    if rmdir "$p" 2>/dev/null; then
      wz_append RB_ACTIONS "Dossier vide créé par la tentative supprimé : $p"
    else
      wz_append RB_WARNINGS "Dossier créé par la tentative mais non vide, laissé en place : $p"
    fi
  done <<EOF
$sorted
EOF
  local foreign5
  foreign5=$(printf '%s\n' "$foreign" | head -n 5)
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    wz_append RB_WARNINGS "Élément apparu pendant la tentative mais non reconnu, laissé en place : $bd/$f"
  done <<EOF
$foreign5
EOF
  if [ "$rootnew" = "1" ] && [ -d "$bd" ]; then
    if rmdir "$bd" 2>/dev/null; then
      wz_append RB_ACTIONS "Dossier BetterDiscord (absent avant la tentative) supprimé : $bd"
    else
      wz_append RB_WARNINGS "Le dossier $bd n'est pas vide : laissé en place."
    fi
  fi
  return 0
}

# Remet Discord / BetterDiscord dans l'état du snapshot. Ne supprime JAMAIS app.asar ni betterdiscord.app.asar
# (au plus : renomme betterdiscord.app.asar en app.asar, sans écraser, après contrôle taille + SHA256).
wz_install_rollback() {
  local res=$1 app="$1/app" asar="$1/app.asar" bdasar="$1/betterdiscord.app.asar"
  RB_ACTIONS=""; RB_WARNINGS=""; RB_DIFFS=""; RB_OK=0; RB_RES=$res; RB_KEPT_ASAR=0
  # a) Contents/Resources/app
  if [ "$SN_APPDIR_EX" = "1" ]; then
    wz_append RB_ACTIONS "Ce dossier existait déjà avant la tentative, je n'y ai pas touché : $app"
  elif [ -L "$app" ]; then
    wz_append RB_WARNINGS "$app est un lien : je n'y touche pas. Si Discord ne démarre plus, supprime-le à la main."
  elif [ -d "$app" ]; then
    if wz_safe_rm_tree "$app"; then
      wz_append RB_ACTIONS "Dossier créé par la tentative supprimé : $app"
    else
      wz_append RB_WARNINGS "Impossible de supprimer $app. Si Discord ne démarre plus, supprime ce dossier à la main."
    fi
  elif [ -e "$app" ]; then
    wz_append RB_WARNINGS "$app n'est pas un dossier : je n'y touche pas."
  fi
  # b) app.asar renommé par bdcli : on le remet (renommage, jamais de suppression)
  local a0ex a0size a0sha b0ex c cs csha
  IFS='|' read -r a0ex a0size a0sha <<EOF
$SN_APPASAR
EOF
  IFS='|' read -r b0ex cs csha <<EOF
$SN_BDASAR
EOF
  if [ "$a0ex" = "1" ] && [ ! -e "$asar" ] && [ ! -L "$asar" ]; then
    local restored=0
    if [ -f "$bdasar" ] && [ ! -L "$bdasar" ] && [ "$b0ex" != "1" ]; then
      c=$(wz_file_snap "$bdasar") || c="0||"
      IFS='|' read -r b0ex cs csha <<EOF
$c
EOF
      if [ "$cs" = "$a0size" ] && [ "$csha" = "$a0sha" ] && [ -n "$csha" ]; then
        if mv "$bdasar" "$asar"; then
          wz_append RB_ACTIONS "app.asar remis en place (betterdiscord.app.asar, identique au SHA256 mémorisé, renommé en app.asar)."
          restored=1
        fi
      fi
    fi
    if [ "$restored" = "0" ]; then
      wz_append RB_WARNINGS "État inconnu : app.asar est absent et rien ne permet de le remettre sans risque (betterdiscord.app.asar absent, déjà présent avant, ou différent de l'ancien app.asar). Aucune action sur les .asar."
    fi
  fi
  # c) arbre BetterDiscord
  wz_restore_bd_tree
  # d) vérification contre le snapshot
  wz_compare_snapshot "$res"
  if [ -z "$RB_DIFFS" ]; then RB_OK=1; fi
  return 0
}

wz_print_rollback_report() {
  local l dmsg drep
  while IFS= read -r l; do [ -n "$l" ] && say "  - $l"; done <<EOF
$RB_ACTIONS
EOF
  while IFS= read -r l; do [ -n "$l" ] && say "  ATTENTION : $l"; done <<EOF
$RB_WARNINGS
EOF
  if [ "$RB_OK" = "1" ]; then
    say "Vérification de l'état restauré : OK (Discord est dans l'état d'avant la tentative)."
  else
    say "Vérification de l'état restauré : ÉCART avec l'état d'avant la tentative. Réparation manuelle :"
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      dmsg=${l%%"$WZ_TAB"*}
      drep=${l#*"$WZ_TAB"}
      say "  - $dmsg"
      say "    -> $drep"
    done <<EOF
$RB_DIFFS
EOF
  fi
}

# ---------- Plugin et pré-activation ----------
wz_copy_plugin() {
  local src=$1 dir="$WZ_BD/plugins" dst s d hs hd
  dst="$dir/Wizz.plugin.js"
  if [ -L "$src" ] || [ -L "$dst" ]; then
    say "ERREUR : Wizz.plugin.js (source ou destination) est un lien symbolique : je n'écris jamais à travers un lien. Rien n'a été copié."
    return 1
  fi
  mkdir -p "$dir" || { say "ERREUR : impossible de créer le dossier : $dir"; return 1; }
  cp -f "$src" "$dst" || { say "ERREUR : la copie du plugin a échoué."; return 1; }
  s=$(wz_size "$src") || s=-1
  d=$(wz_size "$dst") || d=-2
  if [ "$s" != "$d" ]; then say "ERREUR : la copie du plugin est incomplète (tailles différentes)."; return 1; fi
  hs=$(wz_sha256 "$src") || hs=a
  hd=$(wz_sha256 "$dst") || hd=b
  if [ "$hs" != "$hd" ]; then say "ERREUR : la copie du plugin est corrompue (SHA256 différent)."; return 1; fi
  say "Plugin copié et vérifié (taille + SHA256) : $dst"
  return 0
}

# Pré-active Wizz dans data/stable/plugins.json (fusion non destructive). Ne fait jamais échouer l'installation.
wz_preactivate() {
  local file="$WZ_BD/data/stable/plugins.json" dir="$WZ_BD/data/stable"
  WZ_PREACT=0
  wz_json "$file" Wizz probe
  case "$WZ_JSON_STATUS" in
    noperl)
      # perl introuvable : ni lecture ni écriture de plugins.json, et on ne crée même pas data/stable
      say "perl introuvable: l'activation du plugin devra se faire à la main (Paramètres > Plugins > Wizz)."
      return 0 ;;
    present) say "Wizz figure déjà dans plugins.json : état inchangé."; return 0 ;;
    unreadable)
      say "plugins.json illisible : pré-activation ignorée (fichier non modifié)."
      [ -n "$WZ_JSON_MSG" ] && say "  Cause : $WZ_JSON_MSG"
      return 0 ;;
  esac
  mkdir -p "$dir" 2>/dev/null || true
  wz_json "$file" Wizz add "$WZ_BD" "$WZ_BD/data" "$dir"
  case "$WZ_JSON_STATUS" in
    added) WZ_PREACT=1; say "Wizz ajouté à plugins.json (actif au prochain démarrage de Discord)." ;;
    already) say "Wizz figure déjà dans plugins.json : état inchangé." ;;
    link)
      say "plugins.json : pré-activation ignorée, rien n'a été écrit : $WZ_JSON_MSG est un lien symbolique (je n'écris jamais à travers un lien)."
      say "  Active Wizz à la main dans Discord : Paramètres > Plugins." ;;
    *)
      say "plugins.json : pré-activation ignorée (fichier non modifié)."
      [ -n "$WZ_JSON_MSG" ] && say "  Cause : $WZ_JSON_MSG" ;;
  esac
  return 0
}

# ---------- Programme principal ----------
wz_install_core() {
  local src="$WZ_SELF_DIR/Wizz.plugin.js"
  say ""
  say "=== Installation de Wizz ==="
  say ""
  if [ -z "$WZ_SELF_DIR" ] || [ ! -f "$src" ]; then
    say "ERREUR : Wizz.plugin.js est introuvable à côté du script."
    say "Dézippe TOUT le contenu de l'archive dans un dossier, puis relance."
    return 1
  fi
  if [ -L "$src" ]; then
    say "ERREUR : Wizz.plugin.js (à côté du script) est un lien symbolique : refusé, je n'écris jamais à travers un lien. Rien n'a été touché."
    return 1
  fi
  if [ -L "$WZ_BD/plugins/Wizz.plugin.js" ]; then
    say "ERREUR : $WZ_BD/plugins/Wizz.plugin.js est un lien symbolique : refusé, je n'écris jamais à travers un lien. Rien n'a été touché."
    say "Supprime ce lien à la main, puis relance."
    return 1
  fi
  if ! wz_find_discord; then
    say "ERREUR : Discord est introuvable (Discord.app dans /Applications ou ~/Applications)."
    say "Installe Discord depuis discord.com, lance-le une fois, puis relance ce programme."
    return 1
  fi
  say "Discord trouvé : $WZ_APP"
  local res=$WZ_RES bdcli=""
  if wz_bd_installed "$res"; then
    say "BetterDiscord est déjà installé pour cette version de Discord : rien à télécharger, Discord n'est pas fermé."
  else
    say "BetterDiscord n'est pas installé (ou pas pour cette version de Discord)."
    # Test d'écriture AVANT de fermer Discord
    if ! wz_dir_writable "$res"; then
      say_write_denied "$res"
      return 1
    fi
    if [ -n "${WIZZ_BDCLI_PATH:-}" ]; then
      bdcli=$WIZZ_BDCLI_PATH
      if [ ! -f "$bdcli" ] || [ ! -x "$bdcli" ]; then say "ERREUR : WIZZ_BDCLI_PATH introuvable ou non exécutable : $bdcli"; return 1; fi
    else
      if [ "${WIZZ_SKIP_NETCHECK:-}" != "1" ]; then
        if ! wz_network_ok; then
          say "ERREUR : pas d'accès à Internet (github.com injoignable)."
          say "Connecte-toi puis relance. Discord n'a pas été fermé ni modifié."
          return 1
        fi
      fi
      if ! wz_get_bdcli "$WZ_TMPWORK"; then
        say "Discord n'a pas été fermé ni modifié."
        return 1
      fi
      bdcli=$WZ_BDCLI_BIN
    fi
    local base=${TMPDIR:-/tmp}
    base=$(wz_strip_slash "$base")
    WZ_LOGFILE="$base/wizz-mac-bdcli-$(date +%Y%m%d-%H%M%S).log"

    # SNAPSHOT (lecture seule), AVANT toute fermeture de Discord et tout appel à bdcli
    if ! wz_take_snapshot "$res"; then
      say ""
      say "ERREUR : impossible de mémoriser l'état actuel de Discord."
      say "Par prudence l'installation n'a pas commencé : Discord n'a pas été fermé ni modifié."
      return 1
    fi
    if wz_discord_running "$WZ_APP"; then
      SN_RUNNING=1
    else
      SN_RUNNING=0
    fi
    # À partir d'ici une interruption (Ctrl+C, fermeture du Terminal) déclenche la remise à l'état initial.
    WZ_PHASE_ACTIVE=1

    # PHASE D'INSTALLATION : fermeture de Discord, bdcli, vérification sur disque.
    local failed=0 err=""
    if [ "$SN_RUNNING" = "1" ]; then
      WZ_DISCORD_WAS_RUNNING=1
      WZ_RELAUNCH_APP=$WZ_APP
      say "Fermeture de Discord..."
      if ! wz_stop_discord "$WZ_APP"; then
        failed=1
        err="Discord ne s'est pas fermé en ${WZ_QUIT_TICKS} s. Quitte-le (clic droit sur l'icône du Dock > Quitter) puis relance ce programme."
      fi
    fi
    if [ "$failed" = "0" ]; then
      if [ "$SN_RUNNING" = "1" ]; then
        say "Ne ferme pas cette fenêtre, Discord sera relancé à la fin de l'installation."
      else
        say "Ne ferme pas cette fenêtre pendant l'installation."
      fi
      say "Installation de BetterDiscord (bdcli install --channel stable, 3 minutes maximum)..."
      wz_run_bdcli "$bdcli" "$WZ_LOGFILE"
      if [ "$WZ_BDCLI_TIMEDOUT" = "1" ]; then
        failed=1
        err="bdcli ne s'est pas terminé dans le délai de 180 s : il a été arrêté. Quitte Discord complètement puis relance ce programme."
      else
        # Le dossier Resources reste CELUI DU SNAPSHOT (SN_RES) : jamais recalculé après bdcli (un second Discord.app
        # apparu entre-temps dans l'autre dossier d'applications ne doit être ni contrôlé ni touché).
        if ! wz_bd_installed "$SN_RES"; then failed=1; fi
      fi
    fi
    if [ "$failed" = "1" ]; then
      say ""
      if [ -n "$err" ]; then
        say "ERREUR : $err"
      else
        say "ERREUR : BetterDiscord n'a pas pu être installé (fichiers absents après bdcli)."
        say "Code de sortie de bdcli : $WZ_BDCLI_CODE"
      fi
      if [ -f "$WZ_LOGFILE" ]; then say "Journal : $WZ_LOGFILE"; fi
      if [ -f "$WZ_LOGFILE" ] && grep -qi 'did not exit' "$WZ_LOGFILE" 2>/dev/null; then
        say "Conseil : Discord ne s'est pas fermé à temps. Quitte-le (Dock > Quitter) puis relance."
      fi
      say ""
      say "Installation échouée: remise de Discord dans son état initial..."
      wz_install_rollback "$SN_RES"
      wz_print_rollback_report
      WZ_PHASE_ACTIVE=0
      say "Si Discord ne s'est pas relancé, lance-le à la main."
      return 1
    fi
    WZ_PHASE_ACTIVE=0
    if [ "$WZ_BDCLI_CODE" != "0" ]; then
      say ""
      say "AVERTISSEMENT : bdcli a renvoyé le code $WZ_BDCLI_CODE mais BetterDiscord est bien en place (vérifié sur disque)."
      say "Journal : $WZ_LOGFILE"
    else
      say "BetterDiscord installé (vérifié sur disque)."
    fi
  fi

  # Ici l'installation est réussie (ou déjà en place) : plus aucune remise à l'état initial possible.
  if ! wz_copy_plugin "$src"; then return 1; fi
  # Pré-activation : seulement si Discord est fermé (sinon BetterDiscord, déjà chargé, réécrirait plugins.json).
  if wz_discord_running "$WZ_APP"; then
    say "Discord est ouvert : pré-activation ignorée (active Wizz dans Paramètres > Plugins)."
  else
    wz_preactivate
  fi
  if [ -n "$WZ_LOGFILE" ] && [ "$WZ_BDCLI_CODE" = "0" ] && [ -f "$WZ_LOGFILE" ]; then rm -f "$WZ_LOGFILE" 2>/dev/null || true; fi
  return 0
}

wz_on_exit() {
  wz_finalize_discord
  wz_cleanup_work
  wz_lock_exit
}

# Interruption (Ctrl+C, kill, fermeture du Terminal). Ordre : tuer l'arbre de bdcli ; si la phase d'installation est
# active, remise à l'état initial + rapport ; PUIS (par le trap EXIT : wz_on_exit) relance de Discord, nettoyage du
# dossier temporaire, libération du verrou. Les signaux sont ignorés pendant le traitement (aucune ré-entrée) et
# aucune erreur ne l'interrompt (pas de set -e ; chaque étape est protégée).
wz_on_signal() {
  local name=$1 code=$2
  trap '' INT TERM HUP PIPE
  say ""
  say "Interruption reçue ($name) : je remets les choses en ordre avant de quitter. Ne ferme pas cette fenêtre."
  if [ -n "$WZ_BDCLI_PID" ]; then
    wz_kill_tree "$WZ_BDCLI_PID" || true
    WZ_BDCLI_PID=""
  fi
  if [ "$WZ_PHASE_ACTIVE" = "1" ]; then
    WZ_PHASE_ACTIVE=0
    say "Installation interrompue : remise de Discord dans son état initial..."
    wz_install_rollback "$SN_RES" || true
    wz_print_rollback_report || true
  fi
  exit "$code"
}

wz_install_main() {
  wz_init_env install || return 1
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
  trap 'wz_on_signal INT 130' INT
  trap 'wz_on_signal TERM 143' TERM
  trap 'wz_on_signal HUP 129' HUP
  if ! wz_make_work; then
    say "ERREUR : impossible de créer un dossier temporaire. Rien n'a été modifié."
    wz_lock_exit
    return 1
  fi
  local code=1
  wz_install_core
  code=$?
  wz_finalize_discord
  wz_cleanup_work
  if [ "$code" = "0" ]; then
    say ""
    say "=== Terminé ==="
    if [ "$WZ_PREACT" = "1" ]; then
      say "Wizz devrait être actif dès que Discord a démarré. Vérifie dans Discord :"
      say "  Paramètres > Plugins > Wizz (active-le s'il est coupé)."
    else
      say "Dans Discord : Paramètres > Plugins > active Wizz."
    fi
    say "Si le plugin n'apparaît pas, recharge Discord avec Cmd+R."
  fi
  wz_lock_exit
  return "$code"
}

if [ "${WIZZ_LIB_ONLY:-}" = "1" ]; then
  return 0 2>/dev/null || exit 0
fi

wz_install_main
exit $?
