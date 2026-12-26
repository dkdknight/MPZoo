-- Starts a logged co-op play session on the loaded zoo. MPZ.sCoopPeer = host ip on the guest, nil on the host.
-- Everything goes to dev/out.log: SESSION markers, COOP send/recv/reply/commit lines, and a STATE line every 30 s.
local base = MPZ.sBase
if not MPZ.dump then
  local function dump(v, d) d = d or 0 if type(v) ~= "table" then return tostring(v) end if d > 3 then return "{..}" end
    local r = {} for k, x in pairs(v) do r[#r + 1] = tostring(k) .. "=" .. dump(x, d + 1) end table.sort(r) return "{" .. table.concat(r, ", ") .. "}" end
  MPZ.dump = dump
end
local W = api.world.GetWorldAPIs()
local A = W.animals
-- test benches only: keeps the few animals of the test zoo alive over long runs
if MPZ.bTestSafe then pcall(function() A:SetDisableDeath(true) A:SetDisableAgeDeath(true) A:SetDisableAnimalWelfare(true) A:SetEnableEscapes(false) end) end
local bLink = MPZ.Link ~= nil and MPZ.Link.sRole ~= nil
if MPZ.SessionStop then pcall(MPZ.SessionStop) end
if MPZ.Coop and not bLink then pcall(MPZ.Coop.N.close) end
local sRole = MPZ.sCoopPeer and ("guest of " .. MPZ.sCoopPeer) or "host"
MPZ.log("SESSION start role=" .. sRole .. " version=" .. tostring(dofile(base .. "version.lua")) .. " park=" .. tostring(W.park:GetParkName()))
local r1 = dofile(base .. "coop.lua")
local r2 = dofile(base .. "anim.lua")
MPZ.Anim.bRun = true
local okS, r3 = pcall(dofile, base .. "speed.lua")
MPZ.log("SESSION speed module -> " .. tostring(okS) .. " " .. tostring(r3))
MPZ.nSess = (MPZ.nSess or 0) + 1
local nSess = MPZ.nSess
local function state()
  local nParts, nSum, P = 0, 0, W.placement
  for id = 1, 20000 do
    local s = P:GetPartResourceName(id)
    if s then nParts = nParts + 1 for i = 1, #s do nSum = (nSum + s:byte(i) * i) % 1000000007 end end
  end
  local nAn = 0
  for _, h in ipairs(W.habitat:GetHabitats()) do nAn = nAn + #(W.habitat:GetAnimalsInHabitat(h) or {}) end
  local c = MPZ.Coop.tStats
  -- (the game's own list of animals beside those in the habitats: the two differ while one is carried, and it tells if one is missing from its screens)
  local nList, nWay = -1, 0
  pcall(function() local n = 0 for _ in pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat)) do n = n + 1 end nList = n end)
  if MPZ.Link and MPZ.Link.OnTheirWay then nWay = MPZ.Link.OnTheirWay() end
  return string.format("STATE cash=%s guests=%s animals=%d listed=%d on_their_way=%d parts=%d namesum=%d tod=%.2f sent=%d recv=%d ok=%d refused=%d error=%d",
    tostring(W.money:GetCash()), tostring(W.guests:GetNumGuests()), nAn, nList, nWay, nParts, nSum, tonumber(tostring(W.park:GetTimeOfDay())) or -1,
    c.nSent, c.nRecv, c.nOk, c.nRefused, c.nError)
end
MPZ.SessionState = state
-- which animals the game holds for each habitat (what its window lists), written when it changes; then each animal that is not in the list
-- of the habitat it belongs to, or that stands in another one
local sWho
local function who()
  local r, tIn = {}, {}
  local function name(h) return h and h ~= 0 and tostring(api.ui2.GetEntityName(h)) or "none" end
  for _, h in ipairs(W.habitat:GetHabitats()) do
    local t, l = {}, {}
    for _, e in ipairs(W.habitat:GetAnimalsInHabitat(h) or {}) do tIn[e] = h local s = tostring(W.animals:GetSpecies(e)) t[s] = (t[s] or 0) + 1 end
    for s, n in pairs(t) do l[#l + 1] = n .. " " .. s end
    table.sort(l)
    if #l > 0 then r[#r + 1] = tostring(api.ui2.GetEntityName(h)) .. ": " .. table.concat(l, ", ") end
  end
  table.sort(r)
  pcall(function()
    local H = W.animalsDataHelpers
    for _, e in pairs(H:GetAllAnimalEntities(H.AnimalListType_Habitat)) do
      local hOwn, hAt = W.animals:GetAssignedHabitatEntityID(e), nil
      pcall(function() hAt = W.habitat:GetHabitatContainingPoint(W.transform:GetTransform(e):GetPosition(), true, 0.01) end)
      if tIn[e] ~= hOwn or (hAt and hAt ~= 0 and hAt ~= hOwn) then
        r[#r + 1] = "ODD " .. tostring(W.animals:GetSpecies(e)) .. " " .. tostring(W.animals:EntityIDToAnimalGUID(e)):sub(1, 8) .. " belongs to " .. name(hOwn) .. ", listed in " .. name(tIn[e]) .. ", stands in " .. name(hAt)
      end
    end
  end)
  local s = table.concat(r, "; ")
  if s ~= sWho then sWho = s MPZ.log("ANIMALS " .. s) end
end
MPZ.tTasks = MPZ.tTasks or {}
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local tNext = 0
  while MPZ.nSess == nSess do
    local t = api.time.GetTotalTime()
    if t >= tNext then
      tNext = t + 30
      local ok, s = pcall(state)
      MPZ.log(ok and s or ("STATE error " .. tostring(s)))
      pcall(who)
    end
    if api.task.YieldFrame() then return end
  end
end)
if not MPZ.sCoopPeer then MPZ.Anim.Start(20) end
local okS, rS = pcall(dofile, base .. "simsync.lua")
MPZ.log("SESSION simsync module -> " .. tostring(okS) .. " " .. tostring(rS))
local okT, rT = pcall(dofile, base .. "staffsync.lua")
MPZ.log("SESSION staffsync module -> " .. tostring(okT) .. " " .. tostring(rT))
local okR, rR = pcall(dofile, base .. "ratingsync.lua")
MPZ.log("SESSION ratingsync module -> " .. tostring(okR) .. " " .. tostring(rR))
local okA, rA = pcall(dofile, base .. "animalsync.lua")
MPZ.log("SESSION animalsync module -> " .. tostring(okA) .. " " .. tostring(rA))
local okE, rE = pcall(dofile, base .. "setsync.lua")
MPZ.log("SESSION setsync module -> " .. tostring(okE) .. " " .. tostring(rE))
local okZ, rZ = pcall(dofile, base .. "zonesync.lua")   -- after staffsync and setsync, whose names it uses
MPZ.log("SESSION zonesync module -> " .. tostring(okZ) .. " " .. tostring(rZ))
local okV, rV = pcall(dofile, base .. "toursync.lua")   -- after setsync, whose places it uses
MPZ.log("SESSION toursync module -> " .. tostring(okV) .. " " .. tostring(rV))
local okG, rG = pcall(dofile, base .. "gamesync.lua")
MPZ.log("SESSION gamesync module -> " .. tostring(okG) .. " " .. tostring(rG))
local okH, rH = pcall(dofile, base .. "healthsync.lua")
MPZ.log("SESSION healthsync module -> " .. tostring(okH) .. " " .. tostring(rH))
local okF, rF = pcall(dofile, base .. "fencesync.lua")
MPZ.log("SESSION fencesync module -> " .. tostring(okF) .. " " .. tostring(rF))
local okK, rK = pcall(dofile, base .. "skysync.lua")
MPZ.log("SESSION skysync module -> " .. tostring(okK) .. " " .. tostring(rK))
local okE, rE = pcall(dofile, base .. "exhibit.lua")   -- before driftsync, which compares with it
MPZ.log("SESSION exhibit module -> " .. tostring(okE) .. " " .. tostring(rE))
local okD, rD = pcall(dofile, base .. "driftsync.lua")
MPZ.log("SESSION driftsync module -> " .. tostring(okD) .. " " .. tostring(rD))
local okN, rN = pcall(dofile, base .. "gene.lua")
MPZ.log("SESSION gene module -> " .. tostring(okN) .. " " .. tostring(rN))
local okC, rC = pcall(dofile, base .. "careersync.lua")
MPZ.log("SESSION careersync module -> " .. tostring(okC) .. " " .. tostring(rC))
-- Stops everything this file started. Called before the zoo is unloaded (link.lua) and before a restart:
-- the modules hold objects of the current world and must not outlive it.
MPZ.SessionStop = function()
  MPZ.nSess = (MPZ.nSess or 0) + 1
  local function stop(sName, t, sFn) if t and t[sFn] then local ok, err = pcall(t[sFn]) if not ok then MPZ.log("SESSION stop " .. sName .. " error " .. tostring(err)) end end end
  stop("careersync", MPZ.Career, "Uninstall") stop("gene", MPZ.Gene, "Uninstall") stop("driftsync", MPZ.Drift, "Uninstall") stop("exhibit", MPZ.Exhibit, "Uninstall") stop("healthsync", MPZ.HealthSync, "Uninstall") stop("skysync", MPZ.SkySync, "Uninstall") stop("fencesync", MPZ.FenceSync, "Uninstall") stop("gamesync", MPZ.GameSync, "Uninstall") stop("toursync", MPZ.TourSync, "Uninstall") stop("zonesync", MPZ.ZoneSync, "Uninstall") stop("setsync", MPZ.SetSync, "Uninstall") stop("animalsync", MPZ.AnimalSync, "Uninstall") stop("ratingsync", MPZ.RatingSync, "Uninstall")
  stop("staffsync", MPZ.StaffSync, "Uninstall") stop("simsync", MPZ.SimSync, "Stop")
  if MPZ.Anim then MPZ.Anim.bSend = false MPZ.Anim.nGen = (MPZ.Anim.nGen or 0) + 1 end
  if MPZ.Speed then MPZ.Speed.nGen = (MPZ.Speed.nGen or 0) + 1 MPZ.Speed.hud = nil end
  stop("coop", MPZ.Coop, "Uninstall")
  MPZ.SessionStop = nil
  MPZ.log("SESSION stopped")
end
MPZ.bSession = true
return "session started as " .. sRole .. " | " .. tostring(r1) .. " | " .. tostring(r2)
