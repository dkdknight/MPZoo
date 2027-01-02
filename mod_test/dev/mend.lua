-- The placed parts, kept the same without a load. When driftsync.lua saw twice that a guest's zoo does not hold the host's parts, the whole zoo
-- was sent again, for one bench. Here the guest says what stands in each square of its zoo, the host tells what stands in those that differ, and
-- only the parts that differ are taken away, moved or made. The zoo is asked for, as before, when that did not help.
--   MENDQ|x,z,count,sum;...|n            guest -> host: the squares (64 m) of its zoo; the number of the question
--   MENDL|squares|names|id,n,x,y,z;...|n|id,...   host -> guest: the parts of the squares that differ (the lists as in IDS|LIST), and among
--                                        them those the host changed without being able to say so: described again even if they stand there
--   MENDW|id,...|id,...                  guest -> host: made here, please | moved, please. The host answers with ordinary PARTS messages
--   MENDX|reason                         host -> guest: this cannot be done part by part
--   MENDN                                host -> guest: something was changed that this guest may not have, look now
-- What the comparison cannot see (a part turned, raised, painted where it stands) is only put right when one of the two sides knows of it: M.Want
-- here, M.Force at the host's.
-- What was built here and is not told or not answered yet is never taken away. Tested without the game: mend_test.py
if MPZ.Mend and MPZ.Mend.Uninstall then pcall(MPZ.Mend.Uninstall) end
local W = api.world.GetWorldAPIs()
local PL, PU, TRF = W.placement, W.scenery_puppets, W.transform
local M = { nCell = 64, nMost = 300, nRuns = 0, nMade = 0, nGone = 0, nMoved = 0, tRuns = {}, tWant = {}, tWantGone = {}, tForced = {}, tForce = {}, nSeq = 0 }
MPZ.Mend = M
MPZ.nMendGen = (MPZ.nMendGen or 0) + 1
local nGen = MPZ.nMendGen
local function L(s) MPZ.log("MEND " .. tostring(s)) end
local function now() return api.time.GetTotalTimeUnscaled() end
local function C() return MPZ.Coop and MPZ.Coop.Mend end
local function hash(s) local h = 0 for i = 1, #s do h = (h * 31 + s:byte(i)) % 1000000007 end return h end
local function int(x) return math.floor(x + 0.5) end
local nWrong = 1000000007   -- (a sum no square can have: the host tells what stands in it)
-- this guest's zoo is about to be shared (its new animals, or something it built that cannot be told): nothing of it is touched
local function sharing() return MPZ.Drift and MPZ.Drift.Sharing and MPZ.Drift.Sharing() or false end

-- The game gives one and the same part with other capitals from one game to the next ("Plant_Foxglove_Small_01", "plant_foxglove_small_01"): every
-- name is compared in small letters. Two plants, a poster and a sign were made again at every comparison, and the zoo was sent (issue 23).
-- the parts that stand in this zoo, with their places: not what a tool only shows. Spread over frames. nil: the session ended meanwhile
M.List = function()
  local r, last, id = {}, 0, 1
  if not C() then return nil end
  while id <= 30000 and id <= last + 8000 do
    for _ = 1, 1500 do
      local s = PL:GetPartResourceName(id)
      if s then last = id end
      if s and C().name(s) then   -- (what a player places: a piece of a ride or of an entrance is not one)
        local ok, p = pcall(function()
          if PL.HasCommittedData and not PL:HasCommittedData(id) then return nil end
          local e = PU:PlacementIDToEntityID(id)
          return e and TRF:CalculateWorldPosition(e)
        end)
        if ok and p then r[id] = { id = id, s = s:lower(), x = p:GetX(), y = p:GetY(), z = p:GetZ() } end
      end
      id = id + 1
    end
    coroutine.yield()
    if MPZ.nMendGen ~= nGen or not C() then return nil end
  end
  return r
end
local function cellOf(p) return math.floor(p.x / M.nCell) .. "," .. math.floor(p.z / M.nCell) end
-- { ["x,z"] = "count,sum" }. The places are rounded to the metre: one on the edge of a metre makes its square looked at for nothing, no more
M.Cells = function(t)
  local n, h, r = {}, {}, {}
  for _, p in pairs(t) do
    local c = cellOf(p)
    n[c] = (n[c] or 0) + 1
    h[c] = ((h[c] or 0) + hash(p.s) + int(p.x) * 7919 + int(p.z) * 104729) % 1000000007
  end
  for c, x in pairs(n) do r[c] = x .. "," .. h[c] end
  return r
end
local function cellsText(t) local r = {} for c, s in pairs(t) do r[#r + 1] = c .. "," .. s end table.sort(r) return table.concat(r, ";") end
local function cellsRead(s)
  local r = {}
  for x, z, n, h in tostring(s or ""):gmatch("(%-?%d+),(%-?%d+),(%d+),(%d+)") do r[x .. "," .. z] = n .. "," .. h end
  return r
end
local function listText(t)
  local tNo, tNames, r = {}, {}, {}
  for _, p in ipairs(t) do
    if not tNo[p.s] then tNames[#tNames + 1] = p.s tNo[p.s] = #tNames end
    r[#r + 1] = string.format("%d,%d,%.2f,%.2f,%.2f", p.id, tNo[p.s], p.x, p.y, p.z)
  end
  return table.concat(tNames, ";") .. "|" .. table.concat(r, ";")
end
local function listRead(sNames, sList)
  local tNames, r = {}, {}
  for x in tostring(sNames or ""):gmatch("[^;]+") do tNames[#tNames + 1] = x:lower() end
  for sId, n, x, y, z in tostring(sList or ""):gmatch("(%d+),(%d+),(%-?[%d%.]+),(%-?[%d%.]+),(%-?[%d%.]+)") do
    local s, id = tNames[tonumber(n)], math.tointeger(tonumber(sId))
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if s and id and x and y and z then r[#r + 1] = { id = id, s = s, x = x, y = y, z = z } end
  end
  return r
end
-- Pairs the parts of the two lists: the nearest of a kind first, no further than bNear allows (the ground can put a part a little higher or
-- lower in another game); those whose numbers say they are the same come before. ids: number here -> number there. Returns pairs { mine, theirs }, mine left over, theirs left over
M.Pair = function(mine, theirs, ids)
  local g, r, lM, lT = {}, {}, {}, {}
  for _, p in ipairs(mine) do g[p.s] = g[p.s] or { {}, {} } g[p.s][1][#g[p.s][1] + 1] = p end
  for _, p in ipairs(theirs) do g[p.s] = g[p.s] or { {}, {} } g[p.s][2][#g[p.s][2] + 1] = p end
  for _, x in pairs(g) do
    local d, tAt = {}, {}
    for j, b in ipairs(x[2]) do local c = int(b.x) .. "," .. int(b.z) tAt[c] = tAt[c] or {} table.insert(tAt[c], j) end
    for i, a in ipairs(x[1]) do
      for dx = -1, 1 do for dz = -1, 1 do
        for _, j in ipairs(tAt[(int(a.x) + dx) .. "," .. (int(a.z) + dz)] or {}) do
          local b = x[2][j]
          local n = math.max(math.abs(a.x - b.x), math.abs(a.z - b.z))
          if n < 0.3 and math.abs(a.y - b.y) < 1.5 then d[#d + 1] = { n = ids and ids[a.id] == b.id and -1 or int((n + math.abs(a.y - b.y)) * 100), i = i, j = j } end
        end
      end end
    end
    table.sort(d, function(p, q) if p.n ~= q.n then return p.n < q.n end if p.i ~= q.i then return p.i < q.i end return p.j < q.j end)
    local uM, uT = {}, {}
    for _, c in ipairs(d) do if not uM[c.i] and not uT[c.j] then uM[c.i], uT[c.j] = true, true r[#r + 1] = { x[1][c.i], x[2][c.j] } end end
    for i, a in ipairs(x[1]) do if not uM[i] then lM[#lM + 1] = a end end
    for j, b in ipairs(x[2]) do if not uT[j] then lT[#lT + 1] = b end end
  end
  table.sort(lM, function(a, b) return a.id < b.id end) table.sort(lT, function(a, b) return a.id < b.id end)
  return r, lM, lT
end

---------------------------------------------------------------- the guest
-- asks, unless something is still on its way. true: asked, or about to be
M.Ask = function()
  local c = C()
  if not c or not (MPZ.Link and MPZ.Link.sRole == "guest") then return false end
  if M.nAsked and now() - M.nAsked < 20 then return true end
  M.nAsked = now()
  -- (as a message of this game to itself: done between two actions of the others, with nothing held in a tool's preview)
  local q = MPZ.Coop.tInject
  q[#q + 1] = { k = 0, s = "MEND|" }
  return true
end
-- ... without waiting for a difference in the count. Too soon after the last time: at the next comparison (driftsync.lua)
M.Now = function()
  if M.nAsked and now() - M.nAsked < 5 then M.bAgain = true return end
  M.nAsked, M.bAgain = nil, false
  M.Ask()
end
M.Again = function() if M.bAgain then M.Now() end end
-- This player changed a part, or took one away (tPlace: where it stood), that has no number at the host's: said once the lists are compared
M.Want = function(id, sName, tPlace)
  sName = tostring(sName):lower()
  if tPlace == nil then M.tWant[id] = { s = sName, n = M.nSeq }
  elseif #M.tWantGone < 300 then M.tWant[id] = nil M.tWantGone[#M.tWantGone + 1] = { s = tostring(tPlace.s):lower(), x = tPlace.x, y = tPlace.y, z = tPlace.z, n = M.nSeq } end
  M.Now()
end
-- whether it did not help: said so by the host, or three times in five minutes and the zoos still differ
M.Failed = function()
  local n = 0
  for _, t in ipairs(M.tRuns) do if now() - t < 300 then n = n + 1 end end
  return M.sFail ~= nil or n >= 3
end
-- driftsync.lua asks for the zoo while the parts differ. When they may differ in a way it cannot see, the zoo is asked for here (bOwed), and again
-- as long as driftsync.lua says it is too early
local function owed()
  local D = MPZ.Drift
  if not M.bOwed or not D or not D.Ask or sharing() then return end
  local n = D.nAsked
  D.Ask("parts that could not be put right one by one: " .. tostring(M.sFail))
  if D.nAsked ~= n then M.bOwed = false end
end
local function fail(sWhy)
  M.sFail = sWhy
  L("not put right part by part: " .. sWhy)
  if M.bBlind then M.bOwed = true owed() end
end
M.Same = function() if not M.bOwed and (#M.tRuns > 0 or M.sFail) then M.tRuns, M.sFail = {}, nil end end
M.Again = function() owed() if M.bAgain then M.Now() end end
MPZ.Coop.H.MEND = function()
  if MPZ.Coop.From() ~= 0 or not (MPZ.Link and MPZ.Link.sRole == "guest") then return "REFUSED|MEND" end
  local c = C()
  local function later() M.bAgain = true return "OK|MEND|later" end
  if sharing() or c.busy(1) then return later() end   -- (what was built here is not told or not answered yet)
  c.hands()
  M.nSeq = M.nSeq + 1
  M.tSnap = nil
  local t = M.List()
  if not t then return "REFUSED|MEND|stopped" end
  if sharing() or c.busy(1) then return later() end
  M.tSnap = t
  M.tRuns[#M.tRuns + 1] = now()
  if #M.tRuns > 10 then table.remove(M.tRuns, 1) end
  M.nRuns = M.nRuns + 1
  local tC = M.Cells(t)
  local function look(p) local x = cellOf(p) tC[x] = (tC[x] or "0"):match("^%d+") .. "," .. nWrong end
  for id in pairs(M.tWant) do if t[id] then look(t[id]) end end
  for _, w in ipairs(M.tWantGone) do look(w) end
  L("the parts are compared: the host is asked for those of the squares that differ")
  MPZ.Coop.N.send("MENDQ|" .. cellsText(tC) .. "|" .. M.nSeq)
  return "OK|MEND"
end
-- the host changed parts it has no number for in this game: looked at now, even if the count is the same
MPZ.Coop.H.MENDN = function(a)
  if not (MPZ.Link and MPZ.Link.sRole == "guest") then return "REFUSED|MENDN|only the host" end
  M.Now()
  return "OK|MENDN"
end
-- why a part cannot be made again from what is said of it: it holds more than that
M.Keeps = function(id, e)
  if W.facilities:IsFacility(e) then return "a facility" end   -- (its shop, its animals, its pipes)
  local S, sWhy = W.scenery, nil
  pcall(function() if S:IsAnimalMemorial(e) then sWhy = "a memorial" end end)
  -- (every information board can hold a picture of the player's: only one that does cannot be said. What it teaches follows it: M.Board)
  pcall(function()
    if not S:IsAdvertPropData(id) and not S:IsCustomTexturePropData(id, e) then return end
    sWhy = "a picture"
    if not S:IsAdvertPropData(id) and W.education:IsEducationSource(e) and W.scenery_customisables:CustomTextureActive(id) == false then sWhy = nil end
  end)
  return sWhy
end
-- what an information board teaches, told once more after the board (setsync.lua sees these two calls and tells the others)
M.IsBoard = function(id) local ok, b = pcall(function() return W.education:IsEducationSource(PU:PlacementIDToEntityID(id)) end) return ok and b == true end
M.Board = function(id)
  pcall(function()
    local e = PU:PlacementIDToEntityID(id)
    if not e or not W.education:IsEducationSource(e) then return end
    local d = W.education:GetEducationSourceData(e)
    if type(d.sSpecies) ~= "string" or d.sSpecies == "" then return end
    W.education:SetEducationSourceSpecies(e, d.sSpecies)
    if not d.bContentTypeUnset and type(d.nContentTypeIndex) == "number" then W.education:SetEducationSourceContentTypeIndex(e, d.nContentTypeIndex) end
  end)
end
MPZ.Coop.H.MENDL = function(a)
  if not (MPZ.Link and MPZ.Link.sRole == "guest") then return "REFUSED|MENDL|only the host" end
  for sId in tostring(a[6] or ""):gmatch("%d+") do M.tForced[math.tointeger(tonumber(sId)) or 0] = true end   -- (kept until it is done)
  local c, tSnap, nSeq = C(), M.tSnap, M.nSeq
  if tonumber(a[5]) ~= nSeq or not tSnap then
    if next(M.tForced) then M.bAgain = true end
    return "REFUSED|MENDL|not asked"
  end
  M.tSnap = nil
  if sharing() then M.bAgain = true return "OK|MENDL|later" end
  c.hands()
  -- The host answered with what it had when it read the question, and all it did before that is done here by now: its list is compared with what
  -- stands here now. What this player does meanwhile is no difference: it is never taken away (only what stood here at the question is).
  local tNow = M.List()
  if not tNow then return "REFUSED|MENDL|stopped" end
  if sharing() then M.bAgain = true return "OK|MENDL|later" end
  local tIn, theirs, mine = {}, listRead(a[3], a[4]), {}
  for s in tostring(a[2]):gmatch("%-?%d+,%-?%d+") do tIn[s] = true end
  for id, p in pairs(tNow) do if tIn[cellOf(p)] then mine[#mine + 1] = p end end
  local ids, tMap = MPZ.Coop.IdsOf(1), {}
  local tRev = {} for id in pairs(tNow) do if ids[id] then tRev[ids[id]] = id end end
  local function same(id, n)   -- these two are one part
    if tRev[n] and tRev[n] ~= id and ids[tRev[n]] == n then ids[tRev[n]] = false end
    ids[id], tRev[n] = n, id
    tMap[#tMap + 1] = n .. ":" .. id
  end
  local r, lM, lT = M.Pair(mine, theirs, ids)
  for _, x in ipairs(r) do same(x[1].id, x[2].id) end   -- (all of them told: a wrong number at the host's is not seen from here)
  local tHere, tGiven, nFixed = {}, {}, 0
  for _, p in ipairs(lM) do tHere[p.id] = p end
  local tLeft = {} for _, q in ipairs(lT) do tLeft[q.id] = q end
  local function nearest(p, l, fnOk)
    local x, d
    for _, q in pairs(l) do
      local n = (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 + (q.y - p.y) ^ 2
      if q.s == p.s and fnOk(q) and (not d or n < d or n == d and q.id < x.id) then x, d = q, n end
    end
    return x
  end
  -- what this player changed and the host could not be told: it is now, with the host's number
  local tSay, tMemo, tGone, tBoard = {}, { tMemo = {} }, {}, {}
  M.bBlind = next(M.tWant) ~= nil or #M.tWantGone > 0 or next(M.tForced) ~= nil
  local tWant, tWantGone = M.tWant, M.tWantGone
  M.tWant, M.tWantGone = {}, {}
  for id, w in pairs(tWant) do
    local p, n = tNow[id], nil
    if p and p.s == w.s then
      if tHere[id] then
        local q = ids[id] and tLeft[ids[id]] or not ids[id] and nearest(p, tLeft, function(q) return not tRev[q.id] end) or nil
        if q and q.s == p.s then n = q.id tLeft[n] = nil same(id, n) end
      elseif tIn[cellOf(p)] then n = ids[id] end   -- (it stands where the host has it: turned, painted)
      if tHere[id] or n then
        if not n then tMemo[id] = true end
        local ok, s, sWhy = pcall(M.Describe, id, n ~= nil, tMemo)
        tHere[id] = nil   -- (whatever comes of it, this player's part stays)
        if ok and s then tSay[#tSay + 1] = s tGiven[n or 0] = true if not n then tBoard[#tBoard + 1] = id end
        else L("not told: " .. tostring(ok and sWhy or s)) c.uncovered("a part that could not be told to the host") return "OK|MENDL|shared" end
      elseif w.n >= nSeq then M.tWant[id] = w M.bAgain = true end   -- (changed since the question)
    end
  end
  for _, w in ipairs(tWantGone) do
    local b = false
    for n, q in pairs(tLeft) do
      if q.s == w.s and math.abs(q.x - w.x) < 0.3 and math.abs(q.z - w.z) < 0.3 and math.abs(q.y - w.y) < 1.5 then tGone[#tGone + 1] = n .. "~" .. q.s tLeft[n] = nil b = true break end
    end
    if not b and w.n >= nSeq then M.tWantGone[#M.tWantGone + 1] = w M.bAgain = true end
  end
  -- what is to be done here
  local tMove, tMake, tDel, tMakeName, nOf = {}, {}, {}, {}, {}
  local function old(p)   -- it stood here when the host was asked, and is told to the host
    local o = tSnap[p.id]
    return o and o.s == p.s and math.abs(o.x - p.x) + math.abs(o.z - p.z) + math.abs(o.y - p.y) < 0.1 and not c.sent(p.id)
  end
  for _, x in ipairs(r) do if M.tForced[x[2].id] and not tGiven[x[2].id] then tMove[#tMove + 1] = x[2].id end end
  for n, q in pairs(tLeft) do   -- a part this game knows by the host's number, that stands elsewhere: moved
    local id = tRev[n]
    if id and tNow[id].s == q.s then tMove[#tMove + 1] = n tHere[id], tLeft[n] = nil, nil end
  end
  local function free(p) return not ids[p.id] and old(p) end
  for _, q in pairs(tLeft) do nOf[q.s] = nOf[q.s] or { 0, 0 } nOf[q.s][1] = nOf[q.s][1] + 1 end
  for _, p in pairs(tHere) do if nOf[p.s] and free(p) then nOf[p.s][2] = nOf[p.s][2] + 1 end end
  local tNo = {} for n in pairs(tLeft) do tNo[#tNo + 1] = n end table.sort(tNo)
  for _, n in ipairs(tNo) do
    local q = tLeft[n]
    -- (moved without a number: the one part of its kind that is left here. Moved, it keeps what is not said of it)
    local p = (M.tForced[n] or nOf[q.s][1] == 1 and nOf[q.s][2] == 1) and nearest(q, tHere, free) or nil
    if p then same(p.id, n) tHere[p.id] = nil tMove[#tMove + 1] = n else tMake[#tMake + 1] = n tMakeName[q.s] = true end
  end
  M.tForced = {}
  local sNo
  for id, p in pairs(tHere) do
    if old(p) then
      tDel[#tDel + 1] = id .. "~" .. p.s
      if tMakeName[p.s] then sNo = sNo or M.Keeps(id, PU:PlacementIDToEntityID(id)) end
    end
  end
  table.sort(tDel) table.sort(tMove)
  for i = 1, #tMap, 1000 do MPZ.Coop.N.send("IDMAP|" .. table.concat(tMap, ",", i, math.min(#tMap, i + 999))) end
  if #tSay > 0 then c.tell(1, "PARTS|" .. table.concat(tSay, "\30"), true) for _, id in ipairs(tBoard) do M.Board(id) end end
  if #tGone > 0 then c.tell(1, "DELETE|" .. table.concat(tGone, ","), true) end
  if #tSay + #tGone > 0 then L("told to the host, now that it has a number for it: " .. #tSay .. " changed, " .. #tGone .. " taken away") end
  L(#mine .. " parts here, " .. #theirs .. " at the host's: " .. #tDel .. " to take away, " .. #tMove .. " moved, " .. #tMake .. " to make")
  if #tDel + #tMove + #tMake > M.nMost then fail("too many") return "OK|MENDL|too many" end
  if sNo then fail(sNo .. " to be made again") return "OK|MENDL|" .. sNo end   -- (nothing is taken away then)
  if #tMove + #tMake > 0 then MPZ.Coop.N.send("MENDW|" .. table.concat(tMake, ",") .. "|" .. table.concat(tMove, ",")) end
  if #tDel > 0 then
    local res = tostring(c.delete({ "DELETE", table.concat(tDel, ","), sKey = a.sKey }))
    L("taken away: " .. res:sub(1, 120))
    if res:sub(1, 2) == "OK" then M.nGone = M.nGone + #tDel else fail("could not take away") end
  end
  M.nMade, M.nMoved = M.nMade + #tMake, M.nMoved + #tMove
  if MPZ.Drift then MPZ.Drift.tMine = nil end   -- (worked out again before the next comparison)
  return "OK|MENDL"
end
MPZ.Coop.H.MENDX = function(a)
  if not (MPZ.Link and MPZ.Link.sRole == "guest") then return "REFUSED|MENDX|only the host" end
  fail("the host cannot say it: " .. tostring(a[2]):sub(1, 80))
  return "OK|MENDX"
end

---------------------------------------------------------------- the host
-- parts (numbers of this game) that guest k may not have as they are here: told again, whatever the comparison says
M.Force = function(k, tIds)
  local t = M.tForce[k] or {}
  M.tForce[k] = t
  for _, id in ipairs(tIds or {}) do t[id] = true end
  MPZ.Coop.N.send_to(k, "MENDN|")
end
MPZ.Coop.H.MENDQ = function(a)
  if not (MPZ.Link and MPZ.Link.sRole == "host") then return "REFUSED|MENDQ|only a guest asks" end
  local k = MPZ.Coop.From()
  C().hands()
  local t = M.List()
  if not t then return "REFUSED|MENDQ|stopped" end
  local mine, theirs, tIn, tCells, r = M.Cells(t), cellsRead(a[2]), {}, {}, {}
  for c, s in pairs(mine) do if theirs[c] ~= s then tIn[c] = true end end
  for c in pairs(theirs) do if mine[c] == nil then tIn[c] = true end end
  local tF = {}
  for id in pairs(M.tForce[k] or {}) do if t[id] then tF[#tF + 1] = id tIn[cellOf(t[id])] = true end end
  M.tForce[k] = nil
  for c in pairs(tIn) do tCells[#tCells + 1] = c end
  table.sort(tCells)
  for _, p in pairs(t) do if tIn[cellOf(p)] then r[#r + 1] = p end end
  table.sort(r, function(x, y) return x.id < y.id end)
  L("guest " .. k .. " asks: " .. #tCells .. " squares differ, " .. #r .. " parts in them")
  C().tell(k, "MENDL|" .. table.concat(tCells, ";") .. "|" .. listText(r) .. "|" .. (math.tointeger(tonumber(a[3])) or 0) .. "|" .. table.concat(tF, ","), true)
  return "OK|MENDQ"
end
-- what a standing part looks like, as the message of a player who places it (or moves it) says it. nil and why when that would not be all of it
M.Describe = function(id, bMove, tMemo)
  local s = PL:GetPartPresentedResourceName(id) or PL:GetPartResourceName(id)
  local e = PU:PlacementIDToEntityID(id)
  if type(s) ~= "string" or not e then return nil, "gone" end
  if not C().name(s) then return nil, "not a part a player places (" .. s .. ")" end
  local sKeeps = not bMove and M.Keeps(id, e)
  if sKeeps then return nil, sKeeps .. " (" .. s .. ")" end
  local t = TRF:CalculateWorldTransform(e)
  local v, q = t:GetPos(), t:GetOr()
  local f, u = q:GetF(), q:GetU()
  local okS, d = pcall(W.scenery.GetPartScaleData, W.scenery, id)
  local r = { v:GetX(), v:GetY(), v:GetZ(), f:GetX(), f:GetY(), f:GetZ(), u:GetX(), u:GetY(), u:GetZ(), okS and type(d) == "table" and tonumber(d.nScale) or 1 }
  for i = 1, 10 do if r[i] ~= r[i] or math.abs(r[i]) > 1e6 then return nil, "no place" end r[i] = string.format("%.9g", r[i]) end
  local p = { obj = { GetPlacementPartID = function() return id end } }
  if MPZ.PartSet then MPZ.PartSet.FromCopy(p, id) end
  local sHead = bMove and "MOVE|\3" .. id .. "\4" or "PLACE|" .. id .. "|" .. s
  return ((sHead .. "|" .. table.concat(r, "|") .. C().text(p) .. C().group(nil, id, tMemo)):gsub("|", "\29")), nil, p
end
MPZ.Coop.H.MENDW = function(a)
  if not (MPZ.Link and MPZ.Link.sRole == "host") then return "REFUSED|MENDW|only a guest asks" end
  local k, t, n, sNo, tMade = MPZ.Coop.From(), {}, 0, nil, {}
  local tMemo = { tMemo = {} }
  C().hands()   -- (a part held in a tool is where it stands, not where the tool shows it)
  for sId in tostring(a[2] or ""):gmatch("%d+") do tMemo[math.tointeger(tonumber(sId)) or 0] = true end   -- (that guest has none of them: no use to name them as neighbours)
  for i = 2, 3 do
    for sId in tostring(a[i] or ""):gmatch("%d+") do
      local id = math.tointeger(tonumber(sId))
      n = n + 1
      if n > M.nMost then break end
      if id and MPZ.Coop.Exists(id) and (not PL.HasCommittedData or PL:HasCommittedData(id)) then
        if i == 3 and MPZ.Coop.TheirId(k, id) == nil then goto next end
        local ok, s, sWhy = pcall(M.Describe, id, i == 3, tMemo)
        if ok and s then t[#t + 1] = s if i == 2 then tMade[#tMade + 1] = id end else sNo = sNo or tostring(ok and sWhy or s) end
      end
      ::next::
      if n % 40 == 0 then coroutine.yield() if MPZ.nMendGen ~= nGen then return "REFUSED|MENDW|stopped" end end
    end
  end
  if #t > 0 then C().tell(k, "PARTS|" .. table.concat(t, "\30"), true) for _, id in ipairs(tMade) do M.Board(id) end end   -- (in one message: the parts of a building find their group in it)
  M.nMade = M.nMade + #t
  L("guest " .. k .. " lacks " .. n .. " parts: " .. #t .. " described" .. (sNo and ", not all: " .. sNo or ""))
  if sNo then MPZ.Coop.N.send_to(k, "MENDX|" .. (sNo:gsub("[|%c]", " "):sub(1, 80))) end
  return "OK|MENDW"
end

M.State = function() return string.format("mend runs=%d made=%d gone=%d moved=%d fail=%s", M.nRuns, M.nMade, M.nGone, M.nMoved, tostring(M.sFail)) end
M.Uninstall = function()
  MPZ.nMendGen = MPZ.nMendGen + 1
  if MPZ.Coop and MPZ.Coop.H then for _, s in ipairs({ "MEND", "MENDN", "MENDQ", "MENDL", "MENDW", "MENDX" }) do MPZ.Coop.H[s] = nil end end
  if MPZ.Mend == M then MPZ.Mend = nil end
end
return "mend ready"
