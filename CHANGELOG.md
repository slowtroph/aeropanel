# Changelog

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
