-- Which part of the mod keeps the game from closing? Installed as boot.lua for the test, next to the real one named boot_real.lua.
-- quit_case.txt (same folder) holds the case; 90 s after the start the game is told to close, as its own menu does.
--   1 nothing of the mod runs    2 all but the hook in the interface    3 all but the console    4 all 
--   6 neither the hook nor the console
local global = _G
local fnDir = global.package.loadlib(global.MPZ_DLL, "mpz_dir_len")
local fnWord = global.package.loadlib(global.MPZ_DLL, "mpz_dir_word")
local t, n = {}, fnDir(0)
for i = 0, (n - 1) // 8 do t[#t + 1] = global.string.pack("<i8", fnWord(i, 0)) end
local sBase = global.table.concat(t):sub(1, n):gsub("\\", "/")
local log = global.package.loadlib(global.MPZ_DLL, "mpz_log")
local fnCase = global.loadfile(sBase .. "quit_case.txt")   -- the file reads: return 1
local nCase = fnCase and fnCase() or 0
log("QUITTEST case " .. nCase)
local loadlib = global.package.loadlib
if nCase ~= 1 then
  global.package.loadlib = function(sDll, sName)
    if (nCase == 2 or nCase == 6) and sName:find("^mpz_js_") then return nil end
    if (nCase == 3 or nCase == 6) and sName == "mpz_console" then return nil end
    return loadlib(sDll, sName)
  end
  local ok, err = global.pcall(global.dofile, sBase .. "boot_real.lua")
  global.package.loadlib = loadlib
  log("QUITTEST the mod started " .. global.tostring(ok) .. " " .. global.tostring(err))
end
local api = global.api
local bDone = false
local function due(t0) return not bDone and api.time.GetTotalTimeUnscaled() - t0 > 90 end
local function quit(s)
  bDone = true
  log("QUITTEST quit asked from " .. s)
  local ok, err = global.pcall(api.game.Quit, true)
  log("QUITTEST quit returned " .. global.tostring(ok) .. " " .. global.tostring(err))
end
local t0
if nCase == 5 then
  local BaseGame = global.require("Game.BaseGame")
  local prev = BaseGame.Advance
  BaseGame.Advance = function(self, dt)
    prev(self, dt)
    t0 = t0 or api.time.GetTotalTimeUnscaled()
    if due(t0) then quit("the frame of the game") end
  end
else
  global.MPZ_QUITTEST_TASK = api.task.Spawn(function()   -- (a task whose handle nobody keeps is collected, and stops)
    t0 = api.time.GetTotalTimeUnscaled()
    while not bDone and not api.task.YieldFrame() do if due(t0) then quit("a task") end end
    log("QUITTEST task over")
  end)
end
