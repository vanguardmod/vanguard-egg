# =============================================================================
# ghcr.io/vanguardmod/gameserver - runtime image for VanguardMod servers
# -----------------------------------------------------------------------------
# Runs an ETLegacy dedicated server (etlded) with VanguardMod under
# Pterodactyl. The image holds NO game files: the egg's install script puts
# etlded, the paks and the mod into the server volume (/home/container), so
# one image serves every ETLegacy/VanguardMod version and the image itself
# rarely changes.
#
# Choices (details in README.md, "The Docker image"):
#   - debian:trixie-slim: small, glibc-based (the ETLegacy and VanguardMod
#     Linux builds are glibc binaries; Alpine/musl cannot run them), current
#     Debian stable with security updates; multi-arch (amd64 + arm64).
#   - 64-bit only. etlded.x86_64/.aarch64 need libc/libm/libdl/librt/
#     libpthread (all in libc6); qagame and the Omni-bot runtime additionally
#     need libstdc++6 and libgcc-s1. No 32-bit (i386) libraries: the egg
#     installs the 64-bit engine and a 64-bit engine only loads 64-bit mods.
#   - ca-certificates: TLS trust store for anything the server fetches over
#     HTTPS (global ban-list redirects, the FastDL map sync).
#   - curl: vanguard-start.sh downloads the FastDL map manifest and the
#     custom maps with it (egg-v1.1.0, only when FASTDL_URL is set); about
#     1 MB with its libraries. Without it the start script skips the map
#     sync with a warning, so an older image still starts.
#   - unzip: the start script's auto-update (egg-v1.1.0) unpacks a new
#     VanguardMod server ZIP with it; without it the update is skipped
#     with a warning.
#   - tini as PID 1: forwards signals to the server and reaps zombie
#     processes; without it a stop signal can be lost on PID 1.
#   - iproute2: the entrypoint exports INTERNAL_IP like the Pterodactyl yolks.
#   - vanguard-stats-shipper (egg-v1.2.0): server-tools' match-stats
#     companion, started by vanguard-start.sh only when the panel variable
#     STATS_KEY is set. Static Go binary (~6 MB, no libraries), pinned to
#     one release and checked against its SHA-256 per architecture, so a
#     rebuild can never pull a different binary silently. Bump
#     STATS_SHIPPER_VERSION and both digests together (digests from the
#     release's SHA256SUMS; v0.2.0 on 2026-12-09 adds the game-mode
#     results that mod v0.18.0+ servers log).
#   - user "container" (uid/gid 988, Wings' default) and WORKDIR
#     /home/container, the Pterodactyl yolk conventions.
# No secrets are baked in; every value comes from the panel at runtime.
# =============================================================================

FROM debian:trixie-slim

# OCI labels: the "source" label links the ghcr package to the repository,
# so the package inherits the repo's visibility page and README link.
LABEL org.opencontainers.image.title="VanguardMod game server" \
      org.opencontainers.image.description="Runtime image for VanguardMod (ETLegacy) servers on Pterodactyl" \
      org.opencontainers.image.source="https://github.com/vanguardmod/vanguard-egg" \
      org.opencontainers.image.url="https://vanguardmod.com" \
      org.opencontainers.image.licenses="MIT"

# One layer: install, then drop the apt lists (they are only needed while
# installing and would add ~20 MB). --no-install-recommends keeps the image
# to exactly the libraries listed above.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        iproute2 \
        libgcc-s1 \
        libstdc++6 \
        tini \
        unzip \
 && rm -rf /var/lib/apt/lists/* \
 && groupadd --gid 988 container \
 && useradd --uid 988 --gid 988 --home-dir /home/container --create-home \
        --shell /bin/bash container

# Match-stats companion (see the header). TARGETARCH is set by buildx
# (amd64/arm64); a plain "docker build" without buildx falls back to the
# build host's architecture via dpkg. curl is already installed above.
ARG STATS_SHIPPER_VERSION=0.2.0
ARG STATS_SHIPPER_SHA256_X86_64=9f96a91f7e1da2187484e7a5e9d38bbd7b7d455bc700f8ff7644bff1c31e5731
ARG STATS_SHIPPER_SHA256_AARCH64=e1ea842f1b411af975df7560279a74948ed56c4c887c8f4e9bc45bbcb5be0ed3
ARG TARGETARCH
RUN set -eu; \
    arch="${TARGETARCH:-$(dpkg --print-architecture)}"; \
    case "$arch" in \
        amd64) asset=linux-x86_64;  sum="$STATS_SHIPPER_SHA256_X86_64" ;; \
        arm64) asset=linux-aarch64; sum="$STATS_SHIPPER_SHA256_AARCH64" ;; \
        *) echo "unsupported architecture $arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --retry 3 -o /usr/local/bin/vanguard-stats-shipper \
        "https://github.com/vanguardmod/vanguard-tools/releases/download/stats-shipper-v${STATS_SHIPPER_VERSION}/vanguard-stats-shipper-${asset}"; \
    echo "$sum  /usr/local/bin/vanguard-stats-shipper" | sha256sum -c -; \
    chmod 0755 /usr/local/bin/vanguard-stats-shipper; \
    /usr/local/bin/vanguard-stats-shipper -version

COPY --chmod=0755 entrypoint.sh /entrypoint.sh

# Wings mounts the server volume here and starts the container as the
# unprivileged user; USER/HOME match so a local "docker run" behaves alike.
USER container
ENV USER=container HOME=/home/container
WORKDIR /home/container

# STOPSIGNAL stays SIGTERM: the panel normally stops the server with "quit"
# on stdin (egg config.stop); SIGTERM is the fallback and etlded exits on it.
ENTRYPOINT ["/usr/bin/tini", "-g", "--"]
CMD ["/entrypoint.sh"]
