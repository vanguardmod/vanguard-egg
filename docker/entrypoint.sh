#!/bin/bash
# =============================================================================
# Entrypoint of ghcr.io/vanguardmod/gameserver (Pterodactyl yolk convention)
# -----------------------------------------------------------------------------
# Wings starts the container with the egg's startup line in $STARTUP, still
# containing {{VARIABLE}} placeholders, and every egg variable as an
# environment variable. Like the official yolks, this script turns each
# {{NAME}} into ${NAME} and evaluates the line, so startup lines may use
# shell syntax. For the VanguardMod egg the line is just
# "./vanguard-start.sh", which reads the variables itself.
# =============================================================================

# Fail on errors in this script; the server's own exit code is passed on
# because the evaluated line is the last command.
set -eo pipefail

cd /home/container || exit 1

# Internal Docker IP, exported for startup lines/scripts that need it (the
# yolks do the same). Empty if there is no default route; never fatal.
INTERNAL_IP="$(ip route get 1 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "src") {print $(i + 1); exit}}')" || true
export INTERNAL_IP

# Make the timezone of the node visible in logs if Wings passes TZ.
export TZ="${TZ:-UTC}"

if [ -z "${STARTUP:-}" ]; then
    echo "entrypoint: STARTUP is empty - this image is meant to be run by Pterodactyl (or set STARTUP yourself)" >&2
    exit 1
fi

# The VanguardMod egg starts ./vanguard-start.sh, which the installer
# writes. If it is missing, the installation never ran or broke off early;
# say what to do instead of a bare "No such file or directory" (exit 127).
first_word="${STARTUP%% *}"
case "$first_word" in
    ./*)
        if [ ! -e "$first_word" ]; then
            echo "entrypoint: $first_word not found - the installation is incomplete." >&2
            echo "entrypoint: use Settings -> Reinstall Server in the panel; the install log shows the cause." >&2
            exit 1
        fi
        ;;
esac

# {{NAME}} -> ${NAME}. Only the braces are rewritten; the shell expands the
# variables when the line is evaluated below.
MODIFIED_STARTUP="$(printf '%s' "$STARTUP" | sed -e 's/{{/${/g' -e 's/}}/}/g')"

# Echo the line like the yolks do. Our egg keeps passwords out of the
# startup line (vanguard-start.sh writes them to a 0600 cfg), so this
# never prints a secret for VanguardMod servers.
printf ':/home/container$ %s\n' "$MODIFIED_STARTUP"

# Plain eval (not "exec"), as in the yolks, so a host's custom startup line
# may chain commands. stdin ("quit" from the panel) is inherited, and tini
# runs with -g, so stop signals reach the whole process group anyway.
# vanguard-start.sh itself execs etlded, leaving no extra shell around it.
eval "$MODIFIED_STARTUP"
