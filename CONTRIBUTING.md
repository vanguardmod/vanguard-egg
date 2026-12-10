# Contributing

[Deutsch](CONTRIBUTING.de.md)

Thanks for helping. Issues and pull requests are welcome.

- **Edit the sources, not the egg JSON.** `egg/egg.template.json`,
  `egg/install.sh`, `egg/vanguard-start.sh`, `egg/bootstrap.sh` and
  `egg/VERSION` are built into `egg-vanguardmod.json` by
  `python3 tools/build-egg.py`. Commit both; CI
  (`tools/build-egg.py --check`) fails otherwise.
- **Keep the installer out of the egg.** The panel cuts every egg text
  field after 65,535 bytes (MySQL `TEXT`) without an error. The egg only
  carries `egg/bootstrap.sh`; the full installer is the release asset
  `install.sh`, pinned by SHA-256. `tools/validate-egg.py` refuses fields
  above 60,000 bytes and an install script above 16 KB.
- **Comment why.** Every script block says what it does and why; keep the
  comments true when you change behaviour.
- **Never put a secret into the egg** (defaults, descriptions, examples).
- **Test** with `tools/validate-egg.py`, `shellcheck -S warning` and the
  smoke test (README, "Development"). Say in the PR what you could not test.
- **Changelog:** add a line under `## [Unreleased]` in `CHANGELOG.md`.
- **Both languages:** user-facing text goes into `README.md` and
  `README.de.md`.
- Commits follow [Conventional Commits](https://www.conventionalcommits.org)
  (`feat(egg): …`, `fix(image): …`, `ci: …`, `docs: …`).

Releasing (maintainers): set `egg/VERSION` to `X.Y.Z` and rebuild, move
`[Unreleased]` to `## [X.Y.Z] - date`, merge, tag `egg-vX.Y.Z` on main and
push the tag. The release workflow refuses a tag that differs from
`egg/VERSION`.
