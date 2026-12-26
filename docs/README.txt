MPZoo - several players in the same Planet Zoo 2 zoo
================================================

MPZoo is a free and open mod (GPL-3.0). It is neither made nor endorsed by Frontier Developments.
Each player must own Planet Zoo 2 on Steam: the mod bypasses no protection and changes no file of
the game. PC (Windows) only.

INSTALL
-------
1. Extract the whole archive wherever you like (not into the game folder).
2. Start MPZoo.exe. The launcher finds Planet Zoo 2 by itself (otherwise: "Browse...") and installs
   the mod on its own. Three items are copied into the game folder:
     mpzoo.dll, the MPZoo folder, and the Win64\ovldata\MPZoo folder.
   "Uninstall" removes them all. Your saves are never touched.
3. At each start, the launcher looks for a new MPZoo version on GitHub, installs it and updates the
   mod in the game. To prevent it: autoupdate=0 in %APPDATA%\MPZoo\launcher.ini
   (autoupdate=ask: ask first).
Both players need the same version of MPZoo and the same version of the game.

PLAY
----
1. Click "Play Planet Zoo 2" in the launcher (or start the game from Steam).
2. On the game's main menu, click the "Multiplayer" card. A window opens, with two tabs and your
   player name (your Steam name by default).
  - "Host a game": optionally type a password, pick one of your saves and click "Host". A franchise
    or career zoo opens as a challenge or a sandbox, as in the game's menu.
    Your LOBBY opens: it shows the address to give to the other player, the players and a chat.
    "Invite Steam friends" sends an invitation: the friend then joins THROUGH STEAM'S NETWORK, with
    no address and no port to open. The lobby also shows the host's "steam:..." code, which can be
    typed instead of an address.
  - "Join a game": type the address the host gave you (192.168.1.20, or address:port), the password
    if they set one, then "Join". An address copied to the clipboard (Ctrl+C) or the last one used
    is already filled in. Accepting a Steam invitation does the same without typing.
3. In the lobby, the guest clicks "I am ready", then the host clicks "Start the game": the host's
   zoo loads, is sent to the guest and loads there by itself (20 to 40 seconds). Nobody needs the
   save beforehand.
4. In the zoo, the "MPZoo" button (top right) opens the session panel: players, connection state,
   chat (new messages also show for a few seconds when the panel is closed), "Resynchronise",
   "Invite", "Leave".
While guests load the zoo, the game is paused for everyone; it goes on, at the same speed, once the
last one is ready (the panel says who is still loading). Nobody holds the others up: a player whose
game crashes or loses its connection is no longer waited for, one that takes more than 3 minutes is
let go (it comes back by itself), and the host can click "Stop waiting".
A guest can also join a game that is already running: they receive the zoo at once. Going back to
the main menu ends the multiplayer game for that player. When the guest leaves, or when the host
closes the game, the guest goes back to the main menu by itself, and the window says why.
If the "Multiplayer" card is missing (after a game update), a simpler dialog opens from the
"Sandbox" card. The clipboard is only read when the window opens, and only to look for an address.
Port: file MPZoo\config.lua in the game folder (47800 by default). The password chosen in
"Host a game" is kept there for the next time.

Over the Internet: the host forwards TCP port 47800 on their router to their PC, or both players
use a private network (ZeroTier, Tailscale, Radmin VPN, Hamachi...) and the guest types the host's
address on that network. Windows may ask to allow the game through the firewall.

WHAT IS SHARED
--------------
  - Building: objects, buildings, blueprints, paths, barriers, terrain, deletion, undo/redo.
  - Time: pause, speed, date, season, weather.
  - Gates, windows, pillars and nets of the barriers. Rides: opening, test, price, trains,
    speed, colours.
  - Money, conservation credits, loans.
  - Objects: colours, text of signs, lights, shop fronts.
  - Guided tours, marketing, opening hours, names, sandbox options.
  - Staff: hiring, firing, moving, salary, training, research, work zones, uniforms,
    calls (vet, mechanic).
  - Settings: prices, open/closed, heaters, food, contraception, and so on.
  - Animals: positions, names, selling, release, quarantine. Births, deaths and diseases are
    decided by the host's game.
  - Anything else that is built (rails, park zones, wild territories...): the builder's zoo is sent to
    everybody once they are done (about 25 s).
  - Zoo rating and reputation, target number of guests.
The mod keeps checking that both zoos are identical. When it sees a difference (a birth on the host,
for example), the host's zoo is sent to the guest again, whose game then shows the loading screen for
a few seconds: this is normal.

KNOWN LIMITS
------------
  - Up to 9 players: one host and 8 guests. Every guest talks to the host, which passes the
    actions on. When a player joins during a game, that player alone loads the
    host's zoo; the others wait paused and keep theirs.
  - Guests (visitors) are simulated by each game: their number follows the same target, but they are
    not the same people at the same place.
  - The hub (animal market, storage, research) is open to every player. While a player is there the
    game goes on for the others; back in the zoo, what happened meanwhile is applied without
    reloading. Animals bought at the market (or taken from the storage) first exist in the buyer's
    zoo only: once the buyer has put them in their habitat, the buyer's zoo becomes the shared one and
    the others load it once (about 25 s, the game paused for everyone). While a player is
    bringing animals, the others' stay in the hub and can be sent a minute later.
  - Only the host saves the shared zoo.
  - Tested in sandbox and challenge modes. A franchise or career zoo is played as a challenge or a
    sandbox (not online, not as a step of the career).
  - When the connection drops, the guest reconnects by itself and receives the host's zoo again.
    A guest who went back to the main menu joins again with "Join a game".
  - After a game update the mod may stop working until it is updated too.

IF SOMETHING GOES WRONG
-----------------------
The launcher shows the session's status. The full log is the file MPZoo\out.log in the game folder
("Open the mod folder").
A problem? Click "Report a problem", in the game's MPZoo panel or in the launcher: every
player's log is gathered (without addresses, Steam IDs or chat) and the message for
https://github.com/dkdknight/MPZoo/issues is prepared for you.
To play without the mod: simply do not open the "Multiplayer" card, or "Uninstall".
When the game closes, the launcher shows a thank-you window with the ways to support the mod
(Ko-fi, Discord, GitHub).
