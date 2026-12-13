#!/bin/bash
# =============================================================================
# bootstrap.sh: test the egg's installation bootstrap (egg-v1.3.1)
# -----------------------------------------------------------------------------
# Usage:
#   tests/bootstrap.sh
#
# Why: the panel stores the egg's install script in a MySQL TEXT column
# (65,535 bytes) and cuts longer scripts silently. egg-v1.2.0/1.3.0 carried
# the full ~70 KB installer and failed in the panel with "unexpected EOF"
# in step "profile". Since egg-v1.3.1 the egg carries egg/bootstrap.sh,
# which downloads the full installer (release asset install.sh), checks
# its SHA-256 and runs it. This test covers both halves: what the panel
# stores, and what the bootstrap does with good and bad downloads.
#
# The "release" is python3's http.server on 127.0.0.1 serving the installer
# that tools/build-egg.py --installer builds (the release workflow uploads
# the same bytes). VG_INSTALLER_URL points the bootstrap at it; the
# checksum stays the one baked into the egg.
#
# Cases:
#   1. panel storage      -> the egg's script is far below 65,535 bytes, cutting
#                            it at 65,535 bytes changes nothing, bash -n passes
#                            on exactly that text; the old layout (installer
#                            embedded) is cut and loses the installer's end,
#                            as in the panel, and validate-egg.py refuses it
#   2. real installer     -> downloaded, verified, executed: it writes the
#                            embedded vanguard-start.sh byte-identical, and an
#                            invalid SERVER_PROFILE stops it in ITS step
#                            "preparation" (proof that the installer, not the
#                            bootstrap, ran with the egg variables)
#   3. checksum mismatch  -> refused, nothing of it executed, exit 1,
#                            failure marker step=bootstrap
#   4. download error     -> 404: exit 1, clear message, marker
#   5. stub installer     -> exit code passed through (0 and 7), egg variables
#                            passed on, temporary copy removed
#   6. tool fallbacks     -> wget instead of curl, openssl instead of
#                            sha256sum, and a loud failure with neither
#   7. file:// URL        -> works (CI's smoke job uses it inside the real
#                            installer image)
# The full install through every step (incl. "profile") runs in CI's smoke
# job with the same bootstrap inside ghcr.io/parkervcp/installers:debian.
# =============================================================================

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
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
has()   { grep -qF -- "$1" "$WORK/out.txt"; }
hasnt() { ! grep -qF -- "$1" "$WORK/out.txt"; }
rc_is() { [ "$RC" -eq "$1" ]; }
sha()   { sha256sum "$1" | cut -d' ' -f1; }

# --- Fixtures --------------------------------------------------------------------
# The exact text the panel stores: the egg JSON's script string, no added
# newline (print(end="")), as bytes.
BOOT="$WORK/boot.sh"
python3 -c 'import json,sys; sys.stdout.write(json.load(open(sys.argv[1]))["scripts"]["installation"]["script"])' \
    "$ROOT/egg-vanguardmod.json" > "$BOOT"
WWW="$WORK/www"
mkdir -p "$WWW"
python3 "$ROOT/tools/build-egg.py" --installer "$WWW/install.sh" >/dev/null
EXPECTED_SHA="$(sed -n 's/^INSTALLER_SHA256="\([0-9a-f]*\)"$/\1/p' "$BOOT")"

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$WWW" >/dev/null 2>&1 &
HTTP_PID=$!
# Wait until the server answers: curl's own retry loop, no fixed sleep.
curl -fs --retry 30 --retry-connrefused -o /dev/null "http://127.0.0.1:$PORT/install.sh"
URL="http://127.0.0.1:$PORT"

# boot SCRIPT [VAR=VALUE...]: run a bootstrap like the panel would (clean
# environment plus the egg variables); output in $WORK/out.txt, exit in $RC.
# SRV is a fresh server directory per run; TMPDIR is watched for leftovers.
boot() {
    local script="$1"; shift
    SRV="$WORK/srv.$RANDOM"
    mkdir -p "$SRV" "$WORK/tmp"
    set +e
    env -i PATH="${TEST_PATH:-$PATH}" HOME="$WORK" TMPDIR="$WORK/tmp" SERVER_DIR="$SRV" "$@" \
        bash "$script" > "$WORK/out.txt" 2>&1
    RC=$?
    set -e
}
marker_step() { grep -qx "step=$1" "$SRV/.vg-install-failed"; }
tmp_empty() { [ -z "$(ls -A "$WORK/tmp")" ]; }

echo "== 1. what the panel stores"
size="$(wc -c < "$BOOT")"
echo "  egg install script: $size bytes, installer: $(wc -c < "$WWW/install.sh") bytes"
check "install script <= 16384 bytes (bootstrap budget)" [ "$size" -le 16384 ]
check "install script < 65535 bytes (MySQL TEXT)" [ "$size" -lt 65535 ]
head -c 65535 "$BOOT" > "$WORK/cut.sh"
check "cut at 65,535 bytes = unchanged" cmp -s "$BOOT" "$WORK/cut.sh"
check "bash -n on the stored text" bash -n "$WORK/cut.sh"
check "pins the installer's SHA-256" [ "$EXPECTED_SHA" = "$(sha "$WWW/install.sh")" ]
check "pins its own release" grep -q '^EGG_VERSION="'"$(cat "$ROOT/egg/VERSION")"'"$' "$BOOT"
# The pre-1.3.1 layout, rebuilt from today's installer: proves the test
# would have caught the bug.
head -c 65535 "$WWW/install.sh" > "$WORK/oldcut.sh"
check "old layout: installer is over the limit" [ "$(wc -c < "$WWW/install.sh")" -gt 65535 ]
# The cut must lose the installer's end. Whether `bash -n` also fails
# depends on where byte 65,535 lands: egg-v1.2.0/1.3.0 were cut inside a
# quoted string ("unexpected EOF"), but a cut at a line break or inside a
# plain word parses fine and the panel would RUN half the installer -
# just as broken. Since egg-v1.3.3 (bigger installer) the cut lands in a
# plain word, so the content-independent check is "the end is missing";
# the old "bash -n fails" check only held by chance of the cut position.
check "old layout: the cut text loses the installer's end" \
    bash -c '! cmp -s "$1" "$2" && ! grep -qxF -- "$(tail -n 1 "$2")" "$1"' _ "$WORK/oldcut.sh" "$WWW/install.sh"
python3 - "$ROOT/egg-vanguardmod.json" "$WWW/install.sh" "$WORK/old-egg.json" <<'EOF'
import json, sys
egg = json.load(open(sys.argv[1]))
egg["scripts"]["installation"]["script"] = open(sys.argv[2]).read()
json.dump(egg, open(sys.argv[3], "w"), indent=4, ensure_ascii=False)
EOF
python3 "$ROOT/tools/validate-egg.py" "$WORK/old-egg.json" > "$WORK/out.txt" 2>&1 && RC=0 || RC=$?
check "old layout: validate-egg.py refuses it" rc_is 1
check "old layout: names the TEXT limit" has "TEXT column holds 65535"
python3 "$ROOT/tools/validate-egg.py" > "$WORK/out.txt" 2>&1 && RC=0 || RC=$?
check "current egg: validate-egg.py accepts it" rc_is 0

echo "== 2. real installer: downloaded, verified, executed"
boot "$BOOT" VG_INSTALLER_URL="$URL/install.sh" SERVER_PROFILE=no-such-profile
check "installer verified" has "installer verified (sha256 $EXPECTED_SHA)"
check "installer ran (its own preparation step)" has "== preparation"
check "installer stopped on the bad profile" has "SERVER_PROFILE must be cup, fun, insanity or custom (got 'no-such-profile')"
check "exit 1" rc_is 1
check "marker names the installer's step" marker_step preparation
check "embedded vanguard-start.sh is intact" cmp -s "$ROOT/egg/vanguard-start.sh" "$SRV/vanguard-start.sh"
check "temporary copy removed" tmp_empty

echo "== 3. checksum mismatch"
# A tampered installer that would leave a canary if it ever ran.
{ cat "$WWW/install.sh"; echo "touch \"\$SERVER_DIR/CANARY\""; } > "$WWW/tampered.sh"
boot "$BOOT" VG_INSTALLER_URL="$URL/tampered.sh" SERVER_PROFILE=fun
check "refused" has "installer checksum mismatch (expected $EXPECTED_SHA, got $(sha "$WWW/tampered.sh"))"
check "nothing of it executed" bash -c '[ ! -e "$1/CANARY" ] && ! grep -q "== preparation" "$2"' _ "$SRV" "$WORK/out.txt"
check "exit 1" rc_is 1
check "FAILED in step bootstrap" has 'INSTALLATION FAILED in step "bootstrap"'
check "marker step=bootstrap" marker_step bootstrap
check "temporary copy removed" tmp_empty

echo "== 4. download error"
boot "$BOOT" VG_INSTALLER_URL="$URL/missing.sh"
check "exit 1" rc_is 1
check "names the URL" has "download of the installer failed: $URL/missing.sh"
check "marker step=bootstrap" marker_step bootstrap

echo "== 5. stub installer: exit code and environment"
# Same bootstrap, checksum swapped for the stub's (only way to run a stub
# through the real verification code).
stub() {
    printf '#!/bin/bash\necho "STUB profile=$SERVER_PROFILE"\nexit %s\n' "$1" > "$WWW/stub$1.sh"
    sed "s/^INSTALLER_SHA256=\".*\"$/INSTALLER_SHA256=\"$(sha "$WWW/stub$1.sh")\"/" "$BOOT" > "$WORK/boot-stub$1.sh"
}
stub 0
stub 7
boot "$WORK/boot-stub0.sh" VG_INSTALLER_URL="$URL/stub0.sh" SERVER_PROFILE=cup
check "exit 0 passed through" rc_is 0
check "egg variables reach the installer" has "STUB profile=cup"
check "no failure marker on success" bash -c '[ ! -e "$1/.vg-install-failed" ]' _ "$SRV"
check "temporary copy removed" tmp_empty
boot "$WORK/boot-stub7.sh" VG_INSTALLER_URL="$URL/stub7.sh" SERVER_PROFILE=cup
check "exit 7 passed through" rc_is 7
check "installer failure not relabelled as bootstrap" hasnt 'step "bootstrap"'

echo "== 6. tool fallbacks"
# toolbox NAME TOOL...: a PATH with only the given tools (plus what every
# run needs), to take curl or sha256sum away.
toolbox() {
    local dir="$WORK/bin-$1" t; shift
    mkdir -p "$dir"
    for t in bash mktemp date cut mkdir rm cat "$@"; do
        ln -sf "$(command -v "$t")" "$dir/$t"
    done
    echo "$dir"
}
if command -v wget >/dev/null 2>&1; then
    TEST_PATH="$(toolbox wget wget sha256sum)" boot "$WORK/boot-stub0.sh" VG_INSTALLER_URL="$URL/stub0.sh" SERVER_PROFILE=fun
    check "wget instead of curl" bash -c '[ "$1" -eq 0 ] && grep -q "STUB profile=fun" "$2"' _ "$RC" "$WORK/out.txt"
else
    echo "  [skip] wget not installed"
fi
if command -v openssl >/dev/null 2>&1; then
    TEST_PATH="$(toolbox openssl curl openssl)" boot "$WORK/boot-stub0.sh" VG_INSTALLER_URL="$URL/stub0.sh" SERVER_PROFILE=fun
    check "openssl instead of sha256sum" bash -c '[ "$1" -eq 0 ] && grep -q "STUB profile=fun" "$2"' _ "$RC" "$WORK/out.txt"
fi
TEST_PATH="$(toolbox nofetch sha256sum)" boot "$WORK/boot-stub0.sh" VG_INSTALLER_URL="$URL/stub0.sh"
check "no curl/wget/apt-get: exit 1" rc_is 1
check "no curl/wget/apt-get: says so" has "neither curl nor wget is available"
TEST_PATH="$(toolbox nosha curl)" boot "$WORK/boot-stub0.sh" VG_INSTALLER_URL="$URL/stub0.sh"
check "no SHA-256 tool: exit 1, not run unverified" bash -c '[ "$1" -eq 1 ] && ! grep -q STUB "$2"' _ "$RC" "$WORK/out.txt"

echo "== 7. file:// URL (CI smoke)"
boot "$WORK/boot-stub0.sh" VG_INSTALLER_URL="file://$WWW/stub0.sh" SERVER_PROFILE=insanity
check "file:// works" bash -c '[ "$1" -eq 0 ] && grep -q "STUB profile=insanity" "$2"' _ "$RC" "$WORK/out.txt"

echo
echo "bootstrap tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
