"""Checks of guestsync.lua without the game: what the windows of the visitors read is what the host's game says, in the games of two guests.
    python guests_test.py"""
import os, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); SRC = open(os.path.join(HERE, 'dev', 'guestsync.lua'), encoding='utf8').read()
class Game:
    def __init__(s, peer, shift, people):
        s.L = lupa.LuaRuntime(unpack_returned_tuples=True); g = s.g = s.L.globals(); g.PEER = peer; g.SH = shift; g.N = people
        s.L.execute("""NOW, SENT, TASKS, BRAINS, FORMS, STOPS = 0, {}, {}, { [500 + SH] = "g-1", [501 + SH] = "g-2" }, { [70 + SH] = "1.00,2.00,3.00#1", [71 + SH] = "9.00,2.00,3.00#1", [72 + SH] = "5.00,2.00,3.00#1" }, 0
        EX = { [600 + SH] = 77, [601 + SH] = 78 }
        local function date(n) return { DifferenceTo = function(_, o) return o.n - n end, n = n } end
        local function thoughts(n, e) local r = {} for i = 1, math.min(n, 4) do r[i] = { nCount = N - i, sName = "[Name|" .. i .. "]", sUIString = "[Thought_" .. i .. ":reference=[A%B]m]" .. (e or ""), sSubject = "Entry", nQuality = i % 3, nCategory = 1, nHappinessChange = 0.25, referenceEntity = i == 1 and 70 + SH or i == 2 and 500 + SH or i == 3 and 999 or nil, oDate = date(NOW) } end return r end
        G = { GetNumGuestsInsidePark = function() return N end, GetGuestAverageHappiness = function() return N / 1000 end,
          GetGlobalAverageNeeds = function(_, t) t = t or {} t.nHappiness = N / 1000 t.nHunger = 0.5 return t end,
          GetGuestBrainStats = function() return { nTotalGuests = N, tAdults = { nTotal = N * 1234567, nGuestCount = N }, tTeens = { nTotal = 0 } } end,
          GetFavouriteSpeciesFromGuestThoughts = function(_, n) local r = {} for i = 1, math.min(n, 4) do r[i] = "Sp" .. (N + i) end return r end,
          GetGlobalThoughtSummary = function(_, n, e, m) if e then return thoughts(n, "@" .. (FORMS[e] or BRAINS[e])), N, {} end return thoughts(n), N, { nPositivePercentage = N / 10, sTrendingSpecies = "Boar", nTrendingAnimalID = 501 + SH, nTrendingShopID = 71 + SH } end,
          GetGlobalThoughtSummaryForEntities = function(_, n, t, m) local k = {} for _, e in ipairs(t) do k[#k + 1] = tostring(FORMS[e] or BRAINS[e] or EX[e]) end table.sort(k) return thoughts(n, "@" .. table.concat(k, "&")), N end,
          GetGlobalAverageNeedHistory = function() return { { nHunger = 0 / 0 }, { nHunger = N / 1000 } } end, GetGlobalThoughtsHistory = function() return { { nPositiveThoughtsPercentage = N / 10 } } end }
        local function sum(n) return { nShops = n * 10.5, nParkEntranceTickets = n, nWages = -7, PerAnimal = { Boar = n } } end
        MON = { GetSummaryForPeriod = function(_, n) if n == 1 then return sum(N) end if n == 2 and not FIRST then return sum(N + 1) end end, GetLifetimeSummary = function() return sum(N * 100) end,
          GetSummaryForAllQuarters = function(_, t, a, n) if type(n) ~= "number" then error("THE GAME STOPS") end for y = 1, 2 do t[y] = {} for q = 1, 4 do if y * 4 + q <= (LASTQ or 12) then t[y][q] = sum(N + y * 10 + q) if ONLY then t[y][q][ONLY] = N end a[#a + 1] = y * 4 + q end end end return t, a, 2, 8, 1, 4 end }
        -- (as the window of the finances: each line of the last season is added up over all of them, a missing one is an error)
        function addUp() local t = MON:GetSummaryForAllQuarters({}, {}, 0) local s = 0 for _, k in ipairs({ "nShops", ONLY or "nWages", "Animal_Host" }) do for _, y in pairs(t) do for _, q in pairs(y) do s = s + q[k] end end end return s end
        MON.GetSummaryForLastNQuarters = function(_, n, p) if p <= 3 then return { nProfit = N * 100 + n * 10 + p, nWages = -N } end end
        BOX = 40 + SH   -- (a donation box; each game has its own number for it)
        local function isBox(id) if id ~= BOX then error("THE GAME STOPS") end end
        DON = { GetDonationBoxSpeciesThisSeason = function(_, id) isBox(id) return { { sSpecies = "Boar", nAmount = N }, N > 500 and { sSpecies = "Lynx", nAmount = N * 2 } or nil } end,
          GetDonationBoxSeasonTrivia = function(_, id) isBox(id) return { nLastDonation = N, nLargestDonation = N * 3, nNumLastSeasonDonations = 4 } end }
        function donations() return dump(DON:GetDonationBoxSpeciesThisSeason(BOX)) .. dump(DON:GetDonationBoxSeasonTrivia(BOX)) end
        function profit() local r = "" for p = 1, 4 do r = r .. dump(MON:GetSummaryForLastNQuarters(1, p)) end return r end
        FAC = { GetAllExhibitEntityIDs = function() return { 72 + SH } end, GetAllFacilityEntityIDs = function() return MADE and { 71 + SH, 99 } or { 71 + SH } end, GetUIFacilityData = function() if MADE then STOPPED = true error("THE GAME STOPS") end return { [71 + SH] = { nUsage = 0.5, sName = "here " .. SH, nSales = N * 9, nRevenue = N * 5 } } end,
          GetSeasonTrivia = function(_, e) ASKED = (ASKED or 0) + 1 if e ~= 71 + SH then error("THE GAME STOPS") end return N, { nSales = N, nRevenue = N * 3 }, { nSales = 1, nRevenue = N }, { nSales = N * 9, nRevenue = N * 5 }, "opened here " .. SH end }
        RAWM, RAWF = {}, {} for k, f in pairs(MON) do RAWM[k] = f end for k, f in pairs(FAC) do RAWF[k] = f end
        function money() local a = {} local t = MON:GetSummaryForAllQuarters({}, a, 0) return dump(MON:GetSummaryForPeriod(1)) .. dump(MON:GetSummaryForPeriod(2)) .. dump(MON:GetLifetimeSummary()) .. dump(t) .. dump(a) end
        function list() local x = FAC:GetUIFacilityData()[71 + SH] return x.nSales .. " " .. x.nRevenue .. " " .. x.nUsage, x.sName end
        function sales() local a, b, c, d, o = FAC:GetSeasonTrivia(71 + SH) return a .. dump(b) .. dump(c) .. dump(d), o end
        RAWG = {} for k, f in pairs(G) do RAWG[k] = f end
        P = { GetParkVisitorSeasonStats = function() return N * 2, 0, N * 9, N * 3 end, GetTimeOfMonth = function() return date(NOW + 2) end }
        api = { undo = { IsBusy = function() return false end, IsPreviewingChangeList = function() return MADE == true end }, world = { GetWorldAPIs = function() return { guests = G, park = P, habitat = { GetHabitats = function() return { 70 + SH } end, GetAnimalsInHabitat = function() return { 500 + SH, 501 + SH } end }, facilities = FAC, money = MON, scenery_guests = DON, scenery = { IsDonationsBox = function(_, id) return id == BOX end }, exhibits = { EntityIsExhibitAnimal = function(_, e) return EX[e] ~= nil end, ExhibitAnimalEntityIDToUID = function(_, e) if not EX[e] then error("THE GAME STOPS") end return EX[e] end, GetAnimalsInExhibit = function() local r = {} for e in pairs(EX) do r[#r + 1] = { nEntityID = e } end return r end }, animalsDataHelpers = { GetAllAnimalEntities = function() local r = {} for e in pairs(BRAINS) do r[#r + 1] = e end return r end },
            animals = { HasAnimalBrain = function(_, e) return BRAINS[e] ~= nil end, EntityIDToAnimalGUID = function(_, e) if not BRAINS[e] then error("THE GAME STOPS") end return BRAINS[e] end },
            transform = { HasTransform = function(_, e) return FORMS[e] ~= nil end } } end },
          time = { GetTotalTimeUnscaled = function() return NOW end }, task = { Spawn = function(f) return coroutine.create(f) end, YieldFrame = coroutine.yield } }
        MPZ = { log = function() end, sCoopPeer = PEER, tTasks = TASKS, Coop = { H = {}, Exists = function(id) return id == BOX end, TheirId = function(k, id) if id == BOX then return 40 end end, N = { send = function(s) SENT[#SENT + 1] = s end } },
          SetSync = { PeekKey = function(e) return FORMS[e] end, PeekFind = function(k) for e, x in pairs(FORMS) do if x == k then return e end end end } }
        function frames(n) for i = 1, n do NOW = NOW + 0.05 for _, t in ipairs(TASKS) do if coroutine.status(t) ~= "dead" then local ok, e = coroutine.resume(t) if not ok then error(e) end end end end end
        function recv(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end return MPZ.Coop.H[a[1]](a) end
        function dump(v) if type(v) ~= "table" then if v ~= v then return "nan" end if type(v) == "number" then return string.format("%.6g", v) end return tostring(v) end if v.DifferenceTo then return "age" .. string.format("%.3g", v:DifferenceTo({ n = NOW + 2 })) end local ks, r = {}, {} for k in pairs(v) do ks[#ks + 1] = tostring(k) end table.sort(ks) for _, k in ipairs(ks) do local x = v[k] if x == nil then x = v[tonumber(k)] end r[#r + 1] = k .. "=" .. dump(x) end return "{" .. table.concat(r, " ") .. "}" end
        -- all a window reads; entity ids as the names of what they are (the number 999 is nothing here)
        function names(v) if type(v) ~= "table" then return v end for _, k in ipairs({ "referenceEntity", "nTrendingAnimalID", "nTrendingShopID" }) do if v[k] then v[k] = FORMS[v[k]] or BRAINS[v[k]] end end for _, x in pairs(v) do if type(x) == "table" and not x.DifferenceTo then names(x) end end return v end
        function window() local r = {} local function add(...) for i = 1, select("#", ...) do r[#r + 1] = dump(names((select(i, ...)))) end end
          add(G:GetNumGuestsInsidePark()) add(G:GetGuestAverageHappiness()) add(G:GetGlobalAverageNeeds({})) add(P:GetParkVisitorSeasonStats()) add(G:GetGuestBrainStats()) add(G:GetFavouriteSpeciesFromGuestThoughts(3))
          add(G:GetGlobalThoughtSummary(10)) add(G:GetGlobalAverageNeedHistory()) add(G:GetGlobalThoughtsHistory()) return table.concat(r, " ") end
        function shop() return dump(names((G:GetGlobalThoughtSummary(2, 71 + SH, 0.005)))) end
        function habitat() return dump(names((G:GetGlobalThoughtSummaryForEntities(3, { 500 + SH, 70 + SH, 501 + SH }, 0.001)))) end
        function habitatOpens() return dump(names((G:GetGlobalThoughtSummaryForEntities(5, { 500 + SH, 501 + SH, 70 + SH }, 0.001)))) end
        function exhibit() return dump(names((G:GetGlobalThoughtSummaryForEntities(5, { 600 + SH, 601 + SH, 72 + SH }, 0.001)))) end""")
        s.L.execute(SRC)
    def take(s): t = s.g.SENT; r = [t[i] for i in range(1, len(t) + 1)]; s.L.execute('SENT = {}'); return r
SIZE = []
def net(h, gs, sec):
    for _ in range(int(sec / 0.05)):
        for x in [h] + gs: x.g.frames(1)
        for m in h.take():
            SIZE.append(len(m))
            for x in gs: x.g.recv(m)
        for x in gs:
            for m in x.take():
                r = h.g.recv(m)
                if not r.startswith('OK'): x.g.recv(r)
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)[:900]))
h, a, b = Game(None, 0, 300), Game('ip', 1000, 210), Game('ip', 5000, 480)
check('before: each game shows its own visitors', len({x.g.window() for x in (h, a, b)}) == 3)
net(h, [a, b], 1); w = [x.g.window() for x in (h, a, b)]
check('the window of the visitors: the same for the host and both guests', w[0].replace('referenceEntity=999 ', '') == w[1] == w[2] or w[1] == w[2] and w[0] == w[1], '\n'.join(w))
check('... with the animal and the shop of each game behind the thoughts', 'referenceEntity=1.00,2.00,3.00#1' in w[1] and 'referenceEntity=g-1' in w[1] and 'nTrendingAnimalID=g-2' in w[1] and 'nTrendingShopID=9.00' in w[1], w[1])
h.g.N = 555; net(h, [a, b], 3); w = [x.g.window() for x in (h, a, b)]
check('the numbers change at the host: they follow', w[1] == w[2] and w[1].startswith('555 0.555') , w)
s0 = (a.g.shop(), a.g.habitat()); net(h, [a, b], 1); s1 = [(x.g.shop(), x.g.habitat()) for x in (h, a)]
check('the thoughts about one shop: the own ones first, those of the host a moment later', s0[0] != s1[1][0] and s1[1][0] == s1[0][0], (s0[0], s1))
check('the thoughts about a habitat and its animals: the same', s1[1][1].replace(' ', '') == s1[0][1].replace(' ', ''), s1)
check('the window of a habitat reads once, when it opens: already the thoughts of the host', 'g-1' in b.g.habitatOpens() and b.g.habitatOpens() == h.g.habitatOpens(), (b.g.habitatOpens(), h.g.habitatOpens()))
a.g.exhibit(); net(h, [a, b], 1); check('an exhibit, with its animals', '77&78' in a.g.exhibit() and a.g.exhibit() == h.g.exhibit(), a.g.exhibit())
a.g.money(); a.g.sales(); net(h, [a, b], 1)
check('the finances: seasons, whole history and species as in the host game', a.g.money() == h.g.money(), (a.g.money()[:300], h.g.money()[:300]))
check('the sales of a shop as well; the day it opened stays its own', a.g.sales()[0] == h.g.sales()[0] and a.g.sales()[1] == 'opened here 1000', (a.g.sales(), h.g.sales()))
check('the list of the facilities: the same sales, and its own names', a.g.list()[0] == h.g.list()[0] and a.g.list()[1] == 'here 1000', (a.g.list(), h.g.list()))
check('the window of a shop reads once, when it opens: already those of the host, for a guest that never looked', b.g.sales()[0] == h.g.sales()[0], (b.g.sales(), h.g.sales()))
a.g.donations(); a.g.profit(); net(h, [a, b], 1); a.g.donations(); a.g.profit(); net(h, [a, b], 5); d = [(x.g.donations(), x.g.profit()) for x in (h, a)]
check('a donation box, under its number in each game: the same', d[0][0] == d[1][0] and 'Lynx' in d[1][0], d)
check('an objective about the profit reads the same seasons', d[0][1] == d[1][1] and '555' in d[1][1], d)
for q in ('@D;999', '@D;x', '@L;0;1', '@L;1;99', '@L;1;4', '@L;1', '@D;'): h.g.recv('GUESTQ|' + q)
check('a question about a box or a season there is not: no answer, no error', h.g.MPZ.GuestSync.sErr is None, h.g.MPZ.GuestSync.sErr)
h.L.execute('ONLY = "Animal_Host"'); a.L.execute('ONLY, LASTQ = "Animal_Here", 11'); a.g.money(); net(h, [a, b], 12); a.g.money(); net(h, [a, b], 1)
try: r = a.g.addUp()
except Exception as e: r = str(e)
check('a season or a species that only one game has: the window adds up all the same', isinstance(r, (int, float)) and a.L.eval('MON:GetSummaryForAllQuarters({}, {}, 0)[2][4] == nil') is True, r); h.L.execute('ONLY = nil'); a.L.execute('ONLY, LASTQ = nil, nil')
h.L.execute('FIRST = true'); a.L.execute('FIRST = true'); net(h, [a, b], 3); check('no season before this one: none here either', a.L.eval('MON:GetSummaryForPeriod(2) == nil') is True); h.L.execute('FIRST = nil'); a.L.execute('FIRST = nil')
net(h, [a, b], 20); a.take(); a.g.frames(200); t = a.take(); check('the windows are closed: only the habitat and the shop are asked for, now and then', len(t) <= 1 and all(m.count('|') == 3 and '@M' not in m for m in t), t)
a.g.frames(1400); check('the host is away for more than a minute: the game shows its own visitors', a.g.window().startswith('210 0.21'), a.g.window()[:60])
c = Game('ip', 9000, 77); a.take(); net(h, [a, b, c], 0.2); check('a guest arrives: it has everything at once', c.g.window() == b.g.window(), c.g.window()[:80])
h.L.execute('MPZ.Link = { tPeers = {} }'); h.take(); h.g.N = 556; h.g.frames(400); check('the host alone: nothing is read nor sent', h.take() == []); h.L.execute('MPZ.Link.tPeers[1] = { bHello = true }'); net(h, [a, b], 3)
a.L.execute('for i = 1, 5 do local t = G:GetGlobalThoughtSummary(10) t[1].referenceEntity = "spoilt" t[1].sName = nil end'); check('what a window writes in what it read changes nothing', a.g.window() == b.g.window())
L = a.L; L.execute('FORMS[1070] = nil'); check('a place sold here since: no pin, never an unknown object', 'referenceEntity=1.00' not in a.g.window() and a.g.window() != b.g.window())
SIZE.clear(); net(h, [a, b], 40); check('nothing changes: next to nothing is sent', len(SIZE) <= 26 and max(SIZE) < 20000, (len(SIZE), max(SIZE)))
bad = ['GUESTS', 'GUESTS|IN', 'GUESTS|IN|', 'GUESTS|IN|n', 'GUESTS|THO|{{{{{{{{{{', 'GUESTS|NEEDS|{s9:x', 'GUESTS|FAV|s999999999:x', 'GUESTS|TH|{zz}', 'GUESTS|XX|%zz', 'GUESTA|IN|?', 'GUESTA|@S;p9|{}', 'GUESTA|@M|n1;', 'GUESTS|BRAIN|{n?;b1}']
r = []
for m in bad:
    try: r.append(a.g.recv(m))
    except Exception as e: r.append('ERROR ' + str(e))
check('bad messages are refused without harm', all(x == 'OK|GUESTS' for x in r) and a.g.window().startswith('556 0.556'), (r, a.g.window()))
r = []
for m in ['GUESTQ', 'GUESTQ|', 'GUESTQ|Q', 'GUESTQ|Q99,0;p1', 'GUESTQ|Q5,0;p7.00#1', 'GUESTQ|Q5,0;ag-9', 'GUESTQ|@S;p1.00,2.00,3.00#1', 'GUESTQ|@S;', 'GUESTQ|@S;zz', 'GUESTQ|@X', 'GUESTQ|Q5,...;ag-1', 'GUESTQ|' + 'Q5,0;x|' * 50]:
    try: r.append(h.g.recv(m))
    except Exception as e: r.append('ERROR ' + str(e))
check('bad questions as well, and never about an object that is not there', all(x == 'OK|GUESTS' for x in r), r)
net(h, [a, b], 21); check('after them the window is right again', b.g.window() == w[2] or b.g.window().startswith('556 '), b.g.window())
for x in (h, a, b): x.L.execute('MADE = true')
r = [x.g.list()[0] for x in (h, a)]; net(h, [a, b], 30)
check('a building is being made: its list is not read, neither by the mod nor for the window, which keeps what it showed', all(r) and not any(x.g.STOPPED for x in (h, a, b)), r)
for x in (h, a, b): x.L.execute('MADE = nil')
check('... then read again', a.g.list()[0] == h.g.list()[0])
a.L.execute('MPZ.GuestSync.Uninstall()'); check('the co-op is left: the game reads its own visitors again', a.g.window().startswith('210 0.21') and a.L.eval('(function() for x, y in pairs({ [RAWG] = G, [RAWM] = MON, [RAWF] = FAC }) do for k, f in pairs(x) do if y[k] ~= f then return false end end end return true end)()'))
check('no error kept', h.L.eval('MPZ.GuestSync.sErr') is None and b.L.eval('MPZ.GuestSync.sErr') is None, (h.L.eval('MPZ.GuestSync.sErr'), b.L.eval('MPZ.GuestSync.sErr')))
print('%d / %d reussis' % (ok, n)); raise SystemExit(0 if ok == n else 1)
