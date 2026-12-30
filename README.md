# Operator

An Omarchy shell plugin that adds a small 3D console of white glass to the [Construct](https://github.com/joseruimemory/omarchy-construct-theme) theme. It sits between the background and your windows and shows only while one of the theme's two backgrounds is on.

![Operator](preview.png)

*Sample project and network names.*

When the background intro ends, the eight panels light up one by one.

## What it shows

- **Clock:** the time and the date.
- **System:** power, network, the AI agent at work and for how long, pending updates, disk and uptime.
- **Dial:** three arcs for CPU (outer), memory (middle) and temperature (inner, from 20 to 100 °C).
- **Projects:** the git repositories in `~/Projects`, with the time since the last commit. `uncommitted changes` appears in amber, and `<agent> at work` when an agent is running in that folder. The panel holds six lines, so it reads at most the 40 most recently touched repositories.
- **Workspaces 1 to 5:** click to switch.
- **Player, in three panels:** previous, play and next; the track, with a bar you can click to seek; and the volume, by click, drag or scroll.

The player controls work through MPRIS. With no player open, play starts cliamp on `~/Music` in a hidden workspace. Clicks outside the workspace and player panels pass through to the desktop, apart from the small gaps between those panels.

## What it reads

`/proc`, `/sys`, `git`, `nmcli`, `checkupdates` and `owe status`. It writes no files and sends no data of yours anywhere; `checkupdates` contacts the Arch mirrors to look for updates.

Dependencies: Python 3, plus `git`, `nmcli` and `checkupdates` for their lines. cliamp is optional.

## Install

Install the theme first, then:

```
omarchy plugin add https://github.com/joseruimemory/omarchy-construct-operator --enable
```

## Remove

```
omarchy plugin remove construct.operator
```

## License

MIT (see `LICENSE`).
