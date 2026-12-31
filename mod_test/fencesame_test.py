"""Checks of fencesame.lua without the game: the host's sums, the look at what differs, the places the host then tells about.
Run: python fencesame_test.py"""
import os, sys
from lupa.lua53 import LuaRuntime
HERE = os.path.dirname(os.path.abspath(__file__)); SRC = open(os.path.join(HERE, 'dev', 'fencesame.lua'), encoding='utf8').read()
MOCK = r"""NOW, SENT, ASKED, DIFF, PARTS, PICT = 0, {}, 0, {}, {}, "p"
local mt = {} mt.__index = mt
local function V(x, y, z) return setmetatable({ x = x, y = y, z = z }, mt) end
mt.new = function(_, x, y, z) return V(x, y, z) end mt.GetX = function(v) return v.x end mt.GetY = function(v) return v.y end mt.GetZ = function(v) return v.z end
mt.__add = function(a, b) return V(a.x + b.x, a.y + b.y, a.z + b.z) end mt.__div = function(a, n) return V(a.x / n, a.y / n, a.z / n) end
require = function() return mt end
FENCES = {}   -- entity id -> its data: in no list of the game, only found by place
function fence(id, x1, z1, x2, z2, s, h) FENCES[id] = { nEntityID = id, vBasePosStart = V(x1, 0, z1), vBasePosEnd = V(x2, 0, z2), sBoundaryType = s, nWorldHeightStart = h, nWorldHeightEnd = 2 } end
function post(id, x, z) FENCES[id] = { nEntityID = id, vPos = V(x, 0, z) } end
local any any = function() return setmetatable({}, { __index = function(_, k) return function() return {} end end }) end
local function obj(id) return { GetAllData = function() return FENCES[id] end } end
local W = setmetatable({ spatial = { Flag_HabitatBoundary = 1, CylinderQuery = function(_, a, b, r) local t = {} for id, d in pairs(FENCES) do local p = d.vPos or d.vBasePosStart if (p.x - a.x) ^ 2 + (p.z - a.z) ^ 2 < r * r then t[#t + 1] = id end end return t end },
  habitat = { GetHabitats = function() return {} end }, habitatboundary = { GetPanelsConnectedToControlPost = function() return {} end, GetBoundaryObjectFromEntity = function(_, id) if FENCES[id].vPos then return true, nil, obj(id) end return true, obj(id) end }, placement = { GetPartResourceName = function(_, id) return PARTS[id] and PARTS[id][1] end, HasCommittedData = function(_, id) return PARTS[id][5] ~= "hand" end },
  scenery_puppets = { PlacementIDToEntityID = function(_, id) return id end },
  transform = { CalculateWorldPosition = function(_, id) local p = PARTS[id] return p[2] and V(p[2], p[3], p[4]) end } }, { __index = function() return any() end })
api = { world = { GetWorldAPIs = function() return W end }, time = { GetTotalTimeUnscaled = function() return NOW end, GetTotalTime = function() return NOW end },
  undo = { IsBusy = function() return false end }, task = { Spawn = function(f) TASKS[#TASKS + 1] = coroutine.create(f) return 1 end, YieldFrame = function() coroutine.yield() return false end } }
TASKS = {}
MPZ = { log = function() end, sCoopPeer = PEER, tTasks = {}, Drift = { bAuto = true, Ask = function(s) ASKED = ASKED + 1 return not NOTNOW end }, Link = {},
  Coop = { H = {}, N = { send = function(s) SENT[#SENT + 1] = s end }, From = function() return 1 end, FenceAsk = function(k, s) assert(k == 1) TOLD = s ALL = (ALL or 0) + 1 SENT[#SENT + 1] = "FIX|" end } }
function frame() NOW = NOW + 0.1 for _, c in ipairs(TASKS) do if coroutine.status(c) ~= "dead" then local ok, e = coroutine.resume(c) if not ok then error(e) end end end end
function recv(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end local h = MPZ.Coop.H[a[1]] return h and h(a) end
"""
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)), flush=True)
class Pair:
    def __init__(self, a='', b=''):
        self.L = []
        for peer, p in ((None, a), ('host', b)):
            L = LuaRuntime(); L.globals().PEER = peer; L.execute(MOCK)
            L.execute(p)
            L.execute(SRC); self.L.append(L)
        self.H, self.G = self.L; self.all = []; self.cure = None
    def play(self, sec, each=None):
        for i in range(int(sec * 10)):
            for L in self.L: L.execute('frame()')
            for a, b in ((self.H, self.G), (self.G, self.H)):
                out = list(a.globals().SENT.values()); a.execute('SENT = {}')
                for m in out:
                    self.all.append(m); r = b.globals().recv(m)
                    if m == 'FIX|' and self.cure: self.G.execute(self.cure + ' MPZ.FenceSame.nChanged = MPZ.FenceSame.nChanged + 1')
                    if r and not r.startswith(('OK|', 'REFUSED|')): self.all.append(r); a.globals().recv(r)
            if each and i % 10 == 0: each(i // 10)
F = 'fence(501, 500, 300, 504, 300, "Wood", 2) fence(502, 504, 300, 504, 304, "Wood", 3) post(503, -700, 20)'
def fences(name, host, guest, places):
    q = Pair(F + host, F + guest); q.play(120); t = q.H.globals().TOLD
    check(name, (t is None and places is None) or t and places and all(x in t.split(';') for x in places), t); return q
q = fences('the same fences, one drawn the other way round: nothing told', '', ' fence(502, 504, 304, 504, 300, "Wood", 2) FENCES[502].nWorldHeightEnd = 3', None)
check('... the sums alone go over the wire', all(x.startswith('FSUM|') for x in q.all) and q.all, q.all)
fences('roundings: looked at, nothing told', '', ' fence(502, 504.012, 300, 504, 304.02, "Wood", 3)', None)
fences('a free fence missing at the guest: the host tells how it looks there', '', ' FENCES[501] = nil', ['500,0,300', '504,0,300'])
fences('... one too many', '', ' fence(504, 504, 304, 509, 304, "Wood", 2)', ['504,0,304', '509,0,304'])
fences('... of another kind', '', ' FENCES[501].sBoundaryType = "Glass"', ['500,0,300', '504,0,300'])
fences('... higher', '', ' FENCES[502].nWorldHeightStart = 5', ['504,0,300', '504,0,304'])
fences('... ends a hand further on', '', ' fence(502, 504, 300, 504, 304.15, "Wood", 3)', ['504,0,304', '504,0,304.15'])
fences('a post alone', '', ' FENCES[503] = nil', ['-700,0,20'])
q = Pair(F, F + ' FENCES[501] = nil'); q.cure = 'fence(501, 500, 300, 504, 300, "Wood", 2)'; q.play(600); check('put right: told once, the zoo is never asked for', q.H.globals().ALL == 1 and q.G.globals().ASKED == 0, (q.H.globals().ALL, q.G.globals().ASKED))
q = Pair(F, F + ' FENCES[501].nWorldHeightEnd = 2.13'); q.H.execute('FENCES[501].nWorldHeightEnd = 2.12'); q.play(300); check('a height a centimetre off, across a rounding: no difference', q.H.globals().TOLD is None and q.G.globals().ASKED == 0, q.H.globals().TOLD)
q = Pair(F, F + ' FENCES[501] = nil'); q.play(500); check('told twice and nothing to change here: the zoo is not asked for', q.H.globals().ALL == 2 and q.G.globals().ASKED == 0, (q.H.globals().ALL, q.G.globals().ASKED))
q = Pair(F, F + ' FENCES[501] = nil'); q.G.execute('MPZ.bFrozen = true'); q.play(100); check('nothing is looked at while the zoo is in the background', not q.H.globals().TOLD); q.G.execute('MPZ.bFrozen = nil'); q.play(100); check('... but after it', q.H.globals().TOLD is not None)
q = Pair(F, F + ' FENCES[501] = nil'); q.cure = 'local x = 0'; q.play(500); check('it does not help: told twice, then the zoo is asked for, once', q.H.globals().ALL == 2 and q.G.globals().ASKED == 1, (q.H.globals().ALL, q.G.globals().ASKED))
q = Pair(F, F + ' FENCES[501] = nil'); q.G.execute('api.undo.IsPreviewingChangeList = function() return HAND end HAND = true'); q.play(200); a = q.H.globals().TOLD; q.G.execute('HAND = false'); q.play(120); check('with a fence in hand: later', a is None and q.H.globals().TOLD is not None, a)
q = Pair(F, F); k = [0]
def change(i): k[0] = i; q.H.execute('fence(600, 10, 10, %d, 10, "Wood", 2)' % (12 + i)); q.G.execute('fence(600, 10, 10, %d, 10, "Wood", 2)' % (12 + max(0, i - 2)))
q.play(200, change); check('while somebody builds, and the other has it a moment later: nothing told', q.H.globals().TOLD is None, q.H.globals().TOLD)
q = Pair(F, F + ' FENCES[501] = nil MPZ.bNoFenceSame = true'); q.play(200); check('switched off: nothing', q.H.globals().TOLD is None)
q = Pair(F, F); q.play(60)
for bad in ('FSUM', 'FSUM|x,y', 'FSUMQ', 'FSUMQ|1.5', 'FSUMQ|99', 'FSUMA|1|x', 'FSUMA|1|x|1,a,b,c|z', 'FSUMF|1|x|1|y', 'FSUMF', 'FSUMN|x', 'FSUMN'):
    for L in q.L: L.globals().recv(bad)
check('damaged messages: without effect', q.H.globals().TOLD is None and q.G.globals().ASKED == 0)
q.H.execute('MPZ.FenceSame.Uninstall()'); check('session stopped: nothing left', q.H.eval('MPZ.FenceSame == nil and MPZ.Coop.H.FSUM == nil'))
print('%d / %d' % (ok, n)); sys.exit(0 if ok == n else 1)
