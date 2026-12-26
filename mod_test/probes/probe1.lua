local g = _G or global
local dbg = (global and global.debug) or debug
local t = { "debug=" .. type(dbg) }
if type(dbg) == "table" then
  t[#t+1] = "getregistry=" .. type(dbg.getregistry) .. " setmetatable=" .. type(dbg.setmetatable) .. " getmetatable=" .. type(dbg.getmetatable)
  if dbg.getregistry then
    local n = 0
    for k, v in pairs(dbg.getregistry()) do
      if type(v) == "table" then local mt = getmetatable(v) if type(mt) == "table" and rawget(mt, "__gc") then n = n + 1 local s = {} for a, b in pairs(v) do s[#s+1] = tostring(a):match("[^\\/]*$") .. "=" .. type(b) end t[#t+1] = "gc table " .. type(k) .. " {" .. table.concat(s, ","):sub(1, 200) .. "}" end end
    end
    t[#t+1] = "tables with gc=" .. n
  end
end
local W = api.world.GetWorldAPIs()
t[#t+1] = "cash=" .. tostring(W.money:GetCash()) .. " unlimited=" .. tostring(W.money:HasUnlimitedCash())
local hb, nMax, nF, lo, hi = W.habitatboundary, 0, 0, nil, nil
local t0 = api.time.GetTotalTimeUnscaled and os and os.clock and os.clock() or 0
for _, h in ipairs(W.habitat:GetHabitats() or {}) do nMax = math.max(nMax, tonumber(h) or 0) end
t[#t+1] = "habitats=" .. #(W.habitat:GetHabitats() or {}) .. " biggest id=" .. nMax
if hb then
  for id = 1, 60000 do local ok, b = pcall(hb.GetBoundaryObjectFromEntity, hb, id) if ok and b then nF = nF + 1 lo = lo or id hi = id end end
  t[#t+1] = "fence objects by scan=" .. nF .. " ids " .. tostring(lo) .. ".." .. tostring(hi) .. " time=" .. tostring(os and os.clock and os.clock() - t0)
end
return table.concat(t, " ; ")
