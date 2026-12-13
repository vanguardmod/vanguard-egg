#!/bin/bash
# =============================================================================
# banlist.sh: test the global ban list fetch of egg/vanguard-start.sh
# -----------------------------------------------------------------------------
# Usage:
#   tests/banlist.sh [START_SCRIPT]      default: egg/vanguard-start.sh
#
# Why: the mod enforces the VanguardMod global ban list, but only from the
# signed file vanguard/vanguardmod/banlist.txt; the start script is what
# puts that file on an egg server (once before etlded starts, then every
# VG_BANLIST_INTERVAL seconds in a background loop). A broken fetcher means
# banned players can join, so every rule is pinned here.
#
# How: a stub "curl" on PATH answers from files in $STUB (status code,
# body, response headers, or a curl exit code) and logs every request
# (URL, request headers, arguments). A stub "etlded" stands in for the
# engine; vanguard-start.sh execs it, so its PID is the PID the refresh loop
# watches. The last cases use the REAL curl against a local HTTPS server
# (python3 + a throw-away self-signed certificate passed via CURL_CA_BUNDLE)
# so the actual curl flags (https only, -D/-w parsing, If-Modified-Since)
# are exercised too; they are skipped with a notice without openssl.
#
# Cases:
#   1.  VG_BANLIST=0                 -> no request, no loop, no file
#   2.  good list, first start       -> installed byte for byte before etlded
#                                       starts, ETag/Last-Modified stored,
#                                       no temp files, loop announced
#   3.  same list again (200)        -> file NOT rewritten (inode + mtime),
#                                       If-None-Match / If-Modified-Since sent
#   4.  304 Not Modified             -> file kept
#   5.  HTTP 404 / 503               -> file kept, one warning line
#   6.  HTML error page with 200     -> file kept
#   7.  CRLF list, truncated list,
#       bad first line, oversize     -> file kept
#   8.  timeout / unreachable        -> file kept
#   9.  older serial                 -> file kept (rollback)
#   10. newer serial                 -> file replaced atomically (new inode)
#   11. no file + fetch fails        -> warning "no list on disk yet"
#   12. VG_BANLIST_URL custom/invalid-> custom used / default used + warning
#   13. interval clamp               -> below 60 s raised, junk -> 300
#   14. no curl in the image         -> warning, server still starts
#   15. refresh loop                 -> fetches while etlded runs, logs to
#                                       banlist-fetch.log only on a change,
#                                       stdin is /dev/null, ends after "quit"
#   16. refresh loop, stop signal    -> ends with the process group
#   17. shared block unchanged       -> SHA-256 of the block shared with
#                                       vanguard-tools banlist/fetch-banlist.sh
#   18. real curl over HTTPS         -> install, then 304 via If-Modified-Since,
#                                       404 keeps the file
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

# The SHA-256 of the block between the "banlist-fetch shared block"
# markers. The same block lives in vanguardmod/vanguard-tools
# banlist/fetch-banlist.sh (and the dev egg); when it is changed on
# purpose, change every copy and update this value in every repo.
SHARED_BLOCK_SHA256="7eba1a3328e88a87e466765b9736f1232780b2e719f5c29e6960775fee3411bd"

# --- Fixture: a minimal "installed" server -------------------------------------
SRV="$WORK/srv"
mkdir -p "$SRV/vanguard" "$SRV/etmain"
cp "$START" "$SRV/vanguard-start.sh"
chmod +x "$SRV/vanguard-start.sh"
echo "exec secrets.cfg" > "$SRV/vanguard/server.cfg"
echo "stub" > "$SRV/vanguard/vanguard_v0.0.0.pk3"
echo fun > "$SRV/vanguard/.egg-profile"
LIST="$SRV/vanguard/vanguardmod/banlist.txt"

# Stub etlded: records its PID and whether the list was already on disk
# when it started; then exits (STUB_MODE=exit) or waits for "quit" on
# stdin like the real server (STUB_MODE=wait).
cat > "$SRV/etlded" <<'EOF'
#!/bin/bash
echo "$$" > etlded.pid
if [ -s vanguard/vanguardmod/banlist.txt ]; then echo yes > etlded.saw-list; else echo no > etlded.saw-list; fi
if [ "${STUB_MODE:-exit}" = wait ]; then
    while read -r line; do [ "$line" = quit ] && exit 0; done
fi
exit 0
EOF
chmod +x "$SRV/etlded"

# Stub curl. Answers from $STUB: "exit" (a curl exit code; prints 000 like
# curl -w does on a transfer error), "status", "headers" (one per line,
# sent with CRLF like a real server) and "body". Logs every call to
# $STUB/calls: the URL, every -H request header and the full argv.
STUB="$WORK/stub"
mkdir -p "$STUB" "$WORK/bin"
cat > "$WORK/bin/curl" <<'EOF'
#!/bin/bash
STUB="@@STUB@@"   # the start script runs under env -i: the path is baked in
out="" hdr="" url="" all="$*"
reqh=()
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -D) hdr="$2"; shift 2 ;;
        -H) reqh+=("$2"); shift 2 ;;
        -w|-A|-z|--proto|--proto-redir|--max-redirs|--connect-timeout|--max-time|--max-filesize) shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
{
    echo "URL $url"
    for h in "${reqh[@]}"; do echo "H $h"; done
    echo "ARGS $all"
    echo "--"
} >> "$STUB/calls"
rc="$(cat "$STUB/exit" 2>/dev/null || echo 0)"
if [ "$rc" != 0 ]; then printf '000'; exit "$rc"; fi
status="$(cat "$STUB/status")"
{
    printf 'HTTP/1.1 %s Stub\r\n' "$status"
    if [ -f "$STUB/headers" ]; then sed 's/$/\r/' "$STUB/headers"; fi
    printf '\r\n'
} > "$hdr"
if [ "$status" != 304 ] && [ -f "$STUB/body" ]; then cp "$STUB/body" "$out"; fi
printf '%s' "$status"
EOF
sed -i "s|@@STUB@@|$STUB|" "$WORK/bin/curl"
chmod +x "$WORK/bin/curl"

# mklist SERIAL: a list with the contract's shape (the shell only checks
# the shape; the signature is the mod's job, so a dummy one is fine).
SIG="$(printf 'A%.0s' $(seq 86))=="
mklist() {
    printf 'VGBANLIST 1\nserial %s\nissued 1796428800\nexpires 1797033600\nkeyid 0123456789abcdef\nkeypub AAAA\nkeynotafter 1827964800\nkeycert AAAA\ncount 0\nsig %s\n' "$1" "$SIG"
}
# serve STATUS [SERIAL]: what the stub answers next.
serve() {
    rm -f "$STUB/exit" "$STUB/body"
    echo "$1" > "$STUB/status"
    if [ -n "${2:-}" ]; then mklist "$2" > "$STUB/body"; fi
    printf 'ETag: "e-%s"\nLast-Modified: Sun, 13 Dec 2026 10:00:00 GMT\n' "${2:-none}" > "$STUB/headers"
}

# start [ENV...]: one start with the stub engine and the stub curl first on
# PATH; console output in out.txt.
start() {
    rm -f "$SRV"/etlded.* "$STUB/calls" "$SRV/banlist-fetch.log"
    (cd "$SRV" && env -i PATH="${TEST_PATH:-$WORK/bin:$PATH}" HOME="$WORK" RCON_PASSWORD=ci-test-password \
        AUTO_UPDATE=0 SERVER_PORT=27960 "$@" ./vanguard-start.sh > "$WORK/out.txt" 2>&1) || true
}
started() { [ -f "$SRV/etlded.pid" ]; }
has() { grep -qF -- "$1" "$WORK/out.txt"; }
hasnt() { ! grep -qF -- "$1" "$WORK/out.txt"; }
called() { grep -qF -- "$1" "$STUB/calls" 2>/dev/null; }
fileid() { stat -c '%i %y' "$LIST"; }
no_temp() { ! compgen -G "$SRV/vanguard/vanguardmod/.banlist-fetch.*" >/dev/null; }
wait_for() { local _; for _ in $(seq 100); do eval "$1" && return 0; sleep 0.1; done; return 1; }
gone_within() { local _; for _ in $(seq $(($2 * 10))); do kill -0 "$1" 2>/dev/null || return 0; sleep 0.1; done; return 1; }

echo "1. VG_BANLIST=0"
serve 200 1001
start VG_BANLIST=0
check "server started" started
check "no request" test ! -e "$STUB/calls"
check "no file" test ! -e "$LIST"
check "no loop" hasnt "ban list: refreshed every"
check "vg_banlist 0 in secrets.cfg" grep -qx 'set vg_banlist "0"' "$SRV/vanguard/secrets.cfg"

echo "2. good list, first start"
serve 200 1001
start VG_BANLIST=1
check "server started" started
check "installed byte for byte" cmp -s "$STUB/body" "$LIST"
check "installed BEFORE etlded started" grep -qx yes "$SRV/etlded.saw-list"
check "console: updated" has "banlist: updated to serial 1001"
check "default URL" called "URL https://vanguardmod.com/api/v1/banlist"
check "https only, timeouts, size cap" called "--proto =https --proto-redir =https --max-redirs 3 --connect-timeout 10 --max-time 20 --max-filesize 4194304"
check "no validators on the first fetch" bash -c "! grep -q '^H ' '$STUB/calls'"
check "ETag stored" grep -qx '"e-1001"' "$SRV/vanguard/vanguardmod/banlist.etag"
check "Last-Modified stored" grep -qx 'Sun, 13 Dec 2026 10:00:00 GMT' "$SRV/vanguard/vanguardmod/banlist.last-modified"
check "no temp files left" no_temp
check "loop announced" has "ban list: refreshed every 300s from https://vanguardmod.com/api/v1/banlist (log: banlist-fetch.log)"
check "fetch line before 'starting etlded'" bash -c "grep -n 'banlist: updated' '$WORK/out.txt' | cut -d: -f1 | { read -r a; b=\$(grep -n 'starting etlded' '$WORK/out.txt' | cut -d: -f1); [ \"\$a\" -lt \"\$b\" ]; }"
check "vg_banlist 1 in secrets.cfg" grep -qx 'set vg_banlist "1"' "$SRV/vanguard/secrets.cfg"

echo "3. same list again (200)"
before="$(fileid)"
sleep 0.05
serve 200 1001
start VG_BANLIST=1
check "If-None-Match sent" called 'H If-None-Match: "e-1001"'
check "If-Modified-Since sent" called "H If-Modified-Since: Sun, 13 Dec 2026 10:00:00 GMT"
check "console: unchanged" has "banlist: unchanged (serial 1001)"
check "file not rewritten (same inode + mtime)" test "$before" = "$(fileid)"
check "no temp files left" no_temp

echo "4. 304 Not Modified"
before="$(fileid)"
serve 304
start VG_BANLIST=1
check "server started" started
check "console: not modified" has "banlist: not modified"
check "file kept" test "$before" = "$(fileid)"
check "ETag kept" grep -qx '"e-1001"' "$SRV/vanguard/vanguardmod/banlist.etag"

for code in 404 503; do
    echo "5. HTTP $code"
    serve "$code"
    echo "<html>error</html>" > "$STUB/body"
    start VG_BANLIST=1
    check "server started" started
    check "one warning line" test "$(grep -c "banlist: fetch failed (HTTP $code) - current file kept" "$WORK/out.txt")" = 1
    check "file kept" test "$before" = "$(fileid)"
    check "no 'no list' warning (a list is on disk)" hasnt "no list on disk yet"
    check "no temp files left" no_temp
done

echo "6. HTML error page with 200"
serve 200
printf '<html><body>Login to the hotel Wi-Fi</body></html>\n' > "$STUB/body"
start VG_BANLIST=1
check "server started" started
check "refused" has "banlist: the answer is not a complete VGBANLIST 1 file - current file kept"
check "file kept" test "$before" = "$(fileid)"
check "no temp files left" no_temp

echo "7. malformed lists"
serve 200
mklist 1002 | sed 's/$/\r/' > "$STUB/body"
start VG_BANLIST=1
check "CRLF list refused" has "not a complete VGBANLIST 1 file"
check "file kept (CRLF)" test "$before" = "$(fileid)"
# Cut from a file, not from a pipe: "mklist | head" can kill mklist with
# SIGPIPE, which pipefail + set -e turn into a test abort.
mklist 1002 > "$WORK/full.txt"
head -n 5 "$WORK/full.txt" > "$STUB/body"
start VG_BANLIST=1
check "truncated list refused" has "not a complete VGBANLIST 1 file"
head -c -1 "$WORK/full.txt" > "$STUB/body"
start VG_BANLIST=1
check "list without the final LF refused" has "not a complete VGBANLIST 1 file"
mklist 1002 | sed '1s/.*/VGBANLIST 2/' > "$STUB/body"
start VG_BANLIST=1
check "other format version refused" has "not a complete VGBANLIST 1 file"
mklist 01002 > "$STUB/body"
start VG_BANLIST=1
check "non-canonical serial refused" has "not a complete VGBANLIST 1 file"
{ head -n 9 "$WORK/full.txt"; head -c 4194304 /dev/zero | tr '\0' 'x'; printf '\nsig %s\n' "$SIG"; } > "$STUB/body"
start VG_BANLIST=1
check "list over 4 MiB refused" has "not a complete VGBANLIST 1 file"
check "file kept (all malformed)" test "$before" = "$(fileid)"
check "no temp files left" no_temp

echo "8. timeout / unreachable"
serve 200 1002
echo 28 > "$STUB/exit"
start VG_BANLIST=1
check "server started" started
check "timeout reported" has "banlist: fetch failed (timed out) - current file kept"
echo 7 > "$STUB/exit"
start VG_BANLIST=1
check "unreachable reported" has "banlist: fetch failed (server not reachable) - current file kept"
echo 63 > "$STUB/exit"
start VG_BANLIST=1
check "size cap reported" has "banlist: fetch failed (answer larger than 4 MiB) - current file kept"
check "file kept" test "$before" = "$(fileid)"

echo "9. older serial (rollback)"
serve 200 999
start VG_BANLIST=1
check "refused" has "banlist: the server sent serial 999, older than serial 1001 on disk - current file kept"
check "file kept" test "$before" = "$(fileid)"
check "ETag of the refused answer not stored" grep -qx '"e-1001"' "$SRV/vanguard/vanguardmod/banlist.etag"
# Length first: 10000 > 9999 even though "1" < "9" as text.
mklist 9999 > "$LIST"
serve 200 10000
start VG_BANLIST=1
check "longer serial is newer" has "banlist: updated to serial 10000"
mklist 1001 > "$LIST"
before="$(fileid)"

echo "10. newer serial"
serve 200 1002
start VG_BANLIST=1
check "console: updated" has "banlist: updated to serial 1002"
check "new content" cmp -s "$STUB/body" "$LIST"
check "replaced by rename (new inode)" test "${before%% *}" != "$(fileid | cut -d' ' -f1)"
check "ETag updated" grep -qx '"e-1002"' "$SRV/vanguard/vanguardmod/banlist.etag"
check "no temp files left" no_temp

echo "11. no file and the fetch fails"
rm -rf "$SRV/vanguard/vanguardmod"
serve 404
start VG_BANLIST=1
check "server started" started
check "warning: no list yet" has "WARNING: ban list: no list on disk yet"
check "no validators sent without a file" bash -c "! grep -q '^H ' '$STUB/calls'"
check "loop still started (it retries)" has "ban list: refreshed every"

echo "12. VG_BANLIST_URL"
serve 200 1003
start VG_BANLIST=1 VG_BANLIST_URL="https://staging.example.org/api/v1/banlist"
check "custom URL used" called "URL https://staging.example.org/api/v1/banlist"
check "installed" has "banlist: updated to serial 1003"
for bad_url in "http://vanguardmod.com/api/v1/banlist" "https://x.org/a b" 'https://x.org/";rm -rf ~' "ftp://x.org/l"; do
    start VG_BANLIST=1 VG_BANLIST_URL="$bad_url"
    check "'$bad_url': warning" has "is not a plain https:// URL - using https://vanguardmod.com/api/v1/banlist"
    check "'$bad_url': default used instead" called "URL https://vanguardmod.com/api/v1/banlist"
done

echo "13. interval"
serve 304
start VG_BANLIST=1 VG_BANLIST_INTERVAL=5
check "below 60 s raised to 60" has "ban list: refreshed every 60s"
start VG_BANLIST=1 VG_BANLIST_INTERVAL=abc
check "junk -> 300 + warning" has "VG_BANLIST_INTERVAL 'abc' is not a number - using 300"
start VG_BANLIST=1 VG_BANLIST_INTERVAL=999999
check "capped at a day" has "ban list: refreshed every 86400s"

echo "14. no curl in the image"
mkdir -p "$WORK/nocurl"
for t in bash env cat cp cut date grep head mkdir mv rm sed sha256sum tr wc; do
    ln -sf "$(command -v "$t")" "$WORK/nocurl/$t"
done
TEST_PATH="$WORK/nocurl" start VG_BANLIST=1
check "server started" started
check "warning about curl" has "WARNING: ban list: curl is missing"
check "no loop" hasnt "ban list: refreshed every"

# real_start NAME [ENV...]: start in the background with STUB_MODE=wait and
# a FIFO as stdin (kept open on fd 7, like Wings keeps the console pipe),
# in its own session so the process-group signal of case 16 hits only it.
real_start() {
    local name="$1"; shift
    rm -f "$SRV"/etlded.* "$SRV/banlist-fetch.log" "$STUB/calls"
    mkfifo "$WORK/stdin.$name"
    (cd "$SRV" && exec env -i PATH="$WORK/bin:$PATH" HOME="$WORK" RCON_PASSWORD=ci-test-password AUTO_UPDATE=0 \
        SERVER_PORT=27960 STUB_MODE=wait VG_BANLIST=1 "$@" \
        setsid ./vanguard-start.sh < "$WORK/stdin.$name" > "$WORK/out.txt" 2>&1) &
    PIDS+=("$!")
    exec 7>"$WORK/stdin.$name"
    wait_for "[ -s '$SRV/etlded.pid' ]" || true
    LOOP_PID=""
    local _
    for _ in $(seq 50); do
        # awk, not head: it reads all of ps's output, so ps never gets SIGPIPE.
        LOOP_PID="$(ps -o pid= --ppid "$(cat "$SRV/etlded.pid")" 2>/dev/null | awk 'NR == 1 {print $1}')"
        [ -n "$LOOP_PID" ] && break
        sleep 0.1
    done
    PIDS+=("$LOOP_PID")
}

echo "15. refresh loop while etlded runs, ends after quit"
mklist 1003 > "$LIST"
serve 304
real_start quit VG_BANLIST_INTERVAL=1 VG_BANLIST_MIN_INTERVAL=1
check "loop runs next to etlded" test -n "$LOOP_PID"
check "loop is not etlded (etlded stayed the exec'd process)" test "$LOOP_PID" != "$(cat "$SRV/etlded.pid")"
check "loop's stdin is /dev/null" test "$(readlink "/proc/$LOOP_PID/fd/0" 2>/dev/null)" = /dev/null
check "loop logs 'not modified' once" wait_for "grep -q 'banlist: not modified' '$SRV/banlist-fetch.log'"
sleep 2.5
check "repeated status not logged again" test "$(grep -c 'not modified' "$SRV/banlist-fetch.log")" = 1
serve 200 1004
check "new list picked up while running" wait_for "grep -q 'banlist: updated to serial 1004' '$SRV/banlist-fetch.log'"
check "file has the new list" cmp -s "$STUB/body" "$LIST"
check "log lines carry a UTC time stamp" grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z banlist: updated to serial 1004$' "$SRV/banlist-fetch.log"
check "nothing from the loop in the console" bash -c "! grep -q 'serial 1004' '$WORK/out.txt'"
echo quit >&7
exec 7>&-
check "etlded exited on quit" gone_within "$(cat "$SRV/etlded.pid")" 5
check "loop ended by itself" gone_within "${LOOP_PID:-0}" 8

echo "16. refresh loop, stop signal to the process group"
serve 304
real_start term VG_BANLIST_INTERVAL=300
check "loop runs next to etlded" test -n "$LOOP_PID"
kill -TERM -- "-$(cat "$SRV/etlded.pid")" 2>/dev/null || true
exec 7>&-
check "etlded exited on SIGTERM" gone_within "$(cat "$SRV/etlded.pid")" 5
check "loop exited on SIGTERM" gone_within "${LOOP_PID:-0}" 5

echo "17. shared block"
got="$(sed -n '/^# >>> banlist-fetch shared block >>>$/,/^# <<< banlist-fetch shared block <<<$/p' "$START" | sha256sum | cut -d' ' -f1)"
check "block present" grep -q '^# <<< banlist-fetch shared block <<<$' "$START"
if [ "$got" = "$SHARED_BLOCK_SHA256" ]; then
    ok "block matches the pinned SHA-256 (same as vanguard-tools banlist/fetch-banlist.sh)"
else
    bad "block changed: SHA-256 $got - update every copy (see the block header) and SHARED_BLOCK_SHA256"
fi

echo "18. real curl over HTTPS"
if ! command -v openssl >/dev/null 2>&1; then
    echo "  skipped: openssl not found (needed for the throw-away certificate)"
else
    WWW="$WORK/www"
    mkdir -p "$WWW/api/v1"
    mklist 2001 > "$WWW/api/v1/banlist"
    openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=127.0.0.1" \
        -addext "subjectAltName=IP:127.0.0.1" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" >/dev/null 2>&1
    PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
    cat > "$WORK/https.py" <<'EOF'
import functools, http.server, ssl, sys
port, root, cert, key = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=root)
httpd = http.server.ThreadingHTTPServer(("127.0.0.1", port), handler)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(cert, key)
httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
httpd.serve_forever()
EOF
    python3 "$WORK/https.py" "$PORT" "$WWW" "$WORK/cert.pem" "$WORK/key.pem" >"$WORK/https.log" 2>&1 &
    PIDS+=("$!")
    wait_for "curl -s --cacert '$WORK/cert.pem' -o /dev/null 'https://127.0.0.1:$PORT/api/v1/banlist'" || true
    rm -rf "$SRV/vanguard/vanguardmod"
    URL="https://127.0.0.1:$PORT/api/v1/banlist"
    TEST_PATH="$PATH" start VG_BANLIST=1 VG_BANLIST_URL="$URL" CURL_CA_BUNDLE="$WORK/cert.pem"
    check "real: installed" has "banlist: updated to serial 2001"
    check "real: byte for byte" cmp -s "$WWW/api/v1/banlist" "$LIST"
    check "real: Last-Modified stored" test -s "$SRV/vanguard/vanguardmod/banlist.last-modified"
    before="$(fileid)"
    TEST_PATH="$PATH" start VG_BANLIST=1 VG_BANLIST_URL="$URL" CURL_CA_BUNDLE="$WORK/cert.pem"
    check "real: 304 via If-Modified-Since" has "banlist: not modified"
    check "real: file kept" test "$before" = "$(fileid)"
    TEST_PATH="$PATH" start VG_BANLIST=1 VG_BANLIST_URL="https://127.0.0.1:$PORT/api/v1/missing" CURL_CA_BUNDLE="$WORK/cert.pem"
    check "real: 404 keeps the file" has "banlist: fetch failed (HTTP 404) - current file kept"
    TEST_PATH="$PATH" start VG_BANLIST=1 VG_BANLIST_URL="$URL"
    check "real: untrusted certificate refused" has "banlist: fetch failed (TLS error 60) - current file kept"
    check "real: file kept" test "$before" = "$(fileid)"
fi

echo
echo "banlist.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
