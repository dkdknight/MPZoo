-- Watches that the two zoos stay the same, and asks for a full synchronisation (link.lua) when they do not.
-- Every 5 s each game works out a short summary of what must be identical: the placed parts (count and a sum of their
-- names), the animals (their GUIDs), the staff (key and job), the work zones (names). The host sends its own every 10 s as
--   DRIFT|parts|animals|staff|zones
-- and the guest compares. A difference seen once means nothing (an action may be on its way, and the two summaries are
-- not taken at the same instant); the same difference three times in a row (30 s) with neither side changing meanwhile
-- is a real one (while players build, the summaries keep changing and nothing is concluded): the guest then asks the host for its zoo again (RESYNC|ASK), at most once every
-- 2 minutes and 4 times per half hour (a difference that comes back each time is a bug to report, not to loop on).
-- Animals: only the host's game decides births and deaths. The guest's game has mating and death switched off, and
-- when the animal lists differ it asks for the host's list (DRIFTQ -> DRIFTA|guid,guid...): animals the host no longer
-- has (death, escape ended...) are removed here at once; an animal the guest does not have (birth, purchase) cannot be
-- made with the same identity, so it comes with the host's zoo (full synchronisation, no limit per half hour for these).
if MPZ.Drift and MPZ.Drift.Uninstall then pcall(MPZ.Drift.Uninstall) end
local W = api.world.GetWorldAPIs()
local P, A = W.placement, W.animals
local guidOf = MPZ.GuidOf or function(e) return A:EntityIDToAnimalGUID(e) end   -- (the name of an animal between the players: twin.lua)
local M = { nSent = 0, nRecv = 0, nDiff = 0, nAsked = 0, tMine = nil, tBad = { parts = 0, animals = 0, staff = 0, zones = 0 }, tAsk = {}, sLast = "", tSeenHost = {}, tSeenMine = {} }
if MPZ.Drift then M.tExAsk = MPZ.Drift.tExAsk M.tOutAsk = MPZ.Drift.tOutAsk M.tAsk = MPZ.Drift.tAsk or {} M.nAsked = MPZ.Drift.nAsked or 0 end   -- the limit outlives a session restart
MPZ.Drift = M
MPZ.nDriftGen = (MPZ.nDriftGen or 0) + 1
local nGen = MPZ.nDriftGen
M.bAuto = MPZ.bDriftAuto ~= false
M.nMaxPart = 30000
local function L(s) MPZ.log("DRIFT " .. tostring(s)) end
local function hash(s) local h = 0 for i = 1, #s do h = (h * 31 + s:byte(i)) % 1000000007 end return h end
-- parts: spread over several frames, 4000 ids per frame, up to 8000 ids past the last part found. The names are summed
-- without their rank: the ids, and so the order, are not the same in the two games.
local function partsNoOrder(Y)
  local n, sum, id, last = 0, 0, 1, 0
  while id <= M.nMaxPart and id <= last + 8000 do
    for _ = 1, MPZ.nDriftStep or 4000 do
      local x = P:GetPartResourceName(id)
      if x then n = n + 1 last = id sum = (sum + hash(x:lower())) % 1000000007 end   -- (see M.List in mend.lua)
      id = id + 1
    end
    if Y() then return nil end
  end
  return n .. "/" .. sum
end
-- the dead animals of this game, by GUID. A game may keep a dead animal among its animals for a while (seen in a guest's
-- game, 23/12/2026): the lists below are those of the living ones.
local function deadSet()
  local d = {}
  local ok, t = pcall(A.GetDeadAnimalGUIDsForUI, A, nil, true, {})
  if ok and type(t) == "table" then for _, g in pairs(t) do d[(MPZ.GuidShared or tostring)(g)] = true end end
  -- (made to die here already, and this game still counts it among the living: it was made to die again every twenty
  -- seconds, for as long as the session lasted; seen by hand, 25/12/2026)
  for g in pairs(M.tDied or {}) do d[g] = true end
  return d
end
-- (each name once, as in the lists below: two animals of one name, or one that has no name yet, made the summaries differ while the lists were the
-- same. Nothing was put right, and the whole zoo was asked for ten seconds later: 88 and 89 animals, issue 21)
local function named(id) local g = guidOf(id) g = g ~= nil and tostring(g) or "" return g ~= "" and g or nil end
local function animals()
  local r, d, tSeen = {}, deadSet(), {}
  for _, id in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do local g = named(id) if g and not d[g] and not tSeen[g] then tSeen[g] = true r[#r + 1] = g end end
  table.sort(r)
  return #r .. "/" .. hash(table.concat(r, ","))
end
-- the animals of the exhibits (a birth or a death there is the host's alone: the guest's game is told not to decide any)
-- WRITTEN WITHOUT THE GAME (22/12/2026)
local function exhibits()
  if MPZ.Exhibit and not MPZ.bNoTwin then return MPZ.Exhibit.Summary(hash) end   -- (one by one, exhibit.lua puts them right)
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
  for s in MPZ.StaffSync.Roster():gmatch("[^;]+") do r[#r + 1] = (s:match("^([^:]*:[^:]*)") or s) end
  table.sort(r)
  return #r .. "/" .. hash(table.concat(r, ";"))
end
local function compute(Y)
  local t = {}
  t.parts = partsNoOrder(Y)
  if not t.parts then return nil end
  if MPZ.Twin and MPZ.Twin.OneEach then pcall(MPZ.Twin.OneEach) end
  if MPZ.Twin and MPZ.Twin.NoTwice then pcall(MPZ.Twin.NoTwice) end
  local ok, a = pcall(animals) t.animals = ok and a or "?"
  local ok2, s = pcall(staff) t.staff = ok2 and s or "?"
  t.zones = "-"
  if MPZ.ZoneSync and MPZ.ZoneSync.Summary then local ok3, z = pcall(MPZ.ZoneSync.Summary) t.zones = ok3 and z or "?" end
  local ok4, x = pcall(exhibits) t.exhibits = ok4 and x or "?"
  local ok5, l = pcall(function() return hash(MPZ.Coop.Look.lakes()) end) t.lakes = ok5 and tostring(l) or "?"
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
  return (M.nChg or 0) + (s.nSent or 0) + (MPZ.sCoopPeer and 0 or (s.nAct or 0))   -- (a guest's count of received messages moves all the time)
  -- (the questions of the guests are left out: their window of the visitors asks one every two seconds, and no difference of the
  -- parts was ever put right any more; release test of 26/12/2026)
end
M.Read = function() local t = M.tMine if not t then return "nothing yet" end return t.parts .. "|" .. t.animals .. "|" .. t.staff .. "|" .. t.zones .. "|" .. tostring(t.exhibits or "-") end
M.State = function()
  return string.format("drift sent=%d recv=%d diff=%d asked=%d auto=%s bad=%d/%d/%d/%d last=%s mine=%s", M.nSent, M.nRecv, M.nDiff, M.nAsked, tostring(M.bAuto),
    M.tBad.parts, M.tBad.animals, M.tBad.staff, M.tBad.zones, M.sLast, M.Read())
end
local function ask(sWhy)
  if M.Sharing and M.Sharing() then return end   -- (this guest's new animals are not shared yet: nothing would be asked for, so nothing is counted)
  local now = api.time.GetTotalTimeUnscaled()
  local t = {}
  for _, x in ipairs(M.tAsk) do if now - x < 1800 then t[#t + 1] = x end end
  M.tAsk = t
  if #t > 0 and now - t[#t] < (sWhy:find("^animals") and 45 or 120) then return end
  if #t >= 4 and not sWhy:find("^animals") then if not M.bGaveUp then M.bGaveUp = true L("NOT ASKED: 4 synchronisations in half an hour already, the difference keeps coming back: " .. sWhy) end return end
  M.bGaveUp = false
  t[#t + 1] = now
  M.nAsked = M.nAsked + 1
  L("the zoos differ (" .. sWhy .. "), asking the host for its zoo")
  -- (not while this guest's animals from the hub wait to be shared: the host's zoo would erase them)
  local K = MPZ.Link
  if K and K.sRole == "guest" and not K.tArrivalWait and not K.bHandoffPending and not K.sHandoff and not K.tShareAt and not (MPZ.Twin and MPZ.Twin.tGive) then K.Resync("the zoos differ: " .. sWhy) return true end
end
M.Ask = ask
MPZ.Coop.H.DRIFT = function(a)
  M.nRecv = M.nRecv + 1
  local mine = M.tMine
  if not mine then return "OK|DRIFT" end
  local tHost, tWhy = { parts = a[2], animals = a[3], staff = a[4], zones = a[5] or "-", exhibits = a[6] or "-" }, {}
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
      -- the host's list of animals puts most differences right without its zoo. Behind a long queue of actions the answer is
      -- handled late: it is waited for (90 s at most) before the zoo is asked for (seen on 26/12/2026: a reload for two deaths).
      local bList = false
      if k == "animals" then
        local now = api.time.GetTotalTimeUnscaled()
        if M.tBad[k] == 2 then MPZ.Coop.N.send("DRIFTQ") M.nListAsked = now end
        bList = M.nListAsked ~= nil and now - M.nListAsked < 90
      end
      -- the animals of the exhibits: made and taken away one by one (exhibit.lua). The zoo is asked for only when one could not be made
      if k == "exhibits" and MPZ.Exhibit and not MPZ.bNoTwin then
        if M.tBad[k] % 3 == 2 then MPZ.Coop.N.send("EXQ") end
        bList = M.tBad[k] < 30 and MPZ.Exhibit.Failed() == 0
      end
      -- the staff: named, hired and sent away as in the host's list (staffsync.lua). The zoo is asked for only when that did not help
      if k == "staff" then
        if (M.tBad[k] == 2 or M.tBad[k] == 6) and MPZ.StaffSync and MPZ.StaffSync.Ask then L("the staff differs, the host's list is asked for") MPZ.StaffSync.Ask() end
        bList = M.tBad[k] < 10
      end
      -- the parts: only those that differ are made, moved or taken away (mend.lua). The zoo is asked for only when that did not help
      if k == "parts" and MPZ.Mend and not MPZ.bNoMend then
        if M.tBad[k] % 3 == 2 and not MPZ.Mend.Failed() then MPZ.Mend.Ask() end   -- (what was put off: below)
        bList = M.tBad[k] < 9 and not MPZ.Mend.Failed()
      end
      if M.tBad[k] >= 3 and not bList then tWhy[#tWhy + 1] = k .. " host " .. tostring(tHost[k]) .. " here " .. tostring(mine[k]) end
    else M.tBad[k] = 0 if k == "parts" and MPZ.Mend then MPZ.Mend.Same() end end
  end
  if MPZ.Mend and not MPZ.bNoMend then MPZ.Mend.Again() end
  local sL, sMine = a[8] or "?", mine.lakes or "?"
  if MPZ.Heal and not MPZ.bNoHeal and sL ~= "?" and sMine ~= "?" and sL ~= sMine then
    M.nLakeBad = sL == M.sLakeHost and sMine == M.sLakeMine and (M.nLakeBad or 0) + 1 or 1
    -- (the host then compares lake by lake, heal.lua; less and less often if it stays: the last figure of a place can differ for ever)
    if M.nLakeBad == 2 or M.nLakeBad == 12 or M.nLakeBad % 90 == 0 then L("the lakes differ, the host looks at them") MPZ.Coop.N.send("HEALQ|lakes") end
  else M.nLakeBad = 0 end
  M.sLakeHost, M.sLakeMine = sL, sMine
  if #tWhy > 0 then
    M.sLast = table.concat(tWhy, ", ")
    -- the animals of the exhibits alone (a birth, a death in the host's game): the host's zoo is asked for at most every ten
    -- minutes, apart from the limit on real differences. Species of the exhibits breed by litters.
    if #tWhy == 1 and M.sLast:find("^exhibits") then
      local now = api.time.GetTotalTimeUnscaled()
      if M.bAuto and now - (M.tExAsk or -1e9) >= (MPZ.nExhibitAskEvery or 600) then
        M.tExAsk = now
        M.nAsked = M.nAsked + 1
        L("the exhibits differ (" .. M.sLast .. "), asking the host for its zoo")
        local K = MPZ.Link
        if K and K.sRole == "guest" and not K.tArrivalWait and not K.bHandoffPending and not K.sHandoff and not K.tShareAt and not (MPZ.Twin and MPZ.Twin.tGive) then K.Resync("the exhibits differ: " .. tostring(M.sLast)) end
      end
    elseif M.bAuto then ask(M.sLast) end
  end
  return "OK|DRIFT"
end
local function guids()
  local t, d = {}, deadSet()
  for _, id in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do local g = named(id) if g and not d[g] then t[g] = id end end
  return t
end
MPZ.Coop.H.DRIFTQ = function()
  local r = {}
  for g in pairs(guids()) do r[#r + 1] = g end
  -- the host's dead animals too: a guest's game makes its own copy die (it stays in its list of dead animals, for a memorial)
  local d = {}
  for g in pairs(deadSet()) do d[#d + 1] = g end
  return "DRIFTA|" .. table.concat(r, ",") .. "|" .. table.concat(d, ",")
end
-- this player's new animals (hub) are not in the host's zoo yet: neither removed here, nor a reason to ask for the host's zoo
local function sharing() local K = MPZ.Link return K and K.sRole == "guest" and (K.tArrivalWait or K.bHandoffPending or K.sHandoff or K.tShareAt or MPZ.Twin and MPZ.Twin.tGive) and true or false end
M.Sharing = sharing
MPZ.Coop.H.DRIFTA = function(a)
  if not MPZ.sCoopPeer then return "REFUSED|DRIFTA|host" end   -- (nobody but the host says which animals there are)
  M.nListAsked = nil
  if sharing() then return "OK|DRIFTA" end
  local tHost, nHost = {}, 0
  for g in (a[2] or ""):gmatch("[^,]+") do tHost[g] = true nHost = nHost + 1 end
  local mine, tExtra, nMissing = guids(), {}, 0
  -- (on its way to storage, in one list and not yet out of the other: looked at again at the next comparison)
  local fStored = MPZ.AnimalSync and MPZ.AnimalSync.JustStored
  if MPZ.AnimalSync and MPZ.AnimalSync.NotLater then MPZ.AnimalSync.NotLater(tHost) end
  if fStored then
    local nOn = 0
    for g in pairs(tHost) do if not mine[g] and fStored(g) then tHost[g] = nil nOn = nOn + 1 end end
    for g in pairs(mine) do if not tHost[g] and fStored(g) then mine[g] = nil nOn = nOn + 1 end end
    if nOn > 0 then L(nOn .. " animal(s) on their way to storage, left alone") M.tBad.animals = 0 end
  end
  for g, id in pairs(mine) do if not tHost[g] then tExtra[#tExtra + 1] = { g, id } end end
  for g in pairs(tHost) do if not mine[g] then nMissing = nMissing + 1 end end
  L("animal lists: host " .. nHost .. ", only here " .. #tExtra .. ", missing here " .. nMissing)
  if #tExtra > 0 and (nMissing == 0 or MPZ.Twin) then   -- (missing ones no longer bring the host's zoo: those too many are not left to it)
    local fRemove = (MPZ.AnimalSync and MPZ.AnimalSync.tPrev and MPZ.AnimalSync.tPrev["animals:RemoveAnimal"]) or A.RemoveAnimal
    local tDead = {}
    for g in (a[3] or ""):gmatch("[^,]+") do tDead[g] = true end
    for _, x in ipairs(tExtra) do
      if tDead[x[1]] then
        -- dead in the host's zoo: it dies here too (the call works while this game's own deaths are switched off: tried 23/12/2026)
        local ok, err = pcall(A.KillAnimal, A, x[2])
        M.tKilled = M.tKilled or {}
        if M.tKilled[x[1]] then
          M.tDied = M.tDied or {}
          M.tDied[x[1]] = true
          if not ok then M.sLast = "an animal that cannot die here" ask(M.sLast) end   -- (the zoo of the host does not have it)
        end
        M.tKilled[x[1]] = true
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
  if nMissing > 0 and M.bAuto then
    -- made here (twin.lua). The host's zoo is only asked for when this game could not make one six times running
    local nNot = nMissing
    if MPZ.Twin and not MPZ.bNoTwin then nNot = MPZ.Twin.Ask(tHost, mine) M.tBad.animals = 0 end
    if nNot > 0 then
      M.sLast = "animals: " .. nNot .. " of the host's missing here"
      ask(M.sLast)
    end
  end
  return "OK|DRIFTA"
end
M.Uninstall = function()
  MPZ.nDriftGen = MPZ.nDriftGen + 1
  MPZ.Coop.H.DRIFT, MPZ.Coop.H.DRIFTQ, MPZ.Coop.H.DRIFTA = nil, nil, nil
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
-- A copy that finds no way out stays against its barrier while the host's animal walks the zoo (seen on 28/12/2026: the whole zoo was sent for
-- it after a minute). It is only looked at: all of this ends when the host's animal is caught, here too wherever the copy is. (Its place
-- cannot be set: the game puts back the body of an animal where its own walk has it, tried on 28/12/2026 with SetPosition and SetTransform.)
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
  -- nothing moves in a paused zoo: that time does not count
  local S = MPZ.Speed and MPZ.Speed.hud
  if S and S.bPaused then for _, e in pairs(M.tSince) do e.t0, e.t = e.t0 + now - (M.tOutAt or now), e.t + now - (M.tOutAt or now) end M.tOutAt = now return end
  M.tOutAt = now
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
      elseif sDo == "wait" then
        if not e.bSaid and now - e.t0 >= nLimit then e.bSaid = true M.nNoWay = (M.nNoWay or 0) + 1 L("animal " .. g:sub(1, 8) .. " is out in the host's zoo and finds no way out here: its capture is waited for") end
      elseif now - e.t0 >= nLimit then
        -- the game would not do it (a box its own keepers hold, a way out it does not find: seen on 22/12/2026): the host's zoo puts it
        -- right, twice per ten minutes at most
        M.tSince[g] = nil
        local t = {}
        for _, x in ipairs(M.tOutAsk or {}) do if now - x < 600 then t[#t + 1] = x end end
        M.tOutAsk = t
        if #t < 2 and M.bAuto then t[#t + 1] = now M.sLast = "animals: " .. g:sub(1, 8) .. " is not as in the host's zoo (" .. sDo .. ")" ask(M.sLast) end
      elseif now >= e.t then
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
        if M.tMine and not MPZ.sCoopPeer and MPZ.Twin and not MPZ.bNoTwin and not (MPZ.Link and MPZ.Link.bHostSyncing) then   -- a birth, a death: the guests know at once
          if M.tMine.animals ~= r.animals and r.animals ~= "?" then MPZ.Coop.N.send(MPZ.Coop.H.DRIFTQ()) end
          if M.tMine.exhibits ~= r.exhibits and r.exhibits ~= "?" and MPZ.Exhibit then MPZ.Coop.N.send(MPZ.Coop.H.EXQ()) end
        end
        M.tMine = r
      elseif not ok then M.sErr = tostring(r) end
      tNext = api.time.GetTotalTimeUnscaled() + 5
      if not MPZ.sCoopPeer and M.tMine and t >= tSend and not (MPZ.Link and MPZ.Link.bHostSyncing) then
        tSend = t + 10
        MPZ.Coop.N.send("DRIFT|" .. M.Read() .. "|" .. activity() .. "|" .. tostring(M.tMine.lakes or "?"))
        M.nSent = M.nSent + 1
      end
    end
    if Y() then return end
  end
end)
return "driftsync ready"
