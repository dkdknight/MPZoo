"""The animals of the exhibits between a host and two guests (dev/exhibit.lua, driftsync.lua, animalsync.lua, setsync.lua), the game made up: what one
zoo has and another has not is made or taken away there, nobody loads.   python exhibit_test.py"""
import os, sys
from lupa.lua53 import LuaRuntime
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
G = [LuaRuntime() for _ in range(3)]
for k, L in enumerate(G):
    L.globals().DEV, L.globals().ME = os.path.join(HERE, 'dev') + '/', k
    L.execute(r'''
local mt = {} local function any() return setmetatable({}, mt) end
mt.__index = function(t, k) if type(k) ~= "string" then return nil end local v = any() rawset(t, k, v) return v end mt.__call = function() return nil end
NOW, OUT, LOG, LOADS, TOLD, ENT, UID = 100, {}, {}, 0, {}, 1000 * (ME + 1), 0
EX = { [11 + ME] = { key = "1,0,1#3.1", ter = 8, room = 9, a = {} }, [21 + ME] = { key = "9,0,9#3.1", ter = 16, room = 9, a = {} } }   -- the entities differ from game to game
STORE, CASH, DEAD = {}, 1000, {}
local TER = { frog = 8, gila = 16, ants = 8 }
local function find(uid) for x, e in pairs(EX) do for i, a in ipairs(e.a) do if a.uid == uid then return a, x, i end end end end
local function byEnt(id) for x, e in pairs(EX) do for i, a in ipairs(e.a) do if a.e == id then return a, x, i end end end end
function put(x, uid, sp, sex, name) ENT = ENT + 1 local t = EX[x] t.a[#t.a + 1] = { uid = uid, e = ENT, sp = sp, sex = sex, name = name or "", con = false, born = 0 } return ENT end
local W = any()
W0 = W
W.animalsDataHelpers = { GetAllAnimalEntities = function() return {} end }
W.animals = setmetatable({ GetDeadAnimalGUIDsForUI = function() return {} end }, mt)
W.facilities = setmetatable({ GetAllExhibitEntityIDs = function() local r = {} for x in pairs(EX) do r[#r + 1] = x end table.sort(r) return r end }, mt)
W.money = { GetCash = function() return CASH end, SetCash = function(_, v) CASH = v end, GetConservationCredits = function() return 0 end, SetConservationCredits = function() end }
W.transform = { CalculateWorldPosition = function(_, e) local x, z = EX[e].key:match("^(%d+),0,(%d+)") x, z = tonumber(x), tonumber(z) return { GetX = function() return x end, GetY = function() return 0 end, GetZ = function() return z end } end }
local function strict(e) assert(EX[e], "not an exhibit") return EX[e] end
W.exhibits = setmetatable({
  GetAnimalsInExhibit = function(_, x) local r = {} for i, a in ipairs(strict(x).a) do r[i] = { nEntityID = a.e, sSpecies = a.sp, nGender = a.sex, nAgeInMonths = 0, bUsingContraceptive = a.con } end return r end,
  GetSpeciesCountsInExhibit = function() return {} end,
  ExhibitAnimalEntityIDToUID = function(_, e) local a = byEnt(e) return a and (a.born > NOW - 0.1 and "" or a.uid) or "" end,
  ExhibitAnimalUIDToEntityID = function(_, u) local a = find(u) return a and a.e end,
  GetAnimalDatabaseEntries = function() return { { sSpecies = "frog" }, { sSpecies = "gila" }, { sSpecies = "ants" } } end,
  GetExhibitTerrainType = function(_, x) return strict(x).ter end,
  ExhibitTerrainTypeSupportsSpecies = function(_, t, sp) return TER[sp] == t end,
  GetVacantRestingPointCount = function(_, x) return strict(x).room - #strict(x).a end,
  AddAnimalToExhibit = function(_, x, sp, b) if strict(x).room <= #EX[x].a then return 0 end UID = UID + 1 local e = put(x, "u" .. ME .. UID, sp, b and 0 or 1, "Rolled") byEnt(e).born = NOW return e end,
  AddColonyAnimalToExhibit = function(_, x, sp) UID = UID + 1 local e = put(x, "u" .. ME .. UID, sp, 2, "") byEnt(e).born = NOW return e end,
  TryDestroyExhibitAnimalEntity = function(_, u) local a, x, i = find(u) if a then table.remove(EX[x].a, i) DEAD[u] = true end return true end,
  AnimalDataExists = function(_, u) return find(u) ~= nil or STORE[u] ~= nil or DEAD[u] == true end,
  IsAnimalUIDAlive = function(_, u) assert(find(u) or STORE[u] or DEAD[u], "CRASH: unknown animal") return not DEAD[u] end,
  GetExhibitAnimalName = function(_, e) return byEnt(e).name end,
  SetExhibitAnimalName = function(_, e, s) byEnt(e).name = s end,
  SetExhibitAnimalNameUsingUID = function(_, u, s) assert(find(u), "CRASH: unknown animal").name = s end,
  SetExhibitAnimalUsingContraceptive = function(_, e, b) byEnt(e).con = b end,
  SetExhibitAnimalUsingContraceptiveUsingUID = function(_, u, b) assert(find(u), "CRASH: unknown animal").con = b end,
  SellAnimalFromExhibit = function(_, e) local a, x, i = byEnt(e) assert(a, "CRASH") table.remove(EX[x].a, i) DEAD[a.uid] = true CASH = CASH + 10 end,
  AttemptToSendToTradeCentre = function(_, u) local a, x, i = find(u) assert(a, "CRASH: not here") table.remove(EX[x].a, i) STORE[u] = a return true end,
  TeleportExhibitAnimal = function(_, x, u) local a, f, i = find(u) if a then table.remove(EX[f].a, i) else a = STORE[u] STORE[u] = nil end assert(a, "CRASH: nobody") table.insert(strict(x).a, a) end,
}, mt)
api = any() api.world = { GetWorldAPIs = function() return W end } api.time = { GetTotalTimeUnscaled = function() return NOW end, GetTotalTime = function() return NOW end }
api.task = { Spawn = function() return 1 end, YieldFrame = function() return false end } api.entity = { HaveRequestsCompleted = function() return true end }
local V = {} V.__index = V V.new = function(_, x, y, z) return setmetatable({}, V) end package.preload["Vector3"] = function() return V end
local real = require require = function(s) if s == "Vector3" then return real(s) end return any() end
MPZ = { tTasks = {}, log = function(s) LOG[#LOG + 1] = s end, sCoopPeer = ME > 0 and "host" or nil, Coop = { H = {}, HD = {}, N = { send = function(s) OUT[#OUT + 1] = s return true end }, tInject = {} },
  Lobby = { Announce = function(_, s) TOLD[#TOLD + 1] = s end }, Link = { sRole = ME > 0 and "guest" or "host", tNew = {}, Took = function() end, Auto = function() LOADS = LOADS + 1 end, Resync = function() LOADS = LOADS + 1 end } }
local function run(f) local h = assert(io.open(DEV .. f, "rb")) local s = h:read("a") h:close() return assert(load(s, f))() end
run("animalsync.lua") run("setsync.lua") run("exhibit.lua") run("driftsync.lua")
local function split(s) local t = {} for x in (s .. "|"):gmatch("(.-)|") do t[#t + 1] = x end return t end
function hear(s) local a = split(s) if not MPZ.Coop.H[a[1]] then return "" end
  local co = coroutine.create(function() return MPZ.Coop.H[a[1]](a) or "" end)
  for _ = 1, 500 do local ok, r = coroutine.resume(co) if not ok then error(r) end if coroutine.status(co) == "dead" then return r end NOW = NOW + 0.02 end error("no end") end
function mine() local x = MPZ.Exhibit.List and MPZ.Exhibit.List() local h = 0 local r = {} for g, a in pairs(x) do r[#r + 1] = g .. ":" .. EX[a.x].key:sub(1, 1) .. ":" .. a.sp .. ":" .. math.floor(a.sex) .. ":" .. byEnt2(a.e) end table.sort(r) return table.concat(r, " ") end
byEnt2 = function(e) local a = byEnt(e) return a.name:gsub("[|~;]", " ") .. (a.con and "+" or "") end
function tick(s) MPZ.Drift.tMine = { parts = "1/1", animals = "0/0", staff = "0/0", zones = "0/0", exhibits = MPZ.Exhibit.Summary(function(s) return s end) }
  if ME == 0 then OUT[#OUT + 1] = "DRIFT|" .. MPZ.Drift.Read() .. "|1" elseif MPZ.Link.tGive then MPZ.Drift.GiveTick() end MPZ.SetSync.Flush(true) end''')
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)))
ANSWERS = ('EXA', 'DRIFTA', 'NEWB', 'WHERE', 'TWINA')
LOSE = []
def out(k):
    r = list(G[k].globals().OUT.values()); G[k].execute('OUT = {}'); return r
def bus():
    """every message to everybody it concerns, the host passing on the actions of a guest, until nobody has anything to say"""
    for _ in range(50):
        q = [(k, s) for k in range(3) for s in out(k)]
        if not q: return
        for k, s in q:
            if k == 0: [G[j].globals().hear(s) for j in (1, 2)]; continue
            r = G[0].globals().hear(s)
            if s.startswith(('ANIMAL|', 'SET|')) and r.startswith('OK'): G[3 - k].globals().hear(s)
            if r.split('|')[0] in ANSWERS and s.split('|')[0] not in LOSE: G[k].globals().hear(r)
    raise SystemExit('the messages never end')
def rounds(m=9):
    for _ in range(m):
        for L in G: L.execute('NOW = NOW + 10 tick()')
        bus()
Z = lambda: [L.eval('mine()') for L in G]
same = lambda: len(set(Z())) == 1
quiet = lambda: all(L.eval('LOADS') == 0 and L.eval('#TOLD') == 0 for L in G)
for k, L in enumerate(G): L.execute('put(%d, "h1", "frog", 0, "Kermit") put(%d, "h2", "frog", 1, "Fifi")' % (11 + k, 11 + k))
rounds(6); check('three equal zoos: nothing is made or taken away', same() and all(L.eval('MPZ.Exhibit.nMade + MPZ.Exhibit.nGone') == 0 for L in G), Z())
G[0].execute('put(11, "h3", "frog", 1, "Ba~by|1;") put(21, "h4", "gila", 0, "Gil") put(11, "h5", "ants", 2, "") for _, a in ipairs(EX[21].a) do a.con = true end')
rounds(); check('born or brought at the host: made at both guests, with its sex, name and contraceptive', same() and 'h4:9:gila:0:Gil+' in Z()[1] and 'h5:1:ants:2:' in Z()[1], Z())
check('... nobody loads or is told', quiet())
rounds(20); check('... once only', [L.eval('MPZ.Exhibit.nMade') for L in G] == [0, 3, 3], [L.eval('MPZ.Exhibit.nMade') for L in G])
G[0].execute('W0.exhibits:TryDestroyExhibitAnimalEntity("h1") W0.exhibits:TryDestroyExhibitAnimalEntity("h4")')
rounds(); check('dead at the host: gone at both guests', same() and 'h1' not in Z()[1] and 'h4' not in Z()[2], Z())
# actions on an animal that has another UID in each game
u = G[1].eval('(MPZ.Exhibit.Here("h3"))'); check('the copy has a UID of its own', u != 'h3' and u != G[2].eval('(MPZ.Exhibit.Here("h3"))'), u)
G[1].execute('W0.exhibits:SetExhibitAnimalNameUsingUID("%s", "Zoe") W0.exhibits:SetExhibitAnimalUsingContraceptive(W0.exhibits:ExhibitAnimalUIDToEntityID("%s"), true) MPZ.SetSync.Flush(true)' % (u, u)); bus()
check('a guest names its copy: named in every game', same() and all('h3:1:frog:1:Zoe+' in z for z in Z()), Z())
G[2].execute('W0.exhibits:TeleportExhibitAnimal(13, (MPZ.Exhibit.Here("h3"))) W0.exhibits:AttemptToSendToTradeCentre((MPZ.Exhibit.Here("h3"))) MPZ.SetSync.Flush(true)'); bus()
check('a guest puts its copy in storage: in storage in every game', same() and 'h3' not in Z()[0] and all(L.eval('next(STORE) ~= nil') for L in G), Z())
rounds(8)
G[1].execute('W0.exhibits:TeleportExhibitAnimal(12, next(STORE)) MPZ.SetSync.Flush(true)'); bus()
check('... another one places it again: placed in every game', same() and all('h3:1:frog:1:Zoe+' in z for z in Z()) and all(L.eval('next(STORE) == nil') for L in G), Z())
rounds(8); check('... and it stays', same() and 'h3' in Z()[0], Z())
G[1].execute('W0.exhibits:SellAnimalFromExhibit(W0.exhibits:ExhibitAnimalUIDToEntityID((MPZ.Exhibit.Here("h3"))))'); bus()
check('a guest sells its copy: sold in every game', same() and 'h3' not in Z()[0], Z())
# a guest's own
G[1].execute('MPZ.Link.tNew = { mine1 = true, mine2 = true } put(12, "mine1", "frog", 1, "Anya") put(22, "mine2", "gila", 1, "Lola")')
rounds(3); check('a guest\'s new ones are not taken away before the host knows them', 'mine1' in Z()[1] and 'mine2' in Z()[1], Z())
check('... they are told one by one', G[1].eval('MPZ.Drift.Give(MPZ.Link.tNew, { mine1 = true, mine2 = true }, -300, 0)') is True)
LOSE[:] = ['NEWA']; rounds(3); LOSE[:] = []; rounds(12)
check('... made at the host and at the third player, once though the answer was lost', same() and 'Anya' in Z()[0] and 'Lola' in Z()[2] and G[0].eval('MPZ.Exhibit.nMade') == 2, Z())
check('... the guest keeps its own, and pays once', G[1].eval('EX[12].a[#EX[12].a].uid') == 'mine1' and G[0].eval('CASH') == 1000 + 10 - 300 and quiet(), (G[1].eval('EX[12].a[#EX[12].a].uid'), G[0].eval('CASH')))
G[2].execute('W0.exhibits:SetExhibitAnimalNameUsingUID((MPZ.Exhibit.Here("u01")), "Best") MPZ.SetSync.Flush(true)'); bus(); check('... a name given by the third player reaches all', same() and Z()[1].count('Best') == 1, Z())
G[2].execute('put(23, "odd", "gila", 0, "Stray")'); rounds(30); check('one nobody told about: the host gets it, it is never taken away', same() and 'Stray' in Z()[0], Z())
for k, L in enumerate(G): L.execute('put(%d, "own%d", "gila", 0, "Twin%d")' % (21 + k, k, k))
rounds(12); check('the same one made by each game for itself: one name, none made', same() and Z()[1].count('own0') == 1 and Z()[1].count('Twin0') == 1, Z())
# no room
G[1].execute('EX[12].room = #EX[12].a'); G[0].execute('put(11, "h9", "frog", 0, "Late")')
rounds(8); check('no resting point left at a guest: not made yet, no load', 'h9' not in Z()[1] and 'h9' in Z()[2] and G[1].eval('LOADS') == 0, Z())
rounds(10); check('... the player is told once', G[1].eval('#TOLD') == 1 and G[1].eval('LOADS') == 0, G[1].eval('#TOLD'))
G[1].execute('EX[12].room = 20'); rounds(70); check('... made once there is', same(), Z())
# in passing
G[0].execute('MPZ.Exhibit.List2 = MPZ.Exhibit.List MPZ.Exhibit.List = function() local t = MPZ.Exhibit.List2() t.h2 = nil return t, false end'); rounds(8)
check('a list the host could not finish takes nothing away', 'h2' in Z()[1], Z()); G[0].execute('MPZ.Exhibit.List = MPZ.Exhibit.List2'); rounds(8)
check('an animal of the exhibits is never the reason for a whole zoo', all(L.eval('LOADS') == 0 and L.eval('not MPZ.Link.bHandoffPending') for L in G) and same(), Z())
G[1].execute('MPZ.bNoExhibitTwins = true'); check('switched off: a new one goes with the whole zoo, as before', G[1].eval('MPZ.Drift.Give({ zz = true }, { zz = true })') is False)
print('%d / %d' % (ok, n)); sys.exit(ok != n)
