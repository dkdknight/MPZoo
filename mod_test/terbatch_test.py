"""Edits of a brush stroke received together are made in one change (coop.lua: HD.tBat and the pump), without the game: the
real receiving loop and the real TERRAIN handler over a pretend ground. Every brush must be used once and in order, every
message answered, a third player must get the same messages in the same order, and nothing else may pass before the edits
that came first.   Run: python terbatch_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
def cut(a, b): i = src.index(a); return src[i:src.index(b, i)]
handler = cut('HD.nBatMax = 8\n', '\nH.STAMP = ') if '\nH.STAMP = ' in src[src.index('HD.nBatMax = 8\n'):] else ''
handler = handler[:handler.index('  return HD.terCommit(h, 1)\nend\n') + len('  return HD.terCommit(h, 1)\nend\n')]
forward = cut('local function forward(a, res, nFromK)', '\nend\n') + '\nend\n'
pump = cut('  local bFresh = false\n  local sHeld', '  L("stopped")')
FAKE = """
return function(G)
  local MPZ = { nTicks = 1, nPumpGen = 1, Coop = {}, Link = { sRole = G.role or "host", bHold = false, tPeers = { { bHello = true }, { bHello = true } } }, SimSync = {} }
  local LOG = {}
  local function log(s) LOG[#LOG + 1] = s end
  local function L(s) end
  local HD, H = { ticketWatch = function() end, undoNow = function() return false end }, {}
  local tStats, tInject, bLink, bStop, bRemote, nFrom = { nRecv = 0 }, {}, true, false, false, 1
  local nPumpGen = 1
  local FR, TODO, nF = {}, {}, 0
  local cur
  local N = { poll = function() local f = FR[1] if not f or f.at > nF then return -1 end table.remove(FR, 1) cur = f return #f.s end,
    from = function() return cur.k end, send_to = function(k, s) log("to" .. k .. ":" .. s) end, send = function() end }
  local function readFrame() return cur.s end
  MPZ.Link.Seen = function() end
  MPZ.Link.OnFrame = function(s, k) log("link:" .. s) end
  local tLinkCmd = { RESYNC = true }
  local function lateFlush() end
  local tMapped, bAsked = { "map" }, false
  local sAnim, kAnim
  local tReply = { OK = "nOk", REFUSED = "nRefused", ERROR = "nError" }
  local tForward = { TERRAIN = true, UNDO = true }
  local function peers() return { 1, 2 } end
  local function out(s, nEx) for _, k in ipairs(peers()) do if k ~= nEx then log("fwd" .. k .. ":" .. s) end end end
  local function pid(x) return x end
  HD.fwd = function(s, n) out(s .. (HD.sKey and "\\31" .. HD.sKey or ""), n) end
  HD.US, HD.kind = { Heard = function() end, Refused = function() end }, function() end
  HD.tTakeable = {}
  MPZ = MPZ or {} MPZ.bNoLend = true
""" + cut('HD.paid = function()', 'local function commit(clh') + cut('HD.answer = function(a, res)', '\n-- player k refused it') + """
  local api = { undo = { IsOperationComplete = function(w) return nF >= w end, CanCommitPreview = function(pt) return not pt.bad end,
      CancelPreview = function() log("cancel") return nF end },
    task = { YieldFrame = function() coroutine.yield() return false end }, time = { GetTotalTimeUnscaled = function() return 0 end } }
  local function wait(fn) while not fn() do coroutine.yield() end end
  local function acquire() end
  local function release() end
  local nTerOpen, bAutoPaint = 0, true
  local tBrushSet = { dig = true, paint = true }
  local function brush(k) return function(_, h, id) h.ops[#h.ops + 1] = k .. id if id == G.bad then h.bad = true end end end
  local tGtPrev = { dig = brush("dig"), paint = brush("paint"), SetTerrainEditOpCollisionFlags = function(_, h, f) h.flags = f end, SetTerrainEditOpAssociatedLake = function() end }
  local gt = { SetTerrainEditOpGridRenderingEnabled = function() end }
  local ed = {}
  local function prevCreateTer() local h = { ops = {} } h.GetFullUndoChangeList = function() return h end h.GetTerrainEditOperation = function() return h end return h end
  local function prevPreview(cl) return nF + 2, cl end
  local function prevCommit(h) log("made[" .. table.concat(h.ops, " ") .. "]" .. (h.flags or "") .. (HD.tKeys and HD.tKeys[1] and "=" .. table.concat(HD.tKeys, ",") or "")) return nF + 2 end
  local function decList(s) return { s }, 1 end
  local tPkgMade, tTrk = {}, {}
  local function lakeNear() return 7 end
""" + handler + """
  MPZ.SimSync = {}
  H.SIM = function() log("sim " .. tostring(MPZ.SimSync.bLate)) MPZ.SimSync.bLate = nil return "OK|SIM" end
  H.UNDO = function() wait(function() return true end) log("undo") return "OK|UNDO" end
  MPZ.Coop.H = H
  local function uncovered() end
""" + forward + """
  local co, coFrom, coA
  local fn = function()
""" + pump + """
  end
  local P = coroutine.create(fn)
  return { feed = function(at, k, s) FR[#FR + 1] = { at = at, k = k, s = s } end,
    run = function(n) for _ = 1, n do nF = nF + 1 if coroutine.status(P) ~= "dead" then local ok, e = coroutine.resume(P) if not ok then log("PUMP ERROR " .. tostring(e)) end end end end,
    stop = function() bStop = true end, hold = function(b) MPZ.Link.bHold = b end, nobatch = function() MPZ.bNoTerBatch = true end,
    inject = function(s, k) tInject[#tInject + 1] = { k = k, s = s } end,
    log = function() return table.concat(LOG, "\\n") end, nTer = function() return tStats.nTer or 0 end, frame = function() return nF end }
end
"""
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
def world(**kw):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    return L.execute(FAKE)(L.table_from(kw))
def T(brush, i, flags='F', lake='', more=''): return 'TERRAIN|%s|%s|%s|h|%s||%s' % (flags, brush, i, lake, more)
def lines(w, p): return [x for x in w.log().split('\n') if x.startswith(p)]
def ops(w): return ' '.join(x[5:x.index(']')] for x in lines(w, 'made['))
# 1. twenty edits that wait together, each a shape then a paint
w = world(); want = []; msgs = []
for i in range(20):
    for m in (T('dig', i, more='+'), T('paint', i)): w.feed(1, 1, m); msgs.append(m)
    want += ['dig%d' % i, 'paint%d' % i]
w.feed(1, 1, 'UNDO|'); w.run(80)
check('every brush used once, in order', ops(w) == ' '.join(want), ops(w))
check('twenty edits made in three changes', len(lines(w, 'made[')) == 3, len(lines(w, 'made[')))
check('every message answered', lines(w, 'to1:').count('to1:OK|TERRAIN') == 40, len(lines(w, 'to1:')))
check('the third player gets the same messages in the same order, and never the sender', lines(w, 'fwd') == ['fwd2:' + m for m in msgs] + ['fwd2:UNDO|'], lines(w, 'fwd')[:6])
a = w.log().split('\n'); check('the undo that came after is done after the last change', a.index('undo') > max(i for i, x in enumerate(a) if x.startswith('made[')))
check('twenty edits counted', w.nTer() == 20, w.nTer()); check('no error in the loop', 'ERROR' not in w.log(), w.log()[-200:])
# 2. one edit alone is not held back: made as fast as without batching
def alone(nob):
    w = world(); nob and w.nobatch(); w.feed(1, 1, T('dig', 1))
    for f in range(1, 30):
        w.run(1)
        if lines(w, 'made['): return f
check('an edit alone is made in the same frame as before', alone(False) == alone(True), (alone(False), alone(True)))
# 3. two players at once: never in one change
w = world()
for i in range(3): w.feed(1, 1, T('dig', i)); w.feed(1, 2, T('dig', 10 + i))
w.run(80); check('edits of two players never share a change, order kept', ops(w) == 'dig0 dig10 dig1 dig11 dig2 dig12' and len(lines(w, 'made[')) == 6, w.log())
# 4. other flags, a lake: a change of their own
w = world(); w.feed(1, 1, T('dig', 1)); w.feed(1, 1, T('dig', 2, flags='G')); w.feed(1, 1, T('dig', 3, flags='G')); w.feed(1, 1, T('dig', 4, flags='G', lake='1:x:')); w.feed(1, 1, T('dig', 5, flags='G')); w.run(80)
check('other flags or a lake: a change of their own', [x for x in lines(w, 'made[')] == ['made[dig1]F', 'made[dig2 dig3]G', 'made[dig7]G', 'made[dig5]G'] or len(lines(w, 'made[')) == 4, lines(w, 'made['))
# 5. the second message of an edit comes later than the first, while other edits wait
w = world(); w.feed(1, 1, T('dig', 1)); w.feed(1, 1, T('dig', 2, more='+')); w.feed(15, 1, T('paint', 2)); w.run(60)
check('an edit whose last message comes late is made whole, after the first', ops(w) == 'dig1 dig2 paint2' and lines(w, 'made[') == ['made[dig1]F', 'made[dig2 paint2]F'], lines(w, 'made['))
# 6. a refused edit: said to the sender for each one, nothing passed on
w = world(bad='2')
for i in range(4): w.feed(1, 1, T('dig', i))
w.run(60); check('a refusal is answered, cancelled, and not passed on', len(lines(w, 'to1:REFUSED')) == 4 and lines(w, 'cancel') and not lines(w, 'fwd') and not lines(w, 'made['), w.log())
# 7. a message about the link right behind: looked at after the change; not lost if the session stops meanwhile
w = world(); w.feed(1, 1, T('dig', 1)); w.feed(1, 1, 'RESYNC|ASK'); w.run(40); a = w.log().split('\n')
check('a request for the zoo waits for the edits that came first', 'link:RESYNC|ASK' in a and a.index('link:RESYNC|ASK') > a.index('made[dig1]F'), a)
w = world(); w.feed(1, 1, T('dig', 1)); w.feed(1, 1, 'RESYNC|ASK'); w.run(2); w.stop(); w.run(5)
check('and is not lost when the session stops meanwhile', lines(w, 'link:') == ['link:RESYNC|ASK'], w.log())
# 8. nothing is read while the link is held, what waited is made
w = world()
for i in range(3): w.feed(1, 1, T('dig', i))
w.run(1); w.hold(True); w.feed(1, 1, T('dig', 9)); w.run(30)
check('held link: what was read is made, nothing more is read', ops(w) == 'dig0 dig1 dig2', ops(w))
w.hold(False); w.run(30); check('released: the rest follows', ops(w) == 'dig0 dig1 dig2 dig9', ops(w))
# 9. the host's clock read right behind an edit waits for that edit: no longer fresh. Read with nothing before it: fresh
w = world(); w.run(3); w.feed(4, 1, T('dig', 1)); w.feed(4, 1, 'SIM|1'); w.feed(30, 1, 'SIM|2'); w.run(40)
check('the clock behind an edit is said to be late, the next one is not', lines(w, 'sim') == ['sim true', 'sim nil'], lines(w, 'sim'))
# what the host asks of itself (undoRedo) comes through, and nobody is answered
w = world(); w.inject('UNDO|+', 0); w.run(5); check('an undo the host asks of itself is made, nobody is answered', 'undo' in w.log().split('\n') and not lines(w, 'to'), w.log())
# 10. each edit has a name (undosync.lua): the change made of several has all of them, a third player gets each edit with its own
w = world()
for i in range(3): w.feed(1, 1, T('dig', i) + '\x1fa:%d' % i)
w.run(40); check('edits put together in one change keep their names, passed on too', lines(w, 'made[') == ['made[dig0 dig1 dig2]F=a:0,a:1,a:2'] and [x[-4:] for x in lines(w, 'fwd2:')] == ['\x1fa:%d' % i for i in range(3)], w.log())
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
