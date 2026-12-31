"""Objects while one player is in the planet hub (threegames.py: the real link.lua and coop.lua, the game closed). The game gives the number of a demolished object to a new one; a
player who comes back from the hub reads a minute of messages, and builds meanwhile. What was said of the old object must not reach the new one: the three zoos hold the
same objects at the end. The safety net (the whole zoo sent again) is off here, so that a difference shows.   python hubparts_test.py [seeds] [first]"""
import sys
import threegames as R
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)[:400]), flush=True)
def scene(who, trips=5):
    def f(G, frames):
        def everybody(s):
            for g in G.values(): g.execute(s)
        everybody('HOLD, STEPS, HOT, MINE, SOFT = 4, 4, 40, true, true MPZ.Link.ShareZoo = function() end')
        for i in range(trips):
            everybody('PLAY = nil'); frames(1500)   # (nothing is under way when that player leaves)
            G[who].execute('goHub(%d)' % (700 + 100 * i)); frames(10)
            for k in G:
                if k != who: G[k].execute('PLAY = 0.05')
            frames(720 + 100 * i); G[who].execute('PLAY = 0.2 PLAY0 = 0.2'); frames(200)
    return f
seeds, first = [int(x) for x in (sys.argv[1:] + ['5', '1'][len(sys.argv) - 1:])]
for seed in range(first, first + seeds):
    for who in (1, 0):
        r = R.run(seed, scene(who)); nm = 'seed %d, %s in the hub: ' % (seed, 'a guest' if who else 'the host')
        check(nm + 'the same %d objects in all three zoos after %d changes' % (r['parts'], r['acts']), not any(r['diff']), r['diff'])
        check('... and the session goes on', r['state'] == ['idletrue'] * 3, (r['loads'], r['state']))
# the same with undos: a part whose placement is undone gives its number to the next one too
def undone(who):
    f = scene(who, 3)
    def g(G, frames):
        for x in G.values(): x.execute('UNDOS = true')
        f(G, frames)
    return g
for seed in range(first, first + min(seeds, 3)):
    for who in (1, 0):
        r = R.run(seed, undone(who)); check('seed %d, %s in the hub, with undos: the same %d objects in all three zoos' % (seed, 'a guest' if who else 'the host', r['parts']), not any(r['diff']) and r['state'] == ['idletrue'] * 3, (r['diff'], r['state']))
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
