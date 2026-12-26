-- The animals of the exhibits, one by one: what the host's zoo has and this one has not is made here, what the host no longer has goes, and nobody
-- loads the zoo. (Those of the habitats: driftsync.lua.)
--   EXQ   a guest asks, when the comparison of driftsync.lua shows a difference
--   EXA|uid~x~exhibit~species~gender~contraceptive~name;...|p   the answer (p: the host could not name them all, so none is taken away)
-- The game gives an animal made here an id (UID) of its own: MPZ.tExTwin keeps under which one the host knows it, and it goes by that one in every
-- message (animalsync.lua, setsync.lua). No function sets its age, its colours or its genes: those come right with the next load.
-- Real game, 26/12/2026: AddAnimalToExhibit is free, true makes a male, 0 when the exhibit has no resting point left; the UID of a new animal reads ""
-- in the frame it is made in; TryDestroyExhibitAnimalEntity takes the UID, always answers true, and the animal is gone a frame later.
-- MPZ.bNoExhibitTwins = true: told and loaded, as before.
if MPZ.Exhibit and MPZ.Exhibit.Uninstall then pcall(MPZ.Exhibit.Uninstall) end
local W = api.world.GetWorldAPIs()
local X = W.exhibits
local M = { tStored = {}, tSince = {}, tOdd = {}, tTry = {}, nMade = 0, nGone = 0, nPaired = 0 }
MPZ.Exhibit = M
MPZ.tExTwin = MPZ.tExTwin or {}   -- UID here -> UID at the host
local MOST = 40                   -- made for one answer
local function L(s) MPZ.log("EXHIBIT " .. tostring(s)) end
local function now() return api.time.GetTotalTimeUnscaled() end
-- the name the host knows an animal of this zoo by
M.Name = function(uid) if uid == nil then return nil end return MPZ.tExTwin[tostring(uid)] or uid end
-- every animal in an exhibit: { [UID at the host] = { uid = as the game gives it, e = entity, x = exhibit, sp =, sex =, con = } }, and whether all could be read
M.List = function()
  local r, bAll, n = {}, true, 0
  for _, x in pairs(W.facilities:GetAllExhibitEntityIDs() or {}) do
    for _, a in pairs(X:GetAnimalsInExhibit(x) or {}) do
      local uid = type(a) == "table" and X:ExhibitAnimalEntityIDToUID(a.nEntityID) or nil
      if uid == nil or tostring(uid) == "" then bAll = false
      else n = n + 1 r[tostring(M.Name(uid))] = { uid = uid, e = a.nEntityID, x = x, sp = tostring(a.sSpecies), sex = tonumber(a.nGender) or 0, con = a.bUsingContraceptive == true } end
    end
  end
  return r, bAll, n
end
-- the animal of this zoo the host knows by that name, as the game wants it; nil: in no exhibit here
M.Here = function(sHost) local a = M.List()[tostring(sHost)] if a then return a.uid, a.e, a.x end end
-- ... also one that is dead or in storage: by its name alone
M.Back = function(sHost) for uid, g in pairs(MPZ.tExTwin) do if g == tostring(sHost) then return uid end end end
-- An animal put in storage by both games can be placed again by both. It is in no exhibit meanwhile: remembered as it goes there.
M.Store = function(sHost) local uid = M.Here(sHost) if uid ~= nil then M.tStored[tostring(sHost)] = uid end end
M.Stored = function(sHost) return M.tStored[tostring(sHost)] end
M.Summary = function(fHash)
  local r = {}
  local t = M.List()
  for g in pairs(t) do r[#r + 1] = g end
  if MPZ.sCoopPeer and not MPZ.tExKnown then   -- those that came with the host's zoo; the ones this player brings are never taken away
    MPZ.tExKnown = {}
    local K = MPZ.Link
    for g in pairs(t) do if not (K and K.tNew and K.tNew[g]) then MPZ.tExKnown[g] = true end end
  end
  for g in pairs(M.tSince) do if not t[g] then M.tSince[g] = nil end end
  for g in pairs(t) do M.tSince[g] = M.tSince[g] or now() end
  table.sort(r)
  return #r .. "/" .. fHash(table.concat(r, ","))
end
local function describe(g, a)
  local sKey = MPZ.SetSync and MPZ.SetSync.Key(a.x)
  if not sKey then return nil end
  local ok, s = pcall(X.GetExhibitAnimalName, X, a.e)
  return table.concat({ g, "x", sKey, a.sp, string.format("%d", math.floor(a.sex)), a.con and "1" or "0", (tostring(ok and s or ""):gsub("[|~;%c]", " ")) }, "~")
end
M.Describe = function(g) local a = M.List()[g] return a and describe(g, a) end
M.Is = function(s) return s:match("^[^~]*~x~") ~= nil end
local function read(s)
  local g, sKey, sp, sex, con, sName = s:match("^([^~]+)~x~([^~]*)~([^~]*)~([^~]*)~([^~]*)~(.*)$")
  return g and { g = g, sKey = sKey, sp = sp, sex = tonumber(sex) or 0, con = con == "1", sName = sName }
end
local function isExhibit(e) for _, x in pairs(W.facilities:GetAllExhibitEntityIDs() or {}) do if x == e then return true end end return false end
local function known(sp) for _, v in pairs(X:GetAnimalDatabaseEntries() or {}) do if v.sSpecies == sp then return true end end return false end
-- one like it -> its entity; nil and why
local function add(d)
  local x = MPZ.SetSync and MPZ.SetSync.Find(d.sKey)
  if not x or not isExhibit(x) then return nil, "no exhibit at " .. tostring(d.sKey) end
  if not known(d.sp) then return nil, "no species " .. d.sp end
  local nTerrain = X:GetExhibitTerrainType(x)
  if nTerrain == nil or not X:ExhibitTerrainTypeSupportsSpecies(nTerrain, d.sp) then return nil, "the exhibit is not one for " .. d.sp end
  local e
  if d.sex == 2 then e = X:AddColonyAnimalToExhibit(x, d.sp)
  else
    if (tonumber(X:GetVacantRestingPointCount(x, d.sp)) or 0) <= 0 then return nil, "no resting point left for " .. d.sp end
    e = X:AddAnimalToExhibit(x, d.sp, d.sex == 0)
  end
  if type(e) ~= "number" or e == 0 then return nil, "the game made no " .. d.sp end
  return e
end
local function dress(uid, d)   -- (by the game's own functions: nothing is sent)
  local t = MPZ.SetSync and MPZ.SetSync.tPrev or {}
  local fName = t["exhibits:SetExhibitAnimalNameUsingUID"] or X.SetExhibitAnimalNameUsingUID
  local fCon = t["exhibits:SetExhibitAnimalUsingContraceptiveUsingUID"] or X.SetExhibitAnimalUsingContraceptiveUsingUID
  if d.sName ~= "" and d.sex ~= 2 then pcall(fName, X, uid, d.sName) end
  if d.sex ~= 2 then pcall(fCon, X, uid, d.con) end
end
-- Makes one like each of these descriptions -> { [name in the description] = UID here }. Called by a handler: it waits for the game.
M.Make = function(tDesc)
  local tNew, r = {}, {}
  for _, s in ipairs(tDesc) do
    local d = read(s)
    if d then
      local ok, e, sWhy = pcall(add, d)
      if ok and e then tNew[#tNew + 1] = { d = d, e = e }
      else L("one like " .. d.g:sub(1, 12) .. " could not be made: " .. tostring(ok and sWhy or e)) end
    end
  end
  for _ = 1, 60 do
    if #tNew == 0 then break end
    coroutine.yield()
    local tIs = {}
    for _, x in pairs(W.facilities:GetAllExhibitEntityIDs() or {}) do for _, a in pairs(X:GetAnimalsInExhibit(x) or {}) do if type(a) == "table" then tIs[a.nEntityID] = true end end end
    for i = #tNew, 1, -1 do
      local n = tNew[i]
      local uid = tIs[n.e] and X:ExhibitAnimalEntityIDToUID(n.e) or nil
      if uid ~= nil and tostring(uid) ~= "" then
        table.remove(tNew, i)
        r[n.d.g] = tostring(uid)
        M.nMade = M.nMade + 1
        dress(uid, n.d)
        L("one like " .. n.d.g:sub(1, 12) .. " (" .. n.d.sp .. ") made here: " .. tostring(uid):sub(1, 12))
      end
    end
  end
  for _, n in ipairs(tNew) do L("one like " .. n.d.g:sub(1, 12) .. " never came") end
  return r
end
MPZ.Coop.H.EXQ = function()
  if MPZ.sCoopPeer then return "REFUSED|EXQ|guest" end
  local t, bAll = M.List()
  local r = {}
  for g, a in pairs(t) do local s = describe(g, a) if s then r[#r + 1] = s else bAll = false end end
  table.sort(r)
  return "EXA|" .. table.concat(r, ";") .. (bAll and "" or "|p")
end
MPZ.Coop.H.EXA = function(a)
  local K = MPZ.Link
  if not MPZ.sCoopPeer or MPZ.bNoExhibitTwins or MPZ.Drift and MPZ.Drift.Sharing and MPZ.Drift.Sharing() then return "OK|EXA|0" end
  local mine, bAll = M.List()
  if not bAll then return "OK|EXA|later" end   -- (one was made in this very frame)
  MPZ.tExKnown = MPZ.tExKnown or {}
  local tHost, tMissing, tExtra = {}, {}, {}
  for s in tostring(a[2] or ""):gmatch("[^;]+") do
    local d = read(s)
    if d then
      tHost[d.g] = d MPZ.tExKnown[d.g] = true
      if not mine[d.g] then tMissing[#tMissing + 1] = { d = d, s = s } end
    end
  end
  local function new(g) return K and (K.tNew and K.tNew[g] or K.tGive and K.tGive.want[g]) end
  for g, x in pairs(mine) do if not tHost[g] then tExtra[g] = x end end
  -- One the host lacks and one missing here that are the same but for the id: the same animal, made by each game for itself, or one that took the
  -- place of another at the host. It only changes its name.
  for i = #tMissing, 1, -1 do
    local d, best = tMissing[i].d, nil
    for g, x in pairs(tExtra) do
      if not new(g) and x.sp == d.sp and x.sex == d.sex and MPZ.SetSync and MPZ.SetSync.Key(x.x) == d.sKey then best = g break end
    end
    if best then
      MPZ.tExTwin[tostring(tExtra[best].uid)] = d.g
      dress(tExtra[best].uid, d)
      L(best:sub(1, 12) .. " here is the host's " .. d.g:sub(1, 12) .. " (" .. d.sp .. ")")
      M.nPaired = M.nPaired + 1
      tExtra[best] = nil
      table.remove(tMissing, i)
    end
  end
  local nOut, tOurs = 0, nil
  for g, x in pairs(tExtra) do
    if MPZ.tExKnown[g] and not new(g) then
      -- (one placed again a moment ago: the host may not have been told yet when it answered)
      if a[3] ~= "p" and M.tSince[g] and now() - M.tSince[g] > 15 then
        nOut = nOut + 1
        local ok, err = pcall(X.TryDestroyExhibitAnimalEntity, X, x.uid)
        MPZ.tExTwin[tostring(x.uid)] = nil
        L(g:sub(1, 12) .. " (" .. x.sp .. ") is no longer in the host's exhibits, taken away here -> " .. tostring(ok) .. (ok and "" or " " .. tostring(err)))
      end
    else   -- this player's own, unknown to the host: told, never taken away (seen twice: its message may be on its way)
      M.tOdd[g] = (M.tOdd[g] or 0) + 1
      if M.tOdd[g] >= 2 then M.tOdd[g] = nil tOurs = tOurs or {} tOurs[g] = true end
    end
  end
  M.nGone = M.nGone + nOut
  if nOut > 0 then for _ = 1, 3 do coroutine.yield() end end   -- (their resting points are free then)
  local t, tDo = now(), {}
  for _, m in ipairs(tMissing) do
    local y = M.tTry[m.d.g]
    if #tDo < MOST and (not y or y.n < 5 or t - y.t > 600) then tDo[#tDo + 1] = m.s M.tTry[m.d.g] = { n = (y and y.n or 0) + 1, t = t } end
  end
  local nMade = 0
  for g, uid in pairs(M.Make(tDo)) do MPZ.tExTwin[uid] = g M.tTry[g] = nil nMade = nMade + 1 end
  if tOurs and MPZ.Drift and MPZ.Drift.Give then MPZ.Drift.Give(tOurs) end
  if MPZ.Drift then MPZ.Drift.tMine = nil end   -- (worked out again before the next comparison)
  L("exhibits: " .. #tMissing .. " missing, " .. nMade .. " made, " .. nOut .. " taken away")
  return "OK|EXA|" .. nMade .. "|" .. nOut
end
M.State = function() return string.format("exhibit made=%d gone=%d paired=%d", M.nMade, M.nGone, M.nPaired) end
M.Uninstall = function() MPZ.Coop.H.EXQ, MPZ.Coop.H.EXA = nil, nil end
return "exhibit ready"
