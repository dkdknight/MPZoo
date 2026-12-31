"""Three simulated games (a host and two guests) with the real link.lua, coop.lua and undosync.lua, the game closed; used by the tests that need them (see run). The
imitation of the game keeps a real list of parts, one preview at a time, one undo stack, slow operations, and numbers the parts again when a zoo is loaded. A new part gets
the lowest number nothing uses, as in the game. Its players place, move and delete at random; the planet hub puts the zoo into the background. It knows nothing of paths, fences, the
ground or animals, and says nothing about the real game."""
import os, random, sys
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
MODES = {} W.ModeHelperComponent.GetCurrentMode = function() MODES[MODE] = MODES[MODE] or { sName = MODE } return MODES[MODE] end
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
  if s:find("undosync.lua") then return LOAD("undosync") end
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

math.randomseed(SEED * 10 + nOff)
local rnd = math.random
nFrame, UNDO, REDO, CUR_PT, BUSY, RES, CRASHES, ACTS = 0, {}, {}, nil, 0, {}, {}, {}
local function crash(s) CRASHES[#CRASHES + 1] = s MPZ.LOG[#MPZ.LOG + 1] = "CRASH " .. s .. " " .. debug.traceback() error("CRASH " .. s, 0) end
local function part(s) local n, x, y, z = s:match("^([^;]*);([^;]*);([^;]*);([^;]*)$") return n, tonumber(x), tonumber(y), tonumber(z) end
local function has1(id, s) if PARK.parts[id] == nil then crash(s .. ": no part " .. tostring(id)) end end
W.placement.GetPartResourceName = function(_, id) local s = PARK.parts[id] return s and (part(s)) or nil end
W.placement.GetPartPresentedResourceName = W.placement.GetPartResourceName
W.transform.CalculateWorldPosition = function(_, e) local s = PARK.parts[e] if not s then return V:new(0, 0, 0) end local _, x, y, z = part(s) return V:new(x, y, z) end
local function newId()   -- the lowest number nothing uses, neither the zoo, nor something in hand, nor what an undo could bring back
  local t = {} for id in pairs(RES) do t[id] = true end
  for _, l in ipairs({ UNDO, REDO, { OPENSTEP } }) do for _, e in ipairs(l) do for _, c in ipairs(e) do t[c.id] = true end end end
  local id = 1 while PARK.parts[id] or t[id] do id = id + 1 end RES[id] = true return id
end
package.preload["Quaternion"] = function() return { FromFU = function(f, u) return { GetF = function() return f end, GetU = function() return u end } end } end
package.preload["TransformQ"] = function() return { FromOrPos = function(q, v) return { q = q, v = v } end } end
local O = {} O.__index = O
O.SetTransform = function(o, t) o.c.q, o.c.v = t.q, t.v end
O.GetPosition = function(o) return o.c.v end O.GetQuaternion = function(o) return o.c.q end O.GetScale = function(o) return SCALE and SCALE[o.c.id] or 1 end O.SetScale = function(o, n) SCALE = SCALE or {} SCALE[o.c.id] = n end
O.GetPlacementPartID = function(o) return o.c.id end
local HM = {} HM.__index = HM
HM.CreateNewPart = function(h, s) local c = { kind = "P", s = s, id = newId() } h.t[#h.t + 1] = c return c end
HM.EditExistingPart = function(h, id) has1(id, "edit") local c = { kind = "M", id = id, s = (part(PARK.parts[id])), v = W.transform:CalculateWorldPosition(id), q = { GetF = function() return V:new(0, 0, 1) end, GetU = function() return V:new(0, 1, 0) end } } h.t[#h.t + 1] = c return c end
HM.DestroyExistingPart = function(h, id) has1(id, "destroy") local c = { kind = "D", id = id } h.t[#h.t + 1] = c return c end
HM.StartEditingPart_Scenery = function(h, c) if c.kind ~= "P" then has1(c.id, "start") end return setmetatable({ c = c }, O) end
HM.StartEditingParts_Scenery = function(h, t) local r = {} for i, c in ipairs(t) do r[i] = setmetatable({ c = c }, O) end return r end
HM.AddPartsToCompositeObject = function() end
HM.CreateCompositeObject = function() return { GetOBB = function() end, Destroy = function() end } end
HM.GetFullUndoChangeList = function(h) return { h = h } end
HM.GetTerrainEditOperation = function() return {} end
HM.GetAllEditedGroupsThatShouldBeDestroyed = function() return {} end HM.GetOngoingPartEdits_Group = function() return {} end
HM.SetCashPos = function() end
HM.CreateAdditionalPostOpChangelists = function() return {} end
W.editors = any()
W.editors.CreateUndoOperationsHierarchy = function() return setmetatable({ t = {} }, HM) end
api.entity.CreateRequestCompletionToken = function() return { at = nFrame + rnd(1, 6) } end
api.entity.HaveRequestsCompleted = function(t) return nFrame >= t.at end
local U = api.undo
local TOK = setmetatable({}, { __mode = "k" })   -- (what the game gives is no table)
local function tok(t) local x = coroutine.create(function() end) TOK[x] = t return x end
local function op(n) BUSY = math.max(BUSY, nFrame + n) return tok({ at = nFrame + n }) end
local function busy() return nFrame < BUSY end
U.IsOperationComplete = function(t) return t == nil or t == 0 or nFrame >= TOK[t].at end
U.IsBusy = busy
U.IsPreviewingChangeList = function() return CUR_PT ~= nil end
U.PreviewChangeList = function(cl)
  if CUR_PT or busy() then return nil, nil end
  for _, c in ipairs(cl.h.t) do
    if c.kind ~= "P" and SOFT and PARK.parts[c.id] == nil then return nil, nil end   -- (a test about something else: see player)
    if c.kind ~= "P" then has1(c.id, "preview") end
  end
  local wt = op(rnd(1, 4)) CUR_PT = tok({ cl = cl, at = TOK[wt].at }) return wt, CUR_PT
end
U.CancelPreview = function(pt) if pt ~= CUR_PT or pt == nil then crash("cancel of what is not the preview") end CUR_PT = nil return op(rnd(1, 3)) end
U.CanCommitPreview = function(pt) if pt ~= CUR_PT then return false end if nFrame < TOK[pt].at then return nil end return true end
U.CanCommitPreviewApprox = U.CanCommitPreview
local function set(e, k) for i = k == "a" and #e or 1, k == "a" and 1 or #e, k == "a" and -1 or 1 do local c = e[i] PARK.parts[c.id] = c[k] end end
U.CommitPreview = function(pt)
  if pt ~= CUR_PT or pt == nil then crash("commit of what is not the preview") end
  local e = {}
  for _, c in ipairs(TOK[pt].cl.h.t) do
    if c.kind ~= "P" then has1(c.id, "commit") end
    local v = c.v
    e[#e + 1] = { id = c.id, a = PARK.parts[c.id], b = c.kind ~= "D" and string.format("%s;%.4f;%.4f;%.4f", c.s, v.x, v.y, v.z) or nil }
    RES[c.id] = nil
  end
  set(e, "b") CUR_PT, REDO = nil, {} OPENSTEP = OPENSTEP or {} for _, x in ipairs(e) do OPENSTEP[#OPENSTEP + 1] = x end
  return op(rnd(1, 4))
end
local function mark(t) if OPENSTEP then OPENSTEP.t = t or {} UNDO[#UNDO + 1] = OPENSTEP OPENSTEP = nil while #UNDO > (STEPS or 49) do table.remove(UNDO, 1) end end end   -- (as the game: what was done since the last mark is one step)
U.GetCheckpointData = function() return UNDO[#UNDO] and UNDO[#UNDO].t end U.GetUndoneCheckpointData = function() return REDO[#REDO] and REDO[#REDO].t end
U.CanUndo = function() return #UNDO > 0 end U.CanRedo = function() return #REDO > 0 end
local function back(l1, l2, k) if busy() or CUR_PT then crash("undo while busy") end if k == "a" then mark() end local e = table.remove(l1) if e then set(e, k) l2[#l2 + 1] = e end return op(rnd(1, 3)) end
U.Undo = function() return back(UNDO, REDO, "a") end U.Redo = function() return back(REDO, UNDO, "b") end
U.Checkpoint = mark
api.database = any() api.database.GetAllResults = function() return { 1 } end   -- every name of a part is known
-- the player
T = nil
local ask0 = LSM.RequestLoadParkFromFile
LSM.RequestLoadParkFromFile = function(...) if LOADING then return false, "RequestPending" end if T or CUR_PT then CRASHES[#CRASHES + 1] = "a zoo loaded with a tool open" LOADING = 1e9 return true end return ask0(...) end   -- (such a load never ends)
local function drop() local t = T T = nil if t and t.pt then api.undo.CancelPreview(t.pt) end end
package.preload["Editors.Shared.BaseEditMode"] = function() return { SetNewMode = function(s) if LOADING then CRASHES[#CRASHES + 1] = "a tool touched during a load" end MODE = s SETMODE = (SETMODE or 0) + 1 drop() end, GetModeHelperEntity = function() return 1 end } end
local NAMES = { "bench", "tree", "lamp", "rock" }
local function at(v) return { q = { GetF = function() return V:new(0, 0, 1) end, GetU = function() return V:new(0, 1, 0) end }, v = v } end
local function place() return V:new(rnd(0, 4000) / 10, 0, rnd(0, 4000) / 10) end
local function anyPart() local t = {} for id in pairs(PARK.parts) do t[#t + 1] = id end table.sort(t) if HOT then for i = #t, 1, -1 do if t[i] > HOT then table.remove(t, i) end end end return t[rnd(1, math.max(1, #t))] end
function player()
  if LOADING or not MPZ.bSession then return end
  if not T then
    if not PLAY or rnd() > PLAY then return end
    local x = rnd()
    ACTS[#ACTS + 1] = x
    if x > 0.86 then
      if UNDOS and not api.undo.IsBusy() and not api.undo.IsPreviewingChangeList() then
        if x < 0.96 then if api.undo.CanUndo() then api.undo.Undo() end elseif api.undo.CanRedo() then api.undo.Redo() end end
      return
    end
    local h = W.editors:CreateUndoOperationsHierarchy()
    local id = anyPart()
    if x < 0.4 or not id then local c = h:CreateNewPart(NAMES[rnd(1, 4)], 0) h:StartEditingPart_Scenery(c):SetTransform(at(place()))
    elseif x < 0.7 and MINE and (part(PARK.parts[id])) ~= NAMES[nOff % 3 + 1] then return   -- (two who move the same object at the same moment are another matter: mend.lua)
    elseif x < 0.7 then local c = h:EditExistingPart(id, 0, 0) h:StartEditingPart_Scenery(c):SetTransform(at(place()))
    else h:DestroyExistingPart(id) end
    MODE = "Tool"
    T = { cl = h:GetFullUndoChangeList(), n = rnd(3, HOLD or 60), bQuit = rnd() < 0.15 }
    return
  end
  for _, c in ipairs(SOFT and T.cl.h.t or {}) do if c.kind ~= "P" and PARK.parts[c.id] == nil then drop() return end end   -- (what it holds is gone: the tool closes by itself)
  T.n = T.n - 1
  if not T.pt then local _, pt = api.undo.PreviewChangeList(T.cl) T.pt = pt return end
  if T.n > 0 then api.undo.CanCommitPreview(T.pt) return end
  if T.bQuit then drop() MODE = "Select" return end
  if api.undo.CanCommitPreview(T.pt) then api.undo.CommitPreview(T.pt) T = nil MODE = "Select" api.undo.Checkpoint({}) end
end
local frame0 = frame
function frame(dt)
  nFrame = nFrame + 1
  local bL = LOADING
  if LOADING and T then T = nil end
  frame0(dt)
  if bL and not LOADING then   -- another zoo: numbered again, nothing to undo
    local t, r = {}, {} for id in pairs(PARK.parts) do t[#t + 1] = id end table.sort(t) for i, id in ipairs(t) do r[i] = PARK.parts[id] end
    OPENSTEP = nil PARK.parts, UNDO, REDO, CUR_PT, RES, T, BUSY = r, {}, {}, nil, {}, nil, 0
  end
  local ok, e = pcall(player) if not ok then T = nil if not tostring(e):find("CRASH") then error(e) end end
end
function zoo() local r = {} for _, s in pairs(PARK.parts) do r[#r + 1] = s end table.sort(r) return table.concat(r, " ") end

AWAY, GHOST, NPREV = false, false, 0
local SA = { WaitForEditorsToClose = function() api.undo = api.undo closeAll() for _ = 1, 3 do coroutine.yield() end end }
package.preload["Windows.SaveAgent"] = function() return SA end
function closeAll() require("Editors.Shared.BaseEditMode").SetNewMode("Select") end
local U = api.undo
do
  local p, c, x, i = U.PreviewChangeList, U.CommitPreview, U.CancelPreview, U.IsPreviewingChangeList
  U.PreviewChangeList = function(...) if GHOST then return nil, nil end if AWAY then NAWAY = (NAWAY or 0) + 1 end return p(...) end
  U.CommitPreview = function(pt) if AWAY then GHOST = true NAWAY = (NAWAY or 0) + 1 end return c(pt) end
  U.CancelPreview = function(pt) if AWAY then GHOST = true NAWAY = (NAWAY or 0) + 1 end return x(pt) end
  U.IsPreviewingChangeList = function() return GHOST or i() end
end
api.world.GetActive = function() return AWAY and "StartScreenGlobe" or "sandbox" end
api.world.IsLoaded = function() return true end
local coHud, f0 = nil, frame
function goHub(n) coHud = coroutine.create(function() PLAY0, PLAY = PLAY, nil local t = nFrame SA:WaitForEditorsToClose() NWAIT = math.max(NWAIT or 0, nFrame - t) AWAY = true for _ = 1, n do coroutine.yield() end AWAY = false PLAY = PLAY0 end) end
function frame(dt) if coHud then local ok, e = coroutine.resume(coHud) if not ok then error(e) end if coroutine.status(coHud) == "dead" then coHud = nil end end return f0(dt) end
'''
G, WIRE = {}, []
def deep(L, t): return L.table_from({k: L.table_from(dict(v.items())) for k, v in t.items()})
def game(k):
    L = LUA(unpack_returned_tuples=True, encoding='latin-1'); g = L.globals()
    g.LOAD = lambda f: L.eval('function(s, n) return assert(load(s, n))() end')(SRC[f].encode().decode('latin-1'), f)
    L.eval('function(s, n) assert(load(s, "mock"))(n) end')(MOCK, k)
    g.LOADPARK = lambda: deep(L, G[0].globals().DISK)
    L.execute('LOAD("link")'); G[k] = L; return L
UP, FROZEN = set(), set()
def join(k):
    game(k); UP.add(k); G[k].globals().NOW = G[0].globals().NOW
    G[k].execute('MPZ.Link.Start("guest", "h") EV[1] = 1'); G[0].execute('EV[#EV + 1] = %d' % k)
def loads(): return [G[k].globals().LOADS for k in sorted(G) if k]
# seed: what the players do and how long each message takes. scene(G, frames): what happens, once all three play. Returns what is left at the end
def run(seed, scene):
    global G, WIRE, UP, FROZEN, MOCK
    rng = random.Random(seed)
    G.clear(); WIRE.clear(); UP.clear(); FROZEN.clear()
    m0 = MOCK; MOCK = m0.replace('SEED', str(seed))
    Q = {}; now = [0]; handed = [None]
    def frames(n, dt=0.05):
        for _ in range(n):
            now[0] += 1
            for k in sorted(G):
                L = G[k]; g = L.globals()
                if k in FROZEN: continue
                for key in [q for q in Q if q[1] == k]:
                    while Q[key] and Q[key][0][0] <= now[0]:
                        s = Q[key].pop(0)[1]; L.eval('function(k, s) IN[#IN + 1] = { k, s } end')(1 if k else key[0], s)
                if k: L.execute('MPZ.Lobby.bHostAway = %s' % ('true' if G[0].globals().AWAY else 'false'))   # (lobby.lua tells it)
                g.frame(dt)
                out = [(x[1], x[2]) for x in g.SENT.values()]; L.execute('SENT = {}')
                for to, s in out:
                    for d in (([to] if to else [x for x in G if x]) if k == 0 else [0]):
                        if (d or k) in UP:
                            q = Q.setdefault((k, d), []); t = max(now[0] + rng.randint(1, 6), q[-1][0] if q else 0); q.append((t, s)); WIRE.append((k, d, s, now[0]))
                m = g.FILEOUT
                if m:
                    g.FILEOUT = None
                    if k: handed[0] = g.DISK   # (a guest gives its zoo to the host)
                    for s in ("FILE|BEGIN|1000", "FILE|END|1000") if k else (): Q.setdefault((k, 0), []).append((now[0] + 6, s))
                    for d in G if k == 0 else ():
                        if d and d in UP and m >> d & 1:
                            for s in ("FILE|BEGIN|1000", "FILE|END|1000"): Q.setdefault((0, d), []).append((now[0] + 6, s))
    def setall(s):
        for L in G.values(): L.execute(s)
    try:
        game(0); G[0].globals().LOADPARK = lambda: deep(G[0], handed[0])
        G[0].execute('PARK = { parts = {}, staff = {}, zones = {} } for i = 1, 25 do PARK.parts[i] = string.format("bench;%.4f;0.0000;%.4f", i * 3, i * 2) end MPZ.Link.Start("host")')
        frames(100); join(1); frames(500); join(2); frames(700)
        l0 = loads()
        T = scene(G, frames)
        setall('PLAY = nil'); frames(4000)
        z = [L.eval('zoo()').split() for L in G.values()]
        diff = [sorted(set(z[0]) ^ set(x)) for x in z[1:]]
        cr = [(k, c) for k in G for c in G[k].globals().CRASHES.values()]
        n = sum(len(list(L.globals().ACTS.values())) for L in G.values())
        st = [L.eval('MPZ.Link.sState .. tostring(MPZ.bSession)') for L in G.values()]
        return dict(acts=n, loads=[a - b for a, b in zip(loads(), l0)], diff=diff, crashes=cr, state=st, parts=len(z[0]))
    finally: MOCK = m0
