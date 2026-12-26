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
  local w = thing()
  MPZ.SetSync = { Key = function() return w end } MPZ.tCoopCb = { bcl = function() return w end }
  MPZ.Drift = { tAsk = { 1 }, Read = function() return w end }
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
check('its five objects were destroyed before it was left', g.BEFORE == 5, '%s before' % g.BEFORE)
L.execute('LOBBY = MPZ.Coop.tStats.nOk + #MPZ.Coop.tInject + MPZ.Coop.N.send("x")')
check('what is read between two sessions is still there', g.LOBBY in (10, 11), g.LOBBY)
L.execute('session() collectgarbage() collectgarbage()')
check('none is destroyed once the zoo is gone, when the next session starts', g.AFTER == 0, '%s after' % g.AFTER)
# the zoo left in the very frame that stops the session: a task still holds one of its objects until its next frame
for zoo, want in (('zoo 1', 1), ('zoo 2', 0)):
    L.execute('''M.StopSession() M.DropWorld() LEFT, BEFORE, AFTER, ZOO, MPZ.nTicks = false, 0, 0, "zoo 1", 100
      session() TASK = coroutine.create(function() local o = thing() coroutine.yield() o = nil end) coroutine.resume(TASK)
      M.StopSession() M.LeaveWorld() N0 = BEFORE coroutine.resume(TASK) TASK = nil MPZ.nTicks = 102 R2 = M.DropAgain() MPZ.nTicks = 103 ZOO = "%s" R3 = M.DropAgain()''' % zoo)
    check('left in the frame of the stop, %s: done again three frames later only if the zoo is still there' % ('same zoo' if want else 'another zoo'), g.N0 == 5 and not g.R2 and bool(g.R3) == bool(want) and g.BEFORE == 5 + want, (g.N0, g.R2, g.R3, g.BEFORE))
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
