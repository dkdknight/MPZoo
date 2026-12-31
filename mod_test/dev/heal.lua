-- The paths, the ground and the lakes, kept the same without a load. Where something was built, the host asks each guest, once nobody builds any
-- more, whether it looks the same there; what differs in one player's zoo is put right piece by piece, from the host's. The zoo is only shared, as
-- before, when that did not help. MPZ.bNoHeal = true switches it off. Tested without the game: heal_test.py
--   SAMEQ|number|places|picture    the host: does it look like this there?  (answered in coop.lua: OK|SAMEQ|number|SAME or OTHER)
--   HEALQ|why|x,y,z x,y,z...       a guest: something went wrong there, look at it ("lakes": at the lakes)
--   HEAL|number|x,y,z;x,y,z...     the host: what do the paths and the ground look like there in your zoo?
--   HEALA|number|picture|places of the pieces of path|the piece under each ray       the guest's answer (picture: see HD.volPrint in coop.lua)
-- The host compares it with its own zoo and sends that guest what is missing, as it was built (PATH, OUTLINE, LAKE), a DELCHUNK of the pieces of path
-- too many, and a brush that levels the ground where it is higher or lower (TERRAIN); then it looks again.
if MPZ.Heal and MPZ.Heal.Uninstall then pcall(MPZ.Heal.Uninstall) end
local HD, H, N = MPZ.Coop.Look, MPZ.Coop.H, MPZ.Coop.N
local M = { tJobs = {}, tPaths = {}, tLakeMsg = {}, tGaveUp = {}, tLakeTry = {}, tShared = {}, tSaid = {}, tLater = {}, tMiss = {}, tWait = {}, nDone = 0, nGiven = 0 }
MPZ.Heal = M
MPZ.nHealGen = (MPZ.nHealGen or 0) + 1
local nGen = MPZ.nHealGen
local Vector3 = require("Vector3")
local nRounds, nMostBrush = 10, 40
local function L(s) MPZ.log("HEAL " .. tostring(s)) end
local function now() return api.time.GetTotalTimeUnscaled() end
local function split(s, c) local t = {} for x in (tostring(s or "") .. c):gmatch("(.-)%" .. c) do t[#t + 1] = x end return t end
local function xyz(s) local x, y, z = tostring(s):match("^([^,]+),([^,]+),([^,]+)") x, y, z = tonumber(x), tonumber(y), tonumber(z) if x and y and z and math.abs(x) + math.abs(y) + math.abs(z) < 1e6 then return { x = x, y = y, z = z } end end
local function text(p) return string.format("%.3f,%.3f,%.3f", p.x, p.y, p.z) end
-- ------------------------------------------------------------ what was built, as it was told (host)
M.Note = function(s)
  local c = s:match("^%u+")
  if s:sub(1, 9) == "LAKE|add|" then M.tLakeMsg[#M.tLakeMsg + 1] = s if #M.tLakeMsg > 60 then table.remove(M.tLakeMsg, 1) end end
  local t = (c == "PATH" or c == "OUTLINE") and M.tPaths or nil
  if not t then return end
  local a, e = split(s, "|"), { s = s, tAt = {} }
  if c == "PATH" then
    e.tAt[1] = xyz(a[2])
    for sP in (a[7] or ""):gmatch("[^;]+") do e.tAt[#e.tAt + 1] = xyz(sP) end
    e.tAt[#e.tAt + 1] = xyz(a[3])
    e.nNear = 4
  else e.tAt[1], e.nNear = xyz(HD.outPts(a[2], table.concat(a, "|", 6, 15))), 12 end
  if #e.tAt == 0 then return end
  t[#t + 1] = e
  if #t > 300 then table.remove(t, 1) end
end
-- how far a place is from what a message built, seen from above
local function far(e, p)
  local best = 1e9
  for i = 1, #e.tAt do
    local a, b = e.tAt[i], e.tAt[i + 1] or e.tAt[i]
    local dx, dz = b.x - a.x, b.z - a.z
    local n = dx * dx + dz * dz
    local f = n > 0 and math.max(0, math.min(1, ((p.x - a.x) * dx + (p.z - a.z) * dz) / n)) or 0
    local d = math.sqrt((a.x + f * dx - p.x) ^ 2 + (a.z + f * dz - p.z) ^ 2)
    if d < best then best = d end
  end
  return best
end
-- is it still there in this zoo? (what was taken back or demolished since is not given to anybody)
local function there(e)
  for i = 1, #e.tAt do
    local a, b = e.tAt[i], e.tAt[i + 1] or e.tAt[i]
    if HD.volUnder((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2) then return true end
  end
  return false
end
-- ------------------------------------------------------------ two pictures compared
-- the rays of a picture: { x, y (of the place looked at), z, p = height of the path, s = its covering, g = height of the ground }
M.Rays = function(sPts, sPict)
  local sItems, sNames = tostring(sPict):match("^(.-)#(.*)$")
  if not sItems then return nil end
  local tNames, t, i = split(sNames, ","), {}, 0
  local tI = {} for s in sItems:gmatch("%S+") do tI[#tI + 1] = s end
  local nPlace = 0
  for sP in tostring(sPts):gmatch("[^;]+") do
    local v = xyz(sP)
    if not v then return nil end
    nPlace = nPlace + 1
    for a = -3, 3 do for b = -3, 3 do
      i = i + 1
      local sPath, sG = (tI[i] or ""):match("^([^@]*)@?(.*)$")
      local sY, sNo = (sPath or ""):match("^([^!]+)!(%d+)$")
      t[i] = { n = nPlace, a = a, b = b, x = v.x + a * 0.9 + 0.07, y = v.y, z = v.z + b * 0.9 + 0.07, p = tonumber(sY or ""), s = sNo and tNames[tonumber(sNo)], g = tonumber(sG or "") }
    end end
  end
  return i == #tI and t or nil
end
-- -> { missing, extra, other = rays whose path is not the host's; ground = rays whose ground is not }, how many matter, how many rays
M.Compare = function(tH, tG)
  local r, nBad = { missing = {}, extra = {}, other = {}, ground = {}, nSmall = 0 }, 0
  for i, h in ipairs(tH) do
    local g = tG[i]
    local bPath = true
    if h.p and not g.p then r.missing[#r.missing + 1] = i
    elseif g.p and not h.p then r.extra[#r.extra + 1] = i
    elseif h.p and (math.abs(h.p - g.p) > 0.15 or h.s ~= g.s) then r.other[#r.other + 1] = i
    else bPath = false end
    local d = h.g and g.g and math.abs(h.g - g.g) or 0
    if d > 0.25 then r.nSmall = r.nSmall + 1 end   -- (what SAMEQ calls another ground)
    if bPath then nBad = nBad + 1
    else
      if d > 1.5 then nBad = nBad + 1 end
      if d > (h.p and 1.5 or 0.4) then r.ground[#r.ground + 1] = i end
    end
  end
  return r, nBad, #tH
end
-- The next places to look at: those that differ, and what lies beside them where the difference reaches their edge (a path is longer than what was
-- looked at). -> text, how many are new
M.Next = function(job, tH, r)
  local tN, tSide, t, nNew = {}, {}, {}, 0
  for _, l in ipairs({ r.missing, r.extra, r.other, r.ground }) do for _, i in ipairs(l) do
    local h = tH[i]
    tN[h.n] = (tN[h.n] or 0) + 1
    for _, x in ipairs({ { h.a == 3, 1, 0 }, { h.a == -3, -1, 0 }, { h.b == 3, 0, 1 }, { h.b == -3, 0, -1 } }) do
      if x[1] then local s = h.n .. "," .. x[2] .. "," .. x[3] tSide[s] = (tSide[s] or 0) + 1 end
    end
  end end
  local tP = {}
  for sP in job.sPts:gmatch("[^;]+") do tP[#tP + 1] = xyz(sP) end
  for i, p in ipairs(tP) do if (tN[i] or 0) >= 2 then t[#t + 1] = p end end
  for i, p in ipairs(tP) do for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
    if #t < 12 and #job.tSeen < 60 and (tSide[i .. "," .. d[1] .. "," .. d[2]] or 0) >= 2 then
      local q, bSeen = { x = p.x + d[1] * 6.3, y = p.y, z = p.z + d[2] * 6.3 }, false
      for _, o in ipairs(job.tSeen) do if math.abs(o.x - q.x) < 3.2 and math.abs(o.z - q.z) < 3.2 then bSeen = true break end end
      if not bSeen then t[#t + 1] = q job.tSeen[#job.tSeen + 1] = q nNew = nNew + 1 end
    end
  end end
  local s = {} for i, p in ipairs(t) do s[i] = text(p) end
  return table.concat(s, ";"), nNew
end
-- ------------------------------------------------------------ the guest's side
H.HEAL = function(a)
  if not MPZ.sCoopPeer or #tostring(a[3]) > 600 then return "REFUSED|HEAL" end
  HD.calm()
  local sPict = HD.volPrint(a[3])
  local tRays, tChunk, tNo, tOf = M.Rays(a[3], sPict) or {}, {}, {}, {}
  for i, r in ipairs(tRays) do
    tOf[i] = ""
    if r.p then
      local e = MPZ.Coop.ChunkAt(Vector3:new(r.x, r.p, r.z))
      if e and not tNo[e] then
        local p = api.world.GetWorldAPIs().transform:CalculateWorldPosition(e)
        tChunk[#tChunk + 1] = text({ x = p:GetX(), y = p:GetY(), z = p:GetZ() })
        tNo[e] = #tChunk
      end
      tOf[i] = e and tNo[e] or ""
    end
  end
  return "HEALA|" .. tostring(a[2]) .. "|" .. sPict .. "|" .. table.concat(tChunk, ";") .. "|" .. table.concat(tOf, ",")
end
-- ------------------------------------------------------------ the host's side
M.Look = function(sWhy, s, bLakes)   -- something may be different: looked at as soon as nobody builds
  L("looked for in the background: " .. tostring(sWhy):sub(1, 160))
  if bLakes then M.Lakes() end
  local tP = {}
  for sP in tostring(s or ""):gmatch("%-?%d+%.?%d*,%-?%d+%.?%d*,%-?%d+%.?%d*") do if #tP < 6 then tP[#tP + 1] = sP end end
  -- (nobody knows where: nothing can be looked at, the zoo has to be shared)
  if #tP == 0 and not bLakes then L("... where is not known") return false end
  if MPZ.sCoopPeer then N.send("HEALQ|" .. tostring(sWhy):gsub("[|%c]", " "):sub(1, 120) .. "|" .. table.concat(tP, " "))
  else
    if #tP > 0 then HD.touched("TERRAIN " .. table.concat(tP, " ")) end
  end
  return true
end
H.HEALQ = function(a)
  if MPZ.sCoopPeer or (a[2] or "") == "" then return "REFUSED|HEALQ" end
  if a[2] == "lakes" and not MPZ.bNoHeal then HD.lakesAsk()
  elseif MPZ.bNoHeal or not M.Look("a guest: " .. tostring(a[2]), a[3]) then HD.uncovered("a guest: " .. tostring(a[2]):sub(1, 120), HD.from()) end
  return "OK|HEALQ"
end
-- guest k has other paths or another ground around these places. -> true: it is dealt with, nobody has to be told
M.Start = function(k, tPts)
  if MPZ.bNoHeal or MPZ.sCoopPeer then return false end
  if M.tJobs[k] then return true end   -- (its places are looked at again: HD.sameBack)
  -- (it was given up and that guest is told to load the zoo: not again meanwhile. Loaded since: tGaveUp is empty, see below)
  if now() - (M.tGaveUp[k] or -1e9) < 180 then return true end
  local t = {}
  for i, p in ipairs(tPts) do if i <= 8 then t[i] = text(p) end end
  if #t == 0 then return false end
  M.nNo = (M.nNo or 0) + 1
  M.tJobs[k] = { sPts = table.concat(t, ";"), no = M.nNo, n = 0, nSame = 0, tNext = now(), tUsed = {}, tSeen = {} }
  for i, p in ipairs(tPts) do if i <= 8 then M.tJobs[k].tSeen[i] = { x = p.x, y = p.y, z = p.z } end end
  L("guest " .. k .. ": its paths and its ground are put right around " .. M.tJobs[k].sPts)
  return true
end
local function give(k, s, sKey) M.nGiven = M.nGiven + 1 HD.tell(k, s, sKey == nil and HD.key() or sKey) end   -- (sKey: that name, or false for none)
   -- (named like any change, undosync.lua)
local function over(k, job, bOk, sWhy)
  M.tJobs[k] = nil
  local x = M.tLakeTry[k]
  -- (the ground is another one now: two more tries for the lake; it was the same: the one that was left)
  if x and x.bGround == true then x.bGround, x.n, x.tAgain = "done", job.bGave and 1 or x.n, now() + 2 end
  L("guest " .. k .. ": " .. (bOk == "nearly" and "left as it is, only the ground is a little higher or lower" or bOk and "as the host's again" or "NOT put right") .. " after " .. job.n .. " look(s), " .. tostring(sWhy))
  if job.bGave then M.Settle() end
  if bOk then if bOk == true then M.nDone = M.nDone + 1 end return end
  -- (the zoo was loaded for the same places already, and they still do not look the same: loading it once more would not help)
  local t, bNew, nT = M.tShared[k] or {}, false, now()
  M.tShared[k] = t
  for sP in job.sPts:gmatch("[^;]+") do
    local p = xyz(sP)
    local s = p and math.floor(p.x / 4 + 0.5) .. "," .. math.floor(p.z / 4 + 0.5)
    if s and nT - (t[s] or -1e9) > 1800 then t[s] = nT bNew = true end
  end
  if not bNew then
    L("guest " .. k .. ": the zoo was sent for these places before, not again")
    if nT - (M.tSaid[k] or -1e9) < 1800 then return end   -- (told once in a while, not at each thing built beside it)
    M.tSaid[k] = nT
    if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Un chemin ou le sol reste un peu différent chez un joueur, à un endroit. Le zoo n'est pas renvoyé pour cela.", "A path or the ground stays a little different at one place in a player's zoo. The zoo is not sent again for it.") end
    return
  end
  M.tGaveUp[k] = now()
  HD.uncovered("the paths or the ground of a guest could not be put right", k)
end
-- What was given is in the guest's list of steps and not in the host's: an undo across it asked the host for a step it does not have, and the
-- zoo was sent. What is older than the repair is settled for everybody (as after FENCEFIX). Done from a message of its own, when nothing is in hand.
M.Settle = function()
  local q = MPZ.Coop.tInject
  if q and not M.bSettle then M.bSettle = true q[#q + 1] = { k = 0, s = "HEALEND" } end
end
H.HEALEND = function()
  if MPZ.sCoopPeer or HD.from() ~= 0 or not M.bSettle then return "OK|HEALEND" end
  M.bSettle = nil
  HD.calm()
  if HD.settle then HD.settle() end
  return "OK|HEALEND"
end
-- the paths: -> how many messages went
local function fixPaths(k, job, r, tH, tG, tChunk, tOf)
  local n, tDel, tGone, tGood = 0, {}, {}, {}
  for i, h in ipairs(tH) do if h.p and tG[i].p and math.abs(h.p - tG[i].p) <= 0.15 and h.s == tG[i].s and tOf[i] then tGood[tOf[i]] = true end end
  local function del(c) if c and tChunk[c] and not tGood[c] and not tGone[c] then tGone[c] = true tDel[#tDel + 1] = text(tChunk[c]) end end
  -- a piece this zoo has nothing of: it goes
  for _, i in ipairs(r.extra) do
    local c = tOf[i]
    local p = tChunk[c]
    if p then
      local nVol, y = HD.volUnder(p.x, p.y, p.z)
      if not nVol or math.abs(y - p.y) >= 0.8 then del(c) end
    end
  end
  -- what is missing, or of another kind: what was told when it was built is told again, the newest first. The second time what stands there goes before.
  local tLeft, tSend = {}, {}
  for _, l in ipairs({ r.missing, r.other }) do for _, i in ipairs(l) do tLeft[i] = l == r.other and "o" or "m" end end
  for j = #M.tPaths, 1, -1 do
    local e, nHit = M.tPaths[j], 0
    if #tSend < 3 and (job.tUsed[e] or 0) < 2 then
      for i in pairs(tLeft) do if far(e, tH[i]) < e.nNear then nHit = nHit + 1 end end
      if nHit > 0 and there(e) then
        for i, s in pairs(tLeft) do if far(e, tH[i]) < e.nNear then if s == "o" and job.tUsed[e] then del(tOf[i]) end tLeft[i] = nil end end
        job.tUsed[e] = (job.tUsed[e] or 0) + 1
        table.insert(tSend, 1, e.s)
      end
    end
  end
  if #tDel > 0 then give(k, "DELCHUNK|" .. table.concat(tDel, ";")) n = n + 1 end
  for _, s in ipairs(tSend) do give(k, s) n = n + 1 end
  return n
end
-- the ground: the brush of the terrain tool that levels, set to the host's height at each ray
local function fixGround(k, job, r, tH, tG)
  local e = HD.encList
  local sFlags = e(7, true, false, false, true, true, HD.lakesOff(), false)
  local n = math.min(#r.ground, nMostBrush)
  -- (the worst first)
  table.sort(r.ground, function(a, b) local x, y = math.abs(tH[a].g - tG[a].g), math.abs(tH[b].g - tG[b].g) if x ~= y then return x > y end return a < b end)
  local sKey
  for j = 1, n do
    if j % 20 == 1 then sKey = HD.key() end   -- (the brushes of one edit have one name)
    local i = r.ground[j]
    local h, g = tH[i], tG[i]
    -- (a wide brush first, for a hill or a hole, then narrower ones: a wide one also moves the ground beside, and two of them undid each other's work)
    local nSize = math.max(1, math.min(4 / job.n, math.abs(h.g - g.g) + 0.5))
    local bMore = j < n and j % 20 ~= 0
    give(k, "TERRAIN|" .. sFlags .. "|AddPlaneFlattenWithLakeSupportToChangeList|" .. e(7, nil, Vector3:new(h.x, (h.g + g.g) / 2, h.z), nSize + 0.0, 1.0, Vector3:new(0, 1, 0), Vector3:new(h.x, h.g, h.z), 1)
      .. "|h|||" .. (bMore and "+" or ""), sKey)
  end
  if n > 0 then give(k, "CKPT", false) end
  return n
end
H.HEALA = function(a)
  local k = HD.from()
  local job = not MPZ.sCoopPeer and M.tJobs[k]
  if not job or tostring(job.no) ~= a[2] or not job.bAsked then return "OK|HEALA" end
  job.bAsked = nil
  HD.calm()
  -- (something was built there between the question and the answer: what the guest saw is older than what stands here)
  if job.bTouched and (job.nRedo or 0) < 20 then job.bTouched, job.nRedo, job.tNext = nil, (job.nRedo or 0) + 1, now() + 3 return "OK|HEALA" end
  local tH, tG = M.Rays(job.sPts, HD.volPrint(job.sPts)), M.Rays(job.sPts, a[3])
  if not tH or not tG or #tH ~= #tG then over(k, job, false, "the pictures can't be compared") return "OK|HEALA" end
  local r, nBad, nAll = M.Compare(tH, tG)
  job.n = job.n + 1
  local nFew = math.max(2, nAll // 25)
  local s = #r.missing .. " missing, " .. #r.extra .. " too many, " .. #r.other .. " other, ground " .. #r.ground .. " of " .. nAll
  L("guest " .. k .. ", look " .. job.n .. ": " .. s)
  local function rest() return nBad <= nFew and "nearly" end
  local bPath = #r.missing + #r.extra + #r.other > nFew
  local sNext, nNew = M.Next(job, tH, r)
  if nNew == 0 and nBad <= nFew and #r.ground <= nFew then over(k, job, r.nSmall <= nFew or "nearly", s) return "OK|HEALA" end
  -- (not better three times in a row: it is left, and told)
  local nScore = (#r.missing + #r.extra + #r.other) * 10 + #r.ground
  if job.nBest and nScore >= job.nBest then job.nSame = job.nSame + 1 else job.nBest, job.nSame = nScore, 0 end
  if nNew > 0 then job.nBest, job.nSame, job.nMore = nil, 0, (job.nMore or 0) + 1 end   -- (more is looked at: not to be compared)
  if job.n >= nRounds + (job.nMore or 0) or job.nSame >= 3 then over(k, job, rest(), s) return "OK|HEALA" end
  local tChunk, tOf = {}, {}
  for _, x in ipairs(split(a[4], ";")) do tChunk[#tChunk + 1] = xyz(x) end
  for i, x in ipairs(split(a[5], ",")) do tOf[i] = tonumber(x) end
  local n = 0
  if bPath then n = fixPaths(k, job, r, tH, tG, tChunk, tOf) end
  if n == 0 then n = fixGround(k, job, r, tH, tG) end
  if n > 0 then job.bGave = true end
  if n == 0 and nNew == 0 then over(k, job, rest(), "nothing to give: " .. s) return "OK|HEALA" end
  if sNext ~= "" then job.sPts = sNext end
  job.tNext = now() + 5
  return "OK|HEALA"
end
M.LakesSame = function(k) local x = M.tLakeTry[k] M.tLakeTry[k] = nil if x and x.bGave then M.Settle() end end
-- the lakes of guest k are not the host's (sTheirs: its own list, from its answer to LPRINT), or a guest saw it
M.Lakes = function(k, sTheirs)
  if MPZ.sCoopPeer then
    if M.tLakeAsked and now() - M.tLakeAsked < 5 then return end   -- (the host's next look comes by itself)
    M.tLakeAsked = now()
    N.send("HEALQ|lakes")
    return
  end
  if not sTheirs then HD.lakesAsk() return end   -- (each guest whose lakes differ answers with its list)
  local function list(s) local t = {} for x in tostring(s or ""):gmatch("[^;]+") do local p = xyz(x) if p then p.l, p.s = tonumber(x:match(",([^,]+)$")), x:match("^[^,]+,[^,]+,[^,]+") t[#t + 1] = p end end return t end
  local mine, theirs = list(HD.lakes()), list(sTheirs)
  local function near(p, t, n) for _, q in ipairs(t) do if math.abs(p.x - q.x) < n and math.abs(p.y - q.y) < n and math.abs(p.z - q.z) < n then return q end end end
  local tMissing, tExtra, tLevel, nLevel = {}, {}, {}, 0
  for _, p in ipairs(mine) do local q = near(p, theirs, 1) if not q then tMissing[#tMissing + 1] = p elseif math.abs((p.l or 0) - (q.l or 0)) > 0.25 then nLevel = nLevel + 1 tLevel[nLevel] = { p = p, q = q } end end
  for _, p in ipairs(theirs) do if not near(p, mine, 1) then tExtra[#tExtra + 1] = p end end
  if #tMissing + #tExtra + nLevel == 0 then M.LakesSame(k) return end   -- (the last figure of a place)
  -- (Three tries for the same difference, one at a time, then silence. Every answer used to count as a try and to call for the next one: 61 in a
  -- few minutes on 27/12/2026, and each put the tools of both players aside.)
  local tK = {} for _, p in ipairs(tMissing) do tK[#tK + 1] = "-" .. p.s end for _, p in ipairs(tExtra) do tK[#tK + 1] = "+" .. p.s end
  for _, l in ipairs(tLevel) do tK[#tK + 1] = "=" .. l.p.s end
  local sKey = table.concat(tK, ";")
  local x = M.tLakeTry[k]
  if x and x.sTold == sKey then return end   -- (the zoo was sent for this very difference: once more would not help)
  if not x or now() - x.t > 600 or x.sKey ~= sKey and x.nAll < 12 then x = { n = 0, t = now(), nAll = x and now() - x.t <= 600 and x.nAll or 0, tAgain = x and x.tAgain, bGround = x and x.bGround, bGave = x and x.bGave, sTold = x and x.sTold } M.tLakeTry[k] = x end
  x.sKey = sKey
  if x.tAgain or x.n > 3 or x.bGround == true and M.tJobs[k] then return end
  x.nAll = x.nAll + 1
  x.n, x.t = x.n + 1, now()
  L("guest " .. k .. ": lakes: " .. #tMissing .. " missing, " .. #tExtra .. " too many, " .. nLevel .. " of another level, try " .. x.n)
  local n = 0
  if x.n <= 3 then
    if #tExtra > 0 then local t = {} for i, p in ipairs(tExtra) do t[i] = p.s end give(k, "LAKE|del|" .. table.concat(t, ";") .. "|") n = n + 1 end
    -- another level: emptied and filled again as the host's is, when the host can say how
    for _, l in ipairs(x.n <= 2 and tLevel or {}) do
      local okP, sP = pcall(HD.lakeAsMsg, l.p.s)
      if okP and sP then give(k, "LAKE|del|" .. l.q.s .. "|") give(k, sP) n = n + 1 end
    end
    for _, p in ipairs(tMissing) do
      local best, nBest = nil, 15
      -- (as it is here; the water of a tank comes with its building, no message ever told it)
      local okP, sP = pcall(HD.lakeAsMsg, p.s)
      if okP and sP then best, nBest = sP, -1 elseif not okP then L("a lake here could not be described: " .. tostring(sP)) end
      for _, s in ipairs(M.tLakeMsg) do for sV in s:gmatch("v(%-?[%d%.e%-]+,%-?[%d%.e%-]+,%-?[%d%.e%-]+)") do
        local q = xyz(sV)
        local d = q and math.sqrt((q.x - p.x) ^ 2 + (q.z - p.z) ^ 2) or 1e9
        if d <= nBest then best, nBest = s, d end
      end end
      if best then give(k, best) n = n + 1 end
    end
  end
  -- A guest's game that refuses a lake twice has another ground there (189,7,-280 and 168,7,-313, 27/12/2026: refused until the next load). The ground
  -- is put right first; then the lake is given again (over, above).
  if x.n == 2 and #tMissing > 0 and not x.bGround and M.Start(k, tMissing) then x.bGround = true end
  if n > 0 then x.tAgain, x.bGave = now() + 6, true
  elseif x.n <= 4 then x.n, x.sTold = 9, sKey if x.bGave then M.Settle() end HD.uncovered("the lakes of a guest could not be put right", k) end
end
-- ------------------------------------------------------------ the places built on (host), and what the paths and the ground look like there
local tSpots, nAskNo, tAskedOf, tOther = {}, 0, {}, {}
-- these places are to be looked at (again)
local function again(tPts)
  for _, q in ipairs(tPts) do
    local b = false
    for _, p in ipairs(tSpots) do if math.abs(p.x - q.x) < 3 and math.abs(p.z - q.z) < 3 then p.b, b = true, true break end end
    if not b then tSpots[#tSpots + 1] = { x = q.x, y = q.y, z = q.z, b = true } if #tSpots > 60 then table.remove(tSpots, 1) end end
  end
end
M.All = function() for _, p in ipairs(tSpots) do p.b = true end end   -- every place built on lately
M.Later = function(k, tPts, n) local t = M.tLater[k] or {} M.tLater[k] = t if #t < 20 then t[#t + 1] = { t = now() + n, pts = tPts } end end
-- that player is gone: nothing of it is kept for the next one in its place
-- (bLoads: it only gets the zoo again. What it was sent for is remembered, or a difference that no load mends would send it again and again)
M.Forget = function(k, bLoads)
  for _, t in ipairs({ M.tJobs, M.tLater, M.tMiss, M.tWait, tOther }) do t[k] = nil end
  if not bLoads then M.tGaveUp[k], M.tLakeTry[k], M.tShared[k], M.tSaid[k] = nil, nil, nil, nil end
end
-- a repair under way is told when something is built where it looks (12 m), or undone
local function jobsTouched(t) for _, job in pairs(M.tJobs) do if job.bAsked then
  if not t then job.bTouched = true end
  for sP in (t and job.sPts or ""):gmatch("[^;]+") do local q = xyz(sP) for _, p in ipairs(t) do if q and math.abs(p.x - q.x) < 12 and math.abs(p.z - q.z) < 12 then job.bTouched = true end end end
end end end
if not MPZ.sCoopPeer then
  HD.touched = function(s, sRes)   -- (sRes: what a guest was answered; nil: this player did it)
    local c = s:match("^%u+")
    if not c then return end
    if sRes == nil or tostring(sRes):sub(1, 3) == "OK|" then pcall(M.Note, s) end
    if c == "UNDO" or c == "REDO" then for i = math.max(1, #tSpots - 11), #tSpots do tSpots[i].b = true end jobsTouched() return end
    if not HD.tSpotKind[c] then return end
    local n, t = 0, HD.spotsOf(s)
    if c ~= "HPRINT" then jobsTouched(t) end
    for _, q in ipairs(t) do
      local b = false
      for _, p in ipairs(tSpots) do if math.abs(p.x - q.x) < 3 and math.abs(p.z - q.z) < 3 then p.b, b = true, true break end end
      if not b then tSpots[#tSpots + 1] = { x = q.x, y = q.y, z = q.z, b = true } n = n + 1 if #tSpots > 60 then table.remove(tSpots, 1) end end
      if n >= 6 then break end
    end
  end
  HD.sameBack = function(k, a)
    local n = math.tointeger(tonumber(a[3])) or 0
    if M.tWait[k] then M.tWait[k][n] = nil end
    M.tMiss[k] = nil
    local tAsked = tAskedOf[n]
    if not tAsked then return end
    if a[4] == "SAME" then tOther[k] = nil return end
    -- it may have been building when it looked: asked once more, after another quiet while
    tOther[k] = (tOther[k] or 0) + 1
    L("guest " .. k .. ": paths or ground not the same (" .. tostring(a[5]) .. "), " .. tOther[k] .. " time(s)")
    if tOther[k] >= 2 then
      tOther[k] = nil
      -- (another place is being put right, or that guest is about to load the zoo: these are looked at after it)
      if M.tJobs[k] then M.Later(k, tAsked.t, 30) return end
      M.Start(k, tAsked.t)
      if not M.tJobs[k] then M.Later(k, tAsked.t, 185) end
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
  tAskedOf[nAskNo], tAskedOf[nAskNo - 20] = { t = t }, nil
  for k in pairs(MPZ.Link and MPZ.Link.tPeers or {}) do M.tWait[k] = M.tWait[k] or {} M.tWait[k][nAskNo] = now() end
  N.send("SAMEQ|" .. nAskNo .. "|" .. s .. "|" .. sV)
  M.nLooks = (M.nLooks or 0) + 1
  return true
end
-- how long nobody has built anything, in seconds (a path or a brush in hand is shown in the zoo of that player alone, and read as if it were placed)
local nQuietAct, tQuiet = nil, 0
local function quiet()
  local s, t = MPZ.Coop.tStats or {}, now()
  local n, bTool = (s.nSent or 0) + (s.nAct or 0), false
  pcall(function() bTool = MPZ.Coop.bBusy or api.undo.IsBusy() or api.undo.IsPreviewingChangeList() end)
  if n ~= nQuietAct or bTool or MPZ.bFrozen or MPZ.Link and (MPZ.Link.bHostSyncing or MPZ.Link.bHold) then nQuietAct, tQuiet = n, t end
  return t - tQuiet
end
-- It never came to a rest: somebody always builds, or this player keeps a tool in hand. Looked at all the same, once what is in hand is put aside.
H.HEALLOOK = function()
  if MPZ.sCoopPeer or HD.from() ~= 0 then return "OK|HEALLOOK" end
  HD.calm()
  M.LookSame()
  return "OK|HEALLOOK"
end
-- what was asked and never answered (that player was in the hub: such questions are not kept for it), and what had to wait
local function late(t)
  local K = MPZ.Link
  for k, l in pairs(M.tWait) do
    if not K or not K.tPeers or not K.tPeers[k] or K.Loading and K.Loading(k) then M.tWait[k] = nil
    elseif not (K.Status and K.Status(k) == "h") then
      for n, tAt in pairs(l) do if t - tAt > 60 then
        l[n] = nil
        M.tMiss[k] = (M.tMiss[k] or 0) + 1
        if M.tMiss[k] <= 5 and tAskedOf[n] then again(tAskedOf[n].t) end
      end end
    end
  end
  for k, l in pairs(M.tLater) do
    if K and K.Loading and K.Loading(k) then M.tLater[k] = nil
    else for i = #l, 1, -1 do if t >= l[i].t then again(l[i].pts) table.remove(l, i) end end end
  end
end
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local tNext, tLookNext, tDue = 0, 0, nil
  while MPZ.nHealGen == nGen do
    local t = now()
    if not MPZ.sCoopPeer and not MPZ.bNoHeal and quiet() > 12 and t >= tLookNext then tLookNext, tDue = t + 12, nil M.LookSame() end
    if t >= tNext and not MPZ.sCoopPeer then
      tNext = t + 1
      late(t)
      local bDue = false
      for _, p in ipairs(tSpots) do bDue = bDue or p.b end
      tDue = bDue and (tDue or t) or nil
      if tDue and t - tDue > 150 and not MPZ.bNoHeal and not MPZ.bFrozen and MPZ.Coop.tInject then tDue = nil MPZ.Coop.tInject[#MPZ.Coop.tInject + 1] = { k = 0, s = "HEALLOOK" } end
      local bBusy = MPZ.bFrozen or MPZ.Coop.bBusy or api.undo.IsBusy() or api.undo.IsPreviewingChangeList()
      local K = MPZ.Link
      if K and K.Loading then for k in pairs(M.tGaveUp) do if K.Loading(k) then M.tGaveUp[k] = nil end end end
      for k, job in pairs(M.tJobs) do
        if K and K.tPeers and (not K.tPeers[k] or K.Loading and K.Loading(k)) then M.tJobs[k] = nil   -- (it gets the whole zoo, or is gone)
        elseif job.bAsked and t - job.bAsked > 60 then
          job.bAsked, job.nLate = nil, (job.nLate or 0) + 1
          if job.nLate >= 5 then
            M.tJobs[k] = nil L("guest " .. k .. " does not answer: another time")
            local tP = {} for sP in job.sPts:gmatch("[^;]+") do tP[#tP + 1] = xyz(sP) end
            M.Later(k, tP, 60)
          end
        elseif not job.bAsked and t >= job.tNext and (not bBusy or not MPZ.bFrozen and t - job.tNext > 60) then   -- (HEALA puts aside what is in hand)
          job.bAsked, job.bTouched = t, nil
          HD.tell(k, "HEAL|" .. job.no .. "|" .. job.sPts)
        end
      end
      for _, x in pairs(M.tLakeTry) do if x.tAgain and t >= x.tAgain and not bBusy then x.tAgain = nil HD.lakesAsk() end end
    end
    if api.task.YieldFrame() then return end
  end
end)
M.Uninstall = function()
  MPZ.nHealGen = MPZ.nHealGen + 1
  HD.touched, HD.sameBack = nil, nil
  H.HEAL, H.HEALA, H.HEALQ, H.HEALEND, H.HEALLOOK = nil, nil, nil, nil, nil
  MPZ.Heal = nil
end
return "heal ready"
