-- Game-level link between the games. Loaded once by boot.lua; it survives the loading of a zoo.
-- The host has up to 8 guests (slots 1..8 of the library); a guest has one peer, its host, in slot 1. Every guest talks to
-- the host only: the host answers the one that acted and passes its actions on to the others (coop.lua).
--   * owns the connection (host listens, guest connects and reconnects);
--   * starts the session modules (session.lua) when a zoo is loaded, stops them before the zoo is unloaded;
--   * full synchronisation: the host saves its zoo to a file with the game's own function, sends the file, the guest
--     loads it. Used when a guest joins (even from the main menu), when either side comes back from another world,
--     and on demand (MPZ.Link.Resync()). After it both games hold the same zoo, with the same entity ids.
-- The host only listens to a guest that said HELLO with the same version of the mod and the same password, and only such
-- guests receive anything (the library's "admitted" peers). A full synchronisation goes to the guest that needs it: the others and the host
-- play on (M.Need, hostSync). To every guest, paused, only at the start of a game and once the host took a guest's zoo.
-- Messages: HELLO|version|password|size of the game's executable, RESYNC|BEGIN|game mode, FILE|BEGIN|size, <file frames>, FILE|END|size|sent, RESYNC|SAVED (what was told before is in the file), RESYNC|DONE, RESYNC|FAILED|why,
--           RESYNC|ASK (guest asks for a full synchronisation), BYE|why, KA (sign of life, every 5 s).
-- A link that stays silent for 45 s is closed (cable pulled, game frozen): the guest then tries again, the host listens again.
local global = _G
local api, pcall, tostring, tonumber, coroutine, table, string = global.api, global.pcall, global.tostring, global.tonumber, global.coroutine, global.table, global.string
local MPZ = global.MPZ
local N = MPZ.N
if MPZ.Link and MPZ.Link.nGen then MPZ.Link.nGen = MPZ.Link.nGen + 1 end
local M = { nGen = MPZ.Link and MPZ.Link.nGen or 1, sRole = MPZ.Link and MPZ.Link.sRole, sPeer = MPZ.Link and MPZ.Link.sPeer, nPort = MPZ.Link and MPZ.Link.nPort or 47800,
  bUp = MPZ.Link and MPZ.Link.bUp or false, sState = "idle", tBuf = {}, nSyncs = 0, tReady = nil, tRetry = 0, bPeerHello = MPZ.Link and MPZ.Link.bPeerHello or false,
  tPeers = MPZ.Link and MPZ.Link.tPeers or {} }   -- tPeers[slot] = { bHello, tLastRx }
M.tRefused = {}   -- guests told no, their connection about to be closed: { [slot] = when }
MPZ.Link = M
local sFileVfs = "/run/MPZoo/sync.bin"
local function sFileOs() return MPZ.sGame .. "MPZoo\\sync.bin" end
local function L(s) MPZ.log("LINK " .. tostring(s)) end
local function now() return api.time.GetTotalTimeUnscaled() end
local function lsm() return api.game.GetEnvironment():RequireInterface("Interfaces.IParkLoadSaveManager") end
local tStream = { ANIM = true, APOS = true, SIM = true, SKY = true, GUESTS = true, GUESTQ = true, GUESTA = true, RATING = true, FENCES = true, HEALTH = true, NARR = true, LOANS = true, PINS = true, NAMES = true, OK = true, REFUSED = true, ERROR = true, PONG = true, PING = true }

-- A career played as a guest: what gives something or writes the player's own career is the host's alone (medals in the
-- profile, the hub and the platform's statistics, conservation projects, animals to release, market listings, cash, illnesses,
-- autosave, game speed). Kept from before the host's zoo is loaded until this player leaves the game: the story replays the
-- events of its chapter and stage at each load, before the session's modules are back.
local tGuardEvents = { "MedalComplete", "CreateConservationProject", "CreateReleaseGroup", "SpawnExchangeListing", "RequestAutosave", "ReturnToDefaultSpeed",
  "AddCash", "MakeAnimalSick" }
M.tGuard = M.tGuard or {}
M.CareerGuard = function(bOn)
  local okE, Event = pcall(require, "Events.Event")
  for _, s in ipairs(tGuardEvents) do
    local okC, C = pcall(require, "Events.EventAction" .. s)
    local g = M.tGuard[s]
    if g and (not bOn or g.C ~= C) then   -- given back (or the game made the class anew)
      if rawget(g.C, "Execute") == g.fn then rawset(g.C, "Execute", g.raw) end
      M.tGuard[s] = nil g = nil
    end
    if bOn and not g and okE and okC and type(C) == "table" and type(C.Execute) == "function" then
      g = { C = C, raw = rawget(C, "Execute") }
      g.fn = function(self, ...)
        M.nGuarded = (M.nGuarded or 0) + 1
        L("career, left to the host: " .. s)
        return Event.Execute(self, ...)   -- (marks the event as done)
      end
      rawset(C, "Execute", g.fn)
      M.tGuard[s] = g
    end
  end
  if bOn and not M.cCareerSave then   -- this game never saves the host's career in this player's own saves
    pcall(function() M.cCareerSave = api.save.CreateSaveSuspensionControl() M.cCareerSave:SuspendAutosave(api.player.GetGameOwner(), nil, "wait") end)
  elseif not bOn and M.cCareerSave then
    pcall(function() M.cCareerSave:ResumeAutosave() end) M.cCareerSave = nil
  end
  local n = 0
  for _ in pairs(M.tGuard) do n = n + 1 end
  return n
end
-- true when a zoo is loaded, active and no load is pending
local function worldReady()
  local ok, r = pcall(function()
    if api.world.GetActive() ~= "sandbox" then return false end
    if api.game.IsInWorldSwitch and api.game.IsInWorldSwitch() then return false end   -- (the old zoo and the new one are both "sandbox")
    if lsm():HasPendingParkLoad() then return false end
    local W = api.world.GetWorldAPIs()
    return W ~= nil and W.park ~= nil and W.placement ~= nil and W.park:GetParkName() ~= nil
  end)
  return ok and r == true
end
M.WorldReady = worldReady
-- The planet hub (animal market, storage, research, conservation...) is shown with the zoo kept loaded in the background:
-- that is not the main menu, the game goes on when the player comes back.
-- Never asked during a world change, nor once the player asked for the main menu: the zoo's world is being unloaded then,
-- and asking about it crashed the game (21/12/2026).
M.InHub = function()
  if MPZ.bLeavingZoo or MPZ.bQuitToMenu then return false end
  local ok, r = pcall(function()
    if api.world.GetActive() == "sandbox" then return false end
    if api.game.IsInWorldSwitch and api.game.IsInWorldSwitch() then return false end
    return api.world.IsLoaded("sandbox") == true
  end)
  return ok and r == true
end

---------------------------------------------------------------- session modules
M.StopSession = function(sWhy)
  if not MPZ.bSession then return end
  L("session stop (" .. tostring(sWhy) .. ")")
  if sWhy ~= "resync" then M.bPlayed = nil end   -- (another zoo, or none: every guest gets it from scratch)
  MPZ.bSession = false
  M.tStopped = now()
  if MPZ.SessionStop then local ok, err = pcall(MPZ.SessionStop) if not ok then L("session stop error " .. tostring(err)) end end
end
-- An object of a zoo (a preview, a change list, an object that was in hand...) must be destroyed while that zoo is still
-- there. The table of the stopped session kept some of them until the next session took its place, just after the load: Lua
-- then destroyed them in a zoo that was gone, and the game stopped (seven reports of the game with the same calls, 23-25/12/2026).
-- Called once the session is stopped, before the zoo is unloaded. What is read between two sessions is kept.
M.DropWorld = function()
  if MPZ.bSession then return false end
  local c = MPZ.Coop
  if MPZ.bCoop and c and c.Uninstall then pcall(c.Uninstall) end   -- (a session that failed half way through its start)
  if c then MPZ.Coop = { H = {}, N = c.N, tInject = {}, tStats = c.tStats, bStopped = true } c = nil end   -- (c: it would keep them itself)
  MPZ.PartSet, MPZ.tPrevLeft, MPZ.tPeerLeft = nil, nil, nil
  if M.tStopped and now() - M.tStopped > 1 then MPZ.tTasks = {} end   -- (all ended by then: they end at their next frame)
  global.collectgarbage() global.collectgarbage()   -- (twice: what a destroyed object held goes with the second)
  return true
end
-- The tasks of a session end at their next frame and hold its objects until then. When the zoo is left in the very frame that
-- stopped the session, it is done again three frames later, if that zoo is still there.
local function zooNow() local ok, s = pcall(function() local w = api.world.GetActive() return tostring(w) .. " " .. tostring(api.world.GetScript(w)) end) return ok and s or nil end
M.LeaveWorld = function()
  local ok, r = pcall(M.DropWorld)
  L("objects of the zoo given back before it is left -> " .. tostring(ok) .. " " .. tostring(r))
  M.tDrop = { nTick = (MPZ.nTicks or 0) + 3, sZoo = zooNow() }
end
M.DropAgain = function()
  local d = M.tDrop
  if not d or (MPZ.nTicks or 0) < d.nTick then return false end
  M.tDrop = nil
  if not d.sZoo or zooNow() ~= d.sZoo then return false end
  return (pcall(M.DropWorld))
end
local function startSession()
  MPZ.sCoopPeer = M.sRole == "guest" and M.sPeer or nil
  local ok, r = pcall(global.dofile, MPZ.sBase .. "session.lua")
  L("session start -> " .. tostring(ok) .. " " .. tostring(r))
  MPZ.bSession = ok
  return ok
end
-- The session starts again on the zoo as it is, to forget its tables. Never while that zoo is in the background: a guest went back to the hub right
-- after it had shared its zoo, the host's answer started the session there, its modules held the objects of the hub's world, and the game stopped
-- a few seconds after the player was back (issue 8, 28/12/2026; met and mended first by GMoon777, 26/12/2026). It waits for the zoo then (M.Tick).
local function restartSession(sWhy)
  local ok, bHere = pcall(function() return api.world.GetActive() == "sandbox" and not (api.game.IsInWorldSwitch and api.game.IsInWorldSwitch()) end)
  if M.bInHub or not ok or not bHere then
    M.sRestartLate = sWhy
    L("the session starts again once this player is back in the zoo (" .. sWhy .. ")")
    return false
  end
  M.sRestartLate = nil
  M.StopSession(sWhy) startSession()
  return true
end
M.RestartLate = function()
  local sWhy = M.sRestartLate
  M.sRestartLate = nil
  if not MPZ.bSession then return false end   -- (it was stopped meanwhile: another zoo comes)
  MPZ.bFrozen = false
  if restartSession(sWhy) and sWhy == "rebase" then M.sHandoff = nil end
  return true
end
-- every world change goes through api.game.RequestTransition: the session is stopped first, because its modules hold
-- objects of the world that is about to be unloaded (a module left running crashed the game on 21/12/2026)
if not MPZ.fnRequestTransition then
  MPZ.fnRequestTransition = api.game.RequestTransition
  global.rawset(api.game, "RequestTransition", function(...)
    MPZ.log("LINK world transition requested: " .. tostring((...)))
    MPZ.bLeavingZoo = true
    if MPZ.Link then
      pcall(MPZ.Link.StopSession, "world transition")
      pcall(MPZ.Link.LeaveWorld)
      MPZ.Link.tReady = nil
      if MPZ.Link.sState ~= "loading" then MPZ.Link.bAsked = false end   -- back in a zoo later: ask the host for the current one
    end
    return MPZ.fnRequestTransition(...)
  end)
end
-- The pause menu's "return to the main menu" shows the menu with the zoo kept loaded behind it, as the hub does. Every way
-- back to the main menu (pause menu, end of a scenario, franchise errors...) first calls the game's
-- IBackgroundWorldDataManager:SetupHUDForReturnToStartScreen, the hub never does: watched on that object (it lives as long
-- as the game; a module of the zoo's own would be loaded again with every zoo).
-- Animals sent from the planet hub (market, storage, rewards) to the zoo: the game creates them in this player's zoo only,
-- when it comes back. Seen on the two functions of the hub that send them.
local tSendNames = { "MarketUISetAnimalToBeSentToZoo", "StorageUISetAnimalsToBeSentToZoo" }
MPZ.tHubWrap = MPZ.tHubWrap or {}
-- The game keeps "back to its habitat" from one trip to the next: after an animal was sent back from storage that way, one bought at the market was
-- sent to a habitat it never had, the tool that places it did not open, and the whole zoo went to the others (two PCs, 31/12/2026).
M.WatchReturn = function()
  local W = api.world.GetWorldAPIs()
  local P = W and W.park
  local f = global.type(P) == "table" and P.GetAndClearPendingSendToZooEntityIDs
  if global.type(f) ~= "function" or f == MPZ.fnReturnSeen then return end
  MPZ.fnReturnSeen = function(...)
    local t, b = f(...)
    if global.type(t) == "table" and #t > 0 then
      if b and MPZ.bHubReturn == false then b = false MPZ.log("LINK new animals: the game would send them to a habitat they never had, the tool that places them opens instead") end
      MPZ.bHubReturn = nil
      -- (all of those that go back, by the game's own list: they leave storage one after the other, and one still in storage is in no list of animals)
      if b then
        local r = {}
        for _, e in global.ipairs(t) do local okG, g = pcall(function() return W.animals:EntityIDToAnimalGUID(e) end) if okG and g ~= nil then r[#r + 1] = { g = tostring(g), e = e } end end
        MPZ.tHubBack = #r > 0 and r or nil
      end
    end
    return t, b
  end
  global.rawset(P, "GetAndClearPendingSendToZooEntityIDs", MPZ.fnReturnSeen)
end
M.WatchArrivals = function()
  pcall(M.WatchReturn)
  local P = api.planetHub
  if global.type(P) ~= "table" then return end
  for _, k in global.ipairs(tSendNames) do
    local f = P[k]
    if global.type(f) == "function" and f ~= MPZ.tHubWrap[k] then
      local fOrig = f
      MPZ.tHubWrap[k] = function(...)
        -- one player at a time: the zoo that holds the new animals becomes everybody's, a second one would erase the first
        local sWho = MPZ.Link and MPZ.Link.ArrivalsTaken and MPZ.Link.ArrivalsTaken()
        if sWho then
          MPZ.log("LINK animals kept in the hub: " .. sWho .. " is bringing animals")
          if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, sWho .. " fait venir des animaux en ce moment : les vôtres restent dans le hub, renvoyez-les dans une minute ou deux.",
            sWho .. " is bringing animals right now: yours stay in the hub, send them again in a minute or two.", true) end
          return
        end
        MPZ.bArrivals = true
        MPZ.bHubReturn = k == "StorageUISetAnimalsToBeSentToZoo" and global.select(2, ...) == true
        MPZ.tHubBack = nil
        if MPZ.Link and MPZ.Link.ArrivalsMine then MPZ.Link.ArrivalsMine() end
        MPZ.log("LINK animals sent from the hub to the zoo (" .. k .. ")")
        return fOrig(...)
      end
      global.rawset(P, k, MPZ.tHubWrap[k])
    end
  end
end
M.WatchQuit = function()
  local ok, bw = pcall(function() return api.game.GetEnvironment():RequireInterface("Interfaces.IBackgroundWorldDataManager") end)
  if not ok or global.type(bw) ~= "table" or (MPZ.fnQuitSeen and global.rawget(bw, "SetupHUDForReturnToStartScreen") == MPZ.fnQuitSeen) then return end
  local fnOrig = bw.SetupHUDForReturnToStartScreen
  if global.type(fnOrig) ~= "function" then return end
  MPZ.fnQuitSeen = function(...)
    MPZ.log("LINK quit to the main menu")
    MPZ.bQuitToMenu = true
    if MPZ.Link then pcall(MPZ.Link.StopSession, "quit to the main menu") MPZ.Link.tReady = nil MPZ.Link.bAsked = false end
    return fnOrig(...)
  end
  global.rawset(bw, "SetupHUDForReturnToStartScreen", MPZ.fnQuitSeen)
end
-- the direct return to the main menu (RequestReturnToStart): the session stops before the zoo is unloaded
if not MPZ.fnRequestReturnToStart and api.game.RequestReturnToStart then
  MPZ.fnRequestReturnToStart = api.game.RequestReturnToStart
  global.rawset(api.game, "RequestReturnToStart", function(...)
    MPZ.log("LINK return to the main menu requested")
    MPZ.bLeavingZoo = true
    if MPZ.Link then pcall(MPZ.Link.StopSession, "return to the main menu") pcall(MPZ.Link.LeaveWorld) MPZ.Link.tReady = nil MPZ.Link.bAsked = false end
    return MPZ.fnRequestReturnToStart(...)
  end)
end

-- "Exit to desktop" calls api.game.Quit, and nothing of the mod knew: the session went on while the zoo was being taken apart, the
-- connections and Steam's tunnel stayed open. Everything is stopped before the game begins to close. (GMoon777)
MPZ.Quit = function(sWhy)
  if MPZ.bQuitting then return end
  MPZ.log("LINK the game closes (" .. global.tostring(sWhy) .. ")")
  local NQ, K = MPZ.N, MPZ.Link
  if K then
    if K.sRole == "host" then pcall(NQ.send, "LOBBY|CLOSED|closed") elseif K.sRole == "guest" then pcall(NQ.send, "BYE|left") end
    pcall(K.StopSession, "the game closes")
    pcall(K.Stop)
  end
  if NQ.steamnet then pcall(NQ.steamnet, 3) pcall(NQ.steamnet, 4) end
  if NQ.steam then pcall(NQ.steam, 5, "") end
  MPZ.bQuitting = true   -- (nothing of the mod runs any more: see MPZ.Tick)
  MPZ.log("LINK everything is stopped, the game may close")
end
if not MPZ.fnGameQuit and api.game.Quit then
  MPZ.fnGameQuit = api.game.Quit
  global.rawset(api.game, "Quit", function(...)
    local ok, err = pcall(MPZ.Quit, "exit to desktop")
    if not ok then MPZ.log("LINK stop before the exit: " .. global.tostring(err)) end
    return MPZ.fnGameQuit(...)
  end)
end

---------------------------------------------------------------- frames
local function readFrame(n)
  local t = {}
  for i = 0, (n - 1) // 8 do t[#t + 1] = string.pack("<i8", N.word(i)) end
  return table.concat(t):sub(1, n)
end
local function split(s) local a = {} for part in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = part end return a end
local function send(s, sShown) local r = N.send(s) if s:sub(1, 5) ~= "FILE|" then L("send " .. (sShown or s) .. " -> " .. tostring(r)) end return r end
local function sendTo(k, s, sShown)
  local r = N.send_to(k, s)
  if s:sub(1, 5) == "CHAT|" and s:sub(1, 11) ~= "CHAT|MPZoo|" then sShown = "CHAT|(" .. #s .. " bytes)" end   -- what players say to each other is not logged
  if s:sub(1, 5) ~= "FILE|" then L("send to " .. k .. " " .. (sShown or s) .. " -> " .. tostring(r)) end return r end
M.SendTo = sendTo
-- the host's guests that said a valid HELLO, in slot order
M.Guests = function() local t = {} for k = 1, 8 do local p = M.tPeers[k] if p and p.bHello then t[#t + 1] = k end end return t end
local function updateUp()
  local nHello, nAny = 0, 0
  for _, p in global.pairs(M.tPeers) do nAny = nAny + 1 if p.bHello then nHello = nHello + 1 end end
  if M.sRole == "host" then M.bUp, M.bPeerHello = nHello > 0, nHello > 0 else M.bUp = nAny > 0 end
end
-- host: how a guest is doing. l: loading the zoo (or about to), h: in the hub, s: nothing was heard from it for 12 s (it says something
-- every 5 s; judged only when all that arrived was read a moment ago), p: plays
M.tAway, M.tWhy = {}, {}   -- the guests in the hub; why a connection ends, when it is known before it does
M.Status = function(k)
  local p = M.tPeers[k]
  if not p or not p.bHello then return "s" end
  if M.Loading(k) or M.tWait and M.tWait[k] or M.bWantSync or M.tNeed[k] and M.tNeed[k] <= now() and not M.tAway[k] then return "l" end
  if M.tAway[k] then return "h" end
  if p.tHeard and now() - p.tHeard > 12 and now() - (M.tDry or -100) < 5 then return "s" end
  return "p"
end
local function pass(s) return (tostring(s or ""):gsub("[|%c]", "_")) end   -- the password as it travels: one field of a frame

---------------------------------------------------------------- full synchronisation, host side
-- When every guest loads the zoo from scratch (the start of a game, a guest's zoo taken by the host), the game is paused for everyone (the
-- host's pause goes to the guests as SPEED); it goes on, at the speed it had, once the last one is ready. A guest never holds the others up: one that crashes or loses
-- its connection is no longer waited for, one that takes longer than nWaitMax seconds is let go (it can come back), and the
-- host can stop waiting at any time (M.StopWaiting).
M.nWaitMax = 180
local function mainHud()
  local ok, h = pcall(function() return api.world.GetScript(api.world.GetActive()):GetHUD() end)
  return ok and global.type(h) == "table" and h.ChangeSimulationSpeedSettings and h or nil
end
M.PauseForSync = function()
  local h = mainHud()
  if not h then return end
  if M.tSpeedBefore then   -- already waiting (a zoo loaded meanwhile has a HUD of its own): paused again, the speed to go back to is kept
    if not h.bPaused then M.bSpeedOwn = true pcall(h.ChangeSimulationSpeedSettings, h, true, h.nTimeScaleIndex) M.bSpeedOwn = false end
    return
  end
  M.tSpeedBefore = { bPaused = h.bPaused and true or false, nIndex = h.nTimeScaleIndex }
  M.bSpeedOwn = true
  local ok, err = pcall(h.ChangeSimulationSpeedSettings, h, true, h.nTimeScaleIndex)
  M.bSpeedOwn = false
  L("game paused for the synchronisation -> " .. tostring(ok) .. (ok and "" or (" " .. tostring(err))))
end
M.ResumeAfterSync = function()
  local t = M.tSpeedBefore
  M.tSpeedBefore = nil
  if not t then return end
  local h = mainHud()
  if not h then return end
  M.bSpeedOwn = true
  local ok, err = pcall(h.ChangeSimulationSpeedSettings, h, t.bPaused, t.nIndex)
  M.bSpeedOwn = false
  L("game goes on (paused=" .. tostring(t.bPaused) .. ", speed " .. tostring(t.nIndex) .. ") -> " .. tostring(ok) .. (ok and "" or (" " .. tostring(err))))
end
-- who is still loading, for the players (lobby.lua shows it and tells the guests)
local function sayWait(bDone)
  if MPZ.Lobby and MPZ.Lobby.OnWait then
    local tLeft = {} for k in global.pairs(M.tWait or {}) do tLeft[#tLeft + 1] = k end
    global.table.sort(tLeft)
    pcall(MPZ.Lobby.OnWait, tLeft, M.nWaitTotal or #tLeft, bDone, M.tSpeedBefore == nil)
  end
end
local function syncOver(sWhy)
  M.bOwed = nil
  M.tWait, M.tTargets, M.bPartial, M.bQuiet = nil, nil, false, false
  M.bPlayed = true
  M.sState = "idle" M.bHostSyncing = false
  L("synchronisation over: " .. tostring(sWhy))
  M.ResumeAfterSync()
  sayWait(true)
end
M.StopWaiting = function(sWhy)
  if not M.tWait then return 0 end
  local n = 0
  for k in global.pairs(M.tWait) do n = n + 1 M.tWhy[k] = "too slow" sendTo(k, "BYE|too slow") pcall(N.drop, k) end
  L("stopped waiting for " .. n .. " guest(s): " .. tostring(sWhy))
  M.Events()
  if M.tWait and global.next(M.tWait) == nil then syncOver("no guest left to wait for") end
  return n
end
-- Each time the zoo is sent again while people play is written down with its reason, and how many that makes per hour of play:
-- the aim of the mod is none. A player who arrives is not counted, the others wait for it all the same.
M.Reload = function(sWhy)
  local t = now()
  local r = M.tReload or { n = 0, nJoin = 0, t0 = t, tWhy = {} }
  M.tReload = r
  if not sWhy then r.nJoin = r.nJoin + 1 L("RELOAD for a player who arrives (" .. r.nJoin .. ")") return end
  r.n = r.n + 1
  local sKind = tostring(sWhy):gsub("%d+", "#"):sub(1, 80)
  r.tWhy[sKind] = (r.tWhy[sKind] or 0) + 1
  local nMin = (t - r.t0) / 60
  L(string.format("RELOAD %d after %.0f min of play (%.1f per hour), %d for this reason: %s", r.n, nMin, r.n * 60 / global.math.max(nMin, 1), r.tWhy[sKind], tostring(sWhy)))
end
local function whyOf(s) return (tostring(s or "no reason given"):gsub("[|%c]", " "):gsub("%a:[\\/].-([^\\/]+%.lua)", "%1"):sub(1, 160)) end   -- (read in the others' logs: no folder of this PC)
-- a blueprint of the player's own is being saved by the game (ownbp.lua): it is told first, then the zoo is saved
local function blueprintSaved() local n = 0 while MPZ.OwnBp and MPZ.OwnBp.bSaving and n < 1500 do n = n + 1 global.coroutine.yield() end end
-- Only the player who needs the zoo loads it (it has just joined, it asked, its zoo differs): the others and the host play on. The host's
-- session goes on too: what it knows of the others' games stays, what it knew of that guest's is forgotten (Coop.Rejoin).
M.tNeed, M.tWhyNeed, M.tNeedLast, M.tFails, M.tDirty, M.tTwice = {}, {}, {}, {}, {}, {}   -- by slot: when to send it the zoo, why, when it was sent last, loads that failed in a row
M.Need = function(k, sWhy, nDelay)
  if M.sRole ~= "host" or not M.tPeers[k] then return end
  M.tWhyNeed[k] = sWhy and whyOf(sWhy) or M.tWhyNeed[k]
  local t = now() + (nDelay or 0)
  M.tNeed[k] = M.tNeed[k] and global.math.min(M.tNeed[k], t) or t
end
-- is the zoo on its way to guest k, or being loaded by it?
M.Loading = function(k) return M.tTargets ~= nil and M.tTargets[k] == true and (M.tWait == nil or M.tWait[k] == true) end
-- the zoo of guest k is no longer the host's (coop.lua): sent to it alone, 20 s later, at most every 2 minutes
M.Differs = function(k, sWhy)
  if not M.tPeers[k] or M.Loading(k) or M.tNeed[k] then return end
  L("guest " .. k .. " gets the zoo again: " .. tostring(sWhy))
  M.Need(k, sWhy, global.math.max(20, (M.tNeedLast[k] or -999) + 120 - now()))
end
-- a guest: the host could not make what this player did. Its zoo is the one that differs, so it is the one that loads the host's: in 20 s, at
-- most every 2 minutes, once nothing of this player waits to be shared (see Tick)
M.AskSoon = function(sWhy)
  if M.tAskAt or M.sState ~= "idle" then return end
  L("this zoo is no longer the host's: " .. tostring(sWhy))
  M.tAskAt, M.sWhyAsk = global.math.max(now() + 20, (M.tLastAsk or -999) + 120), sWhy
  if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Votre dernière action n'a pas pu être faite chez l'hôte : votre jeu va recharger le zoo de l'hôte. Les autres continuent.",
    "Your last action could not be made in the host's zoo: your game will load the host's zoo again. The others play on.", true) end
end
-- a load that did not work: tried twice more
local function failed(k)
  if not M.tPeers[k] then return end
  M.tFails[k] = (M.tFails[k] or 0) + 1
  L("guest " .. k .. " did not get the zoo (" .. M.tFails[k] .. ")" .. (M.tFails[k] <= 2 and ": sent again in 10 s" or ": not sent again by itself"))
  if M.tFails[k] <= 2 then M.Need(k, "the load before did not work", 10) return end
  local sName = MPZ.Lobby and MPZ.Lobby.tPeers and MPZ.Lobby.tPeers[k] and MPZ.Lobby.tPeers[k].sName or ("#" .. k)
  if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, sName .. " n'arrive pas à charger le zoo : cette personne devrait redémarrer son jeu.", sName .. " cannot load the zoo: that player should restart the game.") end
end
-- the guests whose turn has come, nil: none. One that is in the hub is waited for (its game would load the zoo behind it), and so is one that
-- places new animals: they are in its zoo only
local function takeNeeded()
  local r, t = nil, now()
  for k, at in global.pairs(M.tNeed) do
    if not (M.tPeers[k] and M.tPeers[k].bHello) then M.tNeed[k] = nil
    elseif t >= at and not M.tAway[k] and not (M.tPlacing and M.tPlacing[k] and t - M.tPlacing[k] < 330) and not (M.IsLate and M.IsLate(k)) then r = r or {} r[k] = true end
  end
  return r
end
local function hostSync(tOnly)
  blueprintSaved()
  -- the guests it goes to: those that need it, or every one but the one whose zoo the host just took (it holds it already)
  local tTo, nMask = {}, 0
  local bScratch = M.nSyncExclude ~= nil or not tOnly and not M.bPlayed or not (MPZ.bSession and MPZ.Coop and MPZ.Coop.Rejoin)
  for _, k in global.ipairs(M.Guests()) do if k ~= M.nSyncExclude and (bScratch or not tOnly or tOnly[k]) then tTo[#tTo + 1] = k end end
  M.nSyncExclude = nil
  M.tTargets, M.bPartial = {}, not bScratch
  local tWhy = {}   -- (told to that guest, for its log)
  local tWho = {}   -- (a guest that lost its connection and made it again during the save has the same slot: it was not told of this zoo)
  for _, k in global.ipairs(tTo) do
    tWhy[k] = whyOf(M.sWhySync or M.tWhyNeed[k] or "a player joins, or the host asked")
    pcall(M.Reload, M.sWhySync or M.tWhyNeed[k] or not M.tPeers[k].bJoins and "asked by the host" or nil)
    tWho[k] = M.tPeers[k] M.tPeers[k].bJoins = nil
    M.tTargets[k], M.tNeed[k], M.tWhyNeed[k], M.tNeedLast[k] = true, nil, nil, now()
  end
  M.sWhySync = nil
  local function stillThere()
    local t = {}
    nMask = 0
    for _, k in global.ipairs(tTo) do if M.tPeers[k] == tWho[k] then t[#t + 1] = k nMask = nMask | (1 << k) else M.tTargets[k] = nil end end
    tTo = t
  end
  local function noZoo(sWhy) for _, k in global.ipairs(tTo) do if M.tPeers[k] then sendTo(k, "RESYNC|FAILED|" .. sWhy) end end end
  if M.bPartial then L("the zoo goes to " .. #tTo .. " guest(s) out of " .. #M.Guests() .. ", the game goes on") end
  M.sState = "saving"
  M.bHostSyncing = true
  if bScratch then M.PauseForSync() end
  local function rebase() local k = M.nRebase M.nRebase = nil if k and M.tPeers[k] then sendTo(k, "RESYNC|REBASE") end end
  if #tTo == 0 then rebase() syncOver("no other guest to send the zoo to") return end
  for _, k in global.ipairs(tTo) do sendTo(k, "RESYNC|BEGIN|" .. tostring(M.GameMode() or "") .. "|" .. tWhy[k]) end   -- the zoo's game mode (Sandbox, Challenge...): the guest's game loads it in the same one; and why, for its log
  N.mkdir(MPZ.sGame .. "MPZoo")
  local t0 = now()
  local okS, bOk, sErr
  for i = 1, 3 do
    -- While the game goes on, nothing of the others is made during the save: what is begun is finished first, and what they send meanwhile waits
    -- unread (coop.lua). What this player does during it may be in the file or not: the zoo is then saved once more.
    if M.bPartial then
      blueprintSaved()
      M.bQuiet, M.bRested = true, false
      local t = now()
      while not M.bRested and now() - t < 15 do coroutine.yield() end
      if not M.bRested then L("something is still being made after 15 s: the zoo is saved all the same") end
    end
    local nAct = M.bPartial and MPZ.Coop.Mine()
    MPZ.Coop.tDuring = M.bPartial and i == 3 and {} or nil
    okS, bOk, sErr = pcall(function() return lsm():SaveParkToFile(sFileVfs) end)   -- yields until the file is written
    if not M.bPartial or not okS or MPZ.Coop.Mine() == nAct then break end
    L("something was built during the save" .. (i < 3 and ": saved again" or ", three times: sent as it is, and compared once it is loaded"))
    if i == 3 then for _, k in global.ipairs(tTo) do M.tDirty[k] = MPZ.Coop.tDuring or {} end end
  end
  MPZ.Coop.tDuring = nil
  local nSize = N.fsize(sFileOs())
  L(string.format("zoo saved -> %s %s %s, %s bytes, %.2f s", tostring(okS), tostring(bOk), tostring(sErr), tostring(nSize), now() - t0))
  stillThere()
  if not okS or nSize <= 0 then noZoo("host could not save") rebase() syncOver("the host could not save") for _, k in global.ipairs(tTo) do failed(k) end return end
  if M.bPartial then
    -- what was told until now is in the file, and names the parts by the numbers of the zoo that guest leaves: not to be made again in the new one
    for _, k in global.ipairs(tTo) do
      sendTo(k, "RESYNC|SAVED")
      local okJ, errJ = pcall(MPZ.Coop.Rejoin, k)
      if not okJ then L("rejoin error " .. tostring(errJ)) end
    end
    M.bQuiet = false
  -- from here every entity of this zoo has the same id in the file: restart the modules so that they forget their id tables
  elseif MPZ.bSession and not MPZ.bNoRebase and not restartSession("resync") and M.tBuf then
    -- (this player went to the hub during the save. What the guests did in the zoo they leave now is not in the file: not to be made in the next one)
    local tKeep, tGo = {}, {}
    for _, k in global.ipairs(tTo) do tGo[k] = true end
    for _, e in global.ipairs(M.tBuf) do if not tGo[e.k] then tKeep[#tKeep + 1] = e end end
    M.tBuf = tKeep
  end
  rebase()
  if #tTo == 0 then syncOver("every guest left meanwhile") return end
  M.sState = "sending"
  local n = N.file_send(sFileOs(), nMask)
  if n < 0 then L("file_send failed") noZoo("host could not send") syncOver("the host could not send") for _, k in global.ipairs(tTo) do failed(k) end return end
  M.tWait = {}   -- the guests that must load it before the game goes on
  for _, k in global.ipairs(tTo) do if M.tPeers[k] then M.tWait[k] = true end end
  M.nWaitTotal = #tTo
  sayWait(false)
  while N.file_progress() > 0 do coroutine.yield() end   -- the session's own polling pushes the file
  M.sState = "waiting for guest"
  M.tWaitStart = now()
  if global.next(M.tWait) == nil then syncOver("every guest left meanwhile") end
  L("file sent, " .. tostring(n) .. " bytes, to " .. #tTo .. " guest(s)")
end
-- host: answers a HELLO or a RESYNC|ASK
M.HostSyncSoon = function() if M.sRole == "host" then M.bWantSync = true end end
M.Resync = function(sWhy)
  if M.sRole == "host" then M.sWhySync = whyOf(sWhy) M.bWantSync = true return "queued"
  elseif M.sRole == "guest" then return "asked " .. tostring(send("RESYNC|ASK|" .. whyOf(sWhy))) end
  return "no link"
end

---------------------------------------------------------------- full synchronisation, guest side
-- the game mode of the zoo being played (Sandbox, Challenge, ...), nil when unknown
M.GameMode = function()
  local ok, s = pcall(function()
    local w = api.world.GetScript(api.world.GetActive())
    local sm = w and w.tEnvironment and w.tEnvironment:RequireInterface("Interfaces.IScenarioManager")
    return sm and sm:GetGameMode()
  end)
  return ok and s or nil
end
local function guestBegin()
  L("resync begins")
  -- An object left in hand (an open tool of the game) kept the load from ever ending in the guest's game, which then stopped at
  -- the first thing it was asked (seen three times on 23/12/2026): the tool is put down before anything else.
  local okT, errT = pcall(function() global.require("Editors.Shared.BaseEditMode").SetNewMode("Select") end)
  L("open tool put down before the load -> " .. tostring(okT) .. (okT and "" or (" " .. tostring(errT))))
  M.tShareAt, M.bHandoffPending, M.sHandoff, M.tHandoffRetry, M.tArrivalWait = nil, false, nil, nil, nil   -- this zoo is about to be replaced
  M.bHold = true
  M.tBuf = {}
  M.sState = "receiving"
  M.tLoadAt, M.tAskAt = nil, nil
  M.sRestartLate = nil
  M.StopSession("resync")
end
local function guestLoad()
  local nGot = N.file_done()
  if nGot ~= M.nFileSize then L("file incomplete " .. tostring(nGot) .. " / " .. tostring(M.nFileSize)) send("RESYNC|FAILED|file incomplete") M.sState = "idle" M.bHold = false return end
  M.sState = "loading"
  MPZ.tPrevLeft = nil   -- (the zoo is replaced: nothing of its previews is left)
  M.tReady = nil
  M.tLoadStart = now()
  local okG, nG = pcall(M.CareerGuard, M.sHostMode == "ScenarioCareer")
  if M.sHostMode == "ScenarioCareer" then L("career: rewards and saves left to the host -> " .. tostring(okG) .. " " .. tostring(nG)) end
  if M.sHostMode then   -- the same game mode as the host's zoo
    local okM, err = pcall(function() api.game.GetEnvironment():RequireInterface("Interfaces.INextWorldDataManager"):SetGameMode(M.sHostMode) end)
    L("game mode " .. M.sHostMode .. " -> " .. tostring(okM) .. (okM and "" or (" " .. tostring(err))))
  end
  local ok, a, b = pcall(function() return lsm():RequestLoadParkFromFile(sFileVfs) end)
  L("load requested -> " .. tostring(ok) .. " " .. tostring(a) .. " " .. tostring(b))
  if not ok or a ~= true then send("RESYNC|FAILED|guest could not load: " .. tostring(ok and b or a)) M.sState = "idle" M.bHold = false return end
end
-- the host's guest in slot k answered the synchronisation (DONE, FAILED, or left): the game goes on once every guest did
local function syncAnswered(k)
  if not M.tWait or not M.tWait[k] then return end
  M.tWait[k] = nil
  local hNow = M.bPartial and M.tPeers[k] and mainHud()
  if hNow then sendTo(k, "SPEED|" .. (hNow.bPaused and "1" or "0") .. "|" .. tostring(hNow.nTimeScaleIndex)) end   -- (the game went on meanwhile: at this speed now)
  if global.next(M.tWait) == nil and M.sState == "waiting for guest" then M.nSyncs = M.nSyncs + 1 syncOver("every guest loaded the zoo")
  else
    -- this guest is ready but others are still loading: its game waits paused with the host's
    local h = M.tSpeedBefore and mainHud()
    if h and M.tPeers[k] then sendTo(k, "SPEED|1|" .. tostring(h.nTimeScaleIndex)) end
    sayWait(false)
  end
end
-- a frame that arrives while no session is running, or during a synchronisation; k: the slot of its sender
local function onFrame(s, k)
  local a = split(s)
  local c = a[1]
  k = k or 1
  local p = M.tPeers[k]
  if M.sRole == "host" and not (p and p.bHello) and c ~= "HELLO" then return end   -- nothing is listened to before a valid HELLO
  if c == "HELLO" then
    L("recv HELLO|" .. tostring(a[2]) .. " from " .. k)
    if M.sRole ~= "host" then return end
    if M.tRefused[k] then return end   -- already told why
    -- told why, then left 2 s to read it: a connection closed at once, while the guest is still writing, loses what it had not read
    local function refuse(sWhy, sErr)
      sendTo(k, "BYE|" .. sWhy) M.sLastError = sErr M.tRefused[k] = now() + 2
      -- (the name is only shown for somebody who gave the right password: a stranger writes nothing in the host's window)
      local sKind = sWhy:find("^version") and "version" or sWhy:find("password") and "password" or "full"
      if sKind == "full" and MPZ.Lobby and MPZ.Lobby.sPhase == "starting" then return end   -- (this game is loading its zoo: that player gets in a moment later)
      if MPZ.Lobby and MPZ.Lobby.OnRefused then pcall(MPZ.Lobby.OnRefused, (a[3] or "") == pass(M.sPassword) and a[5] or nil, sKind, a[2]) end
    end
    if a[2] ~= tostring(MPZ.sVersion) then refuse("version " .. tostring(MPZ.sVersion) .. " here, " .. tostring(a[2]) .. " there", "version mismatch: " .. tostring(a[2])) return end
    if (a[3] or "") ~= pass(M.sPassword) then refuse("wrong password", "a guest gave a wrong password") return end
    if MPZ.Lobby and MPZ.Lobby.Full and MPZ.Lobby.Full() then refuse("full", "a guest found the game full") return end
    M.tPeers[k] = M.tPeers[k] or {}
    M.tPeers[k].bHello, M.tPeers[k].bJoins = true, true
    M.tFails[k], M.tNeedLast[k], M.tWhyNeed[k] = nil, nil, nil
    if M.tToldBring then M.tToldBring[k] = "?" end   -- whatever it knew before
    N.admit(k, 1)
    updateUp()
    -- the size of the game's executable stands for the game's version: a zoo saved by one version may not load in another
    local sMine = tostring(N.fsize(MPZ.sGame .. "PlanetZoo2.exe"))
    if a[4] and a[4] ~= sMine then L("game versions differ: executable of " .. sMine .. " bytes here, " .. tostring(a[4]) .. " bytes for guest " .. k)
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Attention : un joueur n'a pas la même version de Planet Zoo 2 que l'hôte. Mettez tous le jeu à jour, sinon le zoo peut ne pas se charger.", "Careful: a player does not have the host's version of Planet Zoo 2. Update the game everywhere, or the zoo may not load.") end
    end
    if MPZ.Lobby and MPZ.Lobby.OnPeer then pcall(MPZ.Lobby.OnPeer, k, true, a[5]) end
    M.Need(k)
  elseif c == "KA" then return
  elseif c == "LOBBY" and a[2] == "HUB" and M.sRole == "host" then M.tAway[k] = a[3] == "1" or nil
  elseif c == "LOBBY" or c == "CHAT" then
    if MPZ.Lobby and MPZ.Lobby.OnFrame then local ok, err = pcall(MPZ.Lobby.OnFrame, a, k) if not ok then L("lobby frame error " .. tostring(err)) end end
  elseif c == "BYE" then L("recv " .. s) M.sLastError = a[2] if M.sRole == "host" then M.tWhy[k] = a[2] end
  elseif c == "RESYNC" then
    L("recv " .. s)
    if a[2] == "BEGIN" and M.sRole == "guest" then M.sHostMode = (a[3] or ""):match("^%a+$") guestBegin()
    elseif a[2] == "SAVED" and M.sRole == "guest" then if M.sState == "receiving" then M.tBuf = {} end
    elseif a[2] == "ASK" and M.sRole == "host" then
      if M.Loading(k) then L("guest " .. k .. " is being sent the zoo already") else M.Need(k, not p.bJoins and "guest " .. k .. ": " .. whyOf(a[3]) or nil) end
    elseif a[2] == "DONE" and M.sRole == "host" then
      M.tFails[k] = nil
      syncAnswered(k)
      if M.tDirty[k] then   -- (something was built during its save: its parts, paths and ground are compared with this zoo's)
        local t = M.tDirty[k]
        M.tDirty[k] = nil
        if MPZ.Mend and MPZ.Mend.Force and not MPZ.bNoMend then pcall(MPZ.Mend.Force, k, t) end
        if MPZ.Heal and MPZ.Heal.All then pcall(MPZ.Heal.All) end
        -- (a setting, a ride or a pipe is seen by no comparison: the zoo once more, but not each time)
        if t.sOther and not M.tTwice[k] then M.tTwice[k] = true M.Differs(k, "changed during its save: " .. t.sOther) else M.tTwice[k] = nil end
      else M.tTwice[k] = nil end
    elseif a[2] == "FAILED" and M.sRole == "host" then
      M.sLastError = a[3]
      if M.Loading(k) then syncAnswered(k) failed(k) end
    elseif a[2] == "FAILED" then M.sState = "idle" M.bHold = false M.sLastError = a[3]
    elseif a[2] == "REBASE" and M.sRole == "guest" then
      -- the host took this game's zoo: same ids everywhere now, the session starts again to forget its tables
      L("the host took this zoo: the session starts again")
      if restartSession("rebase") then M.sHandoff = nil end
    end
  elseif c == "FILE" then
    L("recv " .. s)
    if a[2] == "BEGIN" then
      M.nFileSize = tonumber(a[3])
      N.mkdir(MPZ.sGame .. "MPZoo")
      L("receiving into " .. sFileOs() .. " -> " .. tostring(N.file_recv(sFileOs())))
    elseif a[2] == "END" and M.sState == "receiving" then M.tLoadAt, M.tClosedAt = now() + 0.5, nil   -- (see M.Tick: the open tool gets time to close)
    elseif a[2] == "END" and M.sState == "handoff" and M.sRole == "host" then M.HandoffLoad(a) end
  elseif c == "REPORT" then
    if MPZ.Report and MPZ.Report.OnFrame then local ok, err = pcall(MPZ.Report.OnFrame, a, k) if not ok then L("report frame error " .. tostring(err)) end end
  elseif (M.bHubHold or M.bHold) and c:sub(1, 4) == "FSUM" then return   -- (fences compared meanwhile: out of date)
  elseif c == "HANDOFF" then L("recv " .. s .. " from " .. k) M.OnHandoff(a, k)
  elseif M.bHubHold and (c == "OK" or c == "REFUSED" or c == "ERROR") then M.tBuf[#M.tBuf + 1] = { s = s, k = k }   -- answers to this game's actions: kept too
  elseif M.bHubHold and (c == "PIPEL" or c == "PIPEQ" or c == "PIPEA") then M.tBuf[#M.tBuf + 1] = { s = s, k = k }   -- the water networks: compared once this player is back, in order
  elseif M.bHubHold and (c == "DRIFT" or c == "DRIFTA" or c == "STAFFA" or c == "SAMEQ" or c == "HEAL" or c == "PONG" or tStream[c]) then return   -- comparisons and streams of meanwhile: out of date
  elseif tStream[c] then return   -- streams and answers of the old session: nothing to keep
  elseif M.bHold and (c == "DRIFT" or c == "DRIFTA" or c == "DRIFTQ" or c == "STAFFA" or c == "STAFFQ" or c == "PIPEA" or c == "PIPEQ" or c == "PIPEL" or c == "TWINQ" or c == "TWINA" or c == "GENEQ" or c == "GENEA" or c == "EXQ" or c == "EXA" or c == "SAMEQ" or c:sub(1, 4) == "HEAL" or c:sub(1, 4) == "MEND") then return   -- comparisons of the zoo that is being replaced: never replayed on the new one
  elseif M.bHold then M.tBuf[#M.tBuf + 1] = { s = s, k = k }   -- an action made meanwhile: replayed afterwards, in order
  end
end
M.OnFrame = onFrame

---------------------------------------------------------------- back from the hub, and animals brought back
local function announce(sFr, sEn) if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, sFr, sEn) end end
M.BackFromHub = function()
  M.bBackFromHub = false
  local bArr = MPZ.bArrivals
  MPZ.bArrivals = false
  if bArr and M.sRole == "guest" then   -- what this player spent in the hub, before the host's money comes back over it
    local okC, c, cc = pcall(function() return M.tMoney:GetCash(), M.tMoney:GetConservationCredits() end)
    -- (what a visit before this one spent and nobody took yet comes with it)
    M.nHubSpent = (M.nHubSpent or 0) + ((okC and M.nCashAtHub and c) and (c - M.nCashAtHub) or 0)
    M.nHubSpentCc = (M.nHubSpentCc or 0) + ((okC and M.nCcAtHub and cc) and (cc - M.nCcAtHub) or 0)
    L(string.format("spent in the hub: %.0f cash, %.0f credits", M.nHubSpent, M.nHubSpentCc))
  end
  if M.bHubHold then
    MPZ.bFrozen = false
    M.bHubHold = false M.bHold = false
    local n = #M.tBuf
    if MPZ.Coop and MPZ.Coop.tInject then for _, e in global.ipairs(M.tBuf) do MPZ.Coop.tInject[#MPZ.Coop.tInject + 1] = e end end
    M.tBuf = {}
    L("back in the zoo: " .. n .. " frame(s) of meanwhile applied now")
  end
  -- An animal that waits for its habitat is not in a saved zoo yet: the zoo goes to the others once the new animals are in
  -- their habitat or exhibit (or after 5 minutes).
  M.tHostBring = nil
  if MPZ.Drift and MPZ.Drift.tBad then MPZ.Drift.tBad.animals = 0 end   -- (the host's list may have come while this player was away: it is asked for again, not the zoo)
  if bArr and (M.sRole == "guest" or #M.Guests() > 0) then
    -- those of a visit before this one, not shared yet, are waited for with the new ones: forgotten, they were taken away as unknown to the host
    M.tArrivalWait = { t0 = now(), tBefore = M.tArrivalWait and M.tArrivalWait.tBefore or M.tBeforeHub, tKeep = M.tArrivalWait and (M.tArrivalWait.tGuids or M.tArrivalWait.tKeep) }
    local t = M.tDirect or {}
    M.tDirect = nil
    for _, x in global.ipairs(t) do if now() - x.t < 60 then M.Direct(x.g) end end
    if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Placez vos nouveaux animaux : ils seront partagés avec les autres joueurs dès qu'ils seront dans leur enclos.",
      "Place your new animals: they are shared with the other players as soon as they are in their habitat.", true) end
  end
end
-- the GUIDs of the animals the game asks this player to place (its placement mode), nil when it does not
local function placingGuids()
  local ok, t = pcall(function()
    local W = api.world.GetWorldAPIs()
    local m = W.ModeHelperComponent:GetCurrentMode(global.require("Editors.Shared.BaseEditMode").GetModeHelperEntity())
    if global.type(m) ~= "table" or global.type(m.tSelectedAnimals) ~= "table" then return nil end
    local r = {} for _, g in global.pairs(m.tSelectedAnimals) do r[#r + 1] = tostring(g) end
    return #r > 0 and r or nil
  end)
  return ok and t or nil
end
-- the GUIDs of every animal in a habitat or an exhibit (only functions the game calls on these objects)
local function placedGuids()
  local set = {}
  pcall(function()
    local W = api.world.GetWorldAPIs()
    for _, h in global.ipairs(W.habitat:GetHabitats() or {}) do
      for _, e in global.ipairs(W.habitat:GetAnimalsInHabitat(h) or {}) do local okG, g = pcall(W.animals.EntityIDToAnimalGUID, W.animals, e) if okG and g then set[tostring(g)] = true end end
    end
    for _, x in global.pairs(W.facilities:GetAllExhibitEntityIDs() or {}) do
      local okE, t = pcall(W.exhibits.GetAnimalsInExhibit, W.exhibits, x)
      if okE and global.type(t) == "table" then for _, g in global.pairs(t) do   -- (the game lists tables { nEntityID, ... })
        if global.type(g) == "table" then local okU, u = pcall(W.exhibits.ExhibitAnimalEntityIDToUID, W.exhibits, g.nEntityID) g = okU and u or nil end
        if g ~= nil then set[tostring(g)] = true end
      end end
    end
  end)
  return set
end
-- An animal the game puts in an exhibit by itself, as the player comes back (its place was chosen in the hub): nothing is shown to place, and
-- after 30 seconds the whole zoo went to the others. It is known from here, and given to them as any other.
M.Direct = function(g)
  local w = M.tArrivalWait
  if not w then
    if M.sRole == "guest" and (M.bInHub or M.bHubHold or MPZ.bArrivals or M.bBackFromHub) then M.tDirect = M.tDirect or {} M.tDirect[#M.tDirect + 1] = { g = g, t = now() } end
    return
  end
  local t = w.tGuids or w.tKeep or {}
  for _, x in global.ipairs(t) do if x == g then return end end
  t[#t + 1] = g
  if not w.tGuids then w.tKeep = t end
  L("new animal " .. g:sub(1, 8) .. " went straight to its exhibit")
end
-- An animal of this player's storage goes back by itself to the habitat it came from ("return to the zoo"): nothing is shown to place either, and the
-- whole zoo went to the others (two PCs, 31/12/2026). It is the one that was not there before the hub, and that this game did not make for the host's.
local function animalsHere()
  local r, W = {}, api.world.GetWorldAPIs()
  for _, e in global.pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do
    if W.animals:IsAlive(e) then local g = W.animals:EntityIDToAnimalGUID(e) if g ~= nil then r[tostring(g)] = true end end
  end
  return r
end
M.BeforeHub = function()   -- (coop.lua, the last moment this zoo is the one played; only a guest makes use of it: M.Returned)
  if M.sRole ~= "guest" then M.tBeforeHub = nil return end
  local ok, t = pcall(animalsHere)
  M.tBeforeHub = ok and t or nil
end
M.Returned = function(w)
  if not w.tBefore or M.sRole ~= "guest" then return nil end
  local ok, t = pcall(animalsHere)
  local r, tMade = {}, MPZ.Twin and MPZ.Twin.tName or {}
  for g in global.pairs(ok and t or {}) do if not w.tBefore[g] and not tMade[g] then r[#r + 1] = g end end
  if #r > 0 then L(#r .. " animal(s) went back to their habitat by themselves") return r end
end
-- Several go back at once, and a keeper fetches them one after the other: those that are there are given, the others are waited for. One that no
-- keeper can bring stays in storage: nothing of it is to be shared. -> those to give now, those still to come
local function stillStored(x)
  local A = api.world.GetWorldAPIs().animals
  local ok, n = pcall(A.GetCurrentLocationType, A, x.e)
  return ok and n ~= nil and n == A.CurrentLocationType_TradeCentre
end
M.BackSplit = function(w, set)
  local tNow, tLater = {}, {}
  for _, x in global.ipairs(w.tBack) do
    if set[x.g] and not MPZ.Twin.NotYet({ x.g }) then tNow[#tNow + 1] = x.g else tLater[#tLater + 1] = x end
  end
  return tNow, tLater
end
M.WatchArrivalWait = function()
  local w = M.tArrivalWait
  if not w then return end
  local t = now()
  if M.sRole == "guest" and MPZ.Twin and MPZ.Twin.tGive then w.t0 = t return end   -- (those of a visit before this one are being given: their turn first; it ends within minutes)
  if not w.tGuids and MPZ.tHubBack and M.sRole == "guest" then
    w.tBack, MPZ.tHubBack = MPZ.tHubBack, nil
    w.tGuids = {} for _, x in global.ipairs(w.tBack) do w.tGuids[#w.tGuids + 1] = x.g end
    if w.tKeep then w.tBack = nil for _, g in global.ipairs(w.tKeep) do w.tGuids[#w.tGuids + 1] = g end end   -- (with others: all together, as before)
    L(#w.tGuids .. " animal(s) of storage go back to their habitat by themselves")
  end
  if not w.tGuids then
    w.tGuids = placingGuids() or t - w.t0 > 12 and M.Returned(w) or t - w.t0 > 30 and w.tKeep or nil
    if w.tGuids then
      if w.tKeep and w.tGuids ~= w.tKeep then
        local tHave = {} for _, g in global.ipairs(w.tGuids) do tHave[g] = true end
        for _, g in global.ipairs(w.tKeep) do if not tHave[g] then w.tGuids[#w.tGuids + 1] = g end end
      end
      L("new animals to place: " .. #w.tGuids)
    end
  end
  local bDone, sWhy = false, nil
  if w.tGuids then
    local set = placedGuids()
    bDone = true
    for _, g in global.ipairs(w.tGuids) do if not set[g] then bDone = false break end end
    sWhy = "the new animals are in their habitat"
  elseif t - w.t0 > 30 then bDone, sWhy = true, "no animal to place was shown" end
  -- Still to be placed after five minutes, or the game is paused and nobody carries them: a guest goes on waiting, and only its own zoo is left alone
  -- meanwhile (HANDOFF|LATE); the others go on as if nothing was. Its whole zoo was sent to everybody for that.
  local bLate = M.sRole == "guest" and w.tGuids and MPZ.Twin and MPZ.Exhibit and not MPZ.bNoTwin and M.sHostMode ~= "ScenarioCareer"
  if bDone and bLate and sWhy == "the new animals are in their habitat" then
    local okN, s = pcall(MPZ.Twin.NotYet, w.tGuids)   -- (listed there, but still in its crate)
    if okN and s then
      bDone = false
      if not w.tListed then w.tListed = t L("new animal " .. s:sub(1, 8) .. " is in its habitat but not out of its crate: waited for") send("HANDOFF|PLACING") end
    end
  end
  if not bDone and bLate and w.tBack and #w.tBack > 1 and t - w.t0 > 20 then
    local okB, tNow, tLater = pcall(M.BackSplit, w, placedGuids())
    if okB and #tNow > 0 and #tLater > 0 then
      local okG, bGiven = pcall(MPZ.Twin.Give, tNow, M.nHubSpent, M.nHubSpentCc)
      if not okG then MPZ.Twin.tGive = nil end
      if okG and bGiven then
        L(#tNow .. " of them are there, " .. #tLater .. " still to come")
        local r = {} for _, x in global.ipairs(tLater) do r[#r + 1] = x.g end
        w.tBack, w.tGuids, w.tListed = tLater, r, nil
        return
      end
    end
  end
  if not bDone and bLate and w.tBack and t - w.t0 > 300 then
    local bAll = true
    for _, x in global.ipairs(w.tBack) do bAll = bAll and stillStored(x) end
    if bAll then
      L(#w.tBack .. " animal(s) could not go back to their habitat, still in storage: nothing to share")
      M.tArrivalWait = nil send("HANDOFF|PLACED")
      return
    end
  end
  if not bDone and bLate and t - w.t0 > 300 and t - w.t0 < 1800 then
    if t - (w.tListed or -999) <= 90 then return end   -- (in its habitat, not out of its crate yet: the others know they wait)
    if not w.tLate then
      L("the new animals are not in their habitat after 5 minutes: they are shared when they are")
      announce("Vos nouveaux animaux ne sont pas encore dans leur enclos : ils seront partagés dès qu'ils y seront.", "Your new animals are not in their habitat yet: they are shared as soon as they are.")
    end
    if t - (w.tLate or -99) > 60 then w.tLate = t send("HANDOFF|LATE") end
    return
  end
  if not bDone and t - w.t0 > 300 then bDone, sWhy = true, bLate and "30 minutes went by" or "5 minutes went by" end
  if not bDone then return end
  M.tArrivalWait = nil
  -- all in their habitat or their exhibit: made one by one in the other games, nobody loads the zoo (twin.lua, exhibit.lua)
  local bTwin = MPZ.Twin and MPZ.Exhibit and not MPZ.bNoTwin and M.sHostMode ~= "ScenarioCareer"
  -- (the host's, also when it takes its time to place them: they are made in the other games once they are in their habitat)
  if bTwin and M.sRole == "host" then L("new animals: the other players' games make them (" .. sWhy .. ")") return end
  if bTwin and sWhy == "the new animals are in their habitat" then
    local okG, bGiven = pcall(MPZ.Twin.Give, w.tGuids, M.nHubSpent, M.nHubSpentCc)
    if okG and bGiven then return end
    if not okG then L("new animals not told: " .. tostring(bGiven)) MPZ.Twin.tGive = nil end
  end
  L("new animals: the zoo goes to the others (" .. sWhy .. ")")
  if M.sRole == "host" then
    announce("L'hôte a fait venir des animaux du hub : tout le monde reçoit son zoo à jour.", "The host brought animals from the hub: everybody gets its zoo up to date.")
    M.nBroughtBy = 0 M.bOwed = true
    M.sWhySync = "animals brought from the hub"
    M.bWantSync = true
  elseif M.sHostMode == "ScenarioCareer" then
    -- a career's story is the host's: its zoo is never replaced by a guest's (cash and medals would be lost or given twice)
    announce("En carrière, seul l'hôte peut faire venir des animaux du hub : ceux-ci ne seront pas gardés.", "In a career, only the host can bring animals from the hub: these will not be kept.")
  else
    M.sWhyShare = "animals brought from the hub"
    M.bHandoffPending = true   -- once the others' actions of meanwhile are applied (Tick)
  end
end
-- the host has the animals this guest brought and took what they cost / did not take them, nothing was paid
M.GivePaid = function(c, cc)   -- (also when its word came late). What a later visit to the hub spent is still owed
  if not M.tArrivalWait then M.nHubSpent, M.nHubSpentCc = nil, nil
  else M.nHubSpent, M.nHubSpentCc = (M.nHubSpent or 0) - (c or 0), (M.nHubSpentCc or 0) - (cc or 0) end
end
M.GiveDone = function(c, cc) M.GivePaid(c, cc) send(M.tArrivalWait and "HANDOFF|PLACING" or "HANDOFF|PLACED") end
-- (late: its animals are not in their habitat yet, and nobody waits for it any more, but its own zoo is not replaced)
M.tLate = {}
M.IsLate = function(k) local t = M.tLate[k] return t ~= nil and now() - t < 150 end
M.IsPlacing = function(k, bAgain)
  local t = M.tPlacing and M.tPlacing[k]
  if t and bAgain then M.tPlacing[k] = now() elseif bAgain and M.IsLate(k) then M.tLate[k] = now() end
  return t and now() - t < 330 or M.IsLate(k)
end
M.GiveFailed = function()
  send("HANDOFF|PLACING")
  M.sWhyShare = "animals brought from the hub"
  M.bHandoffPending = true
end
-- A guest brought animals back: its zoo, now up to date and holding them, becomes the shared one. The host pauses everyone,
-- takes the guest's zoo, then sends it to the other guests; the buyer keeps its zoo (same ids: its session starts again).
M.HandoffAbort = function(sWhy)
  L("handoff given up: " .. tostring(sWhy))
  local k = M.nHandoffFrom
  M.nHandoffFrom, M.tHandoffStart = nil, nil
  if M.sState == "handoff" or M.sState == "hostwaiting" then M.sState = "idle" end
  M.bHostSyncing = false
  M.ResumeAfterSync()
  if k and M.tPeers[k] then sendTo(k, "HANDOFF|ABORT|" .. tostring(sWhy):gsub("[|%c]", " ")) end
  announce("Les animaux ramenés du hub n'ont pas pu être partagés : la partie reprend.", "The animals brought from the hub could not be shared: the game goes on.")
end
local function handoffSend()
  M.sHandoff = "sending"
  MPZ.bNoSimApply = true   -- the host's money must not come over this player's purchases before the save
  pcall(function()
    local m = M.tMoney
    if (M.nHubSpent or 0) ~= 0 then m:SetCash(m:GetCash() + M.nHubSpent) end
    if (M.nHubSpentCc or 0) ~= 0 then m:SetConservationCredits(m:GetConservationCredits() + M.nHubSpentCc) end
  end)
  M.nHubSpent, M.nHubSpentCc = nil, nil
  -- (the weather of the host is imposed on this game: not kept in the zoo it sends, or it would stay for ever)
  pcall(function()
    local h = api.world.GetScript(api.world.GetActive()):GetHUD()
    if MPZ.SimSync and MPZ.SimSync.nWeather and h.sSelectedWeather == "shuffle" then api.world.GetWorldAPIs().weather:ClearWeatherOverride() MPZ.SimSync.nWeather = nil end
  end)
  N.mkdir(MPZ.sGame .. "MPZoo")
  blueprintSaved()
  local okS = pcall(function() return lsm():SaveParkToFile(sFileVfs) end)
  local nSize = N.fsize(sFileOs())
  MPZ.bNoSimApply = false
  L("zoo saved for the host -> " .. tostring(okS) .. ", " .. tostring(nSize) .. " bytes")
  if not okS or nSize <= 0 then send("HANDOFF|FAILED|could not save") M.sHandoff = nil return end
  local n = N.file_send(sFileOs())
  if n < 0 then send("HANDOFF|FAILED|could not send") M.sHandoff = nil return end
  while N.file_progress() > 0 do coroutine.yield() end
  M.sHandoff = "sent"
  L("zoo sent to the host, " .. tostring(n) .. " bytes")
end
M.OnHandoff = function(a, k)
  local c = a[2]
  if M.sRole == "host" then
    if c == "PLACING" then
      local kNow = M.Bringing()
      if kNow == nil or kNow == k then M.tPlacing = { [k] = now() }
      else sendTo(k, "HANDOFF|DENY|" .. M.BringerName(kNow)) end   -- both clicked at the same moment
    elseif c == "PLACED" then M.tLate[k] = nil if M.tPlacing then M.tPlacing[k] = nil end
    elseif c == "LATE" then M.tLate[k] = now() if M.tPlacing then M.tPlacing[k] = nil end
    elseif c == "ASK" then
      -- another player's animals are on their way to everybody, or this one's: that zoo first. A zoo handed over now would erase them
      local kNow = M.Bringing()
      if kNow ~= nil and kNow ~= k then sendTo(k, "HANDOFF|ABORT|" .. M.BringerName(kNow) .. " was first") return end
      if M.sState ~= "idle" or M.co or M.tWait or M.bInHub or not MPZ.bSession or M.bOwed then
        if not M.bOwed then M.tPlacing = { [k] = now() } end   -- it still waits: its turn does not run out meanwhile
        sendTo(k, "HANDOFF|WAIT") return
      end
      M.sState = "handoff" M.nHandoffFrom = k M.tHandoffStart = now() M.sWhyHand = whyOf(a[3])
      if M.tPlacing then M.tPlacing[k] = nil end
      M.bHostSyncing = true
      M.PauseForSync()
      local sName = MPZ.Lobby and MPZ.Lobby.tPeers and MPZ.Lobby.tPeers[k] and MPZ.Lobby.tPeers[k].sName or ("#" .. k)
      announce(sName .. " a fait venir des animaux du hub : son zoo devient le zoo commun, chargement…", sName .. " brought animals from the hub: its zoo becomes the shared one, loading…")
      sendTo(k, "HANDOFF|GO")
    elseif c == "FAILED" and M.nHandoffFrom == k then M.HandoffAbort("the guest: " .. tostring(a[3]))
    end
  else
    if c == "DENY" then
      M.sBringing = a[3]
      M.tShareAt = nil
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, tostring(a[3]) .. " partage son zoo au même moment : vos derniers animaux ou constructions ne pourront pas être partagés cette fois.",
        tostring(a[3]) .. " is sharing its zoo at the same moment: your last animals or constructions cannot be shared this time.", true) end
    elseif c == "BUSY" then M.sBringing = (a[3] or "") ~= "" and a[3] or nil
    elseif c == "GO" then M.coH = coroutine.create(handoffSend)
    elseif c == "WAIT" then M.tHandoffRetry = now() + 5
    elseif c == "ABORT" then M.sHandoff = nil L("the host gave up the handoff: " .. tostring(a[3]))
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Vos animaux n'ont pas pu être partagés : ils restent dans votre zoo jusqu'au prochain renvoi du zoo de l'hôte.", "Your animals could not be shared: they stay in your zoo until the host's zoo is sent again.", true) end
    end
  end
end
-- Who is bringing animals from the hub: from the moment they are sent until everybody has the zoo that holds them. The host tells each
-- guest when that changes (HANDOFF|BUSY|name, empty: nobody, or that guest itself).
local function peerName(k) return MPZ.Lobby and MPZ.Lobby.tPeers and MPZ.Lobby.tPeers[k] and MPZ.Lobby.tPeers[k].sName or ("#" .. k) end
local function myName() return MPZ.Lobby and MPZ.Lobby.Name and MPZ.Lobby.Name() or "host" end
-- host: the slot of the player concerned (0: the host itself), nil when nobody is
local function bringing()
  if M.nHandoffFrom and M.tPeers[M.nHandoffFrom] then return M.nHandoffFrom end
  for k, t0 in global.pairs(M.tPlacing or {}) do if M.tPeers[k] and now() - t0 < 330 then return k end end
  if M.tArrivalWait or M.tShareAt or (M.tHostBring and now() - M.tHostBring < 330) then return 0 end
  if M.nBroughtBy and (M.bOwed or M.co or M.tWait or M.sState ~= "idle") then return M.nBroughtBy end   -- its zoo is on its way to the others
  return nil
end
M.Bringing = bringing
M.BringerName = function(k) return ((k == 0 and myName() or peerName(k)):gsub("[|%c]", " ")) end
M.ArrivalsTaken = function()
  if M.sRole == "guest" then return M.bUp and M.sBringing or nil end
  if M.sRole ~= "host" then return nil end
  local k = bringing()
  return k and k ~= 0 and peerName(k) or nil
end
-- Something this player made creates animals the game gives an identity of its own (a wild territory): nobody else can make the same
-- ones, so this zoo is shared, as after the hub: the host sends its own, a guest hands its zoo over.
-- Also the safety net of coop.lua: something was built that no message describes (rails, gates, roof pillars, park zones...). nDelay: how
-- long after the last such change, so that a player who goes on building is not interrupted; at most once every 2 minutes.
M.ShareZoo = function(sWhy, nDelay)
  if not MPZ.bSession then return end
  if M.sRole == "host" and #M.Guests() == 0 or M.sRole == "guest" and not M.bUp then return end
  local t = now()
  local sWho = M.ArrivalsTaken()
  if sWho then   -- its zoo is on its way and will replace this one
    L("not shared, " .. sWho .. "'s zoo comes first: " .. tostring(sWhy))
    if MPZ.Lobby and MPZ.Lobby.Announce and t - (M.tSaidLost or -99) > 60 then
      M.tSaidLost = t
      pcall(MPZ.Lobby.Announce, sWho .. " est en train de partager son zoo : votre dernière construction devra être refaite ensuite.", sWho .. " is sharing its zoo right now: your last construction has to be made again afterwards.", true)
    end
    return
  end
  L("this zoo will be shared: " .. tostring(sWhy))
  M.sWhyShare = whyOf(sWhy)
  if nDelay and not M.tShareAt and MPZ.Lobby and MPZ.Lobby.Announce then
    pcall(MPZ.Lobby.Announce, "Cette construction sera partagée avec les autres joueurs quand vous aurez terminé (chargement d'environ 25 s pour tous).",
      "This construction will be shared with the other players once you are done (about 25 s of loading for everybody).", true)
  end
  if not M.tShareAt then M.tShareFirst = t end
  M.tShareAt = global.math.max(M.tShareAt or 0, t + (nDelay or 5), nDelay and (M.tLastShare or -999) + 120 or 0)
  if M.sRole == "guest" and t - (M.tSaidPlacing or -99) > 20 then M.tSaidPlacing = t send("HANDOFF|PLACING") end   -- the host keeps its zoo to itself meanwhile
end
M.StillBuilding = function() if M.tShareAt and now() - (M.tShareFirst or now()) < 300 then M.tShareAt = global.math.max(M.tShareAt, now() + 20) end end
M.Handing = function() return M.sHandoff == "sending" or M.sHandoff == "sent" or M.sState == "handoff" or M.sState == "hostwaiting" or M.sState == "hostloading" end
M.ArrivalsMine = function()
  if M.sRole == "guest" and M.bUp then send("HANDOFF|PLACING") elseif M.sRole == "host" then M.tHostBring = now() end
end
local function tellBringing()
  local k = bringing()
  if k then M.nBroughtBy = k elseif M.nBroughtBy then M.nBroughtBy = nil end
  M.tToldBring = M.tToldBring or {}
  for g in global.pairs(M.tToldBring) do if not M.tPeers[g] then M.tToldBring[g] = nil end end
  for _, g in global.ipairs(M.Guests()) do
    local s = k and k ~= g and (k == 0 and myName() or peerName(k)):gsub("[|%c]", " ") or ""
    if (M.tToldBring[g] or "") ~= s then M.tToldBring[g] = s sendTo(g, "HANDOFF|BUSY|" .. s) end
  end
end
-- host: a guest is placing the animals it brought from the hub. They are in its zoo only, so a zoo sent now would erase them:
-- the synchronisation waits (its own zoo comes within 5 minutes and goes to everybody, also to a player who just joined).
-- (Only when that guest would load it too: takeNeeded leaves it out when others need the zoo.)
local function guestPlacing()
  if M.bOwed or not M.bWantSync then return false end   -- a zoo everybody waits for goes first (its maker is not sent it back)
  for k, t0 in global.pairs(M.tPlacing or {}) do
    if now() - t0 > 330 or not M.tPeers[k] then M.tPlacing[k] = nil
    else
      if not M.bSaidPlacing then
        M.bSaidPlacing = true
        L("synchronisation put off: guest " .. k .. " is placing its new animals")
        local sName = MPZ.Lobby and MPZ.Lobby.tPeers and MPZ.Lobby.tPeers[k] and MPZ.Lobby.tPeers[k].sName or ("#" .. k)
        announce(sName .. " place ses nouveaux animaux : le zoo sera envoyé à tous juste après.", sName .. " is placing new animals: the zoo goes to everybody right after.")
      end
      return true
    end
  end
  M.bSaidPlacing = false
  return false
end
M.HandoffLoad = function(a)
  local nGot = N.file_done()
  if nGot ~= M.nFileSize then M.HandoffAbort("file incomplete " .. tostring(nGot) .. " / " .. tostring(M.nFileSize)) return end
  -- (as a guest does: the tool in hand is put down, the session stopped, and the load waits for the tool to be closed)
  pcall(function() global.require("Editors.Shared.BaseEditMode").SetNewMode("Select") end)
  M.StopSession("handoff")
  M.sState = "hostwaiting" M.tClosedAt = nil M.tLoadAt = now() + 0.5
end
local function hostLoad()
  local sMode = M.GameMode()
  if sMode then pcall(function() api.game.GetEnvironment():RequireInterface("Interfaces.INextWorldDataManager"):SetGameMode(sMode) end) end
  local ok, r = pcall(function() return lsm():RequestLoadParkFromFile(sFileVfs) end)
  L("host loads the guest's zoo -> " .. tostring(ok) .. " " .. tostring(r))
  if not ok or r ~= true then M.HandoffAbort("the host could not load it") return end
  M.sState = "hostloading" M.tLoadStart = now() M.tReady = nil
end
-- peers that arrived or left (the library's events)
local function peerLost(k)
  local sWhy, sWas = M.tWhy[k], M.sRole == "host" and M.Status(k) or nil
  M.tWhy[k], M.tAway[k] = nil, nil
  if M.sRole == "guest" then M.sLostWhy = sWhy end
  M.tRefused[k] = nil
  L("peer " .. k .. " lost (" .. tostring(sWhy or "no reason given") .. ")")
  M.tPeers[k] = nil
  M.tNeed[k], M.tWhyNeed[k], M.tNeedLast[k], M.tFails[k], M.tDirty[k], M.tTwice[k] = nil, nil, nil, nil, nil, nil
  if MPZ.Coop and MPZ.Coop.Forget then pcall(MPZ.Coop.Forget, k) end
  if M.tPlacing then M.tPlacing[k] = nil end
  M.tLate[k] = nil
  local bWasUp = M.bUp
  updateUp()
  if M.sRole == "host" then
    syncAnswered(k)
    if M.sState == "handoff" and M.nHandoffFrom == k then M.HandoffAbort("the guest left") end
    if MPZ.Lobby and MPZ.Lobby.OnPeer then pcall(MPZ.Lobby.OnPeer, k, false, nil, sWhy, sWas) end
  elseif bWasUp then
    M.bAsked = false
    M.sBringing = nil   -- told again after the next HELLO
    M.bHandoffPending, M.sHandoff, M.tHandoffRetry = false, nil, nil
    if M.sState ~= "idle" and M.sState ~= "loading" then M.sState = "idle" M.bHold = false end
  end
end
M.Events = function()
  for i = 1, 32 do
    local e = N.event()
    if not e or e == 0 then break end
    if e > 0 then
      M.tPeers[e] = { tLastRx = now(), tHeard = now() }
      M.tWhy[e], M.tAway[e] = nil, nil
      L("peer " .. e .. " connected")
      updateUp()
      if M.sRole == "guest" then
        M.nTries = 0
        M.bAsked = true
        send("HELLO|" .. tostring(MPZ.sVersion) .. "|" .. pass(M.sPassword) .. "|" .. tostring(N.fsize(MPZ.sGame .. "PlanetZoo2.exe")) .. "|" .. (tostring(myName()):gsub("[|~;%c]", " ")), "HELLO|" .. tostring(MPZ.sVersion))
      end
    else peerLost(-e) end
  end
end
-- result of a N.poll(), whoever made it (this file or the session's pump): keeps track of the connections
M.Seen = function(n)
  if n >= 0 then local p = M.tPeers[N.from()] if p then p.tLastRx = now() p.tHeard = p.tLastRx end else M.tDry = now() end
  M.Events()
end

---------------------------------------------------------------- per-frame work
M.Start = function(sRole, sPeer, nPort, sPassword)
  MPZ.tPins = nil   -- (the pinned species remembered are those of this session: setsync.lua)
  M.sRole, M.sPeer, M.nPort, M.sPassword = sRole, sPeer, nPort or M.nPort, sPassword
  M.bUp = false
  M.tRetry = 0
  M.nTries = 0
  M.bAsked = false
  M.bPeerHello = false
  M.sLastError = nil
  M.tPeers, M.tWait, M.tRefused = {}, nil, {}
  M.tNeed, M.tWhyNeed, M.tNeedLast, M.tFails, M.tTargets, M.bPartial, M.bQuiet, M.bPlayed = {}, {}, {}, {}, nil, false, false, nil
  M.tAskAt, M.tLastAsk = nil, nil
  M.tShareAt, M.bOwed, M.nHandoffFrom, M.tHandoffStart, M.sHandoff, M.bHandoffPending = nil, nil, nil, nil, nil, false
  M.sRestartLate = nil
  M.tLate = {}
  M.sBringing, M.tPlacing, M.tHostBring, M.nBroughtBy, M.tToldBring = nil, nil, nil, nil, nil
  M.tOut = nil   -- (twin.lua)
  if sRole == "host" then L("listen " .. M.nPort .. " -> " .. tostring(N.listen(M.nPort))) end
  return "link " .. tostring(sRole) .. (sPeer and (" -> " .. sPeer) or "")
end
M.Stop = function() pcall(M.CareerGuard, false) M.sHostMode = nil M.tSpeedBefore = nil M.StopSession("link stop") M.sRole = nil pcall(N.close) M.bUp = false M.bPeerHello = false M.tPeers = {} M.tWait = nil return "link stopped" end
M.State = function()
  return string.format("link role=%s up=%s state=%s session=%s syncs=%d hold=%s buf=%d err=%s guests=%d", tostring(M.sRole), tostring(M.bUp), M.sState,
    tostring(MPZ.bSession), M.nSyncs, tostring(M.bHold), #M.tBuf, tostring(M.sLastError), #M.Guests())
end
local nGen = M.nGen
M.Tick = function()
  if M.tDrop then M.DropAgain() end
  if M.nGen ~= nGen or not M.sRole then return end
  local t = now()
  -- The load of a zoo that was sent waits for the guest's open tool to be really closed (asked in guestBegin): the game's mode is
  -- back to "Select", no preview is shown, and three seconds went by since. A load asked with the tool open never ends, in the
  -- game alone too (tried on 23/12/2026); asked two seconds after the tool was told to close, the game stopped after the load.
  if M.tLoadAt and t >= M.tLoadAt then
    local okM, sMode = pcall(function()
      return api.world.GetWorldAPIs().ModeHelperComponent:GetCurrentModeName(global.require("Editors.Shared.BaseEditMode").GetModeHelperEntity())
    end)
    local okP, bPrev = pcall(api.undo.IsPreviewingChangeList)
    -- A preview the closed tool could not take away (the game knows it by another name than the tool's, see coop.lua): the
    -- load waited 15 s, went on, and the game stopped at the first action asked after it. Five seconds after the tool was
    -- told to close, it is cancelled by the name the session left.
    if okP and bPrev and MPZ.tPrevLeft and MPZ.tPrevLeft.sWorld == tostring(api.world.GetScript(api.world.GetActive())) and (not okM or sMode == "Select" or sMode == nil) and t >= M.tLoadAt + 5 then
      local pt = MPZ.tPrevLeft.ptReal
      MPZ.tPrevLeft = nil
      L("a preview was still open before the load: cancelled -> " .. tostring(pcall(api.undo.CancelPreview, pt)))
    end
    local bClosed = (not okM or sMode == "Select" or sMode == nil) and not (okP and bPrev)
    if bClosed and not M.tClosedAt then M.tClosedAt = t end
    if (M.tClosedAt and t >= M.tClosedAt + (okM and 3 or 0)) or t >= M.tLoadAt + 15 then
      L("load starts (mode " .. tostring(okM and sMode) .. ", preview " .. tostring(okP and bPrev) .. ", waited " .. string.format("%.1f", t - M.tLoadAt + 0.5) .. " s)")
      M.tLoadAt, M.tClosedAt = nil, nil
      if M.sState == "receiving" then guestLoad() elseif M.sState == "hostwaiting" then hostLoad() end
    end
  end
  for k, tEnd in global.pairs(M.tRefused) do if t >= tEnd then M.tRefused[k] = nil pcall(N.drop, k) end end
  if MPZ.nTicks % 120 == 0 then M.WatchQuit() M.WatchArrivals() end
  -- 0. the hub: the session pauses (its modules work on the zoo's world); back in the zoo, the host sends its zoo again (what
  -- was bought or researched in the hub comes with it) and a guest asks for the host's current one
  -- The session is frozen meanwhile (its streams stop, nothing is applied to the zoo in the background) and the other
  -- players' actions are kept; back in the zoo they are applied in order: nobody reloads. Animals brought back from the hub
  -- exist in this game's zoo only: the host sends its zoo to the guests, a guest's zoo becomes the shared one (handoff).
  local bHub = M.InHub()
  if bHub and not M.bInHub then
    M.bInHub = true
    M.WatchArrivals()
    MPZ.bArrivals = false
    local okC, c, cc = pcall(function() local m = M.tMoney return m and m:GetCash(), m and m:GetConservationCredits() end)
    M.nCashAtHub, M.nCcAtHub = okC and c or nil, okC and cc or nil
    if MPZ.bSession then
      L("zoo in the background (planet hub): the session waits, the others' actions are kept")
      MPZ.bFrozen = true
      M.bHubHold = true M.bHold = true M.tBuf = M.tBuf or {}
    else
      L("zoo in the background (planet hub)")
      M.bAsked = false
    end
    if M.sRole == "host" and M.bUp then send("LOBBY|AWAY|1") end
    if M.sRole == "guest" and M.bUp then send("LOBBY|HUB|1") end
    if M.sRole == "guest" and MPZ.Lobby and MPZ.Lobby.GuestInHub then pcall(MPZ.Lobby.GuestInHub) end
  elseif not bHub and M.bInHub then
    M.bInHub = false
    M.bBackFromHub = true   -- finished once the zoo is stable again (below)
    L("back from the planet hub" .. (MPZ.bArrivals and ", with animals" or ""))
    if M.sRole == "guest" and M.bUp then send("LOBBY|HUB|0") end
    if M.sRole == "guest" and M.bUp and MPZ.bArrivals then send("HANDOFF|PLACING") end   -- the host keeps its zoo to itself meanwhile
    if M.sRole == "host" and M.bUp then send("LOBBY|AWAY|0") end
  end
  -- 1. the zoo: start the session modules once a zoo has been ready for 3 s (never while a guest is receiving / loading one)
  local bReady = worldReady()
  if bReady then MPZ.bLeavingZoo, MPZ.bQuitToMenu = nil, nil end   -- in a zoo again: the hub can be told from the menu again
  if not bReady then M.tReady = nil
  elseif not M.tReady then M.tReady = t M.nReadyTicks = 0 end
  -- 3 s and 30 turns of the game: one long frame at the end of a load must not count as three quiet seconds
  if bReady then M.nReadyTicks = (M.nReadyTicks or 0) + 1 end
  local bStable = bReady and (t - M.tReady) > 3 and M.nReadyTicks > 30
  if bReady and not M.tMoney then pcall(function() M.tMoney = api.world.GetWorldAPIs().money end) end
  if not bReady and not M.bInHub then M.tMoney = nil end
  if M.sRestartLate and bStable and not bHub then M.RestartLate() end   -- (before what the others did meanwhile is made)
  if M.bBackFromHub and bStable then M.BackFromHub() end
  if M.tArrivalWait and bStable and MPZ.nTicks % 60 == 0 then M.WatchArrivalWait() end
  if M.sRole == "host" and MPZ.nTicks % 30 == 0 then pcall(tellBringing) end
  if M.tShareAt and M.sRole == "guest" and M.bUp and not M.sBringing and t - (M.tSaidPlacing or 0) > 120 then M.tSaidPlacing = t send("HANDOFF|PLACING") end
  if M.tShareAt and t >= M.tShareAt and MPZ.bSession and bStable and not M.tArrivalWait and not (M.sRole == "guest" and M.sBringing) then
    M.tShareAt, M.tLastShare = nil, t
    if M.sRole == "host" then M.nBroughtBy = 0 M.bOwed = true M.sWhySync = M.sWhyShare M.bWantSync = true elseif M.sHostMode ~= "ScenarioCareer" then M.bHandoffPending = true end
  end
  -- (the animals this game made for the host first get their own genes: this zoo becomes everybody's)
  if not M.bHandoffPending then M.tGenesWait = nil elseif not M.tGenesWait then M.tGenesWait = t end
  if M.bHandoffPending and (t - M.tGenesWait > 60 or not MPZ.Twin or MPZ.nTicks % 30 == 0 and MPZ.Twin.Pending() == 0) and MPZ.bSession and MPZ.Coop and #MPZ.Coop.tInject == 0 and not MPZ.Coop.bBusy and not M.bHold then
    M.bHandoffPending = false
    M.sHandoff = "asked" M.tHandoffAsked = t
    send("HANDOFF|ASK|" .. whyOf(M.sWhyShare))
  end
  if M.tAskAt and t >= M.tAskAt and M.sRole == "guest" and M.bUp and M.sState == "idle" and MPZ.bSession and not M.bHold and not M.tArrivalWait and not M.bHandoffPending
    and not M.sHandoff and not M.tShareAt and not (MPZ.Twin and MPZ.Twin.tGive) then
    M.tAskAt, M.tLastAsk = nil, t
    M.Resync(M.sWhyAsk)
  end
  if M.sHandoff == "asked" and M.tHandoffRetry and t >= M.tHandoffRetry then M.tHandoffRetry = nil send("HANDOFF|ASK|" .. whyOf(M.sWhyShare)) end
  if M.sState == "handoff" and M.tHandoffStart and t - M.tHandoffStart > M.nWaitMax then M.HandoffAbort("the guest took too long") end
  if M.sState == "hostloading" then
    if bStable then
      local okF, bFailed = pcall(function() return lsm():GetLastLoadFailed() end)
      L(string.format("guest's zoo loaded in %.1f s, load failed=%s", t - M.tLoadStart, tostring(okF and bFailed)))
      M.sState = "idle"
      startSession()
      local src = M.nHandoffFrom
      M.nHandoffFrom, M.tHandoffStart = nil, nil
      M.nRebase = src   -- told by the synchronisation that follows, once this session is started for good
      -- that zoo ran with births, deaths and diseases switched off (driftsync.lua): this game's options are applied again
      pcall(function() api.world.GetScript(api.world.GetActive()).tEnvironment:RequireInterface("Interfaces.IScenarioManager"):ApplyScenarioSettings(false, true) end)
      M.nBroughtBy = src M.bOwed = #M.Guests() > 1   -- the others must get this zoo before any other one is taken
      M.sWhySync = "guest " .. tostring(src) .. " shares its zoo: " .. whyOf(M.sWhyHand)
      M.nSyncExclude = src M.bWantSync = true M.nSyncs = M.nSyncs + 1
    elseif t - M.tLoadStart > 300 then M.HandoffAbort("the zoo did not load in 5 minutes") M.sState = "idle" M.bHostSyncing = false end
  elseif M.sState == "loading" then
    if bStable then
      local okF, bFailed = pcall(function() return lsm():GetLastLoadFailed() end)
      L(string.format("zoo loaded in %.1f s, load failed=%s", t - M.tLoadStart, tostring(okF and bFailed)))
      if okF and bFailed == true then
        -- the game could not load the host's zoo (other game version, content this player does not own...): no session on it
        L("the host's zoo could not be loaded")
        M.tBuf = {} M.bHold = false M.sState = "idle"
        send("RESYNC|FAILED|the guest's game could not load the zoo")
        return
      end
      startSession()
      -- the host's actions made after its save are handed to the session, in order
      if MPZ.Coop and MPZ.Coop.tInject then for _, s in global.ipairs(M.tBuf) do MPZ.Coop.tInject[#MPZ.Coop.tInject + 1] = s end end
      L("replaying " .. #M.tBuf .. " buffered frames")
      M.tBuf = {}
      M.bHold = false
      M.sState = "idle"
      M.nSyncs = M.nSyncs + 1
      send("RESYNC|DONE")
    elseif t - M.tLoadStart > 300 then L("load timeout") M.sState = "idle" M.bHold = false send("RESYNC|FAILED|guest load timeout") end
  elseif bStable and not MPZ.bSession and M.sState == "idle" and not M.bHold then
    if M.sRole == "host" then
      startSession()
      if M.bUp and M.bPeerHello then M.bWantSync = true end
    elseif M.sRole == "guest" and M.bUp and not M.bAsked then
      -- a guest never plays a zoo of its own: it asks the host for the current one
      M.bAsked = true
      send("RESYNC|ASK")
    end
  end
  -- 2. the connection
  local bPumpAlive = MPZ.bSession and MPZ.nCoopBeat and (MPZ.nTicks - MPZ.nCoopBeat) < 20
  if M.bHold or not bPumpAlive then
    for i = 1, 200 do
      local n = N.poll()
      M.Seen(n)
      if n < 0 then break end
      local ok, err = pcall(onFrame, readFrame(n), N.from())
      if not ok then L("frame error " .. tostring(err)) end
    end
  end
  -- the guest (re)connects whoever reads the link, session running or not; attempts 5, 10, 20 then every 30 s
  if not M.bUp and M.sRole == "guest" and t >= M.tRetry then
    M.nTries = (M.nTries or 0) + 1
    M.tRetry = t + global.math.min(30, 5 * 2 ^ (M.nTries - 1))
    local r = N.connect(M.sPeer, M.nPort)
    L("connect " .. tostring(M.sPeer) .. ":" .. tostring(M.nPort) .. " -> " .. tostring(r))
  end
  -- sign of life every 5 s; a link silent for 45 s is dead (never judged during a transfer or a load, which stop the game's frames)
  M.Events()
  if M.bUp then
    if t - (M.tKa or 0) > 5 then M.tKa = t N.send("KA") end
    -- (nobody waits while the game goes on: that guest has its own five minutes, and tells when they are over)
    local nMax = M.nWaitMax + (M.bPartial and 150 or 0)
    if M.sState == "waiting for guest" and t - (M.tWaitStart or t) > nMax then M.StopWaiting("loading took more than " .. nMax .. " s") end
  end
  for k, p in global.pairs(M.tPeers) do
    if M.sState ~= "idle" or not p.tLastRx then p.tLastRx = t
    -- (nothing is read while a row of actions kept from before is applied: what the others sent meanwhile waits unread, and they
    -- are not silent. Judged only when everything that arrived was read a moment ago. Two PCs, 25/12/2026: the zoo was sent
    -- again after 45 s of edits. But one same action that lasts two minutes will never end: the link is made again)
    elseif t - p.tLastRx > 45 and (t - (M.tDry or -100) < 5 or MPZ.Coop and MPZ.Coop.tAct and t - MPZ.Coop.tAct > 120) then
      L("peer " .. k .. " silent for 45 s: its connection is closed")
      M.tWhy[k] = "silent"
      if M.sRole == "host" then pcall(N.drop, k) else pcall(N.close) end
      M.Events()
      if M.tPeers[k] then peerLost(k) end
    end
  end
  if M.coH then
    local ok, err = coroutine.resume(M.coH)
    if not ok then L("handoff error " .. tostring(err)) M.sHandoff = nil MPZ.bNoSimApply = false send("HANDOFF|FAILED|error") end
    if coroutine.status(M.coH) == "dead" then M.coH = nil end
  end
  -- 3. host: run the synchronisation as a coroutine over several frames
  if M.co then
    local ok, err = coroutine.resume(M.co)
    if not ok then L("sync error " .. tostring(err)) syncOver("error") end
    if coroutine.status(M.co) == "dead" then M.co = nil end
  elseif M.sRole == "host" and (M.bWantSync or global.next(M.tNeed)) and M.bUp and MPZ.bSession and bStable and M.sState == "idle" and not M.tArrivalWait and not guestPlacing() then
    local tOnly = not M.bWantSync and takeNeeded() or nil
    if M.bWantSync or tOnly then
      -- (a fence panel that has lost a post is put right first: it was in the file, and a guest that deleted that fence stopped its game)
      local okM, bMend = pcall(MPZ.Coop and MPZ.Coop.MendFirst or function() end)
      if not (okM and bMend) then
        M.bWantSync = false
        M.co = coroutine.create(function() hostSync(tOnly) end)
      end
    end
  end
end
-- config.lua (written by the launcher) returns { role = "host" | "guest", peer = "address", port = 47800, password = "" }
-- without a role the mod does nothing (the player chose to play alone)
local okC, tC = pcall(global.dofile, MPZ.sBase .. "config.lua")
if okC and global.type(tC) == "table" then MPZ.tConfig = MPZ.tConfig or tC end
if okC and global.type(tC) == "table" and tC.role and not M.sRole then
  return M.Start(tC.role, tC.peer, tonumber(tC.port), tC.password)
end
return "link ready" .. (M.sRole and (" (" .. M.sRole .. ")") or "")
