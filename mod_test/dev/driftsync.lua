-- Watches that the two zoos stay the same, and asks for a full synchronisation (link.lua) when they do not.
-- Every 5 s each game works out a short summary of what must be identical: the placed parts (count and a sum of their
-- names), the animals (their GUIDs), the staff (key and job), the work zones (names). The host sends its own every 10 s as
--   DRIFT|parts|animals|staff|zones
-- and the guest compares. A difference seen once means nothing (an action may be on its way, and the two summaries are
-- not taken at the same instant); the same difference three times in a row (30 s) with neither side changing meanwhile
-- is a real one (while players build, the summaries keep changing and nothing is concluded): the guest then asks the host for its zoo again (RESYNC|ASK), at most once every
-- 2 minutes and 4 times per half hour (a difference that comes back each time is a bug to report, not to loop on).
-- Where things stand is compared too, once nobody has built for a while:
--   WHERE|...  a sum for each of 32 heaps of parts and fences, by name and place. A heap that differs is asked for (WHEREQ) and looked at
--              piece by piece (WHEREA), with a tolerance: a sum alone would call two zoos different for a rounding.
--   SAMEQ|...  a picture of the paths and the ground around the places that were built on (coop.lua answers it).
-- Animals: only the host's game decides births and deaths. The guest's game has mating and death switched off, and
-- when the animal lists differ it asks for the host's list (DRIFTQ -> DRIFTA|guid,guid...): animals the host no longer
-- has (death, escape ended...) are removed here at once; an animal the guest does not have (birth, purchase) cannot be
-- made with the same identity, so it comes with the host's zoo (full synchronisation, no limit per half hour for these).
if MPZ.Drift and MPZ.Drift.Uninstall then pcall(MPZ.Drift.Uninstall) end
local W = api.world.GetWorldAPIs()
local P, A = W.placement, W.animals
-- (an animal made here in place of the host's goes by the host's GUID, driftsync.lua)
local function guidOf(id) local g = A:EntityIDToAnimalGUID(id) return g ~= nil and MPZ.tTwin and MPZ.tTwin[tostring(g)] or g end
local M = { nSent = 0, nRecv = 0, nDiff = 0, nAsked = 0, tMine = nil, tBad = { parts = 0, animals = 0, staff = 0, zones = 0 }, tAsk = {}, sLast = "", tSeenHost = {}, tSeenMine = {} }
if MPZ.Drift then M.tExAsk = MPZ.Drift.tExAsk M.tOutAsk = MPZ.Drift.tOutAsk M.tAsk = MPZ.Drift.tAsk or {} M.nAsked = MPZ.Drift.nAsked or 0 M.tSaid = MPZ.Drift.tSaid end   -- the limit outlives a session restart
MPZ.Drift = M
MPZ.nDriftGen = (MPZ.nDriftGen or 0) + 1
local nGen = MPZ.nDriftGen
M.bAuto = MPZ.bDriftAuto ~= false
M.nMaxPart = 30000
local function L(s) MPZ.log("DRIFT " .. tostring(s)) end
local function hash(s) local h = 0 for i = 1, #s do h = (h * 31 + s:byte(i)) % 1000000007 end return h end
-- parts: spread over several frames, 4000 ids per frame, up to 8000 ids past the last part found. The names are summed
-- without their rank: the ids, and so the order, are not the same in the two games.
-- Only what stands in the zoo counts: a part in a player's hand, one taken away that the game still knows, and the group of a building (it has a name
-- and no place) are in one game and not in the other. They made a difference no load could cure, and a guest loaded the zoo half a minute
-- after each time building stopped (26/12/2026: 20 to 27 parts of that kind in the host's game).
local function stands(id)
  if P.HasCommittedData then local ok, b = pcall(P.HasCommittedData, P, id) if ok and b == false then return false end end
  local ok, p = pcall(function() local e = W.scenery_puppets:PlacementIDToEntityID(id) return e and W.transform:CalculateWorldPosition(e) end)
  return ok and p and true or false
end
local function partsNoOrder(Y)
  local n, sum, id, last, tN = 0, 0, 1, 0, {}
  while id <= M.nMaxPart and id <= last + 8000 do
    local nLook = 0
    for _ = 1, MPZ.nDriftStep or 4000 do
      local x = P:GetPartResourceName(id)
      if x then
        last = id nLook = nLook + 1
        if stands(id) then n = n + 1 sum = (sum + hash(x)) % 1000000007 tN[x] = (tN[x] or 0) + 1 end
      end
      id = id + 1
      if nLook >= 400 then break end
    end
    if Y() then return nil end
  end
  M.tNames = tN
  return n .. "/" .. sum
end
-- the dead animals of this game, by GUID. A game may keep a dead animal among its animals for a while (seen in a guest's
-- game, 23/12/2026): the lists below are those of the living ones.
local function deadSet()
  local d = {}
  local ok, t = pcall(A.GetDeadAnimalGUIDsForUI, A, nil, true, {})
  if ok and type(t) == "table" then for _, g in pairs(t) do g = tostring(g) d[MPZ.tTwin and MPZ.tTwin[g] or g] = true end end
  return d
end
local function animals()
  local r, d = {}, deadSet()
  for _, id in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do local g = tostring(guidOf(id)) if not d[g] then r[#r + 1] = g end end
  table.sort(r)
  return #r .. "/" .. hash(table.concat(r, ","))
end
-- the animals of the exhibits (a birth or a death there is the host's alone: the guest's game is told not to decide any)
-- WRITTEN WITHOUT THE GAME (22/12/2026)
local function exhibits()
  if MPZ.Exhibit and not MPZ.bNoExhibitTwins then return MPZ.Exhibit.Summary(hash) end   -- (by name since they are put right one by one, exhibit.lua)
  -- counted by species (the game's own count for each exhibit): an animal added during the game may not carry the same id in
  -- every game, and the exhibits have no order
  local t, n = {}, 0
  for _, e in pairs(W.facilities:GetAllExhibitEntityIDs() or {}) do
    for k, v in pairs(W.exhibits:GetSpeciesCountsInExhibit(e) or {}) do
      local sp, c = tostring(k), tonumber(v)
      if type(v) == "table" then sp, c = tostring(v.sSpecies or v.species or k), tonumber(v.nCount or v.count or 1) end
      t[sp] = (t[sp] or 0) + (c or 1) n = n + (c or 1)
    end
  end
  local r = {}
  for sp, c in pairs(t) do r[#r + 1] = sp .. "=" .. c end
  table.sort(r)
  return n .. "/" .. hash(table.concat(r, ","))
end
local function staff()
  if not (MPZ.StaffSync and MPZ.StaffSync.Roster) then return "-" end
  local r = {}
  -- (who was fired walks out of each zoo in its own time)
  for s in MPZ.StaffSync.Roster():gmatch("[^;]+") do if not s:find(":fired=true", 1, true) then r[#r + 1] = (s:match("^([^:]*:[^:]*)") or s) end end
  table.sort(r)
  return #r .. "/" .. hash(table.concat(r, ";"))
end
local function compute(Y)
  local t = {}
  t.parts = partsNoOrder(Y)
  if not t.parts then return nil end
  local ok, a = pcall(animals) t.animals = ok and a or "?"
  local ok2, s = pcall(staff) t.staff = ok2 and s or "?"
  t.zones = "-"
  if MPZ.ZoneSync and MPZ.ZoneSync.Summary then local ok3, z = pcall(MPZ.ZoneSync.Summary) t.zones = ok3 and z or "?" end
  local ok4, x = pcall(exhibits) t.exhibits = ok4 and x or "?"
  t.nTime = api.time.GetTotalTimeUnscaled()
  return t
end
-- What changed the parts here since the session began: the actions this game sent (and, on the host, those it applied for a
-- guest), and the times its own summary of the parts was found changed. Two comparisons 10 s apart that show the same two
-- summaries do not tell that nothing happened in between: place, undo, redo, undo at one action every 5 s gave the same
-- difference three times in a row while the zoos agreed after each action, and the guest loaded the zoo again for nothing
-- (tests of 23/12/2026).
local function activity()
  local s = MPZ.Coop.tStats or {}
  return (M.nChg or 0) + (s.nSent or 0) + (MPZ.sCoopPeer and 0 or (s.nRecv or 0))   -- (a guest's count of received messages moves all the time)
end
M.Read = function() local t = M.tMine if not t then return "nothing yet" end return t.parts .. "|" .. t.animals .. "|" .. t.staff .. "|" .. t.zones .. "|" .. tostring(t.exhibits or "-") end
M.State = function()
  return string.format("drift sent=%d recv=%d diff=%d asked=%d auto=%s bad=%d/%d/%d/%d last=%s mine=%s", M.nSent, M.nRecv, M.nDiff, M.nAsked, tostring(M.bAuto),
    M.tBad.parts, M.tBad.animals, M.tBad.staff, M.tBad.zones, M.sLast, M.Read())
end
local function ask(sWhy)
  local now = api.time.GetTotalTimeUnscaled()
  local t = {}
  for _, x in ipairs(M.tAsk) do if now - x < 1800 then t[#t + 1] = x end end
  M.tAsk = t
  -- (animals: births follow one another in a big zoo, and each made every guest load it again after 45 s; now less and less often)
  if #t > 0 and now - t[#t] < (sWhy:find("^animals") and (({ 45, 180, 420 })[#t] or 600) or 120) then return end
  if #t >= 4 and not sWhy:find("^animals") then if not M.bGaveUp then M.bGaveUp = true L("NOT ASKED: 4 synchronisations in half an hour already, the difference keeps coming back: " .. sWhy) end return end
  M.bGaveUp = false
  t[#t + 1] = now
  M.nAsked = M.nAsked + 1
  L("the zoos differ (" .. sWhy .. ")")
  -- (not while this guest's animals from the hub wait to be shared: the host's zoo would erase them)
  local K = MPZ.Link
  if K and K.sRole == "guest" and not K.tArrivalWait and not K.bHandoffPending and not K.sHandoff and not K.tShareAt and not K.tGive then K.Auto(sWhy) end
end
-- New animals of the host's are no reason to stop a player's game for forty seconds, and one load in four of a guest ended on the desktop
-- (26/12/2026): the player is told, and loads when it suits them. Everything else goes on being shared meanwhile.
local function offer(sFr, sEn, sKey)
  local now = api.time.GetTotalTimeUnscaled()
  M.tSaid = M.tSaid or {}
  local x = M.tSaid[1]
  if x and x.sKey == sKey and now - x.t < 600 then return end
  M.tSaid[1] = { sKey = sKey, t = now }
  L("told, not loaded: " .. sEn)
  if MPZ.Lobby and MPZ.Lobby.Announce then
    pcall(MPZ.Lobby.Announce, sFr .. " Pour les voir, cliquez sur Resynchroniser dans le panneau MPZoo quand cela vous arrange (un chargement).", sEn .. " To see them, click Resynchronise in the MPZoo panel when it suits you (one load).", true)
  end
end
MPZ.Coop.H.DRIFT = function(a)
  M.nRecv = M.nRecv + 1
  local mine = M.tMine
  if not mine then return "OK|DRIFT" end
  local tHost, tWhy = { parts = a[2], animals = a[3], staff = a[4], zones = a[5] or "-", exhibits = a[6] or "-" }, {}
  -- (once after each load: two employees whose names were exchanged make the same summary, and the wrong one would be dismissed)
  if not M.bStaffSeen then M.bStaffSeen = true MPZ.Coop.N.send("STAFFQ") end
  local sActHost, nActMine = a[7], activity()   -- (a host of an older version sends none: as before)
  local bQuiet = sActHost == M.sSeenActHost and nActMine == M.nSeenActMine
  M.sSeenActHost, M.nSeenActMine = sActHost, nActMine
  for _, k in ipairs({ "parts", "animals", "staff", "zones", "exhibits" }) do
    local bStill = tHost[k] == M.tSeenHost[k] and mine[k] == M.tSeenMine[k]   -- neither side changed since the last comparison
    if k == "parts" and not bQuiet then bStill = false end                    -- ... nor in between
    M.tSeenHost[k], M.tSeenMine[k] = tHost[k], mine[k]
    if tHost[k] ~= mine[k] and tHost[k] ~= "?" and mine[k] ~= "?" and tHost[k] ~= "-" and mine[k] ~= "-" then
      M.tBad[k] = bStill and ((M.tBad[k] or 0) + 1) or 1
      M.nDiff = M.nDiff + 1
      if k == "animals" and M.tBad[k] % 6 == 2 then MPZ.Coop.N.send("DRIFTQ") end
      -- (the staff is put right one by one, staffsync.lua: never a reason to load the zoo)
      if k == "staff" and M.tBad[k] % 6 == 2 then L("the staff differs: host " .. tostring(tHost[k]) .. " here " .. tostring(mine[k]) .. ", its list is asked for") MPZ.Coop.N.send("STAFFQ") end
      -- (so are the animals of the exhibits, exhibit.lua: only what lasts two minutes is told, and never while this player's own are being shared)
      local bEx = k == "exhibits" and MPZ.Exhibit and not MPZ.bNoExhibitTwins
      if bEx and M.Sharing() then M.tBad[k] = 0 end
      if bEx and M.tBad[k] % 6 == 2 then L("the exhibits differ: host " .. tostring(tHost[k]) .. " here " .. tostring(mine[k]) .. ", the host's animals are asked for") MPZ.Coop.N.send("EXQ") end
      if k == "parts" and M.tBad[k] == 2 then MPZ.Coop.N.send("PARTSQ") end   -- (which ones: for the log)
      -- (the same parts again after a load: another load cannot cure it, and the player is not told to try)
      local bAgain = k == "parts" and M.sPartsOdd and (M.sPartsOdd == "" or M.sPartsOdd == MPZ.sPartsTold)
      if bAgain and M.tBad[k] == (MPZ.bNoPartFix and 3 or 18) then L("the parts differ as before, a load does not cure it: " .. M.sPartsOdd) end
      -- (they are put right piece by piece meanwhile, WHEREF: only what lasts longer is told)
      if k == "parts" and not MPZ.bNoPartFix and M.tBad[k] >= 3 and M.tBad[k] < 18 then bAgain = true end
      if k == "parts" and M.tBad[k] == (MPZ.bNoPartFix and 3 or 18) and not bAgain and M.bAuto then MPZ.sPartsTold = M.sPartsOdd end
      if M.tBad[k] >= (bEx and 12 or 3) and not bAgain and k ~= "staff" and (k ~= "animals" or MPZ.bLoadForAnimals) then tWhy[#tWhy + 1] = k .. " host " .. tostring(tHost[k]) .. " here " .. tostring(mine[k]) end
    else M.tBad[k] = 0 end
  end
  if #tWhy > 0 then
    M.sLast = table.concat(tWhy, ", ")
    -- the animals of the exhibits alone (a birth, a death in the host's game): the host's zoo is asked for at most every ten
    -- minutes, apart from the limit on real differences. Species of the exhibits breed by litters.
    if #tWhy == 1 and M.sLast:find("^exhibits") and not MPZ.bLoadForAnimals then
      offer("Des animaux des vivariums de l'hôte ne sont pas encore dans votre jeu.", "Some of the host's exhibit animals are not in your game yet.", "exhibits")
    elseif #tWhy == 1 and M.sLast:find("^exhibits") then
      local now = api.time.GetTotalTimeUnscaled()
      if M.bAuto and now - (M.tExAsk or -1e9) >= (MPZ.nExhibitAskEvery or 600) then
        M.tExAsk = now
        M.nAsked = M.nAsked + 1
        L("the exhibits differ (" .. M.sLast .. "), asking the host for its zoo")
        local K = MPZ.Link
        if K and K.sRole == "guest" and not K.tArrivalWait and not K.bHandoffPending and not K.sHandoff and not K.tShareAt and not K.tGive then K.Resync() end
      end
    elseif M.bAuto then ask(M.sLast) end
  end
  return "OK|DRIFT"
end
-- how many of each part stand in the host's zoo:  PARTSQ -> PARTSA|name=n;...   What differs is named in the log of the guest and of the host.
MPZ.Coop.H.PARTSQ = function()
  local r = {}
  for s, n in pairs(M.tNames or {}) do r[#r + 1] = s .. "=" .. n end
  table.sort(r)
  return "PARTSA|" .. table.concat(r, ";")
end
MPZ.Coop.H.PARTSA = function(a)
  local t, r = {}, {}
  for s, n in pairs(M.tNames or {}) do t[s] = -n end
  for s, n in tostring(a[2] or ""):gmatch("([^=;]+)=(%d+)") do t[s] = (t[s] or 0) + tonumber(n) end
  for s, n in pairs(t) do if n ~= 0 then r[#r + 1] = s .. (n > 0 and " missing here " or " only here ") .. math.abs(n) end end
  table.sort(r)
  M.sPartsOdd = table.concat(r, ", ", 1, math.min(12, #r))
  L("parts that differ from the host's: " .. (#r == 0 and "none any more" or M.sPartsOdd))
  return "OK|PARTSA|" .. #r .. "|" .. M.sPartsOdd
end
local function guids()
  local t, d = {}, deadSet()
  for _, id in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do local g = tostring(guidOf(id)) if not d[g] then t[g] = id end end
  return t
end
MPZ.Coop.H.DRIFTQ = function()
  local r = {}
  for g in pairs(guids()) do r[#r + 1] = g end
  -- the host's dead animals too: a guest's game makes its own copy die (it stays in its list of dead animals, for a memorial)
  local d = {}
  for g in pairs(deadSet()) do d[#d + 1] = g end
  -- (w: animals are still on their way to a habitat here)
  local K, bWay = MPZ.Link, false
  pcall(function() bWay = K.tArrivalWait ~= nil or next(K.tTook or {}) ~= nil or K.OnTheirWay() > 0 end)
  return "DRIFTA|" .. table.concat(r, ",") .. "|" .. table.concat(d, ",") .. (bWay and "|w" or "")
end
-- this player's new animals (hub) are not in the host's zoo yet: neither removed here, nor a reason to ask for the host's zoo
local function sharing() local K = MPZ.Link return K and K.sRole == "guest" and (K.tArrivalWait or K.bHandoffPending or K.sHandoff or K.tShareAt or K.tGive) and true or false end
M.Sharing = sharing
-- ---- the host's new animals, without a load
--   TWINQ|guid,guid...  ->  TWINA|guid~habitat~gender~adult~species~x,y,z~colour~pattern~name;...   (those in no crate, in a habitat)
-- The game offers no way to give an animal its GUID, its genes or its age (tried in the real game, 26/12/2026: 997 names of functions). So the guest makes
-- one of the same species and sex in the same place, with the same name and colours, and MPZ.tTwin keeps under which GUID the host knows it. It
-- goes by that one in every message. Its genes and its age come right with the next load. Births, deaths and sales stay the host's word, so the
-- twin's own values decide nothing. link.lua goes by the real GUIDs: a zoo with twins never takes the place of the host's.
MPZ.tTwin = MPZ.tTwin or {}   -- GUID here -> GUID at the host
MPZ.IsTwin = function(gHost) for _, g in pairs(MPZ.tTwin) do if g == gHost then return true end end return false end
M.tTwinTry = {}
M.AskTwins = function(tHost, mine, bWay)   -- -> how many of them can't be made here
  local r, nNot = {}, 0
  for g in pairs(tHost) do
    if not mine[g] then
      if (M.tTwinTry[g] or 0) >= 6 then nNot = nNot + 1
      elseif #r < 5 then M.tTwinTry[g] = (M.tTwinTry[g] or 0) + (bWay and 0 or 1) r[#r + 1] = g end   -- (one still in its crate at the host: no try lost)
    end
  end
  if #r > 0 then MPZ.Coop.N.send("TWINQ|" .. table.concat(r, ",")) M.tBad.animals = 0 end
  return nNot
end
-- One animal of this zoo as TWINA and NEWA tell it; nil: not in a habitat, or still in its crate.
-- (only what the game lists right now: asking it about an animal that is gone stops it)
local function describe(e, g)
  local ok, s = pcall(function()
    if not e or not A:IsAlive(e) or A:IsAnimalBoxed(e) or A:IsEscaped(e) then return nil end
    local h = A:GetAssignedHabitatEntityID(e)
    local bIn = false
    for _, x in pairs(h and W.habitat:GetAnimalsInHabitat(h) or {}) do if x == e then bIn = true break end end
    local sKey = bIn and MPZ.SetSync and MPZ.SetSync.Key(h)
    local p = W.transform:CalculateWorldPosition(A:GetAnimalVisual(e))
    if not sKey or not p or math.abs(p:GetX()) + math.abs(p:GetZ()) <= 1 then return nil end
    local function n(v) return string.format("%.9g", type(v) == "number" and v or tonumber(tostring(v)) or 0) end   -- (as text the game rounds it)
    return table.concat({ g, sKey, n(A:GetGender(e)), A:GetAgeStatus(e) == 0 and "0" or "1", tostring(A:GetSpecies(e)), string.format("%.3f,%.3f,%.3f", p:GetX(), p:GetY(), p:GetZ()),
      n(A:GetAppearanceColourValue(e)), n(A:GetAppearancePatternValue(e)), (tostring(A:GetName(e) or ""):gsub("[|~;%c]", " ")) }, "~")
  end)
  if not ok then L("animal " .. g:sub(1, 8) .. " not described: " .. tostring(s)) return nil end
  return s
end
-- Makes one from that description -> its entity, its GUID here; nil when the game does not. Called by a handler (it waits for the game).
local function make(s)
  local g, sKey, sG, sAdult, sSpecies, sPos, sCol, sPat, sName = s:match("^(.-)~(.-)~(.-)~(.-)~(.-)~(.-)~(.-)~(.-)~(.*)$")
  local h = g and MPZ.SetSync and MPZ.SetSync.Find(sKey)
  if not h then return nil end
  local ok, r = pcall(function()
    local x, y, z = sPos:match("([^,]+),([^,]+),([^,]+)")
    local v = require("Vector3"):new(tonumber(x), tonumber(y), tonumber(z))
    return W.facilities:CreateAnimalInHabitatAtTransform(h, math.tointeger(tonumber(sG)), math.tointeger(tonumber(sAdult)), sSpecies, require("TransformQ").FromOrPos(require("Quaternion").Identity, v))
  end)
  local e, tok = nil, nil
  if ok and type(r) == "table" then e, tok = r.nEntityID, r.completionToken end
  if not e then L("animal " .. g:sub(1, 8) .. " (" .. tostring(sSpecies) .. ") could not be made here: " .. tostring(r)) return nil end
  local n = 0
  while tok ~= nil and n < 600 and not api.entity.HaveRequestsCompleted(tok) do n = n + 1 coroutine.yield() end
  local bHere = false
  for _ = 1, 120 do
    for _, x in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do if x == e then bHere = true break end end
    if bHere then break end
    coroutine.yield()
  end
  if not bHere then L("animal " .. g:sub(1, 8) .. " (" .. sSpecies .. ") never came") return nil end
  local gHere = tostring(A:EntityIDToAnimalGUID(e))
  -- (the game keeps the look it rolled in its record of the animal: gene.lua finds it by that one)
  pcall(function() MPZ.tFirstLook = MPZ.tFirstLook or {} MPZ.tFirstLook[gHere] = { A:GetAppearancePatternValue(e), A:GetAppearanceColourValue(e) } end)
  return e, gHere, function()
    local fName = MPZ.SetSync.tPrev and MPZ.SetSync.tPrev["animals:SetName"] or A.SetName
    if sName ~= "" then pcall(fName, A, e, sName) end
    pcall(A.SetAppearanceColourValue, A, e, tonumber(sCol)) pcall(A.SetAppearancePatternValue, A, e, tonumber(sPat))
  end, sSpecies
end
MPZ.Coop.H.TWINQ = function(a)
  if MPZ.sCoopPeer then return "REFUSED|TWINQ|guest" end
  local mine, r = guids(), {}
  for g in (a[2] or ""):gmatch("[^,]+") do
    r[#r + 1] = mine[g] and describe(mine[g], g)
  end
  return "TWINA|" .. table.concat(r, ";")
end
MPZ.Coop.H.TWINA = function(a)
  if not MPZ.sCoopPeer or sharing() then return "OK|TWINA|0" end
  local nMade = 0
  for s in tostring(a[2] or ""):gmatch("[^;]+") do
    local g = s:match("^(.-)~")
    if g and not guids()[g] then
      local e, gHere, fLook, sSpecies = make(s)
      if e then
        nMade = nMade + 1
        MPZ.tTwin[gHere] = g
        M.tTwinTry[g] = nil
        fLook()
        L("animal " .. g:sub(1, 8) .. " of the host's (" .. sSpecies .. ") made here without a load")
      end
    end
  end
  M.tMine = nil   -- worked out again before the next comparison
  return "OK|TWINA|" .. nMade
end
-- ---- a guest's new animals, without a load
--   NEWA|bill~cash~credits|animals as in TWINA   ->   NEWB|bill|guid=guid at the host,guid=,...   ("guid=": the host's game did not make that one)
-- The other way round: the host makes one like each animal a guest brought from the hub and pays what they cost. The guest keeps its own, under the GUID
-- of the host's; the third player gets one like the host's (TWINQ). Before, the guest's whole zoo became everybody's: a load for each other player. The
-- zoo that is kept is the host's, so an animal a guest brings has other genes and another age in it. MPZ.bNoGuestLook = true: the whole zoo, as before.
-- What waits to be given is in MPZ.Link.tGive, which outlives a load: { want = { [guid] = true }, rec = { [guid] = text }, bad = { [guid] = tries }, bills = { ... } }
MPZ.Coop.H.NEWA = function(a)
  local K = MPZ.Link
  if MPZ.sCoopPeer or not K then return "REFUSED|NEWA|guest" end
  K.tGot, K.tPaid = K.tGot or {}, K.tPaid or {}   -- (asked twice when an answer is late: made once, paid once)
  local r = {}
  -- those of the exhibits, all at once
  local X = MPZ.Exhibit
  if X then
    local t = {}
    for s in tostring(a[3] or ""):gmatch("[^;]+") do if X.Is(s) and not K.tGot[s:match("^(.-)~")] then t[#t + 1] = s end end
    for g, h in pairs(X.Make(t)) do K.tGot[g] = h end
  end
  for s in tostring(a[3] or ""):gmatch("[^;]+") do
    local g = s:match("^(.-)~")
    if g and not K.tGot[g] and not (X and X.Is(s)) then
      local e, gHere, fLook, sSpecies = make(s)
      if e then
        K.tGot[g] = gHere
        fLook()
        if MPZ.Gene and MPZ.Gene.Expect then MPZ.Gene.Expect(gHere) end   -- (the genes and the age: gene.lua)
        L("animal " .. g:sub(1, 8) .. " (" .. sSpecies .. ") a guest brought from the hub made here: " .. gHere:sub(1, 8))
      end
    end
    if g then r[#r + 1] = g .. "=" .. (K.tGot[g] or "") end
  end
  local sBill, sCash, sCc = tostring(a[2] or ""):match("^(.-)~(.-)~(.*)$")
  if sBill and sBill ~= "" and not K.tPaid[sBill] then
    K.tPaid[sBill] = true
    local ok, err = pcall(function()
      local m, c, cc = W.money, tonumber(sCash) or 0, tonumber(sCc) or 0
      if c ~= 0 then m:SetCash(m:GetCash() + c) end
      if cc ~= 0 then m:SetConservationCredits(m:GetConservationCredits() + cc) end
    end)
    L("a guest's shopping in the hub: " .. sCash .. " cash, " .. sCc .. " credits -> " .. tostring(ok) .. " " .. tostring(err or ""))
  end
  M.tMine = nil
  return "NEWB|" .. (sBill or "") .. "|" .. table.concat(r, ",")
end
MPZ.Coop.H.NEWB = function(a)
  local K = MPZ.Link
  local G = MPZ.sCoopPeer and K and K.tGive
  if not G then return "OK|NEWB" end
  local bBad = false
  if a[2] ~= "" and G.bills[1] and G.bills[1].id == a[2] then table.remove(G.bills, 1) end
  for g, h in (a[3] or ""):gmatch("([^,=]+)=([^,]*)") do
    if h ~= "" then
      if G.want[g] then L("animal " .. g:sub(1, 8) .. " is in the host's zoo now, as " .. h:sub(1, 8)) end
      G.want[g], G.rec[g], G.bad[g] = nil, nil, nil
      if K.tNew then K.tNew[g] = nil end
      -- (the zoo may have been loaded since: the host's animal is here then)
      local mine, ex = guids(), MPZ.Exhibit and MPZ.Exhibit.List() or {}
      if ex[g] and not ex[h] then
        MPZ.tExTwin[g] = h
        if MPZ.tExKnown then MPZ.tExKnown[h] = true end
      elseif mine[g] and not mine[h] then
        MPZ.tTwin[g] = h
        if MPZ.Gene and MPZ.Gene.Share then MPZ.tReal[g] = true MPZ.Gene.Share(h) end
      end
    elseif G.want[g] then G.bad[g] = (G.bad[g] or 0) + 1 bBad = true end
  end
  G.tNext = bBad and api.time.GetTotalTimeUnscaled() + 10 or 0   -- (what it lacked may be on its way: its exhibit, a resting point)
  M.tMine = nil
  return "OK|NEWB"
end
-- tNew: GUIDs known to be new; tPlaced: all that are in a habitat or an exhibit. -> false: they have to go with the whole zoo
M.Give = function(tNew, tPlaced, nCash, nCc)
  local K = MPZ.Link
  if MPZ.bNoGuestLook or not (K and K.sRole == "guest") then return false end
  local mine, G = guids(), K.tGive or { want = {}, rec = {}, bad = {}, bills = {} }
  local tWant = {}
  local ex = MPZ.Exhibit and not MPZ.bNoExhibitTwins and MPZ.Exhibit.List() or {}
  for g in pairs(tNew or {}) do
    if mine[g] or ex[g] then tWant[g] = true
    elseif tPlaced and tPlaced[g] then L("an exhibit animal among the new ones: the whole zoo is shared") return false end
  end
  for g in pairs(mine) do if K.tBefore and not K.tBefore[g] and not (MPZ.IsTwin and MPZ.IsTwin(g)) then tWant[g] = true end end
  local n = 0
  for g in pairs(tWant) do G.want[g] = true n = n + 1 end
  if (nCash or 0) ~= 0 or (nCc or 0) ~= 0 then
    G.bills[#G.bills + 1] = { id = string.format("%.0f%s", api.time.GetTotalTimeUnscaled() * 1000, (next(tWant) or "x"):sub(1, 8)), c = nCash or 0, cc = nCc or 0 }
  end
  K.tGive = G
  G.tNext = 0
  L(n .. " new animal(s) to tell the host about, one by one")
  return true
end
M.GiveTick = function()
  local K = MPZ.Link
  local G = K and K.tGive
  if not G or not MPZ.sCoopPeer then return end
  local t = api.time.GetTotalTimeUnscaled()
  if t < (G.tNext or 0) then return end
  local mine, r, nLeft, bHard = guids(), {}, 0, false
  local ex = MPZ.Exhibit and MPZ.Exhibit.List() or {}
  for g in pairs(G.want) do
    if not G.rec[g] and mine[g] then G.rec[g] = describe(mine[g], g) elseif not G.rec[g] and ex[g] then G.rec[g] = MPZ.Exhibit.Describe(g) end
    if not mine[g] and not ex[g] and not G.rec[g] then G.want[g] = nil   -- (sold, or gone with a load before it could be described)
    else
      nLeft = nLeft + 1
      if (G.bad[g] or 0) >= 3 then bHard = true
      elseif G.rec[g] and #r < 5 then r[#r + 1] = G.rec[g] end
    end
  end
  local b = G.bills[1]
  if #r > 0 or b then
    MPZ.Coop.N.send("NEWA|" .. (b and string.format("%s~%.0f~%.0f", b.id, b.c, b.cc) or "") .. "|" .. table.concat(r, ";"))
    G.tNext = t + 60   -- (told again if no answer comes)
  elseif nLeft == 0 then
    K.tGive = nil
    if K.GiveDone then K.GiveDone() end
  elseif bHard then
    -- the host's game can't make these: the whole zoo, as before
    L("the host's game did not make " .. nLeft .. " of the new animals: the whole zoo is shared")
    K.tGive = nil
    K.bHandoffPending = true
  else G.tNext = t + 5 end   -- (none can be described yet)
end
MPZ.Coop.H.DRIFTA = function(a)
  if sharing() then return "OK|DRIFTA" end
  local tHost, nHost = {}, 0
  for g in (a[2] or ""):gmatch("[^,]+") do tHost[g] = true nHost = nHost + 1 end
  local mine, tExtra, nMissing = guids(), {}, 0
  for g, id in pairs(mine) do if not tHost[g] then tExtra[#tExtra + 1] = { g, id } end end
  for g in pairs(tHost) do if not mine[g] then nMissing = nMissing + 1 end end
  L("animal lists: host " .. nHost .. ", only here " .. #tExtra .. ", missing here " .. nMissing)
  -- An animal this player brought from the hub is never taken away for being unknown to the host: it did not get there with the zoo, which
  -- is shared again: at once, then a minute, three and ten minutes after the last time.
  local K, nMine = MPZ.Link, 0
  for i = #tExtra, 1, -1 do if K and K.tNew and K.tNew[tExtra[i][1]] then nMine = nMine + 1 table.remove(tExtra, i) end end
  if nMissing == 0 then M.tWaySince = nil end
  if nMine > 0 then
    L(nMine .. " animal(s) brought from the hub never reached the host")
    local now = api.time.GetTotalTimeUnscaled()
    if M.Give(K.tNew) then return "OK|DRIFTA"
    elseif nMissing == 0 and now >= (K.tNewNext or 0) and K.ShareZoo then
      K.nNewTries = (K.nNewTries or 0) + 1
      K.tNewNext = now + (({ 60, 180 })[K.nNewTries] or 600)
      K.ShareZoo("animals brought from the hub that the host does not have")
    end
    if #tExtra == 0 and nMissing == 0 then return "OK|DRIFTA" end
  end
  if (nMissing == 0 or not MPZ.bLoadForAnimals) and #tExtra > 0 then
    local fRemove = (MPZ.AnimalSync and MPZ.AnimalSync.tPrev and MPZ.AnimalSync.tPrev["animals:RemoveAnimal"]) or A.RemoveAnimal
    local tDead = {}
    for g in (a[3] or ""):gmatch("[^,]+") do tDead[g] = true end
    for _, x in ipairs(tExtra) do
      if tDead[x[1]] then
        -- dead in the host's zoo: it dies here too (the call works while this game's own deaths are switched off: tried 23/12/2026)
        local ok, err = pcall(A.KillAnimal, A, x[2])
        L("animal " .. x[1] .. " died in the host's zoo, dies here -> " .. tostring(ok) .. " " .. tostring(err or ""))
        M.nKilled = (M.nKilled or 0) + 1
      else
      local ok, err = pcall(fRemove, A, x[2])
      L("animal " .. x[1] .. " is no longer in the host's zoo, removed here -> " .. tostring(ok) .. " " .. tostring(err or ""))
      end
      M.nRemoved = (M.nRemoved or 0) + 1
    end
    M.tBad.animals = 0
    M.tMine = nil   -- worked out again before the next comparison
  end
  local bWait = nMissing > 0 and a[4] == "w" and api.time.GetTotalTimeUnscaled() - (M.tWaySince or api.time.GetTotalTimeUnscaled()) < 300
  if nMissing > 0 and not MPZ.bNoTwins then nMissing = M.AskTwins(tHost, mine, a[4] == "w") end
  if bWait then
    -- A player who joins while animals are being delivered lacks those that were in a crate: asked for at once, the zoo came a second time with
    -- the next one still in its crate (a host's log of 26/12/2026). One load, once all of them are there; asked all the same after five minutes.
    if not M.tWaySince then M.tWaySince = api.time.GetTotalTimeUnscaled() L("animals are still being delivered at the host: what is missing here is looked at afterwards") end
    M.tBad.animals = 0   -- (compared again, and the list asked for again)
  elseif nMissing > 0 and not MPZ.bLoadForAnimals then
    M.tBad.animals = 0   -- (compared again: more may come, others may go)
    M.sLast = "animals: " .. nMissing .. " of the host's missing here"
    offer(nMissing .. (nMissing == 1 and " animal de l'hôte n'est pas encore dans votre jeu." or " animaux de l'hôte ne sont pas encore dans votre jeu."),
      nMissing .. (nMissing == 1 and " of the host's animals is not in your game yet." or " of the host's animals are not in your game yet."), "animals " .. nMissing)
  elseif nMissing > 0 and M.bAuto and MPZ.bLoadForAnimals then
    M.sLast = "animals: " .. nMissing .. " of the host's missing here"
    ask(M.sLast)
  end
  return "OK|DRIFTA"
end
-- ------------------------------------------------------------ where things stand
local HEAPS, HD = 32, MPZ.Coop.HD
local nQuietAct, tQuiet = nil, 0
-- how long nobody has built anything, in seconds
local function quiet()
  local n, t = activity(), api.time.GetTotalTimeUnscaled()
  local bTool = false
  -- (a path, a part or a brush in hand is shown in the zoo of that player alone, and read as if it were placed: with the path tool open, the
  -- host's picture held a path nobody had, and both guests loaded the zoo again, twice in two minutes. A log of 26/12/2026.)
  pcall(function() bTool = MPZ.Coop.bBusy or api.undo.IsBusy() or api.undo.IsPreviewingChangeList() end)
  if n ~= nQuietAct or bTool or MPZ.bFrozen or MPZ.Link and MPZ.Link.bHostSyncing then nQuietAct, tQuiet = n, t end
  return t - tQuiet
end
-- How long this player has had nothing in hand, in seconds. Enough to compare where things stand: it is done in 32 heaps, and only a heap that
-- shows the same difference twice, half a minute apart, is looked at, so what the others build meanwhile does not matter. (Waiting until nobody had
-- built for 8 seconds, it was done 11 times in an hour and a half with two players building: a log of 26/12/2026.)
local tHand = 0
local function still()
  local t, b = api.time.GetTotalTimeUnscaled(), false
  pcall(function() b = MPZ.Coop.bBusy or api.undo.IsBusy() or api.undo.IsPreviewingChangeList() end)
  if b or MPZ.bFrozen or MPZ.Link and MPZ.Link.bHostSyncing then tHand = t end
  return t - tHand
end
-- (While a message is answered bBusy says so of that very message: asked there, still() was always 0, and no difference was ever looked at. The
-- loop below keeps the time every frame.)
local function wasStill() return api.time.GetTotalTimeUnscaled() - tHand end
-- every part and every panel of a habitat's fence, in heaps: { [heap] = { { name, x, y, z }, ... } }
local function places(Y)
  local t = {}
  for i = 0, HEAPS - 1 do t[i] = {} end
  local function add(s, p, id) local h = t[hash(s) % HEAPS] h[#h + 1] = { s, p:GetX(), p:GetY(), p:GetZ(), id } end
  local id, last = 1, 0
  while id <= M.nMaxPart and id <= last + 8000 do
    for _ = 1, 800 do
      local s = P:GetPartResourceName(id)
      if s then
        last = id
        local ok, p = pcall(function() local e = W.scenery_puppets:PlacementIDToEntityID(id) return e and W.transform:CalculateWorldPosition(e) end)
        if ok and p and stands(id) then add(s, p, id) end
      end
      id = id + 1
    end
    if Y() then return nil end
  end
  if MPZ.FenceSync and MPZ.FenceSync.Still and not MPZ.FenceSync.Still() then return nil end   -- (a fence may be half replaced: another time)
  pcall(function()
    local tSeen = {}
    for _, e in ipairs(W.habitat:GetHabitats() or {}) do
      if W.habitat:IsHabitatBoundaryComplete(e) then
        for _, x in pairs(W.habitatboundary:GetBoundaryObjectsForHabitat(W.habitat:GetHabitatIDFromEntityID(e)) or {}) do
          if type(x) == "table" then for o in pairs(x) do if type(o) ~= "number" and type(o) ~= "string" then
            local d = o:GetAllData()
            if d.vBasePosStart and not tSeen[d.nEntityID] then
              tSeen[d.nEntityID] = true
              add("fence " .. tostring(d.sBoundaryType) .. (d.oAttachedProp and " with a gate" or ""), (d.vBasePosStart + d.vBasePosEnd) / 2)
            end
          end end end
        end
      end
    end
  end)
  return t
end
local function sums(t)
  local r = {}
  for i = 0, HEAPS - 1 do
    local n = 0
    for _, x in ipairs(t[i]) do n = (n + hash(string.format("%s@%d,%d,%d", x[1], math.floor(x[2] * 2 + 0.25), math.floor(x[3] * 2 + 0.25), math.floor(x[4] * 2 + 0.25)))) % 1000000007 end
    r[i + 1] = #t[i] .. "/" .. n
  end
  return r
end
MPZ.tWhereOdd = MPZ.tWhereOdd or {}   -- names that stood elsewhere again after a synchronisation (a ball the animals push): left alone
local tWhere, tHeapOk, tHeapBad = nil, {}, {}
MPZ.Coop.H.WHERE = function(a)   -- the guest: the host's sums
  if not MPZ.sCoopPeer or not tWhere then return "OK|WHERE" end
  local mine, i, nAsked = sums(tWhere), 0, 0
  for s in (a[2] or ""):gmatch("[^,]+") do
    i = i + 1
    if mine[i] and s ~= mine[i] and tHeapOk[i] ~= s .. " " .. mine[i] then
      -- the same difference twice, half a minute apart: this heap is looked at
      if tHeapBad[i] and tHeapBad[i].s == s .. " " .. mine[i] and nAsked < 4 then nAsked = nAsked + 1 MPZ.Coop.N.send("WHEREQ|" .. i)
      else tHeapBad[i] = { s = s .. " " .. mine[i] } end
    else tHeapBad[i] = nil end
  end
  return "OK|WHERE"
end
MPZ.Coop.H.WHEREQ = function(a)
  local i = tonumber(a[2])
  local t = tWhere and i and tWhere[i - 1]
  if not t or #t > 6000 then return "REFUSED|WHEREQ" end
  local r, tNo, tNames = {}, {}, {}
  for k, x in ipairs(t) do
    if not tNo[x[1]] then tNames[#tNames + 1] = x[1] tNo[x[1]] = #tNames end
    r[k] = string.format("%d,%.2f,%.2f,%.2f", tNo[x[1]], x[2], x[3], x[4])
  end
  return "WHEREA|" .. i .. "|" .. table.concat(tNames, ";") .. "|" .. table.concat(r, ";") .. "|" .. sums(tWhere)[i]
end
-- the pieces of one list that have none like them, at most 0.3 m away, in the other:  { name = how many }, how many, an example
M.Unpaired = function(t1, t2)
  local tAt = {}
  local function key(s, x, z) return s .. "@" .. x .. "," .. z end
  for _, p in ipairs(t2) do local k = key(p[1], math.floor(p[2]), math.floor(p[4])) tAt[k] = tAt[k] or {} table.insert(tAt[k], { p[2], p[3], p[4] }) end
  local tBad, nBad, sEx, tList = {}, 0, nil, {}
  for _, p in ipairs(t1) do
    local best, nBest, tIn
    for i = -1, 1 do for j = -1, 1 do
      local l = tAt[key(p[1], math.floor(p[2]) + i, math.floor(p[4]) + j)]
      for n, q in ipairs(l or {}) do
        local d = math.max(math.abs(q[1] - p[2]), math.abs(q[2] - p[3]), math.abs(q[3] - p[4]))
        if d < 0.3 and (not nBest or d < nBest) then best, nBest, tIn = n, d, l end
      end
    end end
    if best then table.remove(tIn, best)
    else tBad[p[1]] = (tBad[p[1]] or 0) + 1 nBad = nBad + 1 tList[nBad] = p sEx = sEx or string.format("%s at %.1f %.1f %.1f", p[1], p[2], p[3], p[4]) end
  end
  return tBad, nBad, sEx, tList
end
-- ---- one thing put right, instead of a whole zoo
--   WHEREF|heap|the host's sum|n,n...|id~name,id~name...     a guest: these of your list (WHEREA) are missing here, these stand here only
-- The host answers with what it would have sent when they were built: a DELETE of the ones too many, a PLACE of each one that is missing.
-- (at most 40 at once; twice for a kind of thing, then it is left alone: a ball the animals push stands elsewhere every time)
local nFixMost = 40
M.tFixed = M.tFixed or {}
M.AskFix = function(i, sSum, tMissing, tExtra)
  -- (only what stood still since the difference was seen, on both sides, with nothing of this player's own still on its way)
  local x = tHeapBad[i]
  if not x or x.s ~= sSum .. " " .. sums(tWhere)[i] or HD and HD.unanswered and HD.unanswered() then return true end
  if MPZ.bNoPartFix or #tMissing + #tExtra == 0 or #tMissing + #tExtra > nFixMost then return false end
  local tN, tE, tKind = {}, {}, {}
  for _, t in ipairs({ tMissing, tExtra }) do for k = #t, 1, -1 do if (MPZ.tWhereOdd[t[k][1]] or 0) >= 2 then table.remove(t, k) end end end
  for _, p in ipairs(tMissing) do if not p.n or p[1]:sub(1, 6) == "fence " then return false end tN[#tN + 1] = p.n tKind[p[1]] = true end
  for _, p in ipairs(tExtra) do if not p[5] or p[1]:sub(1, 6) == "fence " then return false end tE[#tE + 1] = p[5] .. "~" .. p[1] tKind[p[1]] = true end
  local now = api.time.GetTotalTimeUnscaled()
  for s in pairs(tKind) do local f = M.tFixed[s] if f and now - f.t > 600 then M.tFixed[s] = nil elseif f and f.n >= 2 then return false end end
  for s in pairs(tKind) do local f = M.tFixed[s] or { n = 0 } M.tFixed[s] = f f.n, f.t = f.n + 1, now end
  M.tLastFix = tKind
  L("put right piece by piece: " .. #tN .. " missing here, " .. #tE .. " here only")
  MPZ.Coop.N.send("WHEREF|" .. i .. "|" .. sSum .. "|" .. table.concat(tN, ",") .. "|" .. table.concat(tE, ","))
  return true
end
MPZ.Coop.H.WHEREN = function()   -- the host has something in hand, or built since: another time, and this one does not count
  for s in pairs(M.tLastFix or {}) do local f = M.tFixed[s] if f and f.n > 0 then f.n = f.n - 1 end end
  M.tLastFix = nil
  return "OK|WHEREN"
end
MPZ.Coop.H.WHEREF = function(a)
  local i = tonumber(a[2])
  local t = tWhere and i and tWhere[i - 1]
  if MPZ.sCoopPeer or not (HD and HD.fixPart) then return "REFUSED|WHEREF" end
  if not t or wasStill() < 1 or sums(tWhere)[i] ~= a[3] then return "WHEREN|" .. tostring(a[2]) end
  local tP, n = {}, 0
  for s in (a[4] or ""):gmatch("%d+") do
    local p = t[tonumber(s)]
    if p and p[5] and P:GetPartResourceName(p[5]) == p[1] and stands(p[5]) and #tP < nFixMost then tP[#tP + 1] = { id = p[5], sName = p[1] } end
  end
  if (a[5] or "") ~= "" then HD.fixPart(nil, a[5]) end
  for _, p in ipairs(tP) do
    local ok, err = pcall(HD.fixPart, p)
    if ok then n = n + 1 else L("a " .. p.sName .. " can't be given again: " .. tostring(err)) end
  end
  L("a guest's zoo is put right: " .. n .. " thing(s) given again" .. ((a[5] or "") ~= "" and ", taken away there: " .. a[5]:sub(1, 200) or ""))
  return "OK|WHEREF|" .. n
end
MPZ.Coop.H.WHEREA = function(a)
  local i = tonumber(a[2])
  if not MPZ.sCoopPeer or not i or not tWhere or not tWhere[i - 1] or wasStill() < 1 then return "OK|WHEREA" end
  local tNames, tHost = {}, {}
  for s in (a[3] or ""):gmatch("[^;]+") do tNames[#tNames + 1] = s end
  for no, x, y, z in (a[4] or ""):gmatch("(%d+),([^,;]+),([^,;]+),([^,;]+)") do tHost[#tHost + 1] = { tNames[tonumber(no)] or "?", tonumber(x), tonumber(y), tonumber(z), n = #tHost + 1 } end
  local tBad, nBad, sEx, tMissing = M.Unpaired(tHost, tWhere[i - 1])
  local tBad2, nBad2, sEx2, tExtra = M.Unpaired(tWhere[i - 1], tHost)
  local n = 0
  for s, c in pairs(tBad) do if (MPZ.tWhereOdd[s] or 0) < 2 then n = n + c end end
  -- (what stands here only was never looked at: the sums told of it, and nothing came of it)
  if nBad == 0 then for s, c in pairs(tBad2) do if (MPZ.tWhereOdd[s] or 0) < 2 then n = n + c end end end
  if n == 0 then tHeapOk[i] = tostring(a[5]) .. " " .. sums(tWhere)[i] return "OK|WHEREA" end
  if nBad == 0 then tBad, sEx = tBad2, sEx2 end
  M.sLast = n .. " thing(s) not where the host has them, e.g. " .. tostring(sEx)
  L(M.sLast)
  if M.AskFix(i, tostring(a[5]), tMissing, tExtra) then tHeapBad[i] = nil return "OK|WHEREA" end
  for s in pairs(tBad) do MPZ.tWhereOdd[s] = (MPZ.tWhereOdd[s] or 0) + 1 end
  if M.bAuto then ask(M.sLast) end
  return "OK|WHEREA"
end
-- ---- the places built on, and what the paths and the ground look like there (host)
local tSpots, nAskNo, tAsked, tOther = {}, 0, nil, {}
local tSpotOf = { PATH = true, TERRAIN = true, STAMP = true, DELVOL = true, DELCHUNK = true, OUTLINE = true, BARRIER = true, FENCEOP = true, CHUNKS = true, BLUEPRINT = true }
if not MPZ.sCoopPeer and HD then
  HD.touched = function(s)
    local c = s:match("^%u+")
    if c == "UNDO" or c == "REDO" then for i = math.max(1, #tSpots - 11), #tSpots do tSpots[i].b = true end return end
    if not tSpotOf[c] then return end
    local n = 0
    for x, y, z in s:gmatch("(%-?%d+%.?%d*),(%-?%d+%.?%d*),(%-?%d+%.?%d*)") do
      x, y, z = tonumber(x), tonumber(y), tonumber(z)
      if math.abs(x) + math.abs(z) > 3 and math.abs(x) < 5000 and math.abs(z) < 5000 and math.abs(y) < 2000 then
        local b = false
        for _, p in ipairs(tSpots) do if math.abs(p.x - x) < 3 and math.abs(p.z - z) < 3 then p.b, b = true, true break end end
        if not b then tSpots[#tSpots + 1] = { x = x, y = y, z = z, b = true } n = n + 1 if #tSpots > 60 then table.remove(tSpots, 1) end end
        if n >= 6 then break end
      end
    end
  end
  HD.sameBack = function(k, a)
    if not tAsked or tostring(tAsked.n) ~= a[3] then return end
    if a[4] == "SAME" then tOther[k] = nil return end
    -- it may have been building when it looked: asked once more, after another quiet while
    tOther[k] = (tOther[k] or 0) + 1
    L("guest " .. k .. ": paths or ground not the same (" .. tostring(a[5]) .. "), " .. tOther[k] .. " time(s)")
    if tOther[k] >= 2 then
      tOther[k] = nil
      -- (nobody is held up again and again for the edge of a path: once in ten minutes at most)
      MPZ.tGroundLoad = MPZ.tGroundLoad or {}
      local t = api.time.GetTotalTimeUnscaled()
      if t - (MPZ.tGroundLoad[k] or -1e9) < 600 then L("guest " .. k .. " is not sent the zoo again for it yet")
      elseif M.bAuto and MPZ.Link and MPZ.Link.Differs then MPZ.tGroundLoad[k] = t pcall(MPZ.Link.Differs, k, "the paths or the ground are not the same") end
    else for _, p in ipairs(tAsked.t) do p.b = true end end
  end
end
M.LookSame = function()   -- one picture of at most 8 places
  local t, r = {}, {}
  for i = #tSpots, 1, -1 do local p = tSpots[i] if p.b and #t < 8 then p.b = false t[#t + 1] = p r[#r + 1] = string.format("%.3f,%.3f,%.3f", p.x, p.y, p.z) end end
  if #t == 0 then return false end
  local s = table.concat(r, ";")
  local ok, sV = pcall(HD.volPrint, s)
  if not ok then L("places not looked at: " .. tostring(sV)) return false end
  nAskNo = nAskNo + 1
  tAsked = { n = nAskNo, t = t }
  MPZ.Coop.N.send("SAMEQ|" .. nAskNo .. "|" .. s .. "|" .. sV)
  M.nLooks = (M.nLooks or 0) + 1
  return true
end
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local Y = function() still() return api.task.YieldFrame() or MPZ.nDriftGen ~= nGen end
  local tWhereNext, tLookNext = api.time.GetTotalTimeUnscaled() + 25, 0
  while MPZ.nDriftGen == nGen do
    local t, q, nHand = api.time.GetTotalTimeUnscaled(), quiet(), still()
    if t >= tWhereNext and nHand > 2 then
      local ok, r = pcall(places, Y)
      if MPZ.nDriftGen ~= nGen then return end
      if ok and r and still() > 2 then
        tWhere = r
        if not MPZ.sCoopPeer then MPZ.Coop.N.send("WHERE|" .. table.concat(sums(r), ",")) end
      elseif not ok then L("places: " .. tostring(r)) end
      tWhereNext = api.time.GetTotalTimeUnscaled() + (MPZ.sCoopPeer and 20 or 30)
    end
    if not MPZ.sCoopPeer and HD and q > 12 and t >= tLookNext then tLookNext = t + 12 M.LookSame() end
    if Y() then return end
  end
end)
M.Uninstall = function()
  if HD then HD.touched, HD.sameBack = nil, nil end
  MPZ.Coop.H.WHERE, MPZ.Coop.H.WHEREQ, MPZ.Coop.H.WHEREA, MPZ.Coop.H.WHEREF, MPZ.Coop.H.WHEREN, MPZ.Coop.H.PARTSQ, MPZ.Coop.H.PARTSA = nil, nil, nil, nil, nil, nil, nil
  MPZ.nDriftGen = MPZ.nDriftGen + 1
  MPZ.Coop.H.DRIFT, MPZ.Coop.H.DRIFTQ, MPZ.Coop.H.DRIFTA, MPZ.Coop.H.TWINQ, MPZ.Coop.H.TWINA = nil, nil, nil, nil, nil
  MPZ.Coop.H.NEWA, MPZ.Coop.H.NEWB = nil, nil
end
-- An animal gets out here because it did in the host's zoo (anim.lua, fencesync.lua). With escapes off the game puts an animal that is
-- outside straight back at the gate, and forgets that a caught one had got out (seen on 22/12/2026): they are off only while no animal of
-- the host's is out. Before the host's first word, the zoo just loaded (the host's own) tells.
local function habitatAnimals() return pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat) or {}) end
M.Escapes = function()
  local bOn = M.tHostOut and next(M.tHostOut) ~= nil or false
  if not M.tHostOut then
    for _, id in habitatAnimals() do if A:IsAlive(id) and A:IsEscaped(id) then bOn = true end end
  end
  A:SetEnableEscapes(bOn)
  M.bEscapes = bOn
end
-- the game's own functions, without what animalsync.lua puts around them (nothing of this is sent)
local function raw(sFn, id) return ((MPZ.AnimalSync and MPZ.AnimalSync.tPrev["animals:" .. sFn]) or A[sFn])(A, id) end
-- sOut: guid=o;guid=b, the host's animals that got out; sIn: every animal the host's game steers (guid,x,y,z;...)
-- An animal caught there is caught here, one still running there is let go here, one that is back in its habitat there is sent home here.
-- When the game will not do it, the host's zoo is asked for again.
-- Each only once the difference lasted nWait seconds (the two games' keepers do most of it by themselves), and not again before 20 s.
M.nWait = 8
M.HostOut = function(sOut, sIn)
  if not MPZ.sCoopPeer then return end
  local tNew, sWas = {}, M.bEscapes
  for g, c in sOut:gmatch("([^=;]+)=(%a)") do tNew[g] = c end
  M.tHostOut = tNew
  if (next(tNew) ~= nil) ~= sWas then
    M.Escapes()
    L("the host has " .. (next(tNew) and "animals" or "no animal") .. " out")
  end
  local now = api.time.GetTotalTimeUnscaled()
  if now < (M.tNextOut or 0) then return end
  M.tNextOut = now + 2
  M.tSince = M.tSince or {}
  if not next(tNew) and not next(M.tSince) then return end
  for _, id in habitatAnimals() do
    if A:IsAlive(id) then
      local g = tostring(guidOf(id))
      local bOut, bBox = A:IsEscaped(id), A:IsAnimalBoxed(id)
      local sDo
      if tNew[g] == "b" then sDo = not bBox and "BoxAnimal" or nil
      elseif tNew[g] == "o" then sDo = bBox and "UnboxAnimal" or not bOut and "wait" or nil   -- still inside here: anim.lua walks it out
      elseif bOut and (sIn or ""):find(g, 1, true) then sDo = bBox and "RequestTransportToAssignedHabitat" or "BoxAnimal" end
      local e = M.tSince[g]
      local nLimit = sDo == "RequestTransportToAssignedHabitat" and 240 or 60   -- the way home takes the keepers a while
      if not sDo then M.tSince[g] = nil
      elseif not e or e.sDo ~= sDo then M.tSince[g] = { sDo = sDo, t0 = now, t = now + M.nWait }
      elseif now - e.t0 >= nLimit then
        -- the game would not do it (a box its own keepers hold, a way out it does not find: seen on 22/12/2026): the host's zoo puts it
        -- right, twice per ten minutes at most
        M.tSince[g] = nil
        local t = {}
        for _, x in ipairs(M.tOutAsk or {}) do if now - x < 600 then t[#t + 1] = x end end
        M.tOutAsk = t
        if #t < 2 and M.bAuto then t[#t + 1] = now M.sLast = "animals: " .. g:sub(1, 8) .. " is not as in the host's zoo (" .. sDo .. ")" ask(M.sLast) end
      elseif now >= e.t and sDo ~= "wait" then
        e.t = now + (sDo == "RequestTransportToAssignedHabitat" and 90 or 20)
        local bMine = true
        if sDo ~= "RequestTransportToAssignedHabitat" then bMine = A:ClaimBoxing(id) end
        local ok, x = false, "taken"
        if bMine then ok, x = pcall(raw, sDo, id) end
        L("animal " .. g:sub(1, 8) .. " host=" .. tostring(tNew[g] or "home") .. ": " .. sDo .. " -> " .. tostring(ok) .. " " .. tostring(x))
      end
    end
  end
end
-- the guest's game never decides a birth or a death by itself (the zoo it loaded carries the host's own settings)
M.GuestRules = function()
  if not MPZ.sCoopPeer then return end
  A:SetDisableMating(true) W.exhibits:SetDisableMating(true) A:SetDisableDeath(true) A:SetDisableAgeDeath(true)
  pcall(function() W.exhibits:SetDisableExhibitAnimalDeath(true) W.exhibits:SetDisableExhibitAnimalAgeDeath(true) end)
  M.Escapes()
  A:SetDisableInfection(true) A:SetDisableInjury(true)   -- the host's diseases come by healthsync.lua
end
if MPZ.sCoopPeer then
  local ok, err = pcall(M.GuestRules)
  L("guest: mating and death left to the host -> " .. tostring(ok) .. " " .. tostring(err or ""))
end
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  -- the work is spread over several frames: it ends at once when the session stops, because the zoo it reads is then being
  -- replaced (reading on crashed the game, 21/12/2026)
  local Y = function() return api.task.YieldFrame() or MPZ.nDriftGen ~= nGen end
  local tNext, tSend = api.time.GetTotalTimeUnscaled() + 5, 0
  while MPZ.nDriftGen == nGen do
    local t = api.time.GetTotalTimeUnscaled()
    if t >= tNext and not MPZ.bFrozen then
      local ok, r = pcall(compute, Y)
      if MPZ.nDriftGen ~= nGen then return end
      if ok and r then
        if M.tMine and M.tMine.parts ~= r.parts then M.nChg = (M.nChg or 0) + 1 end
        M.tMine = r
      elseif not ok then M.sErr = tostring(r) end
      tNext = api.time.GetTotalTimeUnscaled() + 5
      if not MPZ.sCoopPeer and M.tMine and t >= tSend and not (MPZ.Link and MPZ.Link.bHostSyncing) then
        tSend = t + 10
        MPZ.Coop.N.send("DRIFT|" .. M.Read() .. "|" .. activity())
        M.nSent = M.nSent + 1
      end
    end
    if Y() then return end
  end
end)
return "driftsync ready"
