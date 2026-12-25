-- The visitors as the windows of the game show them: how many, their satisfaction and needs, what they spend, their thoughts
-- and how many share them, the graphs. Each game has its own visitors (thousands of them, walking on their own), so the same
-- window showed other numbers to each player (seen by hand, 25/12/2026). The host sends what its own game answers to those
-- windows, and the game of a guest reads that instead of its own. The people seen walking stay each game's own.
--   GUESTS|key|value|key|value...   host -> all, every 2 s: what changed; everything again every 20 s
--   GUESTQ|ALL                      guest -> host: everything, at the start of its session
--   GUESTQ|key|key...               guest -> host: thoughts about one place (entrance, shop, exhibit) whose window is open, and
--                                   about the habitats one after the other (their window reads them once, when it opens)
--   GUESTA|key|value...             the answer, to that guest only
-- The money is shared by simsync.lua, but not where it comes from: the windows of the finances and of the shops count what the
-- visitors of their own game spent. Same thing here: the seasons under way, before and since the start are sent as above, the
-- whole history (key @M) and the sales of one shop (key @S;place) are asked while their window is open.
-- Texts are the game's own translation keys: each player reads them in the language of their game.
if MPZ.GuestSync and MPZ.GuestSync.Uninstall then pcall(MPZ.GuestSync.Uninstall) end
local W = api.world.GetWorldAPIs()
local G, P, A, T = W.guests, W.park, W.animals, W.transform
local M = { nSent = 0, nRecv = 0, nAsked = 0, nPeriod = 2, tHost = {}, tWant = {}, tSentAt = {}, tPrev = {} }
MPZ.GuestSync = M
MPZ.nGuestGen = (MPZ.nGuestGen or 0) + 1
local nGen = MPZ.nGuestGen
local bHost = not MPZ.sCoopPeer
local C, F, D = W.money, W.facilities, W.scenery_guests
local function L(s) MPZ.log("GUESTS " .. tostring(s)) end
local function now() return api.time.GetTotalTimeUnscaled() end

-- objects: entity ids are not the same in the two games. An animal is named by its GUID (UID in an exhibit), a place by where it
-- stands (setsync.lua)
local tRef = { referenceEntity = true, nTrendingAnimalID = true, nTrendingShopID = true, nTrendingFacilityID = true }
local X = W.exhibits
local tKeyOf, tAtKey = {}, {}
local function keyOf(e)
  local x = tKeyOf[e]
  if x and now() - x.t < 20 then return x.s end
  local ok, s = pcall(function()
    if A:HasAnimalBrain(e) then local g = A:EntityIDToAnimalGUID(e) return g and "a" .. tostring(g) end
    if X and X:EntityIsExhibitAnimal(e) then local u = X:ExhibitAnimalEntityIDToUID(e) return u and "u" .. tostring(u) end
    local k = MPZ.SetSync and MPZ.SetSync.PeekKey(e)
    return k and "p" .. k
  end)
  s = ok and s or nil
  tKeyOf[e] = { s = s, t = now() }
  return s
end
local tAnimals, tAnimalsAt = nil, -100
local function atKey(s)
  local x = tAtKey[s]
  if x and now() - x.t < 20 then return x.e end
  local ok, e = pcall(function()
    if s:sub(1, 1) == "p" then return MPZ.SetSync and MPZ.SetSync.PeekFind(s:sub(2)) end
    if now() - tAnimalsAt > 5 then   -- (looked for among the animals there are: the game stops on an unknown GUID)
      tAnimals, tAnimalsAt = {}, now()
      for _, id in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do tAnimals["a" .. tostring(A:EntityIDToAnimalGUID(id))] = id end
      for _, h in pairs(X and W.facilities:GetAllExhibitEntityIDs() or {}) do
        for _, x in pairs(X:GetAnimalsInExhibit(h) or {}) do if type(x) == "table" and x.nEntityID then tAnimals["u" .. tostring(X:ExhibitAnimalEntityIDToUID(x.nEntityID))] = x.nEntityID end end
      end
    end
    return tAnimals[s]
  end)
  e = ok and e or nil
  tAtKey[s] = { e = e, t = now() }
  return e
end
local function there(e) local ok, b = pcall(function() return A:HasAnimalBrain(e) or X and X:EntityIsExhibitAnimal(e) or T:HasTransform(e) end) return ok and b end

-- values as text: n<number>; b0 b1 z s<length>:<text> e<length>:<object> d<age in months>; {<key><value>...}
local function ser(v, r, sName, nDeep)
  local ty = type(v)
  if ty == "number" then
    if tRef[sName] then local k = keyOf(v) if k then r[#r + 1] = "e" .. #k .. ":" .. k else r[#r + 1] = "z" end
    elseif v ~= v then r[#r + 1] = "n?;"   -- (a season with no visitor yet has no average)
    else r[#r + 1] = "n" .. string.format("%.9g", v) .. ";" end
  elseif ty == "boolean" then r[#r + 1] = v and "b1" or "b0"
  elseif ty == "string" then r[#r + 1] = "s" .. #v .. ":" .. v
  elseif ty == "table" and nDeep < 6 then
    r[#r + 1] = "{"
    local ks = {}
    for k in pairs(v) do if type(k) == "string" or type(k) == "number" then ks[#ks + 1] = k end end
    table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(ks) do
      if k == "oDate" then
        local ok, n = pcall(function() return v[k]:DifferenceTo(P:GetTimeOfMonth()) end)
        ser(k, r, nil, nDeep) r[#r + 1] = "d" .. string.format("%.2f", ok and tonumber(tostring(n)) or 0) .. ";"
      elseif type(v[k]) ~= "userdata" and type(v[k]) ~= "function" then ser(k, r, nil, nDeep) ser(v[k], r, k, nDeep + 1) end
    end
    r[#r + 1] = "}"
  else r[#r + 1] = "z" end
end
local function esc(s) return (s:gsub("[|%%%c]", function(c) return string.format("%%%02X", c:byte()) end)) end
local function unesc(s) return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end
local function pack(...)
  local r = {}
  for i = 1, select("#", ...) do ser((select(i, ...)), r, nil, 0) end
  return esc(table.concat(r))
end
-- (what is read comes from another PC: every step is checked, and nothing past the end is looked at)
local function de(s, i, nDeep)
  local c = s:sub(i, i)
  if c == "n" or c == "d" then
    local j = s:find(";", i, true) if not j then error("number") end
    local x = s:sub(i + 1, j - 1)
    local n = x == "?" and 0 / 0 or tonumber(x)
    if n == nil then error("number") end
    if c == "d" then return { DifferenceTo = function() return n end }, j + 1 end
    return n, j + 1
  elseif c == "b" then return s:sub(i + 1, i + 1) == "1", i + 2
  elseif c == "z" then return nil, i + 1
  elseif c == "s" or c == "e" then
    local n = s:match("^(%d+):", i + 1) if not n or #n > 6 then error("text") end
    local j = i + 2 + #n
    local x = s:sub(j, j + tonumber(n) - 1)
    if #x ~= tonumber(n) then error("text") end
    if c == "e" then return { sRef = x }, j + #x end
    return x, j + #x
  elseif c == "{" then
    if nDeep > 6 then error("depth") end
    local t = {}
    i = i + 1
    while s:sub(i, i) ~= "}" do
      local k, v
      k, i = de(s, i, nDeep + 1)
      if type(k) ~= "string" and type(k) ~= "number" or k ~= k then error("key") end
      v, i = de(s, i, nDeep + 1)
      t[k] = v
    end
    return t, i + 1
  end
  error("kind " .. c)
end
local function unpackText(s)
  local r, n, i = {}, 0, 1
  s = unesc(s)
  while i <= #s do n = n + 1 r[n], i = de(s, i, 0) end
  r.n = n
  return r
end
-- a copy each time: the windows write in what they get. The objects are looked for now: they may have been built or sold since.
local function copy(v)
  if type(v) ~= "table" then return v end
  if v.sRef then local e = atKey(v.sRef) return e and there(e) and e or nil end
  if v.DifferenceTo then return v end
  local t = {}
  for k, x in pairs(v) do t[k] = copy(x) end
  return t
end

---------------------------------------------------------------- host
local tAll = {
  { "IN", function() return G:GetNumGuestsInsidePark() end },
  { "HAPPY", function() return G:GetGuestAverageHappiness() end },
  { "NEEDS", function() return G:GetGlobalAverageNeeds({}) end },
  { "SEASON", function() return P:GetParkVisitorSeasonStats() end },
  { "BRAIN", function() return G:GetGuestBrainStats() end },
  { "FAV", function() return G:GetFavouriteSpeciesFromGuestThoughts(5) end },
  { "THO", function() return G:GetGlobalThoughtSummary(10) end },
  { "NH", function() return G:GetGlobalAverageNeedHistory() end },
  { "TH", function() return G:GetGlobalThoughtsHistory() end },
  { "M1", function() return C:GetSummaryForPeriod(1) or {} end },
  { "M2", function() return C:GetSummaryForPeriod(2) or {} end },
  { "ML", function() return C:GetLifetimeSummary() or {} end },
}
local tLast, tFull = {}, -100
M.Frame = function(bFull, bOne)   -- nil when nothing changed; bOne: for one guest, the others still have to be told
  local r = {}
  for _, x in ipairs(tAll) do
    local ok, s = pcall(function() return pack(x[2]()) end)
    if not ok then if not M.sErr then M.sErr = x[1] .. " " .. tostring(s) L("error " .. M.sErr) end
    elseif bFull or s ~= tLast[x[1]] then if not bOne then tLast[x[1]] = s end r[#r + 1] = x[1] .. "|" .. s end
  end
  return #r > 0 and "GUESTS|" .. table.concat(r, "|") or nil
end
-- about one place, or several (a habitat and its animals): Q<count>,<least share>;<object>;<object>...
-- (the sales are asked only of what the game itself lists as a facility)
-- (GetUIFacilityData, which the window calls, reads what is written on each building, and the game stops when one of them is only
-- shown yet, in a preview that is open: two PCs, 25/12/2026, a toilet of another player. So only the numbers of the buildings are asked for, and one is
-- believed once it was there at two looks)
local tShops, tShopsSeen, tShopsAt, nShopLooks = {}, {}, -100, 0
local function shops()
  if now() - tShopsAt > 3 then
    local t = {}
    tShops, tShopsAt, nShopLooks = {}, now(), nShopLooks + 1
    for _, sFn in ipairs({ "GetAllFacilityEntityIDs", "GetAllShopEntityIDs", "GetAllToiletEntityIDs", "GetAllStaffBuildingEntityIDs", "GetAllVendingMachineEntityIDs" }) do
      for _, id in pairs(F[sFn] and F[sFn](F) or {}) do t[id] = true if tShopsSeen[id] then tShops[id] = true end end
    end
    tShopsSeen = t
  end
  return tShops
end
local function isShop(e) return shops()[e] end
local function about(q)
  if q == "@M" then
    local t = C:GetSummaryForAllQuarters({}, {}, 0)   -- (as the window of the finances calls it)
    return pack(t)
  end
  local nCount, nPeriod = q:match("^@L;(%d+);(%d+)$")   -- (an objective about the profit)
  nCount, nPeriod = tonumber(nCount), tonumber(nPeriod)
  if nCount then
    if nCount < 1 or nCount > 40 or nPeriod < 1 or nPeriod > 40 then return nil end
    local t = C:GetSummaryForLastNQuarters(nCount, nPeriod)
    return type(t) == "table" and pack(t) or nil
  end
  local nBox = tonumber(q:match("^@D;(%d+)$"))   -- (a donation box: its number in this game)
  if nBox then
    if math.type(nBox) ~= "integer" then return nil end
    if not MPZ.Coop.Exists(nBox) or not W.scenery:IsDonationsBox(nBox) then return nil end
    return pack(D:GetDonationBoxSpeciesThisSeason(nBox) or {}, D:GetDonationBoxSeasonTrivia(nBox) or {})
  end
  local sShop = q:match("^@S;(.+)$")
  if sShop then
    local e = atKey(sShop)
    if not e or not there(e) or not isShop(e) then return nil end
    local nCost, tNow, tBefore, tAll2 = F:GetSeasonTrivia(e)
    return pack(nCost, tNow, tBefore, tAll2)
  end
  local n, m, s = q:match("^Q(%d+),([%d%.]+);(.+)$")
  n, m = tonumber(n), tonumber(m)
  if not n or not m or n > 20 then return nil end
  local t = {}
  for k in (s .. ";"):gmatch("([^;]+);") do local e = #t < 200 and atKey(k) if e and there(e) then t[#t + 1] = e end end
  if #t == 0 then return nil end
  if #t == 1 then return pack(G:GetGlobalThoughtSummary(n, t[1], m)) end
  return pack(G:GetGlobalThoughtSummaryForEntities(n, t, m))
end
MPZ.Coop.H.GUESTQ = function(a)
  if not bHost then return "OK|GUESTS" end
  M.nAsked = M.nAsked + 1
  if a[2] == "ALL" then return M.Frame(true, true) or "OK|GUESTS" end
  local r = {}
  for i = 2, math.min(#a, 9) do
    if a[i] ~= "" then
      local ok, s = pcall(about, unesc(a[i]))
      if ok and s then r[#r + 1] = a[i] .. "|" .. s elseif not ok and not M.sErr then M.sErr = a[i]:sub(1, 40) .. " " .. tostring(s) L("error " .. M.sErr) end
    end
  end
  return #r > 0 and "GUESTA|" .. table.concat(r, "|") or "OK|GUESTS"
end

---------------------------------------------------------------- guest
MPZ.Coop.H.GUESTS = function(a)
  if bHost then return "OK|GUESTS" end
  M.nRecv = M.nRecv + 1
  for i = 2, #a - 1, 2 do
    local ok, t = pcall(unpackText, a[i + 1])
    if ok and type(t[1]) ~= ((a[i] == "IN" or a[i] == "HAPPY" or a[i] == "SEASON" or a[i]:sub(1, 2) == "@S") and "number" or "table") then ok, t = false, "kind" end
    if ok then M.tHost[unesc(a[i])] = { t = t, nAt = now() } elseif not M.sErr then M.sErr = tostring(t) L("not read: " .. a[i] .. " " .. M.sErr) end
  end
  return "OK|GUESTS"
end
MPZ.Coop.H.GUESTA = MPZ.Coop.H.GUESTS
local function hook(o, sFn, fn)
  local prev = o and o[sFn]
  if type(prev) ~= "function" then L("no function " .. sFn) return end
  local f = function(self, ...)
    local r = table.pack(pcall(fn, ...))
    if not r[1] then if not M.sErr then M.sErr = sFn .. " " .. tostring(r[2]) L("error " .. M.sErr) end
    elseif r[2] then return table.unpack(r, 3, r.n) end   -- (the first says whether the host's answer is known)
    return prev(self, ...)
  end
  rawset(o, sFn, f)
  M.tPrev[#M.tPrev + 1] = { o, sFn, prev, f }
end
-- what this game answers, with the numbers of the host over its own: nothing a window counts on can then be missing
local function over(tInto, t)
  for k, v in pairs(t) do
    if type(v) == "table" and type(tInto[k]) == "table" then over(tInto[k], v)
    elseif tInto[k] == nil or type(tInto[k]) == type(v) then tInto[k] = copy(v) end
  end
  return tInto
end
local function hookOver(o, sFn, fn)
  local prev = o and o[sFn]
  if type(prev) ~= "function" then L("no function " .. sFn) return end
  local f = function(self, ...)
    local own = table.pack(prev(self, ...))
    local ok, err = pcall(fn, own, ...)
    if not ok and not M.sErr then M.sErr = sFn .. " " .. tostring(err) L("error " .. M.sErr) end
    return table.unpack(own, 1, own.n)
  end
  rawset(o, sFn, f)
  M.tPrev[#M.tPrev + 1] = { o, sFn, prev, f }
end
-- (all of it comes again every 20 s: older than a minute, the host is away, in the hub for example, and this game goes on alone)
local function host(k) local x = M.tHost[k] return x and now() - x.nAt < 60 and x.t or nil end
local function plain(k) return function() local t = host(k) if not t then return false end local r = {} for i = 1, t.n do r[i] = copy(t[i]) end return true, table.unpack(r, 1, t.n) end end
local function first(t, n) local r = {} for i = 1, math.min(#t, n or #t) do r[i] = copy(t[i]) end return r end
local function question(tList, n, m)
  local r = {}
  for _, e in ipairs(tList) do local k = keyOf(e) if k then r[#r + 1] = k end end
  if #r == 0 then return nil end
  table.sort(r)
  return string.format("Q%d,%g;", n or 10, m or 0) .. table.concat(r, ";")
end
local function asked(q)   -- the host's last answer; the question is asked again as long as somebody looks
  if not M.tWant[q] then M.bNow = true end
  M.tWant[q] = now()
  local x = M.tHost[q]
  return x and now() - x.nAt <= 120 and x or nil
end
local function place(tList, n, m)
  local q = question(tList, n, m)
  local x = q and asked(q)
  if not x then return false end
  return true, copy(x.t[1]) or {}, x.t[2], copy(x.t[3])
end
-- The window of the facilities is open while a building of another player is being made: it is shown what it read just before.
do
  local prev, tRead = F and F.GetUIFacilityData, nil
  if type(prev) == "function" then
    local f = function(self, ...)
      if (MPZ.Coop.bBusy or api.undo.IsPreviewingChangeList() or api.undo.IsBusy()) and not MPZ.bFacilityOld then M.nHeld = (M.nHeld or 0) + 1
      else tRead = prev(self, ...) end
      local t = {} for k, v in pairs(tRead or {}) do t[k] = v end   -- (the window takes lines away from it)
      return t
    end
    rawset(F, "GetUIFacilityData", f)
    M.tPrev[#M.tPrev + 1] = { F, "GetUIFacilityData", prev, f }
  end
end
if not bHost then
  hook(G, "GetNumGuestsInsidePark", plain("IN"))
  hook(G, "GetGuestAverageHappiness", plain("HAPPY"))
  hook(P, "GetParkVisitorSeasonStats", plain("SEASON"))
  hook(G, "GetGuestBrainStats", plain("BRAIN"))
  hook(G, "GetGlobalAverageNeedHistory", plain("NH"))
  hook(G, "GetGlobalThoughtsHistory", plain("TH"))
  hook(G, "GetGlobalAverageNeeds", function(tInto)   -- (fills the table it is given, as the game does)
    local t = host("NEEDS")
    if not t then return false end
    tInto = type(tInto) == "table" and tInto or {}
    for k, v in pairs(t[1]) do tInto[k] = v end
    return true, tInto
  end)
  hook(G, "GetFavouriteSpeciesFromGuestThoughts", function(n) local t = host("FAV") if not t then return false end return true, first(t[1], n) end)
  hook(G, "GetGlobalThoughtSummary", function(n, e, m)
    if e ~= nil then return place({ e }, n, m) end
    local t = host("THO")
    if not t then return false end
    local r, nAll = {}, tonumber(t[2]) or 0
    for i, x in ipairs(t[1]) do if type(x) == "table" and i <= (n or 10) and (not m or nAll == 0 or (tonumber(x.nCount) or 0) / nAll >= m) then r[#r + 1] = copy(x) end end
    return true, r, nAll, copy(t[3])
  end)
  hook(G, "GetGlobalThoughtSummaryForEntities", function(n, tList, m) return place(tList, n, m) end)
  hookOver(C, "GetSummaryForPeriod", function(own, n)
    local t = host(n == 1 and "M1" or n == 2 and "M2" or "?")
    if t and (own[1] ~= nil or next(t[1])) then own[1], own.n = over(copy(own[1]) or {}, t[1]), math.max(own.n, 1) end
  end)
  hookOver(C, "GetLifetimeSummary", function(own) local t = host("ML") if t and own[1] ~= nil then own[1] = over(copy(own[1]), t[1]) end end)
  hookOver(C, "GetSummaryForAllQuarters", function(own)
    local x = asked("@M")
    if not x or type(own[1]) ~= "table" then return end
    -- (only the seasons this game has as well. The window adds up each line over all the seasons and stops on a missing one: a
    -- species whose animals were given something in one game only is put at zero where it has no line)
    local tLines = {}
    for nYear, y in pairs(own[1]) do
      local yH = x.t[1][nYear]
      for n, q in pairs(type(y) == "table" and y or {}) do
        if type(q) == "table" then
          if type(yH) == "table" and type(yH[n]) == "table" then over(q, yH[n]) end
          for k, v in pairs(q) do if type(v) == "number" then tLines[k] = true end end
        end
      end
    end
    for _, y in pairs(own[1]) do for _, q in pairs(type(y) == "table" and y or {}) do if type(q) == "table" then for k in pairs(tLines) do if q[k] == nil then q[k] = 0 end end end end end
  end)
  hookOver(C, "GetSummaryForLastNQuarters", function(own, n, nPeriod)
    if type(own[1]) ~= "table" or math.type(n) ~= "integer" or math.type(nPeriod) ~= "integer" then return end
    local x = asked("@L;" .. n .. ";" .. nPeriod)
    if x then own[1] = over(copy(own[1]), x.t[1]) end
  end)
  local function box(id) local n = type(id) == "number" and MPZ.Coop.TheirId(1, id) return n and asked("@D;" .. tostring(n)) end
  hookOver(D, "GetDonationBoxSpeciesThisSeason", function(own, id) local x = type(own[1]) == "table" and box(id) if x then own[1] = copy(x.t[1]) end end)
  hookOver(D, "GetDonationBoxSeasonTrivia", function(own, id) local x = type(own[1]) == "table" and box(id) if x and type(x.t[2]) == "table" then own[1] = over(copy(own[1]), x.t[2]) end end)
  hookOver(F, "GetSeasonTrivia", function(own, e)   -- (the last one, the day it opened, is this game's)
    local k = keyOf(e)
    local x = k and asked("@S;" .. k)
    if not x then return end
    if type(own[1]) == "number" then own[1] = x.t[1] end
    for i = 2, 4 do if type(own[i]) == "table" and type(x.t[i]) == "table" then own[i] = over(copy(own[i]), x.t[i]) end end
  end)
  hookOver(F, "GetUIFacilityData", function(own)   -- (the list of the facilities: what each made since it opened)
    if type(own[1]) ~= "table" then return end
    for e, row in pairs(own[1]) do
      local k = type(row) == "table" and keyOf(e)
      local x = k and M.tHost["@S;" .. k]
      local t = x and now() - x.nAt <= 120 and x.t[4]
      if type(t) == "table" then for _, n in ipairs({ "nSales", "nRevenue", "nCosts", "nWages", "nSpecificCosts" }) do if type(row[n]) == "number" and type(t[n]) == "number" then row[n] = t[n] end end end
    end
  end)
end

M.State = function()
  local n = 0 for _ in pairs(M.tHost) do n = n + 1 end
  return string.format("guestsync sent=%d recv=%d asked=%d known=%d err=%s", M.nSent, M.nRecv, M.nAsked, n, tostring(M.sErr))
end
M.Uninstall = function()
  MPZ.nGuestGen = MPZ.nGuestGen + 1
  for i = #M.tPrev, 1, -1 do local x = M.tPrev[i] if rawget(x[1], x[2]) == x[4] then rawset(x[1], x[2], x[3]) end end
  M.tPrev, M.tHost, M.tWant = {}, {}, {}
  if MPZ.Coop and MPZ.Coop.H then MPZ.Coop.H.GUESTS, MPZ.Coop.H.GUESTQ, MPZ.Coop.H.GUESTA = nil, nil, nil end
end
local function anybody()
  local K = MPZ.Link
  if not K or not K.tPeers then return true end
  for _, p in pairs(K.tPeers) do if p.bHello then return true end end
  return false
end
-- eight questions at each look, about all the habitats and shops in turn: their windows read these things once, when they open
local tTurn, nTurn = {}, 0
local function inTurn(r)
  if nTurn >= #tTurn then
    tTurn, nTurn = {}, 0
    if nShopLooks < 2 then return end
    if M.tTurnAt and now() - M.tTurnAt < 20 then return end   -- (few of them: not all the time)
    M.tTurnAt = now()
    for _, h in pairs(W.habitat and W.habitat:GetHabitats() or {}) do tTurn[#tTurn + 1] = { h } end
    for e in pairs(shops()) do tTurn[#tTurn + 1] = { e, true } tTurn[#tTurn + 1] = { e, false } end
  end
  while #r < 8 do
    nTurn = nTurn + 1
    local x = tTurn[nTurn]
    if not x then return end
    local h, q = x[1], nil
    if T:HasTransform(h) then
      if x[2] == true then local k = keyOf(h) q = k and "@S;" .. k
      elseif x[2] == false then q = question({ h }, 5, 0.005)   -- (as ShopInfoPopUp asks)
      else
        local t = {}
        for _, e in ipairs(W.habitat:GetAnimalsInHabitat(h) or {}) do t[#t + 1] = e end
        t[#t + 1] = h
        q = question(t, 5, 0.001)
      end
      if q and not M.tWant[q] then r[#r + 1] = esc(q) end
    end
  end
end
M.Step = function()   -- one look, every 2 s (at once when a window opens)
  shops()   -- (so that those there for some seconds are known when they are asked for)
  if bHost then
    if not anybody() then tFull = -100 return end
    local bFull = now() - tFull >= 20
    if bFull then tFull = now() end
    local s = M.Frame(bFull)
    if s then M.nSent = M.nSent + 1 MPZ.Coop.N.send(s) end
    return
  end
  local r = {}
  for q, t in pairs(M.tWant) do
    if now() - t > 6 then M.tWant[q], M.tSentAt[q] = nil, nil elseif q ~= "@M" or now() - (M.tSentAt[q] or -100) >= 10 then r[#r + 1] = q end   -- (the whole history of the zoo is long)
  end
  -- (four at a time, those asked the longest ago first: none is left out when many are open)
  table.sort(r, function(a, b) local x, y = M.tSentAt[a] or 0, M.tSentAt[b] or 0 if x ~= y then return x < y end return a < b end)
  for i = #r, 1, -1 do if i > 4 then r[i] = nil else M.tSentAt[r[i]] = now() r[i] = esc(r[i]) end end
  for q, x in pairs(M.tHost) do if q:find("^[Q@]") and now() - x.nAt > 120 then M.tHost[q] = nil end end
  if not host("IN") then MPZ.Coop.N.send("GUESTQ|ALL") return end
  inTurn(r)
  if #r > 0 then M.nAsked = M.nAsked + 1 MPZ.Coop.N.send("GUESTQ|" .. table.concat(r, "|")) end
end
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local tNext = 0
  while MPZ.nGuestGen == nGen do
    if (now() >= tNext or M.bNow) and not MPZ.bFrozen then
      tNext, M.bNow = now() + M.nPeriod, nil
      local ok, err = pcall(M.Step)
      if not ok and not M.sErr then M.sErr = tostring(err) L("error " .. M.sErr) end
    end
    if api.task.YieldFrame() then return end
  end
end)
return "guestsync ready"
