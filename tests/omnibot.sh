#!/bin/bash
# =============================================================================
# omnibot.sh: test the installer's Omni-bot step (egg/install.sh, egg 1.3.3)
# -----------------------------------------------------------------------------
# Usage:
#   tests/omnibot.sh [INSTALLER]      default: egg/install.sh
#
# Why: until egg 1.3.3 step 3 ("vanguardmod") wiped vanguard/omni-bot/
# (keeping et/user and et/logs) BEFORE it knew whether the new server zip
# brings a runtime. The VanguardMod dev builds v0.25.0-dev2/-dev3 were
# published without omni-bot/, and a Reinstall left the server without
# bots ("Omni-bot: Looking for .../omnibot_et.x86_64.so, not found").
# omnibot_prepare now replaces the runtime only when the package carries a
# complete one, and otherwise keeps the installed one with a WARNING.
#
# The full installer cannot run here (it downloads ETLegacy, ~260 MB of
# retail assets and a release), so this test takes omnibot_prepare out of
# the installer text - exactly the function that ships - and runs it plus
# the installer's following "cp -a" against fixture directories, the way
# step 3 does. Structural checks make sure the installer really calls it
# there and has no other wipe of omni-bot/. The complete install runs in
# CI's smoke job (real release, real image).
#
# Cases:
#   1. complete package       -> old runtime/scripts replaced (stale files
#                                gone), et/user + et/logs kept
#   2. package without omni-bot/ (VanguardMod v0.25.0-dev3)
#                             -> installed omni-bot/ untouched, WARNING
#   3. omni-bot/ without this arch's library -> kept, partial copy not
#                                merged in
#   4. omni-bot/ without global_scripts/ -> kept
#   5. fresh server + package without omni-bot/ -> WARNING "bots will NOT
#                                load", no failure
#   6. aarch64 server, package with the x86_64 library only -> kept
#   7. the installer calls omnibot_prepare right before the copy, wipes
#      omni-bot/ nowhere else, and prints the [OK]/[WARN] summary line
# =============================================================================

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
INSTALLER="${1:-$HERE/../egg/install.sh}"
[ -f "$INSTALLER" ] || { echo "no installer at $INSTALLER" >&2; exit 2; }
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
PASS=0
FAIL=0

ok()  { echo "  [ok]   $*"; PASS=$((PASS + 1)); }
bad() { echo "  [FAIL] $*"; FAIL=$((FAIL + 1)); }
check() { local w="$1"; shift; if "$@"; then ok "$w"; else bad "$w"; fi; }
has()   { grep -qF -- "$1" "$WORK/out.txt"; }
hasnt() { ! grep -qF -- "$1" "$WORK/out.txt"; }

# The function as it ships: from its first line to the first line that is
# only "}" (the function's own closing brace, at column 0).
awk '/^omnibot_prepare\(\) \{$/ {on=1} on {print} on && /^\}$/ {exit}' "$INSTALLER" > "$WORK/fn.sh"
if ! grep -q '^omnibot_prepare() {$' "$WORK/fn.sh" || ! tail -n1 "$WORK/fn.sh" | grep -qx '}'; then
    echo "omnibot_prepare() not found in $INSTALLER" >&2
    exit 1
fi

# pkg DIR [skip...]: an unpacked server zip's vanguard/ with an Omni-bot
# tree shaped like the ETLegacy package. skip: "all" (no omni-bot/),
# "x86_64", "aarch64" (that library), "global_scripts".
pkg() {
    local d="$1/vanguard" s=" ${*:2} "
    mkdir -p "$d"
    echo "pk3 new" > "$d/vanguard_v000.099.000.pk3"
    echo "VanguardMod" > "$d/description.txt"
    case "$s" in *" all "*) return 0 ;; esac
    mkdir -p "$d/omni-bot/et/nav"
    case "$s" in *" x86_64 "*) ;; *) echo "runtime new" > "$d/omni-bot/omnibot_et.x86_64.so" ;; esac
    case "$s" in *" aarch64 "*) ;; *) echo "runtime new" > "$d/omni-bot/omnibot_et.aarch64.so" ;; esac
    echo "runtime new" > "$d/omni-bot/omnibot_et.so"
    case "$s" in *" global_scripts "*) ;; *)
        mkdir -p "$d/omni-bot/global_scripts"
        echo "core new" > "$d/omni-bot/global_scripts/main.gm" ;;
    esac
    echo "nav new" > "$d/omni-bot/et/nav/oasis.way"
}

# server DIR: a server with an older, working Omni-bot install and the
# admin's bot settings + logs.
server() {
    local d="$1/vanguard/omni-bot"
    mkdir -p "$d/et/nav" "$d/et/user" "$d/et/logs" "$d/global_scripts"
    echo "runtime old" > "$d/omnibot_et.x86_64.so"
    echo "runtime old" > "$d/omnibot_et.aarch64.so"
    echo "stale" > "$d/old_only.txt"
    echo "core old" > "$d/global_scripts/main.gm"
    echo "stale nav" > "$d/et/nav/stale.way"
    echo "admin bot settings" > "$d/et/user/omni-bot.cfg"
    echo "old log" > "$d/et/logs/bot.log"
}

# run ARCH SRV PKGROOT: step 3 as the installer does it, in SRV:
# omnibot_prepare on the unpacked package, then the copy.
run() {
    set +e
    # PKG_ROOT plays the installer's $WORK (the scratch dir the zip was
    # unpacked into); log is the installer's own one-liner.
    (cd "$2" && ETL_ARCH="$1" VG_TAG=v0.99.0 PKG_ROOT="$3" bash -c '
        set -euo pipefail
        log() { printf "[vanguard-install] %s\n" "$*"; }
        . "$0"
        mkdir -p vanguard
        omnibot_prepare "$PKG_ROOT/vg/vanguard"
        cp -a "$PKG_ROOT/vg/vanguard/." ./vanguard/
    ' "$WORK/fn.sh") > "$WORK/out.txt" 2>&1
    RC=$?
    set -e
}

# tree DIR: one line per file with its content hash, to prove "untouched".
tree() { (cd "$1" && find . -type f -exec sha256sum {} + | sort -k2); }

echo "== 1. complete package -> runtime replaced, admin files kept"
S="$WORK/s1"; P="$WORK/p1"
server "$S"; pkg "$P/vg"
run x86_64 "$S" "$P"
check "exit 0" test "$RC" -eq 0
check "log: installing" has "Omni-bot: installing the runtime from the package (omnibot_et.x86_64.so)"
check "no warning" hasnt "WARNING"
check "new runtime" grep -qx "runtime new" "$S/vanguard/omni-bot/omnibot_et.x86_64.so"
check "new global_scripts" grep -qx "core new" "$S/vanguard/omni-bot/global_scripts/main.gm"
check "stale package file removed" test ! -e "$S/vanguard/omni-bot/old_only.txt"
check "stale nav file removed" test ! -e "$S/vanguard/omni-bot/et/nav/stale.way"
check "admin bot settings kept" grep -qx "admin bot settings" "$S/vanguard/omni-bot/et/user/omni-bot.cfg"
check "bot logs kept" test -f "$S/vanguard/omni-bot/et/logs/bot.log"

echo "== 2. package without omni-bot/ (VanguardMod v0.25.0-dev3) -> kept"
S="$WORK/s2"; P="$WORK/p2"
server "$S"; pkg "$P/vg" all
tree "$S/vanguard/omni-bot" > "$WORK/before"
run x86_64 "$S" "$P"
tree "$S/vanguard/omni-bot" > "$WORK/after"
check "exit 0 (not a failed install)" test "$RC" -eq 0
check "omni-bot/ untouched" cmp -s "$WORK/before" "$WORK/after"
check "warning names the zip and what is missing" has "WARNING: the VanguardMod v0.99.0 server zip has no complete Omni-bot runtime (missing: omni-bot/omnibot_et.x86_64.so"
check "warning: keeping the installed runtime" has "WARNING: keeping the Omni-bot runtime already installed in vanguard/omni-bot/"
check "rest of the package installed" grep -qx "pk3 new" "$S/vanguard/vanguard_v000.099.000.pk3"

echo "== 3. omni-bot/ without this server's library -> kept, nothing merged"
S="$WORK/s3"; P="$WORK/p3"
server "$S"; pkg "$P/vg" x86_64
tree "$S/vanguard/omni-bot" > "$WORK/before"
run x86_64 "$S" "$P"
tree "$S/vanguard/omni-bot" > "$WORK/after"
check "exit 0" test "$RC" -eq 0
check "omni-bot/ untouched (partial copy not merged in)" cmp -s "$WORK/before" "$WORK/after"
check "warning names the library" has "missing: omni-bot/omnibot_et.x86_64.so)"

echo "== 4. omni-bot/ without global_scripts/ -> kept"
S="$WORK/s4"; P="$WORK/p4"
server "$S"; pkg "$P/vg" global_scripts
tree "$S/vanguard/omni-bot" > "$WORK/before"
run x86_64 "$S" "$P"
tree "$S/vanguard/omni-bot" > "$WORK/after"
check "omni-bot/ untouched" cmp -s "$WORK/before" "$WORK/after"
check "warning names global_scripts/" has "missing: omni-bot/global_scripts/)"

echo "== 5. fresh server, package without omni-bot/ -> warning, no failure"
S="$WORK/s5"; P="$WORK/p5"
mkdir -p "$S"; pkg "$P/vg" all
run x86_64 "$S" "$P"
check "exit 0" test "$RC" -eq 0
check "warning: bots will NOT load" has "no Omni-bot runtime is installed either - bots will NOT load"
check "no omni-bot/ created" test ! -e "$S/vanguard/omni-bot"

echo "== 6. aarch64 server, package with the x86_64 library only -> kept"
S="$WORK/s6"; P="$WORK/p6"
server "$S"; pkg "$P/vg" aarch64
tree "$S/vanguard/omni-bot" > "$WORK/before"
run aarch64 "$S" "$P"
tree "$S/vanguard/omni-bot" > "$WORK/after"
check "omni-bot/ untouched" cmp -s "$WORK/before" "$WORK/after"
check "warning names the aarch64 library" has "missing: omni-bot/omnibot_et.aarch64.so)"
S="$WORK/s6b"; P="$WORK/p6b"
server "$S"; pkg "$P/vg"
run aarch64 "$S" "$P"
check "aarch64 + complete package: replaced" grep -qx "runtime new" "$S/vanguard/omni-bot/omnibot_et.aarch64.so"

echo "== 7. the installer wires it up"
# The call sits directly before the copy of the package into ./vanguard.
check "omnibot_prepare runs right before the copy" bash -c \
    "grep -A1 -E '^omnibot_prepare \"\\\$WORK/vg/vanguard\"\$' '$INSTALLER' | tail -n1 | grep -qxF 'cp -a \"\$WORK/vg/vanguard/.\" ./vanguard/'"
# The only wipe of omni-bot/ is the one inside the function.
check "omni-bot/ is wiped nowhere else" test "$(grep -c 'find vanguard/omni-bot -mindepth 1' "$INSTALLER")" -eq 1
check "the wipe is inside omnibot_prepare" grep -q 'find vanguard/omni-bot -mindepth 1' "$WORK/fn.sh"
check "summary shows the bot library ([OK]/[WARN])" grep -qF '[WARN] vanguard/omni-bot/omnibot_et.${ETL_ARCH}.so missing - bots will not load' "$INSTALLER"
check "installer passes bash -n" bash -n "$INSTALLER"

echo
echo "omni-bot installer tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
