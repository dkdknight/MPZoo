"""An object in a player's hand that another player demolishes at that moment (threegames.py: the real link.lua and coop.lua, the game closed). It must never reach the game again: its
tool is put down, and that player goes on receiving what the others do.   python gonehand_test.py [seeds] [first]"""
import sys
import threegames as R
ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)[:400]), flush=True)
def scene(G, frames):
    for g in G.values(): g.execute('HOLD, HOT, MINE, PLAY, STEPS = 80, 12, true, 0.2, 9999 MPZ.Link.ShareZoo = function() end')   # (a few objects, held for long; no number used twice; the whole zoo is never sent again)
    frames(1500)
    scene.put = sum('in hand is gone, the tool is put down' in str(s) for g in G.values() for s in g.globals().MPZ.LOG.values())
seeds, first, put = [int(x) for x in (sys.argv[1:] + ['12', '1'][len(sys.argv) - 1:])] + [0]
for seed in range(first, first + seeds):
    r = R.run(seed, scene); put += scene.put
    err = sum('reply ERROR' in str(s) for L in R.G.values() for s in L.globals().MPZ.LOG.values())
    check('seed %d: %d changes, %d tools put down, no object that is gone reaches the game' % (seed, r['acts'], scene.put), not r['crashes'], r['crashes'][:3])
    check('... every change of the others is made', not err, err)
    check('... the same %d objects in all three zoos' % r['parts'], not any(r['diff']) and r['state'] == ['idletrue'] * 3, (r['diff'], r['state']))
check('it did happen (%d times)' % put, put >= seeds)
# the tool was closed (Escape), another one is open: it must not be closed because what the first one held is demolished
def another(tool):
    def f(G, frames):
        g = G[1]; frames(5)
        g.execute('local h = api.world.GetWorldAPIs().editors:CreateUndoOperationsHierarchy() local c = h:EditExistingPart(7, 0, 0) h:StartEditingPart_Scenery(c) MODE = "Tool" local _, pt = api.undo.PreviewChangeList(h:GetFullUndoChangeList()) api.undo.CancelPreview(pt) MODE = "%s" SETMODE = 0' % tool); frames(5)
        G[0].execute('local h = api.world.GetWorldAPIs().editors:CreateUndoOperationsHierarchy() h:DestroyExistingPart(7) local _, pt = api.undo.PreviewChangeList(h:GetFullUndoChangeList()) for _ = 1, 3 do api.undo.CanCommitPreview(pt) end api.undo.CommitPreview(pt) api.undo.Checkpoint({})'); frames(200)
        f.closed, f.gone = g.globals().SETMODE, g.eval('PARK.parts[7] == nil')
    return f
a, b = another('Other'), another('Tool'); R.run(1, a); R.run(1, b)
check('what a closed tool held is demolished: another tool stays open', a.gone and a.closed == 0, (a.gone, a.closed)); check('... the same tool, still open, is put down', b.gone and b.closed == 1, (b.gone, b.closed))
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
