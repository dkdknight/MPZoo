-- The fences, kept the same without a load. Every half minute the host tells what fences stand in its zoo, as a few sums; a guest whose own sums say
-- otherwise twice in a row asks what stands there, and names the places that differ. The host then tells how the fences look at these places
-- (HD.fenceAsk, FENCEFIX in coop.lua). The zoo is only asked for when that did not help. MPZ.bNoFenceSame = true switches it off.
--   FSUM|sum,sum...                      host: its fences, in 8 heaps by their kind
--   FSUMQ|heap                           guest: what is in that one?
--   FSUMA|heap|kind;kind...|no,x,y,z,h1,h2;...|the sum      host: number of the kind, middle of the panel (or the post that holds nothing), height of its two ends
--   FSUMF|heap|the sum|n,n...|x,y,z>x,y,z;...         guest: these of your list are missing here | these stand here only
--   FSUMN|heap                           host: something was built since, another time
-- Tested without the game: fencesame_test.py
if MPZ.FenceSame and MPZ.FenceSame.Uninstall then pcall(MPZ.FenceSame.Uninstall) end
local W = api.world.GetWorldAPIs()
local H, N = MPZ.Coop.H, MPZ.Coop.N
local M = { nEvery = 30, nMost = 40, nMapTiles = 6, tFixed = {}, nFixed = 0, nChanged = 0 }   -- (nMapTiles: how far from the middle of the map the free fences are looked for, in steps of 200 m)
MPZ.FenceSame = M
MPZ.nFenceSameGen = (MPZ.nFenceSameGen or 0) + 1
local nGen, HEAPS = MPZ.nFenceSameGen, 8
local function L(s) MPZ.log("FENCES " .. tostring(s)) end
local function now() return api.time.GetTotalTimeUnscaled() end
local function hash(s) local h = 0 for i = 1, #s do h = (h * 31 + s:byte(i)) % 1000000007 end return h end
local function f3(v) return string.format("%.9g,%.9g,%.9g", v:GetX(), v:GetY(), v:GetZ()) end
-- How long this player has had nothing in hand, in seconds: a fence in hand is read as if it stood there
local tHand = 0
local function still()
  local t, b = now(), false
  pcall(function() b = MPZ.Coop.bBusy or api.undo.IsBusy() or api.undo.IsPreviewingChangeList() end)
  if b or MPZ.bFrozen or MPZ.Link and (MPZ.Link.bHostSyncing or MPZ.Link.bHold) then tHand = t end
  return t - tHand
end
local function wasStill() return now() - tHand end   -- (bBusy says so of the very message being answered: the loop below keeps the time)
-- every panel, and every post that holds nothing: { [heap] = { { kind, x, y, z, its ends, height at each end }, ... } }. nil: another time
local function places(Y)
  local t = {}
  for i = 0, HEAPS - 1 do t[i] = {} end
  local function add(s, p, id, nA, nB) local h = t[hash(s) % HEAPS] h[#h + 1] = { s, p:GetX(), p:GetY(), p:GetZ(), id, tonumber(nA) or 0, tonumber(nB) or 0 } end
  if MPZ.FenceSync and MPZ.FenceSync.Still and not MPZ.FenceSync.Still() then return nil end   -- (a fence may be half replaced)
  local tSeen = {}
  local function fence(o)
    local d = o:GetAllData()
    if not d.nEntityID or tSeen[d.nEntityID] then return end
    tSeen[d.nEntityID] = true
    if d.vBasePosStart and d.vBasePosEnd then
      -- (its two ends in an order of their own: the same panel may be drawn the other way in another game)
      local sA, sB, nA, nB = f3(d.vBasePosStart), f3(d.vBasePosEnd), d.nWorldHeightStart, d.nWorldHeightEnd
      local dX, dZ, dY = d.vBasePosStart:GetX() - d.vBasePosEnd:GetX(), d.vBasePosStart:GetZ() - d.vBasePosEnd:GetZ(), d.vBasePosStart:GetY() - d.vBasePosEnd:GetY()
      local n = math.abs(dX) > 0.1 and dX or math.abs(dZ) > 0.1 and dZ or dY   -- (not by their text: a rounding would turn it round)
      if n > 0 then nA, nB = nB, nA end
      add("fence " .. tostring(d.sBoundaryType) .. (d.oAttachedProp and " with a gate" or ""), (d.vBasePosStart + d.vBasePosEnd) / 2, sA .. ">" .. sB, nA, nB)
    elseif d.vPos and not d.sPropName then
      -- (a post that holds nothing: the posts of a panel are told by it)
      local okP, tOn = pcall(W.habitatboundary.GetPanelsConnectedToControlPost, W.habitatboundary, o)
      if okP and type(tOn) == "table" and next(tOn) == nil then add("fence post", d.vPos, f3(d.vPos) .. ">" .. f3(d.vPos)) end
    end
  end
  -- (one habitat a frame: all of them at once was felt in a big zoo. One that went meanwhile is left out)
  local bStop = false
  for _, e in ipairs(W.habitat:GetHabitats() or {}) do pcall(function()
      local bIs = false
      for _, x in ipairs(W.habitat:GetHabitats() or {}) do if x == e then bIs = true break end end
      if bIs and W.habitat:IsHabitatBoundaryComplete(e) then
        for _, x in pairs(W.habitatboundary:GetBoundaryObjectsForHabitat(W.habitat:GetHabitatIDFromEntityID(e)) or {}) do
          if type(x) == "table" then for o in pairs(x) do if type(o) ~= "number" and type(o) ~= "string" then fence(o) end end end
        end
      end
    end)
    if Y() or MPZ.FenceSync and MPZ.FenceSync.Still and not MPZ.FenceSync.Still() then bStop = true break end
  end
  if bStop then return nil end
  -- ... and the ones that close no habitat, which are in no list of the game: looked for all over the map
  if W.spatial and W.spatial.CylinderQuery then
    local V = require("Vector3")
    for i = -M.nMapTiles, M.nMapTiles do
      for j = -M.nMapTiles, M.nMapTiles do
        pcall(function()
          for _, e in ipairs(W.spatial:CylinderQuery(V:new(i * 200, -1000, j * 200), V:new(i * 200, 3000, j * 200), 150, W.spatial.Flag_HabitatBoundary, 0, 16384) or {}) do
            local bHit, oPanel, oPost = W.habitatboundary:GetBoundaryObjectFromEntity(e)
            local o = bHit and (oPost or oPanel)
            if o then fence(o) end
          end
        end)
      end
      if Y() then return nil end
      if MPZ.FenceSync and MPZ.FenceSync.Still and not MPZ.FenceSync.Still() then return nil end
    end
  end
  return t
end
local function sums(t)
  if t.r then return t.r end   -- (worked out once for each look)
  local r = {}
  for i = 0, HEAPS - 1 do
    local n = 0
    -- (two fences must meet: a hand's breadth is a gap)
    for _, x in ipairs(t[i]) do n = (n + hash(string.format("%s@%d,%d,%d,%d,%d", x[1], math.floor(x[2] * 10 + 0.25), math.floor(x[3] * 10 + 0.25), math.floor(x[4] * 10 + 0.25), math.floor(x[6] * 10 + 0.25), math.floor(x[7] * 10 + 0.25)))) % 1000000007 end
    r[i + 1] = #t[i] .. "/" .. n
  end
  t.r = r
  return r
end
local tNow, tOk, tBad = nil, {}, {}
H.FSUM = function(a)
  if not MPZ.sCoopPeer or not tNow then return "OK|FSUM" end
  local mine, i = sums(tNow), 0
  for s in tostring(a[2] or ""):gmatch("[^,]+") do
    i = i + 1
    local sBoth = s .. " " .. tostring(mine[i])
    if mine[i] and s ~= mine[i] and tOk[i] ~= sBoth then
      if tBad[i] == sBoth then N.send("FSUMQ|" .. i) else tBad[i] = sBoth end   -- (the same difference twice, half a minute apart)
    else tBad[i] = nil end
  end
  return "OK|FSUM"
end
H.FSUMQ = function(a)
  local i = math.tointeger(tonumber(a[2]))
  local t = tNow and i and tNow[i - 1]
  if MPZ.sCoopPeer or not t or #t > 6000 then return "REFUSED|FSUMQ" end
  local r, tNo, tNames = {}, {}, {}
  for k, x in ipairs(t) do
    if not tNo[x[1]] then tNames[#tNames + 1] = x[1] tNo[x[1]] = #tNames end
    r[k] = string.format("%d,%.3f,%.3f,%.3f,%.2f,%.2f", tNo[x[1]], x[2], x[3], x[4], x[6], x[7])
  end
  return "FSUMA|" .. i .. "|" .. table.concat(tNames, ";") .. "|" .. table.concat(r, ";") .. "|" .. sums(tNow)[i]
end
-- the fences of one list that have none like them, at most 6 cm away and as high, in the other (a rounding of a height is no difference)
M.Unpaired = function(t1, t2)
  local tAt, r = {}, {}
  local function key(s, x, z) return s .. "@" .. x .. "," .. z end
  for _, p in ipairs(t2) do local k = key(p[1], math.floor(p[2]), math.floor(p[4])) tAt[k] = tAt[k] or {} table.insert(tAt[k], { p[2], p[3], p[4], p[6] or 0, p[7] or 0 }) end
  for _, p in ipairs(t1) do
    local best, nBest, tIn
    for i = -1, 1 do for j = -1, 1 do
      local l = tAt[key(p[1], math.floor(p[2]) + i, math.floor(p[4]) + j)]
      for n, q in ipairs(l or {}) do
        local d = math.max(math.abs(q[1] - p[2]), math.abs(q[2] - p[3]), math.abs(q[3] - p[4]))
        if d < 0.06 and math.abs(q[4] - (p[6] or 0)) < 0.06 and math.abs(q[5] - (p[7] or 0)) < 0.06 and (not nBest or d < nBest) then best, nBest, tIn = n, d, l end
      end
    end end
    if best then table.remove(tIn, best) else r[#r + 1] = p end
  end
  return r
end
H.FSUMA = function(a)
  local i = math.tointeger(tonumber(a[2]))
  local t = tNow and i and tNow[i - 1]
  if not MPZ.sCoopPeer or not t or wasStill() < 1 then return "OK|FSUMA" end
  local sSum, sMine = tostring(a[5]), sums(tNow)[i]
  if tBad[i] ~= sSum .. " " .. sMine then return "OK|FSUMA" end   -- (one of the two changed since)
  tBad[i] = nil
  local tNames, tHost = {}, {}
  for s in tostring(a[3] or ""):gmatch("[^;]+") do tNames[#tNames + 1] = s end
  for no, x, y, z, h1, h2 in tostring(a[4] or ""):gmatch("(%d+),([^,;]+),([^,;]+),([^,;]+),([^,;]+),([^,;]+)") do tHost[#tHost + 1] = { tNames[tonumber(no)] or "?", tonumber(x) or 0, tonumber(y) or 0, tonumber(z) or 0, "", tonumber(h1) or 0, tonumber(h2) or 0, n = #tHost + 1 } end
  local tMissing, tExtra = M.Unpaired(tHost, t), M.Unpaired(t, tHost)
  if #tMissing + #tExtra == 0 then tOk[i] = sSum .. " " .. sMine return "OK|FSUMA" end   -- (roundings)
  local tN, tF, tAt, bTold, bDid = {}, {}, {}, false, false
  for _, l in ipairs({ tExtra, tMissing }) do for _, p in ipairs(l) do
    if #tN + #tF >= M.nMost then break end   -- (the rest at the next look)
    local s = string.format("%s@%d,%d,%d", p[1], math.floor(p[2] + 0.5), math.floor(p[3] + 0.5), math.floor(p[4] + 0.5))
    local f = M.tFixed[s]
    if f and now() - f.t > 600 then f = nil end
    if f and f.n >= 2 then bTold = true bDid = bDid or M.nChanged ~= f.c end   -- (put right twice, and still not the same)
    tAt[s] = f or { n = 0, c = M.nChanged }
    if p.n then tN[#tN + 1] = p.n else tF[#tF + 1] = p[5] end
  end end
  local p = tMissing[1] or tExtra[1]
  M.sLast = string.format("%d fence(s) missing here, %d here only, e.g. %s at %.1f %.1f %.1f", #tMissing, #tExtra, p[1], p[2], p[3], p[4])
  L(M.sLast)
  if bTold then
    -- (told how it looks, this game had nothing to change: they are the same, but for what is measured here)
    if not bDid then tOk[i] = sSum .. " " .. sMine L("... nothing to change there: they count as the same") return "OK|FSUMA" end
    if MPZ.Drift and MPZ.Drift.bAuto and MPZ.Drift.Ask then if MPZ.Drift.Ask("fences: " .. M.sLast) then tOk[i] = sSum .. " " .. sMine end end   -- (asked for once, not every minute; not now: at a later look)
    return "OK|FSUMA"
  end
  for s, f in pairs(tAt) do f.n, f.t = f.n + 1, now() M.tFixed[s] = f end
  M.tLast = M.tLast or {} M.tLast[i] = tAt
  N.send("FSUMF|" .. i .. "|" .. sSum .. "|" .. table.concat(tN, ",") .. "|" .. table.concat(tF, ";"))
  return "OK|FSUMA"
end
H.FSUMN = function(a)   -- (this one does not count)
  local i = math.tointeger(tonumber(a[2]))
  for _, f in pairs(M.tLast and i and M.tLast[i] or {}) do f.n = math.max(0, f.n - 1) end
  if M.tLast and i then M.tLast[i] = nil end
  return "OK|FSUMN"
end
H.FSUMF = function(a)
  local i = math.tointeger(tonumber(a[2]))
  local t = tNow and i and tNow[i - 1]
  if MPZ.sCoopPeer or not i then return "REFUSED|FSUMF" end
  if not t or wasStill() < 1 or sums(tNow)[i] ~= a[3] then return "FSUMN|" .. i end
  local tAt = {}
  local function add(s) for x in tostring(s):gmatch("[^>;]+") do if #tAt < 400 and x:find("^%-?%d[%d%.e%+%-]*,%-?%d[%d%.e%+%-]*,%-?%d[%d%.e%+%-]*$") then tAt[#tAt + 1] = x end end end
  for n in tostring(a[4] or ""):gmatch("%d+") do local p = t[tonumber(n)] if p then add(p[5]) end end
  add(a[5] or "")
  if #tAt > 0 then
    M.nFixed = M.nFixed + 1
    L("the fences of a guest are put right at " .. #tAt .. " place(s)")
    MPZ.Coop.FenceAsk(MPZ.Coop.From(), table.concat(tAt, ";"))   -- (that guest alone: another one may have a fence in hand there)
  end
  return "OK|FSUMF"
end
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local bAway
  local Y = function() still() bAway = MPZ.bFrozen return api.task.YieldFrame() or MPZ.nFenceSameGen ~= nGen end
  local tNext = now() + 25
  while MPZ.nFenceSameGen == nGen do
    if now() >= tNext and still() > 2 and not MPZ.bNoFenceSame then
      local ok, r = pcall(places, function() return Y() or bAway end)   -- (not while this zoo is in the background)
      if MPZ.nFenceSameGen ~= nGen then return end
      if ok and r and still() > 2 then
        tNow = r
        if not MPZ.sCoopPeer then N.send("FSUM|" .. table.concat(sums(r), ",")) end
      elseif not ok then L("error " .. tostring(r)) end
      tNext = now() + (MPZ.sCoopPeer and M.nEvery * 2 / 3 or M.nEvery)
    end
    if Y() then return end
  end
end)
M.Uninstall = function()
  MPZ.nFenceSameGen = MPZ.nFenceSameGen + 1
  for _, k in ipairs({ "FSUM", "FSUMQ", "FSUMA", "FSUMN", "FSUMF" }) do H[k] = nil end
  MPZ.FenceSame = nil
end
return "fences compared"
