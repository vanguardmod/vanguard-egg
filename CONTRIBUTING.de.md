# Mitwirken

[English](CONTRIBUTING.md)

Danke für deine Hilfe. Issues und Pull Requests sind willkommen.

- **Die Quellen bearbeiten, nicht das Egg-JSON.** `egg/egg.template.json`,
  `egg/install.sh`, `egg/vanguard-start.sh`, `egg/bootstrap.sh` und
  `egg/VERSION` werden von `python3 tools/build-egg.py` zu
  `egg-vanguardmod.json` gebaut. Beides committen; sonst schlägt die CI
  (`tools/build-egg.py --check`) fehl.
- **Den Installer nicht ins Egg packen.** Das Panel schneidet jedes
  Textfeld eines Eggs nach 65.535 Bytes ab (MySQL `TEXT`), ohne Fehler.
  Das Egg enthält nur `egg/bootstrap.sh`; der vollständige Installer ist
  das Release-Asset `install.sh`, per SHA-256 festgenagelt.
  `tools/validate-egg.py` lehnt Felder über 60.000 Bytes und ein
  Installationsskript über 16 KB ab.
- **Das Warum kommentieren.** Jeder Skriptblock sagt, was er tut und warum;
  bei Verhaltensänderungen die Kommentare mitziehen.
- **Nie ein Secret ins Egg** (Standardwerte, Beschreibungen, Beispiele).
- **Testen** mit `tools/validate-egg.py`, `shellcheck -S warning` und dem
  Smoke-Test (README, "Development"). Im PR sagen, was nicht testbar war.
- **Changelog:** eine Zeile unter `## [Unreleased]` in `CHANGELOG.md`.
- **Beide Sprachen:** Texte für Nutzer gehören in `README.md` und
  `README.de.md`.
- Commits nach [Conventional Commits](https://www.conventionalcommits.org)
  (`feat(egg): …`, `fix(image): …`, `ci: …`, `docs: …`).

Release (Maintainer): `egg/VERSION` auf `X.Y.Z` setzen und neu bauen,
`[Unreleased]` zu `## [X.Y.Z] - Datum` machen, mergen, auf main
`egg-vX.Y.Z` taggen und den Tag pushen. Der Release-Workflow lehnt einen
Tag ab, der nicht zu `egg/VERSION` passt.
