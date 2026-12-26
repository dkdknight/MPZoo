"""Offline test of the synchronisation (dev/link.lua) with the real session core (dev/coop.lua), staffsync.lua and zonesync.lua, the game closed: three Lua
states (a host, two guests), a small imitation of the game around them and a fake network. It checks who loads the zoo, when, and that nothing is lost in
silence; it says nothing about how the real game loads or saves.   python sync_test.py"""
import os, re, sys
try: from lupa.lua53 import LuaRuntime as LUA   # (the version of the game)
except ImportError: from lupa import LuaRuntime as LUA
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = {f: open(os.path.join(HERE, 'dev', f + '.lua'), encoding='utf-8').read() for f in ('link', 'coop', 'staffsync', 'zonesync')}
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
MPZ.bAutoLoad = true MPZ.Lobby = { tPeers = {}, SAID = {}, Announce = function(_, s) MPZ.Lobby.SAID[#MPZ.Lobby.SAID + 1] = s end, Name = function() return "p" .. nOff end }
dofile = function(s)
  if s:find("session.lua") then
    STARTS = (STARTS or 0) + 1
    LOAD("coop") LOAD("staffsync") LOAD("zonesync")
    MPZ.SessionStop = function() MPZ.ZoneSync.Uninstall() MPZ.StaffSync.Uninstall() MPZ.Coop.Uninstall() end
    MPZ.Coop.H.DO = function(a) DONE = (DONE or "") .. a[2] .. ";" return "OK|DO" end
    MPZ.Coop.H.SPEED = function(a) hud.bPaused = a[2] == "1" return "OK|SPEED" end
    MPZ.Coop.H.HANG = function() while true do coroutine.yield() end end
    return "ok"
  end
  error("no file")
end
-- MPZ.tTasks holds the tasks' numbers; a dead pump: KILL = true
function frame(dt)
  NOW = NOW + dt MPZ.nTicks = MPZ.nTicks + 1 MPZ.tTickSrc.task = MPZ.tTickSrc.task + 1
  if FILELEFT and FILELEFT > 0 then FILELEFT = FILELEFT - 1 if FILELEFT == 0 then FILEOUT = FILEMASK end end
  if LOADING then LOADING = LOADING - 1 if HUNG and MPZ.bLetGo then HUNG, LOADING = nil, 30 end if LOADING <= 0 then LOADING = nil PARK = LOADPARK() end end
  if KILL then KILL = nil tCo = {} end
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
frames(100); check('the host starts its session', host('MPZ.bSession'))
join(1); frames(400); check('first guest: loads the zoo once, both play', loads() == [1] and state() == [IDLE] * 2, (loads(), state()))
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
check('the game goes on once it is there', host('HUD.bPaused') is False)
# actions during the save of the zoo for one player
G[2].execute('MPZ.Link.Resync()'); frames(3)
i = 0
while host('MPZ.Link.sState') != 'saving' and i < 50: frames(1); i += 1
G[1].execute('MPZ.N.send("DO|a")'); frames(1); G[1].execute('MPZ.N.send("DO|b")'); frames(500)
check('asked by one guest: it alone loads', loads() == [1, 2], loads())
check('what the other did during the save is done, in order, not refused', host('DONE') == 'a;b;' and not any('synchronising' in s for _, _, s in WIRE), host('DONE'))
# the cascade: a request sent while the zoo is on its way
G[2].execute('MPZ.Link.Resync()'); frames(40); G[2].execute('MPZ.Link.Resync()'); frames(60); G[2].execute('MPZ.Link.Resync()'); frames(900)
check('asked again while the zoo is on its way: loaded once, not twice', loads() == [1, 3], loads())
G[0].execute('MPZ.Link.Resync()'); frames(600); check('the host\'s own button: everybody', loads() == [2, 4] and state() == [IDLE] * 3, (loads(), state()))
# refusals
G[0].execute('MPZ.Coop.N.send_to(2, "UNDO")'); frames(100); a = loads(); frames(3500); check('an undo one guest refuses: that one loads, after a while', a == [2, 4] and loads() == [2, 5], (a, loads()))
G[1].execute('MPZ.N.send("REDO")'); frames(4000); check('a guest\'s action the host refuses: that guest takes the host\'s zoo', loads() == [3, 5], loads())
# the load is refused because the game is still loading
G[1].execute('PENDING = 3 MPZ.Link.Resync()'); frames(900); check('load refused while another is pending: asked again, not given up', loads() == [4, 5] and state() == [IDLE] * 3 and not any('FAILED' in s for _, _, s in WIRE), (loads(), state()))
G[1].execute('LOADFAIL = true MPZ.Link.Resync()'); frames(300); G[1].execute('LOADFAIL = false'); frames(900)
check('a load that failed: the zoo is sent again by itself', loads() == [6, 5] and state() == [IDLE] * 3, (loads(), state()))
G[1].execute('LOADFAIL = true MPZ.Link.Resync()'); frames(6000)
check('... twice, then the others are told', loads() == [9, 5] and any('cannot load' in x for x in host('MPZ.Lobby.SAID').values()), loads())
G[1].execute('LOADFAIL = false MPZ.Link.Resync()'); frames(600); check('... and it can still ask', loads() == [10, 5] and state() == [IDLE] * 3, (loads(), state()))
# a handler the game never finishes
G[0].execute('MPZ.Coop.N.send_to(1, "HANG") MPZ.Coop.N.send_to(1, "DO|after")'); frames(700); a = G[1].eval('DONE'); frames(400)
check('an action never finished: given up, the next ones are done', a is None and G[1].eval('DONE') == 'after;' and any(s.startswith('ERROR|HANG') for _, _, s in WIRE), (a, G[1].eval('DONE')))
frames(3000); check('... and that player gets the zoo again', loads() == [11, 5], loads())
# a tool that never tells about its preview
G[1].execute('SETMODE = 0 PREVIEW = true'); G[0].execute('MPZ.Coop.N.send_to(1, "CKPT")'); frames(500)
check('an open tool that blocks everything is put down', G[1].eval('SETMODE') == 1 and any(k == 1 and s.startswith('OK|CKPT') for k, _, s in WIRE), G[1].eval('SETMODE'))
# the pump of a session dies
G[2].execute('KILL = true'); frames(200); frames(900); check('a session that stopped working starts again and takes the zoo', loads() == [11, 6] and state() == [IDLE] * 3, (loads(), state()))
G[0].execute('KILL = true'); frames(1200); check('the same on the host: everybody gets the zoo', loads() == [12, 7] and state() == [IDLE] * 3, (loads(), state()))
# one that crashes while loading, and comes back
G[2].execute('MPZ.Link.Resync()'); frames(60); UP.discard(2); FROZEN.add(2); G[0].execute('EV[#EV + 1] = -2'); frames(100)
check('a guest that crashes while loading: the others go on', host('MPZ.Link.sState') == 'idle' and host('HUD.bPaused') is False and G[1].eval('HUD.bPaused') is False)
FROZEN.clear(); join(2); a = loads()[0]; frames(700); check('it comes back: it alone loads', loads() == [a, 1] and state() == [IDLE] * 3, (loads(), state()))
# the connection of a player is lost while it loads, and comes back at once in the middle of that load
n = loads()[1]; G[2].execute('MPZ.Link.Resync()'); i = 0
while G[2].eval('LOADING') is None and i < 400: frames(1); i += 1
G[2].execute('LOADING = 400 EV[1] = -1'); G[0].execute('EV[#EV + 1] = -2'); frames(5)
G[2].execute('EV[#EV + 1] = 1'); G[0].execute('EV[#EV + 1] = 2'); frames(60)
check('back in the middle of a load: not told to begin another one', G[2].eval('MPZ.Link.sState') == 'loading' and host('MPZ.Link.Status(2)') == 'l' and host('MPZ.Link.sState') == 'idle', (state(), host('MPZ.Link.Status(2)')))
frames(1200); check('... it gets the zoo of now afterwards', loads()[1] == n + 2 and state() == [IDLE] * 3, (n, loads(), state()))
# the player takes an object in hand again while the zoo arrives, again and again
n = loads()[0]; G[1].execute('MPZ.Link.Resync()'); i = 0
while loads()[0] == n and i < 900:
    if i % 9 == 0 and G[1].eval('MPZ.Link.sState') == 'receiving' and i < 400: G[1].execute('MODE = "Scenery" PREVIEW = true')
    frames(1); i += 1
frames(600); check('an object taken in hand while the zoo arrives: put down, the load begins without it and ends', loads()[0] == n + 1 and G[1].eval('BADLOAD') is None and G[1].eval('MPZ.Link.sState') == 'idle', (n, loads(), G[1].eval('BADLOAD'), state()))
# a load that hangs in the old zoo, whatever the reason: the tool is let go, and the game goes on
n = loads()[0]; G[1].execute('MPZ.Link.Resync()'); i = 0
while loads()[0] == n and i < 900: frames(1); i += 1
G[1].execute('LOADING = 1e9 HUNG = true'); i = 0
while G[1].eval('MPZ.Link.sState') != 'idle' and i < 8000: frames(1); i += 1
frames(60); check('a load that hangs: let go after a while, and it ends', loads()[0] == n + 1 and G[1].eval('MPZ.Link.sState') == 'idle' and G[1].eval('MPZ.bLetGo') is None and G[1].eval('MPZ.bSession') is True, (i, state(), G[1].eval('MPZ.bLetGo')))
G[1].execute('MPZ.Link.Resync()'); n = loads()[0]; i = 0
while loads()[0] == n and i < 900: frames(1); i += 1
G[1].execute('LOADING = 1e9'); frames(int(110 / (host('1') and 1) * 30)); check('one that never comes back: named to everybody', any('for a long time' in x for x in host('MPZ.Lobby.SAID').values()), list(host('MPZ.Lobby.SAID').values())[-3:])
G[1].execute('LOADING = 5'); frames(400)
# everybody gets the zoo (animals brought by the host, a resynchronisation asked for): nobody is paused, what the host does meanwhile comes too
a, p, d = loads(), 0, [G[i].eval('DONE') or '' for i in (1, 2)]
G[0].execute('MPZ.Link.bWantSync = true')
for i in range(900):
    frames(1); p += host('HUD.bPaused') is True
    if i == 80: G[0].execute('MPZ.Coop.N.send("DO|late")')
check('everybody loads the zoo: the game is never paused', p == 0 and loads() == [a[0] + 1, a[1] + 1] and state() == [IDLE] * 3, (p, a, loads(), state()))
check('... and what the host does meanwhile is done there too, once', [(G[i].eval('DONE') or '').count('late') - d[i - 1].count('late') for i in (1, 2)] == [1, 1], [G[i].eval('DONE') for i in (1, 2)])
# what a guest does until the very moment it stops for a new zoo is in that zoo: nothing it did is refused, or lost
G[0].execute('MPZ.Link.bWantSync = true'); G[1].execute('DID = 0'); w0 = len(WIRE); d0 = host('DONE') or ''
for i in range(200): G[1].execute('if MPZ.bSession and MPZ.Link.sState == "idle" then DID = DID + 1 MPZ.Coop.N.send("DO|last" .. DID) end'); frames(1)
frames(700); got = (host('DONE') or '')[len(d0):]; did = G[1].eval('DID')
check('a guest that builds until it stops for a new zoo: all of it is done in the host\'s', did > 0 and all('last%d;' % i in got for i in range(1, did + 1)) and not any('synchronising' in x[2] for x in WIRE[w0:]) and state() == [IDLE] * 3, (did, got[-200:], [x for x in WIRE[w0:] if 'synchronising' in x[2]][:3], state()))
# a change nobody can be told in words, made while a guest loads: its next load waits a minute, it had two in a row
a = loads(); G[1].execute('MPZ.Link.Resync()'); i = 0
while loads()[0] == a[0] and i < 900: frames(1); i += 1
G[0].execute('MPZ.Link.tLastShare = nil MPZ.Link.ShareZoo("a test")'); T0 = host('api.time.GetTotalTimeUnscaled()'); b = loads()
while host('api.time.GetTotalTimeUnscaled()') - T0 < 50: frames(1)
c = loads()
while host('api.time.GetTotalTimeUnscaled()') - T0 < 110: frames(1)
check('a zoo to share while a guest has just loaded: a minute later, not at once', c == b and loads() == [b[0] + 1, b[1] + 1], (a, b, c, loads()))
# a difference is told, once, and loaded when the player wants to
a = loads()
for k in G: G[k].execute('MPZ.bAutoLoad = nil MPZ.Lobby.SAID = {}')
G[0].execute('MPZ.Link.Differs(1, "a test") MPZ.Link.Differs(1, "a test") MPZ.Link.ShareZoo("a test", 20)'); G[2].execute('MPZ.Link.Differs(1, "a test")'); frames(4000)
told = [sum('Resynchronise' in x for x in G[k].eval('MPZ.Lobby.SAID').values()) for k in sorted(G)]
check('a difference: the guests are told, nobody loads', loads() == a and told == [0, 1, 1] and state() == [IDLE] * 3, (a, loads(), told))
G[1].execute('MPZ.Link.Resync()'); frames(1200); check('... the one who clicks loads, alone', loads() == [a[0] + 1, a[1]] and state() == [IDLE] * 3, (a, loads()))
# the same player on a new connection, the old one not known to be dead: one place, not two
G[0].execute('EV[#EV + 1] = 3'); G[2].execute('MPZ.Link.Events()')
h = [s for k, d, s in WIRE if k == 2 and s.startswith('HELLO|')][-1]; G[0].eval('function(s) IN[#IN + 1] = { 3, s } end')(h); frames(3)
check('the same player connects again: its old place is closed', host('#MPZ.Link.Guests()') == 2 and host('MPZ.Link.tPeers[2] == nil and MPZ.Link.tPeers[3] ~= nil'), host('#MPZ.Link.Guests()'))
print('%d / %d' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
