"""Undo and redo by several players at once, without the game: a host and its guests, each with its own stack of steps, build, undo and do
again at random while their messages are on the way. At the end every game must hold the same changes, and no zoo was asked for.
Also: what the same games did before (the last step of each one's own stack was undone).     python undosync_test.py [games of each kind]"""
import os, random, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []
SRC = open(os.path.join(HERE, 'dev', 'undosync.lua'), encoding='utf8').read()
L = lupa.LuaRuntime(unpack_returned_tuples=True); L.execute('MPZ = {}'); M = L.execute(SRC)
LIST = L.eval('function(...) return { ... } end')
# the parts of coop.lua that undo, as they are, over a pretend game (G)
COOP = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
def first(x): return x[0] if isinstance(x, tuple) else x   # (Took gives the names told, then all of them)
def cut(a, b): i = COOP.index(a); return COOP[i:COOP.index(b, i)]
REAL = L.execute('''return function(G)
  local function L(s) end
  local bSusp, bStop, bRemote, bTerOpen, nTerOpen, nFrom = false, false, false, false, 0, 1
  local MPZ = { nTicks = 1, Coop = { tInject = {} }, sCoopPeer = G.host }
  local api = { time = { GetTotalTimeUnscaled = function() return G.now() / 20 end }, undo = { IsBusy = function() return false end, IsPreviewingChangeList = function() return false end,
    IsOperationComplete = function(w) return w == "w" end, CanUndo = function() return G.can("UNDO") end, CanRedo = function() return G.can("REDO") end, ClearHistory = function() G.forget() end, GetCheckpointData = function() return { nMpzStep = G.top() } end } }
  local undo, H = { CanRedo = api.undo.CanRedo, ClearHistory = api.undo.ClearHistory }, {}
  local tStats = {}
  local HD = { US = G.US, nRide = 0, nLater = 0, undoRide = function() return false end, leaveTrack = function() return true end, took = function(w, t) if t then return t[1] end return (G.US:Took(w)) end }
  local tUndoPrev = { IsOperationComplete = api.undo.IsOperationComplete, IsPreviewingChangeList = api.undo.IsPreviewingChangeList }
  local prevUndo, prevRedo = function() return G.engine("UNDO") and "w" or nil end, function() return G.engine("REDO") and "w" or nil end
  local function out(s, k) G.out(s, k) end
  HD.clear = function(_, f, fNo) G.clear(f, fNo) end
  local function uncovered(s) G.uncovered(s) end
  HD.heal, HD.toldAt = uncovered, function() end   -- (here, a place put right from the host's counts as its zoo)
  local function acquire() end
  local function idle() return true end
  local function wait(fn) G.during() assert(fn()) end   -- (the game goes on meanwhile: its story as well)
  local function strokeEnd() if nTerOpen > 0 then nTerOpen = 0 G.mark() end end
  MPZ.Coop.StrokeEnd = strokeEnd
''' + cut('HD.undoCheck = function()', 'HD.undoData = ') + cut('HD.tUndoAsk = {}', '---------------------------------------------------------------- incoming') + cut('HD.undoStep = function(', 'H.PING = ') + '''
  return { story = function() if G.unseen() then api.undo.ClearHistory() else undo.ClearHistory({}) end end,
    ask = function(sWhat, nOpen) nTerOpen = nOpen undo[sWhat == "UNDO" and "Undo" or "Redo"]() return table.remove(MPZ.Coop.tInject) ~= nil end,
    no = function(sKey) return HD.answer({ "PATH", sKey = sKey }, "REFUSED|PATH|approx=true can=false x") end,
    refused = function(sKey, k, bAny)   -- (bAny: as many as come, whatever the time between them)
      if bAny then HD.tBackOf = {} end
      return HD.takeBack(k, { "REFUSED", "PATH", "x", sKey = sKey }, "REFUSED|PATH|approx=true can=false x") end,
    pump = function(nOpen)   -- what this game has to tell itself
      local q = table.remove(MPZ.Coop.tInject, 1)
      if not q then return nil end
      nTerOpen = nOpen nFrom = 0 local a = {} for x in (q.s .. "|"):gmatch("(.-)|") do a[#a + 1] = x end
      return H[a[1]](a) end,
    told = function(s, k, nOpen) nTerOpen = nOpen nFrom = k local a = {} for x in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = x end return H[a[1]](a) end }
end''')
def check(n, c, i=''): RES.append(bool(c)); print('%s %-82s %s' % ('PASS' if c else 'FAIL', n, '' if c else i), flush=True)
class Game:
    """a pretend game: its stack of steps as the real one keeps it, and what coop.lua does with undosync.lua"""
    def __init__(s, net, no, old, keep):
        s.net, s.no, s.old, s.keep, s.steps, s.undone, s.open, s.here = net, no, old, keep, [], [], [], {}
        s.u = M.New('g%d' % no); s.box = []; s.refused = 0; s.nUndo = 0; s.theirs = False; s.talk = []; s.wait = {}; s.nClear = 0
        if net.real: s.lua = REAL(L.table_from(dict(host='host' if no else None, US=s.u, now=lambda: net.t, can=lambda w: bool(s.open or (s.steps if w == 'UNDO' else s.undone)), top=s.top, engine=s.engine, forget=s.forget, during=s.during, unseen=lambda: net.unseen, mark=s.mark, clear=s.clear, uncovered=lambda x: setattr(s, 'refused', s.refused + 1),
            out=lambda m, k=None: s.send(('NUMBERS', m), s.net.near(s)[int(k) - 1] if k else None))))
    # the game
    def commit(s, k): s.open.append(k); s.here[k] = s.here.get(k, 0) + 1; s.u.Made(s.u, LIST(k))
    def mark(s):
        n = s.u.Mark(s.u); s.steps.append((n, s.open)); s.open = []; s.undone = []; s.steps = s.steps[-s.keep:]   # (the game makes a step even of nothing)
    def forget(s): s.steps = []; s.undone = []
    due = False
    def during(s):
        if s.due and s.net.r.random() < 0.5: s.due = False; s.story()
    def story(s):   # a new objective: the game closes the step, then forgets them all (ScenarioScriptManager.lua)
        s.mark(); s.theirs = False; s.lua.story()
    def top(s): return s.steps[-1][0] if s.steps else None
    def engine(s, what):
        if s.open:   # (gone for good, whichever was asked)
            for k in s.open: s.here[k] -= 1
            s.open = []; return True
        if what == 'UNDO':
            if s.steps: st = s.steps.pop()
            else: return False
            s.undone.append(st)
            for k in st[1]: s.here[k] -= 1
        else:
            if not s.undone: return False
            st = s.undone.pop(); s.steps.append(st)
            for k in st[1]: s.here[k] += 1
        return True
    # coop.lua: this player acts
    def send(s, m, but=None):
        for o in s.net.near(s): 
            if o is not but: s.net.post(s, o, m)
    def clear(s, f, fNo):   # HD.clear: every other game has answered
        s.nClear += 1; s.wait[s.nClear] = [len(s.net.near(s)), f]
        for o in s.net.near(s): s.net.post(s, o, ('SEEN', s.nClear))
    def pump(s):
        r = s.lua.pump(int(bool(s.open and s.theirs))); s.theirs = s.theirs and bool(s.open)
        if r and 'TAKEBACK' in r: s.net.said.append(r)
    def act(s, r):
        x = r.random() * (0.72 if s.net.build else 1)
        if x < 0.62:
            k = s.u.Key(s.u); n = r.choice((1, 1, 1, 2, 3))
            s.commit(k); s.mark(); s.send(('MAKE', k, n))   # (one change here may be several messages: as many steps there)
        elif x < 0.72:   # a stroke of the ground: several changes, one step
            ks = [s.u.Key(s.u) for _ in range(r.randint(2, 4))]
            for k in ks: s.commit(k); s.send(('EDIT', k))
            s.mark(); s.send(('CKPT',))
        else: s.undoredo('UNDO' if x < 0.9 else 'REDO')
    def undoredo(s, what):
        if s.net.real:
            n = int(bool(s.open and s.theirs)); s.nUndo += 1
            if s.lua.ask(what, n): s.lua.told('UNDO|+', 0, 0)
            if not s.open: s.theirs = False
            return
        if s.open and s.theirs:
            if what == 'REDO': return
            s.mark(); s.theirs = False
        s.u.Check(s.u, s.top())
        if not s.engine(what): return
        s.nUndo += 1
        if s.old: s.send((what,)); return
        t = first(s.u.Took(s.u, what)); x = t and s.u.Text(s.u, t)
        if x: s.send(('NUMBERS', x))
        if s.u.Next(s.u): s.settle(None, None)
    def settle(s, frm, sText):
        """what coop.lua does when an undo or redo comes"""
        if s.net.real:
            r = s.lua.told(sText, s.net.near(s).index(frm) + 1, int(bool(s.open and s.theirs))); s.theirs = False
            if not r.startswith('OK|'): s.refused += 1
            return
        s.u.Check(s.u, s.top()); back = []
        if sText:
            if s.open and s.theirs: s.mark(); s.theirs = False
            ok = s.u.Told(s.u, sText); ok, b = ok if isinstance(ok, tuple) else (ok, None)
            if not ok: s.refused += 1; return
            s.send(('NUMBERS', s.u.Text(s.u, LIST(*[x.rsplit('~', 1)[0] for x in sText.split(',')]))), frm)
            back = list(b.values())
        n = 0; s.talk = [t for t in s.talk if s.net.t - t < 200]
        while True:
            w = s.u.Next(s.u)
            if w == 'REDO' and len(s.talk) >= 8: back += list(s.u.Down(s.u).values()); w = s.u.Next(s.u)
            if not w: break
            n += 1; assert n < 500, 'never ends'
            if not s.engine(w): s.refused += 1; return
            back += list((first(s.u.Took(s.u, w)) or LIST()).values())
        if back: s.talk.append(s.net.t); s.send(('NUMBERS', s.u.Text(s.u, LIST(*back))))
    # a message comes
    def recv(s, frm, m):
        c = m[0]
        if c == 'MAKE' and s.net.r.random() < s.net.refuse and (not s.net.only or m[1].startswith(s.net.only)):
            if s.open: s.mark()
            s.u.Heard(s.u, m[1]); s.net.post(s, frm, ('NO', s.lua.no(m[1]).split('\x1f')[1]))
        elif c == 'NO':
            if not s.lua.refused(m[1], s.net.near(s).index(frm) + 1, s.net.many): s.net.said.append('zoo')
        elif c == 'SEEN': s.net.post(s, frm, ('SEEN!', m[1]))
        elif c == 'SEEN!':
            w = s.wait[m[1]]; w[0] -= 1
            if w[0] == 0: w[1](); s.pump()
        elif c == 'TOOKBACK': pass
        elif c == 'MAKE':
            if s.open: s.mark()
            for _ in range(m[2]): s.commit(m[1]); s.mark()
            s.send(m, frm)
        elif c == 'EDIT': s.commit(m[1]); s.theirs = True; s.send(m, frm)
        elif c == 'CKPT':
            if s.open and s.theirs: s.mark()
            s.theirs = False; s.send(m, frm)
        elif c == 'NUMBERS': s.settle(frm, m[1])
        elif s.engine(c): s.send(m, frm)
        else: s.refused += 1
    def state(s): return sorted(k for k, n in s.here.items() if n > 0)
class Net:
    unseen = False
    def __init__(s, r, n, old=False, keep=49, lag=6, real=False, refuse=0, many=True, only=None, build=False): s.real, s.refuse, s.many, s.said, s.only, s.build = real, refuse, many, [], only, build; s.r, s.lag, s.t, s.q = r, lag, 0, {}; s.g = [Game(s, i, old, keep) for i in range(n)]; s.msgs = 0
    def near(s, g): return s.g[1:] if g.no == 0 else s.g[:1]
    def post(s, a, b, m): s.msgs += 1; q = s.q.setdefault((a.no, b.no), []); q.append((max(s.t + s.r.randint(1, s.lag), q[-1][0] if q else 0), m))
    def step(s):
        s.t += 1
        for (a, b), q in sorted(s.q.items(), key=lambda _: s.r.random()):
            while q and q[0][0] <= s.t: s.g[b].recv(s.g[a], q.pop(0)[1])
    def play(s, nT, p):
        for _ in range(nT):
            for g in s.g:
                if s.r.random() < p: g.act(s.r)
            s.step()
        for i in range(5000):
            if not any(s.q.values()): return True
            s.step()
        return False
N = int(sys.argv[1]) if len(sys.argv) > 1 else 150
def many(n, old=False, p=0.3, keep=10**6, nT=120, real=False):
    M.nSteps = keep; bad = []; und = 0; ref = 0
    for i in range(N):
        net = Net(random.Random(i), n, old, keep, real=real); end = net.play(nT, p); st = [g.state() for g in net.g]
        und += sum(g.nUndo for g in net.g); ref += sum(g.refused for g in net.g)
        if not end or any(x != st[0] for x in st) and (keep > 49 or not any(g.refused for g in net.g)): bad.append((i, end, [sorted(set(x) ^ set(st[0]))[:4] for x in st]))
    return bad, und, ref
for n in (2, 3, 4):
    bad, und, ref = many(n); check('%d players, %d undos and redos at random: the same changes everywhere at the end' % (n, und), not bad and und > 5 * N, bad[:3]); check('... and not one refused', ref == 0, ref)
bad, und, ref = many(2, p=0.9, keep=10**6); check('two players who never stop: the same', not bad and ref == 0, (bad[:3], ref))
for n in (2, 3): bad, und, ref = many(n, real=True); check('the same with what coop.lua itself does, %d players, %d undos and redos' % (n, und), not bad and ref == 0 and und > 5 * N, (bad[:3], ref))
# a change that another game cannot make is taken back everywhere; the zoo is only sent when somebody else's work would go with it
for n, build in ((2, False), (3, False), (2, True), (3, True), (4, True)):
    bad, took, zoo, quiet, lost = [], 0, 0, 0, []
    for i in range(N * 2):
        M.nSteps = 10**6; net = Net(random.Random(i), n, keep=10**6, real=True, refuse=0.06 if not build else 0.15, only='g1:' if build else None, build=build); end = net.play(60, 0.08); st = [g.state() for g in net.g]
        z = sum(x == 'zoo' or x.endswith('|no') for x in net.said) + sum(g.refused for g in net.g); took += net.said.count('OK|TAKEBACK'); zoo += z > 0; quiet += not z
        if not end or not z and any(x != st[0] for x in st): bad.append((i, end, net.said, [sorted(set(x) ^ set(st[0]))[:4] for x in st]))
        # nobody undid anything, and only g1 was refused: what the others built stands in every game, or at least in theirs when the zoo is sent
        if build:
            for g in net.g:
                for k in g.here:
                    if not k.startswith('g1:') and (g.here[k] < 1 if not z else k.startswith(g.u.sMe + ':') and g.here[k] < 1): lost.append((i, g.no, k, net.said))
    check('%d players, %s: %d taken back, the zoo in %d parts of %d; else the same everywhere' % (n, 'nobody undoes' if build else 'changes refused by a game', took, zoo, N * 2), not bad and took > N // 5 and quiet > (N // 2 if n < 4 else N // 5), (bad[:3], took, zoo, quiet))
    if build: check('... and nothing that another player built is ever undone', not lost, lost[:3])
bad, und, ref = many(3, p=0.5, keep=49); check('with the 49 steps the game keeps: the same, or refused by a game that has not got the step any more (%d in %d parts)' % (ref, N), not bad, bad[:3])
bad, und, ref = many(2, old=True); check('(as it was: %d parts out of %d end up different)' % (len(bad), N), len(bad) > N // 4, len(bad))
import re
bad = [l for l in re.findall(r'prevCheckpoint\([^\n]*', COOP) if 'undoData' not in l and l != 'prevCheckpoint(...)']; check('every step marked by coop.lua is known here', not bad and COOP.count('prevCheckpoint(') >= 5, bad)
# a career: at the end of some stages every game forgets its steps, each at its own moment (the host first, a guest a few seconds later, or the other way round)
def career(n, unseen, p=0.02, lag=2, during=False):   # (one action every two or three seconds each, 50 to 100 ms between the games)
    M.nSteps = 49; bad = []; ref = und = 0; seen = 0
    for i in range(N):
        net = Net(random.Random(i), n, real=True, lag=lag); net.unseen = unseen; r = net.r; at = {}
        for t in range(600):
            if t % 150 == 30:
                for g in net.g: at[g.no] = t + r.randint(0, 100)
            for g in net.g:
                if at.get(g.no) == t:
                    if during and g.no == (i + t // 150) % n: g.due = True   # (in the middle of the next undo of another player)
                    else: g.story()
                if r.random() < p: g.act(r)
            net.step()
        for g in net.g:
            if at[g.no] >= 600 or g.due: g.due = False; g.story()
        for _ in range(5000):
            if not any(net.q.values()): break
            net.step()
        else: bad.append((i, 'never ends'))
        st = [g.state() for g in net.g]; z = sum(g.refused for g in net.g); ref += z > 0; und += sum(g.nUndo for g in net.g)
        if not z and any(x != st[0] for x in st): bad.append((i, [sorted(set(x) ^ set(st[0]))[:4] for x in st]))
    return bad, ref, und
for n in (2, 3, 4):
    bad, was, und = career(n, True); bad, ref, und = career(n, False); check('a career, %d players, %d undos and redos, four objectives: the same everywhere, the zoo in %d parts of %d (it was %d)' % (n, und, ref, N, was), not bad and ref * 5 < was, (bad[:3], ref, was))
for n, lag in ((2, 2), (2, 6), (3, 2)):
    bad, ref, und = career(n, False, lag=lag, during=True); check('the objective in the middle of an undo of another player, %d players: never two different zoos without a word (sent in %d of %d)' % (n, ref, N), not bad and ref < N * 0.7, (bad[:3], ref))
# one case after the other, by hand
M.nSteps = 49
def two(): net = Net(random.Random(1), 2); return net, net.g[0], net.g[1]
def build(g): k = g.u.Key(g.u); g.commit(k); g.mark(); g.send(('MAKE', k, 1)); return k
def rest(net):
    for _ in range(60): net.step()
net, a, b = two(); x = build(a); rest(net); y = build(b); rest(net); a.undoredo('UNDO'); rest(net)
check('nothing crosses: the last change goes, alone', a.state() == b.state() == [x], (a.state(), b.state()))
a.undoredo('REDO'); rest(net); check('... and comes back', a.state() == b.state() == sorted([x, y]))
net, a, b = two(); x = build(a); y = build(b); rest(net); a.undoredo('UNDO'); rest(net); check('two changes that crossed, one undo: the same in both games', a.state() == b.state(), (a.state(), b.state()))
a.undoredo('REDO'); rest(net); a.undoredo('REDO'); rest(net); check('... done again: both are back in both games', a.state() == b.state() == sorted([x, y]), (a.state(), b.state()))
net, a, b = two(); x = build(a); rest(net); a.undoredo('UNDO'); b.undoredo('UNDO'); rest(net); check('both players undo the same change at the same moment: undone once', a.state() == b.state() == [])
net, a, b = two(); w = build(a); x = build(a); rest(net); a.undoredo('UNDO'); b.undoredo('UNDO'); rest(net); check('... and not the one before as well', a.state() == b.state() == [w], (a.state(), b.state()))
net, a, b = two(); x = build(a); rest(net); a.undoredo('UNDO'); rest(net); a.undoredo('REDO'); y = build(b); rest(net); check('a redo that crosses a new change: neither stays, but the same in both games, no zoo sent', a.state() == b.state() and a.refused + b.refused == 0, (a.state(), b.state()))
net, a, b = two(); x = build(a); rest(net); b.__init__(net, 1, False, 49); a.undoredo('UNDO'); rest(net); check('the other game loaded the zoo since: refused there, as before (the zoo is shared)', b.refused == 1)
net, a, b = two(); ks = [build(a) for _ in range(60)]; rest(net); [a.undoredo('UNDO') for _ in range(60)]; rest(net); check('more undos than the game keeps steps: as many in both games', a.state() == b.state() == sorted(ks[:11]) and b.refused == 0, (len(a.state()), len(b.state())))
net, a, b = two(); x = build(a); k = a.u.Key(a.u); a.commit(k); a.send(('EDIT', k)); a.undoredo('REDO'); rest(net); check('a redo in the middle of a stroke takes the stroke away: in both games', a.state() == b.state() == [x], (a.state(), b.state()))
net, a, b = two(); x = build(a); rest(net); b.undoredo('UNDO'); rest(net); k = a.u.Key(a.u); a.commit(k); a.send(('EDIT', k)); rest(net); b.undoredo('REDO'); rest(net); check('a redo while the other player is in the middle of a stroke: the stroke stays', a.state() == b.state() and k in a.state(), (a.state(), b.state()))
net = Net(random.Random(1), 2, real=True, many=False); a, b = net.g; w = build(a); rest(net); net.refuse = 1; x = build(a); rest(net); check('a path the other game refuses: taken back, what was there before stays', a.state() == b.state() == [w] and net.said == ['OK|TAKEBACK'], (a.state(), b.state(), net.said))
net.refuse = 1; x = build(a); net.refuse = 0; y = a.u.Key(a.u); a.commit(y); a.mark(); a.send(('MAKE', y, 1)); net.refuse = 0
net.g[1].net = net; q = net.q[(0, 1)]; net.refuse = 1; t = q[-2:]; q.clear(); b.recv(a, t[0][1]); net.refuse = 0; b.recv(a, t[1][1]); rest(net); check('... and what its player built on it goes with it, in both games', a.state() == b.state() == [w] and net.said[-1] == 'OK|TAKEBACK', (a.state(), b.state(), net.said))
net.refuse = 1; x = build(a); rest(net); check('... the third in five minutes: the zoo, as before', net.said[-1] == 'zoo', net.said)
net = Net(random.Random(1), 2, real=True, many=False); a, b = net.g; x = a.u.Key(a.u); a.commit(x); a.mark(); b.u.Heard(b.u, x); y = build(b); rest(net); net.post(b, a, ('NO', x)); rest(net); check('... another player built since: the zoo, and nothing of theirs is undone', net.said == ['OK|TAKEBACK|no'] and y in a.state() and y in b.state(), (net.said, a.state(), b.state()))
u = M.New('g'); [u.Made(u, LIST(u.Key(u))) or u.Mark(u) for _ in range(9000)]; check('what is remembered does not grow for ever, and what is in a step stays known', 0 < L.eval('function(u) local n = 0 for _ in pairs(u.tN) do n = n + 1 end for _, s in ipairs(u.tSteps) do for k in pairs(s.t) do if not u.tN[k] then return -1 end end end return n end')(u) <= 6001)
# (what coop.lua itself does, two games. a is the host)
def pair(): net = Net(random.Random(1), 2, real=True); return net, net.g[0], net.g[1]
net, a, b = pair(); x = build(a); y = build(b); rest(net); a.story(); rest(net); n = net.msgs; b.undoredo('UNDO'); rest(net)
check('an objective in one game only: a Ctrl+Z in the other does nothing on what is older, and nobody is told', a.state() == b.state() == sorted([x, y]) and b.refused + a.refused == 0 and net.msgs == n and len(b.steps) > 0, (a.state(), b.state(), a.refused))
z = build(b); rest(net); b.undoredo('UNDO'); rest(net); check('... what is newer is undone', a.state() == b.state() == sorted([x, y]) and a.refused == 0, (a.state(), b.state()))
b.undoredo('REDO'); rest(net); check('... and done again', a.state() == b.state() == sorted([x, y, z]), (a.state(), b.state()))
b.story(); rest(net); n = net.msgs; a.undoredo('UNDO'); rest(net); check('... the other game gets there: its word settles that too', a.state() == b.state() == sorted([x, y, z]) and a.refused == 0 and net.msgs == n, (a.state(), b.state()))
net, a, b = pair(); x = build(a); y = build(b); rest(net); a.story(); b.undoredo('UNDO'); rest(net); check('a Ctrl+Z that crosses the objective: it comes back by itself, no zoo sent', a.state() == b.state() == sorted([x, y]) and a.refused + b.refused == 0, (a.state(), b.state(), a.refused))
net, a, b = pair(); x = build(a); rest(net); b.undoredo('UNDO'); rest(net); a.story(); b.undoredo('REDO'); rest(net); check('a Ctrl+Y that crosses it: the same', a.state() == b.state() == [] and a.refused + b.refused == 0, (a.state(), b.state(), a.refused))
net, a, b = pair(); x = build(a); rest(net); a.story(); z = build(b); rest(net); a.undoredo('UNDO'); rest(net); check('something built as the objective changed is undone alone', a.state() == b.state() == [x] and a.refused + b.refused == 0, (a.state(), b.state()))
# (a change told in two messages, the objective between the two)
net, a, b = pair(); k = a.u.Key(a.u); a.commit(k); a.mark(); a.commit(k); a.mark(); b.commit(k); b.mark(); b.story(); b.commit(k); b.mark(); net.q.clear(); a.undoredo('UNDO'); rest(net)
check('half of a change was forgotten: it does not go by halves', a.refused + b.refused > 0 or a.here[k] == b.here[k] == 2, (a.here, b.here))
for what in ('UNDO', 'REDO'):
    net, a, b = pair(); k = build(a); rest(net)
    if what == 'REDO': a.undoredo('UNDO'); rest(net); b.due = True; a.undoredo('REDO')
    else: x = build(b); a.undoredo('UNDO'); b.due = True
    net.r = random.Random(2 if what == 'UNDO' else 3); rest(net); rest(net); check('the objective in the middle of a %s that came: the same in both, or refused' % what, not b.due and (a.state() == b.state() or a.refused + b.refused > 0), (a.state(), b.state()))
net, a, b = pair(); a.story(); check('nothing was built yet: nothing is told', net.msgs == 0)
u = M.New('ab'); u.Heard(u, 'cd:5'); u.Heard(u, 'cd:900')
check('a word that means nothing changes nothing', [u.PastTold(u, s) for s in ('ef~5', '', 'x', 'cd', 'cd~', '~3', 'cd~5|1', 'c d~5', 'cd~-1', 'cd~99999999999999999999999')] == [None] * 10 and not u.Past(u, 'cd:5'))
x = u.PastTold(u, 'zzz~1,cd~900000,ab~70000,ef~5000'); check('... nor does one that settles what nobody made yet; the rest of it counts', x == 'cd~1000' and u.Past(u, 'cd:900') and not u.Past(u, 'cd:1001') and not u.Past(u, 'ab:1') and not u.Past(u, 'ef:101'), x)
[u.Heard(u, 'cd:' + '9' * i) for i in (10, 19, 30)]; check('a name with a number that makes no sense stops nothing', not u.Past(u, 'cd:' + '9' * 30) and u.PastTold(u, 'cd~2000') is None)
u = M.New('ab'); k = u.Key(u); u.Made(u, LIST(k)); u.Mark(u); u.Cleared(u); check('a change that must go, or not stay (a path refused): still refused here once settled', first(u.Told(u, k + '~1', True)) is False and first(u.Told(u, k + '~1')) is True)
check('the game gets its own function back when the session ends', 'rawset(undo, "ClearHistory", HD.prevClear)' in COOP)
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
