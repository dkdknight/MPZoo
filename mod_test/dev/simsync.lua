-- Keeps the simulation of the guest on the host's: game clock (date, season, hour), weather, cash, conservation credits.
-- The game has no function to set its clock, so the guest runs slightly faster or slower until its clock matches.
-- Host: sends "SIM|clock|weather|cash|unlimited|cc|unlimitedcc" every second. Guest: H.SIM applies it.
if MPZ.SimSync and MPZ.SimSync.Stop then pcall(MPZ.SimSync.Stop) end
local W = api.world.GetWorldAPIs()
local M = { nMaxRate = 0.25, nGain = 0.25, nLearn = 0.02, nSlow = MPZ.SimSync and MPZ.SimSync.nSlow or 0, nDead = 0.05, nErr = 0, nMaxErr = 0, nFrames = 0, nWeatherSet = 0, nCashSet = 0, nRate = 1 }
MPZ.SimSync = M
MPZ.nSimGen = (MPZ.nSimGen or 0) + 1
local nGen = MPZ.nSimGen
local function num(x) return tonumber(tostring(x)) end
-- seconds of game time since year 0
local function clock()
  local t = W.park:GetTimeOfMonth()
  return ((num(t:Year()) * 12 + num(t:Month())) + num(t:Prop())) * num(W.park:GetMonthDurationInSeconds())
end
M.Clock = clock
local function frame()
  local w = W.weather:GetHUDData()
  return string.format("SIM|%.3f|%s|%.2f|%d|%.2f|%d", clock(), tostring(w), num(W.money:GetCash()) - (MPZ.nCashLent or 0), W.money:HasUnlimitedCash() and 1 or 0,
    num(W.money:GetConservationCredits()), select(4, W.money:GetHUDData()) and 1 or 0)
end
M.Frame = frame
M.Stop = function()
  MPZ.nSimGen = MPZ.nSimGen + 1
  if M.ts then pcall(api.time.SetTimeScaler, M.ts, 1) pcall(api.time.ReleaseTimeScaler, M.ts) M.ts = nil end
  if M.nWeather then pcall(function() W.weather:ClearWeatherOverride() end) M.nWeather = nil end
end
-- guest side
MPZ.Coop.H.SIM = function(a)
  if MPZ.bNoSimApply then return "OK|SIM" end   -- this game's zoo is being handed to the host: its own money stays
  M.nFrames = M.nFrames + 1
  -- A clock that waited behind other actions before it was read (coop.lua says so) is older than it looks: compared with
  -- this game's clock of now, it made the simulation nearly stop, then run to catch up. It sets no speed: the simulation
  -- goes at its ordinary speed (with what this PC lacks, learnt below) until a clock read as it arrives says more.
  local bLate = M.bLate
  M.bLate = nil
  local k = 1
  if bLate then
    M.nLate = (M.nLate or 0) + 1
    M.nHostLast = nil
  else
    local e = tonumber(a[2]) - clock()   -- > 0: this game is behind the host
    M.nErr = e
    if M.nFrames > 5 and math.abs(e) > M.nMaxErr then M.nMaxErr = math.abs(e) end
    -- below 15 frames a second the game itself slows down (it caps its time step): what this PC lacks is learnt little by little and
    -- given back all the time, or its clock would stay about 2 s behind. Nothing is learnt while the game is paused.
    local nHost = tonumber(a[2])
    local nStep = M.nHostLast and math.max(0, math.min(4, nHost - M.nHostLast)) or 0
    M.nHostLast = nHost
    if nStep > 0 and math.abs(e) < 4 and math.abs(e) > M.nDead then M.nSlow = math.max(-0.2, math.min(2, M.nSlow + e * M.nLearn * nStep)) end
    if math.abs(e) > M.nDead then k = 1 + math.max(-M.nMaxRate, math.min(M.nMaxRate, e * M.nGain)) end
    -- far away (just after loading the host's zoo, which kept running meanwhile): catch up at up to 4x, or nearly stop
    if math.abs(e) > 2 then k = 1 + math.max(-0.9, math.min(3, e * 0.5)) end
  end
  k = math.max(0.1, math.min(4, k + M.nSlow))
  if not M.ts then M.ts = api.time.AcquireTimeScaler() end
  if k ~= M.nRate then api.time.SetTimeScaler(M.ts, k) M.nRate = k end
  local w = tonumber(a[3])
  -- (tHold: this player has just chosen another weather in the panel, the host does not know yet; skysync.lua)
  -- (not overridden any more: "random weather" was pressed here, which gives this game a weather of its own)
  if w and (w ~= M.nWeather or W.weather.IsWeatherOverriden and not W.weather:IsWeatherOverriden()) and not (M.tHold and api.time.GetTotalTimeUnscaled() < M.tHold) then W.weather:SetWeatherOverride(w) M.nWeather = w M.nWeatherSet = M.nWeatherSet + 1 end
  local bU = a[5] == "1"
  if W.money:HasUnlimitedCash() ~= bU then W.money:SetUnlimitedCash(bU) end
  local c = tonumber(a[4])
  if c and MPZ.nCashLent then c = c + MPZ.nCashLent end   -- (HD.pay in coop.lua: taken back within a frame or two)
  if c and math.abs(num(W.money:GetCash()) - c) > 0.5 then W.money:SetCash(c) M.nCashSet = M.nCashSet + 1 end
  -- (unlimited credits: sent since the first version, never applied)
  if a[7] and W.money.SetUnlimitedCCs and select(4, W.money:GetHUDData()) ~= (a[7] == "1") then W.money:SetUnlimitedCCs(a[7] == "1") end
  local cc = tonumber(a[6])
  if cc and math.abs(num(W.money:GetConservationCredits()) - cc) > 0.5 then W.money:SetConservationCredits(cc) end
  return "OK|SIM"
end
M.State = function()
  return string.format("simsync frames=%d err=%.3f s maxerr=%.3f s rate=%.3f slow=%.3f weatherset=%d cashset=%d", M.nFrames, M.nErr, M.nMaxErr, M.nRate, M.nSlow, M.nWeatherSet, M.nCashSet)
end
-- host side
if not MPZ.sCoopPeer then
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    local tNext = 0
    while MPZ.nSimGen == nGen do
      local t = api.time.GetTotalTimeUnscaled()
      if t >= tNext and not MPZ.bFrozen then
        tNext = t + (M.nPeriod or 1)
        local ok, s = pcall(frame)
        if ok then MPZ.Coop.N.send(s) M.nFrames = M.nFrames + 1 else M.sErr = tostring(s) end
      end
      if api.task.YieldFrame() then return end
    end
  end)
end
return "simsync ready"
