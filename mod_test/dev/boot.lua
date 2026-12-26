-- Dev bootstrap, run once when the game loads the MPZoo pack.
local global = _G
-- The pack sets MPZ_DLL in a release (library next to the game's executable); in development it is the path below.
local sDll = global.MPZ_DLL or "H:\\Planete zoo 2\\mod_test\\mpzoo.dll"
local function lib(sName) return global.package.loadlib(sDll, sName) end
local log, poll, tid = lib("mpz_log"), lib("mpz_poll"), lib("mpz_tid")
local tostring, pcall, type, pairs = global.tostring, global.pcall, global.type, global.pairs
local MPZ = { log = function(...) local t = {} for i = 1, global.select("#", ...) do t[#t + 1] = tostring((global.select(i, ...))) end log(global.table.concat(t, "\t")) end, tid = tid, nTicks = 0, lib = lib }
global.MPZ = MPZ
-- folders, read from the library 8 bytes at a time (it cannot create Lua strings)
local dirLen, dirWord = lib("mpz_dir_len"), lib("mpz_dir_word")
local function dir(k)
  local t, n = {}, dirLen(k)
  for i = 0, (n - 1) // 8 do t[#t + 1] = global.string.pack("<i8", dirWord(i, k)) end
  return global.table.concat(t):sub(1, n)
end
MPZ.sBase = dir(0):gsub("\\", "/")   -- Lua files, log, config (ends with /)
MPZ.sGame = dir(1)                    -- folder of the game's executable (ends with \)
local sCmd = MPZ.sBase .. "cmd.lua"
-- network link and file transfer, shared by every module
MPZ.N = {}
for _, f in global.ipairs({ "listen", "connect", "send", "send_to", "poll", "word", "close", "from", "event", "drop", "admit", "count" }) do MPZ.N[f] = lib("mpz_net_" .. f) end
for _, f in global.ipairs({ "send", "recv", "done", "progress", "copy" }) do MPZ.N["file_" .. f] = lib("mpz_file_" .. f) end
MPZ.N.mkdir, MPZ.N.fsize = lib("mpz_mkdir"), lib("mpz_fsize")
MPZ.N.text, MPZ.N.text_word, MPZ.N.file_write = lib("mpz_text"), lib("mpz_text_word"), lib("mpz_file_write")
MPZ.N.js_init, MPZ.N.js_set, MPZ.N.js_stat = lib("mpz_js_init"), lib("mpz_js_set"), lib("mpz_js_stat")
MPZ.N.js_push, MPZ.N.js_take, MPZ.N.big_word, MPZ.N.steam = lib("mpz_js_push"), lib("mpz_js_take"), lib("mpz_big_word"), lib("mpz_steam")
MPZ.N.steamnet = lib("mpz_steamnet")
MPZ.N.report = lib("mpz_report")
MPZ.log("boot.lua start, thread " .. tostring(tid()) .. ", _VERSION=" .. tostring(global._VERSION) .. ", base=" .. MPZ.sBase .. ", game=" .. MPZ.sGame)
local fnVer = global.loadfile(MPZ.sBase .. "version.lua")
MPZ.sVersion = fnVer and fnVer() or "?"
local console = lib("mpz_console")
MPZ.log("mod version " .. tostring(MPZ.sVersion) .. ", console -> " .. tostring(console and console(47801)))
local nLast = poll()
MPZ.Tick = function(source)
  if MPZ.bQuitting then return end
  MPZ.nTicks = MPZ.nTicks + 1
  local n = poll()
  if n ~= nLast then
    nLast = n
    local f, err = global.loadfile(sCmd)
    if not f then MPZ.log("cmd.lua compile error: " .. tostring(err)) return end
    local ok, res = pcall(f)
    MPZ.log("cmd.lua -> " .. tostring(ok) .. " : " .. tostring(res))
  end
  MPZ.tTickSrc = MPZ.tTickSrc or {} MPZ.tTickSrc[source] = (MPZ.tTickSrc[source] or 0) + 1
  if MPZ.Menu and MPZ.Menu.Tick then
    local ok, err = pcall(MPZ.Menu.Tick)
    if not ok and err ~= MPZ.sMenuErr then MPZ.sMenuErr = err MPZ.log("menu tick error: " .. tostring(err)) end
  end
  if MPZ.Lobby and MPZ.Lobby.Tick and MPZ.Link then
    local ok, err = pcall(MPZ.Lobby.Tick)
    if not ok and err ~= MPZ.sLobbyErr then MPZ.sLobbyErr = err MPZ.log("lobby tick error: " .. tostring(err)) end
  end
  if MPZ.Report and MPZ.Report.Tick then
    local ok, err = pcall(MPZ.Report.Tick)
    if not ok and err ~= MPZ.sReportErr then MPZ.sReportErr = err MPZ.log("report tick error: " .. tostring(err)) end
  end
  if MPZ.Link then
    local ok, err = pcall(MPZ.Link.Tick)
    if not ok and err ~= MPZ.sLinkErr then MPZ.sLinkErr = err MPZ.log("link tick error: " .. tostring(err)) end
  end
end
-- per-frame hook: wrap BaseGame.Advance
local okB, BaseGame = pcall(global.require, "Game.BaseGame")
MPZ.log("require Game.BaseGame -> " .. tostring(okB) .. " " .. type(BaseGame))
if okB and type(BaseGame) == "table" and BaseGame.Advance then
  local fnOrig = BaseGame.Advance
  BaseGame.Advance = function(self, dt)
    fnOrig(self, dt)
    local ok, err = pcall(MPZ.Tick, "BaseGame.Advance")
    if not ok then MPZ.log("tick error: " .. tostring(err)) end
  end
  MPZ.log("BaseGame.Advance wrapped")
end
-- second tick source: a game task that yields every frame
local api = global.api
local okT, hTask = pcall(api.task.Spawn, function()
  MPZ.log("tick task started on thread " .. tostring(tid()))
  while not api.task.YieldFrame() and not MPZ.bQuitting do
    local ok, err = pcall(MPZ.Tick, "task")
    if not ok then MPZ.log("tick error: " .. tostring(err)) end
  end
  MPZ.log("tick task ended")
end)
MPZ.hTask = hTask
MPZ.log("api.task.Spawn -> " .. tostring(okT) .. " " .. tostring(hTask))
-- game-level link (survives the loading of a zoo); config.lua, written by the launcher, says host or guest
local okL, rL = pcall(global.dofile, MPZ.sBase .. "link.lua")
MPZ.log("link.lua -> " .. tostring(okL) .. " " .. tostring(rL))
-- the multiplayer menu of the main menu
local okM, rM = pcall(global.dofile, MPZ.sBase .. "menu.lua")
MPZ.log("menu.lua -> " .. tostring(okM) .. " " .. tostring(rM))
-- host / join / lobby / chat, shown by the window that menu.lua installs in the game's interface
local okB2, rB2 = pcall(global.dofile, MPZ.sBase .. "lobby.lua")
MPZ.log("lobby.lua -> " .. tostring(okB2) .. " " .. tostring(rB2))
-- "Report a problem": gathers every player's log for the launcher
local okR2, rR2 = pcall(global.dofile, MPZ.sBase .. "report.lua")
MPZ.log("report.lua -> " .. tostring(okR2) .. " " .. tostring(rR2))
