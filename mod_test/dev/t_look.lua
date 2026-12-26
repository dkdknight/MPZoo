-- What stands around a place, for the round-trip test: MPZ.tLook = { x, y, z, r }  ->  parts, ground, paths, fences (each a sorted text), one line each,
-- in MPZ.sLook and in the file MPZoo\look_out.txt.
local t = MPZ.tLook
local HD, W = MPZ.Coop.HD, api.world.GetWorldAPIs()
local V = require("Vector3")
local r = t.r or 24
local out = {}
local function near(p) return p and math.abs(p:GetX() - t.x) <= r and math.abs(p:GetZ() - t.z) <= r end
local P, all = {}, 0
for id = 1, 30000 do
  local s = W.placement:GetPartResourceName(id)
  if s then
    all = all + 1
    local ok, p = pcall(function() local e = W.scenery_puppets:PlacementIDToEntityID(id) return e and W.transform:CalculateWorldPosition(e) end)
    if ok and near(p) then P[#P + 1] = string.format("%s@%.1f,%.1f,%.1f", s, p:GetX(), p:GetY(), p:GetZ()) end
  end
end
table.sort(P)
out[1] = "parts=" .. all .. " " .. table.concat(P, " ")
local G, vt = {}, W.voxelterrain
for i = -8, 8 do for j = -8, 8 do
  local ok, id, d = pcall(function() return vt:RayCastAll(V:new(t.x + i * r / 8, t.y + 200, t.z + j * r / 8), V:new(0, -1, 0), 1000) end)
  G[#G + 1] = ok and id and string.format("%.1f", t.y + 200 - (tonumber(tostring(d)) or 0)) or "."
end end
out[2] = "ground=" .. table.concat(G, " ")
local S = {}
for i = -1, 1 do for j = -1, 1 do S[#S + 1] = string.format("%.3f,%.3f,%.3f", t.x + i * r * 0.6, t.y, t.z + j * r * 0.6) end end
local okV, sV = pcall(HD.volPrint, table.concat(S, ";"))
out[3] = "paths=" .. (okV and sV:gsub("@[%-%d%.]+", "") or "error " .. tostring(sV))
local F = {}
local okF, eF = pcall(function()
  local tAll, tSeen, hb = {}, {}, W.habitatboundary
  for _, x in ipairs(HD.allFences()) do if not tSeen[x.d.nEntityID] then tSeen[x.d.nEntityID] = true tAll[#tAll + 1] = x end end
  for _, e in ipairs(W.spatial:CylinderQuery(V:new(t.x, t.y - 5, t.z), V:new(t.x, t.y + 15, t.z), r, W.spatial.Flag_HabitatBoundary, 0, 2000) or {}) do   -- (pillars belong to no list above)
    local okB, bHit, oA, oB, oC, oD = pcall(hb.GetBoundaryObjectFromEntity, hb, e)
    if okB and bHit then for _, o in pairs({ oA or false, oB or false, oC or false, oD or false }) do if o then
      local d = o:GetAllData()
      if d.nEntityID and not tSeen[d.nEntityID] then tSeen[d.nEntityID] = true tAll[#tAll + 1] = { o = o, d = d } end
    end end end
  end
  for _, x in ipairs(tAll) do
    local d = x.d
    local p = d.vPos or d.vBasePosStart or d.vBasePos
    if near(p) then
      local a = { d.vBasePosStart and "panel" or d.vBasePos and "pillar" or d.sPropName and "prop" or "post", string.format("%.1f,%.1f,%.1f", p:GetX(), p:GetY(), p:GetZ()) }
      if d.vBasePosEnd then a[3] = string.format("%.1f,%.1f,%.1f", d.vBasePosEnd:GetX(), d.vBasePosEnd:GetY(), d.vBasePosEnd:GetZ()) if a[3] < a[2] then a[2], a[3] = a[3], a[2] end end
      if d.oAttachedProp then a[#a + 1] = "with " .. tostring(d.oAttachedProp:GetAllData().sPropName) end
      a[#a + 1] = tostring(d.sBoundaryType or d.sPillarType or "")
      local function dir(v) if not v then return "" end local n = math.deg(math.atan(v:GetX(), v:GetZ())) return string.format("%d", math.floor(n / 2 + 0.5) * 2 % 180) end   -- (a panel read from its other end points the other way)
      if d.vPos and d.nWorldHeight then a[#a + 1] = string.format("h%.1f:%s", d.nWorldHeight, dir(d.vDir)) end
      if d.vBasePosStart then
        local h1, h2 = d.nWorldHeightStart, d.nWorldHeightEnd
        a[#a + 1] = string.format("h%.1f,%.1f:s%.1f:m%s:x%s:w%.2f,%.2f:%s", math.min(h1, h2), math.max(h1, h2), d.nSmoothness or 0, tostring(d.nPanelMode), tostring(d.nBoundaryExtraFlags), d.nWindowCutDistFromBase or 0, d.nWindowCutDistFromTop or 0, tostring(d.bHabitatWall))
      end
      local okC, sC = pcall(HD.ser, d.tFlexiColours)
      a[#a + 1] = okC and sC or type(d.tFlexiColours)
      F[#F + 1] = table.concat(a, ":")
    end
  end
  for _, e in ipairs(W.habitat:GetHabitats() or {}) do
    local p = W.transform:CalculateWorldPosition(e)
    F[#F + 1] = "habitat complete=" .. tostring(W.habitat:IsHabitatBoundaryComplete(e)) .. " roof=" .. tostring(W.habitatboundary:GetRoof(e) ~= nil)
  end
end)
table.sort(F)
out[4] = "fences=" .. (okF and table.concat(F, " ") or "error " .. tostring(eF))
local L = {}
pcall(function() for _, id in ipairs(W.gameterrain:FindLakesWithSphereCheck(V:new(t.x, t.y, t.z), r) or {}) do L[#L + 1] = "lake" end end)
out[5] = "water=" .. table.concat(L, " ")
out[6] = "cash=" .. tostring(W.money:GetCash())
MPZ.sLook = table.concat(out, "\n")
MPZ.N.file_write("look_out.txt", MPZ.sLook)
return "looked " .. #MPZ.sLook
