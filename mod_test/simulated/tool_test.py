"""A player uses the building tools while another player's actions pour in, without the game: the real code of coop.lua that takes the tool's
preview away for each action and gives it back, over a strict imitation of the game's undo system (one preview at a time; one cancelled before it is
made never ends; one cancelled or placed twice stops the game). The tools do what the game's own do: they wait, move, place, change their mind, and are
closed at any moment. No action of the other player may wait long, and nothing may stop the game.   python tool_test.py [first seed] [how many]"""
import os, re, sys
try: from lupa.lua53 import LuaRuntime as LUA
except ImportError: from lupa import LuaRuntime as LUA
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
def cut(a, b): i = src.index(a); return src[i:src.index(b, i)]
grd = cut('MPZ.tUndoNil = MPZ.tUndoNil or {}', 'local prevPreview, prevCommit, prevUndo, prevRedo = undo.PreviewChangeList')
prv = cut('local prevPreview, prevCommit, prevUndo, prevRedo = undo.PreviewChangeList', 'local bTerOpen = false')
blk = cut('local tAlias = setmetatable({}, weakK)', '-- the safety net: a change this file cannot describe')
com = cut('  local sl = not bRemote and tAlias[pt]\n  if sl then\n    tAlias[pt] = nil\n    if sl.ptReal and not sl.bRedo', '  if not fn then return prevCommit(pt, ...) end')
FAKE = r'''
SEED, SLOW = ...
math.randomseed(SEED)
local rnd = math.random
F, STOPS, LOG, NMADE, NPLACED, NTOLD = 0, {}, {}, 0, 0, 0
MPZ = { nTicks = 0, log = function(s) LOG[#LOG + 1] = F .. " " .. s end, Coop = {} }
local OPEN, nBusy, NEXT, MODE = nil, 0, 0, { "Select" }
local function stop(s) STOPS[#STOPS + 1] = F .. " " .. s error("THE GAME STOPS: " .. s) end
local function op(n) nBusy = math.max(nBusy, F + n) return { at = F + n } end
local GONE = setmetatable({}, { __mode = "k" })
local function take(pt, s) if pt == nil then stop(s .. " of nothing") end if OPEN ~= pt then stop(s .. " of a preview that is gone") end end
local RAW = {
  PreviewChangeList = function(cl) if OPEN or F < nBusy then return nil, nil end local wt = op(rnd(1, SLOW)) OPEN = { cl = cl, at = wt.at } return wt, OPEN end,
  CancelPreview = function(pt) take(pt, "cancel") if F < pt.at then LOG[#LOG + 1] = F .. " EARLY CANCEL" pt.bStuck = true return { at = 1e9 } end if pt.bStuck then stop("cancel twice") end OPEN = nil return op(rnd(1, 4)) end,
  CommitPreview = function(pt) take(pt, "commit") if F < pt.at then stop("commit before it is made") end OPEN = nil NMADE = NMADE + 1 return op(rnd(1, 4)) end,
  CanCommitPreview = function(pt) if pt == nil then stop("asked about nothing") end if pt ~= OPEN then return false end if F < pt.at then return nil end return true end,
  IsOperationComplete = function(w) if w == nil then stop("asked about nothing") end return F >= w.at end,
  IsPreviewingChangeList = function() return OPEN ~= nil end, IsBusy = function() return F < nBusy end, Undo = function() end, Redo = function() end,
}
undo = {} for k, f in pairs(RAW) do undo[k] = f end
undo.CanCommitPreviewApprox = undo.CanCommitPreview undo.GetCommitFailReasons = function() return {} end undo.IsOnlyTooExpensiveReason = function() return false end
api = {  time = { GetTotalTimeUnscaled = function() return (MPZ and MPZ.nTicks or 0) / 30 end, GetTotalTime = function() return 0 end },undo = undo, world = { GetActive = function() return 1 end, GetScript = function() return "zoo" end, GetWorldAPIs = function() return { ModeHelperComponent = { GetCurrentMode = function() return MODE end } } end } }
-- the player's tool: one at a time, as the game's
local T, TOOL
local function Y() coroutine.yield() end
local function waitFor(w) while not undo.IsOperationComplete(w) do Y() end end
function closeTool()   -- (the game stops the task of the tool where it is, then runs its exit)
  local t = T
  T, TOOL, MODE = nil, nil, { "Select" }
  if t and t.pt then local pt = t.pt t.pt = nil undo.CancelPreview(pt) end
end
require = function() return { SetNewMode = function() closeTool() end, GetModeHelperEntity = function() return 1 end } end
local function tool(t)
  while undo.IsBusy() do Y() end
  while true do
    local cl, wt, pt = { rnd() }, nil, nil
    if t.bBrush then   -- (asks at every frame, holds nothing meanwhile)
      wt, pt = undo.PreviewChangeList(cl)
      if pt ~= nil then t.pt = pt waitFor(wt) if undo.CanCommitPreview(pt) then t.pt = nil NTOLD = NTOLD + 1 waitFor(undo.CommitPreview(pt)) else t.pt = nil waitFor(undo.CancelPreview(pt)) end else Y() end
    else
      wt, pt = undo.PreviewChangeList(cl)
      while wt == nil or pt == nil do Y() wt, pt = undo.PreviewChangeList(cl) end
      t.pt = pt
      waitFor(wt)
      for _ = 1, rnd(0, 40) do undo.CanCommitPreview(pt) Y() end
      if rnd() < 0.4 then
        local b, n = undo.CanCommitPreview(pt), 0
        while b == nil and n < 300 do Y() n = n + 1 b = undo.CanCommitPreview(pt) end
        if b then t.pt = nil NTOLD = NTOLD + 1 waitFor(undo.CommitPreview(pt)) end
      end
      if t.pt then t.pt = nil local w = undo.CancelPreview(pt) if w ~= nil then waitFor(w) end end
    end
  end
end
function player()
  if PLAYER == false then return end
  if not TOOL then
    if rnd() < 0.1 and not undo.IsBusy() and not undo.IsPreviewingChangeList() then T = { bBrush = rnd() < 0.3 } MODE = { "Tool" } local t = T TOOL = coroutine.create(function() tool(t) end) end
    return
  end
  if rnd() < 0.02 then closeTool() return end
  local ok, e = coroutine.resume(TOOL)
  if not ok then if not tostring(e):find("GAME STOPS") then STOPS[#STOPS + 1] = "tool: " .. tostring(e) end T, TOOL = nil, nil end
end
-- the session: the part of coop.lua that minds the previews
local HD = { step = function() end, stepBack = function() return "?" end, can = function() return true end }
local weakK, tStats, tOwner, PL = { __mode = "k" }, {}, setmetatable({}, { __mode = "k" }), { GetPartResourceName = function() return "x" end }
local bRemote, bStop, fnAfterCommit = false, false, nil
local function L(s) MPZ.log(s) end
local function uncovered(s) L("UNCOVERED " .. s) NUNC = (NUNC or 0) + 1 end
local function clearUncovered() end
local function afterPreview(cl, wt, pt, ...) return wt, pt, ... end
''' + grd + prv + blk + r'''
rawset(undo, "CommitPreview", function(pt, ...)
  local fn = nil
''' + com + r'''
  return prevCommit(pt, ...)
end)
WORST, NDONE, FAILS = 0, 0, 0
function lost() PLAYER = false local wt, pt = MPZ.tUndoNil.PreviewChangeList({}) return pt ~= nil end   -- (a preview nobody holds, whatever left it there)
function stuck() PLAYER = false local wt, pt = MPZ.tUndoNil.PreviewChangeList({}) if pt then pt.at = 1e9 wt.at = 1e9 end return pt ~= nil end   -- (one the game never finishes)
local co, nStart
function frame(bFlood)
  F = F + 1 MPZ.nTicks = F
  player()
  HD.ticketWatch()
  if MPZ.tOpen and MPZ.tOpen.fnEnd then MPZ.tOpen.fnEnd() end
  if not co and bFlood then
    nStart = F
    co = coroutine.create(function()
      local ok, e = pcall(function()
        acquire()
        local cl = {}
        local wt, pt = prevPreview(cl)
        while wt == nil or pt == nil do coroutine.yield() wt, pt = prevPreview(cl) end
        while not undo.IsOperationComplete(wt) do coroutine.yield() end
        wt = prevCommit(pt)
        while not undo.IsOperationComplete(wt) do coroutine.yield() end
      end)
      HD.giveBack(not ok)
      if not ok then error(e, 0) end
    end)
  end
  if not co and not bFlood and bSusp then co = coroutine.create(release) nStart = F end
  if co then
    bRemote = true
    local ok, e = coroutine.resume(co)
    bRemote = false
    if not ok then FAILS = FAILS + 1 L("ACTION FAILED " .. tostring(e)) end
    if coroutine.status(co) == "dead" then co = nil NDONE = NDONE + 1 WORST = math.max(WORST, F - nStart) end
  end
end
'''
def run(seed, slow, frames=6000):
    L = LUA(unpack_returned_tuples=True)
    L.eval('function(s, a, b) return assert(load(s, "tool_test"))(a, b) end')(FAKE, seed, slow)
    g = L.globals()
    for i in range(frames): g.frame(i % 1500 < 1100)
    return g
if __name__ == '__main__':
    a = [int(x) for x in sys.argv[1:]] + [None, None]; first, n = a[0] or 1, a[1] or 60; ok = 0
    for seed in range(first, first + n):
        slow = (3, 12, 60)[seed % 3]
        g = run(seed, slow); stops = list(g.STOPS.values())
        good = not stops and not g.FAILS and g.WORST < 400 and g.NDONE > 20 and not g.NUNC
        ok += good
        if not good: print('FAIL seed %d (up to %d frames for a preview): %d actions, the longest %d frames, %d failed, %s not placed, stops %s' % (seed, slow, g.NDONE, g.WORST, g.FAILS, g.NUNC, stops[:2]))
    g = run(1, 12, 0)
    def check(name, b, info=''):
        global ok, n
        n += 1; ok += bool(b); print(('PASS ' if b else 'FAIL ') + name + ('' if b else '   ' + str(info)))
    g.lost()
    for _ in range(400): g.frame(True)
    check('a preview nobody holds is taken away, and the actions go on', g.NDONE > 10 and not g.FAILS and g.WORST < 100, (g.NDONE, g.WORST, g.FAILS))
    g = run(2, 12, 0); g.stuck()
    for _ in range(1700): g.frame(True)
    check('one the game never finishes: the first action gives up after a while, the next ones at once', g.FAILS > 20 and g.WORST < 1400, (g.FAILS, g.WORST))
    # the zoo is replaced while a tool waits for a preview that never ends: the waits of the game's own tool (SubModeBase.StartPreview, CancelPreview)
    CLOSE = """(function(bGo) MPZ.bLetGo = bGo or nil local u = MPZ.tUndoNil
      local co = coroutine.create(function() local wt, pt = u.PreviewChangeList({}) while wt == nil or pt == nil do coroutine.yield() wt, pt = u.PreviewChangeList({}) end
        while not u.IsOperationComplete(wt) do coroutine.yield() end local b = u.CanCommitPreview(pt) while b == nil do coroutine.yield() b = u.CanCommitPreview(pt) end
        wt = u.CancelPreview(pt) while not u.IsOperationComplete(wt) do coroutine.yield() end end)
      for i = 1, 50 do local ok, e = coroutine.resume(co) if not ok then error(e) end if coroutine.status(co) == "dead" then return i end end return 0 end)"""
    g = run(3, 12, 0); g.stuck()
    g.load('function closes(b) return ' + CLOSE + '(b) end')()
    a, b = g.closes(False), g.closes(True); check('a tool behind a preview that never ends is never closed, unless it is let go', a == 0 and b > 0, (a, b))
    print('%d / %d' % (ok, n)); sys.exit(0 if ok == n else 1)
