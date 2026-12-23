#!/bin/bash

# Run: bash tests/save-test.sh
# Saves to a throwaway configuration, with stand-ins for Hyprland and hyprctl.

set -euo pipefail

script=$(realpath "$(dirname "$0")/../window-rules.sh")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export XDG_CONFIG_HOME=$work/config PATH=$work/bin:$PATH ERRORS_IF=$work/config/hypr/windows.lua
mkdir -p "$work/bin" "$work/config/hypr" "$work/dotfiles"
cat >"$work/bin/hyprctl" <<'H'
#!/bin/bash
case $1 in
clients | monitors) echo '[]' ;;
esac
H
cat >"$work/bin/Hyprland" <<'H'
#!/bin/bash
printf 'ERR some log line\n======== Config parsing result:\n\n'
if grep -q BROKEN "$ERRORS_IF"; then echo "windows.lua:1: broken"; exit 1; fi
echo "config ok"
H
chmod +x "$work/bin/"*

fail() { echo "FAIL: $1" >&2; exit 1; }
status() { local code=0; "$@" 2>/dev/null || code=$?; echo "$code"; }

hypr=$work/config/hypr
printf 'require("hypr.windows")\n-- require("hypr.off")\nrequire("local")\nrequire("hypr.missing")\n' >"$hypr/hyprland.lua"
printf 'one\n\n' >"$work/dotfiles/windows.lua"
ln -s "$work/dotfiles/windows.lua" "$hypr/windows.lua"
touch "$hypr/off.lua" "$hypr/local.lua"
chmod 600 "$work/dotfiles/windows.lua"

[[ $("$script" list | jq -c '[.files[].name]') == '["hyprland.lua","windows.lua","local.lua"]' ]] || fail "lists the loaded files in order"
[[ $("$script" list | jq -r '.files[1].text | @json') == '"one\n\n"' ]] || fail "keeps trailing newlines"

[[ $(status "$script" save "$hypr/windows.lua" $'one\n\n' $'two "x" \\\n') == 0 ]] || fail "saves"
[[ -L $hypr/windows.lua && $(stat -c %a "$work/dotfiles/windows.lua") == 600 ]] || fail "keeps links and permissions"
printf 'two "x" \\\n' | cmp -s - "$hypr/windows.lua" || fail "writes the text as given"

[[ $(status "$script" save "$hypr/windows.lua" $'one\n\n' three) == 3 ]] || fail "refuses a file that changed"
[[ $(status "$script" save "$hypr/windows.lua" $'two "x" \\\n' BROKEN) == 4 ]] || fail "reports a rejected edit"
printf 'two "x" \\\n' | cmp -s - "$hypr/windows.lua" || fail "puts the old text back"
[[ $(status "$script" save "$hypr/off.lua" "" x) == 1 ]] || fail "only writes loaded files"
[[ -z $(find "$work" -name '.window-rules.*') ]] || fail "leaves no temporary files"
echo "save tests passed"
