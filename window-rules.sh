#!/bin/bash

# Everything the window rules editor does outside QML.
#
#   window-rules.sh list                     the loaded config files, windows and monitors, as JSON
#   window-rules.sh pick [accent]            let the user click a window, print its address
#   window-rules.sh save FILE BEFORE AFTER   replace FILE's text, if it still is BEFORE
#
# save exits 3 when the file changed meanwhile, and 4 when Hyprland reports a
# new error with it, after putting the old text back.

set -uo pipefail

config_home=${XDG_CONFIG_HOME:-$HOME/.config}
hypr=$config_home/hypr

declare -A seen=()
files=()

# hyprland.lua and the files under ~/.config/hypr it requires, in load order.
collect() {
  local file=$1 module candidate
  [[ -f $file && -z ${seen[$file]:-} ]] || return 0
  seen[$file]=1
  files+=("$file")
  while IFS= read -r module; do
    module=${module//.//}
    for candidate in "$config_home/$module.lua" "$hypr/$module.lua"; do
      [[ $candidate == "$hypr"/* && $candidate != *..* && -f $candidate ]] || continue
      collect "$candidate"
      break
    done
  done < <(sed 's/--.*$//' "$file" | grep -oP "\brequire\s*\(?\s*[\"']\K[\w./-]+(?=[\"'])")
}

# A general: option as JSON, null when Hyprland doesn't say.
option() {
  local value
  value=$(hyprctl getoption "general:$1" -j 2>/dev/null | jq -c --arg key "$2" '.[$key]' 2>/dev/null)
  echo "${value:-null}"
}

list() {
  local file
  collect "$hypr/hyprland.lua"
  {
    for file in "${files[@]}"; do
      # Past this a save would not fit on a command line.
      (($(stat -Lc %s "$file") < 100000)) || continue
      jq -n --arg path "$file" --arg name "${file#"$hypr"/}" --rawfile text "$file" '{path: $path, name: $name, text: $text}'
    done
  } | jq -s --argjson clients "$(hyprctl clients -j)" --argjson monitors "$(hyprctl monitors -j)" \
    --argjson gaps "$(option gaps_out css)" --argjson border "$(option border_size int)" '{
    files: .,
    clients: [$clients[] | select(.mapped != false) | {address, class, title, initialClass, initialTitle, at, size, floating, monitor, workspace, focusHistoryID}],
    monitors: [$monitors[] | {id, name, x, y, reserved}],
    gaps: $gaps,
    border: $border
  }'
}

pick() {
  local accent=${1:-}
  [[ $accent =~ ^#[0-9a-fA-F]{6}$ ]] || accent="#ffffff"
  # A monitor showing a special workspace has its windows on top.
  hyprctl clients -j | jq -r --argjson monitors "$(hyprctl monitors -j)" '
    ($monitors | map(if (.specialWorkspace.name // "") != "" then .specialWorkspace.id else .activeWorkspace.id end)) as $shown
    | sort_by(.focusHistoryID)[]
    | select(.hidden != true and .mapped != false and (.workspace.id as $id | $shown | index($id)) != null)
    | "\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1]) \(.address)"' |
    slurp -r -b 00000066 -c "${accent}ff" -B 00000066 -s "${accent}33" -w 3 -f '%l'
}

# Loads the configuration in a separate, headless check. hyprctl configerrors
# can't be relied on: in 0.57 it stays empty after a Lua error.
config_errors() {
  Hyprland --verify-config -c "$hypr/hyprland.lua" 2>&1 |
    sed '1,/Config parsing result/d' | grep '[^[:space:]]' | grep -vx 'config ok'
}

# Through a temporary file, so the config is never half written. Written to
# where a link points, so dotfile links survive.
write() {
  local target=$1 text=$2 tmp
  tmp=$(mktemp "$(dirname "$target")/.window-rules.XXXXXX") || return 1
  if chmod --reference="$target" "$tmp" && printf '%s' "$text" >"$tmp" && mv "$tmp" "$target"; then return 0; fi
  rm -f "$tmp"
  return 1
}

reload() { hyprctl reload config-only >/dev/null 2>&1; }

save() {
  local file=$1 before=$2 after=$3 target errors_before errors_after
  collect "$hypr/hyprland.lua"
  [[ -n ${seen[$file]:-} ]] || { echo "Not a loaded Hyprland file: $file" >&2; exit 1; }
  target=$(realpath "$file") || exit 1
  printf '%s' "$before" | cmp -s - "$target" || exit 3

  errors_before=$(config_errors)
  write "$target" "$after" || exit 1
  errors_after=$(config_errors)
  if (($(grep -c . <<<"$errors_after") > $(grep -c . <<<"$errors_before"))); then
    write "$target" "$before"
    reload
    head -c 600 <<<"$errors_after" >&2
    exit 4
  fi
  reload
}

case ${1:-} in
list) list ;;
pick) pick "${2:-}" ;;
save) (($# == 4)) || exit 2; save "$2" "$3" "$4" ;;
*) sed -n '3,11s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
esac
