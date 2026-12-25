"""How many trains a ride has and how fast they go (coop.lua: HD.trainFn, H.TRAINS), without the game: what one game asks of its track
is asked once of the same ride in the other, inside a change of its own; a value the ride does not take never reaches the game.
    python trains_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read().replace('\r\n', '\n')
def cut(a, b): i = src.index(a); return src[i:src.index(b, i)]
hook = cut('HD.trainFn, HD.trainPrev', '-- A ride moved with a selection (flatrides')
send = cut('      if rec.tTrains and', '      -- (a brush that shapes')
hand = cut('H.TRAINS = function(a)', 'H.UNDO = function()')
def game(off):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute("""local nOff, HOOK, SEND, HAND = ...
      N, S, CALLS, OUT, COMMITS = 3, 5.5, 0, {}, 0
      local R = nOff + 7
      local track = { SetNumTrains = function(_, h, o, v) assert(o.e == R and math.type(v) == "integer" and v >= 1 and v <= 6, "THE GAME STOPS") CALLS = CALLS + 1 h.n = v end,
        SetPoweredTrainsSpeed = function(_, h, o, v) assert(o.e == R and v >= 2 and v <= 9, "THE GAME STOPS") CALLS = CALLS + 1 h.s = v end,
        GetMinMaxTrains = function() return 1, 6 end, GetPoweredTrainsSpeed_Current_Min_Max = function() return S, 2, 9 end }
      api = { track = { GetTrackEntity = function(o) return o.e end, GetTrackHolder = function(e) return { e = e } end }, world = { GetWorldAPIs = function() return { track = track } end } }
      MPZ = { SetSync = { RideKey = function(e) assert(e == R) return "1.00,2.00,3.00" end, RideAt = function(k) return k == "1.00,2.00,3.00" and R or nil end } }
      HD, H, tHier, bRemote, fnAfterCommit = {}, {}, {}, false, nil
      function acquire() end
      function out(s) OUT[#OUT + 1] = s end
      function newHier() return {} end
      function commit(h) COMMITS = COMMITS + 1 if REFUSE then return false end if h.n then N = h.n end if h.s then S = h.s end return true end
      load(HOOK .. HAND .. "\\nCOMMITTED = function(rec) " .. SEND .. " return 'unknown' end")()
      -- a player: the window makes a hierarchy, asks, commits
      function player(sFn, v) local h = {} tHier[h] = { tObjs = {}, tDel = {}, tChunks = {}, tTerOps = {} } track[sFn](track, h, { e = R }, v) local r = COMMITTED(tHier[h]) commit(h) return r end
      function recv(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end bRemote = true local r = H.TRAINS(a) bRemote = false return r end
      function take() local r = table.concat(OUT, "\\n") OUT = {} return r end""".replace('local nOff, HOOK, SEND, HAND = ...', 'local nOff, HOOK, SEND, HAND = OFF, A1, A2, A3') if L.globals().__setitem__('OFF', off) is None and L.globals().__setitem__('A1', hook) is None and L.globals().__setitem__('A2', send) is None and L.globals().__setitem__('A3', hand) is None else '')
    return L.globals()
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
a, b = game(100), game(900)
r = a.player('SetNumTrains', 5); m = a.take()
check('the number of trains is told, once, by the place of the ride', r is None and m == 'TRAINS|N|1.00,2.00,3.00|5', (r, m))
r = b.recv(m); check('... and set in the other game, in one change', r == 'OK|TRAINS|N' and b.N == 5 and b.COMMITS == 1, (r, b.N)); check('... which tells nothing back', b.take() == '')
b.player('SetPoweredTrainsSpeed', 7.25); r = a.recv(b.take()); check('the speed, the other way', r == 'OK|TRAINS|S' and a.S == 7.25, (r, a.S))
c = a.CALLS
bad = [a.recv(x) for x in ('TRAINS|N|1.00,2.00,3.00|7', 'TRAINS|N|1.00,2.00,3.00|0', 'TRAINS|S|1.00,2.00,3.00|99', 'TRAINS|S|1.00,2.00,3.00|nan', 'TRAINS|X|1.00,2.00,3.00|2', 'TRAINS|N|9.00,2.00,3.00|2', 'TRAINS|N|1.00,2.00,3.00|', 'TRAINS')]
check('a wrong value, an unknown ride: refused, nothing reaches the game', all(x.startswith('REFUSED') for x in bad) and a.CALLS == c, bad)
a.REFUSE = True; check('the game refuses the change: said so (the zoo is then sent)', a.recv('TRAINS|N|1.00,2.00,3.00|2') == 'REFUSED|TRAINS|N')
check('the messages go on to the third player, and a refusal sends the zoo', 'TRAINS = true' in src and 'a[2] == "TRAINS" then uncovered(' in src)
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
