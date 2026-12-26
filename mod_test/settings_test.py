"""Checks of dev/setsync.lua without the game: two Lua states (host, guest) with a small imitation of the game's functions, whose
entity and loan numbers differ between the two, linked by lists of messages. Run: python settings_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__))
MOCK = r'''
local nOff = ...
NOW, OUT, LOGS, CASH = 0, {}, {}, 1000
NAMES, TASKS, FARE, FAREN, UNI = {}, {}, 0, 0, ""
local VM = { __index = { GetX = function(v) return v.x end, GetY = function(v) return v.y end, GetZ = function(v) return v.z end } }
local rawtype = type
type = function(v) if rawtype(v) == "table" and getmetatable(v) == VM then return "vector3" end return rawtype(v) end
package.preload["Vector3"] = function() return { new = function(_, x, y, z) return setmetatable({ x = x, y = y, z = z }, VM) end } end
function frame(dt) NOW = NOW + dt local ok, e = coroutine.resume(TASKS[1]) if not ok then error(e) end end
MPZ = { log = function(s) LOGS[#LOGS + 1] = s end, Coop = { H = {}, N = { send = function(s) OUT[#OUT + 1] = s return #s end } } }
local ACTIVE, nLoan, OFFERS = {}, nOff, { SmallLoan = 500, ModerateLoan = 5000 }
function setOffer(s, n) OFFERS[s] = n end
function forgetLoan(s) for i, l in ipairs(ACTIVE) do if l.sLoanOfferID == s then table.remove(ACTIVE, i) end end end
local money = {
  GetLoanOffersList = function() return { { sNameID = "SmallLoan", nTotalLoan = OFFERS.SmallLoan }, { sNameID = "ModerateLoan", nTotalLoan = OFFERS.ModerateLoan } } end,
  ScenarioOverrideLoanOfferAmount = function(_, s, n) OFFERS[s] = n end, GetCash = function() return CASH end, SetCash = function(_, n) CASH = n end,
  GetActiveLoansList = function() return ACTIVE end,
  TakeLoanOffer = function(_, s) for _, l in ipairs(ACTIVE) do assert(l.sLoanOfferID ~= s, "taken twice") end
    nLoan = nLoan + 1 ACTIVE[#ACTIVE + 1] = { nActiveLoanID = nLoan, sLoanOfferID = s, nPeriodicRepayment = 10, nDebtRemaining = OFFERS[s] } CASH = CASH + OFFERS[s] end,
  SetLoanRepaymentAmount = function(_, n, v) for _, l in ipairs(ACTIVE) do if l.nActiveLoanID == n then l.nPeriodicRepayment = v return end end error("no loan " .. n) end,
  RepayLoan = function(_, n) for _, l in ipairs(ACTIVE) do if l.nActiveLoanID == n then assert(l.nDebtRemaining > 0, "nothing due") CASH = CASH - l.nDebtRemaining l.nDebtRemaining = 0 return end end error("no loan " .. n) end,
  CompletePaidLoan = function(_, n) for i, l in ipairs(ACTIVE) do if l.nActiveLoanID == n then assert(l.nDebtRemaining <= 0, "still due") table.remove(ACTIVE, i) return end end error("no loan " .. n) end }
local function vec(x) return { GetX = function() return x end, GetY = function() return 0 end, GetZ = function() return 5 end } end
function staff_has(e, n) return JOBS[(e == SHOP and "shop" or "boar") .. n] ~= nil end
JOBS, SHOP, BOAR = {}, nOff + 1, nOff + 2      -- one building, one animal: other numbers in each game
local staff = { JobType_AnimalFuneral = 7, JobType_AnimalTranquilisation = 8, JobType_AnimalTransport = 9, JobType_FacilityRepair = 3,
  DoesJobTypeExistOnSubject = function(_, e, n) return JOBS[(e == SHOP and "shop" or "boar") .. n] ~= nil end,
  RequestJob = function(_, e, n, b1, b2) assert(b1 == true and b2 == true) assert(not staff_has(e, n), "asked twice") JOBS[(e == SHOP and "shop" or e == BOAR and "boar" or "WRONG " .. e) .. n] = true end,
  WithdrawalJob = function(_, e, n) assert(staff_has(e, n), "no such job") JOBS[(e == SHOP and "shop" or e == BOAR and "boar" or "WRONG " .. e) .. n] = nil end }
function jobs() local r = {} for k in pairs(JOBS) do r[#r + 1] = k end table.sort(r) return table.concat(r, ",") end
W = { money = money, staff = staff, animals = { EntityIDToAnimalGUID = function(_, e) assert(e == BOAR, "not an animal: the game would crash") return "guid-boar" end },
  animalsDataHelpers = { GetAllAnimalEntities = function() return { BOAR } end }, transform = { CalculateWorldPosition = function(_, e) return vec(e - nOff) end }, facilities = { GetAllExhibitEntityIDs = function() return { nOff + 41 } end, GetAllFacilityEntityIDs = function() return { SHOP } end }, habitat = {}, exhibits = { ExhibitAnimalEntityIDToUID = function(_, e) return e == nOff + 40 and "uid-frog" or nil end, GetAnimalsInExhibit = function(_, x) assert(x == nOff + 41) return { "uid-frog" } end,
    SetExhibitAnimalName = function(_, e, s) FROG = s end, SetExhibitAnimalNameUsingUID = function(_, u, s) assert(u == "uid-frog", "unknown animal: the game would crash") FROG = s end }, park = { SetParkEntranceAdultTicketPrice = function(_, n) FARE = n FAREN = FAREN + 1 end } }
staff.SetFlexiColourForStaffType = function(_, n, s, v) assert(type(v) == "vector3") UNI = n .. s .. v:GetX() end
api = { world = { GetWorldAPIs = function() return W end }, task = { Spawn = function(f) local co = coroutine.create(f) TASKS[#TASKS + 1] = co if #TASKS == 2 then TASK = co end return co end, YieldFrame = function() coroutine.yield() return false end }, ui2 = { SetEntityName = function(e, s) NAMES[e] = s end }, time = { GetTotalTime = function() return NOW end, GetTotalTimeUnscaled = function() return NOW end } }
-- two rides, with other numbers in each game; the second has two stations, listed in another order there
local R1, R2, ST = nOff + 20, nOff + 21, { [nOff + 30] = 1, [nOff + 31] = 2, [nOff + 32] = 3 }
RIDES = { [R1] = "closed", [R2] = "closed" }
RNAME, FARES = {}, {}
local function known(e) if not RIDES[e] then error("not a ride: the game would crash") end return e end
W.rides = { GetAllRides = function() if nOff > 500 then return { R2, R1 } end return { R1, R2 } end,
  GetStationsForRide = function(_, e) known(e) if e == R1 then return { nOff + 30 } end if nOff > 500 then return { nOff + 32, nOff + 31 } end return { nOff + 31, nOff + 32 } end,
  OpenRide = function(_, e) RIDES[known(e)] = "open" end, CloseRide = function(_, e) RIDES[known(e)] = "closed" end, TestRide = function(_, e) RIDES[known(e)] = "testing" end,
  CanBeOpened = function(_, e) known(e) return READY ~= false end, CanBeTested = function(_, e) known(e) return READY ~= false end,
  SetTicketPrice = function(_, e, n) assert(math.type(n) == 'integer' and n >= 0, 'price') FARES[known(e)] = n end }
W.attractions = { OpenAttraction = function(_, e) SOPEN = assert(ST[e], "not a station") end, CloseAttraction = function(_, e) SOPEN = -assert(ST[e], "not a station") end, TestAttraction = function(_, e) SOPEN = 10 * assert(ST[e], "not a station") end }
function station(n) for e, x in pairs(ST) do if x == n then return e end end end
api.track = { GetTrackHolder = function(e) return { e = known(e) } end, GetTrackEntity = function(h) return h.e end, SetRideName = function(h, s) RNAME[known(h.e)] = s end }
W.track = { SetRideName = function(_, h, s) RNAME[known(h.e)] = s end }
function ride(n) local e = n == 1 and R1 or R2 return RIDES[e] .. " " .. tostring(FARES[e]) .. " " .. tostring(RNAME[e]) end
function rideId(n) return n == 1 and R1 or R2 end
function loans() local r = {} for _, l in ipairs(ACTIVE) do r[#r + 1] = l.sLoanOfferID .. ":" .. l.nPeriodicRepayment .. ":" .. l.nDebtRemaining end table.sort(r) return table.concat(r, ",") .. " cash=" .. CASH end
function id(s) for _, l in ipairs(ACTIVE) do if l.sLoanOfferID == s then return l.nActiveLoanID end end end
function recv(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end return MPZ.Coop.H.SET(a) end
function recvLoans(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end return MPZ.Coop.H.LOANS(a) end
function tick() if not TASK then return end NOW = NOW + 11 local ok, e = coroutine.resume(TASK) if not ok then error(e) end end
function take() local r = table.concat(OUT, "\n") OUT = {} return r end
'''
def game(off, peer=None):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.eval('function(s, n) load(s)(n) end')(MOCK, off)
    if peer: L.execute('MPZ.sCoopPeer = "host"')
    L.eval('function(s) return assert(load(s))() end')(open(os.path.join(HERE, 'dev', 'setsync.lua'), encoding='utf8').read())
    return L
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
H, G = game(100), game(900, True)
if G.eval('TASK') is not None: raise SystemExit('a guest must not send its loans')
def pump():
    """delivers both ways at once, as when the players act at the same moment"""
    a, b = H.globals().take(), G.globals().take()
    return [G.globals().recv(s) for s in a.splitlines()] + [H.globals().recv(s) for s in b.splitlines()]
def same(): return H.globals().loans() == G.globals().loans()
def state(): return H.globals().loans(), G.globals().loans()
H.execute('W.money:TakeLoanOffer("SmallLoan")'); r = pump()
check('pret pris par l\'hote : pris chez l\'invite', same() and 'SmallLoan' in state()[1] and r[0].startswith('OK|'), (r, state()))
check('les numeros different vraiment', H.globals().id('SmallLoan') != G.globals().id('SmallLoan'))
G.execute('W.money:SetLoanRepaymentAmount(id("SmallLoan"), 25)'); r = pump()
check('montant change par l\'invite : change chez l\'hote', same() and ':25:' in state()[0], (r, state()))
G.execute('W.money:TakeLoanOffer("ModerateLoan")'); pump(); check('deuxieme pret, par l\'invite', same() and 'ModerateLoan' in state()[0], state())
H.execute('W.money:RepayLoan(id("ModerateLoan"))'); pump(); check('rembourse par l\'hote', same() and 'ModerateLoan:10:0' in state()[1], state())
H.execute('W.money:CompletePaidLoan(id("ModerateLoan"))'); pump(); check('pret solde retire des deux cotes', same() and 'Moderate' not in state()[1], state())
H.execute('W.money:TakeLoanOffer("ModerateLoan")'); G.execute('W.money:TakeLoanOffer("ModerateLoan")'); r = pump()
check('meme pret pris au meme instant : une seule fois chacun', same() and all('REFUSED' in x for x in r), (r, state()))
H.execute('W.money:RepayLoan(id("SmallLoan"))'); G.execute('W.money:RepayLoan(id("SmallLoan"))'); r = pump()
check('rembourse par les deux au meme instant : une seule fois chacun', same() and all(x.startswith('OK') for x in r), (r, state()))
G.execute('for _, l in ipairs(W.money:GetActiveLoansList()) do if l.sLoanOfferID == "ModerateLoan" then l.nDebtRemaining = 0 end end W.money:CompletePaidLoan(id("ModerateLoan"))'); r = pump()
check('fini chez l\'invite avant l\'hote : solde aussi chez l\'hote', 'Moderate' not in state()[0] and 'Moderate' not in state()[1] and r[0].startswith('OK'), (r, state()))
H.execute('W.money:CompletePaidLoan(id("SmallLoan"))'); G.execute('W.money:CompletePaidLoan(id("SmallLoan"))'); r = pump()
check('pret inconnu chez l\'autre : refuse, sans erreur', any('REFUSED' in x for x in r) and not any('ERROR' in x for x in r), r)
def jobs(): return H.globals().jobs(), G.globals().jobs()
H.execute('W.staff:RequestJob(BOAR, 8, true, true)'); r = pump(); check('veterinaire appele par l\'hote pour un animal', jobs() == ('boar8', 'boar8'), (r, jobs()))
G.execute('W.staff:RequestJob(SHOP, 3, true, true)'); r = pump(); check('mecanicien appele par l\'invite pour un batiment', jobs() == ('boar8,shop3',) * 2, (r, jobs()))
G.execute('W.staff:WithdrawalJob(BOAR, 8)'); H.execute('W.staff:WithdrawalJob(SHOP, 3)'); r = pump(); check('appels annules', jobs() == ('', ''), (r, jobs()))
H.execute('W.staff:RequestJob(BOAR, 8, true, true)'); G.execute('W.staff:RequestJob(BOAR, 8, true, true)'); r = pump(); check('meme appel des deux cotes au meme instant : une fois chacun', jobs() == ('boar8', 'boar8') and all(x.startswith('OK') for x in r), (r, jobs()))
H.execute('W.staff:WithdrawalJob(BOAR, 8)'); G.execute('W.staff:WithdrawalJob(BOAR, 8)'); r = pump(); check('annule des deux cotes au meme instant', jobs() == ('', '') and all(x.startswith('OK') for x in r), (r, jobs()))
r = [H.globals().recv('SET|staff|RequestJob|p1.00,0.00,5.00#1|n8~b1~b1'), H.globals().recv('SET|staff|RequestJob|gguid-boar|n3~b1~b1'), H.globals().recv('SET|staff|RequestJob|gabsent|n8~b1~b1')]
check('travail d\'animal sur un batiment, ou l\'inverse : refuse', all(x.startswith('REFUSED') for x in r) and jobs()[0] == '', r)
check('rien n\'est renvoye en echo', H.globals().take() == '' and G.globals().take() == '')
# the host's offers and loans rule
def loansync(): H.globals().tick(); m = H.globals().take(); return [G.globals().recvLoans(x) for x in m.splitlines() if x.startswith('LOANS')]
H.execute('setOffer("SmallLoan", 4950)'); G.execute('setOffer("SmallLoan", 4250)'); loansync(); G.execute('W.money:TakeLoanOffer("SmallLoan")'); pump()
check('offres differentes : l\'invite prend le montant de l\'hote', 'SmallLoan:10:4950' in state()[0] and 'SmallLoan:10:4950' in state()[1], state())
G.execute('forgetLoan("SmallLoan")'); loansync(); a = 'SmallLoan' in state()[1]; loansync(); check('pret qui manque chez l\'invite : repris au deuxieme message, pas avant', not a and 'SmallLoan:10:4950' in state()[1], state())
H.execute('forgetLoan("SmallLoan")'); G.execute('CASH = 0'); loansync(); a = 'SmallLoan' in state()[1]; r = loansync(); check('pret fini chez l\'hote : clos chez l\'invite meme sans argent', a and 'SmallLoan' not in state()[1] and r == ['OK|LOANS'], (state(), r))
check('ces corrections ne repartent pas vers l\'hote', G.globals().take() == '')
# sliders, names, colours
for i in range(120): H.execute('W.park:SetParkEntranceAdultTicketPrice(%d) frame(0.02)' % i)
m = [x for x in H.globals().take().splitlines() if 'Ticket' in x]; [G.globals().recv(x) for x in m]; H.execute('frame(0.4)'); m2 = [x for x in H.globals().take().splitlines() if 'Ticket' in x]; [G.globals().recv(x) for x in m2]
check('curseur glisse pendant 2,4 s : une dizaine de messages, et la derniere valeur', 5 <= len(m + m2) <= 12 and G.eval('FARE') == 119, (len(m), m2, G.eval('FARE')))
for i in range(5): H.execute('frame(1) W.park:SetParkEntranceAdultTicketPrice(%d)' % (200 + i)); pump()
check('la fonction n\'est pas coupee ensuite', G.eval('FARE') == 204)
G.execute('api.ui2.SetEntityName(SHOP, "Chez | Léo")'); r = pump(); check('batiment renomme par l\'invite', H.eval('NAMES[SHOP]') == 'Chez / Léo' and r[0].startswith('OK'), (H.eval('NAMES[SHOP]'), r))
G.execute('api.ui2.SetEntityName(BOAR, "x")'); check('nom d\'un objet sans place : pas envoye, sans erreur', G.globals().take() == '')
H.execute('W.exhibits:SetExhibitAnimalName(%d, "Kermit")' % 140); r = pump(); check('animal de vivarium renomme', G.eval('FROG') == 'Kermit' and r[0].startswith('OK'), r)
r = G.globals().recv('SET|exhibits|SetExhibitAnimalNameUsingUID|-|suid-dead~sx'); check('... inconnu ici : refuse sans appeler le jeu', r.startswith('REFUSED'), r)
H.execute('W.staff:SetFlexiColourForStaffType(2, "Shirt", require("Vector3"):new(0.5, 0, 1))'); pump(); check('couleur d\'uniforme', G.eval('UNI') == '2Shirt0.5', G.eval('UNI'))
for q in (H, G): q.globals().take()
H.execute('W.rides:TestRide(rideId(2)) W.rides:SetTicketPrice(rideId(2), 350) api.track.SetRideName(api.track.GetTrackHolder(rideId(2)), "Petit train")')
for _ in range(3):
    for q in (H, G): q.globals().frame(0.5)
    pump()
check('a ride: tests started, ticket and name set by the host, on the same ride of the other game', G.eval('ride(2)') == H.eval('ride(2)') == 'testing 350 Petit train' and G.eval('ride(1)') == 'closed nil nil', (G.eval('ride(2)'), G.eval('ride(1)')))
G.execute('W.rides:OpenRide(rideId(1)) W.track:SetRideName(api.track.GetTrackHolder(rideId(1)), "Bateaux")')
for _ in range(3):
    for q in (H, G): q.globals().frame(0.5)
    pump()
check('the other ride opened and named by the guest, in the list of the rides', H.eval('ride(1)') == G.eval('ride(1)') == 'open nil Bateaux', (H.eval('ride(1)'), G.eval('ride(1)')))
H.execute('W.attractions:CloseAttraction(station(3))')
for _ in range(3):
    for q in (H, G): q.globals().frame(0.5)
    pump()
check('one station of a ride closed: the same one in the other game', G.eval('SOPEN') == H.eval('SOPEN') == -3, G.eval('SOPEN'))
H.execute('W.attractions:TestAttraction(station(2))')
for _ in range(3):
    for q in (H, G): q.globals().frame(0.5)
    pump()
check('a test started from the editor of the track: started in the other game', G.eval('SOPEN') == 20, G.eval('SOPEN'))
key = G.eval('MPZ.SetSync.RideKey(rideId(2))')
bad = [G.globals().recv('SET|rides|SetTicketPrice|%s|%s' % (key, v)) for v in ('n1e999', 'n-500', 'nnan', 'sabc', 'z', '')]
check('a price that is not one: refused, nothing reaches the game', all(x.startswith('REFUSED') for x in bad) and G.eval('ride(2)') == 'testing 350 Petit train', bad)
check('... a price with cents loses them', G.globals().recv('SET|rides|SetTicketPrice|%s|n350.5' % key).startswith('OK') and G.eval('ride(2)') == 'testing 350 Petit train', G.eval('ride(2)'))
G.execute('READY = false'); r = [G.globals().recv('SET|rides|%s|%s|' % (f, key)) for f in ('OpenRide', 'TestRide')]
check('a ride that cannot be opened or tested here: refused, not answered as done', all(x.startswith('REFUSED') for x in r) and G.eval('ride(2)') == 'testing 350 Petit train', r)
check('a ride that is not there: refused, the game holds', G.eval('recv("SET|rides|OpenRide|7.00,0.00,5.00|")').startswith('REFUSED') and G.eval('recv("SET|track|SetRideName|nil|sx")').startswith('REFUSED'))
# an exhibit animal kept in storage is in no exhibit yet: moved all the same; one that lives in both kinds of homes leaves its habitat
for q in (H, G): q.execute("""local X, A, D = W.exhibits, W.animals, W.animalsDataHelpers
  X.AnimalDataExists = function(_, u) return u == 'uid-shelf' or u == 'uid-dead' end
  X.IsAnimalUIDAlive = function(_, u) return u ~= 'uid-dead' end A.IsAlive = function(_, e) return e == BOAR end
  A.GetSpeciesFromGUID = function() return 'Boar' end A.GetSpeciesPlacementOptions = function() return true, true end
  A.RemoveAnimal = function(_, e) GONE = e == BOAR end TELE = {}
  MPZ.SetSync.tPrev['exhibits:TeleportExhibitAnimal'] = function(_, e, u) TELE[#TELE + 1] = tostring(u) end""")
ex = H.eval('MPZ.SetSync.Key(BOAR - 2 + 41)')
r = [G.globals().recv('SET|exhibits|TeleportExhibitAnimal|%s|s%s' % (ex, u)) for u in ('uid-frog', 'uid-shelf', 'uid-gone', 'uid-dead')]
check('an exhibit animal kept in storage goes to its exhibit in the other game; one that is gone is refused', [x[:2] for x in r] == ['OK', 'OK', 'RE', 'RE'] and G.eval('table.concat(TELE, ",")') == 'uid-frog,uid-shelf' and G.eval('GONE') is None, r)
r = G.globals().recv('SET|exhibits|TeleportExhibitAnimal|%s|sguid-boar' % ex)
check('... one that came from a habitat is removed there', r.startswith('OK') and G.eval('GONE') is True, r)
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
