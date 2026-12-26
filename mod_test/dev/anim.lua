-- Animal position stream (prototype). Host side: MPZ.Anim.Start(nFramesBetween) sends
--   ANIM|time|guid,x,y,z;guid,x,y,z;...|guid=o;guid=b   (the animals that got out: o free, b caught, in a box)
-- Client side: APOS|guid,x,y,z;... orders each animal to walk/swim to the given point and answers
--   OK|APOS|guid=distance between where the animal was and where it was told to be;...
local Vector3 = require("Vector3")
local W = api.world.GetWorldAPIs()
local A, H, T, N, NW = W.animals, W.habitat, W.transform, W.navigationrequests, W.navigationworld
-- (an animal made here in place of the host's goes by the host's GUID, driftsync.lua)
local function guidOf(id) local g = A:EntityIDToAnimalGUID(id) return g ~= nil and MPZ.tTwin and MPZ.tTwin[tostring(g)] or g end
local net = MPZ.Coop.N
MPZ.Anim = MPZ.Anim or {}
local M = MPZ.Anim
M.nGen = (M.nGen or 0) + 1
local nGen = M.nGen
local function scan()
  local t, tOut = {}, {}
  for _, h in ipairs(H:GetHabitats()) do
    local bAqua = H:IsAquarium(h)
    for _, id in ipairs(H:GetAnimalsInHabitat(h) or {}) do
      -- an animal in a transport box still counts in its habitat: it is neither followed nor steered
      if not A:IsAnimalBoxed(id) then t[tostring(guidOf(id))] = { id = id, vis = A:GetAnimalVisual(id), bAqua = bAqua, sSpecies = A:GetSpecies(id) } end
    end
  end
  -- an animal that got out belongs to no habitat any more
  for _, id in pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat) or {}) do
    if A:IsAlive(id) and A:IsEscaped(id) then tOut[#tOut + 1] = tostring(guidOf(id)) .. (A:IsAnimalBoxed(id) and "=b" or "=o") end
    if A:IsAlive(id) and A:IsEscaped(id) and not A:IsAnimalBoxed(id) then
      local g = tostring(guidOf(id))
      if not t[g] then t[g] = { id = id, vis = A:GetAnimalVisual(id), bAqua = false, bOut = true, sSpecies = A:GetSpecies(id) } end
    end
  end
  M.tByGuid, M.tOut = t, tOut
  return t
end
scan()
local nMode, nCost = NW:GetNavigationModeFilter("Default"), NW:GetAreaCostsFilterID("Default")
local nSwim = NW:GetNavigationModeFilter("VolumeSwim")
M.Start = function(nEvery)
  M.bSend = true
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    while M.bSend and M.nGen == nGen do
      while MPZ.bFrozen do if api.task.YieldFrame() then return end end   -- this player is in the planet hub: the zoo waits
      if not M.bSend or M.nGen ~= nGen then return end   -- the session stopped meanwhile: this zoo is no longer there
      local r = {}
      scan() -- visuals come and go (an aquarium animal's visual read as 0,0,0 on 20/12), so look them up at every send
      for g, a in pairs(M.tByGuid) do
        local ok, p = pcall(function() return T:CalculateWorldPosition(a.vis) end)
        if ok and p and (math.abs(p:GetX()) + math.abs(p:GetZ())) > 1 then
          r[#r + 1] = string.format("%s,%.3f,%.3f,%.3f", g, p:GetX(), p:GetY(), p:GetZ())
        else M.nSkipped = (M.nSkipped or 0) + 1 end
      end
      net.send(string.format("ANIM|%.3f|%s|%s", api.time.GetTotalTime(), table.concat(r, ";"), table.concat(M.tOut, ";")))
      for i = 1, nEvery or 30 do if api.task.YieldFrame() then return end end
    end
  end)
end
M.Stop = function() M.bSend = false end
M.sFishMode = M.sFishMode or "TravelTo"
MPZ.Coop.H.APOS = function(a)
  local r = {}
  scan()   -- animals come, go and are boxed: only those walking in their habitat now are steered
  for g, x, y, z in a[2]:gmatch("([^,;]+),([^,;]+),([^,;]+),([^,;]+)") do
    local an = M.tByGuid[g]
    if an and an.bAqua and not M.bFish then an = nil end -- aquarium animals are left alone unless M.bFish (PC 2 hung on 20/12 with them steered)
    if an then
      local v = Vector3:new(tonumber(x), tonumber(y), tonumber(z))
      an.vis = A:GetAnimalVisual(an.id) or an.vis
      local p = T:CalculateWorldPosition(an.vis)
      local d = (p - v):Length()
      local ok, err
      -- An animal whose body is not made yet reads as standing at 0,0 (as when sending, above): not steered. Tried after a guest's game stopped
      -- in the first seconds after a load, on 26/12/2026; not known to be its cause.
      if math.abs(p:GetX()) + math.abs(p:GetZ()) <= 1 then M.nUnmade = (M.nUnmade or 0) + 1 goto next end
      if an.bAqua and M.sFishMode == "DeepSwim" then
        ok, err = pcall(function() return N:TravelTo_DeepSwim(an.vis, v, M.nLake, nSwim, true, nil) end)
      else
        ok, err = pcall(function() return N:TravelTo(an.vis, v, false, an.bAqua and (nMode | nSwim) or nMode, nCost) end)
      end
      if M.bRun then pcall(function() N:SetDesiredLocomotionState(an.vis, d > (M.nRunDist or 2) and "Fast" or "Normal") end) end
      local e = M.tErr[g] or { n = 0, sum = 0, max = 0, last = 0, sSpecies = an.sSpecies }
      e.n, e.sum, e.max, e.last = e.n + 1, e.sum + d, math.max(e.max, d), d
      M.tErr[g] = e
      r[#r + 1] = g:sub(1, 8) .. "=" .. string.format("%.2f", d) .. (ok and "" or "!" .. tostring(err):sub(-40))
    else r[#r + 1] = g:sub(1, 8) .. "=unknown" end
    ::next::
  end
  return "OK|APOS|" .. table.concat(r, ";")
end
-- Direct link between two games: the host's ANIM frame is applied as it arrives; errors are kept in M.tErr.
M.tErr = {}
-- the first seconds of a session are the end of a load: the animals are left alone until the game has settled
local nAnimFrom = api.time.GetTotalTimeUnscaled() + 4
MPZ.Coop.H.ANIM = function(a)
  if api.time.GetTotalTimeUnscaled() < nAnimFrom then return "OK|ANIM" end
  if a[4] and MPZ.Drift and MPZ.Drift.HostOut then
    local ok, err = pcall(MPZ.Drift.HostOut, a[4], a[3])
    if not ok and M.sErrOut ~= err then M.sErrOut = err MPZ.log("ANIM escaped animals: " .. tostring(err)) end
  end
  MPZ.Coop.H.APOS({ "APOS", a[3] })
  return "OK|ANIM"
end
M.Reset = function() M.tErr = {} end
M.Stats = function()
  local r = {}
  for g, e in pairs(M.tErr) do
    r[#r + 1] = string.format("%s %s n=%d mean=%.2f max=%.2f last=%.2f", g:sub(1, 8), tostring(e.sSpecies), e.n, e.sum / e.n, e.max, e.last)
  end
  table.sort(r)
  return table.concat(r, " | ")
end
local n = 0 for _ in pairs(M.tByGuid) do n = n + 1 end
return "anim ready, animals=" .. n .. " mode=" .. tostring(nMode) .. " swim=" .. tostring(nSwim)
