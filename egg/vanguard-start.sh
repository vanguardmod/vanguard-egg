#!/bin/bash
# =============================================================================
# vanguard-start.sh: start a VanguardMod server from Pterodactyl variables
# -----------------------------------------------------------------------------
# Written into the server directory by the egg's install script (source:
# egg/vanguard-start.sh in github.com/vanguardmod/vanguard-egg) and run by the
# egg's startup line. Package-owned: a reinstall overwrites it, so do not
# edit it in the panel; put your changes into vanguard/local.cfg.
#
# Why a script instead of a long etlded command line in the egg:
#   - the rcon/server passwords stay out of the startup line, which the
#     panel console echoes on every start; they go into vanguard/secrets.cfg
#     (mode 0600) instead
#   - panel values must be applied AFTER the profile but BEFORE the map
#     rotation; server.cfg runs  profile.cfg -> secrets.cfg -> local.cfg ->
#     mapcycle.cfg, so writing them to secrets.cfg puts them exactly there,
#     and local.cfg can still override the panel
#   - input validation: a '"' or ';' in a value would end the quoted cvar
#     and run the rest as a console command
#
# Inputs: the egg variables (environment) plus SERVER_PORT, which
# Pterodactyl sets to the server's primary allocation.
#
# Match stats (egg-v1.2.0): with STATS_KEY set, the image's
# vanguard-stats-shipper runs as a background companion of etlded and sends
# every finished match from games.log to vanguardmod.com (section "Match
# stats" below). etlded stays the process the panel controls.
#
# FastDL (egg-v1.1.0): with FASTDL_URL set, clients download missing pk3s
# over HTTP from that web space instead of the slow UDP download (always
# plain http for the game, see "FastDL" below), and
# the custom maps listed in <FASTDL_URL>/etmain/maps.txt are copied into
# etmain/ before the server starts (section "FastDL" below). Every FastDL
# problem only warns: a web space that is down must never keep the game
# server offline.
# =============================================================================

set -euo pipefail

# The server files live in the working directory (/home/container in
# Pterodactyl). Absolute paths are needed for omnibot_path and fs_*path.
DIR="$(pwd)"
VG="$DIR/vanguard"

# --- Helpers -----------------------------------------------------------------
log() { printf '[vanguard-start] %s\n' "$*"; }
die() { printf '[vanguard-start] ERROR: %s\n' "$*" >&2; exit 1; }

# check_secret NAME VALUE: refuse characters that would break out of a
# quoted cfg value (" ; \ and control characters).
check_secret() {
    case "$2" in
        *'"'*|*';'*|*'\'*) die "$1 must not contain \" ; or \\" ;;
    esac
    if printf '%s' "$2" | LC_ALL=C grep -q '[[:cntrl:]]'; then
        die "$1 must not contain control characters"
    fi
}

# cfg_text VALUE: make free text (server name, MOTD) safe for a quoted cfg
# value by dropping the characters check_secret refuses. ET colour codes
# (^1, ^7 ...) are kept.
cfg_text() {
    printf '%s' "$1" | LC_ALL=C tr -d '";\\' | LC_ALL=C tr -d '[:cntrl:]'
}

# is_int VALUE: true for a plain non-negative integer.
is_int() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

# --- Inputs ------------------------------------------------------------------
SERVER_PORT="${SERVER_PORT:-27960}"
SERVER_NAME="${SERVER_NAME:-VanguardMod Server}"
SERVER_MOTD="${SERVER_MOTD:-}"
MAX_PLAYERS="${MAX_PLAYERS:-}"
MAP="${MAP:-}"
SERVER_PROFILE="${SERVER_PROFILE:-fun}"
RCON_PASSWORD="${RCON_PASSWORD:-}"
SERVER_PASSWORD="${SERVER_PASSWORD:-}"
REFEREE_PASSWORD="${REFEREE_PASSWORD:-}"
SHOUTCAST_PASSWORD="${SHOUTCAST_PASSWORD:-}"
PRIVATE_PASSWORD="${PRIVATE_PASSWORD:-}"
OMNIBOT="${OMNIBOT:-auto}"
BOT_MAXBOTS="${BOT_MAXBOTS:-}"
BOT_MINBOTS="${BOT_MINBOTS:-}"
BOT_DIFFICULTY="${BOT_DIFFICULTY:-}"
HUNK_MEGS="${HUNK_MEGS:-256}"
PUBLIC_SERVER="${PUBLIC_SERVER:-1}"
# Global ban list: 1 (default) refuses players on the project's signed
# global ban list; 0 opts out. No key needed, so it stays a plain public
# toggle.
VG_BANLIST="${VG_BANLIST:-1}"
FASTDL_URL="${FASTDL_URL:-}"
# Match stats (egg-v1.2.0): STATS_KEY set = run the stats shipper.
STATS_KEY="${STATS_KEY:-}"
STATS_URL="${STATS_URL:-https://vanguardmod.com}"
# Auto-update (egg-v1.1.0). Default 1 like the egg variable, so a server
# whose egg was updated behaves the same before and after a variable save.
AUTO_UPDATE="${AUTO_UPDATE:-1}"
VG_VERSION="${VG_VERSION:-latest}"
PROFILE_REPO="${PROFILE_REPO:-vanguardmod/vanguard-tools}"
PROFILE_REF="${PROFILE_REF:-main}"
# Own release line (egg 1.3.4; the dev egg sets these): VG_REPO = the
# repository whose releases the auto-update follows instead of the public
# vanguardmod/vanguard-mod, VG_TOKEN = a read-only token for it,
# VG_PRERELEASE=1 = pre-releases count. Empty VG_REPO = the public line.
VG_REPO="${VG_REPO:-}"
VG_TOKEN="${VG_TOKEN:-}"
VG_PRERELEASE="${VG_PRERELEASE:-1}"

# Installation state. The installer writes .vg-install-failed when it
# starts and removes it only after its final check passed, so the marker
# means "the last installation did not finish" (disk full, download error,
# container killed). Wings does not show that as a failed install, so say
# it here, once and clearly, instead of failing later with a cryptic error.
incomplete() {
    printf '[vanguard-start] ==========================================================\n' >&2
    printf '[vanguard-start] INSTALLATION INCOMPLETE: %s\n' "$1" >&2
    printf '[vanguard-start] Use Settings -> Reinstall Server (your local.cfg is kept).\n' >&2
    printf '[vanguard-start] The install log (Console during installation) shows the cause;\n' >&2
    printf '[vanguard-start] the server needs about 1 GB of free disk during installation.\n' >&2
    printf '[vanguard-start] ==========================================================\n' >&2
    exit 1
}
if [ -f "$DIR/.vg-install-failed" ]; then
    incomplete "the last installation stopped early ($(tr '\n' ' ' < "$DIR/.vg-install-failed"))"
fi
[ -x "$DIR/etlded" ] || incomplete "etlded not found"
[ -f "$VG/server.cfg" ] || incomplete "vanguard/server.cfg not found"
compgen -G "$VG/vanguard_v*.pk3" >/dev/null || incomplete "the VanguardMod pk3 is missing"

# --- Validation --------------------------------------------------------------
# An empty rcon password disables rcon, and a public server without one is
# common; still, the egg marks it required, so an empty value here means
# the variable was removed - stop instead of starting half-configured.
[ -n "$RCON_PASSWORD" ] || die "RCON_PASSWORD is empty - set it in the Startup tab"
[ "${#RCON_PASSWORD}" -ge 8 ] || die "RCON_PASSWORD must have at least 8 characters"
check_secret RCON_PASSWORD "$RCON_PASSWORD"
check_secret SERVER_PASSWORD "$SERVER_PASSWORD"
check_secret REFEREE_PASSWORD "$REFEREE_PASSWORD"
check_secret SHOUTCAST_PASSWORD "$SHOUTCAST_PASSWORD"
check_secret PRIVATE_PASSWORD "$PRIVATE_PASSWORD"
# Same rule as the official servers' check-secrets.sh: whoever knows another
# password (players know SERVER_PASSWORD, referees theirs) must not get rcon.
for other in SERVER_PASSWORD REFEREE_PASSWORD SHOUTCAST_PASSWORD PRIVATE_PASSWORD; do
    [ "$RCON_PASSWORD" != "${!other}" ] || die "RCON_PASSWORD must differ from $other"
done
is_int "$SERVER_PORT" || die "SERVER_PORT '$SERVER_PORT' is not a number"
is_int "$HUNK_MEGS" || die "HUNK_MEGS '$HUNK_MEGS' is not a number"
if [ -n "$MAX_PLAYERS" ]; then
    is_int "$MAX_PLAYERS" || die "MAX_PLAYERS '$MAX_PLAYERS' is not a number"
fi
case "$MAP" in
    *[!A-Za-z0-9_.-]*) die "MAP '$MAP' may only contain letters, digits, _ . -" ;;
esac
case "$OMNIBOT" in auto|0|1) ;; *) die "OMNIBOT must be auto, 0 or 1" ;; esac

# The profile is chosen at install time. Changing the variable alone does
# nothing until a reinstall copies the new profile's files: say so loudly.
INSTALLED_PROFILE="$(cat "$VG/.egg-profile" 2>/dev/null || echo unknown)"
if [ "$INSTALLED_PROFILE" != "$SERVER_PROFILE" ]; then
    log "WARNING: SERVER_PROFILE is '$SERVER_PROFILE' but '$INSTALLED_PROFILE' is installed."
    log "WARNING: run Settings -> Reinstall Server to switch (vanguard/local.cfg is kept)."
fi

# Show what is installed (written by the install script).
if [ -f "$VG/.egg-installed" ]; then
    log "installed: $(tr '\n' ' ' < "$VG/.egg-installed")"
fi

# --- Auto-update (mod + profile) ---------------------------------------------
# Why: before egg-v1.1.0 a new VanguardMod release only reached a server
# on Settings -> Reinstall, so hosts ran old versions for weeks. With
# AUTO_UPDATE=1 and VG_VERSION=latest every (re)start checks GitHub:
#   mod      /repos/vanguardmod/vanguard-mod/releases/latest (no drafts, no
#            pre-releases, like the installer). Newer than the installed
#            tag -> download vanguard-<tag>-server.zip, verify it against
#            the SHA-256 digest GitHub publishes for the asset, unpack it
#            into a staging dir, check it, then swap it into vanguard/.
#            With VG_REPO set to another repository (the dev egg sets it,
#            with the read-only token VG_TOKEN): the newest release of THAT
#            repository instead (pre-releases too with VG_PRERELEASE=1),
#            through the token API like the dev installer; such a server
#            never looks at vanguardmod/vanguard-mod (egg 1.3.4).
#   profile  the commit of PROFILE_REPO@PROFILE_REF; changed -> fetch that
#            exact commit and replace the package-owned profile files.
# Rules:
#   - VG_VERSION pinned (e.g. 0.13.1) -> never update (neither mod nor
#     profile: a newer profile may need a newer mod).
#   - only forward, by vg_vercmp (below), never by plain text order: a
#     release that is not newer than the installed build is never
#     installed, and when the order is not certain nothing is changed.
#   - an installed build whose version is not a plain public release
#     (anything after X.Y.Z: -xN, -devN, -rcN, a git-describe tail) is
#     never replaced by a public release automatically: it was installed on
#     purpose, and only a Reinstall switches back (egg 1.3.4).
#   - every failure (network, rate limit, checksum, disk) only warns; the
#     server starts with what is installed. The GitHub check has a 3 s
#     connect / 8 s total timeout, so an unreachable GitHub delays the
#     start by seconds, not minutes. Only a real update downloads more.
#   - the replaced mod files go to .vg-previous/ in the server directory
#     (one version kept for a manual rollback). They must leave vanguard/:
#     ETL puts every vanguard/*.pk3 on the search path, and an old
#     vanguard_v*.pk3 there would be offered to clients and checked by
#     sv_pure next to the new one.
#   - never touched: local.cfg, secrets.cfg, vg_adminlevels.cfg,
#     vg_admin.db, omni-bot/et/user (bot settings), omni-bot/et/logs.
# The URLs below are test hooks (tests/autoupdate.sh points them at a local
# HTTP server), not egg variables.
VG_UPDATE_API="${VG_UPDATE_API:-https://api.github.com}"
VG_UPDATE_GITHUB="${VG_UPDATE_GITHUB:-https://github.com}"
VG_UPDATE_CODELOAD="${VG_UPDATE_CODELOAD:-https://codeload.github.com}"
UPD="$DIR/.vg-update"            # scratch space, inside the volume (not /tmp)
PREV="$DIR/.vg-previous"         # the replaced version, for rollback
MARKER="$VG/.egg-installed"

upd_warn() { log "WARNING: auto-update: $*"; }

# marker_get KEY / marker_set KEY VALUE: read/replace one key=value line
# of vanguard/.egg-installed (the installer writes it; we keep it current
# so the boot log and bug reports show the version really running).
marker_get() { sed -n "s/^$1=//p" "$MARKER" 2>/dev/null | head -n1; }
marker_set() {
    touch "$MARKER"
    grep -v "^$1=" "$MARKER" > "$MARKER.tmp" || true
    printf '%s=%s\n' "$1" "$2" >> "$MARKER.tmp"
    mv -f "$MARKER.tmp" "$MARKER"
}

# api_get URL: small GitHub API request with the short timeouts. Prints the
# body; fails on HTTP errors (rate limit = 403) and timeouts.
api_get() {
    curl -fsSL --proto '=https,http' --connect-timeout 3 --max-time 8 \
        -A "vanguardmod-pterodactyl-start (+https://github.com/vanguardmod/vanguard-egg)" "$@"
}

# vg_pk3_main TAG: file name of the mod pk3 of release TAG as published
# since VanguardMod v0.15.1: every number zero-padded to three digits
# (v0.15.1 -> vanguard_v000.015.001.pk3). Why: ETLegacy loads the pk3s of
# a mod folder sorted by name and the LAST one wins, and players keep
# every pk3 they ever downloaded; with plain numbers an old
# vanguard_v0.8.0.pk3 sorted after vanguard_v0.15.0.pk3 and shadowed it.
# Same rule as scripts/ci/pk3-name.sh in vanguardmod/vanguard-mod (kept in
# sync by hand; tests/autoupdate.sh checks both names). Releases up to
# v0.15.0 keep their plain name vanguard_<tag>.pk3, so callers accept
# either.
vg_pk3_main() {
    local v="$1" suffix out="" part parts
    if [[ ! "$v" =~ ^v([0-9]+(\.[0-9]+)*)(.*)$ ]]; then
        printf 'vanguard_%s.pk3\n' "$v"
        return 0
    fi
    IFS=. read -ra parts <<<"${BASH_REMATCH[1]}"
    suffix="${BASH_REMATCH[3]}"
    for part in "${parts[@]}"; do
        out+="${out:+.}$(printf '%03d' "$((10#$part))")"
    done
    printf 'vanguard_v%s%s.pk3\n' "$out" "$suffix"
}

# --- Version order ------------------------------------------------------------
# Why not "sort -V": it orders text, not VanguardMod versions. It puts
# v0.25.0-dev1 ABOVE v0.25.0, so a dev server would never move on to the
# release, and it cannot say "not certain" for a version it does not know.
# vg_vercmp follows the rules of the version check on vanguardmod.com, so
# the server panel and the egg agree:
#   vX.Y.Z[.B]          a release; a missing 4th part counts as 0
#                       (0.7.2.3 > 0.7.2, < 0.7.4)
#   vX.Y.Z-devN         dev build N: a pre-release, below X.Y.Z and above
#                       the release before it; numeric (dev2 < dev10)
#   vX.Y.Z-<letters..>  any other pre-release (rc1, beta.2): below X.Y.Z,
#                       natural order (rc9 < rc10)
#   vX.Y.Z-xN           build N based on release X.Y.Z: counts as X.Y.Z
#                       itself (EQUAL to the plain release, never older),
#                       above every pre-release of X.Y.Z, and x3 < x4
#   ...-N-gHASH, -dirty a development build (git describe): newer than
#                       anything at or below its base, otherwise unknown;
#                       two such builds are only equal with the same hash
#   anything else       unparsable = unknown
# "Unknown" (?) always means: do not update.

# vg_verparse VERSION: split VERSION into VP_C ("MAJOR MINOR PATCH BUILD"),
# VP_PRE (pre-release text, "" for a release and for -xN), VP_X (N of -xN
# or ""), VP_DEV (1 = git-describe distance or dirty) and VP_HASH. Returns
# 1 for anything that cannot be ordered safely.
vg_verparse() {
    local s="$1" re
    VP_C="" VP_PRE="" VP_X="" VP_DEV=0 VP_HASH=""
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    if [ -z "$s" ] || [ "${#s}" -gt 64 ]; then return 1; fi
    case "$s" in [vV]*) s="${s#?}" ;; esac
    s="${s%%+*}"                                   # build metadata: ignored
    if [[ "$s" =~ [-_][dD][iI][rR][tT][yY]$ ]]; then
        VP_DEV=1
        s="${s%??????}"
    fi
    if [[ "$s" =~ -([0-9]+)-g([0-9a-fA-F]{4,40})$ ]]; then
        # Save the match first: the next [[ =~ ]] overwrites BASH_REMATCH.
        local tail="${BASH_REMATCH[0]}" dist="${BASH_REMATCH[1]}"
        VP_HASH="${BASH_REMATCH[2],,}"
        if [[ "$dist" =~ [1-9] ]]; then VP_DEV=1; fi
        s="${s%"$tail"}"
    fi
    re='^([0-9]{1,6})\.([0-9]{1,6})\.([0-9]{1,6})(\.([0-9]{1,6}))?(-([0-9A-Za-z][0-9A-Za-z.-]*))?$'
    [[ "$s" =~ $re ]] || return 1
    VP_C="$((10#${BASH_REMATCH[1]})) $((10#${BASH_REMATCH[2]})) $((10#${BASH_REMATCH[3]})) $((10#${BASH_REMATCH[5]:-0}))"
    VP_PRE="${BASH_REMATCH[7]}"
    if [ -n "$VP_PRE" ]; then
        # A bare number ("0.7.4-17") could be a pre-release or a cut
        # git-describe string: not safe to order.
        [[ "$VP_PRE" =~ [A-Za-z] ]] || return 1
        if [[ "$VP_PRE" =~ ^[xX]([0-9]{1,6})$ ]]; then
            VP_X="$((10#${BASH_REMATCH[1]}))"
            VP_PRE=""                              # -xN counts as the release
        elif [[ "$VP_PRE" =~ ^[dD][eE][vV]([0-9]{1,6})$ ]]; then
            VP_PRE="dev$((10#${BASH_REMATCH[1]}))"
        fi
    fi
    return 0
}

# vg_natcmp A B: print -1, 0 or 1: natural, case-insensitive order of two
# pre-release texts (runs of digits compare as numbers: rc9 < rc10).
vg_natcmp() {
    local a="${1,,}" b="${2,,}" ca cb na nb
    while [ -n "$a" ] && [ -n "$b" ]; do
        # The next chunk of each: a run of digits or a run of non-digits.
        if [[ "$a" == [0-9]* ]]; then ca="${a%%[!0-9]*}"; else ca="${a%%[0-9]*}"; fi
        if [[ "$b" == [0-9]* ]]; then cb="${b%%[!0-9]*}"; else cb="${b%%[0-9]*}"; fi
        if [[ "$ca" == [0-9]* ]] && [[ "$cb" == [0-9]* ]]; then
            # Numbers of any length: without leading zeros, the longer one
            # is bigger; equal lengths compare as text (no overflow).
            na="${ca#"${ca%%[!0]*}"}"
            nb="${cb#"${cb%%[!0]*}"}"
            if [ "${#na}" -ne "${#nb}" ]; then
                if [ "${#na}" -lt "${#nb}" ]; then echo -1; else echo 1; fi
                return 0
            fi
        else
            na="$ca"
            nb="$cb"
        fi
        if [[ "$na" < "$nb" ]]; then echo -1; return 0; fi
        if [[ "$na" > "$nb" ]]; then echo 1; return 0; fi
        a="${a:${#ca}}"
        b="${b:${#cb}}"
    done
    if [ -z "$a" ] && [ -z "$b" ]; then echo 0
    elif [ -z "$a" ]; then echo -1
    else echo 1; fi
}

# vg_vercmp A B: print -1 (A older than B), 0 (same), 1 (A newer) or ?
# (order not certain: unparsable, or development builds that cannot be
# ordered). See the rules above.
vg_vercmp() {
    local ac apre ax adev ahash base=0 i
    local -a an bn
    vg_verparse "$1" || { echo '?'; return 0; }
    ac="$VP_C" apre="$VP_PRE" ax="$VP_X" adev="$VP_DEV" ahash="$VP_HASH"
    vg_verparse "$2" || { echo '?'; return 0; }
    read -ra an <<<"$ac"
    read -ra bn <<<"$VP_C"
    for i in 0 1 2 3; do
        if [ "${an[$i]}" -lt "${bn[$i]}" ]; then base=-1; break; fi
        if [ "${an[$i]}" -gt "${bn[$i]}" ]; then base=1; break; fi
    done
    if [ "$base" = 0 ]; then
        if [ -n "$ax" ] && [ -n "$VP_X" ]; then
            if [ "$ax" -lt "$VP_X" ]; then base=-1; elif [ "$ax" -gt "$VP_X" ]; then base=1; fi
        elif [ -z "$apre" ] && [ -n "$VP_PRE" ]; then
            base=1                                  # release (or -xN) > pre-release
        elif [ -n "$apre" ] && [ -z "$VP_PRE" ]; then
            base=-1
        elif [ -n "$apre" ]; then
            base="$(vg_natcmp "$apre" "$VP_PRE")"
        fi
    fi
    if [ "$adev" = 0 ] && [ "$VP_DEV" = 0 ]; then
        echo "$base"
    elif [ "$adev" = 1 ] && [ "$VP_DEV" = 0 ]; then
        # A development build is certainly newer than its own base and
        # anything before; past that it may or may not contain B.
        if [ "$base" -ge 0 ]; then echo 1; else echo '?'; fi
    elif [ "$adev" = 0 ]; then
        if [ "$base" -le 0 ]; then echo -1; else echo '?'; fi
    elif [ "$base" = 0 ] && [ -n "$ahash" ] && [ "$ahash" = "$VP_HASH" ]; then
        echo 0
    else
        echo '?'
    fi
}

# vg_is_plain VERSION: true for a plain public release tag (vX.Y.Z or the
# old vX.Y.Z.B), false for anything with a suffix.
vg_is_plain() { [[ "$1" =~ ^[vV]?[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; }

# repo_api URL [CURL ARGS...]: a GitHub API request for VG_REPO with the
# read-only token VG_TOKEN (own release line, see the section header).
# The token reaches curl as a header FILE read from a pipe (-H @<(...)):
# printf is a shell builtin, so the token never shows up on a command line
# (ps). curl sends a custom Authorization header only to the host it was
# given, never to a redirect target on another host (an asset download
# redirects to GitHub's file storage). Same short timeouts as api_get;
# callers add their own Accept header and may raise --max-time.
repo_api() {
    local url="$1"
    shift
    curl -fsSL --proto '=https,http' --proto-redir '=https,http' --connect-timeout 3 --max-time 8 \
        -A "vanguardmod-pterodactyl-start (+https://github.com/vanguardmod/vanguard-egg)" \
        -H @<(printf 'Authorization: Bearer %s\n' "$VG_TOKEN") -H 'X-GitHub-Api-Version: 2022-11-28' \
        "$@" "$url"
}

# vg_repo_newest JSON: the highest version (vg_vercmp) among the published
# releases of a GitHub "list releases" answer: never drafts, pre-releases
# only with VG_PRERELEASE=1, only tags vg_vercmp can order. Parsed with
# grep because the image has no jq: every release object carries
# tag_name, draft and prerelease in this order (GitHub's key order; the
# assets inside have none of the three, and a key quoted inside a text
# value is escaped as \" and cannot match). A release whose keys came in
# another order would simply not count: no update rather than a wrong one.
vg_repo_newest() {
    local line tag="" draft="" best=""
    while IFS= read -r line; do
        case "$line" in
            '"tag_name"'*)
                tag="${line#*:}"
                tag="${tag#"${tag%%[!\" ]*}"}"
                tag="${tag%\"}"
                draft="" ;;
            '"draft"'*)
                draft="${line##*[: ]}" ;;
            '"prerelease"'*)
                if [ -n "$tag" ] && [ "$draft" = false ] \
                        && { [ "${line##*[: ]}" = false ] || [ "$VG_PRERELEASE" = 1 ]; } \
                        && [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.-]+)?$ ]] \
                        && vg_verparse "$tag"; then
                    if [ -z "$best" ] || [ "$(vg_vercmp "$tag" "$best")" = 1 ]; then best="$tag"; fi
                fi
                tag="" ;;
        esac
    done < <(printf '%s' "$1" | grep -oE '"(tag_name|draft|prerelease)": *("[^"]*"|true|false)')
    printf '%s' "$best"
}

# mod_update: see the section header. Returns 0 in every expected case.
mod_update() {
    local installed installed_digest latest json digest arch zip stage f name undo pk3 rc=0
    local own="" src asset order
    local -a dl
    installed="$(marker_get vanguard_version)"
    installed_digest="$(marker_get vanguard_digest)"
    arch="$(marker_get etl_arch)"
    if [ -z "$arch" ]; then
        case "$(uname -m)" in aarch64|arm64) arch=aarch64 ;; *) arch=x86_64 ;; esac
    fi
    zip="$UPD/server.zip"
    if [ -n "$VG_REPO" ] && [ "$VG_REPO" != "vanguardmod/vanguard-mod" ]; then
        # Own release line (the dev egg): only VG_REPO, through the token API
        # like the dev installer; vanguardmod/vanguard-mod is never asked.
        own=1
        src="the newest release of $VG_REPO"
        if ! [[ "$VG_REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
            upd_warn "VG_REPO '$(cfg_text "$VG_REPO")' is not owner/name - skipped"
            return 0
        fi
        if [ -z "$VG_TOKEN" ]; then
            upd_warn "VG_TOKEN is empty - cannot read $VG_REPO; starting with the installed ${installed:-version}"
            return 0
        fi
        if ! json="$(repo_api "$VG_UPDATE_API/repos/$VG_REPO/releases?per_page=100" \
                -H 'Accept: application/vnd.github+json' | tr -d '\n\r')"; then
            upd_warn "could not list the releases of $VG_REPO (token wrong, expired or without access, or GitHub not reachable) - starting with the installed ${installed:-version}"
            return 0
        fi
        latest="$(vg_repo_newest "$json")"
        if [ -z "$latest" ]; then
            upd_warn "no published release in $VG_REPO - starting with the installed ${installed:-version}"
            return 0
        fi
        # The single release: its server.zip asset id (the asset API is the
        # only way to download from a private repository) and its digest.
        if ! json="$(repo_api "$VG_UPDATE_API/repos/$VG_REPO/releases/tags/$latest" \
                -H 'Accept: application/vnd.github+json' | tr -d '\n\r')"; then
            upd_warn "could not read release $latest of $VG_REPO - starting with the installed ${installed:-version}"
            return 0
        fi
        asset=""
        # Asset keys come url, id, ..., name, ..., digest: the id is in the
        # last ".../releases/assets/<id>" URL BEFORE the zip's "name". Only
        # when that name exists, or the URL of another asset would be taken.
        if printf '%s' "$json" | grep -qE "\"name\": *\"vanguard-${latest//./\\.}-server\\.zip\""; then
            asset="$(printf '%s' "$json" | sed -E "s/\"name\": *\"vanguard-${latest//./\\.}-server\\.zip\".*//" \
                | grep -oE '/releases/assets/[0-9]+"' | tail -n1 | grep -oE '[0-9]+')" || true
        fi
        dl=(repo_api "$VG_UPDATE_API/repos/$VG_REPO/releases/assets/${asset:-none}"
            -H 'Accept: application/octet-stream' --connect-timeout 5 --max-time 600 -o "$zip")
    else
        src="the latest release"
        if ! json="$(api_get "$VG_UPDATE_API/repos/vanguardmod/vanguard-mod/releases/latest" | tr -d '\n\r')"; then
            upd_warn "GitHub not reachable or rate-limited - starting with the installed ${installed:-version}"
            return 0
        fi
        latest="$(printf '%s' "$json" | grep -oE '"tag_name": *"[^"]+"' | head -n1 | sed -E 's/.*"([^"]+)"$/\1/')"
        if ! printf '%s' "$latest" | grep -qE '^v[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.]+)?$'; then
            upd_warn "unexpected answer from GitHub (no valid tag_name) - skipped"
            return 0
        fi
        dl=(curl -fsSL --proto '=https,http' --proto-redir '=https,http' --connect-timeout 5 --max-time 600
            -A "vanguardmod-pterodactyl-start" -o "$zip"
            "$VG_UPDATE_GITHUB/vanguardmod/vanguard-mod/releases/download/$latest/vanguard-$latest-server.zip")
    fi
    # The asset's object runs from its "name" to its "browser_download_url";
    # the digest ("sha256:<hex>", published by GitHub for every release asset)
    # lies in between. Parsed with sed because the image has no jq. Read BEFORE
    # the up-to-date gate so a release re-cut in place under the same tag is
    # caught (see below). Needs no extra tools.
    digest="$(printf '%s' "$json" \
        | sed -E "s/.*\"name\": *\"vanguard-${latest//./\\.}-server\\.zip\"//; s/\"browser_download_url\".*//" \
        | grep -oE '"digest": *"sha256:[0-9a-f]{64}"' | grep -oE '[0-9a-f]{64}' | head -n1)" || true
    if [ "$latest" = "$installed" ]; then
        # Same version tag - but a release asset can be rebuilt and re-uploaded
        # under the same tag (e.g. the v0.24.1 pk3 re-cut as a multi-platform
        # pk3). A version-only gate would keep the stale pk3; its checksum then
        # differs from what clients download from FastDL/the release and they
        # loop forever re-downloading it. So refresh when the published digest
        # no longer matches the one recorded at install/last update. When either
        # digest is unknown we cannot compare, so keep the build rather than
        # re-download it on every boot.
        if [ -z "$digest" ] || [ -z "$installed_digest" ] || [ "$digest" = "$installed_digest" ]; then
            log "auto-update: VanguardMod $installed is up to date"
            return 0
        fi
        log "auto-update: $installed was re-published (server.zip digest changed) - refreshing"
    elif [ -n "$installed" ]; then
        # A build that is not a plain public release (-xN, -devN, -rcN, a
        # git-describe tail) was installed on purpose (pinned, or another
        # egg); the public line must never replace it on its own - a newer
        # public release would otherwise silently swap it for the plain
        # build. Only a Reinstall switches. The own release line (VG_REPO)
        # is exempt: its builds are such versions by design.
        if [ -z "$own" ] && ! vg_is_plain "$installed"; then
            log "auto-update: installed $installed is a non-public build; auto-update skipped (newest public: $latest). Reinstall to switch to the public build."
            return 0
        fi
        # Only move forward: a server that was pinned before and then set back
        # to latest, or a withdrawn release, must not be downgraded here; and
        # when the order is not certain, nothing changes.
        order="$(vg_vercmp "$latest" "$installed")"
        case "$order" in
            1) ;;
            0)  log "auto-update: VanguardMod $installed is up to date ($src $latest is the same version)"
                return 0 ;;
            -1) log "auto-update: installed $installed is newer than $src $latest - kept"
                return 0 ;;
            *)  log "auto-update: cannot tell whether $src $latest is newer than the installed $installed - kept"
                return 0 ;;
        esac
    fi
    for f in unzip sha256sum; do
        command -v "$f" >/dev/null 2>&1 || { upd_warn "$f is missing in this Docker image - update skipped (use ghcr.io/vanguardmod/gameserver:latest)"; return 0; }
    done
    if [ -n "$own" ] && [ -z "$asset" ]; then
        upd_warn "release $latest of $VG_REPO has no vanguard-$latest-server.zip - keeping ${installed:-the installed version}"
        return 0
    fi
    if [ -z "$digest" ]; then
        upd_warn "release $latest has no SHA-256 digest for vanguard-$latest-server.zip - not installed without a checksum"
        return 0
    fi

    log "auto-update: update ${installed:-unknown} -> $latest"
    rm -rf "${UPD:?}"
    mkdir -p "$UPD/stage" "$UPD/previous" || { upd_warn "cannot create $UPD - skipped"; return 0; }
    if ! "${dl[@]}"; then
        upd_warn "download of $latest failed - starting with ${installed:-the installed version}"
        rm -rf "${UPD:?}"; return 0
    fi
    if [ "$(sha256sum "$zip" | cut -d' ' -f1)" != "$digest" ]; then
        upd_warn "checksum mismatch for vanguard-$latest-server.zip - rejected, keeping ${installed:-the installed version}"
        rm -rf "${UPD:?}"; return 0
    fi
    # Only vanguard/ is game data (the manual PDFs are skipped).
    if ! unzip -q "$zip" 'vanguard/*' -d "$UPD/stage"; then
        upd_warn "unpacking $latest failed (disk full?) - keeping ${installed:-the installed version}"
        rm -rf "${UPD:?}"; return 0
    fi
    rm -f "$zip"
    stage="$UPD/stage/vanguard"
    # The mod pk3 under its v0.15.1+ name or, for an older release, the
    # plain one (see vg_pk3_main). Only the existence check needs the
    # name; the swap below moves every file of the release anyway.
    pk3="$(vg_pk3_main "$latest")"
    [ -f "$stage/$pk3" ] || pk3="vanguard_$latest.pk3"
    for f in "$pk3" "qagame.mp.$arch.so" description.txt; do
        if [ ! -f "$stage/$f" ]; then
            upd_warn "release $latest has no vanguard/$f - keeping ${installed:-the installed version}"
            rm -rf "${UPD:?}"; return 0
        fi
    done

    # Swap. Every mv is a rename on the same file system and is logged in
    # $undo, so any failure halfway is rolled back in reverse order and
    # the server starts with the complete old version.
    undo="$UPD/undo"
    : > "$undo"
    mvlog() { mv -- "$1" "$2" && printf '%s\t%s\n' "$1" "$2" >> "$undo"; }
    (
        # "|| exit 1" on every move: set -e would be ignored here, because
        # the subshell runs in a tested context ("|| rc=$?").
        # 1. the old package-owned files out of vanguard/ (including old
        #    pk3s whose names the new release does not reuse)
        for f in "$VG"/vanguard_v*.pk3 "$VG"/zzz_vanguard_modules_*.pk3 "$VG"/qagame* "$VG"/tvgame* \
                 "$VG"/cgame* "$VG"/ui.* "$VG"/ui_* "$VG"/description.txt; do
            [ -e "$f" ] || continue
            mvlog "$f" "$UPD/previous/$(basename "$f")" || exit 1
        done
        for f in "$stage"/*; do
            name="$(basename "$f")"
            # Files only; omni-bot/ is handled below. A directory a future
            # release might add is left to a reinstall rather than risk
            # moving an admin-owned folder of the same name (maps/ ...).
            [ -d "$f" ] && continue
            if [ -e "$VG/$name" ]; then mvlog "$VG/$name" "$UPD/previous/$name" || exit 1; fi
        done
        # 2. the new files in
        for f in "$stage"/*; do
            name="$(basename "$f")"
            # Files only; omni-bot/ is handled below. A directory a future
            # release might add is left to a reinstall rather than risk
            # moving an admin-owned folder of the same name (maps/ ...).
            [ -d "$f" ] && continue
            mvlog "$f" "$VG/$name" || exit 1
        done
        # 3. Omni-bot: new runtime and scripts, but the admin's et/user and
        #    et/logs move over into the new tree. Only when the release
        #    brings a COMPLETE runtime (this server's bot library
        #    omnibot_et.<arch>.so, global_scripts/ and et/), the same rule
        #    as the installer's omnibot_prepare: a release without one
        #    (VanguardMod v0.25.0-dev2/-dev3 shipped none) must not swap a
        #    working runtime for nothing. The installed one is then kept
        #    and the console says so; its partial copy in the stage is
        #    deleted with $UPD below.
        if [ -f "$stage/omni-bot/omnibot_et.$arch.so" ] && [ -d "$stage/omni-bot/global_scripts" ] \
                && [ -d "$stage/omni-bot/et" ]; then
            rm -rf "$stage/omni-bot/et/user" "$stage/omni-bot/et/logs"
            mkdir -p "$stage/omni-bot/et"
            for f in user logs; do
                if [ -d "$VG/omni-bot/et/$f" ]; then mvlog "$VG/omni-bot/et/$f" "$stage/omni-bot/et/$f" || exit 1; fi
            done
            if [ -d "$VG/omni-bot" ]; then mvlog "$VG/omni-bot" "$UPD/previous/omni-bot" || exit 1; fi
            mvlog "$stage/omni-bot" "$VG/omni-bot" || exit 1
        else
            upd_warn "release $latest has no complete Omni-bot runtime (omnibot_et.$arch.so, global_scripts/, et/) - keeping the installed vanguard/omni-bot/"
        fi
    ) || rc=$?
    if [ "$rc" -ne 0 ]; then
        upd_warn "replacing the files failed - rolling back to ${installed:-the installed version}"
        tac "$undo" | while IFS=$'\t' read -r src dst; do mv -- "$dst" "$src" || true; done
        rm -rf "${UPD:?}"; return 0
    fi
    rm -rf "${PREV:?}"
    mv -- "$UPD/previous" "$PREV" || true
    printf 'vanguard_version=%s\nreplaced_at=%s\n' "${installed:-unknown}" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$PREV/.version" 2>/dev/null || true
    marker_set vanguard_version "$latest"
    marker_set vanguard_digest "$digest"
    marker_set previous_vanguard_version "${installed:-unknown}"
    marker_set auto_updated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    rm -rf "${UPD:?}"
    log "auto-update: VanguardMod $latest installed (${installed:-unknown} kept in .vg-previous/ for rollback)"
}

# profile_update: refresh the official profile files from
# PROFILE_REPO@PROFILE_REF when that ref moved. Same files and rules as the
# installer's install_profile (egg/install.sh): server.cfg, profile.cfg,
# mapcycle.cfg, omni-bot.cfg and maps/*.vgfun are package-owned and
# replaced; local.cfg, secrets.cfg and admin files are never touched.
profile_update() {
    local prof="$INSTALLED_PROFILE" sha old src f changed=0 tgz
    case "$prof" in cup|fun|insanity) ;; *) return 0 ;; esac   # custom: the admin's configs
    [ "$prof" = "$SERVER_PROFILE" ] || return 0                 # switch pending: needs a reinstall
    # Both end up in URLs: plain GitHub name characters only, no "..".
    if ! [[ "$PROFILE_REPO" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || ! [[ "$PROFILE_REF" =~ ^[A-Za-z0-9_./-]+$ ]] \
            || [[ "$PROFILE_REF" == *..* ]]; then
        upd_warn "PROFILE_REPO/PROFILE_REF contain unexpected characters - profile not refreshed"
        return 0
    fi
    # One cheap request: the commit the ref points to (40 hex digits).
    if ! sha="$(api_get -H 'Accept: application/vnd.github.sha' "$VG_UPDATE_API/repos/$PROFILE_REPO/commits/$PROFILE_REF")" \
            || ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
        upd_warn "could not check $PROFILE_REPO@$PROFILE_REF - starting with the installed profile"
        return 0
    fi
    old="$(marker_get profile_commit)"
    if [ "$sha" = "$old" ]; then
        log "auto-update: profile $prof is up to date ($PROFILE_REPO@${sha:0:7})"
        return 0
    fi
    rm -rf "${UPD:?}"
    mkdir -p "$UPD/st" || { upd_warn "cannot create $UPD - profile not refreshed"; return 0; }
    tgz="$UPD/st.tar.gz"
    # The exact commit just checked, so check and download cannot differ.
    if ! curl -fsSL --proto '=https,http' --connect-timeout 5 --max-time 60 -o "$tgz" \
            "$VG_UPDATE_CODELOAD/$PROFILE_REPO/tar.gz/$sha" \
            || ! tar xzf "$tgz" -C "$UPD/st" --strip-components=1 --wildcards '*/official-servers/*' 2>/dev/null; then
        upd_warn "download of $PROFILE_REPO@${sha:0:7} failed - starting with the installed profile"
        rm -rf "${UPD:?}"; return 0
    fi
    src="$UPD/st/official-servers/instances/$prof"
    if [ ! -f "$src/server.cfg" ] || [ ! -f "$src/profile.cfg" ]; then
        upd_warn "$PROFILE_REPO@${sha:0:7} has no complete profile '$prof' - starting with the installed profile"
        rm -rf "${UPD:?}"; return 0
    fi
    # Changed at all? Compare the package-owned set (files and *.vgfun).
    for f in server.cfg profile.cfg mapcycle.cfg omni-bot.cfg; do
        if [ -f "$src/$f" ]; then cmp -s "$src/$f" "$VG/$f" || changed=1
        elif [ -f "$VG/$f" ]; then changed=1; fi
    done
    # sha256sum lists name + checksum per file, so added, removed, renamed
    # and edited *.vgfun files all count as a change.
    if [ "$(cd "$src" && sha256sum maps/*.vgfun 2>/dev/null)" \
            != "$(cd "$VG" && sha256sum maps/*.vgfun 2>/dev/null)" ]; then
        changed=1
    fi
    if [ "$changed" = 1 ]; then
        # Copy next to the target, then rename: a crash in between leaves
        # either the old or the new file, never half of one.
        for f in server.cfg profile.cfg mapcycle.cfg omni-bot.cfg; do
            if [ -f "$src/$f" ]; then cp "$src/$f" "$VG/.$f.new" && mv -f "$VG/.$f.new" "$VG/$f"
            else rm -f "$VG/$f"; fi
        done
        mkdir -p "$VG/maps"
        rm -f "$VG"/maps/*.vgfun
        if [ -d "$src/maps" ]; then cp "$src"/maps/*.vgfun "$VG/maps/" 2>/dev/null || true; fi
        # Same step as in the installer: rewrite etconfig_server.cfg so the
        # engine's auto-generated cruft (comments, blank lines, stray
        # commands) does not pile up across refreshes, while every archived
        # cvar the operator set ("seta ...") is kept verbatim. Profile cvars
        # are re-applied from the refreshed profile.cfg on the next start, so
        # keeping them here is harmless; anything the operator wants to keep
        # permanently still belongs in local.cfg.
        if [ -f "$VG/etconfig_server.cfg" ]; then
            grep -E '^seta ' "$VG/etconfig_server.cfg" > "$UPD/etconfig.keep" || true
            mv -f "$UPD/etconfig.keep" "$VG/etconfig_server.cfg"
        fi
        log "auto-update: profile $prof updated to $PROFILE_REPO@${sha:0:7}"
    else
        log "auto-update: profile $prof is up to date ($PROFILE_REPO@${sha:0:7})"
    fi
    marker_set profile_commit "$sha"
    rm -rf "${UPD:?}"
}

if [ "$AUTO_UPDATE" = "1" ]; then
    if [ "$VG_VERSION" != "latest" ]; then
        log "auto-update: VG_VERSION is pinned to $VG_VERSION - no update"
    elif ! command -v curl >/dev/null 2>&1; then
        upd_warn "curl is missing in this Docker image - skipped (use ghcr.io/vanguardmod/gameserver:latest)"
    else
        # Subshells with set +e: like the FastDL sync, an unexpected error
        # must never stop the start.
        ( set +e; mod_update ) || upd_warn "mod update stopped unexpectedly - starting with the installed version"
        ( set +e; profile_update ) || upd_warn "profile update stopped unexpectedly - starting with the installed profile"
    fi
fi

# --- FastDL ------------------------------------------------------------------
# How ETLegacy uses it (src/server/sv_client.c, SV_SetupDownloadFile): a
# client that misses a pk3 asks the game server for e.g.
# "etmain/mymap.pk3"; with sv_wwwDownload 1 the server answers with the URL
# "<sv_wwwBaseURL>/etmain/mymap.pk3" and the client fetches it with libcurl.
# Only ETLegacy clients speak HTTPS (TLS 1.2+) and follow up to 5 redirects.
# ET 2.60b clients do neither: 2.60b ships libcurl 7.12.2 built without SSL
# (Enemy-Territory source: SConscript.curl "--without-ssl", src/wolf.vcproj
# with curl's Makefile.vc6) and never sets CURLOPT_FOLLOWLOCATION
# (dl_main_curl.c). Given an https URL, or an http URL that answers with a
# redirect, a 2.60b client reports "wwwdl fail" and falls back to the slow
# UDP download - or, with sv_wwwDlDisconnected 1 (below), ends with an
# error. So the game always gets sv_wwwBaseURL as http:// (egg 1.3.4), also
# when FASTDL_URL is https; the egg's own map sync keeps using FASTDL_URL
# as given. fastdl_http_check (below) asks the http URL once per start
# whether it answers 200 without a redirect and warns when it does not.
# The game server must
# hold the SAME file itself (it sends the file size and the pure checksums),
# so the web space and every game server need identical copies; the map
# sync below keeps them identical. The mod pk3 is already here (installer)
# and is put on the web space by the vanguardmod/vanguard-mod release workflow.
#
# Cvars, all written to secrets.cfg below so local.cfg can override them:
#   sv_allowDownload 1      required: without it ETL refuses every download
#                           before it even looks at sv_wwwDownload
#   sv_wwwDownload 1        redirect downloads to the web space
#   sv_wwwBaseURL           FASTDL_URL without a trailing slash (ETL adds
#                           the "/" itself; "//" in a path breaks some hosts)
#                           and with http:// instead of https:// (2.60b)
#   sv_wwwDlDisconnected 1  the client DISCONNECTS for the HTTP download
#                           and reconnects by itself when it is done (once
#                           per file). Was 0 up to egg v1.2.0, which broke
#                           long downloads (22 MB mod pk3 + maps on a slow
#                           line, bots playing). With 0 the client stays in
#                           CS_PRIMED, but while it downloads the server
#                           sends it NO packets (SV_SendClientMessages
#                           skips clients with a download name), so:
#                           - every broadcast command and configstring
#                             change is queued unacknowledged (12 bots
#                             alone: ~1.7 per second, measured on a rig
#                             with ETL 2.86.2); at 257 the server drops
#                             the player ("Server command overflow");
#                           - the client hears nothing for cl_timeout
#                             (200 s) and gives up ("Server connection
#                             timed out");
#                           - if it finishes just before that, the new
#                             cgame starts at command 0 of the connection
#                             and finds command 1 gone once more than 256
#                             have arrived: "CL_GetServerCommand: a
#                             reliable command was cycled out" (what a
#                             player got on the official fun server).
#                           With 1 the client holds no connection while it
#                           downloads and starts a fresh one afterwards.
#                           Costs: the slot is free meanwhile (someone may
#                           take it), and a failed HTTP download ends with
#                           an error instead of the UDP fallback (which
#                           has the same three limits). local.cfg can
#                           still set 0.
# sv_wwwFallbackURL stays unset: it would send clients whose HTTP download
# failed to a web page and quit their game; without it they fall back to
# the normal UDP download from this server.
#
# Limits for the map sync. Not panel variables on purpose (one knob,
# FASTDL_URL, is enough for hosts); the environment overrides exist for the
# tests and for admins who start the script by hand.
FASTDL_MAX_MB="${FASTDL_MAX_MB:-300}"             # per map; big custom maps are ~100 MB
FASTDL_MAX_FILES="${FASTDL_MAX_FILES:-500}"       # manifest entries considered
FASTDL_FILE_TIMEOUT="${FASTDL_FILE_TIMEOUT:-300}" # seconds per map download
FASTDL_BUDGET="${FASTDL_BUDGET:-900}"             # seconds for the whole sync
FASTDL_BASE=""
# FASTDL_BASE with http:// for the game cvar (see above); "" = FastDL off.
FASTDL_GAME_URL=""

# fastdl_warn: one prefix for every FastDL problem, easy to find in the
# console.
fastdl_warn() { log "WARNING: FastDL: $*"; }

if [ -n "$FASTDL_URL" ]; then
    # Strip trailing slashes, then accept only http(s) URLs made of plain
    # URL characters. The value ends up inside a quoted cfg line and in
    # curl's arguments, so quotes, ';', spaces, '\' and control characters
    # must never get through. An invalid URL only disables FastDL (warning);
    # it does not stop the server.
    candidate="$FASTDL_URL"
    while [ "${candidate%/}" != "$candidate" ]; do candidate="${candidate%/}"; done
    if printf '%s' "$candidate" | LC_ALL=C grep -Eq '^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~%/+-]*)?$'; then
        FASTDL_BASE="$candidate"
        FASTDL_GAME_URL="http://${candidate#*://}"
    else
        fastdl_warn "FASTDL_URL '$(cfg_text "$FASTDL_URL")' is not a plain http(s):// URL - FastDL disabled"
    fi
fi

# --- secrets.cfg: panel values -------------------------------------------------
# Regenerated on every start from the panel variables, so the panel is the
# single source of truth. server.cfg executes it right after profile.cfg.
# umask 077: the file holds passwords; only the server user may read it.
(
    umask 077
    {
        echo "// GENERATED by vanguard-start.sh at every start from the panel"
        echo "// variables (Startup tab). Do not edit: changes are overwritten."
        echo "// Override panel values in local.cfg, which runs after this file."
        echo "set rconpassword \"$RCON_PASSWORD\""
        echo "set g_password \"$SERVER_PASSWORD\""
        # Empty = that login is disabled (no referee / shoutcaster login; the
        # private slots of the cup profile stay reserved and unusable).
        echo "set refereePassword \"$REFEREE_PASSWORD\""
        echo "set shoutcastPassword \"$SHOUTCAST_PASSWORD\""
        echo "set sv_privatePassword \"$PRIVATE_PASSWORD\""
        echo "set sv_hostname \"$(cfg_text "$SERVER_NAME")\""
        if [ -n "$SERVER_MOTD" ]; then
            echo "set g_motd \"$(cfg_text "$SERVER_MOTD")\""
        fi
        if [ -n "$MAX_PLAYERS" ]; then
            echo "set sv_maxclients \"$MAX_PLAYERS\""
        fi
        if [ "$OMNIBOT" != "auto" ]; then
            echo "set omnibot_enable \"$OMNIBOT\""
        fi
        # The project's signed global ban list (no key needed); 0 opts out.
        echo "set vg_banlist \"$VG_BANLIST\""
        # FastDL redirect (see "FastDL" above). Written here, before
        # local.cfg runs, so an admin can still override any of the four.
        if [ -n "$FASTDL_BASE" ]; then
            echo "set sv_allowDownload \"1\""
            echo "set sv_wwwDownload \"1\""
            echo "set sv_wwwBaseURL \"$FASTDL_GAME_URL\""
            # 1 = disconnect while downloading, see the FastDL header above.
            echo "set sv_wwwDlDisconnected \"1\""
        fi
    } > "$VG/secrets.cfg"
)

# --- Omni-bot settings ---------------------------------------------------------
# Omni-bot reads <omnibot_path>/et/user/omni-bot.cfg. The profile's copy
# (vanguard/omni-bot.cfg, fun/insanity) is installed before every start so
# the server always returns to the profile values; the BOT_* variables then
# override single keys. Without a profile copy (cup, custom) an existing
# et/user/omni-bot.cfg is the admin's and only the BOT_* keys are changed.
OB_USER="$VG/omni-bot/et/user"
mkdir -p "$OB_USER" "$VG/omni-bot/et/logs"
if [ -f "$VG/omni-bot.cfg" ] && [ "$INSTALLED_PROFILE" != "custom" ]; then
    cp "$VG/omni-bot.cfg" "$OB_USER/omni-bot.cfg"
elif [ ! -f "$OB_USER/omni-bot.cfg" ]; then
    # Minimal settings; Omni-bot fills in defaults for everything else.
    printf '[ServerManager]\nMinBots = -1\nMaxBots = 8\nBalanceTeams = 1\nSaveConfigChanges = 0\n[Difficulty]\nCurrentDifficulty = 3\n' \
        > "$OB_USER/omni-bot.cfg"
fi

# set_ob_key KEY VALUE: replace "KEY = ..." in omni-bot.cfg (keys are unique
# across sections in Omni-bot's file).
set_ob_key() {
    if grep -qE "^[[:space:]]*$1[[:space:]]*=" "$OB_USER/omni-bot.cfg"; then
        sed -i -E "s/^([[:space:]]*$1[[:space:]]*=).*/\1 $2/" "$OB_USER/omni-bot.cfg"
    else
        log "WARNING: $1 not found in omni-bot.cfg, BOT override ignored"
    fi
}
# Empty or "profile" = keep the profile's value.
if [ -n "$BOT_MAXBOTS" ] && [ "$BOT_MAXBOTS" != "profile" ]; then
    is_int "$BOT_MAXBOTS" || die "BOT_MAXBOTS must be a number"
    set_ob_key MaxBots "$BOT_MAXBOTS"
fi
if [ -n "$BOT_MINBOTS" ] && [ "$BOT_MINBOTS" != "profile" ]; then
    case "$BOT_MINBOTS" in -1) ;; *) is_int "$BOT_MINBOTS" || die "BOT_MINBOTS must be -1 or a number" ;; esac
    set_ob_key MinBots "$BOT_MINBOTS"
fi
if [ -n "$BOT_DIFFICULTY" ] && [ "$BOT_DIFFICULTY" != "profile" ]; then
    case "$BOT_DIFFICULTY" in -1|0|1|2|3|4|5|6) ;; *) die "BOT_DIFFICULTY must be -1 (random) or 0-6" ;; esac
    set_ob_key CurrentDifficulty "$BOT_DIFFICULTY"
fi

# --- FastDL: custom map sync -------------------------------------------------
# <FASTDL_URL>/etmain/maps.txt lists the custom maps the game server must
# also have, in `sha256sum` output format:
#     <64 hex digits><two spaces><file name>.pk3
# (a "*" instead of the second space, as "sha256sum -b" writes it, is
# accepted; blank lines and lines starting with # are ignored). Every
# listed map that is missing in etmain/ or has another checksum is
# downloaded into etmain/.fastdl-tmp/, verified, and only then moved into
# place, so a broken or partial download never replaces a working map.
#
# Rules; breaking one skips that line with a warning:
#   - name: letters, digits, _ . + - only, ends in lowercase ".pk3", no
#     leading dot. That rules out "../x.pk3", "a/b.pk3" and absolute paths
#     (path traversal) and keeps the name safe in a URL without encoding.
#     The name is used exactly as written: ETL on Linux and the web server
#     both treat Map.pk3 and map.pk3 as different files.
#   - never the stock paks (pak0-2.pk3, mp_bin*.pk3) or anything named like
#     the mod (vanguard*, zzz_vanguard*): those belong to the installer, and
#     ETL refuses to hand out the stock paks anyway (FS_idPak).
#   - size <= FASTDL_MAX_MB, and the checksum must match after download.
# Maps that disappear from the manifest are NOT deleted here: removing
# files from a game server is left to the admin (file manager).
fastdl_sync() {
    local etmain="$DIR/etmain"
    local tmp="$DIR/etmain/.fastdl-tmp"
    local manifest max_bytes deadline line hash name have size n=0 got=0 skipped=0
    # Regexes in variables: bash applies =~ to an unquoted variable as a
    # regex, which avoids escaping spaces inside [[ ]].
    local line_re='^([0-9A-Fa-f]{64}) [ *](.+)$'
    local name_re='^[A-Za-z0-9_+-][A-Za-z0-9_.+-]{0,63}[.]pk3$'
    if ! command -v curl >/dev/null 2>&1; then
        fastdl_warn "curl is missing in this Docker image - map sync skipped (use ghcr.io/vanguardmod/gameserver:latest)"
        return 0
    fi
    if ! command -v sha256sum >/dev/null 2>&1; then
        fastdl_warn "sha256sum is missing - map sync skipped"
        return 0
    fi
    is_int "$FASTDL_MAX_MB" || { fastdl_warn "FASTDL_MAX_MB '$FASTDL_MAX_MB' is not a number - map sync skipped"; return 0; }
    max_bytes=$((FASTDL_MAX_MB * 1024 * 1024))
    deadline=$(( $(date +%s) + FASTDL_BUDGET ))
    # A leftover from an interrupted start is discarded; ${tmp:?} guards
    # the removal even though tmp is a fixed path below the server dir.
    rm -rf "${tmp:?}"
    mkdir -p "$tmp" || { fastdl_warn "cannot create $tmp - map sync skipped"; return 0; }

    # --proto/--proto-redir: only http(s), also after redirects (no file://
    # or other schemes through a crafted redirect). --max-filesize caps what
    # a server announces; the size check after the download covers servers
    # that send no length. -f: an HTTP error is a failure, not a saved page.
    local curl_common=(curl -fsSL --proto '=http,https' --proto-redir '=http,https'
                       --max-redirs 5 --connect-timeout 10)
    manifest="$tmp/maps.txt"
    if ! "${curl_common[@]}" --max-time 30 --max-filesize 1048576 \
            -o "$manifest" "$FASTDL_BASE/etmain/maps.txt"; then
        fastdl_warn "could not fetch $FASTDL_BASE/etmain/maps.txt - map sync skipped, starting with the maps already present"
        rm -rf "${tmp:?}"
        return 0
    fi

    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"                       # manifest saved on Windows
        case "$line" in ''|'#'*) continue ;; esac
        n=$((n + 1))
        if [ "$n" -gt "$FASTDL_MAX_FILES" ]; then
            fastdl_warn "maps.txt has more than $FASTDL_MAX_FILES entries - the rest is ignored"
            n=$((n - 1)); break
        fi
        if [ "$(date +%s)" -ge "$deadline" ]; then
            fastdl_warn "time budget of ${FASTDL_BUDGET}s used up - the remaining maps follow on the next start"
            break
        fi
        if [[ ! "$line" =~ $line_re ]]; then
            fastdl_warn "maps.txt entry $n is not '<sha256>  <name>.pk3' - skipped"
            skipped=$((skipped + 1)); continue
        fi
        hash="$(printf '%s' "${BASH_REMATCH[1]}" | tr 'A-F' 'a-f')"
        name="${BASH_REMATCH[2]}"
        if [[ ! "$name" =~ $name_re ]]; then
            fastdl_warn "maps.txt entry $n: refusing file name '$(cfg_text "$name")' (allowed: letters, digits, _ . + -, ending in .pk3)"
            skipped=$((skipped + 1)); continue
        fi
        case "$(printf '%s' "$name" | tr 'A-Z' 'a-z')" in
            pak[0-9]*.pk3|mp_bin*.pk3|vanguard*|zzz_vanguard*)
                fastdl_warn "maps.txt entry $n: '$name' is a stock or mod pk3, not a map - skipped"
                skipped=$((skipped + 1)); continue ;;
        esac
        if [ -f "$etmain/$name" ]; then
            have="$(sha256sum "$etmain/$name" | cut -d' ' -f1)"
            [ "$have" = "$hash" ] && continue      # already up to date
        fi
        if ! "${curl_common[@]}" --max-time "$FASTDL_FILE_TIMEOUT" --max-filesize "$max_bytes" \
                -o "$tmp/$name.part" "$FASTDL_BASE/etmain/$name"; then
            fastdl_warn "download of $name failed (missing on the web space, larger than ${FASTDL_MAX_MB} MB or too slow) - skipped"
            rm -f -- "${tmp:?}/$name.part"; skipped=$((skipped + 1)); continue
        fi
        size="$(wc -c < "$tmp/$name.part")"
        if [ "$size" -gt "$max_bytes" ]; then
            fastdl_warn "$name is larger than ${FASTDL_MAX_MB} MB - skipped"
            rm -f -- "${tmp:?}/$name.part"; skipped=$((skipped + 1)); continue
        fi
        have="$(sha256sum "$tmp/$name.part" | cut -d' ' -f1)"
        if [ "$have" != "$hash" ]; then
            fastdl_warn "$name: checksum mismatch (maps.txt $hash, downloaded $have) - not installed"
            rm -f -- "${tmp:?}/$name.part"; skipped=$((skipped + 1)); continue
        fi
        # Same file system, so mv is an atomic rename: the old map stays
        # complete until the new one is verified.
        mv -f -- "$tmp/$name.part" "$etmain/$name"
        log "FastDL: installed etmain/$name ($size bytes)"
        got=$((got + 1))
    done < "$manifest"

    rm -rf "${tmp:?}"
    log "FastDL: map sync done ($n listed, $got installed or updated, $skipped skipped)"
}

# fastdl_http_check: one HEAD request for a file every new player needs
# (the installed mod pk3; without one, the manifest) at the http:// URL the
# game hands out. Only 200 means an ET 2.60b client can download it; a
# redirect (typically http -> https), an error or no answer gets ONE
# warning. curl does not follow the redirect here (no -L): the client
# would not either. Never stops the start.
fastdl_http_check() {
    local f probe=etmain/maps.txt code loc
    command -v curl >/dev/null 2>&1 || return 0   # fastdl_sync warns about it
    for f in "$VG"/vanguard_v*.pk3; do
        if [ -f "$f" ]; then probe="vanguard/${f##*/}"; break; fi
    done
    read -r code loc < <(curl -sS -o /dev/null -I --proto '=http' --connect-timeout 5 --max-time 10 \
        -A "vanguardmod-pterodactyl-start" -w '%{http_code} %{redirect_url}\n' \
        "$FASTDL_GAME_URL/$probe" 2>/dev/null) || true
    if [ "${code:-000}" = 200 ]; then
        log "FastDL: $FASTDL_GAME_URL/$probe answers over plain http"
        return 0
    fi
    case "${code:-000}" in
        000) code="no answer" ;;
        *)   code="HTTP $code${loc:+, redirect to $loc}" ;;
    esac
    fastdl_warn "plain-http check of $FASTDL_GAME_URL/$probe failed ($code) - ET 2.60b clients cannot download over https; FastDL must serve plain http without a redirect"
}

if [ -n "$FASTDL_BASE" ]; then
    if [ "$FASTDL_GAME_URL" = "$FASTDL_BASE" ]; then
        log "FastDL: clients download from $FASTDL_GAME_URL"
    else
        log "FastDL: clients download from $FASTDL_GAME_URL (plain http for ET 2.60b; the map sync uses $FASTDL_BASE)"
    fi
    ( set +e; fastdl_http_check ) || true
    # Subshell with set +e: whatever goes wrong inside (a full disk, an
    # unexpected error), the start continues. The function already turns
    # every expected problem into a warning; this is the safety net for
    # the unexpected ones.
    ( set +e; fastdl_sync ) || fastdl_warn "map sync stopped unexpectedly - starting with the maps already present"
fi

# --- Global ban list -----------------------------------------------------------
# The mod enforces the VanguardMod global ban list when vg_banlist is 1
# (VG_BANLIST, written to secrets.cfg above), but it does NOT download the
# list: it verifies the signed file <fs_homepath>/<fs_game>/vanguardmod/
# banlist.txt (here: vanguard/vanguardmod/banlist.txt) at every map start
# and re-reads it within about a minute whenever the file changes, dropping
# players who are newly listed. Up to egg 1.3.3 nothing put that file on an
# egg server, so the list stayed empty and banned players could join.
#
# With VG_BANLIST=1 this section now:
#   - fetches the list once BEFORE etlded starts (bounded by curl's 20 s
#     timeout), so the first map already enforces the newest list
#   - starts a background loop that fetches it again every
#     VG_BANLIST_INTERVAL seconds (default 300, i.e. new bans reach the
#     server within about 6 minutes). Conditional GET: an unchanged list
#     costs one small "304 Not Modified" answer
#   - the loop watches this script's PID, which after the "exec" at the end
#     IS etlded's PID: it ends within 5 s after etlded ("quit", crash), and a
#     stop signal from tini (-g) ends it together with the process group.
#     Its stdin is /dev/null (it never eats console commands meant for
#     etlded) and its status lines go to banlist-fetch.log (one line per
#     change of status), never into the panel console
# Every problem only warns and keeps the file already on disk: a website
# outage must never keep the game server offline, and must never take away
# a list the server already has. The mod verifies the signature itself.
#
# VG_BANLIST_URL (hidden egg variable): where the list comes from, https
# only. VG_BANLIST_INTERVAL is not an egg variable: an override for admins
# who run this script by hand (60 s minimum). VG_BANLIST_MIN_INTERVAL is a
# test hook (tests/banlist.sh), like the VG_UPDATE_* URLs above.

# >>> banlist-fetch shared block >>>
# Fetch the VanguardMod global ban list (a signed "VGBANLIST 1" file) and
# install it atomically where the mod reads it. This block is kept
# BYTE-IDENTICAL in three places; change all of them together:
#   - egg/vanguard-start.sh       vanguardmod/vanguard-egg (Pterodactyl egg)
#   - egg/vanguard-start.sh       the dev egg (same file)
#   - banlist/fetch-banlist.sh    vanguardmod/vanguard-tools (cron/systemd)
# The tests of each repo pin the block's SHA-256, so an edit in one copy
# fails CI until the pinned value (and the other copies) are updated.
#
# Why the shell checks only the SHAPE and not the signature: the mod
# verifies the Ed25519 signature, the expiry and the serial (rollback
# guard) itself, at map start and whenever the file changes; the image has
# no tool to verify Ed25519. The shape check only makes sure that an error
# page, a captive-portal answer or a truncated download never replaces a
# good list on disk.
#
# Needs: bash 4+, curl, coreutils (head, tail, wc, mv), cmp, grep, sed.

BANLIST_DEFAULT_URL="https://vanguardmod.com/api/v1/banlist"
# The mod refuses lists larger than 4 MiB (VG_BL_MAX_BYTES), so a bigger
# answer is never useful; curl stops at this size too.
BANLIST_MAX_BYTES=4194304

# banlist_url_ok URL: true for a plain https:// URL. The value comes from an
# environment variable; quotes, spaces and control characters must never
# reach curl's arguments, and plain http is refused (the answer decides who
# can play, so it must come over TLS even though the mod checks the
# signature).
banlist_url_ok() {
    printf '%s' "$1" | LC_ALL=C grep -Eq '^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~%/+=?&-]*)?$'
}

# banlist_serial FILE: print the serial of a list file (line 2, "serial N",
# canonical decimal: no leading zero, at most 20 digits), or nothing.
banlist_serial() {
    sed -n -E '2s/^serial (0|[1-9][0-9]{0,19})$/\1/p' "$1" 2>/dev/null
}

# banlist_serial_lt A B: true when serial A is smaller than serial B. Both
# are canonical decimals (see banlist_serial), so the longer one is bigger
# and equal lengths compare as text. Shell arithmetic would overflow at
# 2^63, the contract allows up to 2^64-1.
banlist_serial_lt() {
    if [ "${#1}" -ne "${#2}" ]; then
        [ "${#1}" -lt "${#2}" ]
        return
    fi
    [[ "$1" < "$2" ]]
}

# banlist_shape_ok FILE: true when FILE looks like a complete "VGBANLIST 1"
# file: 1..4 MiB, no CR byte, first line "VGBANLIST 1", line 2 a serial,
# last line "sig <88 base64 chars>" ending in LF.
banlist_shape_ok() {
    local f="$1" size
    size=$(( $(wc -c 2>/dev/null < "$f" || echo 0) ))
    [ "$size" -gt 0 ] && [ "$size" -le "$BANLIST_MAX_BYTES" ] || return 1
    if LC_ALL=C grep -q $'\r' "$f"; then return 1; fi
    [ "$(head -n1 "$f")" = "VGBANLIST 1" ] || return 1
    [ -n "$(banlist_serial "$f")" ] || return 1
    tail -n1 "$f" | LC_ALL=C grep -Eqx 'sig [A-Za-z0-9+/]{86}==' || return 1
    # $(...) drops a trailing LF: empty output = the file ends with LF.
    [ -z "$(tail -c1 "$f")" ]
}

# banlist_validators HEADERS: set BL_ETAG and BL_LASTMOD from the response
# headers curl wrote (-D). After a redirect the file holds several
# responses; a status line starts a new one, so only the final answer's
# validators count. Values with control characters or over 200 bytes are
# dropped (they are sent back as request headers next time).
banlist_validators() {
    local line name value
    BL_ETAG=""
    BL_LASTMOD=""
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"
        case "$line" in
            HTTP/*) BL_ETAG=""; BL_LASTMOD=""; continue ;;
            *:*) ;;
            *) continue ;;
        esac
        name="${line%%:*}"
        value="${line#*:}"
        value="${value#"${value%%[! ]*}"}"
        if ! printf '%s' "$value" | LC_ALL=C grep -Eqx '[[:print:]]{1,200}'; then
            continue
        fi
        case "${name,,}" in
            etag) BL_ETAG="$value" ;;
            last-modified) BL_LASTMOD="$value" ;;
        esac
    done < "$1"
}

# banlist_fetch FILE URL: one conditional download of the list into FILE.
# Prints ONE short status line and returns
#   0  FILE was replaced by a newer list
#   1  nothing to do (304 Not Modified, or the same bytes again)
#   2  a problem; the current FILE is kept untouched
# Rules:
#   - temp files live in FILE's directory, so the final mv is an atomic
#     rename: the mod never reads a half-written list
#   - FILE is only rewritten when the bytes differ, so its size and mtime
#     change only on a real change (the mod re-reads the file when they do)
#   - an answer with a LOWER serial than the file on disk is refused: the
#     mod would ignore it as a rollback, and after the next map change the
#     server would have no list at all
#   - conditional GET: the ETag / Last-Modified of the last accepted answer
#     are stored next to FILE (<name>.etag, <name>.last-modified) and sent
#     back (If-None-Match / If-Modified-Since), so an unchanged list costs
#     one small 304 answer
banlist_fetch() {
    local dest="$1" url="$2" dir base tmp hdr code rc=0 serial cur why
    local -a args
    dir="$(dirname "$dest")"
    base="${dest%.txt}"
    if ! mkdir -p "$dir" 2>/dev/null; then
        echo "banlist: cannot create $dir - current file kept"
        return 2
    fi
    # Leftovers of a fetch that was killed mid-way (server stopped during
    # a download); an hour is far longer than any fetch can take.
    find "$dir" -maxdepth 1 -name '.banlist-fetch.*' -mmin +60 -delete 2>/dev/null || true
    tmp="$dir/.banlist-fetch.$BASHPID.part"
    hdr="$dir/.banlist-fetch.$BASHPID.hdr"
    # --proto/--proto-redir: https only, also after a redirect. No --fail:
    # the status code is read with -w so 304 and errors can be told apart.
    args=(-sS --proto '=https' --proto-redir '=https' --max-redirs 3
          --connect-timeout 10 --max-time 20 --max-filesize "$BANLIST_MAX_BYTES"
          -A "vanguardmod-banlist-fetch/1" -D "$hdr" -o "$tmp" -w '%{http_code}')
    # Validators only when there is a file they describe: a 304 without a
    # file would leave the server without a list.
    if [ -s "$dest" ]; then
        if [ -s "$base.etag" ]; then
            args+=(-H "If-None-Match: $(head -n1 "$base.etag")")
        fi
        if [ -s "$base.last-modified" ]; then
            args+=(-H "If-Modified-Since: $(head -n1 "$base.last-modified")")
        fi
    fi
    code="$(curl "${args[@]}" "$url" 2>/dev/null)" || rc=$?
    if [ "$rc" -ne 0 ]; then
        rm -f "$tmp" "$hdr"
        case "$rc" in
            6|7) why="server not reachable" ;;
            28) why="timed out" ;;
            35|51|58|60) why="TLS error $rc" ;;
            63) why="answer larger than 4 MiB" ;;
            *) why="curl error $rc" ;;
        esac
        echo "banlist: fetch failed ($why) - current file kept"
        return 2
    fi
    case "$code" in
        200) ;;
        304)
            rm -f "$tmp" "$hdr"
            echo "banlist: not modified"
            return 1 ;;
        *)
            rm -f "$tmp" "$hdr"
            echo "banlist: fetch failed (HTTP $code) - current file kept"
            return 2 ;;
    esac
    if ! banlist_shape_ok "$tmp"; then
        rm -f "$tmp" "$hdr"
        echo "banlist: the answer is not a complete VGBANLIST 1 file - current file kept"
        return 2
    fi
    serial="$(banlist_serial "$tmp")"
    cur=""
    if [ -f "$dest" ]; then cur="$(banlist_serial "$dest")"; fi
    if [ -n "$cur" ] && banlist_serial_lt "$serial" "$cur"; then
        rm -f "$tmp" "$hdr"
        echo "banlist: the server sent serial $serial, older than serial $cur on disk - current file kept"
        return 2
    fi
    banlist_validators "$hdr"
    rm -f "$hdr"
    if [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then
        rm -f "$tmp"
        rc=1
    elif mv -f "$tmp" "$dest"; then
        rc=0
    else
        rm -f "$tmp"
        echo "banlist: cannot replace $dest - current file kept"
        return 2
    fi
    # Remember the validators of the answer now on disk (or forget stale
    # ones the server no longer sends). Small files, written in place: a
    # broken one only costs one full download next time.
    if [ -n "$BL_ETAG" ]; then printf '%s\n' "$BL_ETAG" > "$base.etag"; else rm -f "$base.etag"; fi
    if [ -n "$BL_LASTMOD" ]; then printf '%s\n' "$BL_LASTMOD" > "$base.last-modified"; else rm -f "$base.last-modified"; fi
    if [ "$rc" -eq 0 ]; then
        echo "banlist: updated to serial $serial"
    else
        echo "banlist: unchanged (serial $serial)"
    fi
    return "$rc"
}

# banlist_loop PID FILE URL INTERVAL: fetch every INTERVAL seconds (plus a
# small random delay, so servers restarted together do not all ask at the
# same second) for as long as process PID lives. Logs a status line only
# when it differs from the previous one (with a UTC time stamp), so a long
# outage or a stream of "not modified" answers writes one line, not one
# per round. Waits in steps of at most 5 s and checks PID after each, so
# it ends within seconds after the server; it reads nothing from stdin.
banlist_loop() {
    local pid="$1" dest="$2" url="$3" interval="$4" step=5 waited jitter line last=""
    if [ "$interval" -lt "$step" ]; then step="$interval"; fi
    while :; do
        jitter=$(( RANDOM % (interval / 10 + 1) ))
        waited=0
        while [ "$waited" -lt $(( interval + jitter )) ]; do
            kill -0 "$pid" 2>/dev/null || return 0
            sleep "$step"
            waited=$(( waited + step ))
        done
        kill -0 "$pid" 2>/dev/null || return 0
        line="$(banlist_fetch "$dest" "$url")"
        if [ "$line" != "$last" ]; then
            printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$line"
            last="$line"
        fi
    done
}
# <<< banlist-fetch shared block <<<

banlist_warn() { log "WARNING: ban list: $*"; }
BANLIST_FILE="$VG/vanguardmod/banlist.txt"
BANLIST_URL="${VG_BANLIST_URL:-$BANLIST_DEFAULT_URL}"
BANLIST_INTERVAL="${VG_BANLIST_INTERVAL:-300}"
BANLIST_MIN_INTERVAL="${VG_BANLIST_MIN_INTERVAL:-60}"
BANLIST_LOOP=0
if [ "$VG_BANLIST" = "1" ]; then
    # A broken URL must not switch the list off (banned players would get
    # in): fall back to the official one and say so.
    if ! banlist_url_ok "$BANLIST_URL"; then
        banlist_warn "VG_BANLIST_URL '$(cfg_text "$BANLIST_URL")' is not a plain https:// URL - using $BANLIST_DEFAULT_URL"
        BANLIST_URL="$BANLIST_DEFAULT_URL"
    fi
    is_int "$BANLIST_MIN_INTERVAL" || BANLIST_MIN_INTERVAL=60
    if ! is_int "$BANLIST_INTERVAL"; then
        banlist_warn "VG_BANLIST_INTERVAL '$(cfg_text "$BANLIST_INTERVAL")' is not a number - using 300"
        BANLIST_INTERVAL=300
    elif [ "$BANLIST_INTERVAL" -lt "$BANLIST_MIN_INTERVAL" ]; then
        BANLIST_INTERVAL="$BANLIST_MIN_INTERVAL"
    elif [ "$BANLIST_INTERVAL" -gt 86400 ]; then
        BANLIST_INTERVAL=86400
    fi
    if ! command -v curl >/dev/null 2>&1; then
        banlist_warn "curl is missing in this Docker image - the list is not updated (use ghcr.io/vanguardmod/gameserver:latest)"
    else
        # Subshell with set +e, like the FastDL sync: nothing in here may
        # stop the start.
        log "$( (set +e; banlist_fetch "$BANLIST_FILE" "$BANLIST_URL") )"
        if [ ! -s "$BANLIST_FILE" ]; then
            banlist_warn "no list on disk yet - listed players are not refused until a fetch succeeds (retried every ${BANLIST_INTERVAL}s)"
        fi
        BANLIST_LOOP=1
    fi
fi

# --- Command line ----------------------------------------------------------------
# dedicated 2 = internet server (announced to the master servers),
# 1 = LAN only (not listed; used by CI).
DEDICATED=2
[ "$PUBLIC_SERVER" = "1" ] || DEDICATED=1

# +set before +exec: paths, port and memory must be known before the
# configs run. fs_basepath = fs_homepath = the server directory, so logs,
# games.log and the admin database appear in the panel's file manager
# (otherwise they would hide in ~/.etlegacy).
ARGS=(
    +set dedicated "$DEDICATED"
    +set net_port "$SERVER_PORT"
    +set fs_basepath "$DIR"
    +set fs_homepath "$DIR"
    +set fs_game vanguard
    +set com_hunkmegs "$HUNK_MEGS"
    +set omnibot_path "$VG/omni-bot"
)
# --- Match stats -----------------------------------------------------------------
# With STATS_KEY set, start server-tools' stats-shipper (baked into the
# image) in the background, then exec etlded below. Why this shape:
#   - etlded must stay the foreground process: it gets the panel's "quit"
#     on stdin and is what Wings watches. So the shipper is a background
#     child and this script still ends with "exec etlded".
#   - $$ is this shell's PID, and exec keeps the PID: after the exec it IS
#     etlded's PID. The shipper gets it as -parent-pid and exits on its own
#     when etlded is gone ("quit", crash). On a stop signal tini (-g)
#     signals the whole process group, the shipper included; it then makes
#     one last short send attempt and exits.
#   - Durability does not depend on a clean stop: matches are spooled to
#     disk before they are sent, so even a kill loses nothing; the next
#     start sends what is left.
#   - The key travels only in the environment (Wings already passes every
#     egg variable that way), never on a command line that `ps` or the
#     panel console would show.
# Every problem here only warns: stats must never keep the server offline.
stats_warn() { log "WARNING: stats: $*"; }
STATS_BIN="${STATS_BIN:-/usr/local/bin/vanguard-stats-shipper}"
if [ -n "$STATS_KEY" ]; then
    if [[ ! "$STATS_KEY" =~ ^vgm_[A-Za-z0-9]{20,80}$ ]]; then
        stats_warn "STATS_KEY does not look like a vanguardmod.com server key (vgm_...) - stats are off"
    elif [ ! -x "$STATS_BIN" ]; then
        stats_warn "$STATS_BIN not found - this Docker image predates egg-v1.2.0; stats are off (update the image)"
    else
        # games.log is what the shipper reads; the official profiles set it,
        # a custom profile may not. Placed before +exec server.cfg, so the
        # profile and local.cfg can still override it.
        ARGS+=(+set g_log games.log)
        STATS_LOG_FILE="$DIR/stats-shipper.log"
        log "stats: sending finished matches to $(cfg_text "$STATS_URL") (log: stats-shipper.log)"
        STATS_KEY="$STATS_KEY" STATS_URL="$STATS_URL" "$STATS_BIN" \
            -log "$VG/games.log" -state-dir "$DIR/.stats-shipper" -parent-pid "$$" \
            >"$STATS_LOG_FILE" 2>&1 </dev/null &
    fi
fi
# The key is not needed by etlded: drop it from the environment etlded
# inherits (a server-side Lua script could otherwise read it via os.getenv).
# Same for the repository token of the own release line (VG_TOKEN): only
# the auto-update above uses it.
unset STATS_KEY VG_TOKEN

# server.cfg chains the configs and starts the rotation (vstr d1).
ARGS+=(+exec server.cfg)
# MAP set: jump to that map after the rotation's first map (the rotation
# then continues from there with "nextmap").
if [ -n "$MAP" ]; then
    ARGS+=(+map "$MAP")
fi

# Ban-list refresh loop (see "Global ban list" above). Started last, right
# before the exec, so $$ is about to become etlded's PID.
if [ "$BANLIST_LOOP" = "1" ]; then
    log "ban list: refreshed every ${BANLIST_INTERVAL}s from $BANLIST_URL (log: banlist-fetch.log)"
    ( set +e; banlist_loop "$$" "$BANLIST_FILE" "$BANLIST_URL" "$BANLIST_INTERVAL" ) \
        >"$DIR/banlist-fetch.log" 2>&1 </dev/null &
fi

log "starting etlded on UDP port $SERVER_PORT (profile $INSTALLED_PROFILE)"
# exec: etlded becomes the process that receives the panel's "quit" on
# stdin and the stop signal; no shell stays in between.
exec "$DIR/etlded" "${ARGS[@]}"
