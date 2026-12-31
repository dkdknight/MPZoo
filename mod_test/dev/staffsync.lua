-- Staff and research actions, replicated as the player does them.
--   STAFF|CALL|api|fn|key|args   one call on a staff member: fire, rehire, salary, training, name, allowed tasks, research
--   STAFF|HIRE|key|type|x,y,z|name   a new staff member put down in the zoo
--   STAFF|LIFT|key              a staff member picked up to be moved
--   STAFF|MOVE|key|x,y,z        ... and put down
-- A staff member is named by a key that is the same in both games, never by its entity id:
--   "s<staff id>" for those of the save (staff:GetStaffID), "h<n>" / "g<tag>-<n>" for those hired by the host / a guest in this session.
-- WRITTEN WITH THE GAME CLOSED (20/12/2026): nothing here has run yet. To check on the first run:
--   1. MPZ.StaffSync.Roster() gives the same text on both PCs (i.e. GetStaffID is the same in both games);
--   2. the calls made from the research screen (another world, the "hub") still go through the wrappers below.
if MPZ.StaffSync and MPZ.StaffSync.Uninstall then pcall(MPZ.StaffSync.Uninstall) end
local W = api.world.GetWorldAPIs()
local S, R, T = W.staff, W.research, W.transform
local Vector3 = require("Vector3")
local M = { tByKey = {}, tKeyOf = {}, tPrev = {}, nSent = 0, nRecv = 0, nHired = 0, nNotSent = 0, tLog = {}, tLate = {}, tToldAt = {} }
MPZ.StaffSync = M
local tApi = { staff = S, research = R }
local bApply = false   -- true while a call of the peer is being applied here (so it is not sent back)
local function L(s) MPZ.log("STAFF " .. tostring(s)) end
local function num(x) return tonumber(tostring(x)) end
local function try(fn, ...) local ok, r = pcall(fn, ...) if ok then return r end return nil end
local function send(s)
  M.nSent = M.nSent + 1
  L("send " .. s .. " -> " .. tostring(MPZ.Coop.N.send(s)))
end

-- ---------------------------------------------------------------- identity
local function staffType(e)
  local n = try(function() return S:GetStaffMemberType(e) end)
  for _, s in ipairs({ "Vendor", "Janitor", "Mechanic", "Keeper", "Vet", "Presenter" }) do
    if n ~= nil and n == S["StaffType_" .. s] then return s end
  end
  return "?" .. tostring(n)
end
local function register(sKey, e) M.tByKey[sKey] = e M.tKeyOf[e] = sKey end
-- run once, when the session starts: the staff of the save get their "s" key. Later ones only get a key by being hired.
local function scan()
  local t = try(function() return S:GetAllStaffEntities() end) or {}
  local nNew = 0
  for i = 1, #t do
    local e = t[i]
    if not M.tKeyOf[e] then
      local id = try(function() return S:GetStaffID(e) end)
      local sKey = "s" .. tostring(id ~= nil and id or ("e" .. tostring(e)))
      if M.tByKey[sKey] then sKey = sKey .. "_" .. tostring(e) L("duplicate staff id for entity " .. tostring(e)) end
      register(sKey, e)
      nNew = nNew + 1
    end
  end
  return #t, nNew
end
M.Scan = scan
local nHireSeq = 0
-- each guest has a tag of its own: with two guests, both called their first employee "g1", and the second one was refused everywhere
local function tag()
  local h, s = 0, tostring(MPZ.Lobby and MPZ.Lobby.Name and MPZ.Lobby.Name() or "") .. tostring(api.time.GetTotalTimeUnscaled())
  for i = 1, #s do h = (h * 31 + s:byte(i)) % 1679616 end
  return string.format("%x", h)
end
local sPrefix = MPZ.sCoopPeer and ("g" .. tag() .. "-") or "h"
local function newKey() nHireSeq = nHireSeq + 1 return sPrefix .. nHireSeq end
-- host: the staff whose name is not the one a game gives when it loads the zoo now
M.KeysText = function()
  local r = {}
  for _, e in ipairs(S:GetAllStaffEntities() or {}) do
    local id, sKey = try(function() return S:GetStaffID(e) end), M.tKeyOf[e]
    if id ~= nil and sKey and sKey ~= "s" .. tostring(id) then r[#r + 1] = tostring(id) .. "=" .. sKey end
  end
  return table.concat(r, ";")
end

-- ---------------------------------------------------------------- values in a message
local function enc(v)
  local ty = type(v)
  if ty == "number" then return "n" .. string.format("%.9g", v) end
  if ty == "boolean" then return v and "b1" or "b0" end
  if ty == "string" then return "s" .. v:gsub("[|~]", "/") end
  if ty == "nil" then return "z" end
  return nil
end
local function dec(s)
  local c, r = s:sub(1, 1), s:sub(2)
  if c == "n" then return tonumber(r) end
  if c == "b" then return r == "1" end
  if c == "s" then return r end
  return nil
end
local function pos(e)
  local v = T:CalculateWorldTransform(e):Pos()
  return string.format("%.3f,%.3f,%.3f", v:GetX(), v:GetY(), v:GetZ())
end
local function pv(s) local x, y, z = s:match("([^,]+),([^,]+),([^,]+)") return Vector3:new(tonumber(x), tonumber(y), tonumber(z)) end

-- ---------------------------------------------------------------- calls that are sent as they are
-- every one takes the staff member's entity id first, then plain values
local tCalls = {
  staff = { "FireStaffMember", "RehireStaffMember", "SetSalary", "SetScheduledLevelUp", "ClearScheduledLevelUp", "SetStaffUIName", "SetStaffWorkTaskAllowed" },
  research = { "StartResearch", "CancelResearch" },
}
-- seen but not sent yet: the shop ids are not known to be the same in both games (work zones: zonesync.lua)
local tWatch = { staff = { "SetVendorSingleAssignmentFacilityPartID" }, research = { "SetPinnedResearch", "ClearPinnedResearch" } }
local function wrap(sApi, sFn, fnAfter)
  local o = tApi[sApi]
  local prev = o and o[sFn]
  if type(prev) ~= "function" then L("no function " .. sApi .. ":" .. sFn) return end
  M.tPrev[sApi .. ":" .. sFn] = prev
  rawset(o, sFn, function(self, ...)
    local n = select("#", ...)
    local tR = table.pack(prev(self, ...))
    if not bApply then
      local ok, err = pcall(fnAfter, n, ...)
      if not ok then L("record error " .. sFn .. " " .. tostring(err)) end
    end
    return table.unpack(tR, 1, tR.n)
  end)
end
for sApi, t in pairs(tCalls) do
  for _, sFn in ipairs(t) do
    wrap(sApi, sFn, function(n, e, ...)
      local sKey = M.tKeyOf[e]
      if not sKey then M.nNotSent = M.nNotSent + 1 L("NOT SENT " .. sFn .. ": unknown staff entity " .. tostring(e)) return end
      local a = {}
      for i = 1, n - 1 do
        local s = enc((select(i, ...)))
        if not s then M.nNotSent = M.nNotSent + 1 L("NOT SENT " .. sFn .. ": argument " .. i .. " is a " .. type((select(i, ...)))) return end
        a[i] = s
      end
      send("STAFF|CALL|" .. sApi .. "|" .. sFn .. "|" .. sKey .. "|" .. table.concat(a, "~"))
    end)
  end
end
for sApi, t in pairs(tWatch) do
  for _, sFn in ipairs(t) do
    wrap(sApi, sFn, function(n, ...)
      if sFn == "SetVendorSingleAssignmentFacilityPartID" then
        -- the shop is told by its part, which every game knows by its own number:  VENDOR|key|part (0: any shop)
        local e, id = ...
        local sKey = M.tKeyOf[e]
        if sKey and MPZ.Coop.Out and (type(id) ~= "number" or id == 0 or MPZ.Coop.Exists(id)) then
          M.nSent = M.nSent + 1
          MPZ.Coop.Out("VENDOR|" .. sKey .. "|" .. (type(id) == "number" and id ~= 0 and MPZ.Coop.Pid(id) or tostring(id == 0 and 0 or "nil")))
          return
        end
      end
      local a = {}
      for i = 1, n do a[i] = tostring((select(i, ...))) end
      M.nNotSent = M.nNotSent + 1
      L("NOT SENT " .. sApi .. ":" .. sFn .. "(" .. table.concat(a, ", ") .. ")")
    end)
  end
end
-- hiring and moving both end with SetStaffMemberSuspended(entity, false), once the staff member is in place
wrap("staff", "SetStaffMemberSuspended", function(n, e, bSusp)
  local sKey = M.tKeyOf[e]   -- no key: a staff member that did not exist when the session started, i.e. a new one
  if bSusp then
    if sKey then send("STAFF|LIFT|" .. sKey) end   -- a preview being created has no key: nothing to say
    return
  end
  if sKey and M.tLate[sKey] then return end   -- (told in a moment, with the place it has then)
  if sKey then send("STAFF|MOVE|" .. sKey .. "|" .. pos(e)) return end
  sKey = newKey()
  register(sKey, e)
  M.nHired = M.nHired + 1
  local function tell() M.tToldAt[sKey] = api.time.GetTotalTimeUnscaled() send("STAFF|HIRE|" .. sKey .. "|" .. staffType(e) .. "|" .. pos(e) .. "|" .. (enc(try(function() return S:GetStaffRawName(e) end)) or "z")) end
  -- One just made has no place yet for some frames (real game, 26/12/2026: the first one hired was told at 0,0,0, the middle of the map).
  if pos(e) ~= "0.000,0.000,0.000" then tell() return end
  M.tLate[sKey] = true
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    local n = 0
    while n < 300 and MPZ.StaffSync == M and M.tByKey[sKey] == e and try(function() return pos(e) end) == "0.000,0.000,0.000" do n = n + 1 if api.task.YieldFrame() then return end end
    M.tLate[sKey] = nil
    if MPZ.StaffSync == M and M.tByKey[sKey] == e then tell() end
  end)
end)

-- ---------------------------------------------------------------- applying the peer's calls
local function apply(fn, ...)
  local bPrev = bApply
  bApply = true
  local ok, r = pcall(fn, ...)
  bApply = bPrev
  return ok, r
end
local tAllowed = {}
for sApi, t in pairs(tCalls) do for _, sFn in ipairs(t) do tAllowed[sApi .. ":" .. sFn] = true end end
local A = {}
M.tLevel = {}   -- (key -> the level to reach, see M.Train)
A.CALL = function(a)
  local sApi, sFn, sKey = a[3], a[4], a[5]
  local prev = M.tPrev[tostring(sApi) .. ":" .. tostring(sFn)]
  if not prev or not tAllowed[sApi .. ":" .. sFn] then return "REFUSED|STAFF|CALL|" .. tostring(sFn) .. "|not allowed" end
  local e = M.tByKey[sKey]
  if not e then return "REFUSED|STAFF|CALL|" .. sFn .. "|unknown staff " .. tostring(sKey) end
  local t, n = {}, 0
  if a[6] and a[6] ~= "" then for part in (a[6] .. "~"):gmatch("(.-)~") do n = n + 1 t[n] = dec(part) end end
  -- the game's own screen pays the rehire fee before calling RehireStaffMember; only the host's cash counts
  if sFn == "RehireStaffMember" and not MPZ.sCoopPeer then
    pcall(function() W.money:ModifyCash(-num(S:GetStaffRehireCost(e)), W.park.ExpenditureCategory_StaffWages, true) end)
  end
  -- (still being trained up to the host's level, below: one more to reach, or one less)
  if M.tLevel[sKey] and (sFn == "SetScheduledLevelUp" or sFn == "ClearScheduledLevelUp") then
    M.tLevel[sKey] = M.tLevel[sKey] + (sFn == "SetScheduledLevelUp" and 1 or -1)
    local nHere = try(function() return num(S:GetStaffMemberCurrentTrainingLevel(e)) end)
    if sFn == "SetScheduledLevelUp" or not nHere or nHere < M.tLevel[sKey] then return "OK|STAFF|CALL|" .. sFn .. "|" .. sKey end
  end
  local ok, err = apply(function() return prev(tApi[sApi], e, table.unpack(t, 1, n)) end)
  if not ok then return "ERROR|STAFF|CALL|" .. sFn .. "|" .. tostring(err) end
  return "OK|STAFF|CALL|" .. sFn .. "|" .. sKey
end
-- STAFF|KEYS|id=key;...   the host, to a guest that loads the zoo while the session goes on: the names given since it started
A.KEYS = function(a)
  if not MPZ.sCoopPeer then return "REFUSED|STAFF|KEYS|host" end
  local t, n = {}, 0
  for id, sKey in tostring(a[3]):gmatch("([^=;]+)=([^=;]+)") do
    local e = M.tByKey["s" .. id]
    if e then t[sKey] = e M.tByKey["s" .. id] = nil n = n + 1 else L("no staff " .. id .. " here for the host's " .. sKey) end
  end
  for sKey, e in pairs(t) do register(sKey, e) end   -- (all taken away first: a name may have belonged to another)
  return "OK|STAFF|KEYS|" .. n
end
-- The host's staff as it is, to a guest whose own list differs (driftsync.lua):  STAFFQ -> STAFFA|key~type~x,y,z~name~gone~salary~training level;...
-- A difference used to be put right by loading the whole zoo, which did not cure it: the same load again every two and a half minutes
-- after somebody was hired (26/12/2026). Names are given again, who is missing is hired, who is one too many leaves.
local function gone(e) return try(function() return S:WasStaffMemberFired(e) end) == true or try(function() return S:HasStaffMemberQuit(e) end) == true end
M.Gone = gone
local function flat(s) return (tostring(s):gsub("[|~;]", "/")) end
M.List = function()
  local r = {}
  for sKey, e in pairs(M.tByKey) do
    if try(function() return S:GetStaffMemberType(e) end) ~= nil then
      local sPos = not M.tLate[sKey] and try(pos, e)   -- (one that has no place yet is told a moment later)
      if sPos then r[#r + 1] = sKey .. "~" .. staffType(e) .. "~" .. sPos .. "~" .. flat(enc(try(function() return S:GetStaffRawName(e) end)) or "z") .. "~" .. (gone(e) and "1" or "0") .. "~" .. string.format("%.9g", try(function() return num(S:GetSalary(e)) end) or 0) .. "~" .. string.format("%d", math.floor(tonumber(try(function() return num(S:GetStaffMemberCurrentTrainingLevel(e)) end)) or 0) + (try(function() return S:IsScheduledLevelUp(e) end) == true and 1 or 0)) end
    end
  end
  table.sort(r)
  return table.concat(r, ";")
end
-- names whose employee is no longer in this game (one who quit and left): they would stand in the way of the host's
M.Forget = function() for sKey, e in pairs(M.tByKey) do if try(function() return S:GetStaffMemberType(e) end) == nil then M.tByKey[sKey] = nil M.tKeyOf[e] = nil end end end
-- the guest asks: somebody hired here after that is not in the answer, and stays (driftsync.lua)
M.Ask = function() M.tAsked = api.time.GetTotalTimeUnscaled() MPZ.Coop.N.send("STAFFQ") end
-- somebody hired again from that list begins at the first level: trained up to the host's (the one asked for there counted), one level
-- at a time, each when the game allows it: it may take months of the game
M.Train = function()
  local n = 0
  for sKey, nLevel in pairs(M.tLevel) do
    local e = M.tByKey[sKey]
    local nHere = e and try(function() return num(S:GetStaffMemberCurrentTrainingLevel(e)) end)
    if not nHere or nHere >= nLevel or gone(e) then M.tLevel[sKey] = nil
    else
      n = n + 1
      if try(function() return S:IsScheduledLevelUp(e) end) == false and try(function() return (S:CanStaffMemberBeTrainedNow(e)) end) ~= false then apply(function() M.tPrev["staff:SetScheduledLevelUp"](S, e) end) end
    end
  end
  if n > 0 and not M.bTraining then
    M.bTraining = true
    MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
      repeat
        for _ = 1, 120 do if api.task.YieldFrame() or MPZ.StaffSync ~= M then return end end
      until M.Train() == 0
      M.bTraining = nil
    end)
  end
  return n
end
MPZ.Coop.H.STAFFQ = function() if MPZ.sCoopPeer then return "REFUSED|STAFFQ|guest" end return "STAFFA|" .. M.List() end
MPZ.Coop.H.STAFFA = function(a)
  if not MPZ.sCoopPeer then return "REFUSED|STAFFA|host" end
  local tHost, tLeft, tPair = {}, {}, {}
  M.Forget()
  for s in tostring(a[2] or ""):gmatch("[^;]+") do
    local sKey, sType, sPos, sName, sGone, sPay, sLevel = s:match("^(.-)~(.-)~(.-)~(.-)~(%d)~([^~]*)~?(%d*)$")
    if sKey then tHost[#tHost + 1] = { k = sKey, t = sType, p = sPos, n = sName, g = sGone == "1", pay = tonumber(sPay), level = tonumber(sLevel) } end
  end
  -- (only those that have a name here: an employee this player holds in hand has none yet)
  for sKey, e in pairs(M.tByKey) do
    if not M.tLate[sKey] and not (M.tAsked and M.tToldAt[sKey] and M.tToldAt[sKey] >= M.tAsked) and try(function() return S:GetStaffMemberType(e) end) ~= nil then
      local v = try(function() return T:CalculateWorldTransform(e):Pos() end)
      tLeft[#tLeft + 1] = { e = e, k = sKey, t = staffType(e), v = v, n = flat(enc(try(function() return S:GetStaffRawName(e) end)) or "z"), g = gone(e) }
    end
  end
  table.sort(tLeft, function(x, y) return x.k < y.k end)
  -- the same person: by the mod's name and the game's, by the game's name alone, by the mod's alone, then the nearest of the same trade
  local function pair(fSame)
    for _, h in ipairs(tHost) do
      if not tPair[h] then
        local iBest, nBest
        for i, m in ipairs(tLeft) do
          local n = m.t == h.t and fSame(h, m)
          if n and (not nBest or n < nBest) then iBest, nBest = i, n end
        end
        if iBest then tPair[h] = table.remove(tLeft, iBest) end
      end
    end
  end
  pair(function(h, m) return h.k == m.k and h.n == m.n and 0 end)
  pair(function(h, m) return h.n ~= "z" and h.n == m.n and h.g == m.g and 0 end)
  pair(function(h, m) return h.k == m.k and 0 end)
  pair(function(h, m)
    if h.g ~= m.g or not m.v then return nil end
    local v = pv(h.p)
    return (v:GetX() - m.v:GetX()) ^ 2 + (v:GetZ() - m.v:GetZ()) ^ 2
  end)
  local nName, nNew, nLeft, nState = 0, 0, 0, 0
  for h, m in pairs(tPair) do if h.k ~= m.k and M.tByKey[m.k] == m.e then M.tByKey[m.k] = nil nName = nName + 1 L("the host calls " .. m.k .. " " .. h.k .. " (" .. h.t .. ")") end end
  for h, m in pairs(tPair) do register(h.k, m.e) end
  for h, m in pairs(tPair) do
    if h.g ~= m.g then
      nState = nState + 1
      apply(function() M.tPrev[h.g and "staff:FireStaffMember" or "staff:RehireStaffMember"](S, m.e) end)
    end
  end
  for _, m in ipairs(tLeft) do
    if M.tByKey[m.k] == m.e then M.tByKey[m.k] = nil end
    M.tKeyOf[m.e] = nil
    if not m.g then nLeft = nLeft + 1 apply(function() M.tPrev["staff:FireStaffMember"](S, m.e) end) end
  end
  for _, h in ipairs(tHost) do
    if not tPair[h] and not h.g and not M.tByKey[h.k] then
      nNew = nNew + 1
      L("missing here: " .. A.HIRE({ "STAFF", "HIRE", h.k, h.t, h.p, h.n }))
    end
  end
  for _, h in ipairs(tHost) do
    local e = M.tByKey[h.k]
    if e and not h.g and h.pay and h.pay > 0 and try(function() return num(S:GetSalary(e)) end) ~= h.pay then apply(function() M.tPrev["staff:SetSalary"](S, e, h.pay) end) end
  end
  M.tLevel = {}
  for _, h in ipairs(tHost) do if not h.g and h.level and h.level > 0 and h.level <= 10 then M.tLevel[h.k] = h.level end end
  M.Train()
  L(string.format("put right with the host's list: %d named again, %d hired, %d left, %d fired or taken back", nName, nNew, nLeft, nState))
  return "OK|STAFFA|" .. nName .. "|" .. nNew .. "|" .. nLeft .. "|" .. nState
end
A.HIRE = function(a)
  local sKey, sType, v = a[3], a[4], pv(a[5])
  if M.tByKey[sKey] then return "REFUSED|STAFF|HIRE|" .. sKey .. "|key already used" end
  local tok = api.entity.CreateRequestCompletionToken()
  -- same call as the game's hiring tool (StaffPlacementMode): a suspended preview, moved, then released
  local e = api.entity.InstantiatePrefab(sType, nil, tok, nil, nil, nil, { CompletionToken = tok, IsPreview = true, Suspended = true })
  if not e then return "ERROR|STAFF|HIRE|" .. sKey .. "|no entity for " .. tostring(sType) end
  local nFrames = 0
  while not api.entity.HaveRequestsCompleted(tok) do
    nFrames = nFrames + 1
    if nFrames > 900 then pcall(api.entity.DestroyEntity, e) return "ERROR|STAFF|HIRE|" .. sKey .. "|never created" end
    coroutine.yield()
  end
  -- (in the game's tool this preview is carried about for a while before it is put down: never made, moved and set to work in one frame)
  for _ = 1, 20 do coroutine.yield() end
  local okT, errT = apply(function() T:SetPosition(e, v) end)
  if not okT then pcall(api.entity.DestroyEntity, e) return "ERROR|STAFF|HIRE|" .. sKey .. "|" .. tostring(errT) end
  for _ = 1, 5 do coroutine.yield() end
  local ok, err = apply(function()
    M.tPrev["staff:SetStaffMemberSuspended"](S, e, false)
    S:IncreasePriorityOfNearestApplicableJobInRange(e)
  end)
  if not ok then return "ERROR|STAFF|HIRE|" .. sKey .. "|" .. tostring(err) end
  register(sKey, e)
  M.nHired = M.nHired + 1
  local sName = a[6] and dec(a[6])
  if M.bHireName ~= false and type(sName) == "string" and sName ~= "" then apply(function() M.tPrev["staff:SetStaffUIName"](S, e, sName) end) end
  return "OK|STAFF|HIRE|" .. sKey .. "|" .. tostring(e) .. "|" .. nFrames
end
MPZ.Coop.H.VENDOR = function(a)
  local e, id = M.tByKey[a[2]], tonumber(a[3])
  local prev = M.tPrev["staff:SetVendorSingleAssignmentFacilityPartID"]
  if not e or not prev then return "REFUSED|VENDOR|unknown staff " .. tostring(a[2]) end
  if id and id ~= 0 and not MPZ.Coop.Exists(id) then return "REFUSED|VENDOR|no such shop" end
  local ok, err = apply(function() prev(S, e, id) end)
  return (ok and "OK" or "ERROR") .. "|VENDOR|" .. a[2] .. (ok and "" or "|" .. tostring(err))
end
A.LIFT = function(a)
  local e = M.tByKey[a[3]]
  if not e then return "REFUSED|STAFF|LIFT|unknown staff " .. tostring(a[3]) end
  local ok, err = apply(function() M.tPrev["staff:SetStaffMemberSuspended"](S, e, true) end)
  return (ok and "OK" or "ERROR") .. "|STAFF|LIFT|" .. a[3] .. (ok and "" or "|" .. tostring(err))
end
A.MOVE = function(a)
  local e = M.tByKey[a[3]]
  if not e then return "REFUSED|STAFF|MOVE|unknown staff " .. tostring(a[3]) end
  local v = pv(a[4])
  -- the game needs a few frames between lifting, placing and releasing (all in one frame leaves the employee where he was)
  local ok, err = apply(function() M.tPrev["staff:SetStaffMemberSuspended"](S, e, true) end)
  for i = 1, 5 do coroutine.yield() end
  if ok then ok, err = apply(function() T:SetPosition(e, v) end) end
  for i = 1, 2 do coroutine.yield() end
  local ok2, err2 = apply(function()
    M.tPrev["staff:SetStaffMemberSuspended"](S, e, false)
    S:IncreasePriorityOfNearestApplicableJobInRange(e)
  end)
  if ok and not ok2 then ok, err = ok2, err2 end
  return (ok and "OK" or "ERROR") .. "|STAFF|MOVE|" .. a[3] .. (ok and "" or "|" .. tostring(err))
end
MPZ.Coop.H.STAFF = function(a)
  M.nRecv = M.nRecv + 1
  local h = A[a[2]]
  if not h then return "ERROR|STAFF|unknown " .. tostring(a[2]) end
  return h(a)
end

-- ---------------------------------------------------------------- reading the state (for the tests)
-- one line per staff member, sorted by key: the two games must give the same text
M.Roster = function()
  local r = {}
  for sKey, e in pairs(M.tByKey) do
    local bGone = try(function() return S:GetStaffMemberType(e) end) == nil
    if not bGone then
      r[#r + 1] = string.format("%s:%s:pay=%s:lvl=%s:fired=%s:research=%s", sKey, staffType(e),
        tostring(try(function() return num(S:GetSalary(e)) end)),
        tostring(try(function() return num(S:GetStaffMemberCurrentTrainingLevel(e)) end)),
        tostring(try(function() return S:WasStaffMemberFired(e) end)),
        tostring(try(function() return R:GetResearchTopicForStaff(e) end)))
    end
  end
  table.sort(r)
  return table.concat(r, ";")
end
M.Names = function()
  local r = {}
  for sKey, e in pairs(M.tByKey) do
    r[#r + 1] = sKey .. "=" .. tostring(try(function() return S:GetStaffRawName(e) end)) .. "/" .. tostring(try(function() return S:GetStaffUIName(e) end))
  end
  table.sort(r)
  return table.concat(r, ";")
end
M.Entity = function(sKey) return M.tByKey[sKey] end
M.Pos = function(sKey) local e = M.tByKey[sKey] return e and pos(e) or "unknown" end
M.State = function() return string.format("staffsync sent=%d recv=%d hired=%d notsent=%d", M.nSent, M.nRecv, M.nHired, M.nNotSent) end
M.Uninstall = function()
  for sName, prev in pairs(M.tPrev) do
    local sApi, sFn = sName:match("([^:]+):(.+)")
    rawset(tApi[sApi], sFn, prev)
  end
  MPZ.Coop.H.STAFF, MPZ.Coop.H.VENDOR, MPZ.Coop.H.STAFFQ, MPZ.Coop.H.STAFFA = nil, nil, nil, nil
end
local nAll, nNew = scan()
return "staffsync ready, staff=" .. nAll
