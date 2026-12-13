#!/bin/bash
# =============================================================================
# stats.sh: test the match-stats part of egg/vanguard-start.sh (egg-v1.2.0)
# -----------------------------------------------------------------------------
# Usage:
#   tests/stats.sh [START_SCRIPT]      default: egg/vanguard-start.sh
#
# Environment:
#   REAL_SHIPPER   path of a real vanguard-stats-shipper binary (CI copies it
#                  out of the freshly built image). Enables the lifecycle
#                  cases 5 and 6 with the real program; without it they are
#                  skipped with a notice.
#
# Why a separate test: the stats wiring only needs bash and stubs, so it
# runs in seconds. A stub "etlded" stands in for the engine; vanguard-start.sh
# execs it, so the stub's PID is the script's PID - exactly what the shipper
# receives as -parent-pid.
#
# Cases:
#   1. no STATS_KEY            -> no shipper, no g_log override
#   2. malformed STATS_KEY     -> warning, no shipper, server still starts
#   3. image without shipper   -> warning, no shipper, server still starts
#   4. STATS_KEY + shipper     -> shipper started in the background with the
#                                 games.log path, state dir, STATS_URL and
#                                 -parent-pid = etlded's PID; the key is in
#                                 its environment but NOT on any command
#                                 line, and NOT in etlded's environment;
#                                 +set g_log games.log comes before
#                                 +exec server.cfg; etlded is still exec'd
#   5. real shipper, "quit"    -> etlded exits on the panel's stop command,
#                                 the shipper notices and exits by itself
#   6. real shipper, SIGTERM   -> a stop signal to the process group (what
#                                 tini -g does) ends both
# =============================================================================

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
START="$(cd "$(dirname "${1:-$HERE/../egg/vanguard-start.sh}")" && pwd)/$(basename "${1:-vanguard-start.sh}")"
WORK="$(mktemp -d)"
PASS=0
FAIL=0
PIDS=()

cleanup() {
    local p
    for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done
    rm -rf "${WORK:?}"
}
trap cleanup EXIT

ok()  { echo "  [ok]   $*"; PASS=$((PASS + 1)); }
bad() { echo "  [FAIL] $*"; FAIL=$((FAIL + 1)); }
check() {
    local what="$1"; shift
    if "$@"; then ok "$what"; else bad "$what"; fi
}

KEY="vgm_$(head -c 30 /dev/urandom | od -An -tx1 | tr -d ' \n' | head -c 40)"

# --- Fixture: a minimal "installed" server -------------------------------------
SRV="$WORK/srv"
mkdir -p "$SRV/vanguard" "$SRV/etmain"
cp "$START" "$SRV/vanguard-start.sh"
chmod +x "$SRV/vanguard-start.sh"
echo "exec secrets.cfg" > "$SRV/vanguard/server.cfg"
echo "stub" > "$SRV/vanguard/vanguard_v0.0.0.pk3"
echo fun > "$SRV/vanguard/.egg-profile"

# Stub etlded: records its PID, args and environment, then either exits
# (STUB_MODE=exit) or waits for "quit" on stdin like the real server.
cat > "$SRV/etlded" <<'EOF'
#!/bin/bash
echo "$$" > etlded.pid
echo "STUB-ETLDED $*" > etlded.args
env > etlded.env
if [ "${STUB_MODE:-exit}" = wait ]; then
    while read -r line; do [ "$line" = quit ] && exit 0; done
fi
exit 0
EOF
chmod +x "$SRV/etlded"

# Fake shipper: records argv, the key it sees and whether its parent PID
# argument matches etlded's PID, then exits.
FAKE="$WORK/fake-shipper"
cat > "$FAKE" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > fake.args
printf '%s' "${STATS_KEY:-}" > fake.key
printf '%s' "${STATS_URL:-}" > fake.url
EOF
chmod +x "$FAKE"

# run_start [ENV...]: one start with the stub engine, output in out.txt.
# VG_BANLIST=0 here and in real_start: the ban-list download has its own
# test (tests/banlist.sh), must not contact vanguardmod.com from here, and
# its refresh loop would be a second child of etlded next to the shipper.
run_start() {
    rm -f "$SRV"/etlded.* "$SRV"/fake.* "$SRV/stats-shipper.log"
    (cd "$SRV" && env -i PATH="$PATH" HOME="$WORK" RCON_PASSWORD=ci-test-password-1 \
        AUTO_UPDATE=0 VG_BANLIST=0 SERVER_PORT=27960 "$@" ./vanguard-start.sh > "$WORK/out.txt" 2>&1) || true
}
# wait_for FILE: the background shipper may need a moment to write.
wait_for() { local _; for _ in $(seq 50); do [ -s "$1" ] && return 0; sleep 0.1; done; return 1; }

echo "1. no STATS_KEY"
run_start STATS_BIN="$FAKE"
check "server started" grep -q STUB-ETLDED "$SRV/etlded.args"
check "no shipper started" test ! -e "$SRV/fake.args"
check "no g_log override" bash -c "! grep -q 'g_log' '$SRV/etlded.args'"

echo "2. malformed STATS_KEY"
run_start STATS_BIN="$FAKE" STATS_KEY="not-a-key"
check "server started" grep -q STUB-ETLDED "$SRV/etlded.args"
check "warning printed" grep -q "WARNING: stats: STATS_KEY does not look like" "$WORK/out.txt"
check "no shipper started" test ! -e "$SRV/fake.args"

echo "3. image without the shipper binary"
run_start STATS_BIN="$WORK/missing" STATS_KEY="$KEY"
check "server started" grep -q STUB-ETLDED "$SRV/etlded.args"
check "warning printed" grep -q "predates egg-v1.2.0" "$WORK/out.txt"

echo "4. STATS_KEY + shipper"
run_start STATS_BIN="$FAKE" STATS_KEY="$KEY" STATS_URL="https://staging.example.org"
wait_for "$SRV/fake.args" || true
check "server started" grep -q STUB-ETLDED "$SRV/etlded.args"
check "console names the target" grep -q "stats: sending finished matches to https://staging.example.org" "$WORK/out.txt"
check "shipper got the games.log path" grep -qx "$SRV/vanguard/games.log" "$SRV/fake.args"
check "shipper got the state dir" grep -qx "$SRV/.stats-shipper" "$SRV/fake.args"
check "shipper got -parent-pid = etlded's PID" grep -qx "$(cat "$SRV/etlded.pid" 2>/dev/null || echo none)" "$SRV/fake.args"
check "shipper got the key via the environment" grep -qx "$KEY" "$SRV/fake.key"
check "shipper got STATS_URL" grep -qx "https://staging.example.org" "$SRV/fake.url"
check "key not on the shipper command line" bash -c "! grep -qF '$KEY' '$SRV/fake.args'"
check "key not on etlded's command line" bash -c "! grep -qF '$KEY' '$SRV/etlded.args'"
check "key not in etlded's environment" bash -c "! grep -qF '$KEY' '$SRV/etlded.env'"
check "key not in the console" bash -c "! grep -qF '$KEY' '$WORK/out.txt'"
check "g_log set before +exec server.cfg" grep -q "+set g_log games.log.*+exec server.cfg" "$SRV/etlded.args"

if [ -z "${REAL_SHIPPER:-}" ]; then
    echo "5./6. skipped: set REAL_SHIPPER to a vanguard-stats-shipper binary"
else
    # Real binary against a dead local URL: it starts, finds no games.log
    # yet (fine), and must follow etlded's lifecycle.
    real_start() {
        rm -f "$SRV"/etlded.* "$SRV/stats-shipper.log"
        mkfifo "$WORK/stdin.$1"
        (cd "$SRV" && exec env -i PATH="$PATH" HOME="$WORK" RCON_PASSWORD=ci-test-password-1 AUTO_UPDATE=0 \
            VG_BANLIST=0 SERVER_PORT=27960 STUB_MODE=wait STATS_BIN="$REAL_SHIPPER" STATS_KEY="$KEY" \
            STATS_URL="http://127.0.0.1:9" setsid ./vanguard-start.sh < "$WORK/stdin.$1" > "$WORK/out.txt" 2>&1) &
        START_PID=$!
        PIDS+=("$START_PID")
        exec 7>"$WORK/stdin.$1"   # keep the stdin pipe open, like Wings
        wait_for "$SRV/etlded.pid" || true
        # the shipper is etlded's child (it was started before the exec)
        SHIP_PID=""
        local _
        for _ in $(seq 50); do
            SHIP_PID="$(ps -o pid= --ppid "$(cat "$SRV/etlded.pid")" 2>/dev/null | tr -d ' ' | head -1)"
            [ -n "$SHIP_PID" ] && break
            sleep 0.1
        done
        PIDS+=("$SHIP_PID")
    }
    gone_within() { local _; for _ in $(seq $(($2 * 10))); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }

    echo "5. real shipper, panel stop (\"quit\" on stdin)"
    real_start quit
    check "shipper runs next to etlded" test -n "$SHIP_PID"
    check "shipper is not etlded (etlded stayed the exec'd process)" test "$SHIP_PID" != "$(cat "$SRV/etlded.pid")"
    echo quit >&7
    exec 7>&-
    check "etlded exited on quit" gone_within "$(cat "$SRV/etlded.pid")" 10
    check "shipper exited by itself" gone_within "${SHIP_PID:-0}" 10
    check "shipper logged why it stopped" grep -q "is gone - stopping" "$SRV/stats-shipper.log"

    echo "6. real shipper, stop signal to the process group"
    real_start term
    check "shipper runs next to etlded" test -n "$SHIP_PID"
    kill -TERM -- "-$(cat "$SRV/etlded.pid")" 2>/dev/null || true
    exec 7>&-
    check "etlded exited on SIGTERM" gone_within "$(cat "$SRV/etlded.pid")" 10
    check "shipper exited on SIGTERM" gone_within "${SHIP_PID:-0}" 10
fi

echo
echo "stats.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
