#!/bin/bash
# =============================================================================
# fastdl.sh: test the FastDL part of egg/vanguard-start.sh (egg-v1.1.0)
# -----------------------------------------------------------------------------
# Usage:
#   tests/fastdl.sh [START_SCRIPT]      default: egg/vanguard-start.sh
#
# Why a separate test and not part of smoke.sh: the FastDL logic only needs
# bash, curl, sha256sum and python3, not a real ETLegacy install, so it runs
# in seconds on every push and covers failure cases (bad checksums, hostile
# manifests, a dead web space) that a real server boot cannot provoke
# cheaply. A stub "etlded" stands in for the engine: vanguard-start.sh
# execs it at the end, so "the stub ran" proves that the start was NOT
# blocked, and the stub prints the generated secrets.cfg for the cvar checks.
#
# The web space is python3's http.server on 127.0.0.1 (random free port).
#
# Cases:
#   1. no FASTDL_URL           -> no www cvars, nothing fetched
#   2. manifest sync OK        -> missing maps downloaded, cvars written,
#                                 trailing slash stripped from the base URL
#   3. up to date / changed    -> unchanged map not re-downloaded, a changed
#                                 map replaced
#   4. bad checksum            -> map not installed, warning, start goes on
#   5. hostile names           -> traversal, subdirectory, absolute path,
#                                 non-.pk3, stock pak and mod pk3 refused
#   6. size limit              -> map above FASTDL_MAX_MB refused
#   7. web space unreachable   -> warning, start goes on, cvars still set
#   8. invalid FASTDL_URL      -> warning, FastDL disabled, start goes on
#   9. manifest missing (404)  -> warning, start goes on
#  10. no curl in PATH         -> warning, start goes on (old image)
#  11. tools/fastdl-manifest.sh -> the manifest it writes is accepted by the
#                                 start script (both sides of the format),
#                                 and it leaves out names the start script
#                                 would refuse
# =============================================================================

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
START="$(cd "$(dirname "${1:-$HERE/../egg/vanguard-start.sh}")" && pwd)/$(basename "${1:-vanguard-start.sh}")"
WORK="$(mktemp -d)"
PASS=0
FAIL=0
HTTP_PID=""

cleanup() {
    [ -n "$HTTP_PID" ] && kill "$HTTP_PID" 2>/dev/null || true
    rm -rf "${WORK:?}"
}
trap cleanup EXIT

ok()  { echo "  [ok]   $*"; PASS=$((PASS + 1)); }
bad() { echo "  [FAIL] $*"; FAIL=$((FAIL + 1)); }

# check DESCRIPTION COMMAND...: record one assertion.
check() {
    local what="$1"; shift
    if "$@"; then ok "$what"; else bad "$what"; fi
}
has()    { grep -qF -- "$1" "$WORK/out.txt"; }
hasnt()  { ! grep -qF -- "$1" "$WORK/out.txt"; }

# --- Fixture: a minimal "installed" server -------------------------------------
# Exactly what vanguard-start.sh checks before it starts: etlded, server.cfg,
# a mod pk3 and the installed-profile marker.
SRV="$WORK/srv"
mkdir -p "$SRV/vanguard" "$SRV/etmain"
cp "$START" "$SRV/vanguard-start.sh"
cat > "$SRV/etlded" <<'EOF'
#!/bin/sh
echo "STUB-ETLDED $*"
cat vanguard/secrets.cfg
EOF
chmod +x "$SRV/etlded" "$SRV/vanguard-start.sh"
echo "exec secrets.cfg" > "$SRV/vanguard/server.cfg"
echo "stub" > "$SRV/vanguard/vanguard_v0.0.0.pk3"
echo fun > "$SRV/vanguard/.egg-profile"

# --- Fixture: the web space ------------------------------------------------------
WWW="$WORK/www"
mkdir -p "$WWW/etmain" "$WWW/vanguard"
# Two small "maps" (content does not matter, only bytes and checksums).
head -c 20000 /dev/urandom > "$WWW/etmain/map_one.pk3"
head -c 30000 /dev/urandom > "$WWW/etmain/map-two.pk3"
sha() { sha256sum "$1" | cut -d' ' -f1; }

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$WWW" >/dev/null 2>&1 &
HTTP_PID=$!
# Wait until the server answers (no fixed sleep).
for _ in $(seq 1 50); do
    curl -fs "http://127.0.0.1:$PORT/" >/dev/null 2>&1 && break
    sleep 0.1
done
URL="http://127.0.0.1:$PORT"

# start [VAR=VALUE...]: run the start script like the panel would, with a
# clean environment; output in $WORK/out.txt, exit code in $RC.
start() {
    set +e
    # AUTO_UPDATE=0: these tests are about FastDL; tests/autoupdate.sh
    # covers the update, and this must never contact GitHub. VG_BANLIST=0
    # likewise: tests/banlist.sh covers the ban-list download, and this must
    # never contact vanguardmod.com.
    (cd "$SRV" && env -i PATH="${TEST_PATH:-$PATH}" HOME="$WORK" RCON_PASSWORD=ci-test-password AUTO_UPDATE=0 \
        VG_BANLIST=0 SERVER_PROFILE=fun "$@" bash ./vanguard-start.sh) > "$WORK/out.txt" 2>&1
    RC=$?
    set -e
}
started() { [ "$RC" -eq 0 ] && has "STUB-ETLDED"; }

echo "== 1. FASTDL_URL empty"
start
check "server started" started
check "no sv_wwwDownload without FASTDL_URL" hasnt "sv_wwwDownload"
check "no FastDL messages" hasnt "FastDL"

echo "== 2. manifest sync OK"
{
    echo "# custom maps"
    echo "$(sha "$WWW/etmain/map_one.pk3")  map_one.pk3"
    echo ""
    # binary-mode marker as "sha256sum -b" writes it, and a CRLF line end
    printf '%s *map-two.pk3\r\n' "$(sha "$WWW/etmain/map-two.pk3")"
} > "$WWW/etmain/maps.txt"
start FASTDL_URL="$URL/"
check "server started" started
check "map_one.pk3 installed" cmp -s "$WWW/etmain/map_one.pk3" "$SRV/etmain/map_one.pk3"
check "map-two.pk3 installed (binary marker + CRLF)" cmp -s "$WWW/etmain/map-two.pk3" "$SRV/etmain/map-two.pk3"
check "sv_wwwDownload 1" has 'set sv_wwwDownload "1"'
check "sv_allowDownload 1" has 'set sv_allowDownload "1"'
check "sv_wwwDlDisconnected 1 (disconnect while downloading)" has 'set sv_wwwDlDisconnected "1"'
check "base URL without trailing slash" has "set sv_wwwBaseURL \"$URL\""
check "summary line" has "2 installed or updated, 0 skipped"
check "temp dir removed" test ! -e "$SRV/etmain/.fastdl-tmp"

echo "== 3. up to date / changed map"
head -c 25000 /dev/urandom > "$WWW/etmain/map_one.pk3"
{
    echo "$(sha "$WWW/etmain/map_one.pk3")  map_one.pk3"
    echo "$(sha "$WWW/etmain/map-two.pk3")  map-two.pk3"
} > "$WWW/etmain/maps.txt"
start FASTDL_URL="$URL"
check "server started" started
check "changed map_one.pk3 replaced" cmp -s "$WWW/etmain/map_one.pk3" "$SRV/etmain/map_one.pk3"
check "unchanged map-two.pk3 not downloaded again" hasnt "installed etmain/map-two.pk3"
check "summary: 1 updated" has "1 installed or updated, 0 skipped"

echo "== 4. bad checksum"
head -c 1000 /dev/urandom > "$WWW/etmain/evil_map.pk3"
echo "$(printf '0%.0s' $(seq 1 64))  evil_map.pk3" > "$WWW/etmain/maps.txt"
start FASTDL_URL="$URL"
check "server started" started
check "checksum mismatch reported" has "evil_map.pk3: checksum mismatch"
check "evil_map.pk3 not installed" test ! -e "$SRV/etmain/evil_map.pk3"
check "no partial file left" test ! -e "$SRV/etmain/.fastdl-tmp"

echo "== 5. hostile names"
H="$(sha "$WWW/etmain/map_one.pk3")"
# A file the traversal entry would hit if it were followed.
echo "keep" > "$WORK/escape.pk3"
{
    echo "$H  ../escape.pk3"
    echo "$H  ../../escape.pk3"
    echo "$H  sub/map.pk3"
    echo "$H  /etc/passwd.pk3"
    echo "$H  .hidden.pk3"
    echo "$H  readme.txt"
    echo "$H  MAP.PK3"
    echo "$H  pak0.pk3"
    echo "$H  mp_bin.pk3"
    echo "$H  vanguard_v9.9.9.pk3"
    echo "$H  zzz_vanguard_modules_v9.9.9.pk3"
    echo "$H  bad name.pk3"
    echo "not a manifest line"
} > "$WWW/etmain/maps.txt"
start FASTDL_URL="$URL"
check "server started" started
check "traversal refused" has "refusing file name '../escape.pk3'"
check "subdirectory refused" has "refusing file name 'sub/map.pk3'"
check "absolute path refused" has "refusing file name '/etc/passwd.pk3'"
check "hidden file refused" has "refusing file name '.hidden.pk3'"
check "non-pk3 refused" has "refusing file name 'readme.txt'"
check "upper-case .PK3 refused" has "refusing file name 'MAP.PK3'"
check "space in name refused" has "refusing file name 'bad name.pk3'"
check "stock pak refused" has "'pak0.pk3' is a stock or mod pk3"
check "mp_bin refused" has "'mp_bin.pk3' is a stock or mod pk3"
check "mod pk3 refused" has "'vanguard_v9.9.9.pk3' is a stock or mod pk3"
check "mod modules pk3 refused" has "'zzz_vanguard_modules_v9.9.9.pk3' is a stock or mod pk3"
check "malformed line reported" has "is not '<sha256>  <name>.pk3'"
check "file outside etmain untouched" grep -qx keep "$WORK/escape.pk3"
check "nothing written outside etmain" test ! -e "$SRV/escape.pk3"
check "mod pk3 untouched" grep -qx stub "$SRV/vanguard/vanguard_v0.0.0.pk3"
check "all 13 entries skipped" has "13 listed, 0 installed or updated, 13 skipped"

echo "== 6. size limit"
head -c $((2 * 1024 * 1024)) /dev/urandom > "$WWW/etmain/big_map.pk3"
echo "$(sha "$WWW/etmain/big_map.pk3")  big_map.pk3" > "$WWW/etmain/maps.txt"
start FASTDL_URL="$URL" FASTDL_MAX_MB=1
check "server started" started
check "oversized map refused" has "download of big_map.pk3 failed"
check "big_map.pk3 not installed" test ! -e "$SRV/etmain/big_map.pk3"

echo "== 7. web space unreachable"
DEAD="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
start FASTDL_URL="http://127.0.0.1:$DEAD"
check "server started" started
check "warning about the manifest" has "could not fetch http://127.0.0.1:$DEAD/etmain/maps.txt"
check "cvars still set (clients may reach it later)" has "set sv_wwwBaseURL \"http://127.0.0.1:$DEAD\""

echo "== 8. invalid FASTDL_URL"
for bad_url in 'ftp://example.com' 'https://example.com/a"b' 'https://example.com/;quit' 'example.com' 'https://exa mple.com'; do
    start FASTDL_URL="$bad_url"
    check "'$bad_url': server started" started
    check "'$bad_url': FastDL disabled with a warning" has "is not a plain http(s):// URL - FastDL disabled"
    check "'$bad_url': no www cvars" hasnt "sv_wwwDownload"
done

echo "== 9. manifest missing"
rm -f "$WWW/etmain/maps.txt"
start FASTDL_URL="$URL"
check "server started" started
check "warning about the missing manifest" has "could not fetch $URL/etmain/maps.txt"

echo "== 10. no curl in the image"
# A PATH with everything the start script needs except curl.
mkdir -p "$WORK/bin"
for t in bash env cat cp cut date grep head mkdir mv rm sed sha256sum tr wc; do
    ln -sf "$(command -v "$t")" "$WORK/bin/$t"
done
TEST_PATH="$WORK/bin" start FASTDL_URL="$URL"
check "server started" started
check "warning about curl" has "curl is missing"

echo "== 11. manifest written by tools/fastdl-manifest.sh"
cp "$WWW/etmain/map_one.pk3" "$WWW/etmain/pak0.pk3"
cp "$WWW/etmain/map_one.pk3" "$WWW/etmain/Bad Name.pk3"
rm -f "$SRV/etmain/"*.pk3
sh "$HERE/../tools/fastdl-manifest.sh" "$WWW/etmain" > "$WORK/gen.txt" 2>&1
check "generator lists the 4 valid maps" grep -q "(4 maps)" "$WORK/gen.txt"
check "generator skips the stock pak" grep -q "skipping 'pak0.pk3'" "$WORK/gen.txt"
check "generator skips the bad name" grep -q "skipping 'Bad Name.pk3'" "$WORK/gen.txt"
start FASTDL_URL="$URL"
check "server started" started
for m in map_one.pk3 map-two.pk3 evil_map.pk3 big_map.pk3; do
    check "$m synced from the generated manifest" cmp -s "$WWW/etmain/$m" "$SRV/etmain/$m"
done
check "summary: 4 listed, 4 installed" has "4 listed, 4 installed or updated, 0 skipped"

echo
echo "fastdl tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
