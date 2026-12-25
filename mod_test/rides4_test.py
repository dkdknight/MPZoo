"""Two PCs: a transport ride moved in the same selection as plants, then as plants and a piece of path, by each player: everything
in the same place in the other game, one undo takes it all back, and the zoo is never sent again.      python rides4_test.py"""
import sys, time
from tlib import *
from path2_test import path
from hand_test import grid, differ, same as same_path, syncs
from mmove_test import run, mm
import mmove_test
X, Z = -300.0, -330.0
PLANTS = mmove_test.POS.replace('<25', '<300') % (X, Z)
RIDE = "(function() local r={} for _,n in pairs(api.world.GetWorldAPIs().rides:GetAllRides() or {}) do r[#r+1]=tostring(MPZ.SetSync.RideKey(n))..' '..MPZ.TrackMsg.Print(api.track.GetTrackHolder(n))..' '..MPZ.TrackMsg.Way(n) end table.sort(r) return #r..': '..table.concat(r,' ; ') end)()"
def near(a, b):   # (the same ride to 2 cm: a movement written with nine figures does not give the last one back)
    import re
    p, q = re.findall(r'-?\d+\.?\d*', a), re.findall(r'-?\d+\.?\d*', b)
    return len(p) == len(q) > 3 and all(abs(float(i) - float(j)) < 0.02 for i, j in zip(p, q))
def same(name, old=None, sec=16):
    t0 = time.time()
    while True:
        r, p = both(RIDE), both(PLANTS)
        good = near(*r) and p[0] == p[1] and (old is None or not near(r[0], old[0]) and p[0] != old[1])
        if good or time.time() - t0 > sec: break
        time.sleep(1.5)
    check(name, good, r[0] if good else '%s | %s   plants %s | %s' % (r + p)); return r[0], p[0]
BOX = (X - 20, Z - 14, X + 20, Z + 14)
s0 = syncs(); e0 = both("tostring(MPZ.Coop.tStats.nError)..' '..tostring(MPZ.Coop.tStats.nRefused)")
for x, z in ((-420, -250), (-420, -400), (330, -250), (250, -420)):
    r = run(1, 'sRide', 't_ride.lua', "MPZ.tRide={sType='Steam_Train',x=%d,z=%d,bLoop=false}" % (x, z), 40)
    if r.startswith('DONE'): break
if not check('a station placed', r.startswith('DONE'), r[:120]): sys.exit(1)
for pc in (1, 2):
    who = 'PC%d' % pc
    r = run(pc, 'sGroup', 't_group.lua', "MPZ.tGroup={sOp='PLACE',sName='Plant_Candelabra_Aloe_Medium_01',n=3,x=%s,y=2.25,z=%s}" % (X - 16 + 14 * (pc - 1), Z - 5), 40)
    if not check('%s places three plants' % who, r.startswith('done'), r[:80]): break
    time.sleep(4); st = same('... the ride and the plants are the same in both games')
    for name, t in (('moves', "bGroup=true,bRide=true,dx=5,dz=-6"), ('moves and turns', "bGroup=true,bRide=true,dx=-4,dz=5,nYaw=8")):
        r = mm(pc, t)
        if not check('%s %s the ride and the plants together' % (who, name), r.startswith('DONE'), r[:120]): continue
        now = same('... the same in both games', st)
        lua(pc, "api.undo.Undo() return 1", 3); time.sleep(3); b = same('... one undo', now); check('... takes it all back', near(b[0], st[0]) and b[1] == st[1], b)
        lua(pc, "api.undo.Redo() return 1", 3); time.sleep(3); st = same('... done again', b); check('... as after it', near(st[0], now[0]) and st[1] == now[1], st)
    if pc == 1:
        r = path(1, X - 15, Z, X + 15, Z, 1); check('a path laid', r.startswith('LAID'), r[:90]); time.sleep(6); same_path('... the same in both games', BOX)
    g = grid(pc, BOX); r = mm(pc, "tPts={{%s,2.2,%s}},bGroup=true,bRide=true,dz=%d" % (X - 10 + 8 * (pc - 1), Z, -7))
    if check('%s moves the ride, the plants and a piece of path together' % who, r.startswith('DONE'), r[:120]):
        now = same('... the ride and the plants are the same', st); same_path('... and the path', BOX); check('... which changed', differ(g, grid(pc, BOX)) > 0)
        lua(pc, "api.undo.Undo() return 1", 3); time.sleep(6); b = same('... one undo', now); same_path('... the path too', BOX); check('... takes it all back', near(b[0], st[0]) and b[1] == st[1] and differ(g, grid(pc, BOX)) == 0, b)
time.sleep(4)
check('the zoo was not sent again', s0 == syncs(), '%s -> %s' % (s0, syncs()))
e1 = both("tostring(MPZ.Coop.tStats.nError)..' '..tostring(MPZ.Coop.tStats.nRefused)")
check('no error, nothing refused, the games hold', alive(1) and alive(2) and e0 == e1, (e0, e1))
print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
sys.exit(0 if all(r[1] for r in RES) else 1)
