-- Co-op prototype, scenery only: sends the local player's committed build actions to the peer
-- and applies the peer's actions in the running zoo. Loopback TCP, text frames "CMD|a|b|...".
if MPZ.bCoop then return "coop already started" end
-- the link functions come from boot.lua (MPZ.N, one library for everything)
local N = {}
for k, f in pairs(MPZ.N) do N[k] = f end
local Vector3, TransformQ, Quaternion = require("Vector3"), require("TransformQ"), require("Quaternion")
local select, rawget, rawset, getmetatable, pcall, tostring, type, tonumber = select, rawget, rawset, getmetatable, pcall, tostring, type, tonumber
local function L(s) MPZ.log("COOP " .. tostring(s)) end
local function f9(x) return string.format("%.9g", x) end
local bStop = false   -- true once the session is over: every task of this file ends then
local function wait(fn) while not fn() do coroutine.yield() end end
local PL = api.world.GetWorldAPIs().placement
-- id -> resource name of every placed part
local function snapshot() local t, n = {}, 0 for id = 1, 30000 do local s = PL:GetPartResourceName(id) if s then t[id] = s n = id end end return t, n end
local _, nBase = snapshot()
local TRF = api.world.GetWorldAPIs().transform
local tDestroyed = setmetatable({}, { __mode = "k" })
local tLastRay = {}
local bRemote = false   -- true while a peer action is being applied (so it is not sent back)

---------------------------------------------------------------- outgoing: record local actions
local weakK = { __mode = "k" }
local tHier, tOwner = setmetatable({}, weakK), setmetatable({}, weakK)
local tWant = { CreateNewPart = true, CloneExistingPart = true, EditExistingPart = true, DestroyExistingPart = true,
  EditExistingParts = true, CloneExistingParts = true, DestroyExistingParts = true, StartEditingPart_Scenery = true, StartEditingParts_Scenery = true, GetFullUndoChangeList = true, AddBlueprintToCompositeObject = true, GetOngoingPartEdit_Scenery = true, StartEditingPart_Group = true, GetTerrainEditOperation = true }
local tOpOf = setmetatable({}, weakK)   -- terrain edit operation of a hierarchy -> its record (the paint brushes are given that)
local sLastBlueprint
local function started(rec, p, obj)   -- a part's edit object, for its place and its settings (partset.lua)
  p.obj = obj rec.tObjs[#rec.tObjs + 1] = p
  local PS = MPZ.PartSet
  if PS then PS.Hook(obj) PS.Started(p) if p.nFrom then PS.FromCopy(p, p.nFrom) end end
end
local function onCall(rec, name, a1, r1)
  if name == "GetFullUndoChangeList" then if r1 ~= nil then tOwner[r1] = rec end
  elseif name == "GetTerrainEditOperation" then if r1 ~= nil then tOpOf[r1] = rec end
  elseif name == "CreateNewPart" then rec.tPending[r1] = { sKind = "PLACE", sName = a1 }
  elseif name == "CloneExistingPart" then
    rec.tPending[r1] = { sKind = "PLACE", sName = api.world.GetWorldAPIs().placement:GetPartPresentedResourceName(a1), nFrom = a1 }
  elseif name == "EditExistingPart" then rec.tPending[r1] = { sKind = "MOVE" } rec.tIds[a1] = true
  elseif name == "DestroyExistingPart" then rec.tDel[#rec.tDel + 1] = a1 rec.tDelName[a1] = PL:GetPartResourceName(a1)
  elseif name == "DestroyExistingParts" then
    local ok, ids = pcall(function() return a1:GetPartIDCollection() end)
    if ok and type(ids) == "table" then for _, id in pairs(ids) do rec.tDel[#rec.tDel + 1] = id rec.tDelName[id] = PL:GetPartResourceName(id) end
    else rec.tDel[#rec.tDel + 1] = "?" .. tostring(ids) end
  elseif name == "AddBlueprintToCompositeObject" then rec.tBlueprint = { obj = a1, sPath = sLastBlueprint }
  elseif name == "StartEditingPart_Scenery" then
    local p = rec.tPending[a1]
    if p and r1 ~= nil then started(rec, p, r1) end
  -- a selection of several parts, the brush: lists of objects, in the same order
  elseif name == "EditExistingParts" then
    local okI, ids = pcall(function() return a1:GetPartIDCollection() end)
    if okI and type(ids) == "table" then for _, id in pairs(ids) do rec.tIds[id] = true end end
    for _, c in pairs(type(r1) == "table" and r1 or {}) do rec.tPending[c] = { sKind = "MOVE" } end
  elseif name == "CloneExistingParts" then
    for _, c in pairs(type(r1) == "table" and r1 or {}) do
      rec.tPending[c] = { sKind = "PLACE", bClone = true }   -- the game does not say which part it copies: read on the copy, at the commit
    end
  elseif name == "StartEditingParts_Scenery" then
    for i, c in pairs(type(a1) == "table" and a1 or {}) do
      local p, o = rec.tPending[c], type(r1) == "table" and r1[i] or nil
      if p and o ~= nil then started(rec, p, o) end
    end
  elseif name == "StartEditingPart_Group" then rec.bGroup = true   -- the name or the list of a group: nothing anybody sees
  elseif name == "GetOngoingPartEdit_Scenery" then
    if r1 ~= nil and MPZ.PartSet then for _, p in ipairs(rec.tObjs) do if p.obj == r1 or p.obj:GetPlacementPartID() == a1 then MPZ.PartSet.Started({ obj = r1 }, p) break end end end
  end
end
-- The metatables of the game's change-list objects are wrapped once for the whole run of the game. The wrappers call
-- the functions in MPZ.tCoopCb, which every (re)installation of this file replaces: wrappers must never stack, a second
-- layer left the paths of the two games different after a restart of the session (21/12/2026).
MPZ.tCoopCb = MPZ.tCoopCb or {}
local C = MPZ.tCoopCb
local sMark = "MPZ_COOP_HOOK"
-- After a placement the game's tool asks its hierarchy for more change lists (CreateAdditionalPostOpChangelists: a habitat
-- blueprint has some) and commits each one. The other games make their own after applying the placement (postOps below), so
-- these are not "a change no message describes": every habitat blueprint placed ended with the whole zoo sent again
-- (seen by hand, 23/12/2026).
local tPost = setmetatable({}, { __mode = "k" })
C.post = function(t) if not bRemote and type(t) == "table" then for _, c in pairs(t) do tPost[c] = true end end end
-- What a blueprint leaves besides its parts, around its place: the ground on a grid of 49 points and the number of lakes. The
-- game that applied a peer's blueprint says it in its answer and the game that placed it compares: when they differ (or when
-- the other game could not place it), its zoo is shared. A blueprint that came out the same costs nobody a load.
local tBpSent
local function lakeCount() local n = 0 pcall(function() for _ in pairs(api.world.GetWorldAPIs().gameterrain:GetAllLakes() or {}) do n = n + 1 end end) return n end
local function bpGround(x, z)
  local t, vt = {}, api.world.GetWorldAPIs().voxelterrain
  for i = -3, 3 do for j = -3, 3 do
    local ok, id, d = pcall(vt.RayCastAll, vt, Vector3:new(x + i * 6, 500, z + j * 6), Vector3:new(0, -1, 0), 1000)
    t[#t + 1] = ok and id and string.format("%.1f", 500 - (tonumber(tostring(d)) or 0)) or "?"
  end end
  return table.concat(t, " ")
end
local function bpSame(sMine, sTheirs)
  local a, b = {}, {}
  for x in sMine:gmatch("%S+") do a[#a + 1] = x end
  for x in sTheirs:gmatch("%S+") do b[#b + 1] = x end
  if #a ~= #b then return false, "sizes" end
  local nBad = 0
  for i = 1, #a do local u, v = tonumber(a[i]), tonumber(b[i]) if (u == nil) ~= (v == nil) or (u and math.abs(u - v) > 0.35) then nBad = nBad + 1 end end
  return nBad == 0, nBad .. " of " .. #a .. " points"
end
C.chunk = function(self, comp, id, bClone)
  local rec = tHier[self]
  if rec and not bRemote then
    local ok, err = pcall(function()
      local v = TRF:CalculateWorldPosition(id)
      rec.tChunks[#rec.tChunks + 1] = { comp = comp, sPos = f9(v:GetX()) .. "," .. f9(v:GetY()) .. "," .. f9(v:GetZ()), bClone = bClone }
      local cm = getmetatable(comp)
      if type(cm) == "table" and not rawget(cm, sMark) then
        rawset(cm, sMark, true)
        local d = rawget(cm, "Destroy")
        L("composite Destroy hook -> " .. type(d))
        if type(d) == "function" then rawset(cm, "Destroy", function(c, ...) if C.destroyed then C.destroyed(c) end return d(c, ...) end) end
      end
      if C.chunkBase and type(cm) == "table" then C.chunkBase(comp, cm) end
    end)
    if not ok then L("chunk record error " .. tostring(err)) end
  end
end
C.destroyed = function(c) tDestroyed[c] = true end
C.members = function(self, comp, tObjs)
  if tHier[self] and not bRemote then tHier[self].comp = comp end   -- (the tool tells the group, not each part, what the ground is to do)
  if tHier[self] and not bRemote and MPZ.PartSet then MPZ.PartSet.Hook(comp) MPZ.PartSet.Joined(comp, tObjs) end
end
C.remVol = function(self, id)
  local rec = tHier[self]
  if rec and not bRemote then
    if tLastRay.nVol == id and tLastRay.sHit then rec.tVolDel[#rec.tVolDel + 1] = C.volPoint(tLastRay.sHit, id)
    else L("NOT SENT: removal of volume " .. tostring(id) .. ", no cursor hit known for it") end
  end
end
C.after = function(self, name, a1, r1)
  local rec = tHier[self]
  if rec then local ok, err = pcall(onCall, rec, name, a1, r1) if not ok then L("record error " .. name .. " " .. tostring(err)) end end
end
C.bcl = function(self, b)
  local rec = tHier[self]
  if not rec then return end
  rec.bcl = b
  if not bRemote and C.fenceList then pcall(C.fenceList, b, rec) end
end
local function patch(h)
  local mt = getmetatable(h)
  if type(mt) ~= "table" or rawget(mt, sMark) then return end
  rawset(mt, sMark, true)
  -- path demolition: chunks are added to a composite that is then destroyed; whole-volume removal goes through RemoveVolume
  local fChunk = rawget(mt, "AddVolumeChunkToCompositeObject")
  if type(fChunk) == "function" then
    rawset(mt, "AddVolumeChunkToCompositeObject", function(self, comp, id, bClone, ...)
      if C.chunk then C.chunk(self, comp, id, bClone) end
      return fChunk(self, comp, id, bClone, ...)
    end)
  end
  local fAdd = rawget(mt, "AddPartsToCompositeObject")
  if type(fAdd) == "function" then
    rawset(mt, "AddPartsToCompositeObject", function(self, comp, tObjs, ...)
      if C.members then local ok, err = pcall(C.members, self, comp, tObjs) if not ok then L("members record error " .. tostring(err)) end end
      return fAdd(self, comp, tObjs, ...)
    end)
  end
  local fStamp = rawget(mt, "CreateTerrainShapeStamp")
  if type(fStamp) == "function" then
    rawset(mt, "CreateTerrainShapeStamp", function(self, ...)
      local mo = fStamp(self, ...)
      if C.stamp then pcall(C.stamp, self, mo, table.pack(...)) end
      return mo
    end)
  end
  local fPost = rawget(mt, "CreateAdditionalPostOpChangelists")
  if type(fPost) == "function" then
    rawset(mt, "CreateAdditionalPostOpChangelists", function(self, ...)
      local t = fPost(self, ...)
      if C.post then pcall(C.post, t) end
      return t
    end)
  end
  local fRem = rawget(mt, "RemoveVolume")
  if type(fRem) == "function" then
    rawset(mt, "RemoveVolume", function(self, id, ...)
      if C.remVol then C.remVol(self, id) end
      return fRem(self, id, ...)
    end)
  end
  for name in pairs(tWant) do
    local fn = rawget(mt, name)
    if type(fn) == "function" then
      local function after(self, a1, ...)
        if C.after then C.after(self, name, a1, (...)) end
        return ...
      end
      rawset(mt, name, function(self, a1, ...) return after(self, a1, fn(self, a1, ...)) end)
    end
  end
  local g = rawget(mt, "GetHabitatBoundaryChangeList")
  if type(g) == "function" then
    rawset(mt, "GetHabitatBoundaryChangeList", function(self, ...)
      local b = g(self, ...)
      if C.bcl then C.bcl(self, b) end
      return b
    end)
  end
end
local ed = api.world.GetWorldAPIs().editors
local prevCreate = ed.CreateUndoOperationsHierarchy
rawset(ed, "CreateUndoOperationsHierarchy", function(self, ...)
  local h = prevCreate(self, ...)
  tHier[h] = nil local okP, eP = pcall(function() patch(h) tHier[h] = { tPending = {}, tObjs = {}, tDel = {}, tDelName = {}, tOutlines = {}, tChunks = {}, tVolDel = {}, tSplines = {}, tTerOps = {}, tIds = {} } end) if not okP then L("patch error " .. tostring(eP)) end
  return h
end)
-- value <-> text for flat tables and scalars (no '|', ';', ',' or '=' expected in game identifiers)
-- (kept across a restart of the session: the terrain tool loads its packages once, when it opens)
MPZ.tCoopPkg = MPZ.tCoopPkg or setmetatable({}, weakK)
local tPkg = MPZ.tCoopPkg   -- a package the terrain tool loaded (auto paint, 3D noise) -> how it was made
local function enc(v)
  if v ~= nil and tPkg[v] then return "p" .. tPkg[v] end
  local t = type(v)
  if t == "string" then return "s" .. v elseif t == "boolean" then return v and "b1" or "b0"
  elseif t == "number" then return (math.type(v) == "integer" and "i" or "n") .. f9(v) elseif t == "nil" then return "z"
  elseif t == "vector3" then return "v" .. f9(v:GetX()) .. "," .. f9(v:GetY()) .. "," .. f9(v:GetZ())
  elseif t == "vector2" then return "w" .. f9(v:GetX()) .. "," .. f9(v:GetY())
  elseif t == "table" then
    local r = {} for k, x in pairs(v) do r[#r + 1] = tostring(k) .. "=" .. enc(x) end
    table.sort(r) return "t" .. table.concat(r, ";")
  end
  return "u" .. tostring(v)
end
local pkgFor
local function dec(s)
  local c, r = s:sub(1, 1), s:sub(2)
  if c == "p" then return pkgFor(r) end
  if c == "w" then local x, y = r:match("([^,]+),([^,]+)") return require("Vector2"):new(tonumber(x), tonumber(y)) end
  if c == "s" then return r elseif c == "b" then return r == "1" elseif c == "i" then return math.tointeger(tonumber(r)) or tonumber(r)
  elseif c == "v" then local x, y, z = r:match("([^,]+),([^,]+),([^,]+)") return Vector3:new(tonumber(x), tonumber(y), tonumber(z))
  elseif c == "n" then return tonumber(r) elseif c == "t" then
    local t = {} for k, x in r:gmatch("([^=;]+)=([^;]*)") do t[k] = dec(x) end return t
  end
  return nil
end
local function v3(v) return f9(v:GetX()) .. "," .. f9(v:GetY()) .. "," .. f9(v:GetZ()) end
local function encList(n, ...) local r = {} for i = 1, n do r[i] = enc((select(i, ...))) end return table.concat(r, "~") end
local vol = api.world.GetWorldAPIs().volumes
local tSpline = setmetatable({}, weakK)   -- spline move object -> record
local tVolPrev = {}
-- What a tool asks the ground to do under the object it holds (editors:SetTerrainActionOnMoveObject): flatten it, fill it up
-- to a path, dig a tunnel for it. Kept for each object so that the other games ask the same: without it a path laid over a
-- slope left the ground as it was in the other games.
MPZ.tCoopTerAct = MPZ.tCoopTerAct or setmetatable({}, weakK)
local tTerAct = MPZ.tCoopTerAct   -- (kept across a restart of the session: an object may be in hand then)
local prevSetTerAct = ed.SetTerrainActionOnMoveObject
if type(prevSetTerAct) == "function" then
  rawset(ed, "SetTerrainActionOnMoveObject", function(self, mo, n, ...)
    if not bRemote and mo ~= nil then tTerAct[mo] = n end
    return prevSetTerAct(self, mo, n, ...)
  end)
end
local function terAct(...)
  for i = 1, select("#", ...) do local o = (select(i, ...)) if o ~= nil and tTerAct[o] ~= nil then return tTerAct[o] end end
  local ok, n = pcall(function() return vol:GetVCTerrainAction() end)
  return ok and n or nil
end
local function wrapVol(name, fn)
  local prev = vol[name]
  if type(prev) ~= "function" then return end
  tVolPrev[name] = prev
  rawset(vol, name, function(self, ...)
    if not bRemote then local ok, err = pcall(fn, ...) if not ok then L("vol record error " .. name .. " " .. tostring(err)) end end
    return prev(self, ...)
  end)
end
do
  local prev = vol.CreateMoveObjectForVolumeSpline
  tVolPrev.CreateMoveObjectForVolumeSpline = prev
  rawset(vol, "CreateMoveObjectForVolumeSpline", function(self, hier, tr, ...)
    local mo = prev(self, hier, tr, ...)
    local sFl = encList(select("#", ...), ...)
    if not bRemote then local okR, errR = pcall(function()
      local rec = tHier[hier]
      L("spline created rec=" .. tostring(rec ~= nil) .. " mo=" .. tostring(mo))
      if rec and mo ~= nil then
        local sp = { obj = mo, sStart = v3(tr:GetPos()), sFlags = sFl, tCps = {} }
        tSpline[mo] = sp
        rec.tSplines[#rec.tSplines + 1] = sp
      end
    end) if not okR then L("spline record error " .. tostring(errR)) end end
    return mo
  end)
end
wrapVol("SetSplinePathData", function(mo, ...) local sp = tSpline[mo] if sp then sp.sData = encList(select("#", ...), ...) end end)
wrapVol("SetSplineBorderData", function(mo, ...) local sp = tSpline[mo] if sp then sp.sBorder = encList(select("#", ...), ...) end end)
wrapVol("SetSplineBuildingOptions", function(mo, ...) local sp = tSpline[mo] if sp then sp.sOpts = encList(select("#", ...), ...) end end)
wrapVol("SetSplineControlPoint", function(mo, v) local sp = tSpline[mo] if sp then sp.tCps[#sp.tCps + 1] = v3(v) end end)
-- deep value <-> text for nested tables (volume outlines): no '|' in the result
local function ser(v, d)
  local t = type(v)
  if t == "string" then local x = v:gsub("|", "\1") return "s" .. #x .. ":" .. x
  elseif t == "boolean" then return v and "b1" or "b0"
  elseif t == "number" then return (math.type(v) == "integer" and "i" or "n") .. f9(v) .. ";"
  elseif t == "vector3" then return "v" .. f9(v:GetX()) .. "," .. f9(v:GetY()) .. "," .. f9(v:GetZ()) .. ";"
  elseif t == "vector2" then return "w" .. f9(v:GetX()) .. "," .. f9(v:GetY()) .. ";"
  elseif t == "table" and (d or 0) < 8 then
    local r, n = {}, 0
    for k, x in pairs(v) do n = n + 1 r[#r + 1] = ser(k, (d or 0) + 1) .. ser(x, (d or 0) + 1) end
    return "t" .. n .. ":" .. table.concat(r)
  end
  return "z" .. (t == "nil" and "" or t) .. ";"
end
local Vector2ok, Vector2 = pcall(require, "Vector2")
local function deser(s, i)
  local c = s:sub(i, i)
  if c == "s" then local j = s:find(":", i, true) local n = tonumber(s:sub(i + 1, j - 1)) return (s:sub(j + 1, j + n):gsub("\1", "|")), j + n + 1
  elseif c == "b" then return s:sub(i + 1, i + 1) == "1", i + 2 end
  local j = s:find("[;:]", i)
  local body = s:sub(i + 1, j - 1)
  if c == "i" then return math.tointeger(tonumber(body)) or tonumber(body), j + 1
  elseif c == "n" then return tonumber(body), j + 1
  elseif c == "v" then local x, y, z = body:match("([^,]+),([^,]+),([^,]+)") return Vector3:new(tonumber(x), tonumber(y), tonumber(z)), j + 1
  elseif c == "w" then local x, y = body:match("([^,]+),([^,]+)") return (Vector2ok and Vector2:new(tonumber(x), tonumber(y)) or nil), j + 1
  elseif c == "t" then
    local t, k, x = {}, nil, nil
    i = j + 1
    for _ = 1, tonumber(body) do k, i = deser(s, i) x, i = deser(s, i) if k ~= nil then t[k] = x end end
    return t, i
  end
  return nil, j + 1
end
MPZ.CoopSer = { ser = ser, deser = deser }
local okPS, rPS = pcall(dofile, MPZ.sBase .. "partset.lua")   -- the settings of a part (colours, text...)
L("partset.lua -> " .. tostring(okPS) .. " " .. tostring(rPS))
if not okPS then MPZ.PartSet = nil end
local function partText(p) if not MPZ.PartSet then return "" end local ok, s = pcall(MPZ.PartSet.Text, p, function(id) return "\3" .. tostring(id) .. "\4" end) if not ok then L("settings not sent: " .. tostring(s)) return "" end return s end
-- shape / free-drawn paths: volumes:CreateMoveObjectForVolumeOutline(composite, hierarchy, tOutline, nClip, nGrounded, bSticks)
do
  local prev = vol.CreateMoveObjectForVolumeOutline
  L("CreateMoveObjectForVolumeOutline is a " .. type(prev))
  tVolPrev.CreateMoveObjectForVolumeOutline = prev
  if type(prev) == "function" then rawset(vol, "CreateMoveObjectForVolumeOutline", function(self, comp, hier, tOutline, nClip, nGround, ...)
    local mo = prev(self, comp, hier, tOutline, nClip, nGround, ...)
    if not bRemote then local okR, errR = pcall(function()
      local rec = tHier[hier]
      L("outline created rec=" .. tostring(rec ~= nil) .. " mo=" .. tostring(mo) .. " type=" .. tostring(type(tOutline) == "table" and tOutline.sOutlineType))
      if rec then
        local o = { mo = mo, comp = comp, sOutline = ser(tOutline), nClip = nClip, nGround = nGround }
        tSpline[mo or comp] = o
        rec.tOutlines[#rec.tOutlines + 1] = o
      end
    end) if not okR then L("outline record error " .. tostring(errR)) end end
    return mo
  end) end
end
do
  local prev = vol.Raycast
  tVolPrev.Raycast = prev
  if type(prev) == "function" then rawset(vol, "Raycast", function(self, vS, vD, ...)
    local nDist, nVol, nEdge = prev(self, vS, vD, ...)
    if not bRemote and nDist and nVol then pcall(function() tLastRay.nVol = nVol tLastRay.sHit = v3(vS + vD * nDist) end) end
    return nDist, nVol, nEdge
  end) end
end
wrapVol("SetStampInfoOnMoveObject", function(mo, a, b, c) local o = tSpline[mo] if o then o.sStamp = f9(a) .. "," .. f9(b) .. "," .. f9(c) end end)
wrapVol("ClearSplineControlPoint", function(mo) local sp = tSpline[mo] if sp then sp.tCps[#sp.tCps] = nil end end)
-- The tools that change a path that exists (move a corner or an edge, cut an edge, extend, round a corner, erase with the
-- brush) take hold of "control handles": numbers that hold the path's own number, which is not the same in every game. The
-- tool finds them under the cursor's ray (VolumeSelectMode) or under its brush (VolumeBrushMode): that ray, or those brush
-- positions, are what the others are told, and each game finds its own handles there. Until 0.5.5 every such change ended
-- with the whole zoo sent again.
-- (one table for all of it: a Lua chunk holds 200 local names at most, and this file is close to that)
local HD = { tKinds = {}, nCommits = 0 }   -- (one table for what the path editing needs: this file is near Lua's 200 local variables)
-- Path chunks moved or copied with a selection (MultiFeatureMoveMode: AddVolumeChunkToCompositeObject). The chunks do not move
-- before the commit and the place of the composite says little: the tool puts its origin at the centre of what it holds,
-- which is not the same in a game that only redoes the chunks. What goes to the others is the MOVEMENT: a composite that was
-- never touched stands at the origin, unturned (probed 24/12/2026), so the movement given as its transform moves its chunks
-- the same way. The movement is what the composite did since its first chunk, the calls that only move its origin left out.
do
  local tBase = setmetatable({}, weakK)   -- composite -> { R, t: the movement so far, b: its frame at the last change of origin }
  local function frame(o)
    local p, q = o:GetPosition(), o:GetQuaternion()
    local f, u = q:GetF(), q:GetU()
    local F, U = { f:GetX(), f:GetY(), f:GetZ() }, { u:GetX(), u:GetY(), u:GetZ() }
    return { p = { p:GetX(), p:GetY(), p:GetZ() }, U = U, F = F, S = { U[2] * F[3] - U[3] * F[2], U[3] * F[1] - U[1] * F[3], U[1] * F[2] - U[2] * F[1] } }
  end
  local function between(a, b)   -- the movement x -> R x + t that takes frame a to frame b
    local R, t = {}, {}
    for i = 1, 3 do R[i] = {} for j = 1, 3 do R[i][j] = b.S[i] * a.S[j] + b.U[i] * a.U[j] + b.F[i] * a.F[j] end end
    for i = 1, 3 do t[i] = b.p[i] - (R[i][1] * a.p[1] + R[i][2] * a.p[2] + R[i][3] * a.p[3]) end
    return R, t
  end
  local function moved(comp)
    local x = tBase[comp]
    if not x or x.bLost then return nil end
    local R2, t2 = between(x.b, frame(comp))
    local R, t = {}, {}
    for i = 1, 3 do
      R[i] = {}
      for j = 1, 3 do R[i][j] = R2[i][1] * x.R[1][j] + R2[i][2] * x.R[2][j] + R2[i][3] * x.R[3][j] end
      t[i] = R2[i][1] * x.t[1] + R2[i][2] * x.t[2] + R2[i][3] * x.t[3] + t2[i]
    end
    return R, t
  end
  -- a call that moves the origin of the composite and not what it holds: the movement so far is kept, the frame read again
  C.pivot = function(comp, fn, ...)
    local x = tBase[comp]
    if not x then return fn(comp, ...) end
    local ok, R, t = pcall(moved, comp)
    local r = table.pack(fn(comp, ...))
    local okB, b = pcall(frame, comp)
    if ok and R and okB then x.R, x.t, x.b = R, t, b else x.bLost = true end
    return table.unpack(r, 1, r.n)
  end
  local bNoPivot
  C.chunkBase = function(comp, cm)
    if tBase[comp] then return end
    tBase[comp] = { R = { { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } }, t = { 0, 0, 0 }, b = frame(comp) }
    for _, k in ipairs({ "SetCompositeOriginToOBBCentre", "AlignCompositeRotation", "DecayCompositeAlignmentType", "RequestCompositeAlignmentType" }) do
      if not rawget(cm, sMark .. k) then
        local f = rawget(cm, k)
        if type(f) == "function" then
          rawset(cm, sMark .. k, true)
          rawset(cm, k, function(c, ...) if C.pivot then return C.pivot(c, f, ...) end return f(c, ...) end)
        else bNoPivot = true L("composite: no method " .. k .. ", path chunks moved are not described") end
      end
    end
  end
  -- CHUNKS|place of each chunk;...|copy|movement (10 fields, as a transform)|terrain action|"+" when parts of the same
  -- selection follow.  Also returns the places to look at afterwards. nil and why when the others could not redo it.
  HD.chunkMsg = function(tM)
    if bNoPivot then return nil, "the origin of a composite cannot be followed" end
    if #tM > 300 then return nil, "more than 300 chunks" end
    local comp, bClone = tM[1].comp, tM[1].bClone and true or false
    for _, c in ipairs(tM) do if c.comp ~= comp or (c.bClone and true or false) ~= bClone then return nil, "several groups" end end
    local R, t = moved(comp)
    if not R then return nil, "movement unknown" end
    local okS, nS = pcall(function() return comp:GetScale() end)
    if okS and type(nS) == "number" and math.abs(nS - 1) > 0.0001 then return nil, "scaled" end
    local okM, nM = pcall(function() return comp:GetMirrorMask() end)
    if okM and nM ~= nil and nM ~= 0 then return nil, "mirrored" end
    for i = 1, 3 do if t[i] ~= t[i] or math.abs(t[i]) > 1e5 then return nil, "movement out of range" end end
    -- (read from places kept as short floats: a move of 7 m came out as 7.00003; to the tenth of a millimetre)
    for i = 1, 3 do t[i] = math.floor(t[i] * 1e4 + 0.5) / 1e4 end
    local sX = table.concat({ f9(t[1]), f9(t[2]), f9(t[3]), f9(R[1][3]), f9(R[2][3]), f9(R[3][3]), f9(R[1][2]), f9(R[2][2]), f9(R[3][2]), "1" }, "|")
    local tP, tPts = {}, {}
    for i, c in ipairs(tM) do tP[i] = c.sPos end
    for i = 1, #tM, math.max(1, (#tM + 5) // 6) do
      local x, y, z = tM[i].sPos:match("^([^,]+),([^,]+),([^,]+)$")
      x, y, z = tonumber(x), tonumber(y), tonumber(z)
      if not bClone then tPts[#tPts + 1] = tM[i].sPos end
      tPts[#tPts + 1] = f9(R[1][1] * x + R[1][2] * y + R[1][3] * z + t[1]) .. "," .. f9(R[2][1] * x + R[2][2] * y + R[2][3] * z + t[2]) .. "," .. f9(R[3][1] * x + R[3][2] * y + R[3][3] * z + t[3])
    end
    local nT = MPZ.tCoopTerAct[comp]
    -- (the tool that gives a colour to a selection builds the same composite and moves nothing)
    local bStill = not bClone and t[1] == 0 and t[2] == 0 and t[3] == 0 and R[1][1] > 0.999999 and R[2][2] > 0.999999 and R[3][3] > 0.999999
    return "CHUNKS|" .. table.concat(tP, ";") .. "|" .. (bClone and "1" or "0") .. "|" .. sX .. "|" .. tostring(nT ~= nil and nT or ""), table.concat(tPts, ";"), bStill
  end
  -- a movement read from a message: a forward and an up of length one, square to each other, and no scale
  HD.rigid = function(a, i, bScaled)
    local n = function(k) return tonumber(a[i + k]) end
    for k = 0, 9 do local x = n(k) if not x or x ~= x or math.abs(x) > 1e5 then return false end end
    local ff, uu, fu = n(3) ^ 2 + n(4) ^ 2 + n(5) ^ 2, n(6) ^ 2 + n(7) ^ 2 + n(8) ^ 2, n(3) * n(6) + n(4) * n(7) + n(5) * n(8)
    return math.abs(ff - 1) < 0.002 and math.abs(uu - 1) < 0.002 and math.abs(fu) < 0.002 and (n(9) == 1 or bScaled and n(9) > 0.01 and n(9) < 100) and true or false
  end
end
-- A ride moved with a selection (flatrides:MoveFlatRide, api.track.MoveTrack): nothing describes it yet. The commit says so,
-- and the whole zoo goes: before, the rest of the selection was sent and the ride stayed where it was in the other games.
HD.tRide = {}
for _, x in ipairs({ { api.world.GetWorldAPIs().flatrides, "MoveFlatRide", 2 }, { api.track, "MoveTrack", 1 } }) do
  local o, k, nH = x[1], x[2], x[3]
  local okF, prev = pcall(function() return o[k] end)
  if okF and type(prev) == "function" then
    local okS = pcall(rawset, o, k, function(...)
      local h = (select(nH, ...))
      local rec = h ~= nil and tHier[h]
      -- (where the composite stands now: the same tool call gives a colour to a selection, and moves nothing then)
      if rec and not bRemote and not rec.tRideAt then
        local comp = (select(nH + 1, ...))
        local okX, sAt = pcall(function() return HD.xform(comp) end)
        rec.tRideAt = { comp, okX and sAt or "?" }
      end
      return prev(...)
    end)
    if okS then HD.tRide[#HD.tRide + 1] = { o, k, prev } end
  end
end
-- A ride's settings that are an edit of the zoo (number of trains, their speed, the colours): each game does the same edit.
--   RIDEOP|place of the ride;function;arguments...
HD.tRideOps = { SetNumTrains = true, SetPoweredTrainsSpeed = true, SetMaterialFlexiColourForTrack = true, SetMaterialFlexiColourForCarsOnTrack = true, SetPatternTextureForCarsOnTrack = true }
HD.ridePrev = {}
HD.rideKey = function(ride)   -- a ride stands where its stations are: the first of them in the order of the places
  local t = {}
  for _, e in pairs(api.world.GetWorldAPIs().rides:GetStationsForRide(ride) or {}) do
    local p = api.world.GetWorldAPIs().transform:CalculateWorldPosition(e)
    t[#t + 1] = string.format("%.2f,%.2f,%.2f", p:GetX(), p:GetY(), p:GetZ())
  end
  table.sort(t)
  return t[1]
end
HD.rideAt = function(s) for _, n in pairs(api.world.GetWorldAPIs().rides:GetAllRides() or {}) do if s ~= nil and HD.rideKey(n) == s then return n end end end
HD.rideOf = function(holder) return api.track.GetTrackEntity(holder) end
for _, x in ipairs({ { api.world.GetWorldAPIs().track, 1 }, { api.track, 0 } }) do
  local o, nSelf = x[1], x[2]
  for k in pairs(HD.tRideOps) do
    local okF, prev = pcall(function() return o[k] end)
    if okF and type(prev) == "function" then
      local okS = pcall(rawset, o, k, function(...)
        if not bRemote and not HD.bRideIn then
          local h = (select(nSelf + 1, ...))
          local rec = h ~= nil and tHier[h]
          if rec then
            local a = table.pack(select(nSelf + 2, ...))
            local ok, s = pcall(function()
              local t = { HD.rideKey(HD.rideOf(a[1])) or error("no station"), k, a.n - 1 }
              for i = 2, a.n do t[i + 2] = HD.ser(a[i]) end
              return HD.ser(t)
            end)
            rec.tRideOps = rec.tRideOps or {}
            if ok then table.insert(rec.tRideOps, s) else rec.bRideOdd = true L("ride setting not described: " .. tostring(s)) end
          end
        end
        HD.bRideIn = true   -- (one of the two may call the other)
        local r = table.pack(pcall(prev, ...))
        HD.bRideIn = false
        if not r[1] then error(r[2], 0) end
        return table.unpack(r, 2, r.n)
      end)
      if okS then HD.tRide[#HD.tRide + 1] = { o, k, prev } HD.ridePrev[k] = HD.ridePrev[k] or { prev, nSelf == 1 and o or nil } end
    end
  end
end
-- tKinds: the kinds the others can redo. Not the paint brush (it applies the tool's whole style), and not yet the rounding of
-- corners (no test could make one: until one does, the whole zoo goes, as before).
for _, k in ipairs({ "SurfaceAndSplitEdge", "SurfaceAndMoveEdge", "Expand", "DeletePaths" }) do
  local n = vol["ControlHandlesType_" .. k]
  if math.type(n) == "integer" then HD.tKinds[n] = k end
end
do
  local tHandKinds = HD.tKinds
  local tFinds = {}                           -- the last few searches under a ray: { s = their text, t = { handle = true }, n }
  local tBrushOf = setmetatable({}, weakK)    -- selection of a brush -> the brush positions that added handles to it
  local prevFind = vol.FindAndDrawControlHandles
  if type(prevFind) == "function" then
    tVolPrev.FindAndDrawControlHandles = prevFind
    rawset(vol, "FindAndDrawControlHandles", function(self, nType, nFlags, vS, vD, ...)
      local tH, vHit = prevFind(self, nType, nFlags, vS, vD, ...)
      if not bRemote and type(tH) == "table" and next(tH) ~= nil then pcall(function()
        local t, n = {}, 0
        for _, h in pairs(tH) do t[h] = true n = n + 1 end
        table.insert(tFinds, 1, { s = tostring(nType) .. "~" .. tostring(nFlags) .. "~" .. v3(vS) .. "~" .. v3(vD) .. "~" .. (vHit ~= nil and v3(vHit) or "z"), t = t, n = n, nType = nType })
        tFinds[5] = nil
      end) end
      return tH, vHit
    end)
  end
  local prevAppend = vol.AppendBrushHandles
  if type(prevAppend) == "function" then
    tVolPrev.AppendBrushHandles = prevAppend
    rawset(vol, "AppendBrushHandles", function(self, nType, nFlags, vPos, nR, nH, tSel, ...)
      if bRemote or type(tSel) ~= "table" then return prevAppend(self, nType, nFlags, vPos, nR, nH, tSel, ...) end
      local n0 = 0 for _ in pairs(tSel) do n0 = n0 + 1 end
      local r = table.pack(prevAppend(self, nType, nFlags, vPos, nR, nH, tSel, ...))
      pcall(function()
        local n1 = 0 for _ in pairs(tSel) do n1 = n1 + 1 end
        if n1 > n0 then
          local b = tBrushOf[tSel] if not b then b = { nType = nType } tBrushOf[tSel] = b end
          if b.nType ~= nType then b.bMixed = true end
          b[#b + 1] = tostring(nType) .. "~" .. tostring(nFlags) .. "~" .. v3(vPos) .. "~" .. f9(nR) .. "~" .. f9(nH)
        end
      end)
      return table.unpack(r, 1, r.n)
    end)
  end
  local prevHand = vol.CreateMoveObjectsForControlHandles
  if type(prevHand) == "function" then
    tVolPrev.CreateMoveObjectsForControlHandles = prevHand
    rawset(vol, "CreateMoveObjectsForControlHandles", function(self, comp, hier, tSel, ...)
      local r = table.pack(prevHand(self, comp, hier, tSel, ...))
      if not bRemote then pcall(function()
        local rec = tHier[hier]
        if not rec or type(tSel) ~= "table" then return end
        local n = 0 for _ in pairs(tSel) do n = n + 1 end
        local sDesc, b = false, tBrushOf[tSel]
        if b then
          if #b <= 120 and not b.bMixed and tHandKinds[b.nType] then sDesc = "B" .. n .. "^" .. table.concat(b, "^") end
        else
          for _, f in ipairs(tFinds) do
            if f.n == n and tHandKinds[f.nType] then
              local bAll = true
              for h in pairs(tSel) do if not f.t[h] then bAll = false break end end
              if bAll then sDesc = "F" .. n .. "^" .. f.s break end
            end
          end
        end
        rec.tHandles = { comp = comp, sDesc = sDesc }
      end) end
      return table.unpack(r, 1, r.n)
    end)
  end
end
-- The settings of the path tool that the game reads when handles are changed (how far a corner is rounded, what wins where
-- two paths meet...): the others use the sender's for that change, then get their own back.
HD.tVC = { "Priority", "RightAngledJoints", "SharpCorners", "RoundingRadius", "GroundedRequest", "HideFoundation", "AddTunnel", "Depth", "UseWorkingPlane", "WorkingPlaneHeight" }
HD.vcText = function()
  local t = {}
  for _, k in ipairs(HD.tVC) do
    local ok, v = pcall(function() return vol["GetVC" .. k](vol) end)
    if ok and (type(v) == "boolean" or type(v) == "number") then t[#t + 1] = k .. "=" .. enc(v) end
  end
  return table.concat(t, ";")
end
-- terrain brushes: gameterrain:Add...ToChangeList(changeList, ...) on a terrain hierarchy's change list
local gt = api.world.GetWorldAPIs().gameterrain
local tTer = setmetatable({}, weakK)      -- change list / preview token -> { sFlags, tOps }
local tGtPrev, sLastTerFlags = {}, ""
local sUncoveredLake
local tLake = setmetatable({}, weakK)   -- change list / preview token of the water tool -> the message for the others
-- A lake has a number of its own in each game: the others are told where it is (its filling point) and find theirs there.
local nLastAssoc   -- the lake the terrain tool tied its edit to (SetTerrainEditOpAssociatedLake), since its last hierarchy
local function lakeAt(id) local ok, s = pcall(function() return v3(gt:GetLakeFillPoint(id)) end) return ok and s or "?" end
local tBrushSet = {}   -- the brushes: the only functions a TERRAIN message may name
local function wrapTerrainAdd(name)
  local prev = gt[name]
  tGtPrev[name] = prev
  tBrushSet[name] = true
  -- (AddGradientConstrainedBrushToChangeList takes a lake first too, without saying so in its name)
  local bLake = name:find("Lake", 1, true) ~= nil or name == "AddGradientConstrainedBrushToChangeList"
  rawset(gt, name, function(self, cl, ...)
    if not bRemote and cl ~= nil then
      local sArgs = encList(select("#", ...), ...)
      -- the brushes that mind the water take a lake first, or a tracker of that lake then the lake
      local sLake = ""
      if bLake then
        for i = 1, 2 do
          local x = (select(i, ...))
          if type(x) == "number" then sLake = i .. ":" .. lakeAt(x) .. ((i == 2 and (select(1, ...)) ~= nil) and ":T" or "") break end
        end
      end
      local rec = tHier[cl] or tOwner[cl] or tOpOf[cl]
      if not rec and tLake and tLake[cl] and name == "AddLakeRemoveToChangeList" then
        tLake[cl] = tLake[cl] .. ";" .. lakeAt((...))
      elseif rec then
        rec.sTerFlags = sLastTerFlags
        -- a package this session never saw being loaded (the tool was opened before the mod started): the others cannot load
        -- it, and a brush given nothing in its place is not the same brush
        for i = 1, select("#", ...) do
          if enc((select(i, ...))):sub(1, 1) == "u" and not (i == 1 and sLake:sub(-2) == ":T") then rec.sTerBad = "a brush given something this session did not see being made (" .. name .. ", argument " .. i .. ")" end
        end
        rec.tTerOps[#rec.tTerOps + 1] = name .. "|" .. sArgs .. "|" .. (tHier[cl] and "h" or tOwner[cl] and "c" or "o") .. "|" .. sLake .. "|" .. (nLastAssoc ~= nil and lakeAt(nLastAssoc) or "")
      else L("terrain op on unknown list " .. name) end
    end
    return prev(self, cl, ...)
  end)
end
-- pairs() only shows the functions of an API table that were already used once (seen 21/12/2026: the brushes were not
-- wrapped and no terrain stroke was sent), so the brushes are named here; the ones this game does not have are skipped.
local tBrushes = {
  "AddAttractBrushToChangeList", "AddAttractBrushWithLakeSupportToChangeList", "AddAutoPaintToChangeList",
  "AddAutoPaintVoxelColoursToChangeList", "AddBuildingAudioToChangeList", "AddChildrenToChangeList",
  "AddCloseLakePinchPointToChangeList", "AddCloseTrivialLakePinchPointToChangeList", "AddCompoundAutoPaintToChangeList",
  "AddCurlBrushToChangeList", "AddCurlBrushWithLakeSupportToChangeList", "AddDrawWithTestBrushToChangeList",
  "AddErodeBrushToChangeList", "AddExpandLakeBrushToChangeList", "AddFlattenToChangeList",
  "AddGradientConstrainedBrushToChangeList", "AddGradientConstrainedModifiersToChangeList",
  "AddGradientConstrainedPaintToChangeList", "AddLakeRemoveToChangeList", "AddLowerToPlaneToChangeList",
  "AddLowerToPlaneWithLakeSupportToChangeList", "AddMaskedBrushToChangeList",
  "AddMaskedBrushWithLakeSupportToChangeList", "AddNoisyBrushToChangeList", "AddNoisyBrushWithLakeSupportToChangeList",
  "AddOpenLakeJoinToChangeList", "AddPaintVoxelColoursToChangeList", "AddPaintVoxelColoursTowardsDataToChangeList",
  "AddPaintVoxelModifiersToChangeList", "AddPinchBrushToChangeList", "AddPlaneFlattenToChangeList",
  "AddPlaneFlattenWithLakeSupportToChangeList", "AddPushPullToChangeList", "AddPushPullWithLakeSupportToChangeList",
  "AddRaiseToPlaneToChangeList", "AddRemoveCapsuleToChangeList", "AddRemoveSphereToChangeList",
  "AddRemoveTestHullToChangeList", "AddRoughenToChangeList", "AddRoughenWithLakeSupportToChangeList",
  "AddSharpenBrushToChangeList", "AddSharpenBrushWithLakeSupportToChangeList", "AddShrinkLakeBrushToChangeList",
  "AddSkirtRevealFillToChangeList", "AddSkirtRevealToChangeList", "AddSmoothBrushToChangeList",
  "AddSmoothBrushWithLakeSupportToChangeList", "AddSmoothLakeBrushToChangeList", "AddSmoothToChangeList",
  "AddSmoothVoxelColoursToChangeList", "AddSmoothWithLakeSupportToChangeList", "AddSplineAudioToChangeList",
  "AddTerraceToChangeList", "AddTerraceWithLakeSupportToChangeList", "AddTransportRideStationAudioToChangeList",
  "AddTriPlanarAutoPaintToChangeList",
}
local nBrushes = 0
for _, name in ipairs(tBrushes) do
  local ok, f = pcall(function() return gt[name] end)
  if ok and type(f) == "function" then wrapTerrainAdd(name) nBrushes = nBrushes + 1 end
end
L("terrain brushes wrapped: " .. nBrushes)
do
  local prev = gt.SetTerrainEditOpCollisionFlags
  tGtPrev.SetTerrainEditOpCollisionFlags = prev
  rawset(gt, "SetTerrainEditOpCollisionFlags", function(self, op, ...)
    if not bRemote then sLastTerFlags = encList(select("#", ...), ...) end
    return prev(self, op, ...)
  end)
end
do
  local prev = gt.SetTerrainEditOpAssociatedLake
  if type(prev) == "function" then
    tGtPrev.SetTerrainEditOpAssociatedLake = prev
    rawset(gt, "SetTerrainEditOpAssociatedLake", function(self, op, id, ...) if not bRemote then nLastAssoc = id end return prev(self, op, id, ...) end)
  end
  -- the packages the terrain tool loads and hands to its brushes: remembered by name, the other games load the same
  for _, k in ipairs({ "CreateCompoundAutoPaintPackage", "CreateTriPlanarBrushPackage", "CreateHeightStampPackage" }) do
    local okF, prevK = pcall(function() return gt[k] end)
    if okF and type(prevK) == "function" then
      tGtPrev[k] = prevK
      rawset(gt, k, function(self, ...)
        local p = prevK(self, ...)
        if p ~= nil then
          local t = { k } for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
          pcall(function() tPkg[p] = table.concat(t, "^") end)
        end
        return p
      end)
    end
  end
  -- A lake cut in two where it is pinched, or joined to its neighbour (the marks of the terrain tool:
  -- TerrainEditMode.AsyncCloseLakePinchPoint / AsyncOpenLakeJoin): the game takes the lakes away, digs or closes, and makes
  -- the new lakes, in one change. What it was asked is remembered with the lakes named by where they are filled; the commit
  -- sends it (LAKEOP) when it is exactly that, and the whole zoo otherwise, as before.
  HD.tLakeCl, HD.tLakePrev = setmetatable({}, { __mode = "k" }), {}
  for _, k in ipairs({ "CreateLakeSplitHighLevelChangeList", "CreateLakeJoinHighLevelChangeList", "CreateLakeRemoveHighLevelChangeList" }) do
    local okF, prevK = pcall(function() return gt[k] end)
    if okF and type(prevK) == "function" then
      HD.tLakePrev[k] = prevK
      rawset(gt, k, function(self, ...)
        local r = table.pack(prevK(self, ...))
        local cl, n1, n2 = r[1], ...
        if cl ~= nil and not bRemote then
          pcall(function()
            if k == "CreateLakeRemoveHighLevelChangeList" then
              -- (the lakes taken away first: one, or a list; the commit asks that they are those cut or joined, no other)
              local t = {}
              for _, id in pairs(type(n1) == "table" and n1 or { n1 }) do t[#t + 1] = lakeAt(id) end
              table.sort(t)
              HD.tLakeCl[cl] = "R|" .. table.concat(t, ";")
            else
              HD.tLakeCl[cl] = (k == "CreateLakeSplitHighLevelChangeList" and "S" or "J") .. "|" .. lakeAt(n1) .. "|" .. (n2 ~= nil and lakeAt(n2) or "")
            end
          end)
        end
        return table.unpack(r, 1, r.n)
      end)
    end
  end
  for _, k in ipairs({ "AddLakeGenericOperationToInitialCompositeOperation", "AddLakeGenericOperationToLastCompositeOperation" }) do
    local okF, prevK = pcall(function() return gt[k] end)
    if okF and type(prevK) == "function" then
      tGtPrev[k] = prevK
      rawset(gt, k, function(self, ...)
        if not bRemote then
          sUncoveredLake = "a lake cut in two or joined to another"
          local h, cl = ...
          local rec = h ~= nil and tHier[h]
          if rec then
            -- (what the tool does, and nothing else, is sent: the lakes taken away first, the cut or the join last, once each)
            local sCl = cl ~= nil and HD.tLakeCl[cl] or "?"
            rec.nLakeGen = (rec.nLakeGen or 0) + 1
            if k == "AddLakeGenericOperationToInitialCompositeOperation" and sCl:sub(1, 2) == "R|" and not rec.sLakeRem then rec.sLakeRem = sCl:sub(3)
            elseif k == "AddLakeGenericOperationToLastCompositeOperation" and (sCl:sub(1, 2) == "S|" or sCl:sub(1, 2) == "J|") and not rec.sLakeOp then rec.sLakeOp = sCl
            else rec.bLakeOdd = true end
          end
        end
        return prevK(self, ...)
      end)
    end
  end
end
-- Terrain stamps (TerrainShapeStampMode: a shape dug or raised; TerrainHeightStampMode: a relief from a picture): an object
-- held like a piece of scenery, whose commit shapes the ground. Nothing described them: the whole zoo went to the others.
local tStampOf = setmetatable({}, weakK)   -- the object of a stamp -> { mo, sKind, sPkg, sArgs }
local prevStampShape
C.stamp = function(h, mo, tArgs)
  local rec = tHier[h]
  if rec and mo ~= nil and not bRemote then
    local st = { mo = mo, sKind = "shape", sPkg = "", sArgs = encList(tArgs.n, table.unpack(tArgs, 1, tArgs.n)) }
    rec.tStamp = st
    tStampOf[mo] = st
  end
end
do
  local sct = api.world.GetWorldAPIs().scenery_terrain
  local okS, f = pcall(function() return sct.SetTerrainStampShape end)
  if okS and type(f) == "function" then
    prevStampShape = f
    rawset(sct, "SetTerrainStampShape", function(self, mo, ...)
      if not bRemote and mo ~= nil and tStampOf[mo] then tStampOf[mo].sArgs = encList(select("#", ...), ...) end
      return f(self, mo, ...)
    end)
  end
  local okC, fC = pcall(function() return gt.CreateMoveObjectHeightStamp end)
  if okC and type(fC) == "function" then
    tGtPrev.CreateMoveObjectHeightStamp = fC
    rawset(gt, "CreateMoveObjectHeightStamp", function(self, hier, pkg, pvw, ...)
      local mo = fC(self, hier, pkg, pvw, ...)
      if not bRemote and mo ~= nil then
        local rec = tHier[hier]
        if rec and pkg ~= nil and tPkg[pkg] then
          local st = { mo = mo, sKind = "height", sPkg = tPkg[pkg], sArgs = encList(select("#", ...), ...) }
          rec.tStamp = st
          tStampOf[mo] = st
        end
      end
      return mo
    end)
  end
  local okU, fU = pcall(function() return gt.UpdateMoveObjectHeightStamp end)
  if okU and type(fU) == "function" then
    tGtPrev.UpdateMoveObjectHeightStamp = fU
    rawset(gt, "UpdateMoveObjectHeightStamp", function(self, mo, ...)
      if not bRemote and mo ~= nil and tStampOf[mo] then tStampOf[mo].sArgs = encList(select("#", ...), ...) end
      return fU(self, mo, ...)
    end)
  end
end
-- The water tool (TerrainEditMode, water): the game works a lake out from a point (PreviewLakeAddition), a change list is made
-- from that (CreateLakeAddOperationFromLakePreview) and committed; to empty a lake the list is made from the lake. Seen
-- 24/12/2026: nothing described either, the other games got them by the whole zoo being sent again.
local sLakePv, bLakeRemote = nil, false
local tLakeLater   -- a lake preview a local tool asked while the game's one was another player's
do
  for _, k in ipairs({ "PreviewLakeAddition", "CreateLakeAddOperationFromLakePreview", "CreateLakeRemoveOperation", "ResetPreviewLakeAddition" }) do
    local okF, f = pcall(function() return gt[k] end)
    if okF and type(f) == "function" then tGtPrev[k] = f end
  end
  if tGtPrev.PreviewLakeAddition and tGtPrev.CreateLakeAddOperationFromLakePreview and tGtPrev.CreateLakeRemoveOperation and tGtPrev.ResetPreviewLakeAddition then
    rawset(gt, "PreviewLakeAddition", function(self, ...)
      if not bRemote then
        -- the one lake preview of the game is busy with a lake of another player: this one is asked when that one is over
        if bLakeRemote then tLakeLater = table.pack(self, ...) return end
        sLakePv = encList(select("#", ...), ...)
      end
      return tGtPrev.PreviewLakeAddition(self, ...)
    end)
    -- While that preview is another player's, the local tools are kept off it: they would cancel it (the terrain tool cancels
    -- the lake preview at every frame when a brush is open and no button is held) or take it for their own.
    for _, k in ipairs({ "CancelPreviewLakeAddition", "ResetPreviewLakeAddition" }) do
      local okF, f = pcall(function() return gt[k] end)
      if okF and type(f) == "function" then
        tGtPrev[k] = f
        rawset(gt, k, function(...) if not bRemote and bLakeRemote then tLakeLater = nil return end return f(...) end)
      end
    end
    for _, k in ipairs({ "IsPreviewLakeAdditionDone", "IsPreviewLakeAdditionCommitableInTheory", "IsPreviewLakeAdditionCommitableInPractice" }) do
      local okF, f = pcall(function() return gt[k] end)
      if okF and type(f) == "function" then
        tGtPrev[k] = f
        rawset(gt, k, function(...) if not bRemote and bLakeRemote then return false end return f(...) end)
      end
    end
    rawset(gt, "CreateLakeAddOperationFromLakePreview", function(self, bAuto, ...)
      if not bRemote and bLakeRemote then return nil end   -- (that preview is not this player's)
      local cl = tGtPrev.CreateLakeAddOperationFromLakePreview(self, bAuto, ...)
      if not bRemote and cl ~= nil and sLakePv then tLake[cl] = "LAKE|add|" .. sLakePv .. "|" .. (bAuto and "1" or "0") end
      return cl
    end)
    rawset(gt, "CreateLakeRemoveOperation", function(self, id, ...)
      local sAt = not bRemote and id ~= nil and lakeAt(id) or nil
      local cl = tGtPrev.CreateLakeRemoveOperation(self, id, ...)
      if sAt and cl ~= nil then tLake[cl] = "LAKE|del|" .. sAt end
      return cl
    end)
  else
    L("water tool: functions not found, lakes go by the whole zoo")
  end
  -- the panel of a lake: its colours, its surface, how clean it is; for one lake or for all of them (the list comes back
  -- with one more lake in it each time)
  local okM, prevMod = pcall(function() return gt.CreateLakeModifyOperation end)
  if okM and type(prevMod) == "function" then
    tGtPrev.CreateLakeModifyOperation = prevMod
    rawset(gt, "CreateLakeModifyOperation", function(self, id, t, clPrev, ...)
      local sAt = not bRemote and id ~= nil and lakeAt(id) or nil
      local sBefore = clPrev ~= nil and tLake[clPrev] or nil
      local cl = prevMod(self, id, t, clPrev, ...)
      if sAt and cl ~= nil then
        if sBefore and sBefore:sub(1, 9) == "LAKE|mod|" then tLake[cl] = sBefore .. ";" .. sAt
        else tLake[cl] = "LAKE|mod|" .. enc(t) .. "|" .. sAt end
      end
      return cl
    end)
  end
end
local prevCreateTer = ed.CreateTerrainUndoOperationsHierarchy
rawset(ed, "CreateTerrainUndoOperationsHierarchy", function(self, ...)
  local h = prevCreateTer(self, ...)
  if not bRemote then nLastAssoc = nil end
  if not bRemote then tHier[h] = nil local okP, eP = pcall(function() patch(h) tHier[h] = { tPending = {}, tObjs = {}, tDel = {}, tDelName = {}, tOutlines = {}, tChunks = {}, tVolDel = {}, tSplines = {}, tTerOps = {}, tIds = {} } end) if not okP then L("patch error " .. tostring(eP)) end end
  return h
end)
local function xform(o)
  local p, q = o:GetPosition(), o:GetQuaternion()
  local f, u = q:GetF(), q:GetU()
  return table.concat({ f9(p:GetX()), f9(p:GetY()), f9(p:GetZ()), f9(f:GetX()), f9(f:GetY()), f9(f:GetZ()),
    f9(u:GetX()), f9(u:GetY()), f9(u:GetZ()), f9(o.GetScale and o:GetScale() or 1) }, "|")
end
HD.xform = xform
-- Part ids differ between the games for parts built after loading: tPeerIdOf[slot][my id] = that peer's id. A guest has one
-- peer, its host (slot 1); the host one table per guest.
local tPeerIdOf = {}
local function idsOf(k) k = k or 1 local t = tPeerIdOf[k] if not t then t = {} tPeerIdOf[k] = t end return t end
local tPeerId = idsOf(1)
local tStats = { nSent = 0, nRecv = 0, nOk = 0, nRefused = 0, nError = 0 }
-- the peers an action of this game goes to: a guest's host, or the host's guests that said a valid HELLO
local function peers()
  if MPZ.Link and MPZ.Link.sRole == "host" and MPZ.Link.Guests then return MPZ.Link.Guests() end
  return { 1 }
end
-- a part id in an outgoing frame: written as a mark that out() turns into each peer's own id for it
local function pid(id) return "\1" .. tostring(id) .. "\2" end
-- A game numbers the parts again when it loads a zoo that was changed since (seen 22/12/2026: part 2, the coach stop, was another part
-- in the guest's game). So once a session starts, the guest asks for the host's parts (name and place of each, IDS|LIST), pairs them with
-- its own and answers with the numbers that differ (IDS|MAP). What names a part waits until then, in order (tQueue).
local tMapped, tQueue = {}, {}
local PU = api.world.GetWorldAPIs().scenery_puppets
local function partList()
  local t = {}
  for id = 1, 30000 do
    local s = PL:GetPartResourceName(id)
    if s then
      local ok, p = pcall(function() local e = PU:PlacementIDToEntityID(id) return e and TRF:CalculateWorldPosition(e) end)
      if ok and p then t[#t + 1] = { id = id, s = s, x = p:GetX(), y = p:GetY(), z = p:GetZ() } end   -- the groups of a building have no place, and nothing names them
    end
  end
  return t
end
-- The new parts of a blueprint, each with its place: two of the same kind used to be told apart by the order of their numbers, which is not
-- the same in every game: moving one of them moved the other one there.
HD.atPlaces = function(t)   -- id -> name  =>  id -> { s, x, y, z } (no place: a group)
  local r = {}
  for id, s in pairs(t) do
    local ok, p = pcall(function() local e = PU:PlacementIDToEntityID(id) return e and TRF:CalculateWorldPosition(e) end)
    r[id] = ok and p and { s = s, x = p:GetX(), y = p:GetY(), z = p:GetZ() } or { s = s }
  end
  return r
end
HD.placesText = function(t)
  local r = {}
  for id, p in pairs(t) do r[#r + 1] = id .. "~" .. p.s .. (p.x and string.format("~%.2f~%.2f~%.2f", p.x, p.y, p.z) or "") end
  return table.concat(r, ",")
end
HD.placesOf = function(s)
  local t = {}
  for sItem in tostring(s or ""):gmatch("[^,]+") do
    local b = {} for x in (sItem .. "~"):gmatch("(.-)~") do b[#b + 1] = x end
    if tonumber(b[1]) and b[2] then t[tonumber(b[1])] = { s = b[2], x = tonumber(b[3]), y = tonumber(b[4]), z = tonumber(b[5]) } end
  end
  return t
end
-- pairs { my id, their id }, and how many of mine found nobody
HD.pairPlaces = function(mine, theirs)
  local g, r, nSkip = {}, {}, 0
  local function add(t, w) for id, p in pairs(t) do local x = g[p.s] if not x then x = { m = {}, t = {} } g[p.s] = x end x[w][#x[w] + 1] = { id = id, p = p } end end
  add(mine, "m") add(theirs, "t")
  for _, x in pairs(g) do
    -- the nearest ones first, over the whole kind: the ground can put a part a little higher or lower in another game
    local d = {}
    for i, a in ipairs(x.m) do for j, b in ipairs(x.t) do
      if a.p.x and b.p.x then
        local n = (a.p.x - b.p.x) ^ 2 + (a.p.y - b.p.y) ^ 2 * 0.1 + (a.p.z - b.p.z) ^ 2
        if n < 4 then d[#d + 1] = { n = n, i = i, j = j } end
      end
    end if #d > 200000 then break end end
    table.sort(d, function(a, b) return a.n < b.n end)
    local uM, uT = {}, {}
    for _, c in ipairs(d) do if not uM[c.i] and not uT[c.j] then uM[c.i], uT[c.j] = true, true r[#r + 1] = { x.m[c.i].id, x.t[c.j].id } end end
    local lM, lT = {}, {}
    for i, a in ipairs(x.m) do if not uM[i] then lM[#lM + 1] = a.id end end
    for j, b in ipairs(x.t) do if not uT[j] then lT[#lT + 1] = b.id end end
    table.sort(lM) table.sort(lT)
    if #lM == #lT then for i, id in ipairs(lM) do r[#r + 1] = { id, lT[i] } end else nSkip = nSkip + #lM end
  end
  return r, nSkip
end
HD.tPartsFor = {}   -- the same for a guest that was sent the zoo later than the others
local tStartParts = partList()   -- the zoo as the session found it: on the host, what the file sent to the guests holds
local function listText(t)
  local tNo, tNames, r = {}, {}, {}
  for i, p in ipairs(t) do
    if not tNo[p.s] then tNames[#tNames + 1] = p.s tNo[p.s] = #tNames end
    r[i] = string.format("%d,%d,%.2f,%.2f,%.2f", p.id, tNo[p.s], p.x, p.y, p.z)
  end
  return table.concat(tNames, ";") .. "|" .. table.concat(r, ";")
end
-- pairs the other game's list with this one's: { [their id] = my id }, and how many found nobody
local function pairParts(sNames, sList, tMine)
  local tNames = {} for x in sNames:gmatch("[^;]+") do tNames[#tNames + 1] = x end
  local tById, tCell, tUsed, r, tLeft, nLost = {}, {}, {}, {}, {}, 0
  local function cell(s, x, z, dx, dz) return s .. "|" .. (math.floor(x * 5 + 0.5) + (dx or 0)) .. "|" .. (math.floor(z * 5 + 0.5) + (dz or 0)) end
  for _, p in ipairs(tMine) do
    tById[p.id] = p
    local c = cell(p.s, p.x, p.z)
    local t = tCell[c] if not t then t = {} tCell[c] = t end
    t[#t + 1] = p
  end
  local function near(p, x, y, z) return math.abs(p.x - x) < 0.06 and math.abs(p.y - y) < 0.06 and math.abs(p.z - z) < 0.06 end
  for sId, n, sX, sY, sZ in sList:gmatch("(%d+),(%d+),([^,;]+),([^,;]+),([^,;]+)") do
    local id, x, y, z = tonumber(sId), tonumber(sX), tonumber(sY), tonumber(sZ)
    local s, p = tNames[tonumber(n)], tById[id]
    if p and x and y and z and s == p.s and near(p, x, y, z) then r[id] = id tUsed[id] = true
    elseif s and x and y and z then tLeft[#tLeft + 1] = { id = id, s = s, x = x, y = y, z = z } end
  end
  for _, q in ipairs(tLeft) do
    local pBest
    for dx = -1, 1 do for dz = -1, 1 do
      for _, p in ipairs(tCell[cell(q.s, q.x, q.z, dx, dz)] or {}) do if not tUsed[p.id] and near(p, q.x, q.y, q.z) then pBest = pBest or p end end
    end end
    if pBest then r[q.id] = pBest.id tUsed[pBest.id] = true else r[q.id] = false nLost = nLost + 1 end
  end
  return r, nLost
end
MPZ.CoopIds = { listText = listText, pairParts = pairParts }
local function theirId(k, id)
  id = tonumber(id)
  if not id then return nil end
  local t = idsOf(k)[id]
  if t then return t end
  return nil
end
local function known(id)
  if type(id) ~= "number" then return false end
  for _, k in ipairs(peers()) do if idsOf(k)[id] or not tMapped[k] then return true end end
  return #peers() == 0
end
local tBpMineOf, tBpTheirsOf = {}, {}   -- per peer: new parts of each blueprint placed here / reported by that peer, oldest first
local function bpq(t, k) k = k or 1 t[k] = t[k] or {} return t[k] end
local function matchBlueprints(k)
  k = k or 1
  local tBpMine, tBpTheirs, tPeerId = bpq(tBpMineOf, k), bpq(tBpTheirsOf, k), idsOf(k)
  while #tBpMine > 0 and #tBpTheirs > 0 do
    local mine, theirs = table.remove(tBpMine, 1), table.remove(tBpTheirs, 1)
    local tP, nSkip = HD.pairPlaces(mine, theirs)
    local r = {}
    for i, p in ipairs(tP) do tPeerId[p[1]] = p[2] r[i] = p[2] .. ":" .. p[1] end
    L("blueprint ids matched=" .. #r .. " unmatched=" .. nSkip .. " (peer " .. k .. ")")
    if #r > 0 then N.send_to(k, "IDMAP|" .. table.concat(r, ",")) end
    if MPZ.CoopFlush then MPZ.CoopFlush(k) end
  end
end
-- sends to every peer, each with its own ids for the parts marked by pid(); a peer that does not know one of them gets nothing
-- What goes to one peer goes in order. A message waits (tQueue) until that peer's numbers are known; and, after that, while it names a part
-- whose own message was sent but not answered yet: the answer brings the number (tPend).
local tPend = {}
local uncovered
local function trySend(k, s)   -- true: gone (or lost for good), false: it has to wait
  if not tMapped[k] then return false end
  local bMissing, bWait = false, false
  local tP = tPend[k] or {}
  local bBp = #bpq(tBpMineOf, k) > 0   -- a blueprint whose parts that peer has not told yet
  local function num(id, sNone) local t = theirId(k, id) if t then return tostring(t) end if tP[tonumber(id)] or bBp then bWait = true else bMissing = sNone == nil or bMissing end return sNone or "?" end
  -- \1id\2: without it the message means nothing. \3id\4: only that setting, or that item of a list, is dropped
  local bList, nNone = s:sub(1, 6) == "PARTS|", 0
  local sK = s:gsub("\3(%d+)\4", function(id) local r = num(id, "0") if r == "0" then nNone = nNone + 1 end return r end):gsub("\1(%d+)\2", function(id) return num(id) end)
  if bWait then return false end
  if bMissing or bList and nNone > 0 then
    tStats.nLost = (tStats.nLost or 0) + 1
    if uncovered and not MPZ.bInCommit then uncovered("a part peer " .. k .. " does not have", k) end   -- (in a commit, it is counted there)
  end
  if bMissing then L("NOT SENT to peer " .. k .. " (it does not know a part of it): " .. sK:sub(1, 80)) return true end
  -- A new part may carry the number of one deleted before: what was known of that number is about the old one, and a move sent before the
  -- answer came went to another object in that peer's game.
  -- (And while the answer about that old one is still on its way the new one waits: that answer was taken for the new one's, and a delete
  -- sent just after took away another object in that peer's game.)
  local n = s:match("^PLACE|(%d+)|")
  if n and tP[tonumber(n)] then return false end
  if bList then
    for id in s:gmatch("PLACE\29(%d+)\29") do if tP[tonumber(id)] then return false end end
    for id in s:gmatch("PLACE\29(%d+)\29") do idsOf(k)[tonumber(id)] = nil end
  end
  if n then idsOf(k)[tonumber(n)] = nil end
  if n or bList then
    tP = tPend[k] or {} tPend[k] = tP
    if n then tP[tonumber(n)] = api.time.GetTotalTimeUnscaled() end
    if bList then for id in s:gmatch("PLACE\29(%d+)\29") do tP[tonumber(id)] = api.time.GetTotalTimeUnscaled() end end
  end
  L("send to " .. k .. " " .. sK:sub(1, 400) .. " -> " .. tostring(N.send_to(k, sK)))
  return true
end
local function flush(k)
  local q = tQueue[k]
  if not q or not tMapped[k] then return end
  local n = 0
  while q[1] do
    if not trySend(k, q[1]) then break end
    table.remove(q, 1) n = n + 1
  end
  if not q[1] then tQueue[k] = nil end
  if n > 0 then L("sent to " .. k .. " what waited: " .. n .. ", left " .. #q) end
end
-- sends to every peer, each with its own ids for the parts marked by pid()
local function out(s, nExcept)
  if MPZ.bCoopMute then L("MUTED (test of the drift watch): " .. s) return end   -- tests only: makes the two zoos differ on purpose
  tStats.nSent = tStats.nSent + 1
  if HD.touched then HD.touched(s) end
  if MPZ.bInCommit then HD.tSentNow[#HD.tSentNow + 1] = s HD.sStep = HD.sStep and "?" or HD.stepName(s) end
  for _, k in ipairs(peers()) do
    if k ~= nExcept then
      local q = tQueue[k]
      if q or not trySend(k, s) then if not q then q = {} tQueue[k] = q end q[#q + 1] = s end
    end
  end
end
-- the answer to a PLACE or PARTS came: the numbers it brought may free what waits
-- (HD.theirs: a part that peer made got a number here. An answer still on its way about an older part of that number says nothing about it.)
HD.theirs = function(k, id, nTheirs) idsOf(k)[id] = nTheirs local tP = tPend[k] if tP and tP[id] then tP[id] = -math.abs(tP[id]) end end
HD.told = function(k, id, nTheirs) local tP = tPend[k] if not (tP and tP[id] and tP[id] < 0) then idsOf(k)[id] = nTheirs end end
local function answered(k, ids) local tP = tPend[k] if tP then for _, id in ipairs(ids) do tP[id] = nil end end flush(k) end
local function lateFlush()   -- an answer that never came: no reason to keep the rest back
  local t = api.time.GetTotalTimeUnscaled()
  for k, tP in pairs(tPend) do
    local b = false
    if MPZ.Link and MPZ.Link.Away and MPZ.Link.Away(k) then for id, t0 in pairs(tP) do tP[id] = t0 < 0 and -t or t end end   -- (in the hub: the time does not count)
    for id, t0 in pairs(tP) do if t - math.abs(t0) > 30 then tP[id] = nil b = true end end
    if b then flush(k) return end
  end
end
MPZ.CoopFlush = flush
-- What another player built was paid for in that player's game. Two players who spend the last of the money at the same moment, or the host's
-- cash told just before the action, left too little here: the action was refused, and the zoos differed. It is done all the same, the
-- shared money only goes down by its price (below zero if it must).
MPZ.nCashLoan = 0
HD.lend = function()
  local W = api.world.GetWorldAPIs()
  local ok, b = pcall(function()
    if MPZ.nCashLoan ~= 0 or W.money:HasUnlimitedCash() then return false end
    local n = tonumber(tostring(W.money:GetCash()))
    if not n or n > 5e6 then return false end
    W.money:SetCash(n + 1e7)
    MPZ.nCashLoan = 1e7
    return true
  end)
  return ok and b
end
-- The game's options "no collision for objects / rides / the ground" belong to each player, and two grounds are never the same to the last
-- centimetre: a burrow entrance that stood in its player's game was "obstructed" in the host's, twelve times out of twelve (26/12/2026). What
-- stands in the game it comes from may stand here: once refused, it is tried with these checks off, and the player's own options come back.
MPZ.tFreed = MPZ.tFreed or {}
HD.tChecks = { "SceneryObstruction", "TerrainObstruction", "CoasterObstruction", "AnimalNavigationTerrainObstruction" }
HD.checks = function() local r = {} for i, s in ipairs(HD.tChecks) do local ok, b = pcall(function() return api.gamevolatileconfig["GetDisable" .. s]() end) r[i] = not ok and "?" or b and "off" or "on" end return table.concat(r, "/") end
HD.free = function()
  local b = false
  for _, s in ipairs(HD.tChecks) do
    local ok, err = pcall(function()
      local C = api.gamevolatileconfig
      if C["GetDisable" .. s]() == false then MPZ.tFreed[s] = true C["SetDisable" .. s](true) b = true end
    end)
    if not ok then MPZ.tFreed[s] = nil L("collision option " .. s .. ": " .. tostring(err)) end
  end
  return b
end
HD.payBack = function()
  for s in pairs(MPZ.tFreed) do
    local ok, err = pcall(function() api.gamevolatileconfig["SetDisable" .. s](false) end)
    if ok then MPZ.tFreed[s] = nil else L("collision option " .. s .. " not put back: " .. tostring(err)) end
  end
  local n = MPZ.nCashLoan
  if n == 0 then return end
  MPZ.nCashLoan = 0
  local ok, err = pcall(function() local W = api.world.GetWorldAPIs() W.money:SetCash(tonumber(tostring(W.money:GetCash())) - n) end)
  if not ok then L("money lent for an action not taken back: " .. tostring(err)) end
end
HD.tBuild = { PLACE = true, PARTS = true, MOVE = true, DELETE = true, BLUEPRINT = true, PATH = true, DELCHUNK = true, DELVOL = true, OUTLINE = true, TERRAIN = true, STAMP = true, BARRIER = true, FENCEOP = true, HANDLES = true, CHUNKS = true, LAKE = true, LAKEOP = true, RIDEOP = true }
-- a refused action of another player, once more with the money it takes and without the collision checks
HD.again = function(h, a, r)
  if not HD.tBuild[a[1]] or tostring(r):sub(1, 8) ~= "REFUSED|" or tostring(r):find("missing", 1, true) then return r end   -- (what is missing is no matter of money)
  local sChecks = HD.checks()
  local bLent, bFree = HD.lend(), HD.free()
  if not (bLent or bFree) then return r end
  local ok, r2 = pcall(h, a)
  HD.payBack()
  L("refused (" .. tostring(r):sub(1, 60) .. "), tried again" .. (bLent and " with the money it takes" or "") .. (bFree and " without collisions (here: " .. sChecks .. ")" or "") .. " -> " .. tostring(r2):sub(1, 60))
  return ok and r2 or r
end
-- Undo takes back the last step of each game, and with several players building at once the last step is not the same one everywhere: an
-- undo took away one thing here and another there, and for a part that was moved nothing ever noticed. Each game keeps the names of its
-- steps (what was placed or moved, and where: the same text in every game; "?" when it cannot be named), the undo says which one it took
-- back, and a game whose last step is another one refuses it: only that player's zoo is then put right.
HD.tSteps, HD.tUndone, HD.tEcho = {}, {}, {}   -- (tEcho: see HD.echo)
HD.stepName = function(s)
  local a = {} for x in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = x end
  local c = a[1]
  if c == "PLACE" then return "P" .. tostring(a[3]) .. " " .. table.concat(a, " ", 4, math.min(6, #a)) end
  if c == "MOVE" then return "M" .. table.concat(a, " ", 3, math.min(5, #a)) end
  if c == "PARTS" then
    local b = {} for x in ((a[2] or ""):match("^[^\30]*") .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
    local i = b[1] == "PLACE" and 4 or 3
    return "S" .. select(2, (a[2] or ""):gsub("\30", "")) .. " " .. table.concat(b, " ", i, math.min(i + 2, #b))
  end
  if c == "DELETE" then   -- (asked before it is done: the first part is still there to say where it stood)
    local id, sName = (a[2] or ""):match("(%d+)[^~]*~?([^,]*)")
    local ok, sAt = pcall(function()
      local e = api.world.GetWorldAPIs().scenery_puppets:PlacementIDToEntityID(tonumber(id))
      local p = e and TRF:CalculateWorldPosition(e)
      return p and string.format("%.2f %.2f %.2f", p:GetX(), p:GetY(), p:GetZ())
    end)
    return "D" .. select(2, (a[2] or ""):gsub(",", "")) .. tostring(sName) .. " " .. (ok and sAt or "")
  end
  -- (these name nothing by number: the same text everywhere)
  if c == "PATH" or c == "DELVOL" or c == "DELCHUNK" or c == "OUTLINE" then return c .. #s .. " " .. (s:sub(#c + 2, 60):gsub("[|%c]", " ")) end
  return "?"
end
HD.step = function(s) HD.tUndone = {} local t = HD.tSteps t[#t + 1] = s if #t > 400 then table.remove(t, 1) for _, e in pairs(HD.tEcho) do e.n = e.n - 1 end end end
HD.stepBack = function(bRedo)   -- the name of the step taken back (or made again)
  local tA, tB = HD.tSteps, HD.tUndone
  if bRedo then tA, tB = tB, tA end
  local s = table.remove(tA)
  if s then tB[#tB + 1] = s end
  return s or "!"   -- (older than this session: the others loaded the zoo with it in, they have no such step and must not take back another one)
end
HD.can = function(k) local f = api.undo[k] return type(f) ~= "function" or f() ~= false end   -- (nothing to take back here: nothing to say)
HD.stepSame = function(bRedo, sTheirs)
  local t = bRedo and HD.tUndone or HD.tSteps
  local s = t[#t] or "?"
  if sTheirs == "!" then return false, s end
  if s:sub(1, 1) == "D" and sTheirs and sTheirs:sub(1, 1) == "D" and s ~= sTheirs then   -- (a place read in each game: nearly the same)
    local n1, x1, y1, z1 = s:match("^(%S+) (%S+) (%S+) (%S+)$")
    local n2, x2, y2, z2 = sTheirs:match("^(%S+) (%S+) (%S+) (%S+)$")
    if not n1 or not n2 then return s:match("^%S+") == sTheirs:match("^%S+"), s end
    return n1 == n2 and math.abs(x1 - x2) < 0.1 and math.abs(y1 - y2) < 0.1 and math.abs(z1 - z2) < 0.1, s
  end
  return s == "?" or sTheirs == nil or sTheirs == "" or sTheirs == "?" or s == sTheirs, s
end
HD.tMoved = {}   -- host: part -> who moved it last, and when (see forward)
local undo = api.undo
local fnAfterCommit
local sUncovered   -- set while a change no message describes is being prepared (see uncovered() below)
local function clearUncovered() sUncovered = nil end
-- The game stops when it is asked about an operation or a preview that does not exist (nil): a tool that was refused a preview,
-- or whose preview was already taken away, does that. Answered here instead: nothing is left to wait for, nothing can be
-- placed. Stays after the session: a tool may ask later. (A table is a ticket given by HD.ticket: the game does not know it.)
MPZ.tUndoNil = MPZ.tUndoNil or {}
-- (previews this mod took away from a tool that may not know it: the game stops when it is given one of them again. The tool
-- may ask after the co-op was left, when nothing else remembers.)
MPZ.tDead = MPZ.tDead or setmetatable({}, { __mode = "k" })
if undo.PreviewChangeList ~= MPZ.tUndoNil.PreviewChangeList then
  local prev = undo.PreviewChangeList
  MPZ.tUndoNil.PreviewChangeList = function(...)
    local wt, pt = prev(...)
    if pt ~= nil then MPZ.tDead[pt] = nil MPZ.tOpen = { pt = pt, wt = wt } end
    if MPZ.bLetGo and (wt == nil or pt == nil) then return { bTicket = true }, { bTicket = true } end   -- (see below)
    return wt, pt
  end
  rawset(undo, "PreviewChangeList", MPZ.tUndoNil.PreviewChangeList)
end
for k, v in pairs({ IsOperationComplete = true, CanCommitPreview = false, CanCommitPreviewApprox = false, GetCommitFailReasons = 0, CancelPreview = 1, CommitPreview = 1, IsOnlyTooExpensiveReason = false }) do
  if type(undo[k]) == "function" and undo[k] ~= MPZ.tUndoNil[k] then
    local prev = undo[k]
    -- (every preview the game makes is known here, whoever asked for it: MPZ.tOpen. One cancelled while it is still being made would
    -- stay open for ever, in front of everything the others do: it is cancelled as soon as it is made, and the caller waits for that.)
    if k == "CancelPreview" then
      local raw = prev
      prev = function(pt, ...)
        local o = MPZ.tOpen
        if not o or o.pt ~= pt then return raw(pt, ...) end
        if o.wt == nil or MPZ.tUndoNil.fnDone0(o.wt) then MPZ.tOpen = nil return raw(pt, ...) end
        if not o.fnEnd then
          MPZ.log("COOP a preview is taken away before it is made: done once it is")
          o.fnEnd = function()
            if not o.bGone then
              if not MPZ.tUndoNil.fnDone0(o.wt) then return false end
              o.bGone = true
              if MPZ.tOpen == o then MPZ.tOpen = nil end
              o.wtEnd = raw(pt)
            end
            return o.wtEnd == nil or MPZ.tUndoNil.fnDone0(o.wtEnd)
          end
        end
        return { fnDone = o.fnEnd }
      end
    elseif k == "CommitPreview" then
      local raw = prev
      prev = function(pt, ...) if MPZ.tOpen and MPZ.tOpen.pt == pt then MPZ.tOpen = nil end return raw(pt, ...) end
    elseif k == "IsOperationComplete" then MPZ.tUndoNil.fnDone0 = prev end
    MPZ.tUndoNil[k] = function(x, ...)
      -- MPZ.bLetGo: the zoo is being replaced and the game still waits, in the old one, for a tool to be closed that waits for a preview nobody
      -- will answer for (link.lua). Nothing of that zoo is kept: every wait is told that it is over, and the load goes on.
      if MPZ.bLetGo and v == true then return true elseif MPZ.bLetGo and v == false then return false end
      -- (the session is over and the tool closes: a preview given back after a peer action has another name for the game)
      local p = k == "CancelPreview" and x ~= nil and MPZ.tPrevLeft
      if p and p.ptTool == x and p.ptReal ~= nil then MPZ.tPrevLeft = nil return prev(p.ptReal) end
      if x ~= nil and MPZ.tDead[x] then x = nil end
      if type(x) == "table" and (x.fnDone or x.bTicket) then
        if v == true and x.fnDone then return x.fnDone() end
      elseif x ~= nil then return prev(x, ...) end
      if v == 0 then return {} elseif v == 1 then return nil end
      return v
    end
    rawset(undo, k, MPZ.tUndoNil[k])
  end
end
local prevPreview, prevCommit, prevUndo, prevRedo = undo.PreviewChangeList, undo.CommitPreview, undo.Undo, undo.Redo
do
  local fn = prevCommit
  HD.fnCommit = fn
  prevCommit = function(pt, ...) if pt == HD.ptRemote then HD.ptRemote = nil end return fn(pt, ...) end
end
HD.fnPreview = prevPreview   -- the game's own; the one below also notes the preview of the peer action being applied (see the watchdog)
prevPreview = function(...)
  local wt, pt = HD.fnPreview(...)
  if bRemote and pt ~= nil then HD.ptRemote = pt end
  return wt, pt
end
local bTerOpen = false   -- brush edits were sent since the last step for undo marked here
local nTerOpen = 0       -- brush edits of another player made here since the last step for undo
local function afterPreview(cl, wt, pt, ...)
  local rec = tOwner[cl] if rec and pt ~= nil then tOwner[pt] = rec end
  local ter = tTer[cl] if ter and pt ~= nil then tTer[pt] = ter end
  if tPost[cl] and pt ~= nil then tPost[pt] = true end
  if tLake[cl] and pt ~= nil then tLake[pt] = tLake[cl] end
  return wt, pt, ...
end
-- The game allows one preview at a time, and an open tool keeps its preview for as long as it is open.
-- To apply a peer action meanwhile, the local preview is cancelled (the tool keeps its token), the action is
-- applied, then the same change list is previewed again and the tool's token is mapped to the new one.
local tAlias = setmetatable({}, weakK)   -- token the game holds -> slot { cl, ptReal }
local tLoc, bSusp = nil, false
local tUndoPrev = {}
for _, k in ipairs({ "CancelPreview", "CanCommitPreview", "CanCommitPreviewApprox", "GetCommitFailReasons", "IsPreviewingChangeList", "IsOnlyTooExpensiveReason", "IsOperationComplete" }) do tUndoPrev[k] = undo[k] end
-- What the session before this one knew of the open tool's preview when it stopped (see Uninstall): the name the tool holds
-- and the name the game knows it by, which differ once the preview was taken away and given back for a peer's action.
-- Without it, a tool left open across the restart (the zoo is sent again: the host keeps its zoo and its tool) asked about a
-- name the game no longer knew, and the real preview stayed open for ever in front of every peer action. Left only when the
-- two names differ: nobody else can then have closed it (with one name, the tool did or will, and it is learnt as before).
HD.worldName = function() local ok, s = pcall(function() return tostring(api.world.GetScript(api.world.GetActive())) end) return ok and s or "?" end
if MPZ.tPrevLeft then
  local p = MPZ.tPrevLeft
  MPZ.tPrevLeft = nil
  if p.sWorld ~= "?" and p.sWorld == HD.worldName() and tUndoPrev.IsPreviewingChangeList() then
    tLoc = { ptReal = p.ptReal, ptTool = p.ptTool, wtPrev = p.wtPrev, bOld = true, bLost = p.bLost }   -- (no change list: release() does not give this one back)
    tAlias[p.ptTool] = tLoc
    L("local tool: the preview it had before this session is known again")
  end
end
HD.cancel = function(pt)
  local wt = tUndoPrev.CancelPreview(pt)
  MPZ.tDead[pt] = true
  return wt
end
-- While an action of another player is applied, a tool that asks for a preview gets a ticket, and its preview when the action
-- is over, as a tool whose preview was taken away (release() makes it). It used to be answered "nothing", as the game does
-- when its undo system is busy: the plant and demolition tools ask again, but the ones that take a building or a blueprint
-- in hand, the selection, the habitats ask at once whether that "nothing" is complete, and the game stops there (seen by
-- hand on 25/12/2026: a tool used by the guest while a long series of undos was received).
-- old: a preview nobody holds any more (HD.gone) that is still open or still to come: the ticket takes its place, the real one is
-- closed first (sl.bRedo: what is open for the game is not yet what this tool asked for).
HD.ticket = function(cl, old)
  local sl = { cl = cl, ptTool = { bTicket = true }, bTicket = true }
  HD.asked(sl)
  if old then
    L("local tool: another tool asks for a preview, the one before was left without a word")
    tAlias[old.ptTool] = nil
    sl.ptReal, sl.wtPrev, sl.wtDone, sl.bRedo = old.ptReal, old.wtPrev, old.wtDone, true
    old.bDropped, old.ptReal = true, nil
  end
  tLoc = sl
  tAlias[sl.ptTool] = sl
  local wt = { fnDone = function()
    if bStop or sl.bDropped then return true end
    HD.asked(sl)
    if sl.bRedo then return tLoc ~= sl end
    if not sl.ptReal then return not (bSusp and tLoc == sl) end   -- (still to come; or it could not be made: nothing to wait for)
    local b = sl.wtPrev == nil or tUndoPrev.IsOperationComplete(sl.wtPrev)
    if b then sl.bSeen = true end
    return b
  end }
  tStats.nTicket = (tStats.nTicket or 0) + 1
  L("local tool: asks for a preview during a peer action, it will have it after (" .. tStats.nTicket .. ")")
  return afterPreview(cl, wt, sl.ptTool)
end
-- A tool left while it waits may forget its preview without a word (the selection, the zones): one made or given back for it
-- would stay open for ever, in front of every other tool. Each slot remembers which edit mode of the game asked last, and
-- when: the mode changed since and nobody asked again, its preview is nobody's. (Time alone does not tell: some tools hold
-- a preview for minutes without asking anything. It is used only where the mode is not known, for a tool still waiting.)
-- Only for the previews this session had a hand in: the others are the game's own business.
HD.mode = function()
  local ok, m = pcall(function()
    return api.world.GetWorldAPIs().ModeHelperComponent:GetCurrentMode(require("Editors.Shared.BaseEditMode").GetModeHelperEntity())
  end)
  return ok and m or nil
end
HD.asked = function(sl)
  if sl.nAsk == MPZ.nTicks then return end
  sl.nAsk = MPZ.nTicks
  local m = HD.mode()
  sl.tMode = m and setmetatable({ m }, { __mode = "v" }) or nil   -- (weak: a mode holds much of the zoo)
end
HD.gone = function(sl, bDemand)   -- bDemand: a tool asks for a preview now
  if sl.bCommit then return false end   -- (already placed or deleted for its tool, and told to the others: it is made here too)
  if sl.bLost then return true end
  if not (sl.bTicket or sl.bGiven) or MPZ.bFrozen then return false end
  local n = MPZ.nTicks - (sl.nAsk or 0)
  if n <= 2 and not bDemand then return false end
  local m = sl.tMode and HD.mode()
  if m and m ~= sl.tMode[1] then return true end
  if not sl.bTicket or sl.bSeen then return false end
  if bDemand then return n > 2 end
  return not m and n > 30
end
HD.ticketWatch = function()
  local sl = tLoc
  -- (a tool that waits for its preview while nothing is being done: the wait is over, whatever was forgotten)
  if sl and not sl.ptReal and not sl.bDropped and bSusp and not MPZ.Coop.bBusy and not (MPZ.bFrozen and MPZ.Link and MPZ.Link.bInHub) then
    sl.tIdle = sl.tIdle or api.time.GetTotalTimeUnscaled()
    if api.time.GetTotalTimeUnscaled() - sl.tIdle > 5 then
      L("local tool: its preview was forgotten for 5 s (frozen " .. tostring(MPZ.bFrozen) .. ", hold " .. tostring(MPZ.Link and MPZ.Link.bHold) .. ", edits waiting " .. tostring(HD.tBat ~= nil) .. "): made now")
      sl.tIdle, bSusp = nil, false
      if sl.cl then sl.bRedo = true else sl.bDropped, tLoc = true, nil end
    end
  elseif sl then sl.tIdle = nil end
  if sl and not bSusp and not MPZ.bFrozen and sl.bCommit and sl.ptReal and not sl.bRedo then
    -- (placed by the player before its preview was made: done once it is made, and only if the game agrees, as release() does)
    if sl.wtPrev and not tUndoPrev.IsOperationComplete(sl.wtPrev) then return end
    local b = tUndoPrev.CanCommitPreview(sl.ptReal)
    sl.nAskCommit = (sl.nAskCommit or 0) + 1
    if b == nil and sl.nAskCommit < 300 then return end
    local pt = sl.ptReal
    sl.ptReal = nil
    tLoc = nil
    if b then prevCommit(pt) HD.step(sl.sStep or "?")
    else HD.cancel(pt) uncovered("what this player placed, and the others were told of, could not be placed any more") end
    return
  end
  if bSusp or not sl or MPZ.bFrozen or not (sl.bTicket or sl.bGiven or sl.bLost) then return end
  local bGone = HD.gone(sl)
  if not bGone and not sl.bRedo then return end
  if sl.ptReal then
    -- (never cancelled while it is being made: such a cancellation never ends, see acquire)
    if sl.wtPrev and not tUndoPrev.IsOperationComplete(sl.wtPrev) then return end
    L("local tool: a preview nobody holds any more is taken away")
    sl.wtDone = HD.cancel(sl.ptReal)
    sl.ptReal, sl.wtPrev = nil, nil
  end
  if bGone then
    sl.bDropped = true
    tAlias[sl.ptTool] = nil
    tLoc = nil
    return
  end
  if sl.wtDone and not tUndoPrev.IsOperationComplete(sl.wtDone) then return end
  if HD.partGone(sl.cl) then   -- (a part in it was taken away meanwhile: it must not reach the game)
    L("local tool: a part in hand is gone, no preview")
    HD.bPutDown, sl.bDropped, sl.bRedo, tLoc = true, true, nil, nil
    if sl.bCommit then uncovered("what this player placed, and the others were told of, could not be placed any more") end
    return
  end
  local wt, pt = prevPreview(sl.cl)
  if pt ~= nil then
    sl.ptReal, sl.wtPrev, sl.bRedo = pt, wt, nil
    L("local tool: its preview is made")   -- (placed meanwhile: done at the next turns, above)
  else
    sl.nTry = (sl.nTry or 0) + 1
    if sl.nTry > 600 then sl.bRedo = nil L("could not make the local preview") end
  end
end
-- A tool that asks for its preview and gets none, second after second: nothing can be put down any more, and a load does not help (a guest on
-- 26/12/2026, after a load of more than a minute). What stands in front is written in the log; a preview nobody closed is taken away.
HD.denied = function(bGiven)
  local d = HD.tDenied
  if bGiven then HD.tDenied = nil return end
  if not d or MPZ.nTicks - d.nLast > 60 then HD.tDenied = { t = api.time.GetTotalTimeUnscaled(), n = 1, nLast = MPZ.nTicks } return end
  d.n, d.nLast = d.n + 1, MPZ.nTicks
  local n = api.time.GetTotalTimeUnscaled() - d.t
  if d.n < 30 or n < 5 then return end
  local o = MPZ.tOpen
  if not d.bSaid then
    d.bSaid = true
    local function ask(f) local ok, r = pcall(f) return tostring(ok and r) end
    L(string.format("a tool gets no preview for %.0f s: preview open %s, undo busy %s, known here %s, being taken away %s, made %s, load let go %s", n, ask(tUndoPrev.IsPreviewingChangeList), ask(api.undo.IsBusy),
      tostring(o ~= nil), tostring(o and o.fnEnd ~= nil), ask(function() return o and (o.wt == nil or MPZ.tUndoNil.fnDone0(o.wt)) end), tostring(MPZ.bLetGo)))
    if o and tUndoPrev.IsPreviewingChangeList() then
      MPZ.tOpen = nil   -- (cancelled at once, made or not)
      L("the preview left open is taken away -> " .. tostring(pcall(tUndoPrev.CancelPreview, o.pt)))
    end
  elseif n >= 12 and not d.bTold then
    d.bTold = true
    L("a tool still gets no preview: the player is told to restart the game")
    if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Votre jeu ne permet plus de poser d'objet : fermez-le et revenez dans la partie.", "Your game no longer lets you place anything: close it and join again.", true) end
  end
end
rawset(undo, "PreviewChangeList", function(cl, ...)
  if bRemote then return prevPreview(cl, ...) end
  if cl ~= nil and tLoc and not MPZ.bNoTicket and HD.gone(tLoc, true) then return HD.ticket(cl, tLoc) end
  if bSusp then
    if tLoc == nil and cl ~= nil and not MPZ.bNoTicket then return HD.ticket(cl) end
    return nil, nil   -- same answer as when the undo system is busy: the game tries again next frame
  end
  if tLoc and tLoc.bOld and tLoc.ptReal then
    -- the tool let go of the name it held while no session was there to say which preview that was: the real one goes now
    -- (a tool asks for a new preview only once it has let go of the one before)
    if tLoc.wtPrev and not api.undo.IsOperationComplete(tLoc.wtPrev) then return nil, nil end
    L("local tool: a preview left from the session before is taken away")
    local pt = tLoc.ptReal
    tAlias[tLoc.ptTool] = nil
    tLoc = nil
    HD.cancel(pt)
    return nil, nil
  end
  local nGone = HD.partGone(cl)
  if nGone then   -- (taken away while the tool waited for its preview: a part that is gone must not reach the game; the pump puts the tool down)
    if not HD.bPutDown then L("local tool: part " .. nGone .. " in hand is gone, no preview") end
    HD.bPutDown = true
    return nil, nil
  end
  HD.clLast = cl
  local wt, pt = prevPreview(cl, ...)
  if cl ~= nil then HD.denied(pt ~= nil) end
  if pt ~= nil then
    tLoc = { cl = cl, ptReal = pt, ptTool = pt, wtPrev = wt }
    HD.asked(tLoc)
    tAlias[pt] = tLoc
    if wt ~= nil then HD.tWait[wt] = tLoc end
  end
  return afterPreview(cl, wt, pt)
end)
-- A tool waits until its preview is made, then looks at the parts it shows. If an action of another player took that preview
-- away in between, the game says "complete" all the same, the tool finds no part, and the game stops (tried on 25/12/2026
-- with the tool of the blueprints): it waits here until its preview is back.
HD.tWait = setmetatable({}, weakK)   -- what the tool waits on -> its slot
rawset(undo, "IsOperationComplete", function(wt, ...)
  local sl = not bRemote and wt ~= nil and HD.tWait[wt]
  if not sl or sl.bDropped then return tUndoPrev.IsOperationComplete(wt, ...) end
  HD.asked(sl)
  if not sl.ptReal and bSusp and tLoc == sl then return false end
  return tUndoPrev.IsOperationComplete(sl.ptReal and sl.wtPrev or wt, ...)
end)
do
  -- (the parts of a preview that is not there: "none", where the game answers nil and its tools count them without a look)
  local pp = api.world.GetWorldAPIs().scenery_puppets
  local prev = pp and pp.PlacementIDToAllEntityIDs
  if type(prev) == "function" then
    HD.tPup = { pp, prev }
    rawset(pp, "PlacementIDToAllEntityIDs", function(...) local r = prev(...) if r == nil then return {} end return r end)
  end
end
rawset(undo, "CancelPreview", function(pt, ...)
  if not bRemote then clearUncovered() end
  local sl = not bRemote and tAlias[pt]
  if not sl then if pt == HD.ptRemote then HD.ptRemote = nil end return tUndoPrev.CancelPreview(pt, ...) end
  tAlias[pt] = nil
  -- What is open is not this tool's (bRedo), or was given back to it and is still being made: the tool does not know, and a
  -- preview cancelled before it is made stays open for ever, nothing is received any more (two PCs, 25/12/2026: a tool closed
  -- during a series of undos). ticketWatch or acquire() closes it once it is made, and the tool waits for that.
  if sl.ptReal and tLoc == sl and (sl.bRedo or sl.wtPrev and not tUndoPrev.IsOperationComplete(sl.wtPrev)) then
    sl.bLost = true
    return { fnDone = function()
      return bStop or sl.bDropped and (sl.wtDone == nil or tUndoPrev.IsOperationComplete(sl.wtDone)) or false
    end }
  end
  if tLoc == sl then tLoc = nil end
  if sl.ptReal then
    local ptR = sl.ptReal
    sl.ptReal = nil   -- (acquire() may be waiting to take this very preview away)
    return tUndoPrev.CancelPreview(ptR, ...)
  end
  sl.bDropped = true
  return sl.wtDone   -- already cancelled by the suspension
end)
-- A tool left open across a restart of the session (the zoo is sent again when a guest joins: the host's game keeps its zoo
-- and its open tool) still holds a preview this session never saw being made: a peer's action waited for as long as the tool
-- stayed still (reports of issue 1, 23/12/2026: a placement left without answer for 38 s). The tool asks about its preview at
-- every frame: its token is learnt then. Its change list is not known, so that preview is not given back after a peer's
-- action: the tool makes a new one as soon as it moves. (Keeping the change list from the session before was tried and left
-- a part previewed for ever in the host's game.)
local function learn(pt)
  tLoc = { ptReal = pt, ptTool = pt }   -- (no change list: release() does not give this one back)
  tAlias[pt] = tLoc
  L("local tool: a preview opened before this session is now known")
  return tLoc
end
-- What this player tries to put down is refused: why, and what the mod holds at that moment, at most every five seconds (a guest on 26/12/2026
-- could place nothing after a load, the piece could not be seen, and no log told whether the game or the mod said no).
HD.sayRefused = function(tR, sl, pt)
  if MPZ.nTicks - (HD.nRefSaid or -9999) < 300 then return end
  HD.nRefSaid = MPZ.nTicks
  local t = {}
  for r, v in pairs(type(tR) == "table" and tR or {}) do if v then t[#t + 1] = tostring(r) end end
  table.sort(t)
  local K = MPZ.Link or {}
  L("what this player places is refused: " .. (#t > 0 and table.concat(t, ",") or "no reason given") .. "; preview " .. (type(pt) == "table" and pt.bTicket and "still to come" or pt == nil and "none" or "made")
    .. (sl and (sl.ptReal and "" or ", taken away") or ", not known here") .. "; open " .. tostring(tUndoPrev.IsPreviewingChangeList()) .. ", set aside " .. tostring(bSusp) .. ", action " .. tostring(MPZ.Coop.bBusy)
    .. ", frozen " .. tostring(MPZ.bFrozen) .. ", hold " .. tostring(K.bHold) .. ", state " .. tostring(K.sState) .. ", handoff " .. tostring(K.sHandoff) .. ", let go " .. tostring(MPZ.bLetGo))
end
for _, k in ipairs({ "CanCommitPreview", "CanCommitPreviewApprox", "GetCommitFailReasons", "IsOnlyTooExpensiveReason" }) do
  if tUndoPrev[k] then rawset(undo, k, function(pt, ...)
    if k ~= "GetCommitFailReasons" and not bRemote and MPZ.Link and MPZ.Link.Handing and MPZ.Link.Handing() then return false end
    if k ~= "GetCommitFailReasons" and not bRemote and MPZ.Link and MPZ.Link.Saving and MPZ.Link.Saving() then return nil end
    local sl = not bRemote and tAlias[pt]
    if not sl and not bRemote and pt ~= nil and not (type(pt) == "table" and pt.bTicket) and tLoc == nil and tUndoPrev.IsPreviewingChangeList() then sl = learn(pt) end
    if k == "GetCommitFailReasons" and not bRemote then
      local tR = nil
      if not sl then tR = tUndoPrev[k](pt, ...) elseif sl.ptReal and not sl.bRedo then tR = tUndoPrev[k](sl.ptReal, ...) end
      HD.sayRefused(tR, sl, pt)
    end
    if not sl then return tUndoPrev[k](pt, ...) end
    HD.asked(sl)
    if not sl.ptReal or sl.bRedo then if sl.bTicket and not ((bSusp or sl.bRedo) and tLoc == sl) then return tUndoPrev[k](nil) end return nil end   -- suspended: "not known yet"
    return tUndoPrev[k](sl.ptReal, ...)
  end) end
end
rawset(undo, "IsPreviewingChangeList", function(...)
  if bRemote then return tUndoPrev.IsPreviewingChangeList(...) end
  return bSusp or tUndoPrev.IsPreviewingChangeList(...)
end)
-- called by a peer-action handler before it previews: takes the preview away from the local tool
-- (HD.bBlocked: an action already waited in vain for a preview that never ends. The next ones do not wait again, 17 s each, with everything the
-- others do piling up behind: this player's game is given the zoo again, which is the only way out.)
HD.whoPreviews = function()
  local o, m = MPZ.tOpen, nil
  pcall(function() m = api.world.GetWorldAPIs().ModeHelperComponent:GetCurrentModeName(require("Editors.Shared.BaseEditMode").GetModeHelperEntity()) end)
  return "tool " .. tostring(m) .. (o and (o.fnEnd and ", taken away and not over" or ", known to nobody") or ", not made by a tool")
    .. (o and o.wt ~= nil and not tUndoPrev.IsOperationComplete(o.wt) and ", still being made" or "")
end
local function acquire()
  if not bSusp then HD.tSusp = MPZ.nTicks end
  bSusp = true
  local nBusy, bBusy, bPut = 0, nil, false
  repeat
    local sl = tLoc
    if sl and sl.ptReal then
      tStats.nSusp = (tStats.nSusp or 0) + 1
      L("local tool: its preview is taken away for a peer action (" .. tStats.nSusp .. ")")   -- (written before the game is called: a crash here must show in a report)
      -- The preview given back a moment ago may still be being made: cancelled then, its cancellation never ended, and nothing
      -- was received any more (issue 4, report of 23/12/2026; replayed on two PCs: one object then a group in the same frame).
      local n = 0
      while sl.wtPrev and not api.undo.IsOperationComplete(sl.wtPrev) and n < 600 do coroutine.yield() n = n + 1 end
      sl.wtPrev = nil
      -- (during that wait the player may have placed it, or let it go: that preview is over then, and cancelling it would crash the game)
      if tLoc ~= sl or not sl.ptReal then goto again end
      sl.bGiven = true
      sl.wtDone = HD.cancel(sl.ptReal)
      sl.ptReal = nil
      n = 0
      while sl.wtDone and not api.undo.IsOperationComplete(sl.wtDone) and n < 600 do coroutine.yield() n = n + 1 end
      if n >= 600 then L("local tool: its preview was not taken away after 600 frames, the peer action goes on") end
    end
    ::again::
    if HD.bNewZoo then error("a new zoo comes, which holds this change", 0) end
    bBusy = tUndoPrev.IsPreviewingChangeList() or tLoc ~= nil and tLoc.ptReal ~= nil
    if bBusy then   -- (a preview nobody told this session about: learnt when its tool asks about it)
      -- a tool that never asks held everything the others did for as long as it stayed open: it is put down, then the action gives up
      nBusy = nBusy + 1
      local o = MPZ.tOpen
      if nBusy >= 30 and o and not o.fnEnd and not (tLoc and tLoc.ptReal) and tUndoPrev.IsPreviewingChangeList() then
        -- (the game's own list says which one it is: taken away, and the tool that may still hold it is told "nothing can be placed")
        L("local tool: a preview nobody answers for is in the way, it is taken away")
        MPZ.tDead[o.pt] = nil
        local wt = HD.cancel(o.pt)
        local n = 0
        while wt and not tUndoPrev.IsOperationComplete(wt) and n < 600 do coroutine.yield() n = n + 1 end
        nBusy = nBusy + n
      end
      if nBusy >= 300 and not bPut then
        bPut = true
        local bWas = bRemote
        bRemote = false   -- (what the tool cancels now is this player's own preview, by the name it knows)
        local ok = pcall(function() require("Editors.Shared.BaseEditMode").SetNewMode("Select") end)
        bRemote = bWas
        L("local tool: an unknown preview is in the way for 300 frames, the tool is put down -> " .. tostring(ok))
      elseif nBusy >= 1200 or nBusy > 2 and HD.bBlocked then
        if not HD.bBlocked then L("BLOCKED: a preview never ended (" .. HD.whoPreviews() .. ")") end
        HD.bBlocked = true
        error("a preview of the open tool never ended (" .. HD.whoPreviews() .. ")", 0)
      end
      coroutine.yield()
    end
  until not bBusy
  HD.bBlocked = nil
end
HD.partGone = function(cl)   -- a part this change list moves or deletes that is not in the zoo any more
  local rec = tOwner[cl]
  if not rec then return nil end
  for id in pairs(rec.tIds) do if type(id) == "number" and PL:GetPartResourceName(id) == nil then return id end end
  for _, id in ipairs(rec.tDel) do if type(id) == "number" and PL:GetPartResourceName(id) == nil then return id end end
end
-- called when the handler is over: gives the local tool its preview back
local function release()
  HD.ptRemote = nil   -- the peer action is over: the preview made below is this player's
  if not bSusp then return end
  local nTurn = 0
  ::again::
  local sl = tLoc
  if sl and not sl.ptReal and HD.gone(sl) then
    L("local tool: nobody waits for its preview any more")
    sl.bDropped = true
    tAlias[sl.ptTool] = nil
    tLoc, sl = nil, nil
  end
  if sl and not sl.ptReal and not sl.bDropped and not sl.cl then
    sl.bDropped = true
    L("local tool: its preview is not given back (opened before this session): the tool makes a new one when it moves")
  end
  -- What this player holds was taken away by the action just applied (deleted, or undone): its change list names a part that is gone, and
  -- a missing part must never reach the game (see H.MOVE). The tool is put down instead.
  -- (between two previews of a tool, the last one it showed tells what it holds)
  if not (sl and (sl.ptReal or sl.bDropped)) then
    local cl
    if sl then cl = sl.cl else cl = HD.clLast end
    local nGone = cl ~= nil and HD.partGone(cl) or nil
    if nGone then
      if sl then sl.bDropped = true end
      HD.clLast = nil
      L("local tool: part " .. nGone .. " in hand is gone, the tool is put down")
      local bWas = bRemote
      bRemote = false   -- (what the tool cancels now is this player's own preview)
      local ok, err = pcall(function() require("Editors.Shared.BaseEditMode").SetNewMode("Select") end)
      bRemote = bWas
      if not ok then L("local tool: not put down: " .. tostring(err)) end
      if sl and tLoc == sl then tLoc = nil end   -- (a tool that waits for its preview is told that it is over)
    end
  end
  if sl and not sl.ptReal and not sl.bDropped then
    L("local tool: its preview is given back")
    sl.bRedo = nil
    local wt, pt = prevPreview(sl.cl)
    local n = 0
    while (wt == nil or pt == nil) and n < 600 and tLoc == sl do coroutine.yield() n = n + 1 wt, pt = prevPreview(sl.cl) end
    HD.ptRemote = nil   -- (this one is this player's: taken for the peer's, it was cancelled under the tool when the session ended)
    if pt ~= nil and tLoc == sl then
      sl.ptReal = pt
      sl.wtPrev = wt
      L("local tool: preview back after " .. n .. " frame(s)")
      if sl.bCommit then
        L("commit asked during a suspension: done now")
        -- (as the game's tools do: once the preview is made, and only if the game agrees)
        n = 0
        while wt and not api.undo.IsOperationComplete(wt) and n < 600 do coroutine.yield() n = n + 1 end
        local b = tUndoPrev.CanCommitPreview(pt)
        n = 0
        while b == nil and n < 300 do coroutine.yield() n = n + 1 b = tUndoPrev.CanCommitPreview(pt) end
        if b then
          wt = prevCommit(pt)
          HD.step(sl.sStep or "?")
          HD.tAgain = sl.tSent
          n = 0
          while wt and not api.undo.IsOperationComplete(wt) and n < 600 do coroutine.yield() n = n + 1 end
        else
          HD.cancel(pt)
          uncovered("what this player placed, and the others were told of, could not be placed any more")
        end
        if tLoc == sl then tLoc = nil end
      end
    elseif pt ~= nil then
      -- (the tool let go of it meanwhile. Not cancelled before it is made, see acquire)
      n = 0
      while wt and not tUndoPrev.IsOperationComplete(wt) and n < 600 do coroutine.yield() n = n + 1 end
      local wtD = HD.cancel(pt)
      while wtD and not tUndoPrev.IsOperationComplete(wtD) and n < 1200 do coroutine.yield() n = n + 1 end
    else L("could not restore the local preview") end
  end
  -- (the tool let go of its preview while it was being given back, and asked for another: that one is still to be made)
  nTurn = nTurn + 1
  if tLoc and tLoc ~= sl and tLoc.bTicket and not tLoc.ptReal and not tLoc.bDropped and nTurn < 20 then goto again end
  bSusp = false
end
-- An action is over. When others wait behind it, the tool gets its preview back after them, or after a second: given back and taken away
-- again for each edit of another player's brush, it cost more time than the edits, and the more there were the later this game got (a guest
-- was a minute and a half behind on 26/12/2026). What this player has just placed does not wait: it is done now.
HD.giveBack = function(bFailed)
  local pt = HD.ptRemote
  if bFailed and pt ~= nil and MPZ.tOpen and MPZ.tOpen.pt == pt then   -- (an action that failed half way: its own preview does not stay)
    L("an action failed, its preview is taken away")
    HD.ptRemote = nil
    local wt, n = HD.cancel(pt), 0
    while wt and not tUndoPrev.IsOperationComplete(wt) and n < 600 do coroutine.yield() n = n + 1 end
  end
  HD.ptRemote = nil
  if not bSusp then return end
  if MPZ.bNoLazy or tLoc and tLoc.bCommit or MPZ.nTicks - (HD.tSusp or 0) >= 60 then release() return end
  tStats.nLazy = (tStats.nLazy or 0) + 1
end
-- the safety net: a change this file cannot describe to the others ends with the whole zoo being shared (link.lua)
-- k: the slot of the only player whose zoo differs, when it is known. That one gets the host's zoo again (a guest asks for it itself),
-- and nobody else loads anything.
uncovered = function(sWhy, k)
  if MPZ.bCoopMute then return end
  L("NOT COVERED: " .. sWhy)
  if k then HD.tEcho[k] = nil else HD.tEcho = {} end   -- (that zoo is given again: nothing is left to go wrong by)
  if k and MPZ.Link and MPZ.Link.sRole and MPZ.Link.Differs then pcall(MPZ.Link.Differs, k, sWhy) return end
  if MPZ.Link and MPZ.Link.sRole and MPZ.Link.ShareZoo then pcall(MPZ.Link.ShareZoo, "a change no message describes (" .. sWhy .. ")", 20) end
end
do
  local st = api.world.GetWorldAPIs().staff   -- the outfit of one member of the staff: not worth a reload
  for _, k in ipairs({ "SetFlexiColourForTag", "ResetFlexiColourForTag" }) do
    local prev = st and st[k]
    if type(prev) == "function" then tVolPrev["st:" .. k] = prev rawset(st, k, function(...) if not bRemote then MPZ.nQuietCommit = MPZ.nTicks end return prev(...) end) end
  end
  local hb = api.world.GetWorldAPIs().habitatboundary
  for _, k in ipairs({ "PlaceAttachableProp", "DeleteAttachableProp", "CreateNewRoofPillar", "DeleteRoofPillar", "DeleteMultiSelection" }) do
    local prev = hb and hb[k]
    if type(prev) == "function" then
      tVolPrev["hb:" .. k] = prev
      rawset(hb, k, function(...)
        if not bRemote and k ~= "CreateNewRoofPillar" then
          local ok, bTold = pcall(HD.fenceCall, k, ...)
          if not (ok and bTold) then sUncovered = k if not ok then L("fence record error " .. tostring(bTold)) end end
        end
        return prev(...)
      end)
    end
  end
end
rawset(undo, "CommitPreview", function(pt, ...)
  if not bRemote then
    local nSent0, nLost0 = tStats.nSent, tStats.nLost or 0
    MPZ.bInCommit = true
    HD.sStep, HD.tSentNow, HD.clLast = nil, {}, nil
    HD.nCommits = HD.nCommits + 1
    if MPZ.Link and MPZ.Link.StillBuilding then MPZ.Link.StillBuilding() end
    local ok, err = pcall(function()
      local rec = tOwner[pt]
      if not rec and tLake[pt] then
        -- a lake added to a list of lakes to empty (the demolition tool) is in rec-less lists too: only the first is known
        out(tLake[pt]) return
      end
      if not rec then L(tPost[pt] and "commit of what the game adds after a placement (the other games make their own)" or "commit of unknown change list") return end
      -- (a brush that shapes and paints in one edit: the others make one edit of it too, "+" says that more follows)
      -- (nothing of an edit the others cannot make as it was made: the whole zoo goes instead, see sWhy below)
      -- (bTerOpen: a brush stroke whose step for undo is not marked yet would make one step with the cut here, two in the
      -- other games: the zoo goes instead)
      if rec.sLakeOp and #rec.tTerOps == 1 and not rec.sTerBad and not fnAfterCommit and not bTerOpen and not rec.sLakeOp:find("?", 1, true)
        and rec.nLakeGen == 2 and not rec.bLakeOdd and HD.lakeRemOk(rec.sLakeOp, rec.sLakeRem)
        and (rec.tTerOps[1]:find("^AddCloseLakePinchPointToChangeList|") or rec.tTerOps[1]:find("^AddOpenLakeJoinToChangeList|")) then
        sUncoveredLake = nil
        MPZ.sLastLakeOp = "LAKEOP|" .. tostring(rec.sTerFlags) .. "|" .. rec.sLakeOp .. "|" .. rec.tTerOps[1]   -- (tests read it)
        out(MPZ.sLastLakeOp)
        L("commit of a lake cut or joined: " .. rec.sLakeOp)
        fnAfterCommit = HD.lakesLater()
        return
      end
      if #rec.tTerOps > 0 and (sUncoveredLake or rec.sTerBad) then sUncoveredLake = sUncoveredLake or rec.sTerBad return end
      for i, op in ipairs(rec.tTerOps) do out("TERRAIN|" .. tostring(rec.sTerFlags) .. "|" .. op .. (i < #rec.tTerOps and "|+" or "|")) end
      if #rec.tTerOps > 0 then bTerOpen = true end
      if #rec.tTerOps > 0 then return end
      if rec.tStamp then
        local st = rec.tStamp
        out("STAMP|" .. st.sKind .. "|" .. st.sPkg .. "|" .. st.sArgs .. "|" .. sLastTerFlags .. "|" .. xform(st.mo))
        return
      end
      if rec.tHandles then
        local h = rec.tHandles
        -- (what the others cannot redo is not sent: nothing known in this commit, and the whole zoo goes instead, as before)
        local sX, okP, sPts
        if h.sDesc and #rec.tOutlines == 0 and #rec.tSplines == 0 then
          sX = xform(h.comp)
          -- once it is done here, what the paths look like around it is sent too: a game where they came out otherwise says so.
          -- Without a place to look at, nothing is sent at all.
          okP, sPts = pcall(HD.handPts, h.sDesc, sX)
        end
        if okP and sPts then
          out("HANDLES|" .. h.sDesc .. "|" .. HD.vcText() .. "|" .. sX .. "|" .. tostring(terAct(h.comp)))
          L("commit of path handles " .. h.sDesc:sub(1, 120) .. ", checked around " .. tostring(sPts))
          fnAfterCommit = HD.printLater(sPts)
        else L("commit of path handles the others cannot find again") end
        return
      end
      if rec.bcl and rec.tFence and #rec.tFence > 0 then
        -- a gate, a window, the pillars and the net of an aviary: told as what the tool asked the game for, each game does it the same
        local bcl = rec.bcl
        local ok, s = pcall(HD.fenceText, rec.tFence)
        if ok then
          local prevAfter = fnAfterCommit
          fnAfterCommit = function()
            if prevAfter then prevAfter() end
            HD.fenceNote(bcl)
            MPZ.sLastBarrier = api.time.GetTotalTimeUnscaled()
            MPZ.sLastFenceOp = "FENCEOP|" .. s   -- (tests read it)
            out(MPZ.sLastFenceOp)
          end
        else sUncovered = "a gate or a roof this game could not describe" L("fence not described: " .. tostring(s)) end
      elseif rec.bcl then
        local ok, err = pcall(function()
          local b = rec.bcl
          HD.fenceOdd(b)
          local function data(o)
            local t = {}
            for k, v in pairs(o:GetAllData()) do
              local ty = type(v)
              if ty == "number" or ty == "string" or ty == "boolean" or ty == "vector3" then t[k] = v
              elseif k == "oStartControlPost" or k == "oEndControlPost" then t["id" .. k] = v:GetAllData().nEntityID end
            end
            return enc(t)
          end
          local function list(g, f) local r = {} for _, o in pairs(b[g](b) or {}) do r[#r + 1] = f(o) end return table.concat(r, "~") end
          -- "P" + a post's place, "Q" + the two ends of a panel: the entity ids are not the same in every game
          local function id(o) local d = o:GetAllData() return enc(d.vPos and "P" .. v3(d.vPos) or "Q" .. v3(d.vBasePosStart) .. ">" .. v3(d.vBasePosEnd)) end
          -- removed objects carry committed ids now; added ones only get theirs once the commit has completed
          local sRemPosts, sRemPanels = list("GetRemovedControlPosts", id), list("GetRemovedPanels", id)
          for _, g in ipairs({ "GetRemovedControlPosts", "GetRemovedPanels" }) do for _, o in pairs(b[g](b) or {}) do local n = o:GetAllData().nEntityID if n then MPZ.Coop.tFences[n] = nil end end end
          local tP, tQ = {}, {}
          for _, o in pairs(b:GetAddedControlPosts() or {}) do tP[#tP + 1] = o end
          for _, o in pairs(b:GetAddedPanels() or {}) do tQ[#tQ + 1] = o end
          local sChg, tChg = HD.fenceChanges(b)   -- (described before the commit: afterwards the old ones are gone)
          if #tP + #tQ > 0 or sRemPosts .. sRemPanels ~= "" or sChg ~= "" then
            fnAfterCommit = function()
              local r1, r2 = {}, {}
              for i, o in ipairs(tP) do r1[i] = data(o) end
              for i, o in ipairs(tQ) do r2[i] = data(o) end
              for _, l in ipairs({ tP, tQ, tChg }) do for _, o in ipairs(l) do local n = o:GetAllData().nEntityID if n then MPZ.Coop.tFences[n] = n end end end
              MPZ.sLastBarrier = api.time.GetTotalTimeUnscaled()
              out("BARRIER|" .. table.concat(r1, "~") .. "|" .. table.concat(r2, "~") .. "|" .. sRemPosts .. "|" .. sRemPanels .. "|" .. sChg)
            end
          end
        end)
        if not ok then L("barrier send error " .. tostring(err)) end
      end
      L("commit objs=" .. #rec.tObjs .. " del=" .. #rec.tDel .. " splines=" .. #rec.tSplines .. " bp=" .. tostring(rec.tBlueprint ~= nil))
      -- a ride in a selection that was moved (a ride alone, or a colour given to a selection, are left as they were)
      if rec.tRideAt and (#rec.tObjs > 0 or #rec.tChunks > 0) then
        local okR, sNow = pcall(xform, rec.tRideAt[1])
        if not okR or sNow ~= rec.tRideAt[2] then rec.bRide = true end
      end
      if rec.tRideOps then
        if rec.bRideOdd then tStats.nLost = (tStats.nLost or 0) + 1 L("NOT SENT: a setting of a ride") end
        for _, s in ipairs(rec.tRideOps) do out("RIDEOP|" .. s) end
      end
      if rec.bRide then tStats.nLost = (tStats.nLost or 0) + 1 L("NOT SENT: a ride moved with the selection") end
      -- path chunks moved or copied with a selection: described here, sent below with the parts of the same selection
      local sChunkMsg, sChunkPts, bChunkStill
      if #rec.tChunks > 0 and not rec.bRide then
        local tM = {}
        for _, c in ipairs(rec.tChunks) do if not tDestroyed[c.comp] then tM[#tM + 1] = c end end
        if #tM > 0 then
          local okD, sMsg, sPts, bStill = pcall(HD.chunkMsg, tM)
          if okD and sMsg and sPts ~= "" and not fnAfterCommit then sChunkMsg, sChunkPts, bChunkStill = sMsg, sPts, bStill
          else L("path chunks moved, not described: " .. tostring(okD and sPts or sMsg)) end
        end
      end
      for i = #rec.tObjs, 1, -1 do
        local p = rec.tObjs[i]
        if p.bClone then
          local id = p.obj:GetPlacementPartID()
          p.sName = (PL:GetPartPresentedResourceName(id)) or nil
          if MPZ.PartSet then pcall(MPZ.PartSet.FromCopy, p, id) end
        end
        if p.sKind == "PLACE" and type(p.sName) ~= "string" then
          tStats.nLost = (tStats.nLost or 0) + 1 L("NOT SENT: a new part without a name") table.remove(rec.tObjs, i)
        end
      end
      -- The chunks and the parts of one selection go in one message: the other games make one change of both, which
      -- is refused whole or made whole, and one undo takes back both there as here.
      local bMixed = false
      if sChunkMsg then
        local t, bAll = {}, true
        for _, p in ipairs(rec.tObjs) do
          local id = p.obj:GetPlacementPartID()
          if p.sKind ~= "PLACE" and not known(id) then bAll = false break end
          local s = p.sKind == "PLACE" and "PLACE|" .. tostring(id) .. "|" .. tostring(p.sName) or "MOVE|\3" .. tostring(id) .. "\4"
          local nT = tTerAct[p.obj]
          if nT == nil and rec.comp ~= nil then nT = tTerAct[rec.comp] end
          t[#t + 1] = (s .. "|" .. xform(p.obj) .. partText(p) .. (nT ~= nil and ("|T" .. tostring(nT)) or "")):gsub("|", "\29")
        end
        if not bAll then L("path chunks moved with a part the others do not know: not described")
        elseif bChunkStill then
          -- nothing moved (a colour given to a selection): the parts go as ever, the paths are only looked at
          rec.bChunksSent = true
          fnAfterCommit = HD.printLater(sChunkPts)
        else
          rec.bChunksSent, bMixed = true, #t > 0
          if bMixed then MPZ.sLastParts = table.concat(t, "\30") end   -- (tests read it)
          out(sChunkMsg .. "|" .. table.concat(t, "\30"))
          L("commit of path chunk(s) moved" .. (bMixed and (" with " .. #t .. " part(s)") or "") .. ", checked around " .. tostring(sChunkPts))
          fnAfterCommit = HD.printLater(sChunkPts)
        end
      end
      if bMixed then   -- (sent above)
      elseif #rec.tObjs > 1 then   -- together, so that one undo takes them all back there as here
        local t = {}
        for _, p in ipairs(rec.tObjs) do
          local id = p.obj:GetPlacementPartID()
          local s = p.sKind == "PLACE" and "PLACE|" .. tostring(id) .. "|" .. tostring(p.sName) or "MOVE|\3" .. tostring(id) .. "\4"
          local nT = tTerAct[p.obj]
          if nT == nil and rec.comp ~= nil then nT = tTerAct[rec.comp] end
          t[#t + 1] = (s .. "|" .. xform(p.obj) .. partText(p) .. (nT ~= nil and ("|T" .. tostring(nT)) or "")):gsub("|", "\29")
        end
        MPZ.sLastParts = table.concat(t, "\30")   -- (tests read it)
        out("PARTS|" .. MPZ.sLastParts)
      else for _, p in ipairs(rec.tObjs) do
        local id = p.obj:GetPlacementPartID()
        -- What the tool asked the ground to do under the part (flatten it or leave it: the player's "flatten terrain" option)
        -- goes last, as "T<n>". Buildings flatten the ground; ordinary scenery never does (probed 24/12/2026).
        local nT1 = tTerAct[p.obj]
        if nT1 == nil and rec.comp ~= nil then nT1 = tTerAct[rec.comp] end   -- (the tool that moves a selection tells the group)
        local sT = nT1 ~= nil and ("|T" .. tostring(nT1)) or ""
        if p.sKind == "PLACE" then out("PLACE|" .. tostring(id) .. "|" .. tostring(p.sName) .. "|" .. xform(p.obj) .. partText(p) .. sT)
        elseif known(id) then
          local sAt = xform(p.obj)
          HD.tMyMove[id] = sAt
          out("MOVE|" .. pid(id) .. "|" .. sAt .. partText(p) .. sT)
        else tStats.nLost = (tStats.nLost or 0) + 1 L("NOT SENT: move of part " .. tostring(id) .. ", the peer's id for it is unknown") end
      end end
      if #rec.tChunks > 0 then
        local t, nMoved = {}, 0
        for _, c in ipairs(rec.tChunks) do if tDestroyed[c.comp] then t[#t + 1] = c.sPos else nMoved = nMoved + 1 end end
        if #t > 0 then out("DELCHUNK|" .. table.concat(t, ";")) end
        if nMoved > 0 and not rec.bChunksSent then tStats.nLost = (tStats.nLost or 0) + 1 L("NOT SENT: move of " .. nMoved .. " path chunk(s)") end
      end
      for _, sHit in ipairs(rec.tVolDel) do out("DELVOL|" .. sHit) end
      for _, o in ipairs(rec.tOutlines) do
        local okX, sX = pcall(xform, o.mo or o.comp)
        local okC, sC = pcall(xform, o.comp)
        L("outline commit mo=" .. tostring(okX and sX) .. " comp=" .. tostring(okC and sC))
        out("OUTLINE|" .. o.sOutline .. "|" .. tostring(o.nClip) .. "|" .. tostring(o.nGround) .. "|" .. tostring(o.sStamp) .. "|" .. (okX and sX or sC) .. "|" .. tostring(terAct(o.comp, o.mo)))
      end
      for _, sp in ipairs(rec.tSplines) do
        out("PATH|" .. sp.sStart .. "|" .. v3(sp.obj:GetPosition()) .. "|" .. sp.sFlags .. "|" .. tostring(sp.sData) .. "|" .. tostring(sp.sOpts)
          .. "|" .. table.concat(sp.tCps, ";") .. "|" .. tostring(sp.sBorder) .. "|" .. tostring(terAct(sp.obj)))
      end
      if rec.tBlueprint then
        -- with the terrain the blueprint brings, or not: the tool's own rule (BlueprintPlacementMode.OnTryCommitCheck)
        local sFlat = "1"
        pcall(function()
          local n = rec.tBlueprint.obj:GetFlattenTerrainToggleState()
          if n == ed.FlattenTerrain_Unlocked then sFlat = api.gamevolatileconfig.GetShouldFlattenTerrain() and "1" or "0"
          elseif n == ed.FlattenTerrain_LockedNeverFlatten then sFlat = "0" end
        end)
        pcall(function() local p = rec.tBlueprint.obj:GetPosition() tBpSent = { x = p:GetX(), z = p:GetZ(), nLakes = lakeCount() } end)
        local tBp = tBpSent
        out("BLUEPRINT|" .. tostring(rec.tBlueprint.sPath) .. "|" .. xform(rec.tBlueprint.obj) .. "|" .. sFlat)
        local before, prevAfter = snapshot(), fnAfterCommit
        fnAfterCommit = function()
          if prevAfter then prevAfter() end
          -- (looked at now: a guest that is late answers after this player has changed the ground there again)
          if tBp then pcall(function() tBp.sGround, tBp.nLakes = bpGround(tBp.x, tBp.z), lakeCount() - tBp.nLakes end) end
          local new = {} for id, sName in pairs(snapshot()) do if not before[id] then new[id] = sName end end
          new = HD.atPlaces(new)
          for _, k in ipairs(peers()) do local q = bpq(tBpMineOf, k) q[#q + 1] = new matchBlueprints(k) end
        end
      end
      if #rec.tDel > 0 then
        local t, nLost = {}, 0
        for _, id in ipairs(rec.tDel) do
          if known(id) then t[#t + 1] = pid(id) .. "~" .. tostring(rec.tDelName[id] or "") else nLost = nLost + 1 end
        end
        if nLost > 0 then tStats.nLost = (tStats.nLost or 0) + 1 L("NOT SENT: delete of " .. nLost .. " part(s), the peer's ids for them are unknown") end
        if #t > 0 then out("DELETE|" .. table.concat(t, ",")) end
      end
    end)
    if not ok then L("commit error " .. tostring(err)) end
    MPZ.bInCommit = false
    if not tPost[pt] and (HD.sStep or fnAfterCommit) then
      local sl = tAlias[pt]
      if sl and not sl.ptReal then sl.sStep, sl.tSent = HD.sStep, HD.tSentNow   -- (made later, after the other player's action: see release)
      else HD.step(HD.sStep or "?") end
    end
    local rec = tOwner[pt]
    if rec then for _, p in ipairs(rec.tObjs) do if p.sKind == "MOVE" then
      local okI, id = pcall(function() return p.obj:GetPlacementPartID() end)
      if okI and id then HD.tMoved[id] = { k = 0, t = api.time.GetTotalTimeUnscaled() } end
    end end end
    local sWhy = sUncovered or sUncoveredLake
    sUncovered, sUncoveredLake = nil, nil
    if not sWhy and (tStats.nLost or 0) > nLost0 then sWhy = "a part of it could not be sent" end
    if not sWhy and not tPost[pt] and tStats.nSent == nSent0 and not fnAfterCommit and not (rec and rec.bGroup and #rec.tObjs == 0) and not (MPZ.nQuietCommit and MPZ.nTicks - MPZ.nQuietCommit < 600) then
      sWhy = rec and "nothing known in it" or "unknown kind"
    end
    if sWhy then uncovered(sWhy) end
  end
  local fn = fnAfterCommit
  fnAfterCommit = nil
  local sl = not bRemote and tAlias[pt]
  if sl then
    tAlias[pt] = nil
    if sl.ptReal and not sl.bRedo then pt = sl.ptReal sl.ptReal = nil if tLoc == sl then tLoc = nil end
    else sl.bCommit = true if not fn then return sl.wtDone end pt = nil end
  end
  if not fn then return prevCommit(pt, ...) end
  local wt = pt ~= nil and prevCommit(pt, ...) or sl.wtDone
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    while not api.undo.IsOperationComplete(wt) do if api.task.YieldFrame() or bStop then return end end
    if api.task.YieldFrame() or bStop then return end   -- the session stopped: this zoo is being replaced
    local ok, err = pcall(fn) if not ok then L("deferred send error " .. tostring(err)) end
  end)
  return wt
end)
local ws = api.world.GetWorldAPIs().worldserialisation
local prevLoadBp = ws.LoadBlueprintFromFile
rawset(ws, "LoadBlueprintFromFile", function(self, sPath, ...)
  if not bRemote then sLastBlueprint = sPath end
  return prevLoadBp(self, sPath, ...)
end)
-- A brush stroke is many small edits and one step for undo: the game marks the step when the button is released, and the other
-- games mark theirs then (they marked one after each small edit: an undo here took the whole stroke away, there a slice of it).
local prevCheckpoint = undo.Checkpoint
rawset(undo, "Checkpoint", function(...)
  if not bRemote and bTerOpen then bTerOpen = false out("CKPT") end
  nTerOpen = 0   -- (any step marked here, by this player or for another, closes what was open)
  return prevCheckpoint(...)
end)
-- (While the zoo is written for a player who comes back, a step taken back may be in the file or not: nobody could tell that player. Such a
-- press does nothing for that second, as a placement waits for it.)
HD.tMyMove = {}
HD.afterUndo = function(s)   -- this player (the host) takes a step back
  HD.tMyMove = {}
  if s then HD.echoUndone(s) end
end
HD.saving = function() return not bRemote and MPZ.Link and MPZ.Link.Saving and MPZ.Link.Saving() end
-- Told to the others only when this game did it: with nothing left to undo (the game keeps 49 steps), Ctrl+Z does nothing here
-- and must do nothing there. Asked in the middle of an action of another player, it is done once everything that was received
-- is applied (HD.undoNow, from the task that receives): the message says "undo the last step", and with actions still waiting
-- here the last step is not the same one in the other games. Given up after 5 s: the tool of the player waits for it.
HD.tUndoAsk = {}
HD.undoNow = function()
  local x = HD.tUndoAsk[1]
  if not x or bSusp or not x.bGone and api.undo.IsBusy() then return end
  table.remove(HD.tUndoAsk, 1)
  if x.bGone then return end
  -- (nobody asked whether it was done for a while: the tool was left. Not a minute later, on whatever is the last step then.)
  if MPZ.nTicks - x.nAsk >= 300 or MPZ.bFrozen then x.bGone = true L("undo asked during a peer action: given up, too late") return end
  -- (another tool was opened since: not under its preview)
  if tUndoPrev.IsPreviewingChangeList() then x.bGone = true L("undo asked during a peer action: given up, a tool is previewing") return end
  x.go()
end
local function undoRedo(sWhat, prev)
  local function go(...)
    if HD.saving() then return nil end
    if not HD.can(sWhat == "UNDO" and "CanUndo" or "CanRedo") then return prev(...) end
    if sWhat == "UNDO" and bTerOpen then bTerOpen = false out("CKPT") end
    local wt = prev(...)
    if wt ~= nil then   -- (the message names the step: a game whose last step is another one refuses it, see HD.tSteps)
      local s = HD.stepBack(sWhat == "REDO")
      out(sWhat .. "|" .. s)
      HD.afterUndo(sWhat == "UNDO" and s or nil)
    end
    return wt
  end
  return function(...)
    if bRemote then return prev(...) end
    -- (bBusy: an action of another player is under way, even while it waits for an object before it takes the undo system)
    if not (bSusp or MPZ.Coop.bBusy or HD.tBat) then return go(...) end
    local x = { nAsk = MPZ.nTicks }
    x.go = function() x.bGone = true x.wt = go() end
    HD.tUndoAsk[#HD.tUndoAsk + 1] = x
    return { fnDone = function()
      if bStop then return true end
      if not x.bGone then
        if MPZ.nTicks - x.nAsk < 300 then return false end
        x.bGone = true
        L("undo asked during a peer action: given up, too much is still waiting")
      end
      return x.wt == nil or tUndoPrev.IsOperationComplete(x.wt)
    end }
  end
end
rawset(undo, "Undo", undoRedo("UNDO", prevUndo))
rawset(undo, "Redo", undoRedo("REDO", prevRedo))

---------------------------------------------------------------- incoming: apply peer actions
local function setXform(obj, a, i, tCtx)
  local n = function(k) return tonumber(a[i + k]) end
  local vPos = Vector3:new(n(0), n(1), n(2))
  local q = Quaternion.FromFU(Vector3:new(n(3), n(4), n(5)), Vector3:new(n(6), n(7), n(8)))
  if HD.bSurface then   -- (see HD.onGround)
    obj:SetTransformForSurfacePlacement(vPos, Vector3:new(n(6), n(7), n(8)), q, true, tCtx or {})
    local v = obj:GetPosition()
    if math.abs(v:GetX() - n(0)) + math.abs(v:GetY() - n(1)) + math.abs(v:GetZ() - n(2)) > 0.5 then error("put on the ground, it stands elsewhere", 0) end
  else obj:SetTransform(TransformQ.FromOrPos(q, vPos), tCtx or {}) end
  local s = n(9)
  if s and s ~= 1 then pcall(function() obj:SetScale(s, {}) end) end
  -- (once more, should the game refuse it: see commit)
  local bSurface, vUp = HD.bSurface, Vector3:new(n(6), n(7), n(8))
  HD.tDown = HD.tDown or {}
  HD.tDown[#HD.tDown + 1] = function()
    if bSurface then obj:SetTransformForSurfacePlacement(vPos, vUp, q, true, tCtx or {}) else obj:SetTransform(TransformQ.FromOrPos(q, vPos), tCtx or {}) end
  end
  return vPos
end
-- what the game's own tool does after its commit (SingleFeatureUndoablePlacementModeBase._CommitPreview)
local function postOps(clh)
  local ok, t = pcall(function() return clh:CreateAdditionalPostOpChangelists() end)
  if not ok or type(t) ~= "table" then return end
  for _, cl in pairs(t) do
    local wt, pt = prevPreview(cl)
    local n = 0
    while (wt == nil or pt == nil) and n < 300 do coroutine.yield() n = n + 1 wt, pt = prevPreview(cl) end
    if pt ~= nil then
      wait(function() return api.undo.IsOperationComplete(wt) end)
      local b, k = api.undo.CanCommitPreview(pt), 0
      while b == nil and k < 300 do coroutine.yield() k = k + 1 b = api.undo.CanCommitPreview(pt) end
      if b then wt = prevCommit(pt) else wt = api.undo.CancelPreview(pt) end
      wait(function() return api.undo.IsOperationComplete(wt) end)
      L("what the game adds after a placement -> " .. tostring(b))
    else L("what the game adds after a placement: no preview") end
  end
end
-- the reasons the game gives, as it names them
HD.whyNot = function(pt)
  local r = {}
  pcall(function()
    local tName = {}
    for _, o in ipairs({ api.undo, (getmetatable(api.undo) or {}).__index }) do
      if type(o) == "table" then for k, v in pairs(o) do if type(v) == "number" and type(k) == "string" then tName[v] = k end end end
    end
    local function add(x, n)
      if type(x) == "table" and n < 3 then for k, v in pairs(x) do if type(k) == "string" then r[#r + 1] = k .. "=" end add(v, n + 1) end
      else r[#r + 1] = tostring(x) .. (tName[x] and "(" .. tName[x] .. ")" or "") end
    end
    local tAll, tTrue = api.undo.GetCommitFailReasons(pt), {}
    if type(tAll) == "table" then for k, v in pairs(tAll) do if v ~= false then tTrue[k] = v end end tAll = tTrue end   -- (all the false ones too made it too long to read)
    add(tAll, 0)
  end)
  return #r > 0 and table.concat(r, " "):sub(1, 300) or "no reason given"
end
-- Some parts only go on the ground (the entrance of a burrow): the game has a tool of their own for them, which sets them down with another
-- call (SubModeOnTerrainPlacement). Put where they stand like any other part, the host's game refused them four times out of four, and the
-- player who had placed them loaded the zoo again (a log of 26/12/2026). What is refused is tried once more as that tool does it.
HD.onGround = function(f)
  return function(a)
    HD.bSurface = false   -- (left by an action that was given up)
    local r = f(a)
    if not tostring(r):find("^REFUSED|") or tostring(r):find("missing", 1, true) or tostring(r):find("unknown", 1, true) or tostring(r):find("nothing", 1, true) then return r end
    HD.bSurface = true
    local ok, r2 = pcall(f, a)
    HD.bSurface = false
    L("set down as the tool for the ground does it -> " .. tostring(r2):sub(1, 80))
    if ok and tostring(r2):find("^OK|") then return r2 end
    return r
  end
end
local function commit(clh, vPos)
  local tDown = HD.tDown
  HD.tDown = nil
  if vPos then clh:SetCashPos(vPos) end
  acquire()
  local cl = clh:GetFullUndoChangeList()
  local wt, pt = prevPreview(cl)
  while wt == nil or pt == nil do coroutine.yield() wt, pt = prevPreview(cl) end
  wait(function() return api.undo.IsOperationComplete(wt) end)
  -- (as every tool of the game before it asks: SubModeBase.WaitForPlacementPartEntities)
  pcall(function() local P, n = api.world.GetWorldAPIs().scenery_puppets, 0 while P:HasPartsRequiringUpdate() and n < 300 do coroutine.yield() n = n + 1 end end)
  local b, nWait = api.undo.CanCommitPreview(pt), 0
  while b == nil and nWait < 300 do coroutine.yield() nWait = nWait + 1 b = api.undo.CanCommitPreview(pt) end
  -- The entrance of a burrow digs a hole in the ground of the preview, and was judged by the ground as it was before: "obstructed", every time. The
  -- game's own tool sets the object down again in every frame. Done here only for what is refused; it takes one or two frames.
  if b == false and tDown then
    local n = 0
    while b ~= true and n < 20 do
      for _, f in ipairs(tDown) do pcall(f) end
      coroutine.yield()
      n = n + 1
      b = api.undo.CanCommitPreview(pt)
    end
    if b then L("allowed once it was set down again, after " .. n .. " frame(s)") end
  end
  if not b then
    L("the game does not allow it: " .. HD.whyNot(pt))
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return false
  end
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  postOps(clh)
  api.undo.Checkpoint({})
  return true
end
-- unrecorded hierarchy. The grid the game draws over a terrain edit being previewed is turned off, as every tool of the game
-- does when it makes its hierarchy (SingleFeatureUndoablePlacementModeBase.PreviewAddNew, BaseEditMode...): left on, a white
-- grid stayed over the ground of a blueprint placed by another player (seen by hand, 24/12/2026).
local function newHier()
  HD.tDown = nil
  local h = prevCreate(ed)
  pcall(function() gt:SetTerrainEditOpGridRenderingEnabled(h:GetTerrainEditOperation(), false) end)
  return h
end
local H = {}
-- the ground under a part: asked as the sender's tool asked it (last field "T<n>", Scenery/SubModePlacement)
local function partGround(obj, a)
  local n = tonumber((tostring(a[#a]):match("^T(%d+)$")))
  -- (only what the scenery tool ever asks: flatten or nothing)
  if n and (n == ed.TerrainActionType_None or n == ed.TerrainActionType_PathJoinPartFlatten) then pcall(prevSetTerAct, ed, obj, n, true) end
end
local nFrom = 1   -- the slot of the peer whose action is being applied (handlers learn its ids)
-- the modules send through this: an action on something that may have been built just before waits behind it for a peer that is not ready
HD.tNow = { ANIM = true, APOS = true, SIM = true, SKY = true, RATING = true, FENCES = true, HEALTH = true, NARR = true, LOANS = true, PINS = true, NAMES = true, DRIFT = true, SPEED = true, TOUR = true }
local tAct = { SET = true, ZONE = true, STAFF = true, ANIMAL = true, MARKET = true, OPTIONS = true, DIFFICULTY = true }
local NP = setmetatable({ send = function(s)
  if tAct[s:match("^[^|]*")] then
    local bAll = true
    for _, k in ipairs(peers()) do if not tMapped[k] or tQueue[k] then bAll = false end end
    if not bAll then out(s) return #s end
  end
  -- One player loads the zoo while the others play: what is only worth something now (places of the animals, clock, comparisons) is not sent
  -- to it. Its game reads little or nothing during a load: that filled the connection, and the library stops the host's game to wait for it.
  if MPZ.Link and MPZ.Link.sRole == "host" and MPZ.Link.bPartial and MPZ.Link.tTargets then
    local c = s:match("^[^|]*")
    for _, k in ipairs(MPZ.Link.Guests()) do if not (HD.tNow[c] and MPZ.Link.Loading(k)) then N.send_to(k, s) end end
    return #s
  end
  return N.send(s)
end }, { __index = N })
MPZ.Coop = { H = H, N = NP, tPeerId = tPeerId, tPeerIdOf = tPeerIdOf, IdsOf = idsOf, TheirId = theirId, Mapped = tMapped, Commit = commit, Out = out, Pid = pid, HD = HD, RideKey = HD.rideKey, RideAt = HD.rideAt, tStats = tStats, nBase = nBase }
MPZ.tTasks = MPZ.tTasks or {}
-- a name the game's list of parts does not have must never reach the game: it crashed it (22/12/2026)
local tPartName = {}
local function partName(s)
  if type(s) ~= "string" or s == "" then return false end
  if tPartName[s] == nil then
    local ok, n = pcall(function()
      local D = api.database
      local ps = D.GetPreparedStatementInstance("ModularScenery", "GetPartDataPrefab")
      D.BindParameter(ps, 1, s) D.BindComplete(ps) D.Step(ps)
      local t = D.GetAllResults(ps, false, 0)
      D.Reset(ps)
      return type(t) == "table" and #t or 0
    end)
    tPartName[s] = not ok or n > 0   -- (no such list in a later version of the game: as before)
    if not tPartName[s] then L("unknown part refused: " .. s) end
  end
  return tPartName[s]
end
-- PLACE|peerId|name|px|py|pz|fx|fy|fz|ux|uy|uz|scale
H.PLACE = function(a)
  if not partName(a[3]) then return "REFUSED|PLACE|" .. tostring(a[2]) .. "|unknown part" end
  local clh, tok = newHier(), api.entity.CreateRequestCompletionToken()
  local c = clh:CreateNewPart(a[3], tok)
  wait(function() return api.entity.HaveRequestsCompleted(tok) end)
  local obj = clh:StartEditingPart_Scenery(c)
  partGround(obj, a)
  local vPos = setXform(obj, a, 4)
  if a[15] and MPZ.PartSet then MPZ.PartSet.Apply(obj, a[14], a[15]) end
  local id = obj:GetPlacementPartID()
  local bOk = commit(clh, vPos)
  if bOk then HD.theirs(nFrom, id, tonumber(a[2])) end
  return (bOk and "OK" or "REFUSED") .. "|PLACE|" .. a[2] .. "|" .. tostring(id)
end
-- PARTS|item<30>item...   several PLACE and MOVE at once (their "|" written <29>), one change
H.PARTS = function(a)
  local clh, tok, t, tMap, nSkip = newHier(), api.entity.CreateRequestCompletionToken(), {}, {}, 0
  for sItem in ((a[2] or "") .. "\30"):gmatch("(.-)\30") do
    local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
    if b[1] == "PLACE" and #b >= 13 and partName(b[3]) then t[#t + 1] = { a = b, n = 4, c = clh:CreateNewPart(b[3], tok) }
    elseif b[1] == "MOVE" and #b >= 12 and PL:GetPartResourceName(tonumber(b[2]) or 0) then t[#t + 1] = { a = b, n = 3, c = clh:EditExistingPart(tonumber(b[2]), 0, tok) }
    else nSkip = nSkip + 1 end
  end
  if #t == 0 then return "REFUSED|PARTS|nothing" end
  wait(function() return api.entity.HaveRequestsCompleted(tok) end)
  local vPos
  for _, x in ipairs(t) do
    local obj = clh:StartEditingPart_Scenery(x.c)
    partGround(obj, x.a)
    vPos = setXform(obj, x.a, x.n)
    if x.a[x.n + 11] and MPZ.PartSet then MPZ.PartSet.Apply(obj, x.a[x.n + 10], x.a[x.n + 11]) end
    if x.a[1] == "PLACE" then tMap[#tMap + 1] = { tonumber(x.a[2]), obj:GetPlacementPartID() } end
  end
  local bOk, r = commit(clh, vPos), {}
  for i, m in ipairs(tMap) do if bOk and m[1] then HD.theirs(nFrom, m[2], m[1]) end r[i] = tostring(m[1]) .. ":" .. tostring(m[2]) end
  if nSkip > 0 then L("PARTS: " .. nSkip .. " unknown here") end
  return (bOk and "OK" or "REFUSED") .. "|PARTS|" .. table.concat(r, ",")
end
-- MOVE|localId|px|...|scale
-- a part that does not exist here must never reach the game: DestroyExistingPart on a missing id crashed it (20/12/2026)
local placementAPI = api.world.GetWorldAPIs().placement
local function exists(id) return id ~= nil and placementAPI:GetPartResourceName(id) ~= nil end
MPZ.Coop.Exists = exists
H.MOVE = function(a)
  if not exists(tonumber(a[2])) then return "REFUSED|MOVE|" .. a[2] .. "|missing" end
  -- The host's last word about a part two players moved is this player's own move, and nothing touched the part since: done again, it was a
  -- second step here for one in the other games, and the next undo left the part in another place.
  local sMine = HD.tMyMove[tonumber(a[2])]
  HD.tMyMove[tonumber(a[2])] = nil
  if sMine and sMine == table.concat(a, "|", 3, math.min(12, #a)) then return "OK|MOVE|" .. a[2] .. "|SAME" end
  local clh, tok = newHier(), api.entity.CreateRequestCompletionToken()
  local c = clh:EditExistingPart(tonumber(a[2]), 0, tok)
  wait(function() return api.entity.HaveRequestsCompleted(tok) end)
  if not exists(tonumber(a[2])) then return "REFUSED|MOVE|" .. a[2] .. "|missing" end   -- (undone by this player while the game got ready)
  local obj = clh:StartEditingPart_Scenery(c)
  partGround(obj, a)
  local vPos = setXform(obj, a, 3)
  if a[14] and MPZ.PartSet then MPZ.PartSet.Apply(obj, a[13], a[14]) end
  return (commit(clh, vPos) and "OK" or "REFUSED") .. "|MOVE|" .. a[2]
end
for _, c in ipairs({ "PLACE", "PARTS", "MOVE" }) do H[c] = HD.onGround(H[c]) end
-- DELETE|id,id,...
H.DELETE = function(a)
  local t, ids, tKept, sGone = {}, {}, {}, nil
  for s in a[2]:gmatch("[^,]+") do
    local sId, sName = s:match("^([^~]+)~?(.*)$")
    local id = tonumber(sId)
    -- two players who delete at once: what the other one took first is skipped, the rest still goes. One missing part used to refuse all
    -- of them, which then stood in this zoo only.
    if exists(id) then
    if sName ~= "" and placementAPI:GetPartResourceName(id) ~= sName then return "REFUSED|DELETE|" .. sId .. "|is " .. tostring(placementAPI:GetPartResourceName(id)) .. " here, not " .. sName end
    ids[#ids + 1] = id tKept[#tKept + 1] = s
    else sGone = sId end
  end
  -- (that player deleted it too, before or after: its steps for undo are no longer in the order of the others)
  if sGone and MPZ.Link and MPZ.Link.sRole == "host" then HD.echo(nFrom) if #ids > 0 then HD.tEcho[nFrom].n = HD.tEcho[nFrom].n + 1 end end
  if #ids == 0 then return "REFUSED|DELETE|" .. tostring(sGone) .. "|missing " .. tostring(sGone) end
  if sGone then a[2] = table.concat(tKept, ",") end   -- (what the host tells the other guests)
  local clh = newHier()
  local comp = clh:CreateCompositeObject({})
  for _, id in ipairs(ids) do t[#t + 1] = clh:DestroyExistingPart(id) end
  local e = clh:StartEditingParts_Scenery(t)
  clh:AddPartsToCompositeObject(comp, e)
  local obb = comp:GetOBB()
  local vPos = obb and obb:Pos() or nil
  comp:Destroy()
  return (commit(clh, vPos) and "OK" or "REFUSED") .. "|DELETE|" .. a[2]
end
-- BLUEPRINT|file|px|...|scale  (game-provided blueprint files only)
H.BLUEPRINT = function(a)
  if not prevLoadBp(ws, a[2]) then return "REFUSED|BLUEPRINT|load failed" end
  local tBefore = snapshot()
  local nLakes0 = lakeCount()
  local clh = newHier()
  clh:SetPerformTerrainModificationsModifyVolumes(false)
  -- as the game's tool sets its hierarchy up (SingleFeatureUndoablePlacementModeBase.PreviewAddNew): without it the ground, its
  -- paint and the water of a blueprint were not made in the other game (seen by hand, 23/12/2026; the zoo sent again hid it)
  local okC, errC = pcall(function() gt:SetTerrainEditOpCollisionFlags(clh:GetTerrainEditOperation(), true, false, false, true, true, gt.CheckLakesMode_WhenTerrainCollisionEnabled, false) end)
  if not okC then L("blueprint: terrain flags -> " .. tostring(errC)) end
  wait(function() return clh:IsLoadedBlueprintReadyForEditing() end)
  local comp = clh:CreateCompositeObject({})
  clh:AddBlueprintToCompositeObject(comp)
  -- as the game's own tool does: a blueprint that holds a habitat is turned around its gate, any other around itself. The
  -- same transform on the other frame left a habitat facing another way in the other game (seen by hand, 23/12/2026).
  local nAlign = comp.CompositeAlignmentType_ItemAligned
  if comp.CompositeAlignmentType_HabitatGate and comp.ContainsHabitatBoundary and comp:ContainsHabitatBoundary() then nAlign = comp.CompositeAlignmentType_HabitatGate end
  comp:DecayCompositeAlignmentType(nAlign)
  if api.gamevolatileconfig.GetDefaultToBoundingBoxAlignment() then comp:RequestCompositeAlignmentType(comp.CompositeAlignmentType_BoundingBox) end
  comp:SetCompositeOriginToOBBCentre()
  comp:AlignCompositeRotation()
  local puppets = api.world.GetWorldAPIs().scenery_puppets
  acquire()
  local cl = clh:GetFullUndoChangeList()
  local wt, pt = prevPreview(cl)
  while wt == nil or pt == nil do coroutine.yield() wt, pt = prevPreview(cl) end
  wait(function() return api.undo.IsOperationComplete(wt) end)
  -- The object is put in its place once the preview is shown, as the game's tool does (its preview starts where the blueprint
  -- was saved, and the tool moves it at every frame). Moved before the preview, a blueprint that digs the ground or brings
  -- water was refused for its terrain edit (bTerrainEditFailed: tried on 23/12/2026, the same script either way).
  clh:BeginVolumeModificationsBlock()
  pcall(function() comp:StartTransformChanges() end)
  local vPos = setXform(comp, a, 3, { bSnappingToTerrain = true })
  clh:SetCashPos(vPos)
  pcall(function() comp:EndTransformChanges() end)
  clh:EndVolumeModificationsBlock()
  -- (half a second before the terrain edit is asked: a test game stopped twice when it was asked in the frame of the move)
  for _ = 1, 30 do coroutine.yield() end
  local bApprox
  for i = 1, 300 do
    wait(function() return not puppets:HasPartsRequiringUpdate() end)
    bApprox = api.undo.CanCommitPreviewApprox(pt)
    if bApprox ~= nil then clh:SetCanCommitResultModifyVolumes(bApprox) end
    if bApprox then break end
    coroutine.yield()
  end
  clh:BeginVolumeModificationsBlock()
  clh:SetPerformTerrainModificationsModifyVolumes(true)
  local okT, errT = pcall(function() ed:SetTerrainActionOnMoveObject(comp, a[13] ~= "0" and ed.TerrainActionType_PathJoinPartFlatten or ed.TerrainActionType_None, true) end)
  L("blueprint: terrain action (" .. tostring(a[13]) .. ") -> " .. tostring(okT) .. " " .. tostring(errT or ""))
  clh:EndVolumeModificationsBlock()
  local b, n = api.undo.CanCommitPreview(pt), 0
  while b == nil and n < 300 do coroutine.yield() n = n + 1 b = api.undo.CanCommitPreview(pt) end
  if not b then
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return "REFUSED|BLUEPRINT|approx=" .. tostring(bApprox) .. " can=" .. tostring(b)
  end
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  postOps(clh)
  api.undo.Checkpoint({ sMode = "editors.blueprint.blueprintplacementmode" })
  local r = {} for id, sName in pairs(snapshot()) do if not tBefore[id] then r[id] = sName end end
  for _ = 1, 30 do coroutine.yield() end   -- (the ground is read once it is rebuilt)
  return "OK|BLUEPRINT|" .. HD.placesText(HD.atPlaces(r)) .. "|" .. (lakeCount() - nLakes0) .. ";" .. bpGround(tonumber(a[3]) or 0, tonumber(a[5]) or 0)
end
-- IDMAP|myId:senderId,...  the sender matched the parts of a blueprint it placed with the ones created here
-- IDS|ASK   IDS|LIST|names|id,name,x,y,z;...   IDS|MAP|host's id:guest's id,...  (0: none; the others are the same)   IDS|SAME (tests)
H.IDS = function(a)
  local k = nFrom
  if a[2] == "ASK" then
    if tStartParts == nil then return "REFUSED|IDS|gone" end
    N.send_to(k, "IDS|LIST|" .. listText(HD.tPartsFor[k] or tStartParts))
  elseif a[2] == "LIST" and MPZ.sCoopPeer and not tMapped[k] then
    local r, nLost = pairParts(a[3] or "", a[4] or "", tStartParts)
    local t, x, n = idsOf(k), {}, 0
    for id, mine in pairs(r) do
      if mine and t[mine] == nil then t[mine] = id end
      if mine ~= id then x[#x + 1] = id .. ":" .. (mine or 0) end
      n = n + 1
    end
    for _, p in ipairs(tStartParts) do if t[p.id] == nil then t[p.id] = false end end   -- only here
    tMapped[k] = "map"
    L("part numbers: " .. n .. " of the host's, " .. #x .. " differ, " .. nLost .. " without a pair here")
    N.send_to(k, "IDS|MAP|" .. table.concat(x, ","))
    flush(k)
  elseif (a[2] == "MAP" or a[2] == "SAME") and not MPZ.sCoopPeer then
    local t, tDiff, n = idsOf(k), {}, 0
    for id, theirs in (a[3] or ""):gmatch("(%d+):(%d+)") do tDiff[tonumber(id)] = tonumber(theirs) n = n + 1 end
    for _, p in ipairs(HD.tPartsFor[k] or tStartParts) do
      local d = tDiff[p.id]
      if t[p.id] == nil then if d == 0 then t[p.id] = false else t[p.id] = d or p.id end end
    end
    tMapped[k] = "map"
    L("part numbers of peer " .. k .. ": " .. n .. " differ")
    flush(k)
  end
  return "OK|IDS"
end
H.IDMAP = function(a)
  local n = 0
  local t = idsOf(nFrom)
  for mine, theirs in a[2]:gmatch("(%d+):(%d+)") do t[tonumber(mine)] = tonumber(theirs) n = n + 1 end
  return "OK|IDMAP|" .. n
end
local function pv(s) local x, y, z = s:match("([^,]+),([^,]+),([^,]+)") return Vector3:new(tonumber(x), tonumber(y), tonumber(z)) end
local function decList(s) local r, n = {}, 0 for part in (s .. "~"):gmatch("(.-)~") do n = n + 1 r[n] = dec(part) end return r, n end
-- preview + commit for hierarchies that modify volumes (paths, blueprints): the Lua side must feed the approx result back
-- A player looks before the click: between a preview and the commit, and between two changes, the game's tools always leave the engine some
-- frames. Without them the engine's own jobs on the fences and the ground crashed now and then (seen in the real game, a panel of another player).
HD.rest = function(n) for _ = 1, n or MPZ.nRest or 15 do coroutine.yield() end end
local function commitVol(clh, tCheckpoint)
  local puppets = api.world.GetWorldAPIs().scenery_puppets
  acquire()
  wait(function() return not api.undo.IsBusy() end)
  local cl = clh:GetFullUndoChangeList()
  local wt, pt = prevPreview(cl)
  while wt == nil or pt == nil do coroutine.yield() wt, pt = prevPreview(cl) end
  wait(function() return api.undo.IsOperationComplete(wt) end)
  HD.rest()
  local bApprox
  for i = 1, 300 do
    wait(function() return not puppets:HasPartsRequiringUpdate() end)
    bApprox = api.undo.CanCommitPreviewApprox(pt)
    if bApprox ~= nil then clh:SetCanCommitResultModifyVolumes(bApprox) end
    if bApprox then break end
    coroutine.yield()
  end
  -- (no block of volume changes around this, as the game's path tool: a block opened while a preview is shown crashed the game about once in
  -- 250 fences in the tests)
  clh:SetPerformTerrainModificationsModifyVolumes(true)
  local b, n = api.undo.CanCommitPreview(pt), 0
  while b == nil and n < 300 do coroutine.yield() n = n + 1 b = api.undo.CanCommitPreview(pt) end
  if not b then
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return false, "approx=" .. tostring(bApprox) .. " can=" .. tostring(b)
  end
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  if tCheckpoint ~= false then api.undo.Checkpoint(tCheckpoint or {}) end   -- (false: the next message is part of the same step)
  return true
end
-- A hierarchy for a path, set up as the game's path tools set theirs (VolumeEditHelper.BeginPreview): the ground may be
-- edited under a path whatever stands there, and lakes are not looked at.
local function volHier()
  local clh = newHier()
  clh:BeginVolumeModificationsBlock()
  clh:SetPerformTerrainModificationsModifyVolumes(false)
  pcall(function() tGtPrev.SetTerrainEditOpCollisionFlags(gt, clh:GetTerrainEditOperation(), true, false, false, true, true, gt.CheckLakesMode_Off, false) end)
  return clh
end
-- what the sender's tool asked the ground to do under the path (flatten, fill, tunnel): asked here too
local function volTerrain(mo, s)
  local n = tonumber(s)
  if n == nil or mo == nil or type(prevSetTerAct) ~= "function" then return end
  local ok, err = pcall(prevSetTerAct, ed, mo, n)
  if not ok then L("path: terrain action " .. tostring(n) .. " -> " .. tostring(err)) end
end
-- PATH|start|end|flags|pathdata|options|controlpoints|border|terrain action
H.PATH = function(a)
  local vStart, vEnd = pv(a[2]), pv(a[3])
  local fl = decList(a[4])
  local clh = volHier()
  local mo = tVolPrev.CreateMoveObjectForVolumeSpline(vol, clh, TransformQ.FromOrPos(Quaternion.Identity, vStart), fl[1], fl[2], fl[3], fl[4])
  clh:SetErrorOnPathMergeUnchangedModifyVolumes(false)
  local d = decList(a[5])
  tVolPrev.SetSplinePathData(vol, mo, d[1], d[2], d[3], d[4], d[5], d[6], d[7], d[8])
  if a[8] and a[8] ~= "nil" and tVolPrev.SetSplineBorderData then
    local b = decList(a[8])
    tVolPrev.SetSplineBorderData(vol, mo, b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8])
  end
  if a[6] ~= "nil" then
    local o = decList(a[6])
    tVolPrev.SetSplineBuildingOptions(vol, mo, o[1], o[2], o[3], o[4], o[5], o[6])
  end
  for cp in (a[7] or ""):gmatch("[^;]+") do
    mo:SetTransform(TransformQ.FromOrPos(Quaternion.Identity, pv(cp)), {})
    tVolPrev.SetSplineControlPoint(vol, mo, pv(cp))
  end
  mo:SetTransform(TransformQ.FromOrPos(Quaternion.Identity, vEnd), {})
  volTerrain(mo, a[9])
  clh:EndVolumeModificationsBlock()
  clh:SetCashPos(vEnd)
  local ok, why = commitVol(clh, { sMode = "VolumeSplineMode", vStartPos = vStart, vEndPos = vEnd })
  return (ok and "OK" or "REFUSED") .. "|PATH|" .. tostring(why)
end
-- path chunk entities and volume ids differ between the games: both are found again from a position
local SPA, PIH = api.world.GetWorldAPIs().spatial, api.world.GetWorldAPIs().PlayerInteractionHandler
local function chunkAt(v)
  local best, bestD, next2
  for _, id in ipairs(SPA:CylinderQuery(v:PlusY(-1), v:PlusY(2), 0.6, SPA.Flag_Path, 0, 32) or {}) do
    local e = id
    for _ = 1, 6 do
      local okC, b = pcall(function() return vol:IsEditableChunk(e) end)
      if okC and b then break end
      local okP, par = pcall(function() if PIH:HasParentEntityID(e) then return PIH:GetParentID(e) end return TRF:GetParent(e) end)
      if not okP or par == nil or par == e then e = nil break end
      e = par
    end
    if e and e ~= best then
      local d = (TRF:CalculateWorldPosition(e) - v):Length()
      if not bestD or d < bestD then best, bestD, next2 = e, d, bestD elseif not next2 or d < next2 then next2 = d end
    end
  end
  return best, bestD, next2
end
-- The middle of a chunk is not at the very same place in every game (it depends on how the path was cut into pieces there): 0.46 m and
-- 1.32 m apart in a host's log. A piece a little further is taken when no other one could be meant.
HD.chunkNear = function(v)
  local id, d, d2 = chunkAt(v)
  if id and (d <= 0.3 or d <= 1 and (not d2 or d2 > d * 2 and d2 > 1)) then return id, d end
  return nil, d
end
MPZ.Coop.ChunkAt = chunkAt
MPZ.Coop.DecList, MPZ.Coop.Pv = decList, pv
-- DELCHUNK|x,y,z;x,y,z;...  positions of the demolished path chunks
H.DELCHUNK = function(a)
  local ids, seen = {}, {}
  for sPos in a[2]:gmatch("[^;]+") do
    local id, d = HD.chunkNear(pv(sPos))
    if not id then return "REFUSED|DELCHUNK|no chunk at " .. sPos .. " (nearest " .. tostring(d) .. ")" end
    if not seen[id] then seen[id] = true ids[#ids + 1] = id end
  end
  local clh = volHier()
  local comp = clh:CreateCompositeObject({})
  for _, id in ipairs(ids) do clh:AddVolumeChunkToCompositeObject(comp, id, false, false) end
  clh:EndVolumeModificationsBlock()
  comp:Destroy()
  local ok, why = commitVol(clh, {})
  return (ok and "OK" or "REFUSED") .. "|DELCHUNK|" .. #ids .. "|" .. tostring(why)
end
-- CHUNKS|place of each chunk;...|copy|movement (10 fields)|terrain action|"+" when parts of the same selection follow:
-- path chunks moved or copied with a selection. This game finds its own chunks at the same places, gives them to a composite
-- of its own, which stands at the origin, and gives that composite the movement.
H.CHUNKS = function(a)
  if not a[13] then return "REFUSED|CHUNKS|not understood" end
  if not HD.rigid(a, 4) then return "REFUSED|CHUNKS|movement" end
  local nAct
  if a[14] and a[14] ~= "" then
    nAct = math.tointeger(tonumber(a[14]))
    if not nAct or nAct < 0 or nAct > 32 then return "REFUSED|CHUNKS|terrain action" end
  end
  local ids, seen, n = {}, {}, 0
  for sPos in tostring(a[2]):gmatch("[^;]+") do
    n = n + 1
    if n > 300 then return "REFUSED|CHUNKS|too many" end
    local id, d = HD.chunkNear(HD.pt(sPos))
    if not id then return "REFUSED|CHUNKS|no chunk at " .. sPos:sub(1, 40) .. " (nearest " .. tostring(d) .. ")" end
    if not seen[id] then seen[id] = true ids[#ids + 1] = id end
  end
  if #ids == 0 then return "REFUSED|CHUNKS|nothing" end
  -- the parts of the same selection (as in PARTS): all of them known here, or nothing is done
  local tP, tMap = {}, {}
  if a[15] and a[15] ~= "" then
    for sItem in (a[15] .. "\30"):gmatch("(.-)\30") do
      local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
      if b[1] == "PLACE" and #b >= 13 and partName(b[3]) then tP[#tP + 1] = { a = b, n = 4 }
      elseif b[1] == "MOVE" and #b >= 12 and PL:GetPartResourceName(tonumber(b[2]) or 0) then tP[#tP + 1] = { a = b, n = 3 }
      else return "REFUSED|CHUNKS|a part of the selection is unknown here" end
      if #tP > 2000 then return "REFUSED|CHUNKS|too many parts" end
    end
  end
  acquire()   -- (the tool this player holds is put aside before anything is built)
  -- (the hierarchy of the tool that moves a selection: SingleFeatureUndoablePlacementModeBase.PreviewMove)
  local clh = newHier()
  clh:SetPerformTerrainModificationsModifyVolumes(false)
  pcall(function() tGtPrev.SetTerrainEditOpCollisionFlags(gt, clh:GetTerrainEditOperation(), true, false, false, true, true, gt.CheckLakesMode_WhenTerrainCollisionEnabled, false) end)
  if #tP > 0 then
    local tok = api.entity.CreateRequestCompletionToken()
    for _, x in ipairs(tP) do
      if x.n == 4 then x.c = clh:CreateNewPart(x.a[3], tok) else x.c = clh:EditExistingPart(tonumber(x.a[2]), 0, tok) end
    end
    wait(function() return api.entity.HaveRequestsCompleted(tok) end)
    local vPos
    for _, x in ipairs(tP) do
      local obj = clh:StartEditingPart_Scenery(x.c)
      partGround(obj, x.a)
      vPos = setXform(obj, x.a, x.n)
      if x.a[x.n + 11] and MPZ.PartSet then MPZ.PartSet.Apply(obj, x.a[x.n + 10], x.a[x.n + 11]) end
      if x.n == 4 then tMap[#tMap + 1] = { tonumber(x.a[2]), obj:GetPlacementPartID() } end
    end
    if vPos then clh:SetCashPos(vPos) end
  end
  local comp = clh:CreateCompositeObject({})
  clh:BeginVolumeModificationsBlock()
  for _, id in ipairs(ids) do clh:AddVolumeChunkToCompositeObject(comp, id, a[3] == "1", false) end
  if nAct then volTerrain(comp, nAct) end
  setXform(comp, a, 4)
  clh:EndVolumeModificationsBlock()
  local ok, why = commitVol(clh, #tP == 0 and {})
  if not ok then return "REFUSED|CHUNKS|" .. #ids .. "|" .. tostring(why) end
  if #tP == 0 then return "OK|CHUNKS|" .. #ids end
  postOps(clh)
  api.undo.Checkpoint({})
  -- (answered as PARTS: the sender learns from it the numbers the new parts have here)
  local r = {}
  for i, m in ipairs(tMap) do if m[1] then HD.theirs(nFrom, m[2], m[1]) end r[i] = tostring(m[1]) .. ":" .. tostring(m[2]) end
  return "OK|PARTS|" .. table.concat(r, ",")
end
-- DELVOL|x,y,z  point of the path the sender removed whole (right click with a path tool)
-- the path under a place: { volume, height }, or nil
HD.volUnder = function(x, y, z)
  local ok, nDist, nVol = pcall(tVolPrev.Raycast, vol, Vector3:new(x, y + 3, z), Vector3:new(0, -1, 0))
  if ok and nDist and nVol and vol:IsEditableVolume(nVol) then return nVol, y + 3 - nDist end
end
-- The place a player clicks to remove a path is often on its very edge: a hair further and the other games found no path there, kept
-- theirs, and nobody noticed. What is sent is a place well inside the same path: the middle of what was found of it around the click.
HD.volPoint = function(sHit, id)
  local ok, s = pcall(function()
    local v = HD.pt(sHit)
    local x, y, z = v:GetX(), v:GetY(), v:GetZ()
    local sx, sz, n = 0, 0, 0
    for i = -4, 4 do for j = -4, 4 do
      local nVol, h = HD.volUnder(x + i * 0.5, y, z + j * 0.5)
      if nVol == id and math.abs(h - y) < 0.8 then sx, sz, n = sx + i, sz + j, n + 1 end
    end end
    if n == 0 then return sHit end
    local mx, mz = x + sx / n * 0.5, z + sz / n * 0.5
    local nVol, h = HD.volUnder(mx, y, mz)
    if nVol ~= id or math.abs(h - y) >= 0.8 then return sHit end   -- (a bend: the middle is outside)
    return f9(mx) .. "," .. f9(h) .. "," .. f9(mz)
  end)
  return ok and s or sHit
end
C.volPoint = HD.volPoint
HD.volAt = function(v)
  local x, y, z = v:GetX(), v:GetY(), v:GetZ()
  local nVol = HD.volUnder(x, y, z)
  if nVol then return nVol end
  for _, r in ipairs({ 0.05, 0.2, 0.5 }) do   -- (somebody else's path is never that near without touching this one)
    for i = 0, 7 do
      local n, h = HD.volUnder(x + r * math.cos(i * math.pi / 4), y, z + r * math.sin(i * math.pi / 4))
      if n and math.abs(h - y) < 0.8 then return n end
    end
  end
end
H.DELVOL = function(a)
  local v = pv(a[2])
  local nVol = HD.volAt(v)
  if not nVol then return "REFUSED|DELVOL|no path under " .. a[2] end
  local clh = volHier()
  clh:RemoveVolume(nVol, false)
  clh:EndVolumeModificationsBlock()
  local ok, why = commitVol(clh, {})
  return (ok and "OK" or "REFUSED") .. "|DELVOL|" .. tostring(why)
end
-- OUTLINE|outline table|clip priority|grounded request|stamp min,max,init|px|...|scale
H.OUTLINE = function(a)
  local tOutline = deser(a[2], 1)
  local clh = volHier()
  local comp = clh:CreateCompositeObject({})
  clh:SetErrorOnPathMergeUnchangedModifyVolumes(false)
  local mo = tVolPrev.CreateMoveObjectForVolumeOutline(vol, comp, clh, tOutline, tonumber(a[3]), tonumber(a[4]), false)
  if a[5] ~= "nil" and mo ~= nil then
    local x, y, z = a[5]:match("([^,]+),([^,]+),([^,]+)")
    tVolPrev.SetStampInfoOnMoveObject(vol, mo, tonumber(x), tonumber(y), tonumber(z))
  end
  comp:DecayCompositeAlignmentType(comp.CompositeAlignmentType_Average)
  comp:SetCompositeOriginToOBBCentre()
  comp:AlignCompositeRotation()
  local vPos = setXform(mo or comp, a, 6)
  volTerrain(comp, a[16])
  clh:EndVolumeModificationsBlock()
  clh:SetCashPos(vPos)
  local ok, why = commitVol(clh, {})
  return (ok and "OK" or "REFUSED") .. "|OUTLINE|" .. tostring(why)
end
local function idle0() return not api.undo.IsBusy() and not api.undo.IsPreviewingChangeList() end
do
local tHandKinds, tHandVC = HD.tKinds, HD.tVC
-- What the paths look like around a few points ("x,y,z;x,y,z"): on a grid of vertical rays around each, the height of the path
-- that is hit and the name of its covering. Text: one item per ray, "." or "height!number of the name", then "#" and the names.
-- a point another game wrote: three numbers a zoo can hold, or an error
HD.pt = function(s)
  local x, y, z = tostring(s):match("^([^,]+),([^,]+),([^,]+)$")
  x, y, z = tonumber(x), tonumber(y), tonumber(z)
  if not (x and y and z) or x ~= x or y ~= y or z ~= z or math.abs(x) > 1e5 or math.abs(y) > 1e5 or math.abs(z) > 1e5 then error("not a point: " .. tostring(s):sub(1, 40), 0) end
  return Vector3:new(x, y, z)
end
-- what stands on a grid of 7 x 7 vertical rays around each point (14 points at most): the path (its height and its covering)
-- and the ground under it, which a change of path may have flattened, filled or dug
local function volSample(sPts)
  local t, nPts = {}, 0
  local vt = api.world.GetWorldAPIs().voxelterrain
  for sP in tostring(sPts):gmatch("[^;]+") do
    nPts = nPts + 1
    if nPts > 14 then error("too many points", 0) end
    local v = HD.pt(sP)
    for i = -3, 3 do for j = -3, 3 do
      local x, z = v:GetX() + i * 0.9 + 0.07, v:GetZ() + j * 0.9 + 0.07
      local c = { x = x, z = z }
      local okR, nD, nV = pcall(tVolPrev.Raycast, vol, Vector3:new(x, v:GetY() + 6, z), Vector3:new(0, -1, 0))
      if okR and nD and nV then
        local okN, sN = pcall(function() return tostring(vol:GetVolumeOutlineRenderName(nV)) end)
        c.y, c.s = v:GetY() + 6 - nD, okN and sN or "?"
      end
      local okG, id, d = pcall(function() return vt:RayCastAll(Vector3:new(x, v:GetY() + 200, z), Vector3:new(0, -1, 0), 1000) end)
      if okG and id then c.g = v:GetY() + 200 - (tonumber(tostring(d)) or 0) end
      t[#t + 1] = c
    end end
  end
  return t
end
-- one item for each ray: "." or "<height of the path>!<number of its covering>", then "@<height of the ground>"
HD.volPrint = function(sPts)
  local t, r, tNo, tNames = volSample(sPts), {}, {}, {}
  for i, x in ipairs(t) do
    if x.y then
      local sN = x.s:gsub("[|#, @]", "_")
      if not tNo[sN] then tNames[#tNames + 1] = sN tNo[sN] = #tNames end
      r[i] = string.format("%.2f!%d", x.y, tNo[sN])
    else r[i] = "." end
    if x.g then r[i] = r[i] .. string.format("@%.2f", x.g) end
  end
  return table.concat(r, " ") .. "#" .. table.concat(tNames, ",")
end
-- what to do after a commit whose result the others are to compare with theirs: a few frames later (the game has rebuilt
-- its paths), the picture of this game goes to them. No picture, no certainty: the zoo is shared.
-- The lakes of this game: where each is filled from and its level, sorted. Sent a few frames after a lake was cut or
-- joined: a game whose lakes came out otherwise says so, and the zoo is shared.
HD.lakes = function()
  local r = {}
  for _, id in pairs(gt:GetAllLakes() or {}) do
    local v = gt:GetLakeFillPoint(id)
    local okL, nL = pcall(gt.GetLakeSurfaceLevel, gt, id)
    local function d(x) return math.floor(x * 10 + 0.5) / 10 end   -- (never "-0.0")
    r[#r + 1] = string.format("%.1f,%.1f,%.1f,%.1f", d(v:GetX()), d(v:GetY()), d(v:GetZ()), d(okL and tonumber(nL) or 0))
    if #r > 400 then error("more than 400 lakes") end
  end
  table.sort(r)
  return table.concat(r, ";")
end
-- the lakes taken away first are those cut or joined ("S|a|" with "a", "J|a|b" with "a;b" sorted)
HD.lakeRemOk = function(sOp, sRem)
  local sK, s1, s2 = tostring(sOp):match("^(%a)|([^|]*)|([^|]*)$")
  if not sK or not sRem then return false end
  if sK == "S" then return s2 == "" and sRem == s1 end
  local t = { s1, s2 }
  table.sort(t)
  return sRem == t[1] .. ";" .. t[2]
end
HD.lakesLater = function()
  return function()
    MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
      local n = 0
      while (MPZ.Coop.bBusy or api.undo.IsBusy() or MPZ.bFrozen) and n < 900 do n = n + 1 if api.task.YieldFrame() or bStop then return end end
      for _ = 1, 4 do if api.task.YieldFrame() or bStop then return end end
      if MPZ.bFrozen then uncovered("a lake changed just before this player left for the hub") return end
      local okV, sV = pcall(HD.lakes)
      if okV then out("LPRINT|" .. sV)
      else L("lakes not described: " .. tostring(sV)) uncovered("lakes this game could not describe to the others") end
    end)
  end
end
HD.printLater = function(sPts)
  return function()
    MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
      -- (a commit asked while an action of another player was being applied is really made when that action ends)
      local n = 0
      while (MPZ.Coop.bBusy or api.undo.IsBusy() or MPZ.bFrozen or tUndoPrev.IsPreviewingChangeList()) and n < 900 do n = n + 1 if api.task.YieldFrame() or bStop then return end end
      for _ = 1, 4 do if api.task.YieldFrame() or bStop then return end end
      -- (a path in hand is seen by the rays as if it were laid: the others would be told of a path that is not there)
      if not MPZ.bFrozen and tUndoPrev.IsPreviewingChangeList() then L("paths not described, a tool is previewing: looked at later") if HD.touched then HD.touched("PATH|" .. sPts) end return end
      -- (in the planet hub the zoo is in the background, and the ground that would be read is the hub's)
      if MPZ.bFrozen then uncovered("a path changed just before this player left for the hub") return end
      local okV, sV = pcall(HD.volPrint, sPts)
      if okV then out("HPRINT|" .. sPts .. "|" .. sV)
      else L("paths not described: " .. tostring(sV)) uncovered("a path this game could not describe to the others") end
    end)
  end
end
-- the points around which a change of handles is checked: where the ray hit and where that went, or along the brush
HD.handPts = function(sDesc, sX)
  local sKind, sRest = sDesc:match("^([FB])%d+%^(.*)$")
  local t = {}
  if sKind == "F" then
    local sHit = sRest:match("^[^~]*~[^~]*~[^~]*~[^~]*~([^~]+)$")
    if not sHit or sHit == "z" then return nil end
    t[1] = sHit
    local x, y, z = sX:match("^([^|]+)|([^|]+)|([^|]+)")
    local v, d = HD.pt(sHit), Vector3:new(tonumber(x), tonumber(y), tonumber(z))   -- (the composite starts at the origin: its place is how far it went)
    if d:Length() > 0.5 then t[2] = v3(v + d) end
  else
    local all = {}
    for sCall in sRest:gmatch("[^%^]+") do all[#all + 1] = sCall:match("^[^~]*~[^~]*~([^~]+)~") end
    local nStep = math.max(1, (#all - 1) // 5)
    for i = 1, #all, nStep do if #t < 6 then t[#t + 1] = all[i] end end
  end
  return #t > 0 and table.concat(t, ";") or nil
end
MPZ.Coop.VolPrint, MPZ.Coop.HandPts = HD.volPrint, HD.handPts
local function handlesDo(a, sKind, nWant, sRest)
  local tSel, n = {}, 0
  local function int(s, lo, hi) local x = math.tointeger(tonumber(s)) return x and x >= lo and x <= hi and x or nil end
  if sKind == "F" then
    local sT, sF, sS, sD = sRest:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~")
    local nType, nFlags = int(sT, 0, 64), int(sF, 0, 15)
    if not nType or not nFlags or not tHandKinds[nType] then return "REFUSED|HANDLES|not a kind this game redoes" end
    local vS, vD = HD.pt(sS), HD.pt(sD)   -- (read before anything is locked: a text that is no point stops here)
    if vD:Length() < 0.001 then return "REFUSED|HANDLES|a ray without a direction" end
    local shape = vol:CreateDrawingShape()
    local dr = vol:AllocDrawingID(shape)
    vol:LockUpdateDrawing(shape) vol:EraseDrawing(shape, dr) vol:BeginDrawing(shape, dr)
    local okF, tH = pcall(tVolPrev.FindAndDrawControlHandles, vol, nType, nFlags, vS, vD, shape)
    vol:EndDrawing(shape, dr) vol:UnlockUpdateDrawing(shape)
    vol:EraseDrawing(shape, dr) vol:DestroyDrawingShape(shape)
    if not okF then error(tH, 0) end
    for _, h in pairs(type(tH) == "table" and tH or {}) do tSel[h] = true end
  else
    local k = 0
    for sCall in sRest:gmatch("[^%^]+") do
      local sT, sF, sP, sR, sH = sCall:match("^([^~]*)~([^~]*)~([^~]*)~([^~]*)~([^~]*)$")
      local nType, nFlags, nR, nH = int(sT, 0, 64), int(sF, 0, 15), tonumber(sR), tonumber(sH)
      k = k + 1
      if not nType or not nFlags or not tHandKinds[nType] or not nR or not nH or nR < 0 or nR > 64 or nH < 0 or nH > 64 or k > 120 then return "REFUSED|HANDLES|not a kind this game redoes" end
      tVolPrev.AppendBrushHandles(vol, nType, nFlags, HD.pt(sP), nR, nH, tSel)
    end
  end
  for _ in pairs(tSel) do n = n + 1 end
  if n ~= nWant or n == 0 then return "REFUSED|HANDLES|" .. n .. " handle(s) here, " .. tostring(nWant) .. " there" end
  local clh = volHier()
  local comp = clh:CreateCompositeObject({})
  tVolPrev.CreateMoveObjectsForControlHandles(vol, comp, clh, tSel)
  volTerrain(comp, a[14])
  local sX = table.concat(a, "|", 4, 13)
  if xform(comp) ~= sX then
    setXform(comp, a, 4)
    volTerrain(comp, a[14])
  end
  clh:EndVolumeModificationsBlock()
  local ok, why = commitVol(clh, {})
  return (ok and "OK" or "REFUSED") .. "|HANDLES|" .. tostring(why)
end
-- HANDLES|F<n>^type~flags~ray start~ray direction~hit, or B<n>^type~flags~place~radius~height^...|settings|transform of the
-- composite (10 fields)|terrain action: a path that exists, changed with one of the path editing tools
H.HANDLES = function(a)
  local sKind, sN, sRest = tostring(a[2]):match("^([FB])(%d+)%^(.*)$")
  if not sKind or not a[14] then return "REFUSED|HANDLES|not understood" end
  -- (what the ground is asked to do, and the movement: numbers the game's tools can give)
  local nAct = a[14] == "nil" and 0 or math.tointeger(tonumber(a[14]))
  if not nAct or nAct < 0 or nAct > 32 then return "REFUSED|HANDLES|terrain action" end
  if not HD.rigid(a, 4, true) then return "REFUSED|HANDLES|movement" end
  acquire() wait(idle0)
  -- the sender's settings for this change (yes or no, or a number a slider of the tool can give); each one is given back
  -- afterwards unless the player here changed it meanwhile. One that cannot be set: the change is not made here.
  local tBack, sBad = {}, nil
  for k, sV in tostring(a[3]):gmatch("([%a]+)=([^;]*)") do
    for _, kOk in ipairs(tHandVC) do if k == kOk and not sBad then
      local okS, err = pcall(function()
        if not sV:match("^b[01]$") and not sV:match("^[ni]%-?%d[%d%.]*$") and not sV:match("^[ni]%-?%d[%d%.]*e[%+%-]?%d+$") then error("value", 0) end
        local new, old = dec(sV), vol["GetVC" .. k](vol)
        if type(new) ~= type(old) or (type(new) == "number" and (new ~= new or math.abs(new) > 1000)) then error("value", 0) end
        if new ~= old then vol["SetVC" .. k](vol, new) tBack[k] = { old = old, new = new } end
      end)
      if not okS then sBad = k .. ": " .. tostring(err) end
    end end
  end
  local ok, r = true, nil
  if not sBad then ok, r = pcall(handlesDo, a, sKind, tonumber(sN), sRest) end
  for k, x in pairs(tBack) do pcall(function() if vol["GetVC" .. k](vol) == x.new then vol["SetVC" .. k](vol, x.old) end end) end
  if sBad then return "REFUSED|HANDLES|setting " .. sBad:sub(1, 60) end
  if not ok then error(r, 0) end
  return r
end
-- HPRINT|points|what the sender's paths look like around them, once its change was made: compared with this game's
-- SAMEQ|number|points|picture: the host asks, once nobody builds any more, whether the paths and the ground look the same there (driftsync.lua)
H.SAMEQ = function(a)
  local r = H.HPRINT({ "HPRINT", a[3], a[4] })
  return "OK|SAMEQ|" .. tostring(a[2]) .. "|" .. (r:sub(1, 3) == "OK|" and "SAME" or "OTHER") .. "|" .. r:gsub("|", " ")
end
H.HPRINT = function(a)
  local sItems, sNames = tostring(a[3]):match("^(.-)#(.*)$")
  if not sItems or #tostring(a[2]) > 1000 then return "REFUSED|HPRINT|not understood" end
  -- (the tool this player holds is put aside first, as for every action: waiting for it to end would stop everything behind)
  acquire() wait(idle0)
  for _ = 1, 4 do coroutine.yield() end
  local tNames = {} for s in sNames:gmatch("[^,]+") do tNames[#tNames + 1] = s end
  local mine, i, nBad, nAll, sEx, nSmall = volSample(a[2]), 0, 0, 0, nil, 0
  for sItem in sItems:gmatch("%S+") do
    i = i + 1
    local m = mine[i] or {}
    local sP, sG = sItem:match("^([^@]*)@?(.*)$")
    local sY, sNo = sP:match("^([^!]+)!(%d+)$")
    nAll = nAll + 1
    local bBad
    if sP == "." then bBad = m.y ~= nil
    else bBad = not m.y or not sY or math.abs(m.y - (tonumber(sY) or 1e9)) > 0.15 or (m.s:gsub("[|#, @]", "_")) ~= tNames[tonumber(sNo)] end
    -- The ground: only a hole or a hill is worth loading a zoo. A blueprint that levels the ground under it left it a little higher or lower at
    -- 17 points of 392, and that player loaded the whole zoo for it while nobody was building (a log of 26/12/2026).
    local nG = sG ~= "" and m.g and math.abs(m.g - (tonumber(sG) or 1e9)) or 0
    if not bBad and nG > 0.25 then if nG > 1.5 then bBad = true else nSmall = nSmall + 1 end end
    if bBad or nG > 0.25 then
      if bBad then nBad = nBad + 1 end
      if nBad + nSmall <= 4 and m.x then sEx = (sEx or "") .. string.format(" [%.1f %.1f: %s there, %s here]", m.x, m.z, sItem, (m.y and string.format("%.2f", m.y) or ".") .. (m.g and string.format("@%.2f", m.g) or "")) end
    end
  end
  if i ~= #mine then return "REFUSED|HPRINT|" .. i .. " points there, " .. #mine .. " here" end
  -- (a ray that falls on the very edge of a path may hit in one game and miss in the other)
  if nBad > math.max(2, nAll // 25) then return "REFUSED|HPRINT|" .. nBad .. " of " .. nAll .. " points differ" .. (sEx or "") end
  return "OK|HPRINT|" .. nBad .. " of " .. nAll .. (nSmall > math.max(2, nAll // 25) and ", ground a little different at " .. nSmall .. (sEx or "") or "")
end
end
-- TERRAIN|collisionflags|function|args
-- the lake of this game whose filling point is the one another game gives
local function lakeNear(s)
  if not s or s == "?" then return nil end
  local v = pv(s)
  local best, nBest
  for _, id in pairs(gt:GetAllLakes() or {}) do
    local ok, q = pcall(gt.GetLakeFillPoint, gt, id)
    if ok and q then
      local dx, dy, dz = q:GetX() - v:GetX(), q:GetY() - v:GetY(), q:GetZ() - v:GetZ()
      local d = dx * dx + dy * dy + dz * dz
      if not nBest or d < nBest then best, nBest = id, d end
    end
  end
  if nBest and nBest < 9 then return best end
  local ok, t = pcall(gt.FindLakesWithSphereCheck, gt, v, 1)
  return ok and t and t[1] or nil
end
-- packages of the terrain tool, made here as the sender made its own; kept until the stroke ends
local tPkgMade, tTrk, bAutoPaint = {}, {}, false
local tPkgFn = { CreateCompoundAutoPaintPackage = true, CreateTriPlanarBrushPackage = true, CreateHeightStampPackage = true }
pkgFor = function(s)
  if tPkgMade[s] then return tPkgMade[s] end
  local t = {} for x in (s .. "^"):gmatch("(.-)%^") do t[#t + 1] = x end
  local f = tPkgFn[t[1]] and tGtPrev[t[1]]
  if not f then return nil end
  local ok, p = pcall(f, gt, table.unpack(t, 2))
  if ok and p ~= nil then tPkgMade[s] = p return p end
  L("terrain package " .. s .. " -> " .. tostring(p))
  return nil
end
local function strokeEnd()
  for s, p in pairs(tPkgMade) do pcall(function() p:ReleaseContents() end) tPkgMade[s] = nil end
  for id, o in pairs(tTrk) do pcall(function() o:ReleaseContents() end) tTrk[id] = nil end
  if nTerOpen > 0 then nTerOpen = 0 prevCheckpoint({}) return true end
  return false
end
MPZ.Coop.StrokeEnd = strokeEnd
H.CKPT = function() acquire() wait(idle0) strokeEnd() return "OK|CKPT" end
-- A slow PC needs as long to make the edits of another player's brush stroke as to make its own (90 ms each on the second PC
-- of the tests, 30 ms on the first): a long stroke was finished seconds later there. What takes that time is the change
-- (preview, wait, commit), not the brush: the edits of one player that already wait here are put in one change, eight at most.
-- The ground comes out the same, to the centimetre (tried with the brushes that dig, smooth, flatten and terrace, 25/12/2026).
-- Never held back: as soon as nothing more waits, or something else comes, the change is made (see the pump). The answers
-- go once it is made. Brushes tied to a lake are left out: their lake may change at each edit.
HD.nBatMax = 8
HD.tPlus = {}   -- for each player: the messages of an edit whose last one is still to come
HD.terPlain = function(a) return (a[6] or "") == "" and (a[7] or "") == "" end
HD.batGoes = function(ba, s, k)
  if not s or k ~= ba.k or #ba.tA >= HD.nBatMax or s:sub(1, 8) ~= "TERRAIN|" then return false end
  local a = {}
  for part in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = part end
  if a[2] ~= ba.sFlags or not HD.terPlain(a) then return false end
  for _, x in ipairs(HD.tPlus[k] or {}) do if x[2] ~= ba.sFlags or not HD.terPlain(x) then return false end end
  return true
end
HD.terCommit = function(h, nEdits)
  local cl = h:GetFullUndoChangeList()
  acquire()
  local wt, pt = prevPreview(cl)
  while wt == nil or pt == nil do coroutine.yield() wt, pt = prevPreview(cl) end
  wait(function() return api.undo.IsOperationComplete(wt) end)
  local b, n = api.undo.CanCommitPreview(pt), 0
  while b == nil and n < 300 do coroutine.yield() n = n + 1 b = api.undo.CanCommitPreview(pt) end
  if not b then
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return "REFUSED|TERRAIN|" .. tostring(b)
  end
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  nTerOpen = nTerOpen + 1   -- (the step for undo is marked when the sender marks its own: CKPT)
  tStats.nTer = (tStats.nTer or 0) + nEdits
  tStats.nTerChanges = (tStats.nTerChanges or 0) + 1
  return "OK|TERRAIN"
end
-- one brush put in the change being prepared; what stops it is returned
HD.terAdd = function(a, h, bNew)
  local cl, op = h:GetFullUndoChangeList(), h:GetTerrainEditOperation()
  if bNew then
    gt:SetTerrainEditOpGridRenderingEnabled(op, false)
    if a[2] ~= "" then
      local f, n = decList(a[2])
      tGtPrev.SetTerrainEditOpCollisionFlags(gt, op, table.unpack(f, 1, n))
    end
  end
  local p, np = decList(a[4])
  for i = 1, np do
    for _, q in pairs(tPkgMade) do
      if q == p[i] then
        local n = 0
        while q:AdvanceLoading() and n < 1200 do coroutine.yield() n = n + 1 end
        if not q:IsReady() then return "REFUSED|TERRAIN|package not loaded" end
      end
    end
  end
  if bNew and a[7] and a[7] ~= "" then
    local id = lakeNear(a[7])
    if not id then return "REFUSED|TERRAIN|no lake at " .. a[7] end
    tGtPrev.SetTerrainEditOpAssociatedLake(gt, op, id)
  end
  if a[6] and a[6] ~= "" then
    local sI, sAt, sT = a[6]:match("^(%d):([^:]*):?(.*)$")
    local id = lakeNear(sAt)
    if not id then return "REFUSED|TERRAIN|no lake at " .. tostring(sAt) end
    p[tonumber(sI)] = id
    if sT == "T" then
      if not tTrk[id] then local okT, o = pcall(gt.CreatePinchPointTracker, gt, id) tTrk[id] = okT and o or nil end
      p[1] = tTrk[id]
    end
  end
  tGtPrev[a[3]](gt, a[5] == "h" and h or a[5] == "o" and op or cl, table.unpack(p, 1, np))
end
H.TERRAIN = function(a)
  if not tBrushSet[a[3]] or not tGtPrev[a[3]] then return "REFUSED|TERRAIN|unknown brush " .. tostring(a[3]) end
  if not bAutoPaint then
    -- what the terrain tool sets when it opens: the paint a brush leaves follows it (never opened here, it would differ)
    bAutoPaint = true
    local okA, errA = pcall(function() require("Editors.Terrain.TerrainEditMode").ConfigureAutoPaint(gt) end)
    if not okA then L("terrain: auto paint settings -> " .. tostring(errA)) end
  end
  -- (an edit of several brushes, one that shapes then one that paints: kept until its last message, "+" says that more follows)
  if a[8] == "+" then
    local t = HD.tPlus[nFrom] or {}
    HD.tPlus[nFrom] = t
    if #t >= 20 then return "REFUSED|TERRAIN|too many brushes" end
    t[#t + 1] = a
    return "OK|TERRAIN"
  end
  a.tBefore = a.tBefore or HD.tPlus[nFrom] or {}   -- (kept when it is tried again; forward() sends them on before this one)
  HD.tPlus[nFrom] = nil
  local bPlain = HD.terPlain(a)
  for _, x in ipairs(a.tBefore) do bPlain = bPlain and HD.terPlain(x) and x[2] == a[2] end
  local ba = bPlain and HD.tBat or nil
  if HD.tBat and not ba then return "REFUSED|TERRAIN|out of order" end   -- (never: the pump makes what waits first)
  local h = ba and ba.h or prevCreateTer(ed)
  local bNew = ba == nil
  for _, x in ipairs(a.tBefore) do
    local r = HD.terAdd(x, h, bNew)
    if r then return r end
    bNew = false
  end
  local r = HD.terAdd(a, h, bNew)
  if r then return r end
  -- (a.bBat: this message came through the pump, which makes the change once nothing more of this stroke waits)
  if a.bBat and bPlain and not MPZ.bNoTerBatch then
    ba = ba or { h = h, k = nFrom, sFlags = a[2], tA = {} }
    ba.tA[#ba.tA + 1] = a
    HD.tBat = ba
    return "HOLD"
  end
  return HD.terCommit(h, 1)
end
-- STAMP|shape or height|package of a height stamp|arguments|terrain flags|transform (10 fields)
local function stampDo(a, st)
  local clh = newHier()
  clh:SetPerformTerrainModificationsModifyVolumes(false)
  if a[5] ~= "" then
    local f, n = decList(a[5])
    tGtPrev.SetTerrainEditOpCollisionFlags(gt, clh:GetTerrainEditOperation(), table.unpack(f, 1, n))
  end
  local p, np = decList(a[4])
  local mo, pvw
  if a[2] == "shape" then
    mo = clh:CreateTerrainShapeStamp(table.unpack(p, 1, np))
  else
    if not tGtPrev.CreateMoveObjectHeightStamp then return "REFUSED|STAMP|no height stamps" end
    local pkg = pkgFor(a[3])
    if not pkg then return "REFUSED|STAMP|no package " .. tostring(a[3]) end
    local n = 0
    while pkg:AdvanceLoading() and n < 1200 do coroutine.yield() n = n + 1 end
    if not pkg:IsReady() then strokeEnd() return "REFUSED|STAMP|package not loaded" end
    pvw = gt:CreateHeightStampEditPreview(api.world.GetWorldAPIs().voxelterrain:GetPrimaryVoxelTerrainEntityID())
    st.pvw = pvw
    mo = tGtPrev.CreateMoveObjectHeightStamp(gt, clh, pkg, pvw, table.unpack(p, 1, np))
  end
  local function over(s)
    st.pvw = nil
    if pvw then pcall(function() pvw:ReleaseContents() end) end
    strokeEnd()   -- (lets the package go)
    return s
  end
  if mo == nil then return over("REFUSED|STAMP|no stamp made") end
  -- as for a blueprint (the same base tool): previewed where it is made, moved, then the ground is allowed to change
  local cl = clh:GetFullUndoChangeList()
  local wt, pt = prevPreview(cl)
  local nP = 0
  while (wt == nil or pt == nil) and nP < 600 do coroutine.yield() nP = nP + 1 wt, pt = prevPreview(cl) end
  if pt == nil then return over("REFUSED|STAMP|no preview") end
  st.pt = pt
  wait(function() return api.undo.IsOperationComplete(wt) end)
  clh:BeginVolumeModificationsBlock()
  local vPos = setXform(mo, a, 6)
  clh:SetCashPos(vPos)
  clh:EndVolumeModificationsBlock()
  for _ = 1, 30 do coroutine.yield() end
  clh:BeginVolumeModificationsBlock()
  clh:SetPerformTerrainModificationsModifyVolumes(true)
  if a[2] ~= "shape" then
    -- what the relief tool does when the player clicks (TerrainHeightStampMode.OnTryCommitCheck)
    local k = 0
    while gt:AreMoveObjectTerrainEditOpsBusy(mo) and k < 1200 do coroutine.yield() k = k + 1 end
    gt:BuildLakeHighLevelChangeListsForMoveObject(mo)
    local tok = gt:BuildVoxelChangeListsForMoveObject(mo)
    k = 0
    while tok ~= nil and not api.undo.IsOperationComplete(tok) and k < 1200 do coroutine.yield() k = k + 1 end
  end
  clh:EndVolumeModificationsBlock()
  local b, n = tUndoPrev.CanCommitPreview(pt), 0
  while b == nil and n < 300 do coroutine.yield() n = n + 1 b = tUndoPrev.CanCommitPreview(pt) end
  if not b then
    st.pt = nil
    wt = tUndoPrev.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return over("REFUSED|STAMP|" .. tostring(b))
  end
  st.pt = nil
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  postOps(clh)
  prevCheckpoint({ sMode = a[2] == "shape" and "TerrainShapeStampMode" or "TerrainHeightStampMode" })
  return over("OK|STAMP")
end
H.STAMP = function(a)
  acquire() wait(idle0) strokeEnd()
  local st = {}
  local ok, r = pcall(stampDo, a, st)
  if not ok then   -- nothing is left open: a preview that stays would stop everything that comes after
    if st.pt then pcall(function() local wt = tUndoPrev.CancelPreview(st.pt) wait(function() return api.undo.IsOperationComplete(wt) end) end) end
    if st.pvw then pcall(function() st.pvw:ReleaseContents() end) end
    strokeEnd()
    error(r, 0)
  end
  return r
end
-- LAKEOP|flags of the edit|S or J|where the lake is filled|where the other is|brush|its arguments|...
-- (a lake is named by where it is filled: within a metre here, or nothing is done)
HD.lakeExact = function(s)
  if not s or s == "" or s == "?" then return nil end
  local v = HD.pt(s)
  local best, nBest
  for _, id in pairs(gt:GetAllLakes() or {}) do
    local ok, q = pcall(gt.GetLakeFillPoint, gt, id)
    if ok and q then
      local d = (q:GetX() - v:GetX()) ^ 2 + (q:GetY() - v:GetY()) ^ 2 + (q:GetZ() - v:GetZ()) ^ 2
      if not nBest or d < nBest then best, nBest = id, d end
    end
  end
  return nBest and nBest < 1 and best or nil
end
H.LAKEOP = function(a)
  local bSplit, sName = a[3] == "S", a[6]
  if not ((bSplit and sName == "AddCloseLakePinchPointToChangeList") or (a[3] == "J" and sName == "AddOpenLakeJoinToChangeList")) then return "REFUSED|LAKEOP|not understood" end
  local fnOp = HD.tLakePrev[bSplit and "CreateLakeSplitHighLevelChangeList" or "CreateLakeJoinHighLevelChangeList"]
  local fnFirst, fnLast = tGtPrev.AddLakeGenericOperationToInitialCompositeOperation, tGtPrev.AddLakeGenericOperationToLastCompositeOperation
  if not fnOp or not fnFirst or not fnLast or not tGtPrev[sName] or a[8] ~= "h" then return "REFUSED|LAKEOP|not in this game" end
  -- (points and flags only: nothing else is made from this message)
  if tostring(a[7]):find("[^v%d%.,~%-e+]") or tostring(a[2]):find("[^binz%d~%-l%.e+]") then return "REFUSED|LAKEOP|arguments" end
  local p, np = decList(tostring(a[7]))
  if np ~= (bSplit and 1 or 2) then return "REFUSED|LAKEOP|arguments" end
  for i = 1, np do
    if type(p[i]) ~= "vector3" then return "REFUSED|LAKEOP|arguments" end
    for _, x in ipairs({ p[i]:GetX(), p[i]:GetY(), p[i]:GetZ() }) do if x ~= x or math.abs(x) > 1e5 then return "REFUSED|LAKEOP|arguments" end end
  end
  local f, nf
  if a[2] ~= "" and a[2] ~= "nil" then
    f, nf = decList(a[2])
    if nf > 12 then return "REFUSED|LAKEOP|flags" end
    for i = 1, nf do if type(f[i]) ~= "boolean" and type(f[i]) ~= "number" then return "REFUSED|LAKEOP|flags" end end
  end
  acquire() wait(idle0) strokeEnd()
  local st = {}
  local okD, r = pcall(HD.lakeOpDo, a, st, bSplit, fnOp, fnFirst, fnLast, sName, p, np, f, nf)
  if not okD then   -- nothing is left open: a preview that stays would stop everything that comes after
    if st.pt then pcall(function() local wt = tUndoPrev.CancelPreview(st.pt) wait(function() return api.undo.IsOperationComplete(wt) end) end) end
    error(r, 0)
  end
  return r
end
HD.lakeOpDo = function(a, st, bSplit, fnOp, fnFirst, fnLast, sName, p, np, f, nf)
  -- (looked for once nothing else is being made here)
  local n1 = HD.lakeExact(a[4])
  local n2 = not bSplit and HD.lakeExact(a[5]) or nil
  if not n1 or (not bSplit and (not n2 or n2 == n1)) then return "REFUSED|LAKEOP|no lake at " .. tostring(a[4]):sub(1, 40) .. (bSplit and "" or (" or " .. tostring(a[5]):sub(1, 40))) end
  local rem = gt:CreateLakeRemoveHighLevelChangeList(bSplit and n1 or { n1, n2 })
  local op
  if bSplit then op = fnOp(gt, n1) else op = fnOp(gt, n1, n2) end
  if rem == nil or op == nil then return "REFUSED|LAKEOP|no change list" end
  local h = prevCreateTer(ed)
  local teo = h:GetTerrainEditOperation()
  gt:SetTerrainEditOpGridRenderingEnabled(teo, false)
  if f then tGtPrev.SetTerrainEditOpCollisionFlags(gt, teo, table.unpack(f, 1, nf)) end
  fnFirst(gt, h, rem)
  tGtPrev[sName](gt, h, table.unpack(p, 1, np))
  fnLast(gt, h, op)
  local cl = h:GetFullUndoChangeList()
  local wt, pt = prevPreview(cl)
  local n = 0
  while (wt == nil or pt == nil) and n < 600 do coroutine.yield() n = n + 1 wt, pt = prevPreview(cl) end
  if pt == nil then return "REFUSED|LAKEOP|no preview" end
  st.pt = pt
  wait(function() return api.undo.IsOperationComplete(wt) end)
  local b = api.undo.CanCommitPreview(pt)
  n = 0
  while b == nil and n < 300 do coroutine.yield() n = n + 1 b = api.undo.CanCommitPreview(pt) end
  if not b then
    st.pt = nil
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return "REFUSED|LAKEOP|" .. tostring(b)
  end
  st.pt = nil
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  api.undo.Checkpoint({ sMode = "TerrainEditMode" })
  return "OK|LAKEOP"
end
-- LPRINT|the lakes of the sender (HD.lakes)
H.LPRINT = function(a)
  if #tostring(a[2]) > 20000 then return "REFUSED|LPRINT|too long" end
  acquire() wait(idle0)
  for _ = 1, 4 do coroutine.yield() end
  wait(idle0)
  local sMine = HD.lakes()
  if sMine == tostring(a[2] or "") then return "OK|LPRINT" end
  return "REFUSED|LPRINT|the lakes are not the same here"
end
-- LAKE|add|arguments of PreviewLakeAddition|auto paint      LAKE|del|filling point of each lake;...
-- LAKE|mod|what changes|filling point of each lake;...
H.LAKE = function(a)
  if not tGtPrev.PreviewLakeAddition then return "REFUSED|LAKE|no water tool" end
  acquire() wait(idle0) strokeEnd()
  local cl
  if a[2] == "add" then
    local p, np = decList(a[3])
    -- a lake the local water tool was showing is not given back to it: it was worked out from the preview taken here (the
    -- tool makes it again when it moves)
    if tLoc and tLoc.cl and tLake[tLoc.cl] and tLake[tLoc.cl]:sub(1, 8) == "LAKE|add" then tLoc.bDropped = true end
    bLakeRemote = true
    local ptL
    local okL, r = pcall(function()
      -- one lake preview for the whole game: the one of the local water tool is dropped (the tool makes it again when it moves)
      tGtPrev.ResetPreviewLakeAddition(gt)
      tGtPrev.PreviewLakeAddition(gt, table.unpack(p, 1, np))
      local n = 0
      local fDone, fTheory = tGtPrev.IsPreviewLakeAdditionDone or gt.IsPreviewLakeAdditionDone, tGtPrev.IsPreviewLakeAdditionCommitableInTheory or gt.IsPreviewLakeAdditionCommitableInTheory
      while not fDone(gt) and n < 1800 do coroutine.yield() n = n + 1 end
      if not fDone(gt) or not fTheory(gt) then return "REFUSED|LAKE|no water can be put there (" .. n .. " frames)" end
      cl = tGtPrev.CreateLakeAddOperationFromLakePreview(gt, a[4] == "1")
      if cl == nil then return "REFUSED|LAKE|no change list" end
      local wt, pt = prevPreview(cl)
      n = 0
      while (wt == nil or pt == nil) and n < 600 do coroutine.yield() n = n + 1 wt, pt = prevPreview(cl) end
      if pt == nil then return "REFUSED|LAKE|no preview" end
      ptL = pt
      wait(function() return api.undo.IsOperationComplete(wt) end)
      local b = tUndoPrev.CanCommitPreview(pt)
      n = 0
      while b == nil and n < 300 do coroutine.yield() n = n + 1 b = tUndoPrev.CanCommitPreview(pt) end
      if not b or not (tGtPrev.IsPreviewLakeAdditionCommitableInPractice or gt.IsPreviewLakeAdditionCommitableInPractice)(gt) then
        ptL = nil
        wt = tUndoPrev.CancelPreview(pt)
        wait(function() return api.undo.IsOperationComplete(wt) end)
        return "REFUSED|LAKE|" .. tostring(b)
      end
      ptL = nil
      wt = prevCommit(pt)
      wait(function() return api.undo.IsOperationComplete(wt) end)
      return "OK|LAKE"
    end)
    if not okL and ptL then pcall(function() local wt = tUndoPrev.CancelPreview(ptL) wait(function() return api.undo.IsOperationComplete(wt) end) end) end
    pcall(tGtPrev.ResetPreviewLakeAddition, gt)
    bLakeRemote = false
    -- (a lake a local tool asked meanwhile, when a brush cut a lake in two: asked now, the tool is waiting for it)
    if tLakeLater then local t = tLakeLater tLakeLater = nil pcall(tGtPrev.PreviewLakeAddition, table.unpack(t, 1, t.n)) end
    if not okL then error(r, 0) end
    if r ~= "OK|LAKE" then return r end
  else
    local bMod = a[2] == "mod"
    if bMod and not tGtPrev.CreateLakeModifyOperation then return "REFUSED|LAKE|no lake panel" end
    local tSet = bMod and dec(a[3]) or nil
    for sAt in (tostring(a[bMod and 4 or 3]) .. ";"):gmatch("(.-);") do
      local id = lakeNear(sAt)
      if not id then return "REFUSED|LAKE|no lake at " .. sAt end
      if bMod then cl = tGtPrev.CreateLakeModifyOperation(gt, id, tSet, cl)
      elseif not cl then cl = tGtPrev.CreateLakeRemoveOperation(gt, id)
      else tGtPrev.AddLakeRemoveToChangeList(gt, cl, id) end
      if cl == nil then return "REFUSED|LAKE|no change list" end
    end
    if cl == nil then return "REFUSED|LAKE|no lake named" end
    local wt, pt = prevPreview(cl)
    local n = 0
    while (wt == nil or pt == nil) and n < 600 do coroutine.yield() n = n + 1 wt, pt = prevPreview(cl) end
    if pt == nil then return "REFUSED|LAKE|no preview" end
    wait(function() return api.undo.IsOperationComplete(wt) end)
    local b = tUndoPrev.CanCommitPreview(pt)
    n = 0
    while b == nil and n < 300 do coroutine.yield() n = n + 1 b = tUndoPrev.CanCommitPreview(pt) end
    if not b then
      wt = tUndoPrev.CancelPreview(pt)
      wait(function() return api.undo.IsOperationComplete(wt) end)
      return "REFUSED|LAKE|" .. tostring(b)
    end
    wt = prevCommit(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
  end
  prevCheckpoint({})
  return "OK|LAKE"
end
-- BARRIER|added posts|added panels|removed post ids|removed panel ids   (ids are the sender's entity ids)
local hb = api.world.GetWorldAPIs().habitatboundary
MPZ.Coop.tBoundaryMap = MPZ.Coop.tBoundaryMap or {}
MPZ.Coop.tFences = {}   -- entity ids of the posts and panels made in this session, in this game
-- A fence that closes no habitat belongs to none, and the game lists fences by habitat only: once the zoo was loaded again, nobody found the
-- posts of an unfinished fence any more, and every panel added to it was refused ("no fence at", in a loop: each refusal sent the zoo
-- again). They are looked for around their place, with what the game's own spatial search calls a boundary, when it has such a thing.
HD.fenceSeek = function(v)
  if HD.nFenceFlags == nil then
    HD.nFenceFlags = 0
    local t, seen = {}, {}
    local function read(x) if type(x) == "table" then for k, n in pairs(x) do if type(k) == "string" and k:sub(1, 5) == "Flag_" and math.type(n) == "integer" and not seen[k] then
      seen[k] = true t[#t + 1] = k
      if k:find("Boundary") or k:find("Barrier") or k:find("Fence") then HD.nFenceFlags = HD.nFenceFlags | n end
    end end end end
    pcall(function() read(SPA) local mt = getmetatable(SPA) read(mt) if type(mt) == "table" then read(rawget(mt, "__index")) end end)
    -- (the game's own fence tool names it; the search above does not list it)
    pcall(function() HD.nFenceFlags = HD.nFenceFlags | SPA.Flag_HabitatBoundary end)
    table.sort(t)
    L("spatial search: " .. table.concat(t, ",") .. " -> " .. HD.nFenceFlags)
  end
  if HD.nFenceFlags == 0 or not v then return 0 end
  local n = 0
  pcall(function()
    for _, e in ipairs(SPA:CylinderQuery(v:PlusY(-1), v:PlusY(2), 0.6, HD.nFenceFlags, 0, 32) or {}) do
      local ok, bHit = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
      if ok and bHit and not MPZ.Coop.tFences[e] then MPZ.Coop.tFences[e] = e n = n + 1 end
    end
  end)
  return n
end
-- FSEED|id,id,...   from the host, to a game that loads its zoo: the fences made since the session began. Whether a loaded zoo
-- keeps those numbers is not certain (setsync.lua saw objects that did not), so each one is only a place to look: it is kept if it is a fence
-- here, and a fence is only ever used when it stands where the message says.
MPZ.Coop.SendFences = function(k)
  local t = {}
  for e in pairs(MPZ.Coop.tFences) do if #t < 4000 then t[#t + 1] = tostring(e) end end
  if #t > 0 then N.send_to(k, "FSEED|" .. table.concat(t, ",")) end
end
H.FSEED = function(a)
  if not MPZ.sCoopPeer then return "REFUSED|FSEED|host" end
  local n = 0
  for s in tostring(a[2]):gmatch("%d+") do
    local e = math.tointeger(tonumber(s))
    local ok, bHit = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
    if ok and bHit then MPZ.Coop.tFences[e] = e n = n + 1 end
  end
  return "OK|FSEED|" .. n
end
local tBMap = MPZ.Coop.tBoundaryMap
local function fenceAt(v, w) return v and w and math.abs(v:GetX() - w:GetX()) < 0.05 and math.abs(v:GetY() - w:GetY()) < 0.05 and math.abs(v:GetZ() - w:GetZ()) < 0.05 end
local function allFences()
  local tAll, tSeen = {}, {}
  local function add(o)
    local okD, d = pcall(function() return o:GetAllData() end)
    if okD and type(d) == "table" and d.nEntityID and not tSeen[d.nEntityID] then tSeen[d.nEntityID] = true tAll[#tAll + 1] = { o = o, d = d } return true end
  end
  local function addSelection(t) for _, x in pairs(type(t) == "table" and t or {}) do if type(x) == "table" then for o in pairs(x) do if type(o) ~= "number" and type(o) ~= "string" then add(o) end end end end end
  local WA = api.world.GetWorldAPIs()
  for _, h in ipairs(WA.habitat:GetHabitats() or {}) do pcall(function() addSelection(hb:GetBoundaryObjectsForHabitat(WA.habitat:GetHabitatIDFromEntityID(h))) end) end
  for _, e in pairs(MPZ.Coop.tFences) do
    local okE, bHit, oPanel, oPost = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
    if okE and bHit and add(oPost or oPanel) then pcall(function() addSelection(hb:GetAllConnectedBoundaryObjects(oPost or oPanel)) end) end
  end
  return tAll
end
MPZ.Coop.FencePanel = function(a, b)   -- the panel between these two places, { x, y, z } each
  local V = require("Vector3")
  local vA, vB = V:new(a[1], a[2], a[3]), V:new(b[1], b[2], b[3])
  for _, x in ipairs(allFences()) do
    local p, q = x.d.vBasePosStart, x.d.vBasePosEnd
    if p and (fenceAt(p, vA) and fenceAt(q, vB) or fenceAt(p, vB) and fenceAt(q, vA)) then return x.o end
  end
end
---------------------------------------------------------------- gates, windows, pillars and nets of the fences
-- FENCEOP|what the fence tool asked the game for, one item after the other. A gate cuts a panel in two and stands between the pieces: which
-- pieces, how long and where, is worked out by the game from the mouse's line and the settings of the tool, the same in every game.
-- text <-> value, tables within tables included: z, b0/b1, i5; n1.5; v1,2,3; s3:abc t2<key><value><key><value>
HD.ser = function(v, n)
  local ty = type(v)
  n = n or 0
  if ty == "nil" then return "z" elseif ty == "boolean" then return v and "b1" or "b0"
  elseif ty == "number" then return (math.type(v) == "integer" and "i" .. v or "n" .. string.format("%.9g", v)) .. ";"
  elseif ty == "vector3" then return "v" .. string.format("%.9g,%.9g,%.9g", v:GetX(), v:GetY(), v:GetZ()) .. ";"
  elseif ty == "string" then if v:find("[|%c]") then error("text") end return "s" .. #v .. ":" .. v
  elseif ty == "table" and n < 8 then
    local r, c = {}, 0
    for k, x in pairs(v) do r[#r + 1] = HD.ser(k, n + 1) .. HD.ser(x, n + 1) c = c + 1 end
    table.sort(r)
    return "t" .. c .. ":" .. table.concat(r)
  end
  error("a value of type " .. ty)
end
HD.unser = function(s)
  local i = 1
  local function read(n)
    if n > 9 then error("too deep") end
    local c = s:sub(i, i)
    i = i + 1
    if c == "z" then return nil
    elseif c == "b" then i = i + 1 return s:sub(i - 1, i - 1) == "1"
    elseif c == "i" or c == "n" or c == "v" then
      local e = s:find(";", i, true) or error("cut")
      local x = s:sub(i, e - 1)
      i = e + 1
      if c == "v" then local p, q, r = x:match("^([^,]+),([^,]+),([^,]+)$") return Vector3:new(tonumber(p), tonumber(q), tonumber(r)) end
      return c == "i" and math.tointeger(tonumber(x)) or tonumber(x)
    elseif c == "s" or c == "t" then
      local e = s:find(":", i, true) or error("cut")
      local m = tonumber(s:sub(i, e - 1)) or error("cut")
      i = e + 1
      if c == "s" then i = i + m return s:sub(i - m, i - 1) end
      if m > 5000 then error("too many") end
      local t = {}
      for _ = 1, m do local k = read(n + 1) local x = read(n + 1) if k ~= nil then t[k] = x end end
      return t
    end
    error("not understood")
  end
  return read(0)
end
local function v3t(v) return { v:GetX(), v:GetY(), v:GetZ() } end
HD.near3 = function(v, p, d) return v ~= nil and math.abs(v:GetX() - p[1]) < d and math.abs(v:GetY() - p[2]) < d and math.abs(v:GetZ() - p[3]) < d end
-- a habitat, told as a place inside it
HD.habPlace = function(nHabitat)
  local WA = api.world.GetWorldAPIs()
  for _, e in ipairs(WA.habitat:GetHabitats() or {}) do
    if WA.habitat:GetHabitatIDFromEntityID(e) == nHabitat then
      local t = {}
      for _, x in pairs(hb:GetBoundaryObjectsForHabitat(nHabitat) or {}) do if type(x) == "table" then for o in pairs(x) do if type(o) ~= "number" and type(o) ~= "string" then
        local d = o:GetAllData()
        if d.vPos and d.nWorldHeight then t[#t + 1] = d.vPos end
      end end end end
      if #t == 0 then return nil end
      local c = Vector3:new(0, 0, 0)
      for _, v in ipairs(t) do c = c + v end
      c = c / #t
      local function inside(v) local ok, h = pcall(function() return WA.habitat:GetHabitatContainingPoint(v, true, 0.01) end) return ok and h == e end
      if inside(c) then return v3t(c) end
      for i = 1, #t do for j = i + 1, #t do local v = (t[i] + t[j]) / 2 if inside(v) then return v3t(v) end end end
      for _, v in ipairs(t) do for a = 0, 7 do local w = v + Vector3:new(math.cos(a * math.pi / 4), 0, math.sin(a * math.pi / 4)) if inside(w) then return v3t(w) end end end
      return nil
    end
  end
end
HD.habAt = function(p)
  local WA = api.world.GetWorldAPIs()
  local e = WA.habitat:GetHabitatContainingPoint(Vector3:new(p[1], p[2], p[3]), true, 0.01)
  if not e then error("no habitat there") end
  return WA.habitat:GetHabitatIDFromEntityID(e), e
end
-- an object of the fences, told by its kind and place
HD.fencePlace = function(o)
  local d = o:GetAllData()
  if d.vBasePosStart then return { "Q", v3t(d.vBasePosStart), v3t(d.vBasePosEnd) } end
  if d.vBasePos then return { "R", v3t(d.vBasePos) } end
  if d.sPropName then return { "A", v3t(d.vPos) } end
  if d.vPos then return { "P", v3t(d.vPos) } end
  error("a fence object without a place")
end
HD.fenceFind = function(q)
  local c, p = q[1], q[2]
  local function ok(o)
    local d = o:GetAllData()
    if c == "Q" then return d.vBasePosStart and (HD.near3(d.vBasePosStart, p, 0.05) and HD.near3(d.vBasePosEnd, q[3], 0.05) or HD.near3(d.vBasePosStart, q[3], 0.05) and HD.near3(d.vBasePosEnd, p, 0.05)) end
    if c == "R" then return d.vBasePos and not d.vBasePosStart and HD.near3(d.vBasePos, p, 0.05) end
    if c == "A" then return d.sPropName and d.vPos and HD.near3(d.vPos, p, 0.1) end
    return d.vPos and not d.sPropName and HD.near3(d.vPos, p, 0.05)
  end
  local v = Vector3:new(p[1], p[2], p[3])
  for _, r in ipairs({ 0.6, 4 }) do
    for _, e in ipairs(SPA:CylinderQuery(v:PlusY(-2), v:PlusY(4), r, SPA.Flag_HabitatBoundary, 0, 200) or {}) do
      local bOk, bHit, oPanel, oPost, oProp, oPillar = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
      if bOk and bHit then
        for _, o in pairs({ oPanel or false, oPost or false, oProp or false, oPillar or false }) do if o and ok(o) then return o end end
        if c == "A" and oPanel then local x = oPanel:GetAllData().oAttachedProp if x and ok(x) then return x end end
      end
    end
  end
  for _, x in ipairs(HD.allFences()) do
    if ok(x.o) then return x.o end
    if c == "A" and x.d.oAttachedProp and ok(x.d.oAttachedProp) then return x.d.oAttachedProp end
  end
  error("no fence object " .. c .. " at " .. string.format("%.2f,%.2f,%.2f", p[1], p[2], p[3]))
end
-- what the tool holds besides the list of changes: numbers, switches, places, names
HD.toolData = function(t)
  local r = {}
  for k, v in pairs(t) do local ty = type(v) if ty == "number" or ty == "string" or ty == "boolean" or ty == "vector3" then r[k] = v end end
  return r
end
HD.tListRec = setmetatable({}, { __mode = "k" })   -- list of changes -> record of its hierarchy
-- the tool asks the game: true when it can be told to the others
HD.fenceCall = function(k, self, a1, a2, a3)
  local tEdit = k == "DeleteMultiSelection" and a2 or k == "PlaceAttachableProp" and a2 or a2
  local rec = type(tEdit) == "table" and HD.tListRec[tEdit.oHabitatBoundaryChangeList]
  if k == "DeleteMultiSelection" then
    local bOther = false
    for _, s in ipairs({ "tAttachableProps", "tRoofPillars", "tRoofs" }) do if type(a1[s]) == "table" and next(a1[s]) ~= nil then bOther = true end end
    if not bOther then return true end   -- (posts and panels: told by BARRIER)
    if not rec then return false end
    local q = { "M", {}, HD.toolData(tEdit), {} }
    for _, s in ipairs({ "tControlPosts", "tPanels", "tAttachableProps", "tRoofPillars" }) do
      local t = {} for o, b in pairs(a1[s] or {}) do if b then t[#t + 1] = HD.fencePlace(o) end end
      q[2][s] = t
    end
    for e, b in pairs(a1.tRoofs or {}) do if b then q[4][#q[4] + 1] = HD.habPlace(hb:GetRoofHabitat(e)) or error("no place in the habitat") end end
    rec.tFence = { q }
    return true
  end
  if not rec then return false end
  if k == "PlaceAttachableProp" then rec.tFence = { { "P", a1, HD.toolData(tEdit), a3 ~= nil and HD.fencePlace(a3) or false } }
  else rec.tFence = rec.tFence or {} table.insert(rec.tFence, { k == "DeleteAttachableProp" and "D" or "R", HD.fencePlace(a1), HD.toolData(tEdit) }) end
  return true
end
HD.pillarData = function(o)
  local d = o:GetAllData()
  return { vBasePos = d.vBasePos, vYawPitchRoll = d.vYawPitchRoll, nConnectHeight = d.nConnectHeight, sPillarType = d.sPillarType, tFlexiColours = d.tFlexiColours }
end
-- the calls the tool makes on the list itself
C.fenceList = function(b, rec)
  HD.tListRec[b] = rec
  local mt = getmetatable(b)
  if type(mt) ~= "table" or rawget(mt, sMark) then return end
  rawset(mt, sMark, true)
  local function wrap(k, f)
    local fn = rawget(mt, k)
    if type(fn) ~= "function" then L("the list of fence changes has no " .. k) return end
    rawset(mt, k, function(self, ...) if C.fenceOp then C.fenceOp(self, f, ...) end return fn(self, ...) end)
  end
  for _, k in ipairs({ "Clear", "AddRoofPillar", "ChangeRoofPillar", "AddRoof", "RemoveRoof", "ChangeRoof" }) do wrap(k, k) end
end
C.fenceOp = function(b, k, a1, a2)
  local r = HD.tListRec[b]
  if bRemote or not r then return end
  if k == "Clear" then r.tFence = nil return end
  local ok, q = pcall(function()
    if k == "AddRoofPillar" then return { "A", a1 } end
    if k == "ChangeRoofPillar" then return { "C", a2, HD.fencePlace(a1) } end
    local p = HD.habPlace(a1) or error("no place in the habitat")
    if k == "RemoveRoof" then return { "V", p } end
    local t = {} for x, y in pairs(a2 or {}) do local okS = pcall(HD.ser, y) if okS then t[x] = y end end
    return { k == "AddRoof" and "U" or "W", p, t }
  end)
  if not ok then L("fence change not described: " .. tostring(q)) sUncovered = "a roof this game could not describe" return end
  r.tFence = r.tFence or {}
  table.insert(r.tFence, q)
end
HD.fenceText = function(t)
  local r = {}
  for i, q in ipairs(t) do
    if q[1] == "A" then r[i] = { "A", HD.pillarData(q[2]) } elseif q[1] == "C" then r[i] = { "C", HD.pillarData(q[2]), q[3] } else r[i] = q end
  end
  return HD.ser(r)
end
-- the posts and panels of a list, once done: where to look for them later
HD.fenceNote = function(b)
  for _, g in ipairs({ "GetAddedControlPosts", "GetAddedPanels" }) do
    pcall(function() for _, o in pairs(b[g](b) or {}) do local n = o:GetAllData().nEntityID if n then MPZ.Coop.tFences[n] = n end end end)
  end
end
-- a change of the fences that carries a gate or a roof along, made without the calls above (a fence moved with its gate): not described
HD.fenceOdd = function(b)
  local ok, s = pcall(function()
    for _, o in pairs(b:GetAddedPanels() or {}) do if o:GetAllData().oAttachedProp ~= nil then return "a gate that changed with its fence" end end
    for _ in pairs(b:GetChangedNewRoofPillars() or {}) do return "pillars moved with a selection" end
    for _ in pairs(b:GetHabitatEntityIDsForChangedRoofs() or {}) do
      -- (a net follows the posts and panels it hangs on, by the game itself, here and in the other games: when they are told, so is the net. It
      -- was taken for a change by itself, and a guest loaded the whole zoo for it three seconds after another load, 26/12/2026)
      local n = 0
      for _, g in ipairs({ "GetAddedControlPosts", "GetAddedPanels", "GetChangedNewControlPosts", "GetChangedPanels", "GetRemovedControlPosts", "GetRemovedPanels" }) do
        local okG, t = pcall(function() return b[g](b) end)
        if okG and type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
      end
      if n == 0 then return "a net that changed" end
      L("a net follows its fence (" .. n .. " posts and panels)")
      return
    end
  end)
  if ok and s then sUncovered = s end
end
-- Posts and panels that stay but change: raised, bent, of another material or colour, a post dragged elsewhere, the first post of a fence that
-- turns towards its first panel. The game keeps them in lists of their own (old one -> new one), and nothing read them: such a change was one
-- "no message describes", and everybody loaded the whole zoo again for it.
HD.fenceData = function(d)
  local t = {}
  for k, v in pairs(d) do local ty = type(v) if k ~= "nEntityID" and (ty == "number" or ty == "string" or ty == "boolean" or ty == "vector3") then t[k] = v end end
  if d.tFlexiColours ~= nil then
    if pcall(HD.ser, d.tFlexiColours) then t.tFlexiColours = d.tFlexiColours else L("the colours of a fence are not known: " .. type(d.tFlexiColours)) end
  end
  return t
end
HD.fenceChanges = function(b)   -- the text (empty: none), the new objects
  local tNew = {}
  local ok, s = pcall(function()
    local r, n = { P = {}, Q = {} }, 0
    local tMoves = {}
    for _, c in ipairs({ "P", "Q" }) do
      local g = c == "P" and "GetChangedNewControlPosts" or "GetChangedPanels"
      for oOld, o in pairs(b[g](b) or {}) do
        local d, d0 = o:GetAllData(), oOld:GetAllData()
        if c == "P" then tMoves[#tMoves + 1] = { d0.vPos, d.vPos } end
        local q = { c == "P" and { "P", v3t(d0.vPos) } or { "Q", v3t(d0.vBasePosStart), v3t(d0.vBasePosEnd) }, HD.fenceData(d) }
        if c == "Q" then
          -- (joined to other posts than before: told by their places. The ends of the panel say where its posts are: the posts a panel names are
          -- not asked, one that an undo replaced may be gone from the game)
          for x, s in pairs({ oStartControlPost = "vBasePosStart", oEndControlPost = "vBasePosEnd" }) do
            if not fenceAt(d[s], d0[s]) then
              local bMoved = false   -- (the same post, moved in this very change)
              for _, m in ipairs(tMoves) do if fenceAt(m[1], d0[s]) and fenceAt(m[2], d[s]) then bMoved = true end end
              if not bMoved then q[3] = q[3] or {} q[3][x] = { "P", v3t(d[s]) } end
            end
          end
          local g1, g0 = d.oAttachedProp, d0.oAttachedProp
          if (g1 ~= nil) ~= (g0 ~= nil) or g1 ~= nil and not fenceAt(g1:GetAllData().vPos, g0:GetAllData().vPos) then sUncovered = "a gate that moved with its fence" end
        end
        n = n + 1 r[c][#r[c] + 1] = q tNew[#tNew + 1] = o
      end
    end
    return n > 0 and HD.ser(r) or ""
  end)
  if ok then return s, tNew end
  L("fence change not described: " .. tostring(s)) sUncovered = "a fence changed in a way this game could not describe"
  return "", tNew
end
HD.fenceChange = function(bcl, r)   -- r: what fenceChanges told, its fences found already (.o)
  local tNew = {}
  for _, c in ipairs({ "P", "Q" }) do for _, q in ipairs(r[c]) do
    local d = {}
    for k, v in pairs(q.o:GetAllData()) do d[k] = v end   -- (its gate, its posts, its colours stay this game's)
    if q[2].sBoundaryType ~= d.sBoundaryType and q[2].tFlexiColours == nil then d.tFlexiColours = nil end
    for k, v in pairs(q[2]) do d[k] = v end
    for k, o in pairs(q.tPosts or {}) do d[k] = o end
    d.nEntityID, d.tSegmentData = nil, nil
    local o = c == "P" and hb:CreateNewControlPost() or hb:CreateNewPanel()
    o:FillData(d)
    if c == "P" then bcl:ChangeControlPost(q.o, o) else bcl:ChangePanel(q.o, o) end
    tNew[#tNew + 1] = { o = o }
  end end
  return tNew
end
HD.fenceDo = function(bcl, tOps)
  local V = Vector3
  local function data(t) t.oHabitatBoundaryChangeList = bcl return t end
  local fn = function(k) return tVolPrev["hb:" .. k] or hb[k] end
  -- everything is found before anything is changed
  for _, q in ipairs(tOps) do
    if q[1] == "P" and q[4] then q.o = HD.fenceFind(q[4]) elseif q[1] == "D" or q[1] == "R" then q.o = HD.fenceFind(q[2]) elseif q[1] == "C" then q.o = HD.fenceFind(q[3])
    elseif q[1] == "U" or q[1] == "V" or q[1] == "W" then q.n = HD.habAt(q[2])
    elseif q[1] == "M" then
      q.o = {}
      for s, t in pairs(q[2]) do q.o[s] = {} for _, x in ipairs(t) do q.o[s][HD.fenceFind(x)] = true end end
      q.o.tRoofs = {}
      for _, p in ipairs(q[4]) do local _, e = HD.habAt(p) q.o.tRoofs[hb:GetRoof(e) or error("no roof there")] = true end
    end
  end
  for _, q in ipairs(tOps) do
    local c = q[1]
    if c == "P" then
      if q.o then fn("PlaceAttachableProp")(hb, q[2], data(q[3]), q.o) else fn("PlaceAttachableProp")(hb, q[2], data(q[3])) end
    elseif c == "D" then fn("DeleteAttachableProp")(hb, q.o, data(q[3])) elseif c == "R" then fn("DeleteRoofPillar")(hb, q.o, data(q[3]))
    elseif c == "M" then fn("DeleteMultiSelection")(hb, q.o, data(q[3]))
    elseif c == "A" then bcl:AddRoofPillar(fn("CreateNewRoofPillar")(hb, q[2])) elseif c == "C" then bcl:ChangeRoofPillar(q.o, fn("CreateNewRoofPillar")(hb, q[2]))
    elseif c == "U" then bcl:AddRoof(q.n, q[3]) elseif c == "V" then bcl:RemoveRoof(q.n) elseif c == "W" then bcl:ChangeRoof(q.n, q[3])
    else error("unknown fence change " .. tostring(c)) end
  end
end
HD.allFences = allFences
local function applyBarrier(a, bLocal)
  local tOps
  if a[1] == "FENCEOP" then
    tOps = HD.unser(a[2] or "")
    if type(tOps) ~= "table" or #tOps == 0 then return "REFUSED|FENCEOP|nothing" end
    a = { "FENCEOP", "", "", "", "" }
  end
  -- every post and panel that can be reached: those of the habitats, those made in this session, and what is joined to them
  local tAll
  local function all() tAll = tAll or allFences() return tAll end
  local at = fenceAt
  local function existing(id, vHint)
    if type(id) == "string" or vHint then
      local c, sA, sB = "P", nil, nil
      if type(id) == "string" then c, sA, sB = id:sub(1, 1), id:sub(2):match("^([^>]+)>?(.*)$") end
      local vA, vB = vHint or pv(sA), c == "Q" and pv(sB) or nil
      for nTry = 1, 2 do
        for _, x in ipairs(all()) do
          if c == "P" and x.d.vPos and at(x.d.vPos, vA) then return x.o end
          if c == "Q" and x.d.vBasePosStart and (at(x.d.vBasePosStart, vA) and at(x.d.vBasePosEnd, vB) or at(x.d.vBasePosStart, vB) and at(x.d.vBasePosEnd, vA)) then return x.o end
        end
        if nTry == 1 then if HD.fenceSeek(vA) == 0 then break end tAll = nil end
      end
      if type(id) == "string" or not bLocal then error("no fence at " .. (type(id) == "string" and id or v3(vHint))) end   -- never another one that happens to have that number
    end
    local bHit, oPanel, oPost = hb:GetBoundaryObjectFromEntity(tBMap[id] or id)
    if not bHit then error("no boundary object for id " .. tostring(id) .. " -> " .. tostring(tBMap[id])) end
    return oPost or oPanel
  end
  -- (what was taken back or built a moment ago is finished first, and nothing of it is still being shown when the fences are read)
  if bLocal then wait(function() return not api.undo.IsPreviewingChangeList() end) else acquire() end
  wait(function() return not api.undo.IsBusy() end)
  HD.rest(8)
  -- Every fence the message counts on is looked for before anything is begun: one that was missing stopped the action between the beginning
  -- and the end of a change of the paths and fences, which was then left open in the game.
  do
    local tAdded = {}
    if a[2] ~= "" then for _, t in ipairs((decList(a[2]))) do if t.nEntityID ~= nil then tAdded[t.nEntityID] = true end end end
    if a[3] ~= "" then for _, t in ipairs((decList(a[3]))) do
      if not tAdded[t.idoStartControlPost] then existing(t.idoStartControlPost, t.vBasePosStart) end
      if not tAdded[t.idoEndControlPost] then existing(t.idoEndControlPost, t.vBasePosEnd) end
    end end
    for i = 4, 5 do if a[i] and a[i] ~= "" then for _, id in ipairs((decList(a[i]))) do existing(id) end end end
  end
  local tChg = a[6] and a[6] ~= "" and HD.unser(a[6]) or nil
  if tChg then
    for _, c in ipairs({ "P", "Q" }) do for _, q in ipairs(tChg[c]) do
      q.o = HD.fenceFind(q[1])
      for k, x in pairs(q[3] or {}) do q.tPosts = q.tPosts or {} q.tPosts[k] = HD.fenceFind(x) end
    end end
  end
  local h = bLocal and ed:CreateUndoOperationsHierarchy() or prevCreate(ed)
  -- as the game's fence tool sets its hierarchy up (HabitatBoundaryEditMode._CreateChangeListHierarchy, _HandleLakesInLimbo)
  pcall(function() h:SetBoundaryEditPreviewModeModifyVolumes(true) end)
  h:SetPerformTerrainModificationsModifyVolumes(false)
  local top = h:GetTerrainEditOperation()
  ;(tGtPrev.SetTerrainEditOpCollisionFlags or gt.SetTerrainEditOpCollisionFlags)(gt, top, true, false, false, true, true, gt.CheckLakesMode_WhenTerrainCollisionEnabled, false)
  gt:SetTerrainEditOpGridRenderingEnabled(top, false)
  local bcl = h:GetHabitatBoundaryChangeList()
  -- the water a fence cuts off or joins is kept aside by the game while the fence is edited, as with the tool
  local okLL, errLL = pcall(function()
    if hb:IsLakesInLimboEnabled() and not bcl:IsLakesInLimboEnabled() then
      bcl:SetLakesInLimboEnabled(true)
      gt:AddHabitatBoundaryLakesInLimboToChangeList(h)
    end
  end)
  if not okLL then L("fence: water kept aside -> " .. tostring(errLL)) end
  h:BeginVolumeModificationsBlock()
  local tNew, tNewPanels = {}, {}
  if tOps then
    local okO, errO = pcall(HD.fenceDo, bcl, tOps)
    if not okO then h:EndVolumeModificationsBlock() return "REFUSED|FENCEOP|" .. tostring(errO):gsub("|", "/") end
  end
  local tChanged = {}
  if tChg then
    local okC, tC = pcall(HD.fenceChange, bcl, tChg)
    if not okC then h:EndVolumeModificationsBlock() return "REFUSED|BARRIER|" .. tostring(tC):gsub("|", "/") end
    tChanged = tC
  end
  if a[2] ~= "" then
    for _, t in ipairs((decList(a[2]))) do
      local id = t.nEntityID t.nEntityID = nil
      local o = hb:CreateNewControlPost() o:FillData(t) bcl:AddControlPost(o)
      tNew[#tNew + 1] = { id = id, o = o }
    end
  end
  local function post(id, v) for _, p in ipairs(tNew) do if p.id == id then return p.o end end return existing(id, v) end
  if a[3] ~= "" then
    for _, t in ipairs((decList(a[3]))) do
      local id = t.nEntityID t.nEntityID = nil
      t.oStartControlPost, t.oEndControlPost = post(t.idoStartControlPost, t.vBasePosStart), post(t.idoEndControlPost, t.vBasePosEnd)
      t.idoStartControlPost, t.idoEndControlPost = nil, nil
      local o = hb:CreateNewPanel() o:FillData(t) bcl:AddPanel(o)
      tNewPanels[#tNewPanels + 1] = { id = id, o = o }
    end
  end
  local function gone(o) local n = o:GetAllData().nEntityID if n then MPZ.Coop.tFences[n] = nil end return o end
  if a[5] and a[5] ~= "" then for _, id in ipairs((decList(a[5]))) do bcl:RemovePanel(gone(existing(id))) end end
  if a[4] and a[4] ~= "" then for _, id in ipairs((decList(a[4]))) do bcl:RemoveControlPost(gone(existing(id))) end end
  h:EndVolumeModificationsBlock()
  local fPreview, fCommit = bLocal and undo.PreviewChangeList or prevPreview, bLocal and undo.CommitPreview or prevCommit
  if bLocal then wait(function() return not api.undo.IsPreviewingChangeList() end) else acquire() end
  local cl = h:GetFullUndoChangeList()
  local wt, pt = fPreview(cl)
  while wt == nil or pt == nil do coroutine.yield() wt, pt = fPreview(cl) end
  wait(function() return api.undo.IsOperationComplete(wt) end)
  HD.rest()
  hb:AddCashDeltaOperation(bcl, false)
  h:SetPerformTerrainModificationsModifyVolumes(true)
  local b, n = api.undo.CanCommitPreview(pt), 0
  while b == nil and n < 300 do coroutine.yield() n = n + 1 b = api.undo.CanCommitPreview(pt) end
  if not b then
    local okR, tR = pcall(api.undo.GetCommitFailReasons, pt)
    local sR = okR and MPZ.dump(tR):sub(1, 600) or tostring(tR)
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return "REFUSED|" .. a[1] .. "|" .. tostring(b) .. " " .. sR
  end
  wt = fCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  api.undo.Checkpoint({})
  coroutine.yield()
  for _, l in ipairs({ tNew, tNewPanels, tChanged }) do for _, p in ipairs(l) do
    local n = p.o:GetAllData().nEntityID
    if n then MPZ.Coop.tFences[n] = n end
    if p.id then tBMap[p.id] = n end   -- (the tests name them)
  end end
  if tOps then HD.fenceNote(bcl) end
  return "OK|" .. a[1] .. "|posts=" .. #tNew .. " panels=" .. #tNewPanels .. (tChg and " changed=" .. #tChanged or "")
end
H.BARRIER = function(a) return applyBarrier(a, false) end
H.FENCEOP = function(a) return applyBarrier(a, false) end
H.RIDEOP = function(a)
  local ok, t = pcall(HD.unser, a[2] or "")
  local fn = ok and type(t) == "table" and HD.tRideOps[t[2]] and HD.ridePrev[t[2]]
  if not fn or type(t[3]) ~= "number" or t[3] > 6 then return "REFUSED|RIDEOP|not understood" end
  local ride = HD.rideAt(t[1])
  local holder = ride and api.track.GetTrackHolder(ride)
  if not holder then return "REFUSED|RIDEOP|no ride at " .. tostring(t[1]) end
  local v = {}
  for i = 1, t[3] do v[i] = HD.unser(t[i + 3]) end
  local clh = newHier()
  if fn[2] then fn[1](fn[2], clh, holder, table.unpack(v, 1, t[3])) else fn[1](clh, holder, table.unpack(v, 1, t[3])) end
  return (commit(clh) and "OK" or "REFUSED") .. "|RIDEOP|" .. t[2]
end
-- PNAME|part|G or P|name: the name a player gives to a building (a group of parts, told by one of its parts) or to one object
do
  local W = api.world.GetWorldAPIs()
  local g, s = W.scenery_group, W.scenery
  local function tell(id, sKind, sName)
    if type(id) ~= "number" or type(sName) ~= "string" then return end
    if known(id) then out("PNAME|" .. pid(id) .. "|" .. sKind .. "|" .. sName:gsub("[|%c]", "/"):sub(1, 200))
    else L("NOT SENT: the name of part " .. tostring(id)) end
  end
  local function hook(o, k, f)
    local okF, prev = pcall(function() return o[k] end)
    if not okF or type(prev) ~= "function" then return end
    if pcall(rawset, o, k, function(self, id, sName, ...)
      if not bRemote then local ok, err = pcall(f, id, sName) if not ok then L("name not told: " .. tostring(err)) end end
      return prev(self, id, sName, ...)
    end) then HD.tRide[#HD.tRide + 1] = { o, k, prev } end
    return prev
  end
  local fnG = hook(g, "SetGroupName", function(id, sName)
    local n
    for _, m in pairs(g:GetGroupMembers(id) or {}) do if type(m) == "number" and exists(m) and (not n or m < n) then n = m end end
    tell(n, "G", sName)
  end)
  local fnP = hook(s, "OverridePropName", function(id, sName) tell(id, "P", sName) end)
  H.PNAME = function(a)
    local id = tonumber(a[2])
    if not exists(id) then return "REFUSED|PNAME|missing" end
    if a[3] == "G" then
      id = g:TryGetBuildingGroupForPart(id)
      if not id or not fnG then return "REFUSED|PNAME|no building" end
      fnG(g, id, a[4] or "")
    elseif a[3] == "P" and fnP then fnP(s, id, a[4] or "")
    else return "REFUSED|PNAME" end
    return "OK|PNAME"
  end
end
-- test helper: plays a barrier message as if the local player had built it (so that it gets sent)
MPZ.Coop.LocalBarrier = function(sMsg)
  local a = {} for part in (sMsg .. "|"):gmatch("(.-)|") do a[#a + 1] = part end
  local co = coroutine.create(function() return applyBarrier(a, true) end)
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    while true do
      local ok, r = coroutine.resume(co)
      if coroutine.status(co) == "dead" then L("local barrier -> " .. tostring(ok) .. " " .. tostring(r)) break end
      if api.task.YieldFrame() or bStop then break end
    end
  end)
end
-- test helper: applies a message here only, as if the peer had sent it (never call a handler straight from the console: it yields)
MPZ.Coop.Local = function(sMsg)
  local a = {} for part in (sMsg .. "|"):gmatch("(.-)|") do a[#a + 1] = part end
  local h = H[a[1]]
  if not h then return "unknown " .. tostring(a[1]) end
  local co = coroutine.create(function() local ok, r = pcall(h, a) release() if not ok then error(r, 0) end return r end)
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    while true do
      local bPrev = bRemote
      bRemote = true
      local ok, r = coroutine.resume(co)
      bRemote = bPrev
      if coroutine.status(co) == "dead" then L("local -> " .. tostring(ok) .. " " .. tostring(r)) break end
      if api.task.YieldFrame() or bStop then break end
    end
  end)
  return "queued"
end
-- never start an undo/redo while the undo system is busy: doing so crashed the game (20/12/2026)
local function idle() return not api.undo.IsBusy() and not api.undo.IsPreviewingChangeList() end
H.UNDO = function(a) acquire() wait(idle) strokeEnd()
  local bSame, sMine = HD.stepSame(false, a and a[2])
  if not bSame then return "REFUSED|UNDO|the last step here is " .. sMine .. ", not " .. tostring(a[2]) end
  if not api.undo.CanUndo() then return "REFUSED|UNDO" end local t = prevUndo() if t == nil then return "REFUSED|UNDO" end HD.stepBack() HD.tMyMove = {} wait(function() return api.undo.IsOperationComplete(t) end) return "OK|UNDO" end
H.REDO = function(a) acquire() wait(idle) strokeEnd()
  local bSame, sMine = HD.stepSame(true, a and a[2])
  if not bSame then return "REFUSED|REDO|the next step here is " .. sMine .. ", not " .. tostring(a[2]) end
  if not api.undo.CanRedo() then return "REFUSED|REDO" end local t = prevRedo() if t == nil then return "REFUSED|REDO" end HD.stepBack(true) HD.tMyMove = {} wait(function() return api.undo.IsOperationComplete(t) end) return "OK|REDO" end
H.PING = function(a) return "PONG|" .. tostring(a[2]) end
local function readFrame(n)
  local t = {}
  for i = 0, (n - 1) // 8 do t[#t + 1] = string.pack("<i8", N.word(i)) end
  return table.concat(t):sub(1, n)
end
-- MPZ.sCoopPeer = "ip" makes this game connect to the other one; otherwise it waits for a connection.
-- With the game-level link (link.lua) the connection already exists and outlives this session.
local bLink = MPZ.Link ~= nil and MPZ.Link.sRole ~= nil
if bLink then L("using the link (" .. tostring(MPZ.Link.sRole) .. ")")
elseif MPZ.sCoopPeer then L("connect " .. MPZ.sCoopPeer .. " -> " .. tostring(N.connect(MPZ.sCoopPeer, 47800)))
else L("listen -> " .. tostring(N.listen(47800))) end
local tLinkCmd = { HELLO = true, RESYNC = true, FILE = true, BYE = true, KA = true, LOBBY = true, CHAT = true, HANDOFF = true, REPORT = true }
local tInject = {}   -- frames handed over by the link after a full synchronisation, handled before anything new
MPZ.nCoopBeat = MPZ.nTicks
local tReply = { OK = "nOk", REFUSED = "nRefused", ERROR = "nError", PONG = "nOk" }
-- one pump at a time: a restart of the session in the same frame must still stop the previous one (a global flag set
-- back to false at once left two pumps running, 21/12/2026)
MPZ.bCoopStop = false
MPZ.nPumpGen = (MPZ.nPumpGen or 0) + 1
local nPumpGen = MPZ.nPumpGen
MPZ.tTasks = MPZ.tTasks or {}
-- Host with several guests: an action a guest made, once applied here, goes on to the other guests as if the host had made
-- it (with each one's ids). The actions that carry part ids are rewritten; the others carry none and go as they are.
local tForward = { REPAIR = true, PLACE = true, MOVE = true, DELETE = true, BLUEPRINT = true, PATH = true, DELCHUNK = true, DELVOL = true, OUTLINE = true,
  TERRAIN = true, CKPT = true, STAMP = true, LAKE = true, HANDLES = true, HPRINT = true, CHUNKS = true, LAKEOP = true, LPRINT = true, BARRIER = true, FENCEOP = true, RIDEOP = true, PNAME = true, VENDOR = true, UNDO = true, REDO = true, STAFF = true, ANIMAL = true, ZONE = true, SET = true, SPEED = true, PARTS = true, MARKET = true, OPTIONS = true, DIFFICULTY = true }
-- Two players move the same part at the same moment: each made its own move first and the other's after it, and the part stood in two
-- places for ever. The order in which the host did them rules: the one whose move came second is told the host's last word again.
-- That guest then has one step more than the others, unless it answers "SAME". It does no harm until undo reaches the step of that move: what was
-- built after it is taken back the same way everywhere. (Any undo within 15 s used to cost a whole zoo, and one a minute later went wrong unseen.)
HD.echo = function(k) local t = HD.tSteps local e = HD.tEcho[k] HD.tEcho[k] = { n = #t, s = t[#t] or "?", c = (e and e.c or 0) + 1 } end
HD.echoUndone = function(s)   -- s: the step just taken back
  local n, t = #HD.tSteps + 1, {}
  for k, e in pairs(HD.tEcho) do if n <= e.n or s == e.s then t[#t + 1] = k end end
  for _, k in ipairs(t) do HD.tEcho[k] = nil uncovered("an undo of a move that two players made of the same part", k) end
end
-- One part of this (the host's) zoo given to the guest whose message is being answered, as if it had just been placed; or, without a part,
-- the ones too many in that guest's game taken away there ("id~name,...", that game's own numbers). See WHEREF in driftsync.lua.
HD.unanswered = function(k) k = k or 1 return tQueue[k] ~= nil or next(tPend[k] or {}) ~= nil end
HD.fixPart = function(p, sGone)
  local k, s = nFrom, nil
  if sGone then s = "DELETE|" .. sGone:gsub("[^%w_,~%-. ]", "")
  else
    -- (its size can only be read from an edit of it, which is then left undone: tried in the real game, 26/12/2026)
    local clh, tok = newHier(), api.entity.CreateRequestCompletionToken()
    local c = clh:EditExistingPart(p.id, 0, tok)
    wait(function() return api.entity.HaveRequestsCompleted(tok) end)
    if PL:GetPartResourceName(p.id) ~= p.sName then error("no longer there", 0) end
    local sAt = xform(clh:StartEditingPart_Scenery(c))
    p.obj = { GetPlacementPartID = function() return p.id end }
    if MPZ.PartSet then pcall(MPZ.PartSet.FromCopy, p, p.id) end
    s = "PLACE|" .. p.id .. "|" .. p.sName .. "|" .. sAt .. partText(p)
  end
  local q = tQueue[k]
  if q or not trySend(k, s) then if not q then q = {} tQueue[k] = q end q[#q + 1] = s end
end
HD.movedBy = function(id, k)
  if not id then return false end
  local x, t = HD.tMoved[id], api.time.GetTotalTimeUnscaled()
  -- (and the next moves of it by the same player: what it was told about the first one can reach it after them)
  local b = x ~= nil and (x.k ~= k or x.b) and t - x.t < 15
  HD.tMoved[id] = { k = k, t = t, b = b }
  return b
end
HD.standing = function(a, k)
  for sItem in ((a[2] or "") .. "\30"):gmatch("(.-)\30") do
    local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
    if b[1] == "MOVE" and #b >= 12 then
      local s = "MOVE|" .. pid(b[2]) .. "|" .. table.concat(b, "|", 3, 12)
      local q = tQueue[k]
      if q or not trySend(k, s) then if not q then q = {} tQueue[k] = q end q[#q + 1] = s end
    end
  end
end
local function forward(a, res, nFromK)
  if not (bLink and MPZ.Link.sRole == "host") then return end
  if a[1] == "UNDO" and tostring(res):sub(1, 3) == "OK|" then HD.echoUndone(HD.tUndone[#HD.tUndone] or "?") end
  local tOthers = {}
  for _, k in ipairs(peers()) do if k ~= nFromK then tOthers[#tOthers + 1] = k end end
  if #tOthers == 0 and a[1] ~= "MOVE" and a[1] ~= "PARTS" or not tForward[a[1]] or tostring(res):sub(1, 3) ~= "OK|" then return end
  local c = a[1]
  if c == "BLUEPRINT" then tBpSent = nil end   -- (the answers about this one are not about the one this player placed before)
  if c == "TERRAIN" then   -- (the messages of one edit go together, once it is made here)
    if a[8] == "+" then return end
    for _, x in ipairs(a.tBefore or {}) do out(table.concat(x, "|"), nFromK) end
  end
  local sRest = function(i) return table.concat(a, "|", i) end
  -- the rest of a PLACE or MOVE: the part ids its settings name (field n) are this game's, marked again for each guest
  local function withIds(i, n)
    if not a[n + 1] then return sRest(i) end
    local t = {} for s in a[n]:gmatch("%d+") do t[#t + 1] = "\3" .. s .. "\4" end
    return table.concat(a, "|", i, n - 1) .. "|" .. table.concat(t, ",") .. "|" .. table.concat(a, "|", n + 1)
  end
  if c == "PLACE" then
    local r = {} for part in (tostring(res) .. "|"):gmatch("(.-)|") do r[#r + 1] = part end   -- OK|PLACE|theirs|mine
    out("PLACE|" .. tostring(r[4]) .. "|" .. withIds(3, 14), nFromK)
  elseif c == "PARTS" then
    local tMine, t = {}, {}
    for x, y in tostring(res):gmatch("(%d+):(%d+)") do tMine[x] = y end
    for sItem in ((a[2] or "") .. "\30"):gmatch("(.-)\30") do
      local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
      if b[1] == "PLACE" then b[2] = tMine[b[2]] or "0" elseif b[1] == "MOVE" then b[2] = "\3" .. b[2] .. "\4" end
      local n = b[1] == "PLACE" and 14 or 13
      if b[n + 1] then b[n] = b[n]:gsub("%d+", "\3%0\4") end
      t[#t + 1] = table.concat(b, "\29")
    end
    local bBoth = false
    for sId in ((a[2] or "") .. "\30"):gmatch("MOVE\29(%d+)\29") do if HD.movedBy(tonumber(sId), nFromK) then bBoth = true end end
    out("PARTS|" .. table.concat(t, "\30"), nFromK)
    if bBoth then HD.echo(nFromK) L("a part of it was just moved by somebody else: guest " .. nFromK .. " is told where they all stand") HD.standing(a, nFromK) end
  elseif c == "MOVE" then
    local bBoth = HD.movedBy(tonumber(a[2]), nFromK)
    if bBoth then HD.echo(nFromK) end
    out("MOVE|" .. pid(a[2]) .. "|" .. withIds(3, 13), not bBoth and nFromK or nil)
  elseif c == "DELETE" then
    local t = {} for part in a[2]:gmatch("[^,]+") do local sId, sName = part:match("^([^~]+)~?(.*)$") t[#t + 1] = pid(sId) .. "~" .. sName end
    out("DELETE|" .. table.concat(t, ","), nFromK)
  elseif c == "ZONE" and a[2] == "PART" then
    out("ZONE|PART|" .. tostring(a[3]) .. "|" .. pid(a[4]), nFromK)
  elseif c == "VENDOR" then out("VENDOR|" .. a[2] .. "|" .. ((tonumber(a[3]) or 0) ~= 0 and pid(a[3]) or tostring(a[3])), nFromK)
  elseif c == "PNAME" then out("PNAME|" .. pid(a[2]) .. "|" .. sRest(3), nFromK)
  elseif c == "BARRIER" or c == "FENCEOP" then MPZ.sLastBarrier = api.time.GetTotalTimeUnscaled() out(sRest(1), nFromK)
  elseif c == "BLUEPRINT" then
    -- the parts it made here, to match with the ones each other guest reports
    local new = HD.placesOf(tostring(res):match("^OK|BLUEPRINT|([^|]*)"))
    for _, k in ipairs(tOthers) do local q = bpq(tBpMineOf, k) q[#q + 1] = new end
    out(sRest(1), nFromK)
  else
    out(sRest(1), nFromK)
  end
end
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local co, coFrom, coA
  local bAsked = false
  local sAnim, kAnim   -- the newest animal positions that arrived: the older ones are out of date
  -- The host's clock arrives every second, and it is compared with this game's clock at the moment it is READ. Behind a row
  -- of actions still to apply (a brush stroke of the terrain tool is dozens of edits, each one several frames), it was read
  -- seconds after it was sent: the guest believed it was ahead, nearly stopped its simulation, then ran at up to four times
  -- the speed to catch up (seen by hand, 24/12/2026). A clock sets the speed only when it is read as it arrives: nothing was
  -- waiting at the reading before it, and no action of several frames ran since. One that waited still brings the money and
  -- the weather, and puts the simulation back to its ordinary speed until a clock read in time says more (simsync.lua).
  local bFresh = false
  -- A guest is told that a new zoo comes while the changes of the others still wait to be made here. Each of them could wait 17 s for a
  -- preview that never ends: the zoo was looked at three and a half minutes later, and this player went on in a zoo nobody shared any
  -- more (a log of 26/12/2026). What comes is read while an action runs: a new zoo holds all those changes, so they are dropped, the
  -- action that waits gives up, and the zoo is loaded at once. What the link says (chat, list of players) is kept.
  HD.bNewZoo = nil
  HD.lookAhead = function(co)
    local K = MPZ.Link
    if HD.bNewZoo and #(K.tAhead or {}) == 0 then HD.bNewZoo = nil end   -- (the connection was lost before it was looked at)
    local bEarly = HD.bSettling or HD.bPace   -- (the chat and the list of players do not wait)
    if not co and not bEarly or HD.bNewZoo or not bLink or K.sRole ~= "guest" and not bEarly or K.bHold or K.sState ~= "idle" then return end
    K.tAhead = K.tAhead or {}
    for _ = 1, 200 do
      local n = N.poll()
      K.Seen(n)
      if n < 0 then return end
      local s, k = readFrame(n), N.from()
      if s:sub(1, 13) == "RESYNC|BEGIN|" then
        local t, nWas = {}, #K.tAhead
        for _, e in ipairs(K.tAhead) do if tLinkCmd[e.s:match("^[^|]*")] then t[#t + 1] = e end end
        t[#t + 1] = { s = s, k = k }
        K.tAhead, HD.bNewZoo = t, true
        for i = #tInject, 1, -1 do tInject[i] = nil end
        L("a new zoo is announced: " .. (nWas + 1 - #t) .. " change(s) that waited are dropped, they are in that zoo")
        return   -- (what follows is the zoo itself: read once this one is looked at)
      end
      local c = s:match("^[^|]*")
      if HD.bSettling and (c == "ANIM" or c == "APOS") then   -- (out of date by then)
      elseif bEarly and (HD.tAtOnce[c] or c == "HANDOFF" and K.sRole == "guest") then
        local ok, err = pcall(K.OnFrame, s, k)
        if not ok then L("link frame error " .. tostring(err)) end
        if bStop or MPZ.nPumpGen ~= nPumpGen then return end
      else K.tAhead[#K.tAhead + 1] = { s = s, k = k } end
    end
  end
  -- A player comes back from the hub, or its session has just started: ten minutes of the others' building reached such a game at once, in
  -- the very second it was getting going again, with the animals it brought in hand. It stopped at the first of them (26/12/2026). Nothing is
  -- done to the zoo for three seconds, nor while the game asks where the new animals go (a minute and a half at most); then what waited is
  -- done one action at a time, with a rest between two.
  HD.tAtOnce = { HELLO = true, BYE = true, KA = true, LOBBY = true, CHAT = true, REPORT = true }
  HD.tSettle, HD.bSettling, HD.bPace, HD.nPaceAt = api.time.GetTotalTimeUnscaled(), nil, nil, 0
  HD.tBorn = HD.tSettle
  HD.settle = function()
    local K = MPZ.Link
    if bLink and K.tBackAt then HD.tSettle, K.tBackAt = K.tBackAt, nil end
    if not HD.tSettle or not bLink or MPZ.bNoSettle then return false end
    local n = api.time.GetTotalTimeUnscaled() - HD.tSettle
    if not HD.bNewZoo and (n < 3 or n < 90 and K.Placing and K.Placing()) then return true end
    HD.tSettle, HD.tBorn = nil, api.time.GetTotalTimeUnscaled()
    local nWait = #tInject + #(K.tAhead or {})
    HD.bPace = nWait > 0
    if nWait > 0 then L("settled after " .. string.format("%.1f", n) .. " s: " .. nWait .. " frame(s) that waited are done one at a time") end
    return false
  end
  local sHeld, kHeld, coBat   -- what came behind edits that waited; those edits, while their change is being made
  while not bStop and not MPZ.bCoopStop and MPZ.nPumpGen == nPumpGen do
    MPZ.nCoopBeat = MPZ.nTicks
    if HD.bPutDown and not co then
      HD.bPutDown = nil
      local ok, err = pcall(function() require("Editors.Shared.BaseEditMode").SetNewMode("Select") end)
      L("local tool put down -> " .. tostring(ok) .. (ok and "" or " " .. tostring(err)))
    end
    HD.ticketWatch()
    if MPZ.sCoopPeer and not tMapped[1] and MPZ.nTicks % 300 == 1 or MPZ.sCoopPeer and not tMapped[1] and not bAsked then bAsked = true N.send("IDS|ASK") end
    if MPZ.nTicks % 60 == 0 then lateFlush() end
    if co then bFresh = false end   -- (an action of several frames is running: what is read after it has waited)
    HD.bSettling = not co and HD.settle()
    HD.lookAhead(co)
    if bStop or MPZ.nPumpGen ~= nPumpGen then break end
    -- everything that arrived is applied in this frame, in order, up to an action that needs several frames: with one message
    -- per frame, a slow PC (15 frames a second), or a host with many guests, fell further and further behind the others
    for _ = 1, HD.bSettling and 0 or 60 do
      if HD.bPace and not co and MPZ.nTicks - HD.nPaceAt < 8 then break end
      local bGot = co ~= nil
      local bHoldNow = bLink and (MPZ.Link.bHold or MPZ.Link.bQuiet)   -- (bQuiet: the zoo is about to be saved)
      if not co and (HD.tBat or not bHoldNow) then
        local s, k = nil, 1
        if bHoldNow then   -- (edits still wait: made first, nothing more is read)
        elseif sHeld then s, k = sHeld, kHeld sHeld = nil
        else s = table.remove(tInject, 1) end
        if type(s) == "table" then k, s = s.k or 1, s.s end   -- kept while this player was in the hub, with its sender
        if not s and not bHoldNow then
          local e, n = bLink and MPZ.Link.tAhead and table.remove(MPZ.Link.tAhead, 1), nil
          if e then s, k, n = e.s, e.k, #e.s
            if s:sub(1, 13) == "RESYNC|BEGIN|" then HD.tBat = nil end   -- (edits that waited: they are in the zoo that comes)
          else
            n = N.poll()
            if bLink then MPZ.Link.Seen(n) end
            if n >= 0 then s = readFrame(n) k = N.from() end
          end
          if s and s:sub(1, 5) == "ANIM|" and not tLinkCmd.ANIM then sAnim, kAnim = s, k s = false   -- applied once nothing else waits
          elseif s and s:sub(1, 4) == "SIM|" and not bFresh and not MPZ.bSimInOrder and MPZ.SimSync then   -- (bSimInOrder: tests only, as before)
            MPZ.SimSync.bLate = true tStats.nSimLate = (tStats.nSimLate or 0) + 1
          elseif not s and sAnim then s, k = sAnim, kAnim sAnim = nil end
          if n < 0 then bFresh = true end
        end
        bGot = s ~= nil
        -- (a stroke that goes on: its first edit is made at once, the next ones gather for eight frames. Each made by itself, thirteen changes of the
        -- ground a second, for half a minute, came before a host's graphics driver failed, 26/12/2026)
        local bGather = HD.tBat and s == nil and not bHoldNow and MPZ.nTicks - (HD.nTerAt or -99) < 8 and #HD.tBat.tA < HD.nBatMax
        if HD.tBat and s ~= false and not bGather and not HD.batGoes(HD.tBat, s, k) then
          -- the edits that wait are made now, in one change; what came after them is looked at once they are
          local ba = HD.tBat
          HD.tBat = nil
          sHeld, kHeld = s, k
          if type(s) == "string" and s:sub(1, 4) == "SIM|" and not MPZ.bSimInOrder and MPZ.SimSync then MPZ.SimSync.bLate = true tStats.nSimLate = (tStats.nSimLate or 0) + 1 end   -- (read after that change: no longer fresh)
          s, bGot = nil, true
          coFrom, coA, coBat = ba.k, ba.tA[1], ba
          HD.nTerAt = MPZ.nTicks
          MPZ.Coop.bBusy = true
          HD.tCo, HD.nCoFrames = api.time.GetTotalTimeUnscaled(), 0
          co = coroutine.create(function()
            local ok, r = pcall(function()
              local r = HD.terCommit(ba.h, #ba.tA)
              if tostring(r):sub(1, 8) == "REFUSED|" and HD.lend() then   -- (as for every other action: paid for in the game it comes from)
                local okR, r2 = pcall(HD.terCommit, ba.h, #ba.tA)
                HD.payBack()
                if okR then r = r2 end
              end
              return r
            end)
            if ok and tostring(r):sub(1, 3) == "OK|" then for _ = 1, #ba.tA do HD.step("?") end end   -- (the player who made them counts one for each)
            HD.giveBack(not ok) if not ok then error(r, 0) end return r end)
        end
        if s and tLinkCmd[s:match("^[^|]*")] then
          if bLink then local ok, err = pcall(MPZ.Link.OnFrame, s, k) if not ok then L("link frame error " .. tostring(err)) end end
          s = nil
        end
        if s and bLink and MPZ.Link.sRole == "host" and not (MPZ.Link.tPeers[k] and MPZ.Link.tPeers[k].bHello) then s = nil end   -- no valid HELLO (version, password) yet
        if s then
          if s:sub(1, 5) ~= "ANIM|" and s ~= "OK|ANIM" and s:sub(1, 5) ~= "NARR|" and s ~= "OK|NARR" and s:sub(1, 4) ~= "SIM|" and s ~= "OK|SIM" and s:sub(1, 4) ~= "SKY|" and s ~= "OK|SKY" and s:sub(1, 7) ~= "RATING|" and s ~= "OK|RATING" and s:sub(1, 6) ~= "DRIFT|" and s ~= "OK|DRIFT" and s:sub(1, 6) ~= "LOANS|" and s ~= "OK|LOANS" and s:sub(1, 5) ~= "PINS|" and s ~= "OK|PINS" and s:sub(1, 6) ~= "NAMES|" and s ~= "OK|NAMES" and s:sub(1, 7) ~= "HEALTH|" and s ~= "OK|HEALTH" and s:sub(1, 7) ~= "FENCES|" and s ~= "OK|FENCES" and s:sub(1, 4) ~= "IDS|" and s ~= "OK|IDS" and s:sub(1, 7) ~= "DRIFTA|" and s:sub(1, 5) ~= "WHERE" and s ~= "OK|WHERE" and s:sub(1, 6) ~= "SAMEQ|" then L("recv " .. s .. (k ~= 1 and (" (from " .. k .. ")") or "")) end -- the animal stream would flood the log
          local a = {}
          for part in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = part end
          local h = MPZ.Coop.H[a[1]]
          if tReply[a[1]] then
            -- answer to one of our own actions: count it, and learn the peer's id of a part we placed
            tStats[tReply[a[1]]] = tStats[tReply[a[1]]] + 1
            -- an undo the other game could not do (it loaded the zoo again since: its own history is empty): this game's zoo is shared
            if a[2] == "BLUEPRINT" and a[1] == "REFUSED" then uncovered("a blueprint the other game could not place (" .. tostring(a[3]) .. ")", not MPZ.sCoopPeer and k or nil) end
            if a[2] == "BLUEPRINT" and a[1] == "OK" and a[4] and tBpSent then
              local sent, sLakes, sTheirs = tBpSent, a[4]:match("^(-?%d+);(.*)$")
              MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
                for _ = 1, 30 do if api.task.YieldFrame() or bStop then return end end
                local okS, bSame, sWhy = pcall(bpSame, sent.sGround or bpGround(sent.x, sent.z), sTheirs or "")
                local nMine = sent.sGround and sent.nLakes or lakeCount() - sent.nLakes
                L("blueprint compared with the other game: ground " .. tostring(okS and bSame) .. " (" .. tostring(sWhy) .. "), lakes " .. nMine .. " here, " .. tostring(sLakes) .. " there")
                -- (the ground alone: the two were not looked at in the same instant. That place is compared again when nobody builds, driftsync.lua)
                if tostring(nMine) ~= tostring(sLakes) then uncovered("the ground or the water of a blueprint is not the same in the other game", not MPZ.sCoopPeer and k or nil) end
              end)
            end
            if a[1] == "OK" and a[2] == "MOVE" and a[4] == "SAME" and HD.tEcho[k] then local e = HD.tEcho[k] e.c = e.c - 1 if e.c == 0 then HD.tEcho[k] = nil end end   -- (its steps are the same as here)
            if a[1] == "REFUSED" and (a[2] == "UNDO" or a[2] == "REDO") then uncovered("an undo the other game could not do", k) end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "TERRAIN" or a[2] == "LAKE" or a[2] == "STAMP") then uncovered("ground or water the other game could not change: " .. s:sub(1, 80), k) end
            if a[1] == "OK" and a[2] == "SAMEQ" and HD.sameBack then pcall(HD.sameBack, k, a) end
            if a[1] == "OK" and a[2] == "HPRINT" then tStats.nPathSame = (tStats.nPathSame or 0) + 1 end
            if a[1] == "OK" and a[2] == "LPRINT" then tStats.nLakeSame = (tStats.nLakeSame or 0) + 1 end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "LAKEOP" or a[2] == "LPRINT") then uncovered("a lake the other game did not cut or join the same way: " .. s:sub(1, 80), k) end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "HANDLES" or a[2] == "HPRINT" or a[2] == "CHUNKS" or (a[2] == "PATH" or a[2] == "DELVOL" or a[2] == "DELCHUNK" or a[2] == "OUTLINE") and a[1] == "REFUSED" and a[3] ~= "synchronising") then tStats.nPathDiff = (tStats.nPathDiff or 0) + 1 uncovered("a path the other game did not change the same way: " .. s:sub(1, 80), k) end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "BARRIER" or a[2] == "FENCEOP") and MPZ.sLastBarrier and api.time.GetTotalTimeUnscaled() - MPZ.sLastBarrier < 10 then uncovered("a fence the other game could not build: " .. s:sub(1, 80), k) end
            -- a move, or anything built, that failed there: nothing else compares where things stand, and it stayed different for ever
            if a[1] == "ERROR" and HD.tBuild[a[2]] and a[2] ~= "BARRIER" and a[2] ~= "FENCEOP" and a[2] ~= "TERRAIN" and a[2] ~= "STAMP" and a[2] ~= "BLUEPRINT" or a[1] == "REFUSED" and a[2] == "MOVE" and not a[4] then uncovered("a change the other game could not make: " .. s:sub(1, 80), k) end
            -- (an answer about the zoo that player had before it loaded this one, still on its way: its numbers mean nothing any more. Nothing
            -- that names a part is sent before the numbers are known, so no other answer comes before.)
            -- Something this guest placed and the host's game does not take, whatever was tried: it is taken away here too. It stood in this zoo
            -- only, and the whole zoo was loaded again a little later to get rid of it.
            if MPZ.sCoopPeer and a[1] == "REFUSED" and a[2] == "PLACE" and tonumber(a[3]) and exists(tonumber(a[3])) then
              local id = tonumber(a[3])
              L("refused by the host: taken away here too: " .. id)
              tInject[#tInject + 1] = "DELETE|" .. id .. "~" .. tostring(placementAPI:GetPartResourceName(id))
              if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Le jeu de l'hôte refuse l'objet que vous venez de poser : il est retiré.", "The host's game does not accept the object you just placed there: it is taken away.", true) end
            end
            if not tMapped[k] then
            elseif a[2] == "PLACE" and tonumber(a[3]) then
              if a[1] == "OK" then HD.told(k, tonumber(a[3]), tonumber(a[4])) end
              answered(k, { tonumber(a[3]) })
            elseif a[2] == "PARTS" then
              local t = {}
              for x, y in tostring(a[3]):gmatch("(%d+):(%d+)") do t[#t + 1] = tonumber(x) if a[1] == "OK" then HD.told(k, tonumber(x), tonumber(y)) end end
              answered(k, t)
            end
            if a[1] == "OK" and a[2] == "BLUEPRINT" and tMapped[k] then
              local t = HD.placesOf(a[3])
              local q = bpq(tBpTheirsOf, k) q[#q + 1] = t
              matchBlueprints(k)
            end
          elseif bLink and MPZ.Link.bHostSyncing and MPZ.Link.bPartial and MPZ.Link.sState == "saving" and not MPZ.Link.tTargets[k] and not tReply[a[1]] and a[1] ~= "ANIM" and a[1] ~= "APOS" then
            -- that guest keeps its zoo: what it does during the save is done right after it (link.lua), never refused
            MPZ.Link.tLater[#MPZ.Link.tLater + 1] = { s = s, k = k }
          elseif bLink and MPZ.Link.bHostSyncing and a[1] ~= "ANIM" and a[1] ~= "APOS" and (not MPZ.Link.bPartial and not MPZ.Link.tWait or MPZ.Link.tWait and MPZ.Link.tWait[k] or MPZ.Link.bPartial and MPZ.Link.Loading(k)) then
            -- the zoo file is on its way to this guest: an action it made before stopping would exist here only. (A guest that
            -- already loaded the new zoo plays on: its actions are applied, and the guests still loading get them afterwards.)
            L("refused during synchronisation: " .. s:sub(1, 60)) N.send_to(k, "REFUSED|" .. tostring(a[1]) .. "|synchronising")
          elseif bLink and MPZ.Link.tSpeedBefore and a[1] == "SPEED" then
            -- the game stays paused while guests load the zoo: that guest's game is paused again
            L("speed change refused while guests load the zoo") N.send_to(k, "REFUSED|SPEED|waiting for the other players")
            local hud = MPZ.Speed and MPZ.Speed.hud
            if hud then N.send_to(k, "SPEED|1|" .. tostring(hud.nTimeScaleIndex)) end
          elseif h then
            tStats.nRecv = tStats.nRecv + 1
            coFrom, coA, coBat = k, a, nil
            if a[1] == "MOVE" or a[1] == "PARTS" then HD.bMovedSince = true end
            a.bBat = true
            HD.tCo, HD.nCoFrames = api.time.GetTotalTimeUnscaled(), 0
            MPZ.Coop.bBusy = true
            -- What builds something puts this player's tool aside before it looks at anything: it used to look for a part or a path, wait some
            -- frames, then use it, and this player could have deleted it meanwhile.
            co = coroutine.create(function()
              local sStep
              -- (every message of a session's first seconds is named before it is done: three games of a guest stopped there on 26/12/2026, and
              -- no log could tell at which one)
              if HD.tBorn and api.time.GetTotalTimeUnscaled() - HD.tBorn < 20 then L("begins " .. tostring(a[1]) .. " " .. tostring(a[2]):sub(1, 40)) end
              local ok, r = pcall(function()
                if HD.tBuild[a[1]] then if a[1] ~= "TERRAIN" then acquire() end sStep = HD.stepName(table.concat(a, "|")) end
                local r = h(a)
                return HD.again(h, a, r)
              end)
              if ok and HD.tBuild[a[1]] and tostring(r):sub(1, 3) == "OK|" and not tostring(r):find("^OK|MOVE|%d+|SAME$") and not (a[1] == "TERRAIN" and a[8] == "+") then HD.step(sStep) end
              HD.giveBack(not ok) if not ok then error(r, 0) end return r end)
          else N.send_to(k, "ERROR|unknown|" .. tostring(a[1])) end
        end
      end
      if co then
        -- An action the game never finishes: everything after it waited for ever, and the two zoos drifted apart in silence. It is
        -- given up after 40 s (nothing legitimate takes that long), its preview is taken away, and the zoo is synchronised again.
        HD.nCoFrames = HD.nCoFrames + 1
        if MPZ.bFrozen then HD.tCo = api.time.GetTotalTimeUnscaled() end
        local bStuck = HD.nCoFrames > 300 and api.time.GetTotalTimeUnscaled() - HD.tCo > (HD.bNewZoo and 5 or MPZ.nStuckAfter or 40)
        if bStuck then
          L("STUCK: " .. table.concat(coA, "|"):sub(1, 200) .. " (from " .. coFrom .. ") given up after " .. HD.nCoFrames .. " frames")
          local pt = HD.ptRemote
          HD.ptRemote = nil
          if pt ~= nil and tUndoPrev.IsPreviewingChangeList() then local okP, errP = pcall(tUndoPrev.CancelPreview, pt) L("its preview is taken away -> " .. tostring(okP) .. (okP and "" or " " .. tostring(errP))) end
          local bWasRelease = HD.bGivingUp
          HD.bGivingUp = true
          HD.payBack()
          co = coroutine.create(function() if bWasRelease then bSusp = false else release() end error("given up, the game never finished it", 0) end)
          HD.tCo, HD.nCoFrames = api.time.GetTotalTimeUnscaled(), 0
        end
        bRemote = true
        nFrom = coFrom
        local ok, res = coroutine.resume(co)
        bRemote = false
        if not ok then res = "ERROR|" .. tostring(coA and coA[1]) .. "|" .. tostring(res) end
        if not ok or coroutine.status(co) == "dead" then
          co = nil
          HD.nPaceAt = coA and (HD.tBuild[coA[1]] or coA[1] == "UNDO" or coA[1] == "REDO") and MPZ.nTicks or HD.nPaceAt
          local tAgain
          -- What this player moved while that action was being applied was told to the others before it, and is done here after it: when both
          -- moved the same part, the others are told again, or it stood elsewhere in their zoos.
          if HD.tAgain and HD.bMovedSince and MPZ.Link and MPZ.Link.sRole == "host" then tAgain = HD.tAgain end
          HD.tAgain = nil
          if not bSusp then HD.bMovedSince = nil end
          MPZ.Coop.bBusy = HD.tBat ~= nil   -- (edits that wait are not in the ground yet: no save now)
          if HD.bGivingUp then
            HD.bGivingUp = nil
            -- a guest asks for the host's zoo; the host, whose zoo is everybody's, sends it to the one whose action it could not do
            if not HD.bNewZoo then uncovered("an action this game never finished: " .. tostring(coA and coA[1]), coFrom) end
          end
          if HD.bNewZoo then   -- (not answered: the host forgets what it asked of this zoo, and a refusal would have it sent once more)
            coBat, sHeld = nil, sHeld and tLinkCmd[sHeld:match("^[^|]*")] and sHeld or nil
            L("dropped for the new zoo: " .. tostring(res):sub(1, 120))
          elseif res == "HOLD" then   -- (answered once the change is made)
          elseif coBat then
            local ba = coBat
            coBat = nil
            if not ba.bRel or not ok then L("reply " .. tostring(res) .. " (" .. #ba.tA .. " edits in one change)") end
            for _, x in ipairs(ba.tA) do
              N.send_to(ba.k, tostring(res))
              local okF, errF = pcall(forward, x, res, ba.k)
              if not okF then L("forward error " .. tostring(errF)) end
            end
          else
          if res ~= "OK|ANIM" and res ~= "OK|NARR" and res ~= "OK|SIM" and res ~= "OK|SKY" and res ~= "OK|RATING" and res ~= "OK|DRIFT" and res ~= "OK|LOANS" and res ~= "OK|PINS" and res ~= "OK|NAMES" and res ~= "OK|HEALTH" and res ~= "OK|FENCES" and res ~= "OK|IDS" and tostring(res):sub(1, 7) ~= "DRIFTA|" and tostring(res):sub(1, 5) ~= "WHERE" and res ~= "OK|WHERE" then L("reply " .. tostring(res)) end
          N.send_to(coFrom, tostring(res))
          local okF, errF = pcall(forward, coA, res, coFrom)
          if not okF then L("forward error " .. tostring(errF)) end
          end
          if tAgain then for _, s in ipairs(tAgain) do if s:sub(1, 5) == "MOVE|" then out(s) end end end
        end
      end
      if not co and not bGot and not HD.tBat and bSusp then   -- (nothing waits any more: the open tool gets its preview back)
        coFrom, coA, coBat = coFrom or 1, { "TOOL" }, { k = coFrom or 1, tA = {}, bRel = true }
        HD.tCo, HD.nCoFrames = api.time.GetTotalTimeUnscaled(), 0
        MPZ.Coop.bBusy = true
        co = coroutine.create(release)
        break
      end
      if not co and not bGot and not bHoldNow then HD.bPace = nil end
      if not co and not bGot and not bHoldNow and not HD.tBat and not sHeld then HD.undoNow() end   -- (nothing waits any more)
      if co or not bGot or bStop or MPZ.bCoopStop or MPZ.nPumpGen ~= nPumpGen then break end
    end
    if api.task.YieldFrame() then break end
  end
  -- (a message about the link itself, read but not looked at yet, is not lost with the session)
  if sHeld and bLink and MPZ.Link.sRole and tLinkCmd[sHeld:match("^[^|]*")] then pcall(MPZ.Link.OnFrame, sHeld, kHeld) end
  L("stopped")
end)
-- host: guest k is about to load the zoo just saved, while the others keep theirs. What was known of its game is forgotten, the parts
-- the file holds are noted, and the names this session gave to staff and zones are told before anything else.
MPZ.Coop.Rejoin = function(k)
  MPZ.Coop.Forget(k)
  HD.tPartsFor[k] = partList()
  for _, x in ipairs({ { "STAFF", MPZ.StaffSync }, { "ZONE", MPZ.ZoneSync } }) do
    local ok, s = pcall(function() return x[2] and x[2].KeysText and x[2].KeysText() end)
    if not ok then L("names of " .. x[1] .. " not read: " .. tostring(s))
    elseif s and s ~= "" then N.send_to(k, x[1] .. "|KEYS|" .. s) end
  end
  L("guest " .. k .. " loads the zoo again: " .. #HD.tPartsFor[k] .. " parts in it")
end
MPZ.Coop.Forget = function(k) HD.tPartsFor[k] = nil HD.tPlus[k] = nil tMapped[k] = nil tQueue[k] = nil tPend[k] = nil tPeerIdOf[k] = nil tBpMineOf[k] = nil tBpTheirsOf[k] = nil end
MPZ.Coop.Uninstall = function()
  HD.payBack()
  bStop = true
  if HD.ptRemote ~= nil and tUndoPrev.IsPreviewingChangeList() then   -- an action cut short: its preview would stay for ever
    local ok, err = pcall(tUndoPrev.CancelPreview, HD.ptRemote)
    L("an action was cut short, its preview is taken away -> " .. tostring(ok) .. (ok and "" or " " .. tostring(err)))
  end
  HD.ptRemote = nil
  -- (for the session that follows, or for link.lua before a load: the open tool's preview, by both its names)
  if tLoc and tLoc.bLost and tLoc.ptReal and (not tLoc.wtPrev or tUndoPrev.IsOperationComplete(tLoc.wtPrev)) then   -- (its tool is closed: nobody else will)
    HD.cancel(tLoc.ptReal)
    tLoc.ptReal = nil
  end
  MPZ.tPrevLeft = (tLoc and tLoc.ptReal ~= nil and tLoc.ptTool ~= nil and tLoc.ptReal ~= tLoc.ptTool or tLoc and tLoc.bLost and tLoc.ptReal ~= nil)   -- (bLost: closed while it was still being made, link.lua closes it once it is)
    and { bLost = tLoc.bLost, ptReal = tLoc.ptReal, ptTool = tLoc.ptTool, wtPrev = tLoc.wtPrev, sWorld = HD.worldName() } or nil
  if tLoc and tLoc.bTicket then tLoc.cl, tLoc.ptReal, tLoc.wtPrev = nil, nil, nil end   -- (a ticket still held by a tool must not keep anything of this zoo)
  if MPZ.PartSet then pcall(MPZ.PartSet.Uninstall) end
  rawset(ed, "CreateUndoOperationsHierarchy", prevCreate)
  if type(prevSetTerAct) == "function" then rawset(ed, "SetTerrainActionOnMoveObject", prevSetTerAct) end
  rawset(undo, "PreviewChangeList", HD.fnPreview) rawset(undo, "CommitPreview", HD.fnCommit)
  rawset(ws, "LoadBlueprintFromFile", prevLoadBp)
  for k, f in pairs(tVolPrev) do if k:sub(1, 3) == "hb:" then rawset(api.world.GetWorldAPIs().habitatboundary, k:sub(4), f) elseif k:sub(1, 3) == "st:" then rawset(api.world.GetWorldAPIs().staff, k:sub(4), f) else rawset(vol, k, f) end end
  for k, f in pairs(tGtPrev) do rawset(gt, k, f) end
  for k2, p in pairs(tPkgMade) do pcall(function() p:ReleaseContents() end) tPkgMade[k2] = nil end   -- (a stroke another player had not ended)
  for k2, o in pairs(tTrk) do pcall(function() o:ReleaseContents() end) tTrk[k2] = nil end
  rawset(ed, "CreateTerrainUndoOperationsHierarchy", prevCreateTer)
  rawset(undo, "Undo", prevUndo) rawset(undo, "Redo", prevRedo) rawset(undo, "Checkpoint", prevCheckpoint)
  if prevStampShape then rawset(api.world.GetWorldAPIs().scenery_terrain, "SetTerrainStampShape", prevStampShape) end
  for k, f in pairs(tUndoPrev) do rawset(undo, k, f) end
  if HD.tPup then rawset(HD.tPup[1], "PlacementIDToAllEntityIDs", HD.tPup[2]) HD.tPup = nil end
  for _, x in ipairs(HD.tRide) do pcall(rawset, x[1], x[2], x[3]) end
  for k, f in pairs(HD.tLakePrev or {}) do pcall(rawset, gt, k, f) end
  MPZ.bCoop = nil
  -- (the tasks end at their next frame: what they would hold until then is let go now)
  tLoc, HD.tBat, HD.tPlus, HD.tUndoAsk = nil, nil, {}, {}
  -- (the last preview's list of changes, and by it the piece that was in hand: they lived on into the next zoo, where Lua destroyed them a second
  -- or two after the load, and the game stopped. Made to happen every time in the real game, 26/12/2026.)
  HD.clLast, HD.tDown = nil, nil
end
MPZ.Coop.tInject = tInject
MPZ.bCoop = true
return "coop started"
