#!/usr/bin/env bash
# Pre-publish privacy & hygiene gate. Fails on local OS paths, private IPs, secrets or proprietary
# EQ file names anywhere in the repository, and on anything but text files inside addon/.
#
# Inside a git work tree it checks tracked files and untracked ones not ignored by .gitignore.
# Outside one (a plain copy of the folder) it checks every file, so it never passes unchecked.
# A search that fails to run is a failure, never a pass.
set -uo pipefail # no -e: grep's exit status (0 match, 1 none, 2+ error) is checked by hand

cd "$(dirname "$0")/.." || { echo "FAIL: cannot enter the repository folder."; exit 1; }

echo "Running privacy & hygiene audit..."

# 0. The add-on must be here at all.
if [ ! -f addon/init.lua ]; then
    echo "FAIL: addon/init.lua is missing!"
    exit 1
fi

# 1. No local OS paths, private IPs, secrets, or proprietary EQ filenames.
PATTERN='([A-Za-z]:\\Users\\|/home/[A-Za-z0-9._-]+|/Users/[A-Za-z0-9._-]+|192\.168\.|10\.[0-9]+\.[0-9]+\.|172\.(1[6-9]|2[0-9]|3[01])\.|BEGIN .*PRIVATE KEY|ghp_[A-Za-z0-9]+|eqgame\.exe|spells_us\.txt|eqclient\.ini)'

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "Checking tracked and untracked (not ignored) files."
    git grep --untracked -nEi "$PATTERN" -- . ':(exclude)tools/privacy_audit.sh'
    status=$?
else
    echo "Not a git work tree: checking every file in $(basename "$PWD")/."
    grep -rnEi --exclude-dir=.git --exclude=privacy_audit.sh "$PATTERN" .
    status=$?
fi
case $status in
    0) echo "FAIL: Sensitive pattern found!"; exit 1 ;;
    1) ;; # no match
    *) echo "FAIL: the search could not run (exit $status), so nothing was checked."; exit 1 ;;
esac

# 2. No forbidden binary, font, texture, audio, or personal config extensions inside addon/.
files=$(find addon -type f) || { echo "FAIL: cannot list addon/."; exit 1; }
if printf '%s\n' "$files" | grep -iE '\.(exe|dll|so|dylib|sh|py|ps1|bat|ttf|otf|dds|png|tga|bmp|wav|mp3|ogg|ini|log|secret|key)$'; then
    echo "FAIL: Forbidden file extension found inside addon/!"
    exit 1
fi

# 3. The add-on calls only what its permissions (read,commands,events,ui,packets,extend) cover. Hailstone
# enforces them for a store install, but a copy put in by hand (a zip, tools/install_dev.py's
# fct-dev) runs with every permission, so the code itself must hold the line: no network, browser,
# game commands, chat sending, clipboard, or files beyond its own settings. This guards against
# mistakes; it is not proof against a call disguised on purpose, so read changes to adapters/ too.
MQ_OK='printf|gettime|bind|unbind|event|unevent|doevents|delay|imgui|pickle|configDir'
HS_OK='player|spawn|spawns|xtarget|server|menu|option|nameplates|on_combat|on_packet|world_to_screen'
FORBID='(^|[^.:_A-Za-z])(io|package|debug)\.|(^|[^.:_A-Za-z])os\.[a-z]+[^a-z]|(^|[^.:_A-Za-z])(loadstring|dofile|setfenv|rawset|_ENV|TLO)([^A-Za-z_]|$)|(^|[^.:_A-Za-z])load[[:space:]]*\(|string\.dump|(^|[^.:_A-Za-z])eq\.|(^|[^.:_A-Za-z])(mq|hs)[[:space:]]*\[|[Cc]lipboard|LogTo|IniSettings|OpenURL|OpenUrl'
api_fail=0
while IFS= read -r f; do
    code=$(sed -E 's/--.*$//' "$f") || { echo "FAIL: cannot read $f."; exit 1; }
    bad=$(printf '%s\n' "$code" | grep -nE "$FORBID" | grep -vE '(^|[^.:_A-Za-z])os\.clock\(')
    bad+=$(printf '%s\n' "$code" | grep -noE '(^|[^.:_A-Za-z])mq\.[A-Za-z_]+' | grep -vE "mq\.($MQ_OK)\$")
    bad+=$(printf '%s\n' "$code" | grep -noE '(^|[^.:_A-Za-z])hs\.[A-Za-z_]+' | grep -vE "hs\.($HS_OK)\$")
    # require: FCT's own modules; mq and hailstone only in adapters/runtime.lua.
    reqs=$(printf '%s\n' "$code" | grep -noE 'require([[:space:]]*[(,]?[[:space:]]*["'"'"'][^"'"'"']*|.)')
    bad+=$(printf '%s\n' "$reqs" | grep -vE "require[[:space:]]*[(,]?[[:space:]]*[\"'](core|adapters|ui)\.[a-z_]+\$" \
        | { if [ "$f" = addon/adapters/runtime.lua ]; then grep -vE "[\"'](mq|hailstone)\$"; else cat; fi; })
    if [ "$f" != addon/adapters/storage.lua ]; then
        bad+=$(printf '%s\n' "$code" | grep -nE '(^|[^A-Za-z_])(loadfile|pickle)([^A-Za-z_]|$)')
    fi
    if [ -n "$bad" ]; then
        echo "FAIL: $f uses something outside FCT's permissions:"
        printf '%s\n' "$bad" | sed 's/^/    /'
        api_fail=1
    fi
done < <(find addon -name '*.lua' | sort)
if [ "$api_fail" -ne 0 ]; then
    echo "FAIL: only what read,commands,events,ui,packets,extend cover is allowed (see section 3 of this script)."
    exit 1
fi

echo "PASS: Privacy & hygiene audit succeeded."
