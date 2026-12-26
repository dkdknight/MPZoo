"""Checks of the part of driftsync.lua that compares where things stand, without the game: the host's sums, the piece by piece look, the places
built on. Run: python where_test.py"""
import os, sys
from lupa.lua53 import LuaRuntime
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); SRC = open(os.path.join(HERE, 'dev', 'driftsync.lua'), encoding='utf8').read()
MOCK = r"""NOW, SENT, ASKED, DIFF, PARTS, PICT = 0, {}, 0, {}, {}, "p"
local function V(x, y, z) return { GetX = function() return x end, GetY = function() return y end, GetZ = function() return z end } end
local any any = function() return setmetatable({}, { __index = function(_, k) return function() return {} end end }) end
local W = setmetatable({ placement = { GetPartResourceName = function(_, id) return PARTS[id] and PARTS[id][1] end, HasCommittedData = function(_, id) return PARTS[id][5] ~= "hand" end },
  scenery_puppets = { PlacementIDToEntityID = function(_, id) return id end },
  transform = { CalculateWorldPosition = function(_, id) local p = PARTS[id] return p[2] and V(p[2], p[3], p[4]) end } }, { __index = function() return any() end })
api = { world = { GetWorldAPIs = function() return W end }, time = { GetTotalTimeUnscaled = function() return NOW end, GetTotalTime = function() return NOW end },
  undo = { IsBusy = function() return false end }, task = { Spawn = function(f) TASKS[#TASKS + 1] = coroutine.create(f) return 1 end, YieldFrame = function() coroutine.yield() return false end } }
TASKS = {}
MPZ = { log = function() end, sCoopPeer = PEER, tTasks = {}, Coop = { H = {}, tStats = { nSent = 0, nRecv = 0 }, HD = { volPrint = function(s) return PICT end }, N = { send = function(s) SENT[#SENT + 1] = s end } },
  Link = { sRole = PEER and "guest" or "host", Resync = function() ASKED = ASKED + 1 end, Auto = function(s) ASKED = ASKED + 1 if s:find("^parts") then FORPARTS = (FORPARTS or 0) + 1 end end, Differs = function(k, s) DIFF[#DIFF + 1] = k .. " " .. s end } }
function frame() NOW = NOW + 0.1 for _, c in ipairs(TASKS) do if coroutine.status(c) ~= "dead" then local ok, e = coroutine.resume(c) if not ok then error(e) end end end end
function recv(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end local h = MPZ.Coop.H[a[1]] return h and h(a) end
"""
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)), flush=True)
class Pair:
    def __init__(self, a, b):
        self.L = []
        for peer, p in ((None, a), ('host', b)):
            L = LuaRuntime(); L.globals().PEER = peer; L.execute(MOCK)
            for i, q in enumerate(p): L.eval('function(i, s, x, y, z) PARTS[i] = { s, x, y, z } end')(i + 1, *q)
            L.execute(SRC); self.L.append(L)
        self.H, self.G = self.L; self.all = []
    def play(self, sec, each=None):
        for i in range(int(sec * 10)):
            for L in self.L: L.execute('frame()')
            for a, b in ((self.H, self.G), (self.G, self.H)):
                out = list(a.globals().SENT.values()); a.execute('SENT = {}')
                for m in out:
                    self.all.append(m); r = b.globals().recv(m)
                    if m.startswith('SAMEQ'): r = None
                    if r and not r.startswith(('OK|', 'REFUSED|')): self.all.append(r); a.globals().recv(r)
            if each and i % 10 == 0: each(i // 10)
Z = [('tree', i * 3.3 + .1, 0.0, i * 1.7) for i in range(60)] + [('bench', i * 2.0, 0.5, 9.0) for i in range(30)] + [('ball', 5.0, 0.0, 5.0)]
p = Pair(Z, list(reversed(Z))); p.play(400); check('the same zoo, numbered otherwise: nothing asked', p.G.globals().ASKED == 0 and any(m.startswith('WHERE|') for m in p.all))
p = Pair(Z, [(s, x + .02 * (-1) ** i, y, z + .015) for i, (s, x, y, z) in enumerate(Z)]); p.play(600); check('roundings: looked at, nothing asked', p.G.globals().ASKED == 0, p.G.globals().ASKED)
k = sum(m.startswith('WHEREQ') for m in p.all); p.play(600); check('... and not looked at again', sum(m.startswith('WHEREQ') for m in p.all) == k, k)
Y = list(Z); Y[7] = ('tree', 80.0, 0.0, 80.0); p = Pair(Z, Y); p.play(90); m = [x for x in p.all if x.startswith('WHEREF|')]; check('one part of 91 that stands elsewhere: that one is asked for, not the zoo', len(m) == 1 and m[0].endswith('|8~tree') and p.G.globals().ASKED == 0, m)
p.play(400); check('... the host can not: told after two tries', p.G.globals().ASKED == 1 and sum(x.startswith('WHEREF|') for x in p.all) == 2, p.G.globals().ASKED)
p = Pair(Z, Y); p.G.execute('MPZ.bNoPartFix = true'); p.play(150); check('switched off (MPZ.bNoPartFix): the zoo is asked for', p.G.globals().ASKED == 1, p.G.globals().ASKED)
p = Pair(Z, Y); p.G.execute('api.undo.IsPreviewingChangeList = function() return HAND end HAND = true'); p.play(300); check('with something in hand here: nothing asked', not any(x.startswith('WHEREF|') for x in p.all) and p.G.globals().ASKED == 0)
p.G.execute('HAND = false'); p.play(120); check('... once it is put down: asked', any(x.startswith('WHEREF|') for x in p.all))
p = Pair(Z, Y); p.H.execute('MPZ.Coop.tStats.nSent = 0'); p.play(150, lambda s: p.H.execute('MPZ.Coop.tStats.nSent = MPZ.Coop.tStats.nSent + 1') if s % 5 == 0 else None); check('while the others build without a pause: looked at all the same', any(x.startswith('WHEREF|') for x in p.all))
p = Pair(Z, Z); p.play(3000, lambda s: p.G.execute('PARTS[91][2] = %d' % (50 + s))); check('a ball that rolls: at most two loads, then left alone', p.G.globals().ASKED <= 2, p.G.globals().ASKED)
p = Pair(Z, Z); p.H.execute('PARTS[200] = { "tree", 9, 0, 9, "hand" } PARTS[201] = { "group" }'); p.play(300)
check('a part in hand, a group without a place: no difference', p.G.globals().ASKED == 0 and 'PARTSQ' not in p.all, p.G.globals().ASKED)
p = Pair(Z, Z[:-1]); p.G.execute('MPZ.bNoPartFix = true'); p.play(28); told = p.G.globals().MPZ['Drift']['sPartsOdd']; check('a part that is missing: named', told == 'ball missing here 1', told)
p.play(60); n1 = p.G.globals().FORPARTS; T = p.G.globals().MPZ['sPartsTold']; p.G.execute('MPZ.Drift.Uninstall() TASKS = {} NOW = NOW + 1000'); p.G.execute(SRC); p.play(300)
check('... still missing after a load: not asked for again', n1 == 1 and T == told and p.G.globals().FORPARTS == 1, (n1, T, p.G.globals().FORPARTS))
H = Pair(Z, Z); g = H.H
g.execute("MPZ.Coop.HD.touched('PATH|85.4,2.1,-442.5|85.0,2.2,-477.8|b1')"); H.all.clear(); H.play(20)
m = [x for x in H.all if x.startswith('SAMEQ|')]; check('a path laid: looked at once, when nobody builds', len(m) == 1 and '85.400,2.100,-442.500' in m[0] and '85.000,2.200,-477.800' in m[0], m)
no = m[0].split('|')[1]; g.execute("MPZ.Coop.HD.sameBack(1, { 'OK', 'SAMEQ', '%s', 'OTHER', 'x' })" % no); check('once not the same: not enough', len(list(g.globals().DIFF.values())) == 0)
H.all.clear(); H.play(30); m = [x for x in H.all if x.startswith('SAMEQ|')]; check('... looked at again', len(m) == 1, m)
g.execute("MPZ.Coop.HD.sameBack(1, { 'OK', 'SAMEQ', '%s', 'OTHER', 'x' })" % m[0].split('|')[1]); check('twice not the same: that player gets the zoo again', len(list(g.globals().DIFF.values())) == 1)
H.all.clear(); H.play(60); check('nothing new: nothing sent', not any(x.startswith('SAMEQ|') for x in H.all))
g.execute("MPZ.Coop.HD.touched('UNDO|x')"); H.play(20); check('an undo: the last places are looked at again', any(x.startswith('SAMEQ|') for x in H.all))
# what counts as a difference (coop.lua, HPRINT): a path, always; the ground, when it is a hole or a hill
C = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read(); C = C[C.index('H.HPRINT = function(a)'):]; C = C[:C.index('\nend\nend\n') + 5]
L = LuaRuntime(); L.execute("MINE, H, acquire, wait, idle0 = {}, {}, function() end, function() end, nil function volSample() return MINE end\n" + C)
L.execute("function look(s) local co, r = coroutine.create(function() return H.HPRINT({ 'HPRINT', 'p', s }) end) repeat local ok, x = coroutine.resume(co) if not ok then error(x) end r = x until coroutine.status(co) == 'dead' return r end")
def look(mine, theirs):
    L.execute('MINE = {' + ','.join('{ x = 1, z = %d, g = %s%s }' % (i, g, ', y = %s, s = "slab"' % y if y else '') for i, (y, g) in enumerate(mine)) + '}')
    return L.globals().look(' '.join(('%s!1' % y if y else '.') + '@%s' % g for y, g in theirs) + '#slab')
flat = [(None, 2.0)] * 392
check('the same ground: the same', look(flat, flat) == 'OK|HPRINT|0 of 392', look(flat, flat))
r = look(flat, [(None, 2.6)] * 17 + flat[17:]); check('the ground 0.6 m higher at 17 points of 392: written down, no zoo loaded', r.startswith('OK|HPRINT|0 of 392, ground a little different at 17 ['), r)
r = look(flat, [(None, 7.0)] * 17 + flat[17:]); check('a hill that is missing: not the same', r.startswith('REFUSED|HPRINT|17 of 392'), r)
r = look(flat, [(2.2, 2.0)] * 17 + flat[17:]); check('a path that is missing: not the same', r.startswith('REFUSED|HPRINT|17 of 392'), r)
print('%d / %d' % (ok, n)); sys.exit(0 if ok == n else 1)
