-- Marketing campaigns and wild territories.
--   MARKET|START|animal guid|campaign|tier|slot   MARKET|CANCEL|id   MARKET|DONE|id   MARKET|TIER|id|tier   MARKET|RENEW|id|0/1
-- A campaign's id holds the GUID of its animal: the same in every game.
--   OPTIONS|preset|text      the sandbox options, applied by a player during the game (all of them, as the options screen does)
--   DIFFICULTY|name          the difficulty, changed in the game's options
-- A conservation project ended or given up from the hub: this player's zoo is shared (its reward and its staff are this game's).
-- The zoo challenges need nothing: this version of the game ships with none (Components.ChallengeManager has empty lists).
if MPZ.GameSync and MPZ.GameSync.Uninstall then pcall(MPZ.GameSync.Uninstall) end
local W = api.world.GetWorldAPIs()
local A = W.animals
-- (an animal made here in place of the host's goes by the host's GUID, driftsync.lua)
local function guidOf(id) local g = A:EntityIDToAnimalGUID(id) return g ~= nil and MPZ.tTwin and MPZ.tTwin[tostring(g)] or g end
local M = { tPrev = {}, nSent = 0, nRecv = 0 }
MPZ.GameSync = M
local bApply = false
local function L(s) MPZ.log("GAME " .. tostring(s)) end
local function send(s) M.nSent = M.nSent + 1 L("send " .. s:sub(1, 160) .. " -> " .. tostring(MPZ.Coop.N.send(s))) end
local function clean(s) return (tostring(s):gsub("[|%c]", "/")) end

---------------------------------------------------------------- marketing
local mk
do
  local ok, m = pcall(function() return api.world.GetScript(api.world.GetActive()).tEnvironment:RequireInterface("Interfaces.IMarketingManager") end)
  if ok and type(m) == "table" then mk = m else L("no marketing manager: " .. tostring(m)) end
end
local function wrap(sFn, fnMsg)
  local prev = mk and mk[sFn]
  if type(prev) ~= "function" then if mk then L("no function " .. sFn) end return end
  M.tPrev[sFn] = { prev = prev, raw = rawget(mk, sFn) }
  rawset(mk, sFn, function(self, ...)
    local s
    if not bApply then local ok, r = pcall(fnMsg, ...) if ok then s = r else L("record error " .. sFn .. " " .. tostring(r)) end end
    local tR = table.pack(prev(self, ...))
    if s then send(s) end
    return table.unpack(tR, 1, tR.n)
  end)
end
wrap("StartMarketingCampaign", function(sName, nAnimal, nTier, nSlot)
  local g = guidOf(tonumber(nAnimal))
  return g and "MARKET|START|" .. clean(g) .. "|" .. clean(sName) .. "|" .. tostring(nTier) .. "|" .. tostring(nSlot or "")
end)
wrap("CancelMarketingCampaign", function(id) return "MARKET|CANCEL|" .. clean(id) end)
wrap("CompleteMarketingCampaign", function(id) return "MARKET|DONE|" .. clean(id) end)
wrap("ChangeTierForMarketingCampaign", function(id, n) return "MARKET|TIER|" .. clean(id) .. "|" .. tostring(n) end)
wrap("SetAutoRenewState", function(id, b) return "MARKET|RENEW|" .. clean(id) .. "|" .. (b and "1" or "0") end)
local function call(sFn, ...)
  local p = M.tPrev[sFn]
  if not p then return "REFUSED|MARKET|no manager" end
  bApply = true
  local ok, err = pcall(p.prev, mk, ...)
  bApply = false
  return ok and "OK|MARKET|" .. sFn or "ERROR|MARKET|" .. tostring(err)
end
MPZ.Coop.H.MARKET = function(a)
  M.nRecv = M.nRecv + 1
  if not mk then return "REFUSED|MARKET|no manager" end
  local c, id = a[2], a[3]
  if c == "START" then
    local e
    for _, x in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do if tostring(guidOf(x)) == id then e = x break end end
    if not e then return "REFUSED|MARKET|unknown animal " .. tostring(id) end
    if not (mk:GetAvailableCampaigns() or {})[a[4]] and not (mk.tMarketingData or {})[a[4]] then return "REFUSED|MARKET|unknown campaign" end
    if (mk:GetCurrentCampaigns() or {})[id .. "_marketing"] then return "OK|MARKET|running already" end
    return call("StartMarketingCampaign", a[4], e, tonumber(a[5]), tonumber(a[6]))
  end
  if not (mk:GetCurrentCampaigns() or {})[id] then return "OK|MARKET|over already" end   -- it may have ended here a moment earlier
  if c == "CANCEL" then return call("CancelMarketingCampaign", id)
  elseif c == "DONE" then return call("CompleteMarketingCampaign", id)
  elseif c == "TIER" and tonumber(a[4]) then return call("ChangeTierForMarketingCampaign", id, tonumber(a[4]))
  elseif c == "RENEW" then return call("SetAutoRenewState", id, a[4] == "1") end
  return "REFUSED|MARKET|" .. tostring(c)
end
M.Market = function()   -- for the tests
  local r = {}
  for id, t in pairs(mk and mk:GetCurrentCampaigns() or {}) do r[#r + 1] = id:sub(1, 8) .. ":" .. tostring(t.nMarketingTier) .. ":" .. tostring(t.bAutoRenew) end
  table.sort(r)
  return #r .. " " .. table.concat(r, " ")
end

---------------------------------------------------------------- wild territories
-- A territory comes with its herd, whose animals get an identity in this game only: the zoo is shared once it is placed or removed.
local tWild = {}
for _, sFn in ipairs({ "CommitWildTerritoryPreview", "DeleteWildTerritory", "RequestReleaseCommittedGroup", "DestroyReleaseGroupInStorage" }) do
  local prev = W.wildterritory and W.wildterritory[sFn]
  if type(prev) == "function" then
    tWild[sFn] = prev
    rawset(W.wildterritory, sFn, function(self, ...)
      local K = MPZ.Link
      local sWho = K and K.ArrivalsTaken and K.ArrivalsTaken()
      if sWho then
        if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, sWho .. " fait venir des animaux en ce moment : réessayez dans une minute ou deux.", sWho .. " is bringing animals right now: try again in a minute or two.", true) end
        return
      end
      if K and K.ShareZoo then pcall(K.ShareZoo, "wild territory (" .. sFn .. ")", sFn == "RequestReleaseCommittedGroup" and 30 or nil) end
      return prev(self, ...)
    end)
  end
end
---------------------------------------------------------------- sandbox options
local okO, SO = pcall(require, "Windows.SandboxOptionsMenu")
local fnApply = okO and type(SO) == "table" and SO.ApplyOptionValues or nil
if type(fnApply) == "function" then
  rawset(SO, "ApplyOptionValues", function(sm, money, t, sPreset, ...)
    local tR = table.pack(fnApply(sm, money, t, sPreset, ...))
    if not bApply and type(t) == "table" then
      local ok, s = pcall(MPZ.CoopSer.ser, t)
      if ok then send("OPTIONS|" .. clean(sPreset or "") .. "|" .. s) else L("options not sent: " .. tostring(s)) end
      if MPZ.Drift and MPZ.Drift.GuestRules then pcall(MPZ.Drift.GuestRules) end
    end
    return table.unpack(tR, 1, tR.n)
  end)
else L("no sandbox options: " .. tostring(SO)) end
MPZ.Coop.H.OPTIONS = function(a)
  M.nRecv = M.nRecv + 1
  if not fnApply then return "REFUSED|OPTIONS|not here" end
  local okT, t = pcall(MPZ.CoopSer.deser, table.concat(a, "|", 3), 1)
  if not okT or type(t) ~= "table" or type(t.nMoneyAmount) ~= "number" then return "REFUSED|OPTIONS|text" end
  local sm = api.world.GetScript(api.world.GetActive()).tEnvironment:RequireInterface("Interfaces.IScenarioManager")
  bApply = true
  local ok, err = pcall(fnApply, sm, W.money, t, a[2] ~= "" and a[2] or nil)
  bApply = false
  if MPZ.Drift and MPZ.Drift.GuestRules then pcall(MPZ.Drift.GuestRules) end   -- births and deaths stay the host's business
  return ok and "OK|OPTIONS" or "ERROR|OPTIONS|" .. tostring(err)
end
---------------------------------------------------------------- difficulty (tried on two PCs: difficulty2_test.py)
local smD, fnDiff
do
  local ok, sm = pcall(function() return api.world.GetScript(api.world.GetActive()).tEnvironment:RequireInterface("Interfaces.IScenarioManager") end)
  if ok and type(sm) == "table" and type(sm.SetGameDifficulty) == "function" then
    smD, fnDiff = sm, sm.SetGameDifficulty
    M.rawDiff = rawget(sm, "SetGameDifficulty")
    rawset(sm, "SetGameDifficulty", function(self, s, ...)
      local tR = table.pack(fnDiff(self, s, ...))
      if not bApply and type(s) == "string" then send("DIFFICULTY|" .. clean(s)) end
      return table.unpack(tR, 1, tR.n)
    end)
  end
end
MPZ.Coop.H.DIFFICULTY = function(a)
  M.nRecv = M.nRecv + 1
  if not fnDiff then return "REFUSED|DIFFICULTY|not here" end
  -- a name the game does not know must not reach it
  local okD, d = pcall(function() return require("Database.GameDatabase").GetGameDifficultyData(a[2]) end)
  if not okD or not d then return "REFUSED|DIFFICULTY|unknown " .. tostring(a[2]) end
  if smD.GetGameDifficulty and smD:GetGameDifficulty() == a[2] then return "OK|DIFFICULTY" end
  bApply = true
  local ok, err = pcall(fnDiff, smD, a[2])
  bApply = false
  return ok and "OK|DIFFICULTY" or "ERROR|DIFFICULTY|" .. tostring(err)
end

---------------------------------------------------------------- conservation projects (tried on two PCs from the hub with a project that does not exist: the zoo is shared)
local tCons = {}
for _, sFn in ipairs({ "RequestCompleteConservationProject", "RequestDeleteConservationProject" }) do
  local prev = W.park and W.park[sFn]
  if type(prev) == "function" then
    tCons[sFn] = prev
    rawset(W.park, sFn, function(self, ...)
      local tR = table.pack(prev(self, ...))
      local K = MPZ.Link
      if K and K.ShareZoo then pcall(K.ShareZoo, "conservation project (" .. sFn .. ")", 30) end
      return table.unpack(tR, 1, tR.n)
    end)
  end
end
M.Uninstall = function()
  if fnDiff then rawset(smD, "SetGameDifficulty", M.rawDiff) end
  for k, p in pairs(tCons) do rawset(W.park, k, p) end
  MPZ.Coop.H.DIFFICULTY = nil
  if fnApply then rawset(SO, "ApplyOptionValues", fnApply) end
  MPZ.Coop.H.OPTIONS = nil
  for k, p in pairs(M.tPrev) do rawset(mk, k, p.raw) end
  for k, p in pairs(tWild) do rawset(W.wildterritory, k, p) end
  MPZ.Coop.H.MARKET = nil
end
return "gamesync ready, marketing=" .. tostring(mk ~= nil)
