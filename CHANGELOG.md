# Changelog

## 0.3.0 – 2026-12-29

- Workspace editor: draw a workspace in columns, tiled or stacked, drag open windows into it and apply it. Open it with + or by right-clicking a workspace.
- Keep a workspace: AeroPanel remembers its layout in `layouts.json`, restores it after a restart and moves newly opened apps to their place.
- Placeholder windows fill the places of apps that are not open; they open the app or take in another window.
- New URLs `aeropanel://new` and `aeropanel://edit`.

## 0.2.3 – 2026-12-25

- Checked with AeroSpace 0.23.0-Beta.

## 0.2.2 – 2026-12-16

- Checked with AeroSpace 0.22.2-Beta.

## 0.2.1 – 2026-12-11

- The update notice for Homebrew installs now says `brew update && brew upgrade aeropanel`: on its own, Homebrew refreshes third-party taps only once a day.

## 0.2.0 – 2026-12-11

- Update notice: AeroPanel looks for a newer release on GitHub once a day and shows the command to update (setting `checkForUpdates`).
- compat.json records the oldest supported and the newest checked AeroSpace; the title row shows the checked version and marks a newer running one.
- Notice when AeroSpace answers in a form AeroPanel does not understand.
- New AeroSpace releases are checked automatically every day and lead to an AeroPanel patch release.
- Fix: a stopped AeroSpace no longer shows up as version "Unknown.".

## 0.1.0 – 2026-12-11

First public release.

- Panel docked to a screen edge (left, right, top or bottom) that slides open on hover and collapses
  when the pointer leaves, another app is clicked or AeroSpace moves the focus; can be pinned open.
- Settings inside the panel: edge, length and position along the edge, width, screen, open at login.
- Workspaces with their apps, focus and move pads, all other bindings and binding modes, read from AeroSpace
  (`aerospace config --get`) and run with `aerospace trigger-binding`.
- Live updates through `aerospace subscribe`, with automatic reconnect.
- `aeropanel://toggle`, `show`, `hide`, `pin`, `unpin` and `settings` URLs for keyboard bindings.
- Messages when AeroSpace is not installed, not running, disabled or older than 0.21.0.
- Shows the AeroSpace version it was built against and warns when another version runs.
- Settings in `~/.config/aeropanel/config.json`, honouring `$XDG_CONFIG_HOME`.
