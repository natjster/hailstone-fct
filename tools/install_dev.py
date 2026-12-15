#!/usr/bin/env python3
"""Copies addon/ into a Hailstone folder as the test script `fct-dev`.

    python tools/install_dev.py <hailstone-folder>
    (or set HAILSTONE_DIR and give no folder)

Then, in game: switch FCT off in Add-ons, so the two copies don't both draw and both claim /fct,
and run `/lua run fct-dev`. The test copy says "Loaded v<version>-dev" when it starts. Stop it
with `/fct stop`, and switch FCT back on in Add-ons.

The test copy runs as a script put in by hand, which has every permission. Before publishing,
install the signed release through Add-ons to check FCT with only the permissions it asks for.

It goes in scripts/lua/ when the client has that folder (0.7.5-beta and newer), else in scripts/.
Each run replaces the test copy completely, so files removed from addon/ go too. The add-on
Hailstone installed through Add-ons is never touched, and neither are FCT's saved settings.
"""

import argparse
import os
import re
import shutil
import sys

NAME = "fct-dev"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "addon")


def fail(msg):
    sys.exit("error: " + msg)


def main():
    p = argparse.ArgumentParser(description="Install addon/ as the test script fct-dev.")
    p.add_argument("hailstone", nargs="?", default=os.environ.get("HAILSTONE_DIR"),
                   help="the Hailstone folder (the one holding scripts/); default: $HAILSTONE_DIR")
    args = p.parse_args()
    if not args.hailstone:
        fail("give the Hailstone folder (the one holding scripts/), or set HAILSTONE_DIR")
    scripts = os.path.join(os.path.abspath(args.hailstone), "scripts")
    if not os.path.isdir(scripts):
        fail(scripts + " does not exist; is " + args.hailstone + " the Hailstone folder?")
    # 0.7.5-beta and newer run scripts only from scripts/lua/ (and move ones left in scripts/ there).
    if os.path.isdir(os.path.join(scripts, "lua")):
        scripts = os.path.join(scripts, "lua")
    if not os.path.isfile(os.path.join(SOURCE, "init.lua")):
        fail("addon/init.lua is missing; run this from a hailstone-fct checkout")

    dest = os.path.join(scripts, NAME)
    stage = dest + ".new"
    if os.path.exists(stage):
        shutil.rmtree(stage)
    shutil.copytree(SOURCE, stage, ignore=shutil.ignore_patterns(".*"))

    # Mark the copy, so its "Loaded v..." line says which FCT is running.
    constants = os.path.join(stage, "core", "constants.lua")
    with open(constants, "rb") as f:
        text = f.read().decode("utf-8")
    text, n = re.subn(r'(M\.VERSION = ")([^"]+)(")', r'\g<1>\g<2>-dev\g<3>', text, count=1)
    if n != 1:
        shutil.rmtree(stage)
        fail("M.VERSION not found in core/constants.lua")
    with open(constants, "wb") as f:
        f.write(text.encode("utf-8"))

    if os.path.exists(dest):
        shutil.rmtree(dest)
    os.replace(stage, dest)

    count = sum(len(files) for _, _, files in os.walk(dest))
    print("Installed " + str(count) + " files in " + dest)
    print("In game: switch FCT off in Add-ons, then /lua run " + NAME)


if __name__ == "__main__":
    main()
