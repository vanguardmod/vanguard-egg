#!/bin/sh
# =============================================================================
# fastdl-manifest.sh: (re)write etmain/maps.txt on a FastDL web space
# -----------------------------------------------------------------------------
# Usage (on the web space, e.g. in the Plesk SSH terminal):
#   sh fastdl-manifest.sh [ETMAIN_DIR]        default: the current directory
#
# One-liner without this file, same result for valid names:
#   cd ~/dl.example.com/etmain && sha256sum -- *.pk3 > maps.txt.tmp && mv maps.txt.tmp maps.txt
#
# Why it exists: game servers on the VanguardMod Pterodactyl egg (FASTDL_URL
# set, egg-v1.1.0) read <FASTDL_URL>/etmain/maps.txt at every start and copy
# each listed map into their own etmain/. ETLegacy needs the map on the game
# server AND on the web space, byte for byte, or clients get a checksum
# error; the manifest is how the game servers learn what to fetch and how
# they verify it. Run this after every map upload or replacement.
#
# Format: exactly the output of `sha256sum` ("<hash>  <name>"), so any
# sha256 tool can produce or check it. The start script parses it in
# egg/vanguard-start.sh (fastdl_sync); tests/fastdl.sh checks that both
# sides agree.
#
# Names the game servers would refuse anyway are left out here with a
# warning, so the manifest only lists what will really be synced: letters,
# digits, _ . + - only, lowercase ".pk3", no leading dot, at most 68
# characters; never the stock paks (pak0-2, mp_bin) or the mod's own pk3s
# (those are uploaded by the release workflow into vanguard/, not etmain/).
#
# POSIX sh on purpose: a chrooted Plesk shell may have no bash. Needs
# sha256sum (coreutils) or, as a fallback, openssl.
# =============================================================================

set -eu

DIR="${1:-.}"
cd "$DIR" || { echo "fastdl-manifest: cannot enter $DIR" >&2; exit 1; }

# hash FILE: print the sha256 of FILE in lowercase hex.
if command -v sha256sum >/dev/null 2>&1; then
    hash() { sha256sum -- "$1" | cut -d' ' -f1; }
elif command -v openssl >/dev/null 2>&1; then
    hash() { openssl dgst -sha256 -r -- "$1" | cut -d' ' -f1; }
else
    echo "fastdl-manifest: neither sha256sum nor openssl found" >&2
    exit 1
fi

# Write to a temp file and rename at the end: a game server starting while
# this runs reads either the old or the new manifest, never half of one.
TMP="maps.txt.tmp.$$"
trap 'rm -f -- "$TMP"' EXIT
: > "$TMP"

count=0
for f in *.pk3; do
    [ -f "$f" ] || continue            # no match: the glob stays literal
    # Same rules as fastdl_sync in egg/vanguard-start.sh.
    if ! printf '%s\n' "$f" | grep -Eq '^[A-Za-z0-9_+-][A-Za-z0-9_.+-]{0,63}[.]pk3$'; then
        echo "fastdl-manifest: skipping '$f' (allowed: letters, digits, _ . + -, ending in .pk3)" >&2
        continue
    fi
    case "$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')" in
        pak[0-9]*.pk3|mp_bin*.pk3|vanguard*|zzz_vanguard*)
            echo "fastdl-manifest: skipping '$f' (stock or mod pk3, not a custom map)" >&2
            continue ;;
    esac
    printf '%s  %s\n' "$(hash "$f")" "$f" >> "$TMP"
    count=$((count + 1))
done

# Web servers serve the file as is; make sure it is world-readable even
# under a restrictive umask.
chmod 644 "$TMP"
mv -f -- "$TMP" maps.txt
trap - EXIT
echo "fastdl-manifest: wrote $(pwd)/maps.txt ($count maps)"
