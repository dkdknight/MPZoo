-- Work zones of the staff ("patrol zones"), replicated call by call as the game's own tool makes them:
--   ZONE|CREATE|uid            ZONE|CLEAR|uid            ZONE|NAME|uid|name          ZONE|DEL|uid
--   ZONE|PART|uid|part id      (a placed part: the receiver's own id for it; coop.lua's out() writes it for each peer)
--   ZONE|ENT|uid|place         (a habitat, an exhibit, a facility entity: named by where it stands, see setsync.lua)
--   ZONE|STAFF|staff key|uid   (uid "none": no zone)
-- A zone is never named by its id (nothing says the ids are the same in both games) but by a uid:
--   "z<name>#<rank>" for the zones of the loaded zoo (rank among the zones of that name, in id order),
--   "h<n>" for those the host creates in this session, "g<tag>-<n>" for a guest's (tag: this game's, so that two guests
--   never make the same uid).
if MPZ.ZoneSync and MPZ.ZoneSync.Uninstall then pcall(MPZ.ZoneSync.Uninstall) end
local W = api.world.GetWorldAPIs()
local S = W.staff
local M = { tPrev = {}, tUid = {}, tId = {}, nSent = 0, nRecv = 0, nNotSent = 0 }
MPZ.ZoneSync = M
local NULL = 4294967295   -- "no zone" for the game
local bApply = false
local function L(s) MPZ.log("ZONE " .. tostring(s)) end
local function clean(s) return (tostring(s):gsub("[|~%c]", "/")) end
local function send(s)
  M.nSent = M.nSent + 1
  if s:find("\1", 1, true) and MPZ.Coop.Out then L("send " .. s:gsub("[\1\2]", "") .. " (each peer with its ids)") MPZ.Coop.Out(s) return end
  L("send " .. s .. " -> " .. tostring(MPZ.Coop.N.send(s)))
end
-- a tag of this game for the uids of the zones a guest creates
local function tag()
  local h = 0
  local s = tostring(MPZ.Lobby and MPZ.Lobby.Name and MPZ.Lobby.Name() or "") .. tostring(api.time.GetTotalTimeUnscaled())
  for i = 1, #s do h = (h * 31 + s:byte(i)) % 1679616 end   -- 36^4
  local r, d = "", "0123456789abcdefghijklmnopqrstuvwxyz"
  for _ = 1, 4 do local k = h % 36 r = d:sub(k + 1, k + 1) .. r h = h // 36 end
  return r
end
local sTag = MPZ.sCoopPeer and tag() or nil
local function register(uid, id) M.tUid[id] = uid M.tId[uid] = id end
local function zones()
  local ok, t = pcall(function() return S:GetAllPatrolZones(false, true) end)
  local r = {}
  if ok and type(t) == "table" then
    for _, v in pairs(t) do if type(v) == "table" and v.id ~= nil then r[#r + 1] = { id = v.id, sName = tostring(v.sName) } end end
  end
  table.sort(r, function(a, b) return a.id < b.id end)
  return r
end
local function scan()
  local tRank, n = {}, 0
  for _, z in ipairs(zones()) do
    if not M.tUid[z.id] then
      tRank[z.sName] = (tRank[z.sName] or 0) + 1
      register("z" .. clean(z.sName) .. "#" .. tRank[z.sName], z.id)
      n = n + 1
    end
  end
  return n
end
-- host, to a guest that loads the zoo while the session goes on: name#rank=uid of the zones it would name otherwise (ZONE|KEYS|...)
M.KeysText = function()
  scan()
  local tRank, r = {}, {}
  for _, z in ipairs(zones()) do
    tRank[z.sName] = (tRank[z.sName] or 0) + 1
    local sNow = "z" .. clean(z.sName) .. "#" .. tRank[z.sName]
    if M.tUid[z.id] and M.tUid[z.id] ~= sNow then r[#r + 1] = sNow .. "~" .. M.tUid[z.id] end
  end
  return table.concat(r, "~~")
end
-- what the tests and the drift watch compare: the zones' names, and for each staff member the name of its zone
M.List = function()
  local r, tName = {}, {}
  for _, z in ipairs(zones()) do r[#r + 1] = z.sName tName[z.id] = z.sName end
  table.sort(r)
  local a = {}
  if MPZ.StaffSync then
    for sKey, e in pairs(MPZ.StaffSync.tByKey) do
      local ok, id = pcall(function() return S:GetStaffMemberPatrolZone(e) end)
      if ok and id ~= nil and id ~= NULL and tName[id] then a[#a + 1] = sKey .. "=" .. tName[id] end
    end
  end
  table.sort(a)
  return #r .. ":" .. table.concat(r, ",") .. " | " .. table.concat(a, ",")
end
M.Summary = function()
  local r = {}
  for _, z in ipairs(zones()) do r[#r + 1] = z.sName end
  table.sort(r)
  local h = 0
  local s = table.concat(r, "\n")
  for i = 1, #s do h = (h * 31 + s:byte(i)) % 1000000007 end
  return #r .. "/" .. h
end
M.State = function() return string.format("zonesync sent=%d recv=%d notsent=%d zones=%s", M.nSent, M.nRecv, M.nNotSent, M.Summary()) end

local nSeq = 0
local function wrap(sFn, fnBefore, fnAfter)
  local prev = S[sFn]
  if type(prev) ~= "function" then L("no function staff:" .. sFn) return end
  M.tPrev[sFn] = prev
  rawset(S, sFn, function(self, ...)
    local sMsg
    if not bApply and fnBefore then
      local ok, r = pcall(fnBefore, ...)
      if ok then sMsg = r else L("record error " .. sFn .. " " .. tostring(r)) end
    end
    local tR = table.pack(prev(self, ...))
    if not bApply and fnAfter then
      local ok, r = pcall(fnAfter, tR[1], ...)
      if ok then sMsg = r else L("record error " .. sFn .. " " .. tostring(r)) end
    end
    if sMsg then send(sMsg) end
    return table.unpack(tR, 1, tR.n)
  end)
end
local function uidOf(id, sFn)
  local uid = M.tUid[id]
  if not uid then scan() uid = M.tUid[id] end
  if not uid then M.nNotSent = M.nNotSent + 1 L("NOT SENT " .. sFn .. ": zone " .. tostring(id) .. " is not known") end
  return uid
end
wrap("CreatePatrolZone", nil, function(id)
  if id == nil then return nil end
  nSeq = nSeq + 1
  local uid = sTag and ("g" .. sTag .. "-" .. nSeq) or ("h" .. nSeq)
  register(uid, id)
  return "ZONE|CREATE|" .. uid
end)
wrap("ClearPatrolZone", function(id) local uid = uidOf(id, "ClearPatrolZone") return uid and ("ZONE|CLEAR|" .. uid) end)
wrap("SetPatrolZoneName", function(id, sName) local uid = uidOf(id, "SetPatrolZoneName") return uid and ("ZONE|NAME|" .. uid .. "|" .. clean(sName)) end)
wrap("DestroyPatrolZone", function(id)
  local uid = uidOf(id, "DestroyPatrolZone")
  if uid then M.tUid[id] = nil M.tId[uid] = nil return "ZONE|DEL|" .. uid end
end)
wrap("AddPlacementPartToPatrolZone", function(id, nPart)
  local uid = uidOf(id, "AddPlacementPartToPatrolZone")
  if not uid then return nil end
  local C = MPZ.Coop
  if type(nPart) ~= "number" then M.nNotSent = M.nNotSent + 1 L("NOT SENT part " .. tostring(nPart) .. " of zone " .. uid) return nil end
  return "ZONE|PART|" .. uid .. "|" .. C.Pid(nPart)   -- each peer gets its own id for the part (a peer that does not know it gets nothing)
end)
wrap("AddEntityToPatrolZone", function(id, e)
  local uid = uidOf(id, "AddEntityToPatrolZone")
  if not uid then return nil end
  local sKey = MPZ.SetSync and MPZ.SetSync.Key and MPZ.SetSync.Key(e)
  if not sKey then M.nNotSent = M.nNotSent + 1 L("NOT SENT entity " .. tostring(e) .. " of zone " .. uid .. ": not an object the mod can name") return nil end
  return "ZONE|ENT|" .. uid .. "|" .. sKey
end)
wrap("SetStaffMemberPatrolZone", function(e, id)
  local sKey = MPZ.StaffSync and MPZ.StaffSync.tKeyOf[e]
  if not sKey then M.nNotSent = M.nNotSent + 1 L("NOT SENT SetStaffMemberPatrolZone: unknown staff entity " .. tostring(e)) return nil end
  if id == nil or id == NULL then return "ZONE|STAFF|" .. sKey .. "|none" end
  local uid = uidOf(id, "SetStaffMemberPatrolZone")
  return uid and ("ZONE|STAFF|" .. sKey .. "|" .. uid)
end)

local function apply(fn, ...)
  local bPrev = bApply
  bApply = true
  local ok, r = pcall(fn, ...)
  bApply = bPrev
  return ok, r
end
MPZ.Coop.H.ZONE = function(a)
  M.nRecv = M.nRecv + 1
  local sOp, P = a[2], M.tPrev
  local function zone(uid)
    local id = M.tId[uid]
    if not id then scan() id = M.tId[uid] end
    return id
  end
  local ok, err = true, nil
  if sOp == "KEYS" then
    if not MPZ.sCoopPeer then return "REFUSED|ZONE|KEYS|host" end
    local t, n = {}, 0
    for sItem in (table.concat(a, "|", 3) .. "~~"):gmatch("(.-)~~") do
      local sNow, uid = sItem:match("^(.*)~(.*)$")
      local id = sNow and M.tId[sNow]
      if id then t[uid] = id M.tId[sNow] = nil n = n + 1 end
    end
    for uid, id in pairs(t) do register(uid, id) end
    return "OK|ZONE|KEYS|" .. n
  elseif sOp == "CREATE" then
    if M.tId[a[3]] then return "REFUSED|ZONE|CREATE|" .. a[3] .. "|uid already used" end
    local id
    ok, id = apply(function() return P.CreatePatrolZone(S) end)
    if ok and id ~= nil then register(a[3], id) else return "ERROR|ZONE|CREATE|" .. tostring(id) end
  elseif sOp == "STAFF" then
    local e = MPZ.StaffSync and MPZ.StaffSync.tByKey[a[3]]
    if not e then return "REFUSED|ZONE|STAFF|unknown staff " .. tostring(a[3]) end
    local id = a[4] == "none" and NULL or zone(a[4])
    if not id then return "REFUSED|ZONE|STAFF|unknown zone " .. tostring(a[4]) end
    ok, err = apply(function() return P.SetStaffMemberPatrolZone(S, e, id) end)
  else
    local id = zone(a[3])
    if not id then return "REFUSED|ZONE|" .. tostring(sOp) .. "|unknown zone " .. tostring(a[3]) end
    if sOp == "CLEAR" then ok, err = apply(function() return P.ClearPatrolZone(S, id) end)
    elseif sOp == "NAME" then ok, err = apply(function() return P.SetPatrolZoneName(S, id, a[4] or "") end)
    elseif sOp == "DEL" then
      ok, err = apply(function() return P.DestroyPatrolZone(S, id) end)
      M.tUid[id] = nil M.tId[a[3]] = nil
    elseif sOp == "PART" then
      local nPart = tonumber(a[4])   -- already this game's id
      if not nPart or W.placement:GetPartResourceName(nPart) == nil then return "REFUSED|ZONE|PART|no part " .. tostring(a[4]) end
      ok, err = apply(function() return P.AddPlacementPartToPatrolZone(S, id, nPart) end)
    elseif sOp == "ENT" then
      local e = MPZ.SetSync and MPZ.SetSync.Find and MPZ.SetSync.Find(a[4])
      if not e then return "REFUSED|ZONE|ENT|no object at " .. tostring(a[4]) end
      ok, err = apply(function() return P.AddEntityToPatrolZone(S, id, e) end)
    else return "REFUSED|ZONE|unknown operation " .. tostring(sOp) end
  end
  if not ok then return "ERROR|ZONE|" .. tostring(sOp) .. "|" .. tostring(err) end
  return "OK|ZONE|" .. tostring(sOp) .. "|" .. tostring(a[3])
end
M.Uninstall = function()
  for sFn, prev in pairs(M.tPrev) do rawset(S, sFn, prev) end
  MPZ.Coop.H.ZONE = nil
end
return "zonesync ready, " .. scan() .. " zones"
