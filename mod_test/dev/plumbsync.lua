-- The water network: the pipes that join the lakes and the water filters (Plumbing/PlumbingEditMode). That tool of the game does not go
-- through the undo system: it makes a junction, or joins two nodes, at once. So each of its four actions is told as it is made:
--   PIPE|NODE|x,y,z          a junction placed        PIPE|DELNODE|node        a junction removed (its pipes go with it)
--   PIPE|ADD|node|node       two nodes joined         PIPE|DEL|node|node       a pipe removed
-- A node has another number in each game: it is named by its kind (0 a filter, 1 a lake, 2 a junction) and its place, "1:x,y,z".
if MPZ.PlumbSync and MPZ.PlumbSync.Uninstall then pcall(MPZ.PlumbSync.Uninstall) end
local W = api.world.GetWorldAPIs()
local P = W.park
local M = { nSent = 0, nRecv = 0, tJunction = {} }
MPZ.PlumbSync = M
if type(P.PlumbingAddPipe) ~= "function" then return "plumbsync: this version of the game has no water network" end
local bApply = false
local tPrev = {}
local function L(s) MPZ.log("PIPE " .. tostring(s)) end
local function send(s) M.nSent = M.nSent + 1 L("send " .. s) MPZ.Coop.N.send(s) end
local function at(v) return string.format("%.2f,%.2f,%.2f", v:GetX(), v:GetY(), v:GetZ()) end
local function isNode(id) return id ~= nil and W.transform:HasTransform(id) and P:IsPlumbingNode(id) == true end
local function name(id) return tostring(P:GetPlumbingNodeType(id)) .. ":" .. at(P:GetPlumbingNodePosition(id)) end
-- every node of this game: those of the lakes, the filters, and what they are joined to; the junctions seen in this session
local function nodes(vNear)
  local t, seen, i = {}, {}, 1
  local function add(id) if id ~= nil and not seen[id] then seen[id] = true t[#t + 1] = id end end
  for _, l in pairs(W.gameterrain:GetAllLakes() or {}) do add(P:GetPlumbingNodeForLake(l)) end
  for _, e in pairs(P:GetAllWaterTreatmentEntityIDs() or {}) do add(e) end
  for id in pairs(M.tJunction) do if W.transform:HasTransform(id) then add(id) else M.tJunction[id] = nil end end
  -- (a junction joined to nothing, that was in the zoo already: no list has it, the tool finds it under the cursor)
  if vNear and W.spatial and W.spatial.Flag_Plumbing then
    local ok, q = pcall(function() return W.spatial:CylinderQuery(vNear:PlusY(-1), vNear:PlusY(1), 1, W.spatial.Flag_Plumbing, 0, 32) end)
    for _, e in ipairs(ok and type(q) == "table" and q or {}) do add(P:GetPlumbingNodeFromSpatial(e)) end
  end
  local r = {}
  while t[i] do
    local id = t[i]
    i = i + 1
    if isNode(id) then
      r[#r + 1] = id
      for _, x in pairs(P:GetConnectedPlumbingNodes(id) or {}) do if type(x) == "number" then add(x) end end
    end
  end
  return r
end
-- the node of this game with that name. The place of a lake or of a filter can be a little off (the ground, a filter turned): the nearest, not too far
local function find(s)
  local sKind, x, y, z = tostring(s):match("^(%d+):(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+)$")
  if not sKind then return nil end
  x, y, z = tonumber(x), tonumber(y), tonumber(z)
  if not (x and y and z) or math.abs(x) > 5000 or math.abs(y) > 5000 or math.abs(z) > 5000 then return nil end
  local nMax, best = tonumber(sKind) == P.PlumbingNodeType_Junction and 0.5 or 3, nil
  for _, id in ipairs(nodes(require("Vector3"):new(x, y, z))) do
    if tostring(P:GetPlumbingNodeType(id)) == sKind then
      local v = P:GetPlumbingNodePosition(id)
      local d = math.sqrt((v:GetX() - x) ^ 2 + (v:GetY() - y) ^ 2 + (v:GetZ() - z) ^ 2)
      if d < nMax then nMax, best = d, id end
    end
  end
  return best
end
-- the network as a text: the tests compare it
M.Text = function()
  local t, r = nodes(), {}
  local nJ = 0
  for i, a in ipairs(t) do
    if P:GetPlumbingNodeType(a) == P.PlumbingNodeType_Junction then nJ = nJ + 1 end
    for j = i + 1, #t do
      if P:ArePlumbingNodesNeighbours(a, t[j]) then
        local x, y = name(a):gsub("%.%d+", ""), name(t[j]):gsub("%.%d+", "")
        r[#r + 1] = x < y and x .. "-" .. y or y .. "-" .. x
      end
    end
  end
  table.sort(r)
  return #t .. " nodes " .. nJ .. " junctions " .. #r .. " pipes " .. table.concat(r, " ")
end
local function own() return not bApply and not MPZ.bCoopMute end
-- what this player does
for _, k in ipairs({ "PlumbingAddPipe", "PlumbingRemovePipe" }) do
  local prev = P[k]
  tPrev[k] = prev
  rawset(P, k, function(self, a, b, ...)
    local okN, sA, sB = true, nil, nil
    if own() then okN, sA, sB = pcall(function() return name(a), name(b) end) end
    local t = table.pack(prev(self, a, b, ...))
    if own() and (k == "PlumbingRemovePipe" or t[1] ~= false) then
      if okN and sA and sB then send("PIPE|" .. (k == "PlumbingAddPipe" and "ADD|" or "DEL|") .. sA .. "|" .. sB)
      elseif MPZ.Coop.Uncovered then MPZ.Coop.Uncovered("a pipe this game could not name") end
    end
    return table.unpack(t, 1, t.n)
  end)
end
local E = api.entity
local prevMake, prevDestroy = E.InstantiatePrefab, E.DestroyEntity
local function fnMake(sPrefab, sName, tok, tr, ...)
  local id = prevMake(sPrefab, sName, tok, tr, ...)
  if sPrefab == "PlumbingJunction" and id ~= nil then
    M.tJunction[id] = true
    if own() then
      local ok, s = pcall(function() return at(tr:GetPos()) end)
      if ok then send("PIPE|NODE|" .. s) elseif MPZ.Coop.Uncovered then MPZ.Coop.Uncovered("a junction this game could not name") end
    end
  end
  return id
end
local function inTool()
  local ok, s = pcall(function() return W.ModeHelperComponent:GetModeHelper(require("Editors.Shared.BaseEditMode").GetModeHelperEntity()):GetCurrentModeName() end)
  return ok and s == "Plumbing"
end
local function fnDestroy(id, ...)
  -- (asked about a junction only: one seen here, or whatever the tool of the pipes removes, as the tool itself has just asked)
  if own() and id ~= nil and (M.tJunction[id] or inTool()) then
    local ok, s = pcall(function() return isNode(id) and P:GetPlumbingNodeType(id) == P.PlumbingNodeType_Junction and name(id) or nil end)
    if ok and s then send("PIPE|DELNODE|" .. s) end
  end
  M.tJunction[id or 0] = nil
  return prevDestroy(id, ...)
end
rawset(E, "InstantiatePrefab", fnMake)
rawset(E, "DestroyEntity", fnDestroy)
-- what the others do
local function quiet(fn, ...)
  bApply = true
  local t = table.pack(pcall(fn, ...))
  bApply = false
  if not t[1] then error(t[2], 0) end
  return table.unpack(t, 2, t.n)
end
MPZ.Coop.H.PIPE = function(a)
  M.nRecv = M.nRecv + 1
  local c = a[2]
  if c == "NODE" then
    local x, y, z = tostring(a[3]):match("^(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+)$")
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if not (x and y and z) or math.abs(x) > 5000 or math.abs(y) > 5000 or math.abs(z) > 5000 then return "REFUSED|PIPE|NODE|place" end
    if find(P.PlumbingNodeType_Junction .. ":" .. a[3]) then return "OK|PIPE|NODE" end
    local tok = E.CreateRequestCompletionToken()
    local TransformQ, Quaternion, Vector3 = require("TransformQ"), require("Quaternion"), require("Vector3")
    local id = quiet(E.InstantiatePrefab, "PlumbingJunction", nil, tok, TransformQ.FromOrPos(Quaternion.Identity, Vector3:new(x, y, z)))
    local n = 0
    while not E.HaveRequestsCompleted(tok) and n < 600 do n = n + 1 if coroutine.yield() then return "REFUSED|PIPE|NODE|leaving" end end
    return isNode(id) and "OK|PIPE|NODE" or "REFUSED|PIPE|NODE|not made"
  end
  local x = find(a[3])
  if c == "DELNODE" then
    if x and P:GetPlumbingNodeType(x) == P.PlumbingNodeType_Junction then quiet(E.DestroyEntity, x) end   -- (already gone: nothing to do)
    return "OK|PIPE|DELNODE"
  end
  if c ~= "ADD" and c ~= "DEL" then return "REFUSED|PIPE|unknown" end
  local y = find(a[4])
  if not x or not y or x == y then
    -- (a pipe whose junction is gone is gone as well; a lake or a filter that is not found is another matter)
    local function lost(n, s) return not n and tostring(s):match("^%d+") ~= tostring(P.PlumbingNodeType_Junction) end
    if c == "DEL" and not lost(x, a[3]) and not lost(y, a[4]) then return "OK|PIPE|DEL" end
    return "REFUSED|PIPE|" .. c .. "|no node at " .. tostring(x and a[4] or a[3])
  end
  local bNow = P:ArePlumbingNodesNeighbours(x, y)
  if c == "ADD" and not bNow then quiet(P.PlumbingAddPipe, P, x, y) elseif c == "DEL" and bNow then quiet(P.PlumbingRemovePipe, P, x, y) end
  if P:ArePlumbingNodesNeighbours(x, y) ~= (c == "ADD") then return "REFUSED|PIPE|" .. c .. "|not done" end
  return "OK|PIPE|" .. c
end
M.Uninstall = function()
  for k, prev in pairs(tPrev) do rawset(P, k, prev) end
  if rawget(E, "InstantiatePrefab") == fnMake then rawset(E, "InstantiatePrefab", prevMake) end
  if rawget(E, "DestroyEntity") == fnDestroy then rawset(E, "DestroyEntity", prevDestroy) end
  MPZ.Coop.H.PIPE = nil
end
return "plumbsync ready"
