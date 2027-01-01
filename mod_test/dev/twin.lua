-- The host's new animals (births, purchases), made in the guest's game without a load. Idea, search of the genes and part of the code: GMoon777
-- (https://github.com/dkdknight/MPZoo/pull/6).
-- The game has no function that gives an animal its GUID. A guest makes one of the same species and sex at the same place, with the same name and
-- looks: a twin. It goes by the host's GUID in every message (MPZ.GuidOf, used by all the modules). Its genes and its age, which no
-- function of the game sets, are written by the library once it has found the animal by all that is known about it (src/mpzgene.c).
-- Births, deaths and sales stay the host's word. A load makes every twin the host's own animal again: the names below end with the session.
--   TWINQ|guid,guid...                      a guest asks for what it needs to make them
--   TWINA|guid~habitat~gender~adult~species~x,y,z~colour~pattern~name;...|guid,guid+...   those the host's game has in a habitat | those not in one yet (+: in storage)
--   GENEQ|guid,...                          a guest asks for the genes of the twins it made
--   GENEA|guid~72 genes~age in seconds~12 more;...
-- A guest that brought animals from the hub has the host make them the same way, instead of handing its whole zoo over:
--   NEWA|number|part|parts|cash|credits|guid~habitat~...;...|guid~genes...;...   what it spent there, its animals (its own GUIDs), five by five
--   NEWB|number|guid~guid at the host's;...|guid~guid at the host's~habitat;...      it calls them by the host's from then on | those that are out already
--   NEWC|number      the host has them all, with their genes, and took the price
--   NEWX|number      from either: given up, nothing was made nor paid; the guest's zoo is handed over as before
if MPZ.Twin and MPZ.Twin.Uninstall then pcall(MPZ.Twin.Uninstall) end
local W = api.world.GetWorldAPIs()
local A = W.animals
local T = { tName = {}, tHere = {}, tTry = {}, tWait = {}, tLook = {}, tJobs = {}, tRec = {}, tDone = {}, tAsked = {}, tMade = {}, tFrom = {}, tLost = {}, tBills = {}, nMade = 0, nWritten = 0, nRead = 0 }
MPZ.Twin = T
MPZ.nTwinGen = (MPZ.nTwinGen or 0) + 1
local nGen = MPZ.nTwinGen
T.nTries = 6
T.nKept, T.tKept, T.tStored = 300, {}, {}   -- (those in no habitat at the host's: since when, and when it last said they are in storage)
local function L(s) MPZ.log("TWIN " .. tostring(s)) end
local function now() return api.time.GetTotalTimeUnscaled() end
local function guest() return MPZ.sCoopPeer ~= nil end
local X = W.exhibits
T.tEx = {}   -- the animals of the exhibits, as last listed: entity -> { uid =, sex = }. They have ids of the same kind, and other functions

---------------------------------------------------------------- names
-- the name of an animal between the players: its GUID in the host's game (nil: no such animal)
MPZ.GuidOf = function(e)
  local g = A:EntityIDToAnimalGUID(e)
  if g == nil then return nil end
  g = tostring(g)
  return T.tName[g] or g
end
MPZ.GuidShared = function(g) if g == nil then return nil end g = tostring(g) return T.tName[g] or g end   -- a GUID of this game -> the shared one
MPZ.GuidHere = function(g) return T.tHere[g] or g end                                                    -- the shared one -> this game's
T.Name = function(sHere, sShared) T.tName[sHere], T.tHere[sShared] = sShared, sHere end
T.Count = function() local n = 0 for _ in pairs(T.tName) do n = n + 1 end return n end
local function live()   -- shared GUID -> entity, the living ones of the habitats
  local r = {}
  for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat) or {}) do
    if A:IsAlive(e) then local g = MPZ.GuidOf(e) if g and g ~= "" then r[g] = e end end
  end
  return r
end

-- the same, with those of the exhibits
local function liveAll()
  local r = live()
  T.tEx = {}
  for g, x in pairs(MPZ.Exhibit and MPZ.Exhibit.List() or {}) do r[g] = x.e T.tEx[x.e] = x end
  return r
end

---------------------------------------------------------------- making one
local function num(v) return string.format("%.9g", type(v) == "number" and v or tonumber(tostring(v)) or 0) end
local function text(s) return (tostring(s or ""):gsub("[|~;,%c]", " ")) end
-- nil: not in a habitat, or still in its crate (only what the game lists right now: asking it about an animal that is gone stops it)
T.Describe = function(e, g)
  local ok, s = pcall(function()
    if not e or not A:IsAlive(e) or A:IsAnimalBoxed(e) or A:IsEscaped(e) then return nil end
    local h = A:GetAssignedHabitatEntityID(e)
    local bIn = false
    for _, x in pairs(h and W.habitat:GetAnimalsInHabitat(h) or {}) do if x == e then bIn = true break end end
    local sKey = bIn and MPZ.SetSync and MPZ.SetSync.Key(h)
    local p = sKey and W.transform:CalculateWorldPosition(A:GetAnimalVisual(e))
    if not p or math.abs(p:GetX()) + math.abs(p:GetZ()) <= 1 then return nil end
    return table.concat({ g, sKey, num(A:GetGender(e)), A:GetAgeStatus(e) == 0 and "0" or "1", tostring(A:GetSpecies(e)), string.format("%.3f,%.3f,%.3f", p:GetX(), p:GetY(), p:GetZ()),
      num(A:GetAppearanceColourValue(e)), num(A:GetAppearancePatternValue(e)), text(A:GetName(e)) }, "~")
  end)
  if not ok then L("animal " .. g:sub(1, 8) .. " not described: " .. tostring(s)) return nil end
  return s
end
-- Called by a handler (it waits for the game). -> its entity, its GUID here; nil and why
T.Make = function(s, bNew)   -- bNew: another player's, it gets a name of this game (the host's)
  local g, sKey, sG, sAdult, sSpecies, sPos, sCol, sPat, sName = s:match("^([%w%-]+)~([^~]+)~([012])~([01])~([%w_]+)~([^~]+)~([^~]+)~([^~]+)~([^~]*)$")
  if not g then
    local d = bNew and MPZ.Exhibit and MPZ.Exhibit.Read(s)
    if d then return MPZ.Exhibit.New(d) end
    return nil, "not understood"
  end
  local h = MPZ.SetSync and MPZ.SetSync.Find(sKey)
  if not h then return nil, "no such habitat here" end
  local bHab = false
  for _, x in pairs(W.habitat:GetHabitats() or {}) do if x == h then bHab = true break end end
  if not bHab then return nil, "that is not a habitat here" end
  local x, y, z = sPos:match("^([^,]+),([^,]+),([^,]+)$")
  x, y, z = tonumber(x), tonumber(y), tonumber(z)
  if not x or not y or not z or not (math.abs(x) < 1e5 and math.abs(y) < 1e5 and math.abs(z) < 1e5) then return nil, "no place" end
  local nCol, nPat = tonumber(sCol), tonumber(sPat)
  if not nCol or not nPat or not (math.abs(nCol) < 1e6 and math.abs(nPat) < 1e6) then return nil, "no looks" end
  sName = sName:sub(1, 200)
  local okS, bLand = pcall(function() return A:GetSpeciesPlacementOptions(sSpecies) end)   -- (a species this game does not know must not reach it)
  if not okS or not bLand then return nil, "species " .. sSpecies .. " not in habitats here" end
  local ok, r = pcall(function()
    return W.facilities:CreateAnimalInHabitatAtTransform(h, math.tointeger(tonumber(sG)), math.tointeger(tonumber(sAdult)), sSpecies,
      require("TransformQ").FromOrPos(require("Quaternion").Identity, require("Vector3"):new(x, y, z)))
  end)
  local e, tok = nil, nil
  if ok and type(r) == "table" then e, tok = r.nEntityID, r.completionToken end
  if not e then return nil, "the game did not make it: " .. tostring(r) end
  local n, bHere = 0, false
  while tok ~= nil and n < 600 and not api.entity.HaveRequestsCompleted(tok) do n = n + 1 coroutine.yield() if MPZ.nTwinGen ~= nGen then return nil, "stopped" end end
  for _ = 1, 120 do
    for _, v in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do if v == e then bHere = true break end end
    if bHere then break end
    coroutine.yield()
    if MPZ.nTwinGen ~= nGen then return nil, "stopped" end
  end
  if not bHere then return nil, "it never came" end
  local sHere = tostring(A:EntityIDToAnimalGUID(e))
  -- (the game's record keeps the look it chose itself, the library finds the animal by that one)
  pcall(function() T.tLook[sHere] = { A:GetAppearancePatternValue(e), A:GetAppearanceColourValue(e) } end)
  if bNew then g = sHere else T.Name(sHere, g) end
  T.tMade[g] = true
  local fName = MPZ.SetSync.tPrev and MPZ.SetSync.tPrev["animals:SetName"] or A.SetName
  if sName ~= "" then pcall(fName, A, e, sName) end
  local okC, errC = pcall(function() A:SetAppearanceColourValue(e, nCol) A:SetAppearancePatternValue(e, nPat) end)
  if not okC then L("its looks could not be given: " .. tostring(errC)) end
  T.nMade = T.nMade + 1
  return e, sHere
end

-- guest: those of tHost (shared GUIDs) this game does not have -> how many can't be made here (the zoo is asked for as before)
T.Ask = function(tHost, mine)
  local r, q, nNot = {}, {}, 0
  for g in pairs(tHost) do
    if not mine[g] then
      if (T.tTry[g] or 0) >= T.nTries or T.tKept[g] and now() - T.tKept[g] > T.nKept then nNot = nNot + 1 else q[#q + 1] = g end
    end
  end
  -- five at a time: first those not said to be in storage, then those asked about the longest ago, so that each has its turn
  table.sort(q, function(x, y) local a, b = T.tStored[x] or -1, T.tStored[y] or -1 if a ~= b then return a < b end return x < y end)
  for i = 1, math.min(5, #q) do T.tTry[q[i]] = (T.tTry[q[i]] or 0) + 1 r[i] = q[i] end
  if #r > 0 then MPZ.Coop.N.send("TWINQ|" .. table.concat(r, ",")) end
  return nNot
end
-- in storage, at the vet's, in quarantine or on its way: nobody sees it in the zoo, and it is made in the other games once it is in a habitat.
-- (It used to send the zoo after five minutes.) The same for one in its crate, which stays there until a keeper lets it out or the game knows
-- its new habitat (six minutes on 28/12/2026, and the zoo was sent), and for one that got out: it comes back to its habitat.
local function stored(g)
  for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do
    if MPZ.GuidOf(e) == g then
      local ok, n = pcall(function() return A:IsAlive(e) and ((A:IsAnimalBoxed(e) or A:IsEscaped(e)) and "crate" or A:GetCurrentLocationType(e)) or nil end)
      return ok and n ~= nil and (n == "crate" or n == A.CurrentLocationType_TradeCentre or n == A.CurrentLocationType_Quarantine or n == A.CurrentLocationType_VetSurgery or n == A.CurrentLocationType_BeingCarried)
    end
  end
  return false
end
MPZ.Coop.H.TWINQ = function(a)
  if guest() then return "REFUSED|TWINQ|guest" end
  local mine, r, w = live(), {}, {}
  for g in tostring(a[2] or ""):gmatch("[^,]+") do
    if #r + #w >= 5 then break end
    local s = mine[g] and T.Describe(mine[g], g)
    if s then r[#r + 1] = s else w[#w + 1] = text(g) .. (stored(g) and "+" or "") end
  end
  return "TWINA|" .. table.concat(r, ";") .. "|" .. table.concat(w, ",")
end
MPZ.Coop.H.TWINA = function(a)
  if not guest() then return "REFUSED|TWINA|host" end
  if MPZ.Drift and MPZ.Drift.Sharing and MPZ.Drift.Sharing() then return "OK|TWINA|0" end
  local n = 0
  for s in tostring(a[2] or ""):gmatch("[^;]+") do
    local g = s:match("^([^~]+)~")
    if g and not live()[g] then
      local e, sWhy = T.Make(s)
      if MPZ.nTwinGen ~= nGen then return "OK|TWINA|stopped" end
      if e then n = n + 1 T.tTry[g], T.tKept[g], T.tStored[g] = nil, nil, nil end
      L("animal " .. g:sub(1, 8) .. " of the host's " .. (e and "made here, no load" or "could not be made here: " .. tostring(sWhy)))
    end
  end
  for g, sIn in tostring(a[3] or ""):gmatch("([^,+]+)(%+?)") do   -- (in storage or in a crate there: made once it is out)
    T.tTry[g] = math.max(0, (T.tTry[g] or 1) - 1)
    if sIn == "+" then T.tKept[g], T.tStored[g] = nil, now() else T.tKept[g], T.tStored[g] = T.tKept[g] or now(), nil end
  end
  if MPZ.Drift then MPZ.Drift.tMine = nil if MPZ.Drift.tBad then MPZ.Drift.tBad.animals = 0 end end
  return "OK|TWINA|" .. n
end

---------------------------------------------------------------- genes and age
local tLib = { find = MPZ.N.gene_find, state = MPZ.N.gene_state, text = MPZ.N.gene_text, word = MPZ.N.gene_word, put = MPZ.N.gene_put }
local bLib = tLib.find and tLib.state and tLib.text and tLib.word and tLib.put and true or false
T.Ready = function() return bLib and not MPZ.bNoGenes end
-- 72 digits, zeros for the two dozens the game does not show; nil when it shows something else than expected
local function shown(e)
  local t, r = nil, {}
  if T.tEx[e] then t = X:GetMarketAnimalGenes(T.tEx[e].uid, 4) else t = A:GetGenes(e) end
  if type(t) ~= "table" then return nil end
  for _, k in ipairs({ "tSize", "tLongevity", "tFertility", "tImmunity" }) do
    local s = ""
    for i = 1, 12 do
      local n = type(t[k]) == "table" and ("ABCD"):find(tostring(t[k][i]), 1, true)
      if not n then return nil end
      s = s .. (n - 1)
    end
    r[#r + 1] = s
  end
  return r[1] .. r[2] .. ("0"):rep(12) .. r[3] .. r[4] .. ("0"):rep(12)
end
T.Shown = shown
local function sameGenes(a, b) return a:sub(1, 24) == b:sub(1, 24) and a:sub(37, 60) == b:sub(37, 60) end
-- (the number itself: the game writes it with 7 digits, and by those its animal is not found)
local function bits(v) return string.format("%08x", (string.unpack("<I4", string.pack("<f", type(v) == "number" and v or tonumber(tostring(v)) or 0)))) end
local function ageOf(e)
  if T.tEx[e] then local d = X:GetExhibitAnimalData(e) return tonumber(tostring(d and d.AgeInSeconds)) or 0 end
  return (tonumber(tostring(A:GetAge(e))) or 0) * 3600
end
-- what the library looks for. A twin was given its looks after it was made: every other try goes by those shown now
local function described(e, nTry)
  if T.tEx[e] then
    local s = shown(e)
    return s and string.format("%08x", e) .. ",ffffffff," .. bits(X:GetExhibitAnimalColourValue(e)) .. "," .. s .. ";"
  end
  local s, t = shown(e), T.tLook[tostring(A:EntityIDToAnimalGUID(e))]
  if not t or nTry % 2 == 1 then t = { A:GetAppearancePatternValue(e), A:GetAppearanceColourValue(e) } end
  return s and string.format("%08x", e) .. "," .. bits(t[1]) .. "," .. bits(t[2]) .. "," .. s .. ";"
end
local function found()
  local n, t = tLib.text(), {}
  for i = 0, (n - 1) // 8 do t[#t + 1] = string.pack("<i8", tLib.word(i)) end
  return table.concat(t):sub(1, n)
end
local function drop(j) for i, x in ipairs(T.tJobs) do if x == j then table.remove(T.tJobs, i) break end end end
local function again(j, sWhy)
  j.n, j.t = j.n + 1, now() + 5 * (j.n + 1)
  if j.n >= 4 then
    L(j.g:sub(1, 8) .. " given up (" .. j.sKind .. "): " .. sWhy)
    drop(j)
    if j.sKind == "write" then T.Lost(j.g) end
  end
end
-- An animal made here that never got its own genes (a new version of the game may keep them another way): a load puts it right, as before.
-- A guest asks for the host's zoo, once per half hour; the host gives up the exchange.
T.Lost = function(g)
  if T.tLost[g] or T.tDone[g] then return end
  T.tLost[g] = true
  if T.tFrom[g] then T.Void(T.tFrom[g], "its genes could not be written") return end
  for _, x in pairs(T.tEx) do if MPZ.GuidShared(x.uid) == g then L(g:sub(1, 8) .. " keeps the genes this game gave it") return end end   -- (an animal of an exhibit: not worth a load)
  if guest() and live()[g] and MPZ.Drift and MPZ.Drift.Ask and now() - (MPZ.nGenesAsked or -1e9) > 1800 then MPZ.nGenesAsked = now() MPZ.Drift.Ask("animals: the genes of a new one could not be copied") end
end
-- those made here that still wait for their genes (this zoo is not handed over before, link.lua)
T.Pending = function() local n, mine = 0, liveAll() for g in pairs(T.tMade) do if mine[g] and not T.tDone[g] and not T.tLost[g] then n = n + 1 end end return n end
T.Job = function(j)
  for _, x in ipairs(T.tJobs) do if x.g == j.g and x.sKind == j.sKind then return end end
  j.n, j.t = 0, 0
  T.tJobs[#T.tJobs + 1] = j
end
T.ReadRecord = function(s)   -- the same without its name -> what a write needs, nil when it is not one
  local sGenes, sAge, sTail = tostring(s):match("^([0-3]+)~([%d%.]+)~(%x+)$")
  local nAge = tonumber(sAge)
  if not sGenes or #sGenes ~= 72 or #sTail ~= 24 or not nAge or nAge >= 1e7 then return nil end
  return { sGenes = sGenes, nAge = nAge, sTail = sTail:lower() }
end
local function record(g, e, r)
  local sTail = r.sTail
  if T.tEx[e] then   -- (the age it will reach goes with how well it lives: the one of now)
    local v = X:GetExhibitAnimalData(e)
    local n = tonumber(tostring(v and v.DeathAgeInYears))
    if n and n > 0 and n < 2000 then sTail = sTail:sub(1, 8) .. (string.pack("<f", n * 3600):gsub(".", function(c) return string.format("%02x", c:byte()) end)) .. sTail:sub(17) end
  end
  return g .. "~" .. r.sGenes .. "~" .. string.format("%.1f", ageOf(e)) .. "~" .. sTail
end
T.Record = function(g, e) return record(g, e, T.tRec[g]) end
-- a colony has no genes and no age the game shows: made as it is, nothing is written in it
local function plain(e) return T.tEx[e] ~= nil and T.tEx[e].sex == 2 end
-- one search for up to five animals; its result is used in the frame it is seen in, on the game's own thread
T.Step = function()
  if not T.Ready() then return end
  if T.tRun then
    if tLib.state() == 1 then return end
    local tRun, s, mine, i, sOut = T.tRun, found(), nil, 0, {}
    T.tRun = nil
    for _, nA, nB, sGenes, _, sTwelve in s:gmatch("(%x+),(%d+),(%d+),(%d*),([%d%.%-]+),(%x*);") do
      i = i + 1
      local x = tRun[i]
      mine = liveAll()   -- (one that failed may have taken others away with it)
      local j, e = x.j, mine[x.j.g]
      local sNow = e == x.e and shown(e) or nil
      if not sNow then again(j, "the animal is not here")
      elseif nA == "0" or nB == "0" then again(j, "not found (" .. nA .. " records, " .. nB .. " animals)")
      elseif j.sKind == "read" then
        T.tRec[j.g] = { sGenes = sGenes, sTail = sTwelve:sub(-24) }
        T.nRead = T.nRead + 1
        if j.k then sOut[j.k] = (sOut[j.k] and sOut[j.k] .. ";" or "") .. record(j.g, e, T.tRec[j.g]) end
        drop(j)
      else
        -- (two animals of the exhibits that look the same: which record is whose cannot be told)
        local bTwo = false
        for e2, v in pairs(T.tEx[e] and T.tEx or {}) do if e2 ~= e and v.sex ~= 2 then local okS, s2 = pcall(shown, e2) if okS and s2 == sNow then bTwo = true end end end
        local n = bTwo and 0 or tLib.put(i - 1, j.sGenes, math.floor(j.nAge + (now() - j.t0)), j.sTail, math.floor(ageOf(e)), T.tEx[e] and "" or bits(A:GetAppearancePatternValue(e)) .. bits(A:GetAppearanceColourValue(e)))
        local sAfter = shown(e)
        if n and n > 0 and sAfter and sameGenes(sAfter, j.sGenes) then
          T.nWritten = T.nWritten + 1
          T.tDone[j.g] = true
          if not T.tEx[e] then T.tLook[tostring(A:EntityIDToAnimalGUID(e))] = nil end
          L(j.g:sub(1, 8) .. " has the genes and the age of the other game's (" .. n .. ")")
          drop(j)
          if T.tFrom[j.g] then T.Commit(T.tFrom[j.g]) end
        else again(j, "written in " .. tostring(n) .. " places, not shown") end
      end
    end
    T.sSearch = tostring(s:match("([%d%.]+,%d+)$"))
    L("search: " .. #tRun .. " animal(s), " .. T.sSearch .. " MB, ms")
    for k, x in pairs(sOut) do MPZ.Coop.N.send_to(k, "GENEA|" .. x) end
    return
  end
  if #T.tJobs == 0 then return end
  local t, mine, tRun, s, tBad = now(), nil, {}, "", {}
  for _, j in ipairs(T.tJobs) do
    if #tRun < 5 and t >= j.t then
      mine = mine or liveAll()
      local e = mine[j.g]
      local ok, d = false, nil
      if e then ok, d = pcall(described, e, j.n) end
      if e and ok and d then tRun[#tRun + 1] = { j = j, e = e } s = s .. d else tBad[#tBad + 1] = j end
    end
  end
  for _, j in ipairs(tBad) do again(j, "the animal is not here, or shows no genes") end
  if #tRun > 0 then if tLib.find(s) == 1 then T.tRun = tRun else for _, x in ipairs(tRun) do again(x.j, "no search now") end end end
end
MPZ.Coop.H.GENEQ = function(a)
  if guest() or not T.Ready() then return "OK|GENEQ|0" end
  local mine, r, k = liveAll(), {}, MPZ.Coop.From()
  for g in tostring(a[2] or ""):gmatch("[^,]+") do
    if mine[g] and not plain(mine[g]) and #r < 5 and (not T.tMade[g] or T.tDone[g]) then   -- (one made here that still lacks its own: asked again later)
      if T.tRec[g] then r[#r + 1] = record(g, mine[g], T.tRec[g]) else T.Job({ g = g, sKind = "read", k = k }) end
    end
  end
  if #r > 0 then return "GENEA|" .. table.concat(r, ";") end
  return "OK|GENEQ|0"
end
MPZ.Coop.H.GENEA = function(a)
  if not guest() or not T.Ready() then return "OK|GENEA|0" end
  local n = 0
  for s in tostring(a[2] or ""):gmatch("[^;]+") do
    local g, sGenes, sAge, sTail = s:match("^([^~]+)~([0-3]+)~([%d%.]+)~(%x+)$")
    local nAge = tonumber(sAge)
    -- (only a twin made here is ever changed)
    if g and T.tMade[g] and #sGenes == 72 and #sTail == 24 and nAge and nAge >= 0 and nAge < 1e7 and not T.tDone[g] then
      T.Job({ g = g, sKind = "write", sGenes = sGenes, nAge = nAge, t0 = now(), sTail = sTail:lower() })
      n = n + 1
    end
  end
  return "OK|GENEA|" .. n
end
-- guest: asks for those the animals it made still lack
T.AskGenes = function()
  if not guest() then return end
  local mine, r = liveAll(), {}
  for g in pairs(T.tMade) do
    if mine[g] and plain(mine[g]) then T.tDone[g] = true end
    if #r < 5 and mine[g] and not T.tDone[g] and (T.tAsked[g] or 0) < 12 then
      local bJob = false
      for _, j in ipairs(T.tJobs) do if j.g == g then bJob = true end end
      if not bJob and (T.tAsked[g] or 0) == 11 then T.Lost(g) end
      if not bJob then T.tAsked[g] = (T.tAsked[g] or 0) + 1 r[#r + 1] = g end
    end
  end
  if #r > 0 then MPZ.Coop.N.send("GENEQ|" .. table.concat(r, ",")) end
end
---------------------------------------------------------------- one animal out of storage in several games
-- The host's zoo comes to a guest with what is in its storage, so each game can take the same animal out. The host made a second one for every
-- time a player did, and kept them all when it took out the animal itself (two sharks were four, 28/12/2026). MPZ.Link.tOut tells which animal
-- here stands for the one of that GUID; it outlives a load, not the session. (Exhibits are left as they are: their ids are not unique enough.)
local fTake = function(e) return pcall(MPZ.AnimalSync and MPZ.AnimalSync.tPrev and MPZ.AnimalSync.tPrev["animals:RemoveAnimal"] or A.RemoveAnimal, A, e) end
local function out()   -- shared GUID -> entity, all but those in storage
  local r = {}
  for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do
    local ok, n = pcall(A.GetCurrentLocationType, A, e)
    local g = MPZ.GuidOf(e)
    if g and not (ok and n ~= nil and n == A.CurrentLocationType_TradeCentre) then r[g] = e end
  end
  return r
end
-- itself, or the one made of it (that one may have been stored too, and have one of its own); nil: none is out
local function standIn(g, tHere)
  local t, tSeen = MPZ.Link and MPZ.Link.tOut or {}, {}
  while g and not tSeen[g] do
    if tHere[g] then return g, tHere[g] end
    tSeen[g] = true
    g = t[g]
  end
end
-- host: it took out the animal itself: what was made for a guest's goes (the lists of animals tell the guests)
T.OneEach = function()
  local t = MPZ.Link and MPZ.Link.tOut
  if guest() or not t or next(t) == nil then return end
  local mine = live()
  for g in pairs(t) do
    if mine[g] and T.Describe(mine[g], g) then
      local h, tSeen = t[g], { [g] = true }
      while h and not tSeen[h] do
        tSeen[h] = true
        if mine[h] and not (T.tFrom[h] and T.tFrom[h].sState == "open") then
          local ok, err = fTake(mine[h])
          L("animal " .. g:sub(1, 8) .. " came out of storage here, " .. h:sub(1, 8) .. " made for a guest's goes -> " .. tostring(ok) .. " " .. tostring(err or ""))
          if ok then mine[h] = nil end
        end
        h = t[h]
      end
    end
  end
end
-- guest: two living animals of one name in its habitats, five seconds apart (one made here, and the host's own or another one made here): one stays.
-- Nothing else would take the second away: the lists of names are the same in both games.
T.NoTwice = function()
  if not guest() then return end
  local t, tTwo = {}, {}
  for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat) or {}) do
    local sHere = A:IsAlive(e) and A:EntityIDToAnimalGUID(e)
    sHere = sHere and tostring(sHere) or ""
    if sHere ~= "" then local g = T.tName[sHere] or sHere t[g] = t[g] or {} t[g][#t[g] + 1] = { e = e, s = sHere } end
  end
  for g, r in pairs(t) do
    if #r > 1 then
      tTwo[g] = true
      if T.tTwo and T.tTwo[g] then
        local sKeep = r[1].s   -- (one stays, whatever is known of them)
        for _, x in ipairs(r) do if x.s == T.tHere[g] then sKeep = x.s end end
        for _, x in ipairs(r) do if x.s == g then sKeep = g end end   -- (the host's own, come with its zoo, has its genes already)
        for _, x in ipairs(r) do
          if x.s ~= sKeep and T.tName[x.s] == g then   -- (only what was made here)
            local ok, err = fTake(x.e)
            L("animal " .. g:sub(1, 8) .. " was here twice, one goes -> " .. tostring(ok) .. " " .. tostring(err or ""))
            T.nTwice = (T.nTwice or 0) + 1
            if sKeep == g then T.tHere[g], T.tDone[g] = nil, true end
          end
        end
      end
    end
  end
  T.tTwo = tTwo
end
---------------------------------------------------------------- those a guest brought
-- One exchange, which the host alone ends: it takes the price and says NEWC once every animal is made there with its genes, or says NEWX, takes
-- away what it made, and nothing was paid. Without the genes of all of them nothing starts.
local function say(s, k) if k then MPZ.Coop.N.send_to(k, s) else MPZ.Coop.N.send(s) end end
-- guest: tGuids, what the game had it place. -> false: not for this way (one is not in its habitat or exhibit): its zoo is handed over
-- the first of these that cannot be described yet, nil when all can. (The game lists an animal in its habitat a moment before it is out of its
-- crate: told at that moment it could not be, and the whole zoo was sent for it; seen on 28/12/2026)
T.NotYet = function(tGuids)
  local mine = liveAll()
  for _, g in ipairs(tGuids or {}) do
    local x = MPZ.GuidShared(g)
    local v = mine[x] and T.tEx[mine[x]]
    if not (v and MPZ.Exhibit.Describe(x, v) or not v and mine[x] and T.Describe(mine[x], x)) then return x end
  end
end
T.Give = function(tGuids, nCash, nCc)
  if not guest() or not T.Ready() or T.tGive then return false end
  local mine, r, t = liveAll(), {}, {}
  for _, g in ipairs(tGuids or {}) do
    local x = MPZ.GuidShared(g)
    local v = mine[x] and T.tEx[mine[x]]
    local d
    if v then d = MPZ.Exhibit.Describe(x, v) else d = mine[x] and T.Describe(mine[x], x) end
    if not d then L("animal " .. x:sub(1, 8) .. " cannot go to the host by itself") return false end
    if not t[x] then t[x] = true r[#r + 1] = { g = x, sOwn = tostring(g), s = d, bPlain = plain(mine[x]) } end
  end
  if #r == 0 or #r > 60 then return false end
  T.tGive = { r = r, id = string.format("%.0f", now() * 1000), t = now(), c = nCash or 0, cc = nCc or 0, sPhase = "read" }
  for _, x in ipairs(r) do if not x.bPlain then T.tRec[x.g] = nil T.Job({ g = x.g, sKind = "read" }) end end
  L(#r .. " new animal(s) for the host, their genes are read first")
  return true
end
-- those the host has out already: one stays, where the host has it (made here with the next lists when this game does not have it yet)
local function second(G)
  local nGone = 0
  for _, m in ipairs(G.r or {}) do
    if m.sOut then
      local eOwn, eOther
      for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do
        local g = tostring(A:EntityIDToAnimalGUID(e))
        if g == m.sOwn then eOwn = e elseif MPZ.GuidOf(e) == m.sOut then eOther = e end
      end
      if eOwn then
        local ok, h = pcall(function() return A:GetAssignedHabitatEntityID(eOwn) end)
        if not eOther and ok and h and MPZ.SetSync and MPZ.SetSync.Find(m.sHab) == h then
          if m.sOwn ~= m.sOut then T.Name(m.sOwn, m.sOut) end   -- (put where the host's is)
        else
          local okR, err = fTake(eOwn)
          nGone = nGone + 1
          L("animal " .. m.sOwn:sub(1, 8) .. " is out already in the host's zoo as " .. m.sOut:sub(1, 8) .. ": the second one goes -> " .. tostring(okR) .. " " .. tostring(err or ""))
        end
      end
    end
  end
  if MPZ.Drift then MPZ.Drift.tMine = nil end
  if nGone > 0 and MPZ.Lobby and MPZ.Lobby.Announce then
    pcall(MPZ.Lobby.Announce, "Un animal que vous avez sorti de la réserve est déjà dans le zoo : un autre joueur l'avait sorti avant vous.",
      "An animal you took out of storage is in the zoo already: another player had taken it out before you.")
  end
end
local function giveEnd(bDone, sWhy)
  if T.tGive and not bDone then T.sGaveUp, T.tGaveUp = T.tGive.id, T.tGive end
  local G = T.tGive or {}
  T.tGive = nil
  -- (only when the host has said so for good: given up, the animal this player took out would have gone here with nothing in its place)
  if bDone then
    local okS, errS = pcall(second, G)
    if not okS then L("error " .. tostring(errS)) end
  end
  L(bDone and "the host has all the new animals, nobody loaded the zoo" or "the host did not take the new animals (" .. tostring(sWhy) .. "): this zoo is handed over")
  local f = MPZ.Link and MPZ.Link[bDone and "GiveDone" or "GiveFailed"]
  if f then f(G.c, G.cc) end
end
local function giveTick()
  local G = T.tGive
  if not G then return end
  local t = now() - G.t
  if G.sPhase == "read" then
    for _, x in ipairs(G.r) do
      if not T.tRec[x.g] and not x.bPlain then
        local bJob = false
        for _, j in ipairs(T.tJobs) do if j.g == x.g then bJob = true end end
        if T.tRun then for _, y in ipairs(T.tRun) do if y.j.g == x.g then bJob = true end end end
        if not bJob or t > 120 then giveEnd(false, "the genes of " .. x.g:sub(1, 8) .. " could not be read") end   -- (the host was told nothing yet)
        return
      end
    end
    local mine, n = liveAll(), math.ceil(#G.r / 5)
    G.sPhase, G.t, G.nLeft, G.tIn = "make", now(), n, {}
    for i = 1, n do
      local d, q = {}, {}
      for y = i * 5 - 4, math.min(i * 5, #G.r) do
        local x = G.r[y]
        if not mine[x.g] then giveEnd(false, "one is gone") return end
        d[#d + 1] = x.s if not x.bPlain then q[#q + 1] = T.Record(x.g, mine[x.g]) end
      end
      say(string.format("NEWA|%s|%d|%d|%.0f|%.0f|%s|%s", G.id, i, n, G.c, G.cc, table.concat(d, ";"), table.concat(q, ";")))
    end
  elseif G.sPhase == "make" and t > 120 then
    G.sPhase, G.t = "cancel", now()
    L("no end from the host after two minutes: given up")
    say("NEWX|" .. G.id)
  elseif G.sPhase == "cancel" and t > 330 then giveEnd(false, "no answer") end   -- (it answers once it is back from the hub)
end
-- host: the end of an exchange
local function void(B, sWhy)
  if B.sState ~= "open" then return end
  B.sState = "void"
  L("animals of guest " .. tostring(B.k) .. " not taken: " .. tostring(sWhy))
  local fRemove = MPZ.AnimalSync and MPZ.AnimalSync.tPrev and MPZ.AnimalSync.tPrev["animals:RemoveAnimal"] or A.RemoveAnimal
  local mine = liveAll()
  for g in pairs(B.tMade) do
    T.tFrom[g] = nil
    local v = mine[g] and T.tEx[mine[g]]
    if v then MPZ.Exhibit.Destroy(v.uid) elseif mine[g] then pcall(fRemove, A, mine[g]) end
  end
  say("NEWX|" .. B.id, B.k)
end
local function commit(B)
  if B.sState ~= "open" or B.nGot < B.n then return end
  for g in pairs(B.tMade) do if not T.tDone[g] then return end end
  B.sState = "done"
  if MPZ.Link then
    MPZ.Link.tOut = MPZ.Link.tOut or {}
    -- (all that stood for it before: the one made for a first player may be in storage in its turn when a second one takes out its own copy)
    local tOld = {}
    for g, sHere in pairs(B.tOwn) do
      local h, tSeen = g, { [sHere] = true }
      while h and not tSeen[h] do
        tSeen[h], tOld[h] = true, sHere
        h = MPZ.Link.tOut[h]
      end
    end
    for g, sHere in pairs(tOld) do MPZ.Link.tOut[g] = sHere end
    -- Its original is still in the storage of the host: sold there, or taken out once this session is forgotten, it would be there twice.
    -- (one in storage is in no list of animals: the game finds it by its GUID)
    -- (the text comes from another player: the game is only asked about what looks like a GUID, and only when something is in storage)
    local okS, nStored = pcall(function() return W.park:GetNumberOfAnimalsInTradeCentre() end)
    if MPZ.bTakeStored ~= false and not (okS and nStored == 0) then
      for g, sHere in pairs(tOld) do
        local okE, e = false, nil
        if g:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") then okE, e = pcall(A.AnimalGUIDToEntityID, A, g) end
        if okE and e and e ~= 0 then
          local ok, n = pcall(A.GetCurrentLocationType, A, e)
          if ok and n ~= nil and n == A.CurrentLocationType_TradeCentre then
            local okR, err = fTake(e)
            L("animal " .. g:sub(1, 8) .. ": the one in storage goes, " .. sHere:sub(1, 8) .. " stands for it -> " .. tostring(okR) .. " " .. tostring(err or ""))
          end
        end
      end
    end
  end
  if B.c ~= 0 then pcall(function() W.money:SetCash(W.money:GetCash() + B.c) end) end   -- (below 0: spent; above: it sold animals there)
  if B.cc ~= 0 then pcall(function() W.money:SetConservationCredits(W.money:GetConservationCredits() + B.cc) end) end
  L(string.format("the animals of guest %s are here with their genes: %.0f cash, %.0f credits", tostring(B.k), B.c, B.cc))
  say("NEWC|" .. B.id, B.k)
end
T.Void, T.Commit = void, commit
MPZ.Coop.H.NEWA = function(a)
  if guest() then return "REFUSED|NEWA|guest" end
  local k, id, i, n = MPZ.Coop.From(), tostring(a[2]):match("^%d+$"), math.tointeger(tonumber(a[3])), math.tointeger(tonumber(a[4]))
  local c, cc = tonumber(a[5]), tonumber(a[6])
  if not id or not i or not n or i < 1 or i > n or n > 12 or not c or not cc or not (math.abs(c) < 1e9 and math.abs(cc) < 1e7) then return "REFUSED|NEWA|not understood" end
  local B = T.tBills[k .. "/" .. id]
  if not B then
    if not T.Ready() or MPZ.Link and MPZ.Link.IsPlacing and not MPZ.Link.IsPlacing(k) then return "NEWX|" .. id end   -- (only the player whose turn it is)
    B = { k = k, id = id, n = n, c = c, cc = cc, nGot = 0, tMade = {}, tOwn = {}, tIn = {}, sState = "open" }
    T.tBills[k .. "/" .. id] = B
  end
  if B.sState == "done" then return "NEWC|" .. id elseif B.sState == "void" then return "NEWX|" .. id elseif B.tIn[i] then return "OK|NEWA" end
  B.tIn[i], B.t = true, now()
  if MPZ.Link and MPZ.Link.IsPlacing then MPZ.Link.IsPlacing(k, true) end
  local tGenes, tAll, r, nAn, rOut = {}, {}, {}, 0, {}
  for s in tostring(a[8] or ""):gmatch("[^;]+") do local g, x = s:match("^([^~]+)~(.*)$") if g then tGenes[g] = x end end
  for g in pairs(MPZ.Exhibit and MPZ.Exhibit.List() or {}) do tAll[g] = true end
  for s in tostring(a[7] or ""):gmatch("[^;]+") do
    nAn = nAn + 1
    local g = s:match("^([^~]+)~") or "?"
    local J = tGenes[g] and T.ReadRecord(tGenes[g])
    local dEx = MPZ.Exhibit and MPZ.Exhibit.Read(s)
    local bPlain = dEx ~= nil and dEx.sex == 2
    if nAn > 5 or not J and not bPlain then void(B, "one without its genes") return "OK|NEWA|void" end
    local sOut, eOut = nil, nil
    if not dEx then sOut, eOut = standIn(g, out()) end   -- (looked at again for each: making one takes several frames)
    if sOut and T.tFrom[sOut] and T.tFrom[sOut] ~= B and T.tFrom[sOut].sState == "open" then void(B, "animal " .. g:sub(1, 8) .. " is being made for another player") return "OK|NEWA|void" end
    if tAll[g] then void(B, "animal " .. g:sub(1, 8) .. " is in this zoo already") return "OK|NEWA|void" end
    local e, sHere = nil, nil
    if sOut then
      local okH, sHab = pcall(function() return MPZ.SetSync.Key(A:GetAssignedHabitatEntityID(eOut)) end)
      rOut[#rOut + 1] = g .. "~" .. sOut .. "~" .. (okH and sHab or "-")
      L("animal " .. g:sub(1, 8) .. " of guest " .. tostring(k) .. " is out already" .. (sOut ~= g and ", as " .. sOut:sub(1, 8) or ""))
      goto next
    end
    e, sHere = T.Make(s, true)
    if MPZ.nTwinGen ~= nGen then return "OK|NEWA|stopped" end
    if e then B.tMade[sHere], T.tFrom[sHere] = true, B end
    if B.sState ~= "open" then if e and dEx then MPZ.Exhibit.Destroy(sHere) elseif e then pcall(MPZ.AnimalSync and MPZ.AnimalSync.tPrev and MPZ.AnimalSync.tPrev["animals:RemoveAnimal"] or A.RemoveAnimal, A, e) end return "OK|NEWA|void" end
    if not e then void(B, "animal " .. g:sub(1, 8) .. " could not be made here: " .. tostring(sHere)) return "OK|NEWA|void" end
    r[#r + 1] = g .. "~" .. sHere
    if not dEx then B.tOwn[g] = sHere end
    if bPlain then T.tDone[sHere] = true
    else
      J.g, J.sKind, J.t0 = sHere, "write", now()
      T.Job(J)
    end
    ::next::
  end
  B.nGot, B.t = B.nGot + 1, now()
  say("NEWB|" .. id .. "|" .. table.concat(r, ";") .. "|" .. table.concat(rOut, ";"), k)
  commit(B)
  return "OK|NEWA"
end
-- guest: they are called by the host's names from now on
MPZ.Coop.H.NEWB = function(a)
  local G = T.tGive
  if not guest() or not G or a[2] ~= G.id then return "OK|NEWB|late" end
  for x, y in tostring(a[3] or ""):gmatch("([^~;]+)~([^~;]+)") do
    for _, m in ipairs(G.r) do if m.g == x and not m.sTo then m.sTo = y T.Name(MPZ.GuidHere(x), y) end end
  end
  for x, y, sHab in tostring(a[4] or ""):gmatch("([^~;]+)~([^~;]+)~([^~;]+)") do
    for _, m in ipairs(G.r) do if m.g == x and not m.sTo then m.sOut, m.sHab = y, sHab end end
  end
  if MPZ.Drift then MPZ.Drift.tMine = nil end
  return "OK|NEWB"
end
MPZ.Coop.H.NEWC = function(a)
  local G = T.tGive
  if not guest() then return "REFUSED|NEWC|host" end
  if G and a[2] == G.id then giveEnd(true) elseif T.sGaveUp ~= nil and a[2] == T.sGaveUp and MPZ.Link and MPZ.Link.GivePaid then MPZ.Link.GivePaid(T.tGaveUp.c, T.tGaveUp.cc) T.sGaveUp = nil end
  return "OK|NEWC"
end
MPZ.Coop.H.NEWX = function(a)
  if guest() then
    if T.tGive and a[2] == T.tGive.id and T.tGive.sPhase ~= "read" then giveEnd(false, "refused there") end
    return "OK|NEWX"
  end
  local k, id = MPZ.Coop.From(), tostring(a[2]):match("^%d+$")
  if not id then return "REFUSED|NEWX" end
  local B = T.tBills[k .. "/" .. id]
  if B and B.sState == "done" then return "NEWC|" .. id end   -- (it ended meanwhile)
  if B and B.sState == "open" then void(B, "given up by that player") return "OK|NEWX" end
  T.tBills[k .. "/" .. id] = B or { k = k, id = id, tMade = {}, sState = "void" }
  return "NEWX|" .. id
end

T.State = function() return string.format("twins=%d made=%d read=%d written=%d jobs=%d search=%s", T.Count(), T.nMade, T.nRead, T.nWritten, #T.tJobs, tostring(T.sSearch)) end
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local tAsk = now() + 10
  while MPZ.nTwinGen == nGen do
    if not MPZ.bFrozen and not (MPZ.Link and MPZ.Link.bHold) then
      local ok, err = pcall(T.Step)
      if not ok and err ~= T.sErr then T.sErr = err T.tRun = nil L("error " .. tostring(err)) end
      if now() >= tAsk then tAsk = now() + 10 if next(T.tMade) then pcall(T.AskGenes) end end
      if T.tGive then local okG, errG = pcall(giveTick) if not okG then L("error " .. tostring(errG)) giveEnd(false, "error") end end
      for _, B in pairs(T.tBills) do if B.sState == "open" and now() - (B.t or 0) > 180 then pcall(void, B, "it did not come to an end") end end
    end
    if api.task.YieldFrame() then return end
  end
end)
T.Uninstall = function()
  MPZ.nTwinGen = MPZ.nTwinGen + 1
  if MPZ.Coop and MPZ.Coop.H then for _, k in ipairs({ "TWINQ", "TWINA", "GENEQ", "GENEA", "NEWA", "NEWB", "NEWC", "NEWX" }) do MPZ.Coop.H[k] = nil end end
end
return "twin ready, genes " .. (bLib and "yes" or "no")
