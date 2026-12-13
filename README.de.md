# VanguardMod für Pterodactyl

[English](README.md)

Ein [Pterodactyl](https://pterodactyl.io)-Egg und ein Docker-Image für
[VanguardMod](https://vanguardmod.com)-Gameserver, den kompetitiven
Wolfenstein: Enemy Territory-Mod auf Basis von [ETLegacy](https://www.etlegacy.com).
Damit kann jeder Hoster mit Pterodactyl VanguardMod-Server anbieten.

- **Egg:** [`egg-vanguardmod.json`](egg-vanguardmod.json), außerdem an jedem
  [Release](https://github.com/vanguardmod/vanguard-egg/releases) angehängt
  (`releases/latest/download/egg-vanguardmod.json`)
- **Image:** `ghcr.io/vanguardmod/gameserver` (linux/amd64 und linux/arm64)
- **Lizenz:** MIT (dieses Repository). VanguardMod selbst steht unter
  GPL-3.0-or-later; die originalen ET-Dateien (pak0-2) lädt die Installation
  vom ETLegacy-Mirror, sie sind weder Teil dieses Repositorys noch des Images.

Was das Egg macht:

- installiert standardmäßig das **neueste ETLegacy**-Release (oder eine
  festgelegte Version) und das **neueste VanguardMod**-Release (oder eine
  festgelegte Version)
- installiert eines der **offiziellen Serverprofile**, dieselben wie auf den
  Projektservern von VanguardMod: `cup`, `fun` oder `insanity`; oder `custom`,
  das deine eigenen Configs nicht anfasst
- aktualisiert alles per **Neuinstallation** und behält deine Einstellungen
- hält Passwörter aus der Startzeile und aus dem Egg heraus

> **"Neuestes ETLegacy" wird jede Woche getestet.** Die CI dieses
> Repositorys installiert jeden Montag die neuesten ETLegacy- und
> VanguardMod-Releases, startet jedes Profil auf x86_64 und arm64 und prüft,
> dass der Mod lädt, das Profil aktiv ist, Bots joinen und der Server sauber
> stoppt. Ein neues ETLegacy-Release, das VanguardMod bricht, fällt dort
> zuerst auf.
> [![CI](https://github.com/vanguardmod/vanguard-egg/actions/workflows/ci.yml/badge.svg)](https://github.com/vanguardmod/vanguard-egg/actions/workflows/ci.yml)

## Inhalt

- [Egg importieren](#egg-importieren)
- [Die drei Server anlegen](#die-drei-server-anlegen)
- [Variablen](#variablen)
- [Dateien: was dem Egg gehört und was dir](#dateien-was-dem-egg-gehört-und-was-dir)
- [Aktualisieren](#aktualisieren)
- [Versionen festlegen](#versionen-festlegen)
- [FastDL (schnelle Downloads)](#fastdl-schnelle-downloads)
- [Match-Statistiken](#match-statistiken)
- [Globale Bannliste](#globale-bannliste)
- [Fehlersuche](#fehlersuche)
- [Das Docker-Image](#das-docker-image)
- [Entwicklung](#entwicklung)
- [Projekt-Repositories](#projekt-repositories)

## Egg importieren

1. [`egg-vanguardmod.json`](https://github.com/vanguardmod/vanguard-egg/releases/latest/download/egg-vanguardmod.json) herunterladen.
2. Panel: **Admin → Nests**. Ein Nest anlegen (zum Beispiel "Wolfenstein")
   oder ein vorhandenes nehmen.
3. **Import Egg**, Datei wählen, Nest wählen, **Save**.

**Egg aktualisieren** (neues Egg-Release): Admin → Nests → das
VanguardMod-Egg → **Update Egg** (oben rechts), die neue
`egg-vanguardmod.json` wählen, danach auf jedem VanguardMod-Server
**Settings → Reinstall Server**. **Update Egg** nehmen, nicht **Import
Egg**: ein Import legt ein zweites Egg neben dem alten an, und deine
Server laufen weiter mit dem alten.

> **Egg v1.2.0 und v1.3.0 lassen sich im Panel nicht installieren**: das
> Panel schneidet Installationsskripte nach 65.535 Bytes ab (eine
> MySQL-`TEXT`-Spalte), ohne Fehlermeldung, und diese beiden Eggs waren
> größer. Das Installationslog endet mit `unexpected EOF while looking
> for matching` im Schritt `profile`. Das Egg auf **v1.3.1 oder neuer**
> aktualisieren und neu installieren. Seit v1.3.1 enthält das Egg nur
> noch einen kleinen Bootstrap (etwa 5 KB): er lädt den vollständigen
> Installer `install.sh` aus demselben GitHub-Release (die URL enthält
> die Egg-Version), prüft dessen SHA-256 gegen den im Egg eingebauten
> Wert und führt ihn erst dann aus; ein anderer oder kaputter Download
> bricht die Installation mit einer klaren Fehlermeldung ab.

Das Egg nutzt das Installer-Image `ghcr.io/parkervcp/installers:debian` und
das Laufzeit-Image `ghcr.io/vanguardmod/gameserver:latest`. Deine Nodes
brauchen während der Installation ausgehendes HTTPS zu `www.etlegacy.com`,
`mirror.etlegacy.com`, `github.com`, `api.github.com`, `codeload.github.com`,
`objects.githubusercontent.com` und `release-assets.githubusercontent.com`
(GitHubs Release-Downloads: seit Egg v1.3.1 auch der Installer selbst).

## Die drei Server anlegen

Pro Profil einen Server anlegen (**Admin → Servers → Create New**), Nest und
Egg wie oben importiert. Jeder braucht eine **UDP**-Port-Allocation; ET nutzt
nur UDP (Port in der Firewall der Node für UDP öffnen, TCP ist nicht nötig).

| | cup | fun | insanity |
|---|---|---|---|
| Was | Kompetitiv 6v6 Stopwatch, Cup-Cvar-Regeln, kein Fun-Modus, keine Bots | Fun-Modus (Doppelsprung, Wurfmesser, Dog Tags, Sprees), Omni-Bots füllen auf 12 auf | Fun-Modus aufgedreht: jede Map ein anderer Weapon War, Fun-Einstellungen pro Map, Bots |
| `SERVER_PROFILE` | `cup` | `fun` | `insanity` |
| Slots (Profil) | 14 (12 + 2 privat) | 26 | 22 |
| CPU-Limit | 100 % | 150 % | 150 % |
| Arbeitsspeicher | 512 MB | 768 MB | 768 MB |
| Speicherplatz | 2 GB | 2 GB | 2 GB |
| Port (Beispiel) | 27960/udp | 27961/udp | 27962/udp |

Zu den Zahlen: etlded rechnet das Spiel in einem Thread, ein Kern (100 %)
reicht für einen vollen Cup-Server; Bots kosten zusätzliche KI-Rechenzeit im
selben Thread, die zusätzlichen 50 % fangen Map-Wechsel und Spitzen ab. Ein
Server mit 12 Bots brauchte in unseren Tests rund 150 MB Arbeitsspeicher;
die Limits lassen Luft für lange Maps und Demos. Eine Installation belegt
etwa 360 MB (Engine, die 260 MB Original-Paks, der Mod) und braucht während
der Installation etwa 1 GB frei (die Downloads werden im Server-Volume
entpackt); der Rest ist für Logs.

Danach im Tab **Startup** des Servers:

- **RCON Password** setzen (Pflicht, mindestens 8 Zeichen, pro Server ein anderes); bei `cup` auch Referee- und Private-Slot-Passwort
- **Server Name** setzen. Bitte den Server nicht "Official" nennen: der Name
  ist den eigenen Servern des VanguardMod-Projekts vorbehalten
- die Versionen auf `latest` lassen, außer du willst sie festlegen

## Variablen

| Variable | Standard | Bedeutung |
|---|---|---|
| `SERVER_NAME` | `^7Vanguard^1Mod ^7Server` | Name im Serverbrowser, ET-Farbcodes erlaubt |
| `SERVER_PROFILE` | `fun` | `cup`, `fun`, `insanity` oder `custom`; wirkt nach **Neuinstallation** |
| `RCON_PASSWORD` | *(keiner, Pflicht)* | Passwort der Remote-Konsole, 8+ Zeichen, kein `"` `;` `\` |
| `SERVER_PASSWORD` | *(leer)* | Join-Passwort; leer = öffentlich |
| `REFEREE_PASSWORD` | *(leer)* | Referee-Login (`/ref`); leer = aus |
| `SHOUTCAST_PASSWORD` | *(leer)* | Shoutcaster-Login (`/sclogin`); leer = aus |
| `PRIVATE_PASSWORD` | *(leer)* | Private Slots (Cup reserviert 2); leer = die Slots sind nicht nutzbar |
| `MAX_PLAYERS` | *(leer)* | Slots inkl. Bots; leer = Wert des Profils |
| `MAP` | *(leer)* | Start-Map; leer = Rotation des Profils |
| `SERVER_MOTD` | *(leer)* | Begrüßungstext; leer = der des Profils |
| `OMNIBOT` | `auto` | `auto` = Profil entscheidet, `1` an, `0` aus |
| `BOT_MAXBOTS` | *(leer)* | Bots füllen den Server bis zu so vielen Spielern auf |
| `BOT_MINBOTS` | *(leer)* | Bots, die immer bleiben (`-1` = keine) |
| `BOT_DIFFICULTY` | *(leer)* | `0`-`6`, `-1` = zufällig pro Bot |
| `VG_VERSION` | `latest` | VanguardMod-Version, z. B. `0.13.1` |
| `ETL_VERSION` | `latest` | ETLegacy-Version, z. B. `2.86.2` |
| `AUTO_UPDATE` | `1` | `1` = bei jedem Start ein neueres VanguardMod-Release installieren und die Profildateien auffrischen (nur mit `VG_VERSION=latest`), siehe [Aktualisieren](#aktualisieren); `0` = nur bei Neuinstallation |
| `HUNK_MEGS` | `256` | Speicherpool der Engine in MB (nur Admin) |
| `PUBLIC_SERVER` | `1` | `1` = auf den Masterservern gelistet, `0` = nicht gelistet |
| `VG_BANLIST` | `1` | Spieler auf der globalen VanguardMod-Bannliste abweisen (kein Schlüssel nötig); der Server lädt die signierte Liste bei jedem Start und alle 5 Minuten, siehe [Globale Bannliste](#globale-bannliste). `0` = aus |
| `FASTDL_URL` | *(leer)* | Webspace für schnelle HTTP-Downloads, z. B. `https://dl.example.com`; das Spiel bekommt immer die `http://`-Form (ET-2.60b-Clients), der Webspace muss also auch über normales http ohne Weiterleitung antworten; gleicht auch eigene Maps ab, siehe [FastDL](#fastdl-schnelle-downloads) |
| `STATS_KEY` | *(leer)* | Server-Schlüssel `vgm_…` mit der Fähigkeit `matches.submit` von vanguardmod.com; schickt beendete Matches an die Website, siehe [Match-Statistiken](#match-statistiken). Leer = aus |
| `STATS_URL` | `https://vanguardmod.com` | Versteckt: Website, die die Match-Statistiken empfängt (nur https) |
| `VG_BANLIST_URL` | `https://vanguardmod.com/api/v1/banlist` | Versteckt: Quelle der signierten globalen Bannliste (nur https; nur für eine Testseite ändern) |
| `ETL_ARCH` | `auto` | Versteckt: `x86_64` oder `aarch64` erzwingen |
| `ETL_DOWNLOAD_URL` | *(leer)* | Versteckt: direkte URL eines ETLegacy-`.tar.gz`, umgeht die Suche auf etlegacy.com |
| `PROFILE_REPO`, `PROFILE_REF` | `vanguardmod/vanguard-tools`, `main` | Versteckt: Quelle der offiziellen Profile |

Leere BOT-Werte behalten die Werte des Profils. Secrets haben im Egg nie
einen Standardwert; das Startskript schreibt sie bei jedem Start nach
`vanguard/secrets.cfg` (Rechte 0600), deshalb erscheinen sie nicht in der
Konsole.

## Dateien: was dem Egg gehört und was dir

Alles liegt im Home-Verzeichnis des Servers (`/home/container`), das zugleich
`fs_basepath` und `fs_homepath` ist; Logs und die Admin-Datenbank sind daher
im Dateimanager des Panels sichtbar.

| Datei | Gehört | Bei Neuinstallation |
|---|---|---|
| `etlded`, `etmain/*.cfg` | Egg | ersetzt |
| `etmain/pak0-2.pk3` | Egg | behalten, wenn die Prüfsumme stimmt |
| `vanguard/qagame*`, `tvgame*`, `vanguard_v*.pk3` | Egg | ersetzt (altes pk3 entfernt) |
| `vanguard/omni-bot/` (außer `et/user/`, `et/logs/`) | Egg | ersetzt, wenn das Release eine vollständige Omni-bot-Laufzeit enthält, sonst behalten (ab Egg v1.3.3, Warnung im Installationslog) |
| `vanguard/server.cfg`, `profile.cfg`, `mapcycle.cfg`, `omni-bot.cfg`, `maps/*.vgfun` | Egg (Profil) | ersetzt, außer bei `custom` |
| `vanguard/secrets.cfg` | Egg | bei jedem Start aus dem Panel neu geschrieben |
| `etmain/<map>.pk3` aus der FastDL-`maps.txt` | Webspace | bei jedem Start geladen/ersetzt, wenn sie fehlt oder abweicht; nie gelöscht |
| `vanguard/local.cfg` | **dir** | nie angefasst |
| `vanguard/vanguardmod/banlist.txt` (+ `banlist.etag`, `banlist.last-modified`) | vanguardmod.com (mit `VG_BANLIST=1`) | bei jedem Start und alle 5 Minuten geladen; nur durch eine neuere, vollständige Liste ersetzt |
| `vanguard/vg_adminlevels.cfg`, `vg_admin.db`, `vanguardmod/` (alles andere darin), `games.log` | **dir** | nie angefasst |
| alles bei `SERVER_PROFILE=custom` | **dir** | nie angefasst |

Reihenfolge: `server.cfg` führt `profile.cfg` → `secrets.cfg` (Panel-Werte) →
`local.cfg` (deine) → `mapcycle.cfg` aus. Was in `local.cfg` steht, gewinnt
also gegen Profil und Panel. Eine Neuinstallation mit offiziellem Profil
schreibt außerdem `vanguard/etconfig_server.cfg` neu (die von der Engine
gespeicherten Cvars): die mit `seta` archivierten Cvars bleiben erhalten,
während von der Engine erzeugter Ballast entfällt und jedes Profil seine
eigenen Werte beim nächsten Start aus `profile.cfg` neu setzt. Dauerhafte
Änderungen gehören in `local.cfg`.

## Aktualisieren

**Automatisch beim Neustart (ab Egg v1.1.0).** Mit `AUTO_UPDATE=1` (Standard)
und `VG_VERSION=latest` prüft jeder Start zuerst GitHub:

- ein **neueres VanguardMod-Release** wird heruntergeladen, gegen die
  SHA-256-Prüfsumme geprüft, die GitHub für die Release-Datei
  veröffentlicht, in einen Staging-Ordner entpackt und dann eingetauscht
  (Mod-pk3, qagame/tvgame, Omni-bot-Laufzeit). Die Konsole meldet
  `auto-update: update v0.13.1 -> v0.14.0` oder
  `auto-update: VanguardMod v0.14.0 is up to date`.
- ein Release, das **unter derselben Version neu veröffentlicht** wurde
  (ab Egg v1.3.2), wird ebenfalls erkannt: der Installer merkt sich die
  SHA-256 der Server-Datei, und ändert sich GitHubs Prüfsumme für diese
  Version, lädt der Start sie neu (`auto-update: v0.24.1 was re-published
  (server.zip digest changed) - refreshing`). Ohne das behielt ein Server
  das alte pk3, während Spieler das neue luden, und ihr Spiel lud es endlos
  neu. Mit einem älteren Egg installierte Server bekommen das nach einer
  **Neuinstallation**.
- **nur vorwärts, nach Version statt nach Text** (ab Egg v1.3.4):
  Versionen werden so geordnet wie bei der Versionsprüfung auf
  vanguardmod.com. `v0.25.0-dev3` ist älter als `v0.25.0`, `-dev2` älter
  als `-dev10`, `v0.7.2.3` liegt zwischen `v0.7.2` und `v0.7.4`, und ein
  `-xN`-Build zählt wie sein Release (`v0.24.1-x3` = `v0.24.1`, `x3` <
  `x4`). Ein Release, das nicht neuer ist, wird nie installiert
  (`installed … is newer than the latest release … - kept`). Ist die
  Reihenfolge nicht sicher (eine Version, die es nicht lesen kann), ändert
  sich nichts (`cannot tell whether … is newer …`).
- **ein Build, der kein normales öffentliches Release ist, bleibt** (ab Egg
  v1.3.4): steht hinter `X.Y.Z` der installierten Version noch etwas
  (`-x3`, `-dev2`, `-rc1`, ein `git describe`-Anhang …), wurde er bewusst
  installiert (festgelegt oder mit einem anderen Egg), und ein
  öffentliches Release ersetzt ihn nie von selbst. Die Konsole meldet
  `auto-update: installed v0.24.1-x3 is a non-public build; auto-update
  skipped (newest public: v0.24.2). Reinstall to switch to the public
  build.` Eine **Neuinstallation** installiert das öffentliche Release; ein
  Server auf einem normalen Release (`v0.24.1`) aktualisiert wie bisher.
- **eigene Release-Linie** (ab Egg v1.3.4, nutzt das Dev-Egg): ist
  `VG_REPO` ein anderes Repository und `VG_TOKEN` dessen Nur-Lese-Token,
  folgt das Update nur den Releases dieses Repositorys (die höchste
  Version; mit `VG_PRERELEASE=1` auch Pre-Releases, Entwürfe nie) über die
  GitHub-API und schaut nie in `vanguardmod/vanguard-mod`. Das Token wird
  nicht an den Gameserver-Prozess weitergegeben.
- die ersetzten Dateien wandern nach **`.vg-previous/`** im Serverordner
  (eine Version wird aufbewahrt). Sie verlassen `vanguard/` absichtlich:
  ein altes pk3 dort läge weiter im Suchpfad des Pure-Servers.
- das **offizielle Profil** (`cup`, `fun`, `insanity`) wird aus
  `PROFILE_REPO@PROFILE_REF` aufgefrischt, wenn diese Ref einen neuen
  Commit hat. `custom` wird nie angefasst.
- **nie angefasst:** `local.cfg`, `secrets.cfg`, `vg_adminlevels.cfg`,
  `vg_admin.db`, die Omni-bot-Einstellungen in `et/user/` und die Logs.
- die **Omni-bot-Laufzeit wird nur durch eine vollständige ersetzt** (ab
  Egg v1.3.3): fehlen einem Release die Bot-Bibliothek der
  Server-Architektur (`omnibot_et.x86_64.so` / `omnibot_et.aarch64.so`),
  `global_scripts/` oder `et/`, bleibt die installierte Laufzeit, und das
  Log meldet `WARNING: auto-update: release ... has no complete Omni-bot
  runtime`. Der Installer (Neuinstallation) hält sich an dieselbe Regel.
  Warum: zwei VanguardMod-Dev-Builds erschienen ohne Omni-bot, und eine
  Neuinstallation hat die Bots gelöscht.
- **Fehler warnen nur** (GitHub nicht erreichbar oder Rate-Limit, falsche
  Prüfsumme, Platte voll): der Server startet mit der installierten
  Version. Die Prüfung bricht nach 3 s (Verbindung) / 8 s (gesamt) ab, ein
  unerreichbares GitHub verzögert den Start also nur um Sekunden.
- ein **festgelegtes `VG_VERSION`** (z. B. `0.13.1`) aktualisiert nie,
  weder Mod noch Profil.
- **VanguardMod v0.16.0 und neuer brauchen Egg v1.3.1 oder neuer** (v1.3.0
  hatte das richtige Startskript, lässt sich aber nicht installieren,
  siehe [Egg importieren](#egg-importieren)), um
  sich automatisch zu aktualisieren. Ihr pk3 trägt mit Nullen aufgefüllte
  Nummern (`vanguard_v000.016.000.pk3` statt `vanguard_v0.16.0.pk3`),
  damit Spieler, die noch ein altes pk3 in ihrem `vanguard/`-Ordner
  haben, das neueste laden: ETLegacy lädt die pk3s eines Ordners nach
  Namen sortiert, das letzte gewinnt, und `vanguard_v0.8.0.pk3` sortierte
  hinter `vanguard_v0.15.0.pk3`. Das Startskript älterer Eggs sucht nur
  `vanguard_v0.16.0.pk3`, warnt `release v0.16.0 has no
  vanguard/vanguard_v0.16.0.pk3 - keeping v0.15.0` und startet weiter
  mit der installierten Version. Abhilfe: **Update Egg** mit der neuen
  Egg-Datei und einmal **neu installieren**; das Startskript schreibt der
  Installer.

Zurückrollen: `VG_VERSION` auf die alte Version setzen (steht als
`previous_vanguard_version` in `vanguard/.egg-installed`) und neu
installieren, oder den Server stoppen und die Dateien aus `.vg-previous/`
zurück nach `vanguard/` verschieben (und das neue pk3 heraus). Die
ETLegacy-Engine selbst wird nur durch eine Neuinstallation aktualisiert.

Mit FastDL lädt der Release-Workflow jedes neue Mod-pk3 auf den Webspace
und behält dort die vorherigen Versionen, damit Spieler auf einem noch nicht
neu gestarteten Server weiterhin dessen Version herunterladen.

**Von Hand: Settings → Reinstall Server**. Mit `latest` installiert das die neuesten
ETLegacy- und VanguardMod-Releases und die aktuellen Profildateien. Deine
`local.cfg`, Admin-Datenbank, Bann-Cache und Logs bleiben. Verbundene
Spieler bekommen das neue Mod-pk3 beim nächsten Verbinden automatisch.

Profil wechseln: `SERVER_PROFILE` ändern und neu installieren.

Das Image (`ghcr.io/vanguardmod/gameserver:latest`) wird wöchentlich mit
Debian-Sicherheitsupdates neu gebaut; Wings zieht es beim nächsten Start.

## Versionen festlegen

- `ETL_VERSION=2.86.2` installiert genau diese ETLegacy-Version (jede unter
  <https://www.etlegacy.com/download/release/list> gelistete).
- `VG_VERSION=0.13.1` installiert dieses VanguardMod-Release.
- `PROFILE_REF=<Tag oder Commit>` (Admin) legt die Profildateien fest.
- Das Image hat Datums-Tags, zum Beispiel
  `ghcr.io/vanguardmod/gameserver:2026-12-06`; unter **Docker Image** des
  Servers eintragen, um es festzulegen.

Festgelegte Versionen ändern sich nur, wenn du sie änderst und neu installierst.

## FastDL (schnelle Downloads)

Spieler, denen ein pk3 fehlt (eine neue VanguardMod-Version, eine eigene
Map), laden es normalerweise vom Gameserver selbst, über UDP mit ein paar
hundert KB/s. Mit **FastDL** schickt der Gameserver sie stattdessen zu
einem Webspace, und sie laden über HTTP mit voller Geschwindigkeit. Seit
Egg v1.1.0 schaltet eine Variable das ein: **`FASTDL_URL`**, z. B.
`https://dl.example.com`.

**Aufbau des Webspace.** ETLegacy fragt nach `<FASTDL_URL>/<Ordner>/<Datei>`,
genau so geschrieben wie die Datei auf dem Gameserver heißt
(Groß-/Kleinschreibung zählt):

```
<FASTDL_URL>/vanguard/vanguard_v000.016.000.pk3  die Mod (ab v0.16.0; bis v0.15.0 vanguard_v0.14.0.pk3 usw.; und zzz_vanguard_modules_*.pk3)
<FASTDL_URL>/etmain/meinemap.pk3              eigene Maps
<FASTDL_URL>/etmain/maps.txt                  Manifest der eigenen Maps (siehe unten)
```

**Was das Startskript macht, wenn `FASTDL_URL` gesetzt ist:**

- schreibt `sv_allowDownload 1`, `sv_wwwDownload 1`, `sv_wwwBaseURL` (die
  URL ohne abschließendes `/`, **immer mit `http://`**, siehe unten) und
  `sv_wwwDlDisconnected 1` in
  `vanguard/secrets.cfg`; `local.cfg` kann jeden davon überschreiben.
  `sv_wwwDlDisconnected 1` (seit Egg v1.3.0, vorher `0`) lässt den
  Spieler den Server während des Downloads verlassen; danach verbindet
  er sich von selbst neu. Mit `0` sammelt der Server für den
  ladenden Spieler jede Chatzeile, Kill-Meldung und Spieler-Änderung
  (Bots!); nach einem langen Download (die Mod-pk3 ist über 20 MB groß,
  dazu Maps) waren mehr als die 256 Befehle aufgelaufen, die die Engine
  puffert, und der Spieler flog mit *„CL_GetServerCommand: a reliable
  command was cycled out"*. Der Preis von `1`: Der Slot ist während des
  Downloads frei, und ein fehlgeschlagener HTTP-Download endet mit einer
  Fehlermeldung statt mit einem langsamen UDP-Download vom Gameserver;
- holt `<FASTDL_URL>/etmain/maps.txt` und lädt jede gelistete Map, die in
  `etmain/` fehlt oder abweicht. Jede Map wird gegen ihren sha256 geprüft,
  bevor sie etwas ersetzt; Namen müssen schlicht `name.pk3` sein
  (Buchstaben, Ziffern, `_ . + -`), Original-Paks und Mod-pk3s werden
  abgelehnt, das Limit ist 300 MB pro Map und 15 Minuten für den ganzen
  Abgleich. Maps, die aus dem Manifest verschwinden, bleiben auf dem
  Server (im Dateimanager löschen).
- prüft einmal pro Start (ab Egg v1.3.4), ob die `http://`-URL die
  installierte Mod-pk3 mit `200` und **ohne Weiterleitung** ausliefert;
  sonst nennt eine Zeile `WARNING: FastDL: plain-http check of … failed
  (…)` die Antwort (z. B. `HTTP 301, redirect to https://…`).
- **blockiert den Start nie:** ein nicht erreichbarer Webspace, eine
  falsche Prüfsumme oder eine ungültige URL erzeugen nur
  `WARNING: FastDL: …` in der Konsole.

Warum die Maps auch auf dem Gameserver liegen müssen: ETLegacy nennt dem
Spieler Dateigröße und Prüfsumme seiner eigenen Kopie, deshalb brauchen
Gameserver und Webspace dieselbe Datei. Das Manifest hält sie gleich; du
lädst eine Map nur einmal hoch, auf den Webspace.

**`maps.txt`** ist schlichte `sha256sum`-Ausgabe, eine Zeile pro Map:

```
3f2c…e91a  meinemap.pk3
```

Nach jedem Map-Upload neu erzeugen, entweder mit
[`tools/fastdl-manifest.sh`](tools/fastdl-manifest.sh) in einer Shell auf
dem Webspace (`sh fastdl-manifest.sh /pfad/zu/etmain`) oder mit dem
Einzeiler `sha256sum -- *.pk3 > maps.txt` in `etmain/`. Die
VanguardMod-Projektserver erzeugen es automatisch (ein zeitgesteuerter
Workflow in vanguardmod/vanguard-mod); der FastDL-Abschnitt im Handbuch
beschreibt beide Wege.

Neue Maps kommen beim nächsten **Neustart** auf den Gameserver. Um eine
eigene Map zu spielen, trag sie auch in die Rotation ein
(`vanguard/local.cfg` oder, mit dem Profil `custom`, deine `mapcycle.cfg`).

**Normales http, keine Weiterleitung (ab Egg v1.3.4).** ETLegacy-Clients
laden über HTTPS (TLS 1.2+) und folgen Weiterleitungen, **ET-2.60b-Clients
können beides nicht**: 2.60b bringt libcurl 7.12.2 ohne SSL mit und folgt
keinen Weiterleitungen. Bei einer `https://`-URL oder einer `http://`-URL,
die auf https weiterleitet, bekommt ein 2.60b-Spieler `wwwdl fail` und
fällt auf den langsamen UDP-Download zurück; mit `sv_wwwDlDisconnected 1`
endet der Download stattdessen mit einer Fehlermeldung. Deshalb gibt das
Startskript dem Spiel immer die `http://`-Form von `FASTDL_URL`, auch wenn
du `https://` einträgst (der Map-Abgleich selbst nutzt die URL wie
eingetragen). Der Webspace muss normale http-Anfragen also mit der Datei
beantworten, nicht mit einer Weiterleitung auf https: eine
„HTTPS erzwingen“-Regel für diesen Host oder Ordner abschalten.
`local.cfg` kann weiterhin eine andere `sv_wwwBaseURL` setzen.

## Match-Statistiken

Seit Egg v1.2.0 kann der Server jedes beendete Match an
[vanguardmod.com](https://vanguardmod.com) schicken: Die Fun-Rangliste, die
Spielerprofile und (bei offiziellen Servern) die Karten auf der Startseite
zeigen dann deine Matches. Aus, bis du **`STATS_KEY`** setzt.

1. Trag den Server auf vanguardmod.com ein und lass ihn **verifizieren**;
   Statistiken nicht verifizierter Server werden abgelehnt.
2. Server-Admin-Bereich → dein Server → **API-Schlüssel** → **Schlüssel
   erstellen**, **`matches.submit`** („Match-Statistiken senden“) anhaken,
   den `vgm_…`-Schlüssel kopieren (wird nur einmal angezeigt).
3. In die Variable **Stats key** einfügen und den Server neu starten.

Die Konsole zeigt dann
`[vanguard-start] stats: sending finished matches to https://vanguardmod.com (log: stats-shipper.log)`.

So läuft es: Das Image enthält den
[stats-shipper](https://github.com/vanguardmod/vanguard-tools/tree/main/stats-shipper)
aus server-tools (feste Version, SHA-256 beim Bauen geprüft).
`vanguard-start.sh` startet ihn im Hintergrund und startet danach wie
bisher `etlded` per `exec`, damit etlded der Prozess bleibt, den das Panel
steuert (Konsole, `quit`, Absturzerkennung). Der Shipper bekommt die PID
von etlded und beendet sich, wenn etlded weg ist; ein Stop-Signal erreicht
beide. Er liest nur `vanguard/games.log` (das Startskript setzt
`g_log games.log` vor den Configs, die es noch überschreiben können),
schreibt sein Log nach `stats-shipper.log` und seinen Zustand und noch
nicht gesendete Matches nach `.stats-shipper/` im Serverordner. Matches
werden vor dem Senden gespoolt, ein Ausfall der Website oder ein harter
Stopp kostet also keins; sie gehen nach dem nächsten Start raus.

Datenschutz: nur der GUID-*Hash*, den die Mod in `games.log` schreibt
(derselbe wie bei `/vg_link`), Namen und Match-Zahlen; nie die rohe
`cl_guid`, nie eine IP. Der Schlüssel steht nur in der Umgebung des
Shippers und wird aus der von etlded entfernt. Ein falscher Schlüssel, ein
Image älter als v1.2.0 oder eine nicht erreichbare Website erzeugen nur
eine Warnung; der Spielserver startet immer. Details, Datenformat und
Fehlersuche: das stats-shipper-README und das Handbuch (Anhang
„Server-Tools“, „Match-Statistiken“).

## Globale Bannliste

Mit **`VG_BANLIST=1`** (Standard) weist der Server Spieler ab, die auf der
globalen VanguardMod-Bannliste stehen, und seit Egg v1.3.4 hält er diese
Liste auch selbst aktuell. Kein Schlüssel und kein Konto nötig: die Liste
ist öffentlich und signiert.

So funktioniert es:

- Die Mod lädt selbst nichts herunter. Sie prüft die signierte Datei
  `vanguard/vanguardmod/banlist.txt` (Ed25519-Signatur, Ablaufdatum und
  eine Seriennummer, die nie zurückgehen darf) bei jedem Mapstart und
  erneut innerhalb von etwa einer Minute, nachdem sich die Datei geändert
  hat; gelistete Spieler werden beim Verbinden abgewiesen, und Spieler, die
  schon auf dem Server sind, wenn sie gelistet werden, fliegen mit der
  normalen Bann-Meldung.
- `vanguard-start.sh` lädt die Liste von `VG_BANLIST_URL` (Standard
  `https://vanguardmod.com/api/v1/banlist`) **einmal vor dem Serverstart**,
  damit schon die erste Map sie hat, und danach **alle 5 Minuten** in einer
  Hintergrundschleife. Eine neu veröffentlichte Liste erreicht den Server
  damit in etwa 6 Minuten, ohne Mapwechsel oder Neustart.
- Eine unveränderte Liste kostet eine kleine Anfrage (bedingtes GET mit
  dem neben der Datei gespeicherten `ETag` / `Last-Modified`). Die Datei
  wird nur ersetzt, wenn der Server eine vollständige `VGBANLIST 1`-Datei
  mit einer mindestens so neuen Seriennummer schickt, und nur per atomarem
  Umbenennen, sodass die Mod nie eine halbe Datei sieht.
- Jedes Problem (Website nicht erreichbar, Zeitüberschreitung, eine
  Fehlerseite, eine kaputte oder ältere Liste) behält die vorhandene Datei
  und schreibt eine Zeile. Der Spielserver startet immer.
- Die Schleife endet mit dem Server (`quit`, Absturz oder Stopp im Panel).
  Sie schreibt nie in die Konsole: das erste Ergebnis steht beim Start als
  `[vanguard-start] banlist: …` da, alles danach geht nach
  `banlist-fetch.log` im Serververzeichnis (eine Zeile pro Änderung, mit
  UTC-Zeitstempel).

Prüfen: in der Konsole `[vanguard-start] banlist: updated to serial …`
beim Start, und der rcon-Befehl `vg_banlist_status` zeigt Seriennummer und
Anzahl der Einträge, die der Server durchsetzt. `VG_BANLIST=0` schaltet
die Bannliste ab (kein Download, nichts wird durchgesetzt).

## Fehlersuche

| Symptom | Lösung |
|---|---|
| Installationslog: `could not resolve the latest ETLegacy version, using pinned …` | etlegacy.com und die GitHub-API waren nicht erreichbar; der Installer nahm seine Fallback-Version. Später neu installieren oder `ETL_VERSION` festlegen. |
| Installationslog: `no etlegacy-v…-x86_64.tar.gz on the ETLegacy … release page` | Für diese Version gibt es keinen Build für deine CPU. Andere `ETL_VERSION` wählen. |
| Installationslog: `unexpected EOF while looking for matching` … `INSTALLATION FAILED in step "profile"` | Egg v1.2.0 oder v1.3.0: das Panel hat das Installationsskript bei 65.535 Bytes abgeschnitten. **Update Egg** mit v1.3.1 oder neuer (nicht Import Egg), dann **neu installieren**. |
| Installationslog: `download of the installer failed: …/install.sh` | Der Node erreicht GitHubs Release-Downloads nicht (`github.com`, `release-assets.githubusercontent.com`), oder das Egg stammt nicht aus einem Release. Ausgehendes HTTPS prüfen, dann **neu installieren**. |
| Installationslog: `installer checksum mismatch` | Das geladene `install.sh` ist nicht das, mit dem dieses Egg gebaut wurde (Proxy, kaputter Download, von Hand bearbeitete oder aus einem unveröffentlichten Commit gebaute Egg-Datei). Die `egg-vanguardmod.json` eines Releases nehmen und **neu installieren**. Die Prüfsumme nie von Hand „reparieren“. |
| Installationslog: `profile '…' not found` | Repository/Ref der Profile hat dieses Profil nicht. `PROFILE_REF` prüfen. |
| Konsole: `RCON_PASSWORD is empty` / `must have at least 8 characters` | RCON-Passwort im Startup-Tab setzen. |
| Konsole: `auto-update: installed … is a non-public build; auto-update skipped` | Der installierte Build ist kein normales öffentliches Release (siehe [Aktualisieren](#aktualisieren)); das Egg behält ihn absichtlich. Zum Wechsel auf das öffentliche Release **neu installieren**, sonst nichts tun. |
| Konsole: `auto-update: cannot tell whether … is newer than the installed …` | Eine der beiden Versionen hat eine Form, die das Update nicht ordnen kann, also ändert es nichts. Für das neueste Release **neu installieren**. |
| Konsole: `SERVER_PROFILE is 'cup' but 'fun' is installed` | Profil geändert; zum Übernehmen neu installieren. |
| Konsole: `INSTALLATION INCOMPLETE` oder `vanguard-start.sh not found` | Die letzte Installation ist nicht fertig geworden (oft: Speicher voll; während der Installation braucht sie etwa 1 GB frei). Installationslog prüfen, Platz schaffen oder das Disk-Limit erhöhen, dann **neu installieren**. |
| Server bleibt auf "starting" | Das Panel wartet auf `Opening IP socket`. In der Konsole den Fehler davor suchen; meist ist der Port schon belegt. |
| Clients können nicht verbinden | Die Allocation muss per **UDP** erreichbar sein. |
| Konsole: `banlist: fetch failed (…) - current file kept` | vanguardmod.com war nicht erreichbar, zu langsam oder hat mit einem Fehler geantwortet. Der Server behält seine Liste und versucht es alle 5 Minuten erneut; `banlist-fetch.log` zeigt, wann es wieder klappt. Ausgehendes HTTPS des Nodes prüfen. |
| Konsole: `WARNING: ban list: no list on disk yet` | Schon der allererste Download ist fehlgeschlagen, es wird also noch keine Liste durchgesetzt. Alle 5 Minuten neuer Versuch; sonst nichts zu tun, sobald der Node vanguardmod.com erreicht. |
| Konsole: `WARNING: ban list: curl is missing` | Der Server läuft auf einem alten oder fremden Docker-Image. `ghcr.io/vanguardmod/gameserver:latest` verwenden. |
| Konsole: `WARNING: FastDL: could not fetch …/etmain/maps.txt` | Der Webspace ist nicht erreichbar, die URL ist falsch oder `maps.txt` fehlt. Der Server startet trotzdem; die URL im Browser prüfen. |
| Konsole: `WARNING: FastDL: … checksum mismatch` | `maps.txt` ist älter als die Map-Datei. `maps.txt` neu erzeugen, dann neu starten. |
| Konsole: `WARNING: FastDL: plain-http check of … failed (HTTP 301, redirect to https://…)` | Der Webspace leitet normales http auf https weiter. ET-2.60b-Clients können dem nicht folgen (kein TLS, keine Weiterleitungen). Den FastDL-Host oder -Ordner über normales http ohne Weiterleitung ausliefern, dann neu starten. Stattdessen `HTTP 404`: die Mod-pk3 fehlt auf dem Webspace (siehe Aufbau oben). |
| Spieler laden langsam, obwohl `FASTDL_URL` gesetzt ist | Die Datei fehlt auf dem Webspace unter genau diesem Namen (Groß-/Kleinschreibung!), deshalb ist der Client auf den UDP-Download zurückgefallen. |
| `failed to load qagame` | Falsche Architektur oder beschädigte Installation: neu installieren. |
| Bots joinen nicht | `OMNIBOT=auto` mit dem Profil `cup` heißt keine Bots. `OMNIBOT=1` setzen oder `fun` nehmen. |
| Serverlog `Omni-bot: Looking for .../omnibot_et.x86_64.so, not found` / `Unable to Initialize Omni-Bot`; Installationslog `WARNING: ... no complete Omni-bot runtime` oder `[WARN] vanguard/omni-bot/... missing` | Das installierte VanguardMod-Release hat keine Omni-bot-Laufzeit, und vorher war auch keine installiert. Mit Egg v1.3.2 oder älter hat eine Neuinstallation mit so einem Release auch eine funktionierende gelöscht. Egg auf v1.3.3 oder neuer aktualisieren und mit einem Release **neu installieren**, das `vanguard/omni-bot/` enthält (jedes reguläre Release). |
| `GeoIP: Error opening database GeoIP.dat` | Harmlos (keine Länderflaggen). Der Installer lädt die Datei; neu installieren, falls der Mirror nicht erreichbar war. |
| Deine `custom`-Einstellungen werden nach einem Mapwechsel überschrieben | ETLegacys `g_customConfig` (Standard `defaultpublic`) lädt bei jedem Mapstart eine `.config`-Datei. `set g_customConfig ""` in deine `server.cfg` schreiben (die angelegte hat es, die offiziellen Profile auch). |

Mehr: das [VanguardMod-Handbuch](https://github.com/vanguardmod/vanguard-manual/releases)
(Kapitel "Server einrichten", Abschnitt "Pterodactyl"), das Online-Handbuch
auf [vanguardmod.com](https://vanguardmod.com) und die
[Issues](https://github.com/vanguardmod/vanguard-egg/issues).

## Das Docker-Image

`docker/Dockerfile`, gebaut für linux/amd64 und linux/arm64:

- `debian:trixie-slim`: glibc (die Linux-Builds von ETLegacy und VanguardMod
  sind glibc-Binaries, Alpine/musl scheidet aus), aktuelles Debian stable, klein
- nur `libstdc++6`, `libgcc-s1` (qagame und Omni-Bot), `ca-certificates`,
  `iproute2` (`INTERNAL_IP` wie in den Yolks) und `tini` (PID 1: leitet
  Signale weiter, räumt Zombie-Prozesse ab), dazu `curl`/`unzip` (FastDL,
  Auto-Update) und das fest versionierte `vanguard-stats-shipper`-Programm
  (Match-Statistiken, Egg v1.2.0). etlded selbst braucht nur libc.
  **Keine 32-Bit-Bibliotheken**: das Egg installiert die 64-Bit-Engine, die
  nur 64-Bit-Mods lädt.
- Benutzer `container` (uid/gid 988), `WORKDIR /home/container` und ein
  Entrypoint, der `{{VAR}}` in `STARTUP` zu `${VAR}` macht und ausführt, wie
  die Pterodactyl-Yolks
- keine Spieldateien und keine Secrets: alles kommt aus dem Server-Volume und
  dem Panel

Tags: `latest` (main), `YYYY-MM-DD` (Build-Datum), `sha-<commit>` und
`X.Y.Z` für Egg-Releases `egg-vX.Y.Z`.

## Entwicklung

Siehe [README.md](README.md#development) (englisch) und
[CONTRIBUTING.de.md](CONTRIBUTING.de.md).

**Größengrenze.** Das Panel speichert jedes Textfeld eines Eggs
(Installationsskript, Startzeile, Config-Blöcke, Variablenbeschreibungen)
in einer MySQL-`TEXT`-Spalte mit höchstens 65.535 Bytes und schneidet
Längeres stillschweigend ab; Egg v1.2.0 und v1.3.0 sind daran gescheitert.
`tools/validate-egg.py` (CI und Release) lehnt jedes Feld über 60.000 Bytes
und ein Installationsskript über 16 KB ab. Der Installer selbst
(`egg/install.sh`, Release-Asset `install.sh`) darf wachsen; im Egg steht
nur der Bootstrap (`egg/bootstrap.sh`), der ihn lädt, per SHA-256 prüft und
ausführt. Releases: `egg/VERSION` setzen und neu bauen, CHANGELOG-Abschnitt
anlegen, `egg-vX.Y.Z` taggen; der Release-Workflow lehnt einen Tag ab, der
nicht zu `egg/VERSION` passt.

## Projekt-Repositories

<!-- Keep this table identical in every public VanguardMod README
     (vanguard, docs, server-tools, media, pterodactyl, org profile);
     only public repositories, the website and the manual. -->

| Repo | Was |
|---|---|
| [vanguardmod/vanguard-mod](https://github.com/vanguardmod/vanguard-mod) | Der Mod. GPL-3.0-or-later. Releases: <https://github.com/vanguardmod/vanguard-mod/releases> |
| [vanguardmod/vanguard-manual](https://github.com/vanguardmod/vanguard-manual) | Das Handbuch, Englisch und Deutsch (AsciiDoc → PDF/HTML). Releases: <https://github.com/vanguardmod/vanguard-manual/releases> |
| [vanguardmod/vanguard-tools](https://github.com/vanguardmod/vanguard-tools) | Werkzeuge für Serverbetreiber: der Config-Builder (GUI + CLI für `server.cfg`), der Updater `vanguard-update`, der Stats-Shipper (fertige Matches an vanguardmod.com) und die Konfiguration der offiziellen Server |
| [vanguardmod/vanguard-egg](https://github.com/vanguardmod/vanguard-egg) | Pterodactyl-Egg und Docker-Image (`ghcr.io/vanguardmod/gameserver`) für VanguardMod-Gameserver (dieses Repository). MIT |
| [vanguardmod/vanguard-media](https://github.com/vanguardmod/vanguard-media) | Screenshots und GIFs für Handbuch, Website und diese READMEs, die Videos (Trailer, Gameplay-Videos und Feature-Clips; Player: <https://vanguardmod.github.io/media/de/>), dazu der Asset-Leitfaden und die Prüfskripte für Modell-, Textur- und Sound-Ersteller. Alle Rechte vorbehalten (Prüfskripte: MIT) |
| [vanguardmod.com](https://vanguardmod.com) | Website. Downloads, Online-Handbuch, öffentliche Serverliste und die globale Bannliste werden ausgerollt (die Live-Seite zeigt noch "coming soon") |

## Lizenz

MIT, siehe [LICENSE](LICENSE).
