"""At what moment of the frame the changes of the others are made, without the game: with the editing tools of the game when they
run, from the task when they do not, never twice in a frame, and nothing is left behind.      python phase_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
blk = src[src.index('HD.tAt, HD.nToolBeat = {}, nil'):src.index('MPZ.Coop.Local = function(sMsg)')]
RES = []
def check(n, c, i=''): RES.append(bool(c)); print('%s %-78s %s' % ('PASS' if c else 'FAIL', n, '' if c else i), flush=True)
def world(helper='{ Advance = nil }'):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''MPZ = { nTicks = 1, tTasks = {}, Coop = {} } HD, bStop, LOG, TASKS, END = {}, false, {}, {}, false
    L = function(s) LOG[#LOG + 1] = s end
    CLASS = { Advance = function(self, n) self.n = (self.n or 0) + 1 ORDER = (ORDER or "") .. "g" end } CLASS.__index = CLASS
    HELPER = %s if HELPER then setmetatable(HELPER, CLASS) end
    require = function() return { GetModeHelperEntity = function() return 7 end } end
    api = { world = { GetWorldAPIs = function() return { ModeHelperComponent = { GetModeHelper = function(_, e) return HELPER end } } end },
      task = { Spawn = function(f) local c = coroutine.create(f) TASKS[#TASKS + 1] = c coroutine.resume(c) return c end, YieldFrame = function() return coroutine.yield() end } }
    -- one frame: the tools of the game (or not), then the tasks
    frame = function(bTools) MPZ.nTicks = MPZ.nTicks + 1 if bTools then HELPER:Advance(1) end for _, c in ipairs(TASKS) do if coroutine.status(c) == "suspended" then assert(coroutine.resume(c, END)) end end end
    N, WHERE = 0, "" ''' % helper)
    L.execute('tStats = {}'); L.execute(blk)
    L.execute('go = function() HD.atTools(function() while true do N = N + 1 ORDER = (ORDER or "") .. "m" if coroutine.yield() then WHERE = "left" return end end end) end')
    return L
L = world(); G = L.globals(); L.execute('go()')
L.execute('N, ORDER = 0, "" for _ = 1, 10 do frame(true) end'); check('with the tools: once a frame, just after them', G.N == 10 and G.ORDER == 'gm' * 10, (G.N, G.ORDER))
L.execute('N = 0 for _ = 1, 10 do frame(false) end'); check('the tools no longer run: the task goes on, a few frames later', G.N == 2, G.N)
L.execute('N = 0 for _ = 1, 10 do frame(true) end'); check('they run again: once a frame', G.N == 10, G.N)
L.execute('END = true frame(true)'); check('the zoo is left: it is told so, and ends', G.WHERE == 'left', G.WHERE)
L.execute('frame(true) frame(true)'); check('... and is forgotten', L.eval('#HD.tAt') == 0, L.eval('#HD.tAt'))
L = world(); G = L.globals(); L.execute('N = 0 go()'); check('nothing from the task before the tools ran once', G.N == 0, G.N)
L.execute('frame(true) N = 0 HELPER.bDeactivating = true for _ = 1, 20 do frame(true) end for _ = 1, 20 do frame(false) end'); check('the game is being left: nothing more is done', G.N == 0, G.N)
L = world(); G = L.globals(); L.execute('go() HD.atTools(function() coroutine.yield() error("x") end) N = 0 for _ = 1, 5 do frame(true) end')
check('one that fails is said, the others go on', G.N == 5 and L.eval('#LOG') == 1, (G.N, L.eval('#LOG')))
L.execute('bStop = true N = 0 HD.unhookTools() for _ = 1, 3 do frame(true) end'); check('the session ends: the tools are given back, the task ends what runs', G.N == 3 and L.eval('rawget(HELPER, "Advance")') is None, G.N)
L = world('nil'); G = L.globals(); L.execute('go() N = 0 for _ = 1, 5 do frame(false) end'); check('no tools found: from the task at every frame, as before', G.N == 5 and L.eval('#LOG') == 2, G.N)
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
