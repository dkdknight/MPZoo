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
local function onCall(rec, name, a1, r1, r2)
  if name == "GetFullUndoChangeList" then if r1 ~= nil then tOwner[r1] = rec end
  elseif name == "GetTerrainEditOperation" then if r1 ~= nil then tOpOf[r1] = rec end
  elseif name == "CreateNewPart" then rec.tPending[r1] = { sKind = "PLACE", sName = a1 }
  elseif name == "CloneExistingPart" then
    rec.tPending[r1] = { sKind = "PLACE", sName = api.world.GetWorldAPIs().placement:GetPartPresentedResourceName(a1), nFrom = a1 }
  elseif name == "EditExistingPart" then rec.tPending[r1] = { sKind = "MOVE" } rec.tIds = rec.tIds or {} rec.tIds[a1] = true if MPZ.OwnUndo then MPZ.OwnUndo.Before(a1, false, rec) end
  elseif name == "DestroyExistingPart" then if MPZ.OwnUndo then MPZ.OwnUndo.Before(a1, true, rec) end rec.tDel[#rec.tDel + 1] = a1 rec.tDelName[a1] = PL:GetPartResourceName(a1)
  elseif name == "DestroyExistingParts" then
    local ok, ids = pcall(function() return a1:GetPartIDCollection() end)
    if ok and type(ids) == "table" then for _, id in pairs(ids) do rec.tDel[#rec.tDel + 1] = id rec.tDelName[id] = PL:GetPartResourceName(id) if MPZ.OwnUndo then MPZ.OwnUndo.Before(id, true, rec) end end
    else rec.tDel[#rec.tDel + 1] = "?" .. tostring(ids) end
  elseif name == "AddBlueprintToCompositeObject" then rec.tBlueprint = { obj = a1, sPath = sLastBlueprint }
    -- (its movement is followed from here, as for path chunks and rides)
    if MPZ.tCoopCb.chunkBase then local ok, err = pcall(function() MPZ.tCoopCb.chunkBase(a1, getmetatable(a1)) end) if not ok then L("blueprint: movement not followed: " .. tostring(err)) end end
  elseif name == "StartEditingPart_Scenery" then
    local p = rec.tPending[a1]
    if p and r1 ~= nil then started(rec, p, r1) end
  -- a selection of several parts, the brush: lists of objects, in the same order
  elseif name == "EditExistingParts" then
    local okI, tI = pcall(function() return a1:GetPartIDCollection() end)
    if okI and type(tI) == "table" then rec.tIds = rec.tIds or {} for _, id in pairs(tI) do rec.tIds[id] = true end end
    if MPZ.OwnUndo then
      local ok, ids = pcall(function() return a1:GetPartIDCollection() end)
      if ok and type(ids) == "table" and #ids <= 200 then for _, id in pairs(ids) do MPZ.OwnUndo.Before(id, false, rec) end end
    end
    for _, c in pairs(type(r1) == "table" and r1 or {}) do rec.tPending[c] = { sKind = "MOVE" } end
  elseif name == "CloneExistingParts" then
    for _, c in pairs(type(r1) == "table" and r1 or {}) do
      rec.tPending[c] = { sKind = "PLACE", bClone = true, tFrom = type(r2) == "table" and r2 or nil }   -- (r2: copy -> the part it is a copy of)
    end
  elseif name == "StartEditingParts_Scenery" then
    for i, c in pairs(type(a1) == "table" and a1 or {}) do
      local p, o = rec.tPending[c], type(r1) == "table" and r1[i] or nil
      -- What a copy looks like is read on its original, as for a single part. It was read on the copy once placed, a part that is not in the zoo
      -- yet, and a game most likely stopped there (seen by GMoon777 with four copies, 27/12/2026)
      if p and p.tFrom and o ~= nil then
        local ok, id = pcall(function() return o:GetPlacementPartID() end)
        local nFrom = ok and p.tFrom[id] or p.tFrom[c]
        if type(nFrom) == "number" and nFrom ~= id then
          local sName = api.world.GetWorldAPIs().placement:GetPartPresentedResourceName(nFrom)
          if type(sName) == "string" then p.nFrom, p.sName, p.bClone = nFrom, sName, nil end
        end
        p.tFrom = nil
      end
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
      C.follow(comp)
    end)
    if not ok then L("chunk record error " .. tostring(err)) end
  end
end
-- a composite whose movement, and whose removal, must be known at the commit
C.follow = function(comp)
      local cm = getmetatable(comp)
      if type(cm) == "table" and not rawget(cm, sMark) then
        rawset(cm, sMark, true)
        local d = rawget(cm, "Destroy")
        L("composite Destroy hook -> " .. type(d))
        if type(d) == "function" then rawset(cm, "Destroy", function(c, ...) if C.destroyed then C.destroyed(c) end return d(c, ...) end) end
      end
      if C.chunkBase and type(cm) == "table" then C.chunkBase(comp, cm) end
end
C.destroyed = function(c) tDestroyed[c] = true end
C.members = function(self, comp, tObjs)
  if tHier[self] and not bRemote then tHier[self].comp = comp end   -- (the tool tells the group, not each part, what the ground is to do)
  if tHier[self] and not bRemote and MPZ.PartSet then MPZ.PartSet.Hook(comp) MPZ.PartSet.Joined(comp, tObjs) end
end
C.remVol = function(self, id)
  local rec = tHier[self]
  if rec and not bRemote then
    if tLastRay.nVol == id and tLastRay.sHit then rec.tVolDel[#rec.tVolDel + 1] = tLastRay.sHit
    else L("NOT SENT: removal of volume " .. tostring(id) .. ", no cursor hit known for it") end
  end
end
C.after = function(self, name, a1, r1, r2)
  local rec = tHier[self]
  if rec then local ok, err = pcall(onCall, rec, name, a1, r1, r2) if not ok then L("record error " .. name .. " " .. tostring(err)) end end
end
C.volMode = function(self, k, v) local rec = tHier[self] if rec and not bRemote then rec[k] = v end end
C.bcl = function(self, b) local rec = tHier[self] if rec then rec.bcl = b end if C.roofs then C.roofs(b) end end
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
  -- how a shape goes over the paths that are there (the cutting tools: SetMagicModeModifyVolumes)
  for sFn, k in pairs({ SetMagicModeModifyVolumes = "nMagic", SetErrorOnPathMergeUnchangedModifyVolumes = "bMergeErr" }) do
    local f = rawget(mt, sFn)
    if type(f) == "function" then
      rawset(mt, sFn, function(self, v, ...)
        if C.volMode then C.volMode(self, k, v) end
        return f(self, v, ...)
      end)
    end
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
        if C.after then C.after(self, name, a1, ...) end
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
  tHier[h] = nil local okP, eP = pcall(function() patch(h) tHier[h] = { tPending = {}, tObjs = {}, tDel = {}, tDelName = {}, tOutlines = {}, tChunks = {}, tVolDel = {}, tSplines = {}, tTerOps = {} } end) if not okP then L("patch error " .. tostring(eP)) end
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
  elseif c == "v" then
    local x, y, z = r:match("([^,]+),([^,]+),([^,]+)")
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if not (x and y and z and math.abs(x) < 1e6 and math.abs(y) < 1e6 and math.abs(z) < 1e6) then return nil end
    return Vector3:new(x, y, z)
  elseif c == "n" then local x = tonumber(r) if x and (x ~= x or x == math.huge or x == -math.huge) then x = nil end return x elseif c == "t" then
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
        local sp = { obj = mo, sStart = v3(tr:GetPos()), sFlags = sFl, tCps = {}, h = setmetatable({ hier }, { __mode = "v" }) }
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
  if c == "s" then local j = s:find(":", i, true) local n = math.tointeger(tonumber(s:sub(i + 1, j - 1))) if not n or n < 0 or j + n > #s then error("not understood", 0) end return (s:sub(j + 1, j + n):gsub("\1", "|")), j + n + 1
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
    local n = tonumber(body)
    if not n or n < 0 or n > #s then error("not understood", 0) end
    for _ = 1, n do k, i = deser(s, i) x, i = deser(s, i) if k ~= nil then t[k] = x end end
    return t, i
  end
  return nil, j + 1
end
MPZ.CoopSer = { ser = ser, deser = deser }
local okPS, rPS = pcall(dofile, MPZ.sBase .. "partset.lua")   -- the settings of a part (colours, text...)
L("partset.lua -> " .. tostring(okPS) .. " " .. tostring(rPS))
do local okO, rO = pcall(dofile, MPZ.sBase .. "ownbp.lua") if not okO then MPZ.OwnBp = nil L("ownbp.lua -> " .. tostring(rO)) end end   -- the blueprints of the player's own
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
HD.fenceData = function(o, nID, b)   -- a panel, a post or a gate, as text
  local t = { nEntityID = nID }
  for k, v in pairs(o:GetAllData()) do
    local ty = type(v)
    if ty == "number" or ty == "string" or ty == "boolean" or ty == "vector3" then t[k] = v
    elseif k == "oStartControlPost" or k == "oEndControlPost" or k == "oAttachedProp" then
      local d = v:GetAllData()
      t["id" .. k] = d.nEntityID
      -- (where its gate stands: a gate that was moved is in no list of this change)
      if k == "oAttachedProp" then t.sGate, t.vGate, t.vGateDir = d.sPropName, d.vPos, d.vDir t.nMoveY = b and HD.selLast and HD.selLast.b == b and HD.selLast.y or nil end
    elseif k == "tFlexiColours" and ty == "table" then   -- (the colours: "fx", the type of the key, the key)
      for x, c in pairs(v) do
        local tc = type(c)
        if tc == "number" or tc == "string" or tc == "boolean" or tc == "vector3" then t["fx" .. (type(x) == "number" and "n" or "s") .. tostring(x)] = c end
      end
    end
  end
  return enc(t)
end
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
  -- a ride moved alone: the movement of its composite (10 fields), and true when nothing moved. nil and why.
  HD.rideMove = function(comp)
    local s, sWhy, bStill = HD.chunkMsg({ { comp = comp, sPos = "0,0,0" } })
    if not s then return nil, sWhy end
    local t = {}
    for x in (s .. "|"):gmatch("([^|]*)|") do t[#t + 1] = x end
    return table.concat(t, ",", 4, 13), bStill, t[14]
  end
  -- that movement given to a composite of this game, wherever its frame stands
  HD.applyMove = function(comp, a, i)
    local n = function(k) return tonumber(a[i + k]) + 0.0 end
    local F, U, b = { n(3), n(4), n(5) }, { n(6), n(7), n(8) }, frame(comp)
    local S = { U[2] * F[3] - U[3] * F[2], U[3] * F[1] - U[1] * F[3], U[1] * F[2] - U[2] * F[1] }
    local function R(v) return Vector3:new(S[1] * v[1] + U[1] * v[2] + F[1] * v[3], S[2] * v[1] + U[2] * v[2] + F[2] * v[3], S[3] * v[1] + U[3] * v[2] + F[3] * v[3]) end
    local p = R(b.p)
    local v = Vector3:new(p:GetX() + n(0), p:GetY() + n(1), p:GetZ() + n(2))
    local q = TransformQ.FromOrPos(Quaternion.FromFU(R(b.F), R(b.U)), v)
    comp:SetTransform(q, {})
    return v
  end
  HD.frame = frame
  -- a movement read from a message: a forward and an up of length one, square to each other, and no scale
  HD.rigid = function(a, i, bScaled)
    local n = function(k) return tonumber(a[i + k]) end
    for k = 0, 9 do local x = n(k) if not x or x ~= x or math.abs(x) > 1e5 then return false end end
    local ff, uu, fu = n(3) ^ 2 + n(4) ^ 2 + n(5) ^ 2, n(6) ^ 2 + n(7) ^ 2 + n(8) ^ 2, n(3) * n(6) + n(4) * n(7) + n(5) * n(8)
    return math.abs(ff - 1) < 0.002 and math.abs(uu - 1) < 0.002 and math.abs(fu) < 0.002 and (n(9) == 1 or bScaled and n(9) > 0.01 and n(9) < 100) and true or false
  end
end
-- How many trains a ride has, and how fast they go: a change of its window, that the player can undo. Told as it is asked.
HD.tRideSet = { OpenRide = true, CloseRide = true, TestRide = true, SetTicketPrice = true, SetStationLoadRules = true, SetStationName = true, SetRideName = true }
HD.trainFn, HD.trainPrev = { N = "SetNumTrains", S = "SetPoweredTrainsSpeed" }, {}
for sK, k in pairs(HD.trainFn) do
  local o = api.world.GetWorldAPIs().track
  local okF, prev = pcall(function() return o[k] end)
  if okF and type(prev) == "function" then
    HD.trainPrev[sK] = prev
    local okS = pcall(rawset, o, k, function(self, h, holder, v, ...)
      local rec = h ~= nil and tHier[h]
      if rec and not bRemote then
        local okE, sKey = pcall(function() return MPZ.SetSync.RideKey(api.track.GetTrackEntity(holder)) end)
        if okE and sKey and type(v) == "number" then rec.tTrains = rec.tTrains or {} rec.tTrains[sK] = sKey .. "|" .. string.format("%.9g", v) end
      end
      return prev(self, h, holder, v, ...)
    end)
    if okS then HD.tTrainHook = HD.tTrainHook or {} HD.tTrainHook[#HD.tTrainHook + 1] = { o, k, prev } end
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
      if rec and not bRemote and k == "MoveFlatRide" then rec.nFlat = (rec.nFlat or 0) + 1 end
      -- (where the composite stands now: the same tool call gives a colour to a selection, and moves nothing then)
      if rec and not bRemote and not rec.tRideAt then
        local comp = (select(nH + 1, ...))
        local okX, sAt = pcall(function() return HD.xform(comp) end)
        rec.tRideAt = { comp, okX and sAt or "?" }
      end
      if rec and not bRemote and k == "MoveTrack" then
        local r = table.pack(prev(...))
        local okF2, errF = pcall(C.follow, (select(nH + 1, ...)))
        if not okF2 then L("ride: its movement is not followed: " .. tostring(errF)) end
        return table.unpack(r, 1, r.n)
      end
      return prev(...)
    end)
    if okS then HD.tRide[#HD.tRide + 1] = { o, k, prev } end
  end
end
-- The track of a ride built, changed or removed, and a ride placed or moved alone: described piece by piece (trackmsg.lua)
do
  local okT, rT = pcall(dofile, MPZ.sBase .. "trackmsg.lua")
  L("trackmsg.lua -> " .. tostring(okT) .. " " .. tostring(rT))
  if okT then
    local okH, tH = pcall(MPZ.TrackMsg.Hook, tHier, function() return bRemote end, function(o) return HD.xform(o) end, function(cl) return tOwner[cl] end)
    if okH then HD.tTrackHook = tH else L("trackmsg.lua: " .. tostring(tH)) MPZ.TrackMsg = nil end
  else MPZ.TrackMsg = nil end
end
-- The way in or out of a station. Moved by the tool, it is removed first, without a step for undo, then placed again with one:
-- the others are told whether a step was marked, which is known a moment later.
HD.nCkpt = 0
HD.hold = function(s, n0)
  local t = { s = s, n = n0, sKey = HD.sKey }
  if HD.nCkpt ~= n0 then HD.held() HD.send(s .. "|1") return end   -- (its step is marked already)
  HD.held() HD.tHeld = t
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    local n = 0
    while HD.tHeld == t and n < 15 do if not api.undo.IsBusy() then n = n + 1 end if api.task.YieldFrame() or bStop then return end end
    if HD.tHeld == t then HD.held() end
  end)
end
HD.held = function()
  local t = HD.tHeld
  if t then
    local k = HD.sKey
    HD.tHeld, HD.sKey = nil, t.sKey
    HD.send(t.s .. "|" .. (HD.nCkpt ~= t.n and "1" or "0"))
    HD.sKey = k
  end
end
-- The track editor of this player, open on the ride another one changes (or on any, sKey nil): it keeps pieces that are about to
-- go. It is closed as the game closes it when its ride is gone.
-- False when it stays open: the change must not be made then.
HD.leaveTrack = function(sKey)
  local okL, b = pcall(HD.leaveTrack0, sKey)
  if not okL then L("the track editor could not be closed: " .. tostring(b)) end
  return okL and b
end
HD.leaveTrack0 = function(sKey)
  local BU = require("Editors.Shared.BaseUIMode")
  local e = sKey and MPZ.SetSync.RideAt(sKey)
  if sKey and not e then return true end
  local function open()
    for _, B in ipairs({ BU, require("Editors.Shared.BaseEditMode") }) do
      local ok, tr = pcall(function()
        local m = api.world.GetWorldAPIs().ModeHelperComponent:GetCurrentMode(B.GetModeHelperEntity())
        local t = type(m) == "table" and rawget(m, "tActiveData")
        return type(t) == "table" and rawget(t, "track")
      end)
      if ok and tr then local okE, n = pcall(api.track.GetTrackEntity, tr) if not e or okE and n == e then return true end end
      -- (the tool of the ways in and out holds a station: EntranceExitPlacementMode)
      local okG, nSt = pcall(function()
        local m = api.world.GetWorldAPIs().ModeHelperComponent:GetCurrentMode(B.GetModeHelperEntity())
        return type(m) == "table" and rawget(m, "rideStationEntity")
      end)
      if okG and nSt then
        if not e then return true end
        for _, x in pairs(api.world.GetWorldAPIs().rides:GetStationsForRide(e) or {}) do if x == nSt then return true end end
      end
    end
  end
  if not open() then return true end
  -- A gate being moved is out of the zoo until it is put down, and closing its tool undoes that: not possible while a change of
  -- another player is being made (the undo would wait for it, and it for the tool). It is waited for: refused, this change is repaired or has the
  -- zoo sent. Ten seconds for one gate in hand, however many messages ask: nothing else is read meanwhile. Not a moment longer
  -- once this player gives it up: the undo that puts it back waits for this very message.
  local function inHand()
    for _, B in ipairs({ BU, require("Editors.Shared.BaseEditMode") }) do
      local ok, b = pcall(function()
        local m = api.world.GetWorldAPIs().ModeHelperComponent:GetCurrentMode(B.GetModeHelperEntity())
        return type(m) == "table" and rawget(m, "rideStationEntity") and rawget(m, "bRestoreOldModelOnCancel") and not rawget(m, "bDidCommitPreview") and m
      end)
      if ok and b then return b end
    end
  end
  local m, bWaited = inHand(), false
  while m do
    if not HD.tHand or HD.tHand.m ~= m then
      HD.tHand = { m = m, t = api.time.GetTotalTimeUnscaled() }
      L("a way in or out of this ride is in this player's hand: waited for")
    end
    if #HD.tUndoAsk > 0 or api.time.GetTotalTimeUnscaled() - HD.tHand.t > 10 then return false end
    bWaited = true
    coroutine.yield()
    m = inHand()
  end
  HD.tHand = nil
  if bWaited and not open() then return true end
  L("the track editor is closed: another player changes this ride")
  BU.SetNewMode("Select")
  local n = 0
  while open() and n < 600 do n = n + 1 coroutine.yield() end
  return not open()
end
-- once a change of a track is done, what the whole track looks like: a game where it came out otherwise says so
-- (HD.tRideN: ride -> changes so far, whoever made them; HD.nRide: undos, and changes that do not name their ride;
-- HD.nRideDone: all changes, undos left out; nRideStep: what it was at the last step; tRideLast: ride -> its last description)
HD.nRide, HD.nRideDone, HD.nRideStep, HD.tRideN, HD.tRideLast = 0, 0, 0, {}, {}
HD.rideDone = function(sKey)
  -- (named as this game names it: two games may round the place of a ride differently in the last figure)
  if sKey then local ok, k = pcall(function() local e = MPZ.SetSync.RideAt(sKey) return e and MPZ.SetSync.RideKey(e) end) if ok and k then sKey = k end end
  HD.nRideDone = HD.nRideDone + 1
  if sKey then HD.tRideN[sKey] = (HD.tRideN[sKey] or 0) + 1 else HD.nRide = HD.nRide + 1 end
end
-- does the last step for undo hold a change of a ride? (a step this mod did not see: maybe)
HD.undoRide = function()
  if HD.nRideDone ~= HD.nRideStep then return true end   -- (one that is not in a step yet)
  local ok, t = pcall(api.undo.GetCheckpointData)
  return not (ok and type(t) == "table" and rawget(t, "nMpzRide") == 0)
end
HD.trackLater = function(track)
  return function()
    -- (read now: a moment later the track editor shows the next piece already)
    local okN, sNow = pcall(MPZ.TrackMsg.Print, track)
    local okE, e0 = pcall(api.track.GetTrackEntity, track)
    local okK, sKey0 = pcall(MPZ.SetSync.RideKey, okE and e0 or nil)
    if not okK then sKey0 = nil end
    local function count() return HD.nRide + (sKey0 and HD.tRideN[sKey0] or 0) end
    local nAt, tMe = count(), {}
    if okE and e0 then HD.tRideLast[e0] = tMe end
    MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
      local n = 0
      while (MPZ.Coop.bBusy or api.undo.IsBusy() or MPZ.bFrozen) and n < 900 do n = n + 1 if api.task.YieldFrame() or bStop then return end end
      for _ = 1, 4 do if api.task.YieldFrame() or bStop then return end end
      -- What was read is no longer what the others have once something else was done to this ride: a later change described the
      -- same way tells its own; after an undo, or any other change, it is read again, once no tool shows its next piece.
      if okE and e0 and HD.tRideLast[e0] ~= tMe then return end
      if count() ~= nAt then
        n = 0
        while HD.tUndoPrev.IsPreviewingChangeList() and n < 900 do n = n + 1 if api.task.YieldFrame() or bStop then return end end
        if n >= 900 or okE and e0 and HD.tRideLast[e0] ~= tMe then return end
        okN, sNow = pcall(MPZ.TrackMsg.Print, track)
        if not okN then return end   -- (the ride is gone)
      end
      local ok, s = pcall(function()
        local e = api.track.GetTrackEntity(track)
        return e and "RPRINT|" .. assert(MPZ.SetSync.RideKey(e), "no station") .. "|" .. (okN and sNow or error(sNow)) .. "|" .. MPZ.TrackMsg.Way(e)
      end)
      if ok and s and not MPZ.bFrozen then MPZ.Coop.Out(s) elseif not ok or MPZ.bFrozen then L("track not described: " .. tostring(s)) HD.uncovered("the track of a ride this game could not describe to the others") end
    end)
  end
end
-- tKinds: the kinds the others can redo. The paint brush gives a path the whole style the tool holds: that style goes with it
-- (HD.style), and the change is made in the other games only if they come to hold exactly the same.
for _, k in ipairs({ "SurfaceAndSplitEdge", "SurfaceAndMoveEdge", "Expand", "DeletePaths", "Rounding", "RoundingPresets", "Paint" }) do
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
        local sStyle = ""
        if sDesc and tonumber(sDesc:match("^%a%d+%^(%d+)~")) == vol.ControlHandlesType_Paint then
          local okS, s = pcall(HD.style)
          if okS and #s < 20000 then sStyle = s else sDesc = false L("the style of the path tool cannot be told: " .. tostring(s):sub(1, 100)) end
        end
        rec.tHandles = { comp = comp, sDesc = sDesc, sStyle = sStyle }
      end) end
      return table.unpack(r, 1, r.n)
    end)
  end
end
-- What the path tool holds as a style (covering, kerb, railing, supports, sides, colours), as a text that is the same in two
-- games holding the same style. nil when something of it cannot be written.
HD.style = function()
  local function ord(v, d)
    if type(v) ~= "table" then local s = ser(v) if s:sub(1, 1) == "z" and v ~= nil then error("a " .. type(v)) end return s end
    if d > 6 then error("too deep") end
    local r = {}
    for k, x in pairs(v) do r[#r + 1] = ser(k) .. ord(x, d + 1) end
    table.sort(r)
    return "t" .. #r .. ":" .. table.concat(r)
  end
  return ord({ T = vol:GetVCOutlineType(), S = vol:GetVCOutlineStyle(), E = vol:GetVCEdgeType(), D = vol:GetVCEdgeStyle() }, 0)
end
-- the tool of this game given such a style, as the pipette of the path tool does (PathEditUIMode._SetValuesFromVolume). True when
-- it then holds just that one.
-- the names of a style that the game knows (its own database of paths), in small letters
HD.pathNames = function()
  if HD.tPathNames then return HD.tPathNames end
  local D, t = api.database, { dummy = true }
  local function q(sQ, x)
    local p = D.GetPreparedStatementInstance("Paths", sQ)
    if x then D.BindParameter(p, 1, x) end
    D.BindComplete(p) D.Step(p)
    local r = D.GetAllResults(p) or {}
    for _, l in ipairs(r) do for _, v in pairs(l) do if type(v) == "string" then t[v:lower()] = true end end end
    return r
  end
  -- (a railing is named by what draws it, which is not in the database: PathEditUIMode, sRenderEdgeType)
  for _, x in ipairs(q("GetRenderCategories")) do
    for _, l in ipairs(q("GetEdgeUIDataForRenderCategory", x[1])) do
      local ok, s = pcall(function() return vol:GetEdgeBaseExternalRenderEdge(l[2]) end)
      if ok and type(s) == "string" then t[s:lower()] = true end
    end
    q("GetSupportUIDataForRenderCategory", x[1])
  end
  for _, x in ipairs(q("GetPathCategories")) do q("GetPathUIDataForPathCategory", x[1]) end
  t.glasstunnelpublicpath = true
  HD.tPathNames = t
  return t
end
HD.setStyle = function(s, bMine)   -- (bMine: what this player's own tool held, given back)
  if #s > 20000 then return false end
  local t = deser(s, 1)
  if not bMine then
    local tN, D, S = HD.pathNames(), type(t) == "table" and t.D, type(t) == "table" and t.S
    for _, v in pairs({ type(t) == "table" and t.T, type(t) == "table" and t.E, type(S) == "table" and S.sRenderType, type(S) == "table" and S.sSupportType,
      type(S) == "table" and S.sSideType, type(D) == "table" and D.sRailingOverrideType }) do
      if v and (type(v) ~= "string" or not (tN[v:lower()] or tN[(v:lower():gsub("_thin$", ""))])) then L("a style with a name this game does not have: " .. tostring(v):sub(1, 60)) return false end
    end
  end
  if type(t) ~= "table" or type(t.T) ~= "string" or type(t.S) ~= "table" or type(t.S.sRenderType) ~= "string" then return false end
  vol:SetVCOutlineType(t.T)
  if vol:GetVCOutlineType() ~= t.T then return false end
  vol:SetVCOutlineSurfaceType(t.S.sRenderType)
  vol:SetVCKerbType(t.E)
  vol:SetVCRailingType(type(t.D) == "table" and t.D.sRailingOverrideType or nil)
  vol:SetVCSupportType(t.S.sSupportType)
  vol:SetVCSideType(t.S.sSideType and (t.S.sSideType:gsub("_thin$", "")) or nil)
  local o = { sOutlineType = t.T, tOutlineStyle = t.S }
  for i, p in ipairs({ { 0, 0 }, { 0, 4 }, { 4, 4 }, { 4, 0 } }) do o[i] = { vPos = Vector3:new(p[1], 0, p[2]), nDepth = 1, sEdgeType = t.E, tEdgeStyle = t.D } end
  vol:SetFlexiColoursFromOutline(o, 1)
  return HD.style() == s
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
  if not bRemote then tHier[h] = nil local okP, eP = pcall(function() patch(h) tHier[h] = { tPending = {}, tObjs = {}, tDel = {}, tDelName = {}, tOutlines = {}, tChunks = {}, tVolDel = {}, tSplines = {}, tTerOps = {} } end) if not okP then L("patch error " .. tostring(eP)) end end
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
  local tNames = {} for x in sNames:gmatch("[^;]+") do tNames[#tNames + 1] = x:lower() end   -- (a name has other capitals from one game to the next)
  local tById, tCell, tUsed, r, tLeft, nLost = {}, {}, {}, {}, {}, 0
  local function cell(s, x, z, dx, dz) return s .. "|" .. (math.floor(x * 5 + 0.5) + (dx or 0)) .. "|" .. (math.floor(z * 5 + 0.5) + (dz or 0)) end
  for _, p in ipairs(tMine) do
    tById[p.id] = p
    local c = cell(p.s:lower(), p.x, p.z)
    local t = tCell[c] if not t then t = {} tCell[c] = t end
    t[#t + 1] = p
  end
  local function near(p, x, y, z) return math.abs(p.x - x) < 0.06 and math.abs(p.y - y) < 0.06 and math.abs(p.z - z) < 0.06 end
  for sId, n, sX, sY, sZ in sList:gmatch("(%d+),(%d+),([^,;]+),([^,;]+),([^,;]+)") do
    local id, x, y, z = tonumber(sId), tonumber(sX), tonumber(sY), tonumber(sZ)
    local s, p = tNames[tonumber(n)], tById[id]
    if p and x and y and z and s == p.s:lower() and near(p, x, y, z) then r[id] = id tUsed[id] = true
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
-- The group of a part. The game keeps walls, floors and buildings (all that stands on a grid) in a group, a part of its own with no place
-- (Scenery/SubModePlacement, _EnsureGroupForGridObject), and does not save those that are in none: a building placed by another
-- player was there until the zoo was saved, and gone once it was loaded (one PC, 25/12/2026). So what was placed or moved says its group,
-- in the last field with what the ground does: "T<n>G<a name for it in this message>:<other parts of that group, three at most>". A group has
-- another number in each game and nothing to find it by: it is found by one of those parts. "T<n>G<name>N": the group was just made here
-- (a new building, or one taken apart), the others make one too. An id between \5 and \6 is 0 for a peer that does not know it.
HD.SG = api.world.GetWorldAPIs().scenery_group
HD.newIds = function(rec)   -- the parts of this message: new ones (true), moved ones (false); and what was read of the groups
  local t = { tMemo = {} }
  for _, p in ipairs(rec.tObjs) do t[p.obj:GetPlacementPartID()] = p.sKind == "PLACE" end
  return t
end
HD.lastField = function(nT, id, tNew)
  local s = nT ~= nil and tostring(nT) or ""
  local ok, sG = pcall(function()
    local g = HD.SG:TryGetBuildingGroupForPart(id)
    if not g then return "" end
    if not PL:HasCommittedData(g) then return "G" .. g .. "N" end
    local x = tNew.tMemo[g]
    if not x then   -- (read once for the whole message: a building can have hundreds of parts)
      x = { tStay = {}, tMoved = {} } tNew.tMemo[g] = x
      for _, m in ipairs(HD.SG:GetGroupMembers(g) or {}) do
        if #x.tStay >= 3 then break end
        if tNew[m] ~= true and PL:GetPartResourceName(m) and (known(m) or HD.sentNow(m)) then
          local l = tNew[m] == nil and x.tStay or x.tMoved   -- (a part moved by this same message may be changing group itself: only if there is no other)
          if #l < 4 then l[#l + 1] = m end
        end
      end
    end
    local r = {}
    for _, l in ipairs({ x.tStay, x.tMoved }) do
      for _, m in ipairs(l) do if m ~= id and #r < 3 then r[#r + 1] = "\5" .. m .. "\6" end end
      if #r > 0 then break end
    end
    return "G" .. g .. (#r > 0 and ":" .. table.concat(r, ",") or "")
  end)
  if not ok then L("group of part " .. tostring(id) .. ": " .. tostring(sG)) sG = "" end
  if s == "" and sG == "" then return "" end
  return "|T" .. s .. sG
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
    if tonumber(b[1]) and b[2] then 
      local x, y, z = tonumber(b[3]), tonumber(b[4]), tonumber(b[5])
      local bAll = x and y and z and math.abs(x) < 1e6 and math.abs(y) < 1e6 and math.abs(z) < 1e6
      t[tonumber(b[1])] = bAll and { s = b[2], x = x, y = y, z = z } or { s = b[2] }
    end
  end
  return t
end
-- pairs { my id, their id }, and how many of mine found nobody. Their names in small letters: one or two parts of most buildings had other capitals in
-- the other game, and no number for the rest of the session (issue 23)
HD.pairPlaces = function(mine, theirs)
  local g, r, nSkip = {}, {}, 0
  local function add(t, w) for id, p in pairs(t) do local s = p.s:lower() local x = g[s] if not x then x = { m = {}, t = {} } g[s] = x end x[w][#x[w] + 1] = { id = id, p = p } end end
  add(mine, "m") add(theirs, "t")
  local function byId(a, b) return a.id < b.id end
  for _, x in pairs(g) do
    table.sort(x.m, byId) table.sort(x.t, byId)
    -- the nearest ones first, over the whole kind: the ground can put a part a little higher or lower in another game
    local d = {}
    for i, a in ipairs(x.m) do for j, b in ipairs(x.t) do
      if a.p.x and b.p.x then
        local n = (a.p.x - b.p.x) ^ 2 + (a.p.y - b.p.y) ^ 2 * 0.1 + (a.p.z - b.p.z) ^ 2
        if n < 4 then d[#d + 1] = { n = math.floor(n * 1000), o = math.abs(i - j), i = i, j = j } end
      end
    end if #d > 200000 then break end end
    -- (at the very same place, turned another way: only the order of their numbers tells them apart)
    table.sort(d, function(a, b) if a.n ~= b.n then return a.n < b.n end if a.o ~= b.o then return a.o < b.o end return a.i < b.i end)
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
HD.tPartsFor = {}   -- by guest sent the zoo later than the others: the parts in it, as tStartParts (Rejoin)
local tBpMineOf, tBpTheirsOf = {}, {}   -- per peer: new parts of each blueprint placed here / reported by that peer, oldest first
local function bpq(t, k) k = k or 1 t[k] = t[k] or {} return t[k] end
local function matchBlueprints(k)
  k = k or 1
  local tBpMine, tBpTheirs, tPeerId = bpq(tBpMineOf, k), bpq(tBpTheirsOf, k), idsOf(k)
  while #tBpMine > 0 and #tBpTheirs > 0 do
    local mine, theirs = table.remove(tBpMine, 1), table.remove(tBpTheirs, 1)
    local tP, nSkip = HD.pairPlaces(mine, theirs)
    local r, nFar = {}, 0
    for i, p in ipairs(tP) do
      tPeerId[p[1]] = p[2] r[i] = p[2] .. ":" .. p[1]
      local x, y = mine[p[1]], theirs[p[2]]
      if x.x and y.x and (x.x - y.x) ^ 2 + (x.z - y.z) ^ 2 > 0.25 then nFar = nFar + 1 end
    end
    -- (far: paired by their order only, the building stands elsewhere or another way round in that game)
    L("blueprint ids matched=" .. #r .. " unmatched=" .. nSkip .. " more than half a metre apart=" .. nFar .. " (peer " .. k .. ")")
    if nFar * 10 > #r then HD.uncovered("a blueprint that stands elsewhere, or another way round, in the other game (" .. nFar .. " parts of " .. #r .. ")") end
    if #r > 0 then N.send_to(k, "IDMAP|" .. table.concat(r, ",")) end
    if MPZ.CoopFlush then MPZ.CoopFlush(k) end
  end
end
-- sends to every peer, each with its own ids for the parts marked by pid(); a peer that does not know one of them gets nothing
-- What goes to one peer goes in order. A message waits (tQueue) until that peer's numbers are known; and, after that, while it names a part
-- whose own message was sent but not answered yet: the answer brings the number (tPend).
local tPend = {}
-- a blueprint waits for the parts player k has of it; when that game refused it, there are none to wait for, and what waited behind it goes on
HD.bpWait = function(k, tNew, sName)
  -- (still waiting to go to that player: its parts get their numbers there when it does, trySend)
  local bLate = false
  if sName then for _, s in ipairs(tQueue[k] or {}) do if s:sub(1, 10) == "BLUEPRINT|" and s:match("\31(.*)$") == sName then bLate = true end end end
  for id in pairs(tNew) do HD.aside(k, id) HD.nowNew(k, id, bLate) idsOf(k)[id] = nil end
  HD.numAsk()
  if sName and HD.tBpNo[k .. "|" .. sName] then return end
  local q = bpq(tBpMineOf, k)
  q[#q + 1] = tNew
  HD.tBpName[tNew] = sName
end
HD.bpNone = function(k, sName)
  if not sName then return end
  HD.tBpNo[k .. "|" .. sName] = true
  local q = bpq(tBpMineOf, k)
  for i = #q, 1, -1 do if HD.tBpName[q[i]] == sName then table.remove(q, i) end end
  if MPZ.CoopFlush then MPZ.CoopFlush(k) end
end
HD.ofPlaces = function(s, fn)   -- the parts placed by a message (numbers of this game)
  local n = s:match("^PLACE|(%d+)|")
  if n then fn(tonumber(n)) elseif s:sub(1, 6) == "PARTS|" or s:sub(1, 7) == "CHUNKS|" then for id in s:gmatch("PLACE\29(%d+)\29") do fn(tonumber(id)) end end
end
HD.sentNow = function(id)   -- (told, or about to be, and not answered yet)
  for _, tP in pairs(tPend) do if tP[id] then return true end end
  for _, q in pairs(tBpMineOf) do for _, t in ipairs(q) do if t[id] ~= nil then return true end end end
  local b = false
  for _, q in pairs(tQueue) do for _, s in ipairs(q) do HD.ofPlaces(s, function(n) b = b or n == id end) end end
  return b
end
-- The game gives the number of a demolished part to a new one, once that can no longer be undone. A player in the planet hub reads what it was told up to
-- minutes later, so what one of the two said of the old part could reach the new one: moved, painted or demolished in its place. What keeps the two apart, per peer:
-- tGone: parts of this game that peer demolished itself, or whose number there is another part's now. Nothing more is told to it of them. { by = the name of its change, b = for good }
-- tGoing: numbers of parts demolished here. d: deletes that peer has not answered, n: how often it was asked to say when it has read that the number is
--   another part's now, and has not (OK|NUM, and OK|NUMA back, in the order of everything else), bUntold: it is another part's, and that peer is not told yet
-- HD.stale: what that peer says of this number is about the old part.   tOldNo: what still waits for that peer about an old part names it by a number no part has.
HD.tGone, HD.tGoing, HD.tDelOut, HD.tNumAsk, HD.tOldNo, HD.tOldAns, HD.nOldNo = {}, {}, {}, {}, {}, {}, 1000000000
HD.tEver = {}   -- per player: the numbers that parts made in this session have had (true, or "waits": that player is not told yet)
HD.stale = function(k, id) local e = HD.tGoing[k] and HD.tGoing[k][tonumber(id) or 0] return e ~= nil and (e.n > 0 or (e.d > 0 or e.bUndone == true) and e.bUntold == true) end
HD.isGone = function(k, id) local x = HD.tGone[k] and HD.tGone[k][id] return x and (x.b or id > 1000000000 or PL:GetPartResourceName(id) == nil) and x or nil end   -- (there again: undone)
HD.goneThere = function(k, id, sKey)   -- player k demolished this part
  local t, u = HD.tGone[k] or {}, HD.tGoing[k] or {}
  HD.tGone[k] = t
  if HD.stale(k, id) then
    -- (an older one than the part that has the number now)
    for al, w in pairs(HD.tOldNo[k] or {}) do if w.id == id and w.nAsk <= u[id].nAsk - u[id].n then t[al] = { by = sKey, b = true } end end
  else t[id] = { by = sKey } end
end
HD.numGiven = function(k, sList)   -- player k is about to tell which parts have these numbers of its now: whatever had them before is gone there
  HD.tGone[k] = HD.tGone[k] or {}
  local t = {}
  for n in tostring(sList):gmatch("%d+") do t[math.tointeger(tonumber(n)) or 0] = true end
  for id, v in pairs(idsOf(k)) do if v and t[v] then local x = HD.tGone[k][id] HD.tGone[k][id] = { by = x and x.by, b = true } end end
end
HD.numRead = function(k, id) local e = HD.tGoing[k] and HD.tGoing[k][id] if e and e.n > 0 then e.n = e.n - 1 end end
HD.nowNew = function(k, id, bWait)   -- a part made a moment ago has this number now (bWait: that player is told later)
  if HD.tGone[k] then HD.tGone[k][id] = nil end
  local e = HD.tGoing[k] and HD.tGoing[k][id]
  -- (a number that a part made in this session had already, and nobody demolished it: its placement was undone. What that player says of
  -- this number meanwhile is about that older part all the same)
  local u = HD.tEver[k] or {}
  HD.tEver[k] = u
  if not e and u[id] == true then
    HD.tGoing[k] = HD.tGoing[k] or {}
    e = { d = 0, n = 0, nAsk = 0 }
    HD.tGoing[k][id] = e
  end
  if e and u[id] == true then e.bUndone = true end
  u[id] = bWait and (u[id] or "waits") or true
  if not e then return end
  e.bUntold = bWait
  if not bWait then e.n, e.nAsk, e.bUndone = e.n + 1, e.nAsk + 1, nil HD.tNumAsk[#HD.tNumAsk + 1] = { k = k, id = id } end
end
HD.untold = function(k, s) HD.ofPlaces(s, function(id) HD.nowNew(k, id, true) end) end   -- (the first message that has to wait)
HD.numAsk = function()   -- (just before what tells the number)
  HD.bNumHold = nil
  local t = HD.tNumAsk
  if not t[1] then return end
  HD.tNumAsk = {}
  local q = {}   -- (up to 200 numbers in one message: a big blueprint has hundreds)
  for _, x in ipairs(t) do
    local l = q[x.k] or {}
    q[x.k] = l
    l[#l + 1] = x.id
    if #l == 200 then N.send_to(x.k, "OK|NUM|" .. table.concat(l, ",")) q[x.k] = nil end
  end
  for k, l in pairs(q) do N.send_to(k, "OK|NUM|" .. table.concat(l, ",")) end
end
HD.delGoes = function(k, s)
  if s:sub(1, 7) ~= "DELETE|" then return end
  local t = HD.tGoing[k] or {}
  HD.tGoing[k] = t
  for x in s:gmatch("\1(%d+)\2") do local id = tonumber(x) t[id] = t[id] or { d = 0, n = 0, nAsk = 0 } t[id].d = t[id].d + 1 end
end
HD.delDone = function(k, ids)   -- deletes player k has answered, or need not be told
  for _, id in ipairs(ids) do
    local a = HD.tOldNo[k] and HD.tOldNo[k][id]
    local e = HD.tGoing[k] and HD.tGoing[k][a and a.id or id]
    if e and e.d > 0 then e.d = e.d - 1 end
  end
end
-- what waits for player k (q) and names the older part of that number names it by a number of its own from now on
HD.aside = function(k, id)
  -- (a number that is new to that player: nothing that waits can name an older part of it)
  if not (HD.tEver[k] and HD.tEver[k][id]) and not (HD.tGoing[k] and HD.tGoing[k][id]) and not (HD.tGone[k] and HD.tGone[k][id]) then return end
  local q, al, n = tQueue[k], HD.nOldNo + 1, 0
  local function swap(sA, sB) return function(x) if tonumber(x) == id then n = n + 1 return sA .. al .. sB end end end
  local bNew, nDel = false, 0
  for i, s in ipairs(q or {}) do
    local n0 = n
    HD.ofPlaces(s, function(x) bNew = bNew or x == id end)
    q[i] = s:gsub("\1(%d+)\2", swap("\1", "\2")):gsub("\3(%d+)\4", swap("\3", "\4")):gsub("\5(%d+)\6", swap("\5", "\6")):gsub("^PLACE|(%d+)|", swap("PLACE|", "|")):gsub("PLACE\29(%d+)\29", swap("PLACE\29", "\29"))
    if n > n0 and s:sub(1, 7) == "DELETE|" then nDel = nDel + 1 end
  end
  if n == 0 then return end
  HD.nOldNo = al
  -- (known there as id; or not yet: its own message still waits, and tells it by the new number)
  local u, tP, t = HD.tGoing[k] or {}, tPend[k], HD.tOldAns[k] or {}
  HD.tOldNo[k], HD.tOldAns[k] = HD.tOldNo[k] or {}, t
  if not bNew then HD.tOldNo[k][al] = { id = id, nAsk = u[id] and u[id].nAsk or 0 }
  elseif u[id] then u[id].d, u[al] = math.max(0, u[id].d - nDel), { d = nDel, n = 0, nAsk = 0 } end
  idsOf(k)[al] = idsOf(k)[id]
  if HD.tGone[k] then HD.tGone[k][al] = HD.tGone[k][id] end
  if tP and tP[id] and tP[id] > 0 and not t[id] then tP[al] = tP[id] t[id] = al end   -- (its own answer is still to come)
end
HD.newHere = function(k, id) HD.aside(k, id) HD.nowNew(k, id) end   -- a part with this number was made here, by player k or by this one
HD.theirs = function(k, id, nTheirs)   -- ... by player k, who knows it as nTheirs
  local tP = tPend[k]
  HD.newHere(k, id)
  if k ~= 0 then HD.bNumHold = true end   -- (asked with the answer that tells the number. 0: this player's own undo, ownundo.lua, which nobody answers)
  idsOf(k)[id] = nTheirs
  if tP and tP[id] then tP[id] = -math.abs(tP[id]) end   -- (an answer still on its way about an older part of that number says nothing about it)
end
HD.told = function(k, id, nTheirs)   -- the answer to a PLACE or PARTS: that player knows the part as nTheirs
  local tP, t = tPend[k], HD.tOldAns[k]
  if t and t[id] then idsOf(k)[t[id]] = nTheirs elseif not (tP and tP[id] and tP[id] < 0) then idsOf(k)[id] = nTheirs end
end
-- one of the two is in the hub, or loads the zoo: it answers once it is back
HD.off = function(k)
  if MPZ.sCoopPeer then return MPZ.Lobby ~= nil and MPZ.Lobby.bHostAway == true end
  local s = MPZ.Link and MPZ.Link.Status and MPZ.Link.Status(k) return s == "h" or s == "l"
end
local uncovered
HD.tPartMsg = { PLACE = true, PARTS = true, MOVE = true, DELETE = true }
local function trySend(k, s)   -- true: gone (or lost for good), false: it has to wait
  if not tMapped[k] then return false end
  local bMissing, bWait, bGone, tDel, tNo = false, false, false, nil, {}
  if s:sub(1, 7) == "DELETE|" then
    -- (what that player demolished itself goes as 0~@name of its change, so that the two changes are undone together: H.DELETE)
    s = "DELETE|" .. s:sub(8):gsub("\1(%d+)\2~([^,\31]*)", function(sId)
      local id = tonumber(sId)
      local x = HD.isGone(k, id)
      if x then tNo[#tNo + 1] = id return x.by and "0~@" .. x.by or "" end
    end)
    if tNo[1] then s = s:gsub(",+", ","):gsub("|,", "|"):gsub(",$", ""):gsub(",\31", "\31") end
    if s == "DELETE|" or s:sub(1, 8) == "DELETE|\31" then HD.delDone(k, tNo) return true end
    tDel = {} for id in s:gmatch("\1(%d+)\2") do tDel[#tDel + 1] = tonumber(id) end
  end
  local tP = tPend[k] or {}
  local bBp = #bpq(tBpMineOf, k) > 0   -- a blueprint whose parts that peer has not told yet
  local function num(id, sNone) if HD.isGone(k, tonumber(id)) then bGone = bGone or sNone == nil return sNone or "?", true end local t = theirId(k, id) if t then return tostring(t) end if tP[tonumber(id)] or bBp and not (HD.tOldNo[k] and HD.tOldNo[k][tonumber(id)]) then bWait = true else bMissing = sNone == nil or bMissing end return sNone or "?" end
  -- \1id\2: without it the message means nothing. \3id\4: only that setting, or that item of a list, is dropped
  local bList, nNone = s:sub(1, 6) == "PARTS|", 0
  local sK = s:gsub("\5(%d+)\6", function(id) return num(id, "0") end):gsub("\3(%d+)\4", function(id) local r, b = num(id, "0") if r == "0" and not b then nNone = nNone + 1 end return r end):gsub("\1(%d+)\2", function(id) return num(id) end)
  if bWait then return false end
  if bGone then L("not told to " .. k .. ", that part is gone there: " .. sK:sub(1, 60)) if tDel then HD.delDone(k, tDel) end HD.delDone(k, tNo) return true end
  if bMissing or bList and nNone > 0 then
    tStats.nLost = (tStats.nLost or 0) + 1
    -- (told by the host: that guest looks at what it has, and is given what it lacks: mend.lua)
    if HD.tPartMsg[s:match("^%u+")] and MPZ.Mend and not MPZ.bNoMend and not MPZ.sCoopPeer then HD.nMendable = (HD.nMendable or 0) + 1 MPZ.Mend.Force(k, HD.movesOf(s))
    elseif uncovered and not MPZ.bInCommit then uncovered("a part peer " .. k .. " does not have", k) end   -- (in a commit, it is counted there)
  end
  if bMissing then L("NOT SENT to peer " .. k .. " (it does not know a part of it): " .. sK:sub(1, 80)) if tDel then HD.delDone(k, tDel) end HD.delDone(k, tNo) return true end
  -- (the answer about an older part of that number is still on its way: it would be taken for this one's)
  local bOld = false
  HD.ofPlaces(s, function(id) bOld = bOld or tP[id] ~= nil end)
  if bOld then return false end
  HD.ofPlaces(s, function(id) idsOf(k)[id] = nil end)
  local n = s:match("^PLACE|(%d+)|")
  local bChunks = s:sub(1, 7) == "CHUNKS|"   -- (pieces of path with the parts of the same selection: answered as PARTS)
  if n or bList or bChunks then
    tP = tPend[k] or {} tPend[k] = tP
    if n then tP[tonumber(n)] = api.time.GetTotalTimeUnscaled() end
    if bList or bChunks then for id in s:gmatch("PLACE\29(%d+)\29") do tP[tonumber(id)] = api.time.GetTotalTimeUnscaled() end end
  end
  HD.ofPlaces(s, function(id) HD.nowNew(k, id) end)
  local sBp = s:sub(1, 10) == "BLUEPRINT|" and s:match("\31(.*)$")
  if sBp then for _, t in ipairs(bpq(tBpMineOf, k)) do if HD.tBpName[t] == sBp then for id in pairs(t) do idsOf(k)[id] = nil HD.nowNew(k, id) end end end end   -- (the number of the file is an older part's)
  if HD.tNumAsk[1] and not HD.bNumHold then HD.numAsk() end
  if tDel then local q = HD.tDelOut[k] or {} HD.tDelOut[k] = q q[#q + 1] = tDel HD.delDone(k, tNo) end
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
-- The places a message changes (numbers, at most 8): where to look when it could not be made. {} when it names none
HD.spotsOf = function(s)
  local a, t = {}, {}
  for x in (tostring(s):gsub("\31.*$", "") .. "|"):gmatch("(.-)|") do a[#a + 1] = x end
  local function add(x, y, z)
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if not (x and y and z) or not (math.abs(x) + math.abs(z) > 3 and math.abs(x) < 5000 and math.abs(z) < 5000 and math.abs(y) < 2000) then return end   -- (a direction, or no place)
    for _, p in ipairs(t) do if math.abs(p.x - x) < 3 and math.abs(p.z - z) < 3 then return end end
    if #t < 8 then t[#t + 1] = { x = x, y = y, z = z } end
  end
  local function triples(sIn) for x, y, z in tostring(sIn or ""):gmatch("(%-?%d+%.?%d*),(%-?%d+%.?%d*),(%-?%d+%.?%d*)") do add(x, y, z) end end
  if a[1] == "STAMP" then add(a[6], a[7], a[8])
  elseif a[1] == "BLUEPRINT" then add(a[3], a[4], a[5])
  elseif a[1] == "OUTLINE" then local ok, sAt = pcall(HD.outPts, a[2], table.concat(a, "|", 6, 15)) if ok then triples(sAt) end
  elseif a[1] == "PATH" then triples(a[2]) triples(a[7]) triples(a[3])
  else triples(s) end
  return t
end
-- the places changed under the name of a change of this player, for an answer that brings only that name: "x,y,z x,y,z", or nil
HD.tTold = {}
HD.toldNow = function(sKey, s)
  if not sKey or not HD.tSpotKind or not HD.tSpotKind[s:match("^%u+")] then return end
  local ok, tP = pcall(HD.spotsOf, s)
  if not ok or #tP == 0 then return end
  for i, p in ipairs(tP) do tP[i] = string.format("%.3f,%.3f,%.3f", p.x, p.y, p.z) end
  local t = HD.tTold
  t[#t + 1] = { sKey = sKey, s = table.concat(tP, " ") }
  if #t > 200 then table.remove(t, 1) end
end
HD.toldAt = function(sKey)
  local r = {}
  for _, x in ipairs(HD.tTold) do if sKey and x.sKey == sKey then r[#r + 1] = x.s end end
  return r[1] and table.concat(r, " ") or nil
end
HD.tSpotKind = { PATH = true, TERRAIN = true, STAMP = true, DELVOL = true, DELCHUNK = true, OUTLINE = true, BARRIER = true, CHUNKS = true, BLUEPRINT = true, HANDLES = true, HPRINT = true }
HD.LK = {}   -- what heal.lua needs of this file, and what it gives it: see MPZ.Coop.Look below
-- sends to every peer, each with its own ids for the parts marked by pid()
-- HD.sKey: the name of the change being told (undosync.lua). It goes at the very end, and is taken off before anything reads the message.
local function out(s, nExcept)
  if HD.LK.touched and not MPZ.sCoopPeer then pcall(HD.LK.touched, s) end
  if HD.tHeld then HD.held() end   -- (in the order things were done)
  if s:sub(1, 8) == "BARRIER|" then HD.fenceTold(s, not nExcept) end
  if HD.sKey then HD.kind(HD.sKey, s) HD.toldNow(HD.sKey, s) s = s .. "\31" .. HD.sKey end
  if MPZ.bCoopMute then L("MUTED (test of the drift watch): " .. s) return end   -- tests only: makes the two zoos differ on purpose
  tStats.nSent = tStats.nSent + 1
  HD.mine(s)
  for _, k in ipairs(peers()) do
    if k ~= nExcept then
      local q = tQueue[k]
      if q then HD.ofPlaces(s, function(id) HD.aside(k, id) HD.nowNew(k, id, true) end) end
      HD.delGoes(k, s)
      if q or not trySend(k, s) then if not q then q = {} tQueue[k] = q HD.untold(k, s) end q[#q + 1] = s end
    end
  end
end
HD.send = out
-- Was this change one of placed parts only, all of it seen when the parts of two zoos are compared (mend.lua)? The ground levelled under a
-- building is not, nor a colour given to a part that did not move. A game that loaded the zoo since cannot undo it: its parts are compared
-- then, where the whole zoo was sent again.
-- bSets: with their colours and settings too (ownundo.lua reads those before they change)
HD.partsOnly = function(s, bSets)
  local sHead = s:match("^%u+")
  if sHead == "DELETE" then return true end
  if not HD.tPartMsg[sHead] then return false end
  local sIn = sHead == "PARTS" and s:sub(7) or s:gsub("|", "\29")
  for sItem in (sIn .. "\30"):gmatch("(.-)\30") do
    local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
    local sT = b[#b]:match("^T(%d*)")
    if sT and sT ~= "" and tonumber(sT) ~= ed.TerrainActionType_None then return false end
    if b[1] == "MOVE" then local n = #b - (sT and 1 or 0) if n ~= 12 and not (bSets and n == 14) then return false end
    elseif b[1] ~= "PLACE" then return false end
  end
  return true
end
-- link.lua: was anything changed while the zoo was being saved? What it was, when that file goes to a guest all the same (MPZ.Coop.tDuring)
HD.mine = function(s)
  HD.nMine = (HD.nMine or 0) + 1
  local t = MPZ.Coop and MPZ.Coop.tDuring
  if t then
    for _, id in ipairs(HD.movesOf(tostring(s))) do t[#t + 1] = id end
    local c = tostring(s):match("^%u+")
    if c == "SET" or c == "TRACK" or c == "GATE" or c == "TRAINS" or c == "PIPE" or c and c:sub(1, 4) == "RIDE" then t.sOther = c end   -- (compared by nothing)
  end
end
HD.movesOf = function(s)   -- the parts moved, turned or painted by a message (numbers of the host): what no comparison of places shows
  local r = {}
  s = s:gsub("|MOVE\29", "\30MOVE\29")   -- (after a head: PARTS, or CHUNKS with its paths)
  for sId in ("\30" .. s):gmatch("\30%u*|?MOVE[|\29][\1\3]?(%d+)") do r[#r + 1] = math.tointeger(tonumber(sId)) end
  return r
end
-- f is called once every other game has answered: what this one told before is done there, and what they told before that is done here
HD.tSeen, HD.nSeen = {}, 0
-- A guest in the hub or loading the zoo changes nothing and reads what it is told later, in order: it is not waited for. fNo: called when one did
-- not answer in time.
HD.clear = function(nMost, f, fNo)
  local function off(k) local s = not MPZ.sCoopPeer and MPZ.Link and MPZ.Link.Status and MPZ.Link.Status(k) return s == "h" or s == "l" end
  HD.nSeen = HD.nSeen + 1
  local n, tk, n0 = HD.nSeen, peers(), MPZ.nTicks
  for _, k in ipairs(tk) do HD.tell(k, "SEEN|" .. n) end
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    while MPZ.nTicks - n0 < nMost do
      local b, tNow = true, {}
      for _, k in ipairs(peers()) do tNow[k] = true end
      for _, k in ipairs(tk) do if tNow[k] and (HD.tSeen[k] or 0) < n and not off(k) then b = false end end
      if b then f() return end
      if api.task.YieldFrame() or bStop then return end
    end
    L("no answer from every player in time: nothing done")
    if fNo then fNo() end
  end)
end
HD.kind = function(sKey, s)
  local t = HD.US.tKind
  if HD.US.tLoose[sKey] ~= false then HD.US.tLoose[sKey] = HD.partsOnly(s, true) end
  if t[sKey] == false then return end
  if not HD.partsOnly(s) then t[sKey] = false return end
  t[sKey] = t[sKey] or {}
  for _, id in ipairs(HD.movesOf(s)) do table.insert(t[sKey], id) end
end
-- of an undo a guest refused ("name~number,..."): were they all changes of parts only? The parts they moved, or nil
HD.kindsOf = function(sNames)
  local n, r = 0, {}
  for sKey in tostring(sNames or ""):gmatch("([^,]+)~%d+") do
    local t = HD.US.tKind[sKey]
    n = n + 1
    if not t then return nil end
    for _, id in ipairs(t) do r[#r + 1] = id end
  end
  return n > 0 and r or nil
end
-- to one peer only, in its turn. bKey: a change with a name of its own (undosync.lua)
HD.tell = function(k, s, bKey)
  if bKey then local x = type(bKey) == "string" and bKey or HD.US:Key() HD.kind(x, s) s = s .. "\31" .. x end   -- (a string: that name, heal.lua)
  local q = tQueue[k]
  if q then HD.ofPlaces(s, function(id) HD.aside(k, id) HD.nowNew(k, id, true) end) end
  HD.delGoes(k, s)
  if q or not trySend(k, s) then if not q then q = {} tQueue[k] = q HD.untold(k, s) end q[#q + 1] = s end
end
-- the answer to a PLACE or PARTS came: the numbers it brought may free what waits
local function answered(k, ids)
  local tP, t = tPend[k], HD.tOldAns[k]
  for _, id in ipairs(ids) do
    if tP then tP[id] = nil if t and t[id] then tP[t[id]] = nil end end
    if t then t[id] = nil end
  end
  flush(k)
end
local function lateFlush()   -- an answer that never came: no reason to keep the rest back
  local t = api.time.GetTotalTimeUnscaled()
  for k, tP in pairs(tPend) do
    local b = false
    if MPZ.bFrozen or HD.off(k) then for id, t0 in pairs(tP) do tP[id] = t0 < 0 and -t or t end end   -- (one of the two is in the hub: the answer comes once it is back)
    for id, t0 in pairs(tP) do if t - math.abs(t0) > 30 then tP[id] = nil b = true end end
    if b then flush(k) return end
  end
end
MPZ.CoopFlush = flush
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
    if pt ~= nil then MPZ.tDead[pt] = nil end
    return wt, pt
  end
  rawset(undo, "PreviewChangeList", MPZ.tUndoNil.PreviewChangeList)
end
for k, v in pairs({ IsOperationComplete = true, CanCommitPreview = false, CanCommitPreviewApprox = false, GetCommitFailReasons = 0, CancelPreview = 1, CommitPreview = 1, IsOnlyTooExpensiveReason = false }) do
  if type(undo[k]) == "function" and undo[k] ~= MPZ.tUndoNil[k] then
    local prev = undo[k]
    MPZ.tUndoNil[k] = function(x, ...)
      -- (the session is over and the tool closes: a preview given back after a peer action has another name for the game)
      local p = k == "CancelPreview" and x ~= nil and MPZ.tPrevLeft
      if p and p.ptTool == x and p.ptReal ~= nil then MPZ.tPrevLeft = nil return prev(p.ptReal) end
      if x ~= nil and MPZ.tDead[x] then x = nil end
      if type(x) == "table" then
        if v == true and x.fnDone then return x.fnDone() end
      elseif x ~= nil then return prev(x, ...) end
      if v == 0 then return {} elseif v == 1 then return nil end
      return v
    end
    rawset(undo, k, MPZ.tUndoNil[k])
  end
end
local prevPreview, prevCommit, prevUndo, prevRedo = undo.PreviewChangeList, undo.CommitPreview, undo.Undo, undo.Redo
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
HD.tUndoPrev = tUndoPrev   -- (for what is written above this line)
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
    tLoc = { ptReal = p.ptReal, ptTool = p.ptTool, wtPrev = p.wtPrev, bOld = true }   -- (no change list: release() does not give this one back)
    tAlias[p.ptTool] = tLoc
    L("local tool: the preview it had before this session is known again")
  end
end
-- The preview an action of another player has open, until it is committed or cancelled. The co-op left just then abandoned that
-- action half way, and its preview stayed open for ever: no tool got one any more, and the game stopped when the next one was
-- taken in hand (two PCs, 25/12/2026, the host leaving during a series of edits). It is closed once it is made (never
-- before, see acquire), by a task of its own: the session is over, or another has begun in the same zoo.
HD.tPrev0 = { prevPreview, prevCommit }
prevPreview = function(...)
  local wt, pt = HD.tPrev0[1](...)
  if bRemote and pt ~= nil then HD.tPeer = { wt = wt, pt = pt } end
  return wt, pt
end
-- sName: the name of the change of this player being made. One received has the name its message came with (HD.tKeys); without a
-- name (the tests give some to one game only), it is one nobody else hears of.
prevCommit = function(pt, sName, ...)
  if HD.tPeer and HD.tPeer.pt == pt then HD.tPeer = nil end
  local wt = HD.tPrev0[2](pt, ...)
  local t = sName and { sName } or HD.tKeys
  if not t or not t[1] then t = { HD.US:Key() } HD.US:Quiet(t[1]) end
  HD.US:Made(t)
  -- (told to the others, then undone by one of them before it was made here: a commit asked during an action of another player)
  if HD.US:Next() == "UNDO" and MPZ.Coop.tInject then local q = MPZ.Coop.tInject q[#q + 1] = { k = 0, s = "UNDO|+" } end
  return wt
end
-- What each step for undo holds (undosync.lua). Kept from one session to the next in the same zoo: the game keeps its steps too.
do
  local t = MPZ.tUndoSync
  if not t or t.sWorld ~= HD.worldName() or t.sWorld == "?" then
    -- (the name of this game among the players, for this zoo: nothing of the player in it)
    local h, s = 5381, tostring({}) .. tostring(api.time.GetTotalTimeUnscaled()) .. tostring(MPZ.nTicks) .. tostring(MPZ.sCoopPeer ~= nil)
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
    t = { sWorld = HD.worldName(), US = dofile(MPZ.sBase .. "undosync.lua").New(string.format("%x", h)) }
    MPZ.tUndoSync = t
  end
  HD.US = t.US
end
-- the number of the last step, as it was left in it (Checkpoint); a step this mod did not see has none
HD.undoCheck = function()
  local function num(fn) local ok, t = pcall(fn) return ok and type(t) == "table" and rawget(t, "nMpzStep") or nil end
  if not HD.US:Check(num(api.undo.GetCheckpointData)) then L("undo: the steps of the game are not the ones known, forgotten") end
end
HD.undoData = function(t, bRide) t.nMpzStep = HD.US:Mark(bRide) return t end
-- the name of the change this player is about to make, for a message that goes before it (setsync.lua: the colours of a staff uniform)
HD.nextName = function() HD.sNext, HD.nNext = HD.US:Key(), MPZ.nTicks return HD.sNext end
HD.nLater = 0   -- changes of this player that are made, but told a moment later
HD.peerLeft = function()
  local p, sW = HD.tPeer, HD.worldName()
  HD.tPeer = nil
  if not p or sW == "?" then return end
  MPZ.tPeerLeft = p
  local function over()
    if MPZ.tPeerLeft ~= p or HD.worldName() ~= sW then return true end
    if p.wt ~= nil and not tUndoPrev.IsOperationComplete(p.wt) then return false end
    MPZ.tPeerLeft = nil
    L("the preview of an action left half way is taken away")
    HD.cancel(p.pt)
    return true
  end
  if over() then return end
  api.task.Spawn(function() for _ = 1, 1200 do if api.task.YieldFrame() or over() then return end end end)
end
HD.cancel = function(pt)
  if HD.tPeer and HD.tPeer.pt == pt then HD.tPeer = nil end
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
  local sl = { cl = cl, ptTool = {}, bTicket = true }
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
  local nGone = HD.partGone(sl.cl)
  if nGone then HD.putDown(sl, nGone) return end
  local wt, pt = prevPreview(sl.cl)
  if pt ~= nil then
    sl.ptReal, sl.wtPrev, sl.bRedo = pt, wt, nil
    L("local tool: its preview is made")
    if sl.bCommit then prevCommit(pt, sl.sName) if tLoc == sl then tLoc = nil end end
  else
    sl.nTry = (sl.nTry or 0) + 1
    if sl.nTry > 600 then sl.bRedo = nil L("could not make the local preview") end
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
  if HD.partGone(cl) then HD.bPutDown = true return nil, nil end   -- (taken away while the tool waited to ask: the pump closes it)
  HD.tLast = HD.tLast or setmetatable({}, { __mode = "v" })
  HD.tLast[1] = cl
  HD.tLast[2] = HD.mode()   -- (which tool showed it)
  local wt, pt = prevPreview(cl, ...)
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
  -- (the parts of a preview that is not there: "none", where the game answers nil and its tools count them without a look.
  -- Stays after the session, as MPZ.tUndoNil: the co-op left while the preview of an open tool was taken away stopped the
  -- game at the next frame, two PCs, 25/12/2026)
  local pp = api.world.GetWorldAPIs().scenery_puppets
  local prev = pp and pp.PlacementIDToAllEntityIDs
  if type(prev) == "function" and prev ~= MPZ.fnPartsNil then
    MPZ.fnPartsNil = function(...) local r = prev(...) if r == nil then return {} end return r end
    rawset(pp, "PlacementIDToAllEntityIDs", MPZ.fnPartsNil)
  end
end
rawset(undo, "CancelPreview", function(pt, ...)
  if not bRemote then clearUncovered() elseif HD.tPeer and HD.tPeer.pt == pt then HD.tPeer = nil end
  local sl = not bRemote and tAlias[pt]
  if not sl then return tUndoPrev.CancelPreview(pt, ...) end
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
for _, k in ipairs({ "CanCommitPreview", "CanCommitPreviewApprox", "GetCommitFailReasons", "IsOnlyTooExpensiveReason" }) do
  if tUndoPrev[k] then rawset(undo, k, function(pt, ...)
    if k ~= "GetCommitFailReasons" and not bRemote and MPZ.Link and MPZ.Link.Handing and MPZ.Link.Handing() then return false end
    local sl = not bRemote and tAlias[pt]
    if not sl and not bRemote and pt ~= nil and type(pt) ~= "table" and tLoc == nil and tUndoPrev.IsPreviewingChangeList() then sl = learn(pt) end
    if not sl then return tUndoPrev[k](pt, ...) end
    HD.asked(sl)
    if not sl.ptReal or sl.bRedo then
      -- "not known yet" while it is suspended, "no" once it will not come back. The reasons are always a list: the game's message reads it as it is,
      -- and "nothing" stopped the track editor for good, its handles on the screen, until the game was started again (GMoon777, 28/12/2026)
      if k == "GetCommitFailReasons" or sl.bDropped and not bSusp or sl.bTicket and not ((bSusp or sl.bRedo) and tLoc == sl) then return tUndoPrev[k](nil) end
      return nil
    end
    return tUndoPrev[k](sl.ptReal, ...)
  end) end
end
-- The track editor asks only once whether its piece can be put down: a click in the moment another player's change is made was refused. Its own way
-- of waiting for the answer is used first, and the piece is put down after that change.
do
  local ok, T = pcall(require, "Editors.Track.TrackEditSelection")
  local prev = ok and type(T) == "table" and rawget(T, "CommitPreview")
  if type(prev) == "function" then
    HD.tTrackTool = { T, prev }
    rawset(T, "CommitPreview", function(self, ...)
      local sl = self.changelist and self.previewToken ~= nil and tAlias[self.previewToken]
      if sl and not sl.ptReal and not sl.bDropped and not bStop then
        L("track editor: a piece put down during another player's change waits for it")
        self:CanCommitPreview()
      end
      return prev(self, ...)
    end)
  end
end
-- The track editor works in a coroutine of its own, and an error in there is told to nobody: it stays on the screen, takes no click and no Escape, and
-- nothing else can be opened until the game is started again. The error is written in the log, and the editor is closed.
do
  local ok, T = pcall(require, "Editors.Track.TrackEditMode")
  local prev = ok and type(T) == "table" and rawget(T, "Run")
  if type(prev) == "function" then
    HD.tTrackRun = { T, prev }
    rawset(T, "Run", function(self)   -- (as the game's own, which does not look at what comes back)
      self.run = coroutine.create(self.MainRun)
      local okR, err = coroutine.resume(self.run, self)
      while okR and coroutine.status(self.run) ~= "dead" do
        local a, b = coroutine.yield()
        okR, err = coroutine.resume(self.run, a, b)
      end
      if not okR then L("track editor: THE GAME'S TOOL STOPPED: " .. tostring(err)) end
      while true do coroutine.yield() end
    end)
  end
end
HD.trackWatch = function()   -- every frame: an editor that has stopped is closed, as the game does when its ride is gone
  local BU = require("Editors.Shared.BaseUIMode")
  local bDead = false
  for _, B in ipairs({ BU, require("Editors.Shared.BaseEditMode") }) do
    local ok, b = pcall(function()
      local m = api.world.GetWorldAPIs().ModeHelperComponent:GetCurrentMode(B.GetModeHelperEntity())
      local cr = type(m) == "table" and rawget(m, "tActiveData") and rawget(m, "run")
      return type(cr) == "thread" and coroutine.status(cr) == "dead" and not rawget(m, "bStopRunning")
    end)
    bDead = bDead or ok and b
  end
  if not bDead then HD.nTrackDead = nil return end
  HD.nTrackDead = (HD.nTrackDead or 0) + 1
  if HD.nTrackDead % 300 ~= 20 or HD.nTrackDead > 1300 then return end   -- (it may be closing on its own; and once more every few seconds, five times, should it stay)
  local ok, err = pcall(function() BU.SetNewMode("Select") end)
  L("track editor: it has stopped, it is closed -> " .. tostring(ok) .. (ok and "" or " " .. tostring(err)))
  if HD.nTrackDead == 20 and MPZ.Lobby and MPZ.Lobby.Announce then
    pcall(MPZ.Lobby.Announce, "L'éditeur de rails s'était arrêté : il a été fermé, vous pouvez le rouvrir.", "The track editor had stopped working: it has been closed, you can open it again.", true)
  end
end
rawset(undo, "IsPreviewingChangeList", function(...)
  if bRemote then return tUndoPrev.IsPreviewingChangeList(...) end
  return bSusp or tUndoPrev.IsPreviewingChangeList(...)
end)
-- called by a peer-action handler before it previews: takes the preview away from the local tool
local function acquire()
  bSusp = true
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
      sl.bGiven = true
      -- (the tool may have been closed during that wait, and have taken its preview away itself: the game stops when the same
      -- preview is cancelled twice. Two PCs, 25/12/2026: another tool opened during a series of undos.)
      if sl.ptReal then sl.wtDone = HD.cancel(sl.ptReal) end
      sl.ptReal = nil
      n = 0
      while sl.wtDone and not api.undo.IsOperationComplete(sl.wtDone) and n < 600 do coroutine.yield() n = n + 1 end
      if n >= 600 then L("local tool: its preview was not taken away after 600 frames, the peer action goes on") end
    end
    local bBusy = tUndoPrev.IsPreviewingChangeList()
    if bBusy then coroutine.yield() end   -- (a preview nobody told this session about: learnt when its tool asks about it)
  until not bBusy
end
-- A path in a player's hand is worked out where its end moves only: given back as it was after another player's path or ground came across it,
-- and laid without a move, it was the path of the ground before: 31 cells were not the same in the two games (two PCs, 26/12/2026). Its end is
-- moved a little and put back, before the preview is asked for again: the game works it out on what is there now.
HD.workedOutAgain = function(cl)
  local rec = cl ~= nil and not MPZ.bNoRefresh and tOwner[cl]
  for _, sp in ipairs(rec and rec.tSplines or {}) do
    local h = sp.h and sp.h[1]
    if h ~= nil then
      local ok, err = pcall(function()
        local tr = sp.obj:GetTransform()
        local p = tr:GetPos()
        for _, v in ipairs({ p + Vector3:new(0.25, 0, 0.25), p }) do
          h:BeginVolumeModificationsBlock()
          local okS, errS = pcall(function() sp.obj:SetTransform(tr:WithPos(v), {}) end)
          h:EndVolumeModificationsBlock()
          if not okS then error(errS, 0) end
        end
      end)
      L("local tool: its path is worked out again -> " .. tostring(ok) .. (ok and "" or " " .. tostring(err)))
    end
  end
end
-- What this player holds may be demolished by another player, or undone. Its change list names a part that is gone then, and such a part must never reach
-- the game (see H.DELETE): the preview could not be given back, and every action received after that failed the same way until the tool was closed.
HD.partGone = function(cl)   -- a part this change list moves or demolishes that is not in the zoo any more
  local rec = cl ~= nil and tOwner[cl]
  if not rec then return nil end
  local function gone(id) return type(id) == "number" and PL:GetPartResourceName(id) == nil end
  for id in pairs(rec.tIds or {}) do if gone(id) then return id end end
  for _, id in ipairs(rec.tDel or {}) do if gone(id) then return id end end
end
HD.putDown = function(sl, nGone)   -- the tool is closed, its slot is free
  L("local tool: part " .. tostring(nGone) .. " in hand is gone, the tool is put down")
  HD.bPutDown = nil
  local rec = sl and sl.bCommit and tOwner[sl.cl]
  if sl then sl.bDropped, sl.bPut, sl.bRedo = true, true, nil end
  if HD.tLast then HD.tLast[1] = nil end
  local bWas = bRemote
  bRemote = false   -- (what the tool cancels now is this player's own preview)
  local ok, err = pcall(function() require("Editors.Shared.BaseEditMode").SetNewMode("Select") end)
  bRemote = bWas
  if not ok then L("local tool: not put down: " .. tostring(err)) end
  if sl and tLoc == sl then tLoc = nil end   -- (a tool that waits for its preview is told that it is over)
  -- (already placed for its tool, with other parts in it: the others were told of all of them)
  if rec and #rec.tObjs + #rec.tDel > 1 then HD.uncovered("a change of this player, a part of it was taken away meanwhile") end
end
-- called when the handler is over: gives the local tool its preview back
local function release()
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
  -- (between two previews of a tool, the last one it showed tells what it holds)
  if not (sl and (sl.ptReal or sl.bDropped)) then
    local nGone
    if sl then nGone = HD.partGone(sl.cl) elseif HD.tLast and HD.tLast[2] == HD.mode() then nGone = HD.partGone(HD.tLast[1]) end   -- (the tool that showed it was closed: another one is not to be put down for it)
    if nGone then HD.putDown(sl, nGone) end
  end
  if sl and not sl.ptReal and not sl.bDropped and not sl.cl then
    sl.bDropped = true
    L("local tool: its preview is not given back (opened before this session): the tool makes a new one when it moves")
  end
  if sl and not sl.ptReal and not sl.bDropped and HD.fenceGone and HD.fenceGone(sl.cl) then
    L("local tool: the fence in hand hangs on a piece that is gone, " .. (sl.bCommit and "it is not placed" or "the tool makes a new one"))
    sl.bDropped = true
    if sl.bCommit then   -- (nobody was told of it: HD.fenceMade)
      tLoc = nil
      HD.nHandCheck = MPZ.nTicks + 60   -- (its tool selects what it believes it made)
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Un autre joueur vient de retirer la clôture sur laquelle vous construisiez.", "Another player has just taken away the fence you were building on.", true) end
    end
  end
  if sl and not sl.ptReal and not sl.bDropped then
    L("local tool: its preview is given back")
    sl.bRedo = nil
    HD.workedOutAgain(sl.cl)
    local wt, pt = prevPreview(sl.cl)
    local n = 0
    while (wt == nil or pt == nil) and n < 600 and tLoc == sl do coroutine.yield() n = n + 1 wt, pt = prevPreview(sl.cl) end
    if pt ~= nil and tLoc == sl then
      sl.ptReal = pt
      sl.wtPrev = wt
      HD.tPeer = nil   -- (this one is the tool's)
      L("local tool: preview back after " .. n .. " frame(s)")
      if sl.bCommit then
        L("commit asked during a suspension: done now")
        prevCommit(pt, sl.sName)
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
-- the safety net: a change this file cannot describe to the others ends with the whole zoo being shared (link.lua)
HD.uncovered = function(sWhy) return uncovered(sWhy) end
-- the host changed a part no guest has a number for: they look at what they have (once the change is made: their question waits its turn)
-- A guest did: its own comparison tells the host what it changed. bGone: taken away
HD.mendAll = function(id, sName, bGone)
  if not MPZ.Mend or MPZ.bNoMend then return end
  if not MPZ.sCoopPeer then
    HD.nMendable = (HD.nMendable or 0) + 1
    HD.tMended[#HD.tMended + 1] = { id = id, s = sName }
    for _, k in ipairs(peers()) do MPZ.Mend.Force(k, { id }) end
    return
  end
  local tAt
  if bGone then
    for _, p in ipairs(tStartParts or {}) do if p.id == id and p.s:lower() == tostring(sName):lower() then tAt = p break end end
    if not tAt then return end
  end
  HD.nMendable = (HD.nMendable or 0) + 1
  HD.tMended[#HD.tMended + 1] = { id = id, s = sName, tAt = tAt }
  MPZ.Mend.Want(id, sName, tAt)
end
HD.tMended = {}   -- those of the change that is being made
-- The game undid its last step, or did it again (undosync.lua). The changes in it that were put right by comparing the parts are unknown to the
-- others under their name: those parts are compared once more
HD.took = function(sWhat, tDone)   -- (tDone: what US:Took said, when it was asked already)
  local t, tAll, sDone
  if tDone then t, tAll, sDone = tDone[1], tDone[2], tDone[3] else t, tAll, sDone = HD.US:Took(sWhat) end
  if t and MPZ.OwnUndo then MPZ.OwnUndo.Took(sDone, tAll) end
  if t and HD.fixedAgain then HD.fixedAgain() end
  if t and MPZ.PartSet and MPZ.PartSet.Back then MPZ.PartSet.Back(sDone, tAll) end
  for _, k in ipairs(MPZ.Mend and not MPZ.bNoMend and tAll or {}) do
    for _, x in ipairs(HD.US.tMend[k] or {}) do
      local bHere = tostring(PL:GetPartResourceName(x.id)):lower() == tostring(x.s):lower()   -- (see ownundo.lua: a building goes by two names)
      if MPZ.sCoopPeer then if bHere then MPZ.Mend.Want(x.id, x.s) elseif x.tAt then MPZ.Mend.Want(x.id, x.s, x.tAt) end
      else for _, p in ipairs(peers()) do MPZ.Mend.Force(p, bHere and { x.id } or {}) end end
    end
  end
  return t
end
-- The roofs of the habitats: the change list does not say what is asked for which habitat, so what the tool asks it is noted. Not one
-- message told of a roof before (25/12/2026): it was in one game only. Noted for the last few change lists only, forgotten once told
-- and with the zoo: a change list of a zoo that is gone must not be kept (link.lua, DropWorld).
HD.tRoofs, HD.tRoofHook = {}, nil
C.roofs = function(b)
  local m = getmetatable(b)
  local t = m and m.__index
  if HD.tRoofHook or type(t) ~= "table" then return end
  HD.tRoofHook = { t = t }
  local function note(b, c, nID, d)
    local r
    for _, x in ipairs(HD.tRoofs) do if x.b == b then r = x end end
    if not r then
      if #HD.tRoofs >= 4 then table.remove(HD.tRoofs, 1) end
      r = { b = b, t = {} }
      HD.tRoofs[#HD.tRoofs + 1] = r
    end
    if c == "Z" then r.t = {} elseif nID ~= nil then r.t[nID] = { c = c, d = HD.roofData(d) } end
  end
  for k, c in pairs({ AddRoof = "A", ChangeRoof = "C", RemoveRoof = "R", Clear = "Z" }) do
    local prev = rawget(t, k)
    if type(prev) == "function" then
      HD.tRoofHook[k] = prev
      rawset(t, k, function(self, x, y, ...)
        if not bStop and not bRemote then pcall(note, self, c, x, y) end
        return prev(self, x, y, ...)
      end)
    end
  end
end
-- How far a selection of fences is pulled, in height: only some of its posts follow it, so the others are told (HD.selMoved). Called at
-- each frame while the tool is in hand: the last one is kept, for the change list it was made for.
do
  local hb = api.world.GetWorldAPIs().habitatboundary
  local prev = hb and hb.MultiSelectMove   -- (not rawget: the game puts its functions in this table when they are first asked for)
  if type(prev) == "function" then
    tVolPrev["hb:MultiSelectMove"] = prev
    rawset(hb, "MultiSelectMove", function(self, tSel, v, e, ...)
      if not bStop and not bRemote then pcall(function() HD.selLast = { b = e.oHabitatBoundaryChangeList, y = v:GetY() } end) end
      return prev(self, tSel, v, e, ...)
    end)
  end
end
-- the data of a roof, flat: "d" + the name; its colours as those of a panel (HD.colours)
HD.roofData = function(t)
  local d = {}
  for x, v in pairs(type(t) == "table" and t or {}) do
    local ty = type(v)
    if ty == "number" or ty == "string" or ty == "boolean" then d["d" .. tostring(x)] = v
    elseif x == "tFlexiColours" and ty == "table" then
      for y, c in pairs(v) do
        local tc = type(c)
        if tc == "number" or tc == "string" or tc == "boolean" or tc == "vector3" then d["dfx" .. (type(y) == "number" and "n" or "s") .. tostring(y)] = c end
      end
    end
  end
  return d
end
HD.roofForget = function(b) for i = #HD.tRoofs, 1, -1 do if HD.tRoofs[i].b == b then table.remove(HD.tRoofs, i) end end end
-- Before the change is made: what was asked, and the roofs the game itself lists as changed or removed (a fence changed under a roof, a
-- selection taken away or painted as a whole). tHab: the number of each habitat -> its name in every game.
HD.roofList = function(b, tHab)
  local WA = api.world.GetWorldAPIs()
  local hb, tAsked, r = WA.habitatboundary, {}, {}
  for _, x in ipairs(HD.tRoofs) do if x.b == b then tAsked = x.t end end
  for nID, o in pairs(tAsked) do
    if not tHab[nID] then return nil end
    o.d.k, o.d.h = o.c, tHab[nID]
    r[#r + 1] = { nID = nID, s = enc(o.d) }
  end
  for eRoof, eHab in pairs(b.GetHabitatEntityIDsForChangedRoofs and b:GetHabitatEntityIDsForChangedRoofs() or {}) do
    local nID = WA.habitat:GetHabitatIDFromEntityID(eHab)
    if nID and not tAsked[nID] then
      local eNow = hb:GetRoof(eHab)
      r[#r + 1] = { nID = nID, h = tHab[nID], bSee = true, sWas = eNow ~= nil and enc(HD.roofData(hb:GetRoofChangeListData(eNow))) or "" }
    end
  end
  for _, eRoof in pairs(b.GetRemovedRoofEntityIDs and b:GetRemovedRoofEntityIDs() or {}) do
    local nID = hb:GetRoofHabitat(eRoof)
    if nID and not tAsked[nID] then
      -- (its habitat may be going with it, and be in no list any more: it stood where its gate does)
      local h = tHab[nID]
      for _, o in pairs(not h and b.GetRemovedAttachableProps and b:GetRemovedAttachableProps() or {}) do
        local d = o:GetAllData()
        if d.nHabitatID == nID then h = f9(d.vPos:GetX()) .. "," .. f9(d.vPos:GetY()) .. "," .. f9(d.vPos:GetZ()) .. "#1" end
      end
      if not h then return nil end
      r[#r + 1] = { nID = nID, s = enc({ k = "R", h = h }) }
    end
  end
  return r
end
-- ... and once it is made: a roof that only follows its fence follows it in the other games as well
HD.roofText = function(tList)
  local WA = api.world.GetWorldAPIs()
  local hb, tE, r = WA.habitatboundary, {}, {}
  for _, e in pairs(WA.habitat:GetHabitats() or {}) do tE[WA.habitat:GetHabitatIDFromEntityID(e)] = e end
  for _, x in ipairs(tList) do
    if x.s then r[#r + 1] = x.s
    elseif x.h and tE[x.nID] then
      local eNow = hb:GetRoof(tE[x.nID])
      if eNow ~= nil then
        local d = HD.roofData(hb:GetRoofChangeListData(eNow))
        if enc(d) ~= x.sWas then d.k, d.h = "C", x.h r[#r + 1] = enc(d) end
      end
    end
  end
  table.sort(r)
  return table.concat(r, "~")
end
-- what the numbers of the habitats are in every game: the number of each here -> its name ("place#rank")
HD.habitatNames = function()
  local H, t = api.world.GetWorldAPIs().habitat, {}
  for _, e in pairs(H:GetHabitats() or {}) do
    local n = H:GetHabitatIDFromEntityID(e)
    if n and MPZ.SetSync then t[n] = MPZ.SetSync.Key(e) end
  end
  return t
end
-- the pillar standing there: found in space (one that holds nothing yet belongs to no habitat), else among those of the habitats
HD.pillarAt = function(v)
  local WA = api.world.GetWorldAPIs()
  local best, nBest = nil, 0.3
  local function look(o)
    local ok, d = pcall(function() return o:GetAllData() end)
    if ok and type(d) == "table" and d.vBasePos then
      local n = (d.vBasePos - v):Length()
      if n < nBest then best, nBest = o, n end
    end
  end
  for _, e in ipairs(WA.spatial:CylinderQuery(v:PlusY(-1.5), v:PlusY(3), 0.6, WA.spatial.Flag_HabitatBoundary, 0, 512) or {}) do
    local ok, bHit, _, _, _, oPillar = pcall(WA.habitatboundary.GetBoundaryObjectFromEntity, WA.habitatboundary, e)
    if ok and bHit and oPillar then look(oPillar) end
  end
  if best then return best end
  for _, h in pairs(WA.habitat:GetHabitats() or {}) do
    local ok, t = pcall(function() return WA.habitatboundary:GetBoundaryObjectsForHabitat(WA.habitat:GetHabitatIDFromEntityID(h)) end)
    for o in pairs(ok and type(t) == "table" and t.tRoofPillars or {}) do look(o) end
  end
  return best
end
-- the paths, the ground or the water are not the same there: put right in the background (heal.lua). The zoo is shared only when that fails.
HD.heal = function(sWhy, bLakes, k, sPos)
  if MPZ.Heal and not MPZ.bNoHeal then
    local ok, b = pcall(MPZ.Heal.Look, sWhy, sPos, bLakes)
    if ok and b then return end
    if not ok then L("heal: " .. tostring(b)) end
  end
  uncovered(sWhy, k)
end
-- k: the only player whose zoo differs, when it is known: the host sends it the zoo again, nobody else loads anything; a guest whose action the
-- host could not make asks for the host's zoo (that action is lost, instead of everybody loading a zoo for it)
uncovered = function(sWhy, k)
  if MPZ.bCoopMute then return end
  L("NOT COVERED: " .. sWhy)
  local K = MPZ.Link
  if k and K and K.sRole == "host" and K.Differs then pcall(K.Differs, k, sWhy) return end
  if k and K and K.sRole == "guest" and K.AskSoon then pcall(K.AskSoon, sWhy) return end
  if MPZ.Link and MPZ.Link.sRole and MPZ.Link.ShareZoo then pcall(MPZ.Link.ShareZoo, "a change no message describes (" .. sWhy .. ")", 20) end
end
do
  local st = api.world.GetWorldAPIs().staff   -- the outfit of one member of the staff: not worth a reload
  for _, k in ipairs({ "SetFlexiColourForTag", "ResetFlexiColourForTag" }) do
    local prev = st and st[k]
    if type(prev) == "function" then tVolPrev["st:" .. k] = prev rawset(st, k, function(...) if not bRemote then MPZ.nQuietCommit = MPZ.nTicks end return prev(...) end) end
  end
  local hb = api.world.GetWorldAPIs().habitatboundary
end
rawset(undo, "CommitPreview", function(pt, ...)
  local sName
  if not bRemote and tAlias[pt] and tAlias[pt].bPut then L("local tool: placed something that is gone, nothing is done") tAlias[pt] = nil return nil end   -- (nor told)
  if not bRemote then
    if HD.tLast then HD.tLast[1] = nil end
    if HD.tHeld then HD.held() end   -- (another change comes: the step marked after it is not the one of the gate)
    local nSent0, nLost0, nMend0 = tStats.nSent, tStats.nLost or 0, HD.nMendable or 0
    MPZ.bInCommit, HD.tMended = true, {}
    HD.sKey = HD.US:Key()
    sName = HD.sKey
    local sNext = HD.sNext and MPZ.nTicks - HD.nNext < 600 and HD.sNext
    HD.sNext = nil
    HD.nCommits = HD.nCommits + 1
    if MPZ.Link and MPZ.Link.StillBuilding then MPZ.Link.StillBuilding() end
    local ok, err = pcall(function()
      local rec = tOwner[pt]
      if not rec and tLake[pt] then
        -- a lake added to a list of lakes to empty (the demolition tool) is in rec-less lists too: only the first is known
        out(tLake[pt]) return
      end
      if not rec then L(tPost[pt] and "commit of what the game adds after a placement (the other games make their own)" or "commit of unknown change list") return end
      if rec.tTrack and rec.tTrack.track then
        local okE, sR = pcall(function() return MPZ.SetSync.RideKey(api.track.GetTrackEntity(rec.tTrack.track)) end)
        if okE and sR then HD.tRideMine[sR] = (HD.tRideMine[sR] or 0) + 1 end
      end
      if rec.tTrack then HD.rideDone(rec.tTrack.sKind ~= "GATE" and rec.tTrack.sKey or nil) end
      -- the tools that work on a selection hold the ride in a composite: moved, removed with it (demolition), or given a colour
      if rec.tTrack and rec.tTrack.sKind == "RIDEMOVE" and not rec.tTrack.sBad then
        local tT = rec.tTrack
        if tDestroyed[tT.comp] then tT.sKind = "RIDEDEL"
        else
          local okM, sM, x, sAct = pcall(HD.rideMove, tT.comp)
          if okM and sM and x == true then rec.tTrack = nil   -- (nothing moved: said below that nothing is known in it)
          elseif okM and sM then tT.sMove, tT.sAct = sM, sAct
          else tT.sBad = "movement: " .. tostring(okM and x or sM) end
        end
      end
      if rec.tTrack and MPZ.TrackMsg and not rec.tTrains and not rec.bcl and not rec.nFlat and not fnAfterCommit
        and #rec.tObjs + #rec.tDel + #rec.tChunks + #rec.tTerOps + #rec.tVolDel + #rec.tOutlines + #rec.tSplines == 0 then
        local tT = rec.tTrack
        if MPZ.TrackMsg.tAfter[tT.sKind] and not tT.sBad then
          if tT.comp then tT.sAt = xform(tT.comp) tT.sAct = tostring(tTerAct[tT.comp] or "") end
          fnAfterCommit = function()
            local okT, sMsg, sWhy = pcall(MPZ.TrackMsg.Text, tT, rec)
            if okT and sMsg and #sMsg < 200000 then out(sMsg) HD.trackLater(tT.track)()
            else uncovered("a track this game could not describe: " .. tostring(okT and sWhy or sMsg):sub(1, 120)) end
          end
          return
        end
        local okT, sMsg, sWhy = pcall(MPZ.TrackMsg.Text, tT, rec)
        if okT and sMsg and tT.sKind == "GATE" then
          local n0 = HD.nCkpt
          fnAfterCommit = function() HD.hold(sMsg, n0) end
          return
        end
        if okT and sMsg and #sMsg < 200000 then
          out(sMsg)
          if rec.tTrack.sKind == "RIDEDEL" then HD.tRideGone[tostring(sMsg:match("^RIDEDEL|([^|]*)"))] = true end
          if rec.tTrack.sKind ~= "RIDEDEL" then fnAfterCommit = HD.trackLater(rec.tTrack.track) end
          return
        end
        tStats.nLost = (tStats.nLost or 0) + 1 L("NOT SENT: a track: " .. tostring(okT and sWhy or sMsg)) return
      end
      -- a ride moved in the same selection as parts or pieces of path goes in their message: one change there as here
      local sRideItem
      if rec.tTrack and rec.tTrack.sKind == "RIDEMOVE" and rec.tTrack.sMove and not rec.tTrack.sBad and not rec.tTrains and not rec.nFlat and not rec.bcl
        and not fnAfterCommit and not rec.tBlueprint and not rec.tHandles and not rec.tStamp and #rec.tObjs + #rec.tChunks > 0
        and #rec.tDel + #rec.tTerOps + #rec.tVolDel + #rec.tOutlines + #rec.tSplines == 0 then
        sRideItem = "RIDE\29" .. rec.tTrack.sKey .. "\29" .. rec.tTrack.sMove .. "\29" .. tostring(rec.tTrack.sAct or "")
        for _, c in ipairs(rec.tChunks) do if tDestroyed[c.comp] then sRideItem = nil end end
      end
      if rec.tTrack and not sRideItem then tStats.nLost = (tStats.nLost or 0) + 1 L("NOT SENT: a ride changed with something else") end
      if rec.tTrains and #rec.tObjs + #rec.tDel + #rec.tChunks + #rec.tTerOps == 0 and not fnAfterCommit then   -- (one change here, one there)
        local t = {}
        for _, sK in ipairs({ "N", "S" }) do if rec.tTrains[sK] then t[#t + 1] = sK .. "|" .. rec.tTrains[sK] end end
        if #t == 1 then out("TRAINS|" .. t[1]) return end
      end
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
          out("HANDLES|" .. h.sDesc .. "|" .. HD.vcText() .. "|" .. sX .. "|" .. tostring(terAct(h.comp)) .. "|" .. h.sStyle)
          L("commit of path handles " .. h.sDesc:sub(1, 120) .. ", checked around " .. tostring(sPts))
          fnAfterCommit = HD.printLater(sPts)
        else L("commit of path handles the others cannot find again") end
        return
      end
      if rec.bcl then
        local ok, err = pcall(function()
          local b = rec.bcl
          local function data(o, nID) return HD.fenceData(o, nID, b) end
          local function list(g, f) local r = {} for _, o in pairs(b[g](b) or {}) do r[#r + 1] = f(o) end return table.concat(r, "~") end
          -- "P" + a post's place, "Q" + the two ends of a panel: the entity ids are not the same in every game
          -- "A" + the place of a gate: the gate of a habitat, the way in of an aquarium
          local function id(o) local d = o:GetAllData() return enc(d.vPos and (d.sPropName and "A" or "P") .. v3(d.vPos) or "Q" .. v3(d.vBasePosStart) .. ">" .. v3(d.vBasePosEnd)) end
          -- removed objects carry committed ids now; added ones only get theirs once the commit has completed
          local sRemPosts, sRemPanels = list("GetRemovedControlPosts", id), list("GetRemovedPanels", id)
          for _, g in ipairs({ "GetRemovedControlPosts", "GetRemovedPanels" }) do for _, o in pairs(b[g](b) or {}) do local n = o:GetAllData().nEntityID if n then MPZ.Coop.tFences[n] = nil end end end
          local sRemProps = b.GetRemovedAttachableProps and list("GetRemovedAttachableProps", id) or ""
          local tHab = HD.habitatNames()
          local tRoofs = HD.roofList(b, tHab)
          HD.roofForget(b)
          if not tRoofs then sUncovered = "a roof" tRoofs = {} end
          local function pil(o) return enc("I" .. v3(o:GetAllData().vBasePos)) end
          local tPn, tPc, sPr = {}, {}, {}
          for _, o in pairs(b.GetAddedRoofPillars and b:GetAddedRoofPillars() or {}) do tPn[#tPn + 1] = o end
          for _, o in pairs(b.GetRemovedRoofPillars and b:GetRemovedRoofPillars() or {}) do sPr[#sPr + 1] = pil(o) end
          for o, n in pairs(b.GetChangedNewRoofPillars and b:GetChangedNewRoofPillars() or {}) do tPc[#tPc + 1] = { pil(o), n } end
          sPr = table.concat(sPr, "~")
          -- What is changed where it stands (a panel made higher, of another kind, painted; a post pulled up or moved): the change
          -- list has it apart from what is added and removed, and it was sent to nobody until 25/12/2026. Named by where it was.
          local tCp, tCq = {}, {}
          for o, n in pairs(b.GetChangedNewControlPosts and b:GetChangedNewControlPosts() or {}) do tCp[#tCp + 1] = { id(o), n, o:GetAllData().nEntityID } end
          for o, n in pairs(b.GetChangedPanels and b:GetChangedPanels() or {}) do tCq[#tCq + 1] = { id(o), n, o:GetAllData().nEntityID } end
          -- A habitat is named by a panel of it this change leaves alone, and the side it is on: while a gate is being moved, the place of
          -- its habitat is already the new one.
          local tTouched = {}
          for _, g in ipairs({ "GetAddedPanels", "GetRemovedPanels" }) do for _, o in pairs(b[g](b) or {}) do tTouched[id(o)] = true end end
          for _, x in ipairs(tCq) do tTouched[x[1]] = true tTouched[id(x[2])] = true end
          local function habName(n)
            local okN, t = pcall(function() return api.world.GetWorldAPIs().habitatboundary:GetBoundaryObjectsForHabitat(n) end)
            for o in pairs(okN and type(t) == "table" and t.tPanels or {}) do
              local d = o:GetAllData()
              if (d.nLeftHabitatID == n) ~= (d.nRightHabitatID == n) then
                local s = id(o)
                if not tTouched[s] then return (d.nLeftHabitatID == n and "L" or "R") .. s:sub(2) end
              end
            end
            return tHab[n]
          end
          local bRoof = #tRoofs > 0 or #tPn + #tPc + #tCp + #tCq > 0 or sPr ~= ""
          local tP, tQ, tA = {}, {}, {}
          for _, o in pairs(b.GetAddedAttachableProps and b:GetAddedAttachableProps() or {}) do tA[#tA + 1] = o end
          for _, o in pairs(b:GetAddedControlPosts() or {}) do tP[#tP + 1] = o end
          for _, o in pairs(b:GetAddedPanels() or {}) do tQ[#tQ + 1] = o end
          if #tP + #tQ + #tA > 0 or sRemPosts .. sRemPanels .. sRemProps ~= "" or bRoof then
            local tDel = {}
            for _, g in ipairs({ "GetRemovedControlPosts", "GetRemovedPanels" }) do for _, o in pairs(b[g](b) or {}) do tDel[#tDel + 1] = o end end
            fnAfterCommit = function()
              local bMade, bPart = HD.fenceMade(tP, tQ, tDel)
              if not bMade then
                L("a fence this player placed was not made" .. (bPart and " as a whole" or ": nobody is told"))
                -- (what was taken away by another player meanwhile counts as made: the look at the fences, fencesame.lua, finds a real difference)
                if bPart and not (MPZ.FenceSame and not MPZ.bNoFenceSame) then uncovered("a fence of this player that was made in part") end
                return
              end
              local r1, r2, r3, tNums = {}, {}, {}, {}
              -- (the habitats that were there before this change, by their name: a number is not the same habitat in every game)
              local function nums(o) local d = o:GetAllData() for _, n in ipairs({ d.nHabitatID or 0, d.nLeftHabitatID or 0, d.nRightHabitatID or 0 }) do if tHab[n] then tNums[n] = true end end end
              for _, l in ipairs({ tA, tQ }) do for _, o in ipairs(l) do nums(o) end end
              for _, x in ipairs(tCq) do nums(x[2]) end
              for i, o in ipairs(tA) do r3[i] = data(o) end
              for i, o in ipairs(tP) do r1[i] = data(o) end
              for i, o in ipairs(tQ) do r2[i] = data(o) end
              for _, l in ipairs({ tP, tQ }) do for _, o in ipairs(l) do local n = o:GetAllData().nEntityID if n then MPZ.Coop.tFences[n] = n end end end
              MPZ.sLastBarrier = api.time.GetTotalTimeUnscaled()
              MPZ.sLastBarrierMsg = "BARRIER|" .. table.concat(r1, "~") .. "|" .. table.concat(r2, "~") .. "|" .. sRemPosts .. "|" .. sRemPanels .. "|" .. table.concat(r3, "~") .. "|" .. sRemProps   -- (tests read it)
              if bRoof or next(tNums) then
                local r4, r5, r8, sRoofs = {}, {}, {}, HD.roofText(tRoofs)
                for n in pairs(tNums) do r8[#r8 + 1] = enc(n .. "=" .. habName(n)) end
                table.sort(r8)
                for i, o in ipairs(tPn) do r4[i] = data(o) end
                for i, x in ipairs(tPc) do r5[i] = x[1] .. "~" .. data(x[2]) end
                local r6, r7 = {}, {}
                for i, x in ipairs(tCp) do r6[i] = x[1] .. "~" .. data(x[2], x[3]) end
                for i, x in ipairs(tCq) do r7[i] = x[1] .. "~" .. data(x[2], x[3]) end
                MPZ.sLastBarrierMsg = MPZ.sLastBarrierMsg .. "|" .. sRoofs .. "|" .. table.concat(r4, "~") .. "|" .. sPr .. "|" .. table.concat(r5, "~") .. "|" .. table.concat(r6, "~") .. "|" .. table.concat(r7, "~") .. "|" .. table.concat(r8, "~")
              end
              out(MPZ.sLastBarrierMsg)
            end
          end
        end)
        if not ok then L("barrier send error " .. tostring(err)) sUncovered = "a fence this game could not describe" end
      end
      L("commit objs=" .. #rec.tObjs .. " del=" .. #rec.tDel .. " splines=" .. #rec.tSplines .. " bp=" .. tostring(rec.tBlueprint ~= nil))
      -- a ride in a selection that was moved (a ride alone, or a colour given to a selection, are left as they were)
      if rec.tRideAt and not sRideItem and (#rec.tObjs > 0 or #rec.tChunks > 0) then
        local okR, sNow = pcall(xform, rec.tRideAt[1])
        if not okR or sNow ~= rec.tRideAt[2] then rec.bRide = true end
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
        local t, bAll, tNew = {}, true, HD.newIds(rec)
        for _, p in ipairs(rec.tObjs) do
          local id = p.obj:GetPlacementPartID()
          if p.sKind ~= "PLACE" and not known(id) and not HD.sentNow(id) then bAll = false break end
          local s = p.sKind == "PLACE" and "PLACE|" .. tostring(id) .. "|" .. tostring(p.sName) or "MOVE|\3" .. tostring(id) .. "\4"
          local nT = tTerAct[p.obj]
          if nT == nil and rec.comp ~= nil then nT = tTerAct[rec.comp] end
          t[#t + 1] = (s .. "|" .. xform(p.obj) .. partText(p) .. HD.lastField(nT, id, tNew)):gsub("|", "\29")
        end
        if sRideItem then t[#t + 1] = sRideItem end
        if not bAll or sRideItem and bChunkStill then L("path chunks moved with a part the others do not know: not described")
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
          if sRideItem then
            local fnP, fnT = fnAfterCommit, HD.trackLater(rec.tTrack.track)
            fnAfterCommit = function() fnP() fnT() end
          end
        end
      end
      if bMixed then   -- (sent above)
      elseif #rec.tObjs > 1 or sRideItem and #rec.tObjs > 0 then   -- together, so that one undo takes them all back there as here
        local t, tNew = {}, HD.newIds(rec)
        for _, p in ipairs(rec.tObjs) do
          local id = p.obj:GetPlacementPartID()
          local s = p.sKind == "PLACE" and "PLACE|" .. tostring(id) .. "|" .. tostring(p.sName) or "MOVE|\3" .. tostring(id) .. "\4"
          local nT = tTerAct[p.obj]
          if nT == nil and rec.comp ~= nil then nT = tTerAct[rec.comp] end
          t[#t + 1] = (s .. "|" .. xform(p.obj) .. partText(p) .. HD.lastField(nT, id, tNew)):gsub("|", "\29")
        end
        if sRideItem then t[#t + 1] = sRideItem fnAfterCommit = HD.trackLater(rec.tTrack.track) end
        MPZ.sLastParts = table.concat(t, "\30")   -- (tests read it)
        out("PARTS|" .. MPZ.sLastParts)
      else for _, p in ipairs(rec.tObjs) do
        local id = p.obj:GetPlacementPartID()
        -- What the tool asked the ground to do under the part (flatten it or leave it: the player's "flatten terrain" option)
        -- goes last, as "T<n>". Buildings flatten the ground; ordinary scenery never does (probed 24/12/2026).
        local nT1 = tTerAct[p.obj]
        if nT1 == nil and rec.comp ~= nil then nT1 = tTerAct[rec.comp] end   -- (the tool that moves a selection tells the group)
        local sT = HD.lastField(nT1, id, HD.newIds(rec))
        if p.sKind == "PLACE" then out("PLACE|" .. tostring(id) .. "|" .. tostring(p.sName) .. "|" .. xform(p.obj) .. partText(p) .. sT)
        elseif known(id) or HD.sentNow(id) then out("MOVE|" .. pid(id) .. "|" .. xform(p.obj) .. partText(p) .. sT)
        else tStats.nLost = (tStats.nLost or 0) + 1 HD.mendAll(id, PL:GetPartResourceName(id)) L("NOT SENT: move of part " .. tostring(id) .. ", the peer's id for it is unknown") end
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
        out("OUTLINE|" .. o.sOutline .. "|" .. tostring(o.nClip) .. "|" .. tostring(o.nGround) .. "|" .. tostring(o.sStamp) .. "|" .. (okX and sX or sC) .. "|" .. tostring(terAct(o.comp, o.mo)) .. "|" .. (math.type(rec.nMagic) == "integer" and tostring(rec.nMagic) or ""))
        -- (a hole cut in the paths: how they look around it afterwards is sent too)
        if rec.nMagic ~= nil and rec.nMagic == vol.MagicMode_CutPaths then
          local okP, sPts = pcall(HD.outPts, o.sOutline, okX and sX or sC)
          if okP and sPts then fnAfterCommit = HD.printLater(sPts) else uncovered("a hole cut in a path, without a place to look at: " .. tostring(sPts)) end
        end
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
        local tHere
        pcall(function() local p = rec.tBlueprint.obj:GetPosition() tHere = { x = p:GetX(), y = p:GetY(), z = p:GetZ(), nLakes = lakeCount() } end)
        tBpSent = tHere or tBpSent
        -- (the frame of a blueprint does not say which way it faces: two games gave the same file another front, a quarter or half a turn
        -- off. How it was moved from where the file has it is the same everywhere.)
        local okM, sMove, sNo = pcall(HD.rideMove, rec.tBlueprint.obj)
        if not okM or not sMove then L("blueprint: movement not known: " .. tostring(okM and sNo or sMove)) end
        -- (one of the player's own, or of the Workshop: the others have no such file. Once it is made its content is sent: ownbp.lua)
        local sOwn, sPlace, tOwnB = MPZ.OwnBp and MPZ.OwnBp.IsOwn(rec.tBlueprint.sPath), xform(rec.tBlueprint.obj), nil
        if sOwn then tOwnB = MPZ.OwnBp.Before(rec.tBlueprint.sPath)
        else out("BLUEPRINT|" .. tostring(rec.tBlueprint.sPath) .. "|" .. sPlace .. "|" .. sFlat .. "|" .. (okM and sMove and sMove or "")) end
        local before, prevAfter, sBpName = snapshot(), fnAfterCommit, HD.sKey
        fnAfterCommit = function()
          if prevAfter then prevAfter() end
          local new = {} for id, sName in pairs(snapshot()) do if not before[id] then new[id] = sName end end
          if sOwn then
            local sKey = HD.sKey
            HD.sKey = nil   -- (it waits some frames: what is told meanwhile is another change)
            local sFile, sNot = MPZ.OwnBp.Tell(new, tOwnB, HD.groupOf, out)
            if bStop then return end
            HD.sKey = sKey
            if not sFile then uncovered("a blueprint of this player: " .. tostring(sNot)) return end
            out("BLUEPRINT|" .. sFile .. "|" .. sPlace:gsub("|[^|]*$", "|1") .. "|" .. sFlat .. "|0,0,0,0,0,1,0,1,0,1")
            tBpSent = tHere or tBpSent   -- (another one may have been placed since)
          end
          for _, k in ipairs(peers()) do HD.bpWait(k, HD.atPlaces(new), sBpName) matchBlueprints(k) end
        end
      end
      if #rec.tDel > 0 then
        local t, nLost = {}, 0
        for _, id in ipairs(rec.tDel) do
          if tonumber(id) and sName then HD.tGoneBy[id] = sName end
          if known(id) or HD.sentNow(tonumber(id)) then t[#t + 1] = pid(id) .. "~" .. tostring(rec.tDelName[id] or "") else nLost = nLost + 1 tStats.nLost = (tStats.nLost or 0) + 1 HD.mendAll(tonumber(id), rec.tDelName[id], true) end
        end
        if nLost > 0 then L("NOT SENT: delete of " .. nLost .. " part(s), the peer's ids for them are unknown") end
        if #t > 0 then out("DELETE|" .. table.concat(t, ",")) end
      end
    end)
    HD.sKey = nil
    if not ok then L("commit error " .. tostring(err)) end
    MPZ.bInCommit = false
    local rec = tOwner[pt]
    local sWhy = sUncovered or sUncoveredLake
    sUncovered, sUncoveredLake = nil, nil
    -- (what the host could not tell because no number is known for it: each guest looks at the parts it has, mend.lua)
    if not sWhy and (tStats.nLost or 0) > nLost0 + (HD.nMendable or 0) - nMend0 then sWhy = "a part of it could not be sent" end
    if not sWhy and not tPost[pt] and tStats.nSent == nSent0 and (HD.nMendable or 0) == nMend0 and not fnAfterCommit and not (rec and rec.bGroup and #rec.tObjs == 0) and not (MPZ.nQuietCommit and MPZ.nTicks - MPZ.nQuietCommit < 600) then
      sWhy = rec and "nothing known in it" or "unknown kind"
      -- (an animal put in an exhibit first adds the places to rest it lacks, in one change: an empty one when it lacks none
      -- (AnimalMovementEditMode.ExhibitAnimalDestinationSelected). The species of the exhibit is set right after: the zoo was sent for nothing)
      if rec and not bRemote then
        local nAt, sNot = MPZ.nTicks, sWhy
        sWhy = nil
        MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
          while MPZ.nTicks - nAt < 90 and (MPZ.nExhibitSet or -1) < nAt do if api.task.YieldFrame() or bStop then return end end
          if (MPZ.nExhibitSet or -1) >= nAt then L("an exhibit had all the places it needs: nothing to tell") else uncovered(sNot) end
        end)
      end
    end
    if MPZ.OwnUndo and rec and (sWhy or HD.tMended[1]) then   -- (not taken back alone; what was read before it is no longer true)
      local t = {}
      for _, p in ipairs(rec.tObjs) do local ok, id = pcall(function() return p.obj:GetPlacementPartID() end) if ok and id then t[#t + 1] = id end end
      for _, id in ipairs(rec.tDel) do t[#t + 1] = id end
      MPZ.OwnUndo.Drop(sName, t)
    elseif MPZ.OwnUndo and rec then
      local okO, errO = pcall(function()
        local tNow, tDel = {}, {}
        for _, p in ipairs(rec.tObjs) do local id = p.obj:GetPlacementPartID() tNow[#tNow + 1] = { sKind = p.sKind, id = id, s = p.sKind == "PLACE" and p.sName or PL:GetPartResourceName(id), tSets = p.tSets } end
        for _, id in ipairs(rec.tDel) do tDel[#tDel + 1] = { id = id, s = rec.tDelName[id] } end
        MPZ.OwnUndo.Record(sName, tNow, tDel)
      end)
      if not okO then L("own undo: " .. tostring(errO)) end
    end
    if HD.tMended[1] then HD.US.tMend[sName] = HD.tMended HD.tMended = {} end
    if sWhy then uncovered(sWhy)
    elseif tStats.nSent == nSent0 and not fnAfterCommit then
      -- nothing the others have to know: nor its undo. Unless it was told before it was made, with a name (HD.nextName)
      if sNext then sName = sNext else HD.US:Quiet(sName) end
    end
  end
  local fn = fnAfterCommit
  fnAfterCommit = nil
  local sl = not bRemote and tAlias[pt]
  if sl then
    tAlias[pt] = nil
    if sl.ptReal and not sl.bRedo then pt = sl.ptReal sl.ptReal = nil if tLoc == sl then tLoc = nil end
    else sl.bCommit = true sl.sName = sName if not fn then return sl.wtDone end pt = nil end
  end
  if not fn then return prevCommit(pt, sName, ...) end
  local wt = pt ~= nil and prevCommit(pt, sName, ...) or sl.wtDone
  HD.nLater = HD.nLater + 1
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    while not api.undo.IsOperationComplete(wt) do if api.task.YieldFrame() or bStop then return end end
    if api.task.YieldFrame() or bStop then return end   -- the session stopped: this zoo is being replaced
    HD.sKey = sName
    local ok, err = pcall(fn) if not ok then L("deferred send error " .. tostring(err)) end
    HD.sKey = nil
    HD.nLater = HD.nLater - 1
  end)
  return wt
end)
local ws = api.world.GetWorldAPIs().worldserialisation
local prevLoadBp = ws.LoadBlueprintFromFile
rawset(ws, "LoadBlueprintFromFile", function(self, sPath, ...)
  if not bRemote then sLastBlueprint = sPath end
  return prevLoadBp(self, sPath, ...)
end)
if MPZ.OwnBp then MPZ.OwnBp.Hook(function() sLastBlueprint = nil end) end   -- (the name of the one before was sent for a blueprint of the player's own)
-- A brush stroke is many small edits and one step for undo: the game marks the step when the button is released, and the other
-- games mark theirs then (they marked one after each small edit: an undo here took the whole stroke away, there a slice of it).
local prevCheckpoint = undo.Checkpoint
rawset(undo, "Checkpoint", function(...)
  if not bRemote and bTerOpen then bTerOpen = false out("CKPT") end
  if not bRemote then HD.nCkpt = HD.nCkpt + 1 if HD.tHeld then HD.held() end end
  nTerOpen = 0   -- (any step marked here, by this player or for another, closes what was open)
  -- (what the game keeps with the step says whether a ride was changed in it: see HD.undoRide)
  local tData = ...
  if type(tData) == "table" then
    pcall(rawset, tData, "nMpzRide", HD.nRideDone ~= HD.nRideStep and 1 or 0)
    HD.undoData(tData, HD.nRideDone ~= HD.nRideStep)
  end
  HD.nRideStep = HD.nRideDone
  if type(tData) ~= "table" then return prevCheckpoint(HD.undoData({}, true)) end
  return prevCheckpoint(...)
end)
-- Told to the others only when this game did it: with nothing left to undo (the game keeps 49 steps), Ctrl+Z does nothing here
-- and must do nothing there. Asked in the middle of an action of another player, it is done once everything that was received
-- is applied (HD.undoNow, from the task that receives): the message says "undo the last step", and with actions still waiting
-- here the last step is not the same one in the other games. Given up after 5 s: the tool of the player waits for it.
HD.tUndoAsk = {}
HD.undoNow = function()
  local x = HD.tUndoAsk[1]
  if not x or bSusp or not x.bGone and (api.undo.IsBusy() or HD.nLater > 0) then return end
  table.remove(HD.tUndoAsk, 1)
  if x.bGone then return end
  -- (nobody asked whether it was done for a while: the tool was left. Not a minute later, on whatever is the last step then.)
  if MPZ.nTicks - x.nAsk >= 300 or MPZ.bFrozen then x.bGone = true L("undo asked during a peer action: given up, too late") return end
  -- (another tool was opened since: not under its preview)
  if tUndoPrev.IsPreviewingChangeList() then x.bGone = true L("undo asked during a peer action: given up, a tool is previewing") return end
  x.go()
end
HD.prevCanRedo = undo.CanRedo
local function undoRedo(sWhat, prev)
  local function go(...)
    -- Ctrl+Z takes back what this player did, Ctrl+Y does it again, whatever another player did since (ownundo.lua)
    if MPZ.OwnUndo and #peers() > 0 then
      HD.undoCheck()
      local ok, r
      if sWhat == "UNDO" then ok, r = pcall(MPZ.OwnUndo.Ask) else ok, r = pcall(MPZ.OwnUndo.Redo) end
      if not ok then L("own undo: " .. tostring(r))
      elseif r == "undo" then return HD.undoGo(...)
      elseif r ~= "game" then return r end
    end
    return HD.stepGo(sWhat, prev, ...)
  end
  HD.stepGo = HD.stepGo or function(sWhat, prev, ...)
    if sWhat == "UNDO" and bTerOpen then bTerOpen = false out("CKPT") end
    -- another player is in the middle of a stroke: what of it is here is in no step yet, and the game would take it away for good
    -- whichever is asked. A redo waits for the end of the stroke; an undo takes that part away as a step.
    if nTerOpen > 0 then
      if sWhat == "REDO" then return nil end
      MPZ.Coop.StrokeEnd()
    end
    HD.undoCheck()
    if HD.US:Settled(sWhat) then L("undo: older than the last objective, nothing is done") return nil end
    local wt = prev(...)
    if wt ~= nil then
      HD.nRide = (HD.nRide or 0) + 1
      -- the others are told which changes went or came back, by their names: their last step may be another one (undosync.lua).
      -- A step this session did not see made has none: nobody else has it to undo, their answer is a refusal (the zoo is shared).
      local t = HD.took(sWhat)
      local x = t and HD.US:Text(t) or not t and "?~1"
      if x then out(sWhat .. "|" .. x) end
      MPZ.Coop.tFences = {}
      if HD.US:Next() then local q = MPZ.Coop.tInject q[#q + 1] = { k = 0, s = "UNDO|+" } end   -- (the same change is in another step here as well)
    end
    return wt
  end
  if sWhat == "UNDO" then HD.undoGo = function(...) return HD.stepGo("UNDO", prev, ...) end end
  return function(...)
    if bRemote then return prev(...) end
    -- (bBusy: an action of another player is under way, even while it waits for an object before it takes the undo system)
    -- (nLater: a change just made is not told yet; its undo must not be told before it)
    if not (bSusp or MPZ.Coop.bBusy or HD.tBat or HD.nLater > 0) then return go(...) end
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
      if type(x.wt) == "table" and x.wt.fnDone then return x.wt.fnDone() end
      return x.wt == nil or tUndoPrev.IsOperationComplete(x.wt)
    end }
  end
end
-- The game forgets its steps: at the end of some stages of a career, each game when its own story gets there. The others are told what is settled
HD.prevClear = undo.ClearHistory
-- (steps went away in the middle of an undo of another player: what did not follow is told, once this message is read)
HD.lost = function()
  if next(HD.US.tWrong) and not bStop and MPZ.Coop.tInject then local q = MPZ.Coop.tInject q[#q + 1] = { k = 0, s = "UNDO|+" } end
end
if type(HD.prevClear) == "function" then
  rawset(undo, "ClearHistory", function(...)
    local r = table.pack(HD.prevClear(...))
    tStats.nForgot = (tStats.nForgot or 0) + 1
    local ok, x = pcall(HD.US.Cleared, HD.US)
    if not ok then L("undo: " .. tostring(x))
    elseif x and not bStop then L("undo: the game forgot its steps") out("UNDOEND|" .. x) end
    HD.lost()
    return table.unpack(r, 1, r.n)
  end)
end
rawset(undo, "Undo", undoRedo("UNDO", prevUndo))
rawset(undo, "Redo", undoRedo("REDO", prevRedo))
-- (what was taken back alone can be done again though the game has nothing to do again: its button would be grey)
rawset(undo, "CanRedo", function(...)
  local b = HD.prevCanRedo(...)
  if b or bRemote or not MPZ.OwnUndo or #peers() == 0 then return b end
  local ok, r = pcall(MPZ.OwnUndo.Redo)
  return ok and r == "undo" or b
end)

---------------------------------------------------------------- incoming: apply peer actions
local function setXform(obj, a, i, tCtx)
  local n = function(k) return tonumber(a[i + k]) end
  local vPos = Vector3:new(n(0), n(1), n(2))
  local q = Quaternion.FromFU(Vector3:new(n(3), n(4), n(5)), Vector3:new(n(6), n(7), n(8)))
  obj:SetTransform(TransformQ.FromOrPos(q, vPos), tCtx or {})
  local s = n(9)
  if s then   -- (a part made smaller again: 1 has to be said too)
    local okS, n0 = pcall(function() return obj:GetScale() end)
    if not okS or type(n0) ~= "number" then n0 = 1 end
    if math.abs(n0 - s) > 1e-6 then pcall(function() obj:SetScale(s, {}) end) end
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
-- A change another player has made was paid for in that game. The cash is the same for everybody but known a second later, and a game that has less
-- of it at that moment refused the change, or even to take a part away (that costs money too): ten plants stayed in one game only, could not be
-- taken away either, and the whole zoo was sent (issue 23). Made all the same: what it costs is lent for the frame of the commit, no more, and the
-- cash ends below zero if it must, as it can in this game. Only when money is all that is missing. Measured in the game: purseprobe_test.py
HD.paid = function()   -- (the change is made, or given up: what was lent is taken back)
  local n = MPZ.nCashLent
  if not n then return end
  MPZ.nCashLent = nil
  local m = api.world.GetWorldAPIs().money
  m:SetCash(tonumber(tostring(m:GetCash())) - n)
end
HD.pay = function(pt, b, bMine, sAsk)   -- (sAsk: the question b answers, CanCommitPreview when it is not said) b: what the game said of this preview (what this player asks itself, an undo, is refused as the game does)
  if b ~= false or bMine or MPZ.bNoLend or MPZ.Coop.From() == 0 then return b end
  -- (a path the cash does not cover has "bUnknown" beside "bTooExpensive": whether money is all that is missing, the game says when there is enough)
  local okR, tR = pcall(tUndoPrev.GetCommitFailReasons, pt)
  if not okR or type(tR) ~= "table" or not tR.bTooExpensive then return b end
  for k, v in pairs(tR) do if v and k ~= "bTooExpensive" and k ~= "bUnknown" then return b end end
  HD.paid()
  local m = api.world.GetWorldAPIs().money
  local c = tonumber(tostring(m:GetCash()))
  if not c then return b end
  local function enough(n) m:SetCash(n) return tUndoPrev[sAsk or "CanCommitPreview"](pt) == true end
  local lo, n = math.max(c, 0), 1000
  while n < 1e9 and not enough(lo + n) do n = n * 4 end
  if n >= 1e9 then   -- (not answered anew in the same frame: a few more, with enough for anything)
    m:SetCash(lo + 1e7)
    MPZ.nCashLent = lo + 1e7 - c
    for i = 1, 30 do
      coroutine.yield()
      if tUndoPrev[sAsk or "CanCommitPreview"](pt) == true then L("the cash here does not cover a change another player made: made all the same, " .. i .. " frames") return true end
    end
    HD.paid()
    return b
  end
  local hi = lo + n
  while hi - lo > 1 + hi * 0.001 do local x = (lo + hi) / 2 if enough(x) then hi = x else lo = x end end
  if not enough(hi) then m:SetCash(c) return b end
  MPZ.nCashLent = hi - c
  tStats.nLent = (tStats.nLent or 0) + 1
  if tStats.nLent <= 50 then L(string.format("the cash here (%.0f) does not cover a change another player made (about %.0f): made all the same", c, hi)) end
  return true
end
local function commit(clh, vPos, fnShown, bSame)   -- (bSame: no step for undo, the next change ends it) (fnShown: what is still to be done once the preview is shown; false = give up)
  if vPos then clh:SetCashPos(vPos) end
  acquire()
  local cl = clh:GetFullUndoChangeList()
  local wt, pt = prevPreview(cl)
  while wt == nil or pt == nil do coroutine.yield() wt, pt = prevPreview(cl) end
  wait(function() return api.undo.IsOperationComplete(wt) end)
  local bGo = true
  if fnShown then local okS, r = pcall(fnShown) if not okS then L("while the preview is shown: " .. tostring(r)) end bGo = okS and r end
  local b, nWait = api.undo.CanCommitPreview(pt), 0
  while b == nil and nWait < 300 do coroutine.yield() nWait = nWait + 1 b = api.undo.CanCommitPreview(pt) end
  if bGo then b = HD.pay(pt, b) end
  if not b or not bGo then
    if bGo then
      local okR, r = pcall(function() local t = {} for k, v in pairs(tUndoPrev.GetCommitFailReasons(pt) or {}) do if v then t[#t + 1] = tostring(k) end end table.sort(t) return table.concat(t, ",") end)
      L("this game refuses it: can=" .. tostring(b) .. " " .. tostring(r):sub(1, 160))
    end
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return false
  end
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  HD.paid()
  postOps(clh)
  if not bSame then api.undo.Checkpoint({}) end
  return true
end
-- unrecorded hierarchy. The grid the game draws over a terrain edit being previewed is turned off, as every tool of the game
-- does when it makes its hierarchy (SingleFeatureUndoablePlacementModeBase.PreviewAddNew, BaseEditMode...): left on, a white
-- grid stayed over the ground of a blueprint placed by another player (seen by hand, 24/12/2026).
local function newHier()
  local h = prevCreate(ed)
  pcall(function() gt:SetTerrainEditOpGridRenderingEnabled(h:GetTerrainEditOperation(), false) end)
  return h
end
local H = {}
-- the ground under a part: asked as the sender's tool asked it (last field "T<n>", Scenery/SubModePlacement)
local function partGround(obj, a)
  local n = tonumber((tostring(a[#a]):match("^T(%d+)")))
  -- (only what the scenery tool ever asks: flatten or nothing)
  if n and (n == ed.TerrainActionType_None or n == ed.TerrainActionType_PathJoinPartFlatten) then pcall(prevSetTerAct, ed, obj, n, true) end
end
local nFrom = 1   -- the slot of the peer whose action is being applied (handlers learn its ids)
-- the modules send through this: an action on something that may have been built just before waits behind it for a peer that is not ready
local tAct = { PIPE = true, PIPEQ = true, SET = true, ZONE = true, STAFF = true, ANIMAL = true, MARKET = true, OPTIONS = true, DIFFICULTY = true }
local NP = setmetatable({ send = function(s)
  if tAct[s:match("^[^|]*")] then
    local bAll = true
    for _, k in ipairs(peers()) do if not tMapped[k] or tQueue[k] then bAll = false end end
    if not bAll then out(s) return #s end
    HD.mine(s)
  end
  return N.send(s)
end }, { __index = N })
MPZ.Coop = { H = H, N = NP, From = function() return nFrom end, NextName = HD.nextName, tPeerId = tPeerId, tPeerIdOf = tPeerIdOf, IdsOf = idsOf, TheirId = theirId, Mapped = tMapped, Commit = commit, Out = out, Pid = pid, tStats = tStats, Mine = function() return HD.nMine or 0 end, nBase = nBase, Uncovered = HD.uncovered }
MPZ.Coop.Mend = { tell = HD.tell, text = partText, group = HD.lastField, sent = HD.sentNow, uncovered = HD.uncovered, hands = function() acquire() wait(function() return not api.undo.IsBusy() end) end,
  -- something built here is not told, or not answered, yet
  busy = function(k) return tQueue[k] ~= nil or HD.nLater > 0 or not tMapped[k] or next(tPend[k] or {}) ~= nil or #bpq(tBpMineOf, k) > 0 end }
MPZ.Coop.KeyNow = function() return bRemote and HD.tKeys and HD.tKeys[1] or HD.sKey end   -- (the name of the change being made: partset.lua)
MPZ.Coop.Own = { US = function() return HD.US end, clear = function(...) return HD.clear(...) end, group = function(id) local ok, g = pcall(function() return HD.SG:TryGetBuildingGroupForPart(id) end) return ok and g or nil end, pid = pid, hands = function() MPZ.Coop.Mend.hands() MPZ.Coop.StrokeEnd() end, undo = function() return HD.undoOut() end, mates = function(...) return HD.mates(...) end, keys = function(k) HD.tKeys = { k } end, out = function(s, k) HD.sKey = k out(s) HD.sKey = nil end }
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
-- a group of this game, taken into a change (SceneryEditHelper, Yielding_EditExistingPart_Group and Yielding_CreateNewPart_Group)
HD.groupEdit = function(clh, g)
  if g and clh:IsEditingPlacementPart(g) then return clh:GetOngoingPartEdit_Group(g) end
  if g then   -- (a tool of this player may be holding a part of that very group: put aside before the group is read)
    acquire()
    wait(function() return not api.undo.IsBusy() and not api.undo.IsPreviewingChangeList() end)
  end
  local tok = api.entity.CreateRequestCompletionToken()
  local c = g and clh:EditExistingPart(g, nil, tok) or not g and clh:CreateNewPart("PartDataBuildingGroup", tok)
  wait(function() return api.entity.HaveRequestsCompleted(tok) end)
  local o = clh:StartEditingPart_Group(c)
  if not g then o:SetNameFromType(HD.SG.GroupType_Scenery) end
  return o
end
-- the group of a part. Only one the game has for good: one that is still a preview is not to be edited (SceneryEditHelper asks the same)
HD.groupOf = function(id)
  local g = id and PL:GetPartResourceName(id) and HD.SG:TryGetBuildingGroupForPart(id) or nil
  return g and PL:HasCommittedData(g) and g or nil
end
-- ... of a part that was placed or moved, as its sender said. tG: the groups of this message, by the name the sender gave them.
HD.groupIn = function(clh, obj, a, tG)
  local sG, sNew, sIds = tostring(a[#a]):match("^T%d*G(%d+)(N?):?([%d,]*)$")
  if not sG then return end
  local mine, g = HD.groupOf(obj:GetPlacementPartID()), tG[sG]
  if not g then
    g = {} tG[sG] = g
    if sNew == "" then
      for m in sIds:gmatch("%d+") do g.id = HD.groupOf(math.tointeger(tonumber(m))) if g.id then break end end
      g.id = g.id or mine   -- (moved alone, or no part named that this game has: it stays where it is)
    end
  end
  if g.id and g.id == mine then return end
  if not g.o then g.o = HD.groupEdit(clh, g.id) end
  if mine then HD.groupEdit(clh, mine) end   -- (the game's tools take the old group into the change as well: _EnsureEditingCurrentParents)
  g.o:AddMember(obj)
end
-- parts about to be destroyed leave their groups; a group nobody is in any more goes with them
HD.groupOut = function(clh, tId, tObj)
  for i, id in ipairs(tId) do
    local g = tObj[i] and HD.groupOf(id)
    if g then HD.groupEdit(clh, g):RemoveMember(tObj[i]) end
  end
end
HD.groupsEnd = function(clh)
  local t = clh:GetAllEditedGroupsThatShouldBeDestroyed()
  if type(t) ~= "table" or next(t) == nil then return end
  local tok, tC = api.entity.CreateRequestCompletionToken(), {}
  for _, g in ipairs(t) do for _, m in ipairs(HD.SG:GetGroupMembers(g) or {}) do if not clh:IsEditingPlacementPart(m) then tC[#tC + 1] = clh:EditExistingPart(m, nil, tok) end end end
  wait(function() return api.entity.HaveRequestsCompleted(tok) end)
  for _, c in ipairs(tC) do clh:StartEditingPart_Scenery(c) end
  for _, o in pairs(clh:GetOngoingPartEdits_Group(t) or {}) do o:Destroy() end
end
HD.place = function(a)
  if not partName(a[3]) then return "REFUSED|PLACE|" .. tostring(a[2]) .. "|unknown part" end
  local clh, tok = newHier(), api.entity.CreateRequestCompletionToken()
  local c = clh:CreateNewPart(a[3], tok)
  wait(function() return api.entity.HaveRequestsCompleted(tok) end)
  local obj = clh:StartEditingPart_Scenery(c)
  partGround(obj, a)
  local vPos = setXform(obj, a, 4)
  if a[15] and MPZ.PartSet then MPZ.PartSet.Apply(obj, a[14], a[15]) end
  local id = obj:GetPlacementPartID()
  HD.groupIn(clh, obj, a, {})
  local bOk = commit(clh, vPos)
  if bOk then HD.theirs(nFrom, id, tonumber(a[2])) end
  return (bOk and "OK" or "REFUSED") .. "|PLACE|" .. a[2] .. "|" .. tostring(id)
end
-- Parts to place that are refused: once more half a second later, a guest or an animal may only have been passing there. (A shop
-- that is missing cannot be repaired alone: the whole zoo would be sent.)
HD.placeTwice = function(fn, a)
  local res = fn(a)
  if type(res) ~= "string" or not (res:match("^REFUSED|P%u+|%d+[|:]%d+") or res:match("^REFUSED|BARRIER|")) then return res end
  L("this game refuses to place, tried once more: " .. res:sub(1, 80))
  for _ = 1, 30 do coroutine.yield() end
  while MPZ.bFrozen do coroutine.yield() end   -- (this player opened the hub meanwhile: nothing is built in a zoo that is put aside)
  return fn(a)
end
H.PLACE = function(a) return HD.placeTwice(HD.place, a) end
-- the ground under a ride: what the tool of the sender asked (only what those tools ever ask: flatten, or nothing)
HD.rideGround = function(comp, s)
  local n = math.tointeger(tonumber(s))
  if n and (n == ed.TerrainActionType_None or n == ed.TerrainActionType_PathJoinPartFlatten) then pcall(prevSetTerAct, ed, comp, n, true) end
end
-- The rides of a selection ("RIDE<29>ride<29>movement<29>terrain action" among its items): looked at before anything is built. nil: refused.
HD.ridesOf = function(s)
  local t = {}
  for sItem in (tostring(s or "") .. "\30"):gmatch("(.-)\30") do
    local sKey, sMove, sAct = sItem:match("^RIDE\29([^\29]*)\29([^\29]*)\29([^\29]*)$")
    if sKey then
      if #t > 0 or not MPZ.TrackMsg then return nil end   -- (the sender describes one ride at a time)
      if not HD.leaveTrack(sKey) then return nil end
      -- (what this player holds is put aside first: a ride in hand is not found where it stands, and must not change until the end)
      acquire()
      wait(function() return not api.undo.IsBusy() and not api.undo.IsPreviewingChangeList() end)
      HD.rideDone(sKey)
      local r = MPZ.TrackMsg.Take(sKey, sMove, { rigid = HD.rigid }, sAct)
      if not r then return nil end
      t[1] = r
    end
  end
  return t
end
-- ... given to the change. True when there is one: the change is shown for a few frames before it is made (trackmsg.lua, Shown)
HD.ridesIn = function(clh, t)
  if #t == 0 then return false end
  local x = { move = api.track.MoveTrack, applyMove = HD.applyMove, ground = HD.rideGround }
  MPZ.TrackMsg.Put(clh, t[1], x)
  return true
end
HD.noStale = function(s)   -- a selection without the parts that are gone, whose number is another part's now (nor are the other guests told of them)
  if type(s) ~= "string" then return s end
  local t = {}
  for sItem in (s .. "\30"):gmatch("(.-)\30") do
    local id = sItem:match("^MOVE\29(%d+)\29")
    if not (id and HD.stale(nFrom, id)) then t[#t + 1] = sItem end
  end
  return table.concat(t, "\30")
end
-- PARTS|item<30>item...   several PLACE and MOVE at once (their "|" written <29>), one change
HD.parts = function(a)
  local tR = HD.ridesOf(a[2])
  if not tR then return "REFUSED|PARTS|a ride this game does not have" end
  local s0 = a[2]
  a[2] = HD.noStale(a[2])
  if a[2] == "" and s0 ~= "" then return "REFUSED|PARTS|nothing" end
  local clh, tok, t, tMap, nSkip = newHier(), api.entity.CreateRequestCompletionToken(), {}, {}, 0
  for sItem in ((a[2] or "") .. "\30"):gmatch("(.-)\30") do
    local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
    if b[1] == "PLACE" and #b >= 13 and partName(b[3]) then t[#t + 1] = { a = b, n = 4, c = clh:CreateNewPart(b[3], tok) }
    elseif b[1] == "MOVE" and #b >= 12 and PL:GetPartResourceName(tonumber(b[2]) or 0) then t[#t + 1] = { a = b, n = 3, c = clh:EditExistingPart(tonumber(b[2]), 0, tok) }
    elseif b[1] == "RIDE" then   -- (below)
    else nSkip = nSkip + 1 end
  end
  if #t == 0 then return "REFUSED|PARTS|nothing" end
  wait(function() return api.entity.HaveRequestsCompleted(tok) end)
  for _, x in ipairs(t) do if x.n == 3 and #tR == 0 and PL:GetPartResourceName(tonumber(x.a[2])) == nil then return HD.parts(a) end end   -- (demolished here during those frames: once more, without it)
  local vPos
  local tG = {}
  for _, x in ipairs(t) do
    local obj = clh:StartEditingPart_Scenery(x.c)
    partGround(obj, x.a)
    vPos = setXform(obj, x.a, x.n)
    if x.a[x.n + 11] and MPZ.PartSet then MPZ.PartSet.Apply(obj, x.a[x.n + 10], x.a[x.n + 11]) end
    if x.a[1] == "PLACE" then tMap[#tMap + 1] = { tonumber(x.a[2]), obj:GetPlacementPartID() } end
    HD.groupIn(clh, obj, x.a, tG)
  end
  if next(tG) ~= nil then HD.groupsEnd(clh) end
  local bRide = HD.ridesIn(clh, tR)
  local bOk, r = commit(clh, vPos, bRide and MPZ.TrackMsg.Shown or nil), {}
  for i, m in ipairs(tMap) do if bOk and m[1] then HD.theirs(nFrom, m[2], m[1]) end r[i] = tostring(m[1]) .. ":" .. tostring(m[2]) end
  if nSkip > 0 then L("PARTS: " .. nSkip .. " unknown here") end
  if not bOk and bRide then return "REFUSED|PARTS|a ride of the selection|" .. table.concat(r, ",") end
  -- (parts moved, turned or painted in place that this game did not change: no comparison of the zoos would see it. The host's stay as they are:
  -- the guest that changed them gets them back; a guest says which ones, HD.partsRefused)
  if not bOk then
    local tMoved = {}
    for _, x in ipairs(t) do if x.a[1] == "MOVE" then tMoved[#tMoved + 1] = math.tointeger(tonumber(x.a[2])) end end
    if #tMoved > 0 and MPZ.sCoopPeer then return "REFUSED|PARTS|" .. table.concat(r, ",") .. "|M" .. table.concat(tMoved, ",") end
    if #tMoved > 0 and nFrom ~= 0 and MPZ.Mend and not MPZ.bNoMend then MPZ.Mend.Force(nFrom, tMoved) end
  end
  return (bOk and "OK" or "REFUSED") .. "|PARTS|" .. table.concat(r, ",")
end
H.PARTS = function(a)   -- (only parts to place: those to move are told again, and a ride is not taken twice)
  local s = "\30" .. tostring(a[2])
  if s:find("\30MOVE\29", 1, true) or s:find("\30RIDE\29", 1, true) then return HD.parts(a) end
  return HD.placeTwice(HD.parts, a)
end
-- guest k refused to change these parts (its numbers): they are told again once, then the zoo is sent, as for anything that cannot be done
HD.tRefused = {}
HD.partsSaid = function(k) for x, o in pairs(HD.tRefused) do if x:match("^(%d+)/") == tostring(k) then o.bSaid = true end end end   -- (player k has read them again)
HD.partsRefused = function(k, s)
  local tR, tIds, t, bAgain = {}, {}, api.time.GetTotalTimeUnscaled(), false
  for id, n in pairs(idsOf(k)) do if n then tR[n] = id end end
  for sId in s:gmatch("%d+") do
    local id = tR[math.tointeger(tonumber(sId))]
    if id and PL:GetPartResourceName(id) then   -- (gone here too: nothing is wrong)
      local x = k .. "/" .. id
      local o = HD.tRefused[x]
      -- (refused again before that player has answered to what it was told: changes that were on their way already, not a repair that failed)
      -- (a minute without that answer: the repair is not coming)
      if o and t - o.t < 300 then if o.bSaid or t - o.t > 60 then bAgain = true end else o = nil end
      HD.tRefused[x] = o or { t = t }
      tIds[#tIds + 1] = id
    end
  end
  if bAgain or not MPZ.Mend or MPZ.bNoMend then uncovered("parts the other game could not change")
  elseif #tIds > 0 then L("guest " .. k .. " could not change " .. #tIds .. " parts: told again") MPZ.Mend.Force(k, tIds) end
end
-- MOVE|localId|px|...|scale
-- a part that does not exist here must never reach the game: DestroyExistingPart on a missing id crashed it (20/12/2026)
local placementAPI = api.world.GetWorldAPIs().placement
local function exists(id) return id ~= nil and placementAPI:GetPartResourceName(id) ~= nil end
MPZ.Coop.Exists = exists
MPZ.Coop.Mend.name = partName
H.SEEN = function(a) return "OK|SEEN|" .. (tostring(a[2]):match("^%d+$") or "0") end
H.MOVE = function(a)
  if not exists(tonumber(a[2])) or HD.stale(nFrom, a[2]) then return "REFUSED|MOVE|" .. a[2] .. "|missing" end
  local clh, tok = newHier(), api.entity.CreateRequestCompletionToken()
  local c = clh:EditExistingPart(tonumber(a[2]), 0, tok)
  wait(function() return api.entity.HaveRequestsCompleted(tok) end)
  if not exists(tonumber(a[2])) then return "REFUSED|MOVE|" .. a[2] .. "|missing" end   -- (this player demolished it during those frames)
  local obj = clh:StartEditingPart_Scenery(c)
  partGround(obj, a)
  local vPos = setXform(obj, a, 3)
  if a[14] and MPZ.PartSet then MPZ.PartSet.Apply(obj, a[13], a[14]) end
  local tG = {}
  HD.groupIn(clh, obj, a, tG)
  if next(tG) ~= nil then HD.groupsEnd(clh) end
  if commit(clh, vPos) then return "OK|MOVE|" .. a[2] end
  -- (as for PARTS: the guest that moved it gets the host's back; a guest that could not is told again, HD.partsRefused)
  if not MPZ.sCoopPeer and nFrom ~= 0 and MPZ.Mend and not MPZ.bNoMend then MPZ.Mend.Force(nFrom, { math.tointeger(tonumber(a[2])) }) end
  return "REFUSED|MOVE|" .. a[2]
end
-- DELETE|id,id,...
-- Two players who demolish at the same moment: what the other one took first is skipped, the rest still goes (one missing part refused all of
-- them, which then stood in one zoo only). The step that took it here holds both names from then on: undone by either of them, it comes back.
HD.tGoneBy = {}   -- part demolished here -> the name of the change that did it
H.DELETE = function(a)
  local t, ids, bGone, tBy, tAll, bOld = {}, {}, false, {}, {}, false
  for s in a[2]:gmatch("[^,]+") do
    local sId, sName = s:match("^([^~]+)~?(.*)$")
    local id = tonumber(sId)
    -- (0~@name: a part that was gone already, demolished under that name; its number may be another part's now)
    if id == 0 and sName:sub(1, 1) == "@" then if #sName <= 41 and sName:find("^@%x+:%d+$") then tBy[sName:sub(2)] = true end bGone = true tAll[#tAll + 1] = s goto nextPart end
    if id then
      local bStale = HD.stale(nFrom, id)
      HD.goneThere(nFrom, id, a.sKey)
      if bStale and HD.tGoneBy[id] then
        tBy[HD.tGoneBy[id]] = true
        bGone, bOld = true, true
        tAll[#tAll + 1] = "0~@" .. HD.tGoneBy[id]
        goto nextPart
      elseif bStale then return "REFUSED|DELETE|" .. sId .. "|missing " .. sId end
    end
    tAll[#tAll + 1] = s
    if not exists(id) then
      local sBy = id and HD.tGoneBy[id]
      if not sBy then return "REFUSED|DELETE|" .. sId .. "|missing " .. sId end
      tBy[sBy] = true
      bOld, tAll[#tAll] = true, "0~@" .. sBy   -- (another guest may have a new part with that number since)
      bGone = true
      goto nextPart
    end
    if sName ~= "" and tostring(placementAPI:GetPartResourceName(id)):lower() ~= sName:lower() then return "REFUSED|DELETE|" .. sId .. "|is " .. tostring(placementAPI:GetPartResourceName(id)) .. " here, not " .. sName end
    ids[#ids + 1] = id
    ::nextPart::
  end
  if bOld then a[2] = table.concat(tAll, ",") end   -- (as the other guests are told)
  if a.sKey then for sBy in pairs(tBy) do HD.US:Join(a.sKey, sBy) end end
  if bGone then L("demolished by two players at once: " .. #ids .. " of these parts were still here") end
  if #ids == 0 then return "OK|DELETE|already gone" end
  local clh = newHier()
  local comp = clh:CreateCompositeObject({})
  for _, id in ipairs(ids) do t[#t + 1] = clh:DestroyExistingPart(id) end
  local e = clh:StartEditingParts_Scenery(t)
  clh:AddPartsToCompositeObject(comp, e)
  local obb = comp:GetOBB()
  local vPos = obb and obb:Pos() or nil
  local okG, sG = pcall(HD.groupOut, clh, ids, e)
  if not okG then L("groups of what is demolished: " .. tostring(sG)) end
  if okG then HD.groupsEnd(clh) end   -- (the groups before the parts, as the game does)
  comp:Destroy()
  if not commit(clh, vPos) then return "REFUSED|DELETE|" .. a[2] end
  if a.sKey then for _, id in ipairs(ids) do HD.tGoneBy[id] = a.sKey end end
  return "OK|DELETE|" .. a[2]
end
-- the transform that gives a blueprint the movement D, whatever frame the game chose for it here
HD.bpAt = function(a, D, b)
  local R, t = D.R, D.t
  local function by(v) local r = {} for i = 1, 3 do r[i] = R[i][1] * v[1] + R[i][2] * v[2] + R[i][3] * v[3] end return r end
  local P, F, U = by(b.p), by(b.F), by(b.U)
  for i = 1, 3 do P[i] = P[i] + t[i] end
  local n = (P[1] - a[3]) ^ 2 + (P[2] - a[4]) ^ 2 + (P[3] - a[5]) ^ 2
  -- (the origin is the middle of the box the game found: two boxes of a large building can be some metres apart)
  if not (n < 225) then L("blueprint: that movement would put it " .. math.floor(n ^ 0.5) .. " m away, not used") return a end
  local r = {} for i, x in ipairs(a) do r[i] = x end
  for i = 1, 3 do r[2 + i], r[5 + i], r[8 + i] = f9(P[i]), f9(F[i]), f9(U[i]) end
  return r
end
HD.bpMove = function(s)   -- a movement read from a message
  local b = {} for x in (tostring(s or "") .. ","):gmatch("([^,]*),") do b[#b + 1] = x end
  if #b ~= 10 or not HD.rigid(b, 1) then return nil end
  local n = {} for i = 1, 9 do n[i] = tonumber(b[i]) + 0.0 end
  local F, U = { n[4], n[5], n[6] }, { n[7], n[8], n[9] }
  local S = { U[2] * F[3] - U[3] * F[2], U[3] * F[1] - U[1] * F[3], U[1] * F[2] - U[2] * F[1] }
  return { R = { { S[1], U[1], F[1] }, { S[2], U[2], F[2] }, { S[3], U[3], F[3] } }, t = { n[1], n[2], n[3] } }
end
-- BLUEPRINT|file|px|...|scale|with the ground or not|how it was moved from where the file has it  (game-provided blueprint files only)
MPZ.Coop.Mend.delete = H.DELETE
-- why the game refuses the preview pt: the names it gives
HD.reasons = function(pt)
  local t = {}
  pcall(function() for k, v in pairs(tUndoPrev.GetCommitFailReasons(pt) or {}) do if v then t[#t + 1] = tostring(k) end end end)
  table.sort(t)
  return (table.concat(t, ","):gsub("[|%c]", " "):sub(1, 120))
end
-- sOwn: the file of one of another player's own (ownbp.lua), saved where it stands
HD.blueprint = function(a, sOwn)
  if not prevLoadBp(ws, sOwn or a[2]) then return "REFUSED|BLUEPRINT|load failed" end
  local xG, zG = tonumber(a[3]) or 0, tonumber(a[5]) or 0   -- (where the other game looks at the ground)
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
  local D = not sOwn and tonumber(a[12]) == 1 and HD.bpMove(a[14]) or nil
  if sOwn then
    local b, r = HD.frame(comp), {}
    for i, x in ipairs(a) do r[i] = x end
    for i = 1, 3 do r[2 + i], r[5 + i], r[8 + i] = f9(b.p[i]), f9(b.F[i]), f9(b.U[i]) end
    a = r
  end
  if D then
    local okF, r = pcall(function() return HD.bpAt(a, D, HD.frame(comp)) end)
    if okF then
      local n = 0 for i = 6, 11 do n = math.max(n, math.abs((tonumber(r[i]) or 0) - (tonumber(a[i]) or 0))) end
      if n > 0.02 then L("blueprint: this game has another front for it, turned as in its player's game") end
      a = r
    else L("blueprint: its movement could not be used: " .. tostring(r)) end
  end
  local puppets = api.world.GetWorldAPIs().scenery_puppets
  acquire()
  local cl = clh:GetFullUndoChangeList()
  local wt, pt = prevPreview(cl)
  while wt == nil or pt == nil do coroutine.yield() wt, pt = prevPreview(cl) end
  wait(function() return api.undo.IsOperationComplete(wt) end)
  -- The object is put in its place once the preview is shown, as the game's tool does (its preview starts where the blueprint
  -- was saved, and the tool moves it at every frame). Moved before the preview, a blueprint that digs the ground or brings
  -- water was refused for its terrain edit (bTerrainEditFailed: tried on 23/12/2026, the same script either way).
  if sOwn then   -- (nor is its terrain edit made when nothing moves at all: away for a moment, then back. 29/12/2026)
    local r = {} for i, x in ipairs(a) do r[i] = x end
    r[4] = f9(tonumber(a[4]) + 0.5)
    clh:BeginVolumeModificationsBlock()
    pcall(function() comp:StartTransformChanges() end)
    setXform(comp, r, 3, { bSnappingToTerrain = true })
    pcall(function() comp:EndTransformChanges() end)
    clh:EndVolumeModificationsBlock()
    for _ = 1, 3 do coroutine.yield() end
  end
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
    bApprox = HD.pay(pt, bApprox, nil, "CanCommitPreviewApprox")   -- (asked before the ground is worked out: the cash stops it there already)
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
  b = HD.pay(pt, b)
  if not b then
    local sWhy = HD.reasons(pt)
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    HD.paid()
    return "REFUSED|BLUEPRINT|approx=" .. tostring(bApprox) .. " can=" .. tostring(b) .. " " .. sWhy
  end
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  HD.paid()
  postOps(clh)
  api.undo.Checkpoint({ sMode = "editors.blueprint.blueprintplacementmode" })
  local r = {} for id, sName in pairs(snapshot()) do if not tBefore[id] then r[id] = sName end end
  for id in pairs(r) do HD.newHere(nFrom, id) idsOf(nFrom)[id] = nil end   -- (its number there comes with IDMAP)
  HD.numAsk()
  for _ = 1, 30 do coroutine.yield() end   -- (the ground is read once it is rebuilt)
  return "OK|BLUEPRINT|" .. HD.placesText(HD.atPlaces(r)) .. "|" .. (lakeCount() - nLakes0) .. ";" .. bpGround(xG, zG)
end
-- (refused: once more half a second later, what stood in the way may only have been passing. The zoo is shared after that)
H.BPFILE = function(a) if not MPZ.OwnBp then return "REFUSED|BPFILE|no" end return MPZ.OwnBp.Take(a, nFrom) end
H.BLUEPRINT = function(a)
  local sOwn
  if tostring(a[2]):sub(1, 1) == "@" then
    sOwn = MPZ.OwnBp and MPZ.OwnBp.File(a[2], nFrom)
    if not sOwn then return "REFUSED|BLUEPRINT|its file did not come" end
  end
  local res = HD.blueprint(a, sOwn)
  if res:sub(1, 24) ~= "REFUSED|BLUEPRINT|approx" then return res end
  L("this game refuses a blueprint, tried once more: " .. res)
  for _ = 1, 30 do coroutine.yield() end
  return HD.blueprint(a, sOwn)
end
-- IDMAP|myId:senderId,...  the sender matched the parts of a blueprint it placed with the ones created here
-- IDS|ASK   IDS|LIST|names|id,name,x,y,z;...   IDS|MAP|host's id:guest's id,...  (0: none; the others are the same)   IDS|SAME (tests)
-- The numbers of the zoo player k has loaded are known. tFile: numbers of that zoo. What was demolished here since and gave its number to another part
-- goes by a number of its own in what waits (HD.aside): that one gets the number of the file, and the new part none yet.
HD.oldMapped = function(k, tFile, fnTheirs)
  local t, l = idsOf(k), {}
  for al in pairs(HD.tOldNo[k] or {}) do l[#l + 1] = al end
  table.sort(l)
  local tDone = {}
  for _, al in ipairs(l) do
    local id = HD.tOldNo[k][al].id
    if t[al] == nil then
      if tFile[id] and not tDone[id] then t[al] = fnTheirs(id) or false else t[al] = false end   -- (false: that game never had it)
      tDone[id] = true
    end
  end
  return tDone
end
H.IDS = function(a)
  local k = nFrom
  if a[2] == "ASK" then
    if tStartParts == nil then return "REFUSED|IDS|gone" end
    N.send_to(k, "IDS|LIST|" .. listText(HD.tPartsFor[k] or tStartParts))
  elseif a[2] == "LIST" and MPZ.sCoopPeer and not tMapped[k] then
    local r, nLost = pairParts(a[3] or "", a[4] or "", tStartParts)
    local t, x, n = idsOf(k), {}, 0
    local tFile, tOf = {}, {}
    for _, p in ipairs(tStartParts) do tFile[p.id] = true end
    for id, mine in pairs(r) do if mine then tOf[mine] = id end end
    local tNew = HD.oldMapped(k, tFile, function(id) return tOf[id] end)
    for id, mine in pairs(r) do
      if mine and t[mine] == nil and not tNew[mine] then t[mine] = id end
      if mine ~= id then x[#x + 1] = id .. ":" .. (mine or 0) end
      n = n + 1
    end
    for _, p in ipairs(tStartParts) do if t[p.id] == nil and not tNew[p.id] then t[p.id] = false end end   -- only here
    tMapped[k] = "map"
    L("part numbers: " .. n .. " of the host's, " .. #x .. " differ, " .. nLost .. " without a pair here")
    N.send_to(k, "IDS|MAP|" .. table.concat(x, ","))
    flush(k)
  elseif (a[2] == "MAP" or a[2] == "SAME") and not MPZ.sCoopPeer then
    local t, tDiff, n = idsOf(k), {}, 0
    for id, theirs in (a[3] or ""):gmatch("(%d+):(%d+)") do tDiff[tonumber(id)] = tonumber(theirs) n = n + 1 end
    local tFile = {}
    for _, p in ipairs(HD.tPartsFor[k] or tStartParts) do tFile[p.id] = true end
    local tNew = HD.oldMapped(k, tFile, function(id) local d = tDiff[id] return d ~= 0 and (d or id) end)
    for _, p in ipairs(HD.tPartsFor[k] or tStartParts) do
      local d = tDiff[p.id]
      if t[p.id] == nil and not tNew[p.id] then if d == 0 then t[p.id] = false else t[p.id] = d or p.id end end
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
local function pv(s)
  local x, y, z = s:match("([^,]+),([^,]+),([^,]+)")
  x, y, z = tonumber(x), tonumber(y), tonumber(z)
  if not (x and y and z and math.abs(x) < 1e5 and math.abs(y) < 1e5 and math.abs(z) < 1e5) then error("not a place: " .. s:sub(1, 60)) end
  return Vector3:new(x, y, z)
end
local function decList(s) local r, n = {}, 0 for part in (s .. "~"):gmatch("(.-)~") do n = n + 1 r[n] = dec(part) end return r, n end
HD.decList = decList
-- preview + commit for hierarchies that modify volumes (paths, blueprints): the Lua side must feed the approx result back
local function commitVol(clh, tCheckpoint, bShown)   -- (bShown: shown for twenty frames at least, a ride is in it)
  local puppets = api.world.GetWorldAPIs().scenery_puppets
  acquire()
  local function M(s) if MPZ.bSteps then L("commitVol: " .. s) end end   -- (tests: a game that stops shows where)
  M("preview")
  local cl = clh:GetFullUndoChangeList()
  local wt, pt = prevPreview(cl)
  while wt == nil or pt == nil do coroutine.yield() wt, pt = prevPreview(cl) end
  wait(function() return api.undo.IsOperationComplete(wt) end)
  M("shown")
  local bApprox
  for i = 1, 300 do
    wait(function() return not puppets:HasPartsRequiringUpdate() end)
    bApprox = api.undo.CanCommitPreviewApprox(pt)
    bApprox = HD.pay(pt, bApprox, nil, "CanCommitPreviewApprox")   -- (asked before the ground is worked out: the cash stops it there already)
    if bApprox ~= nil then clh:SetCanCommitResultModifyVolumes(bApprox) end
    if bApprox and (not bShown or i >= 20) then break end
    coroutine.yield()
  end
  M("the ground now, approx=" .. tostring(bApprox))
  clh:BeginVolumeModificationsBlock()
  clh:SetPerformTerrainModificationsModifyVolumes(true)
  clh:EndVolumeModificationsBlock()
  local b, n = api.undo.CanCommitPreview(pt), 0
  while b == nil and n < 300 do coroutine.yield() n = n + 1 b = api.undo.CanCommitPreview(pt) end
  b = HD.pay(pt, b)
  if not b then
    local sWhy = "approx=" .. tostring(bApprox) .. " can=" .. tostring(b) .. " " .. HD.reasons(pt)
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    HD.paid()
    return false, sWhy
  end
  M("commit")
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  HD.paid()
  M("made")
  if tCheckpoint ~= false then api.undo.Checkpoint(tCheckpoint or {}) end   -- (false: the next message is part of the same step)
  return true
end
-- the ground from a to b in nine points, to the centimetre: what two games that judge a path differently stand on
HD.groundLine = function(a, b)
  local t, vt = {}, api.world.GetWorldAPIs().voxelterrain
  for i = 0, 8 do
    local ok, id, d = pcall(vt.RayCastAll, vt, Vector3:new(a:GetX() + (b:GetX() - a:GetX()) * i / 8, 500, a:GetZ() + (b:GetZ() - a:GetZ()) * i / 8), Vector3:new(0, -1, 0), 1000)
    t[#t + 1] = ok and id and string.format("%.2f", 500 - (tonumber(tostring(d)) or 0)) or "?"
  end
  return table.concat(t, " ")
end
-- a change of path this game refuses is tried once more, half a second later: what stood in the way may only have been passing
HD.twice = function(fn)
  local ok, why = fn()
  if ok then return ok, why end
  L("this game refuses a path, tried once more: " .. tostring(why))
  for _ = 1, 30 do coroutine.yield() end
  return fn()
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
  local ok, why = HD.twice(function()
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
  return commitVol(clh, { sMode = "VolumeSplineMode", vStartPos = vStart, vEndPos = vEnd })
  end)
  if not ok then
    local okG, sG = pcall(HD.groundLine, vStart, vEnd)
    why = tostring(why) .. " from " .. v3(vStart) .. " to " .. v3(vEnd) .. " ground " .. tostring(sG)
  end
  return (ok and "OK" or "REFUSED") .. "|PATH|" .. tostring(why)
end
-- path chunk entities and volume ids differ between the games: both are found again from a position
local SPA, PIH = api.world.GetWorldAPIs().spatial, api.world.GetWorldAPIs().PlayerInteractionHandler
local function chunkAt(v)
  local best, bestD
  for _, id in ipairs(SPA:CylinderQuery(v:PlusY(-1), v:PlusY(2), 0.6, SPA.Flag_Path, 0, 32) or {}) do
    local e = id
    for _ = 1, 6 do
      local okC, b = pcall(function() return vol:IsEditableChunk(e) end)
      if okC and b then break end
      local okP, par = pcall(function() if PIH:HasParentEntityID(e) then return PIH:GetParentID(e) end return TRF:GetParent(e) end)
      if not okP or par == nil or par == e then e = nil break end
      e = par
    end
    if e then local d = (TRF:CalculateWorldPosition(e) - v):Length() if not bestD or d < bestD then best, bestD = e, d end end
  end
  return best, bestD
end
MPZ.Coop.ChunkAt = chunkAt
MPZ.Coop.DecList, MPZ.Coop.Pv = decList, pv
-- DELCHUNK|x,y,z;x,y,z;...  positions of the demolished path chunks
H.DELCHUNK = function(a)
  -- A chunk that is not here is no reason to keep the others: refused as a whole, the two others of the same demolition stayed
  -- in this game and every path laid there afterwards was refused as well (seen by hand, 25/12/2026).
  local ids, seen, nGone = {}, {}, 0
  for sPos in a[2]:gmatch("[^;]+") do
    local id, d = chunkAt(pv(sPos))
    if not id or d > 0.3 then nGone = nGone + 1 L("no chunk to demolish at " .. sPos .. " (nearest " .. tostring(d) .. ")")
    elseif not seen[id] then seen[id] = true ids[#ids + 1] = id end
  end
  if #ids == 0 then return "OK|DELCHUNK|0|already gone" end
  local ok, why = HD.twice(function()
    local clh = volHier()
    local comp = clh:CreateCompositeObject({})
    for _, id in ipairs(ids) do clh:AddVolumeChunkToCompositeObject(comp, id, false, false) end
    clh:EndVolumeModificationsBlock()
    comp:Destroy()
    return commitVol(clh, {})
  end)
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
    local id, d = chunkAt(HD.pt(sPos))
    if not id or d > 0.3 then return "REFUSED|CHUNKS|no chunk at " .. sPos:sub(1, 40) .. " (nearest " .. tostring(d) .. ")" end
    if not seen[id] then seen[id] = true ids[#ids + 1] = id end
  end
  if #ids == 0 then return "REFUSED|CHUNKS|nothing" end
  -- the parts of the same selection (as in PARTS): all of them known here, or nothing is done
  local tP, tMap = {}, {}
  if a[15] and a[15] ~= "" then
    for sItem in (a[15] .. "\30"):gmatch("(.-)\30") do
      local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
      if b[1] == "PLACE" and #b >= 13 and partName(b[3]) then tP[#tP + 1] = { a = b, n = 4 }
      elseif b[1] == "MOVE" and #b >= 12 and PL:GetPartResourceName(tonumber(b[2]) or 0) and not HD.stale(nFrom, b[2]) then tP[#tP + 1] = { a = b, n = 3 }
      elseif b[1] ~= "RIDE" then return "REFUSED|CHUNKS|a part of the selection is unknown here" end
      if #tP > 2000 then return "REFUSED|CHUNKS|too many parts" end
    end
  end
  local tR = HD.ridesOf(a[15])
  if not tR then return "REFUSED|CHUNKS|a ride this game does not have" end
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
    local tG = {}
    for _, x in ipairs(tP) do
      local obj = clh:StartEditingPart_Scenery(x.c)
      partGround(obj, x.a)
      vPos = setXform(obj, x.a, x.n)
      if x.a[x.n + 11] and MPZ.PartSet then MPZ.PartSet.Apply(obj, x.a[x.n + 10], x.a[x.n + 11]) end
      if x.n == 4 then tMap[#tMap + 1] = { tonumber(x.a[2]), obj:GetPlacementPartID() } end
      HD.groupIn(clh, obj, x.a, tG)
    end
    if next(tG) ~= nil then HD.groupsEnd(clh) end
    if vPos then clh:SetCashPos(vPos) end
  end
  local comp = clh:CreateCompositeObject({})
  clh:BeginVolumeModificationsBlock()
  for _, id in ipairs(ids) do clh:AddVolumeChunkToCompositeObject(comp, id, a[3] == "1", false) end
  if nAct then volTerrain(comp, nAct) end
  setXform(comp, a, 4)
  local bRide = HD.ridesIn(clh, tR)
  clh:EndVolumeModificationsBlock()
  local ok, why = commitVol(clh, #tP == 0 and {}, bRide)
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
H.DELVOL = function(a)
  local v = pv(a[2])
  local nDist, nVol = tVolPrev.Raycast(vol, v:PlusY(3), Vector3:new(0, -1, 0))
  if not nVol or not vol:IsEditableVolume(nVol) then return "OK|DELVOL|already gone" end
  local clh = volHier()
  clh:RemoveVolume(nVol, false)
  clh:EndVolumeModificationsBlock()
  local ok, why = commitVol(clh, {})
  return (ok and "OK" or "REFUSED") .. "|DELVOL|" .. tostring(why)
end
-- OUTLINE|outline table|clip priority|grounded request|stamp min,max,init|px|...|scale
HD.outline = function(a)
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
  if a[17] and a[17] ~= "" then
    local nMagic = math.tointeger(tonumber(a[17]))
    if nMagic == vol.MagicMode_CutPaths or nMagic == vol.MagicMode_Standard then clh:SetMagicModeModifyVolumes(nMagic) end
  end
  clh:EndVolumeModificationsBlock()
  clh:SetCashPos(vPos)
  return commitVol(clh, {})
end
H.OUTLINE = function(a)
  local ok, why = HD.twice(function() return HD.outline(a) end)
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
      local c = {}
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
-- the path under a place: { volume, height }, or nil
HD.volUnder = function(x, y, z)
  local ok, nDist, nVol = pcall(tVolPrev.Raycast, vol, Vector3:new(x, y + 3, z), Vector3:new(0, -1, 0))
  if ok and nDist and nVol and vol:IsEditableVolume(nVol) then return nVol, y + 3 - nDist end
end
-- one of the lakes here as the message that makes it: what the game itself keeps to fill it again (TerrainEditMode.AsyncRespawnLakes)
HD.lakeAsMsg = function(sAt)
  local id = HD.lakeNear(sAt)
  if not id or type(gt.GetLakeRespawnProperties) ~= "function" then return nil end
  local p = gt:GetLakeRespawnProperties(id)
  if type(p) ~= "table" or not p.sPrefabName or not p.sSurfaceMaterialName then return nil end
  local vFill = p.vPointToFillFrom
  if type(gt.FindLakeRefillPoint) == "function" then vFill = gt:FindLakeRefillPoint(id) or vFill end
  vFill = vFill or gt:GetLakeFillPoint(id)
  local s = encList(8, vFill, p.sPrefabName, p.sSurfaceMaterialName, p.sUndersideMaterialName, p.nCleanliness, p.nTemperature, p.tColourData, p.tParticleData)
  return not s:find("[|\30]") and "LAKE|add|" .. s .. "|0" or nil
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
-- the middle of an outline once put in place ("x|y|z|forward|up|scale", as xform writes it), to look at the paths there
HD.outPts = function(sOutline, sX)
  local o, a, x, y, z = deser(sOutline, 1), {}, 0, 0, 0
  for s in (sX .. "|"):gmatch("([^|]*)|") do a[#a + 1] = tonumber(s) end
  for _, p in ipairs(o) do x, y, z = x + p.vPos:GetX() / #o, y + p.vPos:GetY() / #o, z + p.vPos:GetZ() / #o end
  local F, U, k = { a[4], a[5], a[6] }, { a[7], a[8], a[9] }, a[10] or 1
  local S = { U[2] * F[3] - U[3] * F[2], U[3] * F[1] - U[1] * F[3], U[1] * F[2] - U[2] * F[1] }
  local r = {}
  for i = 1, 3 do r[i] = f9(a[i] + k * (S[i] * x + U[i] * y + F[i] * z)) end
  return table.concat(r, ",")
end
HD.printLater = function(sPts)
  local sName = HD.sKey or ""   -- (the change it is about: a refusal comes back with it)
  return function()
    MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
      -- (a commit asked while an action of another player was being applied is really made when that action ends)
      local n = 0
      while (MPZ.Coop.bBusy or api.undo.IsBusy() or MPZ.bFrozen) and n < 900 do n = n + 1 if api.task.YieldFrame() or bStop then return end end
      for _ = 1, 4 do if api.task.YieldFrame() or bStop then return end end
      -- (in the planet hub the zoo is in the background, and the ground that would be read is the hub's)
      if MPZ.bFrozen then uncovered("a path changed just before this player left for the hub") return end
      local okV, sV = pcall(HD.volPrint, sPts)
      if okV then out("HPRINT|" .. sPts .. "|" .. sV .. "|" .. sName)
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
MPZ.Coop.VolPrint, MPZ.Coop.HandPts, MPZ.Coop.PathStyle = HD.volPrint, HD.handPts, HD.style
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
-- composite (10 fields)|terrain action|style of the tool (paint brush): a path that exists, changed with one of the path editing tools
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
  -- (the paint brush: with the style of the sender, then this player has their own again)
  local sMine
  -- (also done by Uninstall, when the session ends before this change does. What the player chose meanwhile is left)
  HD.fnBack = function()
    HD.fnBack = nil
    if sMine and sMine ~= a[15] and (sBad or HD.style() == a[15]) then local okB, b = pcall(HD.setStyle, sMine, true) if not okB or not b then L("path tool: its style is not quite what it was: " .. tostring(b)) end end
    for k, x in pairs(tBack) do pcall(function() if vol["GetVC" .. k](vol) == x.new then vol["SetVC" .. k](vol, x.old) end end) end
  end
  if not sBad and a[15] and a[15] ~= "" then
    local okM, s = pcall(HD.style)
    if not okM then sBad = "style: " .. tostring(s)
    else
      sMine = s
      local okS, b = pcall(HD.setStyle, a[15])
      if not okS or not b then sBad = "style: " .. (okS and "not the same here" or tostring(b)) end
    end
  end
  local ok, r = true, nil
  if not sBad then ok, r = pcall(handlesDo, a, sKind, tonumber(sN), sRest) end
  if HD.fnBack then local okB, eB = pcall(HD.fnBack) if not okB then L("path tool: " .. tostring(eB)) end end
  if sBad then return "REFUSED|HANDLES|setting " .. sBad:sub(1, 60) end
  if not ok then error(r, 0) end
  return r
end
HD.LK.calm = function() acquire() wait(idle0) for _ = 1, 4 do coroutine.yield() end end   -- (nothing in hand is read as if it stood there)
-- SAMEQ|number|points|picture: the host asks, once nobody builds any more, whether the paths and the ground look the same there (heal.lua)
H.SAMEQ = function(a)
  if not MPZ.sCoopPeer then return "REFUSED|SAMEQ" end
  local r = H.HPRINT({ "HPRINT", a[3], a[4] })
  return "OK|SAMEQ|" .. tostring(a[2]) .. "|" .. (r:sub(1, 3) == "OK|" and "SAME" or "OTHER") .. "|" .. r:gsub("|", " ")
end
-- HPRINT|points|what the sender's paths look like around them, once its change was made: compared with this game's
H.HPRINT = function(a)
  local sItems, sNames = tostring(a[3]):match("^(.-)#(.*)$")
  if not sItems or #tostring(a[2]) > 1000 then return "REFUSED|HPRINT|not understood" end
  -- (the tool this player holds is put aside first, as for every action: waiting for it to end would stop everything behind)
  acquire() wait(idle0)
  for _ = 1, 4 do coroutine.yield() end
  local tNames = {} for s in sNames:gmatch("[^,]+") do tNames[#tNames + 1] = s end
  local mine, i, nBad, nAll = volSample(a[2]), 0, 0, 0
  for sItem in sItems:gmatch("%S+") do
    i = i + 1
    local m = mine[i] or {}
    local sP, sG = sItem:match("^([^@]*)@?(.*)$")
    local sY, sNo = sP:match("^([^!]+)!(%d+)$")
    nAll = nAll + 1
    local bBad
    if sP == "." then bBad = m.y ~= nil
    else bBad = not m.y or not sY or math.abs(m.y - (tonumber(sY) or 1e9)) > 0.15 or (m.s:gsub("[|#, @]", "_")) ~= tNames[tonumber(sNo)] end
    if not bBad and sG ~= "" and m.g and math.abs(m.g - (tonumber(sG) or 1e9)) > 0.25 then bBad = true end
    if bBad then nBad = nBad + 1 end
  end
  if i ~= #mine then return "REFUSED|HPRINT|" .. i .. " points there, " .. #mine .. " here" end
  -- (a ray that falls on the very edge of a path may hit in one game and miss in the other)
  if nBad > math.max(2, nAll // 25) then return "REFUSED|HPRINT|" .. nBad .. " of " .. nAll .. " points differ" end
  return "OK|HPRINT|" .. nBad .. " of " .. nAll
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
HD.lakeNear = lakeNear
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
  if nTerOpen > 0 then nTerOpen = 0 prevCheckpoint(HD.undoData({})) return true end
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
  for part in (s:gsub("\31.*$", "") .. "|"):gmatch("(.-)|") do a[#a + 1] = part end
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
  b = HD.pay(pt, b)
  if not b then
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return "REFUSED|TERRAIN|" .. tostring(b)
  end
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  HD.paid()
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
  a.tBefore = HD.tPlus[nFrom] or {}   -- (forward() sends them on before this one)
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
  b = HD.pay(pt, b)
  if not b then
    st.pt = nil
    wt = HD.cancel(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return over("REFUSED|STAMP|" .. tostring(b))
  end
  st.pt = nil
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  HD.paid()
  postOps(clh)
  prevCheckpoint(HD.undoData({ sMode = a[2] == "shape" and "TerrainShapeStampMode" or "TerrainHeightStampMode" }))
  return over("OK|STAMP")
end
H.STAMP = function(a)
  acquire() wait(idle0) strokeEnd()
  local st = {}
  local ok, r = pcall(stampDo, a, st)
  if not ok then   -- nothing is left open: a preview that stays would stop everything that comes after
    if st.pt then pcall(function() local wt = HD.cancel(st.pt) wait(function() return api.undo.IsOperationComplete(wt) end) end) end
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
    if st.pt then pcall(function() local wt = HD.cancel(st.pt) wait(function() return api.undo.IsOperationComplete(wt) end) end) end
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
  b = HD.pay(pt, b)
  if not b then
    st.pt = nil
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return "REFUSED|LAKEOP|" .. tostring(b)
  end
  st.pt = nil
  wt = prevCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  HD.paid()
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
  return "REFUSED|LPRINT|the lakes are not the same here|" .. sMine
end
-- the lakes are compared, once the zoo is quiet (one look for all that came at once)
HD.lakesAsk = function()
  if HD.bLakesDue then return end
  HD.bLakesDue = true
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    local t = api.time.GetTotalTimeUnscaled()
    while api.time.GetTotalTimeUnscaled() - t < 3 do if api.task.YieldFrame() or bStop then return end end
    HD.bLakesDue = nil
    if not MPZ.bFrozen then HD.lakesLater()() end
  end)
end
do
  local t = HD.LK
  t.spotsOf, t.tSpotKind, t.settle = HD.spotsOf, HD.tSpotKind, function() if type(undo.ClearHistory) == "function" then undo.ClearHistory() end end
  t.encList, t.outPts, t.volPrint, t.volUnder, t.lakes, t.lakeAsMsg, t.lakesAsk = encList, HD.outPts, HD.volPrint, HD.volUnder, HD.lakes, HD.lakeAsMsg, HD.lakesAsk
  t.from = function() return nFrom end
  t.lakesOff = function() return gt.CheckLakesMode_Off end
  t.tell = HD.tell
  -- a name for what heal.lua gives. A refusal of it is no news: it looks again by itself, and tells when it gives up
  t.tKeys = {}
  t.key = function() local x = HD.US:Key() t.tKeys[x] = true return x end
  t.uncovered = HD.uncovered
  MPZ.Coop.Look = t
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
      b = HD.pay(pt, b)
      if not b or not (tGtPrev.IsPreviewLakeAdditionCommitableInPractice or gt.IsPreviewLakeAdditionCommitableInPractice)(gt) then
        ptL = nil
        wt = HD.cancel(pt)
        wait(function() return api.undo.IsOperationComplete(wt) end)
        HD.paid()
        return "REFUSED|LAKE|" .. tostring(b)
      end
      ptL = nil
      wt = prevCommit(pt)
      wait(function() return api.undo.IsOperationComplete(wt) end)
      HD.paid()
      return "OK|LAKE"
    end)
    if not okL and ptL then pcall(function() local wt = HD.cancel(ptL) wait(function() return api.undo.IsOperationComplete(wt) end) end) end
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
    b = HD.pay(pt, b)
    if not b then
      wt = HD.cancel(pt)
      wait(function() return api.undo.IsOperationComplete(wt) end)
      return "REFUSED|LAKE|" .. tostring(b)
    end
    wt = prevCommit(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    HD.paid()
  end
  prevCheckpoint(HD.undoData({}))
  return "OK|LAKE"
end
-- BARRIER|added posts|added panels|removed post ids|removed panel ids|added gates|removed gates   (ids are the sender's entity ids)
--   and, when there are any: |roofs|added pillars|removed pillars|changed pillars (old place, new data)
--   |changed posts|changed panels (old place, new data)|the habitats these numbers name (number=side and panel, or place#rank)
-- A gate ("attachable prop") is held by a panel, and it is the habitat itself for the game: a fence closed without its gate was no
-- habitat in the other games, and the whole zoo was sent each time one was built by hand (seen by hand with an aquarium, 25/12/2026).
local hb = api.world.GetWorldAPIs().habitatboundary
MPZ.Coop.tBoundaryMap = MPZ.Coop.tBoundaryMap or {}
MPZ.Coop.tFences = {}   -- entity ids of the posts and panels made in this session, in this game
local tBMap = MPZ.Coop.tBoundaryMap
local function fenceAt(v, w) return v and w and math.abs(v:GetX() - w:GetX()) < 0.05 and math.abs(v:GetY() - w:GetY()) < 0.05 and math.abs(v:GetZ() - w:GetZ()) < 0.05 end
-- the fences at a place, with all that is joined to them: a fence that closes no habitat (its gate taken away, or loaded with the zoo
-- as it was) is in no list of the game, and nothing done to it was made in the other games
-- What is joined to a fence, from post to panel to post. The game has a function for it (GetAllConnectedBoundaryObjects, a double click with the
-- fence tool): for the panel that joined a free fence to a glass wall it raised an error that no pcall catches and that leaves the coroutine for
-- ever. The session was gone without a word, ten seconds later the host sent its zoo to everybody, eight times in nine minutes (27/12/2026).
-- tSeen: what was walked through already, by entity id. add is given everything found, and nothing is walked twice.
HD.joined = function(o, add, tSeen)
  local bAny, tTo, i = false, { o }, 1
  tSeen = tSeen or {}
  while tTo[i] and i <= 20000 do
    local x = tTo[i]
    i = i + 1
    local okD, d = pcall(function() return x:GetAllData() end)
    if okD and type(d) == "table" and d.nEntityID and not tSeen[d.nEntityID] then
      tSeen[d.nEntityID] = true
      if add(x) then bAny = true end
      if d.vBasePosStart then
        for _, k in ipairs({ "oStartControlPost", "oEndControlPost" }) do if d[k] ~= nil then tTo[#tTo + 1] = d[k] end end   -- (a panel can have lost one)
        if d.oAttachedProp and add(d.oAttachedProp) then bAny = true end
      elseif d.vPos and not d.sPropName then
        local okP, t = pcall(hb.GetPanelsConnectedToControlPost, hb, x)
        for _, q in ipairs(okP and type(t) == "table" and t or {}) do tTo[#tTo + 1] = q end
      end
    end
  end
  return bAny
end
-- ... and in place of that function of the game: "select everything joined to it" of the fence tool calls it for a panel that belongs to no habitat,
-- or to two, and the whole game stopped when it was called for a fence with a panel that has lost a post (seen 27/12/2026). One object, or a
-- selection; what comes back is a selection. Second result: whether every panel there has its two posts (the game's own function can be used then).
HD.joinedTo = function(o)
  local tSel, tFrom, tSeen, tHab = { tPanels = {}, tControlPosts = {}, tAttachableProps = {}, tRoofPillars = {}, tRoofs = {} }, { o }, {}, {}
  local bWhole = true
  if type(o) == "table" and not o.GetAllData then
    tFrom = {}
    for _, k in ipairs({ "tPanels", "tControlPosts", "tAttachableProps" }) do for x in pairs(o[k] or {}) do tFrom[#tFrom + 1] = x if k == "tAttachableProps" then tSel[k][x] = true end end end   -- (each with what is joined to it)
    for _, k in ipairs({ "tRoofPillars", "tRoofs" }) do for x, v in pairs(o[k] or {}) do tSel[k][x] = v end end
  end
  local function add(x)
    local d = x:GetAllData()
    local t = d.vBasePosStart and tSel.tPanels or not d.sPropName and d.vPos and tSel.tControlPosts   -- (no gates: as the game's own does)
    if d.vBasePosStart and not (HD.postIn(d.oStartControlPost) and HD.postIn(d.oEndControlPost)) then bWhole = false end
    if not t or t[x] then return false end
    t[x] = true
    for _, n in ipairs({ d.nLeftHabitatID or 0, d.nRightHabitatID or 0 }) do if n > 0 then tHab[n] = true end end
    return true
  end
  for _, x in ipairs(tFrom) do
    local d = x:GetAllData()
    HD.joined(d.sPropName and hb:GetPanelForAttachableProp(x) or x, add, tSeen)
  end
  for n in pairs(tHab) do   -- (the roof over it, and what holds it)
    local okH, t = pcall(hb.GetBoundaryObjectsForHabitat, hb, n)
    for _, k in ipairs({ "tRoofPillars", "tRoofs" }) do for x, v in pairs(okH and type(t) == "table" and t[k] or {}) do tSel[k][x] = v end end
  end
  return tSel, bWhole
end
if type(hb.GetAllConnectedBoundaryObjects) == "function" then
  tVolPrev["hb:GetAllConnectedBoundaryObjects"] = hb.GetAllConnectedBoundaryObjects
  local prev = hb.GetAllConnectedBoundaryObjects
  rawset(hb, "GetAllConnectedBoundaryObjects", function(self, o, ...)
    local t, bWhole = HD.joinedTo(o)
    if bWhole then return prev(self, o, ...) end
    L("a fence with a panel that has lost a post: selected without the game's own function")
    return t
  end)
  if MPZ and MPZ.Coop then MPZ.Coop.FenceSel = function(o) return HD.joinedTo(o), prev(hb, o) end end   -- (tests: ours and the game's)
end
-- The places a message about fences speaks of (its posts, the ends of its panels), as text: "x,y,z;x,y,z;..."
HD.fencePos = function(s)
  local t, n = {}, 0
  for x, y, z in tostring(s):gsub("v%w*Dir%w*=v[^;~|]*", ""):gmatch("(%-?%d[%d%.e%-]*),(%-?%d[%d%.e%-]*),(%-?%d[%d%.e%-]*)") do
    local a, b, c = tonumber(x), tonumber(y), tonumber(z)
    if a and b and c and math.abs(a) < 1e5 and math.abs(b) < 1e5 and math.abs(c) < 1e5 then
      local k = string.format("%.1f,%.1f,%.1f", a, b, c)
      if not t[k] then
        if n >= 400 then return table.concat(t, ";"), true end   -- (true: not all of them)
        n = n + 1 t[k] = true t[n] = x .. "," .. y .. "," .. z
      end
    end
  end
  return table.concat(t, ";")
end
-- does this message of a fence hold a roof or a pillar? FENCEFIX says nothing of these: such a change can't be put right by it
HD.fenceRoof = function(s)
  local a = {} for x in (tostring(s):gsub("\31.*$", "") .. "|"):gmatch("(.-)|") do a[#a + 1] = x end
  return #(a[8] or "") + #(a[9] or "") + #(a[10] or "") + #(a[11] or "") > 0
end
-- WHO CHANGED WHICH FENCE LAST? Two players change the same piece within the same second: each game has made its own change first and the other's
-- after it, and they end up different. The host remembers the places of the last seconds, by player. When a change comes for a place that somebody
-- else has just changed, or could not be made as it was asked, the host tells how these places look in its zoo (FENCEFIX): everybody has the same
-- fence again at once, the host's. (who: 0 = the host itself, a number = that guest, "fix" = told how it looks)
HD.tFenceEdits = {}
HD.fenceEdit = function(who, sPos)
  if sPos == "" then return end
  local t = HD.tFenceEdits
  t[#t + 1] = { who = who, t = api.time.GetTotalTimeUnscaled(), s = sPos }
  if #t > 60 then table.remove(t, 1) end
end
HD.fenceClash = function(who, sPos)   -- somebody else was there in the last six seconds
  local now, tMine = api.time.GetTotalTimeUnscaled(), {}
  for x, y, z in sPos:gmatch("([^,;]+),([^,;]+),([^,;]+)") do tMine[#tMine + 1] = { tonumber(x), tonumber(y), tonumber(z) } end
  for _, e in ipairs(HD.tFenceEdits) do
    if e.who ~= who and now - e.t < 6 then
      for sX, sY, sZ in e.s:gmatch("([^,;]+),([^,;]+),([^,;]+)") do
        local x, y, z = tonumber(sX), tonumber(sY), tonumber(sZ)
        for _, p in ipairs(tMine) do if math.abs(p[1] - x) < 0.15 and math.abs(p[2] - y) < 0.15 and math.abs(p[3] - z) < 0.15 then return e end end
      end
    end
  end
end
-- the host tells one guest, or all of them (k nil), how the fences at these places look
HD.nTruth = 0
HD.fenceAsk = function(k, sPos)
  if MPZ.sCoopPeer or sPos == "" then return end
  HD.nTruth = HD.nTruth + 1
  MPZ.Coop.tInject[#MPZ.Coop.tInject + 1] = { s = "FENCETRUTH|" .. (k or "all") .. "|" .. sPos, k = 0 }
end
-- A fence this game tells: which places, by the name of the change (an answer brings only that)
HD.tFenceTold = {}
HD.fenceTold = function(s, bOwn)
  if MPZ.sCoopPeer then return end
  local sPos, bCut = HD.fencePos(s)
  if bOwn then HD.fenceEdit(0, sPos) end
  local t = HD.tFenceTold
  if HD.sKey then t[#t + 1] = { sKey = HD.sKey, s = sPos, bNo = bCut or sPos == "" or HD.fenceRoof(s) } if #t > 100 then table.remove(t, 1) end end
end
-- a guest could not make it as it was asked: the host tells it how these places look. false: not known which places
HD.fenceSaid = function(k, sKey)
  for i = #HD.tFenceTold, 1, -1 do local x = HD.tFenceTold[i] if sKey and x.sKey == sKey then if x.bNo then return false end HD.fenceAsk(k, x.s) return true end end
  return false
end
-- a guest could not make all of what it was told, or the host could not tell it: once more, then that guest gets the zoo
HD.tFenceOdd, HD.tFenceSent = {}, {}
HD.fenceOdd = function(k, sPos)
  local s, now = tostring(k) .. "|" .. tostring(sPos), api.time.GetTotalTimeUnscaled()
  local t = HD.tFenceOdd
  for x, n in pairs(t) do if now - n > 600 then t[x] = nil end end
  if sPos and sPos ~= "" and not t[s] then t[s] = now HD.fenceAsk(k, sPos) return end
  t[s] = nil
  -- (the zoo was sent for these very places already, and it is still so: once more would not help)
  local u = HD.tFenceSent
  if u[s] and now - u[s] < 1800 then L("fence: still not the same for guest " .. tostring(k) .. " after a load, left as it is")
    if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Une clôture reste un peu différente chez un joueur. Le zoo n'est pas renvoyé pour cela.", "A fence stays a little different in a player's zoo. The zoo is not sent again for it.") end
    return
  end
  u[s] = now
  HD.uncovered("the fences could not be made the same", k)
end
-- (called by the host for what a guest asked, with the answer it gets. A fence the game refuses is taken back by that guest: HD.takeBack)
HD.fenceAfter = function(k, a, res)
  if MPZ.sCoopPeer or a[1] ~= "BARRIER" or k == 0 then return end
  res = tostring(res)
  if res:sub(1, 8) == "REFUSED|" then return end
  local sAll = table.concat(a, "|")
  local sPos, bCut = HD.fencePos(sAll)
  local bOdd = res:sub(1, 3) ~= "OK|" or res:find("|odd", 1, true) ~= nil
  -- (a roof, or more places than can be told: that guest has something this zoo has not)
  if bOdd and (sPos == "" or bCut or HD.fenceRoof(sAll)) then HD.uncovered("a fence of a guest this game could not build: " .. res:sub(1, 80), k) return end
  if sPos == "" then return end
  local e = HD.fenceClash(k, sPos)
  HD.fenceEdit(k, sPos)
  if bOdd or e then
    L("fence: " .. (bOdd and "not as it was asked (" .. res:sub(1, 90) .. ")" or "somebody else changed it a moment ago (" .. tostring(e.who) .. ")") .. ", everybody is told how it looks here")
    HD.fenceAsk(nil, HD.fencePos(sPos .. (e and ";" .. e.s or "")))
  end
end
-- What the fence tool of this player has selected, after a change by somebody else: a post, a panel or a gate that is gone must not stay in its
-- hands. It made a new panel from it at the next frame, and the zoo then held a panel without a post, or the game stopped.
HD.fenceHand = function()
  local m = HD.mode()
  if type(m) ~= "table" or m.habitatBoundaryAPI == nil or type(m._SelectSingleOrMulti) ~= "function" or type(m._ConvertSelectionToMultiSelect) ~= "function" then return end
  local tSel, tNew, bGone, bAny = m:_ConvertSelectionToMultiSelect(), {}, false, false
  local tIs = {
    tPanels = function(o) return hb:IsCommittedPanel(o) end, tControlPosts = function(o) return hb:IsCommittedControlPost(o) end,
    tAttachableProps = function(o) return hb:GetPanelForAttachableProp(o) ~= nil end,
    tRoofPillars = function(o) local n = o:GetAllData().nEntityID return n ~= nil and (hb:GetBoundaryObjectFromEntity(n)) == true end,
    -- (the game is only asked about the habitats that are there, never about a roof that may be gone)
    tRoofs = function(n) for _, e in pairs(api.world.GetWorldAPIs().habitat:GetHabitats() or {}) do if hb:GetRoof(e) == n then return true end end return false end,
  }
  for k, t in pairs(tSel) do
    tNew[k] = {}
    for o, v in pairs(t) do
      local ok, b = pcall(tIs[k] or function() return true end, o)
      if ok and b then tNew[k][o] = v bAny = true else bGone = true end
    end
  end
  if not bGone then return end
  L("local tool: a piece of fence it had selected is gone, " .. (bAny and "the rest stays selected" or "nothing is selected any more"))
  local bWas = bRemote
  bRemote = false
  local ok, err = pcall(function()
    m.oCommitSelectedPost, m.oCommitSelectedPanel = nil, nil
    m.tQueuedEdits = {}
    if m._IsDragging and m:_IsDragging() and m.SetCategoryDefaultMode then m:SetCategoryDefaultMode() end
    m:_SelectSingleOrMulti(tNew)
  end)
  bRemote = bWas
  if ok then return true end
  L("local tool: its selection could not be changed: " .. tostring(err))
  pcall(function() require("Editors.Shared.BaseEditMode").SetNewMode("Select") end)
  return true
end
-- (placed while another player's change was being made, and then not possible any more: the others must not get it)
-- -> was it made, and if not: was a part of it?
HD.fenceMade = function(tP, tQ, tDel)
  local nYes, nNo = 0, 0
  local function say(b) if b then nYes = nYes + 1 else nNo = nNo + 1 end end
  local ok = pcall(function()
    for _, o in ipairs(tP) do say(hb:IsCommittedControlPost(o)) end
    for _, o in ipairs(tQ) do say(hb:IsCommittedPanel(o)) end
    for _, o in ipairs(tDel) do if o:GetAllData().vBasePosStart then say(not hb:IsCommittedPanel(o)) else say(not hb:IsCommittedControlPost(o)) end end
  end)
  return not ok or nNo == 0, nYes > 0
end
-- ... and the change it was showing: one that names a post or a panel that is gone is never shown again
HD.fenceGone = function(cl)
  local rec = cl ~= nil and tOwner[cl]
  local b = rec and rec.bcl
  if not b then return false end
  local ok, bBad = pcall(function()
    local tMine = {}
    local function list(g) return b[g] and b[g](b) or {} end
    for _, o in pairs(list("GetAddedControlPosts")) do tMine[o] = true end
    for o, n in pairs(list("GetChangedNewControlPosts")) do tMine[n] = true if not hb:IsCommittedControlPost(o) then return true end end
    for _, o in pairs(list("GetRemovedControlPosts")) do if not hb:IsCommittedControlPost(o) then return true end end
    for _, o in pairs(list("GetRemovedPanels")) do if not hb:IsCommittedPanel(o) then return true end end
    local function ends(o) local d = o:GetAllData() for _, k in ipairs({ "oStartControlPost", "oEndControlPost" }) do if d[k] == nil or not tMine[d[k]] and not hb:IsCommittedControlPost(d[k]) then return true end end end
    for o, n in pairs(list("GetChangedPanels")) do if not hb:IsCommittedPanel(o) or ends(n) then return true end end
    for _, o in pairs(list("GetAddedPanels")) do if ends(o) then return true end end
    return false
  end)
  if not ok then L("local tool: the fence in hand can't be looked at: " .. tostring(bBad)) return false end
  return bBad
end
HD.postIn = function(o)
  if o == nil then return false end
  if type(hb.IsCommittedControlPost) ~= "function" then return true end
  local ok, b = pcall(hb.IsCommittedControlPost, hb, o)
  return not ok or b ~= false
end
-- The posts and the panels at these places: { posts = { { o, d } }, panels = { ... } }
HD.fencesAt = function(sPos)
  local r, tSeen = { posts = {}, panels = {} }, {}
  local function add(o)
    local okD, d = pcall(function() return o:GetAllData() end)
    if not okD or type(d) ~= "table" or not d.nEntityID or tSeen[d.nEntityID] then return end
    tSeen[d.nEntityID] = true
    if d.vBasePosStart then r.panels[#r.panels + 1] = { o = o, d = d } elseif d.vPos and not d.sPropName then r.posts[#r.posts + 1] = { o = o, d = d } end
  end
  for sAt in tostring(sPos):gmatch("[^;]+") do
    local v = pv(sAt)
    for _, e in ipairs(v and SPA:CylinderQuery(v:PlusY(-1.5), v:PlusY(3), 0.6, SPA.Flag_HabitatBoundary, 0, 512) or {}) do
      local ok, bHit, oPanel, oPost = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
      if ok and bHit and oPost and fenceAt(oPost:GetAllData().vPos, v) then
        add(oPost)
        for _, q in ipairs(hb:GetPanelsConnectedToControlPost(oPost) or {}) do add(q) end
      elseif ok and bHit and oPanel then
        local d = oPanel:GetAllData()
        if fenceAt(d.vBasePosStart, v) or fenceAt(d.vBasePosEnd, v) then add(oPanel) end
      end
    end
  end
  return r
end
HD.fencesNear = function(v, add)
  local bAny, tWalked = false, {}
  for _, e in ipairs(SPA:CylinderQuery(v:PlusY(-1.5), v:PlusY(3), 0.6, SPA.Flag_HabitatBoundary, 0, 512) or {}) do
    local ok, bHit, oPanel, oPost, oProp, oPillar = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
    local o = ok and bHit and (oPost or oPanel or oProp or oPillar)
    if o then
      if add(o) then bAny = true end
      if oPost or oPanel then
        if HD.joined(o, add, tWalked) then bAny = true end
      end
    end
  end
  return bAny
end
local function allFences()
  local tAll, tSeen = {}, {}
  local function add(o)
    local okD, d = pcall(function() return o:GetAllData() end)
    if okD and type(d) == "table" and d.nEntityID and not tSeen[d.nEntityID] then tSeen[d.nEntityID] = true tAll[#tAll + 1] = { o = o, d = d } return true end
  end
  local function addSelection(t) for _, x in pairs(type(t) == "table" and t or {}) do if type(x) == "table" then for o in pairs(x) do if type(o) ~= "number" and type(o) ~= "string" then add(o) end end end end end
  local WA = api.world.GetWorldAPIs()
  for _, h in ipairs(WA.habitat:GetHabitats() or {}) do pcall(function() addSelection(hb:GetBoundaryObjectsForHabitat(WA.habitat:GetHabitatIDFromEntityID(h))) end) end
  local tWalked = {}
  for _, e in pairs(MPZ.Coop.tFences) do
    local okE, bHit, oPanel, oPost = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
    if okE and bHit and (oPost or oPanel) then HD.joined(oPost or oPanel, add, tWalked) end
  end
  tAll.add = add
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
-- the colours of a panel or of a gate, as data() writes them ("fx", the type of the key, the key), put back in one table
HD.colours = function(t)
  local tFx, tK
  for k, c in pairs(t) do
    local sT, sKey = tostring(k):match("^fx([ns])(.+)$")
    if sT then tFx, tK = tFx or {}, tK or {} tK[#tK + 1] = k tFx[sT == "n" and (math.tointeger(tonumber(sKey)) or tonumber(sKey)) or sKey] = c end
  end
  if tFx then for _, k in ipairs(tK) do t[k] = nil end t.tFlexiColours = tFx end
end
-- the gate held by the panel between these two places
HD.gateOn = function(tAll, vA, vB)
  if not vA or not vB then return nil end
  local x, z, best, nBest = (vA:GetX() + vB:GetX()) / 2, (vA:GetZ() + vB:GetZ()) / 2, nil, 2
  for _, e in ipairs(tAll) do
    if e.d.sPropName and e.d.vPos then
      local d = math.sqrt((e.d.vPos:GetX() - x) ^ 2 + (e.d.vPos:GetZ() - z) ^ 2)
      if d < nBest then nBest, best = d, e.o end
    end
  end
  return best
end
-- A gate taken away. Its panel stays: the game's own function lets go of the gate there as well (taken out of the change list alone, the
-- game stopped when this was undone, 25/12/2026). Its panel goes too, or is made again: the change list says all of it.
HD.gateOff = function(hb, bcl, o, tGone)
  local p = hb:GetPanelForAttachableProp(o)
  local bPanel = p == nil
  for _, x in ipairs(tGone) do if x == p then bPanel = true end end
  if bPanel then bcl:RemoveAttachableProp(o) return end
  local d = o:GetAllData()
  hb:DeleteAttachableProp(o, HD.gateEdit(bcl, d.sPropName, d.vPos, d.vDir, p:GetAllData()))
end
-- what the fence tool gives the functions of the gates: the place, the way it faces, and the fence it stands in (q)
HD.gateEdit = function(bcl, sName, vPos, vDir, q)
  local V = require("Vector3")
  return { oHabitatBoundaryChangeList = bcl, vRayStart = vPos + V:new(0, 10, 0) - vDir * 10, vRayDir = (vDir * 10 + V:new(0, -10, 0)):Normalised(), vFacingDirection = vDir,
    nSmoothness = q.nSmoothness, nPanelMode = q.nPanelMode, nHeightAngleStart = q.nHeightAngleStart, nHeightAngleEnd = q.nHeightAngleEnd,
    nWindowCutDistFromBase = q.nWindowCutDistFromBase, nWindowCutDistFromTop = q.nWindowCutDistFromTop, nBoundaryExtraFlags = q.nBoundaryExtraFlags,
    nTopRelativeHeight = q.nWorldHeightStart - q.vBasePosStart:GetY(), nTopWorldHeight = q.nWorldHeightStart, bTopHeightWorldRelative = false,
    bBottomHeightWorldRelative = false, vPlacePoint = vPos, bUseHeightDeadZones = true, nDeadZoneRange = 0.5, bAlignMultiSelectHeights = false,
    sBoundaryType = q.sBoundaryType, sHabitatType = sName:find("^[Aa]quarium") and "Aquarium" or "Standard" }
end
-- A gate moved along its fence: the game changes its place without a word in the change list (seen 25/12/2026), which only tells the panels.
-- The game's own function moves it here as well, and what comes out must be the same panels.
HD.gateMoved = function(a, hb, bcl, tAll, at)
  local tNew, tP, tOut = {}, {}, {}
  if a[6] and a[6] ~= "" then for _, g in ipairs((decList(a[6]))) do tNew[g.nEntityID or 0] = true end end
  if not a[3] or a[3] == "" then return end
  tP = decList(a[3])
  if a[5] and a[5] ~= "" then for _, x in ipairs((decList(a[5]))) do local sA, sB = tostring(x):match("^Q([^>]+)>(.+)$") if sA then tOut[#tOut + 1] = { pv(sA), pv(sB) } end end end
  for _, t in ipairs(tP) do
    if t.idoAttachedProp and not tNew[t.idoAttachedProp] and t.vGate and t.vGateDir and HD.plainName(t.sGate) then
      for _, e in ipairs(tAll) do
        local p = e.d.sPropName == t.sGate and hb:GetPanelForAttachableProp(e.o)
        local d = p and p:GetAllData()
        local bHere = false
        for _, x in ipairs(d and tOut or {}) do if at(d.vBasePosStart, x[1]) and at(d.vBasePosEnd, x[2]) or at(d.vBasePosStart, x[2]) and at(d.vBasePosEnd, x[1]) then bHere = true end end
        if bHere and ((e.d.vPos - t.vGate):Length() > 0.05 or (e.d.vDir - t.vGateDir):Length() > 0.05) then
          HD.fenceKind(t.sBoundaryType)
          hb:PlaceAttachableProp(t.sGate, HD.gateEdit(bcl, t.sGate, t.vGate, t.vGateDir, t), e.o)
          for _, w in ipairs(tP) do
            local bSame = false
            for _, o in pairs(bcl:GetAddedPanels() or {}) do
              local q = o:GetAllData()
              if at(q.vBasePosStart, w.vBasePosStart) and at(q.vBasePosEnd, w.vBasePosEnd) or at(q.vBasePosStart, w.vBasePosEnd) and at(q.vBasePosEnd, w.vBasePosStart) then bSame = true end
            end
            if not bSame then error("the fence of a gate that was moved is not the same here") end
          end
          return true
        end
      end
    end
  end
end
-- A selection of fences moved with a gate in it: the change list tells the panels and the posts, not the gate (seen 25/12/2026: it stayed
-- where it was in the other games). The game's own function moves the same selection here, and the panels must come out the same.
HD.selMoved = function(a, hb, bcl, existing, at)
  if not a[13] or a[13] == "" or not a[12] or a[12] == "" then return end
  local V = require("Vector3")
  local function flat(v) return V:new(v:GetX(), 0, v:GetZ()) end
  local t, tP, vOff, q, nY = decList(a[13]), decList(a[12]), nil, nil, 0
  for i = 1, #t - 1, 2 do
    local n = t[i + 1]
    if type(t[i]) == "string" and type(n) == "table" and n.vGate and n.vBasePosStart and n.vBasePosEnd then
      local d = existing(t[i]):GetAllData()
      if d.oAttachedProp then
        local v = flat(n.vGate - d.oAttachedProp:GetAllData().vPos)
        if v:Length() > 0.03 then
          if vOff and (vOff - v):Length() > 0.02 then error("gates moved in a way this game cannot do again") end
          if type(n.nMoveY) == "number" and math.abs(n.nMoveY) < 1000 then nY = n.nMoveY end
          vOff, q = vOff or v, { d.oAttachedProp:GetAllData(), d }
        end
      end
    end
  end
  if not vOff then return end
  local function moved(v, w) return (flat(w - v) - vOff):Length() < 0.02 end
  local sel, nPosts = { tPanels = {}, tControlPosts = {}, tAttachableProps = {}, tRoofPillars = {}, tRoofs = {} }, 0
  for i = 1, #tP - 1, 2 do
    local n = tP[i + 1]
    if type(tP[i]) == "string" and type(n) == "table" and n.vPos and moved(pv(tP[i]:sub(2)), n.vPos) then sel.tControlPosts[existing(tP[i])] = true nPosts = nPosts + 1 end
  end
  if nPosts == 0 then return end   -- (the gate was not quite at the same place here: nothing was moved)
  for i = 1, #t - 1, 2 do
    local n = t[i + 1]
    if type(t[i]) ~= "string" or type(n) ~= "table" or not n.vBasePosStart or not n.vBasePosEnd then error("changed fence not understood") end
    local o = existing(t[i])
    local d = o:GetAllData()
    -- (the panels at the edge of the selection only follow one of their posts)
    if moved(d.vBasePosStart, n.vBasePosStart) and moved(d.vBasePosEnd, n.vBasePosEnd) or moved(d.vBasePosStart, n.vBasePosEnd) and moved(d.vBasePosEnd, n.vBasePosStart) then
      sel.tPanels[o] = true
      if d.oAttachedProp then sel.tAttachableProps[d.oAttachedProp] = true end
    end
  end
  hb:MultiSelectMove(sel, V:new(vOff:GetX(), nY, vOff:GetZ()), HD.gateEdit(bcl, q[1].sPropName, q[1].vPos, q[1].vDir, q[2]))
  -- what came out must be what the other player has: the panels, how high they are, the posts (a gate still tells its old place here)
  local tNow, tPosts = {}, {}
  for _, o in pairs(bcl:GetChangedPanels() or {}) do tNow[#tNow + 1] = o:GetAllData() end
  for _, o in pairs(bcl:GetChangedNewControlPosts() or {}) do tPosts[#tPosts + 1] = o:GetAllData() end
  local function near(x, y) return math.abs((x or 0) - (y or 0)) < 0.1 end
  for i = 1, #t - 1, 2 do
    local n, bSame = t[i + 1], false
    for _, d in ipairs(tNow) do
      if at(d.vBasePosStart, n.vBasePosStart) and at(d.vBasePosEnd, n.vBasePosEnd) and near(d.nWorldHeightStart, n.nWorldHeightStart) and near(d.nWorldHeightEnd, n.nWorldHeightEnd)
          or at(d.vBasePosStart, n.vBasePosEnd) and at(d.vBasePosEnd, n.vBasePosStart) and near(d.nWorldHeightStart, n.nWorldHeightEnd) and near(d.nWorldHeightEnd, n.nWorldHeightStart) then bSame = true break end
    end
    if not bSame then error("the fences moved with a gate are not the same here: " .. v3(n.vBasePosStart)) end
  end
  for i = 1, #tP - 1, 2 do
    local n, bSame = tP[i + 1], false
    for _, d in ipairs(tPosts) do if at(d.vPos, n.vPos) then bSame = true break end end
    -- (the posts beside the selection are only turned a little: one of them that is missing is not told)
    if not bSame and moved(pv(tP[i]:sub(2)), n.vPos) then error("the posts moved with a gate are not the same here") end
  end
  return true
end
-- that number for a new habitat, or another one when it is taken here
HD.freeHabitat = function(n, tNew)
  local H, tUsed, nMax = api.world.GetWorldAPIs().habitat, {}, n
  for _, h in pairs(H:GetHabitats() or {}) do local x = H:GetHabitatIDFromEntityID(h) if x then tUsed[x] = true if x > nMax then nMax = x end end end
  for _, x in pairs(tNew) do tUsed[x] = true if x > nMax then nMax = x end end
  return tUsed[n] and nMax + 1 or n
end
-- the habitat of that name; two games may round the same place differently in the last figure
HD.habitatAt = function(sKey)
  local WA = api.world.GetWorldAPIs()
  local e = MPZ.SetSync and MPZ.SetSync.Find(sKey)
  if e and WA.habitat:IsHabitat(e) then return e end
  local v, best, nBest = pv((tostring(sKey):gsub("#[%d.]+$", ""))), nil, 0.05
  for _, h in pairs(WA.habitat:GetHabitats() or {}) do
    local ok, p = pcall(function() return WA.transform:CalculateWorldPosition(h) end)
    local d = ok and p and (p - v):Length() or 1
    if d < nBest then best, nBest = h, d end
  end
  if not best then error("no habitat at " .. tostring(sKey)) end
  return best
end
HD.plainName = function(s) return type(s) == "string" and #s < 80 and s:find("^[%w_]+$") ~= nil end
-- the kinds of fence of the game, from its own list: a kind it does not have must not reach it
HD.fenceKind = function(s)
  if s == nil then return end   -- (a post of its own has none)
  if not HD.tFenceKinds then
    local t = {}
    pcall(function()
      local D = api.database
      local ps = D.GetPreparedStatementInstance("HabitatBoundary", "GetSimulationData")
      D.BindComplete(ps) D.Step(ps)
      for _, r in ipairs(D.GetAllResults(ps, true, 0) or {}) do local n = type(r) == "table" and (r[1] or r.BoundaryType or r.Type) or r if type(n) == "string" then t[n] = true end end
      D.Reset(ps)
    end)
    HD.tFenceKinds = t
  end
  if not HD.plainName(s) or next(HD.tFenceKinds) and not HD.tFenceKinds[s] then error("a kind of fence this game does not have: " .. tostring(s)) end
end
HD.applyRoofs = function(a, hb, bcl)
  local WA = api.world.GetWorldAPIs()
  local function list(s) if not s or s == "" then return {} end return (decList(s)) end
  local function data(t)
    t.nEntityID = nil
    HD.colours(t)
    if not HD.plainName(t.sPillarType) or not t.vBasePos then error("a pillar without its place") end
    local o = hb:CreateNewRoofPillar(t)
    if not o then error("no such pillar") end
    return o
  end
  local function old(s) local o = type(s) == "string" and s:sub(1, 1) == "I" and HD.pillarAt(pv(s:sub(2))) if not o then error("no pillar at " .. tostring(s)) end return o end
  for _, t in ipairs(list(a[8])) do
    local e = HD.habitatAt(t.h)
    local nID, oRoof = WA.habitat:GetHabitatIDFromEntityID(e), hb:GetRoof(e)
    local d = {}
    for k, v in pairs(t) do if k:sub(1, 1) == "d" then d[k:sub(2)] = v end end
    HD.colours(d)
    if t.k == "R" then if oRoof ~= nil then bcl:RemoveRoof(nID) end
    elseif not HD.plainName(d.sRoofType) then error("a roof without its kind")
    elseif oRoof ~= nil then bcl:ChangeRoof(nID, d) else bcl:AddRoof(nID, d) end
  end
  for _, t in ipairs(list(a[9])) do bcl:AddRoofPillar(data(t)) end
  for _, s in ipairs(list(a[10])) do bcl:RemoveRoofPillar(old(s)) end
  local t = list(a[11])
  for i = 1, #t - 1, 2 do bcl:ChangeRoofPillar(old(t[i]), data(t[i + 1])) end
end
-- A panel that is to be replaced (a post put in its middle, another kind) and that somebody has moved or taken away meanwhile: what was to stand in
-- its place is not made. The panel taken away came back as two halves, or the halves stood beside the one that was moved, 27/12/2026.
-- tLost: the panels that are gone, "Qx,y,z>x,y,z", and by that name what each was to be changed into. The new panels that lead from one end of it to the other go, and the new posts only they use.
HD.notInstead = function(a, tLost)
  if (a[3] or "") == "" then return false end
  local tQ, bAny = {}, false
  for s in a[3]:gmatch("[^~]+") do local t = dec(s) if type(t) ~= "table" or not t.vBasePosStart or not t.vBasePosEnd then return false end tQ[#tQ + 1] = { s = s, p = t.vBasePosStart, q = t.vBasePosEnd } end
  for _, id in ipairs(tLost) do local t = tLost[id] if type(t) == "table" and t.vBasePosStart and t.vBasePosEnd then tQ[#tQ + 1] = { p = t.vBasePosStart, q = t.vBasePosEnd, bOut = true } end end
  for _, id in ipairs(tLost) do
    local sA, sB = tostring(id):match("^Q([^>]+)>(.+)$")
    local vA, vB = sA and pv(sA), sB and pv(sB)
    -- (each step along a panel not used yet, the way back kept with it)
    local tTo, tSeen, i = { vA and { v = vA } }, {}, 1
    while tTo[i] do
      local x = tTo[i]
      i = i + 1
      if fenceAt(x.v, vB) then
        while x.x do x.x.bOut, bAny = true, true x = x.from end
        break
      end
      for n, y in ipairs(tQ) do
        local w = not tSeen[n] and (fenceAt(y.p, x.v) and y.q or fenceAt(y.q, x.v) and y.p)
        if w then tSeen[n] = true tTo[#tTo + 1] = { v = w, x = y, from = x } end
      end
    end
  end
  if not bAny then return false end
  local tKeep, tP = {}, {}
  for _, y in ipairs(tQ) do if not y.bOut and y.s then tKeep[#tKeep + 1] = y.s end end
  for s in (a[2] or ""):gmatch("[^~]+") do
    local t, bOut, bIn = dec(s), false, false
    for _, y in ipairs(type(t) == "table" and t.vPos and tQ or {}) do if fenceAt(y.p, t.vPos) or fenceAt(y.q, t.vPos) then if y.bOut then bOut = true else bIn = true end end end
    if bIn or not bOut then tP[#tP + 1] = s end
  end
  a[2], a[3] = table.concat(tP, "~"), table.concat(tKeep, "~")
  return true
end
local function applyBarrier(a, bLocal)
  -- (a copy: the host passes the message it received on to the other guests, whole)
  local tMsg = a
  a = {} for k, v in pairs(tMsg) do a[k] = v end
  -- every post and panel that can be reached: those of the habitats, those made in this session, and what is joined to them
  local tAll
  local function all() tAll = tAll or allFences() return tAll end
  local at = fenceAt
  local function existing(id, vHint)
    if type(id) == "string" or vHint then
      local c, sA, sB = "P", nil, nil
      if type(id) == "string" then c, sA, sB = id:sub(1, 1), id:sub(2):match("^([^>]+)>?(.*)$") end
      local vA, vB = vHint or pv(sA), c == "Q" and pv(sB) or nil
      local function look()
        for _, x in ipairs(all()) do
          if (c == "P" and not x.d.sPropName or c == "A" and x.d.sPropName) and x.d.vPos and at(x.d.vPos, vA) then return x.o end
          if c == "Q" and x.d.vBasePosStart and (at(x.d.vBasePosStart, vA) and at(x.d.vBasePosEnd, vB) or at(x.d.vBasePosStart, vB) and at(x.d.vBasePosEnd, vA)) then return x.o end
        end
      end
      local o = look()
      if not o and vA and HD.fencesNear(vA, tAll.add) then o = look() end
      if o then return o end
      if type(id) == "string" or not bLocal then error("no fence at " .. (type(id) == "string" and id or v3(vHint))) end   -- never another one that happens to have that number
    end
    local bHit, oPanel, oPost = hb:GetBoundaryObjectFromEntity(tBMap[id] or id)
    if not bHit then error("no boundary object for id " .. tostring(id) .. " -> " .. tostring(tBMap[id])) end
    return oPost or oPanel
  end
  -- (what was taken back or built a moment ago is finished first, and nothing of it is still being shown when the fences are read)
  if bLocal then wait(function() return not api.undo.IsPreviewingChangeList() end) else acquire() end
  wait(function() return not api.undo.IsBusy() end)
  -- Everything the message speaks of is looked for before anything is begun: an error stopped the action between the beginning and the end of a
  -- change of the paths and fences, which was then left open in the game. What another player changed meanwhile is no error: what is to be
  -- taken away and is gone is gone; a post on which somebody has built since stays (it was taken away all the same: a panel stood in the zoo
  -- without its post, saved with it, and whoever touched that fence stopped the game, 27/12/2026); a post that is missing is made again with its
  -- panel. tOdd says so: the host then tells everybody how it looks (HD.fenceAfter).
  local tOdd, tDelP, tDelQ, tDelG, tIsGone, tNot = {}, {}, {}, {}, {}, {}
  local function there(id) local ok, o = pcall(existing, id) if ok and o then return o end tOdd[#tOdd + 1] = "gone already: " .. tostring(id) end
  local tLost = {}
  if a[5] and a[5] ~= "" then for _, id in ipairs((decList(a[5]))) do local o = there(id) if o then tDelQ[#tDelQ + 1] = o tIsGone[o] = true else tLost[#tLost + 1] = id end end end
  if a[7] and a[7] ~= "" then for _, id in ipairs((decList(a[7]))) do local o = there(id) if o then tDelG[#tDelG + 1] = o tIsGone[o] = true end end end
  if a[13] and a[13] ~= "" then
    local t = decList(a[13])
    for i = 1, #t - 1, 2 do if type(t[i]) == "string" then local o = there(t[i]) if o then tIsGone[o] = true else tNot[t[i]] = true tLost[#tLost + 1] = t[i] tLost[t[i]] = t[i + 1] end end end
  end
  if #tLost > 0 and HD.notInstead(a, tLost) then tOdd[#tOdd + 1] = "what was to stand in its place is not made" end
  if a[4] and a[4] ~= "" then
    for _, id in ipairs((decList(a[4]))) do
      local o = there(id)
      local bHeld = false
      for _, q in ipairs(o and hb:GetPanelsConnectedToControlPost(o) or {}) do if not tIsGone[q] then bHeld = true end end
      if bHeld then tOdd[#tOdd + 1] = "a post somebody has built on stays: " .. tostring(id) elseif o then tDelP[#tDelP + 1] = o tIsGone[o] = true end
    end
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
  local tNew, tNewPanels, tNewProps, tHabNew, tHabGone, nChg = {}, {}, {}, {}, {}, 0
  local bMoved
  local okB, errB = pcall(function()
  -- a habitat that is there already keeps the number it has in this game (a gate moved, a visitor's way in put beside the first one)
  if a[14] and a[14] ~= "" then
    for _, x in ipairs((decList(a[14]))) do
      local n, sKey = tostring(x):match("^(%d+)=(.+)$")
      if not n then error("not a habitat: " .. tostring(x)) end
      n = math.tointeger(tonumber(n))
      if sKey:find("^[LR]Q") then
        -- (the panel it is named by may be gone by now: a gate put back in a fence somebody has taken away)
        local o, bLeft = there(sKey:sub(2)), sKey:sub(1, 1) == "L"
        local d = o and o:GetAllData()
        if not d then tHabGone[n] = true else
        if not at(d.vBasePosStart, pv(sKey:match("^..([^>]+)"))) then bLeft = not bLeft end   -- (the same panel, drawn the other way)
        tHabNew[n] = bLeft and d.nLeftHabitatID or not bLeft and d.nRightHabitatID or nil
        -- (the one a new gate makes: it has a number there already, none here)
        if not tHabNew[n] then
          if a[6] and a[6] ~= "" then tHabNew[n] = HD.freeHabitat(n, tHabNew)
          elseif a.bPlan then tHabGone[n] = true
          -- (the game works out by itself whose fence it is. Refused, the whole edit was missing in both guests' games for 77 s, until the fences were
          -- compared, 27/12/2026)
          else tHabGone[n] = true tOdd[#tOdd + 1] = "no habitat behind the panel " .. sKey end
        end
        end
      else
        local okH, e = pcall(HD.habitatAt, sKey)
        if okH then tHabNew[n] = api.world.GetWorldAPIs().habitat:GetHabitatIDFromEntityID(e) else tHabGone[n] = true tOdd[#tOdd + 1] = tostring(e) end
      end
    end
  end
  -- (made by the game's own function: not made a second time)
  bMoved = HD.gateMoved(a, hb, bcl, all(), fenceAt)
  if bMoved then tDelP, tDelQ = {}, {} a[2], a[3], a[4], a[5], a[12], a[13] = "", "", "", "", "", ""
  elseif HD.selMoved(a, hb, bcl, existing, fenceAt) then bMoved = true a[12], a[13] = "", "" end
  if a[6] and a[6] ~= "" then
    for _, t in ipairs((decList(a[6]))) do
      if not hb.CreateNewAttachableProp or not bcl.AddAttachableProp then error("no gates in this version of the game") end
      local id = t.nEntityID t.nEntityID = nil
      -- (a gate makes a habitat: the panel that holds it and the gate name it by the same number, one no habitat of this game has)
      if t.nHabitatID then
        if not tHabNew[t.nHabitatID] then tHabNew[t.nHabitatID] = HD.freeHabitat(t.nHabitatID, tHabNew) end
        t.nHabitatID = tHabNew[t.nHabitatID]
      end
      HD.colours(t)
      if not HD.plainName(t.sPropName) or not t.vPos or not t.vDir then error("a gate without its place") end
      local o = hb:CreateNewAttachableProp(t)   -- (its data at once: unlike a post or a panel, it cannot be filled afterwards)
      if not o then error("no such gate: " .. t.sPropName) end
      tNewProps[#tNewProps + 1] = { id = id, o = o }
    end
  end
  if a[2] ~= "" then
    for _, t in ipairs((decList(a[2]))) do
      local id = t.nEntityID t.nEntityID = nil
      HD.fenceKind(t.sBoundaryType)
      HD.colours(t)
      -- (somebody else has put one at that very place: that one is used)
      local o
      for _, x in ipairs(t.vPos and HD.fencesAt(v3(t.vPos)).posts or {}) do if not tIsGone[x.o] and at(x.d.vPos, t.vPos) then o = x.o end end
      if o then tOdd[#tOdd + 1] = "a post stands there already" else o = hb:CreateNewControlPost() o:FillData(t) bcl:AddControlPost(o) end
      tNew[#tNew + 1] = { id = id, o = o, v = t.vPos }
    end
  end
  -- posts changed where they stand: the panels are still given the post itself, not what it becomes
  local tChg = {}
  local function pairsOf(sList, fn) if sList and sList ~= "" then local t = decList(sList) for i = 1, #t - 1, 2 do if type(t[i]) ~= "string" or type(t[i + 1]) ~= "table" then error("changed fence not understood") end fn(t[i], t[i + 1]) end end end
  local tMoves, tOnto = {}, {}
  pairsOf(a[12], function(sOld) local okO, o = pcall(existing, sOld) if okO then tMoves[o] = true end end)
  -- (the post, or the panel, of somebody else that stands where one is going: there is only ever one at a place)
  local function postOn(v, o) for _, x in ipairs(v and HD.fencesAt(v3(v)).posts or {}) do if x.o ~= o and not tIsGone[x.o] and not tMoves[x.o] and at(x.d.vPos, v) then return x.o end end end
  local function panelOn(t, o)
    for _, x in ipairs(HD.fencesAt(v3(t.vBasePosStart)).panels) do
      local p, w = x.d.vBasePosStart, x.d.vBasePosEnd
      if x.o ~= o and not tIsGone[x.o] and (at(p, t.vBasePosStart) and at(w, t.vBasePosEnd) or at(p, t.vBasePosEnd) and at(w, t.vBasePosStart)) then return x.o end
    end
  end
  pairsOf(a[12], function(sOld, t)
    -- (the game turns the posts next to a change a little: one that is not here is no reason to refuse the fence)
    local okO, o = pcall(existing, sOld)
    if not okO then
      if not t.vPos or (t.vPos - pv(sOld:sub(2))):Length() > 0.02 then tOdd[#tOdd + 1] = "gone already: " .. tostring(sOld) end
      L("a changed post is not here: " .. tostring(sOld)) return
    end
    HD.fenceKind(t.sBoundaryType)
    local oOn = postOn(t.vPos, o)
    if oOn then   -- (its panels are given that post; it goes itself when it holds nothing any more)
      if t.nEntityID then tChg[t.nEntityID] = oOn end
      tOnto[#tOnto + 1] = o
      tOdd[#tOdd + 1] = "a post stands already where one was moved to"
      return
    end
    if t.nEntityID then tChg[t.nEntityID] = o end
    t.nEntityID = nil
    HD.colours(t) local n = hb:CreateNewControlPost() n:FillData(t) bcl:ChangeControlPost(o, n)
    -- (a panel somebody has joined to it since goes with it, as with the tool: it stayed behind, away from its post)
    local vWas = o:GetAllData().vPos
    if t.vPos and not at(vWas, t.vPos) then
      for _, q in ipairs(hb:GetPanelsConnectedToControlPost(o) or {}) do
        if not tIsGone[q] then
          local d = q:GetAllData()
          d.nEntityID = nil
          if d.oStartControlPost == o then d.vBasePosStart = t.vPos end
          if d.oEndControlPost == o then d.vBasePosEnd = t.vPos end
          local w = hb:CreateNewPanel() w:FillData(d) bcl:ChangePanel(q, w)
          tOdd[#tOdd + 1] = "a panel joined to it since moves too"
        end
      end
    end
  end)
  -- (the post of a panel; one that is not here any more is made again, from what the panel says of it)
  local function post(t, k, v, nHigh, vDir)
    local id = t["id" .. k]
    for _, p in ipairs(tNew) do if p.id == id and (id ~= nil or p.v and v and at(p.v, v)) then return p.o end end
    if id ~= nil and tChg[id] then return tChg[id] end
    local ok, o = pcall(existing, id, v)
    if ok and o and not tIsGone[o] then return o end
    if bLocal or not v or not nHigh then error(ok and "a post that goes" or o, 0) end
    o = hb:CreateNewControlPost()
    o:FillData({ vPos = v, nWorldHeight = nHigh, sBoundaryType = t.sBoundaryType, vDir = vDir or require("Vector3"):new(0, 0, 1) })
    bcl:AddControlPost(o)
    tNew[#tNew + 1] = { id = id, o = o, v = v }
    tOdd[#tOdd + 1] = "a post is made again at " .. v3(v)
    return o
  end
  local function ends(t) return post(t, "oStartControlPost", t.vBasePosStart, t.nWorldHeightStart, t.vDirStart), post(t, "oEndControlPost", t.vBasePosEnd, t.nWorldHeightEnd, t.vDirEnd) end
  local tGone, tHeld = {}, {}
  pairsOf(a[13], function(sOld, t)
    if tNot[sOld] then return end   -- (gone here)
    local o = existing(sOld)
    local d = o:GetAllData()
    if d.oAttachedProp and not tIsGone[d.oAttachedProp] then
      for _, p in ipairs(tNewProps) do if p.id == t.idoAttachedProp and t.idoAttachedProp ~= nil then tOdd[#tOdd + 1] = "it has a gate already" return end end
    end
    tGone[#tGone + 1] = o
    -- (its gate and the habitats on its two sides, when it still has them, are the ones it has in this game)
    if t.idoAttachedProp then
      t.oAttachedProp = d.oAttachedProp
      for _, p in ipairs(tNewProps) do if p.id == t.idoAttachedProp then t.oAttachedProp, p.bUsed = p.o, true end end
    elseif d.oAttachedProp and not tIsGone[d.oAttachedProp] then   -- (somebody has put a gate in it since: a gate without its panel would stay behind)
      t.oAttachedProp = d.oAttachedProp
      tOdd[#tOdd + 1] = "it has a gate by now"
    end
    t.nEntityID, t.idoAttachedProp, t.sGate, t.vGate, t.vGateDir, t.nMoveY = nil, nil, nil, nil, nil, nil
    if t.nLeftHabitatID then t.nLeftHabitatID = tHabNew[t.nLeftHabitatID] or d.nLeftHabitatID end
    if t.nRightHabitatID then t.nRightHabitatID = tHabNew[t.nRightHabitatID] or d.nRightHabitatID end
    t.oStartControlPost, t.oEndControlPost = ends(t)
    t.idoStartControlPost, t.idoEndControlPost = nil, nil
    if panelOn(t, o) then
      tDelQ[#tDelQ + 1] = o
      tOdd[#tOdd + 1] = "a panel stands already where one was moved to"
      return
    end
    HD.colours(t)
    HD.fenceKind(t.sBoundaryType)
    local n = hb:CreateNewPanel() n:FillData(t) bcl:ChangePanel(o, n)
    nChg = nChg + 1
  end)
  if a[3] ~= "" then
    for _, t in ipairs((decList(a[3]))) do
      local id = t.nEntityID t.nEntityID = nil
      t.oStartControlPost, t.oEndControlPost = ends(t)
      -- (two players who close the same gap at the same moment: one panel, not two in each other)
      if panelOn(t) then tOdd[#tOdd + 1] = "a panel stands there already" else
      t.idoStartControlPost, t.idoEndControlPost = nil, nil
      -- (a habitat that is gone here: its number may be another one's by now)
      for _, k in ipairs({ "nLeftHabitatID", "nRightHabitatID" }) do local n = t[k] or -1 if tHabNew[n] then t[k] = tHabNew[n] elseif tHabGone[n] then t[k] = nil end end
      if t.idoAttachedProp then
        for _, p in ipairs(tNewProps) do if p.id == t.idoAttachedProp then t.oAttachedProp, p.bUsed = p.o, true end end
        -- (a panel changed under a gate that stays: the gate standing between its two ends)
        if not t.oAttachedProp then t.oAttachedProp = HD.gateOn(all(), t.vBasePosStart, t.vBasePosEnd) end
        if not t.oAttachedProp then error("no gate for a panel") end
        tHeld[t.oAttachedProp] = true
        t.idoAttachedProp = nil
      end
      t.sGate, t.vGate, t.vGateDir, t.nMoveY = nil, nil, nil, nil
      HD.colours(t)
      HD.fenceKind(t.sBoundaryType)
      local o = hb:CreateNewPanel() o:FillData(t) bcl:AddPanel(o)
      tNewPanels[#tNewPanels + 1] = { id = id, o = o }
      end
    end
  end
  for i = #tNewProps, 1, -1 do   -- (after the panel that holds it; without one it is not made)
    if tNewProps[i].bUsed or bMoved then bcl:AddAttachableProp(tNewProps[i].o) else tOdd[#tOdd + 1] = "a gate without its panel" table.remove(tNewProps, i) end
  end
  local function gone(o) local n = o:GetAllData().nEntityID if n then MPZ.Coop.tFences[n] = nil end return o end
  for _, o in ipairs(tDelQ) do
    local g = not bMoved and o:GetAllData().oAttachedProp
    if g and not tIsGone[g] and not tHeld[g] then   -- (put in it by somebody else since: it goes with its panel)
      tIsGone[g] = true
      tDelG[#tDelG + 1] = g
      tOdd[#tOdd + 1] = "its gate goes too"
    end
    gone(o) tGone[#tGone + 1] = o bcl:RemovePanel(o)
  end
  for _, o in ipairs(tOnto) do
    local bHeld = false
    for _, q in ipairs(hb:GetPanelsConnectedToControlPost(o) or {}) do if not tIsGone[q] then bHeld = true end end
    if not bHeld then tDelP[#tDelP + 1] = o end
  end
  for _, o in ipairs(tDelP) do bcl:RemoveControlPost(gone(o)) end
  for _, o in ipairs(tDelG) do HD.gateOff(hb, bcl, o, tGone) end
  if a.fnEdit then a.fnEdit(bcl, hb, all) end   -- (the tests: what the tool of the game does)
  -- (as the tool of the game does before it shows its change)
  if (a.fnEdit or bMoved or #tNewProps > 0) and bcl.RefreshAdjacentPosts then bcl:RefreshAdjacentPosts() end
  if a[8] and #a[8] + #(a[9] or "") + #(a[10] or "") + #(a[11] or "") > 0 then HD.applyRoofs(a, hb, bcl) end
  end)
  h:EndVolumeModificationsBlock()   -- (whatever happened: a block left open is the game's)
  if not okB then error(errB, 0) end
  if #tOdd > 0 then HD.bFenceOdd = true L("fence: " .. table.concat(tOdd, "; "):sub(1, 400)) end
  if #tOdd > 0 and not bcl:HasChanges() then return "OK|BARRIER|SAME|odd" end
  local fPreview, fCommit = bLocal and undo.PreviewChangeList or prevPreview, bLocal and undo.CommitPreview or prevCommit
  if bLocal then wait(function() return not api.undo.IsPreviewingChangeList() end) else acquire() end
  local cl = h:GetFullUndoChangeList()
  local wt, pt = fPreview(cl)
  while wt == nil or pt == nil do coroutine.yield() wt, pt = fPreview(cl) end
  wait(function() return api.undo.IsOperationComplete(wt) end)
  hb:AddCashDeltaOperation(bcl, false)
  h:SetPerformTerrainModificationsModifyVolumes(true)
  local b, n = api.undo.CanCommitPreview(pt), 0
  while b == nil and n < 300 do coroutine.yield() n = n + 1 b = api.undo.CanCommitPreview(pt) end
  b = HD.pay(pt, b, bLocal)
  if not b then
    local okR, tR = pcall(api.undo.GetCommitFailReasons, pt)
    local sR = okR and MPZ.dump(tR):sub(1, 600) or tostring(tR)
    wt = api.undo.CancelPreview(pt)
    wait(function() return api.undo.IsOperationComplete(wt) end)
    return "REFUSED|BARRIER|" .. tostring(b) .. " " .. sR
  end
  wt = fCommit(pt)
  wait(function() return api.undo.IsOperationComplete(wt) end)
  HD.paid()
  api.undo.Checkpoint({})
  coroutine.yield()
  for _, l in ipairs({ tNew, tNewPanels }) do for _, p in ipairs(l) do
    local n = p.o:GetAllData().nEntityID
    if n then MPZ.Coop.tFences[n] = n end
    if p.id then tBMap[p.id] = n end   -- (the tests name them)
  end end
  return "OK|BARRIER|posts=" .. #tNew .. " panels=" .. #tNewPanels .. " gates=" .. #tNewProps .. " changed=" .. nChg .. (#tOdd > 0 and "|odd" or "")
end
H.BARRIER = function(a) return HD.placeTwice(function(x) return applyBarrier(x, false) end, a) end   -- (a fence that failed is not there: the same message again)
-- A change that was not made whole in every game cannot be undone the same way in all of them: what is older than now is settled, for everybody
HD.fenceEnd = function()
  HD.bFenceOdd = nil
  if type(undo.ClearHistory) == "function" then undo.ClearHistory() end
end
MPZ.Coop.FenceAsk = HD.fenceAsk   -- (fencesame.lua)
-- FENCETRUTH|slot or "all"|places    (never sent: the host asks itself, HD.fenceAsk)
H.FENCETRUTH = function(a)
  if MPZ.sCoopPeer or nFrom ~= 0 or HD.nTruth <= 0 then return "OK|FENCETRUTH" end
  HD.nTruth = HD.nTruth - 1
  acquire()
  wait(function() return not api.undo.IsBusy() end)
  local tPos = {}
  for x in tostring(a[3]):gmatch("[^;]+") do tPos[#tPos + 1] = x end
  for i = 1, #tPos, 60 do
    local sPos = table.concat(tPos, ";", i, math.min(#tPos, i + 59))
    local ok, s = pcall(HD.fenceTruth, sPos)
    if not ok then
      L("fence: not told how it looks: " .. tostring(s))
      for _, k in ipairs(a[2] == "all" and peers() or { tonumber(a[2]) }) do HD.fenceOdd(k, sPos) end
    elseif a[2] == "all" then for _, k in ipairs(peers()) do HD.tell(k, s) end else HD.tell(tonumber(a[2]), s) end
    HD.fenceEdit("fix", sPos)
  end
  if HD.bFenceOdd then HD.fenceEnd() end
  return "OK|FENCETRUTH"
end
-- How the fences look at these places, as the message below.
HD.fenceTruth = function(sPos)
  local x, t, tLone, tHeld = HD.fencesAt(sPos), {}, {}, {}
  for _, p in ipairs(x.panels) do
    t[#t + 1] = HD.fenceText(p.o, p.d)
    for _, q in pairs({ p.d.vBasePosStart, p.d.vBasePosEnd }) do tHeld[#tHeld + 1] = q end
  end
  for _, p in ipairs(x.posts) do
    local b = false
    for _, v in ipairs(tHeld) do if fenceAt(v, p.d.vPos) then b = true break end end
    if not b then tLone[#tLone + 1] = HD.fenceData(p.o, p.d.nEntityID) end
  end
  return "FENCEFIX|" .. table.concat(t, "\30") .. "||" .. sPos .. "|" .. table.concat(tLone, "~") .. "|" .. HD.habitatsIn(t, x.panels)
end
-- Which habitats do the numbers in these texts of panels and gates name? A number is not the same habitat in every game, and a gate made again for a
-- habitat that is there got a new number: refused (an aquarium with its gate beside the post that was moved, 27/12/2026). As the 14th field of BARRIER:
-- "number=side and a panel of it that is not in tTouched", or its place. Only the habitats that are there now.
HD.habitatsIn = function(tText, tTouched)
  local tNum, tR, tHab, tBad = {}, {}, HD.habitatNames(), {}
  for _, s in ipairs(tText) do for _, sKey in ipairs({ "nHabitatID", "nLeftHabitatID", "nRightHabitatID" }) do for n in s:gmatch("%f[%a]" .. sKey .. "=[in](%d+)") do tNum[math.tointeger(tonumber(n)) or 0] = true end end end
  local function key(d) local sA, sB = v3(d.vBasePosStart), v3(d.vBasePosEnd) return sA < sB and sA .. sB or sB .. sA end
  for _, p in ipairs(tTouched) do tBad[key(p.d)] = true end
  for n in pairs(tNum) do if n > 0 and tHab[n] then
    local sName
    local ok, t = pcall(hb.GetBoundaryObjectsForHabitat, hb, n)
    for o in pairs(ok and type(t) == "table" and t.tPanels or {}) do
      local d = o:GetAllData()
      if not sName and (d.nLeftHabitatID == n) ~= (d.nRightHabitatID == n) and not tBad[key(d)] then sName = (d.nLeftHabitatID == n and "L" or "R") .. "Q" .. v3(d.vBasePosStart) .. ">" .. v3(d.vBasePosEnd) end
    end
    tR[#tR + 1] = enc(string.format("%d", n) .. "=" .. (sName or tHab[n]))
  end end
  table.sort(tR)
  return table.concat(tR, "~")
end
-- FENCEFIX|panels||places|posts alone      the host puts the fences of a guest right at these places (HD.fenceAsk). A panel: its two posts, itself
-- and its gate as data() writes them, "\30" between two panels and "\29" inside one. Whatever else stands there goes, the panels, gates and
-- posts there are these.
HD.fenceText = function(o, d)
  local p, q, g = d.oStartControlPost, d.oEndControlPost, d.oAttachedProp
  return table.concat({ p and HD.fenceData(p, p:GetAllData().nEntityID) or "", q and HD.fenceData(q, q:GetAllData().nEntityID) or "",
    HD.fenceData(o, d.nEntityID), g and HD.fenceData(g, g:GetAllData().nEntityID) or "" }, "\29")
end
-- is it the same panel, or post: how high, which kind, how curved, its colours (nothing of what differs from game to game: numbers, wear, habitats)
HD.fenceSame = function(x, y)
  local bTurned = x.vBasePosStart and not fenceAt(x.vBasePosStart, y.vBasePosStart)
  local tNo = { nEntityID = true, nRandomUVLengthOffset = true, nDurability = true, nMaxDurability = true, nLeftHabitatID = true, nRightHabitatID = true, nHabitatID = true, nMoveY = true, bHabitatWall = true,
    vBasePosStart = true, vBasePosEnd = true, vGate = true, vGateDir = true, sGate = true, vDir = true }
  local function other(k) if not bTurned then return k end if k:find("Start$") then return (k:gsub("Start$", "End")) end return (k:gsub("End$", "Start")) end
  for _, t in ipairs({ { x, y }, { y, x } }) do
    for k, v in pairs(t[1]) do
      if not tNo[k] and not k:find("^ido") then
        local w = t[2][other(k)]
        if type(v) == "number" then if type(w) ~= "number" or math.abs(math.abs(v) - math.abs(w)) > 0.02 then return false end
        elseif type(v) == "vector3" then if type(w) ~= "vector3" or not k:find("^vDir") and not fenceAt(v, w) or k:find("^vDir") and not bTurned and (tonumber(x.nSmoothness) or 0) > 0 and (v - w):Length() > 0.05 then return false end
        elseif v ~= w then return false end
      end
    end
  end
  return true
end
HD.fencePlan = function(a)   -- the change that makes it so (nil: it is), or false: not understood
  local tAll = allFences()
  local tAtPos = HD.fencesAt(a[4] or "")
  for _, l in ipairs({ tAtPos.posts, tAtPos.panels }) do for _, x in ipairs(l) do tAll.add(x.o) if x.d.oAttachedProp then tAll.add(x.d.oAttachedProp) end end end
  local function postAt(v) for _, x in ipairs(tAll) do if not x.d.sPropName and x.d.vPos and fenceAt(x.d.vPos, v) then return x end end end
  -- (the post at that end of a panel that has both: there it is, wherever its own place says. A post beside a fence that was undone settles a little)
  local function endPost(x, v)
    local o = x and (fenceAt(x.d.vBasePosStart, v) and x.d.oStartControlPost or x.d.oEndControlPost)
    return o and { o = o, d = o:GetAllData() } or nil
  end
  -- (two posts can stand in one place: it is as it should be when one of them is)
  local function samePost(v, d) for _, x in ipairs(tAll) do if not x.d.sPropName and x.d.vPos and fenceAt(x.d.vPos, v) and HD.fenceSame(dec(HD.fenceData(x.o, x.d.nEntityID)), d) then return true end end end
  local tGone = {}
  local function panelAt(vA, vB) for _, x in ipairs(tAll) do local p, q = x.d.vBasePosStart, x.d.vBasePosEnd if p and not tGone[x.d.nEntityID] and (fenceAt(p, vA) and fenceAt(q, vB) or fenceAt(p, vB) and fenceAt(q, vA)) then return x end end end
  local tP, tQ, tG, tRemP, tRemQ, tRemG, tChP, tChQ, tSeen, tEnds, tKeep, tLoose = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
  local function away(x, bGate)
    tGone[x.d.nEntityID] = true
    tRemQ[#tRemQ + 1] = enc("Q" .. v3(x.d.vBasePosStart) .. ">" .. v3(x.d.vBasePosEnd))
    if bGate then tRemG[#tRemG + 1] = enc("A" .. v3(x.d.oAttachedProp:GetAllData().vPos)) end
    tLoose[#tLoose + 1], tLoose[#tLoose + 2] = x.d.vBasePosStart, x.d.vBasePosEnd
    for _, p in pairs({ x.d.oStartControlPost, x.d.oEndControlPost }) do tAll.add(p) if HD.postIn(p) then for _, q in ipairs(hb:GetPanelsConnectedToControlPost(p) or {}) do tAll.add(q) end end end   -- (the game is not asked about a post that is gone)
  end
  local tItems = {}
  for sItem in ((a[2] or "") .. "\30"):gmatch("(.-)\30") do
    local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
    if b[3] then
      local q = dec(b[3])
      if type(q) ~= "table" or not q.vBasePosStart or not q.vBasePosEnd then return false end
      tItems[#tItems + 1] = { b = b, q = q }
      local x = panelAt(q.vBasePosStart, q.vBasePosEnd)
      if x then tKeep[x.d.nEntityID] = true end
    end
  end
  for _, x in ipairs(tAtPos.panels) do if not tKeep[x.d.nEntityID] and not tGone[x.d.nEntityID] then away(x, x.d.oAttachedProp ~= nil) end end
  for _, it in ipairs(tItems) do
    local b, q = it.b, it.q
    local x = panelAt(q.vBasePosStart, q.vBasePosEnd)
    if x and not (HD.postIn(x.d.oStartControlPost) and HD.postIn(x.d.oEndControlPost)) then away(x, x.d.oAttachedProp ~= nil) x = nil end   -- (a panel that lost a post is made again)
    local bGate, g = (b[4] or "") ~= "", x and x.d.oAttachedProp
    for i, v in ipairs({ q.vBasePosStart, q.vBasePosEnd }) do
      tEnds[#tEnds + 1] = v
      local p = postAt(v)
      if not p then
        p = endPost(x, v)
        if p then L("fence: the post of a panel at " .. v3(v) .. " stands at " .. v3(p.d.vPos)) tSeen[v3(v)] = true end
      end
      if not tSeen[v3(v)] and (b[i] or "") ~= "" then
        tSeen[v3(v)] = true
        if not p then tP[#tP + 1] = b[i]
        elseif x and not samePost(v, dec(b[i])) then tChP[#tChP + 1] = enc("P" .. v3(p.d.vPos)) .. "~" .. b[i] end
      end
    end
    if not x then
      tQ[#tQ + 1] = b[3]
      if bGate then tG[#tG + 1] = b[4] end
    else
      local h = bGate and dec(b[4])
      local dG = g and g:GetAllData()
      local bSameGate = not bGate and not g or bGate and g and type(h) == "table" and h.sPropName == dG.sPropName and h.vPos and fenceAt(h.vPos, dG.vPos)
      if not bSameGate then
        if g then tRemG[#tRemG + 1] = enc("A" .. v3(dG.vPos)) end
        if bGate then tG[#tG + 1] = b[4] end
      end
      if not bSameGate or not HD.fenceSame(dec(HD.fenceData(x.o, x.d.nEntityID)), q) then tChQ[#tChQ + 1] = enc("Q" .. v3(x.d.vBasePosStart) .. ">" .. v3(x.d.vBasePosEnd)) .. "~" .. b[3] end
    end
  end
  -- a post alone, at the host: here too
  for sPost in ((a[5] or "") .. "~"):gmatch("(.-)~") do
    local d = sPost ~= "" and dec(sPost)
    if type(d) == "table" and d.vPos then tEnds[#tEnds + 1] = d.vPos if not postAt(d.vPos) then tP[#tP + 1] = sPost end end
  end
  -- (a post that no panel uses any more goes with its panels)
  for _, x in ipairs(tAtPos.posts) do tLoose[#tLoose + 1] = x.d.vPos end
  for _, v in ipairs(tLoose) do
    local bUsed, sAt = false, v3(v)
    for _, w in ipairs(tEnds) do if fenceAt(w, v) then bUsed = true end end
    for _, x in ipairs(tAll) do if x.d.vBasePosStart and not tGone[x.d.nEntityID] and (fenceAt(x.d.vBasePosStart, v) or fenceAt(x.d.vBasePosEnd, v)) then bUsed = true break end end
    local p = not bUsed and postAt(v)
    if p and not tSeen["x" .. sAt] then tSeen["x" .. sAt] = true tRemP[#tRemP + 1] = enc("P" .. v3(p.d.vPos)) end
  end
  if #tQ + #tRemQ + #tChQ + #tP + #tRemP + #tRemG + #tG + #tChP == 0 then return nil end
  L("fence put right: " .. #tP .. "/" .. #tQ .. "/" .. #tG .. " posts, panels, gates made, " .. #tRemP .. "/" .. #tRemQ .. "/" .. #tRemG .. " taken away, " .. #tChP .. "/" .. #tChQ .. " changed")
  for i = 1, math.min(#tP, 4) do local d = dec(tP[i]) L("  a post is missing at " .. (type(d) == "table" and d.vPos and v3(d.vPos) or "?")) end
  local t = { "BARRIER", table.concat(tP, "~"), table.concat(tQ, "~"), table.concat(tRemP, "~"), table.concat(tRemQ, "~"), table.concat(tG, "~"), table.concat(tRemG, "~") }
  -- (the habitats: as the other game named them)
  local sHab = a[6] or ""
  if #tChP + #tChQ > 0 or #tQ + #tG > 0 and sHab ~= "" then for i = 8, 11 do t[i] = "" end t[12], t[13], t[14] = table.concat(tChP, "~"), table.concat(tChQ, "~"), sHab end
  t.bPlan = true
  return t
end
H.FENCEFIX = function(a)
  if not MPZ.sCoopPeer then return "REFUSED|FENCEFIX" end   -- (only the host says so)
  -- (nothing in hand: a fence this player only shows is read as if it stood there)
  acquire()
  wait(function() return not api.undo.IsBusy() end)
  local t = HD.fencePlan(a)
  if t and MPZ.FenceSame then MPZ.FenceSame.nChanged = (MPZ.FenceSame.nChanged or 0) + 1 end
  if t == false then return "REFUSED|FENCEFIX|not understood" end
  local r = "OK|FENCEFIX|0"
  if t then
    local ok, x = pcall(applyBarrier, t, false)
    r = ok and tostring(x):gsub("|BARRIER", "|FENCEFIX", 1) or "REFUSED|FENCEFIX|error " .. tostring(x):gsub("[|%c]", " "):sub(1, 200)
    if r:sub(1, 8) == "REFUSED|" then return r .. "|odd|" .. tostring(a[4] or "") end
  end
  if r:sub(1, 3) == "OK|" and (t or HD.bFenceOdd) then HD.fenceEnd() end
  if r:sub(1, 3) == "OK|" and r:sub(-4) == "|odd" then return r .. "|" .. tostring(a[4] or "") end   -- (HD.fenceOdd)
  return r
end
-- test helper: plays a barrier message as if the local player had built it (so that it gets sent)
MPZ.Coop.LocalBarrier = function(sMsg, fnEdit)
  local a = { fnEdit = fnEdit } for part in (sMsg .. "|"):gmatch("(.-)|") do a[#a + 1] = part end
  local co = coroutine.create(function() return applyBarrier(a, true) end)
  -- (at the moment of the game's own tools: from a task, a fence changed that way left the game waiting for ever, 25/12/2026)
  HD.atTools(function()
    while true do
      local ok, r = coroutine.resume(co)
      if coroutine.status(co) == "dead" then L("local barrier -> " .. tostring(ok) .. " " .. tostring(r)) break end
      if coroutine.yield() or bStop then break end
    end
  end)
end
-- PANELS THAT HAVE LOST A POST, saved in a zoo played with an older version: whoever changed a fence joined to one of them stopped the game, the
-- game's own fence tool too (27/12/2026). The host looks for them once a minute, when nothing else is going on, and makes them again with a post at
-- each end. A message like any other fence, passed on to the guests: every other way tried in the game (the panel changed, deleted by the game's own
-- function, or the posts next to it worked out again) stopped it.
-- x, z, r: only around there. A place tried twice is left as it is: made again every minute, it took everybody's undo away each time
HD.tMendTry = {}   -- [place] = { how many times, since when }: half an hour
HD.mendTries = function(d, nMore)
  local s, now = HD.mendKey(d), api.time.GetTotalTimeUnscaled()
  local x = HD.tMendTry[s]
  if x and now - x.t > 1800 then x = nil HD.tMendTry[s] = nil end
  if nMore then x = x or { n = 0, t = now } x.n = math.max(0, x.n + nMore) HD.tMendTry[s] = x end
  return x and x.n or 0
end
HD.mendKey = function(d) return string.format("%.1f,%.1f,%.1f>%.1f,%.1f,%.1f", d.vBasePosStart:GetX(), d.vBasePosStart:GetY(), d.vBasePosStart:GetZ(), d.vBasePosEnd:GetX(), d.vBasePosEnd:GetY(), d.vBasePosEnd:GetZ()) end
HD.brokenFences = function(x, z, nR)
  local V, r, tSeen = require("Vector3"), {}, {}
  for _, e in ipairs(SPA:CylinderQuery(V:new(x or 0, -200, z or 0), V:new(x or 0, 500, z or 0), nR or 3000, SPA.Flag_HabitatBoundary, 0, 65536) or {}) do
    local ok, bHit, o = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
    if ok and bHit and o then
      local d = o:GetAllData()
      if d.vBasePosStart and d.nEntityID and not tSeen[d.nEntityID] then
        tSeen[d.nEntityID] = true
        if d.vBasePosEnd and (not HD.postIn(d.oStartControlPost) or not HD.postIn(d.oEndControlPost)) and HD.mendTries(d) < 2 then r[#r + 1] = { o = o, d = d } end
      end
    end
  end
  return r
end
HD.mendTick = function()
  local now, K = api.time.GetTotalTimeUnscaled(), MPZ.Link
  if now < (HD.tMend or 0) or MPZ.sCoopPeer or MPZ.bFrozen or api.undo.IsPreviewingChangeList() or api.undo.IsBusy() then return end
  if K and K.sRole and (K.sState ~= "idle" or K.bHold) then return end
  -- (the whole map in one frame was felt in a big zoo: three squares of 400 m each second, then a minute of rest)
  local bBad, n = false, HD.nMendAt or 0
  for i = n, math.min(n + 2, 80) do bBad = bBad or #HD.brokenFences((i % 9 - 4) * 400, (i // 9 - 4) * 400, 290) > 0 end
  HD.nMendAt = n + 3
  if HD.nMendAt > 80 or bBad then HD.nMendAt, HD.tMend = nil, now + 60 end
  if bBad then local q = MPZ.Coop.tInject q[#q + 1] = { k = 0, s = "FENCEMEND" } end
end
-- Before the zoo is saved for a guest: a fence that has lost a post is made whole first. It was in the file, and put right some seconds after the guest had
-- loaded it: the game of a guest that deleted this fence in between stopped (real game, 29/12/2026). -> true: wait. Asked every frame until it says no.
MPZ.Coop.MendFirst = function()
  local m = HD.tMendFirst
  if not m then
    if #HD.brokenFences() == 0 then return false end
    HD.tMendFirst = { t = api.time.GetTotalTimeUnscaled() }
    L("fences: put right before the zoo is saved")
    MPZ.Coop.tInject[#MPZ.Coop.tInject + 1] = { k = 0, s = "FENCEMEND" }
    return true
  end
  if m.bDone or api.time.GetTotalTimeUnscaled() - m.t > 10 then
    if not m.bDone then L("fences: not put right in time, the zoo is saved as it is") end
    HD.tMendFirst = nil
    return false
  end
  return true
end
H.FENCEMEND = function()
  local ok, r = pcall(function()
    if MPZ.sCoopPeer or nFrom ~= 0 then return "REFUSED|FENCEMEND" end
    acquire() wait(function() return not api.undo.IsBusy() end)   -- (a fence in hand is read as if it stood there)
    return HD.mend()
  end)
  if HD.tMendFirst then HD.tMendFirst.bDone = true end
  if not ok then error(r, 0) end
  return r
end
HD.mend = function()
  local t = HD.brokenFences()
  local bAll = #t > 1 and not HD.bMendOne
  if not bAll then t = { t[1] } end   -- (all of them together failed: one after the other, so that a bad one does not keep the others from it)
  for _, x in ipairs(t) do HD.mendTries(x.d, 1) end
  local tPosts, tPanels, tOld, tAt, nNew = {}, {}, {}, {}, 0
  local function postAt(v)
    for _, x in ipairs(HD.fencesAt(v3(v)).posts) do if fenceAt(x.d.vPos, v) then return x.d.nEntityID end end
  end
  for _, x in ipairs(t) do
    local d = x.d
    local s = HD.fenceData(x.o, nil)
    for _, k in ipairs({ "Start", "End" }) do
      if not HD.postIn(d["o" .. k .. "ControlPost"]) then
        s = s:gsub("ido" .. k .. "ControlPost=[^;]*;?", "")
        local v = d["vBasePos" .. k]
        local sAt = v3(v)
        if not tAt[sAt] then
          tAt[sAt] = postAt(v)
          if not tAt[sAt] then
            nNew = nNew + 1
            tAt[sAt] = -900000 - nNew   -- (a number no fence of the game has: the panels name their new post by it)
            tPosts[#tPosts + 1] = enc({ nEntityID = tAt[sAt], vPos = v, vDir = d["vDir" .. k], nWorldHeight = d["nWorldHeight" .. k], sBoundaryType = d.sBoundaryType })
          end
        end
        s = s:gsub(";$", "") .. ";ido" .. k .. "ControlPost=i" .. string.format("%d", tAt[sAt])
      end
    end
    tPanels[#tPanels + 1] = s
    tOld[#tOld + 1] = enc("Q" .. v3(d.vBasePosStart) .. ">" .. v3(d.vBasePosEnd))
  end
  if #tPanels == 0 then return "OK|FENCEMEND|0" end
  local sMsg = "BARRIER|" .. table.concat(tPosts, "~") .. "|" .. table.concat(tPanels, "~") .. "||" .. table.concat(tOld, "~") .. "||"
  local okN, sHab = pcall(HD.habitatsIn, tPanels, t)   -- (which habitats its numbers mean: they differ from game to game)
  if okN and sHab ~= "" then sMsg = sMsg .. "|||||||" .. sHab end
  L("fences: " .. #tPanels .. " panel(s) without a post are made again: " .. sMsg)
  local a = {} for x in (sMsg .. "|"):gmatch("(.-)|") do a[#a + 1] = x end
  local sKey = HD.US:Key()
  HD.tKeys = { sKey }
  local ok, r = pcall(applyBarrier, a, false)
  local bDone = ok and tostring(r):sub(1, 3) == "OK|"
  local bMore = #HD.brokenFences() > 0
  if not bDone and bAll then   -- (this try was not one of each panel by itself)
    HD.bMendOne = true
    for _, x in ipairs(t) do HD.mendTries(x.d, -1) end
    HD.tMend = api.time.GetTotalTimeUnscaled() + 5
  elseif bMore then HD.tMend = api.time.GetTotalTimeUnscaled() + 5
  else HD.bMendOne = nil end
  if not ok then error(r, 0) end
  if bDone then
    HD.sKey = sKey out(sMsg) HD.sKey = nil
    -- (no undo takes it back: the panel would be without its post again, in every game)
    if type(undo.ClearHistory) == "function" then undo.ClearHistory() end
  end
  return (tostring(r):gsub("|BARRIER", "|FENCEMEND", 1))
end
-- test helper: applies a message here only, as if the peer had sent it (never call a handler straight from the console: it yields)
-- Done at the moment of the frame when the game runs its own editing tools, not from a task. The game rebuilds what it draws of
-- the paths in other threads, and its tools change them at a moment when those are not reading: a change made from a task
-- stopped the game now and then while drawing (five reports with the same trace, 25/12/2026: ways in and out of a station, a
-- path painted with a railing). The tools are run by an object of the zoo (ModeHelper:Advance of the edit mode): what is given
-- here goes on just after them. When that object is not run (no zoo yet, or a game that changed), the task does it, as before.
HD.tAt, HD.nToolBeat = {}, nil
HD.toolStep = function(o)
  if HD.bLeaving and not bStop or o.nLast == MPZ.nTicks or coroutine.status(o.co) ~= "suspended" then return end
  o.nLast = MPZ.nTicks
  local ok, err = coroutine.resume(o.co)
  if not ok then L("a task of the session ended: " .. tostring(err)) end
end
HD.toolBeat = function()
  HD.nToolBeat = MPZ.nTicks
  for i = #HD.tAt, 1, -1 do
    local o = HD.tAt[i]
    if o and coroutine.status(o.co) == "dead" then table.remove(HD.tAt, i) end
  end
  for _, o in ipairs({ table.unpack(HD.tAt) }) do HD.toolStep(o) end
end
HD.hookTools = function()
  local BE = require("Editors.Shared.BaseEditMode")
  local h = api.world.GetWorldAPIs().ModeHelperComponent:GetModeHelper(BE.GetModeHelperEntity())
  if type(h) ~= "table" or type(h.Advance) ~= "function" then L("the editing tools of the game are not found: the changes of the others are made from a task") return end
  local prev, own = h.Advance, rawget(h, "Advance")
  local fn = function(self, ...)
    -- (the game is being left without this session being told: DarwinWorld.OnUnload lets the tools end. Nothing more is changed)
    if self.bDeactivating then HD.bLeaving = true return prev(self, ...) end
    prev(self, ...)
    if not bStop and not MPZ.bTaskPhase then pcall(HD.toolBeat) end   -- (bTaskPhase: tests, to compare)
  end
  rawset(h, "Advance", fn)
  HD.nToolBeat = MPZ.nTicks   -- (so that nothing is made from the task before the tools ran once)
  HD.unhookTools = function() if rawget(h, "Advance") == fn then rawset(h, "Advance", own) end end
end
-- fn yields with coroutine.yield() once a frame; it gets true when the zoo is being left
HD.atTools = function(fn)
  local o = { co = coroutine.create(fn) }
  HD.tAt[#HD.tAt + 1] = o
  local h = api.task.Spawn(function()
    while coroutine.status(o.co) ~= "dead" do
      -- (a frame is one or two ticks: boot.lua)
      if bStop or not HD.nToolBeat or MPZ.nTicks - HD.nToolBeat > 8 then
        if not bStop and not HD.bLeaving then
          tStats.nTaskStep = (tStats.nTaskStep or 0) + 1
          if tStats.nTaskStep == 1 then L("the editing tools do not run: the changes of the others are made from a task meanwhile") end
        end
        HD.toolStep(o)
      end
      if api.task.YieldFrame() then
        if coroutine.status(o.co) == "suspended" then coroutine.resume(o.co, true) end
        return
      end
    end
  end)
  MPZ.tTasks[#MPZ.tTasks + 1] = h
  return h
end
MPZ.Coop.AtTools = HD.atTools
do local ok, err = pcall(HD.hookTools) if not ok then L("editing tools: " .. tostring(err)) end end
MPZ.Coop.Local = function(sMsg)
  local a = {} for part in (sMsg .. "|"):gmatch("(.-)|") do a[#a + 1] = part end
  local h = H[a[1]]
  if not h then return "unknown " .. tostring(a[1]) end
  local co = coroutine.create(function() local ok, r = pcall(h, a) release() if not ok then error(r, 0) end return r end)
  HD.atTools(function()
    while true do
      local bPrev = bRemote
      bRemote = true
      local ok, r = coroutine.resume(co)
      bRemote = bPrev
      if coroutine.status(co) == "dead" then L("local -> " .. tostring(ok) .. " " .. tostring(r)) break end
      if coroutine.yield() or bStop then break end
    end
  end)
  return "queued"
end
-- On the way to the planet hub. A change of another player still being made while the zoo went into the background was finished in the wrong place:
-- its preview stayed open in the zoo for ever, and from then on this game refused everything the others built (27/12/2026, a guest who left for the
-- hub in the middle of another player's brush stroke). The game waits for its own tools to close before it shows the hub; it waits here for that
-- change too, twenty seconds at most, and nothing new is begun (MPZ.nGoing). The same for the way to the main menu and for a zoo that is saved first.
HD.nGoMost = 20
HD.away = function() return MPZ.bFrozen == true or MPZ.Link ~= nil and MPZ.Link.InHub ~= nil and MPZ.Link.InHub() == true end
HD.hookGoing = function()
  local SA = require("Windows.SaveAgent")
  local prev = SA.WaitForEditorsToClose
  if type(prev) ~= "function" then L("the way to the hub is not found: a change being made then is stopped instead") return end
  local fn = function(self, ...)
    local r = prev(self, ...)
    if bStop or not (MPZ.Link and MPZ.Link.sRole) then return r end
    local now = api.time.GetTotalTimeUnscaled
    -- (MPZ.nGoing is for the loop that reads the messages, and it clears it while the session waits: never counted with here. A host that opened the hub
    -- again before its return was over had an error in the game's own screen, and its game stopped: issues 20 and 21, 31/12/2026)
    local t0, nStill, bAgain = now(), 0, false
    local tLast = t0
    MPZ.nGoing = t0
    -- (this runs in the loop of the game's own screen: an error in it would leave this player without the hub, and without the screen)
    local function still()
      local ok, b = pcall(function() return MPZ.Coop.bBusy or HD.tBat or HD.nLater > 0 or MPZ.Link and (MPZ.Link.bQuiet or MPZ.Link.bBackFromHub) or api.undo.IsBusy() or tUndoPrev.IsPreviewingChangeList() end)
      if not ok then L("the way to the hub: " .. tostring(b)) return nil end
      return not b
    end
    while not bStop and nStill < 3 and now() - t0 < HD.nGoMost do
      local b = still()
      if b == nil then break end
      nStill = b and nStill + 1 or 0
      tLast = now()
      MPZ.nGoing = tLast
      coroutine.yield()
      -- (the wait was long enough to open a tool again)
      if nStill == 3 and not bAgain and now() - t0 > 0.5 then bAgain, nStill = true, 0 r = prev(self, ...) end
    end
    if nStill < 3 then L("a change is still being made after " .. HD.nGoMost .. " s: the zoo goes into the background all the same")
    elseif tLast - t0 > 0.5 then L(string.format("the hub waited %.1f s for a change being made, or for the return from the hub to end", tLast - t0)) end
    if MPZ.Link and MPZ.Link.BeforeHub then pcall(MPZ.Link.BeforeHub) end
    return r
  end
  rawset(SA, "WaitForEditorsToClose", fn)
  HD.unhookGoing = function() if rawget(SA, "WaitForEditorsToClose") == fn then rawset(SA, "WaitForEditorsToClose", prev) end MPZ.nGoing = nil end
end
do local ok, err = pcall(HD.hookGoing) if not ok then L("the way to the hub: " .. tostring(err)) end end
-- never start an undo/redo while the undo system is busy: doing so crashed the game (20/12/2026)
local function idle() return not api.undo.IsBusy() and not api.undo.IsPreviewingChangeList() end
-- TRAINS|N or S|ride|how many, or how fast
H.TRAINS = function(a)
  acquire()   -- (a ride this player holds is put back first: it is found by its place)
  local sK, v = tostring(a[2]), tonumber(a[4])
  local prev, e = HD.trainPrev[sK], MPZ.SetSync and MPZ.SetSync.RideAt(tostring(a[3]))
  if not prev or not v or v ~= v or math.abs(v) > 1000 or not e then return "REFUSED|TRAINS|" .. (e and "value" or "no such ride") end
  local tr, holder = api.world.GetWorldAPIs().track, api.track.GetTrackHolder(e)
  if not holder then return "REFUSED|TRAINS|no track" end
  local nMin, nMax
  if sK == "N" then v = math.floor(v) nMin, nMax = tr:GetMinMaxTrains(holder) else local _ _, nMin, nMax = tr:GetPoweredTrainsSpeed_Current_Min_Max(holder) end
  if not nMin or not nMax or v < nMin - 0.001 or v > nMax + 0.001 then return "REFUSED|TRAINS|out of range" end
  local clh = newHier()
  prev(tr, clh, holder, v)
  return (commit(clh) and "OK" or "REFUSED") .. "|TRAINS|" .. sK
end
-- the track of a ride (trackmsg.lua)
for sK, sF in pairs({ TRACK = "Track", RIDE = "Ride", RIDEDEL = "Remove", RIDEMOVE = "Move", GATE = "Gate", RIDECOL = "Colour", RPRINT = "Same", RFIX = "Fix" }) do
  H[sK] = function(a)
    if not MPZ.TrackMsg then return "REFUSED|" .. sK .. "|no track module" end
    -- (both games found the other's track wrong: the host's stays)
    if sK == "RFIX" and not MPZ.sCoopPeer and HD.fixOut(nFrom, a[2]) then return "REFUSED|RFIX|the host's first" end
    if sK == "RFIX" then
      -- (this player went on with this track since the change it refused: the other game has not seen that yet. Its pieces would go for nothing)
      local sR = HD.rideId(a[2])
      local nMine, nRef = HD.tRideMine[sR] or 0, HD.tRideRef[sR]
      HD.tRideRef[sR] = nMine
      if nRef and nMine ~= nRef then return "REFUSED|RFIX|later|" .. tostring(a[2]) end
      acquire() wait(idle)
      local okD, bD = pcall(MPZ.TrackMsg.FixDone, a)
      if okD and bD then return "OK|RFIX" end   -- (the same already: the editor of this player stays open)
      -- (its preview goes back to the editor before it is closed: held here, the editor waited for it, and this for the editor)
      release()
      if not HD.leaveTrack(tostring(a[2])) then return "REFUSED|RFIX|a tool holds this ride|" .. tostring(a[2]) end
      if (HD.tRideMine[sR] or 0) ~= nMine then HD.tRideRef[sR] = HD.tRideMine[sR] return "REFUSED|RFIX|later|" .. tostring(a[2]) end   -- (a last piece went down as it closed)
    end
    if (sK == "TRACK" or sK == "RIDEDEL" or sK == "RIDEMOVE") and not HD.leaveTrack(tostring(a[2])) then return "REFUSED|" .. sK .. "|a tool holds this ride" end
    if sK ~= "RPRINT" then HD.rideDone(sK ~= "GATE" and sK ~= "RIDE" and a[2] or nil) end
    acquire() wait(idle) strokeEnd()
    if sK == "RPRINT" then for _ = 1, 4 do coroutine.yield() end wait(idle) end
    if sK == "RFIX" then HD.tFixed[HD.rideId(a[2])] = true end
    local sGone = sK == "RIDEDEL" and HD.rideId(a[2])
    local res = MPZ.TrackMsg[sF](a, { newHier = newHier, commit = commit, setXform = setXform, rigid = HD.rigid, wait = wait, move = api.track.MoveTrack, applyMove = HD.applyMove, ground = HD.rideGround })
    if sGone and res:sub(1, 2) == "OK" then HD.tRideGone[sGone], HD.tRideGone[tostring(a[2])] = true, true end
    -- (which ride: the game that told the change puts it right, HD.rideFix)
    if (sK == "TRACK" or sK == "RPRINT" or sK == "RFIX") and res:sub(1, 7) == "REFUSED" then
      local sR = HD.rideId(a[2])
      if sK ~= "RFIX" then HD.tRideRef[sR] = HD.tRideMine[sR] or 0 end
      res = "REFUSED|" .. sK .. "|" .. (res:match("^REFUSED|%u+|(.*)$") or "") .. "|" .. tostring(a[2]) end
    -- (two players may have put each other right at the same moment: the host's word is the last)
    if sK == "RFIX" and res == "OK|RFIX" and not MPZ.sCoopPeer then
      local e = MPZ.SetSync.RideAt(tostring(a[2]))
      local track = e and api.track.GetTrackHolder(e)
      if track then HD.trackLater(track)() end
    end
    return res
  end
end
-- Another game refused what this one said of the track of a ride, or has another one: it is told all of it, and changes what differs
-- (trackmsg.lua, M.Fix). False: not possible, or five times in five minutes already
HD.tRideMine, HD.tRideRef = {}, {}   -- ride -> how many changes this player made to its track; the same when one of another game was refused
HD.rideId = function(sKey) local ok, k = pcall(function() local e = MPZ.SetSync.RideAt(tostring(sKey)) return e and MPZ.SetSync.RideKey(e) end) return ok and k or tostring(sKey) end   -- (two games may round its place differently)
-- (a ride demolished here or there while the message about its track was on its way: nothing is wrong)
HD.tRideGone = {}
HD.rideGone = function(sKey) return sKey ~= nil and HD.tRideGone[tostring(sKey)] == true and not MPZ.SetSync.RideAt(tostring(sKey)) end
HD.tFixSent, HD.tFixed = {}, {}   -- (tFixSent: "player/ride" -> { bWait = not answered yet, the times })
HD.fixOut = function(k, sKey) local t = HD.tFixSent[k .. "/" .. HD.rideId(sKey)] return t and t.bWait and api.time.GetTotalTimeUnscaled() - t[#t] < 30 or false end
HD.fixAnswered = function(k) for x, t in pairs(HD.tFixSent) do if x:match("^(%d+)/") == tostring(k) then t.bWait = false end end end
HD.rideFix = function(k, sKey, bLater)   -- (bLater: that player went on building, nothing was tried)
  if MPZ.bNoRideFix or not MPZ.TrackMsg or not sKey or not MPZ.SetSync or not MPZ.SetSync.RideAt(sKey) then return false end
  sKey = HD.rideId(sKey)
  if bLater then local t = HD.tFixSent[k .. "/" .. sKey] if t then table.remove(t) t.bWait = false end end
  if HD.fixOut(k, sKey) then return true end   -- (the change was refused, and what the track looks like after it: one answer to both)
  local x, now, t = k .. "/" .. sKey, api.time.GetTotalTimeUnscaled(), { bWait = true }
  for _, v in ipairs(HD.tFixSent[x] or {}) do if now - v < 300 then t[#t + 1] = v end end
  if #t >= 5 then return false end
  t[#t + 1] = now
  HD.tFixSent[x], HD.tFixed[sKey] = t, true
  -- (as a message of this game to itself: read between two actions, with no piece shown by a tool)
  local q = MPZ.Coop.tInject
  q[#q + 1] = { k = 0, s = "RFIXTELL|" .. k .. "|" .. sKey }
  return true
end
H.RFIXTELL = function(a)
  if nFrom ~= 0 then return "REFUSED|RFIXTELL" end
  if not MPZ.SetSync.RideAt(tostring(a[3])) then return "OK|RFIXTELL|gone" end
  -- (what this player just built is told first: it would be in the whole track, then come once more)
  for _ = 1, 300 do if HD.nLater == 0 then break end coroutine.yield() end
  acquire() wait(idle)
  local ok, s = pcall(MPZ.TrackMsg.Whole, a[3])
  if not ok or not s then L("track not described: " .. tostring(s)) HD.uncovered("the track of a ride this game could not describe to the others") return "OK|RFIXTELL|no" end
  HD.tell(math.tointeger(tonumber(a[2])), s, true)
  return "OK|RFIXTELL"
end
-- A ride put right so is another change there than here: once something of it is undone, the tracks are compared again
HD.fixedAgain = function()
  if next(HD.tFixed) == nil then return end
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    for _ = 1, 30 do if api.task.YieldFrame() or bStop then return end end
    local n = 0
    while (MPZ.Coop.bBusy or api.undo.IsBusy() or HD.tUndoPrev.IsPreviewingChangeList()) and n < 900 do n = n + 1 if api.task.YieldFrame() or bStop then return end end
    if n >= 900 then return end   -- (a tool shows its next piece: it would be read with the track)
    for sKey in pairs(HD.tFixed) do
      local e = MPZ.SetSync.RideAt(sKey)
      local track = e and api.track.GetTrackHolder(e)
      if track then HD.trackLater(track)() end
    end
  end)
end
-- UNDO or REDO | name~number,... of the changes that went or came back in another game ("+": this game's own, see undoRedo). This game undoes
-- and does again as many of its steps as it takes, and tells the others what went or came back with them (undosync.lua).
-- Without names (tests): the last step, whatever it holds.
HD.undoStep = function(sWhat)
  if (sWhat == "REDO" or HD.undoRide()) and not HD.leaveTrack() then return nil end
  HD.nRide = HD.nRide + 1
  acquire() wait(idle)
  if sWhat == "UNDO" and not api.undo.CanUndo() or sWhat == "REDO" and not HD.prevCanRedo() then return nil end
  local t
  if sWhat == "UNDO" then t = prevUndo() else t = prevRedo() end
  if t == nil then return nil end
  -- (which changes went is known at once: a new objective may make the game forget its steps before this is over)
  local tDone = { HD.US:Took(sWhat) }
  wait(function() return api.undo.IsOperationComplete(t) end)
  local r = HD.took(sWhat, tDone)
  return r or {}, r == nil
end
-- one step of this game undone and told, from the task that receives (ownundo.lua)
HD.undoOut = function()
  local t, bUnknown = HD.undoStep("UNDO")
  if not t then return false end
  local x = bUnknown and "?~1" or HD.US:Text(t)
  if x then out("UNDO|" .. x) end
  MPZ.Coop.tFences = {}
  if HD.US:Next() then local q = MPZ.Coop.tInject q[#q + 1] = { k = 0, s = "UNDO|+" } end
  return true
end
-- up to three parts of this building that stand and that the others know, but not these
HD.mates = function(g, tNot)
  local r = {}
  if PL:GetPartResourceName(g) ~= "PartDataBuildingGroup" then return r end
  for _, m in ipairs(HD.SG:GetGroupMembers(g) or {}) do
    if #r >= 3 then break end
    if not tNot[m] and PL:GetPartResourceName(m) and (known(m) or HD.sentNow(m)) then r[#r + 1] = m end
  end
  return r
end
-- this player is painting the ground, or its tool has not closed its step yet: a moment, with its tool left alone. (A step opened by what another
-- player does is closed by strokeEnd: what would close it waits behind)
HD.closed = function(n) for _ = 1, n do if not HD.US.tOpen or nTerOpen > 0 then return end coroutine.yield() end end
H.UNDOEND = function(a)   -- another game forgot its steps (a new objective)
  local x = HD.US:PastTold(a[2])
  if x and not MPZ.sCoopPeer then out("UNDOEND|" .. x, nFrom) end
  return "OK|UNDOEND"
end
HD.undoTold = function(a)
  -- (the track editor is closed before anything else: once the undo system is taken, its tool could wait for this and this for it)
  -- (an even number: something is done again)
  if (a[1] == "REDO" or (a[2] or "+") == "+" or (a[2] .. ","):find("~%d*[02468],") or HD.undoRide() or HD.US:Ride(a[2])) and not HD.leaveTrack() then
    if a[2] == "+" then uncovered("an undo this game could not do") end
    return "REFUSED|" .. a[1]
  end
  if a[3] == "back" then HD.closed(300) end
  acquire() wait(idle)
  -- (a change of this player made just now and not told yet: the others must hear of it before they hear that it is undone)
  for _ = 1, 300 do if HD.nLater == 0 then break end coroutine.yield() end
  wait(idle) strokeEnd()
  HD.undoCheck()
  if not a[2] then return HD.undoStep(a[1]) and "OK|" .. a[1] or "REFUSED|" .. a[1] end
  local tSay, tNames = {}, {}
  -- (a change taken back: not when anything of another player would go with it here. Its game shares its zoo then)
  if a[3] == "back" then
    while MPZ.bFrozen do coroutine.yield() end
    if not HD.US:Only(a[2]) then L("undo: not here, something else would go with it") return "REFUSED|" .. a[1] .. "|" .. a[2] end
  end
  if a[2] ~= "+" then
    local ok, tBack = HD.US:Told(a[2], a[3] == "back")
    if not ok then return "REFUSED|" .. a[1] .. "|" .. a[2] end   -- (the names: the host may put the parts right alone)
    for _, k in ipairs(tBack) do tSay[k] = true L("undo: " .. k .. " cannot be done here any more, it stays " .. ((HD.US.tN[k] or 0) % 2 == 1 and "undone" or "as it is")) end
    -- the other guests, for the changes that were made here (one refused here was never passed on)
    for k in a[2]:gmatch("([^,]+)~%d+") do if HD.US.tMade[k] and not tSay[k] then tNames[#tNames + 1] = k end end
    local x = HD.US:Text(tNames)
    if x then out(a[1] .. "|" .. x .. (a[3] == "back" and "|back" or ""), nFrom) end
  end
  local sRes, n = "OK|" .. a[1], 0
  -- (how many answers this game gave lately)
  local now = api.time.GetTotalTimeUnscaled()
  if now - (HD.nUndoTalk0 or -99) > 10 then HD.nUndoTalk0, HD.nUndoTalk = now, 0 end
  while true do
    local sWhat = HD.US:Next()
    if sWhat == "REDO" and HD.nUndoTalk >= 8 then
      L("undo: the games answer each other without end, nothing more is done again")
      for _, k in ipairs(HD.US:Down()) do tSay[k] = true end
      sWhat = HD.US:Next()
    end
    if not sWhat then break end
    n = n + 1
    local t = n <= 200 and HD.undoStep(sWhat)
    -- (a new objective came just before: there is nothing left to undo, what was asked stays as it is and is told below)
    if not t and not (next(HD.US.tWrong) and n < 200) then sRes = "REFUSED|" .. a[1] break end
    for _, k in ipairs(t or {}) do tSay[k] = true end
  end
  if n > 1 then L("undo: " .. n .. " steps here for what was one there") end
  local tWrong, bBroken = HD.US:Wrong()
  for _, k in ipairs(tWrong) do tSay[k] = true L("undo: the steps went away meanwhile, " .. k .. " is as it was") end
  if bBroken then sRes = "REFUSED|" .. a[1] .. "|" .. a[2] end
  local t = {} for k in pairs(tSay) do t[#t + 1] = k end
  table.sort(t)
  local x = HD.US:Text(t)
  if x then
    HD.nUndoTalk = HD.nUndoTalk + 1
    if HD.nUndoTalk <= 60 then out("UNDO|" .. x) else uncovered("undos that never end") end   -- (never seen)
  end
  if a[2] == "+" and sRes:sub(1, 2) ~= "OK" then uncovered("an undo this game could not do") end
  return sRes
end
H.UNDO, H.REDO = HD.undoTold, HD.undoTold
-- A change another game cannot make (a path a little too steep there, a place that is taken) is taken back in the game that made it, as its player's
-- Ctrl+Z would, and nobody loads the zoo: the same path was laid by one game and refused by the other once in 850 changes, and the zoo was sent
-- for it (two PCs, 28/12/2026). Nothing of another player ever goes with it: it is done once nothing is on its way between the games, and each game
-- looks at its own steps before it follows (UNDO|...|back). When that cannot be, and at the third refusal of the same game in five minutes
-- (its zoo is another one), the zoo is sent as before.
HD.tTakeable = { PATH = true, DELCHUNK = true, DELVOL = true, OUTLINE = true, HANDLES = true, BLUEPRINT = true, BARRIER = true }
HD.tPathKind = { PATH = true, DELCHUNK = true, DELVOL = true, OUTLINE = true, HANDLES = true }
HD.tBackOf, HD.tBackFor, HD.tBpName, HD.tBpNo = {}, {}, setmetatable({}, { __mode = "k" }), {}   -- (tBackFor: change -> the player whose game refused it)
-- the answer to such a change, with the name of the change when it is refused (an error is not one: that game may have stopped halfway, the zoo is sent)
HD.answer = function(a, res)
  res = tostring(res)
  if a and a.sKey and a[1] == "BARRIER" and (res:sub(1, 6) == "ERROR|" or res:find("|odd", 1, true)) then return res .. "\31" .. a.sKey end   -- (HD.fenceSaid)
  -- (where to look: HD.toldAt)
  if a and a.sKey and HD.tSpotKind and HD.tSpotKind[a[1]] and a[1] ~= "HPRINT" and (res:sub(1, 6) == "ERROR|" or res:sub(1, 8) == "REFUSED|" and not HD.tTakeable[a[1]]) and not res:find("\31", 1, true) and not res:find("|synchronising", 1, true) then
    return res .. "\31" .. a.sKey
  end
  if not a or res:sub(1, 8) ~= "REFUSED|" or res:find("|synchronising", 1, true) then return res end
  if a[1] == "HPRINT" and a[4] and a[4] ~= "" then return res .. "\31" .. a[4] end
  if not a.sKey or not HD.tTakeable[a[1]] then return res end
  HD.US:Refused(a.sKey)
  return res .. "\31" .. a.sKey
end
-- did the game itself say no to it (a slope, a place taken)? Any other refusal means that the paths or the content are already not the same there
HD.gameNo = function(s) return s:find("approx=%a+ can=%a+") ~= nil or s:find("^REFUSED|BARRIER|%a+ ") ~= nil end
-- player k refused it. True: it is taken care of
HD.takeBack = function(k, a, sWhy)
  local sKey, US = a.sKey, HD.US
  if MPZ.bNoTakeBack or a[1] ~= "REFUSED" or not sKey or not HD.tTakeable[a[2]] or not HD.gameNo(sWhy) or not US.tMade[sKey] then return false end
  if (US.tN[sKey] or 0) % 2 == 1 then return true end   -- (undone meanwhile: nothing differs any more)
  local now, t = api.time.GetTotalTimeUnscaled(), {}
  for _, v in ipairs(HD.tBackOf[k] or {}) do
    if v.sKey == sKey then return true end   -- (several messages of one change)
    if now - v.t < 300 then t[#t + 1] = v end
  end
  if #t >= 2 then return false end
  t[#t + 1] = { t = now, sKey = sKey }
  HD.tBackOf[k], HD.tBackFor[sKey] = t, k
  local s = "TAKEBACK|" .. sKey .. "|" .. tostring(sWhy):gsub("[|%c]", " "):sub(1, 260)
  local function put(x) local q = MPZ.Coop.tInject q[#q + 1] = { k = 0, s = x } end
  HD.clear(400, function() put(s) end, function() put(s .. "|late") end)
  return true
end
-- what the paths look like after a change was compared too: it says nothing more once that very change is taken back
HD.wasBack = function(k, sKey)
  if not sKey then return false end
  if (HD.US.tN[sKey] or 0) % 2 == 1 then return true end
  for _, v in ipairs(HD.tBackOf[k] or {}) do if v.sKey == sKey then return true end end
  return false
end
MPZ.Coop.ForgetBack = function() HD.tBackOf = {} end MPZ.Coop.TakenBack = function() return HD.nTakenBack or 0 end   -- (tests)
-- n: how many steps went, what was built after it goes with it
HD.sayBack = function(n)
  if not (MPZ.Lobby and MPZ.Lobby.Announce) then return end
  if n and n > 1 then
    pcall(MPZ.Lobby.Announce, "Une de vos constructions ne passe pas dans le jeu d'un autre joueur : vos " .. n .. " dernières actions ont été annulées. Refaites-les un peu autrement.",
      "One of your constructions does not fit in another player's game: your last " .. n .. " actions were undone. Build them again a little differently.", true)
  else
    pcall(MPZ.Lobby.Announce, "Votre dernière construction ne passe pas dans le jeu d'un autre joueur : elle a été annulée. Refaites-la un peu autrement.",
      "Your last construction does not fit in another player's game: it was undone. Build it again a little differently.", true)
  end
end
H.TAKEBACK = function(a)
  if nFrom ~= 0 then return "REFUSED|TAKEBACK" end
  local sKey, US = tostring(a[2]), HD.US
  -- (nothing was undone yet and it is a path: the host's paths and ground there are put right here, in the background. The whole zoo was sent for it, 31/12/2026)
  local function no(s, bHeal)
    if bHeal and HD.tPathKind[tostring(a[3]):match("^REFUSED (%u+)") or ""] then
      L("not taken back, " .. s)
      HD.heal("a refused path that could not be taken back: " .. tostring(a[3]):sub(1, 160), false, HD.tBackFor[sKey], HD.toldAt(sKey))
      return "OK|TAKEBACK|no"
    end
    L("not taken back, " .. s) uncovered("a change the other game could not make: " .. tostring(a[3]), HD.tBackFor[sKey]) return "OK|TAKEBACK|no"
  end
  if a[4] == "late" then return no("a player does not answer") end
  HD.closed(600)
  acquire() wait(idle)
  for _ = 1, 300 do if HD.nLater == 0 then break end coroutine.yield() end   -- (see undoTold)
  while MPZ.bFrozen do coroutine.yield() end   -- (this player opened the hub meanwhile)
  wait(idle) strokeEnd()
  HD.undoCheck()
  if (US.tN[sKey] or 0) % 2 == 1 then return "OK|TAKEBACK|undone" end
  if not US:Above(sKey) then return no("it is not the last thing its player did, or this player is in the middle of something", true) end
  if HD.undoRide() and not HD.leaveTrack() then return no("a ride is being built") end
  local n = US:Above(sKey)
  if not n then return no("something was built meanwhile", true) end
  local r, bAll = {}, true
  for _ = 1, n do
    local t, bUnknown = HD.undoStep("UNDO")
    if not t or bUnknown then bAll = false break end
    for _, x in ipairs(t) do r[#r + 1] = x end
  end
  MPZ.Coop.tFences = {}
  local x = US:Text(r)
  if x then out("UNDO|" .. x .. "|back") end
  if not bAll or US:Next() or (US.tN[sKey] or 0) % 2 == 0 then return no("the game did not undo it") end
  HD.nTakenBack = (HD.nTakenBack or 0) + 1
  local sA, sB = tostring(a[3]):match(" from (%S+) to (%S+) ground ")
  if sA then
    for _ = 1, 30 do coroutine.yield() end   -- (the ground is read once it is rebuilt)
    local okG, sG = pcall(function() return HD.groundLine(pv(sA), pv(sB)) end)
    L("the ground here, without that path: " .. tostring(sG))
  end
  L("taken back: " .. sKey .. ", " .. n .. " step(s), " .. tostring(a[3]))
  if sKey:match("^(.*):") == US.sMe then HD.sayBack(n) else out("TOOKBACK|" .. sKey .. "|" .. n) end
  return "OK|TAKEBACK"
end
-- the host took back a change of a guest, that another guest could not make: its player is told
H.TOOKBACK = function(a)
  local n = tonumber(a[3])
  if not MPZ.sCoopPeer or not n or n < 1 or n > 60 then return "REFUSED|TOOKBACK" end   -- (only the host says so)
  if tostring(a[2]):match("^(.*):") == HD.US.sMe then HD.sayBack(math.tointeger(n)) end
  return "OK|TOOKBACK"
end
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
local tForward = { REPAIR = true, PLACE = true, MOVE = true, DELETE = true, BLUEPRINT = true, BPFILE = true, PATH = true, DELCHUNK = true, DELVOL = true, OUTLINE = true,
  TERRAIN = true, CKPT = true, STAMP = true, LAKE = true, HANDLES = true, HPRINT = true, CHUNKS = true, LAKEOP = true, LPRINT = true, BARRIER = true, TRAINS = true, PIPE = true, TRACK = true, RIDE = true, RIDEDEL = true, RIDEMOVE = true, GATE = true, RIDECOL = true, RPRINT = true, RFIX = true, VENDOR = true, STAFF = true, ANIMAL = true, ZONE = true, SET = true, SPEED = true, PARTS = true, MARKET = true, OPTIONS = true, DIFFICULTY = true }
HD.fwd = out
local function forward(a, res, nFromK)
  if not (bLink and MPZ.Link.sRole == "host") then return end
  local tOthers = {}
  for _, k in ipairs(peers()) do if k ~= nFromK then tOthers[#tOthers + 1] = k end end
  if #tOthers == 0 or not tForward[a[1]] or tostring(res):sub(1, 3) ~= "OK|" then
    if HD.LK and HD.LK.touched then   -- (refused or not, the paths may differ there. What goes on to the others passes by out)
      for _, x in ipairs(a.tBefore or {}) do pcall(HD.LK.touched, table.concat(x, "|"), res) end
      pcall(HD.LK.touched, table.concat(a, "|"), res)
    end
    return
  end
  local c, sName = a[1], a.sKey
  local function out(s, n)   -- (with the name it came with)
    HD.sKey = sName
    local ok, err = pcall(HD.fwd, s, n)
    HD.sKey = nil
    if not ok then error(err, 0) end
  end
  if c == "TERRAIN" then   -- (the messages of one edit go together, once it is made here)
    if a[8] == "+" then return end
    for _, x in ipairs(a.tBefore or {}) do out(table.concat(x, "|"), nFromK) end   -- (one edit: one name)
  end
  -- (the part that names a group: this game's number, marked again for each guest)
  local function group(s)
    local sHead, sIds = tostring(s):match("^(T%d*G%d+:)([%d,]+)$")
    if not sHead then return s end
    return sHead .. (sIds:gsub("%d+", "\5%0\6"))
  end
  if c == "PLACE" or c == "MOVE" then local b = {} for i = 1, #a do b[i] = a[i] end b[#b] = group(b[#b]) a = b end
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
  elseif c == "PARTS" or c == "CHUNKS" and a[15] and a[15] ~= "" then   -- (a selection of paths names its parts the same way)
    local nAt = c == "PARTS" and 2 or 15
    local tMine, t = {}, {}
    for x, y in tostring(res):gmatch("(%d+):(%d+)") do tMine[x] = y end
    for sItem in ((a[nAt] or "") .. "\30"):gmatch("(.-)\30") do
      local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
      if b[1] == "PLACE" then b[2] = tMine[b[2]] or "0" elseif b[1] == "MOVE" then b[2] = "\3" .. b[2] .. "\4" end
      local n = b[1] == "PLACE" and 14 or 13
      if b[n + 1] then b[n] = b[n]:gsub("%d+", "\3%0\4") end
      if b[1] == "PLACE" or b[1] == "MOVE" then b[#b] = group(b[#b]) end
      t[#t + 1] = table.concat(b, "\29")
    end
    local q = {} for i = 1, #a do q[i] = a[i] end
    q[nAt] = table.concat(t, "\30")
    out(table.concat(q, "|"), nFromK)
  elseif c == "MOVE" then
    out("MOVE|" .. pid(a[2]) .. "|" .. withIds(3, 13), nFromK)
  elseif c == "DELETE" then
    local t = {} for part in a[2]:gmatch("[^,]+") do local sId, sName = part:match("^([^~]+)~?(.*)$") t[#t + 1] = (sId == "0" and "0" or pid(sId)) .. "~" .. sName end
    out("DELETE|" .. table.concat(t, ","), nFromK)
  elseif c == "ZONE" and a[2] == "PART" then
    out("ZONE|PART|" .. tostring(a[3]) .. "|" .. pid(a[4]), nFromK)
  elseif c == "VENDOR" then out("VENDOR|" .. tostring(a[2]) .. "|" .. ((tonumber(a[3]) or 0) ~= 0 and pid(a[3]) or tostring(a[3])), nFromK)
  elseif c == "BARRIER" then MPZ.sLastBarrier = api.time.GetTotalTimeUnscaled() out(sRest(1), nFromK)
  elseif c == "BLUEPRINT" then
    -- the parts it made here, to match with the ones each other guest reports
    local new = HD.placesOf(tostring(res):match("^OK|BLUEPRINT|([^|]*)"))
    out(sRest(1), nFromK)
    for _, k in ipairs(tOthers) do HD.bpWait(k, new, sName) end   -- (after it: whether it waits is known then)
  else
    out(sRest(1), nFromK)
  end
end
HD.atTools(function()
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
  local sHeld, kHeld, coBat   -- what came behind edits that waited; those edits, while their change is being made
  local coSeen
  while not bStop and not MPZ.bCoopStop and MPZ.nPumpGen == nPumpGen do
    if HD.trackWatch then pcall(HD.trackWatch) end
    MPZ.nCoopBeat = MPZ.nTicks
    if HD.bPutDown and not co then HD.putDown(nil, "?") end
    HD.ticketWatch()
    if MPZ.sCoopPeer and not tMapped[1] and MPZ.nTicks % 300 == 1 or MPZ.sCoopPeer and not tMapped[1] and not bAsked then bAsked = true N.send("IDS|ASK") end
    if MPZ.nTicks % 60 == 0 then lateFlush() end
    if HD.nHandCheck then if MPZ.nTicks > HD.nHandCheck then HD.nHandCheck = nil else pcall(HD.fenceHand) end end
    if co ~= coSeen then coSeen = co MPZ.Coop.tAct = co and api.time.GetTotalTimeUnscaled() or nil end   -- (since when: link.lua)
    if co then bFresh = false end   -- (an action of several frames is running: what is read after it has waited)
    local bAway = HD.away ~= nil and HD.away()
    if MPZ.nGoing and (bAway or api.time.GetTotalTimeUnscaled() - MPZ.nGoing > 5) then MPZ.nGoing = nil end   -- (it is there, or did not go after all)
    -- everything that arrived is applied in this frame, in order, up to an action that needs several frames: with one message
    -- per frame, a slow PC (15 frames a second), or a host with many guests, fell further and further behind the others
    -- (a change begun before the zoo went into the background goes on once it is back: finished there, its preview never ended)
    for _ = 1, bAway and co and 0 or 60 do
      local bGot = co ~= nil
      local bHoldNow = bLink and (MPZ.Link.bHold or MPZ.Link.bQuiet or MPZ.nGoing ~= nil or bAway)   -- (bQuiet: the host's zoo is being saved while the game goes on)
      if bLink and MPZ.Link.bQuiet and not co and not HD.tBat then
        if HD.tHeld then HD.held() end
        MPZ.Link.bRested = HD.nLater == 0
      end
      if not co and (HD.tBat or not bHoldNow) then
        local s, k = nil, 1
        if bHoldNow then   -- (edits still wait: made first, nothing more is read)
        elseif sHeld then s, k = sHeld, kHeld sHeld = nil
        else s = table.remove(tInject, 1) end
        if type(s) == "table" then k, s = s.k or 1, s.s end   -- kept while this player was in the hub, with its sender
        if not s and not bHoldNow then
          local n = N.poll()
          if bLink then MPZ.Link.Seen(n) end
          if n >= 0 then s = readFrame(n) k = N.from() end
          if s and s:sub(1, 5) == "ANIM|" and not tLinkCmd.ANIM then sAnim, kAnim = s, k s = false   -- applied once nothing else waits
          elseif s and s:sub(1, 4) == "SIM|" and not bFresh and not MPZ.bSimInOrder and MPZ.SimSync then   -- (bSimInOrder: tests only, as before)
            MPZ.SimSync.bLate = true tStats.nSimLate = (tStats.nSimLate or 0) + 1
          elseif not s and sAnim then s, k = sAnim, kAnim sAnim = nil end
          if n < 0 then bFresh = true end
        end
        bGot = s ~= nil
        if HD.tBat and s ~= false and not HD.batGoes(HD.tBat, s, k) then
          -- the edits that wait are made now, in one change; what came after them is looked at once they are
          local ba = HD.tBat
          HD.tBat = nil
          sHeld, kHeld = s, k
          if type(s) == "string" and s:sub(1, 4) == "SIM|" and not MPZ.bSimInOrder and MPZ.SimSync then MPZ.SimSync.bLate = true tStats.nSimLate = (tStats.nSimLate or 0) + 1 end   -- (read after that change: no longer fresh)
          s, bGot = nil, true
          coFrom, coA, coBat = ba.k, ba.tA[1], ba
          HD.tKeys = {}
          for _, x in ipairs(ba.tA) do HD.tKeys[#HD.tKeys + 1] = x.sKey end
          MPZ.Coop.bBusy = true
          co = coroutine.create(function() local ok, r = pcall(HD.terCommit, ba.h, #ba.tA) release() if not ok then error(r, 0) end return r end)
        end
        if s and tLinkCmd[s:match("^[^|]*")] then
          if bLink then local ok, err = pcall(MPZ.Link.OnFrame, s, k) if not ok then L("link frame error " .. tostring(err)) end end
          s = nil
        end
        if s and k ~= 0 and bLink and MPZ.Link.sRole == "host" and not (MPZ.Link.tPeers[k] and MPZ.Link.tPeers[k].bHello) then s = nil end   -- no valid HELLO (version, password) yet
        if s then
          if s:sub(1, 5) ~= "ANIM|" and s ~= "OK|ANIM" and s:sub(1, 5) ~= "NARR|" and s ~= "OK|NARR" and s:sub(1, 4) ~= "SIM|" and s ~= "OK|SIM" and s:sub(1, 4) ~= "SKY|" and s ~= "OK|SKY" and s:sub(1, 7) ~= "RATING|" and s ~= "OK|RATING" and s:sub(1, 6) ~= "DRIFT|" and s ~= "OK|DRIFT" and s:sub(1, 6) ~= "LOANS|" and s ~= "OK|LOANS" and s:sub(1, 5) ~= "PINS|" and s ~= "OK|PINS" and s:sub(1, 6) ~= "NAMES|" and s ~= "OK|NAMES" and s:sub(1, 7) ~= "HEALTH|" and s ~= "OK|HEALTH" and s:sub(1, 7) ~= "FENCES|" and s ~= "OK|FENCES" and s:sub(1, 4) ~= "IDS|" and s ~= "OK|IDS" and s:sub(1, 7) ~= "DRIFTA|" and s:sub(1, 5) ~= "GUEST" and s ~= "OK|GUESTS" and s:sub(1, 5) ~= "FSUM|" and s ~= "OK|FSUM" then L("recv " .. (s:sub(1, 7) == "BPFILE|" and s:sub(1, 60) or (s:find("^FSUM%u|") or s:find("^HEALA?|") or s:find("^SAMEQ|")) and s:sub(1, 160) or s) .. (k ~= 1 and (" (from " .. k .. ")") or "")) end -- the animal stream would flood the log
          local a = {}
          a.sKey = s:match("\31([^\31]*)$")
          if a.sKey then
            s = s:sub(1, -2 - #a.sKey)
            if #a.sKey > 40 or not a.sKey:find("^%x+:%d+$") then a.sKey = nil end
          end
          for part in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = part end
          local h = MPZ.Coop.H[a[1]]
          if tReply[a[1]] and bLink and k ~= 0 and MPZ.Link.Loading and MPZ.Link.Loading(k) then
            -- an answer from the zoo that guest is leaving: its numbers mean nothing in the one it loads
          elseif tReply[a[1]] then
            -- answer to one of our own actions: count it, and learn the peer's id of a part we placed
            tStats[tReply[a[1]]] = tStats[tReply[a[1]]] + 1
            if (a[1] == "ERROR" or a[1] == "REFUSED") and a.sKey and HD.LK.tKeys[a.sKey] then L("a repair guest " .. k .. " could not make: " .. s:sub(1, 120)) a[2] = "HEALED" end
            if a[2] == "DELETE" then local q = HD.tDelOut[k] if q and q[1] then HD.delDone(k, table.remove(q, 1)) end
            elseif a[2] == "NUM" then HD.numGiven(k, a[3]) N.send_to(k, "OK|NUMA|" .. tostring(a[3]))
            elseif a[2] == "NUMA" then for n in tostring(a[3]):gmatch("%d+") do HD.numRead(k, math.tointeger(tonumber(n)) or 0) end end
            -- an undo the other game could not do (it loaded the zoo again since: its own history is empty): this game's zoo is shared
            if a[2] == "BLUEPRINT" and (a[1] == "REFUSED" or a[1] == "ERROR") then HD.bpNone(k, a.sKey) end
            if a[2] == "BLUEPRINT" and (a[1] == "REFUSED" or a[1] == "ERROR") and a[3] ~= "synchronising" and not HD.takeBack(k, a, s) then uncovered("a blueprint the other game could not place (" .. tostring(a[3]) .. ")", k) end
            if a[2] == "BLUEPRINT" and a[1] == "OK" and a[4] and tBpSent then
              local sent, sLakes, sTheirs = tBpSent, a[4]:match("^(-?%d+);(.*)$")
              MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
                for _ = 1, 30 do if api.task.YieldFrame() or bStop then return end end
                local okS, bSame, sWhy = pcall(bpSame, bpGround(sent.x, sent.z), sTheirs or "")
                local nMine = lakeCount() - sent.nLakes
                L("blueprint compared with the other game: ground " .. tostring(okS and bSame) .. " (" .. tostring(sWhy) .. "), lakes " .. nMine .. " here, " .. tostring(sLakes) .. " there")
                if not okS or not bSame then HD.heal("the ground of a blueprint is not the same in the other game", false, k, sent.y and string.format("%.3f,%.3f,%.3f", sent.x, sent.y, sent.z) or nil) end
                if tostring(nMine) ~= tostring(sLakes) then HD.heal("the water of a blueprint is not the same in the other game", true, k) end
              end)
            end
            if (a[1] == "REFUSED" or a[1] == "ERROR") and (a[2] == "UNDO" or a[2] == "REDO") then
              if not MPZ.sCoopPeer and MPZ.Mend and not MPZ.bNoMend and HD.kindsOf(a[3]) then L("an undo guest " .. k .. " could not do: only parts, it looks at those it has") MPZ.Mend.Force(k, HD.kindsOf(a[3]))
              else uncovered("an undo the other game could not do", k) end
            end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "TERRAIN" or a[2] == "LAKE" or a[2] == "STAMP") and a[3] ~= "synchronising" then HD.heal("ground or water the other game could not change: " .. s:sub(1, 80), a[2] == "LAKE", k, HD.toldAt(a.sKey)) end
            -- (not CloseAttraction: the tool that has just placed a ride closes its station before the others have it)
            if (a[1] == "ERROR" or a[1] == "REFUSED") and a[2] == "SET" and HD.tRideSet[a[3]] then uncovered("a setting of a ride the other game could not change: " .. s:sub(1, 80), k) end
            if a[2] == "SEEN" then HD.tSeen[k] = tonumber(a[3]) end
            if a[1] == "OK" and a[2] == "MENDL" and a[3] ~= "later" and not MPZ.sCoopPeer then HD.partsSaid(k) end
            if a[1] == "REFUSED" and a[2] == "MOVE" and not MPZ.sCoopPeer and tostring(a[3]):match("^%d+$") then HD.partsRefused(k, a[3]) end
            if a[1] == "REFUSED" and (a[2] == "TRACK" or a[2] == "RPRINT" or a[2] == "RFIX") and HD.rideGone(a[4]) then if a[2] == "RFIX" then HD.fixAnswered(k) end a[2] = "gone" end
            if a[2] == "RFIX" and a[3] == "later" then if HD.rideFix(k, a[4], true) then a[3] = "the host's first" end end
            if a[2] == "RFIX" and a[3] ~= "the host's first" then HD.fixAnswered(k) end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "TRAINS" or a[2] == "TRACK" or a[2] == "RIDE" or a[2] == "RIDEDEL" or a[2] == "RIDEMOVE" or a[2] == "GATE" or a[2] == "RIDECOL" or a[2] == "RPRINT" or a[2] == "RFIX") and a[3] ~= "the host's first"
              and not ((a[2] == "TRACK" or a[2] == "RPRINT") and HD.rideFix(k, a[4])) then uncovered("a ride the other game could not change: " .. s:sub(1, 80), k) end
            if a[1] == "OK" and a[2] == "HPRINT" then tStats.nPathSame = (tStats.nPathSame or 0) + 1 end
            if a[1] == "OK" and a[2] == "LPRINT" and not MPZ.sCoopPeer and MPZ.Heal and MPZ.Heal.LakesSame then pcall(MPZ.Heal.LakesSame, k) end
            if a[1] == "OK" and a[2] == "LPRINT" then tStats.nLakeSame = (tStats.nLakeSame or 0) + 1 end
            if a[1] == "REFUSED" and a[2] == "PARTS" and tostring(a[3]):sub(1, 6) == "a ride" then uncovered("a selection with a ride the other game could not move", k) end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and a[2] == "PIPE" and a[3] ~= "synchronising" and not (MPZ.PlumbSync and MPZ.PlumbSync.Repair and MPZ.PlumbSync.Repair(k, s)) then uncovered("a water pipe the other game could not join: " .. s:sub(1, 80), k) end
            if a[2] == "PIPEA" or (a[1] ~= "OK" and (a[2] == "PIPEQ" or a[2] == "PIPEL")) then if MPZ.PlumbSync and MPZ.PlumbSync.Done then MPZ.PlumbSync.Done(k, a[3] == "again") end end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "PIPEA" or a[2] == "PIPEQ" or a[2] == "PIPEL") and a[3] ~= "synchronising" then uncovered("the water networks could not be made the same: " .. s:sub(1, 80), k) end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "LAKEOP" or a[2] == "LPRINT") and a[3] ~= "synchronising" then
              if a[2] == "LPRINT" and a[4] and not MPZ.sCoopPeer and MPZ.Heal and not MPZ.bNoHeal then
                local okL, errL = pcall(MPZ.Heal.Lakes, k, a[4])
                if not okL then L("heal: " .. tostring(errL)) uncovered("lakes that are not the same in the other game", k) end
              else HD.heal("a lake the other game did not cut or join the same way: " .. s:sub(1, 80), true, k) end
            end
            if a[1] == "OK" and a[2] == "SAMEQ" and HD.LK.sameBack then pcall(HD.LK.sameBack, k, a) end
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "HANDLES" or a[2] == "HPRINT" or a[2] == "CHUNKS") and not (a[2] == "HPRINT" and HD.wasBack(k, a.sKey)) and not HD.takeBack(k, a, s) then tStats.nPathDiff = (tStats.nPathDiff or 0) + 1 HD.heal("a path the other game did not change the same way: " .. s:sub(1, 80), false, k, HD.toldAt(a.sKey)) end
            -- (in a real game of 25/12/2026 a path the other game refused was missing there to the end, and nobody was told)
            if (a[1] == "ERROR" or a[1] == "REFUSED") and (a[2] == "PATH" or a[2] == "DELCHUNK" or a[2] == "DELVOL" or a[2] == "OUTLINE") and a[3] ~= "synchronising" and not HD.takeBack(k, a, s) then HD.heal("a path the other game could not make: " .. s:sub(1, 160), false, k, HD.toldAt(a.sKey)) end
            -- (what a guest asked and the host could not make as asked: the host tells by itself how it looks, HD.fenceAfter)
            if a[2] == "BARRIER" and (a[1] == "ERROR" or s:find("|odd", 1, true)) then
              if not MPZ.sCoopPeer and not HD.fenceSaid(k, a.sKey) then uncovered("a fence the other game could not build: " .. s:sub(1, 80), k) end
            elseif a[1] == "REFUSED" and a[2] == "BARRIER" and a[3] ~= "synchronising" and not HD.takeBack(k, a, s) then uncovered("a fence the other game could not build: " .. s:sub(1, 80), k) end
            if a[2] == "FENCEFIX" and a[#a - 1] == "odd" and not MPZ.sCoopPeer then HD.fenceOdd(k, a[#a])
            elseif (a[1] == "ERROR" or a[1] == "REFUSED") and a[2] == "FENCEFIX" and a[3] ~= "synchronising" then uncovered("the fences could not be made the same: " .. s:sub(1, 80), k) end
            if a[2] == "PLACE" and tonumber(a[3]) then
              if a[1] == "OK" then HD.told(k, tonumber(a[3]), tonumber(a[4])) end
              answered(k, { tonumber(a[3]) })
            elseif a[2] == "PARTS" then
              local t = {}
              for x, y in (tostring(a[3]) .. "," .. tostring(a[4])):gmatch("(%d+):(%d+)") do t[#t + 1] = tonumber(x) if a[1] == "OK" then HD.told(k, tonumber(x), tonumber(y)) end end
              answered(k, t)
              if a[1] == "REFUSED" and not MPZ.sCoopPeer and tostring(a[4]):sub(1, 1) == "M" then HD.partsRefused(k, a[4]) end
            end
            if a[1] == "OK" and a[2] == "BLUEPRINT" then
              local q = bpq(tBpTheirsOf, k) q[#q + 1] = HD.placesOf(a[3])
              local okM, errM = pcall(matchBlueprints, k)
              if not okM then L("blueprint ids error " .. tostring(errM)) end
            end
          elseif bLink and k ~= 0 and MPZ.Link.bHostSyncing and a[1] ~= "ANIM" and a[1] ~= "APOS" and (MPZ.Link.bPartial and MPZ.Link.Loading(k) or not MPZ.Link.bPartial and (not MPZ.Link.tWait or MPZ.Link.tWait[k])) then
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
            if not tostring(a[1]):find("Q$") then tStats.nAct = (tStats.nAct or 0) + 1 end   -- (questions change nothing: driftsync.lua)
            coFrom, coA, coBat = k, a, nil
            HD.tKeys = { a.sKey }
            if a.sKey then HD.US:Heard(a.sKey) if tForward[a[1]] then HD.kind(a.sKey, s) if MPZ.OwnUndo then MPZ.OwnUndo.Theirs(a.sKey, HD.movesOf(s)) end end end
            a.bBat = true
            MPZ.Coop.bBusy = true
            co = coroutine.create(function() local ok, r = pcall(h, a) if ("BARRIER,FENCEFIX,UNDO,REDO,TAKEBACK"):find(a[1], 1, true) then pcall(HD.fenceHand) end release() if not ok then error(r, 0) end return r end)
          else N.send_to(k, "ERROR|unknown|" .. tostring(a[1])) end
        end
      end
      if co then
        bRemote = true
        nFrom = coFrom
        local ok, res = coroutine.resume(co)
        bRemote = false
        if not ok then res = "ERROR|" .. tostring(coA and coA[1]) .. "|" .. tostring(res) end
        if not ok or coroutine.status(co) == "dead" then
          co, HD.tKeys = nil, nil
          pcall(HD.paid)   -- (stopped by an error half way: nothing lent stays)
          MPZ.Coop.bBusy = false
          if res == "HOLD" then   -- (answered once the change is made)
          elseif coBat then
            local ba = coBat
            coBat = nil
            L("reply " .. tostring(res) .. " (" .. #ba.tA .. " edits in one change)")
            for _, x in ipairs(ba.tA) do
              N.send_to(ba.k, HD.answer(x, res))   -- (with its name, so that the other knows where to look)
              local okF, errF = pcall(forward, x, res, ba.k)
              if not okF then L("forward error " .. tostring(errF)) end
            end
          else
          if res ~= "OK|ANIM" and res ~= "OK|NARR" and res ~= "OK|SIM" and res ~= "OK|SKY" and res ~= "OK|RATING" and res ~= "OK|DRIFT" and res ~= "OK|LOANS" and res ~= "OK|PINS" and res ~= "OK|NAMES" and res ~= "OK|HEALTH" and res ~= "OK|FENCES" and res ~= "OK|IDS" and tostring(res):sub(1, 7) ~= "DRIFTA|" and res ~= "OK|GUESTS" and tostring(res):sub(1, 5) ~= "GUEST" then L("reply " .. tostring(res)) end
          if HD.numAsk then HD.numAsk() end
          if coFrom ~= 0 then N.send_to(coFrom, HD.answer(coA, res)) end   -- (0: this game itself)
          local okF, errF = pcall(forward, coA, res, coFrom)
          if not okF then L("forward error " .. tostring(errF)) end
          okF, errF = pcall(HD.fenceAfter, coFrom, coA, res)
          if not okF then L("fence error " .. tostring(errF)) end
          end
        end
      end
      if not co and not bGot and not bHoldNow and not HD.tBat and not sHeld then HD.undoNow() end   -- (nothing waits any more)
      if co or not bGot or bStop or MPZ.bCoopStop or MPZ.nPumpGen ~= nPumpGen then break end
    end
    if MPZ.nTicks % 60 == 0 then pcall(HD.mendTick) end
    if coroutine.yield() then break end
  end
  -- (a message about the link itself, read but not looked at yet, is not lost with the session)
  if sHeld and bLink and MPZ.Link.sRole and tLinkCmd[sHeld:match("^[^|]*")] then pcall(MPZ.Link.OnFrame, sHeld, kHeld) end
  L("stopped")
end)
-- host: guest k is about to load the zoo just saved, while the others keep theirs. What was known of its game is forgotten, the parts the file
-- holds are noted, and the names this session gave to the staff and the work zones are told before anything else.
MPZ.Coop.Rejoin = function(k)
  MPZ.Coop.Forget(k, true)
  HD.tPartsFor[k] = partList()
  for _, x in ipairs({ { "STAFF", MPZ.StaffSync }, { "ZONE", MPZ.ZoneSync } }) do
    local ok, s = pcall(function() return x[2] and x[2].KeysText and x[2].KeysText() end)
    if not ok then L("names of " .. x[1] .. " not read: " .. tostring(s))
    elseif s and s ~= "" then N.send_to(k, x[1] .. "|KEYS|" .. s) end
  end
  L("guest " .. k .. " loads the zoo: " .. #HD.tPartsFor[k] .. " parts in it")
end
HD.forgetOf = function(t, k, sMark) for x in pairs(t) do if x:sub(1, #tostring(k) + 1) == k .. sMark then t[x] = nil end end end
-- bLoads: that player gets the zoo again, and is not gone. What it was sent for is remembered: once more would not help
MPZ.Coop.Forget = function(k, bLoads) HD.tPartsFor[k], HD.tBackOf[k] = nil, nil HD.forgetOf(HD.tBpNo, k, "|") HD.forgetOf(HD.tRefused, k, "/") HD.forgetOf(HD.tFixSent, k, "/") HD.forgetOf(HD.tFenceOdd, k, "|") if not bLoads then HD.forgetOf(HD.tFenceSent, k, "|") end
  if MPZ.Heal and MPZ.Heal.Forget then MPZ.Heal.Forget(k, bLoads) end
  if MPZ.Mend and MPZ.Mend.tForce then MPZ.Mend.tForce[k] = nil end if MPZ.PlumbSync and MPZ.PlumbSync.tWait then MPZ.PlumbSync.tWait[k] = nil end
  HD.tGone[k], HD.tGoing[k], HD.tDelOut[k], HD.tOldNo[k], HD.tOldAns[k], HD.tEver[k], HD.tSeen[k] = nil, nil, nil, nil, nil, nil, nil
  for i = #HD.tNumAsk, 1, -1 do if HD.tNumAsk[i].k == k then table.remove(HD.tNumAsk, i) end end
  HD.tPlus[k] = nil tMapped[k] = nil tQueue[k] = nil tPend[k] = nil tPeerIdOf[k] = nil tBpMineOf[k] = nil tBpTheirsOf[k] = nil end
MPZ.Coop.Uninstall = function()
  if HD.tHeld then pcall(HD.held) end
  if HD.fnBack then pcall(HD.fnBack) end   -- (the style lent to the path tool for the change of another player)
  bStop = true
  if HD.unhookTools then pcall(HD.unhookTools) end
  if HD.unhookGoing then pcall(HD.unhookGoing) end
  -- (for the session that follows, or for link.lua before a load: the open tool's preview, by both its names)
  if tLoc and tLoc.bLost and tLoc.ptReal and (not tLoc.wtPrev or tUndoPrev.IsOperationComplete(tLoc.wtPrev)) then   -- (its tool is closed: nobody else will)
    HD.cancel(tLoc.ptReal)
    tLoc.ptReal = nil
  end
  MPZ.tPrevLeft = (tLoc and tLoc.ptReal ~= nil and tLoc.ptTool ~= nil and tLoc.ptReal ~= tLoc.ptTool)
    and { ptReal = tLoc.ptReal, ptTool = tLoc.ptTool, wtPrev = tLoc.wtPrev, sWorld = HD.worldName() } or nil
  if tLoc and tLoc.bTicket then tLoc.cl, tLoc.ptReal, tLoc.wtPrev = nil, nil, nil end   -- (a ticket still held by a tool must not keep anything of this zoo)
  local okP, errP = pcall(HD.peerLeft) if not okP then L("preview left half way: " .. tostring(errP)) end
  if MPZ.PartSet then pcall(MPZ.PartSet.Uninstall) end
  if MPZ.TrackMsg then pcall(MPZ.TrackMsg.Release) end
  HD.tLast = nil
  rawset(ed, "CreateUndoOperationsHierarchy", prevCreate)
  if type(prevSetTerAct) == "function" then rawset(ed, "SetTerrainActionOnMoveObject", prevSetTerAct) end
  rawset(undo, "PreviewChangeList", HD.tPrev0[1]) rawset(undo, "CommitPreview", HD.tPrev0[2])
  rawset(ws, "LoadBlueprintFromFile", prevLoadBp)
  for k, f in pairs(tVolPrev) do if k:sub(1, 3) == "hb:" then rawset(api.world.GetWorldAPIs().habitatboundary, k:sub(4), f) elseif k:sub(1, 3) == "st:" then rawset(api.world.GetWorldAPIs().staff, k:sub(4), f) else rawset(vol, k, f) end end
  for k, f in pairs(tGtPrev) do rawset(gt, k, f) end
  for k2, p in pairs(tPkgMade) do pcall(function() p:ReleaseContents() end) tPkgMade[k2] = nil end   -- (a stroke another player had not ended)
  for k2, o in pairs(tTrk) do pcall(function() o:ReleaseContents() end) tTrk[k2] = nil end
  rawset(ed, "CreateTerrainUndoOperationsHierarchy", prevCreateTer)
  rawset(undo, "Undo", prevUndo) rawset(undo, "Redo", prevRedo) rawset(undo, "CanRedo", HD.prevCanRedo) rawset(undo, "Checkpoint", prevCheckpoint)
  if type(HD.prevClear) == "function" then rawset(undo, "ClearHistory", HD.prevClear) end
  if prevStampShape then rawset(api.world.GetWorldAPIs().scenery_terrain, "SetTerrainStampShape", prevStampShape) end
  for k, f in pairs(tUndoPrev) do rawset(undo, k, f) end
  for i = #(HD.tTrackHook or {}), 1, -1 do local x = HD.tTrackHook[i] pcall(rawset, x[1], x[2], x[3]) end   -- (on top of the next ones: first)
  for _, x in ipairs(HD.tRide) do pcall(rawset, x[1], x[2], x[3]) end
  if MPZ.OwnBp then pcall(MPZ.OwnBp.Uninstall) end
  if HD.tTrackTool then pcall(rawset, HD.tTrackTool[1], "CommitPreview", HD.tTrackTool[2]) end
  if HD.tTrackRun then pcall(rawset, HD.tTrackRun[1], "Run", HD.tTrackRun[2]) end
  if HD.tRoofHook then for k, f in pairs(HD.tRoofHook) do if k ~= "t" then pcall(rawset, HD.tRoofHook.t, k, f) end end HD.tRoofHook = nil end
  for _, x in ipairs(HD.tTrainHook or {}) do pcall(rawset, x[1], x[2], x[3]) end
  for k, f in pairs(HD.tLakePrev or {}) do pcall(rawset, gt, k, f) end
  MPZ.bCoop = nil
  -- (the tasks end at their next frame: what they would hold until then is let go now)
  tLoc, HD.tBat, HD.tPlus, HD.tUndoAsk = nil, nil, {}, {}
  HD.selLast = nil
  HD.tRoofs, C.roofs = {}, nil
end
MPZ.Coop.tInject = tInject
MPZ.bCoop = true
return "coop started"
