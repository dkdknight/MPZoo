"""The genes and the age of lookalikes (dev/gene.lua) between a host and two guests, the game and mpzgene.dll made up: who asks, who answers,
what is written where. The library itself is checked by src/mpzgene_test.c.   python gene_test.py"""
import os, sys
from lupa.lua53 import LuaRuntime
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = open(os.path.join(HERE, 'dev', 'gene.lua'), encoding='utf8').read()
WIRE = []; G = {}; NOW = [100.0]; ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)))
def game(k, lib=True):
    L = LuaRuntime(); G[k] = L; g = L.globals(); g.T = lambda: NOW[0]; g.SEND = lambda s: WIRE.append((k, s)); g.LIB = lib
    L.execute(r'''ZOO, BUSY, FINDS, WRITES, LOG = {}, 0, 0, {}, {}   -- entity -> { g, genes (72), age, tail, pat, col }
      local job, out
      package.loadlib = function(p, f) if not LIB then return nil, "not found" end return ({
        mpzg_find = function(s) if BUSY > 0 then return 0 end job, FINDS, BUSY = {}, FINDS + 1, 3 for id, p, c, q in s:gmatch("(%x+),(%x+),(%x+),(%d+);") do job[#job + 1] = { id = tonumber(id, 16), p = p, c = c } end return 1 end,
        mpzg_state = function() if BUSY > 0 then BUSY = BUSY - 1 end return BUSY > 0 and 1 or 2 end,
        mpzg_text = function() out = "" for _, j in ipairs(job) do local a = ZOO[j.id] if a and not a.HIDDEN and j.c == string.format("%08x", (string.unpack("<I4", string.pack("<f", a.rec or a.col)))) then out = out .. string.format("%08x,1,1,%s,%.1f,%s;", j.id, a.genes, a.age, ("00"):rep(60) .. a.tail) else out = out .. string.format("%08x,0,0,,-1.0,;", j.id) end end out = out .. "3350,900" return #out end,
        mpzg_word = function(i) local s = out:sub(i * 8 + 1, i * 8 + 8) return (string.unpack("<i8", s .. ("\0"):rep(8 - #s))) end,
        mpzg_put = function(i, q, age, tail, _, look) local a = ZOO[job[i + 1].id] if not a then return 0 end a.genes, a.age, a.tail, a.rec = q, age, tail, (string.unpack("<f", string.pack("<I4", tonumber(look:sub(9), 16)))) WRITES[#WRITES + 1] = a.g return 101 end })[f] end
      local function list(s) local t = {} for i = 1, 12 do t[i] = ("ABCD"):sub(tonumber(s:sub(i, i)) + 1, tonumber(s:sub(i, i)) + 1) end return t end
      local A = { EntityIDToAnimalGUID = function(_, e) return ZOO[e] and ZOO[e].g end, IsAlive = function() return true end, GetAge = function(_, e) return ZOO[e].age / 3600 end,
        GetAppearancePatternValue = function(_, e) return ZOO[e].pat end, GetAppearanceColourValue = function(_, e) return ZOO[e].col end,
        GetGenes = function(_, e) local s = ZOO[e].genes return { tSize = list(s:sub(1, 12)), tLongevity = list(s:sub(13, 24)), tFertility = list(s:sub(37, 48)), tImmunity = list(s:sub(49, 60)) } end }
      local W = { animals = A, animalsDataHelpers = { AnimalListType_Habitat = 1, GetAllAnimalEntities = function() local r = {} for e in pairs(ZOO) do r[#r + 1] = e end return r end } }
      api = { world = { GetWorldAPIs = function() return W end }, time = { GetTotalTimeUnscaled = function() return T() end }, task = { Spawn = function(f) CO = coroutine.wrap(f) return 1 end, YieldFrame = function() coroutine.yield() end } }
      MPZ = { sBase = "C:/g/", tTasks = {}, tTwin = {}, log = function(s) LOG[#LOG + 1] = s end, Link = {}, Coop = { H = {}, N = { send = function(s) SEND(s) end } } }
      function handle(s) local a = {} for x in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = x end local h = MPZ.Coop.H[a[1]] return h and h(a) end
      function animal(e, g, d, age, col) ZOO[e] = { g = g, genes = (d):rep(72), age = age, tail = (d .. d):rep(12), pat = 0.25, col = col } end''')
    if k: L.execute('MPZ.sCoopPeer = "host"')
    return L
def start(): [L.execute(SRC.replace('return "gene ready"', '')) for L in G.values()]
def frames(m, dt=0.1):
    for _ in range(m):
        NOW[0] += dt
        for L in G.values():
            if L.globals().CO: L.globals().CO()
        while WIRE:
            k, s = WIRE.pop(0)
            for d in ([0] if k else [x for x in G if x]):
                if d not in G: continue
                r = G[d].globals().handle(s)
                if r and not r.startswith(('OK|', 'REFUSED|')): WIRE.append((d, r))
def z(k, e): a = G[k].globals().ZOO[e]; return a.genes[0] + a.tail[0] + ' %.0f' % a.age
for k in (0, 1, 2): game(k)
# the host's meerkat (genes 2), its lookalikes at both guests (genes 0); an animal nobody made a lookalike of
G[0].execute('animal(11, "meer", "2", 13600, 0.1) animal(12, "fox", "1", 5000, 0.3)')
for k in (1, 2): G[k].execute('animal(%d, "loc%d", "0", 10800, 0.1) animal(9, "fox", "1", 5000, 0.3) MPZ.tTwin.loc%d = "meer"' % (20 + k, k, k))
# (the record of a lookalike keeps the colour the game rolled)
for k in (1, 2): G[k].execute('ZOO[%d].rec = 0.9 MPZ.tFirstLook = { loc%d = { 0.25, 0.9 } }' % (20 + k, k))
start(); frames(150)
check('the guests\' lookalikes get the genes, the age and the last twelve of the original', z(1, 21) == z(2, 22) == '22 13600', (z(1, 21), z(2, 22), list(G[1].globals().LOG.values())))
check('... each written once, nothing else touched', list(G[1].globals().WRITES.values()) == ['loc1'] and G[0].eval('#WRITES') == 0 and z(1, 9) == '11 5000')
f = [G[k].globals().FINDS for k in G]; frames(600); check('... and no search after that', [G[k].globals().FINDS for k in G] == f, f)
check('... the record has the colour shown now, so that it is found again', abs(G[1].eval('ZOO[21].rec') - 0.1) < 1e-6 and G[1].eval('MPZ.tFirstLook.loc1 == nil'))
# guest 1 brought an animal of its own: a lookalike at the host, then one at guest 2, made before the host has the right genes
G[1].execute('animal(30, "mine", "3", 7200, 0.7) MPZ.tTwin.mine = "hlook" MPZ.tReal.mine = true'); G[0].execute('animal(31, "hlook", "0", 10800, 0.7) MPZ.Gene.Expect("hlook")')
G[2].execute('animal(32, "loc9", "0", 10800, 0.7) MPZ.tTwin.loc9 = "hlook"'); G[1].execute('MPZ.Gene.Share("hlook")'); frames(500)
check('a guest\'s animal: the host\'s lookalike has its genes, the other guest\'s too', z(0, 31) == '33 7200' and z(2, 32) == '33 7200' and z(1, 30) == '33 7200', (z(0, 31), z(2, 32), z(1, 30)))
check('... the guest\'s own is not written', 'mine' not in list(G[1].globals().WRITES.values()))
# what must not be changed
r = G[0].globals().handle('GENEA|fox~' + '3' * 72 + '~100~' + '03' * 12); frames(50); check('nobody changes an animal of the host\'s that is no lookalike', r == 'OK|GENEA|0' and z(0, 12) == '11 5000', r)
for bad in ('meer~' + '4' * 72 + '~1~' + '03' * 12, 'meer~333~1~' + '03' * 12, 'meer', 'meer~' + '3' * 72 + '~x~zz'): G[1].globals().handle('GENEA|' + bad)
frames(50); check('what makes no sense is left out', z(1, 21) == '22 13600')
# not found: tried some times, then left as it is
G[0].execute('animal(40, "owl", "2", 9000, 0.4)'); G[1].execute('animal(41, "loc5", "0", 10800, 0.4) ZOO[41].HIDDEN = true MPZ.tTwin.loc5 = "owl"'); frames(3000)
nf = G[1].globals().FINDS; frames(3000); check('one that is not found is given up, and keeps its genes', z(1, 41) == '00 10800' and G[1].globals().FINDS - nf <= 4 * 8 and any('given up' in s for s in G[1].globals().LOG.values()), (z(1, 41), G[1].globals().FINDS - nf))
G.clear(); WIRE.clear(); game(0); game(1, False); G[0].execute('animal(11, "meer", "2", 13600, 0.1)'); G[1].execute('animal(21, "loc1", "0", 10800, 0.1) MPZ.tTwin.loc1 = "meer"'); start(); frames(300)
check('without the library: as before', z(1, 21) == '00 10800' and G[1].eval('MPZ.tGeneLib') is False and G[0].globals().FINDS == 0)
print('%d / %d' % (ok, n)); sys.exit(ok != n)
