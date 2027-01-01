-- The multiplayer menu's logic: host a game from a chosen save, join one by its address, wait together in a lobby,
-- chat, Steam invitations. The window itself is drawn in the game's interface page by ui.lua; this file talks to it
-- through the library (texts pushed to the page, the page's clicks read back) and to the other player through link.lua.
--
-- Up to 8 guests: each one talks to the host only; the host passes the chat on and tells everyone who is there.
-- Messages added to the link: LOBBY|NAME|name (guest), LOBBY|READY|0 or 1 (guest), LOBBY|STATE|host's name|save|lobby or game,
--   LOBBY|PLAYERS|name~ready~me;... (host, to each guest: the guests, "me" marking the receiver),
--   LOBBY|START (the host loads the zoo), LOBBY|CLOSED|why, CHAT|name|text.
-- Phases shown by the page: none, lobbyHost, connecting, lobbyGuest, starting, game.
local global = _G
local api, pcall, tostring, tonumber, type, pairs, ipairs, string, table = global.api, global.pcall, global.tostring, global.tonumber,
  global.type, global.pairs, global.ipairs, global.string, global.table
local MPZ = global.MPZ
local N = MPZ.N
local B = MPZ.Lobby or {}
MPZ.Lobby = B
B.tChat = B.tChat or {}
B.sPhase = B.sPhase or "none"
local function L(s) MPZ.log("LOBBY " .. tostring(s)) end
local function T(fr, en) return MPZ.Menu.T(fr, en) end
local function now() return api.time.GetTotalTimeUnscaled() end
local function cfg() return MPZ.Menu.Config() end

---------------------------------------------------------------- texts to and from the page
local tEsc = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t", ["<"] = "\\u003c", ["\226\128\168"] = "\\u2028", ["\226\128\169"] = "\\u2029" }
local function json(v)
  local t = type(v)
  if t == "string" then return '"' .. v:gsub('[%c"\\<]', function(c) return tEsc[c] or string.format("\\u%04x", c:byte()) end):gsub("\226\128[\168\169]", tEsc) .. '"'
  elseif t == "number" then return (v ~= v or v == 1 / 0 or v == -1 / 0) and "0" or (v == global.math.floor(v) and string.format("%d", v) or tostring(v))
  elseif t == "boolean" then return v and "true" or "false"
  elseif t == "table" then
    local p = {}
    if #v > 0 or v.bList then for _, x in ipairs(v) do p[#p + 1] = json(x) end return "[" .. table.concat(p, ",") .. "]" end
    local k = {}
    for key in pairs(v) do k[#k + 1] = tostring(key) end
    table.sort(k)
    for _, key in ipairs(k) do p[#p + 1] = json(key) .. ":" .. json(v[key]) end
    return "{" .. table.concat(p, ",") .. "}"
  end
  return "null"
end
B.Json = json
local function push(s) if N.js_push then return N.js_push(s) end end
-- what the library holds as a large text (the page's messages, a Steam text)
local function big(n)
  if not n or n <= 0 then return "" end
  local t = {}
  for i = 0, (n - 1) // 8 do t[#t + 1] = string.pack("<i8", N.big_word(i)) end
  return table.concat(t):sub(1, n)
end
-- a text as one field of a link frame, and as a name
local function field(s, n) return (tostring(s or ""):gsub("[|%c]", " "):sub(1, n or 300)) end
local function cleanName(s)
  s = tostring(s or ""):gsub("[|%c<>\"]", ""):gsub("^%s+", ""):gsub("%s+$", "")
  if #s > 24 then s = s:sub(1, 24):gsub("[\192-\255][\128-\191]*$", "") end   -- never half a character
  return s
end

---------------------------------------------------------------- who is who
B.Name = function()
  if B.sName and B.sName ~= "" then return B.sName end
  local s = cleanName(cfg().name)
  if s == "" and N.steam then local ok, n = pcall(N.steam, 1) if ok then s = cleanName(big(n)) end end
  if s == "" then s = T("Joueur", "Player") end
  B.sName = s
  return s
end
local function link() return MPZ.Link end
local function send(s) if link() and link().bUp then return N.send(s) end end
local function atMenu()
  local ok, hud = pcall(function() return global.require("StartScreen.Shared.BaseStartScreenMode").GetCurrentMode().startScreenHUD end)
  return ok and hud or nil
end

---------------------------------------------------------------- chat
-- kind "msg" (somebody said it) or "sys" (an event of the game)
B.Chat = function(sKind, sName, sText, bMine)
  local t = { kind = sKind, name = sName or "", text = sText or "", me = bMine and true or false }
  B.tChat[#B.tChat + 1] = t
  if #B.tChat > 50 then table.remove(B.tChat, 1) end
  push("MPZ.chat(" .. json(t) .. ")")
end
local function sys(s) L(s) B.Chat("sys", "MPZoo", s) end
-- the players still loading the host's zoo, as the others see it
local function waitText(tNames, nReady, nTotal, bPlay)
  if bPlay then return string.format(T("%s charge le zoo, la partie continue.", "%s loading the zoo, the game goes on."), table.concat(tNames, ", ")) end
  return string.format(T("Partie en pause : %s charge le zoo (%d/%d prêts)…", "Game paused: %s loading the zoo (%d/%d ready)…"), table.concat(tNames, ", "), nReady, nTotal)
end
B.Say = function(sText)
  sText = field(sText, 300):gsub("^%s+", ""):gsub("%s+$", "")
  if sText == "" then return end
  B.Chat("msg", B.Name(), sText, true)
  if not send("CHAT|" .. field(B.Name(), 24) .. "|" .. sText) and link() and link().sRole then
    B.Chat("sys", "MPZoo", T("Non envoyé : aucun autre joueur n'est connecté.", "Not sent: no other player is connected."))
  end
end
B.MaxGuests = 8
-- the host's guests, in slot order: { k = slot, sName, bReady }
B.tPeers = B.tPeers or {}
local function guestList() local t = {} for k = 1, 8 do if B.tPeers[k] then t[#t + 1] = B.tPeers[k] end end return t end
B.Full = function() local n = 0 for _ in pairs(B.tPeers) do n = n + 1 end return n >= B.MaxGuests or B.sPhase == "starting" end

---------------------------------------------------------------- saves of the player (host tab)
-- "[Key:Name=|value|, Other=|x|]" -> "value x": the game writes its texts as keys to translate
local function plain(s)
  s = tostring(s or "")
  if s:sub(1, 1) ~= "[" then return s end
  local t = {}
  for v in s:gmatch("=|(.-)|") do t[#t + 1] = v end
  if #t > 0 then return table.concat(t, " ") end
  local n = s:match("Number=%{?(%d+)%}?")
  if n then return T("Sauvegarde automatique ", "Autosave ") .. n end
  return ""
end
-- how a save of each game mode can be hosted: as itself, or opened as a challenge / a sandbox, as the game's own menu offers
-- (a franchise zoo is played online with Frontier's servers: it is opened as another mode. A career zoo is hosted as it is,
-- with its objectives and its story, which are in the save: careersync.lua keeps the guests' on the host's)
local tHostAs = { Sandbox = { "Sandbox" }, Challenge = { "Challenge" }, Franchise = { "Challenge", "Sandbox" }, ScenarioCareer = { "ScenarioCareer", "Challenge", "Sandbox" },
  ScenarioChallenge = { "Challenge", "Sandbox" } }
B.Saves = function()
  local hud, t = atMenu(), { bList = true }
  if not hud then return t end
  if not hud.tAvailableSaves then pcall(hud.CacheSaveData, hud) end
  for i, tok in ipairs(hud.tAvailableSaves or {}) do
    local ok, d = pcall(function() return hud.parkLoadSaveManager:GetFlatSaveDataTableForSave(tok, i, 1) end)
    if ok and type(d) == "table" then
      local sAuto = tostring(d.sSaveType or ""):find("auto") and true or false
      local sSave = plain(d.uiSaveName)
      t[#t + 1] = { i = i, park = plain(d.uiParkName), save = sSave, date = plain(d.date), mode = tostring(d.sGameMode or ""), auto = sAuto,
        animals = tonumber(d.nAnimalCount) or 0, guests = tonumber(d.nGuestCount) or 0, ok = tHostAs[tostring(d.sGameMode)] ~= nil,
        as = tHostAs[tostring(d.sGameMode)] or { bList = true } }
    end
  end
  return t
end

---------------------------------------------------------------- Steam
-- this player's Steam ID ("" without Steam)
local function steamId()
  if not N.steamnet then return "" end
  local ok, n = pcall(N.steamnet, 5)
  return ok and n and n > 0 and big(n) or ""
end
B.SteamId = steamId
-- what a Steam invitation carries: the host's Steam ID (joined through Steam's network), then its addresses
local function steamConnect()
  local t = {}
  if B.bSteamNet then local id = steamId() if id ~= "" then t[1] = "steam:" .. id end end
  for _, a in ipairs(MPZ.Menu.MyAddresses()) do if #t < 5 then t[#t + 1] = a .. ":" .. tostring(MPZ.Menu.Port()) end end
  return #t > 0 and ("+mpzoo_connect " .. table.concat(t, ",")) or nil
end
local function steamPresence(bOn)
  if not N.steam then return end
  local s = bOn and steamConnect()
  local ok, r = pcall(N.steam, s and 3 or 5, s or "")
  L("steam presence " .. tostring(bOn) .. " -> " .. tostring(ok and r))
end
B.Invite = function()
  local s = N.steam and steamConnect()
  local ok, r = pcall(function() return s and N.steam(4, s) end)
  L("steam invite -> " .. tostring(ok and r))
  if not (ok and r == 1) then B.sError = T("Steam n'a pas pu ouvrir la fenêtre d'invitation (l'interface Steam en jeu est-elle activée ?).",
    "Steam could not open the invitation window (is the Steam overlay enabled?).") end
end

---------------------------------------------------------------- actions
local function setPhase(s) if B.sPhase ~= s then L("phase " .. B.sPhase .. " -> " .. s) B.sPhase = s end end
B.Reset = function()
  B.tPeers, B.tOthers, B.nSave, B.sSave, B.tTry, B.sHostName, B.sHostSave, B.bReady, B.bStarted = {}, nil, nil, nil, nil, nil, nil, false, false
  B.sWait, B.bWaitShown, B.bHostAway, B.sStatus = nil, false, false, nil
  B.bSaidName = false   -- a new connection introduces itself again
  setPhase("none")
end
B.Host = function(nSave, sPassword, sMode)
  local hud = atMenu()
  local tok = hud and hud.tAvailableSaves and hud.tAvailableSaves[nSave]
  if not tok then B.sError = T("Sauvegarde introuvable.", "Savegame not found.") return end
  local K = link()
  if K.sRole then K.Stop() end
  B.Reset()
  B.nSave = nSave
  B.sMode = (sMode == "Challenge" or sMode == "ScenarioCareer") and sMode or "Sandbox"
  -- the password the guests must give (empty: none), kept for the next time
  if sPassword ~= nil then cfg().password = field(sPassword, 60):gsub("^%s+", ""):gsub("%s+$", "") MPZ.Menu.Save() end
  for _, s in ipairs(B.Saves()) do if s.i == nSave then B.sSave = s.park ~= "" and s.park or s.save end end
  L("host: " .. tostring(K.Start("host", nil, MPZ.Menu.Port(), cfg().password)))
  -- friends who cannot reach this PC's address join through Steam's network
  if N.steamnet then
    local ok, r = pcall(N.steamnet, 1, MPZ.Menu.Port())
    B.bSteamNet = ok and r == 1
    L("steam network for guests -> " .. tostring(ok and r))
  end
  setPhase("lobbyHost")
  steamPresence(true)
  sys(T("Salon ouvert. Lancez la partie quand tout le monde est là.", "Lobby open. Start the game when everybody is here."))
end
-- "address", "address:port" or several of them separated by commas (a Steam invitation carries all the host's addresses)
B.Join = function(sAddr, sPassword)
  local t, sSteam = {}, nil
  for sPart in (tostring(sAddr or "") .. ","):gmatch("([^,]*),") do
    local a = sPart:gsub("^%s+", ""):gsub("%s+$", "")
    local id = a:match("^[Ss][Tt][Ee][Aa][Mm]:(%d+)$")
    if id and #id >= 15 and #id <= 20 then sSteam = sSteam or id
    else
      local h, p = MPZ.Menu.Address(a)
      if h then t[#t + 1] = { h = h, p = p or MPZ.Menu.Port() } end
    end
  end
  -- through Steam first (it goes through any router); the addresses afterwards, if Steam's network does not answer
  if sSteam and N.steamnet then
    local ok, nPort = pcall(N.steamnet, 2, sSteam)
    L("steam network to " .. sSteam .. " -> " .. tostring(ok and nPort))
    if ok and nPort and nPort > 0 then table.insert(t, 1, { h = "127.0.0.1", p = nPort, steam = true }) B.bSteamNet = true end
  end
  if #t == 0 and sSteam then B.sError = T("Steam n'est pas disponible pour rejoindre par son réseau : entrez l'adresse de l'hôte.", "Steam's network is not available: enter the host's address.") return false end
  if #t == 0 then B.sError = T("Cette adresse n'est pas valide. Exemple : 192.168.1.20 ou 192.168.1.20:47800", "This address is not valid. Example: 192.168.1.20 or 192.168.1.20:47800") return false end
  local K = link()
  if K.sRole then K.Stop() end
  B.Reset()
  -- the guest's password is only for this game: the one kept in config.lua is the one this player asks as a host
  B.tTry = { t = t, i = 1, tStart = now(), tSince = now(), nMax = t[1].steam and 70 or 40 }
  K.bAsked = false
  L("join: " .. tostring(K.Start("guest", t[1].h, t[1].p, field(sPassword or "", 60))))
  B.sJoinVia = t[1].steam and "Steam" or nil
  local tLast = t[1].steam and (t[2] or nil) or t[1]
  if sSteam then cfg().last = "steam:" .. sSteam
  elseif tLast then cfg().last = tLast.h .. (tLast.p ~= MPZ.Menu.Port() and (":" .. tLast.p) or "") end
  MPZ.Menu.Save()
  setPhase("connecting")
  return true
end
-- leaves the lobby or the game (host: closes it for the guest too)
B.Leave = function(sWhy)
  local K = link()
  local bGuest = K.sRole == "guest"
  if K.sRole == "host" then send("LOBBY|CLOSED|" .. field(sWhy or "closed")) steamPresence(false)
  elseif bGuest then send("BYE|left") end
  if K.sRole then L("leave: " .. tostring(K.Stop())) end
  B.Reset()
  if bGuest then B.ToMenu(false) end
end
-- a guest out of the game goes back to the main menu: the zoo it is in is the host's, not one of its own
B.ToMenu = function(bSayWhy)
  if B.bAtMenu or atMenu() then return end
  B.bReopen = bSayWhy and true or false
  -- as the pause menu's "return to the main menu" does, without saving (the zoo is the host's)
  local ok, err = pcall(function()
    local hud = api.world.GetScript(api.world.GetActive()):GetHUD()
    hud.saveAgent:OnPauseMenu_ReturnToStartScreen(hud, true, false)
  end)
  if not ok then L("pause menu's way failed (" .. tostring(err) .. "), direct return") ok, err = pcall(api.game.RequestReturnToStart) end
  L("guest back to the main menu -> " .. tostring(ok) .. " " .. tostring(err))
end
B.Start = function()
  local K, hud = link(), atMenu()
  if K.sRole ~= "host" or not hud or not B.nSave then return end
  for _, p in ipairs(guestList()) do
    if not p.bReady and not p.bNoName then B.sError = string.format(T("%s n'est pas encore prêt.", "%s is not ready yet."), p.sName) return end
  end
  send("LOBBY|START")
  sys(T("L'hôte lance la partie : chargement...", "The host starts the game: loading..."))
  B.bStarted = true
  setPhase("starting")
  local ok, err = pcall(hud.LoadZoo, hud, "userPark_" .. tostring(B.nSave), B.sMode ~= "ScenarioCareer" and (B.sMode or "Sandbox") or nil)   -- (a career: as it was saved, the game then opens the career's own hub)
  L("load save " .. tostring(B.nSave) .. " -> " .. tostring(ok) .. " " .. tostring(err))
  if not ok then B.sError = T("Le jeu n'a pas pu charger cette sauvegarde.", "The game could not load this savegame.") B.bStarted = false setPhase("lobbyHost") end
end

---------------------------------------------------------------- frames from the other player (called by link.lua and by the session)
-- a guest, by its slot: known from its first message on (link.lua), whatever else gets lost
local function peerIs(k, sName, bQuiet)
  local K = link()
  local sNew = (sName or "") ~= "" and cleanName(sName) or ""
  local p = B.tPeers[k]
  if not p or p.bNoName and sNew ~= "" then
    local bNoName = sNew == ""
    if sNew == "" then sNew = T("Invité", "Guest") .. " " .. k end
    B.tPeers[k] = { k = k, sName = sNew, bReady = p and p.bReady or false, bNoName = bNoName }
    if bQuiet then return end
    local bBack = B.tGone and B.tGone[sNew] and now() - B.tGone[sNew] < 1800
    if bBack then B.tGone[sNew] = nil end
    local s = string.format(bBack and T("%s est de retour dans la partie", "%s is back in the game") or T("%s a rejoint la partie", "%s joined the game"), sNew)
    sys(s)
    for _, j in ipairs(K.Guests()) do if j ~= k then K.SendTo(j, "CHAT|MPZoo|" .. s) end end
  elseif sNew ~= "" then B.tPeers[k].sName = sNew end
end
B.OnFrame = function(a, k)
  local K = link()
  k = k or 1
  if a[1] == "CHAT" then
    local sName, sText = cleanName(a[2]), field(table.concat(a, " ", 3), 300)
    B.Chat("msg", sName, sText)
    -- the host passes a guest's message on to the other guests
    if K.sRole == "host" then for _, j in ipairs(K.Guests()) do if j ~= k then K.SendTo(j, "CHAT|" .. field(sName, 24) .. "|" .. sText) end end end
    return
  end
  if a[1] ~= "LOBBY" then return end
  local c = a[2]
  if K.sRole == "host" then
    if c == "NAME" then
      peerIs(k, a[3])
      B.SendState()
    elseif c == "READY" and B.tPeers[k] then B.tPeers[k].bReady = a[3] == "1" B.SendState() end
  elseif K.sRole == "guest" then
    if c == "PLAYERS" then
      B.tOthers = {}
      for e in (tostring(a[3] or "") .. ";"):gmatch("([^;]*);") do
        local sName, sReady, sMe, sSt = e:match("^(.-)~(%d)~(%d)~?(%a?)$")
        if sName then B.tOthers[#B.tOthers + 1] = { sName = cleanName(sName), bReady = sReady == "1", bMe = sMe == "1", sSt = sSt } end
      end
    elseif c == "STATE" then
      B.sHostName, B.sHostSave = cleanName(a[3]), field(a[4], 80)
      B.tTry = nil
      if a[5] == "lobby" then if B.sPhase ~= "starting" then setPhase("lobbyGuest") end elseif B.sPhase ~= "game" then setPhase("starting") end
    elseif c == "WAIT" then
      if a[3] == "done" then
        if B.sWait then B.sWait = nil sys(T("Tout le monde a chargé le zoo : la partie reprend.", "Everybody loaded the zoo: the game goes on.")) end
      else
        local bNew = not B.sWait
        local tNames = {} for x in (tostring(a[5] or "") .. ","):gmatch("%s*([^,]+),") do tNames[#tNames + 1] = cleanName(x) end
        B.sWait = waitText(tNames, tonumber(a[3]) or 0, tonumber(a[4]) or 0, a[6] == "play")
        if bNew and K.sState == "idle" then sys(B.sWait) end
      end
    elseif c == "AWAY" then
      B.bHostAway = a[3] == "1"
      -- (somebody who waits for the zoo saw nothing happen, left, and began to wait again)
      if a[3] == "1" and not MPZ.bSession then
        B.Chat("sys", "MPZoo", T("L'hôte est dans le hub : le zoo vous est envoyé dès son retour. Restez connecté.", "The host is in the hub: you get the zoo as soon as they are back. Stay connected."))
        return
      end
      B.Chat("sys", "MPZoo", a[3] == "1" and T("L'hôte est dans le hub (marché, recherche…) : vos actions lui parviendront à son retour.",
        "The host is in the hub (market, research…): your actions reach them when they come back.")
        or T("L'hôte est revenu dans le zoo.", "The host is back in the zoo."))
    elseif c == "START" then
      setPhase("starting")
      sys(T("L'hôte lance la partie : chargement...", "The host starts the game: loading..."))
    elseif c == "CLOSED" then
      pcall(K.Stop)
      B.Reset()
      B.sError = T("L'hôte a fermé la partie.", "The host closed the game.")
      B.Chat("sys", "MPZoo", B.sError)
      B.ToMenu(true)
    end
  end
end
-- the guest opened the hub: what it does there stays on its side, the host's zoo comes back when it returns
B.GuestInHub = function()
  B.Chat("sys", "MPZoo", T("Vous êtes dans le hub : la partie continue pour les autres. Les animaux que vous envoyez au zoo (marché, stockage) seront partagés à votre retour : votre zoo deviendra le zoo commun, et les autres le chargeront une fois.",
    "You are in the hub: the game goes on for the others. The animals you send to the zoo (market, storage) will be shared when you come back: your zoo becomes the shared one, and the others load it once."))
end
-- a message of the game for everyone (the host passes it to its guests); bLocal: this game only
B.Announce = function(sFr, sEn, bLocal)
  local s = T(sFr, sEn)
  sys(s)
  if not bLocal and link().sRole == "host" then send("CHAT|MPZoo|" .. field(s, 300)) end
end
local function status(k) local K = link() local ok, s = pcall(function() return K.Status and K.Status(k) end) return ok and s or "p" end
B.Statuses = function() local t = {} for _, k in ipairs(link().Guests()) do t[#t + 1] = k .. status(k) end return table.concat(t, ",") end
B.SendState = function()
  local K = link()
  if K.sRole ~= "host" then return end
  send("LOBBY|STATE|" .. field(B.Name(), 24) .. "|" .. field(B.sSave or "", 80) .. "|" .. ((B.sPhase == "lobbyHost") and "lobby" or "game"))
  -- the list is the connections': nobody who left stays in it, nobody who is there is missing
  local tIn = {}
  for _, j in ipairs(K.Guests()) do tIn[j] = true if not B.tPeers[j] then peerIs(j, "", true) end end
  for j in pairs(B.tPeers) do if not tIn[j] then B.tPeers[j] = nil end end
  B.sStatus = B.Statuses()
  for _, j in ipairs(K.Guests()) do
    local t = {}
    for _, p in ipairs(guestList()) do t[#t + 1] = field(p.sName, 24):gsub("[~;]", " ") .. "~" .. (p.bReady and "1" or "0") .. "~" .. (p.k == j and "1" or "0") .. "~" .. status(p.k) end
    K.SendTo(j, "LOBBY|PLAYERS|" .. table.concat(t, ";"))
  end
end
-- the host's synchronisation: tLeft = the guests still loading the zoo (slots), nTotal = how many got it; bDone: over
B.OnWait = function(tLeft, nTotal, bDone, bPlay)
  local K = link()
  if bDone then
    B.sWait = nil
    if B.bWaitShown then B.bWaitShown = false sys(T("Tout le monde a chargé le zoo : la partie reprend.", "Everybody loaded the zoo: the game goes on.")) send("LOBBY|WAIT|done") end
    return
  end
  local tNames = {}
  for _, k in ipairs(tLeft) do tNames[#tNames + 1] = (B.tPeers[k] and B.tPeers[k].sName) or (T("Invité ", "Guest ") .. k) end
  if #tNames == 0 then return end
  local nReady = math.max(0, nTotal - #tNames)
  B.sWait = waitText(tNames, nReady, nTotal, bPlay)
  B.bWaitPlay = bPlay and true or false
  if not B.bWaitShown and B.sPhase == "game" then sys(B.sWait) end
  B.bWaitShown = true
  send("LOBBY|WAIT|" .. nReady .. "|" .. nTotal .. "|" .. field(table.concat(tNames, ", "), 200) .. (bPlay and "|play" or ""))
end
-- the link's news of the host's guests: one arrived (it still has to give its name) or left
-- sWhy: "left" (it said so), "too slow", "silent", "again" (the same player on a new connection), nil: the connection broke without a word;
-- sWas: what it was doing ("l" loading the zoo, "h" in the hub)
local function goneText(sName, sWhy, sWas)
  if sWhy == "left" then return string.format(T("%s a quitté la partie.", "%s left the game."), sName) end
  if sWhy == "again" then return string.format(T("%s s'est reconnecté : son ancienne connexion est fermée.", "%s connected again: the old connection is closed."), sName) end
  if sWhy == "too slow" then return string.format(T("%s a été déconnecté : son chargement du zoo a pris trop de temps. Son jeu se reconnecte tout seul.", "%s was disconnected: loading the zoo took too long. Their game connects again by itself."), sName) end
  local sDoing = sWas == "l" and T(" pendant le chargement du zoo", " while loading the zoo") or sWas == "h" and T(" dans le hub", " while in the hub") or ""
  if sWhy == "silent" then return string.format(T("%s a été déconnecté%s : son jeu ne répond plus depuis 45 secondes (bloqué, ou réseau coupé).", "%s was disconnected%s: no answer from their game for 45 seconds (frozen, or the network is down)."), sName, sDoing) end
  return string.format(T("%s a été déconnecté%s : la connexion s'est coupée d'un coup (jeu planté ou fermé, ou réseau coupé).", "%s was disconnected%s: the connection broke off (their game crashed or was closed, or the network went down)."), sName, sDoing)
end
-- somebody the host did not let in: told in the host's window, where nobody knew
B.OnRefused = function(sName, sWhy, sTheirs)
  sName = (sName or "") ~= "" and cleanName(sName) or T("Un joueur", "A player")
  local s = sWhy == "version" and string.format(T("%s n'a pas pu rejoindre : MPZoo %s chez lui, %s ici. Installez la même version.", "%s could not join: they have MPZoo %s, you have %s. Install the same version."), sName, field(sTheirs, 30), tostring(MPZ.sVersion))
    or sWhy == "password" and string.format(T("%s n'a pas pu rejoindre : mauvais mot de passe.", "%s could not join: wrong password."), sName)
    or string.format(T("%s n'a pas pu rejoindre : la partie est complète.", "%s could not join: the game is full."), sName)
  if s ~= B.sRefused or now() - (B.tRefusedAt or -99) > 60 then B.sRefused, B.tRefusedAt = s, now() sys(s) end   -- (that player's game tries again and again)
end
B.OnPeer = function(k, bArrived, sName, sWhy, sWas)
  if bArrived then
    if sName and sName ~= "" then peerIs(k, sName) end
    B.SendState()
    return
  end
  local p = B.tPeers[k]
  if not p then return end
  B.tPeers[k] = nil
  if sWhy ~= "left" and sWhy ~= "again" then B.tGone = B.tGone or {} B.tGone[p.sName] = now() end
  local s = goneText(p.sName, sWhy, sWas)
  sys(s)
  for _, j in ipairs(link().Guests()) do link().SendTo(j, "CHAT|MPZoo|" .. s) end
  B.SendState()
end

---------------------------------------------------------------- what the page asks
local tUi = {}
tUi.open = function(sKeep)
  B.bOpen = true
  if sKeep ~= "keep" then B.sError = nil end
  local s = MPZ.Menu.Text(2)   -- the clipboard, only looked at for an address
  B.sClip = MPZ.Menu.Address(s) and s or nil
  push("MPZ.saves(" .. json(B.Saves()) .. ")")
end
tUi.shut = function() B.bOpen = false B.tShut = now() end
tUi.panel = function(s) B.bPanel = s == "1" if not B.bPanel then B.tShut = now() end end
-- Escape was pressed in the game -> true: it closed the window (or the page just did, with that same press)
B.Escape = function()
  if MPZ.Report and MPZ.Report.bForm then   -- the report's form is over the panel: it alone closes
    push("MPZ.close()")
    B.tShut = now()
    return true
  end
  if B.bAtMenu and B.bOpen or not B.bAtMenu and B.bPanel and link().sRole then
    B.bOpen, B.bPanel, B.tShut = false, false, now()
    push("MPZ.close()")
    return true
  end
  return B.tShut ~= nil and now() - B.tShut < 0.3
end
tUi.name = function(s) s = cleanName(s) if s ~= "" and s ~= B.sName then B.sName = s cfg().name = s MPZ.Menu.Save() if link().bUp then if link().sRole == "host" then B.SendState() else send("LOBBY|NAME|" .. field(s, 24)) end end end end
tUi.host = function(s, p, m) B.sError = nil B.Host(tonumber(s) or 0, p, m) end
tUi.start = function() B.sError = nil B.Start() end
tUi.join = function(s, p) B.sError = nil B.Join(s, p) end
tUi.leave = function() B.sError = nil B.Leave("closed") end
tUi.ready = function(s) B.bReady = s == "1" send("LOBBY|READY|" .. (B.bReady and "1" or "0")) end
tUi.chat = function(s) B.Say(s) end
tUi.invite = function() B.sError = nil B.Invite() end
tUi.stopwait = function() local K = link() if K.sRole == "host" and K.StopWaiting and K.tWait then
  -- one click threw the players still loading out of the game, and they had to load everything again: a second one is asked for
  if not B.tStopAsk or now() - B.tStopAsk > 15 then
    B.tStopAsk = now()
    sys(T("Attention : cela déconnecte les joueurs qui chargent encore, et ils devront tout recharger. Cliquez encore une fois pour confirmer.",
      "Careful: this disconnects the players still loading, and they will have to load everything again. Click once more to confirm."))
    return
  end
  B.tStopAsk = nil
  local n = K.StopWaiting("the host stopped waiting")
  if n > 0 then sys(T("Vous avez arrêté d'attendre : la partie reprend. Les joueurs écartés pourront revenir.", "You stopped waiting: the game goes on. The players left out can come back.")) end
end end
tUi.report = function() if MPZ.Report then L("report -> " .. tostring(MPZ.Report.Open())) end end
tUi.reportsend = function(s) if MPZ.Report then MPZ.Report.Send(s) end end
tUi.reportshut = function() B.tShut = now() if MPZ.Report then MPZ.Report.Close() end end
tUi.resync = function() if link().sRole then sys(T("Resynchronisation demandée.", "Resynchronisation requested.")) L("resync -> " .. tostring(link().Resync("asked by the button"))) end end
tUi.hello = function() MPZ.Menu.OnPage("hello") end
tUi.card = function() MPZ.Menu.OnPage("card") end
tUi.err = function(s) L("page error: " .. tostring(s)) end
tUi.log = function(s) L("page: " .. tostring(s)) end
B.OnUi = function(s)
  local a = {}
  for part in (s .. "\31"):gmatch("(.-)\31") do a[#a + 1] = part end
  local f = tUi[a[1]]
  if f then local ok, err = pcall(f, a[2], a[3], a[4]) if not ok then L("ui " .. tostring(a[1]) .. " error " .. tostring(err)) end end
end

---------------------------------------------------------------- per-frame work
local tErr = { ["wrong password"] = { "L'hôte a refusé le mot de passe. Entrez celui qu'il vous a donné dans « Rejoindre une partie ».", "The host refused the password. Enter the one they gave you in \"Join a game\"." } }
local function linkError(s)
  s = tostring(s or "")
  if tErr[s] then return T(tErr[s][1], tErr[s][2]) end
  local sHost, sMine = s:match("^version (%S+) here, (%S+) there")   -- (told by the host: "here" is its own)
  if sHost then return T("L'hôte et vous n'avez pas la même version de MPZoo : l'hôte a la " .. sHost .. ", vous la " .. sMine .. ". Installez la même.",
    "The host and you do not have the same MPZoo version: the host has " .. sHost .. ", you have " .. sMine .. ". Install the same one.") end
  local sTheirs = s:match("^version mismatch: (.+)")
  if sTheirs then return T("Un joueur a été refusé : il a MPZoo " .. sTheirs .. ", vous avez " .. tostring(MPZ.sVersion) .. ".", "A player was refused: they have MPZoo " .. sTheirs .. ", you have " .. tostring(MPZ.sVersion) .. ".") end
  if s:find("^version") then return T("L'hôte et vous n'avez pas la même version de MPZoo : installez tous les deux la dernière.", "The host and you do not have the same MPZoo version: both install the latest.") end
  return s
end
-- the game this version of MPZoo was tested with, by the size of its executable: after an update of the game the players are told
B.nGameTested = 450805760
B.Notice = function()
  if B.sNotice == nil then
    local ok, n = pcall(function() return N.fsize(MPZ.sGame .. "PlanetZoo2.exe") end)
    B.sNotice = ""
    if ok and type(n) == "number" and n > 0 and n ~= B.nGameTested then
      L("this game (" .. n .. " bytes) is not the one tested (" .. B.nGameTested .. ")")
      B.sNotice = T("Planet Zoo 2 a changé de version : MPZoo n'a pas encore été essayé avec celle-ci. Sauvegardez votre zoo avant de jouer à plusieurs, et cherchez une mise à jour de MPZoo.",
        "Planet Zoo 2 changed version: MPZoo has not been tested with this one yet. Save your zoo before playing together, and look for an MPZoo update.")
    end
  end
  return B.sNotice
end
B.State = function()
  local K = link()
  local t = { phase = B.sPhase, role = K.sRole or "", where = B.bAtMenu and "menu" or "game", name = B.Name(), version = tostring(MPZ.sVersion),
    wait = B.sWait or "", waitplay = B.bWaitPlay and true or false, error = B.sError or "", notice = B.Notice(), hostpass = cfg().password or "", up = K.bUp and true or false, link = tostring(K.sState), port = MPZ.Menu.Port(), ready = B.bReady and true or false,
    save = (K.sRole == "host" and B.sSave or B.sHostSave) or "", clip = B.sClip or "", last = cfg().last or "", fr = MPZ.Menu.T(true, false),
    steam = N.steam and true or false, session = MPZ.bSession and true or false }
  local p = { bList = true }
  if K.sRole == "host" then
    p[1] = { name = B.Name(), host = true, me = true, ready = true }
    for _, g in ipairs(guestList()) do p[#p + 1] = { name = g.sName, host = false, me = false, ready = g.bReady, up = true, st = status(g.k) } end
    local a = { bList = true }
    for _, x in ipairs(MPZ.Menu.MyAddresses()) do a[#a + 1] = x end
    t.addrs = a
    t.steamid = B.bSteamNet and steamId() or ""
  elseif K.sRole == "guest" then
    if B.sHostName then p[1] = { name = B.sHostName, host = true, me = false, ready = true, up = K.bUp and true or false, st = B.bHostAway and "h" or (K.tPeers and K.tPeers[1] and K.tPeers[1].tHeard and now() - K.tPeers[1].tHeard > 12) and "s" or "p" } end
    if B.tOthers and #B.tOthers > 0 then
      for _, g in ipairs(B.tOthers) do p[#p + 1] = { name = g.bMe and B.Name() or g.sName, host = false, me = g.bMe, ready = g.bMe and (B.bReady and true or false) or g.bReady,
        st = not K.bUp and "u" or g.sSt or "" } end   -- (without the host, nothing is known of the others)
    else p[#p + 1] = { name = B.Name(), host = false, me = true, ready = B.bReady and true or false } end
    t.peer = B.sJoinVia and T("l'hôte par Steam", "the host through Steam") or tostring(K.sPeer or "")
  end
  t.players = p
  return t
end
B.Tick = function()
  B.nTick = (B.nTick or 0) + 1
  if not N.js_take then return end
  -- 1. what the page said
  local n = N.js_take()
  if n and n > 0 then for s in (big(n) .. "\30"):gmatch("(.-)\30") do if s ~= "" then B.OnUi(s) end end end
  -- the tunnel through Steam's network, every frame
  if B.bSteamNet and N.steamnet then
    local ok, r = pcall(N.steamnet, 3)
    if ok and r ~= B.nSteamState then B.nSteamState = r L("steam network state " .. tostring(r)) end
    if not link().sRole then pcall(N.steamnet, 4) B.bSteamNet = false B.nSteamState = nil B.tSteamOff = now() L("steam network stopped") end
  elseif B.tSteamOff and N.steamnet then   -- a few more seconds: Steam delivers the last frames, then the listen socket goes
    pcall(N.steamnet, 3)
    if now() - B.tSteamOff > 7 then B.tSteamOff = nil end
  end
  if B.nTick % 10 ~= 0 then return end
  local K, t = link(), now()
  local hud = atMenu()
  local bWas = B.bAtMenu
  B.bAtMenu = hud ~= nil and not (link().InHub and link().InHub())   -- the planet hub is not the main menu
  -- 2. the link, as the lobby sees it
  if K.sRole == "guest" then
    if K.bUp and not B.bSaidName then B.bSaidName = true send("LOBBY|NAME|" .. field(B.Name(), 24)) send("LOBBY|READY|" .. (B.bReady and "1" or "0")) end
    if not K.bUp then B.bSaidName = false end
    if K.sLastError and (B.sPhase == "connecting" or B.sPhase == "lobbyGuest") then   -- refused by the host
      local s = linkError(K.sLastError)
      pcall(K.Stop) B.Reset() B.sError = s
    elseif B.sPhase == "connecting" and B.tTry and not K.bUp then
      local y = B.tTry
      if t - y.tStart > (y.nMax or 40) then
        local sTo = y.t[1].steam and T("l'hôte par Steam", "the host through Steam") or y.t[1].h
        pcall(K.Stop) B.Reset()
        B.sError = string.format(T("Connexion impossible à %s. Vérifiez l'adresse, que l'hôte a bien ouvert un salon et que son port est accessible.",
          "Could not connect to %s. Check the address, that the host opened a lobby and that its port can be reached."), sTo)
      elseif #y.t > 1 and t - y.tSince > (y.t[y.i].steam and 25 or 6) then   -- the next way to the host
        y.i = y.i % #y.t + 1 y.tSince = t
        K.sPeer, K.nPort, K.tRetry, K.nTries = y.t[y.i].h, y.t[y.i].p, 0, 0
        B.sJoinVia = y.t[y.i].steam and "Steam" or nil
        L("trying " .. (y.t[y.i].steam and "Steam" or y.t[y.i].h))
      end
    elseif B.sPhase == "lobbyGuest" and not K.bUp and not B.tLost then B.tLost = t
    elseif K.bUp then B.tLost = nil end
    if B.tLost and t - B.tLost > 20 and B.sPhase == "lobbyGuest" then
      pcall(K.Stop) B.Reset() B.tLost = nil
      B.sError = T("Connexion à l'hôte perdue.", "Connection to the host lost.")
    end
    if (K.sState == "receiving" or K.sState == "loading") and B.sPhase ~= "game" then setPhase("starting") end
    if B.sPhase == "game" or B.sPhase == "starting" then
      if K.bUp then
        if B.bSaidLost then B.bSaidLost = nil sys(T("Reconnecté à l'hôte.", "Connected to the host again.")) end
        B.bWasUp = true
      elseif B.bWasUp and K.sLastError ~= "too slow" then
        B.bWasUp, B.bSaidLost = nil, true
        sys(K.sLostWhy == "silent" and T("Connexion à l'hôte perdue : son jeu ne répond plus depuis 45 secondes. Nouvelles tentatives…", "Connection to the host lost: no answer from their game for 45 seconds. Trying again…")
          or T("Connexion à l'hôte perdue : elle s'est coupée d'un coup (jeu de l'hôte planté ou fermé, ou réseau coupé). Nouvelles tentatives…", "Connection to the host lost: it broke off (the host's game crashed or was closed, or the network went down). Trying again…"))
      end
    else B.bWasUp, B.bSaidLost = nil, nil end
    -- the host stopped waiting for this game's loading: it comes back by itself (the zoo is sent to it again)
    if K.sLastError == "too slow" then
      K.sLastError = nil
      sys(T("Votre chargement a pris trop de temps : la partie a repris sans vous. Reconnexion…", "Your loading took too long: the game went on without you. Reconnecting…"))
    end
  elseif K.sRole == "host" then
    if t - (B.tState or 0) > 10 or B.Statuses() ~= B.sStatus then B.tState = t B.SendState() end
  elseif B.sPhase ~= "none" then B.Reset() end
  -- a link started by config.lua (the launcher's command line, the automatic tests): no lobby, the old behaviour
  if K.sRole and B.sPhase == "none" then B.bLegacy = true setPhase("legacy") end
  if not K.sRole then B.bLegacy = false end
  -- back on the main menu from the zoo: the multiplayer game is over (for the guest too when the host does it)
  if K.sRole and not B.bLegacy and B.bAtMenu and B.sPhase == "game" and K.sState == "idle" then
    B.tMenuSince = B.tMenuSince or t
    if t - B.tMenuSince > 3 then B.tMenuSince = nil B.Leave("the host left the game") return end
  else B.tMenuSince = nil end
  if K.sRole and not B.bAtMenu and (MPZ.bSession or K.sState ~= "idle") and B.sPhase ~= "game" then
    setPhase("game")
    if K.sRole == "host" then B.SendState() end
  end
  -- the players' names, for the launcher alone: it puts "Player 1", "Player 2"... in their place before a report leaves (Names in Report.cs)
  if K.sRole then
    local s = B.Name()
    for _, g in ipairs(guestList()) do s = s .. "|" .. g.sName end
    if K.sRole == "guest" then s = s .. "|" .. (B.sHostName or "") for _, g in ipairs(B.tOthers or {}) do s = s .. "|" .. g.sName end end
    if s ~= B.sNamesSaid or t - (B.tNamesSaid or 0) > 600 then B.sNamesSaid, B.tNamesSaid = s, t L("names: " .. s) end
  end
  -- 3. an invitation accepted in Steam (asked every second)
  if N.steam and (B.nTick % 60) == 0 and (B.bAtMenu or K.sRole) then
    local ok, m = pcall(N.steam, 6)
    if ok and m and m > 0 then
      local s = big(m)
      L("steam invitation: " .. s)
      if K.sRole then sys(T("Invitation Steam ignorée : vous êtes déjà dans une partie.", "Steam invitation ignored: you are already in a game."))
      elseif B.Join(s) then push("MPZ.open()") end
    end
  end
  -- back on the main menu after a game the host closed: the window says why
  if B.bReopen and B.bAtMenu and MPZ.Menu.bPage and B.nTick % 60 == 0 then B.bReopen = false push("MPZ.open(true)") end
  -- 4. the page
  local s = json(B.State())
  if s ~= B.sPushed then B.sPushed = s push("MPZ.set(" .. s .. ")") end
end
-- the page was (re)installed: it knows nothing yet
B.PageReset = function()
  B.sPushed, B.bPanel, B.bOpen = nil, false, false
  if MPZ.Report then pcall(MPZ.Report.Close) end
  for _, c in ipairs(B.tChat) do push("MPZ.chat(" .. json(c) .. ")") end
end
return "lobby ready"
