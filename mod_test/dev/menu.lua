-- menu.lua: the multiplayer menu of the game's main menu.
--
-- A "Multiplayer" card is added to the cards of the main menu: host a game, join a game, stop. The main menu is a web
-- page of the game's interface; the card is added to it by a short script run in that page through the JavaScript engine
-- shipped with the game (see mpzoo.c: V8's public API only, no file and no code of the game is modified). The card
-- tells the mod about a click by an interface event of its own.
-- If the card cannot be installed (another version of the engine...), the same dialog opens from the "Sandbox" card.
-- Nothing has to be typed in the game: the host's address is the one copied to the clipboard (the host reads it in this
-- menu and sends it to their friend), or the last one used, or the one set in the launcher. The clipboard is only read
-- when the dialog opens, and only kept if it looks like an address.
local global = _G
local api, pcall, tostring, tonumber, type, pairs, ipairs, string, table = global.api, global.pcall, global.tostring, global.tonumber,
  global.type, global.pairs, global.ipairs, global.string, global.table
local MPZ = global.MPZ
local M = MPZ.Menu or {}
MPZ.Menu = M
local function L(s) MPZ.log("MENU " .. tostring(s)) end

---------------------------------------------------------------- texts
local function french()
  if M.bFrench == nil then
    local ok, s = pcall(api.localisation.GetLocalisedText, "Cancel")
    M.bFrench = ok and s == "Annuler"
  end
  return M.bFrench
end
local function T(fr, en) return french() and fr or en end
-- a text shown as it is by the game's interface (which otherwise looks every text up in its translations)
local function lit(s) return "[STRING_LITERAL:Value=|" .. tostring(s):gsub("[|%[%]]", " ") .. "|]" end

---------------------------------------------------------------- small texts from the library (clipboard, addresses)
local function text(k)
  local N = MPZ.N
  if not (N and N.text and N.text_word) then return "" end
  local n, t = N.text(k), {}
  if not n or n <= 0 then return "" end
  for i = 0, (n - 1) // 8 do t[#t + 1] = string.pack("<i8", N.text_word(i)) end
  return table.concat(t):sub(1, n)
end
-- "address" or "address:port" -> address, port (nil when the text is not an address)
M.Address = function(s)
  s = tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local sHost, sPort = s:match("^([%w%.%-]+):(%d+)$")
  if not sHost then sHost = s:match("^([%w%.%-]+)$") end
  if not sHost or #sHost > 80 or not sHost:find("%.") or sHost:find("%.%.") or sHost:find("^[%.%-]") or sHost:find("[%.%-]$") then return nil end
  local a, b, c, d = sHost:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if sHost:find("^[%d%.]+$") then   -- digits only: it must be a complete IPv4 address
    if not a or tonumber(a) > 255 or tonumber(b) > 255 or tonumber(c) > 255 or tonumber(d) > 255 then return nil end
  elseif not sHost:find("%a") then return nil end
  local nPort = sPort and tonumber(sPort) or nil
  if nPort and (nPort < 1 or nPort > 65535) then return nil end
  return sHost, nPort
end
-- this PC's addresses, the ones of a home network first
M.MyAddresses = function()
  local tHome, tOther = {}, {}
  for a in (text(3) .. ","):gmatch("([^,]+),") do
    local x, y = a:match("^(%d+)%.(%d+)%.")
    x, y = tonumber(x), tonumber(y)
    if x == 127 or (x == 169 and y == 254) then
    elseif x == 192 and y == 168 or x == 10 or (x == 172 and y >= 16 and y <= 31) then tHome[#tHome + 1] = a
    else tOther[#tOther + 1] = a end
  end
  for _, a in ipairs(tOther) do tHome[#tHome + 1] = a end
  return tHome
end

---------------------------------------------------------------- configuration kept between two runs
local function config() MPZ.tConfig = MPZ.tConfig or {} return MPZ.tConfig end
local function port() return tonumber(config().port) or 47800 end
local function quoted(s) return '"' .. tostring(s or ""):gsub('[\\"%c]', "") .. '"' end
-- the launcher's choices are kept as they are; only the last address joined from the game is added
M.Save = function()
  local c, t = config(), {}
  if c.role then t[#t + 1] = "role = " .. quoted(c.role) end
  if c.peer then t[#t + 1] = "peer = " .. quoted(c.peer) end
  t[#t + 1] = "port = " .. tostring(port())
  t[#t + 1] = "password = " .. quoted(c.password)
  if c.last then t[#t + 1] = "last = " .. quoted(c.last) end
  if c.name and c.name ~= "" then t[#t + 1] = "name = " .. quoted(c.name) end
  if c.reportshare == false then t[#t + 1] = "reportshare = false" end   -- this player keeps its log out of the others' problem reports
  local s = "-- written by MPZoo (launcher and in-game menu)\nreturn { " .. table.concat(t, ", ") .. " }\n"
  local ok, r = pcall(MPZ.N.file_write, "config.lua", s)
  L("config saved -> " .. tostring(ok and r))
end

---------------------------------------------------------------- actions
M.Host = function()
  local K = MPZ.Link
  if K.sRole ~= "host" then
    if K.sRole then K.Stop() end
    L("host: " .. tostring(K.Start("host", nil, port(), config().password)))
  end
end
M.Join = function(sHost, nPort)
  local K = MPZ.Link
  if K.sRole then K.Stop() end
  K.bAsked = false
  L("join: " .. tostring(K.Start("guest", sHost, nPort or port(), config().password)))
  config().last = sHost .. (nPort and nPort ~= port() and (":" .. nPort) or "")
  M.Save()
end
M.Leave = function() L("leave: " .. tostring(MPZ.Link.Stop())) end

---------------------------------------------------------------- the dialog
-- the addresses that can be joined without typing: the clipboard's, the last one, the launcher's
local function candidates()
  local t, tSeen = {}, {}
  local function add(s)
    local h, p = M.Address(s)
    if h then local k = h .. ":" .. tostring(p or port()) if not tSeen[k] then tSeen[k] = true t[#t + 1] = { sHost = h, nPort = p } end end
  end
  add(text(2)) add(config().last) add(config().peer)
  return t
end
local function shown(c) return c.sHost .. (c.nPort and (":" .. c.nPort) or "") end

M.Data = function(bCard)
  local K = MPZ.Link
  local tItems, tAct, sLabel = {}, {}, nil
  local function item(id, s, fn) tItems[#tItems + 1] = { id = id, label = lit(s) } tAct[id] = fn end
  if K.sRole == "host" then
    local sAddr = table.concat(M.MyAddresses(), T(" ou ", " or "))
    sLabel = T("Vous hébergez une partie. ", "You are hosting a game. ")
      .. (K.bUp and T("Votre invité est connecté. ", "Your guest is connected. ") or T("En attente de votre invité. ", "Waiting for your guest. "))
      .. T("Adresse à lui donner : ", "Address to give them: ") .. (sAddr ~= "" and sAddr or "?") .. T(" (port ", " (port ") .. port() .. "). "
      .. (bCard and T("Chargez maintenant un zoo comme d'habitude (Reprendre, Mes sauvegardes, Bac à sable) : il le recevra dès que vous y serez.",
                      "Now load a zoo as usual (Resume, My saves, Sandbox): they receive it as soon as you are in it.")
                or T("Choisissez un zoo : il le recevra dès que vous y serez.", "Choose a zoo: they receive it as soon as you are in it."))
    if not bCard then item("mpz_go", T("Choisir un zoo", "Choose a zoo"), "go") end
    item("mpz_stop", T("Arrêter le multijoueur", "Stop multiplayer"), M.Leave)
  elseif K.sRole == "guest" then
    sLabel = T("Vous rejoignez ", "You are joining ") .. tostring(K.sPeer) .. ". "
      .. (K.bUp and T("Connecté : le zoo de l'hôte se charge tout seul dès qu'il est dans sa partie. Restez sur ce menu.",
                      "Connected: the host's zoo loads by itself as soon as they are in their game. Stay on this menu.")
                 or T("Connexion en cours… Vérifiez l'adresse, et que l'hôte a bien lancé sa partie.",
                      "Connecting… Check the address, and that the host has started their game."))
    item("mpz_stop", T("Quitter la partie multijoueur", "Leave the multiplayer game"), M.Leave)
  else
    local tC = candidates()
    sLabel = T("Jouez à deux dans le même zoo avec MPZoo. L'hôte choisit un zoo ; l'invité reste sur ce menu et le reçoit. ",
               "Play together in the same zoo with MPZoo. The host chooses a zoo; the guest stays on this menu and receives it. ")
      .. (#tC == 0 and T("Pour rejoindre : copiez l'adresse que l'hôte vous a envoyée (Ctrl+C), puis rouvrez ce menu.",
                         "To join: copy the address the host sent you (Ctrl+C), then open this menu again.") or "")
    if not bCard then item("mpz_solo", T("Jouer seul", "Play alone"), "go") end
    item("mpz_host", T("Héberger une partie", "Host a game"), function() M.Host() return "again" end)
    for i = 1, global.math.min(#tC, 2) do
      local c = tC[i]
      item("mpz_join" .. i, T("Rejoindre ", "Join ") .. shown(c), function() M.Join(c.sHost, c.nPort) return "again" end)
    end
  end
  item("mpz_close", T("Fermer", "Close"), nil)
  return { header = lit(T("Multijoueur", "Multiplayer")), label = lit(sLabel), items = tItems }, tAct
end

-- opens the dialog; fnGo continues to the game's own sandbox screen
M.Open = function(hud, fnGo, bCard)
  local tData, tAct = M.Data(bCard)
  M.nOpened = (M.nOpened or 0) + 1
  hud:RunPrompt(tData, function(_, sID)
    hud.bPromptOpen = false
    local a = tAct[sID]
    L("choice " .. tostring(sID))
    local r = a
    if type(a) == "function" then local ok, x = pcall(a) r = ok and x or nil if not ok then L("action error: " .. tostring(x)) end end
    if r == "go" then fnGo()
    elseif r == "again" then M.hudAgain, M.fnAgain, M.bAgainCard = hud, fnGo, bCard   -- shown again on the next frame, with the new state
    elseif not bCard then
      -- the interface page has already slid to its sandbox panel by itself: back to the home cards
      local ok, err = pcall(function() hud.uiHUD:ConnectionErrorSetFrontendHome() end)
      if not ok then L("back to the home cards failed: " .. tostring(err)) end
    end
  end)
end
-- called every frame by boot.lua
M.Tick = function()
  M.nTick = (M.nTick or 0) + 1
  if M.nTick % 5 == 0 then local ok, err = pcall(M.Card) if not ok and err ~= M.sCardErr then M.sCardErr = err L("card error: " .. tostring(err)) end end
  if M.nTick % (M.hudHooked and 20 or 5) == 0 then local ok, err = pcall(M.Hook) if not ok and err ~= M.sHookErr then M.sHookErr = err L("hook error: " .. tostring(err)) end end
  if M.nTick % 60 == 7 and MPZ.Link and MPZ.Link.sRole then pcall(M.HookZooEscape) end
  if M.hudAgain then
    local hud, fn = M.hudAgain, M.fnAgain
    M.hudAgain, M.fnAgain = nil, nil
    local ok, err = pcall(M.Open, hud, fn, M.bAgainCard)
    if not ok then L("reopen error: " .. tostring(err)) end
  end
end

---------------------------------------------------------------- the multiplayer window of the interface page
M.T, M.Text, M.Config, M.Port = T, text, config, port
-- Asks the library to run ui.lua's script in the game's interface page: the Multiplayer card, the menu, the lobby and
-- the panel shown in a zoo. Tried a few times while the interface's engine is not found yet.
M.Card = function()
  if M.bJs or M.bOff or (M.nJsTries or 0) >= 20 then return end
  -- only once the main menu is there: its page runs, so the interface's JavaScript engine is initialised
  -- (it was 120 turns, then 60 more: the card came about four seconds after the others)
  if not M.hudHooked or M.nHookTick == nil or M.nTick - M.nHookTick < 10 or M.nTick < (M.nNextTry or 0) then return end
  -- never while the game changes world (a zoo being loaded or left): a precaution, no crash was traced to it. The game must
  -- have been quiet for 10 turns.
  local okQ, bQuiet = pcall(function()
    local sW = tostring(api.world.GetActive())
    if api.game.IsInWorldSwitch and api.game.IsInWorldSwitch() then return false end
    if sW ~= "sandbox" and not sW:find("startscreen", 1, true) then return false end
    return not api.game.GetEnvironment():RequireInterface("Interfaces.IParkLoadSaveManager"):HasPendingParkLoad()
  end)
  if not (okQ and bQuiet) then M.nQuietFrom = nil return end
  M.nQuietFrom = M.nQuietFrom or M.nTick
  if M.nTick - M.nQuietFrom < 10 then return end
  local N = MPZ.N
  if not (N and N.js_init and N.js_set and N.js_push) then M.nJsTries = 20 return end
  M.nJsTries = (M.nJsTries or 0) + 1
  M.nNextTry = M.nTick + 60
  local r = N.js_init()
  if r and r >= 1 then
    local okU, fnUi = pcall(global.dofile, MPZ.sBase .. "ui.lua")
    if not okU or type(fnUi) ~= "function" then L("ui.lua could not be read: " .. tostring(fnUi)) M.nJsTries = 20 return end
    M.bJs = true
    L("window script handed to the interface -> " .. tostring(N.js_set(1, fnUi(french()))) .. " (engine " .. tostring(r) .. ")")
  elseif M.nJsTries == 1 or M.nJsTries == 20 then
    L("interface engine not available (" .. tostring(r) .. "), try " .. M.nJsTries)
  end
end
-- the page says so when its script runs and when the card is in place (see lobby.lua)
M.OnPage = function(sWhat)
  if sWhat == "hello" then M.bPage = true L("multiplayer window installed") if MPZ.Lobby then MPZ.Lobby.PageReset() end
  elseif sWhat == "card" and not M.bCard then M.bCard = true L("Multiplayer card in place") end
end

---------------------------------------------------------------- hook on the Sandbox card
M.Escape = function() local B = MPZ.Lobby local ok, b = pcall(function() return B and B.Escape and B.Escape() end) return ok and b == true end
-- in a zoo: the game's Escape goes through one function of the zoo's own handler, once per press (its last argument: another key, the one that
-- cancels or deletes). Every zoo has a new handler, and loads that file again (real game, 26/12/2026): it is swapped on the handler itself.
M.HookZooEscape = function()
  local h = api.world.GetScript(api.world.GetActive()).escapeHandler
  if type(h) ~= "table" or global.rawget(h, "_HandleCancelOrSettings") ~= nil then return end
  local f = h._HandleCancelOrSettings
  if type(f) ~= "function" then return end
  global.rawset(h, "_HandleCancelOrSettings", function(self, bModes, bClose, bOpen, bDelete, ...)
    if not bDelete and M.Escape() then return end
    return f(self, bModes, bClose, bOpen, bDelete, ...)
  end)
  L("Escape closes the panel in this zoo")
end
M.OnMode = function(hud, sMode, ...)
  -- with the Multiplayer card in place, the Sandbox card is the game's own again
  if sMode ~= "sandbox" or M.bOff or not MPZ.Link or M.bCard then return M.fnOrig(hud, sMode, ...) end
  local tArgs = { ... }
  local function go() return M.fnOrig(hud, sMode, table.unpack(tArgs)) end
  local ok, err = pcall(M.Open, hud, go)
  if not ok then L("menu error, sandbox opened as usual: " .. tostring(err)) return go() end
end
-- The game registers its own handler when the main menu is built, so the handler is swapped on the menu itself, each
-- time a new one is built (at start, and whenever the player comes back from a zoo).
M.Hook = function()
  local ok, B = pcall(global.require, "StartScreen.Shared.BaseStartScreenMode")
  if not ok or type(B) ~= "table" then return end
  local ok2, mode = pcall(B.GetCurrentMode)
  local hud = ok2 and type(mode) == "table" and mode.startScreenHUD or nil
  if type(hud) ~= "table" or hud == M.hudHooked then return end
  local ui, tL = hud.uiHUD, hud.tUIListeners
  if type(ui) ~= "table" or type(tL) ~= "table" or tL[1] == nil or type(hud.OnFrontend_ModeSelect) ~= "function" then return end
  M.fnOrig = hud.OnFrontend_ModeSelect
  ui:RemoveListener(tL[1])   -- the first listener of the list is the one of the mode cards
  tL[1] = ui:AddListener_Frontend_ModeSelect(function(self, ...) return MPZ.Menu.OnMode(self, ...) end, hud)
  M.hudHooked = hud
  -- Escape closes the multiplayer window, and nothing else with the same press
  local fBack = hud.GoBack
  if type(fBack) == "function" then global.rawset(hud, "GoBack", function(...) if M.Escape() then return end return fBack(...) end) end
  M.nHookTick = M.nHookTick or M.nTick
  M.nHooks = (M.nHooks or 0) + 1
  L("hooked on the Sandbox card (" .. M.nHooks .. ")")
end
M.bFrench = nil
M.bJs, M.nJsTries = false, 0
return "menu ready"
