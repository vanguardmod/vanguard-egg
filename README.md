# VanguardMod for Pterodactyl

[Deutsch](README.de.md)

A [Pterodactyl](https://pterodactyl.io) egg and a Docker image for
[VanguardMod](https://vanguardmod.com) game servers, the competitive
Wolfenstein: Enemy Territory mod built on [ETLegacy](https://www.etlegacy.com).
Any host running Pterodactyl can offer VanguardMod servers with it.

- **Egg:** [`egg-vanguardmod.json`](egg-vanguardmod.json), also attached to
  every [release](https://github.com/vanguardmod/vanguard-egg/releases)
  (`releases/latest/download/egg-vanguardmod.json`)
- **Image:** `ghcr.io/vanguardmod/gameserver` (linux/amd64 and linux/arm64)
- **Licence:** MIT (this repository). VanguardMod itself is GPL-3.0-or-later;
  the retail ET assets (pak0-2) are downloaded from ETLegacy's mirror at
  install time and are not part of this repository or the image.

What the egg does:

- installs the **latest ETLegacy** release by default (or a version you pin)
  and the **latest VanguardMod** release (or a version you pin)
- installs one of the **official server profiles**, the same ones the
  VanguardMod project servers use: `cup`, `fun` or `insanity`; or `custom`,
  which leaves your own configs alone
- updates everything on **Reinstall** and keeps your own settings
- keeps passwords out of the startup line and out of the egg

> **"Latest ETLegacy" is tested every week.** The CI of this repository
> installs the newest ETLegacy and VanguardMod releases every Monday, boots
> every profile on x86_64 and arm64, and checks that the mod loads, the
> profile is active, bots join and the server stops cleanly. A new ETLegacy
> release that breaks VanguardMod shows up there first.
> [![CI](https://github.com/vanguardmod/vanguard-egg/actions/workflows/ci.yml/badge.svg)](https://github.com/vanguardmod/vanguard-egg/actions/workflows/ci.yml)

## Contents

- [Importing the egg](#importing-the-egg)
- [Creating the three servers](#creating-the-three-servers)
- [Variables](#variables)
- [Files: what the egg owns and what you own](#files-what-the-egg-owns-and-what-you-own)
- [Updating](#updating)
- [Pinning versions](#pinning-versions)
- [FastDL (fast downloads)](#fastdl-fast-downloads)
- [Match stats](#match-stats)
- [Global ban list](#global-ban-list)
- [Troubleshooting](#troubleshooting)
- [The Docker image](#the-docker-image)
- [Development](#development)
- [Project repositories](#project-repositories)

## Importing the egg

1. Download [`egg-vanguardmod.json`](https://github.com/vanguardmod/vanguard-egg/releases/latest/download/egg-vanguardmod.json).
2. Panel: **Admin → Nests**. Create a nest (for example "Wolfenstein") or use
   an existing one.
3. **Import Egg**, choose the file, select the nest, **Save**.

**Updating the egg** (a new egg release): Admin → Nests → the VanguardMod
egg → **Update Egg** (top right), choose the new `egg-vanguardmod.json`,
then **Settings → Reinstall Server** on every VanguardMod server. Use
**Update Egg**, not **Import Egg**: an import creates a second egg next to
the old one, and your servers keep using the old one.

> **Egg v1.2.0 and v1.3.0 cannot install** in the panel: the panel cuts
> install scripts after 65,535 bytes (a MySQL `TEXT` column) without an
> error, and those two eggs were larger. The install log ends with
> `unexpected EOF while looking for matching` in step `profile`. Update
> the egg to **v1.3.1 or newer** and reinstall. Since v1.3.1 the egg only
> carries a small bootstrap (about 5 KB): it downloads the full installer
> `install.sh` from the same GitHub release (the URL contains the egg
> version), checks its SHA-256 against the value built into the egg and
> only then runs it; a different or broken download stops the
> installation with a clear error.

The egg uses the installer image `ghcr.io/parkervcp/installers:debian` and the
runtime image `ghcr.io/vanguardmod/gameserver:latest`. Your nodes need
outbound HTTPS to `www.etlegacy.com`, `mirror.etlegacy.com`, `github.com`,
`api.github.com`, `codeload.github.com`, `objects.githubusercontent.com`
and `release-assets.githubusercontent.com` (GitHub's release downloads:
the installer itself since egg v1.3.1) during installation.

## Creating the three servers

Create one server per profile (**Admin → Servers → Create New**), nest and egg
as imported above. Each needs one **UDP** port allocation; ET uses UDP only
(open the port for UDP in the node's firewall; TCP is not needed).

| | cup | fun | insanity |
|---|---|---|---|
| What | Competitive 6v6 stopwatch, cup cvar rules, no fun mode, no bots | Fun mode (double jump, throwing knives, dog tags, sprees), Omni-bots fill to 12 | Fun mode turned up: every map a different weapon war, per-map fun settings, bots |
| `SERVER_PROFILE` | `cup` | `fun` | `insanity` |
| Slots (profile) | 14 (12 + 2 private) | 26 | 22 |
| CPU limit | 100 % | 150 % | 150 % |
| Memory | 512 MB | 768 MB | 768 MB |
| Disk | 2 GB | 2 GB | 2 GB |
| Port (example) | 27960/udp | 27961/udp | 27962/udp |

Notes on the numbers: etlded runs the game in one thread, so one core
(100 %) is enough for a full cup server; bots add AI work in the same
thread, the extra 50 % absorbs map loads and peaks. A server with 12 bots
used about 150 MB of memory in our tests; the limits leave room for
long-running maps and demos. One installation takes about 360 MB of disk
(engine, the 260 MB retail paks, the mod) and needs about 1 GB free while
installing (downloads are unpacked inside the server volume); the rest is
for logs.

Then, in the server's **Startup** tab:

- set **RCON Password** (required, at least 8 characters, different per server); for `cup` also the referee and private-slot passwords
- set **Server Name**. Please do not call your server "Official": that name
  is reserved for the VanguardMod project's own servers
- leave the versions at `latest` unless you want to pin them

## Variables

| Variable | Default | Meaning |
|---|---|---|
| `SERVER_NAME` | `^7Vanguard^1Mod ^7Server` | Server browser name, ET colour codes allowed |
| `SERVER_PROFILE` | `fun` | `cup`, `fun`, `insanity` or `custom`; applied by **Reinstall** |
| `RCON_PASSWORD` | *(none, required)* | Remote console password, 8+ characters, no `"` `;` `\` |
| `SERVER_PASSWORD` | *(empty)* | Join password; empty = public |
| `REFEREE_PASSWORD` | *(empty)* | Referee login (`/ref`); empty = disabled |
| `SHOUTCAST_PASSWORD` | *(empty)* | Shoutcaster login (`/sclogin`); empty = disabled |
| `PRIVATE_PASSWORD` | *(empty)* | Private slots (cup reserves 2); empty = the slots stay unusable |
| `MAX_PLAYERS` | *(empty)* | Slots incl. bots; empty = the profile's value |
| `MAP` | *(empty)* | Start map; empty = the profile's rotation |
| `SERVER_MOTD` | *(empty)* | Connect message; empty = the profile's |
| `OMNIBOT` | `auto` | `auto` = profile decides, `1` on, `0` off |
| `BOT_MAXBOTS` | *(empty)* | Bots fill the server up to this many players |
| `BOT_MINBOTS` | *(empty)* | Bots that always stay (`-1` = none) |
| `BOT_DIFFICULTY` | *(empty)* | `0`-`6`, `-1` = random per bot |
| `VG_VERSION` | `latest` | VanguardMod version, e.g. `0.13.1` |
| `ETL_VERSION` | `latest` | ETLegacy version, e.g. `2.86.2` |
| `AUTO_UPDATE` | `1` | `1` = install a newer VanguardMod release and refresh the profile files at every start (only with `VG_VERSION=latest`), see [Updating](#updating); `0` = only on Reinstall |
| `HUNK_MEGS` | `256` | Engine memory pool in MB (admin-only) |
| `PUBLIC_SERVER` | `1` | `1` = listed on the master servers, `0` = unlisted |
| `VG_BANLIST` | `1` | Refuse players on the VanguardMod global ban list (no key needed); the server downloads the signed list at every start and every 5 minutes, see [Global ban list](#global-ban-list). `0` = off |
| `FASTDL_URL` | *(empty)* | Web space for fast HTTP downloads, e.g. `https://dl.example.com`; the game is always given its `http://` form (ET 2.60b clients), so the web space must also answer over plain http without a redirect; also syncs custom maps, see [FastDL](#fastdl-fast-downloads) |
| `STATS_KEY` | *(empty)* | Server key `vgm_…` with the ability `matches.submit` from vanguardmod.com; sends finished matches to the website, see [Match stats](#match-stats). Empty = off |
| `STATS_URL` | `https://vanguardmod.com` | Hidden: website that receives the match stats (https only) |
| `VG_BANLIST_URL` | `https://vanguardmod.com/api/v1/banlist` | Hidden: where the signed global ban list is downloaded from (https only; change only for a test site) |
| `ETL_ARCH` | `auto` | Hidden: force `x86_64` or `aarch64` |
| `ETL_DOWNLOAD_URL` | *(empty)* | Hidden: direct URL of an ETLegacy `.tar.gz`, bypasses the etlegacy.com lookup |
| `PROFILE_REPO`, `PROFILE_REF` | `vanguardmod/vanguard-tools`, `main` | Hidden: where the official profiles come from |

Empty BOT values keep the profile's values. Secrets never have defaults in
the egg; the start script writes them to `vanguard/secrets.cfg` (mode 0600)
at every start, so they do not appear in the console.

## Files: what the egg owns and what you own

Everything lives in the server's home directory (`/home/container`), which
is both `fs_basepath` and `fs_homepath`, so logs and the admin database are
visible in the panel's file manager.

| File | Owner | On reinstall |
|---|---|---|
| `etlded`, `etmain/*.cfg` | egg | replaced |
| `etmain/pak0-2.pk3` | egg | kept if the checksum matches |
| `vanguard/qagame*`, `tvgame*`, `vanguard_v*.pk3` | egg | replaced (old pk3 removed) |
| `vanguard/omni-bot/` (except `et/user/`, `et/logs/`) | egg | replaced when the release carries a complete Omni-bot runtime, otherwise kept (egg v1.3.3+, warning in the install log) |
| `vanguard/server.cfg`, `profile.cfg`, `mapcycle.cfg`, `omni-bot.cfg`, `maps/*.vgfun` | egg (profile) | replaced, except with `custom` |
| `vanguard/secrets.cfg` | egg | rewritten from the panel at every start |
| `etmain/<map>.pk3` listed in the FastDL `maps.txt` | web space | downloaded/replaced at every start when missing or changed; never deleted |
| `vanguard/local.cfg` | **you** | never touched |
| `vanguard/vanguardmod/banlist.txt` (+ `banlist.etag`, `banlist.last-modified`) | vanguardmod.com (with `VG_BANLIST=1`) | downloaded at every start and every 5 minutes; replaced only by a newer, complete list |
| `vanguard/vg_adminlevels.cfg`, `vg_admin.db`, `vanguardmod/` (everything else in it), `games.log` | **you** | never touched |
| everything with `SERVER_PROFILE=custom` | **you** | never touched |

Config order: `server.cfg` runs `profile.cfg` → `secrets.cfg` (panel values) →
`local.cfg` (yours) → `mapcycle.cfg`. Anything in `local.cfg` therefore wins
over the profile and the panel. A reinstall with an official profile also
rewrites `vanguard/etconfig_server.cfg` (the engine's saved cvars): the
cvars you archived with `seta` are kept, while the engine's auto-generated
cruft is dropped and each profile re-applies its own values from
`profile.cfg` at the next start. Put permanent changes in `local.cfg`.

## Updating

**Automatically on restart (egg v1.1.0+).** With `AUTO_UPDATE=1` (the
default) and `VG_VERSION=latest`, every start checks GitHub first:

- a **newer VanguardMod release** is downloaded, checked against the
  SHA-256 checksum GitHub publishes for the release file, unpacked into a
  staging folder and then swapped in (mod pk3, qagame/tvgame, Omni-bot
  runtime). The console says `auto-update: update v0.13.1 -> v0.14.0` or
  `auto-update: VanguardMod v0.14.0 is up to date`.
- a release **re-published under the same version** (egg v1.3.2+) is
  caught too: the installer records the SHA-256 of the server file, and
  when GitHub's checksum for that version changes the start downloads it
  again (`auto-update: v0.24.1 was re-published (server.zip digest
  changed) - refreshing`). Without this a server kept the old pk3 while
  players downloaded the new one, and their game re-downloaded it forever.
  Servers installed with an older egg get this after one **Reinstall**.
- **only forward, by version, not by text** (egg v1.3.4+): versions are
  ordered like the version check on vanguardmod.com orders them.
  `v0.25.0-dev3` is older than `v0.25.0`, `-dev2` is older than `-dev10`,
  `v0.7.2.3` lies between `v0.7.2` and `v0.7.4`, and a `-xN` build counts
  as its release (`v0.24.1-x3` = `v0.24.1`, `x3` < `x4`). A release that
  is not newer is never installed (`installed … is newer than the latest
  release … - kept`). When the order is not certain (a version it cannot
  read), nothing changes (`cannot tell whether … is newer …`).
- **a build that is not a plain public release stays** (egg v1.3.4+): when
  the installed version has anything after `X.Y.Z` (`-x3`, `-dev2`,
  `-rc1`, a `git describe` tail …), it was installed on purpose (pinned,
  or with another egg), and a public release never replaces it on its
  own. The console says `auto-update: installed v0.24.1-x3 is a
  non-public build; auto-update skipped (newest public: v0.24.2).
  Reinstall to switch to the public build.` A **Reinstall** installs the
  public release; a server on a plain release (`v0.24.1`) updates as
  before.
- **own release line** (egg v1.3.4+, used by the dev egg): with `VG_REPO`
  set to another repository and its read-only token in `VG_TOKEN`, the
  update follows only the releases of that repository (the highest
  version; pre-releases too with `VG_PRERELEASE=1`, drafts never) through
  the GitHub API, and never looks at `vanguardmod/vanguard-mod`. The
  token is not passed on to the game server process.
- the replaced files move to **`.vg-previous/`** in the server folder (one
  version is kept). They leave `vanguard/` on purpose: an old pk3 there
  would still be on the pure server's search path.
- the **official profile** (`cup`, `fun`, `insanity`) is refreshed from
  `PROFILE_REPO@PROFILE_REF` when that ref has a new commit. `custom` is
  never touched.
- **never touched:** `local.cfg`, `secrets.cfg`, `vg_adminlevels.cfg`,
  `vg_admin.db`, the Omni-bot `et/user/` settings and logs.
- the **Omni-bot runtime is only replaced by a complete one** (egg
  v1.3.3+): a release without the bot library of the server's
  architecture (`omnibot_et.x86_64.so` / `omnibot_et.aarch64.so`),
  `global_scripts/` and `et/` keeps the installed runtime and logs
  `WARNING: auto-update: release ... has no complete Omni-bot runtime`.
  The installer (Reinstall) follows the same rule. Why: two VanguardMod
  dev builds were published without Omni-bot, and a reinstall deleted
  the bots.
- **failures only warn** (GitHub down or rate-limited, bad checksum, disk
  full): the server starts with the installed version. The check times
  out after 3 s (connect) / 8 s (total), so an unreachable GitHub delays
  the start by seconds.
- a **pinned `VG_VERSION`** (e.g. `0.13.1`) never updates, neither mod
  nor profile.
- **VanguardMod v0.16.0 and later need egg v1.3.1 or newer** (v1.3.0
  had the right start script but cannot install, see
  [Importing the egg](#importing-the-egg)) to update
  automatically. Their pk3 is named with zero-padded numbers
  (`vanguard_v000.016.000.pk3` instead of `vanguard_v0.16.0.pk3`) so
  that players who still have an old pk3 in their `vanguard/` folder
  load the newest one: ETLegacy loads the pk3s of a folder sorted by
  name and the last one wins, and `vanguard_v0.8.0.pk3` used to sort
  after `vanguard_v0.15.0.pk3`. The start script of older eggs only
  looks for `vanguard_v0.16.0.pk3`, warns `release v0.16.0 has no
  vanguard/vanguard_v0.16.0.pk3 - keeping v0.15.0` and keeps running
  the installed version. Fix: **Update Egg** with the new egg file and
  **reinstall** once; the start script is written by the installer.

Rollback: set `VG_VERSION` to the old version (shown as
`previous_vanguard_version` in `vanguard/.egg-installed`) and reinstall,
or stop the server and move the files from `.vg-previous/` back into
`vanguard/` (and the new pk3 out). The ETLegacy engine itself is only
updated by a reinstall.

With FastDL, the release workflow uploads each new mod pk3 to the web
space and keeps the previous versions there, so players on a server that
has not restarted yet still download the version that server runs.

**By hand: Settings → Reinstall Server**. With `latest` this installs the newest
ETLegacy and VanguardMod releases and the current profile files. Your
`local.cfg`, admin database, ban cache and logs stay. Connected players get
the new mod pk3 automatically on their next connect.

To switch profiles, change `SERVER_PROFILE` and reinstall.

The image (`ghcr.io/vanguardmod/gameserver:latest`) is rebuilt weekly with
Debian security updates; Wings pulls it on the next server start.

## Pinning versions

- `ETL_VERSION=2.86.2` installs exactly that ETLegacy version (any version
  listed on <https://www.etlegacy.com/download/release/list>).
- `VG_VERSION=0.13.1` installs that VanguardMod release.
- `PROFILE_REF=<tag or commit>` (admin) pins the profile files.
- The image has date tags, for example `ghcr.io/vanguardmod/gameserver:2026-12-06`;
  set it under the server's **Docker Image** to pin it.

Pinned versions only change when you change them and reinstall.

## FastDL (fast downloads)

Players who miss a pk3 (a new VanguardMod version, a custom map) normally
download it from the game server itself, over UDP at a few hundred KB/s.
With **FastDL** the game server sends them to a web space instead, and
they download over HTTP at full speed. Since egg v1.1.0 one variable
switches it on: **`FASTDL_URL`**, e.g. `https://dl.example.com`.

**Web space layout.** ETLegacy asks for `<FASTDL_URL>/<folder>/<file>`,
exactly as the file is named on the game server (case-sensitive):

```
<FASTDL_URL>/vanguard/vanguard_v000.016.000.pk3  the mod (v0.16.0+; up to v0.15.0 vanguard_v0.14.0.pk3 etc.; and zzz_vanguard_modules_*.pk3)
<FASTDL_URL>/etmain/mymap.pk3                 custom maps
<FASTDL_URL>/etmain/maps.txt                  manifest of the custom maps (see below)
```

**What the start script does when `FASTDL_URL` is set:**

- writes `sv_allowDownload 1`, `sv_wwwDownload 1`, `sv_wwwBaseURL` (the URL
  without a trailing `/`, **always with `http://`**, see below) and
  `sv_wwwDlDisconnected 1` into
  `vanguard/secrets.cfg`; `local.cfg` can override each of them.
  `sv_wwwDlDisconnected 1` (since egg v1.3.0, before: `0`) makes the
  player leave the server while the download runs and reconnect by
  itself afterwards. With `0` the server keeps queueing every chat line,
  kill message and player update (bots!) for the downloading player;
  after a long download (the mod pk3 is over 20 MB, plus maps) more than
  the engine's 256 buffered commands had piled up, and the player was
  dropped with *"CL_GetServerCommand: a reliable command was cycled
  out"*. The price of `1`: the slot is free during the download, and a
  failed HTTP download ends with an error instead of a slow UDP
  download from the game server;
- fetches `<FASTDL_URL>/etmain/maps.txt` and downloads every listed map
  that is missing in `etmain/` or differs from it. Each map is checked
  against its sha256 before it replaces anything; names must be plain
  `name.pk3` (letters, digits, `_ . + -`), stock paks and mod pk3s are
  refused, the limit is 300 MB per map and 15 minutes for the whole sync.
  Maps removed from the manifest stay on the server (delete them in the
  file manager).
- checks once per start (egg v1.3.4+) that the `http://` URL serves the
  installed mod pk3 with `200` and **no redirect**; otherwise one
  `WARNING: FastDL: plain-http check of … failed (…)` names the answer
  (for example `HTTP 301, redirect to https://…`).
- **never blocks the start:** an unreachable web space, a bad checksum or
  an invalid URL only prints `WARNING: FastDL: …` in the console.

Why the maps must be on the game server too: ETLegacy tells the player
the file size and checksum from its own copy, so the game server and the
web space need the identical file. The manifest keeps them identical; you
upload a map once, to the web space.

**`maps.txt`** is plain `sha256sum` output, one line per map:

```
3f2c…e91a  mymap.pk3
```

Regenerate it after every map upload, either with
[`tools/fastdl-manifest.sh`](tools/fastdl-manifest.sh) in a shell on the
web space (`sh fastdl-manifest.sh /path/to/etmain`) or with the one-liner
`sha256sum -- *.pk3 > maps.txt` inside `etmain/`. The VanguardMod project
servers regenerate it automatically (a scheduled workflow in
vanguardmod/vanguard-mod); the manual's FastDL section describes both ways.

New maps reach the game server on its next **restart**. To play a custom
map, also add it to the rotation (`vanguard/local.cfg` or, with the
`custom` profile, your `mapcycle.cfg`).

**Plain http, no redirect (egg v1.3.4+).** ETLegacy clients download over
HTTPS (TLS 1.2+) and follow redirects, but **ET 2.60b clients do neither**:
2.60b ships libcurl 7.12.2 built without SSL and does not follow
redirects. Given an `https://` URL, or an `http://` URL that redirects to
https, a 2.60b player gets `wwwdl fail` and falls back to the slow UDP
download; with `sv_wwwDlDisconnected 1` the download ends with an error
instead. So the start script always hands the game the `http://` form of
`FASTDL_URL`, even when you enter `https://` (the map sync itself keeps
using the URL as entered). The web space must therefore answer plain
http requests with the file, not with a redirect to https: switch off a
"force HTTPS" rule for this host or folder. `local.cfg` can still set
another `sv_wwwBaseURL`.

## Match stats

Since egg v1.2.0 the server can send every finished match to
[vanguardmod.com](https://vanguardmod.com): the fun leaderboard, the
player profiles and (for official servers) the home page cards then show
your matches. It is off until you set **`STATS_KEY`**.

1. Register the server on vanguardmod.com and get it **verified**; stats
   from unverified servers are refused.
2. Server admin area → your server → **API keys** → **Create key**, tick
   **`matches.submit`** ("send match stats"), copy the `vgm_…` key (shown
   once).
3. Paste it into the **Stats key** variable and restart the server.

The console then shows
`[vanguard-start] stats: sending finished matches to https://vanguardmod.com (log: stats-shipper.log)`.

How it runs: the image contains server-tools'
[stats-shipper](https://github.com/vanguardmod/vanguard-tools/tree/main/stats-shipper)
(pinned version, SHA-256 checked at build). `vanguard-start.sh` starts it in
the background and then still `exec`s `etlded`, so etlded stays the process
the panel controls (console, `quit`, crash detection). The shipper gets
etlded's PID and exits when etlded is gone; a stop signal reaches both. It
only reads `vanguard/games.log` (the start script sets `g_log games.log`
before the configs, which can still override it), writes its log to
`stats-shipper.log` and its state and unsent matches to `.stats-shipper/`
in the server directory. Matches are spooled before they are sent, so a
website outage or a hard stop loses none; they go out after the next
start.

Privacy: only the GUID *hash* the mod writes into `games.log` (the same one
`/vg_link` uses), names and match numbers; never the raw `cl_guid`, never
an IP. The key is passed only in the shipper's environment and removed
from etlded's. A wrong key, an image older than v1.2.0 or an unreachable
website only print a warning; the game server always starts. Details,
data format and troubleshooting: the stats-shipper README and the manual
(appendix "Server Tools", "Match stats").

## Global ban list

With **`VG_BANLIST=1`** (the default) the server refuses players who are on
the VanguardMod global ban list, and since egg v1.3.4 it also keeps that
list current by itself. No key or account is needed: the list is public
and signed.

How it works:

- The mod does not download anything. It checks the signed file
  `vanguard/vanguardmod/banlist.txt` (Ed25519 signature, expiry date and a
  serial number that may never go backwards) at every map start and again
  within about a minute after the file changes; listed players are refused
  at connect, and players who are already on the server when they get
  listed are dropped with the normal ban message.
- `vanguard-start.sh` downloads the list from `VG_BANLIST_URL` (default
  `https://vanguardmod.com/api/v1/banlist`) **once before the server
  starts**, so the first map already has it, and then **every 5 minutes**
  in a background loop. A newly published list therefore reaches the
  server within about 6 minutes, without a map change or restart.
- An unchanged list costs one small request (conditional GET with the
  `ETag` / `Last-Modified` stored next to the file). The file is replaced
  only when the server sends a complete `VGBANLIST 1` file with a serial
  at least as new as the one on disk, and only by an atomic rename, so the
  mod never sees half a file.
- Any problem (website down, timeout, an error page, a broken or older
  list) keeps the file already on disk and prints one line. The game
  server always starts.
- The loop ends together with the server (`quit`, crash or the panel's
  stop). It never writes into the console: the first result appears as
  `[vanguard-start] banlist: …` at start, everything after that goes to
  `banlist-fetch.log` in the server directory (one line per change, with a
  UTC time stamp).

Check it in the console: `[vanguard-start] banlist: updated to serial …`
at start, and the rcon command `vg_banlist_status` shows the serial and
the number of entries the server enforces. `VG_BANLIST=0` turns the ban
list off (no download, nothing enforced).

## Troubleshooting

| Symptom | Fix |
|---|---|
| Install log: `could not resolve the latest ETLegacy version, using pinned …` | etlegacy.com and the GitHub API were unreachable; the installer used its fallback version. Reinstall later or pin `ETL_VERSION`. |
| Install log: `no etlegacy-v…-x86_64.tar.gz on the ETLegacy … release page` | That version has no build for your CPU. Pick another `ETL_VERSION`. |
| Install log: `unexpected EOF while looking for matching` … `INSTALLATION FAILED in step "profile"` | Egg v1.2.0 or v1.3.0: the panel cut the install script at 65,535 bytes. **Update Egg** with v1.3.1 or newer (not Import Egg), then **Reinstall**. |
| Install log: `download of the installer failed: …/install.sh` | The node cannot reach GitHub's release downloads (`github.com`, `release-assets.githubusercontent.com`), or the egg was not taken from a release. Check outbound HTTPS, then **Reinstall**. |
| Install log: `installer checksum mismatch` | The downloaded `install.sh` is not the one this egg was built with (proxy, damaged download, an egg file edited by hand or built from an unreleased commit). Use the `egg-vanguardmod.json` of a release and **Reinstall**. Never edit the checksum to "fix" it. |
| Install log: `profile '…' not found` | The profile repository/ref has no such profile. Check `PROFILE_REF`. |
| Console: `RCON_PASSWORD is empty` / `must have at least 8 characters` | Set the RCON password in the Startup tab. |
| Console: `auto-update: installed … is a non-public build; auto-update skipped` | The installed build is not a plain public release (see [Updating](#updating)); the egg keeps it on purpose. **Reinstall** to switch to the public release, or keep it. |
| Console: `auto-update: cannot tell whether … is newer than the installed …` | One of the two versions has a form the update cannot order, so it changes nothing. **Reinstall** to get the newest release. |
| Console: `SERVER_PROFILE is 'cup' but 'fun' is installed` | You changed the profile; reinstall to apply it. |
| Console: `INSTALLATION INCOMPLETE` or `vanguard-start.sh not found` | The last installation did not finish (often: disk full; it needs about 1 GB free while installing). Check the install log, free space or raise the disk limit, then **Reinstall**. |
| Server stays "starting" | The panel waits for `Opening IP socket`. Check the console for an error above it; usually a port that is already in use. |
| Clients cannot connect | The allocation must be reachable over **UDP**. |
| Console: `banlist: fetch failed (…) - current file kept` | vanguardmod.com could not be reached, timed out or answered with an error. The server keeps the list it has and retries every 5 minutes; `banlist-fetch.log` shows when it works again. Check outbound HTTPS from the node. |
| Console: `WARNING: ban list: no list on disk yet` | The very first download failed, so no list is enforced yet. It is retried every 5 minutes; nothing else to do once the node can reach vanguardmod.com. |
| Console: `WARNING: ban list: curl is missing` | The server runs on an old or foreign Docker image. Use `ghcr.io/vanguardmod/gameserver:latest`. |
| Console: `WARNING: FastDL: could not fetch …/etmain/maps.txt` | The web space is down, the URL is wrong or `maps.txt` is missing. The server starts anyway; check the URL in a browser. |
| Console: `WARNING: FastDL: … checksum mismatch` | `maps.txt` is older than the map file. Regenerate `maps.txt`, then restart. |
| Console: `WARNING: FastDL: plain-http check of … failed (HTTP 301, redirect to https://…)` | The web space redirects plain http to https. ET 2.60b clients cannot follow that (no TLS, no redirects). Serve the FastDL host or folder over plain http without the redirect, then restart. `HTTP 404` instead: the mod pk3 is missing on the web space (see the layout above). |
| Players download slowly although `FASTDL_URL` is set | The file is missing on the web space under exactly that name (case!), so the client fell back to the UDP download. |
| `failed to load qagame` | Wrong architecture or a damaged install: reinstall. |
| Bots do not join | `OMNIBOT=auto` with the `cup` profile means no bots. Set `OMNIBOT=1` or use `fun`. |
| Server log `Omni-bot: Looking for .../omnibot_et.x86_64.so, not found` / `Unable to Initialize Omni-Bot`; install log `WARNING: ... no complete Omni-bot runtime` or `[WARN] vanguard/omni-bot/... missing` | The installed VanguardMod release has no Omni-bot runtime, and none was installed before. With egg v1.3.2 or older a Reinstall with such a release also deleted a working one. Update the egg to v1.3.3+ and **Reinstall** with a release that carries `vanguard/omni-bot/` (every regular release does). |
| `GeoIP: Error opening database GeoIP.dat` | Harmless (no country flags). The installer downloads it; reinstall if the mirror was down. |
| Your `custom` settings are overwritten after a map change | ETLegacy's `g_customConfig` (default `defaultpublic`) loads a `.config` file on every map start. Add `set g_customConfig ""` to your `server.cfg` (the seeded one has it; the official profiles too). |

More: the [VanguardMod manual](https://github.com/vanguardmod/vanguard-manual/releases)
(chapter "Server setup", section "Pterodactyl"), the online manual on
[vanguardmod.com](https://vanguardmod.com), and
[issues](https://github.com/vanguardmod/vanguard-egg/issues).

## The Docker image

`docker/Dockerfile`, built for linux/amd64 and linux/arm64:

- `debian:trixie-slim`: glibc (the ETLegacy and VanguardMod Linux builds
  are glibc binaries, so Alpine/musl is out), current Debian stable, small
- only `libstdc++6`, `libgcc-s1` (qagame and Omni-bot), `ca-certificates`,
  `iproute2` (yolk-style `INTERNAL_IP`) and `tini` (PID 1: forwards signals,
  reaps zombies), plus `curl`/`unzip` (FastDL, auto-update) and the
  pinned `vanguard-stats-shipper` binary (match stats, egg v1.2.0).
  etlded itself needs only libc. **No 32-bit libraries**: the
  egg installs the 64-bit engine, which loads only 64-bit mods.
- user `container` (uid/gid 988), `WORKDIR /home/container`, and an
  entrypoint that turns `{{VAR}}` in `STARTUP` into `${VAR}` and runs it,
  like the Pterodactyl yolks
- no game files and no secrets: everything comes from the server volume
  and the panel

Tags: `latest` (main), `YYYY-MM-DD` (build date), `sha-<commit>`, and
`X.Y.Z` for egg releases `egg-vX.Y.Z`.

## Development

```
egg/egg.template.json   egg metadata + variables
egg/VERSION             egg version X.Y.Z (= release tag egg-vX.Y.Z)
egg/bootstrap.sh        the egg's install script: downloads install.sh from
                        release egg-v<VERSION>, checks its SHA-256, runs it
egg/install.sh          full installation script (release asset install.sh;
                        runs in the installer container)
egg/vanguard-start.sh   start script, embedded into install.sh
tools/build-egg.py      builds egg-vanguardmod.json (bootstrap + pinned
                        SHA-256) and, with --installer FILE, the full installer
tools/validate-egg.py   schema checks for the egg, incl. field sizes
tests/smoke.sh          boots an installed server and checks it
tests/etquery.py        getstatus/rcon client for the smoke test
tests/fastdl.sh         FastDL tests of the start script (local HTTP server)
tests/autoupdate.sh     auto-update tests of the start script (fake GitHub)
tests/bootstrap.sh      bootstrap tests: panel storage limit, verify, mismatch, download error
tests/stats.sh          match-stats tests of the start script (stubs; REAL_SHIPPER=binary adds the stop cases)
tests/banlist.sh        global ban list fetch tests of the start script (stub curl + a local HTTPS server)
tools/fastdl-manifest.sh writes etmain/maps.txt on a FastDL web space
docker/                 the runtime image
```

Edit the sources, run `python3 tools/build-egg.py`, commit both. CI fails if
the JSON is out of sync.

**Size limit.** The panel stores every egg text field (install script,
startup, config blocks, variable descriptions) in a MySQL `TEXT` column of
at most 65,535 bytes and cuts longer values silently; egg v1.2.0 and
v1.3.0 broke that way. `tools/validate-egg.py` (CI and release) refuses
any field above 60,000 bytes and an install script above 16 KB. The
installer can grow freely: it is a release asset, only the bootstrap is in
the egg. Never embed the installer in the egg again.

Local test without Docker (the bootstrap runs the installer built from
your working tree; `VG_INSTALLER_URL` only changes where it is downloaded
from, the SHA-256 in the egg is still checked):

```bash
python3 tools/build-egg.py --installer /tmp/vg-install.sh
python3 -c "import json,sys;sys.stdout.write(json.load(open('egg-vanguardmod.json'))['scripts']['installation']['script'])" > /tmp/bootstrap.sh
SERVER_DIR=$PWD/srv SERVER_PROFILE=fun VG_INSTALLER_URL=file:///tmp/vg-install.sh bash /tmp/bootstrap.sh
RCON_PASSWORD=test1234 SMOKE_RUNNER=native tests/smoke.sh srv 27960 fun
```

Releases: set `egg/VERSION` to `X.Y.Z` and rebuild (the bootstrap's
download URL contains the version), add a `## [X.Y.Z]` section to
[CHANGELOG.md](CHANGELOG.md), tag `egg-vX.Y.Z` on main. The release
workflow refuses a tag that differs from `egg/VERSION`, attaches
`egg-vanguardmod.json` and `install.sh`, and then downloads both again to
check that the published `install.sh` matches the checksum in the egg.
See [CONTRIBUTING.md](CONTRIBUTING.md).

## Project repositories

<!-- Keep this table identical in every public VanguardMod README
     (vanguard, docs, server-tools, media, pterodactyl, org profile);
     only public repositories, the website and the manual. -->

| Repo | What |
|---|---|
| [vanguardmod/vanguard-mod](https://github.com/vanguardmod/vanguard-mod) | The mod. GPL-3.0-or-later. Releases: <https://github.com/vanguardmod/vanguard-mod/releases> |
| [vanguardmod/vanguard-manual](https://github.com/vanguardmod/vanguard-manual) | The manual, English and German (AsciiDoc → PDF/HTML). Releases: <https://github.com/vanguardmod/vanguard-manual/releases> |
| [vanguardmod/vanguard-tools](https://github.com/vanguardmod/vanguard-tools) | Tools for server operators: the config builder (GUI + CLI for `server.cfg`), the updater `vanguard-update`, the stats-shipper (finished matches to vanguardmod.com) and the configuration of the official servers |
| [vanguardmod/vanguard-egg](https://github.com/vanguardmod/vanguard-egg) | Pterodactyl egg and Docker image (`ghcr.io/vanguardmod/gameserver`) for VanguardMod game servers (this repository). MIT |
| [vanguardmod/vanguard-media](https://github.com/vanguardmod/vanguard-media) | Screenshots and GIFs used by the manual, the website and these READMEs, the videos (trailer, gameplay videos and feature clips; player: <https://vanguardmod.github.io/media/>), plus the asset guide and check scripts for model, texture and sound makers. All rights reserved (check scripts: MIT) |
| [vanguardmod.com](https://vanguardmod.com) | Website. Downloads, online manual, public server list and the global ban list are being rolled out (the live site still shows "coming soon") |

## Licence

MIT, see [LICENSE](LICENSE).
