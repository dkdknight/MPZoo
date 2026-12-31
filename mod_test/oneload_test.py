"""Offline test of the synchronisation (dev/link.lua) with the real session core (dev/coop.lua), staffsync.lua and zonesync.lua, the game closed: three Lua
states (a host, two guests), a small imitation of the game around them and a fake network. Who loads the zoo and when: the player who needs it, alone, while
the others play on. It says nothing about how the real game loads or saves.   python oneload_test.py"""
import os, re, sys
try: from lupa.lua53 import LuaRuntime as LUA   # (the version of the game)
except ImportError: from lupa import LuaRuntime as LUA
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = {f: open(os.path.join(HERE, 'dev', f + '.lua'), encoding='utf-8').read() for f in ('link', 'coop', 'staffsync', 'zonesync', 'undosync')}
MOCK = r'''
local nOff = ...
-- an object of the game nobody described: every field is another one, every call answers with one
local any
local mt = { __index = function(t, k) if type(k) ~= "string" then return nil end local v = any() rawset(t, k, v) return v end, __call = function() return nil end }
any = function() return setmetatable({}, mt) end
local function nop() return 0 end
NOW, FILES, PARK, LOADS, SAVES, PENDING, PREVIEW, MODE = 0, {}, { parts = {}, staff = {}, zones = {} }, 0, 0, 0, false, "Select"
local V = {} V.__index = V
V.new = function(_, x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
V.GetX = function(v) return v.x end V.GetY = function(v) return v.y end V.GetZ = function(v) return v.z end
package.preload["Vector3"] = function() return V end
package.preload["Editors.Shared.BaseEditMode"] = function() return { SetNewMode = function(s) MODE = s PREVIEW = false SETMODE = (SETMODE or 0) + 1 end, GetModeHelperEntity = function() return 1 end } end
local real = require
require = function(s) if package.loaded[s] or package.preload[s] then return real(s) end return any() end
local S = any()
for i, s in ipairs({ "Vendor", "Janitor", "Mechanic", "Keeper", "Vet", "Presenter" }) do rawset(S, "StaffType_" .. s, i) end
S.GetAllStaffEntities = function() local r = {} for e in pairs(PARK.staff) do r[#r + 1] = e end table.sort(r) return r end
S.GetStaffID = function(_, e) return PARK.staff[e] end
S.GetStaffMemberType = function(_, e) return PARK.staff[e] and 4 end
S.GetAllPatrolZones = function() local r = {} for id, s in pairs(PARK.zones) do r[#r + 1] = { id = id, sName = s } end return r end
S.CreatePatrolZone = function() local id = 0 for k in pairs(PARK.zones) do id = math.max(id, k) end PARK.zones[id + 1] = "Zone " .. (id + 1) return id + 1 end
S.SetPatrolZoneName = function(_, id, s) PARK.zones[id] = s end
S.DestroyPatrolZone = function(_, id) PARK.zones[id] = nil end
for _, k in ipairs({ "ClearPatrolZone", "AddPlacementPartToPatrolZone", "AddEntityToPatrolZone", "SetStaffMemberPatrolZone", "SetStaffMemberSuspended" }) do S[k] = function() end end
S.GetStaffRawName = function() return "n" end
local W = any()
W.staff = S
W.placement = any() W.placement.GetPartResourceName = function(_, id) return PARK.parts[id] and "bench" or nil end
W.scenery_puppets = any() W.scenery_puppets.PlacementIDToEntityID = function(_, id) return id end
W.transform = any() W.transform.CalculateWorldPosition = function(_, e) return V:new((PARK.parts[e] or 0) * 1.0, 0, 0) end
W.park.GetParkName = function() return "zoo" end
W.ModeHelperComponent = any() W.ModeHelperComponent.GetCurrentModeName = function() return MODE end
local hud = { bPaused = false, nTimeScaleIndex = 1, ChangeSimulationSpeedSettings = function(h, b, n) h.bPaused, h.nTimeScaleIndex = b, n if MPZ.bSession and MPZ.Link.sRole == "host" then MPZ.Coop.N.send("SPEED|" .. (b and 1 or 0) .. "|" .. n) end end }   -- (as speed.lua)
HUD = hud
local function copy() local r = {} for k, t in pairs(PARK) do r[k] = {} for a, b in pairs(t) do r[k][a] = b end end return r end
local LSM = { HasPendingParkLoad = function() return LOADING ~= nil end, GetLastLoadFailed = function() return LOADFAIL == true end,
  SaveParkToFile = function() SAVES = SAVES + 1 local c = copy() for _ = 1, 5 do coroutine.yield() end DISK = c return true end,
  RequestLoadParkFromFile = function() if PENDING > 0 then PENDING = PENDING - 1 return false, "RequestPending" end LOADS = LOADS + 1 LOADING = 60 if MODE ~= "Select" or PREVIEW then BADLOAD = (BADLOAD or 0) + 1 LOADING = 1e9 end return true end }
local env = { RequireInterface = function(_, s) if s == "Interfaces.IParkLoadSaveManager" then return LSM end if s == "Interfaces.IScenarioManager" then return { GetGameMode = function() return "Sandbox" end } end return any() end }
local tCo = {}
api = any()
api.world = { GetActive = function() return "sandbox" end, GetWorldAPIs = function() return W end, GetScript = function() if SCRIPT_OF ~= LOADS then SCRIPT_OF, SCRIPT = LOADS, { GetHUD = function() return hud end, tEnvironment = env } end return SCRIPT end,   -- (one for each zoo)
  IsLoaded = function() return true end }
api.game = { GetEnvironment = function() return env end, RequestTransition = nop, RequestReturnToStart = nop, IsInWorldSwitch = function() return false end }
api.time = { GetTotalTimeUnscaled = function() return NOW end, GetTotalTime = function() return NOW end }
api.task = { Spawn = function(f) tCo[#tCo + 1] = coroutine.create(f) return #tCo end, YieldFrame = function() coroutine.yield() return false end }
api.undo = any()
for k, f in pairs({ PreviewChangeList = nop, CommitPreview = nop, Undo = nop, Redo = nop, Checkpoint = nop, CancelPreview = function() CANCELLED = (CANCELLED or 0) + 1 PREVIEW = false end, CanCommitPreview = nop, CanCommitPreviewApprox = nop,
  GetCommitFailReasons = nop, IsPreviewingChangeList = function() return PREVIEW end, IsBusy = function() return false end, IsOperationComplete = function() return true end,
  CanUndo = function() return false end, CanRedo = function() return false end }) do api.undo[k] = f end
api.entity = any()
MPZ = { tTasks = {}, sGame = "", sBase = "", sVersion = "t", nTicks = 0, tTickSrc = { task = 0 }, LOG = {}, log = function(s) MPZ.LOG[#MPZ.LOG + 1] = s end }
-- the library: slots, admitted peers, one file at a time
IN, EV, FROM, CUR, SENT, KEPT = {}, {}, 1, "", {}, nil
MPZ.N = { listen = nop, connect = function() return 0 end, close = nop, fsize = function() return DISK and 1000 or 0 end, mkdir = nop, admit = nop, file_done = function() return 1000 end, file_recv = function() return 0 end,
  event = function() return table.remove(EV, 1) or 0 end, drop = function(k) DROPPED = k end, from = function() return FROM end,
  poll = function() local x = table.remove(IN, 1) if not x then return -1 end FROM, CUR = x[1], x[2] return #CUR end,
  word = function(i) local s = CUR:sub(i * 8 + 1, i * 8 + 8) return (string.unpack("<i8", s .. ("\0"):rep(8 - #s))) end,
  send_to = function(k, s) SENT[#SENT + 1] = { k, s } return #s end,
  send = function(s) SENT[#SENT + 1] = { 0, s } return #s end,
  file_send = function(_, nMask) FILEMASK = nMask or 2 FILELEFT = 30 return 1000 end, file_progress = function() return FILELEFT or 0 end }
MPZ.Lobby = { tPeers = {}, SAID = {}, Announce = function(_, s) MPZ.Lobby.SAID[#MPZ.Lobby.SAID + 1] = s end, Name = function() return "p" .. nOff end }
dofile = function(s)
  if s:find("undosync.lua") then return LOAD("undosync") end
  if s:find("session.lua") then
    STARTS = (STARTS or 0) + 1
    LOAD("coop") LOAD("staffsync") LOAD("zonesync")
    MPZ.SessionStop = function() MPZ.ZoneSync.Uninstall() MPZ.StaffSync.Uninstall() MPZ.Coop.Uninstall() end
    MPZ.Coop.H.DO = function(a) DONE = (DONE or "") .. a[2] .. ";" return "OK|DO" end
    MPZ.Coop.H.SPEED = function(a) hud.bPaused = a[2] == "1" return "OK|SPEED" end
    MPZ.Coop.H.SLOW = function() for _ = 1, 20 do coroutine.yield() end DONE = (DONE or "") .. "slow;" return "OK|SLOW" end
    return "ok"
  end
  error("no file")
end
function frame(dt)
  NOW = NOW + dt MPZ.nTicks = MPZ.nTicks + 1 MPZ.tTickSrc.task = MPZ.tTickSrc.task + 1
  if FILELEFT and FILELEFT > 0 then FILELEFT = FILELEFT - 1 if FILELEFT == 0 then FILEOUT = FILEMASK end end
  if LOADING then LOADING = LOADING - 1 if LOADING <= 0 then LOADING = nil PARK = LOADPARK() end end
  for i = #tCo, 1, -1 do local ok, e = coroutine.resume(tCo[i]) if not ok then error(e) end if coroutine.status(tCo[i]) == "dead" then table.remove(tCo, i) end end
  MPZ.Link.Tick()
end
function has(s) for _, l in ipairs(MPZ.LOG) do if l:find(s, 1, true) then return true end end return false end
function staffkeys() local r = {} for k, e in pairs(MPZ.StaffSync.tByKey) do r[#r + 1] = k .. "=" .. PARK.staff[e] end table.sort(r) return table.concat(r, ",") end
function zonekeys() local r = {} for k, id in pairs(MPZ.ZoneSync.tId) do r[#r + 1] = k .. "=" .. PARK.zones[id] end table.sort(r) return table.concat(r, ",") end
'''
G = {}
def deep(L, t): return L.table_from({k: L.table_from(dict(v.items())) for k, v in t.items()})
def game(k):
    L = LUA(unpack_returned_tuples=True, encoding='latin-1'); g = L.globals()
    g.LOAD = lambda f: L.eval('function(s, n) return assert(load(s, n))() end')(SRC[f].encode().decode('latin-1'), f)
    L.eval('function(s, n) assert(load(s, "mock"))(n) end')(MOCK, k)
    g.LOADPARK = lambda: deep(L, G[0].globals().DISK)
    L.execute('LOAD("link")'); G[k] = L; return L
RES = []
def check(name, ok, info=''): RES.append(bool(ok)); print('%-4s %s   %s' % ('PASS' if ok else 'FAIL', name, '' if ok else info))
WIRE = []
def frames(n, dt=0.05):
    for _ in range(n):
        for k in sorted(G):
            L = G[k]; g = L.globals()
            if k in FROZEN: continue
            g.frame(dt)
            out = [(x[1], x[2]) for x in g.SENT.values()]; L.execute('SENT = {}')
            for to, s in out:
                if k == 0:
                    for d in ([to] if to else [d for d in G if d]):
                        if d in UP: WIRE.append((0, d, s)); G[d].eval('function(s) IN[#IN + 1] = { 1, s } end')(s)
                elif k in UP: WIRE.append((k, 0, s)); G[0].eval('function(k, s) IN[#IN + 1] = { k, s } end')(k, s)
            m = g.FILEOUT
            if m:
                g.FILEOUT = None
                for d in G:
                    if d and d in UP and m >> d & 1: G[d].execute('IN[#IN + 1] = { 1, "FILE|BEGIN|1000" } IN[#IN + 1] = { 1, "FILE|END|1000" }')
UP, FROZEN = set(), set()
def join(k):
    game(k); UP.add(k); G[k].globals().NOW = G[0].globals().NOW
    G[k].execute('MPZ.Link.Start("guest", "h") EV[1] = 1'); G[0].execute('EV[#EV + 1] = %d' % k)
def loads(): return [G[k].globals().LOADS for k in sorted(G) if k]
def host(s): return G[0].eval(s)
def state(): return [L.eval('MPZ.Link.sState .. tostring(MPZ.bSession) .. tostring(MPZ.Link.bHold == true)') for L in G.values()]
IDLE = 'idletruefalse'
game(0); G[0].execute('PARK = { parts = { [1] = 10, [2] = 20 }, staff = { [100] = 1, [101] = 2 }, zones = { [1] = "A" } } MPZ.Link.Start("host")')
frames(100); check('the host starts its session', host('MPZ.bSession'), list(host('MPZ.LOG').values())[-3:])
join(1); p = 0
for _ in range(400): frames(1); p += host('HUD.bPaused') is True
check('a guest joins a host who plays alone: it loads the zoo, the host is not paused', loads() == [1] and p == 0 and state() == [IDLE] * 2, (loads(), p, state()))
# what the session gave names to, or added, since the guest joined
G[0].execute('''PARK.parts[3] = 30 PARK.staff[102] = 9 MPZ.StaffSync.tByKey.h1 = 102 MPZ.StaffSync.tKeyOf[102] = "h1"
  local S = api.world.GetWorldAPIs().staff local id = S:CreatePatrolZone() S:SetPatrolZoneName(id, "New")''')
G[1].execute('PARK.parts[7] = 30 MPZ.StaffSync.tByKey.h1 = 555 PARK.staff[555] = 77'); G[0].execute('MPZ.Coop.IdsOf(1)[3] = 7')
frames(30); nStart = host('STARTS')
join(2); frames(40); check('second guest joins: the others play on, nobody is paused', G[1].eval('HUD.bPaused') is False and host('HUD.bPaused') is False and host('MPZ.Link.Status(2)') == 'l' and host('MPZ.Link.Status(1)') == 'p')
frames(500)
check('second guest joins: it alone loads the zoo', loads() == [1, 1] and state() == [IDLE] * 3, (loads(), state()))
check('the host kept its session and what it knew of the first guest', host('STARTS') == nStart and host('MPZ.Coop.IdsOf(1)[3]') == 7)
check('the host knows the parts of the second one, the new one too', host('MPZ.Coop.IdsOf(2)[3]') == 3 and host('MPZ.Coop.Mapped[2]') == 'map', host('MPZ.Coop.IdsOf(2)[3]'))
check('staff hired in the session: the same name in the new game', G[2].globals().staffkeys() == host('staffkeys()'), (G[2].globals().staffkeys(), host('staffkeys()')))
check('zones made in the session: the same name in the new game', G[2].globals().zonekeys() == host('zonekeys()'), (G[2].globals().zonekeys(), host('zonekeys()')))
# what is done during the save of the zoo for one player
G[2].execute('MPZ.Link.Resync("a test")'); frames(2); nS = host('SAVES')
while host('MPZ.Link.sState') != 'saving': frames(1)
check('while one loads, neither the host nor the others are paused', host('HUD.bPaused') is False and G[1].eval('HUD.bPaused') is False)
G[1].execute('MPZ.N.send("DO|a")'); frames(1); G[1].execute('MPZ.N.send("DO|b")'); frames(500)
check('asked by one guest: it alone loads', loads() == [1, 2] and host('SAVES') == nS + 1, (loads(), host('SAVES') - nS))
check('what the other did during the save is done, in order, not refused', host('DONE') == 'a;b;' and not any('synchronising' in s for _, _, s in WIRE), host('DONE'))
# an action of several frames is running when somebody needs the zoo: finished before the save
G[1].execute('MPZ.N.send("SLOW")'); frames(3); G[2].execute('MPZ.Link.Resync("a test")'); b = []
for _ in range(600):
    n = host('SAVES'); frames(1)
    if host('SAVES') > n: b.append(host('DONE'))
check('an action being made is finished before the zoo is saved', b == ['a;b;slow;'] and loads() == [1, 3], (b, loads()))
# the host builds during the save: that zoo may lack it
nS = host('SAVES'); G[2].execute('MPZ.Link.Resync("a test")')
while host('SAVES') == nS: frames(1)
G[0].execute('PARK.parts[4] = 40 MPZ.Coop.Out("DO|mine")'); frames(600)
check('the host builds during the save: saved once more, the zoo that is sent has it', host('SAVES') == nS + 2 and G[2].eval('PARK.parts[4]') == 40 and G[2].eval('DONE') is None and G[1].eval('DONE') == 'mine;' and loads() == [1, 4], (host('SAVES') - nS, G[2].eval('DONE'), G[1].eval('DONE'), loads()))
# ... while the other player loads: it is told once, in the new zoo
G[2].execute('MPZ.Link.Resync("a test")')
while host('MPZ.Link.sState') != 'waiting for guest': frames(1)
G[0].execute('MPZ.Coop.Out("DO|later")'); frames(500); check('what the host does while a guest loads is done there after it, once', G[2].eval('DONE') == 'later;' and G[1].eval('DONE') == 'mine;later;', (G[2].eval('DONE'), G[1].eval('DONE')))
# answers of the zoo a guest leaves
G[2].execute('MPZ.Link.Resync("a test")')
while host('MPZ.Link.sState') != 'sending': frames(1)
G[0].execute('IN[#IN + 1] = { 2, "OK|PLACE|2|999" }'); frames(500); check('an answer from the zoo a guest has left changes nothing', host('MPZ.Coop.IdsOf(2)[2]') == 2, host('MPZ.Coop.IdsOf(2)[2]'))
# a request sent while the zoo is on its way
a = loads(); G[2].execute('MPZ.Link.Resync("x")'); frames(40); G[2].execute('MPZ.Link.Resync("x")'); frames(60); G[2].execute('MPZ.Link.Resync("x")'); frames(900)
check('asked again while the zoo is on its way: loaded once', loads() == [a[0], a[1] + 1], (a, loads()))
a = loads(); G[0].execute('MPZ.Link.Resync("the button")'); p = 0
for _ in range(600): frames(1); p += host('HUD.bPaused') is True
check('the host\'s own button: everybody loads, the host plays on', loads() == [a[0] + 1, a[1] + 1] and p == 0 and state() == [IDLE] * 3, (a, loads(), p, state()))
# one guest's game could not do something
a = loads(); G[0].execute('IN[#IN + 1] = { 2, "ERROR|TERRAIN|refused" }'); frames(100); b = loads(); frames(3000)
check('a change one guest could not make: that one loads, after a while', b == a and loads() == [a[0], a[1] + 1], (a, b, loads()))
a = loads(); G[1].execute('IN[#IN + 1] = { 1, "ERROR|TERRAIN|refused" }'); frames(3000)
check("a guest's change the host could not make: that guest loads the host's zoo, nobody else", loads() == [a[0] + 1, a[1]] and any('The others play on' in x for x in G[1].eval('MPZ.Lobby.SAID').values()), (a, loads()))
# the hub, new animals
a = loads(); G[2].execute('MPZ.Link.Resync("x")'); G[0].execute('MPZ.Link.tAway[2] = true'); frames(500); b = loads(); G[0].execute('MPZ.Link.tAway[2] = nil'); frames(500)
check('one that is in the hub is waited for', b == a and loads() == [a[0], a[1] + 1], (a, b, loads()))
a = loads(); G[1].execute('MPZ.N.send("HANDOFF|PLACING") MPZ.Link.Resync("x")'); frames(5); G[2].execute('MPZ.Link.Resync("x")'); frames(500); b = loads()
G[1].execute('MPZ.N.send("HANDOFF|PLACED")'); frames(500); check('one that places new animals keeps its zoo until they are placed, and holds nobody else up', b == [a[0], a[1] + 1] and loads() == [a[0] + 1, a[1] + 1], (a, b, loads()))
# loads that fail
a = loads(); G[1].execute('LOADFAIL = true MPZ.Link.Resync("x")'); frames(300); G[1].execute('LOADFAIL = false'); frames(900)
check('a load that failed: the zoo is sent again by itself', loads() == [a[0] + 2, a[1]] and state() == [IDLE] * 3, (a, loads(), state()))
a = loads(); G[1].execute('LOADFAIL = true MPZ.Link.Resync("x")'); frames(6000)
check('... twice, then the players are told', loads() == [a[0] + 3, a[1]] and any('cannot load' in x for x in host('MPZ.Lobby.SAID').values()), (a, loads()))
G[1].execute('LOADFAIL = false MPZ.Link.Resync("x")'); frames(600); check('... and it can still ask', loads() == [a[0] + 4, a[1]] and state() == [IDLE] * 3, (loads(), state()))
# one that crashes while loading, and comes back
G[2].execute('MPZ.Link.Resync("x")'); frames(60); UP.discard(2); FROZEN.add(2); G[0].execute('EV[#EV + 1] = -2'); frames(100)
check('a guest that crashes while loading: the others go on', host('MPZ.Link.sState') == 'idle' and host('HUD.bPaused') is False and G[1].eval('HUD.bPaused') is False)
FROZEN.clear(); join(2); a = loads()[0]; frames(700); check('it comes back: it alone loads', loads() == [a, 1] and state() == [IDLE] * 3, (loads(), state()))
# the same slot again during the save: that game was not told of this zoo
n = loads(); G[2].execute('MPZ.Link.Resync("x")')
while host('MPZ.Link.sState') != 'saving': frames(1)
G[0].execute('EV[#EV + 1] = -2'); frames(1); join(2); frames(900); check('a guest that comes back during the save gets the next one', loads() == [n[0], 1] and state() == [IDLE] * 3, (n, loads(), state()))
# the start of a game: another zoo, every guest is there already
a = loads(); G[0].execute('MPZ.Link.StopSession("world transition")'); p = 0
for _ in range(700): frames(1); p += host('HUD.bPaused') is True
check('the start of a game: every guest loads, everybody waits', loads() == [a[0] + 1, a[1] + 1] and p > 50 and host('HUD.bPaused') is False and state() == [IDLE] * 3, (a, loads(), p, state()))
# a guest's zoo taken by the host: everybody else, paused, as at the start
a = loads(); nStart = host('STARTS'); G[0].execute('MPZ.Link.nSyncExclude = 1 MPZ.Link.bWantSync = true'); p = 0
for _ in range(600): frames(1); p += host('HUD.bPaused') is True
check('a zoo taken from a guest goes to the others from scratch, paused', loads() == [a[0], a[1] + 1] and p > 50 and host('HUD.bPaused') is False and host('STARTS') == nStart + 1 and state() == [IDLE] * 3, (a, loads(), p, state()))
print('%d / %d' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
