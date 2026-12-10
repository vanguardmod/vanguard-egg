#!/usr/bin/env python3
"""Build (or check) egg-vanguardmod.json and the full installer from sources.

Why a build step: Pterodactyl stores the install script as one JSON string,
which is unreadable to review and impossible to lint. The sources are kept
as normal files instead:

    egg/VERSION             the egg version X.Y.Z (release tag egg-vX.Y.Z;
                            release.yml refuses a tag that does not match)
    egg/egg.template.json   egg metadata and variables, with placeholders
    egg/install.sh          the full installation script
    egg/vanguard-start.sh   the start script; install.sh writes it into the
                            server directory (embedded at @@VANGUARD_START_SH@@)
    egg/bootstrap.sh        the small script the EGG carries (since 1.3.1)

Why a bootstrap (egg-v1.3.1): the panel stores the install script in a
MySQL TEXT column (65,535 bytes) and silently cuts longer scripts. The full
installer (install.sh with vanguard-start.sh inside) is ~70 KB, so egg-v1.2.0
and egg-v1.3.0 failed mid-script. The egg now carries egg/bootstrap.sh
(a few KB); it downloads the full installer from the release asset
"install.sh" of egg-v<VERSION> and runs it only if its SHA-256 equals the
one this tool writes into the bootstrap. The installer bytes are a pure
function of the sources, so the release workflow rebuilds the identical
file and checks the checksum again before uploading it.

Usage:
    tools/build-egg.py                   write egg-vanguardmod.json
    tools/build-egg.py --check           exit 1 if egg-vanguardmod.json is
                                         stale (CI runs this so the JSON never
                                         drifts from the sources)
    tools/build-egg.py --installer FILE  write the full installer to FILE
                                         (release asset "install.sh"; tests)

exported_at is taken from the existing egg when the content is unchanged,
so rebuilding without changes produces a byte-identical file.
"""

from __future__ import annotations

import datetime
import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EGG = ROOT / "egg-vanguardmod.json"
TEMPLATE = ROOT / "egg" / "egg.template.json"
INSTALL = ROOT / "egg" / "install.sh"
START = ROOT / "egg" / "vanguard-start.sh"
BOOTSTRAP = ROOT / "egg" / "bootstrap.sh"
VERSION = ROOT / "egg" / "VERSION"


def egg_version() -> str:
    """Return egg/VERSION (X.Y.Z); it ends up in the bootstrap's download URL."""
    ver = VERSION.read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", ver):
        sys.exit(f"egg/VERSION must be X.Y.Z (got {ver!r})")
    return ver


def render_installer() -> bytes:
    """Return the full installer (release asset install.sh) as bytes.

    Deterministic: same sources, same bytes, same SHA-256. The bootstrap in
    the egg pins exactly this checksum.
    """
    start = START.read_text(encoding="utf-8")
    # The start script is embedded in a quoted heredoc in install.sh; its
    # delimiter must not appear on a line of its own inside the script.
    if "\nVANGUARD_START_SH_EOF\n" in "\n" + start:
        sys.exit("vanguard-start.sh must not contain the heredoc delimiter")
    install = INSTALL.read_text(encoding="utf-8")
    if install.count("@@VANGUARD_START_SH@@") != 1:
        sys.exit("install.sh must contain the @@VANGUARD_START_SH@@ marker exactly once")
    install = install.replace("@@VANGUARD_START_SH@@", start.rstrip("\n"))
    install = install.replace("@@EGG_VERSION@@", egg_version())
    if re.search(r"@@[A-Z0-9_]+@@", install):
        sys.exit("install.sh has an unknown @@...@@ placeholder")
    return install.encode("utf-8")


def render_bootstrap() -> str:
    """Return the egg's installation script: bootstrap.sh with version + SHA."""
    boot = BOOTSTRAP.read_text(encoding="utf-8")
    for marker in ("@@EGG_VERSION@@", "@@INSTALLER_SHA256@@"):
        if marker not in boot:
            sys.exit(f"bootstrap.sh must contain {marker}")
    boot = boot.replace("@@EGG_VERSION@@", egg_version())
    boot = boot.replace("@@INSTALLER_SHA256@@", hashlib.sha256(render_installer()).hexdigest())
    return boot


def render(exported_at: str) -> str:
    """Return the egg JSON text for the given exported_at timestamp."""
    egg = json.loads(TEMPLATE.read_text(encoding="utf-8"))
    egg["exported_at"] = exported_at
    egg["scripts"]["installation"]["script"] = render_bootstrap()
    # 4-space indent like panel exports; ensure_ascii=False keeps the file
    # readable (the panel accepts UTF-8).
    return json.dumps(egg, indent=4, ensure_ascii=False) + "\n"


def main() -> int:
    """Build or check the egg; see the module docstring."""
    args = sys.argv[1:]
    if args[:1] == ["--installer"]:
        if len(args) != 2:
            sys.exit("usage: tools/build-egg.py --installer FILE")
        data = render_installer()
        Path(args[1]).write_bytes(data)
        print(f"wrote {args[1]} ({len(data)} bytes, sha256 {hashlib.sha256(data).hexdigest()})")
        return 0
    check = "--check" in args
    old = EGG.read_text(encoding="utf-8") if EGG.exists() else ""
    old_ts = json.loads(old).get("exported_at") if old else None

    # Reuse the old timestamp if nothing else changed, else stamp "now".
    if old_ts:
        candidate = render(old_ts)
        if candidate == old:
            if check:
                print("egg-vanguardmod.json is up to date")
            return 0
    if check:
        print("egg-vanguardmod.json is stale: run tools/build-egg.py and commit the result",
              file=sys.stderr)
        return 1
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat()
    EGG.write_text(render(now), encoding="utf-8")
    print(f"wrote {EGG.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
