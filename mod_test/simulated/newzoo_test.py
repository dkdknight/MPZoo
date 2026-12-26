"""A guest is sent a new zoo while many changes of the others still wait behind a preview that never ends in its game: it must drop them and load at
once, and end with the host's zoo (the real link.lua and coop.lua, the game closed).   python newzoo_test.py"""
import os, sys
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
import random_test as R
src = open(os.path.join(HERE, 'simulated', 'random_test.py'), encoding='utf8').read()
body = src[src.index('def run('):src.index("if __name__ == '__main__'")]
# the same three games as random_test.py, with a scene of our own in place of its random players
a, b = body.index("        cfg = 'PLAY"), body.index("        setall('PLAY = nil')")
body = body[:a] + "        T = scene(G, frames, WIRE, now)\n" + body[b:]
body = body.replace('return dict(', 'return dict(t=T, ').replace('def run(seed, secs, undos, hot, crash, share=0, flaky=0)', 'def run(seed, scene)')
exec(body, R.__dict__)
def scene(nMoves, nStuck, how):
    def f(G, frames, WIRE, now):
        g = G[1]
        if nStuck: g.execute('CUR_PT = { at = 1e9 }')   # a preview nobody answers for
        G[0].execute('for i = 1, %d do MPZ.Coop.N.send_to(1, "PLACE|" .. (1000 + i) .. "|tree|" .. i .. "|0|7|0|0|1|0|1|0|1") end' % nMoves)
        frames(10)
        g.execute('CHATS = 0 MPZ.Lobby = MPZ.Lobby or {} local f = MPZ.Lobby.OnFrame MPZ.Lobby.OnFrame = function(a, k) if a[1] == "CHAT" then CHATS = CHATS + 1 end if f then return f(a, k) end end')
        if how == 'chat': G[0].execute('MPZ.Coop.N.send_to(1, "CHAT|Host|hello there")')
        G[0].execute('MPZ.Link.Need(1)')
        t0 = None; t1 = None
        for _ in range(6000):
            frames(1)
            if t0 is None and any(d == 1 and s.startswith('RESYNC|BEGIN') for _k, d, s, _t in WIRE[f.w:]): t0 = now[0]
            st = g.eval('MPZ.Link.sState')
            if st == 'receiving' and g.eval('CUR_PT and CUR_PT.at == 1e9'): g.execute('CUR_PT = nil')   # (the open tool is put down as this begins)
            if st == 'receiving' and t1 is None: t1 = now[0]
            if t1 and st == 'idle' and G[0].eval('MPZ.Link.sState') == 'idle': break
        f.chats = g.eval('CHATS')
        f.log = list(g.eval('MPZ.LOG').values())
        return (t1 - t0) * 0.05 if t0 and t1 else None
    f.w = 0
    return f
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)))
for nm, moves, stuck, how in (('nothing waits', 0, 0, ''), ('40 changes wait behind a stuck preview', 40, 1, ''), ('200 changes and a chat message wait', 200, 1, 'chat'), ('200 changes wait, no preview', 200, 0, '')):
    s = scene(moves, stuck, how)
    r = R.run(3, s)
    print('  ', r['t'], 's before the zoo is received; loads', r['loads'], [l for l in s.log if 'new zoo' in l][:3])
    check(nm + ': the new zoo is taken within 3 s', r['t'] is not None and r['t'] < 3, r['t'])
    check('... loaded once, by that guest only', list(r['loads']) == [1, 0], r['loads'])
    check('... all three end with the same zoo', not any(r['diff']) and r['state'] == ['idletrue'] * 3 and not r['crashes'], (r['diff'], r['state'], r['crashes'][:2]))
    if how == 'chat': check('... the chat message is not lost', s.chats == 1, s.chats)
# a preview is open when the load is due (a load asked then never ends, and the game's watchdog closes the game: real game, 26/12/2026)
def held(bKnown):
    def f(G, frames, WIRE, now):
        g = G[1]
        g.execute('CRASHES = {} SAID = {} MPZ.Lobby = MPZ.Lobby or {} MPZ.Lobby.Announce = function(_, s) SAID[#SAID + 1] = s end')
        if bKnown: g.execute('do local h = api.world.GetWorldAPIs().editors:CreateUndoOperationsHierarchy() h:CreateNewPart("tree", 0) local cl = h:GetFullUndoChangeList() WEAK = setmetatable({ cl }, { __mode = "v" }) api.undo.PreviewChangeList(cl) end local f = frame function frame(dt) f(dt) if LEFTOVER == nil and MPZ.Link.sState == "loading" then collectgarbage() collectgarbage() LEFTOVER = WEAK[1] ~= nil end end')
        else: g.execute('CUR_PT = { at = 0 }')
        f.open = g.eval('CUR_PT ~= nil'); l0 = g.globals().LOADS
        G[0].execute('MPZ.Link.Need(1)'); frames(2400)
        f.left = g.globals().LEFTOVER
        f.first = g.globals().LOADS - l0; f.said = [s for s in g.globals().SAID.values() if 'still in your hand' in s]
        if not bKnown: g.execute('CUR_PT = nil'); frames(600)
        f.n = g.globals().LOADS - l0; f.log = list(g.eval('MPZ.LOG').values())
    return f
s = held(True); r = R.run(3, s)
check('a preview nobody lets go of: cancelled, then loaded', s.open and s.first == 1 and any('nobody lets go of' in l for l in s.log) and not r['crashes'], (s.open, s.first, r['crashes'][:2]))
check('... and nothing of it is left when the zoo is left', s.left == False, s.left)
s = held(False); r = R.run(3, s)
check('a preview that can not be cancelled: no load is started, the player is told', s.open and s.first == 0 and len(s.said) == 1, (s.open, s.first, s.said))
check('... it is loaded once that is gone', s.n == 1 and not any(r['diff']) and r['state'] == ['idletrue'] * 3 and not r['crashes'], (s.n, r['diff'], r['state'], r['crashes'][:2]))
print('%d / %d' % (ok, n)); sys.exit(ok != n)
