#!/bin/bash
# =============================================================================
# VanguardMod Pterodactyl egg: installation bootstrap (egg-v@@EGG_VERSION@@)
# -----------------------------------------------------------------------------
# This is the script the panel stores and runs on "Reinstall Server". It
# only downloads the real installer (install.sh, a release asset of the same
# egg release), checks its SHA-256 and runs it.
#
# Why not the whole installer in the egg: the panel keeps the install script
# in a MySQL TEXT column (eggs.script_install), at most 65,535 bytes, and
# cuts anything longer WITHOUT an error. egg-v1.2.0 (67,502 bytes) and
# egg-v1.3.0 (70,738 bytes) were cut mid-line and failed with
# "unexpected EOF while looking for matching `"'" in step "profile". This
# bootstrap stays a few KB, so the installer can grow freely.
#
# Trust: the URL names the exact egg tag and the expected SHA-256 is written
# into this script by tools/build-egg.py from the same sources the release
# publishes. A different file (edited release asset, proxy, truncated
# download) is refused before a single line of it runs.
#
# Source of truth: egg/bootstrap.sh in github.com/vanguardmod/vanguard-egg;
# tools/build-egg.py fills in the version and the checksum below.
# =============================================================================

set -euo pipefail

EGG_VERSION="@@EGG_VERSION@@"
INSTALLER_SHA256="@@INSTALLER_SHA256@@"
# Pinned to the egg's own release; "latest" would mix an old bootstrap with
# a newer installer (and a different checksum).
INSTALLER_URL="https://github.com/vanguardmod/vanguard-egg/releases/download/egg-v${EGG_VERSION}/install.sh"
# Test hook (tests/bootstrap.sh, CI): another source for the same file.
# Safe because the checksum above is still enforced; the panel only passes
# egg variables, and this is none.
INSTALLER_URL="${VG_INSTALLER_URL:-$INSTALLER_URL}"

SERVER_DIR="${SERVER_DIR:-/mnt/server}"
UA="vanguardmod-pterodactyl-installer (+https://github.com/vanguardmod/vanguard-egg)"

# fail MESSAGE: report loudly and leave the failure marker that
# vanguard-start.sh (and the image's entrypoint) turn into a "reinstall"
# hint; Wings does not mark a non-zero install exit as failed by itself.
fail() {
    printf '[vanguard-install] ERROR: %s\n' "$1" >&2
    mkdir -p "$SERVER_DIR" 2>/dev/null || true
    printf 'exit=1\nstep=bootstrap\ntime=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        > "$SERVER_DIR/.vg-install-failed" 2>/dev/null || true
    printf '[vanguard-install] INSTALLATION FAILED in step "bootstrap" (exit 1). The server will not start; fix the cause above and use Settings -> Reinstall Server.\n' >&2
    exit 1
}

printf '[vanguard-install] == bootstrap (egg v%s)\n' "$EGG_VERSION"

# /tmp is a small noexec tmpfs under Wings; fine for a ~100 KB script run
# as "bash FILE" (noexec only blocks ./FILE).
TMP="$(mktemp "${TMPDIR:-/tmp}/vg-installer.XXXXXX")" || fail "cannot create a temporary file"
trap 'rm -f "$TMP"' EXIT

# Download: the parkervcp installer image has curl; wget and a last-resort
# apt-get cover hosts that point the egg at another Debian-based image.
if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1 \
    && command -v apt-get >/dev/null 2>&1; then
    apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl ca-certificates >/dev/null \
        || fail "neither curl nor wget available and installing curl failed"
fi
if command -v curl >/dev/null 2>&1; then
    curl -sSL --fail --retry 3 --retry-delay 2 --connect-timeout 20 --max-time 300 \
        -A "$UA" -o "$TMP" "$INSTALLER_URL" \
        || fail "download of the installer failed: $INSTALLER_URL"
elif command -v wget >/dev/null 2>&1; then
    wget -q --tries=3 --timeout=60 -U "$UA" -O "$TMP" "$INSTALLER_URL" \
        || fail "download of the installer failed: $INSTALLER_URL"
else
    fail "neither curl nor wget is available in the installer image"
fi

# Checksum: sha256sum (coreutils, in the parkervcp image), else shasum or
# openssl. No tool = no install: running an unverified script is worse.
if command -v sha256sum >/dev/null 2>&1; then
    got="$(sha256sum "$TMP" | cut -d' ' -f1)"
elif command -v shasum >/dev/null 2>&1; then
    got="$(shasum -a 256 "$TMP" | cut -d' ' -f1)"
elif command -v openssl >/dev/null 2>&1; then
    got="$(openssl dgst -sha256 -r "$TMP" | cut -d' ' -f1)"
else
    fail "no SHA-256 tool (sha256sum, shasum or openssl) in the installer image"
fi
[ "$got" = "$INSTALLER_SHA256" ] \
    || fail "installer checksum mismatch (expected $INSTALLER_SHA256, got $got) from $INSTALLER_URL"
printf '[vanguard-install] installer verified (sha256 %s)\n' "$got"

# Run it; it inherits every egg variable from the environment and reports
# its own failures (step name, failure marker). Not exec: the EXIT trap
# above removes the temporary copy afterwards.
bash "$TMP"
