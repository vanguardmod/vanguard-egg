#!/bin/bash
# =============================================================================
# autoupdate.sh: test the auto-update part of egg/vanguard-start.sh (v1.1.0)
# -----------------------------------------------------------------------------
# Usage:
#   tests/autoupdate.sh [START_SCRIPT]      default: egg/vanguard-start.sh
#
# Like tests/fastdl.sh: a stub etlded proves that the start went on, and a
# local python3 http.server plays GitHub. The start script's test hooks
# VG_UPDATE_API / VG_UPDATE_GITHUB / VG_UPDATE_CODELOAD point at it:
#   <URL>/api/repos/vanguardmod/vanguard-mod/releases/latest       release JSON
#   <URL>/gh/vanguardmod/vanguard-mod/releases/download/<tag>/...  server ZIP
#   <URL>/api/repos/vanguardmod/vanguard-tools/commits/main      commit sha
#   <URL>/codeload/vanguardmod/vanguard-tools/tar.gz/<sha>       profile tarball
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
    local tag="$1" d="$WORK/build-$1" zipdir
    zipdir="$WWW/gh/vanguardmod/vanguard-mod/releases/download/$tag"
    rm -rf "$d"
    mkdir -p "$d/vanguard/omni-bot/et/user" "$d/manual" "$zipdir"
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
z.close()' "$zipdir/vanguard-$tag-server.zip")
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
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$WWW" >/dev/null 2>&1 &
HTTP_PID=$!
for _ in $(seq 1 50); do curl -fs "http://127.0.0.1:$PORT/" >/dev/null 2>&1 && break; sleep 0.1; done
URL="http://127.0.0.1:$PORT"

# --- Fixture: a server with v0.1.0 installed ----------------------------------------
SRV="$WORK/srv"
mkdir -p "$SRV/vanguard/omni-bot/et/user" "$SRV/vanguard/omni-bot/et/logs" "$SRV/vanguard/maps" "$SRV/etmain"
cp "$START" "$SRV/vanguard-start.sh"
printf '#!/bin/sh\necho "STUB-ETLDED $*"\n' > "$SRV/etlded"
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

echo
echo "auto-update tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
