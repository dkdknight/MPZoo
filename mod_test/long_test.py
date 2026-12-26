"""Two PCs, a long game: the two players build at the same time, without a pause, for as long as asked: plants, paths, ground, undo and
redo, hour and speed. Every few minutes both stop and the two zoos are compared: parts, paths, ground, animals, money. The zoo must never
have been sent again, and the games hold.      python long_test.py [minutes, 180 by default] [seed] [minutes between two comparisons, 8]
With a fourth argument, it stops at the first difference (to look for its cause in the logs)."""
import random, sys, time
from tlib import *
from path2_test import MSG, line, diff
from hand_test import grid, differ, syncs
MIN = float(sys.argv[1]) if len(sys.argv) > 1 else 180
rnd = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1)
EVERY, STOP = float(sys.argv[3]) if len(sys.argv) > 3 else 8, len(sys.argv) > 4
SPOTS = [(x, z) for x in (100, 140, 180, 220) for z in (-420, -380, -340, -300)]
ANIMALS = "(function() local n=0 for _ in pairs(api.world.GetWorldAPIs().animalsDataHelpers:GetAllAnimalEntities() or {}) do n=n+1 end return n end)()"
STAT = "(function() local s=MPZ.Coop.tStats return s.nOk..' ok, '..s.nRefused..' refused, '..s.nError..' error, '..(s.nLost or 0)..' lost, '..math.floor(collectgarbage('count')/1024)..' MB of Lua' end)()"
def start(pc):
    """one change of one player, started without waiting for its end"""
    x, z = rnd.choice(SPOTS); x += rnd.uniform(-6, 6); z += rnd.uniform(-6, 6); k = rnd.random()
    if k < 0.3: s = "MPZ.tGroup={sOp='PLACE',sName='Plant_Candelabra_Aloe_Medium_01',n=%d,x=%.2f,y=2.25,z=%.2f} return dofile('%st_group.lua')" % (rnd.randint(1, 8), x, z, D)
    elif k < 0.4: s = "MPZ.tGroup={sOp='MOVE',x=%.2f,y=2.25,z=%.2f} return dofile('%st_group.lua')" % (x, z, D)
    elif k < 0.55: s = "MPZ.tPath={sMsg=[[%s]],x0=%.2f,z0=%.2f,x1=%.2f,z1=%.2f,nAct=1} return dofile('%st_path2.lua')" % (MSG, x - 9, z, x + 9, z + rnd.uniform(-5, 5), D)
    elif k < 0.75: s = "MPZ.tStroke={x=%.2f,y=2.2,z=%.2f,n=%d,nStep=0.8,nRadius=4,nStrength=%.2f} return dofile('%st_stroke.lua')" % (x, z, rnd.randint(5, 25), rnd.choice((0.3, -0.3)), D)
    elif k < 0.93: s = "if not api.undo.IsBusy() then api.undo.Undo() end return 1"
    else: s = "if not api.undo.IsBusy() and api.undo.CanRedo() then api.undo.Redo() end return 1"
    lua(pc, s, 1)
def quiet():
    t = time.time()
    while time.time() - t < 90:
        r = both("tostring(MPZ.Coop.bBusy or api.undo.IsBusy() or false)..tostring(api.undo.IsPreviewingChangeList())"); time.sleep(3)
        if r == both("tostring(MPZ.Coop.bBusy or api.undo.IsBusy() or false)..tostring(api.undo.IsPreviewingChangeList())") == ('falsefalse', 'falsefalse'): time.sleep(5); return
def cells(g, x0, x1, z0, step=3.0):
    """where the paths differ, and what each game has there (rows of cells along x)"""
    nx = int((x1 - x0) / step + 0.001) + 1
    s = lambda c: '-' if c is None else '%.2f %s' % (c[0], c[1][-12:])
    return ['(%.0f %.0f) %s | %s' % (x0 + i % nx * step, z0 + i // nx * step, s(a), s(b)) for i, (a, b) in enumerate(zip(*g)) if differ([a], [b])]
def compare(n):
    quiet(); bad = []
    for _ in range(4):   # (what is on its way arrives)
        bad = []
        p = both(PARTS); a = both(ANIMALS); m = both("math.floor(api.world.GetWorldAPIs().money:GetCash())")
        if p[0] != p[1]: bad.append('parts %s %s' % p)
        if a[0] != a[1]: bad.append('animals %s %s' % a)
        k, w = 0, []
        for x in (100, 140, 180, 220):
            g = [grid(pc, (x - 18, -430, x + 18, -290), 3.0) for pc in (1, 2)]; k += max(0, differ(*g))
            if differ(*g) > 0: w += cells(g, x - 18, x + 18, -430)
        if k: bad.append('%d cells of path: %s' % (k, ', '.join(w[:12])))
        for x in (90, 120, 150, 200, 230):
            c, h = diff(*(line(pc, x, -435, x, -285) for pc in (1, 2)))
            if c: bad.append('%d points of ground at x=%d, up to %.2f m' % (c, x, h))
        if not bad: break
        time.sleep(8)
    check('after %d min and %d changes: the same zoo' % ((time.time() - t0) / 60, n), not bad, '; '.join(bad) if bad else 'parts %s, animals %s, money %s' % (p[0], a[0], m))
    print('     PC1 %s\n     PC2 %s' % both(STAT), flush=True)
    return not bad
t0 = time.time(); s0 = syncs(); n = 0; tCmp = t0; nBad = 0
while time.time() - t0 < MIN * 60:
    for pc in rnd.sample((1, 2), rnd.choice((1, 2, 2))): start(pc); n += 1
    if rnd.random() < 0.02: lua(1, "pcall(function() api.world.GetScript(api.world.GetActive()):GetHUD():ChangeSimulationSpeedSettings(%d) end) return 1" % rnd.randint(1, 3), 1)
    time.sleep(rnd.uniform(0.2, 4))
    if time.time() - tCmp > EVERY * 60:
        if not (alive(1) and alive(2)): break
        nBad += not compare(n); tCmp = time.time()
        if syncs() != s0: print('     the zoo was sent: %s -> %s' % (s0, syncs()), flush=True)
        if nBad >= (1 if STOP else 3): break
check('both games hold', alive(1) and alive(2))
if alive(1) and alive(2): compare(n); check('the zoo was never sent again', syncs() == s0, '%s -> %s' % (s0, syncs()))
summary(t0); sys.exit(0 if all(r[1] for r in RES) else 1)
