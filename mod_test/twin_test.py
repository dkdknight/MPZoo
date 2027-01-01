"""The host's new animals made in a guest's game without a load (twin.lua, driftsync.lua): two simulated games and a simulated library. No game.
  python twin_test.py"""
import os, sys, lupa.lua53 as lupa
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []
def check(n, c, i=''): RES.append(bool(c)); print('%s %-92s %s' % ('PASS' if c else 'FAIL', n, '' if c else str(i)[:400]), flush=True)
def read(f): return open(os.path.join(HERE, 'dev', f), encoding='utf8').read()
MOCK = r'''
local nOff = ...
local ts = tostring tostring = function(v) if math.type(v) == 'float' then return string.format('%.7g', v) end return ts(v) end   -- (as the game does: 7 digits, a value is not found again by them)
LOG, OUT, NOW, TASKS, nSeq = {}, {}, 100, {}, 0
AN = {}      -- entity -> { g = guid of this game, sSpecies, nG, bAdult, h, x, y, z, col, pat, sName, sGenes, nAge, bStore, bBox }
local V = {} V.__index = V
function V:GetX() return self.x end function V:GetY() return self.y end function V:GetZ() return self.z end
package.preload["Vector3"] = function() return { new = function(_, x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end } end
package.preload["Quaternion"] = function() return { Identity = 1 } end
package.preload["TransformQ"] = function() return { FromOrPos = function(q, v) return v end } end
EX, EXDEAD = {}, {}
EXADD = function(sp, sex, sName, nWait, uid) nSeq = nSeq + 1 EX[nOff + nSeq] = { sp = sp, sex = sex, sName = sName, con = false, nWait = nWait or 0, uid = uid or ('uid-' .. (nOff + nSeq)), sGenes = tostring(nSeq % 4):rep(72), nAge = 5, nEnd = 7200, col = nSeq / 100, pat = nSeq / 200 } return nOff + nSeq end
local function an(e) return AN[e] or error("THE GAME STOPS: no animal " .. tostring(e)) end
ADD = function(t) nSeq = nSeq + 1 local e = nOff + nSeq t.g = t.g or ("%08x-0000-0000-0000-%012x"):format(e, e) AN[e] = t return e end
local A = { CurrentLocationType_Habitat = 1, CurrentLocationType_TradeCentre = 2, CurrentLocationType_Quarantine = 3, CurrentLocationType_VetSurgery = 4, CurrentLocationType_BeingCarried = 5,
  GetCurrentLocationType = function(_, e) local x = an(e) return x.nLoc or x.bStore and 2 or 1 end, EntityIDToAnimalGUID = function(_, e) return an(e).g end, AnimalGUIDToEntityID = function(_, g) for e, x in pairs(AN) do if x.g == g then return e end end end, IsAlive = function(_, e) return not an(e).bDead end, IsAnimalBoxed = function(_, e) return an(e).bBox or false end, IsEscaped = function() return false end,
  GetAssignedHabitatEntityID = function(_, e) return an(e).h end, GetAnimalVisual = function(_, e) an(e) return e end, GetGender = function(_, e) return an(e).nG end, GetAgeStatus = function(_, e) return an(e).bAdult and 1 or 0 end,
  GetSpecies = function(_, e) return an(e).sSpecies end, GetAppearanceColourValue = function(_, e) return an(e).col end, GetAppearancePatternValue = function(_, e) return an(e).pat end, GetName = function(_, e) return an(e).sName end,
  SetName = function(_, e, s) an(e).sName = s end, SetAppearanceColourValue = function(_, e, v) an(e).col = v end, SetAppearancePatternValue = function(_, e, v) an(e).pat = v end,
  GetSpeciesPlacementOptions = function(_, s) if s ~= "Lion" and s ~= "Boar" and s ~= "Rudd_Common" then error("no species") end return true, false end, GetAge = function(_, e) return an(e).nAge / 3600 end,
  GetGenes = function(_, e) if not AN[e] then STOPPED = true end local s, r = an(e).sGenes, {} for i, k in ipairs({ "tSize", "tLongevity", "x", "tFertility", "tImmunity" }) do r[k] = {} for j = 1, 12 do r[k][j] = ("ABCD"):sub(s:byte((i - 1) * 12 + j) - 47, s:byte((i - 1) * 12 + j) - 47) end end return r end,
  GetDeadAnimalGUIDsForUI = function() return DEAD or {} end, KillAnimal = function(_, e) an(e).bDead = true DEAD = DEAD or {} DEAD[#DEAD + 1] = an(e).g end, RemoveAnimal = function(_, e) an(e) AN[e] = nil end,
  SetDisableMating = function() end, SetDisableDeath = function() end, SetDisableAgeDeath = function() end, SetEnableEscapes = function() end, SetDisableInfection = function() end, SetDisableInjury = function() end }
local function all(bHab) local r = {} for e, x in pairs(AN) do if not (x.bStore and (bHab or STRICT)) then r[#r + 1] = e end end table.sort(r) return r end
GN = function(s) local r = {} for i, k in ipairs({ "tSize", "tLongevity", "x", "tFertility", "tImmunity" }) do r[k] = {} for j = 1, 12 do r[k][j] = ("ABCD"):sub(s:byte((i - 1) * 12 + j) - 47, s:byte((i - 1) * 12 + j) - 47) end end return r end
HEX = function(...) return (string.pack("<fff", ...):gsub(".", function(c) return string.format("%02x", c:byte()) end)) end
W = { animals = A, habitat = { GetHabitats = function() return { nOff + 900 } end, GetAnimalsInHabitat = function(_, h) local r = {} for e, x in pairs(AN) do if x.h == h then r[#r + 1] = e end end return r end },
  animalsDataHelpers = { AnimalListType_Habitat = 1, GetAllAnimalEntities = function(_, k) return all(k) end },
  transform = { CalculateWorldPosition = function(_, e) local x = an(e) return setmetatable({ x = x.x, y = x.y, z = x.z }, V) end },
  facilities = { CreateAnimalInHabitatAtTransform = function(_, h, nG, nAdult, sSpecies, v) MADE = (MADE or 0) + 1 if BROKEN then return nil end
    if math.type(nG) ~= "integer" or math.type(nAdult) ~= "integer" or h ~= nOff + 900 then error("THE GAME STOPS") end
    return { nEntityID = ADD({ sSpecies = sSpecies, nG = nG, bAdult = nAdult == 1, h = h, x = v.x, y = v.y, z = v.z, col = 0.111, pat = 0.222, sName = "new", sGenes = ("1"):rep(72), nAge = 5 }), completionToken = { 0 } } end,
    GetAllExhibitEntityIDs = function() return { nOff + 800 } end },
  exhibits = { GetMarketAnimalGenes = function(_, u, n) if n ~= 4 then error("THE GAME STOPS") end for _, a in pairs(EX) do if a.uid == u then if a.sex == 2 then error("THE GAME STOPS") end return GN(a.sGenes) end end error("THE GAME STOPS") end,
    GetExhibitAnimalData = function(_, e) local a = EX[e] or error("THE GAME STOPS") return { AgeInSeconds = a.nAge, DeathAgeInYears = a.nEnd / 3600 } end, GetExhibitAnimalColourValue = function(_, e) return (EX[e] or error("THE GAME STOPS")).col end,
    GetAnimalsInExhibit = function(_, x) if x ~= nOff + 800 then error("THE GAME STOPS") end local r = {} for e, a in pairs(EX) do if not a.bStore then r[#r + 1] = { nEntityID = e, sSpecies = a.sp, nGender = a.sex, bUsingContraceptive = a.con } end end return r end,
    ExhibitAnimalEntityIDToUID = function(_, e) local a = EX[e] or error("THE GAME STOPS") if a.nWait > 0 then a.nWait = a.nWait - 1 return "" end return a.uid end, GetExhibitAnimalName = function(_, e) return EX[e].sName end,
    GetSpeciesCountsInExhibit = function() return {} end, GetAnimalDatabaseEntries = function() return { { sSpecies = "Frog" }, { sSpecies = "Ants" } } end, GetExhibitTerrainType = function() return 1 end, IsColonySpecies = function(_, sp) return sp == "Ants", false, false end, ExhibitTerrainTypeSupportsSpecies = function() return true end,
    GetVacantRestingPointCount = function() local n = NREST or 10 for _, a in pairs(EX) do if a.sex ~= 2 then n = n - 1 end end return n end, GetDeadAnimalIDsForUI = function() return EXDEAD end,
    AddAnimalToExhibit = function(_, x, sp, bMale) return EXADD(sp, bMale and 0 or 1, "new", 2) end, AddColonyAnimalToExhibit = function(_, x, sp) return EXADD(sp, 2, "", 1) end,
    SetExhibitAnimalNameUsingUID = function(_, u, s) for _, a in pairs(EX) do if a.uid == u then a.sName = s end end end, SetExhibitAnimalUsingContraceptiveUsingUID = function(_, u, b) for _, a in pairs(EX) do if a.uid == u then a.con = b end end end,
    SetDisableExhibitAnimalDeath = function(_, b) NODEATH = b end, KillAnimal = function(_, e) if NODEATH then return end EXDEAD[#EXDEAD + 1] = EX[e].uid EX[e] = nil end, TryDestroyExhibitAnimalEntity = function(_, u) for e, a in pairs(EX) do if a.uid == u then EX[e] = nil end end return true end,
    SetDisableMating = function() end, SetDisableExhibitAnimalAgeDeath = function() end }, placement = { GetPartResourceName = function() end } }
api = { world = { GetWorldAPIs = function() return W end }, time = { GetTotalTimeUnscaled = function() return NOW end }, entity = { HaveRequestsCompleted = function(t) t[1] = t[1] + 1 return t[1] > 3 end },
  task = { Spawn = function(f) TASKS[#TASKS + 1] = coroutine.create(f) end, YieldFrame = function() coroutine.yield() return false end } }
LIB = { n = 0 }
MPZ = { log = function(s) LOG[#LOG + 1] = s end, tTasks = {}, SetSync = { Key = function(h) return h == nOff + 900 and "1.00,2.00,3.00#10.1" or h == nOff + 800 and "8.00,2.00,3.00#5.1" or nil end, Find = function(s) return s == "1.00,2.00,3.00#10.1" and nOff + 900 or s == "8.00,2.00,3.00#5.1" and nOff + 800 or nil end, tPrev = {} },
  Coop = { H = {}, tStats = {}, From = function() return 1 end, N = { send = function(s) OUT[#OUT + 1] = s end, send_to = function(k, s) OUT[#OUT + 1] = s end } },
  N = { gene_find = function(s) if LIB.busy then return 0 end LIB.s, LIB.t, LIB.at = s, 3, {} for id in s:gmatch("(%x+),%x+,%x+,%d+;") do LIB.at[#LIB.at + 1] = tonumber(id, 16) end LIB.n = LIB.n + 1 return 1 end,
    gene_state = function() if LIB.t > 0 then LIB.t = LIB.t - 1 return 1 end return 2 end,
    gene_text = function() local r = "" for _, e in ipairs(LIB.at) do local x = AN[e] if EX[e] and not LIB.blind then local a = EX[e] if a.sex == 2 or not LIB.s:find(("%08x,ffffffff,%08x,"):format(e, string.unpack("<I4", string.pack("<f", a.col))), 1, true) then error("not as it is") end r = r .. string.format("%08x,1,1,%s,%.1f,%s;", e, a.sGenes, a.nAge, HEX(a.pat, a.nEnd, a.col)) elseif x and not LIB.blind then r = r .. string.format("%08x,1,2,%s,%.1f,%s;", e, x.sGenes, x.nAge, ("0"):rep(120) .. (x.sTail or ("00"):rep(12))) else r = r .. string.format("%08x,0,0,,-1.0,;", e) end end LIB.x = r .. "2000,900" return #LIB.x end,
    gene_word = function(i) local s = LIB.x:sub(i * 8 + 1, i * 8 + 8) return (string.unpack("<i8", s .. ("\0"):rep(8 - #s))) end,
    gene_put = function(i, sG, nAge, sT, nNow, sLook) local y = EX[LIB.at[i + 1]] if y then if math.abs(y.nAge - nNow) > 5 or sLook ~= "" then return 0 end y.sGenes, y.nAge = sG, nAge y.pat, y.nEnd, y.col = string.unpack("<fff", (sT:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end))) return 101 end local x = AN[LIB.at[i + 1]] if not x or math.abs(x.nAge - nNow) > 5 then return 0 end x.sGenes, x.nAge, x.sTail = sG, nAge, sT return 102 end } }
TICK = function(n) for _ = 1, n or 1 do NOW = NOW + 0.1 for _, co in ipairs(TASKS) do if coroutine.status(co) ~= "dead" then local ok, e = coroutine.resume(co) if not ok then error(e) end end end end end
GIVE = function(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end if a[1] == "OK" or a[1] == "REFUSED" then return nil end
  local h = MPZ.Coop.H[a[1]] if not h then return "ERROR|unknown " .. a[1] end local co, ok, r = coroutine.create(function() return h(a) end)
  for _ = 1, 3000 do ok, r = coroutine.resume(co) if coroutine.status(co) == "dead" then break end end if not ok then error(r) end return r end
'''
def game(off, guest):
    L = lupa.LuaRuntime(unpack_returned_tuples=True); L.eval('function(s, n) assert(load(s, "mock"))(n) end')(MOCK, off)
    if guest: L.execute('MPZ.sCoopPeer = "host"')
    L.execute('MPZ.nSess = 1')
    for f in ('twin.lua', 'exhibit.lua', 'driftsync.lua'): L.eval('function(s, f) return assert(load(s, f))() end')(read(f), f)
    L.execute('MPZ.nSess = 2')
    return L
H, G = game(1000, False), game(5000, True); WIRE = []
def pump():
    for _ in range(20):
        moved = False
        for a, b in ((H, G), (G, H)):
            out = list(a.eval('OUT').values()); a.execute('OUT = {}')
            for s in out:
                if s.startswith('DRIFT|'): continue
                moved = True; WIRE.append(s); r = b.eval('GIVE')(s)
                if r and not r.startswith('OK|'): b.eval('function(s) OUT[#OUT + 1] = s end')(r)
        if not moved: return
def lists():   # the guest saw that the lists differ
    G.execute('OUT[#OUT + 1] = "DRIFTQ"'); pump()
def run(n=30):
    for _ in range(n): H.execute('TICK(5)'); G.execute('TICK(5)'); pump()
def named(L): return sorted(L.eval('(function() local r = {} for e, x in pairs(AN) do if not x.bDead then r[#r + 1] = MPZ.GuidOf(e) end end return table.concat(r, " ") end)()').split())
GENES = '0123' * 18
TWOHAB = '''local h1, h2 = %d, %d W.habitat.GetHabitats = function() return { h1, h2 } end
MPZ.SetSync.Key = function(h) return h == h1 and "1.00,2.00,3.00#10.1" or h == h2 and "4.00,2.00,3.00#10.1" or nil end MPZ.SetSync.Find = function(s) return s == "1.00,2.00,3.00#10.1" and h1 or s == "4.00,2.00,3.00#10.1" and h2 or nil end
W.facilities.CreateAnimalInHabitatAtTransform = function(_, h, nG, nAdult, sSpecies, v) MADE = (MADE or 0) + 1
  return { nEntityID = ADD({ sSpecies = sSpecies, nG = nG, bAdult = nAdult == 1, h = h, x = v.x, y = v.y, z = v.z, col = 0.111, pat = 0.222, sName = "new", sGenes = ("1"):rep(72), nAge = 5 }), completionToken = { 0 } } end'''
for L in (H, G): L.execute('ADD({ g = "old-1", sSpecies = "Lion", nG = 0, bAdult = true, h = %d, x = 5, y = 1, z = 5, col = 0.5, pat = 0.25, sName = "Leo", sGenes = "%s", nAge = 9000 })' % (1900 if L is H else 5900, GENES))
G.execute('ASK = {} MPZ.Link = { sRole = "guest", Resync = function(s) ASK[#ASK + 1] = s end }')
def birth(g, **k): H.execute('BABY = ADD({ g = "%s", sSpecies = "Lion", nG = 1, bAdult = false, h = 1900, x = 7, y = 1.5, z = 8, col = 0.968855679, pat = 0.710686743, sName = "Cub, one", sGenes = "%s", nAge = 60, sTail = "0102030405060708090a0b0c" })' % (g, GENES[::-1]))
birth('host-cub'); lists()
check('une naissance chez l\'hote : l\'invite fabrique l\'animal, sous le nom de l\'hote', named(G) == named(H) == ['host-cub', 'old-1'], (named(H), named(G)))
x = G.eval('(function() for e, x in pairs(AN) do if MPZ.GuidOf(e) == "host-cub" then return x.sSpecies .. x.nG .. tostring(x.bAdult) .. x.x .. " " .. x.z .. " " .. x.col .. " " .. x.pat .. " " .. x.sName .. " " .. x.g end end end)()')
check('... meme espece, sexe, age, place, couleurs et nom ; un autre numero dans son jeu', x.startswith('Lion1false7.0 8.0 0.968855679 0.710686743 Cub  one 0000'), x)
check('... sans demander le zoo', G.eval('#ASK') == 0)
run(); s = G.eval('(function() for e, x in pairs(AN) do if MPZ.GuidOf(e) == "host-cub" then return x.sGenes .. " " .. math.floor(x.nAge) .. " " .. tostring(x.sTail) end end end)()').split()
check('... puis ses genes et son age', s[0] == GENES[::-1] and 60 <= int(s[1]) <= 80 and s[2] == '0102030405060708090a0b0c', s)
import struct; k = ','.join('%08x' % struct.unpack('<I', struct.pack('<f', v))[0] for v in (0.710686743, 0.968855679)); check('... cherche chez l\'hote par la valeur exacte de ses couleurs', ',' + k + ',' in str(H.eval('LIB.s')), (H.eval('LIB.s'), k))
n = len([w for w in WIRE if w.startswith('GENEQ')]); run(); check('... demandes une seule fois', len([w for w in WIRE if w.startswith('GENEQ')]) == n == 1, n)
lists(); check('les listes sont pareilles : rien de plus n\'est fabrique', G.eval('MADE') == 1, G.eval('MADE'))
H.execute('W.animals:KillAnimal(BABY)'); lists(); check('mort chez l\'hote : le jumeau meurt chez l\'invite', named(G) == ['old-1'], named(G))
birth('sold-1'); lists(); H.execute('AN[BABY] = nil'); birth('host-2'); lists()
check('vendu chez l\'hote pendant qu\'un autre nait : l\'un part, l\'autre arrive', named(G) == named(H) == ['host-2', 'old-1'], (named(H), named(G)))
H.execute('ADD({ g = "stored", sSpecies = "Boar", nG = 0, bAdult = true, bStore = true, col = 1, pat = 1, sName = "S", sGenes = "%s", nAge = 1 })' % GENES)
for _ in range(12): lists()
check('un animal garde au centre d\'echange de l\'hote : attendu, le zoo n\'est pas demande', G.eval('#ASK') == 0 and 'stored' not in named(G), (named(G), G.eval('#ASK')))
n0 = G.eval('NOW')
for _ in range(20): G.execute('NOW = NOW + 61'); lists()
check('... garde vingt minutes : toujours pas de zoo demande', G.eval('#ASK') == 0 and 'stored' not in named(G), G.eval('#ASK'))
n = len([w for w in WIRE if w.startswith('TWINQ')]); lists(); lists(); check('... redemande a chaque liste, sans rien compter contre lui', len([w for w in WIRE if w.startswith('TWINQ')]) == n + 2 and G.eval('#ASK') == 0, n)
H.execute('for i = 1, 40 do ADD({ g = "store-" .. i, sSpecies = "Boar", nG = 0, bAdult = true, bStore = true, col = 1, pat = 1, sName = "S", sGenes = "%s", nAge = 1 }) end' % GENES); G.execute('OUT = {}'); w0 = len(WIRE)
for _ in range(9): G.execute('NOW = NOW + 20'); lists()
said = {g for w in WIRE[w0:] if w.startswith('TWINQ|') for g in w[6:].split(',')}; check('quarante animaux en reserve : chacun a son tour', len([g for g in said if g.startswith('store-')]) == 40, len(said))
birth('host-4'); lists(); check('... et un petit passe devant eux', 'host-4' in named(G), named(G))
H.execute('for e, x in pairs(AN) do if x.g:match("^store%-") or x.g == "host-4" then AN[e] = nil end end'); lists(); G.execute('ASK = {}')
birth('host-3'); lists(); check('... un petit ne pendant ce temps arrive tout de suite', 'host-3' in named(G), named(G))
H.execute('for e, x in pairs(AN) do if x.g == "stored" then x.nLoc, x.bStore, x.h, x.x, x.y, x.z, x.bBox = 1, nil, 1900, 3, 0, 3, true end end')
for _ in range(12): G.execute('NOW = NOW + 61'); lists()
check('dans son habitat mais encore en caisse, douze minutes : attendu, le zoo n\'est pas demande', G.eval('#ASK') == 0 and 'stored' not in named(G), G.eval('#ASK'))
H.execute('for e, x in pairs(AN) do if x.g == "stored" then x.bBox, x.bStore, x.h = nil, true, nil end end')
H.execute('for e, x in pairs(AN) do if x.g == "stored" then x.nLoc = 1 end end')
for _ in range(7): G.execute('NOW = NOW + 61'); lists()
check('un animal qu\'on ne sait pas decrire et qui n\'est pas en reserve : le zoo est demande au bout de cinq minutes, comme avant', G.eval('#ASK') >= 1, G.eval('#ASK')); G.execute('ASK = {} NOW = %r' % n0); G.execute('MPZ.Twin.tKept, MPZ.Twin.tStored, MPZ.Twin.tTry = {}, {}, {} MPZ.Drift.tAsk = {}')
H.execute('for e, x in pairs(AN) do if x.g == "stored" then x.nLoc, x.bStore, x.h, x.x, x.y, x.z = nil, nil, 1900, 3, 0, 3 end end'); lists(); check('... fabrique une fois dans son habitat', 'stored' in named(G), named(G))
G.execute('BROKEN = true'); birth('no-way')
for _ in range(5): lists()
a = G.eval('#ASK'); lists(); lists(); check('le jeu refuse de le fabriquer six fois de suite : le zoo est demande, comme avant', a == 0 and G.eval('#ASK') >= 1, (a, G.eval('#ASK')))
G.execute('BROKEN = nil MADE = 0')
bad = [G.eval('GIVE')('TWINA|' + s + '|') for s in ('x', 'g~1.00,2.00,3.00#10.1~1~1~Dragon~1,2,3~1~1~n', 'g~9.00,2.00,3.00#10.1~1~1~Lion~1,2,3~1~1~n', 'g~1.00,2.00,3.00#10.1~1~1~Lion~1,nan,1e99~1~1~n', 'g~1.00,2.00,3.00#10.1~1.5~1~Lion~1,2,3~1~1~n', 'g~1.00,2.00,3.00#10.1~7~1~Lion~1,2,3~1~1~n', 'g~1.00,2.00,3.00#10.1~1~1~Lion~1,2,3~x~1~n', 'g~1.00,2.00,3.00#10.1~1~1~Lion~1,2,3~1e999~1~n')]
check('un message absurde ne fabrique rien et n\'arrete rien', G.eval('MADE') == 0 and all(b == 'OK|TWINA|0' for b in bad), (G.eval('MADE'), bad))
r = G.eval('GIVE')('GENEA|old-1~%s~5~%s' % ('0' * 72, '00' * 12)); run(3); check('les genes d\'un animal qui n\'est pas un jumeau ne sont jamais touches', r == 'OK|GENEA|0' and G.eval('(function() for e, x in pairs(AN) do if x.g == "old-1" then return x.sGenes end end end)()') == GENES, r)
G2 = game(7000, True); G2.execute('LIB.blind = true MPZ.Link = { sRole = "guest", Resync = function() ASK = (ASK or 0) + 1 end }'); G2.eval('GIVE')('TWINA|a-1~1.00,2.00,3.00#10.1~1~1~Lion~1,2,3~0.5~0.5~n|'); G2.eval('GIVE')('GENEA|a-1~%s~5~%s' % ('0' * 72, '00' * 12)); G2.execute('TICK(1500)')
check('la bibliotheque ne le trouve pas : quatre essais, puis le zoo est demande, une fois', G2.eval('LIB.n') == 4 and G2.eval('#MPZ.Twin.tJobs') == 0 and G2.eval('ASK') == 1, (G2.eval('LIB.n'), G2.eval('#MPZ.Twin.tJobs')))
# ---- animals a guest brought from the hub
ALL = "(function() local r = {} for _, e in ipairs(W.animalsDataHelpers:GetAllAnimalEntities(1)) do local x = AN[e] if not x.bDead then r[#r + 1] = MPZ.GuidOf(e) .. x.sName .. x.sSpecies .. x.col end end table.sort(r) return table.concat(r, ' ') end)()"
for L in (H, G): L.execute('CASH, CC = 1000, 50 W.money = { GetCash = function() return CASH end, SetCash = function(_, v) CASH = v end, GetConservationCredits = function() return CC end, SetConservationCredits = function(_, v) CC = v end } AN = {}')
H.execute('PLACING = true MPZ.Link = { IsPlacing = function() return PLACING end }')
G.execute('DONE, FAILED, LATE = 0, 0, 0 MPZ.Link.GiveDone = function() DONE = DONE + 1 end MPZ.Link.GiveFailed = function() FAILED = FAILED + 1 end MPZ.Link.GivePaid = function() LATE = LATE + 1 end')
def st(): return (G.eval('DONE'), G.eval('FAILED'), H.eval('CASH'), H.eval('CC'))
def bring(names, cash=-300, cc=-7):
    G.execute('BR = {}')
    for i, n in enumerate(names): G.execute('ADD({ g = "%s", sSpecies = "Boar", nG = 0, bAdult = true, h = 5900, x = %d, y = 0, z = 3, col = 0.3, pat = 0.6, sName = "%s", sGenes = "%s", nAge = 7200, sTail = "0102030405060708090a0b0c" }) BR[#BR + 1] = "%s"' % (n, 2 + i, n, GENES, n))
    return G.eval('MPZ.Twin.Give(BR, %d, %d)' % (cash, cc))
ok = bring(['b%d' % i for i in range(1, 8)]); a = G.eval('MPZ.Drift.Sharing()'); G.execute('TICK(60)'); pump(); mid = st(); H.execute('for e, x in pairs(AN) do GQ = MPZ.GuidOf(e) end'); r = H.eval('GIVE')('GENEQ|' + str(H.eval('GQ')))
check('un animal qui attend encore ses genes ne les donne pas a un autre invite, rien n\'est encore paye', str(r).startswith('OK|GENEQ|0') and mid == (0, 0, 1000, 50), (r, mid))
run(60); check('sept animaux ramenes du hub par un invite : l\'hote les fabrique, meme nom partout', ok and a and H.eval(ALL) == G.eval(ALL) and len(H.eval(ALL).split()) == 7, (H.eval(ALL), G.eval(ALL)))
check('... payes une seule fois, et la place est rendue', st() == (1, 0, 700, 43) and not G.eval('MPZ.Drift.Sharing()'), st())
s = str(H.eval('(function() local s = "" for _, x in pairs(AN) do s = s .. x.sGenes .. ":" .. math.floor(x.nAge / 60) .. ":" .. tostring(x.sTail) .. " " end return s end)()')).split()
check('... avec leurs genes et leur age', len(s) == 7 and all(x.startswith(GENES + ':12') and x.endswith(':0102030405060708090a0b0c') for x in s), s[:2])
n = H.eval('MADE'); w = [x for x in WIRE if x.startswith('NEWA|')][-2]; H.eval('GIVE')(w); check('le meme message recu deux fois ne fait rien de plus', H.eval('MADE') == n and H.eval('CASH') == 700, (n, H.eval('MADE'), H.eval('CASH')))
lists(); check('les listes sont pareilles, personne n\'a charge le zoo', named(G) == named(H) and G.eval('MADE') == 0, (named(H), named(G)))
H.execute('BROKEN = true'); nH = len(named(H)); bring(['c1']); run(40); check('l\'hote ne peut pas le faire : rien n\'est paye, le zoo de l\'invite est partage comme avant', st() == (1, 1, 700, 43) and len(named(H)) == nH, st()); H.execute('BROKEN = nil')
def clean(): G.execute('for e, x in pairs(AN) do if x.sName:match("^[c-k]%d") then AN[e] = nil end end')
clean(); H.execute('LIB.blind = true'); bring(['d1', 'd2']); run(200); check('l\'hote ne sait pas leur donner leurs genes : il les retire, rien n\'est paye, partage comme avant', st() == (1, 2, 700, 43) and len(named(H)) == nH, (st(), named(H))); H.execute('LIB.blind = nil')
clean(); G.execute('LIB.blind = true'); bring(['e1']); run(200); check('l\'invite ne sait pas lire leurs genes : l\'hote n\'en sait rien, partage comme avant', st() == (1, 3, 700, 43) and len(named(H)) == nH, (st(), named(H))); G.execute('LIB.blind = nil')
# the host is in the hub: everything it is told waits, and is handled in one go when it is back
clean(); bring(['f1']); KEPT = []
for _ in range(400): G.execute('TICK(10)'); KEPT += list(G.eval('OUT').values()); G.execute('OUT = {}')
KEPT = [x for x in KEPT if x.startswith('NEW')]; check('... l\'hote au hub : l\'invite renonce apres deux minutes', len(KEPT) == 2 and KEPT[1].startswith('NEWX|') and st()[2] == 700, KEPT)
for x in KEPT: r = H.eval('GIVE')(x)
pump(); run(30); check('... de retour, l\'hote fabrique puis retire : rien n\'est paye deux fois, aucun animal en trop', st() == (1, 4, 700, 43) and len(named(H)) == nH, (st(), named(H)))
clean(); PL = H.execute('PLACING = false'); n = H.eval('MADE'); bring(['g1']); run(40); check('un invite dont ce n\'est pas le tour ne fait rien fabriquer', H.eval('MADE') == n and st() == (1, 5, 700, 43), st()); H.execute('PLACING = true')
clean(); G.execute('BR = {} for e, x in pairs(AN) do BR[1] = MPZ.GuidOf(e) end'); H.execute('TW = MPZ.Twin.tMade'); n = H.eval('MADE'); G.eval('MPZ.Twin.Give(BR, -1, 0)'); run(40); check('un animal que l\'hote a deja n\'est pas fabrique une deuxieme fois', H.eval('MADE') == n and st() == (2, 5, 699, 43), (n, H.eval('MADE'), st()))
check('un animal qui n\'est pas dans un habitat : pas par ce chemin', G.eval('MPZ.Twin.Give({ "unknown" }, 0, 0)') is False)
n = len(named(H)); r = H.eval('GIVE')('DRIFTA||'); check('un invite ne peut pas faire enlever les animaux de l\'hote', len(named(H)) == n and n > 0 and 'REFUSED' in str(r), (r, n))
n = H.eval('MADE'); X = 'x-%d~1.00,2.00,3.00#10.1~0~1~Boar~1,2,3~0.5~0.5~n'; H.eval('GIVE')('NEWA|77|1|1|0|0|%s|%s' % (';'.join(X % i for i in range(300)), ';'.join('x-%d~%s~5~%s' % (i, GENES, '00' * 12) for i in range(300)))); check('trois cents animaux dans un message : refuse, et rien ne reste', len(named(H)) == nH, len(named(H)))
G.execute('OUT = {}')
# ---- the moment the exchange starts (link.lua): an animal listed in its habitat, still in its crate
src = read('link.lua'); src = src[src.index('M.Direct = function(g)'):src.index('M.IsPlacing = function')]
G.execute('''AW = { SENT = {}, SAID = {} }
AW.M = { sRole = "guest", sHostMode = "Sandbox" }
AW.go = function(src) local M = AW.M
  assert(load("local M, global, now, L, send, announce, placingGuids, placedGuids = ... " .. src))(M, _G, function() return NOW end, function(s) AW.SAID[#AW.SAID + 1] = s end, function(s) AW.SENT[#AW.SENT + 1] = s end, function() end, function() return BR end, function() return AW.set end) end
AW.start = function(g) BR = { g } AW.set, AW.GAVE, AW.SENT, AW.SAID = { [g] = true }, 0, {}, {} AW.M.bHandoffPending = nil AW.M.tArrivalWait = { t0 = NOW } end
AW.tick = function(n) for _ = 1, n do NOW = NOW + 1 AW.M.WatchArrivalWait() end end
AW.fGive = MPZ.Twin.Give MPZ.Twin.Give = function() AW.GAVE = AW.GAVE + 1 return true end''')
G.eval('AW.go')(src); clean(); G.execute('AW.nSeq, AW.NOW = nSeq, NOW')
G.execute('''KE = ADD({ g = "k1", sSpecies = "Boar", nG = 0, bAdult = true, h = 5900, x = 2, y = 0, z = 3, col = 0.3, pat = 0.6, sName = "k1", sGenes = "%s", nAge = 7200, bBox = true }) AW.start("k1") AW.tick(20)''' % GENES)
check('un animal dans son enclos mais encore dans sa caisse : attendu, le zoo n\'est pas envoye', G.eval('AW.GAVE') == 0 and not G.eval('AW.M.bHandoffPending') and G.eval('AW.M.tArrivalWait ~= nil') and list(G.eval('AW.SENT').values()) == ['HANDOFF|PLACING'], (G.eval('AW.GAVE'), list(G.eval('AW.SENT').values()), list(G.eval('AW.SAID').values())))
G.execute('AN[KE].bBox = false AW.tick(3)'); check('... sorti de sa caisse : il part seul, une fois', G.eval('AW.GAVE') == 1 and not G.eval('AW.M.bHandoffPending'), G.eval('AW.GAVE'))
G.execute('AN[KE].bBox = true AW.start("k1") AW.tick(1000)'); a = (G.eval('AW.M.tArrivalWait ~= nil and not AW.M.bHandoffPending'), G.eval('AW.GAVE'), list(G.eval('AW.SENT').values()).count('HANDOFF|LATE')); G.execute('AN[KE].bBox = false AW.tick(3)')
check('... jeu en pause, encore dans sa caisse apres un quart d\'heure : attendu, puis donne seul, le zoo ne part pas', a[0] and a[1] == 0 and 10 <= a[2] <= 13 and G.eval('AW.GAVE') == 1 and not G.eval('AW.M.bHandoffPending'), (a, G.eval('AW.GAVE')))
G.execute('AW.start("k1") AW.set = {} AW.tick(900)'); a = G.eval('AW.M.tArrivalWait ~= nil and AW.GAVE == 0'); G.execute('AW.set = { k1 = true } AW.tick(3)'); check('... place apres un quart d\'heure : de meme', a and G.eval('AW.GAVE') == 1 and not G.eval('AW.M.bHandoffPending'), G.eval('AW.GAVE'))
G.execute('AW.start("k1") AW.set = {} AW.tick(1900)'); check('... jamais place en une demi-heure : le zoo est partage comme avant', G.eval('AW.M.tArrivalWait == nil') and G.eval('AW.M.bHandoffPending'), list(G.eval('AW.SAID').values()))
G.execute('AW.M.sRole = "host" AW.start("k1") AW.set = {} AW.tick(400)'); check('l\'hote met plus de cinq minutes a placer le sien : personne ne recharge', G.eval('AW.M.tArrivalWait == nil') and not G.eval('AW.M.bWantSync') and not G.eval('AW.M.bOwed'), list(G.eval('AW.SAID').values()))
G.execute('AW.M.sRole = "guest" AN[KE].bBox = false AW.start("k1") AW.M.tArrivalWait.tKeep = { "k0" } AW.tick(5)')
check('revenu une deuxieme fois du hub : le premier animal, pas encore partage, est attendu avec le nouveau', G.eval('AW.GAVE') == 0 and G.eval('#AW.M.tArrivalWait.tGuids') == 2, G.eval('AW.GAVE'))
G.execute('AW.start("k1") MPZ.Twin.tGive = {} AW.tick(400)'); a = G.eval('AW.M.tArrivalWait ~= nil and AW.GAVE == 0'); G.execute('MPZ.Twin.tGive = nil AW.tick(3)'); check('... un echange deja en cours : le deuxieme attend son tour', a and G.eval('AW.GAVE') == 1, (a, G.eval('AW.GAVE')))
G.execute('AW.M.nHubSpent, AW.M.nHubSpentCc, AW.M.tArrivalWait = -500, -9, {} AW.M.GiveDone(-200, -9)'); check('... le premier paye : reste du ce que la deuxieme visite a coute', G.eval('AW.M.nHubSpent') == -300 and G.eval('AW.M.nHubSpentCc') == 0 and list(G.eval('AW.SENT').values())[-1] == 'HANDOFF|PLACING', G.eval('AW.M.nHubSpent'))
G.execute('AW.M.tArrivalWait = nil AW.M.GiveDone(-300, 0)'); check('... puis plus rien, et la place est rendue', G.eval('AW.M.nHubSpent == nil') and list(G.eval('AW.SENT').values())[-1] == 'HANDOFF|PLACED')
# straight to an exhibit chosen in the hub: the game shows nothing to place
G.execute('AN[KE].bBox = false AW.start("k1") BR = nil AW.M.tArrivalWait = nil AW.M.bHubHold = true AW.M.Direct("k1") AW.M.bHubHold = false AW.M.tArrivalWait = { t0 = NOW } AW.M.Direct(AW.M.tDirect[1].g) AW.M.Direct("k1") AW.n = #AW.M.tArrivalWait.tKeep AW.tick(40)')
check('un animal du hub envoye droit dans son vivarium : donne seul, le zoo ne part pas', G.eval('AW.n') == 1 and G.eval('AW.GAVE') == 1 and not G.eval('AW.M.bHandoffPending'), (G.eval('AW.n'), G.eval('AW.GAVE'), list(G.eval('AW.SAID').values())))
G.execute('AW.start("k1") BR = nil AW.M.tDirect = nil AW.M.tArrivalWait = nil AW.M.Direct("k7")'); check('... un animal change de vivarium sans venir du hub : rien n\'est attendu', G.eval('AW.M.tDirect == nil and AW.M.tArrivalWait == nil'))
G.execute('AW.start("k1") BR = nil AW.M.tBeforeHub = nil AN[KE].bBox = false local e = AN[KE] AN[KE] = nil AW.M.BeforeHub() AN[KE] = e AW.M.tArrivalWait = { t0 = NOW, tBefore = AW.M.tBeforeHub } AW.tick(20)')
check('un animal de la reserve revenu seul dans son enclos : donne seul, le zoo ne part pas', G.eval('AW.GAVE') == 1 and not G.eval('AW.M.bHandoffPending') and G.eval('AW.M.tArrivalWait == nil'), (G.eval('AW.GAVE'), list(G.eval('AW.SAID').values())))
G.execute('AW.start("k1") BR = nil AW.M.BeforeHub() AW.M.tArrivalWait = { t0 = NOW, tBefore = AW.M.tBeforeHub } AW.tick(40)'); check('... rien de nouveau : comme avant', G.eval('AW.GAVE') == 0 and G.eval('AW.M.tArrivalWait == nil'), list(G.eval('AW.SAID').values()))
G.execute('AN[KE] = nil MPZ.Twin.Give = AW.fGive OUT = {} nSeq, NOW = AW.nSeq, AW.NOW')
# a shoal: the game's third gender
H.execute('ADD({ g = "shoal", sSpecies = "Rudd_Common", nG = 2, bAdult = true, h = 1900, x = 9, y = 0, z = 9, col = 0.2, pat = 0.8, sName = "Shoal 1", sGenes = "%s", nAge = 9000, sTail = "0102030405060708090a0b0c" })' % GENES); n = G.eval('#ASK'); lists(); run()
r = G.eval('(function() for _, x in pairs(AN) do if x.sSpecies == "Rudd_Common" then return x.nG .. " " .. x.sName .. " " .. x.sGenes end end end)()')
check('un banc de poissons de l\'hote : fait chez l\'invite avec ses genes, sans recharger', r == '2 Shoal 1 ' + GENES and 'shoal' in named(G) and G.eval('#ASK') == n, (r, G.eval('#ASK') - n))
# ---- the exhibits
def exn(L): return sorted(L.eval('(function() local r = {} for g, a in pairs(MPZ.Exhibit.List()) do r[#r + 1] = g .. ":" .. a.sp .. a.sex .. EX[a.e].sName .. tostring(a.con) end return table.concat(r, " ") end)()').split())
def exs(t=20):
    for L in (H, G): L.execute('NOW = NOW + %d MPZ.Exhibit.Summary(function(s) return s end)' % t)
    G.execute('OUT[#OUT + 1] = "EXQ"'); pump()
def sm(L): return L.eval('MPZ.Exhibit.Summary(function(s) return s end)')
a0 = G.eval('#ASK')
for L in (H, G): L.execute('EXADD("Frog", 0, "Kermit", 0, "u-1") EXADD("Frog", 1, "Rainette", 0, "u-2")')
check('vivariums : pareils au depart', sm(H) == sm(G) and exn(H) == exn(G), (exn(H), exn(G)))
H.execute('EXADD("Frog", 1, "Petite", 0, "u-3") for _, a in pairs(EX) do if a.uid == "u-3" then a.con = true end end EXADD("Ants", 2, "", 0, "u-4")'); exs()
check('une naissance et une colonie chez l\'hote : faites chez l\'invite, meme nom, meme sexe', exn(H) == exn(G) and sm(H) == sm(G) and len(exn(G)) == 4, (exn(H), exn(G)))
H.execute('for e, a in pairs(EX) do if a.uid == "u-3" then W.exhibits:KillAnimal(e) end end for e, a in pairs(EX) do if a.uid == "u-1" then EX[e] = nil end end'); exs()
check('une mort et une vente chez l\'hote : ils partent chez l\'invite, le mort est dans sa liste des morts', exn(H) == exn(G) and G.eval('#EXDEAD') == 1, (exn(H), exn(G), G.eval('#EXDEAD')))
H.execute('EXADD("Frog", 0, "Un", 0, "h-9")'); G.execute('EXADD("Frog", 0, "Autre", 0, "g-9")'); n = G.eval('MPZ.Exhibit.nMade'); exs()
check('le meme animal fait par chaque jeu : il prend le nom de l\'hote, rien n\'est refait', exn(H) == exn(G) and G.eval('MPZ.Exhibit.nMade') == n, (exn(H), exn(G)))
G.execute('EXADD("Frog", 0, "Tout neuf", 0, "g-10") MPZ.Exhibit.Summary(tostring)'); exs(5); b = any('Tout' in x for x in str(G.eval('(function() local s = "" for _, a in pairs(EX) do s = s .. a.sName end return s end)()')).split('\n'))
check('un animal que l\'invite vient de poser n\'est pas enleve aussitot', b); exs(); check('... enleve si l\'hote ne l\'a toujours pas', exn(H) == exn(G), (exn(H), exn(G)))
run(); q = '(function() for g, a in pairs(MPZ.Exhibit.List()) do if g == "h-9" then local x = EX[a.e] return x.sGenes .. string.format(" %.4f %.4f %.0f", x.col, x.pat, x.nEnd) end end end)()'
check('les animaux de vivarium faits chez l\'invite ont les genes, la couleur et la duree de vie de ceux de l\'hote', H.eval(q) == G.eval(q) is not None and G.eval('MPZ.Twin.Pending()') == 0, (H.eval(q), G.eval(q), G.eval('MPZ.Twin.State()')))
r = G.eval('GIVE')('EXA||p|'); check('une liste incomplete n\'enleve rien', len(exn(G)) == len(exn(H)), (r, exn(G)))
G.execute('NREST = 0'); H.execute('EXADD("Frog", 0, "Trop", 0, "h-11")')
for _ in range(6): exs()
check('plus de place dans le vivarium de l\'invite : cinq essais, puis le zoo sera demande', G.eval('MPZ.Exhibit.Failed()') == 1 and G.eval('#ASK') == a0, (G.eval('MPZ.Exhibit.Failed()'), G.eval('#ASK')))
bad = [G.eval('GIVE')(m) for m in ('EXA|x||', 'EXA|a~8.00,2.00,3.00#5.1~Dragon~0~0~n||', 'EXA|a~1.00,2.00,3.00#10.1~Frog~0~0~n||')]; check('un message absurde n\'arrete rien', all(x.startswith('OK|EXA|0') for x in bad), bad)
# ---- those a guest brought from the hub into an exhibit
G.execute('NREST = nil EX = {} DONE, FAILED = 0, 0 MPZ.Exhibit.tTry = {}'); H.execute('EX = {} CASH, CC = 1000, 50 PLACING = true'); a0 = G.eval('#ASK')
def bringx(*t):
    G.execute('BR = {}')
    for i, (sp, sex) in enumerate(t): G.execute('EXADD("%s", %d, "%s", 0, "br-%d") BR[#BR + 1] = "br-%d"' % (sp, sex, 'Nom%d' % i if sex < 2 else '', G.eval('nSeq') + 1, G.eval('nSeq') + 1))
    return G.eval('MPZ.Twin.Give(BR, -200, -9)')
def look(L): return sorted(L.eval('(function() local r = {} for g, a in pairs(MPZ.Exhibit.List()) do local x = EX[a.e] r[#r + 1] = g .. x.sp .. x.sName .. (x.sex == 2 and "" or x.sGenes .. string.format("%.4f %.4f %.0f %.0f", x.col, x.pat, x.nEnd, x.nAge / 20)) end return table.concat(r, "\\n") end)()').split('\n'))
G.execute('nSeq = nSeq + 7'); ok = bringx(('Frog', 0), ('Frog', 1), ('Frog', 1), ('Ants', 2)); run(60)
check('quatre animaux de vivarium ramenes du hub par un invite : l\'hote les a, memes noms, genes, couleurs, ages', ok and look(H) == look(G) and len(look(H)) == 4, (ok, look(H), look(G)))
check('... payes une fois, sans donner son zoo', (G.eval('DONE'), G.eval('FAILED'), H.eval('CASH'), H.eval('CC'), G.eval('#ASK')) == (1, 0, 800, 41, a0), (G.eval('DONE'), G.eval('FAILED'), H.eval('CASH'), H.eval('CC')))
exs(); exs(); check('... et rien n\'est refait ensuite', len(look(H)) == len(look(G)) == 4 and look(H) == look(G), (look(H), look(G)))
H.execute('PLACING = true NREST = 1'); ok = bringx(('Frog', 0), ('Frog', 0)); run(60); check('... pas assez de place chez l\'hote : rien n\'y reste, rien n\'est paye, son zoo est donne comme avant', ok and G.eval('FAILED') == 1 and H.eval('CASH') == 800 and len(look(H)) == 4, (ok, G.eval('FAILED'), H.eval('CASH'), look(H)))
G.execute('BAD = MPZ.Exhibit.Read("x~k~Ants~1~0~")'); H.execute('PLACING, NREST = true, nil'); r = H.eval('(function() local n = 0 for _ in pairs(EX) do n = n + 1 end return n end)()'); G.execute('EX = {} EXADD("Ants", 1, "Faux", 0, "br-x")'); G.eval('MPZ.Twin.Give({ "br-x" }, -200, -9)'); run(60)
check('... une fourmi annoncee femelle (message fabrique) : jamais donnee au jeu', H.eval('(function() local n = 0 for _ in pairs(EX) do n = n + 1 end return n end)()') == r, r)
check('aucun animal inconnu n\'est jamais demande au jeu', not H.eval('STOPPED') and not G.eval('STOPPED'))
# the game keeps "back to its habitat" for the animal bought next (two PCs, 31/12/2026)
LS = open('dev/link.lua', encoding='utf8').read(); k = lupa.LuaRuntime(unpack_returned_tuples=True); k.execute('MPZ, M, global = { log = function() end }, {}, _G PEND, BACK = { 7 }, true PARK = { GetAndClearPendingSendToZooEntityIDs = function() return PEND, BACK end } api = { world = { GetWorldAPIs = function() return { park = PARK } end } }\n' + LS[LS.index('M.WatchReturn = function()'):LS.index('M.WatchArrivals = function()')] + '\nM.WatchReturn() M.WatchReturn() function ask() local t, b = PARK:GetAndClearPendingSendToZooEntityIDs() return #t .. tostring(b) end')
r = [k.eval('ask()')]; k.execute('MPZ.bHubReturn = false PEND = {}'); r.append(k.eval('ask()')); k.execute('PEND = { 7 }'); r += [k.eval('ask()'), k.eval('ask()')]; k.execute('MPZ.bHubReturn = true'); r.append(k.eval('ask()'))
check('un achat apres un retour de reserve : a poser, pas renvoye dans un enclos qu\'il n\'a jamais eu ; un vrai retour reste un retour', r == ['1true', '0true', '1false', '1true', '1true'], r)
# several animals of storage go back at once, fetched one after the other: the first is given, the others are waited for, none is forgotten
def back(late=True):
    k = lupa.LuaRuntime(unpack_returned_tuples=True)
    k.execute('''global = _G NOW, OUT, GIVEN, HERE, STORE, LOGS = 100, {}, {}, {}, { a = true, b = true, c = true }, {}
now = function() return NOW end L = function(s) LOGS[#LOGS + 1] = s end send = function(s) OUT[#OUT + 1] = s end announce = function() end placingGuids = function() end
placedGuids = function() local r = {} for g in pairs(HERE) do r[g] = true end return r end
M = { sRole = "guest", sHostMode = "Sandbox" } PEND, BACK = { "a", "b", "c" }, true
MPZ = { log = L, Exhibit = {}, Twin = { NotYet = function(t) for _, g in ipairs(t) do if not HERE[g] then return g end end end, Give = function(t) GIVEN[#GIVEN + 1] = table.concat(t, "+") return true end } }
W = { animals = { CurrentLocationType_TradeCentre = 2, EntityIDToAnimalGUID = function(_, e) return e end, GetCurrentLocationType = function(_, e) return STORE[e] and 2 or 1 end }, animalsDataHelpers = { GetAllAnimalEntities = function() local r = {} for g in pairs(HERE) do r[#r + 1] = g end return r end }, park = { GetAndClearPendingSendToZooEntityIDs = function() return PEND, BACK end } }
W.animals.IsAlive = function() return true end api = { world = { GetWorldAPIs = function() return W end } }
''' + LS[LS.index('M.WatchReturn = function()'):LS.index('M.WatchArrivals = function()')] + LS[LS.index('local function animalsHere()'):LS.index('-- the host has the animals this guest brought and took')] + '''
M.WatchReturn() W.park:GetAndClearPendingSendToZooEntityIDs() M.tArrivalWait = { t0 = NOW, tBefore = {} }
function GO(n) for i = 1, n do NOW = NOW + 1 M.WatchArrivalWait() end end function OUTOF(g) STORE[g], HERE[g] = nil, true end''')
    return k
k = back(); k.execute('GO(13) OUTOF("b") GO(40) OUTOF("a") GO(5) OUTOF("c") GO(30)'); r = k.eval('table.concat(GIVEN, " ")')
check('trois animaux renvoyes d\'un coup dans leur enclos, sortis l\'un apres l\'autre : tous partages, chacun une fois', r == 'b a c' and k.eval('M.tArrivalWait == nil and not M.bHandoffPending'), (r, k.eval('table.concat(LOGS, " / ")')))
k = back(); k.execute('OUTOF("a") OUTOF("b") OUTOF("c") GO(5)'); r = k.eval('table.concat(GIVEN, " ")'); check('... tous la tout de suite : partages ensemble', r == 'a+b+c' and k.eval('M.tArrivalWait == nil'), r)
k = back(); k.execute('OUTOF("b") GO(400)'); r = k.eval('table.concat(GIVEN, " ")'); check('... deux qu\'aucun soigneur ne peut ramener : l\'autre est partage, eux restent en reserve, le zoo n\'est pas envoye', r == 'b' and k.eval('M.tArrivalWait == nil and not M.bHandoffPending and OUT[#OUT] == "HANDOFF|PLACED"'), (r, k.eval('table.concat(OUT, " ")')))
# placed late, it is in its habitat a while before it is out of its crate: waited for, the zoo was sent to everybody at that moment (two PCs, 31/12/2026)
k = back(); k.execute('MPZ.tHubBack = nil M.tArrivalWait.tGuids = { "z" } CRATE = true local f = MPZ.Twin.NotYet MPZ.Twin.NotYet = function(t) return CRATE and t[1] or f(t) end GO(400) HERE.z = true GO(150)')
r = [k.eval('table.concat(GIVEN, " ")'), k.eval('M.tArrivalWait ~= nil and not M.bHandoffPending')]; k.execute('CRATE = nil GO(5)'); r.append(k.eval('table.concat(GIVEN, " ")'))
check('pose apres sept minutes, encore dans sa caisse : attendu, puis partage seul, le zoo n\'est pas envoye', r == ['', True, 'z'] and k.eval('M.tArrivalWait == nil and not M.bHandoffPending'), (r, k.eval('table.concat(LOGS, " / ")')))
# ---- the same animal taken out of storage in several games (the host's zoo comes to each with what is in its storage)
S = [game(1000, False), game(5000, True), game(8000, True)]; HAB = {0: 1900, 1: 5900, 2: 8900}; SAID = {}
def put(i, g, hab=0, x=2, store=False):
    S[i].execute('for e, a in pairs(AN) do if a.g == "%s" then AN[e] = nil end end LAST = ADD({ g = "%s", sSpecies = "Boar", nG = 0, bAdult = true, h = %d, x = %d, y = 0, z = 3, col = 0.3, pat = 0.6, sName = "%s", sGenes = "%s", nAge = 7200, sTail = "0102030405060708090a0b0c" })' % (g, g, HAB[i] + hab, x, g, GENES))
    if store: S[i].execute('AN[LAST].bStore, AN[LAST].h = true, nil')
for i, L in enumerate(S):
    L.execute(TWOHAB % (HAB[i], HAB[i] + 1))
    L.execute('SAID = 0 CASH, CC = 1000, 50 W.money = { GetCash = function() return CASH end, SetCash = function(_, v) CASH = v end, GetConservationCredits = function() return CC end, SetConservationCredits = function(_, v) CC = v end } MPZ.Lobby = { Announce = function() SAID = SAID + 1 end }')
    L.execute('MPZ.Link = { IsPlacing = function() return true end }' if i == 0 else 'GAVE, BACK, ASK = 0, 0, 0 MPZ.Link = { sRole = "guest", Resync = function() ASK = ASK + 1 end, GiveDone = function() GAVE = GAVE + 1 end, GiveFailed = function() BACK = BACK + 1 end }')
def pump3():
    for _ in range(20):
        moved = False
        for i in (0, 1, 2):
            out = list(S[i].eval('OUT').values()); S[i].execute('OUT = {}')
            for s in out:
                if s.startswith('DRIFT|'): continue
                for j in ((0,) if i else (1, 2)):
                    if i == 0 and s.startswith('NEW') and s.split('|')[1] not in IDS.get(j, ()): continue
                    if s.startswith('NEWA|'): IDS.setdefault(i, set()).add(s.split('|')[1])
                    moved = True; S[j].execute('MPZ.Coop.From = function() return %d end' % i); r = S[j].eval('GIVE')(s)
                    if r and not r.startswith('OK|'): S[j].eval('function(s) OUT[#OUT + 1] = s end')(r)
        if not moved: return
def go(n=60):
    for _ in range(n):
        for L in S: L.execute('TICK(5)')
        pump3()
def same():   # the lists are compared, twice
    for _ in range(2):
        S[0].execute('MPZ.Twin.OneEach()')
        for i in (1, 2): S[i].execute('OUT[#OUT + 1] = "DRIFTQ"'); pump3()
        go(12)
WHERE = '(function() local r = {} for e, a in pairs(AN) do if not a.bStore then r[#r + 1] = a.sName .. "@" .. (a.h %% 100) .. "=" .. MPZ.GuidOf(e) end end table.sort(r) return table.concat(r, " ") end)()'.replace('%%', '%')
def zoos(): return [L.eval(WHERE) for L in S]
def take(i, g, hab=0, cash=0): put(i, g, hab); ok = S[i].eval('MPZ.Twin.Give({ "%s" }, %d, 0)' % (g, cash)); go(); return ok
IDS = {}
def one(z, name, hab): return len(set(z)) == 1 and len(z[0].split()) == N and z[0].count(name + '@%d=' % hab) == 1
N = 1; take(1, 'sh-1'); same(); z = zoos(); check('un invite sort un animal de la reserve : un seul, dans les trois zoos', one(z, 'sh-1', 0), z)
take(2, 'sh-1', 1); same(); z = zoos(); check('... l\'autre invite sort le meme, pour un autre enclos : toujours un seul, la ou il etait', one(z, 'sh-1', 0), z)
check('... ce joueur en est averti, aucun zoo n\'est donne ni demande', S[2].eval('SAID') == 1 and S[1].eval('SAID') == 0 and [S[i].eval('BACK + ASK') for i in (1, 2)] == [0, 0], [S[i].eval('SAID .. " " .. BACK .. " " .. ASK') for i in (1, 2)])
put(1, 'sh-1'); S[1].execute('for g in pairs(MPZ.Twin.tName) do MPZ.Twin.tName[g] = nil end'); S[1].execute('MPZ.Twin.Give({ "sh-1" }, 0, 0)'); go(); same(); z = zoos()
check('... le premier a recharge et le sort encore : toujours un seul', one(z, 'sh-1', 0), z)
put(0, 'sh-1', 1); same(); z = zoos(); check('... l\'hote le sort lui-meme : le sien reste, partout au meme endroit', one(z, 'sh-1', 1) and z[0].endswith('=sh-1'), z)
take(2, 'sh-1', 0); same(); z = zoos(); check('... et un invite encore apres : un seul', one(z, 'sh-1', 1), z)
N = 2; put(0, 'sh-2', 1); n = S[0].eval('CASH'); put(1, 'sh-2', 0); put(1, 'new-1', 0); S[1].execute('MPZ.Twin.Give({ "sh-2", "new-1" }, -300, 0)'); go(); same(); z = zoos()
N = 3; check('sorti chez l\'hote un instant avant, avec un animal achete : l\'achat est fait et paye, l\'autre n\'est pas double', one(z, 'sh-2', 1) and z[0].count('new-1@') == 1 and S[0].eval('CASH') == n - 300 and S[1].eval('BACK') == 0, (z, S[0].eval('CASH'), n))
S[0].execute('for e, a in pairs(AN) do if a.sName == "new-1" then a.bStore, a.h = true, nil end end'); S[1].execute('for e, a in pairs(AN) do if a.sName == "new-1" then AN[e] = nil end end'); S[2].execute('for e, a in pairs(AN) do if a.sName == "new-1" then AN[e] = nil end end')
take(1, 'new-1', 1); same(); z = zoos(); check('remis en reserve chez l\'hote, puis sorti par un invite : il est la, une fois', one(z, 'new-1', 1), z)
S[0].execute('LIB.blind = true'); put(1, 'sh-3', 0); S[1].execute('MPZ.Twin.Give({ "sh-3" }, 0, 0)'); go(200); S[0].execute('LIB.blind = nil'); k = S[0].eval('MPZ.Link.tOut["sh-3"] == nil'); check('... un echange qui echoue ne laisse rien derriere lui', k and 'sh-3' not in S[0].eval(WHERE) and S[1].eval('BACK') == 1, (k, S[1].eval('BACK')))
# the original is still in the host's storage, in no list of animals: it goes once the guest's stands for it (two PCs, 31/12/2026)
STN = '(function() local n = 0 for _, a in pairs(AN) do if a.bStore then n = n + 1 end end return n end)()'
for L in S: L.execute('STRICT = true')
for L in S: L.execute('W.park = { GetNumberOfAnimalsInTradeCentre = function() return %s end } do local f = W.animals.AnimalGUIDToEntityID W.animals.AnimalGUIDToEntityID = function(a, g) ASKED = (ASKED or 0) + 1 if not g:match("^%%x+%%-%%x+%%-%%x+%%-%%x+%%-%%x+$") then STOPPED = true end return f(a, g) end end' % STN)
G9 = 'f9567f89-83f3-4a27-96f9-b4fe15bbd46d'
N = 4; put(0, G9, 0, 2, True); put(0, 'sh-other', 0, 2, True); b = S[0].eval(STN); take(1, G9, 1); same(); z = zoos()
check('sorti par un invite : l\'original quitte la reserve de l\'hote, les autres y restent', one(z, G9, 1) and S[0].eval(STN) == b - 1 and not S[0].eval('STOPPED'), (z, b, S[0].eval(STN)))
# the one that stood for it goes to storage in its turn, and the other guest takes out its own copy of the first
S[0].execute('for e, a in pairs(AN) do if a.sName == "%s" then a.bStore, a.h = true, nil end end' % G9)
for i in (1, 2): S[i].execute('for e, a in pairs(AN) do if a.sName == "%s" then AN[e] = nil end end' % G9)
b = S[0].eval(STN); take(2, G9, 0); same(); z = zoos()
check('range encore, puis sorti par l\'autre invite : un seul, plus rien de lui dans la reserve', one(z, G9, 0) and S[0].eval(STN) == b - 1, (z, b, S[0].eval(STN)))
q = S[0].eval('ASKED'); N = 5; take(1, 'pas-un-numero', 0); same(); z = zoos(); check('un numero qui n\'en est pas un n\'est jamais donne au jeu', one(z, 'pas-un-numero', 0) and S[0].eval('ASKED') == q and not S[0].eval('STOPPED'), (z, q, S[0].eval('ASKED')))
for L in S: L.execute('STRICT = nil')
# an exchange given up after the host said "it is out already": the one this player took out stays, its zoo goes to the others
n0 = S[1].eval('(function() local n = 0 for _, a in pairs(AN) do if not a.bStore then n = n + 1 end end return n end)()')
put(1, 'sh-1', 0); S[1].execute('MPZ.Twin.Give({ "sh-1" }, 0, 0)')
S[1].execute('for _, m in ipairs(MPZ.Twin.tGive.r) do m.sOut, m.sHab = "sh-1", "x" end MPZ.Twin.tGive.sPhase = "make" MPZ.Coop.H.NEWX({ "NEWX", MPZ.Twin.tGive.id })')
n1 = S[1].eval('(function() local n = 0 for _, a in pairs(AN) do if not a.bStore then n = n + 1 end end return n end)()')
check('echange abandonne apres coup : l\'animal sorti ici n\'est pas enleve', n1 == n0 + 1, (n0, n1))
check('... sans jamais rien demander d\'inconnu au jeu', not any(L.eval('STOPPED') for L in S))
G.execute('MPZ.Twin.Uninstall()'); check('la session finie, plus aucun de ces messages n\'est ecoute', G.eval('MPZ.Coop.H.TWINA') is None)
# one name twice in the guest's game, or an animal without a name yet: the lists are the same, the zoo was asked for (issue 21: 88 and 89 animals)
def drift(n=6):
    for _ in range(n):
        H.execute('OUT = {}'); H.execute('TICK(110)'); G.execute('TICK(110)')
        d = [x for x in H.eval('OUT').values() if x.startswith('DRIFT|')]; H.execute('OUT = {}'); G.execute('OUT = {}')
        for x in d[-1:]: G.eval('GIVE')(x); pump()
    return d
H, G = game(1000, False), game(5000, True); WIRE = []
for L in (H, G): L.execute('MPZ.nDriftStep = 40000 ADD({ g = "old-1", sSpecies = "Lion", nG = 0, bAdult = true, h = %d, x = 5, y = 1, z = 5, col = 0.5, pat = 0.25, sName = "Leo", sGenes = "%s", nAge = 9000 })' % (1900 if L is H else 5900, GENES))
G.execute('ASK = {} MPZ.Link = { sRole = "guest", Resync = function(s) ASK[#ASK + 1] = s end }')
d = drift(); check('zoos pareils : rien n\'est demande', d and G.eval('#ASK') == 0, (d, list(G.eval('ASK').values())))
NEWCOMER = 'ADD({ %ssSpecies = "Lion", nG = 0, bAdult = true, h = 5900, x = 5, y = 1, z = 5, col = 0.5, pat = 0.25, sName = "Leo", sGenes = "", nAge = 9000 })'
G.execute('MPZ.Twin.Name("made-1", "old-1") ' + NEWCOMER % 'g = "made-1", '); two = named(G); drift()
check('un animal en double chez l\'invite : le zoo n\'est pas demande', two == ['old-1', 'old-1'] and G.eval('#ASK') == 0, (two, list(G.eval('ASK').values())))
check('... celui fabrique en trop part, celui de l\'hote reste', named(G) == ['old-1'] and G.eval('(function() for e, x in pairs(AN) do if x.g == "old-1" then return true end end end)()'), named(G))
G.execute('AN = {} for i = 1, 2 do MPZ.Twin.Name("twin-" .. i, "old-1") end MPZ.Twin.tHere["old-1"] = "gone" ' + NEWCOMER % 'g = "twin-1", ' + ' ' + NEWCOMER % 'g = "twin-2", '); drift()
check('deux fabriques ici, celui a garder inconnu : il en reste un', named(G) == ['old-1'], named(G))
G.execute('E0 = ' + NEWCOMER % 'g = "", '); drift(); check('un animal qui n\'a pas encore de nom : le zoo n\'est pas demande, il reste la', G.eval('#ASK') == 0 and G.eval('AN[E0] ~= nil'), list(G.eval('ASK').values()))
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
