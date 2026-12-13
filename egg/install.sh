#!/bin/bash
# =============================================================================
# VanguardMod Pterodactyl egg: installation script
# -----------------------------------------------------------------------------
# Pterodactyl runs this script once when a server is created and again on
# every "Reinstall Server". It runs as root inside the installer container
# (ghcr.io/parkervcp/installers:debian) with the server's files mounted at
# /mnt/server and every egg variable available as an environment variable.
#
# What it does, in order:
#   1. resolve the ETLegacy version (ETL_VERSION, "latest" by default) and
#      install the dedicated server binary as ./etlded
#   2. download the retail ET assets pak0-2.pk3 once (checksum-verified)
#   3. resolve the VanguardMod version (VG_VERSION, "latest" by default) and
#      install the server zip into ./vanguard
#   4. install the config files of the chosen SERVER_PROFILE
#      (cup | fun | insanity from vanguardmod/vanguard-tools, or custom)
#   5. write ./vanguard-start.sh, the script the egg's startup line runs
#
# Reinstall = update. What belongs to the package (engine, mod modules, the
# profile files) is replaced; what belongs to the admin (vanguard/local.cfg,
# the whole config set in "custom" mode, vg_admin.db, vanguardmod/, logs,
# custom maps in etmain/) is never touched. See README.md "Updating".
#
# Secrets: this script never writes a password anywhere. The rcon/server
# passwords come from egg variables at every start (vanguard-start.sh).
#
# Source of truth: egg/install.sh in github.com/vanguardmod/vanguard-egg.
# tools/build-egg.py fills in egg/vanguard-start.sh (at the start-script
# marker in step 0) and the egg version, and the release publishes the
# result as the asset "install.sh" of egg-vX.Y.Z. Since egg-v1.3.1 the egg
# itself only carries egg/bootstrap.sh, which downloads this file, checks
# its SHA-256 and runs it: the panel cuts install scripts above 65,535
# bytes (MySQL TEXT), and this one is larger. Edit the files, not the JSON.
# =============================================================================

# -e: stop at the first failing command, so a broken download never leaves a
# half-installed server that "starts" with missing files.
# -u: an unset variable is a bug, not an empty string.
# -o pipefail: a failing curl inside a pipe fails the pipe.
set -euo pipefail

# --- Inputs ------------------------------------------------------------------
# SERVER_DIR is /mnt/server inside Pterodactyl. It is overridable only so the
# CI job and local tests can run this exact script against a temp directory.
SERVER_DIR="${SERVER_DIR:-/mnt/server}"

# Egg variables (defaults mirror the egg so the script also runs standalone).
ETL_VERSION="${ETL_VERSION:-latest}"
VG_VERSION="${VG_VERSION:-latest}"
SERVER_PROFILE="${SERVER_PROFILE:-fun}"
ETL_ARCH="${ETL_ARCH:-auto}"
# Admin escape hatch: a direct URL to an etlegacy-vX.Y.Z-<arch>.tar.gz. Used
# instead of parsing etlegacy.com, e.g. when the site changes its download
# page. No checksum is published for an arbitrary URL, so only the archive
# format is checked.
ETL_DOWNLOAD_URL="${ETL_DOWNLOAD_URL:-}"

# Where the official profiles live. PROFILE_REF is a git ref of
# vanguardmod/vanguard-tools (branch, tag or commit); "main" follows the
# latest published profiles. Kept as hidden egg variables so a host can
# pin the profiles or point to a fork without editing this script.
PROFILE_REPO="${PROFILE_REPO:-vanguardmod/vanguard-tools}"
PROFILE_REF="${PROFILE_REF:-main}"

# Fallback ETLegacy version when neither etlegacy.com nor the GitHub API
# answers (rate limit, outage). Bump it together with the CI matrix when
# a new ETLegacy release has been verified.
ETL_FALLBACK_VERSION="2.86.2"

# Identify ourselves honestly; etlegacy.com rejects some generic clients.
UA="vanguardmod-pterodactyl-installer (+https://github.com/vanguardmod/vanguard-egg)"

# Retail Wolfenstein: Enemy Territory 2.60b assets. They never change, so
# fixed SHA-256 sums detect truncated or tampered downloads and let a
# reinstall skip the 260 MB download when the files are already intact.
declare -A PAK_SHA256=(
    [pak0]="712966b20e06523fe81419516500e499c86b2b4fec823856ddbd333fcb3d26e5"
    [pak1]="5610fd749024405b4425a7ce6397e58187b941d22092ef11d4844b427df53e5d"
    [pak2]="a48ab749a1a12ab4d9137286b1f23d642c29da59845b2bafc8f64e052cf06f3e"
)

# Scratch space for downloads and extraction, INSIDE the server volume.
# Never /tmp: Wings runs the installer with a small tmpfs at /tmp
# (docker.tmpfs_size, 100 MB by default), and the ETLegacy archive alone is
# ~90 MB packed. egg-v1.0.1 extracted there and failed with "No space left
# on device" on the first real panel. The volume has the server's disk
# quota, which the installation has to fit into anyway.
WORK="$SERVER_DIR/.vg-install"

# Failure marker: written at the start, removed only after the final
# verification succeeded. Wings does not mark an installation as failed
# when the script exits non-zero, so vanguard-start.sh (and the image's
# entrypoint) look for this file and tell the admin to reinstall instead
# of crash-looping with a cryptic error.
FAIL_MARK="$SERVER_DIR/.vg-install-failed"
STEP="start"

# on_exit: runs on every exit path. Frees the scratch space first (a full
# disk is a likely reason to be here), then records the failure.
on_exit() {
    local rc=$?
    rm -rf "$WORK"
    if [ "$rc" -ne 0 ]; then
        printf 'exit=%s\nstep=%s\ntime=%s\n' "$rc" "$STEP" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
            > "$FAIL_MARK" 2>/dev/null || true
        printf '[vanguard-install] INSTALLATION FAILED in step "%s" (exit %s). The server will not start; fix the cause above and use Settings -> Reinstall Server.\n' \
            "$STEP" "$rc" >&2
    fi
    exit "$rc"
}
trap on_exit EXIT

# step NAME: name the current step for the failure report.
step() { STEP="$1"; log "== $1"; }

# --- Helpers -----------------------------------------------------------------

# log: one consistent prefix makes the installer output easy to scan in the
# panel's install log.
log() { printf '[vanguard-install] %s\n' "$*"; }

# die: print the reason and stop; the panel marks the install as failed.
die() { printf '[vanguard-install] ERROR: %s\n' "$*" >&2; exit 1; }

# fetch URL FILE: download with retries. --fail turns HTTP errors into a
# non-zero exit instead of saving an HTML error page as the "archive".
fetch() {
    curl -sSL --fail --retry 3 --retry-delay 2 --connect-timeout 20 \
        --max-time 900 -A "$UA" -o "$2" "$1"
}

# fetch_text URL: like fetch, to stdout, for small API/HTML responses.
fetch_text() {
    curl -sSL --fail --retry 2 --retry-delay 2 --connect-timeout 20 \
        --max-time 60 -A "$UA" "$1"
}

# omnibot_prepare PKG: decide what happens to vanguard/omni-bot before the
# unpacked package (PKG = its vanguard/ directory) is copied over
# ./vanguard. Two cases:
#   * the package carries a COMPLETE Omni-bot runtime (the bot library
#     this server's qagame loads, omnibot_et.<arch>.so, plus
#     global_scripts/ and et/): the installed runtime and scripts are
#     removed, keeping et/user/ (bot settings) and et/logs/, which
#     vanguard-start.sh or the admin own; the copy then brings the new one.
#   * otherwise the installed omni-bot/ is KEPT as it is, the package's
#     partial omni-bot/ (if any) is dropped so nothing half is merged into
#     it, and the install log says so with a WARNING.
# Why: the eggs used to wipe omni-bot/ unconditionally and rely on the
# package to bring a new one. The VanguardMod dev builds v0.25.0-dev2 and
# -dev3 were published without omni-bot/, and a Reinstall deleted the
# bots ("Omni-bot: Looking for .../omnibot_et.x86_64.so, not found").
# Keeping a working older runtime is better than none: the bot interface
# changes rarely, and the next complete release replaces it. A missing
# runtime never fails the install (servers without bots, e.g. the cup
# profile, do not need it); the verification summary shows a WARN line.
# Always returns 0.
omnibot_prepare() {
    local pkg="$1/omni-bot" lib="omnibot_et.${ETL_ARCH}.so" missing=""
    [ -f "$pkg/$lib" ] || missing="$missing omni-bot/$lib"
    [ -d "$pkg/global_scripts" ] || missing="$missing omni-bot/global_scripts/"
    [ -d "$pkg/et" ] || missing="$missing omni-bot/et/"
    if [ -z "$missing" ]; then
        if [ -d vanguard/omni-bot ]; then
            find vanguard/omni-bot -mindepth 1 -maxdepth 1 ! -name et -exec rm -rf {} +
            if [ -d vanguard/omni-bot/et ]; then
                find vanguard/omni-bot/et -mindepth 1 -maxdepth 1 ! -name user ! -name logs -exec rm -rf {} +
            fi
        fi
        log "Omni-bot: installing the runtime from the package ($lib)"
        return 0
    fi
    log "WARNING: the VanguardMod ${VG_TAG} server zip has no complete Omni-bot runtime (missing:${missing})."
    rm -rf "$pkg"
    if [ -f "vanguard/omni-bot/$lib" ]; then
        log "WARNING: keeping the Omni-bot runtime already installed in vanguard/omni-bot/ - bots keep working, but it may be older than this VanguardMod build. Reinstall again once a release with Omni-bot is published."
    else
        log "WARNING: no Omni-bot runtime is installed either - bots will NOT load (server log: \"Unable to Initialize Omni-Bot\"). Reinstall once a release with Omni-bot is published."
    fi
    return 0
}

# ensure_tools: the parkervcp installer image ships curl/unzip/tar, but a
# host may point the egg at another installer image. Install what is
# missing instead of failing late with "command not found".
ensure_tools() {
    local missing=()
    local t
    for t in curl unzip tar gzip sha256sum sed grep; do
        command -v "$t" >/dev/null 2>&1 || missing+=("$t")
    done
    if [ "${#missing[@]}" -gt 0 ]; then
        log "installing missing tools: ${missing[*]}"
        # coreutils provides sha256sum; the others are named like the tool.
        apt-get update -qq
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
            curl unzip tar gzip coreutils sed grep ca-certificates >/dev/null
    fi
}

# --- 0. Preparation ----------------------------------------------------------
step "preparation"
ensure_tools
mkdir -p "$SERVER_DIR"
cd "$SERVER_DIR"
rm -rf "$WORK"
mkdir -p "$WORK"
printf 'step=running\n' > "$FAIL_MARK"

# The start script is written FIRST, before any download: if a later step
# fails, the startup line still finds ./vanguard-start.sh, which sees the
# failure marker and prints a clear "reinstall" hint (egg-v1.0.1 wrote it
# last, so a failed install ended in "./vanguard-start.sh: No such file").
# Package-owned, rewritten on every install; source egg/vanguard-start.sh.
cat > vanguard-start.sh <<'VANGUARD_START_SH_EOF'
@@VANGUARD_START_SH@@
VANGUARD_START_SH_EOF
chmod 0755 vanguard-start.sh

# Validate the profile early: a typo must not wipe or skip configs.
case "$SERVER_PROFILE" in
    cup|fun|insanity|custom) ;;
    *) die "SERVER_PROFILE must be cup, fun, insanity or custom (got '$SERVER_PROFILE')" ;;
esac

# Map the requested architecture to ETLegacy's archive naming. "auto" uses
# the machine the installer runs on, which is the node's architecture.
if [ "$ETL_ARCH" = "auto" ]; then
    ETL_ARCH="$(uname -m)"
fi
case "$ETL_ARCH" in
    x86_64|amd64)  ETL_ARCH="x86_64" ;;
    aarch64|arm64) ETL_ARCH="aarch64" ;;
    *) die "unsupported architecture '$ETL_ARCH' (supported: x86_64, aarch64)" ;;
esac

log "profile=$SERVER_PROFILE etl=$ETL_VERSION vanguard=$VG_VERSION arch=$ETL_ARCH"

# --- 1. ETLegacy -------------------------------------------------------------

# resolve_etl_latest: print the newest stable ETLegacy version (X.Y.Z).
# 1st source: the etlegacy.com download page, which is what players see and
#             only lists versions that have binaries.
# 2nd source: the git tags of etlegacy/etlegacy (the project publishes no
#             GitHub "releases", only tags); highest vX.Y.Z by version sort.
# Last resort: the pinned ETL_FALLBACK_VERSION.
resolve_etl_latest() {
    local v=""
    v="$(fetch_text "https://www.etlegacy.com/download" 2>/dev/null \
        | grep -oE "etlegacy-v[0-9]+\.[0-9]+\.[0-9]+-${ETL_ARCH}\.tar\.gz" \
        | head -n1 | sed -E 's/^etlegacy-v([0-9.]+)-.*/\1/')" || true
    if [ -z "$v" ]; then
        v="$(fetch_text "https://api.github.com/repos/etlegacy/etlegacy/tags?per_page=100" 2>/dev/null \
            | grep -oE '"name": *"v[0-9]+\.[0-9]+\.[0-9]+"' \
            | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sort -V | tail -n1)" || true
    fi
    if [ -z "$v" ]; then
        log "could not resolve the latest ETLegacy version, using pinned $ETL_FALLBACK_VERSION" >&2
        v="$ETL_FALLBACK_VERSION"
    fi
    printf '%s\n' "$v"
}

# etl_download VERSION FILE: download etlegacy-vVERSION-ARCH.tar.gz.
# etlegacy.com has one release page per version (/download/release/2862 for
# 2.86.2). The archive link sits in a data-href next to title="<filename>";
# the page also lists the SHA-256, which we verify when present.
etl_download() {
    local ver="$1" out="$2"
    local name="etlegacy-v${ver}-${ETL_ARCH}.tar.gz"
    local page flat url sha
    page="$(fetch_text "https://www.etlegacy.com/download/release/${ver//./}")" \
        || die "ETLegacy release page for $ver not found (check ETL_VERSION; list: https://www.etlegacy.com/download/release/list)"
    # Put the whole page on one line, then one tag per line, so attributes
    # spread over several lines stay together.
    flat="$(printf '%s' "$page" | tr '\r\n\t' '   ' | sed 's/</\n</g')"
    url="$(printf '%s\n' "$flat" | grep -F "title=\"$name\"" \
        | grep -oE 'data-href="https://www\.etlegacy\.com/download/file/[0-9]+"' \
        | head -n1 | sed -E 's/^data-href="(.*)"$/\1/')" || true
    [ -n "$url" ] || die "no $name on the ETLegacy $ver release page (no $ETL_ARCH build of this version?)"
    log "downloading $name"
    fetch "$url" "$out" || die "download of $name failed ($url)"
    # The checksum block reads: <dd>NAME · N downloads</dd> ... SHA-256 <dd>HEX</dd>.
    # Take the first 64-hex value after the line that names our file.
    sha="$(printf '%s\n' "$page" | grep -A8 -F "<dd>$name" \
        | grep -oE '\b[0-9a-f]{64}\b' | head -n1)" || true
    if [ -n "$sha" ]; then
        echo "$sha  $out" | sha256sum -c --quiet - || die "SHA-256 mismatch for $name"
        log "checksum OK ($name)"
    else
        log "no SHA-256 published for $name, skipping verification"
    fi
}

if [ "$ETL_VERSION" = "latest" ]; then
    ETL_RESOLVED="$(resolve_etl_latest)"
else
    # Accept "2.86.2" and "v2.86.2".
    ETL_RESOLVED="${ETL_VERSION#v}"
fi
# The panel rule only allows [A-Za-z0-9.-]; the exact format is checked
# here (a "|" alternation cannot be used in a Pterodactyl rule string).
printf '%s' "$ETL_RESOLVED" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' \
    || die "ETL_VERSION must be latest or X.Y.Z (got '$ETL_VERSION')"
log "ETLegacy version: $ETL_RESOLVED"

step "etlegacy"
if [ -n "$ETL_DOWNLOAD_URL" ]; then
    log "downloading ETLegacy from ETL_DOWNLOAD_URL (override)"
    fetch "$ETL_DOWNLOAD_URL" "$WORK/etl.tar.gz" || die "download from ETL_DOWNLOAD_URL failed"
    gzip -t "$WORK/etl.tar.gz" 2>/dev/null || die "ETL_DOWNLOAD_URL did not return a .tar.gz archive"
else
    etl_download "$ETL_RESOLVED" "$WORK/etl.tar.gz"
fi
mkdir -p "$WORK/etl"
# Extract only what a dedicated VanguardMod server uses: the etlded binary,
# the stock etmain configs and the licences. Skipped: the client (etl.*,
# renderer), desktop/man files and ETLegacy's own "legacy" mod with its
# omni-bot copy (VanguardMod ships its own). That is ~10 MB instead of
# ~200 MB unpacked. A tar error (disk full) stops the install via set -e.
tar xzf "$WORK/etl.tar.gz" -C "$WORK/etl" --strip-components=1 --wildcards \
    "*/etlded.${ETL_ARCH}" '*/etmain/*' '*/licenses/*' \
    || die "extracting the ETLegacy archive failed (disk full? the server needs about 1 GB free during installation)"

# Replace the engine: remove the previous binaries first so an old binary
# can never survive next to a new one. The archive's client (etl.*), the
# renderer and desktop files are not needed on a dedicated server and only
# cost disk space, so they are not copied.
rm -f etlded etlded.* etlded_bot.*
[ -f "$WORK/etl/etlded.${ETL_ARCH}" ] || die "etlded.${ETL_ARCH} missing in the ETLegacy archive"
install -m 0755 "$WORK/etl/etlded.${ETL_ARCH}" ./etlded
# ETLegacy's own "legacy" mod is no longer installed (not used by a
# VanguardMod server); remove the copy egg-v1.0.0/1.0.1 put here.
rm -rf legacy
mkdir -p etmain
cp -a "$WORK/etl/etmain/." ./etmain/
mkdir -p licenses
cp -a "$WORK/etl/licenses/." ./licenses/ 2>/dev/null || true
rm -rf "$WORK/etl" "$WORK/etl.tar.gz"

# --- 2. Retail ET assets (pak0-2) -------------------------------------------
step "paks"
# Same mirror ETLegacy's own installer uses. Skipped when the file on disk
# already matches the checksum (fast reinstalls).
for pak in pak0 pak1 pak2; do
    f="etmain/${pak}.pk3"
    if [ -f "$f" ] && echo "${PAK_SHA256[$pak]}  $f" | sha256sum -c --quiet - 2>/dev/null; then
        log "$pak.pk3 present and verified"
        continue
    fi
    log "downloading $pak.pk3"
    fetch "https://mirror.etlegacy.com/etmain/${pak}.pk3" "$WORK/${pak}.pk3" \
        || die "download of $pak.pk3 failed"
    echo "${PAK_SHA256[$pak]}  $WORK/${pak}.pk3" | sha256sum -c --quiet - \
        || die "SHA-256 mismatch for $pak.pk3"
    mv "$WORK/${pak}.pk3" "$f"
done

# GeoIP country database (player flags, country in logs). Optional: ETLegacy
# runs without it and only logs "GeoIP: Error opening database". Refreshed
# on every install because the mirror updates it; a failed download keeps
# the old copy and does not fail the install.
if fetch "https://mirror.etlegacy.com/geoip/GeoIP.dat.gz" "$WORK/GeoIP.dat.gz" \
    && gzip -t "$WORK/GeoIP.dat.gz" 2>/dev/null; then
    gzip -dc "$WORK/GeoIP.dat.gz" > etmain/GeoIP.dat
    log "GeoIP.dat updated"
else
    log "GeoIP.dat download failed, continuing without (optional)"
fi
rm -f "$WORK/GeoIP.dat.gz"

# --- 3. VanguardMod ----------------------------------------------------------
step "vanguardmod"
# GitHub's /releases/latest skips drafts and pre-releases, which is what a
# server should run. A pinned VG_VERSION (0.13.1 or v0.13.1) selects that tag.
if [ "$VG_VERSION" = "latest" ]; then
    VG_TAG="$(fetch_text "https://api.github.com/repos/vanguardmod/vanguard-mod/releases/latest" \
        | grep -oE '"tag_name": *"[^"]+"' | head -n1 | sed -E 's/.*"([^"]+)"$/\1/')" \
        || true
    # Without the API (rate limit), the /latest redirect still names the tag.
    if [ -z "$VG_TAG" ]; then
        VG_TAG="$(curl -sSI -A "$UA" https://github.com/vanguardmod/vanguard-mod/releases/latest \
            | grep -i '^location:' | sed -E 's#.*/tag/([^[:space:]]+).*#\1#')" || true
    fi
    [ -n "$VG_TAG" ] || die "could not resolve the latest VanguardMod release"
else
    VG_TAG="v${VG_VERSION#v}"
fi
# Same format check as for ETL_VERSION; pre-release suffixes (-rc1) allowed.
printf '%s' "$VG_TAG" | grep -qE '^v[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.]+)?$' \
    || die "VG_VERSION must be latest or X.Y.Z (got '$VG_VERSION')"
log "VanguardMod version: $VG_TAG"

fetch "https://github.com/vanguardmod/vanguard-mod/releases/download/${VG_TAG}/vanguard-${VG_TAG}-server.zip" \
    "$WORK/vanguard.zip" || die "download of vanguard-${VG_TAG}-server.zip failed (does release $VG_TAG exist?)"
# The server.zip's SHA-256, recorded in the marker below. vanguard-start.sh
# compares it to the digest GitHub publishes for the asset, so a release that
# is re-cut IN PLACE under the same tag (e.g. the v0.24.1 pk3 rebuilt as a
# multi-platform pk3) is detected and refreshed - a version-only check keeps
# the stale pk3, and a pk3 that no longer matches what clients pull from
# FastDL/the release traps them in an endless re-download. This equals the
# asset's GitHub "digest", so the two are directly comparable.
VG_DIGEST="$(sha256sum "$WORK/vanguard.zip" | cut -d' ' -f1)"
# Only vanguard/ is game data. The archive's manual/ (two ~40 MB PDFs) and
# licence texts are skipped; the licence files go next to the mod below.
mkdir -p "$WORK/vg"
unzip -q "$WORK/vanguard.zip" 'vanguard/*' -d "$WORK/vg" \
    || die "extracting vanguard-${VG_TAG}-server.zip failed (disk full?)"
[ -f "$WORK/vg/vanguard/description.txt" ] || die "vanguard-${VG_TAG}-server.zip has no vanguard/ directory"
# Licence texts: optional (unzip exits non-zero if one is ever renamed;
# that must not fail the install).
unzip -q "$WORK/vanguard.zip" LICENSE COPYING.txt NOTICE COPYRIGHT -d "$WORK/vg" 2>/dev/null || true

mkdir -p vanguard
# Package-owned mod files are replaced, never merged: an old
# vanguard_v*.pk3 left behind would be offered to clients next to the new
# one, and stale qagame/tvgame modules could be loaded by mistake.
# zzz_vanguard_modules_<tag>.pk3 (added to a release by the macOS
# backfill) belongs to that release too and must go with it.
rm -f vanguard/vanguard_v*.pk3 vanguard/zzz_vanguard_modules_*.pk3 vanguard/qagame* vanguard/tvgame* \
      vanguard/cgame* vanguard/ui.* vanguard/ui_* vanguard/description.txt
# Omni-bot: replace the runtime and scripts (keeping et/user/ and et/logs/)
# ONLY when the package brings a complete runtime; otherwise keep the
# installed one and warn. See omnibot_prepare for why.
omnibot_prepare "$WORK/vg/vanguard"
cp -a "$WORK/vg/vanguard/." ./vanguard/
mkdir -p licenses/vanguard
for f in LICENSE COPYING.txt NOTICE COPYRIGHT; do
    # if/fi, not "[ ] && cp": under set -e a false test as the loop's last
    # command would end the whole script.
    if [ -f "$WORK/vg/$f" ]; then cp -a "$WORK/vg/$f" licenses/vanguard/; fi
done
rm -rf "$WORK/vg" "$WORK/vanguard.zip"

# --- 4. Server profile -------------------------------------------------------
step "profile"
# Layout in vanguardmod/vanguard-tools (official-servers/):
#   instances/<profile>/server.cfg     entry point, chains the files below
#   instances/<profile>/profile.cfg    generated from the config-builder
#                                      profile official-<profile>.yaml
#   instances/<profile>/mapcycle.cfg   rotation, ends with "vstr d1"
#   instances/<profile>/omni-bot.cfg   bot settings (fun, insanity)
#   instances/<profile>/maps/*.vgfun   per-map fun settings (insanity)
#   common/local.cfg                   empty admin override file
#   instances/<profile>/secrets.cfg    NOT used here: the egg writes its own
#                                      secrets.cfg from panel variables at
#                                      every start (vanguard-start.sh).
# One tarball download of the repo is used instead of many raw file URLs,
# so the list of map files never has to be known in advance.
PROFILE_FILES="server.cfg profile.cfg mapcycle.cfg omni-bot.cfg"

install_profile() {
    local prof="$1" src
    mkdir -p "$WORK/st"
    if [ -n "${PROFILE_LOCAL_DIR:-}" ]; then
        # Testing hook (not an egg variable): use a local server-tools
        # checkout instead of downloading, e.g. to test unmerged profiles.
        log "using local profiles from $PROFILE_LOCAL_DIR"
        cp -a "$PROFILE_LOCAL_DIR/official-servers" "$WORK/st/" \
            || die "$PROFILE_LOCAL_DIR has no official-servers/ directory"
    else
        log "fetching profile '$prof' from $PROFILE_REPO@$PROFILE_REF"
        fetch "https://codeload.github.com/${PROFILE_REPO}/tar.gz/${PROFILE_REF}" "$WORK/st.tar.gz" \
            || die "could not download $PROFILE_REPO@$PROFILE_REF"
        tar xzf "$WORK/st.tar.gz" -C "$WORK/st" --strip-components=1 --wildcards '*/official-servers/*' \
            || die "$PROFILE_REPO@$PROFILE_REF has no official-servers/ directory"
    fi
    src="$WORK/st/official-servers/instances/$prof"
    [ -f "$src/server.cfg" ] && [ -f "$src/profile.cfg" ] \
        || die "profile '$prof' not found in $PROFILE_REPO@$PROFILE_REF (official-servers/instances/$prof)"

    # Package-owned: overwritten on every (re)install so the server follows
    # the published profile. Change behaviour in vanguard/local.cfg instead.
    local f
    for f in $PROFILE_FILES; do
        if [ -f "$src/$f" ]; then
            cp "$src/$f" "vanguard/$f"
        else
            rm -f "vanguard/$f"
        fi
    done
    # Per-map fun settings: replace the *.vgfun set as a whole (a map that
    # left the profile must not keep old settings). Other files in
    # vanguard/maps/ (admin-made) are left alone.
    mkdir -p vanguard/maps
    rm -f vanguard/maps/*.vgfun
    if [ -d "$src/maps" ]; then
        cp "$src"/maps/*.vgfun vanguard/maps/ 2>/dev/null || true
    fi
    # Admin-owned: created once, never overwritten.
    if [ ! -f vanguard/local.cfg ]; then
        if [ -f "$WORK/st/official-servers/common/local.cfg" ]; then
            cp "$WORK/st/official-servers/common/local.cfg" vanguard/local.cfg
        else
            printf '// local.cfg: your own overrides, executed after the profile.\n' > vanguard/local.cfg
        fi
    fi
    # Admin levels file (if the release ships one): admin-owned, seeded once.
    if [ ! -f vanguard/vg_adminlevels.cfg ] && [ -f "$WORK/st/official-servers/common/vg_adminlevels.cfg" ]; then
        cp "$WORK/st/official-servers/common/vg_adminlevels.cfg" vanguard/vg_adminlevels.cfg
    fi
    # The engine saves every CVAR_ARCHIVE cvar (most vg_fun_* settings) in
    # etconfig_server.cfg and executes it at the next start, BEFORE
    # server.cfg. Rewrite it so the engine's auto-generated cruft (comments,
    # blank lines, stray commands) does not accumulate across reinstalls,
    # while every archived cvar the operator set ("seta ...") is kept
    # verbatim. The profile's own cvars are re-applied from the refreshed
    # profile.cfg on the next start; permanent admin changes belong in
    # local.cfg, which is kept.
    if [ -f vanguard/etconfig_server.cfg ]; then
        grep -E '^seta ' vanguard/etconfig_server.cfg > "$WORK/etconfig.keep" || true
        mv "$WORK/etconfig.keep" vanguard/etconfig_server.cfg
    fi
    rm -rf "$WORK/st" "$WORK/st.tar.gz"
    printf '%s\n' "$prof" > vanguard/.egg-profile
}

if [ "$SERVER_PROFILE" = "custom" ]; then
    # custom: never touch the admin's configs. Only on the very first install
    # (no server.cfg yet) seed a minimal working config so the server starts.
    if [ ! -f vanguard/server.cfg ]; then
        log "custom profile: seeding a minimal vanguard/server.cfg (edit it freely)"
        cat > vanguard/server.cfg <<'CFG'
// =============================================================================
// server.cfg (custom profile) - yours to edit
// -----------------------------------------------------------------------------
// Seeded once by the VanguardMod egg because SERVER_PROFILE is "custom".
// A reinstall never overwrites it. Server name, slots, passwords and bots
// still come from the panel variables (vanguard-start.sh writes them to
// secrets.cfg before every start); set a value here AFTER "exec secrets.cfg"
// to override the panel. Cvar reference: https://vanguardmod.com/manual
// =============================================================================

exec secrets.cfg

set g_gametype "2"              // objective
set g_doWarmup "1"
set g_warmup "30"
set g_log "games.log"
// ETLegacy's g_customConfig (default "defaultpublic") loads a .config file
// on every map start that overrides the values here; "" turns that off.
set g_customConfig ""
set vanguard_netcode_profile "public"
set vg_fun "0"                  // 1 = fun mode (see the manual, fun chapter)

exec local.cfg

// Stock maps from pak0.pk3, so clients never need downloads.
set d1 "map oasis ; set nextmap vstr d2"
set d2 "map battery ; set nextmap vstr d3"
set d3 "map goldrush ; set nextmap vstr d4"
set d4 "map radar ; set nextmap vstr d5"
set d5 "map railgun ; set nextmap vstr d6"
set d6 "map fueldump ; set nextmap vstr d1"
vstr d1
CFG
        [ -f vanguard/local.cfg ] || printf '// local.cfg: your own overrides.\n' > vanguard/local.cfg
    else
        log "custom profile: keeping your vanguard/*.cfg untouched"
    fi
    printf 'custom\n' > vanguard/.egg-profile
else
    install_profile "$SERVER_PROFILE"
fi

# --- 5. Verification ---------------------------------------------------------
# Every file the server needs to start must be there; anything missing is a
# failed installation, reported by the exit trap (non-zero exit + marker).
step "verification"
missing=()
# check LABEL TEST...: print an [OK]/[FAIL] line for the install summary and
# remember failures; the summary is what an admin reads in the install log.
check() {
    local label="$1"; shift
    if "$@"; then
        log "  [OK]   $label"
    else
        log "  [FAIL] $label"
        missing+=("$label")
    fi
}
log "summary:"
check "etlded (ETLegacy $ETL_RESOLVED, $ETL_ARCH)" test -x etlded
check "vanguard-start.sh" test -x vanguard-start.sh
check "vanguard/qagame.mp.${ETL_ARCH}.so" test -f "vanguard/qagame.mp.${ETL_ARCH}.so"
# compgen -G prints the matches; only its exit status matters here.
has_pk3() { compgen -G "vanguard/vanguard_v*.pk3" >/dev/null; }
check "VanguardMod pk3 ($VG_TAG)" has_pk3
# Bots: not required to start (the cup profile runs without them), so a
# missing bot library is a WARN line, not a failed install. It names the
# exact file qagame looks for, the same path as the server log message.
if [ -f "vanguard/omni-bot/omnibot_et.${ETL_ARCH}.so" ]; then
    log "  [OK]   vanguard/omni-bot/omnibot_et.${ETL_ARCH}.so (bots)"
else
    log "  [WARN] vanguard/omni-bot/omnibot_et.${ETL_ARCH}.so missing - bots will not load"
fi
check "vanguard/server.cfg (profile $SERVER_PROFILE)" test -f vanguard/server.cfg
for pak in pak0 pak1 pak2; do
    check "etmain/${pak}.pk3" test -f "etmain/${pak}.pk3"
done
if [ "${#missing[@]}" -gt 0 ]; then
    die "installation incomplete, missing: ${missing[*]}"
fi

# Record what was installed; vanguard-start.sh prints it at boot and it
# helps when reporting bugs ("which versions does this server run?").
cat > vanguard/.egg-installed <<EOF
egg_version=@@EGG_VERSION@@
etl_version=$ETL_RESOLVED
etl_arch=$ETL_ARCH
vanguard_version=$VG_TAG
vanguard_digest=$VG_DIGEST
profile=$SERVER_PROFILE
profile_source=$PROFILE_REPO@$PROFILE_REF
installed_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

# The game runs as the unprivileged "container" user (uid 988 in
# Pterodactyl's yolks convention); files created here as root must stay
# writable for it. Pterodactyl fixes ownership itself, this covers local
# and CI runs where nobody else does.
if [ "$(id -u)" = "0" ] && [ "$SERVER_DIR" != "/mnt/server" ] && [ -n "${INSTALL_CHOWN:-}" ]; then
    chown -R "$INSTALL_CHOWN" "$SERVER_DIR"
fi

# Success: only now the failure marker goes away.
rm -f "$FAIL_MARK"
log "done: ETLegacy $ETL_RESOLVED ($ETL_ARCH), VanguardMod $VG_TAG, profile $SERVER_PROFILE"
