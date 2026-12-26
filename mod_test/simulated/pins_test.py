"""Species pinned to a habitat (dev/setsync.lua), without the game: a pin that a game lost comes back, one a player took away stays away.
Run: python pins_test.py"""
import os, sys
from lupa.lua53 import LuaRuntime
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); SRC = open(os.path.join(HERE, 'dev', 'setsync.lua'), encoding='utf8').read()
MOCK = r"""local nOff = OFF
NOW, OUT, PIN, HABS, LOGS = 0, {}, {}, { nOff + 1, nOff + 2 }, {}
local function vec(x) return { GetX = function() return x end, GetY = function() return 0 end, GetZ = function() return 5 end } end
local any any = function() return setmetatable({}, { __index = function(_, k) if k:find("^Get") then return function() return {} end end return nil end }) end
function make()
  TASKS = {}
  W = setmetatable({ transform = { CalculateWorldPosition = function(_, e) return vec(e - nOff) end }, habitat = setmetatable({ GetHabitats = function() return HABS end,
    IsSpeciesPinnedInHabitat = function(_, e, s) return PIN[(e - nOff) .. s] == true end,
    SetHabitatSpeciesPinnedStatus = function(_, e, s, b) assert(e > nOff) if not DEAF then PIN[(e - nOff) .. s] = b or nil end NSET = (NSET or 0) + 1 end }, getmetatable(any())) }, { __index = function(t, k) local v = any() rawset(t, k, v) return v end })
end
make()
api = { world = { GetWorldAPIs = function() return W end }, time = { GetTotalTimeUnscaled = function() return NOW end, GetTotalTime = function() return NOW end },
  database = { GetPreparedStatementInstance = function(a) return a end, BindComplete = function() end, Step = function() end, GetAllResults = function(a) return a == "Animals" and { { "sHare" }, { "sBear" } } or { { "KOI" } } end },
  task = { Spawn = function(f) TASKS[#TASKS + 1] = coroutine.create(f) return 1 end, YieldFrame = function() coroutine.yield() return false end } }
MPZ = { log = function(s) LOGS[#LOGS + 1] = s end, sCoopPeer = PEER, tTasks = {}, Coop = { H = {}, N = { send = function(s) OUT[#OUT + 1] = s return #s end } } }
function frame() NOW = NOW + 0.1 for _, c in ipairs(TASKS) do if coroutine.status(c) ~= "dead" then local ok, e = coroutine.resume(c) if not ok then error(e) end end end end
function recv(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end local h = MPZ.Coop.H[a[1]] return h and h(a) end
function pin(n, s, b) W.habitat:SetHabitatSpeciesPinnedStatus(nOff + n, s, b) end
function pins() local r = {} for k in pairs(PIN) do r[#r + 1] = k end table.sort(r) return table.concat(r, " ") end
"""
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)), flush=True)
def game(off, peer=None):
    L = LuaRuntime(); L.globals().OFF = off; L.globals().PEER = peer; L.execute(MOCK); L.execute(SRC); return L
H, G = game(100), game(900, 'host')
def play(sec, lost=False):
    for _ in range(int(sec * 10)):
        for L in (H, G): L.execute('frame()')
        for a, b in ((H, G), (G, H)):
            out = list(a.globals().OUT.values()); a.execute('OUT = {}')
            for m in out:
                if not (lost and m.startswith('SET|')): b.globals().recv(m)
def both(): return H.globals().pins(), G.globals().pins()
def load(L):   # the session starts again on a zoo just loaded
    L.execute('make() MPZ.SetSync = nil MPZ.nSetGen = MPZ.nSetGen + 1'); L.execute(SRC)
play(10); H.execute('pin(1, "sHare", true)'); play(1); check('a pin of the host is there at once for the guest', both() == ('1sHare', '1sHare'), both())
G.execute('pin(2, "koi", true)'); play(1); check('a pin of a guest too', both() == ('1sHare 2koi',) * 2, both())
play(20); G.execute('PIN = {}'); load(G); play(40); check('pins a guest lost in a load come back', both() == ('1sHare 2koi',) * 2, both())
H.execute('PIN = {}'); load(H); G.execute('PIN = {}'); load(G); play(40); check('pins everybody lost in a load come back', both() == ('1sHare 2koi',) * 2, both())
G.execute('pin(1, "sHare", false)'); play(60); check('a pin taken away by a guest stays away', both() == ('2koi',) * 2, both())
load(H); load(G); play(40); check('... after a load too', both() == ('2koi',) * 2, both())
H.execute('pin(2, "sBear", true)'); play(2, True); play(60); check('a pin whose message was lost arrives', both() == ('2koi 2sBear',) * 2, both())
for i in range(9): H.execute('pin(1, "sBear", %s)' % ('true' if i % 2 == 0 else 'false')); play(.3)
play(40); check('clicked nine times in a row: the last click counts', both() == ('1sBear 2koi 2sBear',) * 2, both())
H.execute('table.remove(HABS, 1) PIN["1sBear"] = nil'); play(3); G.execute('table.remove(HABS, 1) PIN["1sBear"] = nil'); play(40); check('a habitat that is gone: nothing asked of the game', both() == ('2koi 2sBear',) * 2, both())
G.execute('PIN = {} DEAF = true NSET = 0'); play(300); check('a game that will not have it: at most three tries for each', 0 < G.globals().NSET <= 6, G.globals().NSET)
H.execute('MPZ.tPins = nil PIN = {}'); load(H); G.execute('DEAF = nil'); play(60); check('another zoo: no pin of the one before', both() == ('', ''), both())
print('%d / %d' % (ok, n)); sys.exit(0 if ok == n else 1)
