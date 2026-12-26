-- Game-level link between the games. Loaded once by boot.lua; it survives the loading of a zoo.
-- The host has up to 8 guests (slots 1..8 of the library); a guest has one peer, its host, in slot 1. Every guest talks to
-- the host only: the host answers the one that acted and passes its actions on to the others (coop.lua).
--   * owns the connection (host listens, guest connects and reconnects);
--   * starts the session modules (session.lua) when a zoo is loaded, stops them before the zoo is unloaded;
--   * full synchronisation: the host saves its zoo to a file with the game's own function, sends the file, the guest
--     loads it. Used when a guest joins (even from the main menu), when either side comes back from another world,
--     and on demand (MPZ.Link.Resync()). After it both games hold the same zoo, with the same entity ids.
-- The host only listens to a guest that said HELLO with the same version of the mod and the same password, and only such
-- guests receive anything (the library's "admitted" peers). A full synchronisation goes to every guest at once, so that all
-- the games hold the host's ids again.
-- Messages: HELLO|version|password|size of the game's executable, RESYNC|BEGIN|game mode, FILE|BEGIN|size, <file frames>, FILE|END|size|sent, RESYNC|DONE, RESYNC|FAILED|why,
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
local tStream = { ANIM = true, APOS = true, SIM = true, SKY = true, RATING = true, FENCES = true, HEALTH = true, NARR = true, LOANS = true, PINS = true, NAMES = true, OK = true, REFUSED = true, ERROR = true, PONG = true, PING = true }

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
  if sWhy ~= "resync" and sWhy ~= "rebase" then M.bPlayed = nil end
  if not MPZ.bSession then return end
  L("session stop (" .. tostring(sWhy) .. ")")
  -- the species pinned to the habitats are remembered from one session on this zoo to the next only (setsync.lua)
  if sWhy ~= "resync" and sWhy ~= "handoff" and sWhy ~= "rebase" then MPZ.tPins = nil end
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
  MPZ.PartSet, MPZ.tPrevLeft, MPZ.tOpen = nil, nil, nil   -- (tOpen: the last preview of that zoo; it was let go of after the load only)
  -- The other modules of the session, and the functions the game's own objects call: they hold the interfaces and the tables of that zoo, and
  -- stayed until the next session took their place, a split second after the load, where a guest's game stopped five times on 26/12/2026.
  for _, k in global.ipairs({ "AnimalSync", "Career", "FenceSync", "GameSync", "HealthSync", "RatingSync", "SetSync", "SkySync", "Gene", "Exhibit", "StaffSync", "TourSync", "ZoneSync", "SessionState", "CoopFlush", "CoopSer", "CoopIds" }) do MPZ[k] = nil end
  MPZ.tTwin, MPZ.tReal, MPZ.tExTwin, MPZ.tExKnown = nil, nil, nil, nil   -- (the next zoo has the host's own animals)
  if MPZ.Drift then MPZ.Drift = { tExAsk = MPZ.Drift.tExAsk, tOutAsk = MPZ.Drift.tOutAsk, tAsk = MPZ.Drift.tAsk, nAsked = MPZ.Drift.nAsked, tSaid = MPZ.Drift.tSaid } end
  if MPZ.SimSync then MPZ.SimSync = { nSlow = MPZ.SimSync.nSlow } end
  if MPZ.Anim then MPZ.Anim = { nGen = MPZ.Anim.nGen, sFishMode = MPZ.Anim.sFishMode, bFish = MPZ.Anim.bFish } end
  for _, t in global.pairs({ MPZ.tCoopCb or {}, MPZ.tPartCb or {} }) do for k in global.pairs(t) do t[k] = nil end end
  if M.tStopped and now() - M.tStopped > 1 then MPZ.tTasks = {} end   -- (all ended by then: they end at their next frame)
  global.collectgarbage() global.collectgarbage()   -- (twice: what a destroyed object held goes with the second)
  return true
end
-- The tasks of a session end at their next frame and hold its objects until then. When the zoo is left in the very frame that
-- stopped the session, it is done again three frames later, if that zoo is still there. And again every ten frames until it is gone: what the
-- game's own tools let go of meanwhile was destroyed in the next zoo otherwise.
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
  if (d.n or 0) < 60 then M.tDrop = { nTick = (MPZ.nTicks or 0) + 10, sZoo = d.sZoo, n = (d.n or 0) + 1 } end
  return (pcall(M.DropWorld))
end
local function startSession()
  MPZ.sCoopPeer = M.sRole == "guest" and M.sPeer or nil
  local ok, r = pcall(global.dofile, MPZ.sBase .. "session.lua")
  L("session start -> " .. tostring(ok) .. " " .. tostring(r))
  MPZ.bSession = ok
  return ok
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
M.WatchArrivals = function()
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
          MPZ.Link.bKept = true   -- (told again once the way is free)
          if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "VOS ANIMAUX N'ONT PAS ÉTÉ ENVOYÉS : c'est le tour de " .. sWho .. ". Ils sont en sécurité dans le hub (stockage des animaux) ; un message vous dira quand les envoyer.",
            "YOUR ANIMALS WERE NOT SENT: it is " .. sWho .. "'s turn. They are safe in the hub, in Animal Storage; a message will tell you when to send them.", true) end
          return
        end
        if MPZ.Link and MPZ.Link.nLack then
          MPZ.log("LINK animals kept in the hub: this zoo lacks animals of the host's")
          MPZ.Link.bKept, MPZ.Link.bWantZoo = true, true
          if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "VOS ANIMAUX N'ONT PAS ÉTÉ ENVOYÉS : il manque à votre zoo des animaux de l'hôte, il sera chargé une fois à votre retour. Ils sont en sécurité dans le hub (stockage des animaux) ; un message vous dira quand les envoyer.",
            "YOUR ANIMALS WERE NOT SENT: your zoo lacks some of the host's animals, so it is brought up to date first, with one load when you go back. They are safe in the hub, in Animal Storage; a message will tell you when to send them.", true) end
          return
        end
        MPZ.bArrivals = true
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
-- connections and Steam's tunnel stayed open. Everything is stopped before the game begins to close.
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
-- who this player is, the same after a new connection: the Steam account, or a number made for this run of the game
local function myUid()
  local ok, s = pcall(function() return MPZ.Lobby.SteamId() end)
  if ok and global.type(s) == "string" and #s > 5 then return s end
  MPZ.sUid = MPZ.sUid or (tostring({}):gsub("%W", "") .. string.format("%d", global.math.floor(now() * 1000)))
  return MPZ.sUid
end
local function myNameSent() local ok, s = pcall(function() return MPZ.Lobby.Name() end) return ok and tostring(s or ""):gsub("[|~;%c]", " "):sub(1, 24) or "" end
-- host: how a guest is doing. l: loading the zoo (or waiting for it), s: nothing was heard from it for 12 s (it says something every 5 s), p: plays
M.Status = function(k)
  local p = M.tPeers[k]
  if not p or not p.bHello then return "s" end
  if p.bBusy or M.Loading(k) or M.tWait and M.tWait[k] or (M.tNeed[k] and M.tNeed[k] <= now()) then return "l" end
  if p.tHeard and now() - p.tHeard > 12 then return "s" end
  return "p"
end
local function pass(s) return (tostring(s or ""):gsub("[|%c]", "_")) end   -- the password as it travels: one field of a frame

---------------------------------------------------------------- full synchronisation, host side
-- While the guests load the host's zoo, the game is paused for everyone (the host's pause goes to the guests as SPEED); it
-- goes on, at the speed it had, once the last one is ready. A guest never holds the others up: one that crashes or loses
-- its connection is no longer waited for, one that takes longer than nWaitMax seconds is let go (it can come back), and the
-- host can stop waiting at any time (M.StopWaiting).
M.nWaitAlone = 420   -- (when nobody is paused for it)
M.nWaitMax = 180
M.nToolMax = 60    -- how long a load waits for a tool that does not close (for a preview that is still shown it waits as long as it takes)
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
-- what the guests that keep their zoo did while the host's was being saved: done now that the save is over
M.LaterNow = function()
  local t = M.tLater
  M.tLater = {}
  if t and MPZ.Coop and MPZ.Coop.tInject then for _, e in global.ipairs(t) do MPZ.Coop.tInject[#MPZ.Coop.tInject + 1] = e end end
end
local function syncOver(sWhy)
  M.LaterNow()
  M.tTargets, M.bPartial = nil, false
  M.bPlayed = true
  M.bOwed = nil
  M.tWait = nil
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
  local t = {}
  for k in global.pairs(M.tWait or {}) do t[#t + 1] = k end
  for _, k in global.ipairs(t) do if M.tPeers[k] then M.PeerLost(k) elseif M.tWait then M.tWait[k] = nil end end   -- (whatever the library said of it)
  if M.tWait and global.next(M.tWait) == nil then syncOver("no guest left to wait for") end
  return n
end
-- The zoo goes to one guest only (it just joined, it asked for it, its zoo differs) while the others keep theirs: they wait, paused,
-- and load nothing. Before 0.5.7 everybody loaded the zoo again each time anybody needed it. What the host's session knows of the
-- others stays; what it knew of that guest is forgotten (Coop.Rejoin), and the names given in this session are told to it.
M.tNeed = {}       -- slot -> when to send it the zoo
M.tFails = {}      -- slot -> loads that failed in a row
M.tNeedLast = {}   -- slot -> last time it was sent
M.tDiffer = {}     -- slot -> when its zoo was found different
M.tAsked = {}      -- (a guest: the same, for its own)
M.Need = function(k, nDelay)
  if M.sRole ~= "host" or not k then return end
  local t = now() + (nDelay or 0)
  M.tNeed[k] = M.tNeed[k] and global.math.min(M.tNeed[k], t) or t
end
-- a load that did not work: tried again twice, then the player is told
local function failed(k)
  M.tFails[k] = (M.tFails[k] or 0) + 1
  if M.tFails[k] <= 2 then M.Need(k, 10) L("guest " .. k .. " did not get the zoo: sent again in 10 s") return end
  L("guest " .. k .. " did not get the zoo " .. M.tFails[k] .. " times: not sent again by itself")
  local sName = MPZ.Lobby and MPZ.Lobby.tPeers and MPZ.Lobby.tPeers[k] and MPZ.Lobby.tPeers[k].sName or ("#" .. k)
  if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, sName .. " n'arrive pas à charger le zoo : cette personne devrait redémarrer son jeu.", sName .. " cannot load the zoo: that player should restart the game.") end
end
-- The zoo of guest k is no longer the host's (coop.lua): sent to it alone 20 s later, at most every 2 minutes. A guest that learns it
-- itself asks for the host's zoo: what it did and the host could not do is lost, instead of everybody loading twice for it.
M.Differs = function(k, sWhy)
  if M.sRole == "host" then
    if not M.tPeers[k] or M.Loading(k) or M.tNeed[k] then return end
    if not MPZ.bAutoLoad then
      L("guest " .. k .. " is told that its zoo differs: " .. tostring(sWhy))
      sendTo(k, "RESYNC|OFFER|" .. tostring(sWhy):gsub("[|%c]", " "):sub(1, 120)) return
    end
    -- a difference that comes back whatever is loaded: no more than 5 loads in half an hour for it
    local t = {}
    for _, x in global.ipairs(M.tDiffer[k] or {}) do if now() - x < 1800 then t[#t + 1] = x end end
    M.tDiffer[k] = t
    if #t >= 5 then L("guest " .. k .. " is NOT sent the zoo again, 5 times in half an hour already: " .. tostring(sWhy)) return end
    t[#t + 1] = now()
    L("guest " .. k .. " gets the zoo again: " .. tostring(sWhy))
    M.Need(k, global.math.max(20, (M.tNeedLast[k] or -999) + 120 - now()))
  elseif M.sRole == "guest" and not MPZ.bAutoLoad then if M.sState == "idle" then M.Offer(sWhy) end
  elseif M.sRole == "guest" and not M.tAskAt and M.sState == "idle" then
    local t = {}
    for _, x in global.ipairs(M.tAsked) do if now() - x < 1800 then t[#t + 1] = x end end
    M.tAsked = t
    if #t >= 5 then L("NOT ASKED, 5 times in half an hour already: " .. tostring(sWhy)) return end
    t[#t + 1] = now()
    L("this zoo is not the host's any more: " .. tostring(sWhy))
    M.tAskAt = global.math.max(now() + 20, (M.tLastAsk or -999) + 120)
    if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Votre dernière action n'a pas pu être faite chez l'hôte : son zoo va être rechargé dans votre jeu.",
      "Your last action could not be done in the host's zoo: your game will load the host's zoo again.", true) end
  end
end
-- host: is the zoo on its way to guest k, or being loaded by it?
M.Loading = function(k) return M.tTargets ~= nil and M.tTargets[k] == true and (M.tWait == nil or M.tWait[k] == true) end
local function takeNeeded()   -- the guests whose turn has come; nil: none
  local r, t = nil, now()
  for k, at in global.pairs(M.tNeed) do
    if not (M.tPeers[k] and M.tPeers[k].bHello) then M.tNeed[k] = nil
    elseif t >= at and not (M.tHubs and M.tHubs[k] and t - M.tHubs[k] < 1800) then r = r or {} r[k] = true end   -- (never loaded behind the hub)
  end
  return r
end
-- somebody who has no zoo yet does not wait for the animals on their way: what is there now comes at once, and the zoo with the new animals after
-- (first evening of play: a player who joined meanwhile saw nothing happen for a minute, left, and began to wait again). Not while this
-- player is asked where the animals go: the save would put that away.
local function joining()
  if M.Placing() then return nil end
  local r = takeNeeded()
  for k in global.pairs(r or {}) do if not M.tPeers[k].bJoins then r[k] = nil end end
  return r and global.next(r) and r or nil
end
-- What a guest did in the moment before it heard of the new zoo came too late for that zoo and was refused, and its own game lost it with the
-- load (a guest's last strokes of the brush, 26/12/2026). The guests that are about to load stop first and say so; the zoo is saved then. One
-- that does not answer is waited for four seconds. True: still waiting.
M.Halting = function(tOnly, t)
  if not (M.bPlayed and MPZ.Coop and MPZ.Coop.Rejoin) or M.nSyncExclude or MPZ.bNoHalt then M.tHalt = nil return false end
  if not M.tHalt then
    local r, n = {}, 0
    for _, k in global.ipairs(M.Guests()) do
      local p = M.tPeers[k]
      if not p.bBusy and not p.bJoins and (not tOnly or tOnly[k]) then
        r[k] = true n = n + 1
        sendTo(k, "RESYNC|BEGIN|" .. tostring(M.GameMode() or "") .. "|halt")
      end
    end
    M.tHalt = { t = t, k = r }
    return n > 0
  end
  if t - M.tHalt.t > 4 then L("a guest did not say that it stopped: the zoo is saved without waiting any longer") return false end
  for k, b in global.pairs(M.tHalt.k) do if b and M.tPeers[k] then return true end end
  return false
end
local function hostSync(tOnly)
  -- the guests it goes to: every one, but the one whose zoo the host just took (it holds it already)
  local tTo, nMask, nAll = {}, 0, 0
  for _, k in global.ipairs(M.Guests()) do
    if not M.tPeers[k].bBusy then nAll = nAll + 1 end   -- (one that still loads the zoo sent before asks for this one afterwards)
    if not M.tPeers[k].bBusy and k ~= M.nSyncExclude and (not tOnly or tOnly[k]) then tTo[#tTo + 1] = k nMask = nMask | (1 << k) end
  end
  -- Nobody waits for somebody else's load, not even when the only guest, or every guest, loads: with two players each of these loads stopped the
  -- game for both (11 minutes in two hours, evening of 26/12/2026). From scratch, and paused: the start of a game, and a guest's zoo taken by the host.
  if M.nSyncExclude or not (MPZ.bSession and MPZ.Coop and MPZ.Coop.Rejoin) or MPZ.bPauseLoads then tOnly = nil
  elseif not tOnly and M.bPlayed then tOnly = {} for _, k in global.ipairs(tTo) do tOnly[k] = true end end
  M.nSyncExclude = nil
  M.tTargets, M.tLater, M.bPartial = {}, {}, tOnly ~= nil
  for _, k in global.ipairs(tTo) do M.tPeers[k].bJoins = nil M.tTargets[k] = true M.tNeed[k] = nil M.tNeedLast[k] = now() end
  -- A guest that lost its connection and made it again during the save has the same slot and was not told of this zoo: it got a file it did
  -- not expect, and the host waited three minutes for it. It is left out here, and its HELLO asked for the next one.
  local tWho = {}
  for _, k in global.ipairs(tTo) do tWho[k] = M.tPeers[k] end
  local function stillThere()
    local t = {}
    nMask = 0
    for _, k in global.ipairs(tTo) do
      if M.tPeers[k] and M.tPeers[k] == tWho[k] then t[#t + 1] = k nMask = nMask | (1 << k) elseif M.tTargets then M.tTargets[k] = nil end
    end
    tTo = t
  end
  if tOnly then L("synchronisation of " .. #tTo .. " guest(s) out of " .. nAll .. ", the others keep their zoo") end
  M.sState = "saving"
  M.bHostSyncing = true
  -- The others go on playing while one player loads: what they do is kept for it and told once it is there (coop.lua), and its clock catches
  -- up by itself (simsync.lua). Only a zoo that everybody loads stops the game.
  if not tOnly then M.PauseForSync() end
  local function rebase() local k = M.nRebase M.nRebase = nil if k and M.tPeers[k] then sendTo(k, "RESYNC|REBASE") end end
  if #tTo == 0 then rebase() syncOver("no other guest to send the zoo to") return end
  for _, k in global.ipairs(tTo) do sendTo(k, "RESYNC|BEGIN|" .. tostring(M.GameMode() or "")) end   -- the zoo's game mode (Sandbox, Challenge...): the guest's game loads it in the same one
  N.mkdir(MPZ.sGame .. "MPZoo")
  local t0 = now()
  local okS, bOk, sErr = pcall(function() return lsm():SaveParkToFile(sFileVfs) end)   -- yields until the file is written
  local nSize = N.fsize(sFileOs())
  L(string.format("zoo saved -> %s %s %s, %s bytes, %.2f s", tostring(okS), tostring(bOk), tostring(sErr), tostring(nSize), now() - t0))
  stillThere()
  if not okS or nSize <= 0 then send("RESYNC|FAILED|host could not save") rebase() syncOver("the host could not save") for _, k in global.ipairs(tTo) do failed(k) end return end
  -- from here every entity of this zoo has the same id in the file: restart the modules so that they forget their id tables
  local tFences = MPZ.Coop and MPZ.Coop.tFences   -- (this game keeps its zoo: its fences keep their numbers)
  if tOnly then
    for _, k in global.ipairs(tTo) do
      if M.tPeers[k] then local okJ, errJ = pcall(MPZ.Coop.Rejoin, k) if not okJ then L("rejoin error " .. tostring(errJ)) end end
    end
  elseif MPZ.bSession and not MPZ.bNoRebase then
    -- an object in this player's hand was begun in the session that ends: put down in the new one, it was never told to anybody
    pcall(function() if api.undo.IsPreviewingChangeList() then global.require("Editors.Shared.BaseEditMode").SetNewMode("Select") end end)
    M.StopSession("resync") startSession()
    if MPZ.Coop and tFences then MPZ.Coop.tFences = tFences end
  end
  if MPZ.Coop and MPZ.Coop.SendFences then for _, k in global.ipairs(tTo) do if M.tPeers[k] then pcall(MPZ.Coop.SendFences, k) end end end
  M.LaterNow()
  rebase()
  if #tTo == 0 then syncOver("nobody left to send it to") return end
  M.sState = "sending"
  local n = N.file_send(sFileOs(), nMask)
  if n < 0 then L("file_send failed") send("RESYNC|FAILED|host could not send") syncOver("the host could not send") for _, k in global.ipairs(tTo) do failed(k) end return end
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
M.Resync = function()
  if M.sRole == "host" then M.bWantSync = true return "queued"
  elseif M.sRole == "guest" then return "asked " .. tostring(send("RESYNC|ASK|the player clicked")) end
  return "no link"
end
-- A difference between two zoos is no reason to take a player out of the game for forty seconds, and a load during play could end on the
-- desktop (six times in an evening for one guest, 26/12/2026): that player is told, and loads when it suits them. MPZ.bAutoLoad = true: at once, as before.
M.Offer = function(sWhy)
  L("this zoo is not quite the host's any more, told and not loaded: " .. tostring(sWhy))
  if M.tOffered and now() - M.tOffered < 600 then return end
  M.tOffered = now()
  if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Votre zoo n'est plus tout à fait celui de l'hôte. Pour le remettre à jour, cliquez sur Resynchroniser dans le panneau MPZoo quand cela vous arrange (un chargement).",
    "Your zoo is no longer quite the same as the host's. To bring it up to date, click Resynchronise in the MPZoo panel when it suits you (one load).", true) end
end
M.Auto = function(sWhy)   -- the guest's comparisons (driftsync.lua)
  if not MPZ.bAutoLoad then M.Offer(sWhy) return end
  send("RESYNC|ASK|" .. tostring(sWhy):gsub("[|%c]", " "):sub(1, 120))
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
  M.bRebaseLate = nil
  -- Animals this player was just bringing from the hub go with the zoo that is replaced; the game keeps them in Animal Storage. The share that was
  -- to follow made the host load a zoo without any new animal, and pay the difference between the money of the two zoos (26/12/2026).
  if (MPZ.bArrivals or M.tArrivalWait or M.bHandoffPending or M.sHandoff) and MPZ.Lobby and MPZ.Lobby.Announce then
    L("animals were on their way from the hub: not shared, this zoo is replaced")
    if M.bUp then send("HANDOFF|DROP") end
    pcall(MPZ.Lobby.Announce, "Le zoo de l'hôte arrive avant vos nouveaux animaux : cherchez-les dans le stockage du hub et renvoyez-les.",
      "The host's zoo came before your new animals: look for them in the hub's Animal Storage and send them again.", true)
  end
  MPZ.bArrivals, M.nCashAtHub, M.nCcAtHub, M.nHubSpent, M.nHubSpentCc = false, nil, nil, nil, nil
  M.tShareAt, M.bHandoffPending, M.sHandoff, M.tHandoffRetry, M.tArrivalWait = nil, false, nil, nil, nil   -- this zoo is about to be replaced
  M.tAskAt = nil
  M.nLoadTries = nil
  M.bHold = true
  M.tBuf = {}
  M.sState = "receiving"
  M.tLoadAt = nil
  M.StopSession("resync")
end
local function guestLoad()
  local nGot = M.nLoadTries and M.nFileSize or N.file_done()   -- (checked already when the load is asked again)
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
  -- The game is still loading something else (this player's own zoo, or the zoo sent just before): asked again until it is done. It used
  -- to be given up at once, and that player went on alone in a zoo nobody updated.
  if ok and a ~= true and tostring(b):find("Pending") and (M.nLoadTries or 0) < 40 then
    M.nLoadTries = (M.nLoadTries or 0) + 1
    M.sState = "receiving"
    M.tLoadAt, M.tClosedAt = now() + 3, nil
    return
  end
  M.nLoadTries = nil
  if not ok or a ~= true then send("RESYNC|FAILED|guest could not load: " .. tostring(ok and b or a)) M.sState = "idle" M.bHold = false return end
end
-- the host's guest in slot k answered the synchronisation (DONE, FAILED, or left): the game goes on once every guest did
local function syncAnswered(k)
  if not M.tWait or not M.tWait[k] then return end
  M.tWait[k] = nil
  local h0 = M.bPartial and not M.tSpeedBefore and M.tPeers[k] and mainHud()
  if h0 then sendTo(k, "SPEED|" .. (h0.bPaused and "1" or "0") .. "|" .. tostring(h0.nTimeScaleIndex)) end   -- the game went on: at the host's speed there too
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
      if MPZ.Lobby and MPZ.Lobby.OnRefused then pcall(MPZ.Lobby.OnRefused, a[5], sWhy:find("^version") and "version" or sWhy:find("password") and "password" or "full", a[2]) end
    end
    if a[2] ~= tostring(MPZ.sVersion) then refuse("version " .. tostring(MPZ.sVersion) .. " here, " .. tostring(a[2]) .. " there", "version mismatch: " .. tostring(a[2])) return end
    if (a[3] or "") ~= pass(M.sPassword) then refuse("wrong password", "a guest gave a wrong password") return end
    if MPZ.Lobby and MPZ.Lobby.Full and MPZ.Lobby.Full() then refuse("full", "a guest found the game full") return end
    M.tPeers[k] = M.tPeers[k] or {}
    -- The same player on a new connection, while the old one is not known to be dead yet: it stood twice in the list, and what was sent to
    -- the dead one was lost or held the host's game up. The old one goes.
    local sUid, sName = a[6] or "", a[5] or ""
    for j, p in global.pairs(M.tPeers) do
      if j ~= k and p.bHello and (sUid ~= "" and p.sUid == sUid or sName ~= "" and p.sName == sName and p.tHeard and now() - p.tHeard > 6) then
        L("peer " .. j .. " is the same player as " .. k .. ": the old connection is closed")
        M.tWhy[j] = "again"
        pcall(N.drop, j)
        M.PeerLost(j)
        break
      end
    end
    M.tPeers[k].sUid, M.tPeers[k].sName, M.tPeers[k].tHeard = sUid, sName, now()
    M.tPeers[k].bBusy = a[7] == "1"   -- (it is still loading the zoo sent before it lost the connection)
    M.tPeers[k].bHello = true
    if M.tToldBring then M.tToldBring[k] = "?" end   -- whatever it knew before
    N.admit(k, 1)
    updateUp()
    -- the size of the game's executable stands for the game's version: a zoo saved by one version may not load in another
    local sMine = tostring(N.fsize(MPZ.sGame .. "PlanetZoo2.exe"))
    if a[4] and a[4] ~= sMine then L("game versions differ: executable of " .. sMine .. " bytes here, " .. tostring(a[4]) .. " bytes for guest " .. k)
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Attention : un joueur n'a pas la même version de Planet Zoo 2 que l'hôte. Mettez tous le jeu à jour, sinon le zoo peut ne pas se charger.", "Careful: a player does not have the host's version of Planet Zoo 2. Update the game everywhere, or the zoo may not load.") end
    end
    if MPZ.Lobby and MPZ.Lobby.OnPeer then pcall(MPZ.Lobby.OnPeer, k, true, sName) end
    M.tFails[k], M.tNeedLast[k] = nil, nil
    -- A game that is still loading refuses another zoo, and one that was told to begin again in the middle of a load stopped (a host's log of
    -- 25/12/2026: twice the player who came back while the other guest was loading, silent for good a minute later). It asks once it is done.
    M.tPeers[k].bJoins = true   -- (it has no zoo at all yet)
    if M.tHubs and M.tHubs[0] then sendTo(k, "LOBBY|AWAY|1") end   -- (why it waits: the zoo comes once the host is back in it)
    if M.tPeers[k].bBusy then L("guest " .. k .. " still loads the zoo sent before: it gets the new one after") else M.Need(k) end
  elseif c == "KA" then return
  elseif c == "LOBBY" or c == "CHAT" then
    if c == "LOBBY" and a[2] == "AWAY" and M.sRole == "guest" then M.away(k, a[3] == "1") end
    if MPZ.Lobby and MPZ.Lobby.OnFrame then local ok, err = pcall(MPZ.Lobby.OnFrame, a, k) if not ok then L("lobby frame error " .. tostring(err)) end end
  elseif c == "BYE" then L("recv " .. s) M.sLastError = a[2] if M.sRole == "host" then M.tWhy[k] = a[2] end
  elseif c == "RESYNC" then
    L("recv " .. s)
    if a[2] == "BEGIN" and M.sRole == "guest" and M.sState == "loading" then
      -- never in the middle of a load: this one is finished first, then the zoo is asked for again
      L("a zoo is announced while another one is being loaded: asked for afterwards")
      M.bStale = true
    elseif a[2] == "BEGIN" and M.sRole == "guest" then
      M.sHostMode = (a[3] or ""):match("^%a+$")
      guestBegin()
      M.tHaltAt = a[4] == "halt" and now() or nil   -- (the host waits for this answer before it saves its zoo: all this player did before it is in it)
      if M.tHaltAt then send("RESYNC|STOPPED") end
    elseif a[2] == "STOPPED" and M.sRole == "host" then if M.tHalt and M.tHalt.k[k] then M.tHalt.k[k] = false end
    elseif a[2] == "OFFER" and M.sRole == "guest" then if M.sState == "idle" then M.Offer(a[3]) end
    elseif a[2] == "ASK" and M.sRole == "host" then
      L("guest " .. k .. " asks for the zoo: " .. tostring(a[3] or "no reason given"))
      if p then p.bBusy = nil end
      -- asked while the zoo is already on its way to it: that one is the answer (it made everybody load twice in a row)
      if M.Loading(k) then L("guest " .. k .. " is being sent the zoo already") else M.Need(k) end
    elseif a[2] == "DONE" and M.sRole == "host" then
      M.tLastDone = now()
      -- (what it wanted to share was in the zoo it just left: the host kept every zoo back for five minutes waiting for it)
      if M.tPlacing then M.tPlacing[k] = nil end
      M.tFails[k] = nil syncAnswered(k)
    elseif a[2] == "FAILED" and M.sRole == "host" then
      M.sLastError = a[3]
      if p then p.bBusy = nil end
      syncAnswered(k)
      failed(k)
    elseif a[2] == "FAILED" then M.sState = "idle" M.bHold = false M.sLastError = a[3]
    elseif a[2] == "REBASE" and M.sRole == "guest" and M.bInHub then
      -- (a session never starts on a zoo in the background: this player went back to the hub before the answer came, and its game stopped the
      -- moment it was back in the zoo, ten minutes later, 26/12/2026)
      L("the host took this zoo: the session starts again once this player is back from the hub")
      M.bRebaseLate = true
    elseif a[2] == "REBASE" and M.sRole == "guest" then
      -- the host took this game's zoo: same ids everywhere now, the session starts again to forget its tables
      L("the host took this zoo: the session starts again")
      local tFences = MPZ.Coop and MPZ.Coop.tFences
      M.StopSession("rebase") startSession() M.sHandoff = nil
      if MPZ.Coop and tFences then MPZ.Coop.tFences = tFences end
    end
  elseif c == "FILE" then
    L("recv " .. s)
    if a[2] == "BEGIN" and M.sRole == "guest" and M.sState ~= "receiving" then L("not received: this game did not begin")
    elseif a[2] == "BEGIN" then
      M.nFileSize = tonumber(a[3])
      N.mkdir(MPZ.sGame .. "MPZoo")
      L("receiving into " .. sFileOs() .. " -> " .. tostring(N.file_recv(sFileOs())))
    elseif a[2] == "END" and M.sState == "receiving" then M.tLoadAt, M.tClosedAt = now() + 0.5, nil   -- (see M.Tick: the open tool gets time to close)
    elseif a[2] == "END" and M.sState == "handoff" and M.sRole == "host" then M.HandoffLoad(a) end
  elseif c == "REPORT" then
    if MPZ.Report and MPZ.Report.OnFrame then local ok, err = pcall(MPZ.Report.OnFrame, a, k) if not ok then L("report frame error " .. tostring(err)) end end
  elseif c == "HANDOFF" then L("recv " .. s .. " from " .. k) M.OnHandoff(a, k)
  elseif M.bHubHold and (c == "OK" or c == "REFUSED" or c == "ERROR") then M.tBuf[#M.tBuf + 1] = { s = s, k = k }   -- answers to this game's actions: kept too
  elseif M.bHubHold and (c == "DRIFT" or c == "DRIFTA" or c == "STAFFA" or c == "PARTSA" or c == "TWINA" or c == "GENEA" or c == "WHERE" or c == "WHEREA" or c == "SAMEQ" or c == "PONG" or tStream[c]) then return   -- comparisons and streams of meanwhile: out of date
  elseif tStream[c] then return   -- streams and answers of the old session: nothing to keep
  elseif M.bHold and (c == "DRIFT" or c == "DRIFTA" or c == "DRIFTQ" or c == "STAFFQ" or c == "STAFFA" or c == "PARTSQ" or c == "PARTSA" or c == "TWINQ" or c == "TWINA" or c == "GENEQ" or c == "GENEA" or c == "NEWB" or c == "WHERE" or c == "WHEREQ" or c == "WHEREA" or c == "SAMEQ") then return   -- comparisons of the zoo that is being replaced: never replayed on the new one
  elseif M.bHold then M.tBuf[#M.tBuf + 1] = { s = s, k = k }   -- an action made meanwhile: replayed afterwards, in order
  end
end
M.OnFrame = onFrame

---------------------------------------------------------------- back from the hub, and animals brought back
local function announce(sFr, sEn) if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, sFr, sEn) end end
-- who is in the hub, or was until a moment ago: that game answers nothing meanwhile, which means nothing (it was sent the whole zoo, in the hub,
-- after thirty seconds without an answer)
M.away = function(k, b)
  M.tAway = M.tAway or {}
  M.tAway[k] = b and "hub" or M.tAway[k] and now() + 150 or nil
end
M.Away = function(k) local x = M.tAway and M.tAway[k] return x == "hub" or x ~= nil and now() < x end
M.BackFromHub = function()
  if M.bRebaseLate then
    M.bRebaseLate = nil
    L("the host took this zoo: the session starts again")
    local tFences = MPZ.Coop and MPZ.Coop.tFences
    M.StopSession("rebase") startSession() M.sHandoff = nil
    if MPZ.Coop and tFences then MPZ.Coop.tFences = tFences end
  end
  M.bBackFromHub = false
  M.tBackAt = now()
  local bArr = MPZ.bArrivals
  MPZ.bArrivals = false
  if bArr and M.sRole == "guest" then   -- what this player spent in the hub, before the host's money comes back over it
    local okC, c, cc = pcall(function() return M.tMoney:GetCash(), M.tMoney:GetConservationCredits() end)
    M.nHubSpent = (okC and M.nCashAtHub and c) and (c - M.nCashAtHub) or 0
    M.nHubSpentCc = (okC and M.nCcAtHub and cc) and (cc - M.nCcAtHub) or 0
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
  if bArr and (M.sRole == "guest" or #M.Guests() > 0) then
    M.tArrivalWait = { t0 = now() }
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
M.Placing = function() return placingGuids() ~= nil end
-- every living habitat animal of this zoo, by GUID; nil when the game does not tell (never taken for "no animal")
local function aliveGuids()
  if M.InHub() then return nil end   -- (the hub is another world, without any animal: a guest was told that its zoo lacked all of them, and could send none)
  local ok, t = pcall(function()
    local W, r, n = api.world.GetWorldAPIs(), {}, 0
    for _, id in global.pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat)) do
      if W.animals:IsAlive(id) then local g = tostring(W.animals:EntityIDToAnimalGUID(id)) if g ~= "" and g ~= "nil" then r[g] = true n = n + 1 end end
    end
    return { r, n }
  end)
  if ok and t then return t[1], t[2] end
  L("the animals could not be listed: " .. tostring(t))
  return nil
end
-- how many habitat animals are in a transport box or on their way: a zoo saved now, and loaded in another game, comes without them (a
-- host's log of 26/12/2026: five animals sent off to a habitat, one left once the zoo was shared)
local function onTheirWay()
  local ok, n = pcall(function()
    local W, n = api.world.GetWorldAPIs(), 0
    for _, id in global.pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat)) do
      local okT, t = pcall(W.animals.GetAnimalTransportData, W.animals, id)
      if W.animals:IsAlive(id) and (W.animals:IsAnimalBoxed(id) == true or okT and global.type(t) == "table" and t.bHasTransportJob == true) then n = n + 1 end
    end
    return n
  end)
  return ok and n or 0
end
M.OnTheirWay = onTheirWay
-- how many animals of the first list are not in the second one
local function lacking(tA, tB) local n, s = 0, nil for g in global.pairs(tA) do if not tB[g] then n = n + 1 s = s or g end end return n, s end
-- the GUIDs of every animal in a habitat or an exhibit (only functions the game calls on these objects)
local function placedGuids()
  local set = {}
  pcall(function()
    local W = api.world.GetWorldAPIs()
    for _, h in global.ipairs(W.habitat:GetHabitats() or {}) do
      for _, e in global.ipairs(W.habitat:GetAnimalsInHabitat(h) or {}) do
        -- one still in its transport box counts in its habitat already: the zoo went to the others with the animal on its way
        local okB, bBox = pcall(W.animals.IsAnimalBoxed, W.animals, e)
        local okG, g = pcall(W.animals.EntityIDToAnimalGUID, W.animals, e)
        if okG and g and not (okB and bBox == true) then set[tostring(g)] = true end
      end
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
-- the animals this player sent to a habitat, until they are in it. The game makes them one after another as they leave the trade centre: they are
-- in none of its lists before that, and a zoo was shared with five animals still to come (a guest's log of 26/12/2026)
M.Took = function(g, b)
  M.tTook = M.tTook or {}
  M.tTook[g] = b and now() or nil
  if not b and M.tArrivalWait and M.tArrivalWait.tGuids then
    local t = M.tArrivalWait.tGuids
    for i = #t, 1, -1 do if t[i] == g then global.table.remove(t, i) end end
  end
end
M.GiveDone = function() send("HANDOFF|DROP") end   -- (the others may send theirs)
M.WatchArrivalWait = function()
  local w = M.tArrivalWait
  if not w then return end
  local t = now()
  if not w.tGuids then
    w.tGuids = placingGuids()
    if w.tGuids then
      L("new animals to place: " .. #w.tGuids)
      M.tNew = M.tNew or {}   -- (never taken away as unknown to the host, see driftsync.lua)
      for _, g in global.ipairs(w.tGuids) do M.tNew[g] = true end
    end
  end
  local nWay = onTheirWay()
  if w.nWay ~= nWay then w.nWay = nWay L("animals still in their crate: " .. nWay) end
  local bDone, sWhy = false, nil
  local set, nCome = placedGuids(), 0
  for g, t0 in global.pairs(M.tTook or {}) do
    if set[g] or t - t0 > 1800 then M.tTook[g] = nil else nCome = nCome + 1 M.tNew = M.tNew or {} M.tNew[g] = true end
  end
  if w.nCome ~= nCome then w.nCome = nCome L("animals sent to a habitat and not in it yet: " .. nCome) end
  if w.tGuids then
    bDone = true
    for _, g in global.ipairs(w.tGuids) do if not set[g] then bDone = false break end end
    sWhy = "the new animals are in their habitat"
  elseif t - w.t0 > 30 then bDone, sWhy = true, "no animal to place was shown" end
  -- (also those of an earlier trip to the hub, which the list above does not hold)
  if bDone and (nWay > 0 or nCome > 0) then
    bDone = false
    if not w.bSaid and t - w.t0 > 60 then w.bSaid = true
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Des animaux sont encore dans leur caisse : votre zoo sera partagé quand ils seront dans leur enclos.", "Some animals are still in their crate: your zoo is shared once they are in their habitat.", true) end
    end
  end
  if not bDone and nWay == 0 and nCome == 0 and t - w.t0 > 600 or t - w.t0 > 1800 then bDone, sWhy = true, "waited long enough" end
  if not bDone and M.sRole == "guest" and M.bUp and t - (w.tSaid or w.t0) > 120 then w.tSaid = t send("HANDOFF|PLACING") end   -- (still at it: the host goes on waiting)
  if not bDone then return end
  M.tArrivalWait = nil
  L("new animals: the zoo goes to the others (" .. sWhy .. ")")
  if M.sRole == "host" and not MPZ.bLoadForAnimals then
    -- (nobody loads for them: each guest is told that they are there, and loads when it wants to, driftsync.lua)
    L("the others are told about them, they load the zoo when they want to")
  elseif M.sRole == "host" then
    announce("L'hôte a fait venir des animaux du hub : tout le monde reçoit son zoo à jour.", "The host brought animals from the hub: everybody gets its zoo up to date.")
    M.nBroughtBy = 0 M.bOwed = true
    M.bWantSync = true
  elseif M.sHostMode == "ScenarioCareer" then
    -- a career's story is the host's: its zoo is never replaced by a guest's (cash and medals would be lost or given twice)
    announce("En carrière, seul l'hôte peut faire venir des animaux du hub : ceux-ci ne seront pas gardés.", "In a career, only the host can bring animals from the hub: these will not be kept.")
  elseif MPZ.Drift and MPZ.Drift.Give and MPZ.Drift.Give(M.tNew, set, M.nHubSpent, M.nHubSpentCc) then
    M.nHubSpent, M.nHubSpentCc, M.tBefore = nil, nil, nil   -- (the host makes one like each of them: nobody loads, driftsync.lua)
  else
    M.bHandoffPending = true   -- once the others' actions of meanwhile are applied (Tick)
  end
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
-- The habitat each animal belongs to, by the key every game gives it ("guid=key;..."): told with a zoo that is handed over, so that an
-- animal found in another habitat after the load is sent to its own.
local function homes()
  local ok, s = pcall(function()
    local W, r = api.world.GetWorldAPIs(), {}
    for g in global.pairs(aliveGuids() or {}) do
      local e = W.animals:AnimalGUIDToEntityID(g)
      local h = e and W.animals:GetAssignedHabitatEntityID(e)
      local sKey = h and MPZ.SetSync and MPZ.SetSync.Key and MPZ.SetSync.Key(h)
      if sKey then r[#r + 1] = g .. "=" .. sKey end
    end
    return table.concat(r, ";")
  end)
  return ok and s or ""
end
M.Homes = homes
local function homesRight(sWanted)
  local tNow = {}
  for g, sKey in homes():gmatch("([^=;]+)=([^;]+)") do tNow[g] = sKey end
  for g, sKey in (sWanted or ""):gmatch("([^=;]+)=([^;]+)") do
    if tNow[g] and tNow[g] ~= sKey then
      local ok, r = pcall(function()
        local A = api.world.GetWorldAPIs().animals
        local e, h = A:AnimalGUIDToEntityID(g), MPZ.SetSync.Find(sKey)
        if not e or not h then return "habitat not found" end
        local bCan, nType = A:CanTransportToEntity(false, h)
        if not bCan then return "cannot be moved there" end
        A:ClaimBoxing(e)
        return A:AttemptRequestToTransportAnimalToTarget(e, h, nType)   -- (sent to the others too, as any move)
      end)
      L("animal " .. g .. " is in habitat " .. tNow[g] .. " after the load, it was in " .. sKey .. ": moved -> " .. tostring(ok) .. " " .. tostring(r))
    end
  end
end
M.HomesRight = homesRight
local function handoffSend()
  M.sHandoff = "sending"
  MPZ.bNoSimApply = true   -- the host's money must not come over this player's purchases before the save
  pcall(function()
    local m = M.tMoney
    if (M.nHubSpent or 0) ~= 0 then m:SetCash(m:GetCash() + M.nHubSpent) end
    if (M.nHubSpentCc or 0) ~= 0 then m:SetConservationCredits(m:GetConservationCredits() + M.nHubSpentCc) end
  end)
  M.nHubSpent, M.nHubSpentCc = nil, nil
  local sHomes = homes()
  L("habitats of the animals handed over: " .. sHomes:sub(1, 1500))
  send("HANDOFF|HOMES|" .. sHomes, "HANDOFF|HOMES")
  -- (the weather of the host is imposed on this game: not kept in the zoo it sends, or it would stay for ever)
  pcall(function()
    local h = api.world.GetScript(api.world.GetActive()):GetHUD()
    if MPZ.SimSync and MPZ.SimSync.nWeather and h.sSelectedWeather == "shuffle" then api.world.GetWorldAPIs().weather:ClearWeatherOverride() MPZ.SimSync.nWeather = nil end
  end)
  N.mkdir(MPZ.sGame .. "MPZoo")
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
-- Host: before its zoo is replaced by a guest's, a copy is kept (the last three stay on the disk), and its animals are listed. A zoo that
-- lacks one of them is never taken; one that turns out to lack some once loaded is taken back, from the copy.
local function handoffAccept()
  local k = M.nHandoffFrom
  MPZ.nKeep = (MPZ.nKeep or 0) % 3 + 1
  local sFile = "/run/MPZoo/before_" .. MPZ.nKeep .. ".bin"
  N.mkdir(MPZ.sGame .. "MPZoo")
  local okS, bOk, sErr = pcall(function() return lsm():SaveParkToFile(sFile) end)
  L("copy of this zoo kept before it is replaced: " .. sFile .. " -> " .. tostring(okS) .. " " .. tostring(bOk) .. " " .. tostring(sErr))
  if M.sState ~= "handoff" or M.nHandoffFrom ~= k then return end
  if not okS or bOk == false then M.HandoffAbort("no copy of the host's zoo could be kept") return end
  M.tKeep = { sFile = sFile, tAnimals = aliveGuids() }
  local sName = MPZ.Lobby and MPZ.Lobby.tPeers and MPZ.Lobby.tPeers[k] and MPZ.Lobby.tPeers[k].sName or ("#" .. k)
  announce(sName .. " a fait venir des animaux du hub : son zoo devient le zoo commun, chargement…", sName .. " brought animals from the hub: its zoo becomes the shared one, loading…")
  sendTo(k, "HANDOFF|GO")
end
-- how many of this zoo's animals a guest's list ("guid,guid...", "?": not known) does not have
local function lackingIn(s)
  local tMine = s and s ~= "?" and s ~= "" and aliveGuids()
  if not tMine then return 0 end
  local tHis = {}
  for g in s:gmatch("[^,]+") do tHis[g] = true end
  return lacking(tMine, tHis)
end
-- what the guest's question carries: the animals of its zoo ("?": not known)
local function askText() local t = aliveGuids() if not t then return "HANDOFF|ASK|?" end local r = {} for g in global.pairs(t) do r[#r + 1] = g end return "HANDOFF|ASK|" .. table.concat(r, ",") end
M.OnHandoff = function(a, k)
  local c = a[2]
  if M.sRole == "host" then
    if c == "HUB" then   -- a guest went to the hub (1) or left it (0): the first one there may send animals, the others are told before they buy
      M.tHubs = M.tHubs or {}
      M.tHubs[k] = a[3] == "1" and (M.tHubs[k] or now()) or nil
      M.away(k, a[3] == "1")
      -- told before it sends anything: its zoo could not be shared as it is
      local n = a[3] == "1" and lackingIn(a[4]) or 0
      if n > 0 then sendTo(k, "HANDOFF|LACK|" .. n) end
    elseif c == "DROP" then if M.tPlacing then M.tPlacing[k] = nil end   -- (the zoo it was given took their place)
    elseif c == "PLACING" then
      local kNow = M.Bringing()
      if kNow == nil or kNow == k then M.tPlacing = { [k] = now() }
      else sendTo(k, "HANDOFF|DENY|" .. M.BringerName(kNow)) end   -- both clicked at the same moment
    elseif c == "ASK" then
      -- another player's animals are on their way to everybody, or this one's: that zoo first. A zoo handed over now would erase them
      local kNow = M.Bringing()
      if kNow ~= nil and kNow ~= k then sendTo(k, "HANDOFF|ABORT|" .. M.BringerName(kNow) .. " was first") return end
      -- (an animal of this zoo in a crate would be lost as well: a moved one, or one that goes to quarantine)
      M.tCrate = onTheirWay() > 0 and (M.tCrate or now()) or nil
      if M.tCrate and now() - M.tCrate < 600 or M.sState ~= "idle" or M.co or M.coH or M.tWait or M.bInHub or not MPZ.bSession or M.bOwed then
        if not M.bOwed then M.tPlacing = { [k] = now() } end   -- it still waits: its turn does not run out meanwhile
        sendTo(k, "HANDOFF|WAIT") return
      end
      -- An animal of this zoo the guest does not have (a birth, a purchase it never received) would be gone for everybody with its zoo.
      local n, sOne = lackingIn(a[3])
      if n > 0 then
        L("guest " .. k .. "'s zoo lacks " .. n .. " animal(s) of this one (" .. tostring(sOne) .. "): not taken")
        if M.tPlacing then M.tPlacing[k] = nil end
        sendTo(k, "HANDOFF|KEEP|" .. n) return
      end
      M.sState = "handoff" M.nHandoffFrom = k M.tHandoffStart = now()
      if M.tPlacing then M.tPlacing[k] = nil end
      M.bHostSyncing = true
      M.PauseForSync()
      M.tKeep = nil
      M.coH = coroutine.create(handoffAccept)
    elseif c == "HOMES" and M.nHandoffFrom == k and M.tKeep then M.tKeep.sHomes = a[3]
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
    elseif c == "LACK" then
      M.nLack = tonumber(a[3])
      L("this zoo lacks " .. tostring(a[3]) .. " animal(s) of the host's: nothing is sent from the hub before it is up to date")
    elseif c == "KEEP" then   -- this zoo lacks animals of the host's: the host's comes here instead
      L("the host keeps its zoo: " .. tostring(a[3]) .. " of its animals are not in this one")
      M.sHandoff, M.tHandoffRetry, M.nHubSpent, M.nHubSpentCc = nil, nil, nil, nil
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Votre zoo n'avait pas tous les animaux de l'hôte : le sien est gardé et vous est envoyé. Cherchez vos nouveaux animaux dans le stockage du hub et renvoyez-les.",
        "Your zoo did not have all of the host's animals: the host's is kept and sent to you. Look for your new animals in the hub's Animal Storage and send them again.", true) end
      send("RESYNC|ASK")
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
-- Whose turn it is to send animals: the one bringing some, or else the first one in the hub (five minutes at most). Two players who both
-- bought and sent at once each had animals the other's zoo did not hold, and one zoo erased the other's.
local function turn()
  local k = bringing()
  if k then return k end
  local kBest, tBest
  for g, t0 in global.pairs(M.tHubs or {}) do
    if g ~= 0 and not M.tPeers[g] then M.tHubs[g] = nil
    elseif now() - t0 < 300 and (not tBest or t0 < tBest or t0 == tBest and g < kBest) then kBest, tBest = g, t0 end
  end
  return kBest
end
M.Turn = turn
M.BringerName = function(k) return ((k == 0 and myName() or peerName(k)):gsub("[|%c]", " ")) end
M.ArrivalsTaken = function()
  if M.sRole == "guest" then return M.bUp and M.sBringing or nil end
  if M.sRole ~= "host" then return nil end
  local k = turn()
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
  local kNow = M.sRole == "host" and bringing() or nil
  local sWho = M.sRole == "guest" and M.sBringing or kNow and kNow ~= 0 and peerName(kNow) or nil
  if sWho then   -- its zoo is on its way and will replace this one
    L("not shared, " .. sWho .. "'s zoo comes first: " .. tostring(sWhy))
    if MPZ.Lobby and MPZ.Lobby.Announce and t - (M.tSaidLost or -99) > 60 then
      M.tSaidLost = t
      pcall(MPZ.Lobby.Announce, sWho .. " est en train de partager son zoo : votre dernière construction devra être refaite ensuite.", sWho .. " is sharing its zoo right now: your last construction has to be made again afterwards.", true)
    end
    return
  end
  if M.sRole == "host" and not MPZ.bAutoLoad then
    L("the guests are told that this zoo changed: " .. tostring(sWhy))
    send("RESYNC|OFFER|" .. tostring(sWhy):gsub("[|%c]", " "):sub(1, 120))
    return
  end
  L("this zoo will be shared: " .. tostring(sWhy))
  if nDelay and not M.tShareAt and MPZ.Lobby and MPZ.Lobby.Announce then
    pcall(MPZ.Lobby.Announce, "Cette construction sera partagée avec les autres joueurs quand vous aurez terminé (chargement d'environ 25 s pour tous).",
      "This construction will be shared with the other players once you are done (about 25 s of loading for everybody).", true)
  end
  if not M.tShareAt then M.tShareFirst = t end
  M.tShareAt = global.math.max(M.tShareAt or 0, t + (nDelay or 5), nDelay and (M.tLastShare or -999) + 120 or 0)
  if M.sRole == "guest" and t - (M.tSaidPlacing or -99) > 20 then M.tSaidPlacing = t send("HANDOFF|PLACING") end   -- the host keeps its zoo to itself meanwhile
end
M.StillBuilding = function() if M.tShareAt and now() - (M.tShareFirst or now()) < 300 then M.tShareAt = global.math.max(M.tShareAt, now() + 20) end end
M.Saving = function() return M.bHostSyncing and M.sState == "saving" end   -- (the zoo is being written: what this player places waits, it might be in the file or not)
M.Handing = function() return M.sHandoff == "sending" or M.sHandoff == "sent" or M.sState == "handoff" or M.sState == "hostwaiting" or M.sState == "hostloading" end
M.ArrivalsMine = function()
  if M.sRole == "guest" and M.bUp then send("HANDOFF|PLACING") elseif M.sRole == "host" then M.tHostBring = now() end
end
local function tellBringing()
  local k = bringing()
  if k then M.nBroughtBy = k elseif M.nBroughtBy then M.nBroughtBy = nil end
  k = turn()
  M.tToldBring = M.tToldBring or {}
  for g in global.pairs(M.tToldBring) do if not M.tPeers[g] then M.tToldBring[g] = nil end end
  for _, g in global.ipairs(M.Guests()) do
    local s = k and k ~= g and (k == 0 and myName() or peerName(k)):gsub("[|%c]", " ") or ""
    if (M.tToldBring[g] or "") ~= s then M.tToldBring[g] = s sendTo(g, "HANDOFF|BUSY|" .. s) end
  end
end
-- host: a guest is placing the animals it brought from the hub. They are in its zoo only, so a zoo sent now would erase them:
-- the synchronisation waits (its own zoo comes within 5 minutes and goes to everybody, also to a player who just joined).
local function guestPlacing()
  if M.bOwed then return false end   -- a zoo everybody waits for goes first (its maker is not sent it back)
  -- (nor is a zoo for everybody sent while one of them is in the hub: it would load behind it, or be left out)
  if M.bWantSync then for k, t0 in global.pairs(M.tHubs or {}) do if k ~= 0 and M.tPeers[k] and now() - t0 < 900 then return true end end end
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
  M.nLoadTries = nil
  M.sState = "hostwaiting" M.tClosedAt = nil M.tLoadAt = now() + 0.5
end
local function hostLoad()
  MPZ.tPrevLeft = nil   -- (the zoo is replaced: nothing of its previews is left)
  local sMode = M.GameMode()
  if sMode then pcall(function() api.game.GetEnvironment():RequireInterface("Interfaces.INextWorldDataManager"):SetGameMode(sMode) end) end
  -- (seen in a host's log on 25/12/2026: a plant tool in hand, the guest's zoo asked for, and the game still loading minutes later)
  local bBack = M.tKeep and M.tKeep.bBack
  local ok, r, sErr = pcall(function() return lsm():RequestLoadParkFromFile(bBack and M.tKeep.sFile or sFileVfs) end)
  L("host loads " .. (bBack and "its own zoo again" or "the guest's zoo") .. " -> " .. tostring(ok) .. " " .. tostring(r) .. " " .. tostring(sErr))
  if ok and r ~= true and tostring(sErr):find("Pending") and (M.nLoadTries or 0) < 40 then
    M.nLoadTries = (M.nLoadTries or 0) + 1
    M.tLoadAt, M.tClosedAt = now() + 3, nil
    return
  end
  M.nLoadTries = nil
  if not ok or r ~= true then M.HandoffAbort("the host could not load it") return end
  M.sState = "hostloading" M.tLoadStart = now() M.tReady = nil
end
-- peers that arrived or left (the library's events)
M.tWhy = M.tWhy or {}   -- why a connection ends, when it is known before it does
local function peerLost(k)
  local sWhy, sWas = M.tWhy[k], M.sRole == "host" and (M.tAway and M.tAway[k] == "hub" and "h" or M.Status(k)) or nil
  M.tWhy[k] = nil
  if M.sRole == "guest" then M.sLostWhy = sWhy end
  if M.tAhead then local t = {} for _, e in global.ipairs(M.tAhead) do if e.k ~= k then t[#t + 1] = e end end M.tAhead = t end   -- (read from the connection that is gone)
  M.tRefused[k] = nil
  M.tNeed[k], M.tFails[k], M.tNeedLast[k], M.tDiffer[k] = nil, nil, nil, nil
  if M.tLater then local t = {} for _, e in global.ipairs(M.tLater) do if e.k ~= k then t[#t + 1] = e end end M.tLater = t end
  L("peer " .. k .. " lost (" .. tostring(sWhy or "no reason given") .. (sWas ~= "p" and ", was " .. tostring(sWas) or "") .. ")")
  M.tPeers[k] = nil
  if M.tAway then M.tAway[k] = nil end
  if MPZ.Coop and MPZ.Coop.Forget then pcall(MPZ.Coop.Forget, k) end
  if M.tPlacing then M.tPlacing[k] = nil end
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
M.PeerLost = peerLost
M.Events = function()
  for i = 1, 32 do
    local e = N.event()
    if not e or e == 0 then break end
    if e > 0 then
      M.tPeers[e] = { tLastRx = now() }
      M.tWhy[e] = nil
      L("peer " .. e .. " connected")
      updateUp()
      if M.sRole == "guest" then
        M.nTries = 0
        M.bAsked = true
        M.bStale = M.sState == "loading" or nil
        send("HELLO|" .. tostring(MPZ.sVersion) .. "|" .. pass(M.sPassword) .. "|" .. tostring(N.fsize(MPZ.sGame .. "PlanetZoo2.exe"))
          .. "|" .. myNameSent() .. "|" .. myUid() .. "|" .. (M.bStale and "1" or "0"), "HELLO|" .. tostring(MPZ.sVersion))
      end
    elseif M.tPeers[-e] then peerLost(-e) end
  end
end
-- result of a N.poll(), whoever made it (this file or the session's pump): keeps track of the connections
M.Seen = function(n)
  if n >= 0 then local p = M.tPeers[N.from()] if p then p.tLastRx = now() p.tHeard = p.tLastRx end end
  M.Events()
end

---------------------------------------------------------------- per-frame work
M.Start = function(sRole, sPeer, nPort, sPassword)
  M.sRole, M.sPeer, M.nPort, M.sPassword = sRole, sPeer, nPort or M.nPort, sPassword
  M.bUp = false
  M.tRetry = 0
  M.nTries = 0
  M.bAsked = false
  M.bPeerHello = false
  M.sLastError = nil
  M.tPeers, M.tWait, M.tRefused = {}, nil, {}
  M.tNeed, M.tFails, M.tNeedLast, M.tTargets, M.tLater, M.bPartial, M.tAskAt, M.tLastAsk = {}, {}, {}, nil, {}, false, nil, nil
  M.tDiffer, M.tAsked, M.bQuiet, M.tLoadAt, M.tOffered = {}, {}, false, nil, nil
  M.tHalt, M.tHaltAt = nil, nil
  M.bStale = nil
  M.tShareAt, M.bOwed, M.nHandoffFrom, M.tHandoffStart, M.sHandoff, M.bHandoffPending = nil, nil, nil, nil, nil, false
  M.sBringing, M.tPlacing, M.tHostBring, M.nBroughtBy, M.tToldBring = nil, nil, nil, nil, nil
  M.nLack, M.bWantZoo, M.bWantTold = nil, nil, nil
  M.nNewTries, M.tNewNext, M.tHomes, M.tAhead = nil, nil, nil, nil
  M.tAway, M.bRebaseLate, M.tBackAt, M.tTook, M.sAnimals = nil, nil, nil, nil, nil
  M.tHubs, M.bKept, M.tKeep, M.tCrate, M.tNew, M.tWayAt, M.tWayFrom = nil, nil, nil, nil, nil, nil, nil
  M.tGive, M.tBefore, M.tGot, M.tPaid = nil, nil, nil, nil
  if sRole == "host" then L("listen " .. M.nPort .. " -> " .. tostring(N.listen(M.nPort))) end
  return "link " .. tostring(sRole) .. (sPeer and (" -> " .. sPeer) or "")
end
M.Stop = function() pcall(M.CareerGuard, false) M.sHostMode = nil M.tSpeedBefore = nil M.StopSession("link stop") M.sRole = nil pcall(N.close) M.bUp = false M.bPeerHello = false M.tPeers = {} M.tWait = nil return "link stopped" end
M.State = function()
  return string.format("link role=%s up=%s state=%s session=%s syncs=%d hold=%s buf=%d err=%s guests=%d", tostring(M.sRole), tostring(M.bUp), M.sState,
    tostring(MPZ.bSession), M.nSyncs, tostring(M.bHold), #M.tBuf, tostring(M.sLastError), #M.Guests())
end
local nGen = M.nGen
-- A tool closed in the very frame the session stops, while its preview was still being made: cancelled then, it would stay open for ever; not
-- cancelled, it stayed too, and a load asked with a preview open never ends. It is closed here as soon as it is made.
M.CloseLost = function()
  local p = MPZ.tPrevLeft
  if not (p and p.bLost) or MPZ.bSession then return end
  if p.sWorld ~= tostring(api.world.GetScript(api.world.GetActive())) then MPZ.tPrevLeft = nil return end
  if p.wtPrev ~= nil and not api.undo.IsOperationComplete(p.wtPrev) then return end
  MPZ.tPrevLeft = nil
  L("the preview of a tool closed as the session stopped is taken away -> " .. tostring(pcall(api.undo.CancelPreview, p.ptReal)))
end
-- A load that does not end. The game leaves the old zoo only once its open tool is closed (DarwinWorld.OnUnload), and a tool that waits for a
-- preview nobody answers for is never closed: the screen of the load stayed for ever and only a restart of the game helped (reported by three
-- players on 26/12/2026). After M.nLetGo seconds the undo functions tell such a tool that its wait is over (MPZ.bLetGo, coop.lua).
M.nLetGo = 40
M.WatchLoad = function(t, bStable)
  local bLoad = (M.sState == "loading" or M.sState == "hostloading") and not bStable
  -- (the new zoo is there: a tool taken in hand in its first seconds must get true answers)
  local okW, sW = pcall(function() return tostring(api.world.GetScript(api.world.GetActive())) end)
  if MPZ.bLetGo and okW and M.sLetGoIn and sW ~= M.sLetGoIn and not (api.game.IsInWorldSwitch and api.game.IsInWorldSwitch()) then MPZ.bLetGo = nil L("the load that did not end goes on") end
  if not bLoad then
    if MPZ.bLetGo and (bStable or not M.sRole) then MPZ.bLetGo = nil L("the load that did not end is over") end
    M.tLoadSaid = nil
  elseif M.tLoadStart and t - M.tLoadStart > M.nLetGo and t >= (M.tLoadSaid or 0) then
    M.tLoadSaid = t + 20
    local function ask(f) local ok, r = pcall(f) return tostring(ok and r) end
    L(string.format("the load lasts: %.0f s, asked for %s, changing zoo %s, tool let go %s", t - M.tLoadStart, ask(function() return lsm():HasPendingParkLoad() end),
      ask(api.game.IsInWorldSwitch), tostring(MPZ.bLetGo)))
    if not okW or not M.sLetGoIn or sW == M.sLetGoIn or not MPZ.bWasLetGo then MPZ.bLetGo, MPZ.bWasLetGo, M.sLetGoIn = true, true, okW and sW or nil end
  end
  -- the host: a guest that does not come back from its load is named, to everybody
  if M.sRole == "host" and M.tWait and M.tWaitStart and M.sState == "waiting for guest" and t - M.tWaitStart > 100 and M.tWaitSaid ~= M.tWaitStart then
    M.tWaitSaid = M.tWaitStart
    for k in global.pairs(M.tWait) do
      local p = MPZ.Lobby and MPZ.Lobby.tPeers and MPZ.Lobby.tPeers[k]
      local sName = p and p.sName or ("#" .. k)
      L("guest " .. k .. " has not come back from its load after 100 s")
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, sName .. " charge depuis longtemps. Si rien ne bouge, cette personne devrait redémarrer son jeu et revenir.",
        sName .. " has been loading for a long time. If nothing moves, that player should restart the game and come back.") end
    end
  end
end
M.Tick = function()
  if MPZ.tPrevLeft then pcall(M.CloseLost) end
  if MPZ.tOpen and MPZ.tOpen.fnEnd then pcall(MPZ.tOpen.fnEnd) end   -- (a preview cancelled before it was made, coop.lua)
  if M.tDrop then M.DropAgain() end
  if M.nBorn then   -- (the first frames after a load are named: a game that stops there leaves nothing else behind)
    local n = (MPZ.nTicks or 0) - M.nBorn
    if n <= 5 or n == 10 or n == 20 or n == 40 or n == 80 or n == 160 or n == 320 then L("frame " .. n .. " after the load") end
    if n >= 320 then M.nBorn = nil end
  end
  if M.nGen ~= nGen or not M.sRole then return end
  local t = now()
  -- The load of a zoo that was sent waits for the guest's open tool to be really closed (asked in guestBegin): the game's mode is
  -- back to "Select", no preview is shown, and three seconds went by since. A load asked with the tool open never ends, in the
  -- game alone too (tried on 23/12/2026); asked two seconds after the tool was told to close, the game stopped after the load.
  -- The player may take another object in hand while the zoo is on its way (half a minute): the load was asked with it in hand and never
  -- ended (reported on 26/12/2026: a player who was placing a box). The tool is put down again as long as the load has not begun.
  if (M.sState == "receiving" or M.sState == "hostwaiting") and t >= (M.tToolAt or 0) then
    M.tToolAt = t + 0.5
    pcall(function()
      local E = global.require("Editors.Shared.BaseEditMode")
      local s = api.world.GetWorldAPIs().ModeHelperComponent:GetCurrentModeName(E.GetModeHelperEntity())
      if s ~= nil and s ~= "Select" then
        if not M.bToolTold then
          M.bToolTold = true
          L("a tool was opened again before the load (" .. tostring(s) .. "): put down")
          if MPZ.Lobby and MPZ.Lobby.Announce then MPZ.Lobby.Announce("Le zoo de l'hôte arrive : les outils restent fermés jusqu'à son chargement.", "The host's zoo is on its way: the tools stay closed until it is loaded.", true) end
        end
        E.SetNewMode("Select")
      end
    end)
  elseif M.sState ~= "receiving" and M.sState ~= "hostwaiting" then M.bToolTold = nil end
  if M.tHaltAt and M.sState ~= "receiving" then M.tHaltAt = nil
  elseif M.tHaltAt and t - M.tHaltAt > 20 then   -- (stopped for a zoo that does not come: asked for)
    L("the zoo that was announced does not come: asked for")
    M.tHaltAt, M.sState, M.bHold, M.bAsked = nil, "idle", false, true
    if M.bUp then send("RESYNC|ASK") else M.bAsked = false end
  end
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
    -- What still shows is cancelled by the name the game gave it (the last one opened, whoever opened it), every five seconds: a load asked with
    -- a preview open never ends, and the game's own watchdog closes the game two minutes later (reproduced in the real game, 26/12/2026).
    if okP and bPrev and (not okM or sMode == "Select" or sMode == nil) and t >= M.tLoadAt + 8 and t >= (M.tCancelAt or 0) then
      M.tCancelAt = t + 5
      pcall(function()
        local o, HD = MPZ.tOpen, MPZ.Coop and MPZ.Coop.HD
        if o and o.pt ~= nil and HD and HD.cancel and (o.wt == nil or api.undo.IsOperationComplete(o.wt)) then
          L("a preview nobody lets go of is in the way of the load: cancelled -> " .. tostring(pcall(HD.cancel, o.pt)))
          if MPZ.tOpen == o then MPZ.tOpen = nil end
        end
      end)
    end
    if okP and bPrev and t >= M.tLoadAt + 20 and not M.bPrevTold then
      M.bPrevTold = true
      L("the load waits: a preview is still open")
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "Le zoo de l'hôte est là, mais un objet est encore en main : posez-le ou appuyez sur Échap, le chargement suit.",
        "The host's zoo is here, but something is still in your hand: put it down or press Escape, and it will load.", true) end
    end
    local bClosed = (not okM or sMode == "Select" or sMode == nil) and not (okP and bPrev)
    if not bClosed then M.tClosedAt = nil elseif not M.tClosedAt then M.tClosedAt = t end   -- (opened again: the three seconds start again)
    if (M.tClosedAt and t >= M.tClosedAt + (okM and 3 or 0)) or t >= M.tLoadAt + M.nToolMax and not (okP and bPrev) then
      L("load starts (mode " .. tostring(okM and sMode) .. ", preview " .. tostring(okP and bPrev) .. ", waited " .. string.format("%.1f", t - M.tLoadAt + 0.5) .. " s)")
      M.tLoadAt, M.tClosedAt, M.bPrevTold, M.tCancelAt = nil, nil, nil, nil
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
    if M.sRole == "host" then M.tHubs = M.tHubs or {} M.tHubs[0] = M.tHubs[0] or t if M.bUp then send("LOBBY|AWAY|1") end end
    M.nLack = nil
    -- (its zoo takes nobody's place when its new animals are told one by one: whether it has all of the host's does not matter)
    if M.sRole == "guest" and M.bUp then send(MPZ.bNoGuestLook and ((M.sAnimals or "HANDOFF|ASK|?"):gsub("^HANDOFF|ASK", "HANDOFF|HUB|1")) or "HANDOFF|HUB|1|?", "HANDOFF|HUB|1") end
    if M.sRole == "guest" and not M.tBefore and M.sAnimals and M.sAnimals ~= "HANDOFF|ASK|?" then M.tBefore = {} for g in M.sAnimals:sub(13):gmatch("[^,]+") do M.tBefore[g] = true end end
    local sTurn = M.ArrivalsTaken()
    if sTurn and MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, sTurn .. " est dans le hub ou fait venir des animaux : vous pouvez acheter, mais attendez son retour pour envoyer.",
      sTurn .. " is in the hub or bringing animals: you can buy, but wait for their turn to end before sending any.", true) end
    if M.sRole == "guest" and MPZ.Lobby and MPZ.Lobby.GuestInHub then pcall(MPZ.Lobby.GuestInHub) end
  elseif not bHub and M.bInHub then
    M.bInHub = false
    M.bBackFromHub = true   -- finished once the zoo is stable again (below)
    L("back from the planet hub" .. (MPZ.bArrivals and ", with animals" or ""))
    if M.sRole == "guest" and M.bUp and MPZ.bArrivals then send("HANDOFF|PLACING") end   -- the host keeps its zoo to itself meanwhile
    if M.sRole == "host" then if M.tHubs then M.tHubs[0] = nil end if M.bUp then send("LOBBY|AWAY|0") end end
    if M.sRole == "guest" and M.bUp then send("HANDOFF|HUB|0") end   -- (after PLACING: the turn is never free in between)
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
  if M.bBackFromHub and bStable then
    M.BackFromHub()
    M.nLack = nil
    if M.bWantZoo then M.bWantZoo = nil if M.sRole == "guest" and M.bUp and not M.tArrivalWait then M.bWantTold = true send("RESYNC|ASK|animals to send, and some of the host's are missing") end end
  end
  if M.tArrivalWait and bStable and MPZ.nTicks % 60 == 0 then M.WatchArrivalWait() end
  if M.sRole == "guest" and bStable and not M.bInHub and MPZ.bSession and MPZ.nTicks % 120 == 0 then M.sAnimals = askText() end   -- (told on the way into the hub, where it can no longer be read)
  if M.sRole == "host" and MPZ.nTicks % 30 == 0 then pcall(tellBringing) end
  if M.tGive and M.sRole == "guest" and M.bUp and bStable and not M.bInHub and MPZ.bSession and M.sState == "idle" and not M.bHold and MPZ.nTicks % 30 == 0 and MPZ.Drift and MPZ.Drift.GiveTick
    and MPZ.Coop and #MPZ.Coop.tInject == 0 and #(M.tAhead or {}) == 0 and not MPZ.Coop.bBusy then
    local ok, err = pcall(MPZ.Drift.GiveTick) if not ok then L("new animals: " .. tostring(err)) end
  end
  if M.tShareAt and M.sRole == "guest" and M.bUp and not M.sBringing and t - (M.tSaidPlacing or 0) > 120 then M.tSaidPlacing = t send("HANDOFF|PLACING") end
  -- (not in the first minute of a guest that has just loaded: two loads in a row, three seconds apart, 26/12/2026)
  if M.tShareAt and t >= M.tShareAt and M.sRole == "host" and t - (M.tLastDone or -999) < 60 then M.tShareAt = M.tLastDone + 60 end
  if M.tShareAt and t >= M.tShareAt and MPZ.bSession and bStable and not M.tArrivalWait and not (M.sRole == "guest" and M.sBringing) then
    M.tShareAt, M.tLastShare = nil, t
    if M.sRole == "host" then M.nBroughtBy = 0 M.bOwed = true M.bWantSync = true elseif M.sHostMode ~= "ScenarioCareer" then M.bHandoffPending = true end
  end
  if M.tHomes and t >= M.tHomes.t and bStable and MPZ.bSession and M.sState == "idle" and not M.co then local s = M.tHomes.s M.tHomes = nil homesRight(s) end
  if M.bHandoffPending and t >= (M.tWayAt or 0) and onTheirWay() > 0 and t - (M.tWayFrom or t) < 1800 then
    M.tWayAt, M.tWayFrom = t + 5, M.tWayFrom or t
    if t - (M.tSaidPlacing or 0) > 120 then M.tSaidPlacing = t send("HANDOFF|PLACING") end
  elseif M.bHandoffPending and t >= (M.tWayAt or 0) and MPZ.bSession and MPZ.Coop and #MPZ.Coop.tInject == 0 and #(M.tAhead or {}) == 0 and not MPZ.Coop.bBusy and not M.bHold then
    M.bHandoffPending, M.tWayAt, M.tWayFrom = false, nil, nil
    M.sHandoff = "asked" M.tHandoffAsked = t
    send(askText(), "HANDOFF|ASK")
  end
  if M.sState ~= "idle" then M.bWantTold = nil end   -- (the zoo asked for has begun to arrive)
  if M.bKept and not M.bWantZoo and not M.bWantTold and M.sState == "idle" and bStable and not M.ArrivalsTaken() then
    M.bKept = nil
    if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "C'est votre tour : vous pouvez envoyer au zoo vos animaux restés dans le stockage du hub.", "It is your turn: you can now send the animals you left in the hub's Animal Storage to the zoo.", true) end
  end
  if M.sHandoff == "asked" and M.tHandoffRetry and t >= M.tHandoffRetry then M.tHandoffRetry = nil send(askText(), "HANDOFF|ASK") end
  if M.sState == "handoff" and M.tHandoffStart and t - M.tHandoffStart > M.nWaitMax then M.HandoffAbort("the guest took too long") end
  M.WatchLoad(t, bStable)
  if M.sState == "hostloading" then
    if bStable then
      local okF, bFailed = pcall(function() return lsm():GetLastLoadFailed() end)
      L(string.format("guest's zoo loaded in %.1f s, load failed=%s", t - M.tLoadStart, tostring(okF and bFailed)))
      local K, src = M.tKeep, M.nHandoffFrom
      local tNow = K and K.tAnimals and not K.bBack and aliveGuids() or nil
      local nLost, sOne = 0, nil
      if tNow then nLost, sOne = lacking(K.tAnimals, tNow) end
      if K and not K.bBack and (nLost > 0 or okF and bFailed == true) then
        L("that zoo lacks " .. nLost .. " animal(s) this one had (" .. tostring(sOne) .. "): the copy is loaded again")
        K.bBack = true
        announce("Le zoo reçu n'avait pas tous vos animaux : celui de l'hôte est remis en place.", "The zoo that was received did not have all of your animals: the host's own is put back.")
        M.sState, M.tClosedAt, M.tLoadAt = "hostwaiting", nil, t + 0.5
        return
      end
      M.tKeep = nil
      M.sState = "idle"
      startSession()
      M.nHandoffFrom, M.tHandoffStart = nil, nil
      if K and K.bBack then   -- the host's own zoo again: for everybody, the one who brought animals too
        if src and M.tPeers[src] then sendTo(src, "HANDOFF|ABORT|its zoo lacked animals of the host's") end
        pcall(function() api.world.GetScript(api.world.GetActive()).tEnvironment:RequireInterface("Interfaces.IScenarioManager"):ApplyScenarioSettings(false, true) end)
        M.nBroughtBy, M.nRebase, M.nSyncExclude, M.bOwed = nil, nil, nil, false
        M.bWantSync = true M.nSyncs = M.nSyncs + 1
        return
      end
      if K and K.sHomes then M.tHomes = { s = K.sHomes, t = t + 5 } end   -- (looked at once the session that follows has started)
      M.nRebase = src   -- told by the synchronisation that follows, once this session is started for good
      -- that zoo ran with births, deaths and diseases switched off (driftsync.lua): this game's options are applied again
      pcall(function() api.world.GetScript(api.world.GetActive()).tEnvironment:RequireInterface("Interfaces.IScenarioManager"):ApplyScenarioSettings(false, true) end)
      M.nBroughtBy = src M.bOwed = #M.Guests() > 1   -- the others must get this zoo before any other one is taken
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
      if M.bStale then
        -- the connection was lost and made again during this load: that zoo is out of date, the host is asked for the one of now
        L("this zoo was sent before the connection was lost: the current one is asked for")
        M.bStale = nil
        M.tBuf = {} M.bHold = false M.sState = "idle" M.bAsked = M.bUp
        if M.bUp then send("RESYNC|ASK") end
        return
      end
      -- the animals this player brought and that did not come with the host's zoo: said, never passed over in silence
      M.tBefore = nil
      if M.tNew then
        for g in global.pairs(M.tGive and M.tGive.rec or {}) do M.tNew[g] = nil end   -- (the host is still told about these)
        local tHere, nGone = aliveGuids(), 0
        if tHere then nGone = lacking(M.tNew, tHere) end
        M.tNew = nil
        if nGone > 0 then
          L(nGone .. " animal(s) this player brought are not in the host's zoo")
          if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, nGone .. " de vos animaux ne sont pas dans le zoo de l'hôte : cherchez-les dans le stockage des animaux du hub.",
            nGone .. " of your animals are not in the host's zoo: look for them in the hub's Animal Storage.", true) end
        end
      end
      pcall(function() L(string.format("after the load: preview open %s, undo busy %s, a tool was let go %s", tostring(api.undo.IsPreviewingChangeList()), tostring(api.undo.IsBusy()), tostring(MPZ.bWasLetGo))) MPZ.bWasLetGo = nil end)
      -- (a preview of the zoo that was left: nobody may cancel it here any more)
      pcall(function() if not api.undo.IsPreviewingChangeList() then MPZ.tOpen = nil end end)
      startSession()
      M.nBorn = MPZ.nTicks
      -- the host's actions made after its save are handed to the session, in order
      if MPZ.Coop and MPZ.Coop.tInject then for _, s in global.ipairs(M.tBuf) do MPZ.Coop.tInject[#MPZ.Coop.tInject + 1] = s end end
      L("replaying " .. #M.tBuf .. " buffered frames")
      M.tBuf = {}
      M.bHold = false
      M.sState = "idle"
      M.nSyncs = M.nSyncs + 1
      M.tOffered = nil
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
  -- The session's pump stopped while the zoo is still being played: what the others do was read below and thrown away, without a word,
  -- until somebody asked for a synchronisation. The session starts again instead: the host sends its zoo, a guest asks for it.
  if MPZ.bSession and not bPumpAlive and bStable and M.sState == "idle" and not M.bHold and not M.bInHub and not MPZ.bFrozen and not M.co and not M.coH then
    -- (the game's tasks as a whole may be held back, by a long frame or a screen of the game: only the pump must be missing)
    local nTask = MPZ.tTickSrc and MPZ.tTickSrc["task"] or 0
    if not M.tPumpDead then M.tPumpDead, M.nPumpTask = t, nTask end
    if t - M.tPumpDead > 10 and nTask - M.nPumpTask > 100 then
      M.tPumpDead = nil
      M.StopSession("the session did not answer for 10 s")
      M.bAsked = false
      if MPZ.Lobby and MPZ.Lobby.Announce then pcall(MPZ.Lobby.Announce, "MPZoo ne répondait plus dans votre jeu : le zoo est resynchronisé.", "MPZoo had stopped answering in your game: the zoo is synchronised again.", true) end
    end
  else M.tPumpDead = nil end
  if M.tAskAt and t >= M.tAskAt and M.sRole == "guest" and M.bUp and MPZ.bSession and M.sState == "idle" and not M.bHold
    and not M.tArrivalWait and not M.bHandoffPending and not M.sHandoff and not M.tShareAt then
    M.tAskAt, M.tLastAsk = nil, t
    send("RESYNC|ASK")
  end
  if M.bHold or not bPumpAlive then
    for i = 1, 200 do
      local e = M.tAhead and global.table.remove(M.tAhead, 1)   -- (read ahead by the session that just stopped: older than what is still to read)
      local n = e and 0 or N.poll()
      if not e then M.Seen(n) end
      if n < 0 then break end
      local ok, err = pcall(onFrame, e and e.s or readFrame(n), e and e.k or N.from())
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
    if M.sState == "waiting for guest" and t - (M.tWaitStart or t) > (M.tSpeedBefore and M.nWaitMax or M.nWaitAlone) then M.StopWaiting("loading took too long") end
  end
  for k, p in global.pairs(M.tPeers) do
    -- (nor while the session applies an action of several frames: nothing is read meanwhile, so the silence is this game's own. One that
    -- lasted 45 s closed every connection of a host, and the guests looked as if they had crashed)
    if M.sState ~= "idle" or not p.tLastRx or bPumpAlive and MPZ.Coop and MPZ.Coop.bBusy then p.tLastRx = t
    elseif t - p.tLastRx > 45 then
      L("peer " .. k .. " silent for 45 s: its connection is closed")
      M.tWhy[k] = "silent"
      if M.sRole == "host" then pcall(N.drop, k) else pcall(N.close) end
      M.Events()
      if M.tPeers[k] then peerLost(k) end
    end
  end
  if M.coH then
    local ok, err = coroutine.resume(M.coH)
    if not ok then L("handoff error " .. tostring(err)) M.sHandoff = nil MPZ.bNoSimApply = false if M.sRole == "host" then M.HandoffAbort("error") else send("HANDOFF|FAILED|error") end end
    if coroutine.status(M.coH) == "dead" then M.coH = nil end
  end
  -- 3. host: run the synchronisation as a coroutine over several frames
  -- (never in the middle of another player's action: saved then, the zoo held half of it, and the action was cut short with its preview shown)
  M.bQuiet = false
  local function run()
    local ok, err = coroutine.resume(M.co)
    if not ok then L("sync error " .. tostring(err)) syncOver("error") end
    if coroutine.status(M.co) == "dead" then M.co = nil end
  end
  if M.co then run()
  elseif (M.bWantSync or takeNeeded()) and M.sRole == "host" and M.bUp and MPZ.bSession and bStable and not M.bInHub and M.sState == "idle" and (joining() or not M.tArrivalWait and not guestPlacing()) then
    local bWait = M.tArrivalWait or guestPlacing()
    local tOnly = bWait and joining() or not M.bWantSync and takeNeeded() or nil
    if MPZ.Coop and MPZ.Coop.bBusy then M.bQuiet = true   -- nothing new is begun, and the save starts once this one is over
    elseif (M.bWantSync or tOnly) and M.Halting(tOnly, t) then   -- (the guests it goes to stop first)
    elseif M.bWantSync or tOnly then
      if M.tHalt then for k in global.pairs(M.tHalt.k) do if tOnly then tOnly[k] = true end end M.tHalt = nil end
      if not bWait then M.bWantSync = false end
      M.co = coroutine.create(function() hostSync(tOnly) end)
      run()   -- (at once: an action taken up between now and the next frame was half done in the file)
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
