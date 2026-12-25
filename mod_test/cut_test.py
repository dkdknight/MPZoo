"""Two PCs: a hole cut in a path with a shape and with a drawn outline, and a shape of path stamped and drawn, by each player: the
same paths in the other game, with undo and redo, and the zoo is never sent again.      python cut_test.py"""
import sys, time
from tlib import *
from path2_test import path
from hand_test import grid, differ, same, syncs
from mmove_test import run
X, Z = 180.0, -300.0
BOX = (X - 20, Z - 8, X + 20, Z + 14)
def shape(pc, t): return run(pc, 'sShape', 't_shape.lua', 'MPZ.tShape={%s}' % t, 60)
s0 = syncs(); e0 = both("tostring(MPZ.Coop.tStats.nError)..' '..tostring(MPZ.Coop.tStats.nRefused)")
r = path(1, X - 15, Z, X + 15, Z, 1); check('a path laid', r.startswith('LAID'), r[:90]); time.sleep(6); same('... the same in both games', BOX)
for pc in (1, 2):
    x = X - 12 + 14 * (pc - 1); who = 'PC%d' % pc
    for name, t in (('cuts a hole with a shape', "bCut=true,x=%s,y=2.2,z=%s,s=1" % (x, Z)), ('cuts a hole with a drawn outline', "bCut=true,bDraw=true,x=%s,y=2.2,z=%s,s=1.2" % (x + 5, Z)),
                    ('stamps a square of path', "x=%s,y=2.2,z=%s,s=2,nCover=3" % (x, Z + 7)), ('draws a square of path', "bDraw=true,x=%s,y=2.2,z=%s,s=2,nCover=5" % (x + 6, Z + 8))):
        g = grid(pc, BOX, 0.5); r = shape(pc, t)
        if not check('%s %s' % (who, name), r.startswith('DONE'), r[:120]): continue
        time.sleep(5); n = differ(g, grid(pc, BOX, 0.5)); check('... the paths changed', n > 0, '%d cell(s)' % n); same('... the same in both games', BOX, 0.5)
        lua(pc, "api.undo.Undo() return 1", 3); time.sleep(6); check('... as before after the undo', differ(g, grid(pc, BOX, 0.5)) == 0); same('... in both games', BOX, 0.5)
        lua(pc, "api.undo.Redo() return 1", 3); time.sleep(6); same('... done again, the same in both games', BOX, 0.5)
time.sleep(4)
check('the zoo was not sent again', s0 == syncs(), '%s -> %s' % (s0, syncs()))
e1 = both("tostring(MPZ.Coop.tStats.nError)..' '..tostring(MPZ.Coop.tStats.nRefused)")
check('no error, nothing refused, the games hold', alive(1) and alive(2) and e0 == e1, (e0, e1))
print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
sys.exit(0 if all(r[1] for r in RES) else 1)
