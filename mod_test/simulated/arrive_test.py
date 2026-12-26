"""Animals brought from the hub (dev/link.lua) by three players, the game closed: no zoo replaces another one while an animal is in a crate, a
zoo that lacks animals of the host's is not taken, one that lost some in the load is taken back, and one player sends at a time.
The small game and network are those of sync_test.py; it says nothing about how the real game saves an animal.   python arrive_test.py"""
import os, sys
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
src = open(os.path.join(HERE, 'simulated', 'sync_test.py'), encoding='utf8').read()
src = src.replace('MPZ.bAutoLoad = true MPZ.Lobby = { tPeers', 'MPZ.SetSync = { Key = function(e) return "at" .. e end, Find = function(s) return tonumber(s:sub(3)) end } MPZ.bNoGuestLook = true MPZ.bLoadForAnimals = true MPZ.bAutoLoad = true MPZ.Lobby = { tPeers')
src = src[:src.index("game(0); G[0].execute('PARK")]
# animals: guid -> "home" or "box"; a zoo saved with one in a box comes without it once loaded in another game
src = src.replace('''local function copy() ''', '''W.animalsDataHelpers = { AnimalListType_Habitat = 1, GetAllAnimalEntities = function() local r = {} if MPZ.Link and MPZ.Link.InHub() then return r end for g in pairs(PARK.animals) do r[#r + 1] = g end return r end }
W.animals = { IsAlive = function() return true end, EntityIDToAnimalGUID = function(_, e) return e end, IsAnimalBoxed = function(_, e) return PARK.animals[e] == "box" end,
  AnimalGUIDToEntityID = function(_, g) return PARK.animals[g] and g or nil end, GetAssignedHabitatEntityID = function(_, e) return HOME[e] or 1 end,
  CanTransportToEntity = function() return true, 8 end, ClaimBoxing = nop, AttemptRequestToTransportAnimalToTarget = function(_, e, h) HOME[e] = h MOVED = (MOVED or "") .. e .. ">" .. h .. ";" return true end,
  GetAnimalTransportData = function(_, e) return { bHasTransportJob = PARK.animals[e] == "box" } end }
W.habitat = { GetHabitats = function() return { 1 } end, GetAnimalsInHabitat = function() return W.animalsDataHelpers.GetAllAnimalEntities() end }
HOME = {}
W.facilities = { GetAllExhibitEntityIDs = function() return {} end }
W.ModeHelperComponent.GetCurrentMode = function() return PLACING and { tSelectedAnimals = PLACING } or {} end
W.money = { c = 1000, GetCash = function(m) return m.c end, SetCash = function(m, v) m.c = v end, GetConservationCredits = function() return 0 end, SetConservationCredits = nop }
local function copy() ''')
src = src.replace('api.entity = any()', 'api.entity = any() '+'''api.planetHub = { MarketUISetAnimalToBeSentToZoo = function(id) SENTHUB = (SENTHUB or "") .. id .. ";" end, StorageUISetAnimalsToBeSentToZoo = nop }''')
src = src.replace('SaveParkToFile = function()', 'SaveParkToFile = function(_, f)').replace('DISK = c return true end', 'for g, s in pairs(c.animals) do if s == "box" then c.animals[g] = nil end end FILES[f] = c if f:find("sync") then DISK = c end return true end')
src = src.replace('RequestLoadParkFromFile = function()', 'RequestLoadParkFromFile = function(_, f) LOADFILE = f')
src = src.replace('PARK = { parts', 'PARK = { animals = {}, parts').replace('{ parts = {}, staff', '{ animals = {}, parts = {}, staff')
src = src.replace("g.LOADPARK = lambda: deep(L, G[0].globals().DISK)", "g.LOADPARK = lambda: loadpark(k)")
# the file of a guest's zoo goes to the host
src = src.replace("for d in G:\n                    if d and d in UP and m >> d & 1", "if k: G[0].execute('IN[#IN + 1] = { %d, \"FILE|BEGIN|1000\" } IN[#IN + 1] = { %d, \"FILE|END|1000\" }' % (k, k)); FROMG[0] = k; continue\n                FROMG[0] = 0\n                for d in G:\n                    if d and d in UP and m >> d & 1")
FROMG = [0]; LOSE = []
def loadpark(k):
    L = G[k]; f = L.globals().LOADFILE
    p = L.globals().FILES[f] if 'before' in f else G[FROMG[0]].globals().DISK
    r = deep(L, p)
    if k == 0 and LOSE and 'before' not in f: r.animals[LOSE.pop()] = None
    return r
exec(src)
def zoo(k): return ' '.join(sorted(k2 + ('*' if v == 'box' else '') for k2, v in G[k].globals().PARK.animals.items()))
def zoos(): return [zoo(k) for k in sorted(G)]
def hub(k): G[k].execute('MPZ.Link.InHub = function() return true end'); frames(12)
def back(k): G[k].execute('MPZ.Link.InHub = function() return false end')
def send(k, a): G[k].execute('api.planetHub.MarketUISetAnimalToBeSentToZoo("%s")' % a)
def said(k, s): return any(s in x for x in G[k].globals().MPZ.Lobby.SAID.values())
def arrive(k, *g):   # what the game does with animals sent: in crates, to be placed
    G[k].execute(''.join('PARK.animals.%s = "box" ' % x for x in g) + 'PLACING = { %s }' % ', '.join('"%s"' % x for x in g))
def home(k, *g): G[k].execute(''.join('PARK.animals.%s = "home" ' % x for x in g) + 'PLACING = nil')
game(0); G[0].execute('PARK = { animals = { hare1 = "home", hare2 = "home" }, parts = { [1] = 10 }, staff = {}, zones = {} } MPZ.Link.Start("host")')
frames(100); join(1); frames(400); join(2); frames(600)
check('three players in the same zoo', zoos() == ['hare1 hare2'] * 3 and state() == [IDLE] * 3, zoos())
# a guest brings two animals; one takes long to get home
frames(200); hub(1); frames(30); check('a guest whose zoo is the host\'s is not told that it lacks animals on its way into the hub', not any(s.startswith('HANDOFF|LACK') for _, _, s in WIRE), [s for _, _, s in WIRE if 'HANDOFF' in s])
check('the others are told whose turn it is', G[2].eval('MPZ.Link.ArrivalsTaken()') is not None and host('MPZ.Link.ArrivalsTaken()') is not None and G[1].eval('MPZ.Link.ArrivalsTaken()') is None)
send(1, 'a1'); check('the first one in the hub may send', G[1].globals().SENTHUB == 'a1;')
hub(0); check('the host is told on its way in', said(0, 'wait for their turn'))
send(0, 'b1'); check('the host\'s send is held, and it says so', host('SENTHUB') is None and said(0, 'NOT SENT'))
arrive(1, 'cat1', 'cat2'); back(1); back(0); frames(200); n = host('LOADS'); G[1].execute('PLACING = nil PARK.animals.cat1 = "home"'); frames(2400)
check('one still in its crate: the zoo is not shared', host('LOADS') == n and zoo(0) == 'hare1 hare2', (host('LOADS'), zoos()))
home(1, 'cat2'); frames(2500)
check('all at home: everybody has all the animals', zoos() == ['cat1 cat2 hare1 hare2'] * 3 and state() == [IDLE] * 3, (zoos(), state()))
check('the held player is told when its turn has come', said(0, 'It is your turn'))
hub(0); send(0, 'b1'); check('... and its send goes through', host('SENTHUB') == 'b1;'); arrive(0, 'bint1', 'bint2'); back(0); frames(300)
home(0, 'bint1', 'bint2'); frames(2500); check('the host\'s animals reach everybody', zoos() == ['bint1 bint2 cat1 cat2 hare1 hare2'] * 3, zoos())
# a birth in the host's zoo that the guest never received
G[0].execute('PARK.animals.baby = "home"'); hub(2); G[2].execute('SENTHUB = nil'); send(2, 'a2'); n = G[2].globals().LOADS
check('a guest whose zoo lacks an animal of the host\'s: its send is held', G[2].globals().SENTHUB is None and said(2, 'brought up to date first'))
WIRE.clear(); back(2); frames(1500); check('... its zoo is brought up to date, then it is told to send', G[2].globals().LOADS == n + 1 and 'baby' in zoo(2) and said(2, 'It is your turn'), (zoos(), G[2].globals().LOADS - n))
# ... and one after the animals were sent
G[0].execute('MPZ.Link.Resync()'); frames(900)
hub(1); send(1, 'a2'); arrive(1, 'dog1'); G[0].execute('PARK.animals.baby2 = "home"'); back(1); frames(100); home(1, 'dog1'); n = host('LOADS'); frames(2500)
check('a guest\'s zoo that lacks an animal of the host\'s is not taken', host('LOADS') == n and 'baby2' in zoo(0) and said(1, 'Your zoo did not have'), (zoos(), host('LOADS')))
check('... and that guest has the host\'s animals', 'baby2' in zoo(1) and 'hare1' in zoo(1) and state() == [IDLE] * 3, (zoos(), state()))
G[0].execute('MPZ.Link.Resync()'); frames(900)
# an animal lost in the load itself
hub(2); send(2, 'a3'); arrive(2, 'owl1'); back(2); frames(100); home(2, 'owl1'); LOSE.append('hare1'); n = host('LOADS'); frames(4000)
check('animals lost in the load: the host\'s own zoo is put back', host('LOADS') == n + 2 and 'before' in host('LOADFILE') and all('hare1' in z and 'baby' in z for z in zoos()) and state() == [IDLE] * 3, (zoos(), host('LOADS') - n, state()))
# the host moves an animal of its own while a guest shares
G[0].execute('PARK.animals.hare2 = "box"'); hub(1); send(1, 'a4'); arrive(1, 'emu1'); G[1].execute('HOME.emu1 = 2'); back(1); frames(100); home(1, 'emu1'); n = host('LOADS'); frames(1500)
check('an animal of the host\'s in a crate: the guest waits', host('LOADS') == n and 'emu1' in zoo(1), (zoos(), host('LOADS') - n))
G[0].execute('PARK.animals.hare2 = "home"'); frames(2500); check('... then it is shared', all('emu1' in z and 'hare2' in z and '*' not in z for z in zoos()) and state() == [IDLE] * 3, (zoos(), state()))
check('an animal that comes out in another habitat is sent to its own, that one alone', host('MOVED') == 'emu1>2;', host('MOVED'))
# the guest goes back to the hub before the host has taken its zoo: the session starts again once it is back, never on the zoo in the background
G[1].execute('NSTART = 0 local f = MPZ.log MPZ.log = function(s) if s:find("session start %->") then NSTART = NSTART + 1 if MPZ.Link.bInHub then BADSTART = true end end return f(s) end')
hub(1); send(1, 'a5'); arrive(1, 'yak1'); back(1); frames(100); home(1, 'yak1')
for _ in range(3000):
    frames(1)
    if G[1].eval('MPZ.Link.sHandoff ~= nil'): break
hub(1); frames(1500)
check('a guest in the hub when its zoo is taken: no session is started there', G[1].eval('NSTART') == 0 and G[1].eval('MPZ.Link.bRebaseLate') is True and 'yak1' in zoo(0), (G[1].eval('NSTART'), G[1].eval('MPZ.Link.bRebaseLate'), zoos()))
n = G[1].globals().LOADS; G[0].execute('MPZ.Link.Need(1)'); frames(900); check('... it is not made to load a zoo behind the hub', G[1].globals().LOADS == n and G[1].eval('MPZ.Link.bInHub') is True, G[1].globals().LOADS - n)
back(1); frames(2500); check('... it starts on the way back, and all is shared', G[1].eval('NSTART') >= 1 and not G[1].eval('BADSTART') and all('yak1' in z for z in zoos()) and state() == [IDLE] * 3, (G[1].eval('NSTART'), G[1].eval('BADSTART'), zoos(), state()))
# three animals sent to a habitat, which the game makes one after another: the first is home long before the others exist
n = host('LOADS'); hub(1); send(1, 'b7'); back(1); G[1].execute('for _, g in ipairs({ "ox1", "ox2", "ox3" }) do MPZ.Link.Took(g, true) end'); home(1, 'ox1'); frames(1500)
check('animals still to be made: the zoo waits for them', host('LOADS') == n, (host('LOADS') - n, zoos()))
home(1, 'ox2'); frames(300); G[1].execute('MPZ.Link.Took("ox3", false)'); frames(2500)
check('... then it is shared, one sold on the way is not waited for', all('ox1' in z and 'ox2' in z for z in zoos()) and state() == [IDLE] * 3, (zoos(), state()))
# somebody joins while the host's animals are on their way: the zoo comes at once, and again with the animals
def rejoin(k):
    del G[k]; UP.discard(k); G[0].execute('IN = {} EV[#EV + 1] = -%d' % k); frames(60); join(k)
hub(0); send(0, 'c1'); arrive(0, 'fox1'); back(0); frames(100); G[0].execute('PLACING = nil'); rejoin(2); frames(700)
check('a player who joins while animals are on their way gets the zoo at once', G[2].globals().LOADS == 1 and 'hare1' in zoo(2) and 'fox1*' in zoo(0), (G[2].globals().LOADS, zoos()))
home(0, 'fox1'); frames(2500); check('... and the new animals after', all('fox1' in z and '*' not in z for z in zoos()) and state() == [IDLE] * 3, (zoos(), state()))
hub(1); send(1, 'c2'); arrive(1, 'fox2'); back(1); frames(100); G[1].execute('PLACING = nil'); rejoin(2); frames(700)
check('... a guest\'s animals on their way: the same', G[2].globals().LOADS == 1 and 'hare1' in zoo(2) and 'fox2*' in zoo(1), (G[2].globals().LOADS, zoos()))
home(1, 'fox2'); frames(3000); check('... and those come to everybody after', all('fox2' in z and '*' not in z for z in zoos()) and state() == [IDLE] * 3, (zoos(), state()))
hub(0); rejoin(2); frames(200); check('the host is in the hub: the player who joins is told why it waits', G[2].globals().LOADS == 0 and any(d == 2 and s == 'LOBBY|AWAY|1' for _k, d, s in WIRE), G[2].globals().LOADS)
back(0); frames(900); check('... and gets the zoo when the host is back', G[2].globals().LOADS >= 1 and state() == [IDLE] * 3, (G[2].globals().LOADS, state()))
# the host's zoo arrives while a guest is bringing animals (the host's game had stopped, 26/12/2026): no share of a zoo without them, no false bill
hub(1); send(1, 'c3'); arrive(1, 'fox3'); G[1].execute('MPZ.Link.tReady = nil'); back(1); G[0].execute('MPZ.Link.tPeers[1].bJoins = true MPZ.Link.Need(1)'); frames(60); G[1].execute('PLACING = nil'); n, m = host('LOADS'), host('api.world.GetWorldAPIs().money.c'); G[1].execute('api.world.GetWorldAPIs().money.c = 100')
frames(3000)
check('the zoo comes before the animals a guest brings: the host does not load for nothing, its money stays', host('LOADS') == n and host('api.world.GetWorldAPIs().money.c') == m and state() == [IDLE] * 3, (host('LOADS') - n, m, host('api.world.GetWorldAPIs().money.c'), zoos(), state()))
# nobody loads the zoo for the host's animals
G[0].execute('MPZ.Link.Resync()'); frames(900)
for k in G: G[k].execute('MPZ.bLoadForAnimals = nil')
n = [G[k].globals().LOADS for k in G]; hub(0); send(0, 'd1'); arrive(0, 'gnu1'); back(0); frames(100); home(0, 'gnu1'); frames(2500)
check('the host brings an animal: nobody loads', [G[k].globals().LOADS for k in G] == n and 'gnu1' in zoo(0) and state() == [IDLE] * 3 and host('MPZ.Link.ArrivalsTaken()') is None, ([G[k].globals().LOADS for k in G], n, zoos(), state()))
G[1].execute('MPZ.Link.Resync()'); frames(900); check('... a player who asks for it has the animal, that one alone loaded', 'gnu1' in zoo(1) and [G[k].globals().LOADS for k in (0, 2)] == [n[0], n[2]], (zoos(), n))
# nor for a guest's (driftsync.lua makes them at the host, see drift_animals_test.py; here: when it is called, and that no zoo moves)
G[1].execute("""MPZ.bNoGuestLook = nil MPZ.Drift = MPZ.Drift or {} TICKS = 0 MPZ.Drift.Give = function(t, set, c) GAVE = "" for g in pairs(t) do GAVE = GAVE .. g end BEFORE, SPENT = MPZ.Link.tBefore, c MPZ.Link.tGive = { rec = {} } return true end
  MPZ.Drift.GiveTick = function() TICKS = TICKS + 1 if TICKS == 3 then MPZ.Link.tGive = nil MPZ.Link.GiveDone() end end""")
frames(300); n = [G[k].globals().LOADS for k in G]; WIRE.clear(); hub(1); frames(30); send(1, 'e1'); G[1].execute('api.world.GetWorldAPIs().money.c = 700'); arrive(1, 'kiwi1'); back(1); frames(150); home(1, 'kiwi1'); frames(1500)
check('a guest brings an animal: told one by one, nobody loads', G[1].globals().GAVE == 'kiwi1' and G[1].globals().TICKS == 3 and [G[k].globals().LOADS for k in G] == n and state() == [IDLE] * 3, (G[1].globals().GAVE, G[1].globals().TICKS, [G[k].globals().LOADS for k in G], n))
check('... with what it had before the hub and what it spent, and its turn is over', G[1].eval('BEFORE and BEFORE.hare1 and not BEFORE.kiwi1') is True and G[1].globals().SPENT is not None and host('MPZ.Link.ArrivalsTaken()') is None and any(s == 'HANDOFF|HUB|1|?' for _, _, s in WIRE), (G[1].globals().SPENT, host('MPZ.Link.ArrivalsTaken()')))
# a player who leaves from the hub does not keep the turn
hub(2); UP.discard(2); G[0].execute('EV[#EV + 1] = -2'); frames(60); check('a player who leaves gives its turn back', host('MPZ.Link.ArrivalsTaken()') is None)
print('%d / %d' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
