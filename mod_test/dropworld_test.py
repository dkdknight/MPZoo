"""The objects of a zoo are destroyed before that zoo is left, without the game. Lua destroys an object some time after the
last reference to it is gone; an object of the game destroyed after its zoo stops the game. Checked with a pretend session
that keeps such objects: they are gone when the zoo is left, and a running session keeps its own.   Run: python dropworld_test.py"""
import os, re, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, 'dev', 'link.lua'), encoding='utf8').read()
m = re.search(r'^M\.DropWorld = function\(\).*?^end$', src, re.M | re.S)
w = re.search(r'^if not MPZ\.fnRequestTransition then.*?^end$', src, re.M | re.S)
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute("""
global = _G  LEFT = false  BEFORE, AFTER = 0, 0
M = { sState = "loading" }
MPZ = { Link = M, log = function() end, bSession = true }
api = { game = { RequestTransition = function() LEFT = true return "ok" end } }
function thing() return setmetatable({}, { __gc = function() if LEFT then AFTER = AFTER + 1 else BEFORE = BEFORE + 1 end end }) end
M.StopSession = function() MPZ.bSession = false end
function session()
  local tLoc = { pt = thing(), cl = { thing() } }   -- held by the functions of the session, as in coop.lua
  local ps = thing()
  MPZ.Coop = { H = { PLACE = function() return tLoc end }, N = { send = function() return 7 end }, tInject = { "x" }, tStats = { nOk = 3 } }
  MPZ.PartSet = { Apply = function() return ps end }
  MPZ.tPrevLeft = { ptReal = thing() }
  MPZ.bSession = true
end
""")
a = re.search(r'^local function zooNow\(\).*?^M\.DropAgain = function\(\).*?^end$', src, re.M | re.S)
L.execute('L = function() end now = function() return NOW end NOW = 10 ZOO = "zoo 1" api.world = { GetActive = function() return "sandbox" end, GetScript = function() return ZOO end }')
if m: L.execute(m.group(0) + '\n' + (a.group(0) if a else ''))
L.execute(w.group(0))
RES = []
def check(n, ok, d=''): RES.append(ok); print('PASS' if ok else 'FAIL', n, d)
g = L.globals()
L.execute('session() RAN = M.DropWorld and M.DropWorld()')
check('a running session keeps its objects', g.BEFORE == 0 and L.eval('MPZ.Coop.H.PLACE ~= nil'), g.BEFORE)
L.execute('R = api.game.RequestTransition("sandbox")')
check('the zoo is left all the same', g.R == 'ok' and g.LEFT)
check('its four objects were destroyed before it was left', g.BEFORE == 4, '%s before' % g.BEFORE)
L.execute('LOBBY = MPZ.Coop.tStats.nOk + #MPZ.Coop.tInject + MPZ.Coop.N.send("x")')
check('what is read between two sessions is still there', g.LOBBY in (10, 11), g.LOBBY)
L.execute('session() collectgarbage() collectgarbage()')
check('none is destroyed once the zoo is gone, when the next session starts', g.AFTER == 0, '%s after' % g.AFTER)
# the zoo left in the very frame that stops the session: a task still holds one of its objects until its next frame
for zoo, want in (('zoo 1', 1), ('zoo 2', 0)):
    L.execute('''M.StopSession() M.DropWorld() LEFT, BEFORE, AFTER, ZOO, MPZ.nTicks = false, 0, 0, "zoo 1", 100
      session() TASK = coroutine.create(function() local o = thing() coroutine.yield() o = nil end) coroutine.resume(TASK)
      M.StopSession() M.LeaveWorld() N0 = BEFORE coroutine.resume(TASK) TASK = nil MPZ.nTicks = 102 R2 = M.DropAgain() MPZ.nTicks = 103 ZOO = "%s" R3 = M.DropAgain()''' % zoo)
    check('left in the frame of the stop, %s: done again three frames later only if the zoo is still there' % ('same zoo' if want else 'another zoo'), g.N0 == 4 and not g.R2 and bool(g.R3) == bool(want) and g.BEFORE == 4 + want, (g.N0, g.R2, g.R3, g.BEFORE))
# a link silent for 45 s is closed, but not when what it sent waits unread behind a row of actions (the zoo was sent again for
# nothing, two PCs, 25/12/2026)
seen = re.search(r'^M\.Seen = function\(n\).*?^end$', src, re.M | re.S).group(0)
dog = re.search(r'^  for k, p in global\.pairs\(M\.tPeers\) do\n    if M\.sState ~= "idle".*?^  end$', src, re.M | re.S).group(0)
L.execute('N = { from = function() return 1 end, close = function() CLOSED = true end } peerLost = function(k) M.tPeers[k] = nil end M.Events = function() end ' + seen +
          '\nWATCH = function() local t = NOW ' + dog + ' end\n'
          'function minute(bRead, bSpeaks) M.sState, M.tPeers, M.tDry, CLOSED, WAIT = "idle", { { tLastRx = NOW } }, NOW, false, 0 for i = 1, 60 do NOW = NOW + 1 if bSpeaks and i % 5 == 0 then WAIT = WAIT + 1 end '
          'if bRead or i == 60 then while WAIT > 0 do WAIT = WAIT - 1 M.Seen(20) end M.Seen(-1) end WATCH() end return CLOSED end')
r = [L.eval('minute(%s, %s)' % x) for x in (('true', 'true'), ('true', 'false'), ('false', 'true'), ('false', 'false'))]
check('a silent link is closed after 45 s, one that speaks is not, one that is not read either until it is', r == [False, True, False, True], r)
L.execute('MPZ.Coop = { tAct = 0 } NOW = 100 M.sState, M.tPeers, M.tDry, CLOSED = "idle", { { tLastRx = 50 } }, 40, false WATCH() R1 = CLOSED NOW = 121 M.tPeers = { { tLastRx = 50 } } WATCH()')
check('an action that has run for two minutes will never end: the link is made again', g.R1 is False and g.CLOSED is True, (g.R1, g.CLOSED))
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
