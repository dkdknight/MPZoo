"""A player leaves for the planet hub while another one builds, again and again (threegames.py: the real link.lua and coop.lua, the game closed). The game waits for its own
tools to close, shows the hub, and keeps the zoo in the background. A preview made or finished there stays open in that zoo for ever, and this game refuses from then on
whatever the others build.   python hubgo_test.py [seeds]"""
import sys
import threegames as R
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)[:400]), flush=True)
def scene(who, trips=7):
    def f(G, frames):
        for g in G.values(): g.execute('PLAY = 0.4')
        for i in range(trips):
            frames(40 + 13 * i % 37)
            G[who].execute('if not LOADING then goHub(%d) end' % (60 + 31 * i % 170)); frames(420)
        g = G[who].globals(); f.away, f.ghost, f.wait = g.NAWAY, g.GHOST, g.NWAIT or 0
        f.trips = sum('back in the zoo' in str(s) for s in g.MPZ.LOG.values())
    return f
waits = []
for seed in range(1, 1 + int((sys.argv + ['3'])[1])):
    for who in (1, 0):
        s = scene(who); r = R.run(seed, s); waits.append(s.wait); nm = 'seed %d, %s goes: ' % (seed, 'a guest' if who else 'the host')
        check(nm + '%d trips, nothing is shown or made while the zoo is in the background' % s.trips, s.trips >= 5 and not s.away, (s.trips, s.away))
        check('... no preview stays open in it', not s.ghost)
        check('... the hub opens within four seconds (%s frames)' % s.wait, 0 < s.wait < 80, s.wait)
        check('... and the session goes on', r['state'] == ['idletrue'] * 3, r['state'])
check('the way to the hub did wait for a change being made', max(waits) > 6, waits)
def stuck(G, frames):   # a change that never ends
    G[1].execute('api.undo.IsBusy = function() return true end goHub(50)'); frames(700); stuck.wait = G[1].globals().NWAIT; stuck.away = G[1].globals().MPZ.LOG
s = stuck; R.run(1, s); check('a change that never ends: the hub opens after twenty seconds all the same (%s frames)' % s.wait, s.wait and 390 < s.wait < 420, s.wait)
def broken(G, frames):   # an error while it waits: the hub opens at once, the game's own screen goes on
    G[1].execute('api.undo.IsBusy = function() error("x") end goHub(50)'); frames(120); broken.wait = G[1].globals().NWAIT
s = broken; R.run(1, s); check('an error while it waits: the hub opens (%s frames)' % s.wait, s.wait and s.wait < 20, s.wait)
def reopened(G, frames):   # a tool opened again during a long wait is closed before the zoo goes
    G[1].execute('NCLOSE = 0 local c = closeAll closeAll = function() NCLOSE = NCLOSE + 1 return c() end LONG = nFrame + 60 local b = api.undo.IsBusy api.undo.IsBusy = function() return nFrame < LONG or b() end goHub(50)'); frames(300)
    reopened.wait, reopened.n = G[1].globals().NWAIT, G[1].globals().NCLOSE
s = reopened; R.run(1, s); check('after a long wait the tools are closed once more', s.n == 2 and s.wait and s.wait < 200, (s.n, s.wait))
def twice(who, gap):   # back from the hub, and there again at once: the return ends first (issues 20 and 21)
    def f(G, frames):
        g = G[who].globals(); f.t = []
        G[who].execute('goHub(60)')
        for _ in range(200):
            frames(1)
            if g.AWAY: break
        for _ in range(200):
            frames(1)
            if not g.AWAY: break
        frames(gap); G[who].execute('NGO = nFrame goHub(60)'); f.early = None
        for _ in range(460):
            frames(1)
            if g.AWAY: f.early = bool(g.MPZ.Link.bBackFromHub); f.wait = g.nFrame - g.NGO; break
        frames(300); f.end = (bool(g.AWAY), bool(g.MPZ.bFrozen), bool(g.MPZ.Link.bHold)); f.before = g.MPZ.Link.tBeforeHub is not None
    return f
for who, nm in ((0, 'the host'), (1, 'a guest')):
    for gap in (2, 20, 45):
        s = twice(who, gap); r = R.run(5 + gap, s)
        check('%s opens the hub again %d frames after its return: once the return is over (%s frames)' % (nm, gap, getattr(s, 'wait', None)), s.early is False and s.wait < 110, (s.early, getattr(s, 'wait', None)))
        check('... and the session goes on', not any(s.end) and r['state'] == ['idletrue'] * 3, (s.end, r['state']))
    check('... the animals are listed before the hub for a guest only', s.before == (who == 1), s.before)
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
