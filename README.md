# AeroPanel

A slide-in panel for the [AeroSpace](https://github.com/nikitabobko/AeroSpace) tiling window manager on macOS.
It docks to a screen edge as a thin strip and slides open when the pointer rests on it. It shows your workspaces
with the apps on them, your key bindings and binding modes, and runs any of them with a click.

<img src="docs/panel.png" width="320" alt="AeroPanel docked to the right screen edge"> <img src="docs/settings.png" width="320" alt="AeroPanel with its settings open">

AeroPanel is an independent project and not affiliated with AeroSpace.

## Features

- **Workspaces at a glance:** every workspace with the icons of its apps; the focused and visible ones are highlighted.
  Click to switch, ⇧-click to move the focused window there.
- **Your bindings, read from AeroSpace:** focus and move pads, all other actions and every binding mode,
  each with its key. Clicking runs the binding exactly as if you pressed the key.
- **Workspace editor:** draw a workspace in columns, tiled or stacked, and drag open windows into it.
  Kept workspaces come back after a restart, with placeholders for apps that are not open.
- **Docks to any screen edge:** left, right, top or bottom, on the screen you choose, as long or short as you like.
  Collapses when the pointer leaves, when you click into another app or when AeroSpace moves the focus. Pin it to keep it open.
- **Live:** follows AeroSpace events (`aerospace subscribe`) instead of polling, and reconnects when AeroSpace restarts.
- **Keyboard:** toggle it with `open -g aeropanel://toggle` from an AeroSpace binding.
- **Tells you what is wrong:** AeroSpace not installed, not running, disabled or too old.
- **Update notice:** tells you when a newer AeroPanel is out, and whether it needs a newer AeroSpace.
- No Accessibility permission and no dependencies besides AeroSpace. The only network access is the daily update check,
  which you can turn off.

## Requirements

| | |
|---|---|
| macOS | 14 Sonoma or newer, Apple Silicon or Intel |
| AeroSpace | 0.21.0 or newer; [compat.json](compat.json) names the newest version checked |
| To build | Xcode or the Command Line Tools (`xcode-select --install`) |

## Install

### Homebrew

```sh
brew tap slowtroph/tap
brew trust slowtroph/tap      # Homebrew 7 and newer only load formulae from taps you trust
brew install aeropanel
```

Homebrew builds AeroPanel from source on your Mac (about a minute), so macOS does not block it as an app
from an unidentified developer.

Homebrew puts the app into its own folder. Link it into Applications and start it:

```sh
ln -sfn "$(brew --prefix)/opt/aeropanel/AeroPanel.app" ~/Applications/AeroPanel.app
open ~/Applications/AeroPanel.app
```

If `~/Applications/AeroPanel.app` already exists as a copy built from source, delete that copy first;
otherwise `ln` puts the link inside it. The link keeps working across upgrades.

To update:

```sh
brew update && brew upgrade aeropanel
```

On its own, Homebrew refreshes third-party taps only once a day, so a plain `brew upgrade` can report the
old version as current for a few hours after a release.

### From source

```sh
git clone https://github.com/slowtroph/aeropanel.git
cd aeropanel
./build.sh --install          # builds and copies AeroPanel.app to ~/Applications
open ~/Applications/AeroPanel.app
```

`./build.sh --universal` builds for Apple Silicon and Intel; `./build.sh --help` lists all options.

## Use

AeroPanel sits as a thin strip at the right screen edge (by default) and has an icon in the menu bar.

- **Open:** rest the pointer on the strip, choose *Show / Hide Panel* in the menu bar, or use a key (below).
- **Close:** move the pointer away, click into another app, or switch focus with AeroSpace.
- **Pin:** the pin button at the top keeps the panel open.
- **Settings:** the gear button opens the settings inside the panel.

### Open it from the keyboard

Add a binding to your AeroSpace config (`~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml`) and pick a free key:

```toml
[mode.main.binding]
    ctrl-alt-backslash = 'exec-and-forget open -g aeropanel://toggle'
```

AeroPanel understands these URLs: `aeropanel://toggle`, `show`, `hide`, `pin`, `unpin`, `settings`,
`new` (new workspace) and `edit` (edit the current workspace).
`open -g` keeps the app you are working in in front.

### Lay out a workspace

Click **+** below *Workspaces* for a new workspace, or right-click a workspace and choose *Edit layout…*.
The editor opens in its own window:

- Add columns and places, and set each column to *Tiled* (windows below each other) or *Stacked* (an accordion).
- Drag windows from the list to a place, or from place to place. Drag a window back to the list to empty its place.
- **Apply** moves the windows and arranges the workspace. Nothing changes before that.

Turn on **Keep this workspace** and AeroPanel remembers the layout in `~/.config/aeropanel/layouts.json`:

- A place remembers the app, not the single window. A stack takes in all windows of its apps.
- When an app is not open, a placeholder window fills its place. It opens the app, takes in another window or opens
  the editor. Close it to leave the place out until you apply the layout again. An empty place takes the next window that opens there.
- Newly opened windows of these apps move to their place. A window you move elsewhere by hand stays there.
- When windows of the workspace open or close, AeroPanel arranges it again and evens out the sizes.
- To stop, right-click the workspace and choose *Stop keeping this workspace*.

Without *Keep*, the workspace is arranged once and empty places close up. To edit a workspace it does not keep,
AeroPanel shows it for a moment, because AeroSpace does not tell the order of windows. Nested layouts become plain columns.

If your AeroSpace config or a script arranges the same workspace or sends its apps elsewhere, remove that part;
otherwise the two work against each other.

### Start it at login

Turn on *Open at login* in the settings or in the menu bar. macOS may ask you to allow it in
System Settings → General → Login Items.

## Configuration

The settings in the panel cover the edge, the length along the edge, the position, the width and the screen.
Everything is stored in `~/.config/aeropanel/config.json` (or `$XDG_CONFIG_HOME/aeropanel/config.json`).
After editing the file by hand, choose *Reload Panel Config File* in the menu bar. Missing keys use the defaults;
a file that is not valid JSON is left alone and the defaults are used.

| Key | Default | Meaning |
|---|---|---|
| `edge` | `"right"` | `left`, `right`, `top` or `bottom` |
| `length` | `1` | share of the edge the panel covers, 0.1 to 1 |
| `alignment` | `"center"` | `start`, `center` or `end` along the edge (top/left is the start) |
| `width` | `470` | panel width at the left or right edge, in points |
| `height` | `420` | panel height at the top or bottom edge, in points |
| `screen` | `"main"` | `main` (the screen with the menu bar), `mouse` (the screen with the pointer when the panel opens) or a screen name as shown in the settings |
| `collapsedSize` | `6` | width of the strip while collapsed, in points |
| `expandDelay` | `0.15` | seconds the pointer must rest on the strip |
| `collapseDelay` | `0.4` | seconds before the panel closes after the pointer left |
| `animationDuration` | `0.18` | slide animation in seconds; `0` turns it off |
| `pinned` | `false` | stay open |
| `aerospacePath` | `""` | path to the `aerospace` command; empty searches Homebrew and Nix locations |
| `checkForUpdates` | `true` | look for a newer AeroPanel release on GitHub once a day |

See [examples/config.json](examples/config.json).

AeroPanel reads your key bindings from AeroSpace itself, wherever your AeroSpace config lives.

## Keyboard layouts with characters on ⌥

On many layouts (German, French, Nordic, …) ⌥ + key types characters such as `@`, `€`, `[`, `]`, `{`, `}`, `|` or `~`.
AeroSpace catches its key bindings before any app sees them, so `alt-…` bindings can make those characters
impossible to type. If that happens, move your AeroSpace bindings to `ctrl-alt-…` (or `cmd-alt-…`).
AeroPanel shows whatever modifiers you use.

## How it works

AeroPanel only talks to the `aerospace` command line tool:

- `aerospace subscribe --all` for focus, workspace and mode changes
- `aerospace list-workspaces`, `list-windows` and `list-modes` for the current state
- `aerospace config --get mode.<mode>.binding --json` for your bindings
- `aerospace trigger-binding` to run a binding
- `aerospace move-node-to-workspace`, `flatten-workspace-tree`, `move`, `join-with`, `layout` and `balance-sizes`
  to arrange a workspace from the editor

Placeholders are ordinary AeroPanel windows that AeroSpace tiles. While they open, AeroPanel shows a Dock icon for a moment,
because AeroSpace only picks up new windows of apps that have one.

It reads your AeroSpace config file only to show the bindings in the order you wrote them.

## AeroSpace versions and updates

AeroPanel is not built against AeroSpace: it uses AeroSpace's command line at runtime. One AeroPanel therefore works
with every AeroSpace from the minimum version on, and the newest AeroPanel is always the right one to install,
whichever AeroSpace you have. [compat.json](compat.json) records, for each release, the oldest AeroSpace it supports
and the newest one it was checked with; the panel's title row shows the latter.

**New AeroSpace releases are followed automatically.** Once a day a workflow looks for a new AeroSpace release
and checks its command line for every command and flag AeroPanel uses (`scripts/check-cli.sh`). If the check passes,
it publishes an AeroPanel patch release marked as checked with that AeroSpace, and the Homebrew tap picks it up within
a few hours. If the check fails, it opens an issue instead. The check reads the commands' help; it cannot run AeroSpace
itself, so AeroPanel also watches AeroSpace's answers at runtime and says so when it does not understand them.

**In the panel:**

- When a newer AeroPanel is out, a notice shows the command to update (`brew update && brew upgrade aeropanel`, or
  `git pull && ./build.sh --install` for a copy built from source) and a link to the release notes.
  If that release needs a newer AeroSpace than yours, the notice says so instead.
- When your AeroSpace is newer than the version AeroPanel was checked with, an orange mark appears in the title row.
  It usually still works.
- When AeroSpace answers in a form AeroPanel does not understand, a notice suggests looking for an update.

Homebrew cannot pick a formula version by the AeroSpace version you have installed, and does not need to: install
or upgrade to the latest AeroPanel. Should a future AeroPanel require a newer AeroSpace than you want to run,
keep the current one with `brew pin aeropanel`.

The update check asks GitHub for the latest release and its `compat.json`, once shortly after start and then daily.
It sends nothing else. Turn it off in the settings or with `"checkForUpdates": false`.

## Troubleshooting

- **"AeroSpace not found":** set `aerospacePath` in the config file to the output of `which aerospace`.
- **"AeroSpace is not running":** start it with the button in the panel. Set `start-at-login = true` in your AeroSpace
  config to start it with macOS. The panel reconnects on its own.
- **The strip is hard to hit:** raise `collapsedSize`. With AeroSpace's outer gaps at least as wide as the strip,
  the strip never covers a window.
- **Nothing happens on `open aeropanel://…`:** start AeroPanel once from Finder or with `open`, so that macOS learns
  the URL scheme.

## Uninstall

```sh
brew uninstall aeropanel          # or: rm -rf ~/Applications/AeroPanel.app
rm -f ~/Applications/AeroPanel.app
rm -rf ~/.config/aeropanel
```

Turn off *Open at login* before uninstalling, or remove AeroPanel in System Settings → General → Login Items.

## Development

```sh
./build.sh && open build/AeroPanel.app
```

The sources are in `Sources/AeroPanel`. `Package.swift` lets editors and `swift build` work with them;
the app bundle itself is made by `build.sh`. The code is plain Swift with SwiftUI and AppKit, without dependencies.

`swift test` runs the tests of the layout logic (needs Xcode).

`scripts/check-cli.sh [path/to/aerospace]` checks an AeroSpace command line for everything AeroPanel uses;
it does not need AeroSpace to run.

To release by hand: `scripts/release.sh --note "What changed"` (add `--version X.Y.Z` for more than a patch release,
`--dry-run` to try it). It updates `compat.json` and `CHANGELOG.md`, builds, tags, pushes and creates the GitHub release.

## License

[MIT](LICENSE)
