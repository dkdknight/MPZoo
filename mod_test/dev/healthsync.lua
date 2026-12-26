-- Diseases of the animals: only the host's game makes an animal ill; the guests' animals follow.
--   HEALTH|animal guid=disease=0/1;...       every animal that is ill, and whether the vet found out which disease; when it changes, and every 30 s
-- Each game has its own vets. An animal cured here stays so, even while the host's vet is still on the way.
-- What the functions do was seen in the game (22/12/2026): SetAnimalInfected(entity, id) makes ill, ToggleInfection(entity, id) on an ill animal cures.
if MPZ.HealthSync and MPZ.HealthSync.Uninstall then pcall(MPZ.HealthSync.Uninstall) end
local W = api.world.GetWorldAPIs()
local A = W.animals
-- (an animal made here in place of the host's goes by the host's GUID, driftsync.lua)
local function guidOf(id) local g = A:EntityIDToAnimalGUID(id) return g ~= nil and MPZ.tTwin and MPZ.tTwin[tostring(g)] or g end
local M = { nSent = 0, nRecv = 0, nIll = 0, nCured = 0 }
MPZ.HealthSync = M
MPZ.nHealthGen = (MPZ.nHealthGen or 0) + 1
local nGen = MPZ.nHealthGen
local function L(s) MPZ.log("HEALTH " .. tostring(s)) end
local function animals()   -- those alive in a habitat, by guid
  local t = {}
  for _, h in ipairs(W.habitat:GetHabitats() or {}) do
    for _, e in ipairs(W.habitat:GetAnimalsInHabitat(h) or {}) do if A:IsAlive(e) then t[tostring(guidOf(e))] = e end end
  end
  return t
end
local function ill(e) if not A:IsAnimalInfected(e) then return nil end return tostring(A:GetAnimalDisease(e) or "") end
M.Frame = function()
  local r = {}
  for g, e in pairs(animals()) do local s = ill(e) if s and s ~= "" then r[#r + 1] = g .. "=" .. s .. "=" .. (A:IsAnimalDiseaseIdentified(e) and "1" or "0") end end
  table.sort(r)
  return table.concat(r, ";")
end
local function idOf(e, sDisease) for n, s in pairs(A:GetDiseasesForSpecies(A:GetSpecies(e)) or {}) do if tostring(s) == sDisease then return n end end end
local tDone = {}   -- guid -> disease given here because of the host: not given again when it was cured here
local tOdd = {}    -- ill here only: cured when the next message still says so
MPZ.Coop.H.HEALTH = function(a)
  if not MPZ.sCoopPeer then return "REFUSED|HEALTH|host" end
  M.nRecv = M.nRecv + 1
  local tHost, tHere, tOdd2 = {}, animals(), {}
  for g, s, b in (a[2] or ""):gmatch("([^=;]+)=([^=;]+)=([01])") do tHost[g] = { s = s, b = b == "1" } end
  for g in pairs(tDone) do if not tHost[g] or tHost[g].s ~= tDone[g] then tDone[g] = nil end end
  for g, x in pairs(tHost) do
    local e = tHere[g]
    if e then
      local s = ill(e)
      if s == nil and tDone[g] ~= x.s then
        local n = idOf(e, x.s)
        if n ~= nil then A:SetAnimalInfected(e, n) M.nIll = M.nIll + 1 end
        tDone[g] = x.s
      elseif s == x.s then tDone[g] = x.s end
      if x.b and ill(e) == x.s and not A:IsAnimalDiseaseIdentified(e) then A:SetAnimalDiseaseIdentified(e) end
    end
  end
  for g, e in pairs(tHere) do
    local s = ill(e)
    if s and (not tHost[g] or tHost[g].s ~= s) then
      if tOdd[g] then local n = idOf(e, s) if n ~= nil then A:ToggleInfection(e, n) M.nCured = M.nCured + 1 end else tOdd2[g] = true end
    end
  end
  tOdd = tOdd2
  return "OK|HEALTH"
end
MPZ.tTasks = MPZ.tTasks or {}
if not MPZ.sCoopPeer then
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    local tNext, tFull, sLast = 0, 0, nil
    while MPZ.nHealthGen == nGen do
      local t = api.time.GetTotalTimeUnscaled()
      if t >= tNext and not MPZ.bFrozen then
        tNext = t + 5
        local ok, s = pcall(M.Frame)
        if not ok then if M.sErr ~= s then M.sErr = s L("error " .. tostring(s)) end
        elseif s ~= sLast or t >= tFull then sLast, tFull = s, t + 30 M.nSent = M.nSent + 1 MPZ.Coop.N.send("HEALTH|" .. s) end
      end
      if api.task.YieldFrame() then return end
    end
  end)
end
M.Uninstall = function() MPZ.nHealthGen = MPZ.nHealthGen + 1 MPZ.Coop.H.HEALTH = nil end
return "healthsync ready"
