"""Runs the project's checks from one command: builds, installs on the two PCs, starts the games, chains the tests, closes the
games and writes a report. It can be paused at any time (the games are closed at once) and resumed where it stopped.

  python orchestrate.py run [suite or test ...]   default suite: quick
  python orchestrate.py run changed               the tests without a game, then only the two-PC tests of what changed since the last release
  python orchestrate.py run update                before an update: the same, the short regression if a shared part changed, then the release
  python orchestrate.py plan changed|update       says what they would run, why, and for how long; runs nothing  (--since <commit>)
  python orchestrate.py pause                     from another terminal: stops now, closes the games, keeps the progress
  python orchestrate.py resume                    goes on: what already passed is not run again
  python orchestrate.py status                    where it is, what passed, what failed
  python orchestrate.py list                      the suites and the tests
  options of run / resume:
    --idle N       a test that needs the games only starts once nobody has used this PC for N minutes
    --apart        starts the games again before every test (by default the shared zoo is kept for the next tests, see SHARE)
    --keep-going   (default) goes on after a failure;  --stop-on-fail  stops at the first one

It never publishes, pushes or commits anything. It only closes the games it started itself: when a game it did not start is
running on one of the PCs (somebody plays), it refuses to go on. Crash reports are closed without being sent.
Everything is kept in logs/orchestrator/<date>/ (one log per test, both games' logs when a test fails, report.md)."""
import concurrent.futures, ctypes, json, os, re, subprocess, sys, time
import impact
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(HERE)
LOGS = os.path.join(HERE, 'logs', 'orchestrator')
STATE, PAUSE = os.path.join(LOGS, 'state.json'), os.path.join(LOGS, 'pause')
STEAM, APPID = r'E:\Steam\steam.exe', '3219030'
GAME, CRASH = 'PlanetZoo2.exe', 'crash_reporter.exe'
ENV = dict(os.environ, PYTHONIOENCODING='utf-8:replace')
PY = sys.executable
try: sys.stdout.reconfigure(errors='replace')
except Exception: pass

# needs: None (no game), 'menu' (both games on their main menu), 'session' (a shared zoo), 'own' (the test starts the games itself)
# chain: may use the games as the test before left them, when that one passed
# after: only makes sense once that test of the same run passed
# old: on the first save of the test zoo, not the newest
def T(cmd, needs=None, minutes=5, chain=False, what='', after=None, old=False): return dict(cmd=cmd, needs=needs, minutes=minutes, chain=chain, what=what, after=after, old=old)
TESTS = {
    'offline':   T(['offline_test.py'], what='staff logic, two simulated games'),
    'menu':      T(['menu_test.py'], what='menu and settings, simulated'),
    'lobby':     T(['lobby_test.py'], what='lobby, chat, waiting, simulated players'),
    'settings':  T(['settings_test.py'], what='settings and loans, two simulated games'),
    'tours':     T(['tours_test.py'], what='guided tours, a host and two guests simulated'),
    'partset':   T(['partset_test.py'], what='settings of parts, two simulated games'),
    'fencelog':  T(['fencelog_test.py'], what='the steps of the fence tool in the log, nothing changed'),
    'careersync': T(['careersync_test.py'], what='the story of a career, a host and two guests simulated'),
    'gamesync':  T(['gamesync_test.py'], what='marketing and challenges, a host and two guests simulated'),
    'health':    T(['health_test.py'], what='diseases, two simulated games'),
    'ids':       T(['ids_test.py'], what='numbers of the parts, paired between two games'),
    'sky':       T(['sky_test.py'], what='hour, season and weather chosen in the panel of the clock'),
    'guests':    T(['guests_test.py'], what='the numbers and the thoughts of the visitors, a host and two guests simulated'),
    'selmove':   T(['selmove_test.py'], what='a selection of fences moved with its gate'),
    'names':     T(['names_test.py'], what='the names the files of the mod share exist, and in the right order'),
    'roofs':     T(['roofs_test.py'], what='the roofs of the habitats: what is told, and nothing kept of a zoo that is gone'),
    'ownundo':   T(['ownundo_test.py'], what='Ctrl+Z takes back what this player did, never what another did, two or three simulated games'),
    'purse':     T(['purse_test.py'], what='what another player built is made even when the cash here does not cover it'),
    'mend':      T(['mend_test.py'], what='the parts that differ between two zoos put right one by one, two simulated games'),
    'twin':      T(['twin_test.py'], what='the animals of the host made in the game of a guest without a load, two simulated games'),
    'gene':      T(['gene_test.py'], what='the search and the writing of genes in memory, on records of its own (needs the compiler)'),
    'gone':      T(['gone_test.py'], what='what is already gone in this game: pieces of path, a dead animal, one that is not out any more'),
    'plumb':     T(['plumb_test.py'], what='the water network, a host and two guests simulated'),
    'fence':     T(['fence_test.py'], what='wear and repair of the barriers'),
    'clock':     T(['clock_test.py'], what='the clock of slow and fast PCs'),
    'queue':     T(['queue_test.py'], what='order of the messages about parts'),
    'undosync':  T(['undosync_test.py'], what='undo and redo of several players at once, a host and its guests simulated'),
    'forward':   T(['forward_test.py'], what='what the host sends on to the other guests when a guest moves a selection'),
    'phase':     T(['phase_test.py'], what='what the others do is done at the moment the game runs its own editing tools'),
    'terbatch':  T(['terbatch_test.py'], what='edits of a brush stroke received together: one change, same order, every message answered'),
    'trains':    T(['trains_test.py'], what='number and speed of the trains of a ride, two simulated games'),
    'tracks':    T(['tracks_test.py'], what='the track of a ride told piece by piece, two simulated games'),
    'dropworld': T(['dropworld_test.py'], what='the objects of a zoo are destroyed before that zoo is left'),
    'preview':   T(['preview_test.py'], what='the preview of an open tool across a restart of the session, with a pretend undo system'),
    'keys':      T(['keys_test.py'], what='names of the objects between the games, pinned species, names of the habitats'),
    'ownbp':     T(['ownbp_test.py'], what='blueprints of the player\'s own, two simulated games'),
    'hubstart':  T(['hubstart_test.py'], what='a session never starts while the player is in the planet hub (issue 8)'),
    'oneload':   T(['oneload_test.py'], what='who loads the zoo and when: the player who needs it, alone, a host and two guests simulated'),
    'reportstats': T(['report_stats_test.py'], what='the figures read in the logs of a player\'s report'),
    'hubgo':     T(['hubgo_test.py'], what='the way to the planet hub waits for a change of another player being made, three simulated games'),
    'whileload': T(['whileload_test.py'], what='the host builds on while a guest loads, numbers of parts used again, three simulated games'),
    'gonehand':  T(['gonehand_test.py'], what='an object in hand that another player demolishes, three simulated games'),
    'fence3':    T(['fence_three_test.py'], what='fences built and changed by three players at once: the same in every zoo in the end'),
    'fencefix':  T(['fencefix_test.py'], what='the host tells how the fences look, a guest makes them so'),
    'fencesame': T(['fencesame_test.py'], what='fences that differ in one zoo are put right in the background'),
    'mendfence': T(['mendfence_test.py'], what='fence panels that have lost a post: made again by the host, before a zoo is saved for a guest too'),
    'hubparts':  T(['hubparts_test.py'], what='objects while a player is in the planet hub, a number used twice, three simulated games'),
    'heal':      T(['heal_test.py'], what='paths, ground and lakes that differ are put right in the background'),
    'quit':      T(['quit_test.py'], what='what is done when the game closes, how each player is doing, the HUD not kept'),
    'reportsvc': T(['reportservice_test.py'], what='the launcher and the report service, a local one'),
    'report':    T(['report_test.py'], what='"Report a problem", real library and launcher'),
    'reload':    T(['reload_test.py'], what='each zoo sent again is written down with its reason and the number per hour'),
    'crossed':   T(['crossed_test.py'], what='the same parts demolished by several players at once, a blueprint matched by places, broken fences'),
    'multi':     T(['multi_test.py'], 'menu', 20, what='three players (two PCs and a scripted one)'),
    'nine':      T(['nine_test.py'], 'menu', 25, what='nine players: one PC and seven scripted ones besides the host'),
    'zone':      T(['zone_test.py'], 'menu', 20, what='staff work zones, three players'),
    'pause':     T(['pause_test.py'], 'menu', 25, what='waiting for slow, crashed or frozen players'),
    'steam':     T(['steam_test.py'], 'menu', 20, what='a game through Steam\'s network'),
    'report2':   T(['report2_test.py'], 'menu', 15, what='"Report a problem" in the game'),
    'tours2':    T(['tours2_test.py'], 'session', 15, what='guided tours and calls to the staff in the game'),
    'parts2':    T(['parts2_test.py'], 'session', 15, what='colours, texts and lights of parts in the game'),
    'plant':     T(['plant_test.py'], 'session', 15, what='plants placed by each player (issue 1)'),
    'planthand': T(['plant_test.py', 'hand'], 'session', 15, what='a plant placed while the host has one in hand (issue 1)'),
    'plantgroup': T(['plant_test.py', 'group'], 'session', 15, what='38 plants placed and moved at once while the guest has one in hand (issue 1)'),
    'planthand3': T(['plant_test.py', 'hand3'], 'session', 15, what='the zoo sent again while the host has a plant in hand, then the guest places (issue 1)'),
    'planthand5': T(['plant_test.py', 'hand5'], 'session', 10, what='one object then a group in the same frame while the guest has a plant in hand (issue 4)'),
    'planthand4': T(['plant_test.py', 'hand4'], 'session', 15, what='the zoo of the guest loaded again while the guest has a plant in hand, then undo'),
    'planthand7': T(['plant_test.py', 'hand7'], 'session', 15, what='the zoo sent again after the guest built while the host had a plant in hand, then the guest places: nothing waits behind a preview nobody knows'),
    'planthand8': T(['plant_test.py', 'hand8'], 'session', 15, what='the zoo of the guest loaded again six times with a plant in hand: its game holds'),
    'planthand6': T(['plant_test.py', 'hand6'], 'session', 15, what='the zoo of the guest loaded again after the host built while the guest had a plant in hand: no preview left open, no crash'),
    'planthand2': T(['plant_test.py', 'hand2'], 'session', 15, what='a plant placed while the guest has one in hand (issue 1)'),
    'divers':    T(['divers_test.py'], 'session', 15, True, what='names, marketing, options, hours, sliders in the game'),
    'health2':   T(['health2_test.py'], 'session', 10, old=True, what='diseases in the game'),
    'habitat2':  T(['habitat2_test.py'], 'session', 10, True, what='settings of a habitat: food, contraceptives, thermostat, pinned species'),
    'path2a':    T(['path2_test.py', '1', '250', '-250'], 'session', 10, what='paths laid by the host over a hill and a pit: flattened, tunnel, filled; the ground the same in both games'),
    'path2b':    T(['path2_test.py', '2', '180', '-250'], 'session', 10, what='paths laid by the guest over a hill and a pit: the ground the same in both games'),
    'water1':    T(['water_test.py', '1', '330', '-420'], 'session', 12, what='terrain tool of the host: a stroke and its undo, water in a hollow, a brush in the water, colours, paint, the lake emptied'),
    'water2':    T(['water_test.py', '2', '180', '-420'], 'session', 12, what='terrain tool of the guest: a stroke and its undo, water, a brush in the water, colours, paint, the lake emptied'),
    'stamp1':    T(['stamp_test.py', '1', '250', '-420'], 'session', 8, what='terrain stamps of the host: a shape and a relief, undo, redo, the ground the same in both games'),
    'stamp2':    T(['stamp_test.py', '2', '100', '-420'], 'session', 8, what='terrain stamps of the guest: a shape and a relief, undo, redo'),
    'fac1':      T(['fac_test.py', '1', '330', '-250'], 'session', 8, what='a building placed by the host on a slope, flatten option on then off: the ground the same in both games, undo, redo'),
    'fac2':      T(['fac_test.py', '2', '100', '-290'], 'session', 8, what='the same building placed by the guest'),
    'hand1':     T(['hand_test.py', '1', '180', '-330'], 'session', 12, what='a path of the host changed with the path editing tools: edge moved, cut, extended, erased; undo, redo; the safety net'),
    'hand2':     T(['hand_test.py', '2', '180', '-375'], 'session', 12, what='the same changes made by the guest'),
    'mmove1':    T(['mmove_test.py', '1', '250', '-330'], 'session', 12, what='path chunks of the host moved, turned, copied with a selection, alone and with plants; undo, redo'),
    'mmove2':    T(['mmove_test.py', '2', '250', '-375'], 'session', 12, what='the same selection moved by the guest'),
    'busy1':     T(['busytool_test.py', '1', '200', '-60'], 'session', 8, what='the game\'s own tools taken in hand by the host while a long series of actions is applied'),
    'busy2':     T(['busytool_test.py', '2', '200', '-20'], 'session', 8, what='the game\'s own tools taken in hand by the guest while a long series of actions is applied: its game holds'),
    'lag1':      T(['lag_test.py', '1', '250', '-330'], 'session', 8, what='a long brush stroke of the host: how far behind the guest is, what its simulation does meanwhile'),
    'lag2':      T(['lag_test.py', '2', '250', '-330'], 'session', 8, what='a long brush stroke of the guest: how far behind the host is'),
    'lake1':     T(['lake_test.py', '1', '330', '-330'], 'session', 12, what='two lakes of the host joined with the mark of the terrain tool, then cut where the lake is pinched; undo, redo'),
    'lake2':     T(['lake_test.py', '2', '330', '-375'], 'session', 12, what='the same lakes joined and cut by the guest'),
    'bp2a':      T(['bp2_test.py', '1', 'HAB_Afri_SemiAqua_M', '-420', '-420'], 'session', 8, what='a habitat blueprint with water placed by the host: ground, water, undo, no load'),
    'bp2b':      T(['bp2_test.py', '2', 'HAB_Cust_Afri_Hoofstock', '-420', '-250'], 'session', 8, what='a habitat blueprint that digs placed by the guest: ground, water, undo, no load'),
    'ids2':      T(['ids2_test.py'], 'session', 15, what='parts moved and removed after a synchronisation of a changed zoo'),
    'exhibit2':  T(['exhibit2_test.py'], 'session', 10, what='settings of an exhibit, names of the zones'),
    'shop2':     T(['shop2_test.py'], 'menu', 18, what='prices, items and extras of a shop'),
    'exhibit3':  T(['exhibit3_test.py'], 'menu', 30, what='animals of the exhibits: births and deaths of the host, sales, names'),
    'memorial':  T(['memorial_test.py'], 'menu', 25, what='a dead animal known to both games, chosen for a memorial'),
    'sync30':    T(['sync30_test.py'], 'session', 90, what='the zoo sent thirty times in a row while the host builds'),
    'career2':   T(['career2_test.py'], 'menu', 25, what='the career played together: the story stays the host\'s'),
    'career3':   T(['career2_test.py', 'long'], 'menu', 40, what='a whole career level played by the host, the guest follows every stage'),
    'escape2':   T(['escape2_test.py'], 'session', 20, old=True, what='wear of the barriers, animals that get out'),
    'escape3':  T(['escape3_test.py'], 'session', 25, old=True, what='which animals got out or were caught, one by one'),
    'difficulty2': T(['difficulty2_test.py'], 'session', 8, True, what='the difficulty set by one player'),
    'refusal2':  T(['refusal2_test.py'], 'session', 12, True, what='a wrong password is refused, and the guest reads why'),
    'sky2':      T(['sky2_test.py'], 'session', 5, False, what='hour, season and weather chosen by the host, then by the guest'),
    'leave2':    T(['leave2_test.py'], 'session', 8, False, what='the co-op left with a plant in hand, in the middle of the actions of another player'),
    'facility2': T(['facility_test.py', '12', '40'], 'session', 9, what='the list of the facilities read while buildings are placed: the games hold'),
    'watch2':    T(['autotest3.py'], 'session', 10, what='the zoo sent again on request, during a load, and when the watch finds a difference that lasts'),
    'undo2':     T(['undo2_test.py'], 'session', 12, what='two players undo and do again while their actions cross: the same parts and ground, no zoo sent'),
    'life2':     T(['long_test.py', '28', '7', '7', 'life'], 'session', 38, what='the same long game in a zoo that lives: births, deaths, sales, staff, buildings; the reloads per hour are counted'),
    'long2':     T(['long_test.py', '30'], 'session', 38, what='a long game: both players build without a pause, the zoos compared every few minutes'),
    'building2': T(['building2_test.py'], 'session', 12, what='buildings of each player: their groups, and still there once the zoo was saved and loaded'),
    'gate2':     T(['gate2_test.py'], 'session', 10, what='gates and roofs of the habitats: taken away, put back, changed by each player, undone, without sending the zoo'),
    'plumb2':    T(['plumb2_test.py'], 'session', 6, what='the water network: junctions and pipes of each player, removed by the other one'),
    'guests2':   T(['guests2_test.py'], 'session', 6, False, what='the window of the visitors: the same numbers and thoughts on both PCs'),
    'rides2':    T(['rides2_test.py'], 'session', 10, False, what='a train built by the host, then its settings changed by each player'),
    'rides3':    T(['rides3_test.py'], 'session', 15, False, what='the track of a ride built, cut, moved and removed by each player, without sending the zoo'),
    'rides4':    T(['rides4_test.py'], 'session', 12, False, what='a ride moved in the same selection as plants and paths, by each player'),
    'cut2':      T(['cut_test.py'], 'session', 10, False, what='holes cut in a path and shapes of path, by each player'),
    'parc2':     T(['parc2_test.py'], 'session', 8, False, what='power, water treatment and filters: placed, turned on and off by each player'),
    'roster2':   T(['roster2_test.py'], 'session', 12, what='staff, pins and names put right without sending the zoo'),
    'fence2':    T(['fence2_test.py'], 'session', 10, False, what='fences taken away and put back after a synchronisation'),
    'safety':    T(['safety_test.py'], 'session', 15, what='a change no message describes: the zoo is shared'),
    'placing':   T(['placing_test.py', '1'], 'session', 20, what='a guest places animals while a zoo is sent'),
    'unload':    T(['unload_test.py', '4'], 'session', 15, True, what='a zoo replaced during the comparison'),
    'hub2':      T(['hub2_test.py'], 'session', 30, what='the hub, animals bought by the host and by a guest'),
    'new14':     T(['new14_test.py'], 'session', 15, what='0.5.14: own blueprints, a shoal, a zoo that arrives while a player is in the hub'),
    'stored2':   T(['stored2_test.py'], 'session', 15, what='an animal of the storage of the zoo, taken out from the hub by a guest'),
    'late2':     T(['late2_test.py'], 'session', 20, what='an animal of the hub placed after five minutes, the game paused'),
    'hubboth':   T(['hubboth_test.py'], 'session', 25, what='two players bring animals from the hub at the same time'),
    'board14':   T(['new14b_test.py', 'board'], 'session', 6, what='an information board: what it teaches, and one that is missing'),
    'undo15':    T(['undo15_test.py'], 'session', 7, what='a new objective makes each game forget its steps at its own moment: an undo in between, no zoo sent'),
    'new14b':    T(['new14b_test.py'], 'session', 15, what='an exhibit animal straight from the hub, a missing information board, pieces of track put down while the other player builds'),
    'arrivals':  T(['arrivals_test.py', '1'], 'session', 10, True, what='a whole market page of animals at once'),
    'transport': T(['transport_test.py', '3'], 'session', 20, True, what='a zoo sent during a transport'),
    'money':     T(['money_test.py'], 'session', 20, what='shared money'),
    'benches':   T(['benches_test.py'], 'session', 25, what='the three benches of the release, one after the other in the same session, with the logs of both games'),
    'bench1':    T(['autotest.py'], 'session', 12, what='the first bench of the release: parts, clock, money, staff, settings'),
    'life4':     T(['long_test.py', '28', '12', '7', 'life', 'far', 'paths'], 'menu', 42, what='the same, mostly paths over ground that is raised and dug: a path one game accepts and the other refuses'),
    'life3':     T(['long_test.py', '28', '11', '7', 'life', 'far'], 'menu', 42, what='the same between two distant players: an answer takes 175 ms, the line is slow, twice as many events'),
    'back2':     T(['back2_test.py'], 'session', 24, what='a change the other game refuses is taken back, without the zoo being sent'),
    'desktop':   T(['desktop_test.py'], 'session', 8, what='Escape in a zoo, then Exit to desktop by the guest and by the host'),
    'build':     T([os.path.join(ROOT, 'build_release.py')], minutes=10, what='the release archive, with its own tests'),
    'release':   T(['release_test.py'], 'own', 60, what='the archive installed on both PCs, then the three benches', after='build'),
}
SUITES = {
    'quick':   ['offline', 'mend', 'purse', 'ownundo', 'settings', 'tours', 'partset', 'gamesync', 'fencelog', 'careersync', 'health', 'ids', 'queue', 'heal', 'hubparts', 'fencesame', 'gonehand', 'whileload', 'preview', 'dropworld', 'trains', 'tracks', 'forward', 'undosync', 'oneload', 'crossed', 'reload', 'hubstart', 'hubgo', 'ownbp', 'phase', 'terbatch', 'plumb', 'gone', 'gene', 'twin', 'roofs', 'names', 'selmove', 'fence', 'mendfence', 'fence3', 'fencefix', 'sky', 'guests', 'clock', 'menu', 'lobby', 'keys', 'quit', 'report', 'reportstats', 'reportsvc'],
    'hub':     ['stored2', 'late2', 'placing', 'unload', 'hub2', 'hubboth', 'arrivals', 'transport'],
    'games':   ['undo15', 'multi', 'nine', 'zone', 'pause', 'career2', 'report2', 'money', 'tours2', 'parts2', 'divers', 'difficulty2', 'health2', 'roster2', 'ids2', 'fence2', 'sky2', 'building2', 'gate2', 'plumb2', 'guests2', 'facility2', 'leave2', 'desktop', 'parc2', 'rides2', 'rides3', 'rides4', 'refusal2', 'exhibit2', 'exhibit3', 'shop2', 'escape2', 'escape3', 'safety', 'placing', 'unload', 'hub2', 'hubboth', 'arrivals', 'transport', 'steam', 'path2a', 'path2b', 'water1', 'water2', 'stamp1', 'stamp2', 'fac1', 'fac2', 'hand1', 'hand2', 'cut2', 'mmove1', 'mmove2', 'planthand4', 'planthand6', 'planthand7', 'planthand8', 'busy1', 'busy2', 'lag1', 'lag2', 'lake1', 'lake2', 'watch2', 'undo2'],
    'full':    ['offline', 'mend', 'purse', 'ownundo', 'settings', 'tours', 'partset', 'gamesync', 'fencelog', 'careersync', 'health', 'ids', 'queue', 'heal', 'hubparts', 'fencesame', 'gonehand', 'whileload', 'preview', 'dropworld', 'trains', 'tracks', 'forward', 'undosync', 'oneload', 'crossed', 'reload', 'hubstart', 'hubgo', 'ownbp', 'phase', 'terbatch', 'plumb', 'gone', 'gene', 'twin', 'roofs', 'names', 'selmove', 'fence', 'mendfence', 'fence3', 'fencefix', 'sky', 'guests', 'clock', 'menu', 'lobby', 'keys', 'quit', 'report', 'reportstats', 'reportsvc', 'multi', 'nine', 'zone', 'pause', 'career2', 'report2', 'money', 'tours2', 'parts2', 'divers', 'difficulty2', 'health2', 'roster2', 'ids2', 'fence2', 'sky2', 'building2', 'gate2', 'plumb2', 'guests2', 'facility2', 'leave2', 'back2', 'life2', 'life3', 'life4', 'desktop', 'parc2', 'rides2', 'rides3', 'rides4', 'refusal2', 'exhibit2', 'exhibit3', 'shop2', 'escape2', 'escape3', 'safety', 'placing', 'unload', 'hub2', 'hubboth', 'arrivals', 'transport', 'steam', 'path2a', 'path2b', 'water1', 'water2', 'stamp1', 'stamp2', 'fac1', 'fac2', 'hand1', 'hand2', 'cut2', 'mmove1', 'mmove2', 'planthand4', 'planthand6', 'planthand7', 'planthand8', 'busy1', 'busy2', 'lag1', 'lag2', 'lake1', 'lake2', 'watch2', 'undo2', 'undo15'],
    'ground':  ['path2a', 'path2b', 'water1', 'water2', 'stamp1', 'stamp2', 'fac1', 'fac2', 'hand1', 'hand2', 'cut2', 'mmove1', 'mmove2', 'planthand4', 'planthand6', 'planthand7', 'planthand8', 'busy1', 'busy2', 'lag1', 'lag2', 'lake1', 'lake2'],   # paths, ground, water, buildings: what is built without the zoo being sent again
    'release': ['build', 'release'],
    'new':     ['careersync', 'shop2', 'exhibit3', 'career2', 'sync30'],   # written without the game: to be tried first
}

# A shared zoo is kept for up to SHARE tests in a row: starting two games takes longer than most tests. A test that fails in a zoo other
# tests used is tried once more in a new one before it is said to fail; a game that stopped is a failure at once.
SHARE = 9
ALONE = re.compile(r'desktop|back2|life|plant|lag\d|long|sync30|safety|watch2|placing|leave2|escape|health2|rides2')   # these leave a tool in hand or a train, load zoos, or measure
def grouped(steps, tests=None):
    """the same tests, in the order that starts the games least: those that share a zoo in groups, each closed by one that nothing can follow"""
    tests = tests or TESTS
    S = [n for n in steps if tests[n]['needs'] == 'session' and not tests[n]['old']]; last = [n for n in S if ALONE.match(n)]; share = [n for n in S if n not in last]
    k = max(-(-len(share) // SHARE), min(len(last), len(share))); out = []
    for i in range(k): out += share[i * len(share) // k:(i + 1) * len(share) // k] + last[i:i + 1]
    out += last[k:]
    at = next((i for i, n in enumerate(steps) if n in S), 0); rest_ = [n for n in steps if n not in S]; i = len([n for n in steps[:at] if n not in S])
    return rest_[:i] + out + rest_[i:]

class Paused(Exception): pass
class Refused(Exception): pass

def say(s): print(time.strftime('[%H:%M:%S] ') + s, flush=True)
def sh(cmd, timeout=60):
    try: return subprocess.run(cmd, capture_output=True, text=True, encoding='utf8', errors='replace', timeout=timeout, env=ENV, cwd=HERE).stdout or ''
    except (subprocess.TimeoutExpired, OSError): return ''
def pids(listing, name): return [int(m) for m in re.findall(r'"%s","(\d+)"' % re.escape(name), listing, re.I)]
def idle_minutes():
    class LII(ctypes.Structure): _fields_ = [('n', ctypes.c_uint), ('t', ctypes.c_uint)]
    l = LII(ctypes.sizeof(LII), 0)
    if not ctypes.windll.user32.GetLastInputInfo(ctypes.byref(l)): return 0
    return ((ctypes.windll.kernel32.GetTickCount() - l.t) & 0xFFFFFFFF) / 60000
def load():
    try: return json.load(open(STATE, encoding='utf8'))
    except (OSError, ValueError): return None
def save(st):
    os.makedirs(LOGS, exist_ok=True)
    json.dump(st, open(STATE + '.tmp', 'w', encoding='utf8'), indent=1, ensure_ascii=False)
    for _ in range(20):   # another terminal may be reading it (status)
        try: os.replace(STATE + '.tmp', STATE); return
        except PermissionError: time.sleep(0.05)
def running(st):
    """the orchestrator of this state is alive (its process exists, and is a Python one)"""
    return bool(st and st.get('pid') and st['pid'] != os.getpid() and pids(sh(['tasklist', '/fi', 'PID eq %d' % st['pid'], '/fo', 'csv', '/nh']), os.path.basename(PY)))
def check_pause():
    if os.path.exists(PAUSE): raise Paused()
def rest(sec):
    t = time.time()
    while time.time() - t < sec: check_pause(); time.sleep(min(1, sec))

class Games:
    """the two games. st['mine'] holds the process ids of the games started here: only those are ever closed"""
    def __init__(self, st): self.st = st; self.lan = None
    def pc2(self, cmd, timeout=60):
        if not self.lan: self.lan = sh([PY, 'lanconf.py']).strip()
        return sh(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', self.lan, cmd], timeout)
    def listing(self, pc): return sh(['tasklist', '/fo', 'csv', '/nh']) if pc == 1 else self.pc2('tasklist /fo csv /nh')
    def kill(self, pc, pid):
        if pc == 1: sh(['taskkill', '/f', '/pid', str(pid)])
        else: self.pc2('taskkill /f /pid %d' % pid)
    def foreign(self):
        """the games running that were not started here"""
        return [(pc, p) for pc in (1, 2) for p in pids(self.listing(pc), GAME) if p not in self.st['mine'][str(pc)]]
    def adopt(self):
        """after a test that may have restarted the games itself: they are ours (none was running that was not)"""
        for pc in (1, 2): self.st['mine'][str(pc)] = pids(self.listing(pc), GAME)
        save(self.st)
    def crashes(self): return [(pc, p) for pc in (1, 2) for p in pids(self.listing(pc), CRASH)]
    def close(self):
        for pc in (1, 2):
            here = pids(self.listing(pc), GAME)
            for p in self.st['mine'][str(pc)]:
                if p in here: self.kill(pc, p)
            self.st['mine'][str(pc)] = []
        if self.st.get('used'):
            for pc, p in self.crashes(): self.kill(pc, p)   # closed without sending anything
        save(self.st)
    def ready(self):
        if not os.path.exists(os.path.join(HERE, 'lan_local.json')): raise Refused('mod_test/lan_local.json is missing (copy lan_local.example.json)')
        l2 = self.listing(2)
        if '"' not in l2: raise Refused('PC 2 does not answer (SSH)')
        for pc, l in ((1, self.listing(1)), (2, l2)):
            if not pids(l, 'steam.exe'): raise Refused('Steam is not running on PC %d' % pc)
        f = self.foreign()
        if f: raise Refused('a game that was not started here is running on PC %s: somebody may be playing' % ', '.join(str(pc) for pc, _ in f))
    def install(self):
        """the development version, built and copied to PC 2 (the games are closed)"""
        out = sh(['cmd.exe', '/c', '.\\build_mpzoo.bat'], 180)
        if re.search(r'\berror\b', out, re.I): raise Refused('the library does not build:\n' + out[-600:])
        d = sh([r'C:\Program Files\Git\bin\bash.exe', 'deploy.sh'], 180)
        m = re.findall(r'(?:local|pc2): *return "([^"]+)"', d)
        if len(m) != 2 or m[0] != m[1] or 'failed' in d: raise Refused('the copy to PC 2 failed: ' + d.strip()[-300:])
        for pc in (1, 2):   # empty logs: what is kept after a failure is about this test
            if pc == 1: open(os.path.join(HERE, 'dev', 'out.log'), 'w').close()
            else: self.pc2('type nul > "H:\\Planete zoo 2\\mod_test\\dev\\out.log"')
    def start(self):
        import tlib
        self.close(); rest(7); self.ready(); self.install(); check_pause()
        self.st['used'] = True; save(self.st)
        say('starting the games')
        self.pc2('schtasks /run /tn PZ2Launch')
        subprocess.Popen([STEAM, '-applaunch', APPID], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        t = time.time(); up = set()
        while time.time() - t < 300 and len(up) < 2:
            rest(5); self.adopt()
            for pc in (1, 2):
                if pc not in up and self.st['mine'][str(pc)] and tlib.val(pc, "tostring(MPZ.nMenuReady or api.world.GetActive())", 3).startswith('startscreen'): up.add(pc)
        if len(up) < 2: raise RuntimeError('the games did not reach their main menu (up: %s)' % sorted(up))
        rest(25)   # the menu's page is drawn after its world
    def session(self, old=False, addr=None):
        """a shared zoo, started from the lobby as players do"""
        import tlib
        from lanconf import PC1
        def page(pc, *msgs):
            js = ' '.join("window.__mpzOut.push('%s');" % '\\u001f'.join(m) for m in msgs)
            for _ in range(4):
                check_pause()
                if tlib.lua(pc, 'MPZ.N.js_push([[%s]]) return 1' % js, 3)[0] == '1': return
                time.sleep(1)
            raise RuntimeError('PC %d does not answer' % pc)
        for pc in (1, 2): page(pc, ('log', 'orchestrator')); tlib.lua(pc, 'MPZ.N.js_push([[MPZ.open()]]) return 1', 2)
        page(1, ('host', tlib.test_save(old=old), '')); rest(2); page(2, ('join', addr or PC1), ('ready', '1')); rest(8); page(1, ('start',))
        t = time.time()
        while time.time() - t < 240:
            if self.shared(): rest(5); return
            rest(4)
        raise RuntimeError('the shared zoo did not start')
    def shared(self):
        import tlib
        # (each test counts its own refusals: those of the one before are forgotten)
        return all('state=idle session=true' in tlib.val(pc, 'MPZ.Link.State()') and tlib.lua(pc, 'if MPZ.Coop then MPZ.Coop.tStats.nRefused, MPZ.Coop.tStats.nError = 0, 0 end return 1', 3)[0] == '1' for pc in (1, 2))
    def keep_logs(self, folder, name):
        """both games' logs, next to the test's"""
        try:
            for f in ('out.log',): open(os.path.join(folder, name + '_pc1.log'), 'wb').write(open(os.path.join(HERE, 'dev', f), 'rb').read())
        except OSError: pass
        if not self.lan: self.lan = sh([PY, 'lanconf.py']).strip()
        sh(['scp', '-q', '-o', 'BatchMode=yes', self.lan + ':H:/Planete zoo 2/mod_test/dev/out.log', os.path.join(folder, name + '_pc2.log')])
    def restore(self):
        """release_test.py installs the release: the development setup comes back"""
        say('putting the development setup back'); sh([PY, 'release_test.py', '--restore'], 180)
        self.st['release_installed'] = False; save(self.st)

def child(cmd, log, minutes):
    """runs one test: (how it ended: 'done', 'timeout'), stopped at once by a pause"""
    with open(log, 'w', encoding='utf8') as f:
        p = subprocess.Popen([PY, '-u'] + cmd, stdout=f, stderr=subprocess.STDOUT, env=ENV, cwd=HERE)
        t = time.time()
        try:
            while p.poll() is None:
                check_pause()
                if time.time() - t > minutes * 60: return 'timeout'
                time.sleep(0.5)
        finally:
            if p.poll() is None: sh(['taskkill', '/t', '/f', '/pid', str(p.pid)]); p.wait()
    return 'done' if p.returncode == 0 else 'exit %d' % p.returncode
def verdict(log, end):
    """a test passes when its last count is complete and nothing failed, however it ended its process"""
    text = open(log, encoding='utf8', errors='replace').read()
    m = re.findall(r'^\s*(\d+) / (\d+)(?: reussis.*)?\s*$', text, re.M)
    fails = [l.strip()[:200] for l in text.splitlines() if l.lstrip().startswith('FAIL')]
    if end == 'timeout': return False, 'took too long', fails
    if 'BUILD OK' in text and end == 'done': return True, 'archive built', []
    if not m: return False, (text.strip().splitlines() or ['no output'])[-1][:200], fails
    a, b = map(int, m[-1])
    return a == b and b > 0 and not fails and end == 'done', '%d / %d' % (a, b), fails

def report(st):
    L = ['# Checks of %s' % st['started'], '', 'Suite: %s' % ' '.join(st['asked']), '', '| Test | Result | Detail | Minutes |', '|---|---|---|---|']
    for n in st['steps']:
        r = st['results'].get(n)
        L.append('| %s | %s | %s | %s |' % (n, 'not run' if not r else 'passed' if r['ok'] else '**failed**', (r or {}).get('detail', '').replace('|', '/'), '%.1f' % r['minutes'] if r else ''))
    for n, r in st['results'].items():
        if not r['ok']: L += ['', '## ' + n, ''] + ['- ' + f for f in (r['fails'] or [r['detail']])]
    p = os.path.join(st['folder'], 'report.md'); open(p, 'w', encoding='utf8').write('\n'.join(L) + '\n'); return p

def go(st, G=None, tests=TESTS):
    G = G or Games(st); st['pid'] = os.getpid(); st['status'] = 'running'; save(st)
    os.makedirs(st['folder'], exist_ok=True)
    before = None   # what the last test left: 'session' when a shared zoo still runs
    used, again, first = 0, set(), {}
    try:
        # the tests without a game, several at once
        free = [n for n in st['steps'] if not tests[n]['needs'] and not tests[n]['after'] and n != 'build' and not st['results'].get(n, {}).get('ok')]
        if len(free) > 1 and not st['stop_on_fail']:
            if tests is TESTS: m = impact.minutes(); free.sort(key=lambda n: -m.get(n, 1))   # (the longest first)
            def one(n):
                t0 = time.time(); log = os.path.join(st['folder'], n + '.log'); ok, detail, fails = verdict(log, child(tests[n]['cmd'], log, tests[n]['minutes']))
                return n, dict(ok=bool(ok), detail=detail, fails=fails, minutes=(time.time() - t0) / 60)
            with concurrent.futures.ThreadPoolExecutor(6) as ex:
                stop = None
                for f in concurrent.futures.as_completed([ex.submit(one, n) for n in free]):
                    try: n, r = f.result()
                    except Paused as e: stop = e; continue
                    st['results'][n] = r; save(st); say('%s: %s (%s)' % (n, 'PASSED' if r['ok'] else 'FAILED', r['detail']))
                if stop: raise stop
        for name in [x for n in st['steps'] for x in (n, n)]:   # (twice: a test that failed in a used zoo comes again in a new one)
            if name in st['results'] and name not in again: continue
            if st['results'].get(name, {}).get('ok'): continue
            t = tests[name]; st['current'] = name; save(st); check_pause()
            if t['after'] in st['steps'] and not st['results'].get(t['after'], {}).get('ok'):
                say('%s: not run, %s did not pass' % (name, t['after'])); continue
            log, t0 = os.path.join(st['folder'], name + '.log'), time.time(); end = None
            try:
                if t['needs']:
                    if st['idle'] and idle_minutes() < st['idle']:
                        say('%s: waiting for %g minutes without anybody using this PC' % (name, st['idle'])); st['status'] = 'waiting for the PC to be free'; save(st)
                        while idle_minutes() < st['idle']: rest(5)
                        st['status'] = 'running'; save(st)
                    if t['needs'] == 'own': G.close(); G.ready(); st['used'] = True; st['release_installed'] = True; save(st)
                    elif t['needs'] == 'session' and before == 'session' and name not in again and used < SHARE + bool(ALONE.match(name)) and (t['chain'] or not (st.get('apart') or t['old'])) and not G.foreign() and G.shared(): used += 1
                    else:
                        G.start(); used = 1 if t['needs'] == 'session' else 0
                        if t['needs'] == 'session': G.session(t['old'])
                say('%s: %s' % (name, t['what'])); t0 = time.time()
                end = child(t['cmd'], log, t['minutes'])
                ok, detail, fails = verdict(log, end)
            except RuntimeError as e: ok, detail, fails = False, str(e)[:300], []
            finally:
                if t['needs'] and end: G.adopt()
            if t['needs']:
                c = G.crashes()
                if c: ok, detail = False, detail + '; crash on PC ' + ', '.join(sorted({str(pc) for pc, _ in c}))
                if not ok and t['needs'] != 'own': G.keep_logs(st['folder'], name + ('_used' if used > 1 else ''))
                if not ok and not c and used > 1 and name not in again:
                    again.add(name); before = None; say('%s: failed in a zoo other tests used (%s), tried again in a new one' % (name, detail)); first[name] = detail
                    try: os.replace(log, log[:-4] + '_used.log')
                    except OSError: pass
                    continue
                if name in again: again.discard(name); detail += ' (in a used zoo: %s)' % first[name]
            if t['needs'] == 'own': G.close(); G.restore()
            # (the plant tests leave a plant in a player's hand: chained after one, parts2 failed and a game stopped, 24/12/2026)
            before = t['needs'] if ok and not (t['old'] or ALONE.match(name)) else None
            st['results'][name] = dict(ok=bool(ok), detail=detail, fails=fails, minutes=(time.time() - t0) / 60); save(st)
            if ok and t['needs'] and tests is TESTS: impact.remember(name)
            say('%s: %s (%s)' % (name, 'PASSED' if ok else 'FAILED', detail))
            if not ok and st['stop_on_fail']: break
        st['status'] = 'finished'
    except (Paused, KeyboardInterrupt): st['status'] = 'paused'; say('paused: closing the games')
    except Refused as e: st['status'] = 'stopped: ' + str(e); say(st['status'])
    finally:
        if st.get('used'): G.close()
        if st.get('release_installed'): G.restore()
        st['pid'] = None; st['current'] = None; save(st)
        try: os.remove(PAUSE)
        except OSError: pass
    p = report(st); bad = [n for n in st['steps'] if not st['results'].get(n, {}).get('ok')]
    say('%s: %d of %d passed%s' % (st['status'], len(st['steps']) - len(bad), len(st['steps']), ', left: ' + ' '.join(bad) if bad else '')); say('report: ' + p)
    return 0 if st['status'] == 'finished' and not bad else 1

def new_state(asked, idle=0, stop=False, since=None):
    steps = []
    for a in asked:
        if a in ('changed', 'update'):
            names, why = impact.choose(a, TESTS, since); print('\n'.join(why), flush=True); steps += [n for n in SUITES['quick'] + names if n not in steps]; continue
        for n in SUITES.get(a) or ([a] if a in TESTS else sys.exit('unknown suite or test: %s (see list)' % a)):
            if n not in steps: steps.append(n)
    return dict(asked=asked, steps=steps, results={}, idle=idle, stop_on_fail=stop, started=time.strftime('%Y-%m-%d %H:%M'), folder=os.path.join(LOGS, time.strftime('%Y-%m-%d_%H%M%S')),
                mine={'1': [], '2': []}, used=False, release_installed=False, status='new', pid=None, current=None)
def main(a):
    cmd, a = (a[0] if a else 'help'), a[1:]
    idle, stop = None, '--stop-on-fail' in a
    if '--idle' in a: i = a.index('--idle'); idle = float(a[i + 1]); del a[i:i + 2]
    since, apart = None, '--apart' in a
    if '--since' in a: i = a.index('--since'); since = a[i + 1]; del a[i:i + 2]
    a = [x for x in a if x not in ('--stop-on-fail', '--keep-going', '--apart')]
    st = load()
    if cmd == 'plan':
        for what in a or ['changed']:
            names, why = impact.choose(what, TESTS, since); print('\n'.join(why)); m = impact.minutes(); k = starts = 0
            names = names if apart else grouped(names)
            for n in names:
                t = TESTS[n]
                if t['needs'] == 'own': k = 0
                elif t['needs']:
                    if t['needs'] == 'session' and 0 < k < SHARE + bool(ALONE.match(n)) and not (apart or t['old']): k = 0 if ALONE.match(n) else k + 1
                    else: starts += 1; k = 1 if t['needs'] == 'session' and not (t['old'] or ALONE.match(n)) else 0
            print('%d tests on the two PCs, about %d minutes (the games started %d times)' % (sum(1 for n in names if TESTS[n]['needs']), sum(m.get(n, 5) for n in names) + 1.9 * starts + 1, starts))
        return 0
    if cmd == 'list':
        for k, v in SUITES.items(): print('%-9s %s' % (k, ' '.join(v)))
        print()
        for k, t in TESTS.items(): print('  %-10s %-8s %s' % (k, t['needs'] and '2 PCs' or 'no game', t['what']))
        return 0
    if cmd == 'status':
        if not st: print('nothing was run yet'); return 0
        live = running(st)
        print('%s, asked on %s: %s%s' % (' '.join(st['asked']), st['started'], st['status'] if live or st['status'] not in ('running', 'new') else 'interrupted (its process is gone): resume goes on', ', now: ' + st['current'] if live and st['current'] else ''))
        for n in st['steps']:
            r = st['results'].get(n); print('  %-10s %s' % (n, 'to do' if not r else ('passed ' if r['ok'] else 'FAILED ') + r['detail']))
        return 0
    if cmd == 'pause':
        if not running(st): print('nothing is running'); return 0
        open(PAUSE, 'w').close(); t = time.time()
        while running(load()) and time.time() - t < 240: time.sleep(1)
        left = running(load()); print('still stopping' if left else 'paused, the games it had started are closed'); return 1 if left else 0
    if cmd in ('run', 'resume'):
        if running(st): print('already running: pause it first'); return 1
        try: os.remove(PAUSE)
        except OSError: pass
        if cmd == 'resume':
            if not st: print('nothing to resume'); return 1
            if idle is not None: st['idle'] = idle
            st['results'] = {n: r for n, r in st['results'].items() if r['ok']}   # what failed is run again
        else:
            old = st; st = new_state(a or ['quick'], idle or 0, stop, since); st['apart'] = apart
            if not apart: st['steps'] = grouped(st['steps'])
            if old: st['mine'], st['used'], st['release_installed'] = old['mine'], old['used'], old['release_installed']   # left by an interrupted run
        return go(st)
    print(__doc__); return 0 if cmd == 'help' else 1
if __name__ == '__main__': sys.exit(main(sys.argv[1:]))
