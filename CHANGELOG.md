# Changelog

All notable changes to the egg and the image. Egg releases are tagged
`egg-vX.Y.Z`; the release workflow takes its notes from the matching section.
Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [1.3.4] - unreleased

This release also contains everything listed under 1.3.3 below (the
Omni-bot keep logic); 1.3.3 was never tagged on its own, so updating to
1.3.4 brings both.

### Added

- **The server keeps the VanguardMod global ban list current.** With
  `VG_BANLIST=1` (the default) the mod refuses listed players, but it only
  reads the signed file `vanguard/vanguardmod/banlist.txt` and does not
  download it; nothing put that file on an egg server, so the list stayed
  empty and banned players could join. `vanguard-start.sh` now downloads
  the list from `VG_BANLIST_URL` (new hidden variable, default
  `https://vanguardmod.com/api/v1/banlist`) once before `etlded` starts and
  then every 5 minutes in a background loop; the mod re-reads the file
  within about a minute after it changes and drops newly listed players,
  so no map change or restart is needed. Conditional GET (`ETag` /
  `Last-Modified` stored next to the file), https only, 20 s timeout,
  4 MiB cap. The file is replaced only by a complete `VGBANLIST 1` file
  whose serial is not older than the one on disk, only when the bytes
  differ, and only by an atomic rename. Every problem keeps the current
  file and prints one line; the server always starts. The loop ends with
  `etlded` (it watches its PID; a stop signal ends it with the process
  group), never reads the console's stdin and logs to `banlist-fetch.log`
  (one line per change of status). Tests: `tests/banlist.sh` (new, CI).

### Changed

- **Auto-update only moves forward, by version instead of text order.**
  The start script compared versions with `sort -V`, which orders text:
  it put `v0.25.0-dev1` above `v0.25.0` (a server on a dev build never
  moved on to the release) and could not say "not certain". The new
  `vg_vercmp` orders versions like the version check on vanguardmod.com:
  `-devN` is a pre-release below its release (numeric: `dev2` < `dev10`),
  other pre-releases (`-rc1`) in natural order, a `-xN` build counts as its
  release (`x3` < `x4`, above every pre-release of that release), a 4th
  number part sorts between patches, `git describe` / `-dirty` builds are
  newer than their base and otherwise not certain. Not certain or not
  readable = no update (`cannot tell whether … - kept`). Tests: a table of
  37 version pairs in `tests/autoupdate.sh`.
- **An installed build that is not a plain public release is never
  replaced by a public release automatically.** Anything after `X.Y.Z`
  (`-x3`, `-dev2`, `-rc1`, a `git describe` tail) means the build was
  installed on purpose (pinned, or with another egg); a newer public
  release used to swap it for the plain build at the next restart. Now
  the start logs one line, `auto-update: installed vA is a non-public
  build; auto-update skipped (newest public: vB). Reinstall to switch to
  the public build.`, and keeps it. Plain installs update as before.
- **Own release line (`VG_REPO`).** With `VG_REPO` set to a repository
  other than `vanguardmod/vanguard-mod` and its read-only token in
  `VG_TOKEN` (the dev egg sets both), the auto-update follows only that
  repository: the highest published release (pre-releases too with
  `VG_PRERELEASE=1`, never drafts), through the token API like the dev
  installer, the zip checked against GitHub's SHA-256. It never asks
  `vanguardmod/vanguard-mod`. The token goes to curl as a header file
  (never on a command line), is not sent on the redirect to GitHub's file
  storage, and is removed from the environment before `etlded` starts.
  Tests: `tests/autoupdate.sh` cases 24-30 against a fake private repo
  that enforces the token.

- The `VG_BANLIST` variable description says that the list is downloaded
  at every start and every 5 minutes.

### Fixed

- **FastDL works for ET 2.60b players again when `FASTDL_URL` is
  https.** The start script wrote `FASTDL_URL` unchanged into
  `sv_wwwBaseURL`. ET 2.60b clients ship libcurl 7.12.2 without SSL and do
  not follow redirects, so with an https URL (or an http URL that
  redirects to https) they reported `wwwdl fail` and fell back to the
  slow UDP download, or got an error with `sv_wwwDlDisconnected 1`. The
  game now always gets the `http://` form of the URL; the map sync keeps
  the URL as entered. A HEAD request at every start checks that the http
  URL serves the mod pk3 with 200 and no redirect, and otherwise prints
  one warning (`plain-http check of … failed (…) - ET 2.60b clients
  cannot download over https; FastDL must serve plain http without a
  redirect`). The start script's comment that claimed HTTPS and redirects
  work for every client now says this holds for ETLegacy clients only.
  Tests: `tests/fastdl.sh` cases 12-15.

### Hinzugefügt (Deutsch)

- **Der Server hält die globale VanguardMod-Bannliste aktuell.** Mit
  `VG_BANLIST=1` (Standard) weist die Mod gelistete Spieler ab, liest aber
  nur die signierte Datei `vanguard/vanguardmod/banlist.txt` und lädt sie
  nicht selbst herunter; nichts hat diese Datei auf einen Egg-Server
  gelegt, die Liste blieb also leer und gebannte Spieler kamen auf den
  Server. `vanguard-start.sh` lädt die Liste jetzt von `VG_BANLIST_URL`
  (neue versteckte Variable, Standard
  `https://vanguardmod.com/api/v1/banlist`) einmal vor dem Start von
  `etlded` und danach alle 5 Minuten in einer Hintergrundschleife; die Mod
  liest die Datei innerhalb von etwa einer Minute nach einer Änderung neu
  und wirft neu gelistete Spieler vom Server, ohne Mapwechsel oder
  Neustart. Bedingtes GET (`ETag` / `Last-Modified` neben der Datei
  gespeichert), nur https, 20 s Zeitlimit, höchstens 4 MiB. Die Datei wird
  nur durch eine vollständige `VGBANLIST 1`-Datei ersetzt, deren
  Seriennummer nicht älter ist als die vorhandene, nur wenn sich der Inhalt
  unterscheidet, und nur per atomarem Umbenennen. Jedes Problem behält die
  vorhandene Datei und schreibt eine Zeile; der Server startet immer. Die
  Schleife endet mit `etlded` (sie beobachtet dessen PID; ein Stopp-Signal
  beendet sie mit der Prozessgruppe), liest nie die Konsolen-Eingabe und
  schreibt nach `banlist-fetch.log` (eine Zeile pro Statuswechsel). Tests:
  `tests/banlist.sh` (neu, CI).

### Geändert (Deutsch)

- **Das Auto-Update geht nur vorwärts, nach Version statt nach
  Textreihenfolge.** Das Startskript verglich Versionen mit `sort -V`, das
  Text ordnet: es setzte `v0.25.0-dev1` über `v0.25.0` (ein Server auf
  einem Dev-Build kam nie zum Release) und konnte nicht „unsicher“ sagen.
  Das neue `vg_vercmp` ordnet wie die Versionsprüfung auf vanguardmod.com:
  `-devN` ist ein Pre-Release unter seinem Release (numerisch: `dev2` <
  `dev10`), andere Pre-Releases (`-rc1`) in natürlicher Reihenfolge, ein
  `-xN`-Build zählt wie sein Release (`x3` < `x4`, über jedem Pre-Release
  dieses Releases), ein 4. Zahlenteil liegt zwischen den Patches,
  `git describe`-/`-dirty`-Builds sind neuer als ihre Basis und sonst
  unsicher. Unsicher oder unlesbar = kein Update (`cannot tell whether …
  - kept`). Tests: eine Tabelle mit 37 Versionspaaren in
  `tests/autoupdate.sh`.
- **Ein installierter Build, der kein normales öffentliches Release ist,
  wird nie automatisch durch ein öffentliches Release ersetzt.** Alles
  hinter `X.Y.Z` (`-x3`, `-dev2`, `-rc1`, ein `git describe`-Anhang)
  heißt, der Build wurde bewusst installiert (festgelegt oder mit einem
  anderen Egg); bisher tauschte ein neueres öffentliches Release ihn beim
  nächsten Neustart gegen den normalen Build. Jetzt schreibt der Start
  eine Zeile, `auto-update: installed vA is a non-public build;
  auto-update skipped (newest public: vB). Reinstall to switch to the
  public build.`, und behält ihn. Normale Installationen aktualisieren wie
  bisher.
- **Eigene Release-Linie (`VG_REPO`).** Ist `VG_REPO` ein anderes
  Repository als `vanguardmod/vanguard-mod` und `VG_TOKEN` dessen
  Nur-Lese-Token (das Dev-Egg setzt beides), folgt das Auto-Update nur
  diesem Repository: dem höchsten veröffentlichten Release (mit
  `VG_PRERELEASE=1` auch Pre-Releases, nie Entwürfe), über die Token-API
  wie der Dev-Installer, das Zip gegen GitHubs SHA-256 geprüft. Es fragt
  nie `vanguardmod/vanguard-mod`. Das Token geht als Header-Datei an curl
  (nie auf eine Kommandozeile), wird bei der Weiterleitung zu GitHubs
  Dateispeicher nicht mitgeschickt und vor dem Start von `etlded` aus der
  Umgebung entfernt. Tests: `tests/autoupdate.sh` Fälle 24-30 gegen ein
  nachgebautes privates Repository, das das Token verlangt.

- Die Beschreibung der Variable `VG_BANLIST` nennt den Download bei jedem
  Start und alle 5 Minuten.

### Behoben (Deutsch)

- **FastDL funktioniert für ET-2.60b-Spieler wieder, wenn `FASTDL_URL`
  https ist.** Das Startskript schrieb `FASTDL_URL` unverändert in
  `sv_wwwBaseURL`. ET-2.60b-Clients bringen libcurl 7.12.2 ohne SSL mit
  und folgen keinen Weiterleitungen; bei einer https-URL (oder einer
  http-URL, die auf https weiterleitet) meldeten sie `wwwdl fail` und
  fielen auf den langsamen UDP-Download zurück, mit
  `sv_wwwDlDisconnected 1` bekamen sie eine Fehlermeldung. Das Spiel
  bekommt jetzt immer die `http://`-Form der URL; der Map-Abgleich nutzt
  die URL wie eingetragen. Eine HEAD-Anfrage bei jedem Start prüft, ob die
  http-URL die Mod-pk3 mit 200 und ohne Weiterleitung ausliefert, und
  schreibt sonst eine Warnung (`plain-http check of … failed (…) - ET
  2.60b clients cannot download over https; FastDL must serve plain http
  without a redirect`). Der Kommentar im Startskript, HTTPS und
  Weiterleitungen funktionierten für alle Clients, sagt jetzt, dass das
  nur für ETLegacy-Clients gilt. Tests: `tests/fastdl.sh` Fälle 12-15.

## [1.3.3] - 2026-12-13

### Fixed

- **A release without Omni-bot no longer deletes the bots.** The
  installer emptied `vanguard/omni-bot/` (keeping `et/user/` and
  `et/logs/`) before it knew whether the new server zip brings a runtime.
  Two VanguardMod dev builds were published without `vanguard/omni-bot/`,
  and a **Reinstall** left the server without bots (`Omni-bot: Looking
  for .../omnibot_et.x86_64.so, not found`, `Unable to Initialize
  Omni-Bot`). The runtime is now replaced only when the package carries a
  complete one (the bot library of the server's architecture,
  `global_scripts/` and `et/`); otherwise the installed runtime is kept
  and the install log says so with a `WARNING`. The verification summary
  shows the bot library as `[OK]` or `[WARN]` (a missing one does not fail
  the install: the `cup` profile runs without bots). The start-time
  auto-update follows the same rule (`WARNING: auto-update: release ...
  has no complete Omni-bot runtime`). Tests: `tests/omnibot.sh` (new, the
  installer's step) and `tests/autoupdate.sh` cases 17-19.
- `tests/bootstrap.sh`: the "old layout" check (the full installer cut at
  65,535 bytes) asked for `bash -n` to fail, which only depended on where
  the cut lands; with the larger installer it lands in a plain word and
  parses. It now checks that the cut loses the installer's end.

### Behoben (Deutsch)

- **Ein Release ohne Omni-bot löscht die Bots nicht mehr.** Der Installer
  leerte `vanguard/omni-bot/` (außer `et/user/` und `et/logs/`), bevor er
  wusste, ob die neue Server-ZIP eine Laufzeit mitbringt. Zwei
  VanguardMod-Dev-Builds erschienen ohne `vanguard/omni-bot/`, und eine
  **Neuinstallation** hinterließ den Server ohne Bots. Die Laufzeit wird
  jetzt nur ersetzt, wenn das Paket eine vollständige enthält
  (Bot-Bibliothek der Server-Architektur, `global_scripts/` und `et/`);
  sonst bleibt die installierte, und das Installationslog meldet das mit
  `WARNING`. Die Zusammenfassung zeigt die Bot-Bibliothek als `[OK]` oder
  `[WARN]` (eine fehlende lässt die Installation nicht scheitern). Das
  Auto-Update beim Start folgt derselben Regel.

## [1.3.2] - 2026-12-12

### Fixed

- **Auto-update refreshes a release re-published under the same version.**
  The start-time update compared only the version tag. When a release's
  `vanguard-<tag>-server.zip` was rebuilt and re-uploaded under the same
  tag (VanguardMod v0.24.1), servers kept the old pk3, players downloaded
  the new one, its checksum failed the pure check and their game
  re-downloaded it forever. The installer now records the server file's
  SHA-256 (`vanguard_digest` in `vanguard/.egg-installed`) and the start
  script compares it with the digest GitHub publishes for that version,
  downloading again when it changed (same checksum check and rollback as a
  normal update). Without a recorded value (installed by egg 1.3.1 or
  older) nothing is re-downloaded; such servers get the check after one
  **Reinstall**. `tests/autoupdate.sh` covers it (cases 13-16).

### Documentation

- README (EN + DE): the `vanguardmod/vanguard-media` row of the repository table mentions the videos (trailer, gameplay videos, feature clips and the player on GitHub Pages); it still said only screenshots and GIFs.

### Changed

- Global ban-list toggle: the egg variable is now `VG_BANLIST` (it sets
  the `vg_banlist` cvar) and the mod's own on-disk data directory the egg
  never touches is `<fs_game>/vanguardmod/`. Servers that set the previous
  variable should switch to `VG_BANLIST` in the Startup tab; its default
  (`1`, on) is unchanged. Two hidden advanced variables that only applied
  to a private add-on, and were never needed on hosted public
  servers, were removed.

- Image: `vanguard-stats-shipper` stats-shipper-v0.2.0 (was v0.1.0). It
  also sends the per-map game-mode result (`VG_Mode:` line) and
  per-player mode stats to vanguardmod.com; both fields are optional
  for the website. Pinned with both SHA-256 digests like before. No egg
  change: servers get it with the next image pull (`latest`).

## [1.3.1] - 2026-12-06

### Fixed

- **Installation failed in the panel with egg v1.2.0 and v1.3.0**
  (`unexpected EOF while looking for matching` in step `profile`). The
  panel stores the install script in a MySQL `TEXT` column (65,535 bytes)
  and silently cut the 67,502- and 70,738-byte scripts. The egg's install
  script is now a small bootstrap (`egg/bootstrap.sh`, about 5 KB): it
  downloads the full installer `install.sh` from this release
  (`releases/download/egg-v1.3.1/install.sh`, pinned to the egg version),
  checks it against the SHA-256 that `tools/build-egg.py` builds into the
  egg and only then runs it. A failed download, a checksum mismatch or a
  missing download/checksum tool stops the installation loudly
  (`INSTALLATION FAILED in step "bootstrap"`, failure marker for the start
  script). curl or wget, sha256sum, shasum or openssl are used, whichever
  the installer image has. **Update Egg** (not Import Egg), then
  **Reinstall**.

### Added

- Release asset `install.sh` (the full installer with the start script
  inside) next to `egg-vanguardmod.json`; `tools/build-egg.py --installer
  FILE` builds it byte-identical from the sources.
- `egg/VERSION`; the release workflow refuses a tag that differs from it,
  checks the built `install.sh` against the egg's pin before uploading,
  and after publishing downloads both assets again (size, `bash -n` on
  the text the panel stores, checksum).
- `tools/validate-egg.py`: every string field of the egg must be at most
  60,000 bytes (panel `TEXT` limit 65,535) and the install script at most
  16 KB; the script must pin `egg/VERSION` and the installer's SHA-256.
- `tests/bootstrap.sh` (CI): panel storage (cut at 65,535 bytes = no
  change, `bash -n`; the old embedded layout fails exactly like the panel
  did), real installer downloaded/verified/executed, checksum mismatch,
  download error, exit codes, tool fallbacks. The CI smoke job installs
  every profile through the bootstrap in the real installer image.
- `vanguard/.egg-installed` records `egg_version`.

### Changed

- README (EN + DE): how to update the egg (**Update Egg**, then
  Reinstall), the size limit, new troubleshooting rows, and
  `release-assets.githubusercontent.com` in the hosts the nodes must
  reach. VanguardMod v0.16.0+ needs egg v1.3.1 (v1.3.0 cannot install).
- README (EN + DE): the padded pk3 name note names the real release: VanguardMod v0.16.0 (`vanguard_v000.016.000.pk3`) is the first one that needs egg v1.3.0 for the automatic update; the text was written before the release and assumed v0.15.1.

## [1.3.0] - 2026-12-06

### Changed

- **FastDL: `sv_wwwDlDisconnected 1`** (was `0`). Players now leave the
  server while the HTTP download runs and reconnect by themselves. With
  `0` the server queued every broadcast command and configstring change
  for the downloading player (with 12 bots about 1.7 per second, measured
  on a test rig with ETL 2.86.2); after a long download of the 20+ MB mod
  pk3 more than the engine's 256 buffered commands had piled up and the
  player was dropped with "CL_GetServerCommand: a reliable command was
  cycled out" or "Server command overflow"; downloads over 200 s also
  ended in "Server connection timed out" (the server sends a downloading
  client no packets).
  `local.cfg` can still set `0`. Reasoning in `egg/vanguard-start.sh`
  ("FastDL").

### Fixed

- Auto-update accepts the mod pk3 names of VanguardMod v0.15.1 and later
  (`vanguard_v000.015.001.pk3`, numbers zero-padded so that ETLegacy's
  name-ordered pk3 loading picks the newest release on players' PCs).
  Older start scripts refuse such a release with a warning and keep the
  installed version: import this egg and reinstall once.

## [1.2.0] - 2026-12-06

### Added

- **Match stats**: new variable `STATS_KEY` (default empty = off; a
  vanguardmod.com server key with the ability `matches.submit`) and hidden
  `STATS_URL` (default `https://vanguardmod.com`). With a key,
  `vanguard-start.sh` starts server-tools' stats-shipper in the background
  (`-parent-pid` = etlded's PID, so it ends with the server; a stop signal
  to the group ends it too), sets `g_log games.log` before the configs and
  still `exec`s etlded, which stays the panel-controlled foreground
  process. The key is passed only in the shipper's environment, never on
  a command line, and removed from etlded's environment. A malformed key,
  a missing binary or an unreachable website only warn.
- Image: `vanguard-stats-shipper` stats-shipper-v0.1.0 in
  `/usr/local/bin`, pinned by version and SHA-256 per architecture
  (amd64 → linux-x86_64, arm64 → linux-aarch64).
- CI: `tests/stats.sh` (key / no key / malformed key / old image, key not
  leaked, g_log order) in the validate job, and with the binary taken out
  of the built image the lifecycle cases ("quit" and a group SIGTERM end
  the shipper too) in every smoke job.

## [1.1.0] - 2026-12-06

### Added

- **FastDL**: new optional variable `FASTDL_URL` (default empty = off).
  When set, `vanguard-start.sh` writes `sv_allowDownload 1`,
  `sv_wwwDownload 1`, `sv_wwwBaseURL` and `sv_wwwDlDisconnected 0` to
  `secrets.cfg` (overridable in `local.cfg`), so clients download missing
  pk3s over HTTP(S) from that web space, and at every start it syncs the
  custom maps listed in `<FASTDL_URL>/etmain/maps.txt` (sha256sum format)
  into `etmain/`: sha256-verified, atomic replace, safe file names only (no
  path traversal, `.pk3` only, no stock or mod paks), 300 MB per map,
  15 minutes in total. Every FastDL problem only warns; the start never
  fails because of it.
- **Auto-update on restart**: new variable `AUTO_UPDATE` (default `1`).
  With `VG_VERSION=latest`, every start checks the latest VanguardMod
  release (3 s / 8 s timeouts); a newer one is downloaded, verified
  against GitHub's SHA-256 asset digest, staged and swapped in (pk3,
  qagame/tvgame, Omni-bot runtime; Omni-bot `et/user` and logs kept). The
  replaced files move to `.vg-previous/` (one version, out of the pure
  search path); `.egg-installed` records the new and previous version.
  The official profile is refreshed when `PROFILE_REPO@PROFILE_REF` has a
  new commit (`custom` never). Pinned `VG_VERSION` never updates. Every
  failure only warns. `local.cfg` and secrets are never touched.
- `tests/autoupdate.sh` (CI): update applied, already current, GitHub
  unreachable, bad checksum, pinned version, `AUTO_UPDATE=0`, missing
  digest, custom profile, single previous version.
- `tools/fastdl-manifest.sh`: writes `etmain/maps.txt` on the web space
  (POSIX sh, for the Plesk/hosting shell).
- `tests/fastdl.sh` (CI): manifest sync, changed map, bad checksum, hostile
  names, size limit, unreachable web space, invalid URL, missing manifest,
  missing curl, and a round trip with the manifest tool.

### Changed

- Image: `curl` and `unzip` added (map sync and auto-update; about 1.5 MB).
  An older image without them still starts; sync and update are skipped
  with a warning.

### Fixed

- A reinstall now also removes an old `zzz_vanguard_modules_<tag>.pk3`
  (added to a release by the macOS backfill), so no pk3 of the previous
  version stays on the search path.

## [1.0.2] - 2026-12-06

### Fixed

- Installation on a real panel failed with "No space left on device": the
  installer downloaded and unpacked into /tmp, which Wings mounts as a
  small tmpfs (100 MB by default). All scratch work now happens in
  `/mnt/server/.vg-install` (removed afterwards), and only the needed
  files are extracted from the ETLegacy archive (etlded, etmain configs,
  licences; no client, no `legacy` mod), so an install needs ~360 MB
  instead of ~490 MB. The old `legacy/` copy is removed on reinstall.
- A failed installation no longer looks finished: the installer verifies
  etlded, the start script, qagame, the mod pk3, server.cfg and the paks,
  exits non-zero with the failing step, and leaves `.vg-install-failed`.
  `vanguard-start.sh` is written first and, like the image's entrypoint,
  prints "installation incomplete, use Settings -> Reinstall Server"
  instead of crash-looping with "No such file or directory".

### Added

- Install summary with an [OK]/[FAIL] line per required file; any FAIL
  exits non-zero.
- Hidden admin variable `ETL_DOWNLOAD_URL`: a direct ETLegacy archive URL
  that bypasses the etlegacy.com lookup.
- CI runs the installer with a Wings-like 100 MB noexec tmpfs at /tmp,
  checks that a full disk makes it fail loudly (exit code, marker, start
  hint) and that the entrypoint explains a missing installation.

## [1.0.1] - 2026-12-06

### Fixed

- The egg can be saved after editing in the panel (Admin → Nests → Egg →
  Configuration). The image label `VanguardMod (ghcr.io/vanguardmod/gameserver)`
  failed the panel's edit-time check ("The docker images format is
  invalid"): labels may not contain parentheses. Now `VanguardMod`. Import
  never ran that check, so 1.0.0 imported fine.

### Added

- `tools/validate-egg.py` mirrors the panel's edit-time validation that
  import skips (EggFormRequest, Egg and EggVariable model rules): the
  docker image line regex, length limits, env variable names and reserved
  names, and that every variable rule is a known Laravel rule.

## [1.0.0] - 2026-12-06

### Added

- Egg `egg-vanguardmod.json` (PTDL_v2): installs the latest (or a pinned)
  ETLegacy and VanguardMod release, the retail paks (checksum-verified),
  GeoIP, and one of the official profiles cup / fun / insanity from
  vanguardmod/vanguard-tools, or `custom` (configs untouched).
- Start script `vanguard-start.sh`: panel variables go into
  `vanguard/secrets.cfg` (0600) instead of the startup line; input
  validation; referee, shoutcaster and private-slot passwords as optional
  panel variables; Omni-bot settings per profile with BOT_* overrides.
- Reinstall = update: engine, mod and profile files replaced; `local.cfg`,
  admin database, the ban-list cache and logs kept.
- Docker image `ghcr.io/vanguardmod/gameserver` (debian:trixie-slim, amd64 +
  arm64, tini, user `container`, yolk-style entrypoint).
- CI: egg sync + schema checks, shellcheck, and a smoke test that installs
  latest ETLegacy + VanguardMod in Pterodactyl's installer image and boots
  every profile on x86_64 and arm64 (plus ETLegacy 2.83.2); weekly schedule.
- README in English and German.
