#!/bin/bash
# =============================================================================
# autoupdate.sh: test the auto-update part of egg/vanguard-start.sh (v1.1.0)
# -----------------------------------------------------------------------------
# Usage:
#   tests/autoupdate.sh [START_SCRIPT]      default: egg/vanguard-start.sh
#
# Like tests/fastdl.sh: a stub etlded proves that the start went on, and a
# local python3 web server (http.server plus the token rules below) plays
# GitHub. The start script's test hooks VG_UPDATE_API / VG_UPDATE_GITHUB /
# VG_UPDATE_CODELOAD point at it:
#   <URL>/api/repos/vanguardmod/vanguard-mod/releases/latest       release JSON
#   <URL>/gh/vanguardmod/vanguard-mod/releases/download/<tag>/...  server ZIP
#   <URL>/api/repos/vanguardmod/vanguard-tools/commits/main      commit sha
#   <URL>/codeload/vanguardmod/vanguard-tools/tar.gz/<sha>       profile tarball
# and, for the own release line (VG_REPO, cases 24-30), a private repo:
#   <URL>/api/repos/vanguardmod/vanguard-dev/releases            release list
#   <URL>/api/repos/vanguardmod/vanguard-dev/releases/tags/<tag> one release
#   <URL>/api/repos/vanguardmod/vanguard-dev/releases/assets/<id>
#        -> 302 to http://localhost:<port>/storage/<id> (another host name)
# Like GitHub, every vanguard-dev request without the right token gets 401,
# an asset request without "Accept: application/octet-stream" gets 415, and
# the storage answers 400 when a token reaches it (the token must stay with
# the API host). Every request is logged to $WORK/req.log.
#
# Cases:
#   1. update applied        -> new pk3 + qagame in, old ones in .vg-previous/
#                               (not in vanguard/), omni-bot user settings
#                               kept, marker updated, profile refreshed,
#                               local.cfg untouched
#   2. already current       -> "up to date", nothing changes
#   3. GitHub unreachable    -> warning, start continues within seconds
#   4. bad checksum          -> rejected, installed version kept
#   5. pinned VG_VERSION     -> no update even though one is available
#   6. AUTO_UPDATE=0         -> no check at all
#   7. release without digest-> not installed without a checksum
#   8. custom profile        -> profile files never touched
#   9. second update         -> .vg-previous/ holds only the last version
#  10. padded pk3 name       -> v0.15.1+ zero-padded pk3 accepted
#  11. padded -> padded      -> the pk3 is replaced
#  12. no mod pk3            -> release refused
#  13. same tag, same digest -> "up to date", nothing downloaded
#  14. same tag re-cut       -> new server.zip digest: refreshed and the new
#                               digest recorded (the v0.24.1 endless-download
#                               case: version-only kept a stale pk3)
#  15. no recorded digest    -> installed by egg <= 1.3.1: "up to date", so
#                               such servers never re-download on every boot
#  16. re-cut, bad checksum  -> refresh attempted but rejected, build kept
#  17. release without omni-bot/ (the VanguardMod v0.25.0-dev3 case)
#                            -> the mod is updated, the installed Omni-bot
#                               runtime and the admin's bot settings are
#                               kept, a warning names what is missing
#  18. omni-bot/ without this server's bot library (only another
#      platform's)           -> kept too, same warning
#  19. a complete release again -> the runtime is replaced as usual
#  20. version order table  -> vg_vercmp against the rules of the version
#                               check on vanguardmod.com (-xN, -devN, rc,
#                               git describe, unparsable)
#  21. older latest release -> kept (only forward)
#  22. latest release not orderable -> kept
#  23. installed build is not a plain public release (-x3, -dev2, -rc1,
#      git describe)         -> never replaced by a public release, one
#                               neutral log line; plain installs update
#  24. VG_REPO (own release line) -> the highest published release of that
#                               repo (dev10 > dev2, drafts never) through the
#                               token API; vanguard-mod never asked; the
#                               token never reaches the download host nor
#                               the game server's environment
#  25. same build again      -> up to date
#  26. VG_PRERELEASE=0, only an older full release -> kept
#  27. the release after the dev builds -> dev10 -> v0.21.0
#  28. VG_TOKEN empty / wrong -> warning, nothing changes
#  29. release without server.zip -> kept
#  30. no release at all     -> kept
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
check() { local w="$1"; shift; if "$@"; then ok "$w"; else bad "$w"; fi; }
has()   { grep -qF -- "$1" "$WORK/out.txt"; }
hasnt() { ! grep -qF -- "$1" "$WORK/out.txt"; }
marker() { grep -qx "$1" "$SRV/vanguard/.egg-installed"; }

# --- Fake GitHub ---------------------------------------------------------------
WWW="$WORK/www"
mkdir -p "$WWW/api/repos/vanguardmod/vanguard-mod/releases" "$WWW/api/repos/vanguardmod/vanguard-tools/commits"

# release TAG [DIGEST]: build vanguard-TAG-server.zip (same layout as the
# real one: vanguard/ + manual/) and publish it as "latest". DIGEST
# overrides the asset's sha256 ("none" = no digest field). OMNIBOT
# shapes vanguard/omni-bot/: "full" (default; the bot libraries of the
# real package, global_scripts/, et/nav/, et/user/), "none" (no omni-bot/
# at all, like VanguardMod v0.25.0-dev2/-dev3) or "i386-only" (only
# another platform's library).
release() {
    local tag="$1" zipdir
    zipdir="$WWW/gh/vanguardmod/vanguard-mod/releases/download/$tag"
    mkdir -p "$zipdir"
    mkzip "$tag" "$zipdir/vanguard-$tag-server.zip"
    local sha
    sha="$(sha256sum "$zipdir/vanguard-$tag-server.zip" | cut -d' ' -f1)"
    [ -n "${2:-}" ] && sha="$2"
    local digest_field="\"digest\": \"sha256:$sha\","
    [ "${2:-}" = none ] && digest_field=""
    # Pretty-printed and with the uploader object between name and digest,
    # like the real API answer.
    cat > "$WWW/api/repos/vanguardmod/vanguard-mod/releases/latest" <<EOF
{
  "tag_name": "$tag",
  "assets": [
    {
      "name": "vanguard-$tag-client.zip",
      "uploader": { "login": "github-actions[bot]" },
      "digest": "sha256:0000000000000000000000000000000000000000000000000000000000000000",
      "browser_download_url": "x"
    },
    {
      "name": "vanguard-$tag-server.zip",
      "uploader": { "login": "github-actions[bot]" },
      $digest_field
      "size": 1,
      "browser_download_url": "y"
    }
  ]
}
EOF
}

# mkzip TAG OUT: build the server ZIP of release TAG at OUT (layout, PK3_*
# and OMNIBOT knobs: see release above).
mkzip() {
    local tag="$1" out="$2" d="$WORK/build-$1"
    rm -rf "$d"
    mkdir -p "$d/vanguard/omni-bot/et/user" "$d/manual"
    # PK3_NAME overrides the pk3 file name: VanguardMod v0.15.1+ publishes
    # it with zero-padded numbers (vanguard_v000.015.001.pk3). PK3_TEXT
    # overrides its content, to model a release re-cut under the same tag.
    echo "${PK3_TEXT:-pk3 $tag}" > "$d/vanguard/${PK3_NAME:-vanguard_$tag.pk3}"
    echo "qagame $tag" > "$d/vanguard/qagame.mp.x86_64.so"
    echo "qagame $tag" > "$d/vanguard/qagame.mp.aarch64.so"
    echo "tvgame $tag" > "$d/vanguard/tvgame.mp.x86_64.so"
    echo "VanguardMod" > "$d/vanguard/description.txt"
    echo "runtime $tag" > "$d/vanguard/omni-bot/omnibot_et.so"
    echo "release default" > "$d/vanguard/omni-bot/et/user/omni-bot.cfg"
    case "${OMNIBOT:-full}" in
        full)
            echo "runtime $tag" > "$d/vanguard/omni-bot/omnibot_et.x86_64.so"
            echo "runtime $tag" > "$d/vanguard/omni-bot/omnibot_et.aarch64.so"
            mkdir -p "$d/vanguard/omni-bot/global_scripts" "$d/vanguard/omni-bot/et/nav"
            echo "core $tag" > "$d/vanguard/omni-bot/global_scripts/main.gm"
            echo "nav $tag" > "$d/vanguard/omni-bot/et/nav/oasis.way" ;;
        i386-only) ;;
        none) rm -rf "$d/vanguard/omni-bot" ;;
    esac
    echo "pdf" > "$d/manual/manual.pdf"
    (cd "$d" && python3 -c 'import sys, zipfile, os
z = zipfile.ZipFile(sys.argv[1], "w")
for root, _, files in os.walk("."):
    for f in files:
        p = os.path.join(root, f)[2:]
        if p != os.path.basename(sys.argv[1]):
            z.write(p)
z.close()' "$out")
}

# profile_commit SHA TEXT: publish a server-tools commit whose fun profile
# has profile.cfg = TEXT.
profile_commit() {
    local sha="$1" d="$WORK/st-$1"
    mkdir -p "$d/server-tools-x/official-servers/instances/fun/maps" "$d/server-tools-x/official-servers/common" \
             "$WWW/codeload/vanguardmod/vanguard-tools/tar.gz"
    echo "exec profile.cfg" > "$d/server-tools-x/official-servers/instances/fun/server.cfg"
    echo "$2" > "$d/server-tools-x/official-servers/instances/fun/profile.cfg"
    echo "set d1 x" > "$d/server-tools-x/official-servers/instances/fun/mapcycle.cfg"
    echo "vgfun" > "$d/server-tools-x/official-servers/instances/fun/maps/oasis.vgfun"
    echo "// upstream local.cfg" > "$d/server-tools-x/official-servers/common/local.cfg"
    tar czf "$WWW/codeload/vanguardmod/vanguard-tools/tar.gz/$sha" -C "$d" server-tools-x
    printf '%s' "$sha" > "$WWW/api/repos/vanguardmod/vanguard-tools/commits/main"
}

SHA1="1111111111111111111111111111111111111111"
SHA2="2222222222222222222222222222222222222222"

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
# The token the fake private repo accepts (cases 24-30). Never a real one.
TOKEN="github_pat_TESTONLY0123456789abcdefghij"
# http.server for the static files, plus GitHub's rules for a private repo
# (see the header). Written to $WORK, not into $WWW: the served tree must
# not contain code.
cat > "$WORK/fakegh.py" <<'FAKEGH_EOF'
import functools, http.server, re, sys, urllib.parse
root, port, token, logf = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
PRIVATE = "/api/repos/vanguardmod/vanguard-dev/"

class Handler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, code, location=None):
        self.send_response(code)
        if location:
            self.send_header("Location", location)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        auth = self.headers.get("Authorization")
        accept = self.headers.get("Accept", "")
        with open(logf, "a") as f:
            f.write("%s auth=%s accept=%s\n" % (self.path, "yes" if auth else "no", accept))
        path = urllib.parse.urlsplit(self.path).path
        if path.startswith(PRIVATE):
            if auth != "Bearer " + token:
                return self.answer(401)
            m = re.search(r"/releases/assets/([0-9]+)$", path)
            if m:
                if accept != "application/octet-stream":
                    return self.answer(415)
                # GitHub redirects an asset download to its file storage,
                # another host: "localhost" here, the API is 127.0.0.1.
                return self.answer(302, "http://localhost:%d/storage/%s" % (port, m.group(1)))
            if path.endswith("/releases"):
                # The list and the per-tag answers share the URL prefix; a
                # file cannot also be a directory, so the list is a file
                # next to it.
                self.path = path + ".json"
        elif path.startswith("/storage/") and auth:
            return self.answer(400)
        return super().do_GET()

http.server.ThreadingHTTPServer(("127.0.0.1", port), functools.partial(Handler, directory=root)).serve_forever()
FAKEGH_EOF
python3 -I "$WORK/fakegh.py" "$WWW" "$PORT" "$TOKEN" "$WORK/req.log" >/dev/null 2>&1 &
HTTP_PID=$!
for _ in $(seq 1 50); do curl -fs "http://127.0.0.1:$PORT/" >/dev/null 2>&1 && break; sleep 0.1; done
URL="http://127.0.0.1:$PORT"

# --- Fixture: a server with v0.1.0 installed ----------------------------------------
SRV="$WORK/srv"
mkdir -p "$SRV/vanguard/omni-bot/et/user" "$SRV/vanguard/omni-bot/et/logs" "$SRV/vanguard/maps" "$SRV/etmain"
cp "$START" "$SRV/vanguard-start.sh"
# The stub also shows whether VG_TOKEN reached the game server (it must not).
printf '#!/bin/sh\necho "STUB-ETLDED $*"\necho "STUB-TOKEN=${VG_TOKEN:-unset}"\n' > "$SRV/etlded"
chmod +x "$SRV/etlded" "$SRV/vanguard-start.sh"
echo "exec profile.cfg" > "$SRV/vanguard/server.cfg"
echo "old profile" > "$SRV/vanguard/profile.cfg"
echo "set d1 x" > "$SRV/vanguard/mapcycle.cfg"
echo "// admin local.cfg" > "$SRV/vanguard/local.cfg"
echo "pk3 v0.1.0" > "$SRV/vanguard/vanguard_v0.1.0.pk3"
echo "modules v0.1.0" > "$SRV/vanguard/zzz_vanguard_modules_v0.1.0.pk3"
echo "qagame v0.1.0" > "$SRV/vanguard/qagame.mp.x86_64.so"
echo "VanguardMod" > "$SRV/vanguard/description.txt"
echo "runtime v0.1.0" > "$SRV/vanguard/omni-bot/omnibot_et.so"
echo "runtime v0.1.0" > "$SRV/vanguard/omni-bot/omnibot_et.x86_64.so"
echo "admin bot settings" > "$SRV/vanguard/omni-bot/et/user/omni-bot.cfg"
echo "old log" > "$SRV/vanguard/omni-bot/et/logs/bot.log"
echo "admin map file" > "$SRV/vanguard/maps/mine.cfg"
# Two archived cvars the operator set; both must survive the profile
# refresh (etconfig keeps every "seta ..." line verbatim). A bare comment
# line is included to show it is stripped by the keep step.
printf '// engine-generated\nseta vg_mytweak "abc"\nseta vg_fun_dogtags "0"\n' > "$SRV/vanguard/etconfig_server.cfg"
echo fun > "$SRV/vanguard/.egg-profile"
printf 'etl_version=2.86.2\netl_arch=x86_64\nvanguard_version=v0.1.0\nprofile=fun\n' > "$SRV/vanguard/.egg-installed"

start() {
    set +e
    # VG_BANLIST=0: the ban-list download has its own test (tests/banlist.sh);
    # this test must never contact vanguardmod.com.
    (cd "$SRV" && env -i PATH="$PATH" HOME="$WORK" RCON_PASSWORD=ci-test-password SERVER_PROFILE=fun \
        VG_UPDATE_API="$URL/api" VG_UPDATE_GITHUB="$URL/gh" VG_UPDATE_CODELOAD="$URL/codeload" VG_BANLIST=0 \
        "$@" bash ./vanguard-start.sh) > "$WORK/out.txt" 2>&1
    RC=$?
    set -e
}
started() { [ "$RC" -eq 0 ] && has "STUB-ETLDED"; }

echo "== 1. update applied"
release v0.2.0
profile_commit "$SHA1" "new profile 1"
start
check "server started" started
check "log: update v0.1.0 -> v0.2.0" has "auto-update: update v0.1.0 -> v0.2.0"
check "new pk3 in vanguard/" grep -qx "pk3 v0.2.0" "$SRV/vanguard/vanguard_v0.2.0.pk3"
check "new qagame in vanguard/" grep -qx "qagame v0.2.0" "$SRV/vanguard/qagame.mp.x86_64.so"
check "old pk3 gone from vanguard/ (pure search path)" test ! -e "$SRV/vanguard/vanguard_v0.1.0.pk3"
check "old modules pk3 gone from vanguard/" test ! -e "$SRV/vanguard/zzz_vanguard_modules_v0.1.0.pk3"
check "old pk3 kept in .vg-previous/" grep -qx "pk3 v0.1.0" "$SRV/.vg-previous/vanguard_v0.1.0.pk3"
check "old qagame kept in .vg-previous/" grep -qx "qagame v0.1.0" "$SRV/.vg-previous/qagame.mp.x86_64.so"
check "only one pk3 in vanguard/" test "$(find "$SRV/vanguard" -maxdepth 1 -name '*.pk3' | wc -l)" -eq 1
check "new omni-bot runtime" grep -qx "runtime v0.2.0" "$SRV/vanguard/omni-bot/omnibot_et.x86_64.so"
check "new omni-bot scripts" grep -qx "core v0.2.0" "$SRV/vanguard/omni-bot/global_scripts/main.gm"
check "old omni-bot kept in .vg-previous/" grep -qx "runtime v0.1.0" "$SRV/.vg-previous/omni-bot/omnibot_et.x86_64.so"
check "no Omni-bot warning for a complete release" hasnt "no complete Omni-bot runtime"
check "admin bot settings kept" grep -qx "admin bot settings" "$SRV/vanguard/omni-bot/et/user/omni-bot.cfg"
check "bot logs kept" test -f "$SRV/vanguard/omni-bot/et/logs/bot.log"
check "no manual/ unpacked" test ! -e "$SRV/vanguard/manual"
check "marker: vanguard_version=v0.2.0" marker "vanguard_version=v0.2.0"
check "marker: previous_vanguard_version=v0.1.0" marker "previous_vanguard_version=v0.1.0"
check "marker: vanguard_digest = published server.zip digest" \
    marker "vanguard_digest=$(sha256sum "$WWW/gh/vanguardmod/vanguard-mod/releases/download/v0.2.0/vanguard-v0.2.0-server.zip" | cut -d' ' -f1)"
check "profile refreshed" grep -qx "new profile 1" "$SRV/vanguard/profile.cfg"
check "vgfun installed" test -f "$SRV/vanguard/maps/oasis.vgfun"
check "admin file in maps/ kept" test -f "$SRV/vanguard/maps/mine.cfg"
check "log: profile updated" has "auto-update: profile fun updated to vanguardmod/vanguard-tools@1111111"
check "marker: profile_commit" marker "profile_commit=$SHA1"
check "local.cfg untouched" grep -qx "// admin local.cfg" "$SRV/vanguard/local.cfg"
check "secrets.cfg still generated" grep -q rconpassword "$SRV/vanguard/secrets.cfg"
check "etconfig: operator-archived cvars kept, cruft stripped" bash -c "grep -q 'seta vg_mytweak' '$SRV/vanguard/etconfig_server.cfg' && grep -q 'seta vg_fun_dogtags' '$SRV/vanguard/etconfig_server.cfg' && ! grep -q 'engine-generated' '$SRV/vanguard/etconfig_server.cfg'"
check "scratch dir removed" test ! -e "$SRV/.vg-update"

echo "== 2. already current"
start
check "server started" started
check "mod up to date" has "auto-update: VanguardMod v0.2.0 is up to date"
check "profile up to date" has "auto-update: profile fun is up to date"
check "no update line" hasnt "auto-update: update"

echo "== 3. GitHub unreachable"
DEAD="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
t0=$(date +%s)
start VG_UPDATE_API="http://127.0.0.1:$DEAD"
t1=$(date +%s)
check "server started" started
check "warning: not reachable" has "WARNING: auto-update: GitHub not reachable"
check "profile check warned too" has "WARNING: auto-update: could not check"
check "start delayed < 20 s" test $((t1 - t0)) -lt 20
check "installed version kept" test -f "$SRV/vanguard/vanguard_v0.2.0.pk3"

echo "== 4. bad checksum"
release v0.3.0 "$(printf 'f%.0s' $(seq 1 64))"
start
check "server started" started
check "checksum mismatch reported" has "checksum mismatch for vanguard-v0.3.0-server.zip - rejected"
check "v0.2.0 kept" grep -qx "pk3 v0.2.0" "$SRV/vanguard/vanguard_v0.2.0.pk3"
check "v0.3.0 not installed" test ! -e "$SRV/vanguard/vanguard_v0.3.0.pk3"
check "marker unchanged" marker "vanguard_version=v0.2.0"
check "scratch dir removed" test ! -e "$SRV/.vg-update"

echo "== 5. pinned VG_VERSION"
release v0.3.0
profile_commit "$SHA2" "new profile 2"
start VG_VERSION=0.2.0
check "server started" started
check "log: pinned" has "VG_VERSION is pinned to 0.2.0 - no update"
check "v0.3.0 not installed" test ! -e "$SRV/vanguard/vanguard_v0.3.0.pk3"
check "profile not refreshed either" grep -qx "new profile 1" "$SRV/vanguard/profile.cfg"

echo "== 6. AUTO_UPDATE=0"
start AUTO_UPDATE=0
check "server started" started
check "no auto-update lines" hasnt "auto-update"
check "v0.3.0 not installed" test ! -e "$SRV/vanguard/vanguard_v0.3.0.pk3"

echo "== 7. release without digest"
release v0.3.0 none
start
check "server started" started
check "refused without checksum" has "has no SHA-256 digest"
check "v0.3.0 not installed" test ! -e "$SRV/vanguard/vanguard_v0.3.0.pk3"

echo "== 8. custom profile"
release v0.3.0
echo custom > "$SRV/vanguard/.egg-profile"
cp "$SRV/vanguard/profile.cfg" "$WORK/profile.before"
start SERVER_PROFILE=custom
check "server started" started
check "mod still updated" has "auto-update: update v0.2.0 -> v0.3.0"
check "custom profile untouched" cmp -s "$WORK/profile.before" "$SRV/vanguard/profile.cfg"
check "no profile line" hasnt "auto-update: profile"
echo fun > "$SRV/vanguard/.egg-profile"

echo "== 9. one previous version only"
check ".vg-previous holds v0.2.0" test -f "$SRV/.vg-previous/vanguard_v0.2.0.pk3"
check ".vg-previous no longer holds v0.1.0" test ! -e "$SRV/.vg-previous/vanguard_v0.1.0.pk3"
check ".vg-previous/.version names v0.2.0" grep -qx "vanguard_version=v0.2.0" "$SRV/.vg-previous/.version"

echo "== 10. padded pk3 name (VanguardMod v0.15.1 and later)"
# Old start scripts looked only for vanguard_<tag>.pk3 and refused such
# a release ("has no vanguard/vanguard_v0.15.1.pk3").
PK3_NAME=vanguard_v000.015.001.pk3 release v0.15.1
start
check "server started" started
check "log: update v0.3.0 -> v0.15.1" has "auto-update: update v0.3.0 -> v0.15.1"
check "not refused for a missing pk3" hasnt "has no vanguard/vanguard_"
check "padded pk3 in vanguard/" grep -qx "pk3 v0.15.1" "$SRV/vanguard/vanguard_v000.015.001.pk3"
check "old plain-named pk3 gone from vanguard/" test ! -e "$SRV/vanguard/vanguard_v0.3.0.pk3"
check "only one pk3 in vanguard/" test "$(find "$SRV/vanguard" -maxdepth 1 -name '*.pk3' | wc -l)" -eq 1
check "marker: vanguard_version=v0.15.1 (the tag, not the padded name)" marker "vanguard_version=v0.15.1"

echo "== 11. padded -> padded update replaces the pk3"
PK3_NAME=vanguard_v000.016.000.pk3 release v0.16.0
start
check "server started" started
check "padded v0.16.0 pk3 in vanguard/" grep -qx "pk3 v0.16.0" "$SRV/vanguard/vanguard_v000.016.000.pk3"
check "padded v0.15.1 pk3 moved out" test ! -e "$SRV/vanguard/vanguard_v000.015.001.pk3"
check "only one pk3 in vanguard/" test "$(find "$SRV/vanguard" -maxdepth 1 -name '*.pk3' | wc -l)" -eq 1

echo "== 12. a release without any mod pk3 is still refused"
PK3_NAME=other.pk3 release v0.17.0
start
check "server started" started
check "refused" has "has no vanguard/vanguard_v0.17.0.pk3"
check "v0.16.0 kept" test -f "$SRV/vanguard/vanguard_v000.016.000.pk3"

echo "== 13. same tag, unchanged digest -> up to date"
# Republish v0.16.0 with exactly the digest recorded by case 11's update.
D16="$(sed -n 's/^vanguard_digest=//p' "$SRV/vanguard/.egg-installed")"
check "marker: digest recorded by the last update" test -n "$D16"
PK3_NAME=vanguard_v000.016.000.pk3 release v0.16.0 "$D16"
start
check "server started" started
check "mod up to date" has "auto-update: VanguardMod v0.16.0 is up to date"
check "no refresh line" hasnt "re-published"
check "no update line" hasnt "auto-update: update"

echo "== 14. same tag re-cut in place (new digest) -> refreshed"
# The real failure (VanguardMod v0.24.1): a release rebuilt and re-uploaded
# under the same tag. A version-only check kept the stale pk3; its checksum
# no longer matched what clients downloaded, so they re-downloaded forever.
PK3_NAME=vanguard_v000.016.000.pk3 PK3_TEXT="pk3 v0.16.0 rebuilt" release v0.16.0
NEWD="$(sha256sum "$WWW/gh/vanguardmod/vanguard-mod/releases/download/v0.16.0/vanguard-v0.16.0-server.zip" | cut -d' ' -f1)"
start
check "server started" started
check "log: re-published -> refreshing" has "auto-update: v0.16.0 was re-published (server.zip digest changed) - refreshing"
check "log: update v0.16.0 -> v0.16.0" has "auto-update: update v0.16.0 -> v0.16.0"
check "rebuilt pk3 in vanguard/" grep -qx "pk3 v0.16.0 rebuilt" "$SRV/vanguard/vanguard_v000.016.000.pk3"
check "only one pk3 in vanguard/" test "$(find "$SRV/vanguard" -maxdepth 1 -name '*.pk3' | wc -l)" -eq 1
check "marker: new digest recorded" marker "vanguard_digest=$NEWD"
check "marker: version unchanged" marker "vanguard_version=v0.16.0"
check "scratch dir removed" test ! -e "$SRV/.vg-update"

echo "== 15. no recorded digest (installed by egg 1.3.1 or older) -> up to date"
sed -i '/^vanguard_digest=/d' "$SRV/vanguard/.egg-installed"
PK3_NAME=vanguard_v000.016.000.pk3 PK3_TEXT="pk3 v0.16.0 rebuilt again" release v0.16.0
start
check "server started" started
check "mod up to date (no baseline to compare)" has "auto-update: VanguardMod v0.16.0 is up to date"
check "no refresh without a baseline" hasnt "re-published"
check "installed pk3 untouched" grep -qx "pk3 v0.16.0 rebuilt" "$SRV/vanguard/vanguard_v000.016.000.pk3"

echo "== 16. re-cut with a digest that does not match the download -> rejected"
printf 'vanguard_digest=%s\n' "$NEWD" >> "$SRV/vanguard/.egg-installed"
PK3_NAME=vanguard_v000.016.000.pk3 PK3_TEXT="pk3 v0.16.0 tampered" release v0.16.0 "$(printf 'e%.0s' $(seq 1 64))"
start
check "server started" started
check "refresh attempted" has "re-published"
check "checksum mismatch reported" has "checksum mismatch for vanguard-v0.16.0-server.zip - rejected"
check "installed pk3 kept" grep -qx "pk3 v0.16.0 rebuilt" "$SRV/vanguard/vanguard_v000.016.000.pk3"
check "marker: digest unchanged" marker "vanguard_digest=$NEWD"
check "scratch dir removed" test ! -e "$SRV/.vg-update"

echo "== 17. release without omni-bot/ (VanguardMod v0.25.0-dev3) -> runtime kept"
# Until egg 1.3.3 the swap only asked for the directory; the installer
# (install.sh) even wiped omni-bot/ unconditionally, which is how a
# Reinstall with v0.25.0-dev3 deleted the bots. Same rule here and there.
PK3_NAME=vanguard_v000.017.000.pk3 OMNIBOT=none release v0.17.0
echo "admin bot settings" > "$SRV/vanguard/omni-bot/et/user/omni-bot.cfg"
OB_BEFORE="$(cat "$SRV/vanguard/omni-bot/omnibot_et.x86_64.so")"
start
check "server started" started
check "mod updated" grep -qx "pk3 v0.17.0" "$SRV/vanguard/vanguard_v000.017.000.pk3"
check "marker: vanguard_version=v0.17.0" marker "vanguard_version=v0.17.0"
check "warning names the missing runtime" has "WARNING: auto-update: release v0.17.0 has no complete Omni-bot runtime (omnibot_et.x86_64.so"
check "installed runtime kept" grep -qxF "$OB_BEFORE" "$SRV/vanguard/omni-bot/omnibot_et.x86_64.so"
check "installed bot scripts kept" test -f "$SRV/vanguard/omni-bot/global_scripts/main.gm"
check "admin bot settings kept" grep -qx "admin bot settings" "$SRV/vanguard/omni-bot/et/user/omni-bot.cfg"
check "kept runtime not moved to .vg-previous/" test ! -e "$SRV/.vg-previous/omni-bot"
check "scratch dir removed" test ! -e "$SRV/.vg-update"

echo "== 18. omni-bot/ without this server's bot library -> runtime kept"
PK3_NAME=vanguard_v000.018.000.pk3 OMNIBOT=i386-only release v0.18.0
start
check "server started" started
check "mod updated" grep -qx "pk3 v0.18.0" "$SRV/vanguard/vanguard_v000.018.000.pk3"
check "warning" has "release v0.18.0 has no complete Omni-bot runtime"
check "installed runtime kept" grep -qxF "$OB_BEFORE" "$SRV/vanguard/omni-bot/omnibot_et.x86_64.so"
check "the partial copy's i386 library not merged in" bash -c "! grep -qx 'runtime v0.18.0' '$SRV/vanguard/omni-bot/omnibot_et.so'"

echo "== 19. a complete release replaces the runtime again"
PK3_NAME=vanguard_v000.019.000.pk3 release v0.19.0
start
check "server started" started
check "new runtime" grep -qx "runtime v0.19.0" "$SRV/vanguard/omni-bot/omnibot_et.x86_64.so"
check "admin bot settings kept" grep -qx "admin bot settings" "$SRV/vanguard/omni-bot/et/user/omni-bot.cfg"
check "no Omni-bot warning" hasnt "no complete Omni-bot runtime"

echo "== 20. version order (vg_vercmp, the rules of the version check on vanguardmod.com)"
# The functions alone, cut out of the start script (from vg_verparse up to
# the one-line vg_is_plain), so the table tests exactly the shipped code.
VC="$WORK/vercmp.sh"
sed -n '/^vg_verparse() {/,/^vg_is_plain()/p' "$START" > "$VC"
check "version functions found in the start script" grep -q '^vg_is_plain()' "$VC"
# A B expected: -1 = A older, 0 = same, 1 = A newer, ? = not certain.
while read -r a b want why; do
    [ -n "$a" ] || continue
    # "|| got=error": a start script without the functions fails each row
    # instead of stopping the whole test (set -e).
    got="$(bash -c 'source "$1"; vg_vercmp "$2" "$3"' _ "$VC" "$a" "$b" 2>/dev/null)" || got=error
    check "$a vs $b = $want ($why)" test "$got" = "$want"
done <<'TABLE'
v0.24.1-x3 v0.24.1-x4 -1 x3_before_x4
v0.24.1-x4 v0.24.1-x3 1 x4_after_x3
v0.24.1-x3 v0.24.1 0 -xN_equals_its_base
v0.24.1 v0.24.1-x3 0 base_equals_-xN
v0.24.1-x1 v0.24.1-dev9 1 -xN_above_a_dev_build_of_its_base
v0.24.1-x1 v0.24.1-rc1 1 -xN_above_an_rc_of_its_base
v0.24.2 v0.24.1-x3 1 next_release_above_-xN
v0.24.1-x3 v0.24.2 -1 -xN_below_the_next_release
v0.25.0-dev2 v0.25.0-dev10 -1 dev_numbers_numeric
v0.25.0-dev10 v0.25.0-dev9 1 dev_numbers_numeric
v0.25.0-dev1 v0.25.0 -1 dev_build_below_its_release
v0.25.0 v0.25.0-dev3 1 release_above_its_dev_builds
v0.25.0-dev1 v0.24.1 1 dev_build_above_the_release_before
v0.25.0-dev3 v0.25.0-rc1 -1 dev_before_rc_(natural_text_order)
v0.25.0-rc9 v0.25.0-rc10 -1 rc_natural_order
v0.25.0-beta.2 v0.25.0-beta.10 -1 dotted_pre-release_natural_order
v0.25.0-DEV3 v0.25.0-dev3 0 case_ignored
V0.24.1-X3 v0.24.1-x3 0 case_ignored
0.24.1 v0.24.1 0 leading_v_optional
v0.24.1+build.7 v0.24.1 0 build_metadata_ignored
v000.024.001 v0.24.1 0 zero-padded_numbers
v0.7.2.3 v0.7.2 1 4th_part_above_none
v0.7.2.3 v0.7.4 -1 4th_part_below_next_patch
v0.24.1-3-gabcdef1 v0.24.1 1 git_describe_above_its_base
v0.24.1 v0.24.1-3-gabcdef1 -1 base_below_git_describe
v0.24.1-3-gabcdef1 v0.24.2 ? git_describe_vs_newer_release
v0.24.1-3-gabcdef1 v0.24.1-3-gabcdef1 0 same_hash
v0.24.1-3-gabcdef1 v0.24.1-3-g1234567 ? other_hash
v0.24.1-0-gabcdef1 v0.24.1 0 distance_0_is_the_tag
v0.24.1-dirty v0.24.1 1 dirty_above_its_base
v0.24.1_dirty v0.24.2 ? dirty_vs_newer_release
v0.7.4-17 v0.7.4 ? bare_number_suffix
1.2 1.2.0 ? two_parts
garbage v0.24.1 ? unparsable_left
v0.24.1 garbage ? unparsable_right
v0.24.1-x3.1 v0.24.1 -1 not_-xN:_a_pre-release
v1234567.0.0 v0.0.1 ? number_too_long
TABLE
check "plain: v0.24.1" bash -c 'source "$1"; vg_is_plain v0.24.1' _ "$VC"
check "plain: v0.7.2.3" bash -c 'source "$1"; vg_is_plain v0.7.2.3' _ "$VC"
for v in v0.24.1-x3 v0.25.0-dev2 v0.25.0-rc1 v0.24.1-3-gabcdef1 v0.24.1-dirty; do
    check "not plain: $v" bash -c 'source "$1"; ! vg_is_plain "$2"' _ "$VC" "$v"
done

echo "== 21. older latest release -> kept (only forward)"
# The newest public release can be older than the installed build: a
# release withdrawn after servers took it, or a server pinned earlier.
PK3_NAME=vanguard_v000.018.000.pk3 release v0.18.0
start
check "server started" started
check "log: kept" has "auto-update: installed v0.19.0 is newer than the latest release v0.18.0 - kept"
check "v0.19.0 kept" grep -qx "pk3 v0.19.0" "$SRV/vanguard/vanguard_v000.019.000.pk3"
check "no update line" hasnt "auto-update: update"

echo "== 22. latest release that cannot be ordered -> kept"
# "v0.20.0.beta" passes the tag check but is no version vg_vercmp can
# order (a 4th part must be a number): not certain = no update.
PK3_NAME=vanguard_v000.020.000.beta.pk3 release v0.20.0.beta
start
check "server started" started
check "log: cannot tell" has "auto-update: cannot tell whether the latest release v0.20.0.beta is newer than the installed v0.19.0 - kept"
check "no update line" hasnt "auto-update: update"
check "v0.19.0 kept" grep -qx "pk3 v0.19.0" "$SRV/vanguard/vanguard_v000.019.000.pk3"

echo "== 23. installed build is not a plain public release -> never replaced"
# Such a build is installed on purpose (pinned, or by another egg). The
# public line must not swap it for the plain build at the next restart.
PK3_NAME=vanguard_v000.020.000.pk3 release v0.20.0
cp "$SRV/vanguard/.egg-installed" "$WORK/marker.before"
for v in v0.19.0-x3 v0.21.0-dev2 v0.20.0-rc1 v0.19.0-4-gabcdef1; do
    sed -i "s/^vanguard_version=.*/vanguard_version=$v/" "$SRV/vanguard/.egg-installed"
    start
    check "$v: server started" started
    check "$v: one neutral line" has "auto-update: installed $v is a non-public build; auto-update skipped (newest public: v0.20.0). Reinstall to switch to the public build."
    check "$v: no update line" hasnt "auto-update: update"
    check "$v: nothing downloaded" test ! -e "$SRV/vanguard/vanguard_v000.020.000.pk3"
    check "$v: marker unchanged" marker "vanguard_version=$v"
done
cp "$WORK/marker.before" "$SRV/vanguard/.egg-installed"
start
check "plain v0.19.0: server started" started
check "plain v0.19.0: updated as before" has "auto-update: update v0.19.0 -> v0.20.0"
check "plain v0.19.0: no skip line" hasnt "non-public build"
check "v0.20.0 installed" grep -qx "pk3 v0.20.0" "$SRV/vanguard/vanguard_v000.020.000.pk3"

# --- Own release line: a private repository, VG_REPO + VG_TOKEN ----------------
DEVAPI="$WWW/api/repos/vanguardmod/vanguard-dev/releases"
mkdir -p "$DEVAPI/tags" "$WWW/storage"
DEV_LIST=""
DEV_ID=1000

# devrelease TAG DRAFT PRERELEASE [ZIP]: add a release to the private
# repo's list (key order and nesting like the real API, newest first).
# ZIP=none publishes the release without a server.zip asset. Asset ids
# start at 1000; the storage file is the asset id.
devrelease() {
    local tag="$1" draft="$2" pre="$3" sha="" assets=""
    DEV_ID=$((DEV_ID + 1))
    if [ "${4:-}" != none ]; then
        mkzip "$tag" "$WWW/storage/$DEV_ID"
        sha="$(sha256sum "$WWW/storage/$DEV_ID" | cut -d' ' -f1)"
        assets="$(printf '{"url": "%s/api/repos/vanguardmod/vanguard-dev/releases/assets/%s", "id": %s, "name": "vanguard-%s-server.zip", "uploader": {"login": "x", "url": "%s/api/users/x"}, "size": 1, "digest": "sha256:%s", "browser_download_url": "https://github.com/x"}' \
            "$URL" "$DEV_ID" "$DEV_ID" "$tag" "$URL" "$sha")"
    fi
    # The pk3 asset comes first on purpose: its url must not be taken for
    # the server.zip's.
    assets="{\"url\": \"$URL/api/repos/vanguardmod/vanguard-dev/releases/assets/9$DEV_ID\", \"id\": 9$DEV_ID, \"name\": \"vanguard_$tag.pk3\", \"digest\": \"sha256:$(printf '0%.0s' $(seq 1 64))\", \"browser_download_url\": \"https://github.com/y\"}${assets:+, $assets}"
    local rel
    rel="{\"url\": \"$URL/api/repos/vanguardmod/vanguard-dev/releases/$DEV_ID\", \"assets_url\": \"$URL/api/repos/vanguardmod/vanguard-dev/releases/$DEV_ID/assets\", \"id\": $DEV_ID, \"author\": {\"login\": \"x\", \"id\": 1}, \"tag_name\": \"$tag\", \"name\": \"VanguardMod $tag\", \"draft\": $draft, \"immutable\": false, \"prerelease\": $pre, \"created_at\": \"2026-12-13T10:${DEV_ID: -2}:00Z\", \"assets\": [$assets], \"body\": \"notes: \\\"draft\\\": false, \\\"prerelease\\\": false, \\\"tag_name\\\": \\\"v9.9.9\\\"\"}"
    printf '%s\n' "$rel" > "$DEVAPI/tags/$tag"
    DEV_LIST="$rel${DEV_LIST:+,
$DEV_LIST}"
    printf '[\n%s\n]\n' "$DEV_LIST" > "$DEVAPI.json"
}
reqs()    { grep -qF -- "$1" "$WORK/req.log"; }
noreqs()  { ! grep -qF -- "$1" "$WORK/req.log"; }
devstart() { : > "$WORK/req.log"; start VG_REPO=vanguardmod/vanguard-dev VG_TOKEN="$TOKEN" "$@"; }

echo "== 24. VG_REPO: the highest published release of that repository"
# The installed build is v0.20.0 (case 23). dev2 is published AFTER dev10
# and the draft v0.30.0 is the highest tag: the order is by version
# (dev10 > dev2), never by date or text, and never a draft. A newer public
# release exists too and must not even be asked for.
PK3_NAME=vanguard_v000.099.000.pk3 release v0.99.0
PK3_NAME=vanguard_v000.021.000-dev10.pk3 devrelease v0.21.0-dev10 false true
DEV10_SHA="$(sha256sum "$WWW/storage/$DEV_ID" | cut -d' ' -f1)"
DEV10_ID="$DEV_ID"
PK3_NAME=vanguard_v000.021.000-dev2.pk3 devrelease v0.21.0-dev2 false true
devrelease v0.30.0 true false
devstart
check "server started" started
check "log: update v0.20.0 -> v0.21.0-dev10" has "auto-update: update v0.20.0 -> v0.21.0-dev10"
check "dev10 pk3 in vanguard/" grep -qx "pk3 v0.21.0-dev10" "$SRV/vanguard/vanguard_v000.021.000-dev10.pk3"
check "only one pk3 in vanguard/" test "$(find "$SRV/vanguard" -maxdepth 1 -name '*.pk3' | wc -l)" -eq 1
check "marker: vanguard_version=v0.21.0-dev10" marker "vanguard_version=v0.21.0-dev10"
check "marker: digest of the dev10 zip" marker "vanguard_digest=$DEV10_SHA"
check "list asked with the token" reqs "/api/repos/vanguardmod/vanguard-dev/releases?per_page=100 auth=yes accept=application/vnd.github+json"
check "release asked by tag" reqs "/api/repos/vanguardmod/vanguard-dev/releases/tags/v0.21.0-dev10 auth=yes"
check "server.zip asset (not the pk3) fetched as octet-stream" reqs "/api/repos/vanguardmod/vanguard-dev/releases/assets/$DEV10_ID auth=yes accept=application/octet-stream"
check "the token did not follow the redirect to the storage host" reqs "/storage/$DEV10_ID auth=no"
check "vanguardmod/vanguard-mod never asked" noreqs "/repos/vanguardmod/vanguard-mod/"
check "no draft considered" hasnt "v0.30.0"
check "token not in the console" hasnt "$TOKEN"
check "token not in the game server's environment" has "STUB-TOKEN=unset"
check "profile update still runs" has "auto-update: profile fun"

echo "== 25. VG_REPO: same build again -> up to date"
devstart
check "server started" started
check "mod up to date" has "auto-update: VanguardMod v0.21.0-dev10 is up to date"
check "no download" noreqs "/releases/assets/"

echo "== 26. VG_REPO, VG_PRERELEASE=0: only an older full release -> kept"
devrelease v0.19.0 false false
devstart VG_PRERELEASE=0
check "server started" started
check "log: kept" has "auto-update: installed v0.21.0-dev10 is newer than the newest release of vanguardmod/vanguard-dev v0.19.0 - kept"
check "no skip line on the own line" hasnt "non-public build"
check "dev10 kept" marker "vanguard_version=v0.21.0-dev10"

echo "== 27. VG_REPO: the release after the dev builds -> v0.21.0"
# sort -V put v0.21.0-dev10 above v0.21.0: a dev server never moved on.
PK3_NAME=vanguard_v000.021.000.pk3 devrelease v0.21.0 false false
devstart
check "server started" started
check "log: update v0.21.0-dev10 -> v0.21.0" has "auto-update: update v0.21.0-dev10 -> v0.21.0"
check "v0.21.0 pk3 in vanguard/" grep -qx "pk3 v0.21.0" "$SRV/vanguard/vanguard_v000.021.000.pk3"
check "dev10 pk3 moved out" test ! -e "$SRV/vanguard/vanguard_v000.021.000-dev10.pk3"
check "marker: vanguard_version=v0.21.0" marker "vanguard_version=v0.21.0"

echo "== 28. VG_REPO: token empty or wrong -> warning, nothing changes"
PK3_NAME=vanguard_v000.022.000-dev1.pk3 devrelease v0.22.0-dev1 false true
: > "$WORK/req.log"
start VG_REPO=vanguardmod/vanguard-dev VG_TOKEN=
check "empty: server started" started
check "empty: warning" has "WARNING: auto-update: VG_TOKEN is empty - cannot read vanguardmod/vanguard-dev; starting with the installed v0.21.0"
check "empty: no request to the repo" noreqs "/repos/vanguardmod/vanguard-dev/"
check "empty: vanguard-mod not asked either" noreqs "/repos/vanguardmod/vanguard-mod/"
: > "$WORK/req.log"
start VG_REPO=vanguardmod/vanguard-dev VG_TOKEN=github_pat_WRONG0123456789abcdefghij
check "wrong: server started" started
check "wrong: warning" has "WARNING: auto-update: could not list the releases of vanguardmod/vanguard-dev"
check "wrong: v0.21.0 kept" marker "vanguard_version=v0.21.0"
check "wrong: token not in the console" hasnt "github_pat_WRONG"

echo "== 29. VG_REPO: release without server.zip -> kept"
devrelease v0.22.0-dev2 false true none
devstart
check "server started" started
check "warning: no server.zip" has "WARNING: auto-update: release v0.22.0-dev2 of vanguardmod/vanguard-dev has no vanguard-v0.22.0-dev2-server.zip - keeping v0.21.0"
check "no download" noreqs "/releases/assets/"
check "v0.21.0 kept" marker "vanguard_version=v0.21.0"

echo "== 30. VG_REPO: no published release at all -> kept"
printf '[]\n' > "$DEVAPI.json"
devstart
check "server started" started
check "warning: none published" has "WARNING: auto-update: no published release in vanguardmod/vanguard-dev - starting with the installed v0.21.0"
check "v0.21.0 kept" marker "vanguard_version=v0.21.0"

echo
echo "auto-update tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
