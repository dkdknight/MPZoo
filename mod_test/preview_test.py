"""The preview of an open tool across a restart of the session, without the game. The game allows one preview at a time; when
another player's action arrives, coop.lua cancels the tool's preview, applies the action and previews the tool's change
again: the game then knows that preview by another name than the one the tool holds. Checked here with a pretend undo
system: what the session leaves when it stops, what the next one takes back, and that an action of another player never
waits for ever behind a preview nobody knows.   Run: python preview_test.py"""
import os, sys, re, lupa
HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
grd = src[src.index('MPZ.tUndoNil = MPZ.tUndoNil or {}'):src.index('local prevPreview, prevCommit, prevUndo, prevRedo = undo.PreviewChangeList')]
und = src[src.index('HD.tUndoAsk = {}'):src.index('---------------------------------------------------------------- incoming: apply peer actions')]
blk = src[src.index('local tAlias = setmetatable({}, weakK)'):src.index('-- the safety net: a change this file cannot describe')]
m = re.search(r'^\s*MPZ\.tPrevLeft = \(tLoc and[^\n]*\n[^\n]*$', src, re.M)   # (what Uninstall leaves for the next session)
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.globals().BASE = os.path.join(HERE, 'dev').replace('\\', '/') + '/'
L.execute("""
MPZ = { nTicks = 1, sBase = BASE }
OPEN, NEXT, STALE, COMMITS, BUSY, STEPS, SENT = nil, 0, 0, 0, false, 0, {}
MODE, MAKING, EARLY = nil, 0, 0   -- the edit mode of the game; frames a preview still needs; previews cancelled before they were made
require = function() return { GetModeHelperEntity = function() return 1 end } end
RAW = {
  PreviewChangeList = function(cl) if OPEN or BUSY then return nil, nil end NEXT = NEXT + 1 OPEN = "T" .. NEXT return "w", OPEN end,
  CancelPreview = function(pt) if MAKING > 0 then EARLY = EARLY + 1 end if pt == OPEN then OPEN = nil else STALE = STALE + 1 end return "w" end,
  CanCommitPreview = function(pt) if pt == OPEN then return true end return nil end,
  IsOnlyTooExpensiveReason = function(pt) if type(pt) ~= "string" then error("THE GAME STOPS") end return true end,
  CanCommitPreviewApprox = function(pt) if pt == OPEN then return true end return nil end,
  GetCommitFailReasons = function(pt) return {} end,
  IsPreviewingChangeList = function() return OPEN ~= nil end,
  -- (the real game stops when it is asked about nothing)
  IsOperationComplete = function(w) if w == nil then error("THE GAME STOPS") end return MAKING == 0 end,
  IsBusy = function() return BUSY end,
  Undo = function() if STEPS == 0 then return nil end STEPS = STEPS - 1 return "w" end,
  Redo = function() return nil end,
  CommitPreview = function(pt) if pt == OPEN then OPEN = nil COMMITS = COMMITS + 1 end return "w" end,
}
undo = {}
WORLD = "zoo 1"
HD = { took = function(w) return HD.US:Took(w) end }
PUP = { PlacementIDToAllEntityIDs = function(self, id) if OPEN then return { id } end return nil end }
api = { world = { GetWorldAPIs = function() return { scenery_puppets = PUP, ModeHelperComponent = { GetCurrentMode = function() return MODE end } } end, GetActive = function() return 1 end, GetScript = function() return WORLD end }, undo = undo, time = { GetTotalTimeUnscaled = function() return 1 end } }
-- a session of coop.lua: the part of the file that minds the tool's preview, as it is
function session()
  for k, f in pairs(RAW) do undo[k] = f end   -- (what Uninstall puts back)
  local weakK = { __mode = "k" }
  local function L(s) end
  local tStats = {}
  local bRemote, bStop, bTerOpen, nTerOpen = false, false, false, 0
  MPZ.Coop = {}
  local function out(m) SENT[#SENT + 1] = m end
""" + grd + """
  local prevPreview, prevCommit, prevUndo, prevRedo = undo.PreviewChangeList, undo.CommitPreview, undo.Undo, undo.Redo
  local function afterPreview(cl, wt, pt, ...) return wt, pt, ... end
  local function clearUncovered() end
""" + blk + """
""" + und + """
  WATCH = function() MPZ.nTicks = MPZ.nTicks + 1 if MAKING > 0 then MAKING = MAKING - 1 end HD.ticketWatch() end
  _G.acquire = acquire
  TRACKWATCH = HD.trackWatch
  SLOT = function(pt) return tAlias[pt] end
  RELEASE = function() local co = coroutine.create(release) return function() bRemote = true local ok, e = coroutine.resume(co) bRemote = false if not ok then error(e) end return coroutine.status(co) end end
  HOLD = function(b) if b then bRemote = true acquire() bRemote = false else bRemote = true release() bRemote = false end end
  tOwner = setmetatable({}, { __mode = 'k' }) Vector3 = Vector3 or { new = function(_, x, y, z) return x end }
  -- another player's action: the preview is taken, something is previewed and committed, the tool gets its own back.
  -- Returns the number of frames it took, or nil when it never ended.
  ACTION = function()
    local co = coroutine.create(function()
      acquire()
      local wt, pt = prevPreview("peer")
      if pt == nil then error("the peer action could not preview") end
      prevCommit(pt)
      release()
    end)
    for i = 1, 3000 do
      bRemote = true
      local ok, err = coroutine.resume(co)
      bRemote = false
      if not ok then return "error " .. tostring(err) end
      if coroutine.status(co) == "dead" then return i end
      if TOOLASKS then undo.CanCommitPreview(TOOLASKS) end   -- (an open tool asks about its preview at every frame)
    end
    return nil
  end
  STOP = function() bStop = true """ + (m.group(0).strip() if m else '') + """ if HD.peerLeft then HD.peerLeft() end end
  REFUSE = function() local co = coroutine.create(function() acquire() local wt, pt = prevPreview('peer') HD.cancel(pt) release() end) bRemote = true local ok, e = coroutine.resume(co) bRemote = false if not ok then error(e) end end
  -- (another player's action stopped between its preview and its commit)
  HALF = function() local co = coroutine.create(function() acquire() prevPreview("peer") coroutine.yield() end) bRemote = true local ok, e = coroutine.resume(co) bRemote = false if not ok then error(e) end end
end
""")
g = L.globals(); ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
def lua(s): return L.eval(s)
def reset(): L.execute('OPEN, STALE, COMMITS, TOOLASKS = nil, 0, 0, nil MPZ.tPrevLeft = nil MPZ.tUndoSync = nil')
# 1. one session: the tool's preview is taken away and given back under another name, the tool still gets its answers
reset(); g.session()
w, t1 = lua('undo.PreviewChangeList("cl1")'); L.execute('TOOLASKS = "%s"' % t1)
r = g.ACTION(); real = lua('OPEN')
check('an action of another player ends while the tool holds a preview', isinstance(r, int), r)
check('the tool has a preview again, known to the game by another name', real is not None and real != t1, (t1, real))
check('the tool still gets the answer about its preview', lua('undo.CanCommitPreview("%s")' % t1) is True)
# 2. the host: the session restarts (the zoo is sent again), the tool stays open; then another player's action arrives
g.STOP(); left = lua('MPZ.tPrevLeft and (tostring(MPZ.tPrevLeft.ptReal) .. "/" .. tostring(MPZ.tPrevLeft.ptTool))')
check('the session that stops leaves both names of the tool\'s preview', left == '%s/%s' % (real, t1), left)
g.session()
check('the next session knows the tool\'s preview again', lua('undo.CanCommitPreview("%s")' % t1) is True)
r = g.ACTION()
check('host: after the restart, an action of another player does not wait for ever behind that preview', isinstance(r, int), 'never ended' if r is None else r)
check('host: the real preview was cancelled, nothing was asked of a name the game does not know', lua('STALE') == 0, lua('STALE'))
L.execute('undo.CancelPreview("%s")' % t1); w, t2 = lua('undo.PreviewChangeList("cl2")')
check('host: the tool that moves afterwards gets a new preview', t2 is not None and lua('OPEN') == t2 and lua('undo.CanCommitPreview("%s")' % t2) is True, t2)
L.execute('TOOLASKS = "%s"' % t2); r = g.ACTION()
check('host: and the actions of the others go on', isinstance(r, int), r)
# 3. the guest: the session stops before a load, the tool is told to close: it cancels the name it holds, the preview stays
reset(); g.session()
w, t1 = lua('undo.PreviewChangeList("cl1")'); L.execute('TOOLASKS = "%s"' % t1); g.ACTION(); real = lua('OPEN')
g.STOP(); L.execute('for k, f in pairs(RAW) do undo[k] = f end undo.CancelPreview("%s")' % t1)
check('guest: the closed tool could not take its preview away (the game knows it by another name)', lua('OPEN') == real and real != t1, (t1, real))
check('guest: what the session left names the preview the game still shows (link.lua cancels it before the load)', lua('MPZ.tPrevLeft and MPZ.tPrevLeft.ptReal') == real, lua('MPZ.tPrevLeft and MPZ.tPrevLeft.ptReal'))
L.execute('if MPZ.tPrevLeft then undo.CancelPreview(MPZ.tPrevLeft.ptReal) end')
check('guest: cancelled by that name, nothing is previewed any more', lua('OPEN') is None)
# 4. no peer action before the restart, and the tool made a new preview while the session was stopped: learnt as before
reset(); g.session()
w, t1 = lua('undo.PreviewChangeList("cl1")'); g.STOP()
L.execute('for k, f in pairs(RAW) do undo[k] = f end undo.CancelPreview("%s")' % t1); w, t2 = lua('undo.PreviewChangeList("cl2")')
g.session(); L.execute('TOOLASKS = "%s"' % t2); r = g.ACTION()
check('a preview made while the session was stopped is learnt when the tool asks about it', isinstance(r, int), 'never ended' if r is None else r)
check('... and nothing was cancelled by a name the game does not know', lua('STALE') == 0, lua('STALE'))
# 5. the host's tool, disturbed before the restart, moves while no session runs: it lets go of a name the game does not know,
#    then asks for a new preview for ever; the next session takes the real one away and the tool gets its preview
reset(); g.session()
w, t1 = lua('undo.PreviewChangeList("cl1")'); L.execute('TOOLASKS = "%s"' % t1); g.ACTION(); g.STOP()
L.execute('TOOLASKS = nil for k, f in pairs(RAW) do undo[k] = f end undo.CancelPreview("%s")' % t1)
check('host: with no session, the moved tool gets no preview', lua('(undo.PreviewChangeList("cl2"))') is None)
g.session(); got = None
for i in range(5):
    r = lua('{undo.PreviewChangeList("cl2")}'); got = r[2]
    if got: break
check('host: with the next session it gets one again', got is not None and lua('OPEN') == got, got)
L.execute('TOOLASKS = "%s"' % got); r = g.ACTION(); check('host: and the actions of the others go on', isinstance(r, int), r)
# 6. another zoo was opened since: what was left is not touched
reset(); g.session(); w, t1 = lua('undo.PreviewChangeList("cl1")'); L.execute('TOOLASKS = "%s"' % t1); g.ACTION(); g.STOP()
L.execute('TOOLASKS = nil for k, f in pairs(RAW) do undo[k] = f end OPEN = nil WORLD = "zoo 2"'); w, t3 = lua('undo.PreviewChangeList("cl3")')
g.session(); L.execute('TOOLASKS = "%s"' % t3); r = g.ACTION()
check('another zoo: the names of the zoo before are forgotten, nothing waits', isinstance(r, int) and lua('STALE') == 0 and lua('MPZ.tPrevLeft') is None, (r, lua('STALE')))
# 7. nothing in hand across the restart
reset(); g.session(); g.STOP(); g.session(); r = g.ACTION()
check('no tool open: nothing is left, nothing waits', lua('MPZ.tPrevLeft') is None and isinstance(r, int), r)
# 8. the same tool, never disturbed, across the restart: its preview is known under its own name
reset(); g.session(); w, t1 = lua('undo.PreviewChangeList("cl1")'); g.STOP(); g.session(); L.execute('TOOLASKS = "%s"' % t1); r = g.ACTION()
check('a tool never disturbed, across the restart: the action of another player ends', isinstance(r, int) and lua('STALE') == 0, (r, lua('STALE')))
# 9. a tool takes something in hand while an action of another player is being applied, and does not check the answer, as the one
#    that takes a building in hand (_SetupPreview): the game stopped (25/12/2026). It must wait, then get its preview.
L.execute("""
SETUP = coroutine.create(function()
  local w, p = undo.PreviewChangeList("building")
  while not undo.IsOperationComplete(w) do coroutine.yield() end
  GOT = p or "nothing"
end)
function STEP() if coroutine.status(SETUP) == "dead" then return "dead" end local ok, e = coroutine.resume(SETUP) return ok and "ok" or tostring(e) end
""")
reset(); g.session(); g.HOLD(True)
r = [g.STEP() for _ in range(5)]
check('a tool that takes a building in hand during an action of another player waits', r == ['ok'] * 5 and lua('GOT') is None, (r, lua('GOT')))
g.HOLD(False); r = g.STEP()
check('... and has its preview as soon as the action is over', r == 'ok' and lua('GOT ~= nil and GOT ~= "nothing"') and lua('OPEN') is not None and lua('undo.CanCommitPreview(GOT)') is True, (r, lua('GOT')))
L.execute('TOOLASKS = GOT'); r = g.ACTION(); check('... which the next action takes away and gives back', isinstance(r, int) and lua('undo.CanCommitPreview(GOT)') is True, r)
check('asked about nothing, the game is not disturbed', lua('undo.IsOperationComplete(nil)') is True and lua('undo.CanCommitPreview(nil)') is False)
# the tool is closed before the action is over: nothing is previewed for it afterwards
reset(); g.session(); L.execute('GOT = nil'); g.HOLD(True); w, t = lua('undo.PreviewChangeList("b2")')
L.execute('T2W, T2P = nil, nil'); L.globals().T2W = w; L.globals().T2P = t
check('the ticket is not complete, and says "not known yet"', lua('undo.IsOperationComplete(T2W)') is False and lua('undo.CanCommitPreview(T2P)') is None)
L.execute('undo.CancelPreview(T2P)'); g.HOLD(False)
check('a tool closed meanwhile gets no preview, and nothing waits', lua('OPEN') is None and lua('undo.IsOperationComplete(T2W)') is True, lua('OPEN'))
r = g.ACTION(); check('... and the actions of the others go on', isinstance(r, int), r)
# the session stops while the tool holds a ticket: it must not wait for ever, nor give the ticket to the game
reset(); g.session(); g.HOLD(True); w, t = lua('undo.PreviewChangeList("b3")'); L.globals().T2W = w; L.globals().T2P = t
g.STOP(); L.execute('for k, f in pairs(RAW) do if not MPZ.tUndoNil[k] then undo[k] = f end end for k, f in pairs(MPZ.tUndoNil) do undo[k] = f end')
check('the session stops: the ticket does not wait for ever, the game never sees it', lua('undo.IsOperationComplete(T2W)') is True and lua('undo.CanCommitPreview(T2P)') is False and lua('undo.CancelPreview(T2P)') is None and lua('STALE') == 0)
# 10. Ctrl+Z with nothing left to undo, or in the middle of an action of another player: nothing is told to the others
reset(); L.execute('STEPS, SENT = 2, {}'); g.session()
for _ in range(4): L.execute('undo.Undo()')
check('four Ctrl+Z with two steps left: the others are told two', lua('table.concat(SENT, " ")') == 'UNDO|?~1 UNDO|?~1', lua('table.concat(SENT, " ")'))
L.execute('STEPS, SENT = 5, {}'); g.HOLD(True); L.execute('BUSY = true UW = undo.Undo()'); a = (lua('STEPS'), lua('undo.IsOperationComplete(UW)'))
L.execute('BUSY = false'); g.HOLD(False); b = lua('undo.IsOperationComplete(UW)'); c = lua('STEPS'); L.execute('HD.undoNow() HD.undoNow()')
check('Ctrl+Z in the middle of an action of another player: done and told once, when nothing more is received', a == (5, False) and b is False and c == 5 and lua('undo.IsOperationComplete(UW)') is True and lua('STEPS') == 4 and lua('#SENT') == 1, (a, b, c, lua('STEPS'), lua('#SENT')))
L.execute('STEPS, SENT = 5, {}'); g.HOLD(True); L.execute('BUSY = true UW = undo.Undo() BUSY = false MPZ.nTicks = MPZ.nTicks + 400'); a = lua('undo.IsOperationComplete(UW)'); g.HOLD(False); L.execute('HD.undoNow()')
check('... too much is received: given up after 5 s, here and for the others', a is True and lua('STEPS') == 5 and lua('#SENT') == 0, (a, lua('STEPS'), lua('#SENT')))
L.execute('STEPS, SENT = 5, {}'); g.HOLD(True); L.execute('BUSY = true UW = undo.Undo() BUSY = false'); g.HOLD(False); L.execute('W2, P2 = undo.PreviewChangeList("other") HD.undoNow()')
check('... another tool previews by then: not under its preview', lua('STEPS') == 5 and lua('#SENT') == 0 and lua('undo.IsOperationComplete(UW)') is True); L.execute('undo.CancelPreview(P2)')
# 11. the tool is left while it waits, and forgets its ticket without a word (the selection does)
reset(); g.session(); g.HOLD(True); L.execute('undo.PreviewChangeList("lost") MPZ.nTicks = MPZ.nTicks + 100'); g.HOLD(False)
check('a ticket nobody waits for any more: no preview is made for it', lua('OPEN') is None, lua('OPEN'))
w, t = lua('undo.PreviewChangeList("next")'); check('... and the next tool gets its own', t is not None and lua('OPEN') == t, t)
reset(); g.session(); g.HOLD(True); L.execute('undo.PreviewChangeList("lost")'); g.HOLD(False); a = lua('OPEN')
for _ in range(60): g.WATCH()
check('left just before the preview is made: it is taken away soon after', a is not None and lua('OPEN') is None and lua('STALE') == 0, (a, lua('OPEN')))
reset(); g.session(); g.HOLD(True); L.execute('T2W, T2P = undo.PreviewChangeList("kept")'); g.HOLD(False); lua('undo.IsOperationComplete(T2W)')
for _ in range(200): g.WATCH()
check('a tool that has seen its preview keeps it for as long as it stays still', lua('OPEN') is not None and lua('undo.CanCommitPreview(T2P)') is True)
check('the game is never given a ticket, whatever it is asked about a preview', lua('undo.IsOnlyTooExpensiveReason(T2P)') is True and lua('undo.IsOnlyTooExpensiveReason({})') is False)
# 12. the player leaves the co-op with the tool in hand, then closes it: the real preview goes away
g.STOP(); L.execute('for k, f in pairs(MPZ.tUndoNil) do undo[k] = f end undo.CancelPreview(T2P)')
check('the co-op is left, then the tool is closed: nothing stays previewed', lua('OPEN') is None and lua('MPZ.tPrevLeft') is None, lua('OPEN'))
# 13. the tool lets go of its preview and asks for another while the first is being given back
reset(); g.session(); w, t1 = lua('undo.PreviewChangeList("A")'); g.HOLD(True); L.execute('BUSY = true'); step = g.RELEASE(); step()
L.execute('undo.CancelPreview("%s") T2W, T2P = undo.PreviewChangeList("B") BUSY = false' % t1)
for _ in range(5):
    if step() == 'dead': break
    L.execute('undo.IsOperationComplete(T2W)')
check('another preview asked while the first is being given back: it is made', lua('OPEN') is not None and lua('undo.IsOperationComplete(T2W)') is True and lua('undo.CanCommitPreview(T2P)') is True, lua('OPEN'))
# 14. a tool that has just been given a preview has it taken away while it waits for it: it must wait on, or it finds no part
#     (the tool of the blueprints, "attempt to get length of a nil value", 25/12/2026)
reset(); g.session(); L.execute('PW, PP = undo.PreviewChangeList("C")'); g.HOLD(True)
check('its preview was taken away while the tool waits for it: not complete', lua('OPEN') is None and lua('undo.IsOperationComplete(PW)') is False)
g.HOLD(False); check('... complete once it is back', lua('undo.IsOperationComplete(PW)') is True and lua('OPEN') is not None)
L.execute('undo.CancelPreview(PP)'); check('asked for the parts of a preview that is not there: none, never nil', lua('OPEN') is None and lua('#PUP:PlacementIDToAllEntityIDs(3)') == 0)
#     (the co-op left at that moment: the tool is still open, and still asks)
L.execute('F1 = PUP.PlacementIDToAllEntityIDs'); g.session(); g.session()
unins = src[src.index('MPZ.Coop.Uninstall = function()'):]
check('the same once the co-op is left, and never wrapped twice', lua('PUP.PlacementIDToAllEntityIDs == F1') is True and 'PlacementIDToAllEntityIDs' not in unins and 'tPup' not in src)
# 15. what the second review found: the mode of the game tells who still holds a preview
def modes(): reset(); L.execute('MODE, MAKING, EARLY = { "one" }, 0, 0'); g.session()
def frames(k):
    for _ in range(k): g.WATCH()
modes(); g.HOLD(True); L.execute('undo.PreviewChangeList("lost")'); g.HOLD(False); L.execute('MAKING = 20 MODE = { "two" }'); frames(10); a = lua('OPEN'); frames(30)
check('a preview nobody holds is closed only once it is made', a is not None and lua('OPEN') is None and lua('EARLY') == 0, (a, lua('OPEN'), lua('EARLY')))
for name, during in (('during the action', True), ('just after it', False)):
    modes(); g.HOLD(True); L.execute('undo.PreviewChangeList("lost")')
    if not during: g.HOLD(False)
    L.execute('MODE = { "two" } W2, P2 = undo.PreviewChangeList("next")'); a = lua('P2 ~= nil and undo.IsOperationComplete(W2)')
    if during: g.HOLD(False)
    frames(5); check('the tool opened %s gets a preview, not that of the tool before' % name, a is False and lua('undo.IsOperationComplete(W2)') is True and lua('undo.CanCommitPreview(P2)') is True and lua('STALE') == 0, (a, lua('OPEN')))
    frames(300); check('... and keeps it, still, for as long as it stays', lua('undo.CanCommitPreview(P2)') is True)
    L.execute('undo.CancelPreview(P2)'); check('... and closes it', lua('OPEN') is None)
modes(); g.HOLD(True); L.execute('undo.PreviewChangeList("lost")'); g.HOLD(False); L.execute('MODE = { "two" } W2, P2 = undo.PreviewChangeList("next") undo.CancelPreview(P2)'); frames(5)
check('... or lets go of it before it had it: nothing stays open', lua('OPEN') is None and lua('STALE') == 0, lua('OPEN'))
modes(); g.HOLD(True); L.execute('W1, P1 = undo.PreviewChangeList("seen")'); g.HOLD(False); lua('undo.IsOperationComplete(W1)'); g.HOLD(True); frames(3); L.execute('MODE = { "two" }'); frames(3); g.HOLD(False); frames(5)
check('a preview seen once, then its tool left during another action: not given back to nobody', lua('OPEN') is None, lua('OPEN'))
modes(); L.execute('W1, P1 = undo.PreviewChangeList("plain")'); g.HOLD(True); L.execute('MODE = { "two" }'); frames(5); g.HOLD(False); frames(5)
check('the same for a preview made before any action', lua('OPEN') is None, lua('OPEN'))
modes(); L.execute('W1, P1 = undo.PreviewChangeList("held")'); g.HOLD(True); frames(200); g.HOLD(False); frames(200)
check('a tool that asks nothing while it holds its preview keeps it', lua('OPEN') is not None and lua('undo.CanCommitPreview(P1)') is True)
modes(); L.execute('W1, P1 = undo.PreviewChangeList("own")'); frames(5); L.execute('MODE = { "two" }'); frames(50)
check('a preview no action ever touched is left to the game', lua('OPEN') is not None)
modes(); L.execute('W1, P1 = undo.PreviewChangeList("held")'); g.HOLD(True); g.HOLD(False); g.STOP(); L.execute('for k, f in pairs(MPZ.tUndoNil) do undo[k] = f end undo.CancelPreview(P1)')
check('the co-op is left with a preview that was given back, then the tool is closed: nothing stays previewed', lua('OPEN') is None, lua('OPEN'))
# (left in the middle of a peer action: the tool closes with a preview the mod already took away)
for again in (False, True):
    modes(); L.execute('W1, P1 = undo.PreviewChangeList("held")'); g.HOLD(True); g.STOP(); L.execute('for k, f in pairs(MPZ.tUndoNil) do undo[k] = f end')
    if again: g.session()
    L.execute('undo.CancelPreview(P1)'); check('the co-op is left in the middle of a peer action%s, then the tool is closed: not cancelled twice' % (' and joined again' if again else ''), lua('STALE') == 0 and lua('undo.CanCommitPreview(P1)') is False, lua('STALE'))
modes(); L.execute('W1, P1 = undo.PreviewChangeList("erase")'); g.HOLD(True); L.execute('SLOT(P1).bCommit = true MODE = { "two" }'); frames(5); g.HOLD(False)
check('a change already told to the others is made here too, even when its tool is left', lua('COMMITS') == 1 and lua('OPEN') is None, (lua('COMMITS'), lua('OPEN')))
# 16. the tool closes while a peer action waits to take its preview away: cancelled once only (the game stops at the second)
for what in ('CancelPreview',):   # (CommitPreview is not in the part of the file read here: same line, same rule)
    modes(); L.execute('W1, P1 = undo.PreviewChangeList("T") MAKING = 5 CO = coroutine.create(acquire)'); step = L.eval('function() local ok, e = coroutine.resume(CO) if not ok then error(e) end return coroutine.status(CO) end')
    a = step(); L.execute('MAKING = 0 undo.%s(P1)' % what); st = [step() for _ in range(2) if lua('coroutine.status(CO)') != 'dead']
    check('%s by the tool while a peer action waits for that preview: not cancelled again' % what, a == 'suspended' and lua('STALE') == 0 and lua('OPEN') is None and lua('coroutine.status(CO)') == 'dead', (a, lua('STALE'), lua('OPEN')))
    g.HOLD(False)
# (an action received waits for its object before it takes the undo system: Ctrl+Z waits as well; and is forgotten when its tool was left long ago)
modes(); L.execute('STEPS, SENT = 5, {} MPZ.Coop.bBusy = true UW = undo.Undo()'); a = (lua('STEPS'), lua('#SENT')); L.execute('MPZ.Coop.bBusy = nil HD.undoNow()')
check('Ctrl+Z while an action received waits for its object: not before it is over', a == (5, 0) and lua('STEPS') == 4 and lua('#SENT') == 1, (a, lua('STEPS')))
L.execute('STEPS, SENT = 5, {} MPZ.Coop.bBusy = true UW = undo.Undo() MPZ.Coop.bBusy = nil MPZ.nTicks = MPZ.nTicks + 4000 HD.undoNow() HD.undoNow()')
check('Ctrl+Z asked long ago by a tool that was left: forgotten', lua('STEPS') == 5 and lua('#SENT') == 0)
# 17. the tool closes while the preview given back to it is still being made: closed once it is made, never before
for how in ('on its own', 'a peer action arrives'):
    modes(); L.execute('W1, P1 = undo.PreviewChangeList("T")'); g.HOLD(True); g.HOLD(False); L.execute('MAKING = 5 WC = undo.CancelPreview(P1)')
    a = (lua('EARLY'), lua('undo.IsOperationComplete(WC)'))
    if how == 'on its own': frames(10)
    else:
        L.execute('CO = coroutine.create(acquire)'); step(); step(); L.execute('MAKING = 0'); step(); g.HOLD(False)
    check('a tool closed while its preview is being made, %s: closed once made' % how, a == (0, False) and lua('EARLY') == 0 and lua('STALE') == 0 and lua('OPEN') is None and lua('undo.IsOperationComplete(WC)') is True, (a, lua('EARLY'), lua('STALE'), lua('OPEN')))
modes(); L.execute('W1, P1 = undo.PreviewChangeList("T")'); g.HOLD(True); g.HOLD(False); L.execute('MAKING = 5 undo.CancelPreview(P1) MODE = { "two" } W2, P2 = undo.PreviewChangeList("next")'); frames(12)
check('... and another tool opened at once gets its own', lua('EARLY') == 0 and lua('undo.IsOperationComplete(W2)') is True and lua('undo.CanCommitPreview(P2)') is True, (lua('EARLY'), lua('OPEN')))
# 18. the co-op is left between the preview and the commit of another player's action: its preview is closed, once it is made
L.execute('api.task = { YieldFrame = function() coroutine.yield() end, Spawn = function(f) SP = coroutine.create(f) coroutine.resume(SP) end }')
for making in (0, 5):
    for hand in (False, True):
        modes(); L.execute('SP = nil')
        if hand: L.execute('W1, P1 = undo.PreviewChangeList("held")')
        g.HALF(); a = lua('OPEN'); L.execute('MAKING = %d' % making); g.STOP(); L.execute('for k, f in pairs(MPZ.tUndoNil) do undo[k] = f end')
        L.execute('for i = 1, 10 do if MAKING > 0 then MAKING = MAKING - 1 end if SP and coroutine.status(SP) ~= "dead" then assert(coroutine.resume(SP)) end end')
        if hand: L.execute('undo.CancelPreview(P1)')
        L.execute('W2, P2 = undo.PreviewChangeList("next")')
        check('the co-op left in the middle of an action (%s, %s): its preview is closed, the next tool gets its own' % ('being made' if making else 'made', 'a tool in hand' if hand else 'no tool'), a is not None and lua('P2 ~= nil and OPEN == P2') and lua('EARLY') == 0 and lua('STALE') == 0, (a, lua('OPEN'), lua('EARLY'), lua('STALE')))
modes(); g.REFUSE(); g.STOP(); check('an action refused, then the session stops: its preview is not cancelled twice', lua('OPEN') is None and lua('STALE') == 0, (lua('OPEN'), lua('STALE')))
bad = [i + 1 for i, l in enumerate(src[src.index('-- incoming: apply peer actions'):].split('\n')) if 'tUndoPrev.CancelPreview(' in l]
check('no action cancels its preview behind the back of HD.cancel', not bad, bad)
# a path in hand is worked out again on the ground of now before its preview is shown again (two paths that cross, 26/12/2026)
reset(); g.session(); L.execute("""MOVES, AT = "", 7 CLP = {} H = { BeginVolumeModificationsBlock = function() MOVES = MOVES .. "[" end, EndVolumeModificationsBlock = function() MOVES = MOVES .. "]" end }
  local mo = { GetTransform = function() return { GetPos = function() return AT end, WithPos = function(_, v) return v end } end, SetTransform = function(_, v) MOVES = MOVES .. v .. (OPEN and "!" or "") if BREAK then error("no") end end }
  tOwner[CLP] = { tSplines = { { obj = mo, h = { H } } } } undo.PreviewChangeList(CLP) TOOLASKS = OPEN""")
r = g.ACTION(); m = lua('MOVES'); check('a path in hand is moved and put back before its preview is made again', isinstance(r, int) and m == '[7.25][7]' and lua('OPEN') is not None, (r, m, lua('OPEN')))
L.execute('MOVES, BREAK = "", true'); r = g.ACTION(); check('... an error there leaves nothing open, the preview comes back all the same', isinstance(r, int) and lua('MOVES') == '[7.25]' and lua('OPEN') is not None, (r, lua('MOVES')))
# the game's track editor (TrackEditSelection.lua): it looks once whether its piece can go down, and its message counts the reasons as they come
L.execute("""
TRACK = { CanCommitPreview = function(self) while self.changelist do local r = undo.CanCommitPreview(self.previewToken) if r ~= nil then return r end coroutine.yield() end return false end }
TRACK.CommitPreview = function(self)
  if undo.CanCommitPreview(self.previewToken) then undo.CommitPreview(self.previewToken) self.changelist, self.previewToken, DOWN = nil, nil, DOWN + 1 return true end
  for _ in pairs(undo.GetCommitFailReasons(self.previewToken)) do end
  NOES = NOES + 1 return false
end
GAMEOWN, REQ0 = TRACK.CommitPreview, require
require = function(s) if s == "Editors.Track.TrackEditSelection" then return TRACK end return REQ0(s) end
PIECE = function() DOWN, NOES = 0, 0 local _, pt = undo.PreviewChangeList("piece") EDITOR = setmetatable({ changelist = "piece", previewToken = pt }, { __index = TRACK }) end
CLICK = function() CO = coroutine.create(function() return EDITOR:CommitPreview() end) end
FRAMES = function(n) for i = 1, n do if coroutine.status(CO) == "suspended" then local ok, e = coroutine.resume(CO) if not ok then return tostring(e) end end end return coroutine.status(CO) .. " " .. DOWN .. "/" .. NOES end""")
modes(); g.PIECE(); g.CLICK(); r = lua('FRAMES(1)'); check('circuit : seul, la piece est posee tout de suite', r == 'dead 1/0', r)
for nF in (1, 90):
    modes(); g.PIECE(); g.HOLD(True); g.CLICK(); a = lua('FRAMES(%d)' % nF); g.HOLD(False); r = lua('FRAMES(3)')
    check('circuit : clic pendant l\'action d\'un autre (%d image) : il attend, puis la piece est posee une fois' % nF, a == 'suspended 0/0' and r == 'dead 1/0', (a, r))
modes(); g.PIECE(); g.HOLD(True); r = lua('type(undo.GetCommitFailReasons(EDITOR.previewToken))'); check('circuit : les raisons sont toujours une liste', r == 'table', r); g.HOLD(False)
modes(); g.PIECE(); g.HOLD(True); L.execute('SLOT(EDITOR.previewToken).cl = nil'); g.CLICK(); g.FRAMES(2); g.HOLD(False); r = lua('FRAMES(3)'); check('circuit : l\'apercu ne revient pas : la piece est refusee, l\'editeur continue', r == 'dead 0/1', r)
# an error in the track editor stops it for good, still on the screen: it is written down and the editor is closed
L.execute("""
REQ1, CLOSED, CUR = require, 0, nil
EDMODE = { Run = function(self) error("the game's own") end }
GAMERUN = EDMODE.Run
local UI = { GetModeHelperEntity = function() return "ui" end, SetNewMode = function(s) if s == "Select" then CLOSED = CLOSED + 1 if not STAYS then CUR = nil end end end }
require = function(s) if s == "Editors.Track.TrackEditMode" then return EDMODE end if s == "Editors.Shared.BaseUIMode" then return UI end return REQ1(s) end
api.world = api.world or {}
api.world.GetWorldAPIs = function() return { ModeHelperComponent = { GetCurrentMode = function(_, e) if e == "ui" then return CUR end end } } end
OPENED = function(fnMain) CLOSED = 0 CUR = { MainRun = fnMain, tActiveData = {} } local m = CUR RUN = coroutine.create(function() EDMODE.Run(m) end) coroutine.resume(RUN) end
LOOK = function(n) for i = 1, n do coroutine.resume(RUN, 0.1, 0.1) TRACKWATCH() end return CLOSED end""")
modes(); check('circuit : la boucle de l\'editeur est celle du mod', lua('EDMODE.Run ~= GAMERUN'))
L.execute('SEEN = 0 OPENED(function() while true do local a = coroutine.yield() if a == 0.1 then SEEN = SEEN + 1 end end end)'); r = lua('LOOK(700)'); check('circuit : un editeur qui marche recoit chaque image et n\'est jamais ferme', r == 0 and lua('SEEN') == 700, (r, lua('SEEN')))
L.execute('CUR.MainRun = nil CUR.bStopRunning = true CUR.run = coroutine.create(function() end) coroutine.resume(CUR.run)'); r = lua('LOOK(700)'); check('circuit : un editeur que le jeu ferme lui-meme est laisse tranquille', r == 0, r)
L.execute('OPENED(function() coroutine.yield() error("bad argument") end)'); a = lua('LOOK(19)'); r = lua('LOOK(60)'); check('circuit : un editeur arrete par une erreur est ferme, une fois', a == 0 and r == 1 and lua('CUR') is None, (a, r))
L.execute('STAYS = true OPENED(function() error("bad argument") end)'); r = lua('LOOK(320)'); check('circuit : s\'il reste, il est ferme de nouveau, pas a chaque image', r == 2, r)
L.execute('STAYS = nil CUR = nil')
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
