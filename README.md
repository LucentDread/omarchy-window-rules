# Omarchy Window Rules

Put a window where you want it, click it, and make that permanent. Window Rules reads a window's workspace, floating state, size and position, lets you choose which to keep, and writes the rule to your Hyprland configuration. It also lists the window rules you already have, so you can edit or delete them.

![Window Rules: existing rules and open windows on the left, a new rule being made for the calculator on the right](preview.png)

## Compatibility

Built for and tested on Omarchy 4.6.2 with Hyprland 0.57, whose configuration is written in Lua. Older `hyprland.conf` configurations are not supported.

## Install

```bash
omarchy plugin add https://github.com/LucentDread/omarchy-window-rules.git --enable
```

To place it precisely: `omarchy bar move lucentdread.window-rules --section right --index 0`.

## Making a window's placement permanent

1. **Left click** the icon in the bar, then click a window. **Esc** cancels.
2. Turn on what should be permanent: workspace, layout (floating or tiled), size, position. The values are the window's current ones, and you can change them.
3. **Add to config** writes the rule. **Copy** puts it on the clipboard instead.

The rule applies the next time the window opens. If the application already has a rule of its own, that rule is updated; choose **Add a separate rule** to keep both.

Rules match the application's class. Turn on **Title is** as well to match only some of its windows. Both are regular expressions.

- To open on a workspace without switching to it, write `4 silent`.
- Size and position accept Hyprland's expressions, such as `monitor_w-20`.
- The small screen next to the position puts the window in a corner, against a side or in the center, whatever its size. The middle of a side changes only one coordinate: top and bottom keep the horizontal position, left and right the vertical one. **Center** under a coordinate centers the window that way only. Edges keep clear of the bar and gaps.
- Position is relative to the corner of the monitor the window opens on.

## Seeing and editing your rules

**Right click** the icon for the list of rules, and of open windows, including those on other workspaces. Click a rule to edit it, delete it, or open its file.

An open window marked **has a rule** is already covered by one of the rules above; clicking it opens that rule. General rules, such as one for every window, don't count.

Both can also be opened from a terminal or a keybinding, and `active` starts from the focused window:

```bash
omarchy-shell shell toggle lucentdread.window-rules '{"pick":true}'
omarchy-shell shell toggle lucentdread.window-rules '{"active":true}'
omarchy-shell shell toggle lucentdread.window-rules '{}'
```

## What it does to your configuration

- It reads `~/.config/hypr/hyprland.lua` and the files under `~/.config/hypr` that it requires. Omarchy's own rules are not listed.
- New rules go at the end of `windows.lua`, or of `hyprland.lua` if `windows.lua` isn't loaded.
- An edit replaces only the value that changed. Comments, layout and other settings of the rule stay as they are.
- Values set by code, such as a variable, show a lock and are left alone. A variable that simply holds a text or a number (`local WS = "10"`) is followed, to show its value and to tell which windows the rule is for. Use **Open file** for those.
- After writing, it has Hyprland check the configuration. If there is a new error, the file is put back as it was and the error is shown.
- If the file changed since it was read, nothing is written.

It finds rules written as `o.window(...)` or `hl.window_rule(...)`. Rules made through other helpers, such as `o.transparent_window(...)`, are not listed.

The interface is in English and French, following Omarchy's language.

## Update

```bash
omarchy plugin update lucentdread.window-rules
```

Then restart the shell so the new version takes over: `omarchy-restart-shell`.

## Remove

```bash
omarchy plugin remove lucentdread.window-rules
```

The rules you made are part of your configuration and stay there.

## Development

```bash
node tests/rule-store-test.js
bash tests/save-test.sh
```

- `BarWidget.qml` is the bar icon
- `Editor.qml` is the editor panel
- `RuleStore.js` finds and edits rules in Lua text
- `window-rules.sh` picks windows, and reads and saves the configuration

## License

MIT. See [LICENSE](LICENSE).
