"""The host builds on while a guest loads the zoo, and the game gives the numbers of demolished parts to new ones (threegames.py).
Nothing that waits for that guest may be held for ever, and what was demolished meanwhile is demolished there too.   python whileload_test.py"""
import sys
from concurrent.futures import ProcessPoolExecutor
sys.dont_write_bytecode = True
import threegames as R
HDX = '''local i = 1 while true do local n, v = debug.getupvalue(MPZ.Coop.Forget, i) if not n then break end if n == "HD" then HD = v end if n == "tQueue" then TQ = v end i = i + 1 end'''
OFF = 'MPZ.Link.ShareZoo = function() end MPZ.Link.Differs = function() ND = (ND or 0) + 1 end '
def row(reuse, bp):
    """a part is demolished, then a blueprint or another part takes its number, all of it while guest 2 loads"""
    o = {}
    def f(G, frames):
        for g in G.values(): g.execute(OFF)
        g = G[0]; g.execute(HDX + ' MPZ.Link.Need(2, "test")')
        for _ in range(400):
            frames(1)
            if G[2].globals().LOADING: break
        frames(5); o['loading'] = bool(G[2].globals().LOADING) and g.eval('MPZ.Coop.Mapped[2] == nil')
        g.execute('MPZ.Coop.Out("DELETE|" .. MPZ.Coop.Pid(5) .. "~bench")')
        new = 5 if reuse else 900
        if bp: g.execute('HD.sKey = "ab:1" MPZ.Coop.Out("BLUEPRINT|x|1|0|1") HD.sKey = nil HD.bpWait(2, { [%d] = { s = "bench", x = 1, y = 0, z = 1 } }, "ab:1")' % new)
        g.execute('MPZ.Coop.Out("DO|later")'); frames(3000)
        o['left'] = g.eval('TQ[2] and #TQ[2] or 0'); o['done'] = G[2].globals().DONE; o['stale'] = g.eval('HD.stale(2, %d)' % new)
        o['lost'] = [l for l in g.globals().MPZ.LOG.values() if 'NOT SENT to peer 2' in l]
    R.run(1, f); return o
def builds(a):
    seed, nSave = a; o = {}
    def f(G, frames):
        for g in G.values(): g.execute('HOLD, STEPS, HOT, MINE, SOFT = 4, 2, 40, true, true ' + OFF)
        G[0].execute('FORCED = 0 MPZ.Mend = { Force = function(k) if k == 2 then FORCED = FORCED + 1 end end }')
        if nSave: G[0].execute('''local M = api.game.GetEnvironment():RequireInterface("Interfaces.IParkLoadSaveManager")
          M.SaveParkToFile = function() SAVES = SAVES + 1 local c = {} for k, t in pairs(PARK) do c[k] = {} for a, b in pairs(t) do c[k][a] = b end end for _ = 1, %d do coroutine.yield() end DISK = c return true end''' % nSave)
        for _ in range(3): G[0].execute('PLAY = nil'); frames(700); G[0].execute('PLAY = 0.3 MPZ.Link.Need(2, "test")'); frames(500)
        G[0].execute('PLAY = nil'); frames(700)
        log = list(G[0].globals().MPZ.LOG.values()); o['dirty'] = sum('three times' in l for l in log); o['forced'] = G[0].globals().FORCED
    r = R.run(seed, f); return dict(o, diff=[len(d) for d in r['diff']], crash=len(r['crashes']), state=list(r['state']))
def moved():
    """the placement of a part of the file is undone while guest 2 loads, a blueprint takes its number, and the new part is moved"""
    o = {}
    def f(G, frames):
        for g in G.values(): g.execute(OFF)
        g = G[0]; g.execute(HDX + ' MPZ.Link.Need(2, "test")')
        for _ in range(400):
            frames(1)
            if G[2].globals().LOADING: break
        frames(5); n = len(R.WIRE)
        g.execute('HD.sKey = "ab:1" MPZ.Coop.Out("BLUEPRINT|x|1|0|1") HD.sKey = nil HD.bpWait(2, { [5] = { s = "bench", x = 1, y = 0, z = 1 } }, "ab:1") MPZ.Coop.Out("MOVE|" .. MPZ.Coop.Pid(5) .. "|9|0|9|0|0|1|0|1|0|1")')
        frames(1500); o['moves'] = [s for a, b, s, t in R.WIRE[n:] if (a, b) == (0, 2) and s.startswith('MOVE|5')]
    R.run(1, f); return o
def kinds():
    """what is told during the last save: the parts moved, and whether something no comparison sees was changed"""
    o = {}
    def f(G, frames):
        g = G[0]; g.execute(HDX + ' MPZ.Coop.tDuring = {} HD.mine("MOVE|\\0017\\2|1|2|3") HD.mine("PLACE|9|x")'); o['a'] = (list(g.eval('MPZ.Coop.tDuring').values()), g.eval('MPZ.Coop.tDuring.sOther'))
        g.execute('HD.mine("RIDECOL|1") '); o['b'] = g.eval('MPZ.Coop.tDuring.sOther'); g.execute('MPZ.Coop.tDuring = nil')
    R.run(1, f); return o
def job(a):
    if a[0] in ('moved', 'kinds'): return globals()[a[0]]()
    return jobs(a)
def jobs(a): return row(*a[1:]) if a[0] == 'row' else builds(a[1:])
if __name__ == '__main__':
    n = ok = 0
    def check(s, b, x=''):
        global n, ok; n += 1; ok += bool(b); print('PASS' if b else 'FAIL', s, '' if b else x)
    J = [('row', False, True), ('row', True, False), ('row', True, True)] + [('b', s, 0) for s in range(1, 7)] + [('b', s, 60) for s in (1, 2)] + [('moved',), ('kinds',)]
    with ProcessPoolExecutor(4) as ex: O = list(ex.map(job, J))
    for a, o in zip(J[:3], O[:3]):
        s = 'number used again: %s, by a blueprint: %s' % a[1:]
        check(s + ': all of it reaches the guest, in order', o['loading'] and o['left'] == 0 and o['done'] == 'later;' and not o['lost'], o)
        check('... and the guest can change the new part afterwards', not o['stale'], o)
    for a, o in zip(J[3:-2], O[3:-2]):
        check('the host builds while a guest loads, seed %d, save of %d frames: %s' % (a[1], a[2], 'compared afterwards' if o['dirty'] else 'the same zoo'),
              not o['crash'] and all(x == 'idletrue' for x in o['state']) and (o['diff'] == [0, 0] if not o['dirty'] else o['diff'][0] == 0 and o['forced'] >= 1), o)
    check('a number used again after an undo: the move of the new part does not reach the old one', not O[-2]['moves'], O[-2])
    check('what was done during the last save is known', O[-1] == dict(a=([7], None), b='RIDECOL'), O[-1])
    print('%d / %d reussis' % (ok, n)); sys.exit(ok != n)
