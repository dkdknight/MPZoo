"""What is already gone in this game, without the game: pieces of path of which one is not here, an animal made to die twice, an animal that
is not out any more.      python gone_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []
def read(n): return open(os.path.join(HERE, 'dev', n), encoding='utf8').read().replace('\r\n', '\n')
def cut(s, a, b): i = s.index(a); return s[i:s.index(b, i) + len(b)]
def check(n, c, i=''): RES.append(bool(c)); print('%s %-78s %s' % ('PASS' if c else 'FAIL', n, '' if c else i), flush=True)
# pieces of path demolished by another player
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('''H, HERE, DONE = {}, { a = 11, b = 12 }, {}
pv = function(s) return s end L = function() end
chunkAt = function(v) if v == "far" then return 13, 0.8 end return HERE[v], HERE[v] and 0.01 end
volHier = function() return { CreateCompositeObject = function() return { Destroy = function() DONE[#DONE + 1] = "x" end } end,
  AddVolumeChunkToCompositeObject = function(_, _, id) DONE[#DONE + 1] = id end, EndVolumeModificationsBlock = function() end } end
commitVol = function() return true, "" end''')
L.execute(cut(read('coop.lua'), 'H.DELCHUNK = function(a)', '\nend\n'))
def chunk(s): L.execute('DONE = {}'); r = L.eval('function(s) return H.DELCHUNK({ "DELCHUNK", s }) end')(s); return r, list(L.eval('DONE').values())
r = chunk('a;b'); check('pieces of path that are all here: demolished', r[0].startswith('OK|DELCHUNK|2') and r[1] == [11, 12, 'x'], r)
r = chunk('a;gone;b;far'); check('one is not here, one is another: the others are demolished all the same', r[0].startswith('OK|DELCHUNK|2') and r[1] == [11, 12, 'x'], r)
r = chunk('a;a'); check('the same piece named twice: once', r[1] == [11, 'x'], r)
r = chunk('gone'); check('none is here: nothing done, no zoo asked for', r == ('OK|DELCHUNK|0|already gone', []), r)
# an animal dead in the zoo of the host, that this game still counts among the living
D = lupa.LuaRuntime(unpack_returned_tuples=True); s = read('driftsync.lua')
D.execute('''KILLED, ASKED, LIVE = {}, 0, { g1 = 1, g2 = 2 } M = { tBad = {}, bAuto = true } MPZ = { Coop = { H = {} }, log = function() end } L = function() end
A = { GetDeadAnimalGUIDsForUI = function() return {} end, EntityIDToAnimalGUID = function(_, id) return "g" .. id end, KillAnimal = function(_, id) KILLED[#KILLED + 1] = id end, RemoveAnimal = function() error("removed") end }
W = { animalsDataHelpers = { GetAllAnimalEntities = function() return LIVE end } } ask = function() ASKED = ASKED + 1 end''')
i = s.index('MPZ.Coop.H.DRIFTA = function'); g = s.rindex('local function guids', 0, i) if 'local function guids' in s[:i] else None
code = cut(s, 'local function deadSet()', '\nend\n') + (cut(s[g:], 'local function guids', '\nend\n') if g is not None else '') + cut(s, 'local function sharing()', 'end\n') + cut(s, 'MPZ.Coop.H.DRIFTA = function', '\nend\n')
D.execute(code)
def drift(): return D.eval('function() return MPZ.Coop.H.DRIFTA({ "DRIFTA", "g1", "g2" }) end')()
for _ in range(6): drift()
k = list(D.eval('KILLED').values()); check('an animal this game does not count as dead: not made to die for ever', k and set(k) == {2} and len(k) <= 2, k); check('... and no zoo asked for', D.eval('ASKED') == 0)
# the emergency capture asked by another player
a = read('animalsync.lua'); b = cut(a, 'if sFn == "EmergencyCaptureAnimal" then', '\n  end\n')
E = lupa.LuaRuntime(unpack_returned_tuples=True)
E.execute('function cap(alive, out, boxed, bad) local sFn, sGuid, x = "EmergencyCaptureAnimal", "7", 1 local A = { IsAlive = function() if bad then error("x") end return alive end, IsEscaped = function() return out end, IsAnimalBoxed = function() return boxed end } ' + b + ' return "asked" end')
f = E.globals().cap
check('the capture of an animal that is out: asked', f(True, True, False) == 'asked')
check('... dead, back in its habitat, or in its box already: not asked, not refused', all(str(f(*x)).startswith('OK|') for x in ((False, True, False), (True, False, False), (True, True, True), (True, True, False, True))))
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
