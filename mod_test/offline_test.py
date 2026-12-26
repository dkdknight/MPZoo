"""Offline test of dev/staffsync.lua, with the game closed: two Lua states (host and guest) with a small imitation
of the game's staff / research functions, linked by a fake network. It checks the module's own logic (keys, messages,
no echo, refusals); it says nothing about how the real game functions behave.
  python offline_test.py"""
import os, sys
import lupa
HERE = os.path.dirname(os.path.abspath(__file__))
MOCK = r'''
local nOff = ...          -- entity ids differ between the two games, as in the real one
MPZ = { tTasks = {}, tOut = {}, tLogs = {} }
MPZ.log = function(s) MPZ.tLogs[#MPZ.tLogs + 1] = s end
MPZ.Coop = { H = {}, N = { send = function(s) MPZ.tOut[#MPZ.tOut + 1] = s return 0 end } }
local V = {}
V.__index = V
V.new = function(self, x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
V.GetX = function(v) return v.x end V.GetY = function(v) return v.y end V.GetZ = function(v) return v.z end
package.preload["Vector3"] = function() return V end
local tE, nNext = {}, nOff
local function add(sType, nStaffId, bPending)
  nNext = nNext + 7
  tE[nNext] = { sType = sType, nStaffId = nStaffId, pay = 1000, lvl = 0, fired = false, susp = bPending or false, pos = V:new(nNext - nOff, 0, 1), name = "N" .. nStaffId, pending = bPending }
  return nNext
end
local S = { StaffType_Vendor = 0, StaffType_Janitor = 1, StaffType_Mechanic = 2, StaffType_Keeper = 3, StaffType_Vet = 4, StaffType_Presenter = 5 }
local tTypeNo = { Vendor = 0, Janitor = 1, Mechanic = 2, Keeper = 3, Vet = 4, Presenter = 5 }
local nStaffIdSeq = 100 + nOff      -- ids given to new staff differ too
S.GetAllStaffEntities = function() local r = {} for e, t in pairs(tE) do if not t.pending then r[#r + 1] = e end end table.sort(r) return r end
S.GetStaffID = function(_, e) return tE[e].nStaffId end
S.GetStaffMemberType = function(_, e) return tE[e] and tTypeNo[tE[e].sType] end
S.GetSalary = function(_, e) return tE[e].pay end
S.SetSalary = function(_, e, n) tE[e].pay = n end
S.GetStaffMemberCurrentTrainingLevel = function(_, e) return tE[e].lvl end
S.SetScheduledLevelUp = function(_, e) tE[e].lvl = tE[e].lvl + 1 end
S.ClearScheduledLevelUp = function(_, e) tE[e].lvl = tE[e].lvl - 1 end
S.WasStaffMemberFired = function(_, e) return tE[e].fired end
S.FireStaffMember = function(_, e) tE[e].fired = true end
S.RehireStaffMember = function(_, e) tE[e].fired = false end
S.GetStaffRehireCost = function() return 250 end
S.GetStaffRawName = function(_, e) return tE[e].name end
S.GetStaffUIName = function(_, e) return tE[e].name end
S.SetStaffUIName = function(_, e, s) tE[e].name = s end
S.SetStaffWorkTaskAllowed = function(_, e, n, b) tE[e].tasks = (tE[e].tasks or "") .. n .. (b and "+" or "-") end
S.SetStaffMemberSuspended = function(_, e, b) tE[e].susp = b if not b then tE[e].pending = nil end end
S.SetStaffMemberPatrolZone = function() end
S.SetVendorSingleAssignmentFacilityPartID = function() end
S.SetVendorSingleAssignmentFacilityPartID = function() end
S.IncreasePriorityOfNearestApplicableJobInRange = function() end
local R = {}
R.StartResearch = function(_, e, s) tE[e].topic = s end
R.CancelResearch = function(_, e) tE[e].topic = nil end
R.GetResearchTopicForStaff = function(_, e) return tE[e].topic end
R.SetPinnedResearch = function() end R.ClearPinnedResearch = function() end
local T = {}
T.CalculateWorldTransform = function(_, e) return { Pos = function() return tE[e].pos end } end
T.SetPosition = function(_, e, v) tE[e].pos = v end
local nCash = 5000
local W = { staff = S, research = R, transform = T, park = { ExpenditureCategory_StaffWages = 3 },
  money = { ModifyCash = function(_, n) nCash = nCash + n end, GetCash = function() return nCash end } }
local tTok = {}
api = { world = { GetWorldAPIs = function() return W end },
  entity = {
    CreateRequestCompletionToken = function() local t = {} tTok[t] = 0 return t end,
    InstantiatePrefab = function(sType) nStaffIdSeq = nStaffIdSeq + 1 return add(sType, nStaffIdSeq, true) end,
    HaveRequestsCompleted = function(t) tTok[t] = tTok[t] + 1 return tTok[t] > 3 end,
    DestroyEntity = function(e) tE[e] = nil end } }
for i, s in ipairs({ "Keeper", "Keeper", "Vet", "Janitor" }) do add(s, i) end   -- the staff of the save
local PRM = {}
PRM.__index = PRM
PRM._CalculateRating = function(self) self.tZooReputation.nReputation = self.nLocalRep self.tZooRating.nRating = 1000 * self.nLocalRep self.tZooRating.nAnimalAppeal = 900 end
package.preload["Managers.ParkRatingManager"] = function() return PRM end
local nT, tCo = 0, {}
api.task = { Spawn = function(f) tCo[#tCo + 1] = coroutine.create(f) return #tCo end, YieldFrame = function() coroutine.yield() return false end }
api.time = { GetTotalTimeUnscaled = function() return nT end }
W.guests = { GetIdealNumberOfGuests = function() return 0 end }
MPZ.Tick = function(n) nT = nT + n MPZ.mgr:_CalculateRating() for _, co in ipairs(tCo) do if coroutine.status(co) ~= "dead" then coroutine.resume(co) end end end
MPZ.mgr = setmetatable({ tZooRating = {}, tZooReputation = { bEstablished = false }, nLocalRep = (nOff == 1000) and 0.42 or 0.57 }, PRM)
local tAn = {}   -- entity -> guid ; entity ids differ per game, guids do not
for i = 1, 3 do tAn[nOff + 500 + i] = "guid-" .. i end
W.habitat = { GetHabitats = function() return { 1 } end, GetAnimalsInHabitat = function() local r = {} for e in pairs(tAn) do r[#r + 1] = e end table.sort(r) return r end }
W.animalsDataHelpers = { GetAllAnimalEntities = function() local r = {} for e in pairs(tAn) do r[#r + 1] = e end table.sort(r) return r end }
W.animals = { EntityIDToAnimalGUID = function(_, e) return tAn[e] end,
  InstantlySellAnimal = function(_, e) tAn[e] = nil nCash = nCash + 100 return true end,
  SetAnimalGUIDForNextMemorial = function(_, g) MPZ.sMem = tostring(g) end, ClearNextMemorialAnimal = function() MPZ.sMem = 'none' end,
  GetDeadAnimalGUIDsForUI = function() return { 'dead-7' } end,
  AttemptRequestToTransportAnimalToPosition = function(_, e, v) MPZ.sLastMove = tAn[e] .. "@" .. v:GetX() return true end,
  AttemptRequestToTransportAnimalToTarget = function() return true end }
W.exhibits = {}
MPZ.Mock = { tE = tE, Cash = function() return nCash end }
-- one message of the peer, run as the co-op loop does: in a coroutine resumed until it ends
MPZ.Deliver = function(s)
  local a = {} for part in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = part end
  if a[1] == "OK" or a[1] == "REFUSED" or a[1] == "ERROR" then return nil end
  local h = MPZ.Coop.H[a[1]]
  if not h then return "ERROR|unknown|" .. a[1] end
  local co = coroutine.create(function() return h(a) end)
  local ok, r
  for i = 1, 2000 do ok, r = coroutine.resume(co) if coroutine.status(co) == "dead" then break end end
  if not ok then return "ERROR|" .. tostring(r) end
  return r
end
-- the game's hiring tool, as in StaffPlacementMode
MPZ.Hire = function(sType, x)
  local tok = api.entity.CreateRequestCompletionToken()
  local e = api.entity.InstantiatePrefab(sType, nil, tok, nil, nil, nil, { CompletionToken = tok, IsPreview = true, Suspended = true })
  while not api.entity.HaveRequestsCompleted(tok) do end
  T:SetPosition(e, V:new(x, 0, 2)) S:SetStaffMemberSuspended(e, false)
  return e
end
'''
RES = []
def check(name, ok, detail=''):
    RES.append(ok); print('%-4s %-62s %s' % ('PASS' if ok else 'FAIL', name, detail))
def game(off, guest):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('local f = ... _G.__mock = f'); L.eval('function(src, off) return load(src, "mock")(off) end')(MOCK, off)
    if guest: L.execute('MPZ.sCoopPeer = "host"')
    src = open(os.path.join(HERE, 'dev', 'staffsync.lua'), encoding='utf-8').read()
    r = L.eval('function(src) local f, e = load(src, "staffsync") if not f then return "SYNTAX " .. e end return f() end')(src)
    src = open(os.path.join(HERE, 'dev', 'ratingsync.lua'), encoding='utf-8').read()
    L.eval('function(src) MPZ.sRatingLoad = assert(load(src, "ratingsync"))() end')(src)
    L.eval('function(src) MPZ.sAnimalLoad = assert(load(src, "animalsync"))() end')(open(os.path.join(HERE, 'dev', 'animalsync.lua'), encoding='utf-8').read())
    return L, r
H, rh = game(1000, False); G, rg = game(5000, True)
check('le module se charge dans les deux jeux', 'ready, staff=4' in str(rh) and 'ready, staff=4' in str(rg), '%s / %s' % (rh, rg))
REPLIES = []
def pump():
    """carries the messages both ways until nothing is left; returns what went over the wire"""
    wire = []
    for _ in range(20):
        moved = False
        for a, b in ((H, G), (G, H)):
            out = list(a.eval('MPZ.tOut').values()); a.execute('MPZ.tOut = {}')
            for s in out:
                moved = True; wire.append(s); r = b.eval('MPZ.Deliver')(s)
                if r is not None: REPLIES.append(r); wire.append(r)
        if not moved: break
    return wire
def roster(): return H.eval('MPZ.StaffSync.Roster()'), G.eval('MPZ.StaffSync.Roster()')
def same(name):
    a, b = roster(); check(name, a == b, a if a == b else '%s  <>  %s' % (a, b)); return a
r0 = same('meme liste au depart alors que les numeros d\'entite different')
check('cles tirees du numero d\'employe', r0.startswith('s1:Keeper'), '')
E = lambda L, k: L.eval('MPZ.StaffSync.Entity')(k)
ST = 'api.world.GetWorldAPIs().staff'; RS = 'api.world.GetWorldAPIs().research'
H.eval('function(e) %s:SetSalary(e, 1500) end' % ST)(E(H, 's1')); w = pump()
check('salaire : un seul message, une reponse OK', len(w) == 2 and w[0] == 'STAFF|CALL|staff|SetSalary|s1|n1500' and w[1].startswith('OK|'), str(w))
check('salaire applique chez l\'autre', 'pay=1500' in same('salaire : listes identiques'))
G.eval('function(e) %s:FireStaffMember(e) end' % ST)(E(G, 's3')); w = pump()
check('renvoi depuis l\'invite : pas de renvoi en echo', len(w) == 2, str(w)); check('renvoi applique', 's3:Vet:pay=1000:lvl=0:fired=true' in same('renvoi : listes identiques'))
c0 = H.eval('MPZ.Mock.Cash()'); G.eval('function(e) %s:RehireStaffMember(e) end' % ST)(E(G, 's3')); pump()
check('reembauche : l\'hote paie le cout', H.eval('MPZ.Mock.Cash()') == c0 - 250 and 'fired=false' in same('reembauche : listes identiques').split(';')[2], 'argent hote %s -> %s' % (c0, H.eval('MPZ.Mock.Cash()')))
H.eval('function(e) %s:SetScheduledLevelUp(e) %s:SetStaffUIName(e, "Zo|e") %s:SetStaffWorkTaskAllowed(e, 4, false) end' % (ST, ST, ST))(E(H, 's2')); w = pump()
check('formation, nom et taches : 3 messages', sum(1 for x in w if x.startswith('STAFF|')) == 3 and all(x.startswith('OK|') for x in w if not x.startswith('STAFF|')), str(w))
check('nom transmis (barre remplacee)', G.eval('MPZ.Mock.tE')[E(G, 's2')]['name'] == 'Zo/e' and G.eval('MPZ.Mock.tE')[E(G, 's2')]['tasks'] == '4-'); same('formation : listes identiques')
G.eval('function(e) %s:StartResearch(e, "Lion") end' % RS)(E(G, 's3')); pump(); check('recherche lancee depuis l\'invite', 'research=Lion' in same('recherche : listes identiques'))
H.eval('function(e) %s:CancelResearch(e) end' % RS)(E(H, 's3')); pump(); check('recherche annulee depuis l\'hote', 'research=Lion' not in same('annulation : listes identiques'))
e = H.eval('MPZ.Hire')('Keeper', 42); w = pump()
check('embauche hote : message HIRE avec cle h1', w and w[0].startswith('STAFF|HIRE|h1|Keeper|42.000,0.000,2.000') and w[1].startswith('OK|STAFF|HIRE|h1'), str(w))
check('embauche : nouvel employe des deux cotes', 'h1:Keeper' in same('embauche hote : listes identiques'))
G.eval('MPZ.Hire')('Vet', 43); w = pump(); check('embauche invite : cle g1', 'g1:Vet' in same('embauche invite : listes identiques'), str(w[:1]))
G.eval('function(e) %s:SetSalary(e, 1700) end' % ST)(E(G, 'h1')); pump(); check('action sur un employe embauche par l\'autre', 'h1:Keeper:pay=1700' in same('salaire du nouvel employe'))
H.eval('function(e) local W = api.world.GetWorldAPIs() W.staff:SetStaffMemberSuspended(e, true) W.transform:SetPosition(e, require("Vector3"):new(9, 8, 7)) W.staff:SetStaffMemberSuspended(e, false) end')(E(H, 'g1')); w = pump()
check('deplacement : LIFT puis MOVE', [x.split('|')[1] for x in w if x.startswith('STAFF|')] == ['LIFT', 'MOVE'], str(w))
check('deplacement applique', G.eval('MPZ.StaffSync.Pos("g1")') == '9.000,8.000,7.000', G.eval('MPZ.StaffSync.Pos("g1")'))
r = G.eval('MPZ.Deliver')('STAFF|CALL|staff|SetSalary|s99|n5'); check('employe inconnu : refuse', r.startswith('REFUSED|'), r)
r = G.eval('MPZ.Deliver')('STAFF|CALL|staff|GetAllStaffEntities|s1|'); check('fonction hors liste : refusee', r.startswith('REFUSED|'), r)
r = G.eval('MPZ.Deliver')('STAFF|HIRE|h1|Keeper|1,2,3|z'); check('cle deja prise : refusee', r.startswith('REFUSED|'), r)
H.eval('function(e) %s:SetVendorSingleAssignmentFacilityPartID(e, 3) end' % ST)(E(H, 's1')); w = pump()
check('boutique attitree : signalee, pas envoyee', w == [] and any('NOT SENT' in x for x in H.eval('MPZ.tLogs').values()), str(w))
bad = [x for x in REPLIES if not x.startswith('OK|')]; check('aucune erreur dans les reponses normales', not bad, str(bad))
H.eval('MPZ.StaffSync.Uninstall()'); H.eval('function(e) %s:SetSalary(e, 1) end' % ST)(E(H, 's1')); check('apres retrait : plus rien n\'est envoye', pump() == [])
# animals
check('animaux : module charge', H.eval('MPZ.sAnimalLoad') == 'animalsync ready')
H.execute('MPZ.Coop.H.STAFF = nil')   # H's staffsync was uninstalled above; only the animal messages matter from here
a0 = G.eval('MPZ.AnimalSync.List()'); G.eval('function() api.world.GetWorldAPIs().animals:InstantlySellAnimal(MPZ.AnimalSync.First()) end')(); w = pump()
check('animaux : vente envoyee avec le GUID', len(w) == 2 and w[0].startswith('ANIMAL|animals|InstantlySellAnimal|guid-1|') and w[1].startswith('OK|'), str(w))
check('animaux : meme liste apres la vente', H.eval('MPZ.AnimalSync.List()') == G.eval('MPZ.AnimalSync.List()') == '2:guid-2,guid-3', '%s -> %s' % (a0, H.eval('MPZ.AnimalSync.List()')))
H.eval('function() api.world.GetWorldAPIs().animals:AttemptRequestToTransportAnimalToPosition(MPZ.AnimalSync.First(), require("Vector3"):new(12.5, 0, 3)) end')(); w = pump()
check('animaux : deplacement avec position', G.eval('MPZ.sLastMove') == 'guid-2@12.5', str(w))
H.eval('function() api.world.GetWorldAPIs().animals:AttemptRequestToTransportAnimalToTarget(MPZ.AnimalSync.First(), 77, 1) end')(); check('animaux : transport vers une cible signale, pas envoye', pump() == [])
G.eval('function() api.world.GetWorldAPIs().animals:SetAnimalGUIDForNextMemorial("dead-7") end')(); w = pump()
check('animaux : memorial, l\'animal mort choisi est envoye', len(w) == 2 and w[0] == 'ANIMAL|animals|SetAnimalGUIDForNextMemorial|dead-7|' and H.eval('MPZ.sMem') == 'dead-7', '%s %s' % (w, H.eval('MPZ.sMem')))
r = G.eval('MPZ.Deliver')('ANIMAL|animals|InstantlySellAnimal|guid-99|'); check('animaux : animal inconnu refuse', r.startswith('REFUSED|'), r)
# an animal that leaves an exhibit for a habitat: the other game makes it a habitat animal first, from its own id
MIX = """MPZ.SetSync = MPZ.SetSync or {} MPZ.SetSync.Find = function(k) return k == 'hab' and 77 or nil end
  local W, t, n = api.world.GetWorldAPIs(), { ['both-1'] = 'both', ['only-1'] = 'only' }, 0
  local nId, F = 900, W.facilities or {} W.facilities = F
  W.exhibits.AnimalDataExists = function(_, g) return t[g] ~= nil end
  t['dead-1'] = 'both'
  W.exhibits.IsAnimalUIDAlive = function(_, g) return g ~= 'dead-1' end
  W.exhibits.TryDestroyExhibitAnimalEntity = function(_, g) t[g] = nil MPZ.sGone = g end
  W.animals.GetSpeciesFromGUID = function(_, g) return t[g] end
  W.animals.GetSpeciesPlacementOptions = function(_, s) return s == 'both', true end
  W.animals.ClaimBoxing = function() return true end
  local tNew = {}
  local all, guid = W.animalsDataHelpers.GetAllAnimalEntities, W.animals.EntityIDToAnimalGUID
  W.animalsDataHelpers.GetAllAnimalEntities = function(...) local r = all(...) for e in pairs(tNew) do r[#r + 1] = e end return r end
  W.animals.EntityIDToAnimalGUID = function(s, e) return tNew[e] or guid(s, e) end
  F.CreateAnimalInTradeCentreFromGUID = function(_, g, tok) nId = nId + 1 tNew[nId] = g return nId end
  api.entity = api.entity or {}
  api.entity.CreateRequestCompletionToken = function() return 1 end
  api.entity.HaveRequestsCompleted = function() n = n + 1 return n % 4 == 0 end"""
G.execute(MIX)
r = [G.eval('MPZ.Deliver')('ANIMAL|animals|AttemptRequestToTransportAnimalToTarget|%s~n1' % q) for q in ('both-1|kgone', 'dead-1|khab')]
check('animaux : enclos disparu ou animal mort, rien n\'est change', all(x.startswith('REFUSED|') for x in r) and G.eval('MPZ.sGone') is None, r)
r = G.eval('MPZ.Deliver')('ANIMAL|animals|AttemptRequestToTransportAnimalToTarget|both-1|khab~n1'); check('animaux : du terrarium a l\'enclos, fait animal d\'enclos puis transporte', r.startswith('OK|') and G.eval('MPZ.sGone') == 'both-1', r)
r = G.eval('MPZ.Deliver')('ANIMAL|animals|AttemptRequestToTransportAnimalToTarget|both-1|khab~n1'); check('... une seule fois', r.startswith('OK|') and G.eval('(function() local n = 0 for _, e in pairs(api.world.GetWorldAPIs().animalsDataHelpers:GetAllAnimalEntities()) do if api.world.GetWorldAPIs().animals:EntityIDToAnimalGUID(e) == "both-1" then n = n + 1 end end return n end)()') == 1, r)
r = G.eval('MPZ.Deliver')('ANIMAL|animals|AttemptRequestToTransportAnimalToTarget|only-1|khab~n1'); check('... refuse pour une espece de terrarium seulement', r.startswith('REFUSED|'), r)
# rating and reputation
G2 = game(5000, True)[0]; H2 = game(1000, False)[0]
def pump2():
    for a, b in ((H2, G2), (G2, H2)):
        out = list(a.eval('MPZ.tOut').values()); a.execute('MPZ.tOut = {}')
        for s in out:
            r = b.eval('MPZ.Deliver')(s)
            if r is not None: REPLIES.append(r)
check('note : module charge', H2.eval('MPZ.sRatingLoad') == 'ratingsync ready', str(H2.eval('MPZ.sRatingLoad')))
H2.eval('MPZ.Tick')(3); G2.eval('MPZ.Tick')(3)
check('note : avant le lien, chaque jeu a sa reputation', (H2.eval('MPZ.mgr.tZooReputation.nReputation'), G2.eval('MPZ.mgr.tZooReputation.nReputation')) == (0.42, 0.57))
H2.eval('MPZ.Tick')(3); pump2()
check('note : appliquee des la reception', G2.eval('MPZ.mgr.tZooReputation.nReputation') == 0.42 and G2.eval('MPZ.mgr.tZooRating.nRating') == 420.0, str(G2.eval('MPZ.RatingSync.State()')))
G2.eval('MPZ.Tick')(3)
check('note : tenue apres un nouveau calcul de l\'invite', G2.eval('MPZ.mgr.tZooReputation.nReputation') == 0.42 and G2.eval('MPZ.mgr.tZooReputation.bEstablished') == False)
check('note : l\'hote garde son propre calcul', H2.eval('MPZ.mgr.tZooReputation.nReputation') == 0.42 and G2.eval('MPZ.RatingSync.nSent') == 0)
G2.eval('MPZ.RatingSync.Uninstall()'); G2.eval('MPZ.Tick')(3); check('note : apres retrait, l\'invite recalcule seul', G2.eval('MPZ.mgr.tZooReputation.nReputation') == 0.57)
print('\n%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
