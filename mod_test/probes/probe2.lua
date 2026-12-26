-- what the game offers about fences, gates, roofs, and what its objects hold (names and types only)
local W = api.world.GetWorldAPIs()
local hb = W.habitatboundary
local out = {}
local function names(x)
  local t, seen = {}, {}
  local function add(m) if type(m) == "table" then for k, v in pairs(m) do if type(k) == "string" and not seen[k] then seen[k] = true t[#t + 1] = k .. (type(v) == "function" and "" or "=" .. type(v)) end end end end
  add(type(x) == "table" and x or nil)
  local mt = getmetatable(x)
  if type(mt) == "table" then add(mt) add(rawget(mt, "__index")) local m2 = type(rawget(mt, "__index")) == "table" and getmetatable(mt.__index) if type(m2) == "table" then add(m2) add(rawget(m2, "__index")) end end
  table.sort(t)
  return table.concat(t, ",")
end
local function show(v, n)
  local ty = type(v)
  if ty == "table" and (n or 0) < 3 then local t = {} for k, x in pairs(v) do t[#t + 1] = tostring(k) .. ":" .. show(x, (n or 0) + 1) end table.sort(t) return "{" .. table.concat(t, ",") .. "}" end
  if ty == "number" or ty == "string" or ty == "boolean" then return ty:sub(1, 1) .. "(" .. tostring(v):sub(1, 60) .. ")" end
  if ty == "vector3" then return string.format("v(%.2f %.2f %.2f)", v:GetX(), v:GetY(), v:GetZ()) end
  return ty
end
out[#out + 1] = "HB " .. names(hb)
out[#out + 1] = "HABITAT " .. names(W.habitat)
local h = W.editors:CreateUndoOperationsHierarchy()
local b = h:GetHabitatBoundaryChangeList()
out[#out + 1] = "HIER " .. names(h)
out[#out + 1] = "BCL " .. names(b)
local nProp, bPanel, bPost, bProp = 0, false, false, false
for _, e in ipairs(W.habitat:GetHabitats() or {}) do
  local t = hb:GetBoundaryObjectsForHabitat(W.habitat:GetHabitatIDFromEntityID(e))
  if not out.sel then out.sel = true local k = {} for a, x in pairs(t) do local n = 0 if type(x) == "table" then for _ in pairs(x) do n = n + 1 end end k[#k + 1] = tostring(a) .. "=" .. type(x) .. "#" .. n end out[#out + 1] = "SELECTION " .. table.concat(k, ",") end
  for _, x in pairs(t) do if type(x) == "table" then for o in pairs(x) do if type(o) ~= "number" and type(o) ~= "string" then
    local d = o:GetAllData()
    if d.vPos and not d.sPropName and not bPost then bPost = true out[#out + 1] = "POST " .. show(d) .. " METHODS " .. names(o) end
    if d.vBasePosStart and not bPanel then bPanel = true out[#out + 1] = "PANEL " .. show(d) .. " METHODS " .. names(o) end
    if d.oAttachedProp then nProp = nProp + 1 if not bProp then bProp = true local p = d.oAttachedProp out[#out + 1] = "PROP " .. show(p:GetAllData()) .. " METHODS " .. names(p) out[#out + 1] = "PROPPANEL " .. show(d) end end
  end end end end
end
out[#out + 1] = "props=" .. nProp
local okP, p = pcall(function() return hb:CreateNewRoofPillar({ vBasePos = require("Vector3"):new(0, 0, 0), vYawPitchRoll = require("Vector3"):new(0, 0, 0), nConnectHeight = 5, sPillarType = "Aviary_Netting_01", tFlexiColours = hb:NewFlexiColourDataForRoofPillarType("Habitat", "Aviary_Netting_01") }) end)
out[#out + 1] = "PILLAR " .. tostring(okP) .. " " .. (okP and show(p:GetAllData()) .. " METHODS " .. names(p) or tostring(p))
MPZ.sProbe = table.concat(out, "\n")
MPZ.N.file_write("probe_out.txt", MPZ.sProbe)
return #MPZ.sProbe .. " characters in MPZoo\\probe_out.txt"
