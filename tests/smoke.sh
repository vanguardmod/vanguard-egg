#!/bin/bash
# =============================================================================
# smoke.sh: start an installed VanguardMod server once and check it
# -----------------------------------------------------------------------------
# Usage:
#   tests/smoke.sh SERVER_DIR PORT PROFILE [EXPECT]
#
# PROFILE is passed as SERVER_PROFILE like the panel would; EXPECT is the
# behaviour to check (cup | fun | insanity | custom), default = PROFILE.
# They differ when "custom" keeps another profile's configs.
#
# Environment:
#   SMOKE_RUNNER   docker (default; runs ghcr image SMOKE_IMAGE like Wings
#                  does) or native (runs ./vanguard-start.sh on the host,
#                  for local tests without Docker)
#   SMOKE_IMAGE    image for the docker runner (default vg-gameserver:test)
#   SMOKE_ARCH     x86_64 or aarch64 (which qagame must load), default uname -m
#   RCON_PASSWORD  rcon password for the test server (never printed)
#
# What it checks, mirroring a Pterodactyl start/stop:
#   1. the panel's done string "Opening IP socket" appears
#   2. qagame.mp.<arch>.so loads and VanguardMod initialises
#   3. getstatus: gamename=vanguard (fs_game), the profile's mode
#      (cup: vg_fun 0 + netcode profile cup; fun/insanity: vg_fun 1;
#      insanity: per-map fun settings on) and, for bot profiles, bots join
#   4. rcon works and vg_status reports the expected fun state
#   5. "quit" on stdin (the egg's stop command) ends the server cleanly
#   6. the log has no crash markers
# Waiting uses "timeout + tail -F | grep" so there are no fixed sleeps.
# =============================================================================

set -euo pipefail

DIR="$(cd "$1" && pwd)"
PORT="$2"
PROFILE="$3"
EXPECT="${4:-$3}"
RUNNER="${SMOKE_RUNNER:-docker}"
IMAGE="${SMOKE_IMAGE:-vg-gameserver:test}"
ARCH="${SMOKE_ARCH:-$(uname -m)}"
case "$ARCH" in amd64) ARCH=x86_64 ;; arm64) ARCH=aarch64 ;; esac
: "${RCON_PASSWORD:?RCON_PASSWORD must be set}"
export RCON_PASSWORD

HERE="$(cd "$(dirname "$0")" && pwd)"
Q=(python3 "$HERE/etquery.py" --port "$PORT")
WORK="$(mktemp -d)"
LOG="$WORK/server.log"
FIFO="$WORK/stdin"
mkfifo "$FIFO"
PASS=0
FAIL=0

ok()   { echo "  [ok]   $*"; PASS=$((PASS + 1)); }
bad()  { echo "  [FAIL] $*"; FAIL=$((FAIL + 1)); }

# wait_log PATTERN SECONDS: true once PATTERN (ERE) appears in the log.
wait_log() {
    timeout "$2" grep -qE -m1 "$1" <(tail -n +1 -F "$LOG" 2>/dev/null)
}

# cvar NAME: the value of a server cvar via rcon (colour suffix stripped).
cvar() {
    { "${Q[@]}" rcon - "$1" || true; } | sed -nE 's/^"[^"]+" is: ?"([^"]*)".*/\1/p' | sed -E 's/\^7$//'
}

# expect_cvar NAME VALUE: assert a cvar value.
expect_cvar() {
    local v
    v="$(cvar "$1")"
    if [ "$v" = "$2" ]; then ok "$1 = $2"; else bad "$1 = '$v', expected '$2'"; fi
}

echo "== smoke: profile=$PROFILE expect=$EXPECT port=$PORT runner=$RUNNER arch=$ARCH"

# Keep the FIFO open for writing for the whole test (fd 9), so the server
# does not see EOF on stdin before we send "quit".
exec 9<>"$FIFO"

# Variables as Pterodactyl would pass them. PUBLIC_SERVER=0: CI servers
# must not announce themselves to the master servers.
ENVV=(SERVER_PORT="$PORT" SERVER_PROFILE="$PROFILE" RCON_PASSWORD="$RCON_PASSWORD"
      SERVER_NAME="^7Vanguard^1Mod ^7CI $PROFILE" PUBLIC_SERVER=0 OMNIBOT=auto
      HUNK_MEGS=256 VG_BANLIST=1 REFEREE_PASSWORD=ci-referee-pw PRIVATE_PASSWORD=ci-private-pw)

if [ "$RUNNER" = "docker" ]; then
    DARGS=()
    for e in "${ENVV[@]}"; do DARGS+=(-e "$e"); done
    # -i + stdin from the FIFO = how Wings attaches the console.
    # --network host: the test queries 127.0.0.1:PORT directly.
    # --user: Wings runs as its own uid; use the volume owner here.
    docker run --rm -i --name "vg-smoke-$PROFILE" --network host \
        --user "$(stat -c %u:%g "$DIR")" \
        -v "$DIR:/home/container" -e STARTUP="./vanguard-start.sh" "${DARGS[@]}" \
        "$IMAGE" < "$FIFO" > "$LOG" 2>&1 &
else
    ( cd "$DIR" && exec env "${ENVV[@]}" ./vanguard-start.sh ) < "$FIFO" > "$LOG" 2>&1 &
fi
SRV_PID=$!
echo "$SRV_PID" > "$WORK/server.pid"

# Make sure a failed assertion never leaves a server behind.
cleanup() {
    if kill -0 "$SRV_PID" 2>/dev/null; then
        echo quit >&9 || true
        timeout 20 tail --pid="$SRV_PID" -f /dev/null || kill "$SRV_PID" 2>/dev/null || true
    fi
    if [ "$RUNNER" = "docker" ]; then docker rm -f "vg-smoke-$PROFILE" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT

# 1. done string
if wait_log 'Opening IP socket' 120; then ok "done string 'Opening IP socket'"; else bad "no 'Opening IP socket'"; cat "$LOG"; exit 1; fi

# 2. module load + game init (InitGame is printed once the map runs)
if wait_log 'InitGame:' 120; then ok "map loaded (InitGame)"; else bad "no InitGame"; tail -50 "$LOG"; exit 1; fi
if grep -qE "Sys_LoadDll\([^)]*vanguard/qagame\.mp\.$ARCH\.so\)\.\.\. succeeded" "$LOG"; then
    ok "qagame.mp.$ARCH.so loaded"
else
    bad "qagame.mp.$ARCH.so did not load"
fi
if grep -q 'Initializing vanguard game' "$LOG"; then ok "VanguardMod initialised ($(grep -oE 'Initializing vanguard game.*v[0-9][^[:space:]]*' "$LOG" | head -1 | sed -E 's/\x1b\[[0-9;]*m//g'))"; else bad "VanguardMod init line missing"; fi
ETL_LINE="$(grep -oE 'ET Legacy v[0-9][^ ]*' "$LOG" | head -1 || true)"
echo "  [info] engine: ${ETL_LINE:-unknown}"

# 3. getstatus
STATUS="$("${Q[@]}" getstatus || true)"
get() { printf '%s\n' "$STATUS" | sed -n "s/^$1=//p" | head -1; }
if [ "$(get gamename)" = "vanguard" ]; then ok "gamename=vanguard (fs_game)"; else bad "gamename='$(get gamename)'"; fi
echo "  [info] mapname=$(get mapname) mod_version=$(get mod_version)"

# 4. profile mode via rcon (also proves rcon works)
case "$EXPECT" in
    cup)
        expect_cvar vg_fun 0
        expect_cvar vanguard_netcode_profile cup
        expect_cvar omnibot_enable 0
        if "${Q[@]}" rcon - vg_status | grep -q 'vg_fun = 0'; then ok "vg_status: no fun mode"; else bad "vg_status does not report vg_fun = 0"; fi
        ;;
    fun|insanity)
        expect_cvar vg_fun 1
        expect_cvar omnibot_enable 1
        # Values that tell the two fun profiles apart (official-fun.yaml vs
        # official-insanity.yaml in server-tools): fun drops dog tags,
        # insanity turns them off and regenerates weapon-war ammo.
        if [ "$EXPECT" = "insanity" ]; then
            expect_cvar vg_fun_dogtags 0
            expect_cvar vg_fun_weaponwar_ammo_regen 10
        else
            expect_cvar vg_fun_dogtags 1
        fi
        if "${Q[@]}" rcon - vg_status | grep -q 'vg_fun = 1'; then ok "vg_status: fun mode on"; else bad "vg_status does not report vg_fun = 1"; fi
        # Bots join a few seconds after the map starts (Omni-bot delay).
        # Every joining client (bot or human) logs "ClientBegin:".
        if wait_log 'ClientBegin: ' 90; then
            ok "Omni-bots joined ($("${Q[@]}" getstatus | sed -n 's/^omnibot_playing=//p') playing so far)"
        else
            bad "no Omni-bots joined"
        fi
        ;;
    custom)
        expect_cvar vg_fun 0
        ;;
esac
# Optional passwords from the panel reach secrets.cfg (fixed test values).
expect_cvar refereePassword ci-referee-pw
expect_cvar sv_privatePassword ci-private-pw
if [ "$(cvar sv_hostname)" = "^7Vanguard^1Mod ^7CI $PROFILE" ]; then ok "panel SERVER_NAME applied"; else bad "sv_hostname not from the panel"; fi
# Global ban list (egg-v1.3.4): with VG_BANLIST=1 the start script fetched
# the list before etlded started and started the refresh loop. The result
# depends on vanguardmod.com (a 404 until the website serves the URL), so
# only the attempt and the loop are asserted; the real image proves curl,
# https and the paths work. What the mod enforces is printed for the log.
if grep -q '^\[vanguard-start\] banlist: ' "$LOG"; then
    ok "ban list fetched before start ($(grep -m1 '^\[vanguard-start\] banlist: ' "$LOG" | cut -c18-))"
else
    bad "no ban list fetch line in the console"
fi
if grep -q 'ban list: refreshed every 300s' "$LOG"; then ok "ban list refresh loop started"; else bad "no ban list refresh loop"; fi
echo "  [info] vg_bl=$(cvar vg_bl)"

# 5. stop like the panel: "quit" on stdin
echo quit >&9
if timeout 30 tail --pid="$SRV_PID" -f /dev/null; then
    wait "$SRV_PID" && RC=0 || RC=$?
    if [ "$RC" -eq 0 ]; then ok "clean exit on 'quit'"; else bad "exit code $RC after 'quit'"; fi
else
    bad "server still running 30 s after 'quit'"
fi

# 6. crash markers
if grep -qiE 'Segmentation fault|Sys_Error|signal 11|Received signal|core dumped' "$LOG"; then
    bad "crash marker in the log"; grep -iE 'Segmentation fault|Sys_Error|signal|core dumped' "$LOG" | head
else
    ok "no crash markers in the log"
fi

cp "$LOG" "${SMOKE_LOG_OUT:-/dev/null}" 2>/dev/null || true
echo "== smoke $PROFILE ($EXPECT): $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
