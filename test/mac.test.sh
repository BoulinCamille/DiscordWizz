#!/bin/bash
# Tests de install/wizz-mac-install.sh, install/wizz-mac-uninstall.sh et install/Wizz-Mac.command
# sur des arborescences FACTICES (jamais le vrai Discord, jamais le vrai ~/Library).
#
# Usage : bash test/mac.test.sh   (ou : node test/mac.test.mjs)
# Les seuls scripts testés sont ceux du dépôt (install/) ; seul le script de mutation (test/mac.mutation.sh)
# peut viser une copie modifiée, et uniquement si le dossier porte le marqueur .wizz-mutation-copy.
#
# SÛR PAR CONSTRUCTION (même architecture que les harnais Windows) :
#  - un dossier de test NEUF (mktemp -d) porte le marqueur .wizz-test-root ; les arbres factices (applications,
#    home) portent .wizz-fake-root ; HOME, TMPDIR et toutes les variables WIZZ_* sont redirigés vers cet arbre
#    AVANT toute exécution ou tout "source" d'un moteur, via "env -i" : rien n'est hérité du vrai environnement ;
#  - WIZZ_NO_PROCESS=1 et WIZZ_NO_NETWORK=1 partout, sauf scénarios à espions (osascript/open/ps/kill espions,
#    jamais de vrai processus Discord) ; WIZZ_BDCLI_PATH vaut par défaut un faux bdcli PIÈGE (marqueur si appelé) ;
#  - les stubs osascript/open/curl/tar sont des PIÈGES : appelés hors scénario prévu, ils écrivent TRAP-CALLED ;
#    ce marqueur doit être ABSENT à la fin ;
#  - les tests unitaires de wz_safe_rm_tree remplacent "rm" par une fonction qui n'exécute RIEN hors de la racine
#    de test (même si la garde du moteur était cassée) et journalise chaque appel ;
#  - témoin de non-contamination : le vrai ~/Library/Application Support/BetterDiscord, /Applications/Discord.app,
#    ~/Applications/Discord.app et les wizz-mac* du vrai TMPDIR ne doivent pas changer ;
#  - nettoyage final par wz_safe_rm_tree sur la seule racine de test (racine enregistrée, marqueur exigé), aussi
#    en cas d'interruption ou d'erreur (trap EXIT/INT/TERM/HUP : arrête les processus lancés par le harnais et
#    supprime la racine de test) ;
#  - le harnais ne tue QUE les processus qu'il a lancés lui-même (pids mémorisés dans HARN_PIDS) ET dont la ligne de
#    commande (ps -p <pid> -o command=) correspond encore au processus attendu (wizz-mac-holder, sleep, ou un chemin de la
#    racine de test) : un pid réattribué à un autre programme n'est JAMAIS tué. Un pid est retiré de HARN_PIDS dès qu'il a
#    été attendu (wait). Limite assumée : entre le contrôle et le kill il reste une fenêtre de quelques millisecondes.
# Code de sortie : 0 si tout passe ET si le nombre d'assertions est celui attendu (section par section), 1 sinon.

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(dirname "$HERE")
SRC="$REPO/install"
if [ -n "${WIZZ_MAC_TEST_SRC_DIR:-}" ]; then
  if [ -f "$WIZZ_MAC_TEST_SRC_DIR/.wizz-mutation-copy" ]; then
    SRC=$WIZZ_MAC_TEST_SRC_DIR
    echo "ATTENTION : scripts testés = copie de mutation : $SRC"
  else
    echo "FAIL  WIZZ_MAC_TEST_SRC_DIR sans marqueur .wizz-mutation-copy : refusé."
    exit 1
  fi
fi

PASS=0; FAIL=0; SKIP=0; DECL=0; META=0; SKIP_LIST=""
HARN_PIDS=()

if [ "$(id -u)" = "0" ]; then
  echo "FAIL  ne lance pas ces tests en root."
  exit 1
fi
case "$(uname -s)" in
  Darwin|Linux) ;;
  *) echo "FAIL  système non géré : $(uname -s)"; exit 1 ;;
esac
for f in "$SRC/wizz-mac-install.sh" "$SRC/wizz-mac-uninstall.sh" "$SRC/Wizz-Mac.command"; do
  if [ ! -f "$f" ]; then echo "FAIL  introuvable : $f"; exit 1; fi
done
# Avant TOUT source ou exécution : les moteurs doivent porter les marqueurs de sécurité attendus.
for marker in WIZZ_NO_PROCESS WIZZ_LIB_ONLY wz_init_env .wizz-fake-root wz_safe_rm_tree WIZZ_TEST_ALLOW_NONMAC WIZZ_BDCLI_PATH; do
  if ! grep -Fq -- "$marker" "$SRC/wizz-mac-install.sh"; then echo "FAIL  l'installateur ne contient pas le marqueur de sécurité \"$marker\" : abandon, rien n'a été exécuté."; exit 1; fi
done
for marker in WIZZ_NO_PROCESS WIZZ_LIB_ONLY wz_init_env .wizz-fake-root wz_safe_rm_tree --plan-only PLAN-INJECTED; do
  if ! grep -Fq -- "$marker" "$SRC/wizz-mac-uninstall.sh"; then echo "FAIL  le désinstalleur ne contient pas le marqueur de sécurité \"$marker\" : abandon, rien n'a été exécuté."; exit 1; fi
done
command -v perl >/dev/null 2>&1 || { echo "FAIL  perl est requis par le harnais."; exit 1; }

SYSPATH=$PATH
REAL_HOME=$(perl -e 'my @p = getpwuid($<); print $p[7]')
REAL_TMP=${TMPDIR:-/tmp}
REAL_TMP=${REAL_TMP%/}
[ -n "$REAL_TMP" ] || REAL_TMP=/tmp
if [ -z "$REAL_HOME" ] || [ "$REAL_HOME" = "/" ]; then echo "FAIL  vrai dossier personnel introuvable."; exit 1; fi

# ---------- Témoin de non-contamination (LECTURE SEULE du vrai système) ----------
W_BD_BEFORE=$(ls -laR "$REAL_HOME/Library/Application Support/BetterDiscord" 2>&1 | cksum)
W_APPS_BEFORE=$(ls -d /Applications/Discord.app "$REAL_HOME/Applications/Discord.app" 2>&1 | cksum)
W_TMP_BEFORE=$(ls -A "$REAL_TMP" 2>/dev/null | grep '^wizz-mac' | LC_ALL=C sort | cksum)

# ---------- Racine de test (neuve) ----------
T=$(mktemp -d "$REAL_TMP/wizz-mac-test.XXXXXX") || { echo "FAIL  mktemp"; exit 1; }
case "$T" in /*) ;; *) echo "FAIL  racine de test non absolue"; exit 1 ;; esac
: > "$T/.wizz-test-root"
STUBS="$T/stubs"; TRAPDIR="$T/trap"; mkdir -p "$STUBS" "$TRAPDIR" "$T/c" "$T/g/apps" "$T/g/home" "$T/g/tmp"
: > "$T/g/apps/.wizz-fake-root"; : > "$T/g/home/.wizz-fake-root"
# Environnement GLOBAL redirigé vers l'arbre factice, une fois pour toutes (jamais retiré).
export HOME="$T/g/home" TMPDIR="$T/g/tmp"
export WIZZ_APPS_DIR="$T/g/apps" WIZZ_HOME="$T/g/home" WIZZ_NO_PROCESS=1 WIZZ_NO_NETWORK=1 WIZZ_TEST_ALLOW_NONMAC=1
export WIZZ_BDCLI_PATH="$STUBS/bdcli-trap"

# ---------- Nettoyage garanti (EXIT, INT, TERM, HUP) ----------
# Le script de nettoyage final est écrit tout de suite : il charge le moteur et supprime la racine de test par
# wz_safe_rm_tree (racine enregistrée, marqueur .wizz-test-root exigé). Le harnais ne tue que les pids qu'il a lancés.
cat > "$T/final.sh" <<'EOF'
set -u
WIZZ_LIB_ONLY=1
. "$T_ENGINE"
wz_init_env install || exit 90
wz_register_extra_root "$T_ROOT" || exit 91
case "${T_ROOT##*/}" in wizz-mac-test.?*) ;; *) exit 92 ;; esac
wz_safe_rm_tree "$T_ROOT"
EOF
track_pid() { HARN_PIDS+=("$1"); }
untrack_pid() { # retire un pid de HARN_PIDS (déjà attendu ou vérifié mort) ; bash 3.2 : reconstruction du tableau
  local p keep=()
  for p in ${HARN_PIDS[@]+"${HARN_PIDS[@]}"}; do
    if [ "$p" != "$1" ]; then keep+=("$p"); fi
  done
  HARN_PIDS=(${keep[@]+"${keep[@]}"})
}
proc_is() { # $1 = pid ; reste = motifs : vrai si la ligne de commande actuelle du pid contient l'un d'eux
  local c pid=$1 pat
  shift
  c=$(ps -p "$pid" -o command= 2>/dev/null) || return 1
  [ -n "$c" ] || return 1
  for pat in "$@"; do
    case "$c" in *"$pat"*) return 0 ;; esac
  done
  return 1
}
proc_ours() { proc_is "$1" wizz-mac-holder sleep "${T:-/nonexistent-root}"; }
safe_kill() { # $1 = signal (ex. -TERM), $2 = pid : ne tue que si le pid est encore un de NOS processus
  proc_ours "$2" || return 1
  kill "$1" "$2" 2>/dev/null
}
alive() { local s; s=$(ps -o stat= -p "$1" 2>/dev/null); [ -n "$s" ] || return 1; case "$s" in Z*) return 1 ;; esac; return 0; }
none_alive() { local p; for p in "$@"; do if [ -n "$p" ] && alive "$p"; then echo "vivant : $p"; return 1; fi; done; return 0; }
kill_tracked() {
  local p
  for p in ${HARN_PIDS[@]+"${HARN_PIDS[@]}"}; do
    if proc_ours "$p"; then kill "$p" 2>/dev/null || true; fi
  done
}
remove_root() { # supprime la racine de test ; renvoie le code de wz_safe_rm_tree
  [ -n "${T:-}" ] && [ -d "$T" ] || return 0
  cd "$HERE" 2>/dev/null || cd /
  chmod -R u+rwX "$T" 2>/dev/null || true
  env -i "PATH=$SYSPATH" "HOME=$T/g/home" "TMPDIR=$T/g/tmp" "WIZZ_APPS_DIR=$T/g/apps" "WIZZ_HOME=$T/g/home" "WIZZ_BDCLI_PATH=$T/stubs/bdcli-trap" \
    WIZZ_NO_PROCESS=1 WIZZ_NO_NETWORK=1 WIZZ_TEST_ALLOW_NONMAC=1 "T_ENGINE=$SRC/wizz-mac-install.sh" "T_ROOT=$T" bash "$T/final.sh" >/dev/null 2>&1
}
harness_cleanup() { kill_tracked; remove_root || true; }
trap harness_cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# ---------- Infrastructure d'assertions ----------
pass() { PASS=$((PASS + 1)); echo "PASS  $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL  $1"; if [ -n "${OUT-}" ]; then printf '%s\n' "$OUT" | tail -n 6 | sed 's/^/      | /'; fi; }
# t <nom> <commande...> : réussit si la commande renvoie 0.
t() { local name=$1; shift; if "$@" >/dev/null 2>&1; then pass "$name"; else fail "$name"; fi; }
tskip() { SKIP=$((SKIP + 1)); echo "SKIP  $1  ($2)"; SKIP_LIST="$SKIP_LIST  - $1 ($2)"$'\n'; }
SEC_NAME=""; SEC_EXP=0; SEC_START=0
section() { SEC_NAME=$1; SEC_EXP=$2; SEC_START=$((PASS + FAIL + SKIP)); DECL=$((DECL + $2)); echo; echo "=== $1 (assertions attendues : $2)"; }
endsection() {
  local got=$((PASS + FAIL + SKIP - SEC_START))
  if [ "$got" != "$SEC_EXP" ]; then FAIL=$((FAIL + 1)); META=$((META + 1)); echo "FAIL  section $SEC_NAME : assertions attendues $SEC_EXP, obtenues $got (assertions perdues ou en trop)"; fi
}
has() { printf '%s' "$1" | grep -Fq -- "$2"; }
nothas() { ! has "$1" "$2"; }
eq() { [ "$1" = "$2" ]; }
ex() { [ -e "$1" ] || [ -L "$1" ]; }
nex() { ! ex "$1"; }
spy_has() { grep -Fq -- "$1" "$SPYF"; }
spy_not() { ! grep -Fq -- "$1" "$SPYF"; }
spy_seq() { awk '{ print $1 }' "$SPYF" | paste -sd' ' -; }
spy_order() { # vrai si la PREMIÈRE ligne contenant chaque motif arrive dans l'ordre donné
  local prev=0 n pat
  for pat in "$@"; do
    n=$(grep -Fn -- "$pat" "$SPYF" | head -n 1 | cut -d: -f1)
    if [ -z "$n" ] || [ "$n" -le "$prev" ]; then return 1; fi
    prev=$n
  done
  return 0
}
spy_count() { grep -Fc -- "$1" "$SPYF"; }
H() {
  local h
  if command -v shasum >/dev/null 2>&1; then h=$(shasum -a 256); else h=$(sha256sum); fi
  printf '%s' "${h%% *}"
}
fsha() { if [ -f "$1" ]; then H < "$1"; else printf 'ABSENT'; fi; }
sig() {
  [ -e "$1" ] || { echo ABSENT; return 0; }
  ( cd "$1" && find . -print | LC_ALL=C sort | while IFS= read -r p; do
      if [ -L "$p" ]; then echo "$p -> link"
      elif [ -f "$p" ]; then echo "$p $(wc -c < "$p" | tr -d ' ') $(fsha "$p")"
      else echo "$p"; fi
    done )
}
jget() {
  perl -MJSON::PP -e '
    my ($f, $k) = @ARGV;
    open(my $h, "<:raw", $f) or do { print "NOFILE"; exit };
    local $/; my $x = <$h>; close $h;
    my $d = eval { JSON::PP->new->utf8->decode($x) };
    if (!$d || ref($d) ne "HASH") { print "BAD"; exit }
    print exists $d->{$k} ? JSON::PP->new->allow_nonref->encode($d->{$k}) : "MISSING";
  ' "$1" "$2"
}
no_bom() { [ "$(head -c 3 "$1" | od -An -tx1 | tr -d ' \n')" != "efbbbf" ]; }

PLUGIN_TEXT=$'/**\n * @name Wizz\n */\nconsole.log("wizz test");\n'
ASAR_CONTENT=$(printf 'ORIGINAL-ASAR-%.0s' $(seq 1 300))
ASAR_SHA=$(printf '%s' "$ASAR_CONTENT" | H)

# ---------- Stubs (PATH préfixé pour les moteurs) ----------
cat > "$STUBS/bdcli-trap" <<'EOF'
#!/bin/bash
echo "bdcli-trap $*" >> "${TRAPDIR:-/dev/null}/TRAP-CALLED"
exit 1
EOF
cat > "$STUBS/bdcli-fake" <<'EOF'
#!/bin/bash
if [ -z "${FAKE_RES:-}" ] || [ -z "${FAKE_BD:-}" ] || [ -z "${SPY:-}" ]; then echo "bdcli (non configuré) $*" >> "${TRAPDIR:-/dev/null}/TRAP-CALLED"; exit 1; fi
echo "bdcli $*" >> "$SPY"
inject() {
  if [ -f "$FAKE_RES/app.asar" ]; then mv "$FAKE_RES/app.asar" "$FAKE_RES/betterdiscord.app.asar"; fi
  mkdir -p "$FAKE_RES/app"
  printf '// BetterDiscord\nrequire("x");\n' > "$FAKE_RES/app/index.js"
  printf '{"name":"discord"}' > "$FAKE_RES/app/package.json"
}
bdtree() {
  mkdir -p "$FAKE_BD/data/stable" "$FAKE_BD/plugins" "$FAKE_BD/themes" "$FAKE_BD/data/canary" "$FAKE_BD/data/ptb" "$FAKE_BD/data/development"
  [ -e "$FAKE_BD/data/stable/settings.json" ] || printf '{}' > "$FAKE_BD/data/stable/settings.json"
}
case "${FAKE_BDCLI_MODE:-ok}" in
  ok) inject; bdtree; printf 'bd-asar-content' > "$FAKE_BD/data/betterdiscord.asar"; echo "BetterDiscord installed"; exit 0 ;;
  ok_exit1) inject; bdtree; printf 'bd-asar-content' > "$FAKE_BD/data/betterdiscord.asar"; echo "installed but exit 1"; exit 1 ;;
  half) inject; bdtree; echo "half done"; exit 0 ;;
  rename_exit1) [ -f "$FAKE_RES/app.asar" ] && mv "$FAKE_RES/app.asar" "$FAKE_RES/betterdiscord.app.asar"; mkdir -p "$FAKE_BD/data/stable"; printf '{}' > "$FAKE_BD/data/stable/misc.json"; echo "error after rename" >&2; exit 1 ;;
  rename_modify) [ -f "$FAKE_RES/app.asar" ] && mv "$FAKE_RES/app.asar" "$FAKE_RES/betterdiscord.app.asar"; printf 'EXTRA' >> "$FAKE_RES/betterdiscord.app.asar"; exit 1 ;;
  fail) echo "Discord did not exit" >&2; exit 1 ;;
  half_second) inject; bdtree; echo "half done"
        if [ -n "${FAKE_RES2:-}" ]; then mkdir -p "$FAKE_RES2/app"; printf 'AUTRE-DISCORD' > "$FAKE_RES2/app.asar"; printf 'a moi' > "$FAKE_RES2/app/keep.txt"; fi
        exit 0 ;;
  slow) inject; bdtree; sleep 30 & sp=$!
        if [ -n "${FAKE_PIDDIR:-}" ]; then echo $$ > "$FAKE_PIDDIR/bdcli.pid"; echo "$sp" > "$FAKE_PIDDIR/sleep.pid"; fi
        wait "$sp"; exit 0 ;;
  asar_noinject) bdtree; printf 'bd-asar-content' > "$FAKE_BD/data/betterdiscord.asar"; echo "asar sans injection" >&2; exit 1 ;;
  dc_modify) [ -n "${FAKE_DC:-}" ] || exit 1; mkdir -p "$(dirname "$FAKE_DC")"; printf '// BetterDiscord modifie par bdcli\n' >> "$FAKE_DC"; echo "desktop_core touche" >&2; exit 1 ;;
esac
exit 1
EOF
cat > "$STUBS/osascript" <<'EOF'
#!/bin/bash
[ -n "${TRAPDIR:-}" ] || exit 99
if [ "${FAKE_PROC_OK:-}" != "1" ]; then echo "osascript $*" >> "$TRAPDIR/TRAP-CALLED"; exit 1; fi
case "$*" in
  *'quit app'*)
    echo "osascript quit" >> "$SPY"
    if [ "${FAKE_QUIT_MODE:-ok}" = "ok" ] && [ -n "${FAKE_PS_STATE:-}" ]; then : > "$FAKE_PS_STATE"; fi
    exit 0 ;;
esac
echo "osascript-dialog $*" >> "$SPY"
q=${FAKE_OSA_Q:-}
ans="BTN:OK"
if [ -n "$q" ] && [ -s "$q" ]; then ans=$(head -n 1 "$q"); tail -n +2 "$q" > "$q.new"; mv "$q.new" "$q"; fi
case "$ans" in
  BTN:*) printf '%s\n' "${ans#BTN:}"; exit 0 ;;
  CANCEL) echo "execution error: User canceled. (-128)" >&2; exit 1 ;;
  *) echo "osascript: boom" >&2; exit 2 ;;
esac
EOF
cat > "$STUBS/open" <<'EOF'
#!/bin/bash
[ -n "${TRAPDIR:-}" ] || exit 99
if [ "${FAKE_PROC_OK:-}" != "1" ]; then echo "open $*" >> "$TRAPDIR/TRAP-CALLED"; exit 1; fi
a=absent
if [ -n "${FAKE_RES:-}" ] && [ -f "$FAKE_RES/app.asar" ]; then a=present; fi
echo "open $* | asar=$a" >> "$SPY"
exit 0
EOF
cat > "$STUBS/ps" <<'EOF'
#!/bin/bash
# ps -p <pid> (contrôle du détenteur du verrou) : toujours le vrai ps.
case " $* " in *" -p "*) exec /bin/ps "$@" ;; esac
if [ -n "${FAKE_PS_STATE:-}" ]; then
  case "$*" in *ppid*) if [ "${FAKE_PS_REAL_PPID:-}" = "1" ]; then exec /bin/ps "$@"; fi; exit 0 ;; esac
  if [ -f "$FAKE_PS_STATE" ]; then cat "$FAKE_PS_STATE"; fi
  exit 0
fi
exec /bin/ps "$@"
EOF
# Espion de la commande de hachage (journalise seulement si FAKE_SHA_SPY=1) : sert à vérifier l'ORDRE curl -> hash -> tar.
HASHCMD=shasum; command -v shasum >/dev/null 2>&1 || HASHCMD=sha256sum
REAL_HASH=$(command -v "$HASHCMD")
cat > "$STUBS/$HASHCMD" <<EOF
#!/bin/bash
if [ "\${FAKE_SHA_SPY:-}" = "1" ] && [ -n "\${SPY:-}" ]; then echo "$HASHCMD \$*" >> "\$SPY"; fi
exec "$REAL_HASH" "\$@"
EOF
cat > "$STUBS/killspy" <<'EOF'
#!/bin/bash
echo "kill $*" >> "$SPY"
[ "${FAKE_KILL_MODE:-ok}" = "ignore" ] && exit 0
for a in "$@"; do pid=$a; done
if [ -f "${FAKE_PS_STATE:-/nonexistent}" ]; then
  grep -v "^ *$pid " "$FAKE_PS_STATE" > "$FAKE_PS_STATE.n"
  mv "$FAKE_PS_STATE.n" "$FAKE_PS_STATE"
fi
exit 0
EOF
cat > "$STUBS/curl" <<'EOF'
#!/bin/bash
[ -n "${TRAPDIR:-}" ] || exit 99
if [ "${FAKE_CURL_MODE:-}" != "download" ]; then echo "curl $*" >> "$TRAPDIR/TRAP-CALLED"; exit 7; fi
echo "curl $*" >> "$SPY"
out=""; prev=""
for a in "$@"; do if [ "$prev" = "-o" ]; then out=$a; fi; prev=$a; done
if [ -n "$out" ]; then printf 'FAKE-ARCHIVE' > "$out"; fi
exit 0
EOF
cat > "$STUBS/tar" <<'EOF'
#!/bin/bash
[ -n "${TRAPDIR:-}" ] || exit 99
if [ "${FAKE_TAR_MODE:-}" != "ok" ]; then echo "tar $*" >> "$TRAPDIR/TRAP-CALLED"; exit 1; fi
echo "tar $*" >> "$SPY"
dest=""; prev=""
for a in "$@"; do if [ "$prev" = "-C" ]; then dest=$a; fi; prev=$a; done
mkdir -p "$dest/bdcli_x"
printf '#!/bin/bash\nexit 0\n' > "$dest/bdcli_x/bdcli"
exit 0
EOF
cat > "$STUBS/id" <<'EOF'
#!/bin/bash
if [ "${1:-}" = "-u" ] && [ -n "${FAKE_UID:-}" ]; then echo "$FAKE_UID"; exit 0; fi
exec /usr/bin/id "$@"
EOF
cat > "$STUBS/uname" <<'EOF'
#!/bin/bash
case "${1:-}" in
  -s) if [ -n "${FAKE_UNAME_S:-}" ]; then echo "$FAKE_UNAME_S"; exit 0; fi ;;
  -m) if [ -n "${FAKE_UNAME_M:-}" ]; then echo "$FAKE_UNAME_M"; exit 0; fi ;;
esac
exec /usr/bin/uname "$@"
EOF
chmod 755 "$STUBS"/*

# ---------- Cas de test ----------
CASE=""; CA=""; CH=""; CP=""; CT=""; CBD=""; CRES=""; SPYF=""; CASE_BDCLI=""
XENV=(); XUNSET=()
OUT=""; CODE=0

mk_case() { # $1 = nom, $2 = "weird" pour des chemins avec espaces, accents, parenthèses et &
  CASE="$T/c/$1"
  if [ "${2-}" = "weird" ]; then
    CA="$CASE/Appli é (x) & co"; CH="$CASE/Utilisateur Éric (copie) & fils"; CP="$CASE/Wizz pkg (v2) é&"; CT="$CASE/tmp (é) &"
  else
    CA="$CASE/apps"; CH="$CASE/home"; CP="$CASE/pkg"; CT="$CASE/tmp"
  fi
  mkdir -p "$CA" "$CH" "$CP" "$CT"
  : > "$CA/.wizz-fake-root"; : > "$CH/.wizz-fake-root"
  cp "$SRC/wizz-mac-install.sh" "$SRC/wizz-mac-uninstall.sh" "$CP/"
  printf '%s' "$PLUGIN_TEXT" > "$CP/Wizz.plugin.js"
  CBD="$CH/Library/Application Support/BetterDiscord"
  CRES="$CA/Discord.app/Contents/Resources"
  SPYF="$CASE/spy.log"; : > "$SPYF"
  CASE_BDCLI="$STUBS/bdcli-trap"
  XENV=(); XUNSET=(); STDIN_TEXT_SET=0
  unset STDIN_TEXT 2>/dev/null || true
}

# Exécute un script avec un environnement ENTIÈREMENT reconstruit (env -i).
ENVARGS=()
_envargs() { # construit ENVARGS (environnement COMPLET des moteurs) à partir de XENV / XUNSET
  local base=("PATH=$STUBS:$SYSPATH" "HOME=$CH" "TMPDIR=$CT" "WIZZ_APPS_DIR=$CA" "WIZZ_HOME=$CH" "WIZZ_BDCLI_PATH=$CASE_BDCLI"
    "WIZZ_NO_PROCESS=1" "WIZZ_NO_NETWORK=1" "WIZZ_TEST_ALLOW_NONMAC=1" "SPY=$SPYF" "TRAPDIR=$TRAPDIR" "STUBS_DIR=$STUBS"
    "FAKE_RES=$CRES" "FAKE_BD=$CBD" "WIZZ_NO_PAUSE=1")
  local final=() e n u skip
  for e in "${base[@]}"; do
    n=${e%%=*}; skip=0
    for u in ${XUNSET[@]+"${XUNSET[@]}"}; do if [ "$u" = "$n" ]; then skip=1; fi; done
    if [ "$skip" = 0 ]; then final+=("$e"); fi
  done
  ENVARGS=("${final[@]}" ${XENV[@]+"${XENV[@]}"})
}
_run() { # $1 = script ; reste = arguments du script ; XENV = surcharges ; XUNSET = variables à retirer ; STDIN_TEXT = entrée standard
  local script=$1; shift
  _envargs
  if [ "${STDIN_TEXT+x}" = x ]; then
    OUT=$(printf '%s' "$STDIN_TEXT" | env -i "${ENVARGS[@]}" bash "$script" "$@" 2>&1)
  else
    OUT=$(env -i "${ENVARGS[@]}" bash "$script" "$@" 2>&1 </dev/null)
  fi
  CODE=$?
}
run_inst() { _run "$CP/wizz-mac-install.sh" "$@"; }
run_unin() { _run "$CP/wizz-mac-uninstall.sh" "$@"; }
use_fake_bdcli() { CASE_BDCLI="$STUBS/bdcli-fake"; }
# Faux détenteur de verrou : un « sleep » dont la ligne de commande contient « wizz-mac » (vu par ps -p). Pid dans HOLDER.
start_holder() { # $1 = "named" (défaut) ou "plain" (sleep ordinaire : le pid d'un AUTRE programme)
  if [ "${1-named}" = "plain" ]; then sleep 120 & else ( exec -a wizz-mac-holder sleep 120 ) & fi
  HOLDER=$!; track_pid "$HOLDER"
  local i=0 c
  while [ "$i" -lt 50 ]; do
    c=$(ps -p "$HOLDER" -o command= 2>/dev/null)
    case "$c" in *wizz-mac-holder*|"sleep 120") return 0 ;; esac
    sleep 0.1; i=$((i + 1))
  done
  return 1
}
PROC_ENV() { XENV=("WIZZ_NO_PROCESS=0" "FAKE_PROC_OK=1" "FAKE_PS_STATE=$CASE/ps.state" "WIZZ_TEST_KILL_BIN=$STUBS/killspy" "WIZZ_TICK=0.1" "WIZZ_QUIT_TICKS=8" ${XENV[@]+"${XENV[@]}"}); }
ps_running() { # pids de Discord (sous le .app factice) + un processus étranger
  : > "$CASE/ps.state"
  local p
  for p in "$@"; do
    echo "  $p $CA/Discord.app/Contents/MacOS/Discord" >> "$CASE/ps.state"
  done
  echo "  777 $CA/Other.app/Contents/MacOS/Discord Helper (Renderer) --type=x" >> "$CASE/ps.state"
}
ps_discord_helper() { echo "  $1 $CA/Discord.app/Contents/Frameworks/Discord Helper (Renderer).app/Contents/MacOS/Discord Helper (Renderer) --type=renderer" >> "$CASE/ps.state"; }

# ---------- Fixtures Discord / BetterDiscord ----------
fx_discord_clean() { mkdir -p "$CRES"; printf '%s' "$ASAR_CONTENT" > "$CRES/app.asar"; }
fx_discord_injected() {
  mkdir -p "$CRES/app"
  printf '%s' "$ASAR_CONTENT" > "$CRES/betterdiscord.app.asar"
  printf '// BetterDiscord\nrequire("%s/data/betterdiscord.asar");\n' "$CBD" > "$CRES/app/index.js"
  printf '{"name":"discord","main":"index.js"}' > "$CRES/app/package.json"
}
# fx_bd_data <état plugins.json | - défaut | NONE> <wizz 1|0> <config 1|0> [autres plugins...]
fx_bd_data() {
  local state=${1:--} wizz=${2:-1} cfg=${3:-0}; shift 3 2>/dev/null || shift $#
  mkdir -p "$CBD/data/stable" "$CBD/plugins" "$CBD/themes" "$CBD/data/canary" "$CBD/data/ptb" "$CBD/data/development"
  printf 'bd-asar-content' > "$CBD/data/betterdiscord.asar"
  local n
  for n in settings misc webpack addon-store; do printf '{"%s":1}' "$n" > "$CBD/data/stable/$n.json"; done
  if [ "$state" = "-" ]; then state='{"Wizz":true}'; fi
  if [ "$state" != "NONE" ]; then printf '%s' "$state" > "$CBD/data/stable/plugins.json"; fi
  if [ "$wizz" = "1" ]; then printf '%s' "$PLUGIN_TEXT" > "$CBD/plugins/Wizz.plugin.js"; fi
  if [ "$cfg" = "1" ]; then printf '{"volume":50}' > "$CBD/plugins/Wizz.config.json"; fi
  for n in "$@"; do printf 'contenu de %s' "$n" > "$CBD/plugins/$n"; done
}

# ===================================================================================================
section "A. Protections, statique, portabilité" 28
# ===================================================================================================
for f in wizz-mac-install.sh wizz-mac-uninstall.sh Wizz-Mac.command; do
  t "bash -n $f" bash -n "$SRC/$f"
done
t "bash -n mac.test.sh" bash -n "$HERE/mac.test.sh"
if command -v shellcheck >/dev/null 2>&1; then
  t "shellcheck (erreurs uniquement) des scripts Mac" shellcheck -S error -s bash "$SRC/wizz-mac-install.sh" "$SRC/wizz-mac-uninstall.sh" "$SRC/Wizz-Mac.command"
else
  tskip "shellcheck des scripts Mac" "shellcheck n'est pas installé"
fi
t "fins de ligne LF : wizz-mac-install.sh" nothas "$(cat "$SRC/wizz-mac-install.sh")" $'\r'
t "fins de ligne LF : wizz-mac-uninstall.sh" nothas "$(cat "$SRC/wizz-mac-uninstall.sh")" $'\r'
t "fins de ligne LF : Wizz-Mac.command" nothas "$(cat "$SRC/Wizz-Mac.command")" $'\r'
t "fins de ligne LF : mac.test.sh" nothas "$(cat "$HERE/mac.test.sh")" $'\r'
t "fins de ligne LF : install-mac.command (repli inchangé)" nothas "$(cat "$REPO/install/install-mac.command")" $'\r'
t "bit exécutable : wizz-mac-install.sh" test -x "$SRC/wizz-mac-install.sh"
t "bit exécutable : wizz-mac-uninstall.sh" test -x "$SRC/wizz-mac-uninstall.sh"
t "bit exécutable : Wizz-Mac.command" test -x "$SRC/Wizz-Mac.command"
t "bit exécutable : install-mac.command" test -x "$REPO/install/install-mac.command"
t "shebang #!/bin/bash (3 scripts)" bash -c 'for f in "$@"; do [ "$(head -n 1 "$f")" = "#!/bin/bash" ] || exit 1; done' _ "$SRC/wizz-mac-install.sh" "$SRC/wizz-mac-uninstall.sh" "$SRC/Wizz-Mac.command"

# --- lint de portabilité bash 3.2 / BSD : motifs interdits, lignes de commentaire exclues ---
lint_file() { # $1 = fichier ; affiche chaque motif interdit trouvé ; code 1 s'il y en a
  local f=$1 bad=0 re
  local pats=(
    'declare -A' 'typeset -A' 'local -A' 'declare -n' 'local -n'
    '\$\{[A-Za-z_0-9]+(,,|\^\^)'
    'mapfile' 'readarray'
    '&>>' '\|&'
    '=~[[:space:]]*["'"'"']'
    'readlink -f' 'sed -i' 'stat -c' 'date -d' 'grep -[A-Za-z]*P' 'xargs -r'
    '(^|[|;&(]|\$\()[[:space:]]*timeout[[:space:]]'
    'realpath' 'mktemp --tmpdir' 'cp --' 'find .*-printf' 'sort -V' 'wait -n' '\[\[ -v ' 'printf -v [A-Za-z_]+\[' 'read -N' 'EPOCHSECONDS'
  )
  for re in "${pats[@]}"; do
    if grep -v '^[[:space:]]*#' "$f" | grep -Eq -- "$re"; then echo "interdit ($re) dans $f"; bad=1; fi
  done
  # sha256sum seul interdit : il doit y avoir un repli sur shasum
  if grep -v '^[[:space:]]*#' "$f" | grep -q 'sha256sum' && ! grep -v '^[[:space:]]*#' "$f" | grep -q 'shasum -a 256'; then echo "sha256sum sans shasum dans $f"; bad=1; fi
  return $bad
}
t "lint de portabilité : wizz-mac-install.sh" lint_file "$SRC/wizz-mac-install.sh"
t "lint de portabilité : wizz-mac-uninstall.sh" lint_file "$SRC/wizz-mac-uninstall.sh"
t "lint de portabilité : Wizz-Mac.command" lint_file "$SRC/Wizz-Mac.command"
# Le lint n'est pas vide : sur un fichier piégé il doit signaler chaque famille d'interdits.
printf '%s\n' 'declare -A a' 'x=${v,,}' 'mapfile -t y' 'a &>> b' 'a |& b' '[[ $x =~ "a" ]]' 'readlink -f x' 'sed -i s/a/b/ f' 'stat -c %s f' 'date -d x' 'grep -P x' 'xargs -r ls' 'timeout 5 sleep 1' 'sha256sum f' 'realpath x' 'mktemp --tmpdir' > "$T/lint-bait.sh"
lint_all_detected() { local out n; out=$(lint_file "$T/lint-bait.sh"); n=$(printf '%s\n' "$out" | grep -c .); [ "$n" -ge 16 ]; }
t "lint de portabilité : détecte les 16 interdits du fichier piégé" lint_all_detected
ps_form_ok() { # forme BSD (macOS) : deux -o séparés ; jamais « -o pid=,command= »
  local f
  for f in "$SRC/wizz-mac-install.sh" "$SRC/wizz-mac-uninstall.sh"; do
    grep -Fq -- 'ps -axww -o pid= -o command=' "$f" || return 1
    if grep -Eq -- 'ps [^|]*-o pid=,command=' "$f"; then return 1; fi
  done
  return 0
}
t "ps BSD : « -o pid= -o command= » dans les deux moteurs (jamais « pid=,command= »)" ps_form_ok

# --- bloc commun identique, constantes bdcli, assets, packaging ---
extract_common() { sed -n '/^# ---- BEGIN COMMON/,/^# ---- END COMMON ----$/p' "$1"; }
common_identical() { [ -n "$(extract_common "$SRC/wizz-mac-install.sh")" ] && [ "$(extract_common "$SRC/wizz-mac-install.sh")" = "$(extract_common "$SRC/wizz-mac-uninstall.sh")" ]; }
t "bloc commun identique dans les deux moteurs" common_identical
t "bdcli : URL de base v1.0.0 (GitHub BetterDiscord/cli)" grep -Fq 'https://github.com/BetterDiscord/cli/releases/download/v1.0.0/' "$SRC/wizz-mac-install.sh"
t "bdcli arm64 : fichier + SHA256 figés" bash -c 'grep -Fq bdcli_1.0.0_darwin_arm64.tar.gz "$1" && grep -Fq 78abaa9ba6a9428b0cbd6eea10cc2e2a9f7f48aa5c9aa773a42ae26aa92ea76f "$1"' _ "$SRC/wizz-mac-install.sh"
t "bdcli amd64 : fichier + SHA256 figés" bash -c 'grep -Fq bdcli_1.0.0_darwin_amd64.tar.gz "$1" && grep -Fq a69ab1f1e3b5faeded11b033f47008825c3e45243801c555046dc86c1998d560 "$1"' _ "$SRC/wizz-mac-install.sh"
t "assets/wizz.mp3 = 14185 octets (non modifié)" eq "$(wc -c < "$REPO/assets/wizz.mp3" | tr -d ' ')" 14185
t "stubs prioritaires dans le PATH des moteurs (osascript open ps curl tar uname id)" bash -c 'for c in osascript open ps curl tar uname id; do [ "$(PATH="$1:$2" command -v $c)" = "$1/$c" ] || exit 1; done' _ "$STUBS" "$SYSPATH"
t "package.mjs : liste Wizz-Mac.command + moteurs + install-mac.command, 755 pour .command/.sh" bash -c 'for s in Wizz-Mac.command wizz-mac-install.sh wizz-mac-uninstall.sh install-mac.command isExec; do grep -Fq "$s" "$1" || exit 1; done' _ "$REPO/package.mjs"
zip_modes_ok() {
  local z="$REPO/release/Wizz-installateur.zip" out
  out=$(unzip -Z "$z" 2>/dev/null) || out=$(zipinfo "$z" 2>/dev/null) || return 2
  local f
  for f in Wizz-Mac.command wizz-mac-install.sh wizz-mac-uninstall.sh install-mac.command; do
    printf '%s\n' "$out" | grep -E -- "^-rwxr-xr-x .* $f\$" >/dev/null || return 1
  done
  return 0
}
if { command -v unzip >/dev/null 2>&1 || command -v zipinfo >/dev/null 2>&1; } && [ -f "$REPO/release/Wizz-installateur.zip" ]; then
  t "zip : Wizz-Mac.command, les 2 moteurs et install-mac.command en 755" zip_modes_ok
else
  tskip "zip : bits 755 des .command/.sh" "release/Wizz-installateur.zip absent (lance node package.mjs) ou unzip indisponible"
fi
endsection

# ===================================================================================================
section "B. Garde-fous de l'installateur" 15
# ===================================================================================================
guard_ok() { [ "$CODE" = 1 ] && has "$OUT" "$1" && [ ! -e "$TRAPDIR/TRAP-CALLED" ]; }
mk_case b01; use_fake_bdcli; XENV=("WIZZ_APPS_DIR=/Applications"); run_inst
t "refuse WIZZ_APPS_DIR = /Applications (le vrai)" guard_ok "VRAI"
mk_case b02; use_fake_bdcli; XENV=("WIZZ_APPS_DIR=$REAL_HOME/Applications"); run_inst
t "refuse WIZZ_APPS_DIR = ~/Applications (le vrai)" guard_ok "VRAI"
mk_case b03; use_fake_bdcli; XENV=("WIZZ_HOME=$REAL_HOME"); run_inst
t "refuse WIZZ_HOME = le vrai dossier personnel" guard_ok "VRAI"
mk_case b04; use_fake_bdcli; mkdir -p "$CASE/nomark"; XENV=("WIZZ_APPS_DIR=$CASE/nomark"); run_inst
t "refuse WIZZ_APPS_DIR sans marqueur .wizz-fake-root" guard_ok ".wizz-fake-root"
mk_case b05; use_fake_bdcli; mkdir -p "$CASE/nomark"; XENV=("WIZZ_HOME=$CASE/nomark"); run_inst
t "refuse WIZZ_HOME sans marqueur .wizz-fake-root" guard_ok ".wizz-fake-root"
mk_case b06; use_fake_bdcli; XUNSET=(WIZZ_HOME WIZZ_BDCLI_PATH); run_inst
t "refuse WIZZ_APPS_DIR seul (jeu incomplet)" guard_ok "ENSEMBLE"
mk_case b07; use_fake_bdcli; XUNSET=(WIZZ_APPS_DIR WIZZ_BDCLI_PATH); run_inst
t "refuse WIZZ_HOME seul (jeu incomplet)" guard_ok "ENSEMBLE"
mk_case b08; use_fake_bdcli; XUNSET=(WIZZ_APPS_DIR WIZZ_HOME); run_inst
t "refuse WIZZ_BDCLI_PATH seul (jeu incomplet)" guard_ok "ENSEMBLE"
mk_case b09; use_fake_bdcli; XUNSET=(WIZZ_BDCLI_PATH); run_inst
t "refuse WIZZ_APPS_DIR + WIZZ_HOME sans WIZZ_BDCLI_PATH" guard_ok "WIZZ_BDCLI_PATH"
mk_case b10; use_fake_bdcli; XENV=("WIZZ_APPS_DIR=relatif/dossier"); run_inst
t "refuse un chemin relatif" guard_ok "absolus"
mk_case b11; use_fake_bdcli; XENV=("WIZZ_HOME=$CASE/home/../home"); run_inst
t "refuse un chemin contenant « .. »" guard_ok "absolus"
mk_case b12; use_fake_bdcli; XENV=("FAKE_UID=0"); run_inst
t "refuse de tourner en root" guard_ok "administrateur"
mk_case b13; use_fake_bdcli; XENV=("FAKE_UNAME_S=Linux"); XUNSET=(WIZZ_TEST_ALLOW_NONMAC); run_inst
t "refuse hors Darwin sans WIZZ_TEST_ALLOW_NONMAC" guard_ok "réservé à macOS"
mk_case b14; use_fake_bdcli; XENV=("FAKE_UNAME_S=Linux"); XUNSET=(WIZZ_APPS_DIR WIZZ_HOME WIZZ_BDCLI_PATH); run_inst
t "WIZZ_TEST_ALLOW_NONMAC sans variables de chemin : refusé" guard_ok "réservé à macOS"
mk_case b15; use_fake_bdcli; XENV=("FAKE_UNAME_S=Darwin"); XUNSET=(WIZZ_TEST_ALLOW_NONMAC); run_inst
t "Darwin sans WIZZ_TEST_ALLOW_NONMAC : accepté (Discord introuvable, pas de refus de plateforme)" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq introuvable && ! printf "%s" "$2" | grep -Fq "réservé"' _ "$CODE" "$OUT"
endsection

# ===================================================================================================
section "C. Garde-fous du désinstalleur" 7
# ===================================================================================================
mk_case c01; XENV=("WIZZ_APPS_DIR=/Applications"); run_unin --plan-only
t "désinstalleur : refuse le vrai /Applications" guard_ok "VRAI"
mk_case c02; XENV=("WIZZ_HOME=$REAL_HOME"); run_unin --plan-only
t "désinstalleur : refuse le vrai dossier personnel" guard_ok "VRAI"
mk_case c03; mkdir -p "$CASE/nomark"; XENV=("WIZZ_APPS_DIR=$CASE/nomark"); run_unin --plan-only
t "désinstalleur : refuse un dossier sans marqueur" guard_ok ".wizz-fake-root"
mk_case c04; XUNSET=(WIZZ_APPS_DIR); run_unin --plan-only
t "désinstalleur : refuse WIZZ_HOME seul" guard_ok "ENSEMBLE"
mk_case c05; XENV=("FAKE_UID=0"); run_unin --plan-only
t "désinstalleur : refuse root" guard_ok "administrateur"
mk_case c06; XENV=("FAKE_UNAME_S=Linux"); XUNSET=(WIZZ_TEST_ALLOW_NONMAC); run_unin --plan-only
t "désinstalleur : refuse hors Darwin" guard_ok "réservé à macOS"
mk_case c07; XUNSET=(WIZZ_BDCLI_PATH); run_unin --plan-only
t "désinstalleur : WIZZ_BDCLI_PATH non requis (accepté, plan seul)" bash -c '[ "$1" = 0 ] && printf "%s" "$2" | grep -Fq "Plan (lecture seule"' _ "$CODE" "$OUT"
endsection

# ===================================================================================================
section "D. wz_safe_rm_tree (tests unitaires, rm remplacé par une fonction inoffensive)" 25
# ===================================================================================================
mk_case d01
mkdir -p "$CRES/app/sub" "$CRES/app.wizz-old-12345678" "$CRES/appx" "$CBD/plugins/sub" "$CASE/outside" "$CASE/outside2/sub" "$CASE/outside2/Discord3.app/Contents/Resources/app" "$CASE/xtra" "$CASE/xtra-nomark"
printf 'x' > "$CRES/app/sub/f.txt"; printf 'x' > "$CRES/app.asar"; printf 'x' > "$CRES/app.wizz-old-12345678/x"; printf 'x' > "$CRES/appx/y"
printf 'x' > "$CBD/plugins/sub/z"; printf 'x' > "$CBD/plugins/keep.js"; printf 'x' > "$CASE/outside/o.txt"; printf 'x' > "$CASE/outside2/sub/p.txt"
printf 'x' > "$CASE/outside2/Discord3.app/Contents/Resources/app/q.txt"; : > "$CASE/xtra/.wizz-test-root"
mkdir -p "$CA/Autre.app/Contents/Resources/app" "$CA/Discord Canary.app/Contents/Resources/app"
printf 'x' > "$CA/Autre.app/Contents/Resources/app/a.txt"; printf 'x' > "$CA/Discord Canary.app/Contents/Resources/app/c.txt"
mkdir -p "$CA/Discord2.app/Contents/Resources" "$CA/Discord3.app"
ln -s "$CASE/outside" "$CA/Discord2.app/Contents/Resources/app"
rmdir "$CA/Discord3.app"; ln -s "$CASE/outside2/Discord3.app" "$CA/Discord3.app"
ln -s "$CASE/outside2" "$CBD/linkdir"
cat > "$CASE/unit.sh" <<'EOF'
set -u
RMLOG="$T_CASE/rm.log"; : > "$RMLOG"
rm() {
  local a ok=1 had=0
  echo "rm $*" >> "$RMLOG"
  for a in "$@"; do
    case "$a" in -*) continue ;; esac
    had=1
    case "$a" in "$T_ROOT"/?*) ;; *) ok=0 ;; esac
  done
  if [ "$had" = 1 ] && [ "$ok" = 1 ]; then command rm "$@"; fi
  return 0
}
WIZZ_LIB_ONLY=1
. "$T_ENGINE"
wz_init_env install || { echo "INIT-FAILED"; exit 90; }
r() { local label=$1; shift; "$@" >/dev/null 2>&1; echo "R:$label:$?"; }
r empty wz_safe_rm_tree ""
r root wz_safe_rm_tree "/"
r home wz_safe_rm_tree "$HOME"
r realhome wz_safe_rm_tree "$T_REALHOME"
r rel wz_safe_rm_tree "relatif/dossier"
r dotdot wz_safe_rm_tree "$T_RES/app/../../Resources/app"
echo "E:dotdot:$([ -d "$T_RES/app/sub" ] && echo yes || echo no)"
r outside wz_safe_rm_tree "$T_CASE/outside"
r symapp wz_safe_rm_tree "$T_CA/Discord2.app/Contents/Resources/app"
r symanc wz_safe_rm_tree "$T_CA/Discord3.app/Contents/Resources/app"
r bdanc wz_safe_rm_tree "$T_BD/linkdir/sub"
r file wz_safe_rm_tree "$T_RES/app.asar"
r appsroot wz_safe_rm_tree "$T_CA"
r discordapp wz_safe_rm_tree "$T_CA/Discord.app"
r appx wz_safe_rm_tree "$T_RES/appx"
r app wz_safe_rm_tree "$T_RES/app"
r old wz_safe_rm_tree "$T_RES/app.wizz-old-12345678"
r bdsub wz_safe_rm_tree "$T_BD/plugins/sub"
r otherapp wz_safe_rm_tree "$T_CA/Autre.app/Contents/Resources/app"
r canary wz_safe_rm_tree "$T_CA/Discord Canary.app/Contents/Resources/app"
r missing wz_safe_rm_tree "$T_RES/app"
wz_make_work && echo "WORK:$WZ_TMPWORK"; r cleanwork wz_cleanup_work
echo "WORKLEFT:${WZ_TMPWORK:-}"
r xunreg wz_safe_rm_tree "$T_CASE/xtra"
r xregnomark wz_register_extra_root "$T_CASE/xtra-nomark"
r xreg wz_register_extra_root "$T_CASE/xtra"
r xrm wz_safe_rm_tree "$T_CASE/xtra"
EOF
OUT=$(env -i "PATH=$STUBS:$SYSPATH" "HOME=$CH" "TMPDIR=$CT" "WIZZ_APPS_DIR=$CA" "WIZZ_HOME=$CH" "WIZZ_BDCLI_PATH=$STUBS/bdcli-trap" \
  WIZZ_NO_PROCESS=1 WIZZ_NO_NETWORK=1 WIZZ_TEST_ALLOW_NONMAC=1 "TRAPDIR=$TRAPDIR" "T_ROOT=$T" "T_CASE=$CASE" "T_CA=$CA" "T_RES=$CRES" "T_BD=$CBD" \
  "T_REALHOME=$REAL_HOME" "T_ENGINE=$SRC/wizz-mac-install.sh" bash "$CASE/unit.sh" 2>&1)
R() { printf '%s\n' "$OUT" | grep "^R:$1:" | head -n 1 | cut -d: -f3; }
E() { printf '%s\n' "$OUT" | grep "^E:$1:" | head -n 1 | cut -d: -f3; }
refused() { [ -n "$(R "$1")" ] && [ "$(R "$1")" != 0 ]; }
accepted() { [ "$(R "$1")" = 0 ]; }
t "safe_rm_tree : le source du moteur et wz_init_env fonctionnent" bash -c '! printf "%s" "$1" | grep -Fq INIT-FAILED && printf "%s" "$1" | grep -Fq "R:empty:"' _ "$OUT"
t "safe_rm_tree : chemin vide refusé" refused empty
t "safe_rm_tree : « / » refusé" refused root
t "safe_rm_tree : \$HOME refusé (le dossier existe encore)" bash -c '[ "$1" != 0 ] && [ -d "$2" ]' _ "$(R home)" "$CH"
t "safe_rm_tree : le VRAI dossier personnel refusé" refused realhome
t "safe_rm_tree : chemin relatif refusé" refused rel
t "safe_rm_tree : chemin avec « .. » refusé (app intact au moment du refus)" bash -c '[ -n "$1" ] && [ "$1" != 0 ] && [ "$2" = yes ]' _ "$(R dotdot)" "$(E dotdot)"
t "safe_rm_tree : dossier hors des racines refusé (intact)" bash -c '[ "$1" != 0 ] && [ -f "$2" ]' _ "$(R outside)" "$CASE/outside/o.txt"
t "safe_rm_tree : lien symbolique « app » refusé (cible intacte)" bash -c '[ "$1" != 0 ] && [ -f "$2" ] && [ -L "$3" ]' _ "$(R symapp)" "$CASE/outside/o.txt" "$CA/Discord2.app/Contents/Resources/app"
t "safe_rm_tree : parent .app lien symbolique refusé (cible intacte)" bash -c '[ "$1" != 0 ] && [ -f "$2" ]' _ "$(R symanc)" "$CASE/outside2/Discord3.app/Contents/Resources/app/q.txt"
t "safe_rm_tree : parent lien symbolique sous BetterDiscord refusé (cible intacte)" bash -c '[ "$1" != 0 ] && [ -f "$2" ]' _ "$(R bdanc)" "$CASE/outside2/sub/p.txt"
t "safe_rm_tree : un fichier (app.asar) refusé" bash -c '[ "$1" != 0 ] && [ -f "$2" ]' _ "$(R file)" "$CRES/app.asar"
t "safe_rm_tree : la racine des applications refusée" bash -c '[ "$1" != 0 ] && [ -d "$2" ]' _ "$(R appsroot)" "$CA"
t "safe_rm_tree : Discord.app refusé" bash -c '[ "$1" != 0 ] && [ -d "$2" ]' _ "$(R discordapp)" "$CA/Discord.app"
t "safe_rm_tree : Resources/appx (motif app*) refusé" bash -c '[ "$1" != 0 ] && [ -d "$2" ]' _ "$(R appx)" "$CRES/appx"
t "safe_rm_tree : Resources/app supprimé, app.asar conservé" bash -c '[ "$1" = 0 ] && [ ! -e "$2" ] && [ -f "$3" ]' _ "$(R app)" "$CRES/app" "$CRES/app.asar"
t "safe_rm_tree : app.wizz-old-12345678 supprimé" bash -c '[ "$1" = 0 ] && [ ! -e "$2" ]' _ "$(R old)" "$CRES/app.wizz-old-12345678"
t "safe_rm_tree : sous-dossier BetterDiscord REFUSÉ (l'arbre BetterDiscord n'est plus en liste blanche récursive)" bash -c '[ "$1" != 0 ] && [ -f "$2" ] && [ -f "$3" ]' _ "$(R bdsub)" "$CBD/plugins/sub/z" "$CBD/plugins/keep.js"
t "safe_rm_tree : Autre.app/Contents/Resources/app refusé (seulement Discord*.app, intact)" bash -c '[ "$1" != 0 ] && [ -f "$2" ]' _ "$(R otherapp)" "$CA/Autre.app/Contents/Resources/app/a.txt"
t "safe_rm_tree : Discord Canary.app/Contents/Resources/app accepté (supprimé)" bash -c '[ "$1" = 0 ] && [ ! -e "$2" ]' _ "$(R canary)" "$CA/Discord Canary.app/Contents/Resources/app"
t "safe_rm_tree : chemin déjà absent = sans effet (0)" accepted missing
t "dossier de travail : créé (wizz-mac.XXXXXX) puis supprimé, variable vidée" bash -c 'w=$(printf "%s\n" "$1" | grep "^WORK:" | cut -d: -f2-); case "${w##*/}" in wizz-mac.?*) ;; *) exit 1;; esac; [ ! -e "$w" ] && [ "$(printf "%s\n" "$1" | grep "^WORKLEFT:" | cut -d: -f2-)" = "" ]' _ "$OUT"
t "racine enregistrée : un dossier hors racines refusé tant qu'il n'est pas enregistré" refused xunreg
t "racine enregistrée : refusée sans marqueur .wizz-test-root" refused xregnomark
t "racine enregistrée avec marqueur : acceptée puis supprimée (seul rm appelé = 5 fois, jamais sur un chemin refusé)" bash -c '[ "$1" = 0 ] && [ "$2" = 0 ] && [ ! -e "$3" ] && [ "$(wc -l < "$4" | tr -d " ")" = 5 ]' _ "$(R xreg)" "$(R xrm)" "$CASE/xtra" "$CASE/rm.log"
endsection

# ===================================================================================================
section "E. Installateur : scénarios sans processus" 30
# ===================================================================================================
# E1 Discord absent
mk_case e01; use_fake_bdcli; s0=$(sig "$CH"); run_inst
t "Discord absent : code 1 et message « introuvable »" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "Discord est introuvable"' _ "$CODE" "$OUT"
t "Discord absent : bdcli non appelé" spy_not "bdcli"
t "Discord absent : dossier personnel intact" eq "$(sig "$CH")" "$s0"
# E2 déjà installé
mk_case e02; use_fake_bdcli; fx_discord_injected; fx_bd_data '{"Other":true}' 0 0; r0=$(sig "$CRES"); run_inst
t "déjà installé : code 0" eq "$CODE" 0
t "déjà installé : bdcli NON appelé" spy_not "bdcli"
t "déjà installé : message « déjà installé »" has "$OUT" "déjà installé"
t "déjà installé : plugin copié (SHA256 identique)" eq "$(fsha "$CBD/plugins/Wizz.plugin.js")" "$(fsha "$CP/Wizz.plugin.js")"
t "déjà installé : resources de Discord inchangé" eq "$(sig "$CRES")" "$r0"
t "déjà installé : Wizz pré-activé dans plugins.json" eq "$(jget "$CBD/data/stable/plugins.json" Wizz)" true
t "déjà installé : autre clé de plugins.json conservée" eq "$(jget "$CBD/data/stable/plugins.json" Other)" true
t "déjà installé : verrou et dossier temporaire nettoyés" bash -c '[ -z "$(ls -A "$1")" ]' _ "$CT"
# E3 pas injecté (Discord mis à jour)
mk_case e03; use_fake_bdcli; fx_discord_clean; run_inst
t "non injecté : code 0" eq "$CODE" 0
t "non injecté : bdcli appelé avec « install --channel stable »" spy_has "bdcli install --channel stable"
t "non injecté : BetterDiscord présent sur disque (app/index.js, betterdiscord.app.asar, betterdiscord.asar)" bash -c '[ -f "$1/app/index.js" ] && [ -f "$1/betterdiscord.app.asar" ] && [ -s "$2/data/betterdiscord.asar" ]' _ "$CRES" "$CBD"
t "non injecté : plugin copié (SHA256 identique)" eq "$(fsha "$CBD/plugins/Wizz.plugin.js")" "$(fsha "$CP/Wizz.plugin.js")"
t "non injecté : Wizz pré-activé (plugins.json créé)" eq "$(jget "$CBD/data/stable/plugins.json" Wizz)" true
t "non injecté : verrou et dossier temporaire nettoyés" bash -c '[ -z "$(ls -A "$1")" ]' _ "$CT"
t "non injecté : message « Ne ferme pas cette fenêtre »" has "$OUT" "Ne ferme pas cette fenêtre"
t "non injecté : message final « Terminé »" has "$OUT" "=== Terminé ==="
# E4 écriture refusée
mk_case e04; use_fake_bdcli; fx_discord_clean; chmod 555 "$CRES"; r0=$(sig "$CRES"); run_inst; chmod 755 "$CRES"
t "écriture refusée : code 1" eq "$CODE" 1
t "écriture refusée : message « Gestion des apps » et rappel de relancer" bash -c 'printf "%s" "$1" | grep -Fq "Gestion des apps" && printf "%s" "$1" | grep -Fq "RELANCE"' _ "$OUT"
t "écriture refusée : le message cite aussi un Discord.app d'un autre compte / administrateur" bash -c 'printf "%s" "$1" | grep -Fq "autre compte" && printf "%s" "$1" | grep -Fq "administrateur"' _ "$OUT"
t "écriture refusée : bdcli non appelé" spy_not "bdcli"
t "écriture refusée : Discord intact" eq "$(sig "$CRES")" "$r0"
# E5 bdcli code 1 mais fichiers OK
mk_case e05; use_fake_bdcli; fx_discord_clean; XENV=("FAKE_BDCLI_MODE=ok_exit1"); run_inst
t "bdcli code 1 mais fichiers OK : code 0 (succès)" eq "$CODE" 0
t "bdcli code 1 mais fichiers OK : AVERTISSEMENT affiché" has "$OUT" "AVERTISSEMENT"
t "bdcli code 1 mais fichiers OK : plugin copié" eq "$(fsha "$CBD/plugins/Wizz.plugin.js")" "$(fsha "$CP/Wizz.plugin.js")"
# E6 bdcli introuvable
mk_case e06; fx_discord_clean; CASE_BDCLI="$CASE/inexistant"; r0=$(sig "$CRES"); run_inst
t "WIZZ_BDCLI_PATH introuvable : code 1 et message" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "introuvable ou non exécutable"' _ "$CODE" "$OUT"
t "WIZZ_BDCLI_PATH introuvable : Discord intact" eq "$(sig "$CRES")" "$r0"
# E7 plugin absent
mk_case e07; use_fake_bdcli; fx_discord_clean; rm -f "$CP/Wizz.plugin.js"; run_inst
t "Wizz.plugin.js absent à côté du script : code 1 et rien touché" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "introuvable à côté" && [ ! -e "$3" ]' _ "$CODE" "$OUT" "$CBD"
endsection

# ===================================================================================================
section "F. Téléchargement de bdcli (curl et tar espions, aucun réseau réel)" 11
# ===================================================================================================
mk_case f01
dl_run() { # $1 = code shell exécuté après chargement de la bibliothèque ; XENV = variables FAKE_*
  cat > "$CASE/dl.sh" <<EOF
set -u
WIZZ_LIB_ONLY=1
. "\$T_ENGINE"
wz_init_env install || { echo INIT-FAILED; exit 90; }
wz_make_work || exit 91
$1
EOF
  OUT=$(env -i "PATH=$STUBS:$SYSPATH" "HOME=$CH" "TMPDIR=$CT" "WIZZ_APPS_DIR=$CA" "WIZZ_HOME=$CH" "WIZZ_BDCLI_PATH=$STUBS/bdcli-trap" \
    WIZZ_NO_PROCESS=1 WIZZ_NO_NETWORK=0 WIZZ_TEST_ALLOW_NONMAC=1 "SPY=$SPYF" "TRAPDIR=$TRAPDIR" "STUBS_DIR=$STUBS" "T_ENGINE=$SRC/wizz-mac-install.sh" \
    "FAKE_CURL_MODE=download" "FAKE_TAR_MODE=ok" ${XENV[@]+"${XENV[@]}"} bash "$CASE/dl.sh" 2>&1)
  CODE=$?
}
FAKE_SHA=$(printf 'FAKE-ARCHIVE' | H)
# F1 hash faux (constantes réelles) : refusé, tar jamais appelé
XENV=("FAKE_UNAME_M=x86_64"); dl_run 'wz_get_bdcli "$WZ_TMPWORK"; echo "RC=$?"; ls "$WZ_TMPWORK" | grep -c "tar.gz" | sed "s/^/ARCHIVES=/"'
t "téléchargement : hash faux refusé (RC≠0, message SHA256)" bash -c 'printf "%s" "$1" | grep -Fq "SHA256" && ! printf "%s" "$1" | grep -Fq "RC=0"' _ "$OUT"
t "téléchargement : hash faux -> tar JAMAIS appelé (vérification avant extraction)" spy_not "tar "
t "téléchargement : hash faux -> archive supprimée" has "$OUT" "ARCHIVES=0"
# F2 hash bon (constante amd64 remplacée par le SHA256 de l'archive factice)
: > "$SPYF"
XENV=("FAKE_UNAME_M=x86_64" "FAKE_SHA_SPY=1"); dl_run "WZ_BDCLI_SHA_AMD64=$FAKE_SHA; wz_get_bdcli \"\$WZ_TMPWORK\"; echo \"RC=\$?\"; echo \"BIN=\$WZ_BDCLI_BIN\"; [ -x \"\$WZ_BDCLI_BIN\" ] && echo EXEC"
t "téléchargement : hash bon accepté (RC=0, bdcli exécutable localisé)" bash -c 'printf "%s" "$1" | grep -Fq "RC=0" && printf "%s" "$1" | grep -Fq "EXEC"' _ "$OUT"
t "téléchargement : tar -xzf appelé après le hash" spy_has "tar -xzf"
t "téléchargement : ORDRE curl -> hash (commande de hachage) -> tar" spy_order "curl " "$HASHCMD " "tar "
t "téléchargement : curl -fL --max-time vers l'URL amd64" bash -c 'grep -Fq -- "-fL" "$1" && grep -Fq -- "--max-time" "$1" && grep -Fq "https://github.com/BetterDiscord/cli/releases/download/v1.0.0/bdcli_1.0.0_darwin_amd64.tar.gz" "$1"' _ "$SPYF"
t "téléchargement : dossier d'extraction neuf sous le dossier de travail" bash -c 'printf "%s" "$1" | grep -Fq "wizz-mac." && printf "%s" "$1" | grep -Fq "bdcli-extract"' _ "$OUT"
# F3 arm64
: > "$SPYF"
XENV=("FAKE_UNAME_M=arm64"); dl_run 'wz_get_bdcli "$WZ_TMPWORK"; echo "RC=$?"'
t "téléchargement : arm64 -> URL darwin_arm64" spy_has "bdcli_1.0.0_darwin_arm64.tar.gz"
# F4 architecture inconnue
: > "$SPYF"
XENV=("FAKE_UNAME_M=i386"); dl_run 'wz_get_bdcli "$WZ_TMPWORK"; echo "RC=$?"'
t "téléchargement : architecture non supportée refusée, curl non appelé" bash -c '! printf "%s" "$1" | grep -Fq "RC=0" && printf "%s" "$1" | grep -Fq "non supportée" && ! grep -Fq curl "$2"' _ "$OUT" "$SPYF"
# F5 WIZZ_NO_NETWORK=1
: > "$SPYF"
XENV=("FAKE_UNAME_M=x86_64" "WIZZ_NO_NETWORK=1"); dl_run 'wz_get_bdcli "$WZ_TMPWORK"; echo "RC=$?"'
t "WIZZ_NO_NETWORK=1 : téléchargement refusé, curl non appelé" bash -c '! printf "%s" "$1" | grep -Fq "RC=0" && ! grep -Fq curl "$2"' _ "$OUT" "$SPYF"
endsection

# ===================================================================================================
section "G. Retour à l'état initial (bdcli en échec, demi-succès, lent)" 26
# ===================================================================================================
# Fixture : Discord propre + dossier BetterDiscord préexistant (plugin, thème, réglages de l'utilisateur).
rb_fixture() {
  mk_case "$1" ${2-}; use_fake_bdcli; fx_discord_clean
  mkdir -p "$CBD/plugins" "$CBD/themes" "$CBD/data/stable"
  printf 'plugin utilisateur' > "$CBD/plugins/other.plugin.js"; printf 'theme' > "$CBD/themes/t.css"
  printf '{"user":1}' > "$CBD/data/stable/settings.json"; printf '{"Other":true}' > "$CBD/data/stable/plugins.json"
  RB_BD0=$(sig "$CBD")
}
ck_rollback() { # 5 assertions
  t "$1 : code 1" eq "$CODE" 1
  t "$1 : « Vérification de l'état restauré : OK »" has "$OUT" "Vérification de l'état restauré : OK"
  t "$1 : app.asar remis (même SHA256), ni betterdiscord.app.asar ni dossier app" bash -c '[ "$(cat "$1/app.asar" | { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi; } | cut -d" " -f1)" = "$2" ] && [ ! -e "$1/betterdiscord.app.asar" ] && [ ! -e "$1/app" ]' _ "$CRES" "$ASAR_SHA"
  t "$1 : arbre BetterDiscord préexistant intact (plugins, thèmes, réglages)" eq "$(sig "$CBD")" "$RB_BD0"
  t "$1 : plugin Wizz NON copié" nex "$CBD/plugins/Wizz.plugin.js"
}
rb_fixture g01; XENV=("FAKE_BDCLI_MODE=half"); run_inst; ck_rollback "demi-succès (bdcli code 0, betterdiscord.asar absent)"
rb_fixture g02; XENV=("FAKE_BDCLI_MODE=rename_exit1"); run_inst; ck_rollback "renommage puis exit 1"
rb_fixture g03; XENV=("FAKE_BDCLI_MODE=fail"); run_inst; ck_rollback "bdcli en échec immédiat"
rb_fixture g04; XENV=("FAKE_BDCLI_MODE=slow" "WIZZ_TICK=0.1" "WIZZ_BDCLI_TICKS=3"); run_inst; ck_rollback "bdcli trop lent (délai)"
t "bdcli trop lent : message de délai dépassé" has "$OUT" "délai"
# dossier BetterDiscord absent avant : tout ce que bdcli a créé disparaît
mk_case g05; use_fake_bdcli; fx_discord_clean; XENV=("FAKE_BDCLI_MODE=half"); run_inst
t "BetterDiscord absent avant + échec : code 1" eq "$CODE" 1
t "BetterDiscord absent avant + échec : dossier BetterDiscord supprimé (créé par la tentative)" nex "$CBD"
# état inconnu : betterdiscord.app.asar modifié par bdcli -> aucun renommage hasardeux
rb_fixture g06; XENV=("FAKE_BDCLI_MODE=rename_modify"); run_inst
t "contenu .asar modifié : code 1" eq "$CODE" 1
t "contenu .asar modifié : ÉCART signalé avec réparation manuelle" has "$OUT" "ÉCART"
t "contenu .asar modifié : betterdiscord.app.asar JAMAIS supprimé" test -f "$CRES/betterdiscord.app.asar"
endsection

# ===================================================================================================
section "H. Installateur : processus (espions osascript / open / ps / kill)" 28
# ===================================================================================================
# H1 réussite : ordre fermeture -> bdcli -> relance
mk_case h01; use_fake_bdcli; fx_discord_clean; XENV=("FAKE_BDCLI_MODE=ok"); PROC_ENV; ps_running 4242; ps_discord_helper 4243; run_inst
t "processus (succès) : code 0" eq "$CODE" 0
t "processus (succès) : ordre osascript -> bdcli -> open" eq "$(spy_seq)" "osascript bdcli open"
t "processus (succès) : relance par « open -a <Discord.app> »" spy_has "open -a $CA/Discord.app"
t "processus (succès) : Wizz pré-activé (Discord fermé à ce moment)" eq "$(jget "$CBD/data/stable/plugins.json" Wizz)" true
t "processus (succès) : aucun kill nécessaire" spy_not "kill "
# H2 échec : rollback AVANT la relance, relance quand même
mk_case h02; use_fake_bdcli; fx_discord_clean; XENV=("FAKE_BDCLI_MODE=rename_exit1"); PROC_ENV; ps_running 4242; run_inst
t "processus (échec bdcli) : code 1" eq "$CODE" 1
t "processus (échec bdcli) : ordre osascript -> bdcli -> open (relance même après échec)" eq "$(spy_seq)" "osascript bdcli open"
t "processus (échec bdcli) : app.asar déjà remis AU MOMENT de la relance" spy_has "asar=present"
# H3 Discord ne tournait pas
mk_case h03; use_fake_bdcli; fx_discord_clean; XENV=("FAKE_BDCLI_MODE=ok"); PROC_ENV; : > "$CASE/ps.state"; run_inst
t "Discord fermé au départ : code 0" eq "$CODE" 0
t "Discord fermé au départ : ni osascript ni open (seulement bdcli)" eq "$(spy_seq)" "bdcli"
# H4 Discord têtu : kill TERM en dernier recours
mk_case h04; use_fake_bdcli; fx_discord_clean; XENV=("FAKE_BDCLI_MODE=ok" "FAKE_QUIT_MODE=stubborn"); PROC_ENV; ps_running 4242; ps_discord_helper 4243; run_inst
t "Discord têtu : kill -TERM envoyé aux 2 processus Discord" eq "$(spy_count 'kill -TERM')" 2
t "Discord têtu : code 0" eq "$CODE" 0
t "Discord têtu : se termine par la relance (open)" bash -c 'tail -n 1 "$1" | grep -Fq "open -a"' _ "$SPYF"
# H5 Discord impossible à fermer
mk_case h05; use_fake_bdcli; fx_discord_clean; XENV=("FAKE_BDCLI_MODE=ok" "FAKE_QUIT_MODE=stubborn" "FAKE_KILL_MODE=ignore"); PROC_ENV; ps_running 4242; r0=$(sig "$CRES"); run_inst
t "Discord impossible à fermer : code 1" eq "$CODE" 1
t "Discord impossible à fermer : message « ne s'est pas fermé »" has "$OUT" "ne s'est pas fermé"
t "Discord impossible à fermer : bdcli NON appelé" spy_not "bdcli"
t "Discord impossible à fermer : kill -KILL tenté en dernier recours" spy_has "kill -KILL"
t "Discord impossible à fermer : relance (open) quand même" spy_has "open -a"
t "Discord impossible à fermer : Discord intact" eq "$(sig "$CRES")" "$r0"
# H6 seuls les processus sous le Discord.app détecté sont ciblés
mk_case h06; use_fake_bdcli; fx_discord_clean; XENV=("FAKE_BDCLI_MODE=ok" "FAKE_QUIT_MODE=stubborn"); PROC_ENV; ps_running 4242; run_inst
t "ciblage : kill sur 4242 (sous Discord.app)" spy_has "kill -TERM 4242"
t "ciblage : JAMAIS de kill sur 777 (processus étranger)" spy_not " 777"
# H7 déjà installé + Discord ouvert : pas de fermeture, pré-activation sautée
mk_case h07; use_fake_bdcli; fx_discord_injected; fx_bd_data NONE 0 0; PROC_ENV; ps_running 4242; run_inst
t "déjà installé + Discord ouvert : code 0" eq "$CODE" 0
t "déjà installé + Discord ouvert : plugins.json NON créé (pré-activation sautée)" nex "$CBD/data/stable/plugins.json"
t "déjà installé + Discord ouvert : message de pré-activation ignorée" has "$OUT" "pré-activation ignorée"
t "déjà installé + Discord ouvert : aucun osascript, kill ni open" bash -c '[ ! -s "$1" ]' _ "$SPYF"
# H8 écriture refusée avec Discord ouvert : rien n'est fermé
mk_case h08; use_fake_bdcli; fx_discord_clean; chmod 555 "$CRES"; PROC_ENV; ps_running 4242; p0=$(cat "$CASE/ps.state"); run_inst; chmod 755 "$CRES"
t "écriture refusée + Discord ouvert : code 1" eq "$CODE" 1
t "écriture refusée + Discord ouvert : Discord NON fermé (aucun osascript/kill/open)" bash -c '[ ! -s "$1" ]' _ "$SPYF"
t "écriture refusée + Discord ouvert : liste des processus inchangée" eq "$(cat "$CASE/ps.state")" "$p0"
endsection

# ===================================================================================================
section "I. Pré-activation de plugins.json" 12
# ===================================================================================================
pre_case() { # $1 = nom, $2 = contenu de plugins.json (ou NONE)
  mk_case "$1"; use_fake_bdcli; fx_discord_injected; fx_bd_data NONE 0 0
  mkdir -p "$CBD/data/stable"
  if [ "$2" != "NONE" ]; then printf '%s' "$2" > "$CBD/data/stable/plugins.json"; fi
}
pre_case i01 NONE; run_inst
t "plugins.json absent : créé avec Wizz = true" eq "$(jget "$CBD/data/stable/plugins.json" Wizz)" true
pre_case i02 '{"Other":true,"X":false}'; run_inst
t "fusion : Wizz ajouté" eq "$(jget "$CBD/data/stable/plugins.json" Wizz)" true
t "fusion : clé Other conservée" eq "$(jget "$CBD/data/stable/plugins.json" Other)" true
t "fusion : clé X conservée (false)" eq "$(jget "$CBD/data/stable/plugins.json" X)" false
pre_case i03 '{"wizz":false}'; h0=$(fsha "$CBD/data/stable/plugins.json"); run_inst
t "clé « wizz » (autre casse) : NON confondue avec Wizz (BetterDiscord est sensible à la casse), Wizz ajouté" bash -c '[ "$1" = true ] && [ "$2" = false ]' _ "$(jget "$CBD/data/stable/plugins.json" Wizz)" "$(jget "$CBD/data/stable/plugins.json" wizz)"
t "clé « wizz » (autre casse) : message « Wizz ajouté » (et pas « figure déjà »)" bash -c 'printf "%s" "$1" | grep -Fq "Wizz ajouté à plugins.json" && ! printf "%s" "$1" | grep -Fq "figure déjà"' _ "$OUT"
pre_case i04 '{bad json'; h0=$(fsha "$CBD/data/stable/plugins.json"); run_inst
t "JSON illisible : fichier inchangé" eq "$(fsha "$CBD/data/stable/plugins.json")" "$h0"
t "JSON illisible : avertissement, installation réussie (code 0)" bash -c '[ "$1" = 0 ] && printf "%s" "$2" | grep -Fq "illisible"' _ "$CODE" "$OUT"
pre_case i05 '[1,2]'; h0=$(fsha "$CBD/data/stable/plugins.json"); run_inst
t "JSON non-objet ([1,2]) : fichier inchangé" eq "$(fsha "$CBD/data/stable/plugins.json")" "$h0"
pre_case i06 $'\xEF\xBB\xBF{"A":1}'; run_inst
t "BOM en entrée : lu et fusionné" eq "$(jget "$CBD/data/stable/plugins.json" Wizz)" true
t "BOM en entrée : écriture SANS BOM" no_bom "$CBD/data/stable/plugins.json"
pre_case i07 ''; run_inst
t "fichier vide : devient { Wizz: true }" eq "$(jget "$CBD/data/stable/plugins.json" Wizz)" true
endsection

# ===================================================================================================
section "J. Verrou, chemins difficiles" 16
# ===================================================================================================
mk_case j01; use_fake_bdcli; fx_discord_clean
start_holder named; SLP=$HOLDER
mkdir -p "$CT/wizz-mac-installer.lock"; echo "$SLP" > "$CT/wizz-mac-installer.lock/pid"
run_inst
t "verrou tenu par un autre processus : code 1" eq "$CODE" 1
t "verrou tenu : message « déjà en cours »" has "$OUT" "déjà en cours"
t "verrou tenu : le message donne le chemin du verrou" has "$OUT" "$CT/wizz-mac-installer.lock"
t "verrou tenu : bdcli non appelé" spy_not "bdcli"
t "verrou tenu : le verrou de l'autre est intact (même pid)" eq "$(cat "$CT/wizz-mac-installer.lock/pid")" "$SLP"
safe_kill -TERM "$SLP"; wait "$SLP" 2>/dev/null; untrack_pid "$SLP"
mk_case j02; use_fake_bdcli; fx_discord_clean
( exit 0 ) & DEAD=$!; wait "$DEAD" 2>/dev/null
mkdir -p "$CT/wizz-mac-installer.lock"; echo "$DEAD" > "$CT/wizz-mac-installer.lock/pid"
run_inst
t "verrou périmé (processus disparu) : repris, code 0" eq "$CODE" 0
t "verrou périmé : verrou retiré à la fin" nex "$CT/wizz-mac-installer.lock"
mk_case j03 weird; use_fake_bdcli; fx_discord_clean; run_inst
t "chemins avec espaces/accents/parenthèses/& : installation réussie (code 0)" eq "$CODE" 0
t "chemins difficiles : BetterDiscord présent sur disque" bash -c '[ -f "$1/app/index.js" ] && [ -f "$1/betterdiscord.app.asar" ]' _ "$CRES"
t "chemins difficiles : plugin copié (SHA256 identique)" eq "$(fsha "$CBD/plugins/Wizz.plugin.js")" "$(fsha "$CP/Wizz.plugin.js")"
mk_case j04 weird; use_fake_bdcli; fx_discord_clean; XENV=("FAKE_BDCLI_MODE=half"); run_inst
t "chemins difficiles + échec : code 1" eq "$CODE" 1
t "chemins difficiles + échec : état restauré OK" has "$OUT" "Vérification de l'état restauré : OK"
mk_case j05; use_fake_bdcli; fx_discord_clean; XENV=("WIZZ_TICK=0.1")
mkdir -p "$CT/wizz-mac-installer.lock"; run_inst
t "verrou sans pid (dossier orphelin) : considéré périmé, code 0" eq "$CODE" 0
# pid réattribué à un AUTRE programme (ligne de commande sans « wizz-mac ») : verrou périmé, repris atomiquement
mk_case j06; use_fake_bdcli; fx_discord_clean; XENV=("WIZZ_TICK=0.1")
start_holder plain; SLP2=$HOLDER
mkdir -p "$CT/wizz-mac-installer.lock"; echo "$SLP2" > "$CT/wizz-mac-installer.lock/pid"
run_inst
t "pid vivant mais pas un processus wizz-mac : verrou repris, code 0" eq "$CODE" 0
t "pid réattribué : le processus étranger n'est pas touché (toujours vivant)" bash -c 'kill -0 "$1" 2>/dev/null' _ "$SLP2"
t "pid réattribué : ni verrou ni dossier .stale ne traîne (dossier temporaire vide)" bash -c '[ -z "$(ls -A "$1")" ]' _ "$CT"
safe_kill -TERM "$SLP2"; wait "$SLP2" 2>/dev/null; untrack_pid "$SLP2"
endsection

# ===================================================================================================
section "K. Désinstalleur : scénarios sans processus" 79
# ===================================================================================================
un_full() { mk_case "$1" ${2-}; fx_discord_injected; fx_bd_data '-' 1 0; }
# K1 complet
un_full k01; s_set=$(fsha "$CBD/data/stable/settings.json"); run_unin --yes
t "complet : code 0" eq "$CODE" 0
t "complet : app.asar restauré (même SHA256)" eq "$(fsha "$CRES/app.asar")" "$ASAR_SHA"
t "complet : dossier app supprimé" nex "$CRES/app"
t "complet : betterdiscord.app.asar renommé (plus là)" nex "$CRES/betterdiscord.app.asar"
t "complet : Wizz.plugin.js supprimé" nex "$CBD/plugins/Wizz.plugin.js"
t "complet : clé Wizz retirée, plugins.json conservé" eq "$(jget "$CBD/data/stable/plugins.json" Wizz)" MISSING
t "complet : data/betterdiscord.asar supprimé (dossiers de canal vides ignorés)" nex "$CBD/data/betterdiscord.asar"
t "complet : réglages data/stable/settings.json intacts" eq "$(fsha "$CBD/data/stable/settings.json")" "$s_set"
t "complet : message « réglages BetterDiscord sont conservés »" has "$OUT" "Tes réglages BetterDiscord sont conservés"
t "complet : plugins/ et themes/ vides supprimés" bash -c '[ ! -e "$1/plugins" ] && [ ! -e "$1/themes" ]' _ "$CBD"
t "complet : data/stable et racine BetterDiscord conservés" bash -c '[ -d "$1/data/stable" ]' _ "$CBD"
t "complet : aucun dossier résiduel app.wizz-old-*, verrou nettoyé" bash -c '[ -z "$(ls "$1" | grep wizz-old)" ] && [ -z "$(ls -A "$2")" ]' _ "$CRES" "$CT"
# K2 idempotent
all0=$(sig "$CASE"); run_unin --yes
t "idempotent : 2e exécution code 0" eq "$CODE" 0
t "idempotent : message « Rien à désinstaller »" has "$OUT" "Rien à désinstaller"
t "idempotent : aucun fichier modifié" eq "$(sig "$CASE")" "$all0"
# K3 état inconnu
un_full k03; printf '%s' "$ASAR_CONTENT" > "$CRES/app.asar"; r0=$(sig "$CRES"); run_unin --yes
t "état inconnu (2 .asar) : code 2 (partiel)" eq "$CODE" 2
t "état inconnu : resources intact" eq "$(sig "$CRES")" "$r0"
t "état inconnu : Wizz quand même retiré" nex "$CBD/plugins/Wizz.plugin.js"
t "état inconnu : message « Désinstallation partielle »" has "$OUT" "Désinstallation partielle"
mk_case k03b; fx_discord_injected; printf '%s' "$ASAR_CONTENT" > "$CRES/app.asar"; all0=$(sig "$CASE"); run_unin --yes
t "état inconnu et rien d'autre à faire : code 2, « Rien n'a pu être désinstallé »" bash -c '[ "$1" = 2 ] && printf "%s" "$2" | grep -Fq "Rien n'"'"'a pu être désinstallé"' _ "$CODE" "$OUT"
t "état inconnu et rien d'autre : aucun fichier modifié" eq "$(sig "$CASE")" "$all0"
# K4 app avec fichier en plus
un_full k04; printf 'intrus' > "$CRES/app/extra.txt"; run_unin --yes
t "app/ avec un fichier en plus : code 2 (état inconnu)" eq "$CODE" 2
t "app/ avec un fichier en plus : dossier app et fichier intacts" bash -c '[ -f "$1/app/extra.txt" ] && [ -f "$1/app/index.js" ]' _ "$CRES"
t "app/ avec un fichier en plus : betterdiscord.app.asar jamais supprimé" test -f "$CRES/betterdiscord.app.asar"
# K5 autres plugins / thèmes
mk_case k05; fx_discord_injected; fx_bd_data '-' 1 0 other.plugin.js; printf 'theme' > "$CBD/themes/t.css"; run_unin --yes
t "autres plugins/thèmes : code 0" eq "$CODE" 0
t "autres plugins/thèmes : autre plugin intact" test -f "$CBD/plugins/other.plugin.js"
t "autres plugins/thèmes : thème intact" test -f "$CBD/themes/t.css"
t "autres plugins/thèmes : betterdiscord.asar conservé" test -f "$CBD/data/betterdiscord.asar"
t "autres plugins/thèmes : Wizz retiré" nex "$CBD/plugins/Wizz.plugin.js"
t "autres plugins/thèmes : message de conservation" has "$OUT" "autres plugins et thèmes sont conservés"
t "autres plugins/thèmes : Discord restauré" eq "$(fsha "$CRES/app.asar")" "$ASAR_SHA"
# K6 autres injections
un_full k06a; mkdir -p "$CA/Discord Canary.app/Contents/Resources/app"; printf '// BetterDiscord\n' > "$CA/Discord Canary.app/Contents/Resources/app/index.js"; c0=$(sig "$CA/Discord Canary.app"); run_unin --yes
t "Canary injecté : code 2 (partiel)" eq "$CODE" 2
t "Canary injecté : betterdiscord.asar CONSERVÉ" test -f "$CBD/data/betterdiscord.asar"
t "Canary injecté : Discord stable quand même restauré" eq "$(fsha "$CRES/app.asar")" "$ASAR_SHA"
t "Canary injecté : message « Désinstallation partielle »" has "$OUT" "Désinstallation partielle"
t "Canary injecté : Canary jamais modifié" eq "$(sig "$CA/Discord Canary.app")" "$c0"
un_full k06b; mkdir -p "$CA/Discord PTB.app/Contents/Resources"; printf 'xxbinaryxx-betterdiscord-yy' > "$CA/Discord PTB.app/Contents/Resources/app.asar"; run_unin --yes
t "PTB dont app.asar mentionne betterdiscord : code 2" eq "$CODE" 2
un_full k06c; mkdir -p "$CA/Discord Development.app/Contents/Resources"; printf 'asar propre sans rien' > "$CA/Discord Development.app/Contents/Resources/app.asar"; run_unin --yes
t "Development propre (app.asar sans mention) : pas de faux positif (code 0)" eq "$CODE" 0
un_full k06d; mkdir -p "$CH/Library/Application Support/discordcanary/0.0.1/modules/discord_desktop_core-1/discord_desktop_core"
printf "require('x/BETTERDISCORD/data/betterdiscord.asar');\n" > "$CH/Library/Application Support/discordcanary/0.0.1/modules/discord_desktop_core-1/discord_desktop_core/index.js"; run_unin --yes
t "desktop_core (installateur officiel, casse différente) : code 2" eq "$CODE" 2
t "desktop_core : betterdiscord.asar conservé" test -f "$CBD/data/betterdiscord.asar"
un_full k06e; printf '{"x":1}' > "$CBD/data/canary/settings.json"; run_unin --yes
t "data/canary contenant un fichier : code 2" eq "$CODE" 2
t "data/canary avec fichier : betterdiscord.asar conservé" test -f "$CBD/data/betterdiscord.asar"
# K7 liens
un_full k07a; mkdir -p "$CASE/outside"; printf '// BetterDiscord\n' > "$CASE/outside/index.js"; rm -f "$CRES/app/index.js" "$CRES/app/package.json"; rmdir "$CRES/app"; ln -s "$CASE/outside" "$CRES/app"; run_unin --yes
t "resources/app = lien : état inconnu, code 2" eq "$CODE" 2
t "resources/app = lien : cible jamais suivie ni supprimée" bash -c '[ -f "$1/outside/index.js" ] && [ -L "$2/app" ]' _ "$CASE" "$CRES"
mk_case k07b; fx_discord_injected; mkdir -p "$CASE/outside/plugins" "$CASE/outside/data/stable"; printf 'p' > "$CASE/outside/plugins/Wizz.plugin.js"; printf '{"Wizz":true}' > "$CASE/outside/data/stable/plugins.json"
mkdir -p "$CH/Library/Application Support"; ln -s "$CASE/outside" "$CBD"; o0=$(sig "$CASE/outside"); run_unin --yes
t "racine BetterDiscord = lien : rien n'est écrit ni supprimé à travers" eq "$(sig "$CASE/outside")" "$o0"
t "racine BetterDiscord = lien : échec signalé (code 1)" eq "$CODE" 1
un_full k07c; printf '{"Wizz":true,"A":1}' > "$CASE/pj.json"; rm -f "$CBD/data/stable/plugins.json"; ln -s "$CASE/pj.json" "$CBD/data/stable/plugins.json"; run_unin --yes
t "plugins.json = lien : fichier cible intact" eq "$(jget "$CASE/pj.json" Wizz)" true
t "plugins.json = lien : avertissement « lien »" has "$OUT" "lien symbolique"
un_full k07d; printf 'cible' > "$CASE/wiz-target.js"; rm -f "$CBD/plugins/Wizz.plugin.js"; ln -s "$CASE/wiz-target.js" "$CBD/plugins/Wizz.plugin.js"; run_unin --yes
t "Wizz.plugin.js = lien : cible intacte" test -f "$CASE/wiz-target.js"
t "Wizz.plugin.js = lien : échec signalé (code 1)" eq "$CODE" 1
# K8 plugins.json cas limites
un_state() { mk_case "$1"; fx_discord_injected; fx_bd_data "$2" 1 0; }
un_state k08a '{"Other":true,"Wizz":true}'; run_unin --yes
t "plugins.json : autre clé préservée" eq "$(jget "$CBD/data/stable/plugins.json" Other)" true
t "plugins.json : clé Wizz retirée" eq "$(jget "$CBD/data/stable/plugins.json" Wizz)" MISSING
un_state k08b '{bad json'; h0=$(fsha "$CBD/data/stable/plugins.json"); run_unin --yes
t "plugins.json illisible : fichier inchangé" eq "$(fsha "$CBD/data/stable/plugins.json")" "$h0"
t "plugins.json illisible : avertissement" has "$OUT" "illisible"
un_state k08c '[1,2]'; h0=$(fsha "$CBD/data/stable/plugins.json"); run_unin --yes
t "plugins.json non-objet : fichier inchangé" eq "$(fsha "$CBD/data/stable/plugins.json")" "$h0"
un_state k08d '{"wizz":true,"B":2}'; run_unin --yes
t "plugins.json : clé « wizz » (autre casse) CONSERVÉE (seule la clé exacte « Wizz » est retirée), B conservée" bash -c '[ "$1" = true ] && [ "$2" = 2 ]' _ "$(jget "$CBD/data/stable/plugins.json" wizz)" "$(jget "$CBD/data/stable/plugins.json" B)"
un_state k08e $'\xEF\xBB\xBF{"Wizz":true,"C":3}'; run_unin --yes
t "plugins.json avec BOM : clé retirée, réécrit sans BOM" bash -c '[ "$1" = MISSING ] && [ "$2" = 3 ]' _ "$(jget "$CBD/data/stable/plugins.json" Wizz)" "$(jget "$CBD/data/stable/plugins.json" C)"
t "plugins.json avec BOM : aucun BOM en sortie" no_bom "$CBD/data/stable/plugins.json"
# K9 confirmation
un_full k09a; STDIN_TEXT=$'OUI\n'; run_unin
t "confirmation « OUI » : désinstallation faite (code 0)" eq "$CODE" 0
t "confirmation « OUI » : Discord restauré" eq "$(fsha "$CRES/app.asar")" "$ASAR_SHA"
un_full k09b; all0=$(sig "$CASE"); STDIN_TEXT=$'non\n'; run_unin
t "confirmation refusée (non) : code 1" eq "$CODE" 1
t "confirmation refusée : rien modifié" eq "$(sig "$CASE")" "$all0"
un_full k09c; all0=$(sig "$CASE"); unset STDIN_TEXT; run_unin
t "pas de réponse (stdin vide) : code 1, rien modifié" bash -c '[ "$1" = 1 ] && [ "$2" = "$3" ]' _ "$CODE" "$(sig "$CASE")" "$all0"
un_full k09d; STDIN_TEXT=$'oui\n'; run_unin
t "confirmation « oui » (minuscules) acceptée" eq "$CODE" 0
unset STDIN_TEXT
# K10 --plan-only
un_full k10; all0=$(sig "$CASE"); run_unin --plan-only
t "--plan-only : aucun effet de bord (apps, home et tmp inchangés)" eq "$(sig "$CASE")" "$all0"
t "--plan-only : code 0" eq "$CODE" 0
t "--plan-only : PLAN-INJECTED=1" has "$OUT" "PLAN-INJECTED=1"
t "--plan-only : PLAN-UNKNOWN=0" has "$OUT" "PLAN-UNKNOWN=0"
t "--plan-only : PLAN-WIZZ=1" has "$OUT" "PLAN-WIZZ=1"
t "--plan-only : PLAN-OTHERS= (vide)" bash -c 'printf "%s\n" "$1" | grep -Fxq "PLAN-OTHERS="' _ "$OUT"
t "--plan-only : PLAN-OTHERUSE=0 et PLAN-NOTHING=0" bash -c 'printf "%s" "$1" | grep -Fq "PLAN-OTHERUSE=0" && printf "%s" "$1" | grep -Fq "PLAN-NOTHING=0"' _ "$OUT"
mk_case k10b; fx_discord_injected; fx_bd_data '-' 1 0 other.plugin.js; printf 't' > "$CBD/themes/t.css"; run_unin --plan-only
t "--plan-only : PLAN-OTHERS=other.plugin.js|t.css" has "$OUT" "PLAN-OTHERS=other.plugin.js|t.css"
un_full k10c; mkdir -p "$CA/Discord Canary.app/Contents/Resources/app"; printf 'betterdiscord' > "$CA/Discord Canary.app/Contents/Resources/app/index.js"; run_unin --plan-only
t "--plan-only : PLAN-OTHERUSE=1 (Canary injecté)" has "$OUT" "PLAN-OTHERUSE=1"
mk_case k10d; fx_discord_clean; run_unin --plan-only
t "--plan-only : PLAN-NOTHING=1 (Discord propre, pas de Wizz)" has "$OUT" "PLAN-NOTHING=1"
un_full k10e; printf '%s' "$ASAR_CONTENT" > "$CRES/app.asar"; run_unin --plan-only
t "--plan-only : PLAN-UNKNOWN=1 (2 .asar)" has "$OUT" "PLAN-UNKNOWN=1"
# K11 chemins difficiles, divers
un_full k11 weird; run_unin --yes
t "chemins difficiles : désinstallation complète (code 0)" eq "$CODE" 0
t "chemins difficiles : app.asar restauré, Wizz retiré" bash -c '[ "$1" = "$2" ] && [ ! -e "$3" ]' _ "$(fsha "$CRES/app.asar")" "$ASAR_SHA" "$CBD/plugins/Wizz.plugin.js"
mk_case k12; fx_bd_data '-' 1 1; run_unin --yes
t "Discord absent mais Wizz présent : code 0, plugin et réglages Wizz.config.json retirés" bash -c '[ "$1" = 0 ] && [ ! -e "$2/plugins/Wizz.plugin.js" ] && [ ! -e "$2/plugins/Wizz.config.json" ]' _ "$CODE" "$CBD"
mk_case k13; run_unin --bogus
t "option inconnue : code 1" eq "$CODE" 1
endsection

# ===================================================================================================
section "L. Désinstalleur : processus et verrou" 20
# ===================================================================================================
mk_case l01; fx_discord_injected; fx_bd_data '-' 1 0; PROC_ENV; ps_running 4242; run_unin --yes
t "processus : code 0" eq "$CODE" 0
t "processus : ordre osascript -> open (fermeture puis relance)" eq "$(spy_seq)" "osascript open"
t "processus : app.asar déjà restauré AU MOMENT de la relance" spy_has "asar=present"
t "processus : Discord restauré" eq "$(fsha "$CRES/app.asar")" "$ASAR_SHA"
mk_case l02; fx_discord_injected; fx_bd_data '-' 1 0; PROC_ENV; : > "$CASE/ps.state"; run_unin --yes
t "Discord fermé au départ : ni osascript ni open" bash -c '[ ! -s "$1" ]' _ "$SPYF"
mk_case l03; fx_discord_injected; fx_bd_data '-' 1 0; XENV=("FAKE_QUIT_MODE=stubborn" "FAKE_KILL_MODE=ignore"); PROC_ENV; ps_running 4242; r0=$(sig "$CRES"); run_unin --yes
t "Discord impossible à fermer : code 1" eq "$CODE" 1
t "Discord impossible à fermer : « Rien n'a été modifié »" has "$OUT" "Rien n'a été modifié"
t "Discord impossible à fermer : resources intact" eq "$(sig "$CRES")" "$r0"
t "Discord impossible à fermer : relance quand même" spy_has "open -a"
mk_case l04; fx_discord_injected; fx_bd_data '-' 1 0; chmod 555 "$CRES"; PROC_ENV; ps_running 4242; r0=$(sig "$CRES"); run_unin --yes; chmod 755 "$CRES"
t "écriture refusée : code 1" eq "$CODE" 1
t "écriture refusée : message « Gestion des apps »" has "$OUT" "Gestion des apps"
t "écriture refusée : Discord NON fermé (aucun osascript/kill/open)" bash -c '[ ! -s "$1" ]' _ "$SPYF"
t "écriture refusée : resources intact" eq "$(sig "$CRES")" "$r0"
mk_case l05; fx_discord_injected; fx_bd_data '-' 1 0; printf 'cible' > "$CASE/wiz-target.js"; rm -f "$CBD/plugins/Wizz.plugin.js"; ln -s "$CASE/wiz-target.js" "$CBD/plugins/Wizz.plugin.js"; PROC_ENV; ps_running 4242; run_unin --yes
t "échec en cours de route : code 1" eq "$CODE" 1
t "échec en cours de route : Discord relancé quand même" spy_has "open -a"
mk_case l06; fx_discord_injected; fx_bd_data '-' 1 0; start_holder named; SLP=$HOLDER
mkdir -p "$CT/wizz-mac-installer.lock"; echo "$SLP" > "$CT/wizz-mac-installer.lock/pid"; all0=$(sig "$CA")
run_unin --yes
t "verrou tenu : code 1 et message « déjà en cours »" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "déjà en cours"' _ "$CODE" "$OUT"
t "verrou tenu : rien modifié" eq "$(sig "$CA")" "$all0"
t "verrou tenu : le verrou de l'autre est intact" eq "$(cat "$CT/wizz-mac-installer.lock/pid")" "$SLP"
run_unin --plan-only
t "verrou tenu : --plan-only (lecture seule) n'est pas bloqué" eq "$CODE" 0
safe_kill -TERM "$SLP"; wait "$SLP" 2>/dev/null; untrack_pid "$SLP"
mk_case l07; fx_discord_injected; fx_bd_data '-' 1 0; ( exit 0 ) & DEAD=$!; wait "$DEAD" 2>/dev/null
mkdir -p "$CT/wizz-mac-installer.lock"; echo "$DEAD" > "$CT/wizz-mac-installer.lock/pid"; run_unin --yes
t "verrou périmé : repris, code 0" eq "$CODE" 0
endsection

# ===================================================================================================
section "M. Lanceur Wizz-Mac.command" 31
# ===================================================================================================
# Moteurs factices : enregistrent leur appel, affichent un plan, renvoient STUB_CODE.
mk_launcher() { # $1 = nom ; chemin difficile
  CASE="$T/c/$1"; CP="$CASE/Wizz (copie) é & co"; CT="$CASE/tmp"; CH="$CASE/home"; CA="$CASE/apps"
  mkdir -p "$CP" "$CT" "$CH" "$CA"
  cp "$SRC/Wizz-Mac.command" "$CP/"; chmod 755 "$CP/Wizz-Mac.command"
  printf '%s' "$PLUGIN_TEXT" > "$CP/Wizz.plugin.js"
  for e in wizz-mac-install.sh wizz-mac-uninstall.sh; do
    cat > "$CP/$e" <<'EOF'
#!/bin/bash
echo "engine-$(basename "$0") args=$* pwd=$(pwd)" >> "$SPY"
echo "STUB $(basename "$0") $*"
case " $* " in
  *' --plan-only '*)
    echo "Plan (lecture seule, rien n'est encore modifié) :"
    echo "  Wizz : plugin présent -> sera retiré"
    if [ -n "${STUB_PAD:-}" ]; then
      pad=""; [ "$STUB_PAD" -gt 0 ] && pad=$(printf 'a%.0s' $(seq 1 "$STUB_PAD"))
      echo "$pad$(printf 'é%.0s' $(seq 1 1700))"; echo "FIN-DU-PLAN"
    fi
    echo "PLAN-INJECTED=1"; echo "PLAN-UNKNOWN=0"; echo "PLAN-WIZZ=1"; echo "PLAN-OTHERS=${STUB_OTHERS:-}"; echo "PLAN-OTHERUSE=${STUB_OTHERUSE:-0}"; echo "PLAN-NOTHING=${STUB_NOTHING:-0}"
    exit "${STUB_PLAN_CODE:-0}" ;;
esac
if [ "${STUB_CODE:-0}" = 2 ]; then echo "Désinstallation partielle: ce qui pouvait être retiré l'a été, mais il reste à faire à la main :"; echo "  - Discord Canary : BetterDiscord présent"; fi
exit "${STUB_CODE:-0}"
EOF
    chmod 755 "$CP/$e"
  done
  SPYF="$CASE/spy.log"; : > "$SPYF"; OSAQ="$CASE/osa.queue"; : > "$OSAQ"; XENV=(); STDIN_TEXT=""; unset STDIN_TEXT
}
run_launcher() { # entrée standard = STDIN_TEXT (obligatoire) ; XENV = surcharges
  local base=("PATH=$STUBS:$SYSPATH" "HOME=$CH" "TMPDIR=$CT" "SPY=$SPYF" "TRAPDIR=$TRAPDIR" "STUBS_DIR=$STUBS" "WIZZ_NO_PAUSE=1" "FAKE_PROC_OK=1" "FAKE_OSA_Q=$OSAQ" "FAKE_RES=$CASE/none")
  OUT=$(printf '%s' "${STDIN_TEXT-}" | env -i "${base[@]}" ${XENV[@]+"${XENV[@]}"} /bin/bash "$CP/Wizz-Mac.command" 2>&1)
  CODE=$?
}
# M1 mode texte, installation
mk_launcher m01; XENV=("WIZZ_NO_DIALOGS=1"); STDIN_TEXT=$'1\no\n'; run_launcher
t "texte/installer : moteur d'installation appelé SANS --yes, depuis son dossier (chemin difficile)" bash -c 'grep -Fq "engine-wizz-mac-install.sh args= pwd=$1" "$2"' _ "$CP" "$SPYF"
t "texte/installer : code 0 et journal wizz-mac-install-*.log créé dans TMPDIR" bash -c '[ "$1" = 0 ] && ls "$2" | grep -Eq "^wizz-mac-install-.*\.log$"' _ "$CODE" "$CT"
t "texte/installer : aucun osascript appelé" spy_not "osascript"
# M2 mode texte, désinstallation
mk_launcher m02; XENV=("WIZZ_NO_DIALOGS=1"); STDIN_TEXT=$'2\nOUI\n'; run_launcher
t "texte/désinstaller : plan d'abord (--plan-only)" spy_has "args=--plan-only"
t "texte/désinstaller : moteur lancé avec --yes après confirmation OUI" spy_has "args=--yes"
t "texte/désinstaller : journal wizz-mac-uninstall-*.log, code 0" bash -c '[ "$1" = 0 ] && ls "$2" | grep -Eq "^wizz-mac-uninstall-.*\.log$"' _ "$CODE" "$CT"
mk_launcher m03; XENV=("WIZZ_NO_DIALOGS=1"); STDIN_TEXT=$'2\nnon\n'; run_launcher
t "texte/désinstaller refusé : le moteur n'est PAS lancé avec --yes" spy_not "args=--yes"
mk_launcher m04; XENV=("WIZZ_NO_DIALOGS=1"); STDIN_TEXT=$'3\n'; run_launcher
t "texte/annuler (3) : aucun moteur lancé, code 0" bash -c '[ "$1" = 0 ] && [ ! -s "$2" ]' _ "$CODE" "$SPYF"
mk_launcher m05; XENV=("WIZZ_NO_DIALOGS=1"); STDIN_TEXT=$'1\nn\n'; run_launcher
t "texte/installer refusé (n) : moteur non lancé" bash -c '[ ! -s "$1" ]' _ "$SPYF"
mk_launcher m06; XENV=("WIZZ_NO_DIALOGS=1" "STUB_NOTHING=1"); STDIN_TEXT=$'2\n'; run_launcher
t "texte/désinstaller sans rien à faire : « Rien à désinstaller », moteur non lancé avec --yes" bash -c 'printf "%s" "$1" | grep -Fq "Rien à désinstaller" && ! grep -Fq "args=--yes" "$2"' _ "$OUT" "$SPYF"
# M3 dialogues (osascript espion)
mk_launcher m07; printf 'BTN:Installer\nBTN:Installer\nBTN:OK\n' > "$OSAQ"; STDIN_TEXT=""; run_launcher
t "dialogues/installer : moteur appelé, code 0" bash -c '[ "$1" = 0 ] && grep -Fq "engine-wizz-mac-install.sh args=" "$2"' _ "$CODE" "$SPYF"
t "dialogues/installer : 3 boîtes (choix, confirmation, résultat)" eq "$(spy_count 'osascript-dialog')" 3
mk_launcher m08; printf 'CANCEL\n' > "$OSAQ"; run_launcher
t "dialogues/annuler au premier dialogue : code 0, moteur non lancé" bash -c '[ "$1" = 0 ] && ! grep -Fq engine- "$2"' _ "$CODE" "$SPYF"
mk_launcher m09; printf 'FAIL\n' > "$OSAQ"; XENV=(); STDIN_TEXT=$'3\n'; run_launcher
t "osascript en échec : repli en mode texte (menu 1/2/3 affiché)" has "$OUT" "1) Installer Wizz"
mk_launcher m10; printf 'BTN:Désinstaller\nBTN:Désinstaller\nBTN:OK\n' > "$OSAQ"; STDIN_TEXT=""; run_launcher
t "dialogues/désinstaller : plan affiché dans la confirmation" bash -c 'grep -Fq "Plan (lecture seule" "$1" && grep -Fq "args=--yes" "$1"' _ "$SPYF"
mk_launcher m11; printf 'BTN:Désinstaller\nCANCEL\n' > "$OSAQ"; STDIN_TEXT=""; run_launcher
t "dialogues/désinstaller annulé à la confirmation : moteur non lancé avec --yes" spy_not "args=--yes"
mk_launcher m12; printf 'BTN:Désinstaller\nBTN:Désinstaller\nBTN:OK\n' > "$OSAQ"; XENV=("STUB_CODE=2"); STDIN_TEXT=""; run_launcher
t "résultat partiel : code 2 propagé" eq "$CODE" 2
t "résultat partiel : la boîte de résultat liste ce qui reste (Canary)" bash -c 'grep -Fq "partielle" "$1" && grep -Fq "Discord Canary : BetterDiscord présent" "$1"' _ "$SPYF"
mk_launcher m13; printf 'BTN:Installer\nBTN:Installer\nBTN:OK\n' > "$OSAQ"; XENV=("STUB_CODE=1"); STDIN_TEXT=""; run_launcher
t "résultat échec : code 1 propagé" eq "$CODE" 1
t "résultat échec : boîte avec le chemin du journal, puis open du journal" bash -c 'grep -Eq "wizz-mac-install-.*\.log" "$1" && grep -Eq "^open .*wizz-mac-install-.*\.log" "$1"' _ "$SPYF"
mk_launcher m14; printf 'BTN:Désinstaller\n' > "$OSAQ"; XENV=("STUB_PLAN_CODE=1"); STDIN_TEXT=""; run_launcher
t "plan en échec : code 1 et moteur non lancé avec --yes" bash -c '[ "$1" = 1 ] && ! grep -Fq "args=--yes" "$2"' _ "$CODE" "$SPYF"
# M4 fichiers manquants
mk_launcher m15; rm -f "$CP/wizz-mac-install.sh"; XENV=("WIZZ_NO_DIALOGS=1"); STDIN_TEXT=""; run_launcher
t "moteur d'installation absent : code 1, message clair" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "wizz-mac-install.sh) est introuvable"' _ "$CODE" "$OUT"
mk_launcher m16; rm -f "$CP/wizz-mac-uninstall.sh"; XENV=("WIZZ_NO_DIALOGS=1"); STDIN_TEXT=""; run_launcher
t "moteur de désinstallation absent : code 1, message clair" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "wizz-mac-uninstall.sh) est introuvable"' _ "$CODE" "$OUT"
mk_launcher m17; rm -f "$CP/Wizz.plugin.js"; XENV=("WIZZ_NO_DIALOGS=1"); STDIN_TEXT=""; run_launcher
t "Wizz.plugin.js absent : code 1, message clair" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "Wizz.plugin.js est introuvable"' _ "$CODE" "$OUT"
mk_launcher m18; rm -f "$CP/wizz-mac-install.sh"; printf 'CANCEL\n' > "$OSAQ"; STDIN_TEXT=""; run_launcher
t "fichier absent en mode dialogues : boîte d'erreur affichée (osascript), code 1" bash -c '[ "$1" = 1 ] && grep -Fq "osascript-dialog" "$2"' _ "$CODE" "$SPYF"
mk_launcher m19; XENV=("WIZZ_NO_DIALOGS=1" "STUB_CODE=1"); STDIN_TEXT=$'1\no\n'; run_launcher
t "mode texte : échec du moteur, code 1 propagé, journal indiqué, pas de open" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "Journal :" && ! grep -Fq "open " "$3"' _ "$CODE" "$OUT" "$SPYF"
# M9 : la boîte de dialogue du plan est coupée sans casser un caractère UTF-8 (plan long, coupe en plein « é »)
mk_launcher m21
PFX=$(printf 'STUB wizz-mac-uninstall.sh --plan-only\nPlan (lecture seule, rien n'"'"'est encore modifié) :\n  Wizz : plugin présent -> sera retiré\n' | wc -c | tr -d ' ')
PADN=0; if [ $(( (1500 - PFX) % 2 )) -eq 0 ]; then PADN=1; fi
printf 'BTN:Désinstaller\nBTN:Désinstaller\nBTN:OK\n' > "$OSAQ"; XENV=("STUB_PAD=$PADN"); STDIN_TEXT=""; run_launcher
utf8_valid() { perl -e 'use Encode; local $/; open(my $h, "<:raw", $ARGV[0]) or exit 2; my $x = <$h>; eval { Encode::decode("UTF-8", $x, Encode::FB_CROAK) }; exit($@ ? 1 : 0)' "$1"; }
t "plan long en UTF-8 : le texte de la boîte de dialogue reste de l'UTF-8 valide (pas de coupe au milieu d'un caractère)" utf8_valid "$SPYF"
t "plan long : texte tronqué (« FIN-DU-PLAN » n'est pas dans la boîte de dialogue)" bash -c '! grep -Fq FIN-DU-PLAN "$1"' _ "$SPYF"
mk_launcher m20; XENV=("WIZZ_NO_DIALOGS=1"); STDIN_TEXT=$'2\nOUI\n'; run_launcher
t "le lanceur passe bien chaque moteur depuis son propre dossier (chemin difficile, pwd correct)" bash -c 'grep -Fq "pwd=$1" "$2"' _ "$CP" "$SPYF"
t "install-mac.command (repli) inchangé : SHA256 d'origine" eq "$(fsha "$REPO/install/install-mac.command")" "8d3dd2f2a43f6a0b811e7fde9497fb05f5d3deb5cec585afb725c8a9150be22a"
no_python_jq() { local f; for f in "$@"; do if grep -v '^[[:space:]]*#' "$f" | grep -Eq '(^|[^a-z_])(python3?|jq)[[:space:]]'; then return 1; fi; done; return 0; }
t "ni python ni jq dans les scripts Mac (stub python3 de macOS)" no_python_jq "$SRC/Wizz-Mac.command" "$SRC/wizz-mac-install.sh" "$SRC/wizz-mac-uninstall.sh"
endsection

# ===================================================================================================
section "N. Écritures refusées : liens symboliques, lecture incomplète" 12
# ===================================================================================================
# N1 Wizz.plugin.js (source) = lien
mk_case n01; use_fake_bdcli; fx_discord_clean; printf '%s' "$PLUGIN_TEXT" > "$CASE/real-plugin.js"; rm -f "$CP/Wizz.plugin.js"; ln -s "$CASE/real-plugin.js" "$CP/Wizz.plugin.js"; r0=$(sig "$CRES"); run_inst
t "plugin source = lien : code 1 et message « lien symbolique »" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "lien symbolique"' _ "$CODE" "$OUT"
t "plugin source = lien : bdcli non appelé" spy_not "bdcli"
t "plugin source = lien : Discord intact et dossier BetterDiscord non créé" bash -c '[ "$1" = "$2" ] && [ ! -e "$3" ]' _ "$(sig "$CRES")" "$r0" "$CBD"
# N2 Wizz.plugin.js (destination) = lien
mk_case n02; use_fake_bdcli; fx_discord_injected; fx_bd_data '{"Other":true}' 0 0; printf 'cible' > "$CASE/wiz-target.js"; ln -s "$CASE/wiz-target.js" "$CBD/plugins/Wizz.plugin.js"; h0=$(fsha "$CBD/data/stable/plugins.json"); run_inst
t "plugin destination = lien : code 1 et message « lien symbolique »" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "lien symbolique"' _ "$CODE" "$OUT"
t "plugin destination = lien : cible intacte, lien conservé" bash -c '[ "$(cat "$1")" = cible ] && [ -L "$2" ]' _ "$CASE/wiz-target.js" "$CBD/plugins/Wizz.plugin.js"
t "plugin destination = lien : plugins.json non modifié" eq "$(fsha "$CBD/data/stable/plugins.json")" "$h0"
# N3 plugins.json = lien (mode ajout)
mk_case n03; use_fake_bdcli; fx_discord_injected; fx_bd_data NONE 0 0; printf '{"A":1}' > "$CASE/pj.json"; ln -s "$CASE/pj.json" "$CBD/data/stable/plugins.json"; h0=$(fsha "$CASE/pj.json"); run_inst
t "plugins.json = lien (ajout) : code 0 (le plugin est installé) et avertissement « lien symbolique »" bash -c '[ "$1" = 0 ] && printf "%s" "$2" | grep -Fq "lien symbolique"' _ "$CODE" "$OUT"
t "plugins.json = lien (ajout) : fichier cible intact, lien conservé" bash -c '[ "$1" = "$2" ] && [ -L "$3" ]' _ "$(fsha "$CASE/pj.json")" "$h0" "$CBD/data/stable/plugins.json"
t "plugins.json = lien (ajout) : le plugin est quand même copié" eq "$(fsha "$CBD/plugins/Wizz.plugin.js")" "$(fsha "$CP/Wizz.plugin.js")"
# N4 find en échec : instantané incomplet refusé
mk_case n04; use_fake_bdcli; fx_discord_clean; mkdir -p "$CBD/plugins/locked"; chmod 000 "$CBD/plugins/locked"; r0=$(sig "$CRES"); run_inst; chmod 755 "$CBD/plugins/locked"
t "dossier illisible (find en échec) : code 1, « Lecture impossible » et « impossible de mémoriser »" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "Lecture impossible" && printf "%s" "$2" | grep -Fq "impossible de mémoriser"' _ "$CODE" "$OUT"
t "dossier illisible : bdcli non appelé" spy_not "bdcli"
t "dossier illisible : Discord intact (rien fermé ni modifié)" eq "$(sig "$CRES")" "$r0"
endsection

# ===================================================================================================
section "O. Interruption (SIGINT, SIGHUP) pendant bdcli : arbre tué, retour à l'état initial, relance, verrou libéré" 18
# ===================================================================================================
sig_run() { # $1 = nom du cas, $2 = signal (INT|HUP) : installateur en arrière-plan, bdcli lent, Discord « tournant »
  rb_fixture "$1"; PIDDIR="$CASE/pids"; mkdir -p "$PIDDIR"
  XENV=("FAKE_BDCLI_MODE=slow" "FAKE_PIDDIR=$PIDDIR" "FAKE_PS_REAL_PPID=1" "WIZZ_BDCLI_TICKS=300"); PROC_ENV; ps_running 4242
  _envargs
  # perl remet les signaux à leur valeur par défaut avant exec (un « & » non interactif ignore SIGINT : sans cela, le trap ne marcherait pas)
  env -i "${ENVARGS[@]}" /usr/bin/perl -e '$SIG{$_} = "DEFAULT" for qw(INT TERM HUP); exec @ARGV' bash "$CP/wizz-mac-install.sh" > "$CASE/out.txt" 2>&1 < /dev/null &
  BGPID=$!; track_pid "$BGPID"
  local i=0
  while [ ! -s "$PIDDIR/sleep.pid" ] && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done
  BD_PID=$(cat "$PIDDIR/bdcli.pid" 2>/dev/null); SL_PID=$(cat "$PIDDIR/sleep.pid" 2>/dev/null)
  if [ -n "$BD_PID" ]; then track_pid "$BD_PID"; fi
  if [ -n "$SL_PID" ]; then track_pid "$SL_PID"; fi
  safe_kill "-$2" "$BGPID"
  i=0
  while kill -0 "$BGPID" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
  if kill -0 "$BGPID" 2>/dev/null; then safe_kill -KILL "$BGPID"; fi
  wait "$BGPID" 2>/dev/null; CODE=$?; untrack_pid "$BGPID"
  OUT=$(cat "$CASE/out.txt")
}
ck_sig() { # $1 = libellé, $2 = code attendu
  t "$1 : code de sortie $2" eq "$CODE" "$2"
  t "$1 : ordre osascript -> bdcli -> open (Discord relancé après l'interruption)" eq "$(spy_seq)" "osascript bdcli open"
  t "$1 : app.asar déjà remis AU MOMENT de la relance de Discord" spy_has "asar=present"
  t "$1 : app.asar restauré (même SHA256), ni betterdiscord.app.asar ni dossier app" bash -c '[ "$(cat "$1/app.asar" | { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi; } | cut -d" " -f1)" = "$2" ] && [ ! -e "$1/betterdiscord.app.asar" ] && [ ! -e "$1/app" ]' _ "$CRES" "$ASAR_SHA"
  t "$1 : arbre BetterDiscord préexistant intact" eq "$(sig "$CBD")" "$RB_BD0"
  t "$1 : rapport « Vérification de l'état restauré : OK »" has "$OUT" "Vérification de l'état restauré : OK"
  t "$1 : bdcli ET son sous-processus (sleep) tués, aucun orphelin" none_alive "$BD_PID" "$SL_PID" "$BGPID"
  untrack_pid "$BD_PID"; untrack_pid "$SL_PID"
  t "$1 : verrou libéré et dossier de travail wizz-mac.XXXXXX supprimé (seul le journal de bdcli reste)" bash -c '[ ! -e "$1/wizz-mac-installer.lock" ] && [ -z "$(ls -A "$1" | grep -E "^wizz-mac\.|stale")" ] && ls "$1" | grep -Eq "^wizz-mac-bdcli-.*\.log$"' _ "$CT"
  t "$1 : plugin Wizz NON copié" nex "$CBD/plugins/Wizz.plugin.js"
}
sig_run o01 INT; ck_sig "SIGINT pendant bdcli" 130
sig_run o02 HUP; ck_sig "SIGHUP pendant bdcli" 129
endsection

# ===================================================================================================
section "P. desktop_core (installateur officiel) : instantané, comparaison, data/betterdiscord.asar protégé" 16
# ===================================================================================================
dc_path() { printf '%s' "$CH/Library/Application Support/discordcanary/0.0.1/modules/discord_desktop_core-1/discord_desktop_core/index.js"; }
mk_dc() { local f; f=$(dc_path); mkdir -p "$(dirname "$f")"; printf '%s' "$1" > "$f"; }
# P1 injection desktop_core présente : le moteur de BetterDiscord créé par la tentative est CONSERVÉ
rb_fixture p01; mk_dc "require('x/BetterDiscord/data/betterdiscord.asar');"; XENV=("FAKE_BDCLI_MODE=asar_noinject"); run_inst
t "desktop_core injecté + échec : code 1" eq "$CODE" 1
t "desktop_core injecté : data/betterdiscord.asar NON supprimé" bash -c '[ -f "$1/data/betterdiscord.asar" ]' _ "$CBD"
t "desktop_core injecté : message « CONSERVÉ » (et pas de faux « OK »)" bash -c 'printf "%s" "$1" | grep -Fq "CONSERVÉ" && ! printf "%s" "$1" | grep -Fq "restauré : OK"' _ "$OUT"
t "desktop_core injecté : réparation manuelle donnée" has "$OUT" "Réparation manuelle"
t "desktop_core injecté : app.asar de Discord intact (même SHA256)" eq "$(fsha "$CRES/app.asar")" "$ASAR_SHA"
# P2 témoin : sans injection ailleurs, le même échec retire le fichier et l'état est OK
rb_fixture p02; XENV=("FAKE_BDCLI_MODE=asar_noinject"); run_inst
t "témoin sans autre injection : code 1" eq "$CODE" 1
t "témoin sans autre injection : data/betterdiscord.asar supprimé (créé par la tentative)" nex "$CBD/data/betterdiscord.asar"
t "témoin sans autre injection : « Vérification de l'état restauré : OK »" has "$OUT" "Vérification de l'état restauré : OK"
# P3 autre Discord (Canary) injecté : même protection
rb_fixture p03; mkdir -p "$CA/Discord Canary.app/Contents/Resources/app"; printf '// BetterDiscord\n' > "$CA/Discord Canary.app/Contents/Resources/app/index.js"; XENV=("FAKE_BDCLI_MODE=asar_noinject"); run_inst
t "Canary injecté + échec : code 1" eq "$CODE" 1
t "Canary injecté : data/betterdiscord.asar NON supprimé" bash -c '[ -f "$1/data/betterdiscord.asar" ]' _ "$CBD"
# P4 desktop_core modifié par la tentative : l'écart est détecté
rb_fixture p04; mk_dc "// BetterDiscord officiel"; XENV=("FAKE_BDCLI_MODE=dc_modify" "FAKE_DC=$(dc_path)"); run_inst
t "desktop_core modifié pendant la tentative : code 1" eq "$CODE" 1
t "desktop_core modifié : ÉCART signalé" has "$OUT" "ÉCART"
t "desktop_core modifié : le fichier concerné est cité (desktop_core ... a changé)" bash -c 'printf "%s" "$1" | grep -Fq "desktop_core" && printf "%s" "$1" | grep -Fq "a changé pendant la tentative"' _ "$OUT"
# P5 desktop_core apparu pendant la tentative
rb_fixture p05; XENV=("FAKE_BDCLI_MODE=dc_modify" "FAKE_DC=$(dc_path)"); run_inst
t "desktop_core apparu pendant la tentative : signalé" has "$OUT" "est apparu pendant la tentative"
# P6 index.js illisible : instantané impossible, rien n'est fermé ni lancé
rb_fixture p06; mk_dc "x"; chmod 000 "$(dc_path)"; r0=$(sig "$CRES"); run_inst; chmod 644 "$(dc_path)"
t "desktop_core illisible : code 1 et « impossible de mémoriser »" bash -c '[ "$1" = 1 ] && printf "%s" "$2" | grep -Fq "impossible de mémoriser"' _ "$CODE" "$OUT"
t "desktop_core illisible : bdcli non appelé, Discord intact" bash -c '! grep -Fq bdcli "$1" && [ "$2" = "$3" ]' _ "$SPYF" "$(sig "$CRES")" "$r0"
endsection

# ===================================================================================================
section "Q. Lanceur : Ctrl+C (SIGINT au groupe de processus), le rapport du moteur n'est pas perdu" 7
# ===================================================================================================
# Le moteur factice piège SIGINT, écrit un RAPPORT après le signal puis sort en 130. Le test envoie SIGINT à TOUT le groupe
# (comme le fait le terminal) : lanceur, moteur et tee. Sans « tee » protégé, le rapport est perdu et le lanceur meurt.
mk_launcher q01
cat > "$CP/wizz-mac-install.sh" <<'EOF'
#!/bin/bash
echo "engine-$(basename "$0") args=$*" >> "$SPY"
trap 'sleep 0.3; echo "RAPPORT-APRES-SIGNAL"; echo "sigint-recu" >> "$SPY"; exit 130' INT
echo "MOTEUR-PRET"
: > "$READYF"
i=0
while [ "$i" -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
echo "MOTEUR-FIN-SANS-SIGNAL"
exit 0
EOF
chmod 755 "$CP/wizz-mac-install.sh"
printf 'BTN:Installer\nBTN:Installer\nBTN:OK\n' > "$OSAQ"
: > "$CASE/stdin.txt"
env -i "PATH=$STUBS:$SYSPATH" "HOME=$CH" "TMPDIR=$CT" "SPY=$SPYF" "TRAPDIR=$TRAPDIR" "STUBS_DIR=$STUBS" "WIZZ_NO_PAUSE=1" "FAKE_PROC_OK=1" "FAKE_OSA_Q=$OSAQ" "FAKE_RES=$CASE/none" "READYF=$CASE/ready" \
  /usr/bin/perl -e 'for my $s (qw(INT TERM HUP)) { $SIG{$s} = "DEFAULT" } setpgrp(0, 0); exec @ARGV' /bin/bash "$CP/Wizz-Mac.command" > "$CASE/out.txt" 2>&1 < "$CASE/stdin.txt" &
BGPID=$!; track_pid "$BGPID"
i=0; while [ ! -e "$CASE/ready" ] && [ "$i" -lt 150 ]; do sleep 0.1; i=$((i + 1)); done
if proc_ours "$BGPID"; then kill -INT -- "-$BGPID" 2>/dev/null; fi
i=0; while kill -0 "$BGPID" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
if kill -0 "$BGPID" 2>/dev/null; then if proc_ours "$BGPID"; then kill -KILL -- "-$BGPID" 2>/dev/null; fi; fi
wait "$BGPID" 2>/dev/null; CODE=$?; untrack_pid "$BGPID"
OUT=$(cat "$CASE/out.txt")
t "Ctrl+C : le lanceur survit et propage le code 130 du moteur" eq "$CODE" 130
t "Ctrl+C : le rapport écrit par le moteur APRÈS le signal arrive à la sortie du lanceur" has "$OUT" "RAPPORT-APRES-SIGNAL"
t "Ctrl+C : le même rapport est dans le journal (tee n'est pas mort)" bash -c 'cat "$1"/wizz-mac-install-*.log | grep -Fq RAPPORT-APRES-SIGNAL' _ "$CT"
t "Ctrl+C : le moteur a bien reçu SIGINT (disposition par défaut héritée, pas « ignoré »)" spy_has "sigint-recu"
t "Ctrl+C : la boîte de résultat « Interrompu » est affichée (3 boîtes) et le lanceur le dit" bash -c '[ "$(grep -Fc osascript-dialog "$1")" = 3 ] && grep -Fq Interrompu "$1" && printf "%s" "$2" | grep -Fq INTERROMPU' _ "$SPYF" "$OUT"
t "Ctrl+C : plus aucun processus du lanceur ne traîne" none_alive "$BGPID"
launcher_trap_ok() {
  local f=$1
  grep -Fq "trap ':' INT" "$f" || return 1
  [ "$(grep -Fc "(trap '' INT HUP; exec tee" "$f")" = 2 ] || return 1
  if grep -Eq "^[[:space:]]*trap '' INT[[:space:]]*$" "$f"; then return 1; fi
  return 0
}
t "lanceur : trap INT non vide (« : ») et tee protégé (« trap '' INT HUP; exec tee »), jamais « trap '' INT » seul" launcher_trap_ok "$SRC/Wizz-Mac.command"
endsection

# ===================================================================================================
section "R. Tour 2 : instantané (SN_RES), désinstalleur interrompu, état résiduel app.wizz-old-*" 9
# ===================================================================================================
lib_run() { # $1 = install|uninstall ; $2 = code exécuté après chargement de la bibliothèque ; XENV = surcharges ; renvoie OUT / CODE
  cat > "$CASE/lib.sh" <<EOF
set -u
WIZZ_LIB_ONLY=1
. "\$T_ENGINE"
$2
EOF
  _envargs
  OUT=$(env -i "${ENVARGS[@]}" "T_ENGINE=$CP/wizz-mac-$1.sh" bash "$CASE/lib.sh" 2>&1 </dev/null)
  CODE=$?
}
# R1 : un second Discord.app apparaît dans l'AUTRE dossier d'applications pendant bdcli : la remise en état vise le dossier mémorisé
mk_case r01; use_fake_bdcli
A2="$CASE/apps2"; mkdir -p "$A2/Discord.app/Contents/Resources"; printf '%s' "$ASAR_CONTENT" > "$A2/Discord.app/Contents/Resources/app.asar"
XENV=("FAKE_BDCLI_MODE=half_second" "FAKE_RES=$A2/Discord.app/Contents/Resources" "FAKE_RES2=$CRES" "T_A2=$A2")
lib_run install 'wz_init_env install || exit 90
WZ_APPS_ROOT2=$T_A2
wz_make_work || exit 91
wz_install_core
echo "RC=$?"
wz_cleanup_work'
t "second Discord.app apparu pendant bdcli : échec (RC=1) et « Vérification de l'état restauré : OK » sur le dossier mémorisé" bash -c 'printf "%s" "$1" | grep -Fq "RC=1" && printf "%s" "$1" | grep -Fq "Vérification de l'"'"'état restauré : OK"' _ "$OUT"
t "second Discord.app : le Discord MÉMORISÉ est remis à l'état initial (app.asar identique, ni dossier app ni betterdiscord.app.asar)" bash -c '[ "$(cat "$1/app.asar" | { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi; } | cut -d" " -f1)" = "$2" ] && [ ! -e "$1/app" ] && [ ! -e "$1/betterdiscord.app.asar" ]' _ "$A2/Discord.app/Contents/Resources" "$ASAR_SHA"
t "second Discord.app : le second dossier n'est PAS touché (son dossier app et son app.asar sont intacts)" bash -c '[ "$(cat "$1/app/keep.txt")" = "a moi" ] && [ "$(cat "$1/app.asar")" = AUTRE-DISCORD ]' _ "$CRES"
# R2 : désinstalleur, signal reçu PENDANT la restauration : masqué (la restauration va au bout), traps remis ensuite
mk_case r02; fx_discord_injected; fx_bd_data '-' 1 0
lib_run uninstall 'eval "$(declare -f wz_remove_injected_appdir | sed "1s/wz_remove_injected_appdir/wz_orig_remove_injected_appdir/")"
wz_remove_injected_appdir() { wz_orig_remove_injected_appdir "$@"; kill -INT $$; return 0; }
wz_init_env uninstall || exit 90
trap "exit 130" INT TERM HUP
wz_build_plan
wz_run_uninstall_actions
echo "APRES-ACTIONS"
kill -INT $$
echo "TRAP-NON-REMIS"'
t "désinstalleur : SIGINT reçu pendant la restauration est masqué (APRES-ACTIONS atteint)" has "$OUT" "APRES-ACTIONS"
t "désinstalleur : la restauration est allée au bout (app.asar remis, plus de betterdiscord.app.asar ni app)" bash -c '[ "$1" = "$2" ] && [ ! -e "$3/betterdiscord.app.asar" ] && [ ! -e "$3/app" ]' _ "$(fsha "$CRES/app.asar")" "$ASAR_SHA" "$CRES"
t "désinstalleur : traps remis après la section critique (un SIGINT suivant sort en 130, sans « TRAP-NON-REMIS »)" bash -c '[ "$1" = 130 ] && ! printf "%s" "$2" | grep -Fq TRAP-NON-REMIS' _ "$CODE" "$OUT"
# R3 : état résiduel d'un désinstalleur tué de force (kill -9) : app.wizz-old-* signalé dans « état inconnu »
mk_case r03; fx_discord_injected; fx_bd_data '-' 1 0
mv "$CRES/app" "$CRES/app.wizz-old-1a2b3c4d"
r0=$(sig "$CRES"); run_unin --plan-only
t "reste d'interruption (betterdiscord.app.asar seul + app.wizz-old-*) : état inconnu (PLAN-UNKNOWN=1)" has "$OUT" "PLAN-UNKNOWN=1"
t "reste d'interruption : le message d'état inconnu cite le dossier app.wizz-old-1a2b3c4d" has "$OUT" "app.wizz-old-1a2b3c4d"
run_unin --yes
t "reste d'interruption : désinstallation en code 2 (partiel), Discord intact (rien touché)" bash -c '[ "$1" = 2 ] && [ "$2" = "$3" ]' _ "$CODE" "$(sig "$CRES")" "$r0"
endsection

# ===================================================================================================
section "S. Verrou : lien symbolique refusé, reste .stale.<pid> déjà présent" 6
# ===================================================================================================
LOCKSCRIPT_PRE='wz_init_env install || exit 90
LOCK="$TMPDIR/wizz-mac-installer.lock"'
# S1 : un reste « .stale.<pid> » du même nom existe déjà : supprimé, le verrou est repris (rien n'est déplacé DANS le reste)
mk_case s01; XENV=("WIZZ_TICK=0.1")
lib_run install "$LOCKSCRIPT_PRE"'
mkdir "$LOCK"
mkdir -p "$LOCK.stale.$$"; echo 4242 > "$LOCK.stale.$$/pid"
wz_lock_enter; echo "RC=$?"
echo "PIDOK=$([ "$(cat "$LOCK/pid" 2>/dev/null)" = "$$" ] && echo 1 || echo 0)"
echo "STALE-GONE=$([ ! -e "$LOCK.stale.$$" ] && echo 1 || echo 0)"
wz_lock_exit'
t "reste .stale.<pid> déjà présent : verrou repris (RC=0), pid du verrou = le nôtre" bash -c 'printf "%s" "$1" | grep -Fq "RC=0" && printf "%s" "$1" | grep -Fq "PIDOK=1"' _ "$OUT"
t "reste .stale.<pid> déjà présent : le reste est supprimé (rien n'est déplacé dedans)" has "$OUT" "STALE-GONE=1"
# S2 : le reste ne peut pas être supprimé (sous-dossier) : abandon propre, verrou d'origine intact, rien de déplacé
mk_case s02; XENV=("WIZZ_TICK=0.1")
lib_run install "$LOCKSCRIPT_PRE"'
mkdir "$LOCK"
mkdir -p "$LOCK.stale.$$/sub"
wz_lock_enter; echo "RC=$?"
echo "LOCK-INTACT=$([ -d "$LOCK" ] && echo 1 || echo 0)"
echo "NESTED=$([ -e "$LOCK.stale.$$/wizz-mac-installer.lock" ] && echo 1 || echo 0)"'
t "reste .stale.<pid> non supprimable : abandon (RC=2) avec message explicite" bash -c 'printf "%s" "$1" | grep -Fq "RC=2" && printf "%s" "$1" | grep -Fq "ne peut pas être supprimé"' _ "$OUT"
t "reste .stale.<pid> non supprimable : verrou d'origine intact, rien déplacé dans le reste" bash -c 'printf "%s" "$1" | grep -Fq "LOCK-INTACT=1" && printf "%s" "$1" | grep -Fq "NESTED=0"' _ "$OUT"
# S3 : le verrou est un lien symbolique : refusé
mk_case s03; mkdir -p "$CASE/real-lock"
XENV=("WIZZ_TICK=0.1" "T_REAL=$CASE/real-lock"); lib_run install "$LOCKSCRIPT_PRE"'
ln -s "$T_REAL" "$LOCK"
wz_lock_enter; echo "RC=$?"
echo "LINK-KEPT=$([ -L "$LOCK" ] && echo 1 || echo 0)"
echo "TARGET-EMPTY=$([ -z "$(ls -A "$T_REAL")" ] && echo 1 || echo 0)"'
t "verrou = lien symbolique : refusé (RC=2) avec message « lien symbolique »" bash -c 'printf "%s" "$1" | grep -Fq "RC=2" && printf "%s" "$1" | grep -Fq "lien symbolique"' _ "$OUT"
t "verrou = lien symbolique : lien conservé et cible jamais écrite" bash -c 'printf "%s" "$1" | grep -Fq "LINK-KEPT=1" && printf "%s" "$1" | grep -Fq "TARGET-EMPTY=1"' _ "$OUT"
endsection

# ===================================================================================================
section "T. perl absent (WZ_PERL vide après chargement : /usr/bin/perl ne peut pas être masqué par le PATH)" 5
# ===================================================================================================
# T1 : pré-activation sans perl : message, rien d'écrit, data/stable NON créé
mk_case t01; fx_discord_injected; mkdir -p "$CBD/plugins"
lib_run install 'wz_init_env install || exit 90
WZ_PERL=""
wz_preactivate; echo "PREACT=$WZ_PREACT"'
t "perl absent : pré-activation ignorée avec « perl introuvable: l'activation du plugin devra se faire à la main »" bash -c 'printf "%s" "$1" | grep -Fq "perl introuvable: l'"'"'activation du plugin devra se faire à la main" && printf "%s" "$1" | grep -Fq "PREACT=0"' _ "$OUT"
t "perl absent : data/stable n'est PAS créé (pas de mkdir -p) et aucun plugins.json" bash -c '[ ! -e "$1/data" ]' _ "$CBD"
# T2 : plan et actions du désinstalleur sans perl
mk_case t02; fx_discord_injected; fx_bd_data '-' 1 0; h0=$(fsha "$CBD/data/stable/plugins.json")
lib_run uninstall 'wz_init_env uninstall || exit 90
WZ_PERL=""
wz_build_plan
wz_print_plan
echo "PLAN-STATUS=$PL_STATE_STATUS"
wz_run_uninstall_actions
wz_print_uninstall_report'
t "perl absent : le plan dit « impossible de vérifier plugins.json (perl absent) » et PAS « pas de clé »" bash -c 'printf "%s" "$1" | grep -Fq "impossible de vérifier plugins.json (perl absent)" && printf "%s" "$1" | grep -Fq "PLAN-STATUS=noperl" && ! printf "%s" "$1" | grep -Fq "pas de clé"' _ "$OUT"
t "perl absent : plugins.json laissé intact et avertissement « perl absent » dans le bilan" bash -c '[ "$1" = "$2" ] && printf "%s" "$3" | grep -Fq "plugins.json non vérifié (perl absent)"' _ "$(fsha "$CBD/data/stable/plugins.json")" "$h0" "$OUT"
# T3 : mode test sans pouvoir vérifier le vrai $HOME (perl absent) : refus (fail-closed)
mk_case t03
lib_run install 'WZ_PERL=""
wz_init_env install; echo "RC=$?"'
t "mode test + perl absent : le garde-fou refuse de s'exécuter (RC=1, « Mode test refusé »)" bash -c 'printf "%s" "$1" | grep -Fq "RC=1" && printf "%s" "$1" | grep -Fq "Mode test refusé" && printf "%s" "$1" | grep -Fq "perl absent"' _ "$OUT"
endsection

# ===================================================================================================
section "U. Harnais : kill_tracked ne tue que ce qu'il a lancé (ligne de commande contrôlée)" 3
# ===================================================================================================
SAVE_PIDS=(${HARN_PIDS[@]+"${HARN_PIDS[@]}"}); HARN_PIDS=()
( exec -a unrelated-prog sleep 120 ) & UNREL=$!
i=0; while [ "$i" -lt 50 ]; do proc_is "$UNREL" unrelated-prog && break; sleep 0.1; i=$((i + 1)); done
track_pid "$UNREL"
kill_tracked; sleep 0.3
t "kill_tracked : un pid dont la ligne de commande ne correspond pas (réattribué) n'est PAS tué" bash -c 'kill -0 "$1" 2>/dev/null && ps -o stat= -p "$1" | grep -vq "^Z"' _ "$UNREL"
start_holder named; UH=$HOLDER
kill_tracked; wait "$UH" 2>/dev/null; sleep 0.2
t "kill_tracked : un processus du harnais (wizz-mac-holder) est bien tué" none_alive "$UH"
if proc_is "$UNREL" unrelated-prog; then kill "$UNREL" 2>/dev/null; fi
wait "$UNREL" 2>/dev/null; untrack_pid "$UNREL"; untrack_pid "$UH"
t "untrack_pid : les pids attendus sont retirés de HARN_PIDS (liste vide)" eq "${#HARN_PIDS[@]}" 0
HARN_PIDS=(${SAVE_PIDS[@]+"${SAVE_PIDS[@]}"})
endsection

# ===================================================================================================
section "Z. Témoins de non-contamination et nettoyage" 6
# ===================================================================================================
t "piège global jamais déclenché (curl, tar, osascript, open, bdcli-trap)" nex "$TRAPDIR/TRAP-CALLED"
t "le vrai ~/Library/Application Support/BetterDiscord n'a pas changé" eq "$(ls -laR "$REAL_HOME/Library/Application Support/BetterDiscord" 2>&1 | cksum)" "$W_BD_BEFORE"
t "le vrai /Applications/Discord.app et ~/Applications/Discord.app n'ont pas changé" eq "$(ls -d /Applications/Discord.app "$REAL_HOME/Applications/Discord.app" 2>&1 | cksum)" "$W_APPS_BEFORE"
t "aucun processus lancé par le harnais ne traîne (sleep factices, moteurs, faux bdcli)" none_alive ${HARN_PIDS[@]+"${HARN_PIDS[@]}"}
# Nettoyage final par wz_safe_rm_tree sur la SEULE racine de test (racine enregistrée, marqueur exigé) : même code que le trap.
kill_tracked
remove_root
FINAL_RC=$?
t "nettoyage final par safe_rm_tree : racine de test supprimée" bash -c '[ "$1" = 0 ] && [ ! -e "$2" ]' _ "$FINAL_RC" "$T"
t "aucun wizz-mac* ne traîne dans le vrai TMPDIR" eq "$(ls -A "$REAL_TMP" 2>/dev/null | grep '^wizz-mac' | LC_ALL=C sort | cksum)" "$W_TMP_BEFORE"
endsection

# ---------- Bilan ----------
echo
echo "=== Bilan : PASS=$PASS FAIL=$FAIL SKIP=$SKIP (assertions attendues : $DECL, méta-échecs : $META)"
if [ "$SKIP" -gt 0 ]; then
  echo "SKIPS (assertions NON exécutées, à ne pas compter comme réussies) :"
  printf '%s' "$SKIP_LIST"
fi
TOTAL=$((PASS + FAIL + SKIP))
if [ "$TOTAL" != "$DECL" ]; then echo "FAIL  nombre total d'assertions : attendu $DECL, obtenu $TOTAL"; exit 1; fi
if [ "$FAIL" -gt 0 ]; then exit 1; fi
exit 0
