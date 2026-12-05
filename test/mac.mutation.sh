#!/bin/bash
# VÉRIFICATION PAR MUTATION de test/mac.test.sh (à lancer à la main, JAMAIS en routine).
# Pour chaque protection essentielle, ce script fabrique une COPIE des moteurs où la protection est neutralisée
# (dans un dossier mktemp -d portant le marqueur .wizz-mutation-copy), lance le harnais contre cette copie
# (WIZZ_MAC_TEST_SRC_DIR) et exige que le harnais ÉCHOUE (code ≠ 0). Si le harnais réussit malgré la mutation,
# il ne protège pas cette garde : le script sort en erreur. Les scripts du dépôt ne sont jamais modifiés.
# Neutralisations : (1) test d'écriture, (2) test « déjà installé », (3) vérification du hash,
# (4) retour à l'état initial, (5) gardes de safe_rm_tree (chemin autorisé), (6) refus du chemin vide / « / »,
# (7) remise à l'état initial sur signal, (8) arrêt de l'arbre de bdcli sur signal, (9) protection de
# data/betterdiscord.asar (autre injection), (10) instantané des index.js de desktop_core, (11) contrôle de la ligne
# de commande du détenteur du verrou, (12) refus des liens symboliques à l'écriture, (13) find en échec masqué,
# (14) tee non protégé contre Ctrl+C dans le lanceur, (15) remise à l'état initial sur un dossier recalculé après bdcli,
# (16) verrou : lien symbolique accepté, (17) verrou : reste .stale.<pid> non traité, (18) clé plugins.json comparée sans
# tenir compte de la casse, (19) perl absent non détecté, (20) signaux non masqués pendant la restauration, (21) perl absent :
# data/stable créé quand même, (22) garde du mode test sans perl.
# Pour CHAQUE mutation, la première ligne FAIL de la sortie du harnais est affichée (avant suppression du dossier de mutation) :
# elle permet de distinguer une vraie mort (le test visé échoue) d'un échec sans rapport (ex. mutation qui casse la syntaxe).
# ATTENTION (5) et (6) : le harnais remplace « rm » par une fonction inoffensive dans ses tests unitaires et ses
# moteurs ne tournent que sur des arbres factices : même neutralisée, la garde ne peut pas supprimer de vrai fichier.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(dirname "$HERE")/install
BASE=${TMPDIR:-/tmp}
BASE=${BASE%/}
M=$(mktemp -d "$BASE/wizz-mac-mutation.XXXXXX") || exit 1
case "$M" in /*) ;; *) exit 1 ;; esac
: > "$M/.wizz-mutation-root"
status=0
n=0
run_mutation() { # $1 = nom, $2 = fichier (install|uninstall|both), $3 = programme perl appliqué avec -0pi
  local name=$1 which=$2 prog=$3 d f changed=0 cause
  n=$((n + 1))
  d="$M/m$n"; mkdir -p "$d"; : > "$d/.wizz-mutation-copy"
  cp "$SRC/wizz-mac-install.sh" "$SRC/wizz-mac-uninstall.sh" "$SRC/Wizz-Mac.command" "$d/"
  for f in wizz-mac-install.sh wizz-mac-uninstall.sh Wizz-Mac.command; do
    case "$which:$f" in
      both:wizz-mac-*|install:wizz-mac-install.sh|uninstall:wizz-mac-uninstall.sh|launcher:Wizz-Mac.command)
        cp "$d/$f" "$d/$f.orig"
        perl -0pi -e "$prog" "$d/$f"
        if ! cmp -s "$d/$f" "$d/$f.orig"; then changed=1; fi
        rm -f "$d/$f.orig" ;;
    esac
  done
  if [ "$changed" = 0 ]; then echo "ERREUR  mutation « $name » : le motif n'a rien modifié (script de mutation à mettre à jour)"; status=1; return; fi
  if WIZZ_MAC_TEST_SRC_DIR="$d" bash "$HERE/mac.test.sh" >"$d/out.txt" 2>&1; then
    echo "SURVIVANTE  « $name » : le harnais a réussi malgré la mutation (garde non protégée)"; status=1
  else
    # cause = première ligne FAIL ; à défaut, dernière ligne non vide de la sortie (échec sans rapport avec un test)
    cause=$(grep -m1 '^FAIL' "$d/out.txt")
    if [ -z "$cause" ]; then cause="(aucune ligne FAIL) $(grep -v '^[[:space:]]*$' "$d/out.txt" | tail -n 1)"; fi
    echo "TUÉE  « $name » : le harnais échoue comme attendu"
    echo "        première cause : $cause"
  fi
}
run_mutation "test d'écriture" install 's/if ! wz_dir_writable "\$res"; then/if false; then/'
run_mutation "test « déjà installé »" install 's/(wz_bd_installed\(\) \{\n)/$1  return 1\n/'
run_mutation "vérification du hash" install 's/\[ "\$actual" != "\$sha" \]/false/'
run_mutation "retour à l'état initial" install 's/wz_install_rollback "\$SN_RES"\n/:\n/'
run_mutation "safe_rm_tree : racines autorisées" both 's/(wz_path_allowed\(\) \{\n)/$1  WZ_MATCHED_ROOT=\$p\n  return 0\n/'
run_mutation "safe_rm_tree : chemin vide et chemin non absolu" both 's/  if \[ -z "\$p" \]; then say "safe_rm_tree : chemin vide[^\n]*\n//; s/  if ! wz_is_clean_abs "\$p"; then say "safe_rm_tree[^\n]*\n//'
run_mutation "signal : pas de retour à l'état initial" install 's/    wz_install_rollback "\$SN_RES" \|\| true\n/    :\n/'
run_mutation "signal : l'arbre de bdcli n'est pas tué" install 's/    wz_kill_tree "\$WZ_BDCLI_PID" \|\| true\n/    :\n/'
run_mutation "data\/betterdiscord.asar supprimé même si une autre injection le mentionne" install 's/if \[ -n "\$SC_ITEMS" \]; then\n        RB_KEPT_ASAR=1/if false; then\n        RB_KEPT_ASAR=1/'
run_mutation "instantané desktop_core vide" install 's/wz_desktop_core_inventory > "\$SN_DCINV" \|\| return 1/: > "\$SN_DCINV"/'
run_mutation "verrou : ligne de commande du détenteur ignorée" both 's/(case "\$cmd" in \*wizz-mac\*\) return 0 ;; esac\n  )return 1/${1}return 0/'
run_mutation "liens symboliques : écriture à travers un lien permise" install 's/\[ -L "\$src" \]/false/g; s/\[ -L "\$dst" \]/false/g; s/\[ -L "\$WZ_BD\/plugins\/Wizz.plugin.js" \]/false/g'
run_mutation "find en échec : inventaire incomplet accepté" both 's/if \[ "\$rc" -ne 0 \]; then\n    say "Lecture impossible/if false; then\n    say "Lecture impossible/'
run_mutation "lanceur : tee non protégé contre SIGINT" launcher 's/\(trap \x27\x27 INT HUP; exec tee/(exec tee/g'
run_mutation "remise à l'état initial sur un dossier recalculé après bdcli" install 's/      wz_install_rollback "\$SN_RES"\n/      wz_find_discord\n      wz_install_rollback "\$WZ_RES"\n/'
run_mutation "verrou : lien symbolique accepté" both 's/if \[ -L "\$WZ_LOCKDIR" \]; then/if false; then/'
run_mutation "verrou : reste .stale.<pid> non traité" both 's/if \[ -e "\$stale" \] \|\| \[ -L "\$stale" \]; then\n      if \[ -L "\$stale" \]; then/if false; then\n      if [ -L "\$stale" ]; then/'
run_mutation "plugins.json : clé comparée sans tenir compte de la casse" both 's/grep \{ \$_ eq \$key \} keys %\$obj/grep { lc(\$_) eq lc(\$key) } keys %\$obj/'
run_mutation "perl absent non détecté (plan et pré-activation)" both 's/WZ_JSON_STATUS="noperl"/WZ_JSON_STATUS="failed"/'
run_mutation "désinstalleur : signaux non masqués pendant la restauration" uninstall 's/wz_mask_signals\(\) \{ trap \x27\x27 INT TERM HUP; \}/wz_mask_signals() { :; }/'
run_mutation "perl absent : data/stable créé quand même" install 's/      say "perl introuvable: l\x27activation du plugin devra se faire à la main \(Paramètres > Plugins > Wizz\)."\n      return 0 ;;/      mkdir -p "\$dir"\n      say "perl introuvable: l\x27activation du plugin devra se faire à la main (Paramètres > Plugins > Wizz)."\n      return 0 ;;/'
run_mutation "mode test : garde du vrai HOME sans perl acceptée" both 's/    if \[ -z "\$realhome" \]; then\n/    if false; then\n/'
# Nettoyage de la seule racine de mutation : fonction de garde dédiée (marqueur, motif de nom, pas de lien, pas HOME).
safe_rm_mutation_root() {
  local p=${1-}
  [ -n "$p" ] || return 1
  case "$p" in /?*) ;; *) return 1 ;; esac
  [ "$p" != "/" ] && [ "$p" != "${HOME:-}" ] || return 1
  [ ! -L "$p" ] && [ -d "$p" ] && [ -f "$p/.wizz-mutation-root" ] || return 1
  case "${p##*/}" in wizz-mac-mutation.??????) ;; *) return 1 ;; esac
  rm -rf -- "$p"
}
safe_rm_mutation_root "$M" || echo "Dossier de mutation non supprimé : $M"
exit "$status"
