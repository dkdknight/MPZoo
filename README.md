# MPZoo – Multiplayer for Planet Zoo 2

**Build and run the same zoo with your friends in Planet Zoo 2 (up to 9 players), over the internet or a local network.**

[![Latest release](https://img.shields.io/github/v/release/dkdknight/MPZoo?label=download)](https://github.com/dkdknight/MPZoo/releases/latest)
[![Discord](https://img.shields.io/badge/Discord-join-5865F2?logo=discord&logoColor=white)](https://discord.gg/DfMxFUQZCR)
[![Discussions](https://img.shields.io/badge/feedback-Discussions-8957e5?logo=github)](https://github.com/dkdknight/MPZoo/discussions)
[![Ko-fi](https://img.shields.io/badge/support-Ko--fi-ff5e5b)](https://ko-fi.com/knighthd)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

Each player plays in their own copy of the game. One player hosts: their zoo is sent to the guest, every build action is replayed in the other game, the host's game is the reference for the simulation, and the two zoos are compared every few seconds and repaired by themselves when they differ.

**Join the [Discord](https://discord.gg/DfMxFUQZCR)** to find players, get help and follow the development, and share your feedback and ideas in the [Discussions](https://github.com/dkdknight/MPZoo/discussions). MPZoo is made by the author of [MPFever](https://github.com/dkdknight/MPFever), the multiplayer mod for Transport Fever 3.

> **MPZoo is young and in active development.** It is validated for two players, and up to 9 players (a host and 8 guests) work the same way, in sandbox and challenge modes. **Back up your zoos**, and please [report problems](#reporting-a-problem) with your logs: every report helps.

Not affiliated with or endorsed by Frontier Developments. Planet Zoo is a trademark of Frontier Developments plc.

---

## Contents

- [Before you start](#before-you-start)
- [Install and play](#install-and-play)
- [What is shared](#what-is-shared)
- [Known limitations](#known-limitations)
- [Troubleshooting](#troubleshooting)
- [Reporting a problem](#reporting-a-problem)
- [For developers](#for-developers)
- [Privacy](#privacy)
- [Credits and support](#credits-and-support)

---

## Before you start

| Requirement | Why |
|---|---|
| **Planet Zoo 2 on Steam, Windows, for every player** | Each player needs their own, normally purchased copy. MPZoo does not touch the game's copy protection and never will. |
| **The same game version on every PC** | Two different builds don't hold the same content. Let Steam update the game on both PCs. |
| **The same MPZoo version on every PC** | The host refuses a guest with another version. |
| **A way to reach the host** | Nothing to set up with Steam: the guest joins through Steam's network (invitation, or the host's `steam:` code). Otherwise the same local network, TCP port **47800** forwarded to the host's PC, or a private network for both players (ZeroTier, Tailscale, Radmin VPN, Hamachi...). |

## Install and play

1. Download **`MPZoo-<version>.zip`** from the [releases](https://github.com/dkdknight/MPZoo/releases/latest) and extract the whole folder anywhere (not in the game's folder).
2. Start **`MPZoo.exe`**. It finds the game (or asks for its folder) and installs the mod by itself: `mpzoo.dll`, the `MPZoo` folder and `Win64\ovldata\MPZoo` in the game's folder. **Uninstall** removes the three. No file of the game is modified, your zoos are never touched.
3. Click **Play Planet Zoo 2** (or start the game from Steam).
4. On the main menu, click the new **Multiplayer** card. A window opens with two tabs and your player name (your Steam name by default):
   - **Host a game**: optionally type a password, pick one of your saves and click **Host**. A franchise or career zoo opens as a challenge or as a sandbox, as in the game's own menu. Your **lobby** opens: it shows the address to give to your friend, the players, and a chat. **Invite Steam friends** sends them an invitation; they then join **through Steam's network** (direct when possible, else Steam's relays), with no address and no port to open. The lobby also shows the host's `steam:` code, which a player can type instead of an address.
   - **Join a game**: type the address the host gave you (`192.168.1.20`, or `address:port`), the password if the host set one, and click **Join**. An address copied to the clipboard, or the last one used, is already filled in. Accepting a Steam invitation (or **Join Game** on a friend) does the same without typing.
5. In the lobby, the guest clicks **I am ready**, and the host clicks **Start the game**: the host's zoo loads, is sent to the guest and loads there by itself (20 to 40 seconds). Nobody needs the save beforehand.
6. In the zoo, the **MPZoo** button (top right) opens the session panel: players, connection state, **chat** (new messages also show for a few seconds when the panel is closed), **Resynchronise**, **Invite**, **Leave**.

<p align="center"><img src="docs/menu.jpg" alt="The Multiplayer card on the main menu of Planet Zoo 2" width="420"></p>

A guest can also join while the game is already running: they receive the zoo at once. When the guest leaves, or when the host closes the game (or goes back to the main menu), the guest goes back to the main menu by itself; the window then says why.

If the card does not appear (after a game update, for instance), a simpler dialog opens from the **Sandbox** card instead: host, join the copied address, play alone.

**Updates are automatic**: each time it starts, the launcher asks GitHub for a newer release, installs it (size and SHA-256 checked), restarts and updates the mod in the game. `autoupdate=0` in `%APPDATA%\MPZoo\launcher.ini` turns this off, `autoupdate=ask` asks first.

The port (47800) is set in `MPZoo\config.lua` in the game's folder. The password chosen in **Host a game** is kept there for the next time.

**When a game starts, it waits, paused, until every guest has loaded the zoo**, and goes on at the same speed. **Later, only the player who needs the zoo loads it** (they have just joined, they clicked **Resynchronise**, their zoo is not the host's any more) and everybody else plays on; when a guest's zoo becomes everybody's, the game is paused for that load. The session panel says who is still loading. Nobody holds the others up: a player whose game crashes or loses its connection is no longer waited for, one that takes more than 3 minutes is let go (it comes back by itself), and the host can click **Stop waiting**. A guest that is ready can already build meanwhile.

A lost connection reconnects by itself, and the guest receives the host's zoo again. When the game closes, the launcher shows a short thank-you window with the ways to support the mod.

## What is shared

| | |
|---|---|
| **Building** | Objects, buildings, blueprints, paths (every tool), barriers, terrain brushes, demolition, undo / redo |
| **Objects** | Colours, text of signs, lights, shop fronts, seats, advert targets, memorials |
| **Time** | Pause, speed, date, season, weather |
| **Money** | Cash, conservation credits, loans |
| **Staff** | Hiring, firing, moving, salary, training, research, work zones, uniforms, calls (vet, mechanic) |
| **Visitors' services** | Guided tours, marketing, prices, opening hours, souvenir displays |
| **Settings** | Names, opening / closing, heaters, food, contraception, sandbox options... |
| **Animals** | Positions, names, sale, release, quarantine, boxing. Births, deaths and diseases are decided by the host's game |
| **Zoo** | Rating, reputation, conservation rating, target number of guests |
| **Anything else that is built** | What the mod cannot describe to the other games yet (wild territories for example): the builder's zoo is sent to everybody once they are done (about 25 s) |

## Known limitations

- **Up to 9 players** (a host and 8 guests). Every guest talks to the host, which passes each action on to the others. With more than two players, our tests used two real games and up to seven scripted players: please report what you see with three or more real players. When a player joins during a game, every guest receives the host's zoo again (about 25 s of loading).
- **Game modes.** Sandbox and challenge modes are validated; a franchise or career zoo is played as a challenge or a sandbox (not online, not as a step of the career).
- **Visitors are simulated by each game**: their number is close on both sides, not identical.
- **The hub** (animal market, storage, research): every player can use it. While a player is there the game goes on for the others; back in the zoo, what happened meanwhile is applied, and nobody reloads. Animals brought from the market or the storage are created by the game in the buyer's zoo only: once the buyer has put them in their habitat, the buyer's zoo becomes the shared one and the other players load it once (about 25 s, the game paused for everyone). While a player is bringing animals, the others' stay in the hub: they send them a minute or two later.
- **Own pictures and sounds** on signs and speakers are not sent: the files do not exist on the other PCs. The outfit of one single member of the staff is not sent either (the uniform of a job is).
- **Injuries** of animals are still each game's own. A fence that was already standing alone (around no habitat) in the save is repaired in one game only.
- **The Multiplayer window** (card, menu, lobby, chat) depends on the game's interface page: after a game update it may not appear, and a simpler dialog then opens from the Sandbox card.
- After a game update, the mod may stop working until it is updated too.

What changed: [CHANGELOG](docs/CHANGELOG.md).

## Troubleshooting

| Problem | What to do |
|---|---|
| The Multiplayer window does not open | Check in the launcher that the mod is installed (« Mod installed »), and restart the game. |
| No save in **Host a game** | Save a zoo first (sandbox, challenge, franchise or career), then open the window again. |
| « Could not connect to … » | Join through Steam instead (the host's **Invite Steam friends**, or their `steam:` code). With an address: check it, that the host's lobby is open, and that port 47800 reaches the host (router, Windows firewall). |
| The host refuses the guest | Both players need the same MPZoo version. If the host set a password, type it in **Join a game**. |
| The Steam invitation window does not open | Enable the Steam overlay for the game. |
| The guest's game shows the loading screen during play | The two zoos differed and the guest received the host's zoo again. If it happens often, please report it with the logs. |

## Reporting a problem

A question, or stuck? Ask on the [Discord](https://discord.gg/DfMxFUQZCR) or in the [Discussions](https://github.com/dkdknight/MPZoo/discussions).

Click **Report a problem**, in the MPZoo panel during a game or in the launcher. In a game, the window opens over your zoo: the mod gathers the log of every player of the session while you write what happened, and the launcher sends the report in the background (when it is closed, the report leaves as soon as you open it). A GitHub issue is opened for you, no GitHub account is needed. **Everything sent is anonymised automatically**: IP addresses, Steam IDs, account names, the players' names ("Player 1", "Player 2"...), the zoo's name, the texts of signs and the chat are taken out first. The report is **public**: anyone can read the issue and, for 60 days, download these logs from the link in it, so write nothing personal in your message. Nothing is sent before you agree to it in that window. When the report service cannot be reached, the launcher opens the issue already written in your browser and shows the zip to drop into it (a GitHub account is needed then). Say what you did just before, and what the other players saw. If the game crashed, click the button in the launcher: it holds your log, so ask the other players to add theirs the same way.

By hand: open an [issue](https://github.com/dkdknight/MPZoo/issues) with every player's `<game folder>\MPZoo\out.log` (and `out.old.log`). These files are not cleaned: they can hold IP addresses and Steam IDs.

---

## For developers

### How it works

| Part | Folder | Role |
|---|---|---|
| Launcher | `launcher/` (C#, .NET Framework 4.8) | Updates itself from the GitHub releases, finds the game, installs / updates / uninstalls the mod, starts the game through Steam, shows the session's status from the mod's log. |
| Content pack | `mod/` | `Win64\ovldata\MPZoo`: makes the game's own Lua load the native library and the mod's Lua files. |
| Game mod | `mod_test/dev/` (Lua) | `link.lua`: connection and zoo transfer. `lobby.lua`: host / join / lobby / chat / Steam invitations. `ui.lua`: the window drawn in the game's interface page. `coop.lua`: build replication. `*sync.lua`: simulation state. `driftsync.lua`: comparison and repair. `menu.lua`: the multiplayer dialog. `report.lua`: gathers the logs for a problem report. `partset.lua`: settings of objects. The other files there are test and probe scripts. |
| Native library | `mod_test/src/mpzoo.c` (C) | `mpzoo.dll`, loaded by the game's Lua: log, TCP link, file transfer, the tunnel through Steam's network, and the script that adds the Multiplayer card to the menu page, run through the public API of the JavaScript engine shipped with the game (`v8.dll`). No function of the game is hooked or patched in memory, and its executable is never touched. |
| Tests | `mod_test/*.py` (Python + lupa) | Checks without the game, and two-PC benches driving two real games. |

- **Joining**: the host saves its zoo with the game's own save function, the file is sent to the guest, the guest's game loads it.
- **Playing**: each player's actions are captured where the game's tools commit them and replayed in the other game. The host streams clock, weather, money, rating and animal positions.
- **Staying in sync**: every 10 s both games compare a summary of the zoo (parts, animals, staff, work zones). A lasting difference makes the guest load the host's zoo again.

This repository contains only our own code: no game file, no decompiled game script.

### Building

You need Windows 10/11, Visual Studio with *Desktop development with C++*, the .NET SDK, and Python 3 with lupa (`pip install lupa`). Then run:

```bat
python build_release.py
```

It checks the Lua files, runs the tests that need no game, builds `mpzoo.dll`, the content pack (with [Cobra Tools](https://github.com/OpenNaja/cobra-tools) in `third_party/cobra-tools` when present, else the prebuilt `mod/pack`) and the launcher, and makes `release/MPZoo-<version>.zip`.

### Tests

- `python mod_test/offline_test.py`, `menu_test.py` and `lobby_test.py`: the mod's real Lua files against a mocked game (the lobby test links two simulated players). Run by the build.
- `python mod_test/settings_test.py`, `tours_test.py`, `partset_test.py`, `gamesync_test.py`, `health_test.py`, `ids_test.py`: settings, tours, objects, marketing, diseases and the pairing of parts, between simulated players whose games number things differently.
- `python mod_test/keys_test.py`, `quit_test.py`: how things are named between the games, pinned species and names of the habitats; what is done when the game closes, and how each player is doing.
- `python mod_test/oneload_test.py`: who loads the zoo and when, a host and two guests simulated: joins, requests, refusals, loads that fail, crashes, what is done during the save.
- `python mod_test/report_test.py`: "Report a problem" with the real library and launcher, four simulated players and a local report service: what is gathered, what is taken out, the pace, refusals. `reportservice_test.py`: the launcher and the report service, against a local one. `report2_test.py`: the same in the game, on two PCs.
- `python mod_test/orchestrate.py`: runs all of these from one command (`list`, `run quick`, `plan changed` and `run changed` for the tests of what changed only, `run update` before an update, `run full`, `run release`, `status`, `pause`, `resume`): builds, installs on the two PCs, starts and closes the games, keeps the logs of what failed and writes a report. It refuses to run over somebody's game. `orchestrate_test.py` checks it without the games.
- `mod_test/tours2_test.py`, `parts2_test.py`, `divers_test.py`, `health2_test.py`, `ids2_test.py`, `safety_test.py`, `hubboth_test.py`, `nine_test.py`: the same in the real game on two PCs, the safety net, two players at the hub, nine players.
- `mod_test/unload_test.py`, `placing_test.py`, `arrivals_test.py`, `transport_test.py`: a zoo replaced at the worst moments (during a comparison, while a guest places animals, with a whole market page of animals waiting, during a transport).
- `mod_test/hub2_test.py`: the hub without reloading anybody, and animals bought at the market by the host and by a guest, placed, then found in both zoos.
- `mod_test/hub_test.py`: the hub visited by the host then the guest during a game, and the pause menu's return to the main menu.
- `mod_test/zone_test.py`: staff work zones with three players, each game getting its own ids.
- `mod_test/pause_test.py`: the pause while guests load, with a slow, a crashing and a frozen scripted player.
- `mod_test/multi_test.py`: three players on two PCs (a scripted third player): every action passed on with each game's own ids, chat, players' list, departure, late arrival.
- `mod_test/steam_test.py [--lan]` and `money_test.py`: a whole game on two PCs, through Steam's network or by address, and a limited budget spent on both sides.
- `python mod_test/fake_peer.py guest` / `host <port> [zoo file]`: a scripted second player for the lobby of a real game on the same PC.
- `mod_test/autotest.py`, `autotest2.py`, `autotest3.py`, `night.py`, `release_test.py`: two real games on two PCs (the second one reached by SSH). Copy `mod_test/lan_local.example.json` to `mod_test/lan_local.json` and fill in your two PCs.

---

## Privacy

MPZoo has no account, no advertising and no statistics. In the game, the mod asks Steam (through the game's own Steam library) for your player name, and, when you host, shows your friends a "Join Game" line and sends your invitations: these carry your Steam ID and the addresses of your PC shown in the lobby, to the friends you invite or who can see you in a game. A game joined through Steam goes through Steam's network (Valve's relays when no direct path exists). The two games talk to each other only (TCP port 47800). The launcher contacts GitHub to look for a new release (`autoupdate=0` turns it off); it sends nothing about you or your game. It contacts the report service (`mpfever.knight-hd.fr`, run by the author of MPZoo and shared with MPFever) only when you send a report; it notes the address the report came from, to limit how many are sent. The clipboard is read only when the Multiplayer dialog opens, to look for the host's address in it; nothing else is kept. The logs stay on your PC, with one exception: when a player of your session clicks **Report a problem**, your game sends its mod log to that player (through the host) and tells you in the chat. IP addresses, Steam IDs, the Windows account name in paths, the password and the chat are taken out before it leaves your PC; the players' names stay. The report leaves that player's PC, and becomes public, only when they agree to it and click Send. `reporturl=0` in `launcher.ini` turns the report service off: the report is then posted by hand on GitHub. To keep your log out of the others' reports, add `reportshare = false` in `MPZoo\config.lua`.

## Credits and support

MPZoo is free and open source ([GPL-3.0](LICENSE)), made by [dkdknight](https://github.com/dkdknight). The content pack is built with [Cobra Tools](https://github.com/OpenNaja/cobra-tools).

**Contributors**

- [GMoon777](https://github.com/GMoon777): sessions of three players tried at length, and the fixes that came out of them ([pull request 6](https://github.com/dkdknight/MPZoo/pull/6)): the staff put right without loading the zoo again, pinned species, how each player is doing and why somebody left, a clean exit of the game, and more. Then most of version 0.5.15 ([pull requests 10 to 19](https://github.com/dkdknight/MPZoo/pulls?q=is%3Apr+author%3AGMoon777)): only the player who needs the zoo loads it, and fences, paths, ground, lakes, objects and stored animals that differ are put right without a load.

If you enjoy it, you can support the development on **[Ko-fi](https://ko-fi.com/knighthd)**, and come and say hello on the **[Discord](https://discord.gg/DfMxFUQZCR)**.
