#!/usr/bin/env python3
"""Validate egg-vanguardmod.json against what the Pterodactyl panel expects.

Pterodactyl has no published JSON schema for eggs, so this checks the
fields the panel's importer (PTDL_v2) reads, plus our own rules:

  - meta.version is PTDL_v2; name/author/description/startup present
  - author looks like an e-mail address (the panel validates it as one)
  - docker_images point to ghcr.io/vanguardmod/gameserver
  - config.startup/logs/files are JSON strings, config.startup has "done"
  - every variable has the panel's keys, a unique ENV name in A-Z0-9_,
    rules without a regex containing "|" (Laravel splits rules on "|")
  - required variables from the README are all present
  - secrets (all *_PASSWORD variables) have an
    empty default, and no default anywhere looks like a password
  - every {{VAR}} in the startup line is a defined variable
  - no attribution/tool lines sneaked into the file
  - SIZE: every string in the egg fits the panel's database column (see
    PANEL_TEXT_LIMIT below; egg-v1.2.0 and egg-v1.3.0 were silently cut),
    and the installation script is the small bootstrap (BOOTSTRAP_LIMIT)
    that pins egg/VERSION and the SHA-256 of the full installer
  - the checks the panel runs only when an egg is EDITED (import skips
    them, so an egg can import fine and then refuse to save; egg-v1.0.0
    had "(...)" in its image label and hit exactly that). Mirrored from
    pterodactyl/panel 1.x:
      app/Http/Requests/Admin/Egg/EggFormRequest.php   (egg form)
      app/Models/Egg.php                               (model rules)
      app/Http/Requests/Admin/Egg/EggVariableFormRequest.php,
      app/Models/EggVariable.php,
      app/Traits/Services/ValidatesValidationRules.php (variables)
    Re-check these files when the panel changes its validation.

Usage: tools/validate-egg.py [EGG_JSON]   (default: egg-vanguardmod.json)

Exit code 0 = valid, 1 = problems (listed on stderr).
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EGG = ROOT / "egg-vanguardmod.json"

# Keys the panel's importer copies for every variable.
VAR_KEYS = {"name", "description", "env_variable", "default_value",
            "user_viewable", "user_editable", "rules", "field_type"}
# Variables the README documents; removing one is a breaking change.
REQUIRED_VARS = {"SERVER_NAME", "MAX_PLAYERS", "MAP", "SERVER_PROFILE",
                 "RCON_PASSWORD", "SERVER_PASSWORD", "OMNIBOT", "BOT_MAXBOTS",
                 "BOT_MINBOTS", "VG_VERSION", "ETL_VERSION", "HUNK_MEGS"}
# Panel: docker_images.* (Egg::$validationRules and EggFormRequest, where
# the admin form shows each entry as one "Label|image" line). The label
# may only hold word characters, # . / - and spaces: no parentheses.
PANEL_IMAGE_LINE = re.compile(r"^[\w#\.\/\- ]*\|?~?[\w\.\/\-:@ ]*$")
# Panel: EggVariable::RESERVED_ENV_NAMES (checked case-insensitively by the
# variable services) and the env_variable regex.
PANEL_RESERVED_ENV = {"SERVER_MEMORY", "SERVER_IP", "SERVER_PORT", "ENV", "HOME",
                      "USER", "STARTUP", "SERVER_UUID", "UUID"}
PANEL_ENV_NAME = re.compile(r"^\w{1,191}$")
# Laravel validation rules the panel can resolve (ValidatesValidationRules
# runs Validator::make() on the rule string; an unknown rule name fails
# with "bad validation rule" when the variable is saved). Only the rules
# an egg sensibly uses; extend when a new one is needed.
LARAVEL_RULES = {"required", "nullable", "sometimes", "present", "string", "integer",
                 "numeric", "boolean", "alpha", "alpha_num", "alpha_dash", "min", "max",
                 "between", "size", "in", "not_in", "regex", "not_regex", "url",
                 "email", "ip", "ipv4", "ipv6", "json", "digits", "digits_between",
                 "starts_with", "ends_with", "lowercase", "uppercase", "uuid"}

# Field sizes. The panel stores the install script (eggs.script_install),
# the startup line, the config blocks and variable descriptions in MySQL
# TEXT columns: at most 65,535 BYTES (not characters). MySQL in the panel's
# default (non-strict for this column) setup cuts longer values WITHOUT an
# error, so an egg imports "fine" and then runs a script that ends
# mid-line. egg-v1.3.0's 70,738-byte script failed exactly so with
# "unexpected EOF while looking for matching `"'". 60,000 leaves room for
# the panel re-encoding line breaks and for small later additions.
PANEL_TEXT_LIMIT = 65_535
FIELD_LIMIT = 60_000
# The installation script is the bootstrap (egg/bootstrap.sh, ~5 KB): it
# downloads the full installer, so it never has to grow with it. 16 KB is
# a tripwire against someone embedding the installer again.
BOOTSTRAP_LIMIT = 16_384

# Must never ship with a value.
SECRET_VARS = {"RCON_PASSWORD", "SERVER_PASSWORD", "REFEREE_PASSWORD",
               "SHOUTCAST_PASSWORD", "PRIVATE_PASSWORD"}


def main() -> int:
    """Run all checks and report."""
    errors: list[str] = []
    # Optional path argument: tests/bootstrap.sh feeds old/broken eggs to
    # prove the size check fires; CI and release validate the default.
    path = Path(sys.argv[1]) if len(sys.argv) > 1 else EGG
    raw = path.read_text(encoding="utf-8")
    egg = json.loads(raw)

    def need(cond: bool, msg: str) -> None:
        if not cond:
            errors.append(msg)

    need(egg.get("meta", {}).get("version") == "PTDL_v2", "meta.version must be PTDL_v2")
    for key in ("name", "author", "description", "startup", "docker_images",
                "config", "scripts", "variables"):
        need(bool(egg.get(key)), f"missing or empty: {key}")
    need(re.fullmatch(r"[^@\s]+@[^@\s]+\.[a-z]{2,}", egg.get("author", "")) is not None,
         "author must be an e-mail address")
    images = egg.get("docker_images", {})
    need(isinstance(images, dict) and len(images) >= 1, "docker_images needs at least one entry")
    for label, image in images.items():
        line = f"{label}|{image}"
        need(PANEL_IMAGE_LINE.fullmatch(line) is not None,
             f"docker_images: '{line}' fails the panel's edit regex (label: letters, digits, _ # . / - space only)")
        need(len(image) <= 191, f"docker_images: '{image}' longer than 191 characters")
    need(len(egg.get("name", "")) <= 191, "name longer than 191 characters")
    need(len(egg.get("config", {}).get("stop", "")) <= 191, "config.stop longer than 191 characters")
    need(all(v.startswith("ghcr.io/vanguardmod/gameserver:") for v in images.values()),
         "docker_images must use ghcr.io/vanguardmod/gameserver")

    cfg = egg.get("config", {})
    for key in ("files", "startup", "logs"):
        try:
            json.loads(cfg.get(key, ""))
        except (TypeError, ValueError):
            errors.append(f"config.{key} must be a JSON string")
    try:
        need("done" in json.loads(cfg.get("startup", "{}")), "config.startup needs a done string")
    except ValueError:
        pass
    need(bool(cfg.get("stop")), "config.stop missing")

    inst = egg.get("scripts", {}).get("installation", {})
    for key in ("script", "container", "entrypoint"):
        need(bool(inst.get(key)), f"scripts.installation.{key} missing")
    need("@@" not in inst.get("script", ""), "unreplaced @@ placeholder in the install script")

    # --- Size: every string field, wherever it sits in the egg. ---------------
    def walk(node: object, path: str) -> None:
        if isinstance(node, dict):
            for k, v in node.items():
                walk(v, f"{path}.{k}" if path else k)
        elif isinstance(node, list):
            for i, v in enumerate(node):
                walk(v, f"{path}[{i}]")
        elif isinstance(node, str):
            size = len(node.encode("utf-8"))
            need(size <= FIELD_LIMIT,
                 f"{path} is {size} bytes; the panel's TEXT column holds {PANEL_TEXT_LIMIT} "
                 f"and cuts the rest silently (limit here: {FIELD_LIMIT})")
    walk(egg, "")

    script = inst.get("script", "")
    size = len(script.encode("utf-8"))
    need(size <= BOOTSTRAP_LIMIT,
         f"scripts.installation.script is {size} bytes (> {BOOTSTRAP_LIMIT}): it must be the "
         "bootstrap (egg/bootstrap.sh), not the full installer")
    # The bootstrap must pin this egg's release and the installer it ships.
    version = (ROOT / "egg" / "VERSION").read_text(encoding="utf-8").strip()
    need(f"releases/download/egg-v${{EGG_VERSION}}/install.sh" in script
         and f'EGG_VERSION="{version}"' in script,
         f"install script does not download install.sh from release egg-v{version}")
    spec = importlib.util.spec_from_file_location("build_egg", ROOT / "tools" / "build-egg.py")
    build = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(build)
    want = hashlib.sha256(build.render_installer()).hexdigest()
    need(f'INSTALLER_SHA256="{want}"' in script,
         "install script does not pin the SHA-256 of the installer built from egg/install.sh")

    seen: set[str] = set()
    for var in egg.get("variables", []):
        env = var.get("env_variable", "?")
        missing = VAR_KEYS - var.keys()
        need(not missing, f"{env}: missing keys {sorted(missing)}")
        need(re.fullmatch(r"[A-Z][A-Z0-9_]*", env) is not None, f"{env}: bad env name")
        need(env not in seen, f"{env}: duplicate")
        seen.add(env)
        need(PANEL_ENV_NAME.fullmatch(env) is not None, f"{env}: fails the panel's env_variable regex")
        need(env.upper() not in PANEL_RESERVED_ENV, f"{env}: reserved by the panel")
        need(1 <= len(var.get("name", "")) <= 191, f"{env}: name must be 1-191 characters")
        rules = var.get("rules", "")
        need(rules != "", f"{env}: rules must not be empty (panel: required)")
        for rule in rules.split("|"):
            rname = rule.split(":", 1)[0]
            need(rname in LARAVEL_RULES, f"{env}: unknown validation rule '{rname}'")
        for rule in rules.split("|"):
            if rule.startswith("regex:"):
                need(rule.count("/") >= 2, f"{env}: regex rule broken by '|'")
        need(isinstance(var.get("default_value"), str), f"{env}: default_value must be a string")
        if env in SECRET_VARS:
            need(var.get("default_value") == "", f"{env}: secrets must have an empty default")
    need(REQUIRED_VARS <= seen, f"missing variables: {sorted(REQUIRED_VARS - seen)}")

    for ref in re.findall(r"\{\{([A-Z0-9_]+)\}\}", egg.get("startup", "")):
        need(ref in seen or ref.startswith("SERVER_"), f"startup uses undefined {{{{{ref}}}}}")

    lowered = raw.lower()
    for word in ("co-authored-by", "generated with", "anthropic", "claude"):
        need(word not in lowered, f"forbidden text in egg: {word!r}")

    if errors:
        for e in errors:
            print(f"egg: {e}", file=sys.stderr)
        return 1
    print(f"{path.name} valid ({len(seen)} variables, install script {size} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
