-- The genes and the age of a lookalike (driftsync.lua): the game's functions show them and set none, so they are put in its memory by
-- mpzgene.dll (src/mpzgene.c), which looks for the animal by all that is known about it. A search reads some gigabytes in a thread of its
-- own; the game goes on. Without the library, or when an animal is not found, the lookalike keeps the genes the game gave it.
--   GENEQ|guid,guid...                      a guest asks the host for those of the animals it made lookalikes of
--   GENEA|guid~72 genes~age~12 more;...     the answer; also from a guest to the host, for the animals it brought from the hub (NEWA)
-- GUIDs are the host's. The genes: digits 0 to 3 for A to D; the 12 more, in hexadecimal, belong to the living animal and have no known name.
-- MPZ.bNoGenes = true switches all of it off.
if MPZ.Gene and MPZ.Gene.Uninstall then pcall(MPZ.Gene.Uninstall) end
local W = api.world.GetWorldAPIs()
local A = W.animals
local M = { tJobs = {}, tDone = {}, tAsked = {}, tPend = {}, tRec = {}, nRead = 0, nWritten = 0 }
MPZ.Gene = M
MPZ.nGeneGen = (MPZ.nGeneGen or 0) + 1
local nGen = MPZ.nGeneGen
MPZ.tReal = MPZ.tReal or {}   -- guest: its own animals that have a lookalike at the host (GUID here)
local function L(s) MPZ.log("GENE " .. tostring(s)) end
local function now() return api.time.GetTotalTimeUnscaled() end
local tLib = MPZ.tGeneLib
if tLib == nil then
  tLib = {}
  for _, f in ipairs({ "find", "state", "text", "word", "put" }) do
    local ok, x = pcall(package.loadlib, (MPZ.sBase:gsub("/", "\\")) .. "mpzgene.dll", "mpzg_" .. f)
    if ok and type(x) == "function" then tLib[f] = x else tLib = false break end
  end
  MPZ.tGeneLib = tLib
  L(tLib and "library ready" or "mpzgene.dll is not there: lookalikes keep the genes the game gives them")
end

local function live()
  local r = {}
  for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat) or {}) do
    local g = A:EntityIDToAnimalGUID(e)
    g = g ~= nil and tostring(g) or ""
    if g ~= "" and A:IsAlive(e) then r[MPZ.tTwin and MPZ.tTwin[g] or g] = e end
  end
  return r
end
-- the 72 digits, zeros for the two dozens the game does not show; nil when it shows something else than expected
local tFour = { "tSize", "tLongevity", "tFertility", "tImmunity" }
local function shown(e)
  local t, r = A:GetGenes(e), {}
  if type(t) ~= "table" then return nil end
  for _, k in ipairs(tFour) do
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
local function sameGenes(a, b) return a:sub(1, 24) == b:sub(1, 24) and a:sub(37, 60) == b:sub(37, 60) end
local function bits(v) return string.format("%08x", (string.unpack("<I4", string.pack("<f", v)))) end
-- What the library looks for. A lookalike was given its colour and pattern after it was made, and that changes the living animal only: the
-- game's record keeps the first ones (MPZ.tFirstLook) until put writes them too. Every other try goes by those shown now.
local function described(e, nTry)
  local s, t = shown(e), MPZ.tFirstLook and MPZ.tFirstLook[tostring(A:EntityIDToAnimalGUID(e))]
  if not t or (nTry or 0) % 2 == 1 then t = { A:GetAppearancePatternValue(e), A:GetAppearanceColourValue(e) } end
  return s and string.format("%08x", e) .. "," .. bits(t[1]) .. "," .. bits(t[2]) .. "," .. s .. ";", s
end
local function text()
  local n, t = tLib.text(), {}
  for i = 0, (n - 1) // 8 do t[#t + 1] = string.pack("<i8", tLib.word(i)) end
  return table.concat(t):sub(1, n)
end

local function add(j) j.n, j.t = 0, 0 for _, x in ipairs(M.tJobs) do if x.g == j.g and x.sKind == j.sKind then return end end M.tJobs[#M.tJobs + 1] = j end
local function record(g, e, r) return g .. "~" .. r.sGenes .. "~" .. string.format("%.1f", (tonumber(tostring(A:GetAge(e))) or 0) * 3600) .. "~" .. r.sTail end
local function drop(j) for i, x in ipairs(M.tJobs) do if x == j then table.remove(M.tJobs, i) break end end if j.sKind == "write" then M.tPend[j.g] = nil end end
local function again(j, sWhy)
  j.n, j.t = j.n + 1, now() + 5 * (j.n + 1)
  if j.n >= 4 then L(j.g:sub(1, 8) .. " given up (" .. j.sKind .. "): " .. sWhy) drop(j) end
end
-- one search for up to five animals; its result is used in the frame it is seen in, on the game's own thread
local function step()
  if M.tRun then
    if tLib.state() == 1 then return end
    local tRun, s = M.tRun, text()
    M.tRun = nil
    local mine, i, sOut = live(), 0, {}
    for id, nA, nB, sGenes, sAge, sTwelve in s:gmatch("(%x+),(%d+),(%d+),(%d*),([%d%.%-]+),(%x*);") do
      i = i + 1
      local x = tRun[i]
      local j, e = x.j, mine[x.j.g]
      local sNow = e == x.e and shown(e) or nil
      if not sNow then again(j, "the animal is not here")
      elseif nA == "0" or nB == "0" then again(j, "not found (" .. nA .. " records, " .. nB .. " animals)")
      elseif j.sKind == "read" then
        local r = { sGenes = sGenes, sTail = sTwelve:sub(-24) }
        M.tRec[j.g] = r
        M.nRead = M.nRead + 1
        sOut[#sOut + 1] = record(j.g, e, r)
        drop(j)
      else
        local n = tLib.put(i - 1, j.sGenes, j.nAge, j.sTail, math.floor((tonumber(tostring(A:GetAge(e))) or 0) * 3600),
          bits(A:GetAppearancePatternValue(e)) .. bits(A:GetAppearanceColourValue(e)))
        local ok, sAfter = pcall(shown, e)
        if n and n > 0 and ok and sAfter and sameGenes(sAfter, j.sGenes) then
          M.nWritten = M.nWritten + 1
          M.tDone[j.g] = true
          if MPZ.tFirstLook then MPZ.tFirstLook[tostring(A:EntityIDToAnimalGUID(e))] = nil end
          L(j.g:sub(1, 8) .. " has the genes and the age of the original (" .. n .. ")")
          drop(j)
        else again(j, "written in " .. tostring(n) .. " places, not shown") end
      end
    end
    L("search: " .. #tRun .. " animal(s), " .. tostring(s:match("([%d%.]+,%d+)$")) .. " MB, ms")
    if #sOut > 0 then MPZ.Coop.N.send("GENEA|" .. table.concat(sOut, ";")) end
    return
  end
  local t, mine = now(), nil
  local tRun, s = {}, ""
  for _, j in ipairs(M.tJobs) do
    if #tRun < 5 and t >= j.t then
      mine = mine or live()
      local e = mine[j.g]
      local ok, d = pcall(described, e or 0, j.n)
      if e and ok and d then tRun[#tRun + 1] = { j = j, e = e } s = s .. d else tRun.tBad = tRun.tBad or {} tRun.tBad[#tRun.tBad + 1] = j end
    end
  end
  for _, j in ipairs(tRun.tBad or {}) do again(j, "the animal is not here, or shows no genes") end
  if #tRun > 0 then if tLib.find(s) == 1 then M.tRun = tRun else for _, x in ipairs(tRun) do again(x.j, "no search now") end end end
end

-- guest: its own animal, known as g at the host, has a lookalike there now
M.Share = function(g) if tLib and not MPZ.bNoGenes then add({ g = g, sKind = "read" }) end end
-- host: a lookalike of a guest's animal: that guest tells its genes in a moment; until then nobody else gets those the game gave it
M.Expect = function(g) if tLib and not MPZ.bNoGenes then M.tPend[g] = now() + 90 end end
MPZ.Coop.H.GENEQ = function(a)
  if MPZ.sCoopPeer or not tLib or MPZ.bNoGenes then return "OK|GENEQ|0" end
  local mine, r = live(), {}
  for g in tostring(a[2] or ""):gmatch("[^,]+") do
    if mine[g] and (M.tPend[g] or 0) < now() then
      if M.tRec[g] then r[#r + 1] = record(g, mine[g], M.tRec[g]) else add({ g = g, sKind = "read" }) end
    end
  end
  if #r > 0 then return "GENEA|" .. table.concat(r, ";") end
  return "OK|GENEQ|0"
end
MPZ.Coop.H.GENEA = function(a)
  if not tLib or MPZ.bNoGenes then return "OK|GENEA|0" end
  local n, tIs = 0, {}
  for gHere, g in pairs(MPZ.tTwin or {}) do if not MPZ.tReal[gHere] then tIs[g] = true end end
  for s in tostring(a[2] or ""):gmatch("[^;]+") do
    local g, sGenes, sAge, sTail = s:match("^([^~]+)~([0-3]+)~([%d%.]+)~(%x+)$")
    -- (only an animal made here for another one is ever changed)
    if g and #sGenes == 72 and #sTail == 24 and tonumber(sAge) and not M.tDone[g] and (MPZ.sCoopPeer and tIs[g] or not MPZ.sCoopPeer and M.tPend[g]) then
      add({ g = g, sKind = "write", sGenes = sGenes, nAge = math.floor(tonumber(sAge)), sTail = sTail:lower() })
      if not MPZ.sCoopPeer then M.tPend[g] = now() + 90 end
      n = n + 1
    end
  end
  return "OK|GENEA|" .. n
end
-- guest: asks for those it still lacks
M.Ask = function()
  local mine, r = live(), {}
  for gHere, g in pairs(MPZ.tTwin or {}) do
    if #r < 5 and mine[g] and not MPZ.tReal[gHere] and not M.tDone[g] and (M.tAsked[g] or 0) < 3 then
      local bJob = false
      for _, j in ipairs(M.tJobs) do if j.g == g then bJob = true end end
      if not bJob then M.tAsked[g] = (M.tAsked[g] or 0) + 1 r[#r + 1] = g end
    end
  end
  if #r > 0 then MPZ.Coop.N.send("GENEQ|" .. table.concat(r, ",")) end
end
M.Step = function()
  local ok, err = pcall(step)
  if not ok and err ~= M.sErr then M.sErr = err M.tRun = nil L("error " .. tostring(err)) end
end
if tLib then
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    local tAsk = now() + 10
    while MPZ.nGeneGen == nGen do
      if not (MPZ.Link and (MPZ.Link.bInHub or MPZ.Link.bHold)) and not MPZ.bNoGenes then
        M.Step()
        if MPZ.sCoopPeer and now() >= tAsk then tAsk = now() + 15 pcall(M.Ask) end
      end
      if api.task.YieldFrame() then return end
    end
  end)
end
M.Uninstall = function()
  MPZ.nGeneGen = MPZ.nGeneGen + 1
  MPZ.Coop.H.GENEQ, MPZ.Coop.H.GENEA = nil, nil
end
return "gene ready"
