-- Simulation speed and pause: the HUD's MainHUD:ChangeSimulationSpeedSettings(bPause, nIndex) is the single place
-- the pause button and the speed button (1x / 2x / 5x) go through. Sent as SPEED|paused 0/1|speed index.
local MainHUD = require("Windows.MainHUD")
MPZ.Speed = MPZ.Speed or {}
local M = MPZ.Speed
-- The HUD of the zoo being played, never kept alive from here: this table outlives every zoo, and the HUD of a zoo that was left while its
-- screen was still drawn was destroyed just after the next one had loaded, with all it holds (see M.DropWorld, link.lua).
if not getmetatable(M) then
  local tHud = setmetatable({}, { __mode = "v" })
  M.hud = nil
  setmetatable(M, { __index = function(_, k) if k == "hud" then return tHud[1] end end, __newindex = function(t, k, v) if k == "hud" then tHud[1] = v else rawset(t, k, v) end end })
end
M.nGen = (M.nGen or 0) + 1
local nGen = M.nGen
if not M.tOrig or M.tOrigOf ~= tostring(MainHUD) then   -- (the game may load this module again with a zoo: its functions of now)
  M.tOrigOf = tostring(MainHUD)
  M.tOrig = { Change = MainHUD.ChangeSimulationSpeedSettings, Adv = MainHUD.OnAdvanceWhileRunning, Upd = MainHUD.UpdateDisplay }
end
local bRemote = false
rawset(MainHUD, "ChangeSimulationSpeedSettings", function(self, bPause, nIndex)
  M.hud = self
  local r = M.tOrig.Change(self, bPause, nIndex)
  -- the host started the game again itself while guests were loading the zoo: its choice, the pause is over
  local K = MPZ.Link
  if not bRemote and K and K.tSpeedBefore and not K.bSpeedOwn and not self.bPaused then K.tSpeedBefore = nil MPZ.log("LINK the host went on without waiting") end
  if not bRemote and M.nGen == nGen and MPZ.Coop then
    local s = "SPEED|" .. (self.bPaused and 1 or 0) .. "|" .. tostring(self.nTimeScaleIndex)
    MPZ.log("COOP send " .. s .. " -> " .. tostring(MPZ.Coop.N.send(s)))
  end
  return r
end)
rawset(MainHUD, "OnAdvanceWhileRunning", function(self, ...) M.hud = self return M.tOrig.Adv(self, ...) end)
rawset(MainHUD, "UpdateDisplay", function(self, ...) M.hud = self return M.tOrig.Upd(self, ...) end)
MPZ.Coop.H.SPEED = function(a)
  do   -- the HUD of the zoo that is there now: just after a load the one known may be that of the zoo before
    local ok, h = pcall(function() return api.world.GetScript(api.world.GetActive()):GetHUD() end)
    if ok and type(h) == "table" and h.ChangeSimulationSpeedSettings then M.hud = h end
  end
  local hud = M.hud
  if not hud then return "REFUSED|SPEED|hud not seen yet" end
  bRemote = true
  local ok, err = pcall(M.tOrig.Change, hud, a[2] == "1", tonumber(a[3]))
  bRemote = false
  return (ok and "OK" or "ERROR") .. "|SPEED|" .. (hud.bPaused and 1 or 0) .. "|" .. tostring(hud.nTimeScaleIndex) .. (ok and "" or "|" .. tostring(err))
end
M.State = function() local h = M.hud return h and ("paused=" .. tostring(h.bPaused) .. " speed=" .. tostring(h.nTimeScaleIndex)) or "hud not seen yet" end
return "speed ready"
