"""Three players send animals to habitats they choose by name (dev/setsync.lua, dev/animalsync.lua), the game closed: every game must call a habitat
the same, and each animal must reach the habitat its player chose, in every game.   python habitats_test.py"""
import os, sys
from lupa.lua53 import LuaRuntime
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
rd = lambda f: open(os.path.join(HERE, 'dev', f), encoding='utf8').read()
src = open(os.path.join(HERE, 'simulated', 'pins_test.py'), encoding='utf8').read()
i = src.index('MOCK = r"""') + 11
MOCK = src[i:src.index('"""', i)] + r'''   -- (the same little game as pins_test.py)
HOME, NAME, COUNT = {}, {}, 0
ANIMALS = { hare = true, meerkat = true, koala = true }
HABS = {}
function build(x) COUNT = COUNT + 1 local e = nOff + x HABS[#HABS + 1] = e NAME[e] = "Habitat " .. COUNT end   -- (each game counts for itself)
api.ui2 = { GetEntityName = function(e) return NAME[e] end, SetEntityName = function(e, s) assert(NAME[e]) NAME[e] = s end }
W.animalsDataHelpers = { GetAllAnimalEntities = function() local r = {} for g in pairs(ANIMALS) do r[#r + 1] = "e" .. nOff .. g end return r end }
W.animals = { EntityIDToAnimalGUID = function(_, e) return (e:gsub("^e%d+", "")) end, ClaimBoxing = function() return true end,
  AttemptRequestToTransportAnimalToTarget = function(_, e, h, n) assert(NAME[h], "no such habitat") HOME[(e:gsub("^e%d+", ""))] = h - nOff return true end }
W.exhibits, W.facilities = {}, { GetAllExhibitEntityIDs = function() return {} end }
package.preload["Vector3"] = function() return {} end
function byName(s) for _, h in ipairs(HABS) do if NAME[h] == s then return h end end end
function sendTo(g, s) local h = byName(s) assert(h, "no " .. s) W.animals:AttemptRequestToTransportAnimalToTarget("e" .. nOff .. g, h, 1) return h - nOff end
function names() local r = {} for _, h in ipairs(HABS) do r[#r + 1] = (h - nOff) .. "=" .. NAME[h] end table.sort(r) return table.concat(r, " ") end
function homes() local r = {} for g, h in pairs(HOME) do r[#r + 1] = g .. "=" .. h end table.sort(r) return table.concat(r, " ") end
'''
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)), flush=True)
def game(off, peer=None):
    L = LuaRuntime(); L.globals().OFF = off; L.globals().PEER = peer; L.execute(MOCK); L.execute(rd('setsync.lua')); L.execute(rd('animalsync.lua')); return L
H, A, B = G = [game(1000), game(5000, 'host'), game(9000, 'host')]
def play(sec):
    for _ in range(int(sec * 10)):
        for L in G: L.execute('frame()')
        for L in G:
            out = list(L.globals().OUT.values()); L.execute('OUT = {}')
            for m in out:
                if L is H: [x.globals().recv(m) for x in (A, B)]
                else:
                    H.globals().recv(m)
                    if m.startswith(('SET|', 'ANIMAL|')): (B if L is A else A).globals().recv(m)
all_ = lambda f: [L.eval(f + '()') for L in G]
same = lambda t: len(set(t)) == 1
# four habitats built in a different order in each game
for L, order in zip(G, ((10, 20, 30, 40), (40, 10, 20, 30), (20, 40, 10, 30))): [L.globals().build(x) for x in order]
check('to begin with, each game names them its own way', not same(all_('names')), all_('names'))
play(10); check('every player reads the same names, the host\'s', same(all_('names')) and all_('names')[0] == '10=Habitat 1 20=Habitat 2 30=Habitat 3 40=Habitat 4', all_('names'))
a, b = A.eval('sendTo("hare", "Habitat 1")'), B.eval('sendTo("meerkat", "Habitat 4")'); play(1)
check('two players send to two habitats at the same time: each arrives in the right one, in every game', (a, b) == (10, 40) and same(all_('homes')) and all_('homes')[0] == 'hare=10 meerkat=40', (a, b, all_('homes')))
c = H.eval('sendTo("koala", "Habitat 3")'); A.eval('sendTo("hare", "Habitat 2")'); play(1); check('the host too, and an animal moved again', all_('homes') == ['hare=20 koala=30 meerkat=40'] * 3, all_('homes'))
check('the name read by the player is in the log', any('hare is sent to Habitat 1 ' in s for s in A.globals().LOGS.values()))
A.execute('api.ui2.SetEntityName(byName("Habitat 1"), "Hares; 50% = |fun|")'); play(1); w = A.eval('names()'); play(60)
check('a name typed by a guest stays, in every game', same(all_('names')) and '10=Hares' in all_('names')[0], (w, all_('names')))
H.execute('api.ui2.SetEntityName(byName("Habitat 2"), "A=b;c%|d")'); play(40); check('a name typed by the host', same(all_('names')), all_('names'))
for L in (B, H, A): L.globals().build(50)
B.execute('NAME[9050] = "Habitat 9"'); play(5); check('a habitat built later has one name', same(all_('names')), all_('names'))
A.execute('TOOK = "" W.animals.AttemptRequestToTransportAnimalToTarget = W.animals.AttemptRequestToTransportAnimalToTarget MPZ.Link = { Took = function(g, b) TOOK = TOOK .. g .. tostring(b) .. " " end }')
A.eval('sendTo("hare", "Habitat 3")'); play(1); check('the animals this player sends are followed until they are home, those of the others are not', A.globals().TOOK == 'haretrue ', A.globals().TOOK)
print('%d / %d' % (ok, n)); sys.exit(ok != n)
