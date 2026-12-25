-- game side of gate2.py: state, delete and place of a gate as the game's tool asks it
local W = api.world.GetWorldAPIs()
local hb, H = W.habitatboundary, W.habitat
local G = {}
MPZ.TG = G
local function p3(v) return string.format("%.1f,%.1f,%.1f", v:GetX(), v:GetY(), v:GetZ()) end
local function each(fn) for _, h in ipairs(H:GetHabitats() or {}) do local ok, t = pcall(function() return hb:GetBoundaryObjectsForHabitat(H:GetHabitatIDFromEntityID(h)) end) if ok and t then fn(h, t) end end end
G.State = function()
  local r, nP, nQ, nH = {}, 0, 0, 0
  local h0 = 0
  each(function(_, t) nH = nH + 1
    for _ in pairs(t.tPanels or {}) do nP = nP + 1 end for _ in pairs(t.tControlPosts or {}) do nQ = nQ + 1 end
    for o in pairs(t.tAttachableProps or {}) do local d = o:GetAllData() r[#r + 1] = d.sPropName:sub(1, 4) .. "@" .. p3(d.vPos) end
  end)
  table.sort(r)
  return nH .. "h " .. nP .. "p " .. nQ .. "c " .. table.concat(r, " ")
end
-- the n-th gate of that kind, by its place
G.Find = function(sKind, n)
  local r = {}
  each(function(_, t) for o in pairs(t.tAttachableProps or {}) do local d = o:GetAllData() if d.sPropName == sKind then r[#r + 1] = { o = o, d = d, k = p3(d.vPos), t = t } end end end)
  table.sort(r, function(a, b) return a.k < b.k end)
  return r[n]
end
local function edit(bcl, v, dir)
  local V = require("Vector3")
  return { oHabitatBoundaryChangeList = bcl, vRayStart = v + V:new(0, 10, 0) - dir * 10, vRayDir = (dir * 10 + V:new(0, -10, 0)):Normalised(), vFacingDirection = dir, nSmoothness = 1, nPanelMode = 0,
    nHeightAngleStart = 0, nHeightAngleEnd = 0, nWindowCutDistFromBase = 0.35, nWindowCutDistFromTop = 0.35, nBoundaryExtraFlags = 0, nTopRelativeHeight = 2.5,
    nTopWorldHeight = v:GetY() + 2.5, bTopHeightWorldRelative = false, bBottomHeightWorldRelative = false, vPlacePoint = v, bUseHeightDeadZones = true, nDeadZoneRange = 0.5,
    bAlignMultiSelectHeights = false, sBoundaryType = G.sType or "ChainLink", sHabitatType = G.last.sKind:find("^Aqua") and "Aquarium" or "Standard" }
end
G.Delete = function(sKind, n)
  local g = G.Find(sKind, n)
  if not g then return "no gate" end
  G.last = { v = g.d.vPos, dir = g.d.vDir, sKind = sKind }
  local pan = hb:GetPanelForAttachableProp(g.o)
  if pan then G.sType = pan:GetAllData().sBoundaryType end
  MPZ.sLastBarrierMsg = nil
  MPZ.Coop.LocalBarrier("BARRIER||||", function(bcl) G.r = tostring(hb:DeleteAttachableProp(g.o, edit(bcl, g.d.vPos, g.d.vDir))) end)
  return g.k
end
G.Place = function(nSign, dx, dz)
  local V = require("Vector3")
  local v = G.last.v + V:new(dx or 0, 0, dz or 0)
  MPZ.sLastBarrierMsg = nil
  MPZ.Coop.LocalBarrier("BARRIER||||", function(bcl) G.o = hb:PlaceAttachableProp(G.last.sKind:lower(), edit(bcl, v, G.last.dir * (nSign or 1))) local function n(f) local k = 0 for _ in pairs(bcl[f](bcl) or {}) do k = k + 1 end return f:sub(4) .. "=" .. k end
    G.r = n("GetAddedPanels") .. " " .. n("GetRemovedPanels") .. " " .. n("GetChangedPanels") .. " " .. n("GetAddedControlPosts") .. " " .. n("GetRemovedControlPosts") .. " " .. n("GetChangedNewControlPosts") for q in pairs(bcl:GetAddedAttachableProps() or {}) do end for _, q in pairs(bcl:GetAddedAttachableProps() or {}) do G.r = G.r .. " dir " .. p3(q:GetAllData().vDir) end end)
  return p3(v)
end
-- the gate moved along its fence, as the tool does (_MoveProp): the habitat stays the same one
G.Move = function(sKind, n, nAlong)
  local g = G.Find(sKind, n)
  if not g then return "no gate" end
  local V = require("Vector3")
  local dir = g.d.vDir
  local v = g.d.vPos + V:new(dir:GetZ() * nAlong, 0, -dir:GetX() * nAlong)
  G.last = { v = g.d.vPos, dir = dir, sKind = sKind }
  G.sType = hb:GetPanelForAttachableProp(g.o):GetAllData().sBoundaryType
  MPZ.sLastBarrierMsg = nil
  MPZ.Coop.LocalBarrier("BARRIER||||", function(bcl) hb:PlaceAttachableProp(g.d.sPropName, edit(bcl, v, dir), g.o) end)
  return g.k
end
-- each habitat: its number, its place, the number its gate has, and whether the panels on its fence name it
G.Nums = function()
  local r = {}
  each(function(h, t)
    local n, a, nIn, nOther = H:GetHabitatIDFromEntityID(h), {}, 0, 0
    for o in pairs(t.tAttachableProps or {}) do local d = o:GetAllData() a[#a + 1] = d.sPropName:sub(1, 5) .. (d.nHabitatID == n and "" or "!" .. tostring(d.nHabitatID)) .. "@" .. p3(d.vPos) end
    for o in pairs(t.tPanels or {}) do local d = o:GetAllData() if d.nLeftHabitatID == n or d.nRightHabitatID == n then nIn = nIn + 1 elseif d.nLeftHabitatID or d.nRightHabitatID then nOther = nOther + 1 end end
    table.sort(a)
    r[#r + 1] = table.concat(a, "+") .. ":" .. nIn .. "/" .. nOther
  end)
  table.sort(r)
  return table.concat(r, " ")
end
-- a habitat taken away whole, its fence, its gate and its roof, as the demolition tool does with a selection
G.DelAll = function(n)
  local nID, _, g = G.Hab(n)
  local h
  for _, e in ipairs(H:GetHabitats() or {}) do if H:GetHabitatIDFromEntityID(e) == nID then h = e end end
  local t = hb:GetBoundaryObjectsForHabitat(nID)
  local e = hb:GetRoof(h)
  t.tRoofs = e and { [e] = true } or {}
  G.last = { v = g.d.vPos, dir = g.d.vDir, sKind = g.d.sPropName }
  MPZ.sLastBarrierMsg = nil
  MPZ.Coop.LocalBarrier("BARRIER||||", function(bcl) hb:DeleteMultiSelection(t, edit(bcl, g.d.vPos, g.d.vDir)) end)
  return "asked"
end
-- a whole habitat selected (fence, gate, pillars), then changed as the tool does: "Move" (x, z), "Type" (the kind), "Smooth" (0 or 1)
G.Multi = function(n, sWhat, x, z, y)
  local nID, _, g = G.Hab(n)
  local V = require("Vector3")
  local t = hb:GetBoundaryObjectsForHabitat(nID)
  t.tRoofs = t.tRoofs or {}
  G.last = { v = g.d.vPos, dir = g.d.vDir, sKind = g.d.sPropName }
  MPZ.sLastBarrierMsg = nil
  MPZ.Coop.LocalBarrier("BARRIER||||", function(bcl)
    local e = edit(bcl, g.d.vPos, g.d.vDir)
    if sWhat == "Move" then hb:MultiSelectMove(t, V:new(x, y or 0, z), e)
    elseif sWhat == "Type" then hb:MultiSelectChangeType(t, x, e)
    elseif sWhat == "Colour" then hb:MultiSelectChangeFlexiColourValue(t, e, x or next(hb:GetFlexiColoursFromSelection(t)), V:new(1, 0.2, 0.1))
    elseif sWhat == "Raise" then hb:MultiSelectRaise(t, x, e)
    elseif sWhat == "Lower" then hb:MultiSelectLowerBottom(t, x, e)
    elseif sWhat == "Angles" then hb:MultiSelectChangeHeightAngles(t, e, x, z)
    elseif sWhat == "Windows" then hb:MultiSelectChangeWindowDists(t, e, x, z)
    elseif sWhat == "Mode" then hb:MultiSelectChangePanelMode(t, e, x)
    elseif sWhat == "Extra" then hb:MultiSelectChangeSingleSidedExtra(t, e, x, z)
    else hb:MultiSelectChangeSmoothness(t, e, x) end
    local r = {}
    for _, q in ipairs({ "GetAddedPanels", "GetRemovedPanels", "GetChangedPanels", "GetAddedControlPosts", "GetRemovedControlPosts", "GetChangedNewControlPosts", "GetAddedAttachableProps", "GetRemovedAttachableProps", "GetChangedNewRoofPillars" }) do
      local k = 0
      for _ in pairs(bcl[q](bcl) or {}) do k = k + 1 end
      r[#r + 1] = q:sub(4) .. "=" .. k
    end
    G.r = table.concat(r, " ")
  end)
  return "asked"
end
local function dump(v, d) if type(v) ~= "table" then return tostring(v) end if d <= 0 then return "{}" end local r = {} for k, x in pairs(v) do r[#r + 1] = tostring(k) .. "=" .. dump(x, d - 1) if #r > 12 then break end end return "{" .. table.concat(r, ",") .. "}" end
G.Types = function() return " // sag " .. dump(table.pack(hb:GetRoofSagRange()), 2) end
-- the n-th habitat with a gate, on land
G.Hab = function(n) local g = G.Find("HabitatGate", n) local nID = g.d.nHabitatID return nID, H:GetHabitats() and (function() for _, h in ipairs(H:GetHabitats()) do if H:GetHabitatIDFromEntityID(h) == nID then return h end end end)(), g end
G.Near = function()
  local r, seen = {}, {}
  if G.vP then for _, e in ipairs(W.spatial:CylinderQuery(G.vP:PlusY(-3), G.vP:PlusY(9), 3, W.spatial.Flag_HabitatBoundary, 0, 2048) or {}) do
    local ok, bHit, _, _, _, o = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
    if ok and bHit and o then local k = p3(o:GetAllData().vBasePos) if not seen[k] then seen[k] = true r[#r + 1] = o end end
  end end
  return r
end
G.Roofs = function()
  local r = {}
  each(function(h, t)
    local o = hb:GetRoof(h)
    local nP = 0 
    if o ~= nil then local d = hb:GetRoofChangeListData(o) r[#r + 1] = "roof@" .. p3(W.transform:CalculateWorldPosition(h)) .. ":" .. tostring(d.sRoofType) .. "/" .. string.format("%.2f", d.nSagFactor or -1) end
  end)
  for _, o in ipairs(G.Near()) do local d = o:GetAllData() r[#r + 1] = "pillar@" .. p3(d.vBasePos) .. ":" .. string.format("%.1f", d.nConnectHeight) .. d.sPillarType end
  table.sort(r) return #r .. " " .. table.concat(r, " ")
end
local function go(fn) MPZ.sLastBarrierMsg = nil MPZ.Coop.LocalBarrier("BARRIER||||", fn) return "asked" end
G.AddRoof = function(n, sType, nSag) local nID = G.Hab(n) return go(function(bcl) bcl:AddRoof(nID, { sRoofType = sType, nSagFactor = nSag }) end) end
G.ChangeRoof = function(n, nSag) local nID, h = G.Hab(n) return go(function(bcl) local d = hb:GetRoofChangeListData(hb:GetRoof(h)) d.nSagFactor = nSag bcl:ChangeRoof(nID, d) end) end
G.DelRoof = function(n) local nID = G.Hab(n) return go(function(bcl) bcl:RemoveRoof(nID) end) end
G.AddPillar = function(n, sType, nIn, nHigh) local V = require("Vector3") local _, _, g = G.Hab(n) local v = g.d.vPos + g.d.vDir * nIn G.vP = v return go(function(bcl) bcl:AddRoofPillar(hb:CreateNewRoofPillar({ vBasePos = v, vYawPitchRoll = V:new(0, -math.pi / 2, 0), nConnectHeight = nHigh, sPillarType = sType })) end) end
local function pillar() return G.Near()[1] end
G.MovePillar = function(dx, nHigh) local V = require("Vector3") local p = pillar() if not p then return "no pillar" end return go(function(bcl) local d = p:GetAllData() d.vBasePos = d.vBasePos + V:new(dx, 0, 0) d.nConnectHeight = nHigh bcl:ChangeRoofPillar(p, hb:CreateNewRoofPillar(d)) end) end
G.DelPillar = function() local p = pillar() if not p then return "no pillar" end return go(function(bcl) bcl:RemoveRoofPillar(p) end) end
-- a panel of the habitat of the n-th gate made higher, as the tool does (ChangePanel); a post pulled up (ChangeControlPost)
local function nth(n, sList) local _, _, g = G.Hab(n) local q = {} for o in pairs(g.t[sList]) do local d = o:GetAllData() q[#q + 1] = { o = o, d = d, k = p3(d.vPos or d.vBasePosStart) } end table.sort(q, function(a, b) return a.k < b.k end) return q end
-- the shape of that habitat: heights and places of its panels and posts, and how many of each kind
G.High = function(n)
  local a, b, tK, r, nS, sC = 0, 0, {}, {}, 0, {}
  local function col(d) for k, v in pairs(d.tFlexiColours or {}) do local q = tostring(k) .. (type(v) == "table" and "{}" or type(v) == "userdata" and "u" or string.format("%.6s", tostring(v)):gsub("[(]", "")) sC[q] = (sC[q] or 0) + 1 end end
  for _, x in ipairs(nth(n, "tPanels")) do local d = x.d a = a + d.nWorldHeightStart + d.nWorldHeightEnd b = b + d.vBasePosStart:GetX() + d.vBasePosEnd:GetX() tK[d.sBoundaryType] = (tK[d.sBoundaryType] or 0) + 1 end
  for _, x in ipairs(nth(n, "tControlPosts")) do a = a + x.d.nWorldHeight b = b + x.d.vPos:GetX() end
  for _, x in ipairs(nth(n, "tPanels")) do nS = nS + (x.d.nSmoothness or 0) + 7 * (x.d.nHeightAngleStart or 0) + 11 * (x.d.nHeightAngleEnd or 0) + 13 * (x.d.nWindowCutDistFromBase or 0) + 17 * (x.d.nWindowCutDistFromTop or 0) + 19 * (x.d.nPanelMode or 0) + 23 * (x.d.nBoundaryExtraFlags or 0) + (x.d.vBasePosStart:GetY() + x.d.vBasePosEnd:GetY()) / 10 col(x.d) end
  for _, x in ipairs(nth(n, "tControlPosts")) do col(x.d) end
  for k, c in pairs(tK) do r[#r + 1] = k .. c end table.sort(r)
  local q = {}
  for k, c in pairs(sC) do q[#q + 1] = k .. "x" .. c end
  table.sort(q)
  r[#r + 1] = "smooth" .. string.format("%.1f", nS) .. " colours[" .. table.concat(q, " ") .. "]"
  return string.format("%.1f/%.1f/", a, b) .. table.concat(r, "+")
end
G.Kind = function(n, i, sType) local x = nth(n, "tPanels")[i] return go(function(bcl) local d = x.o:GetAllData() d.sBoundaryType = sType local q = hb:CreateNewPanel() q:FillData(d) bcl:ChangePanel(x.o, q) end) end
G.MovePost = function(n, i, dx) local V = require("Vector3") local x = nth(n, "tControlPosts")[i] return go(function(bcl)
  local d = x.o:GetAllData() local vOld = d.vPos d.vPos = d.vPos + V:new(dx, 0, 0) local q = hb:CreateNewControlPost() q:FillData(d) bcl:ChangeControlPost(x.o, q)
  for _, p in ipairs(hb:GetPanelsConnectedToControlPost(x.o)) do local e = p:GetAllData()
    if (e.vBasePosStart - vOld):Length() < 0.1 then e.vBasePosStart = d.vPos else e.vBasePosEnd = d.vPos end
    local w = hb:CreateNewPanel() w:FillData(e) bcl:ChangePanel(p, w) end end) end
G.ChangePanel = function(n, i, dy) local x = nth(n, "tPanels")[i] return go(function(bcl) local d = x.o:GetAllData() d.nWorldHeightStart = d.nWorldHeightStart + dy d.nWorldHeightEnd = d.nWorldHeightEnd + dy local q = hb:CreateNewPanel() q:FillData(d) bcl:ChangePanel(x.o, q) end) end
G.ChangePost = function(n, i, dy) local x = nth(n, "tControlPosts")[i] return go(function(bcl) local d = x.o:GetAllData() d.nWorldHeight = d.nWorldHeight + dy local q = hb:CreateNewControlPost() q:FillData(d) bcl:ChangeControlPost(x.o, q) end) end
-- what stands around the first gate's place, whatever habitat it belongs to
G.Pan = function()
  local V = require("Vector3") local v = G.last and G.last.v or V:new(-47.2152672, 1.75528383, -197.474213) local r = {}
  for _, e in ipairs(W.spatial:CylinderQuery(v:PlusY(-1.5), v:PlusY(3), 3.5, W.spatial.Flag_HabitatBoundary, 0, 32) or {}) do
    local ok, bHit, a, b, c = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
    local o = a or c
    if o then local d = o:GetAllData() r[#r + 1] = (a and "panel" or "prop") .. " " .. tostring(d.nEntityID) .. " L" .. tostring(d.nLeftHabitatID) .. " R" .. tostring(d.nRightHabitatID) .. " H" .. tostring(d.nHabitatID) .. " gate=" .. tostring(d.oAttachedProp ~= nil) .. " " .. (d.vBasePosStart and p3(d.vBasePosStart) .. ">" .. p3(d.vBasePosEnd) or p3(d.vPos)) .. " wall=" .. tostring(d.bHabitatWall) end
  end
  for _, h in ipairs(H:GetHabitats()) do local nID = H:GetHabitatIDFromEntityID(h) r[#r + 1] = "h" .. nID .. "=" .. tostring(H:IsHabitatBoundaryComplete(h)) end
  return table.concat(r, " ; ")
end
G.One = function()
  local V = require("Vector3") local SPA = W.spatial local v = G.last and G.last.v or V:new(-47.2152672, 1.75528383, -197.474213)
  local r = {}
  for _, e in ipairs(SPA:CylinderQuery(v:PlusY(-1.5), v:PlusY(3), 0.6, SPA.Flag_HabitatBoundary, 0, 32) or {}) do
    local ok, bHit, a, b, c, d = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
    r[#r + 1] = tostring(e) .. ":" .. tostring(bHit) .. (a and "panel" or "") .. (b and "post" or "") .. (c and "prop" or "") .. (d and "pillar" or "")
    local o = a or b
    if o then local okA, t = pcall(hb.GetAllConnectedBoundaryObjects, hb, o) if okA and type(t) == "table" then for k, x in pairs(t) do local n = 0 if type(x) == "table" then for _ in pairs(x) do n = n + 1 end r[#r + 1] = k .. "=" .. n end end end
      local okH, h = pcall(hb.GetHabitatsFromBoundaryObject, hb, o) if okH then r[#r + 1] = "hab " .. (type(h) == "table" and (function() local q = {} for a1, b1 in pairs(h) do q[#q + 1] = tostring(a1) .. ">" .. tostring(b1) end return table.concat(q, ",") end)() or tostring(h)) end end
  end
  return table.concat(r, " ")
end
return "gate tests ready"
