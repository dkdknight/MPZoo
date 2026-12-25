"""Two PCs: buildings (they stand on a grid) placed by each player, alone and in the same group, moved, demolished, undone. The groups are the same
in both games, and everything is still there once the zoo of the host was saved and loaded: the game does not save a wall or
a building that is in no group, and those of the other player were lost (25/12/2026).
  python building2_test.py   (a shared zoo is open)"""
import sys, time
from tlib import *
t0 = time.time()
if any('session=true' not in val(pc, 'MPZ.Link.State()') for pc in (1, 2)): sys.exit('no running session')
G = "(function() local W=api.world.GetWorldAPIs() local P=W.placement local r,n={},0 for id=1,30000 do local x=P:GetPartResourceName(id) if x=='PartDataBuildingGroup' then r[#r+1]=#(W.scenery_group:GetGroupMembers(id) or {}) elseif x and x:lower()=='fac_guest_toilet' then n=n+1 end end table.sort(r) local h=0 for _,x in ipairs(r) do h=(h*31+x)%1000003 end return n..' toilets, '..#r..' groups '..h end)()"
def same(what, n=None):
    for _ in range(10):
        a, b = both(G)
        if a == b and (n is None or a.startswith('%d toilets' % n)): break
        time.sleep(1.5)
    check(what, a == b and '/' not in a and (n is None or a.startswith('%d toilets' % n)), (a, b)); return a
s0 = same('before: the same groups in both games'); n0 = int(s0.split()[0]); sy = val(2, 'MPZ.Link.nSyncs')
act(1, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-392"); same('a building of the host: its group is there too', n0 + 1)
act(2, "sOp='PLACE',sName='FAC_Guest_Toilet',x=60,y=2.25,z=-470"); s2 = same('a building of the guest: its group is there too', n0 + 2)
check('one more group for each', int(s2.split()[2]) == int(s0.split()[2]) + 2, (s0, s2))
for pc in (1, 2):
    act(pc, "sOp='MOVE',x=%d,y=2.25,z=%d" % ((20, -382) if pc == 1 else (60, -460))); same('moved by PC%d: the groups do not change' % pc, n0 + 2)
    act(pc, "sOp='DELETE'"); same('demolished by PC%d: its group as well' % pc, n0 + 1)
    lua(pc, 'api.undo.Undo() return 1', 2); time.sleep(3); check('undone by PC%d: back, with its group' % pc, same('... the same', n0 + 2) == s2)
# the same building for both: each goes on with the part the other one placed
def near(pc, x, z):   # the number, in the game of pc, of the toilet standing there
    return val(pc, "(function() local W=api.world.GetWorldAPIs() for id=1,30000 do local n=W.placement:GetPartResourceName(id) if n and n:lower()=='fac_guest_toilet' then local ok,p=pcall(function() return W.transform:CalculateWorldPosition(W.scenery_puppets:PlacementIDToEntityID(id)) end) if ok and p and math.abs(p:GetX()-(%d))<2 and math.abs(p:GetZ()-(%d))<2 then return id end end end end)()" % (x, z))
G2 = lambda s: int(s.split()[2])
act(1, "sOp='PLACE',sName='FAC_Guest_Toilet',x=140,y=2.25,z=-300"); s3 = same('a first building of the host', n0 + 3)
m = near(2, 140, -300); check('found in the game of the guest', m.isdigit(), m)
act(2, "sOp='PLACE',sName='FAC_Guest_Toilet',x=180,y=2.25,z=-300,nWith=%s" % m); s4 = same('the guest goes on with the building of the host', n0 + 4)
check('no group more', G2(s4) == G2(s3), (s3, s4))
act(1, "sOp='PLACE',sName='FAC_Guest_Toilet',x=220,y=2.25,z=-300,nWith=%s" % near(1, 180, -300)); s5 = same('... and the host with the part of the guest', n0 + 5)
check('still the same group', G2(s5) == G2(s3), (s3, s5))
act(2, "sOp='MOVE',x=180,y=2.25,z=-310,bSplit=true"); s6 = same('the part of the guest taken out of the building', n0 + 5)
check('one group more', G2(s6) == G2(s3) + 1, (s5, s6))
lua(2, 'api.undo.Undo() return 1', 2); time.sleep(3); check('undone: in the building again', same('... the same', n0 + 5) == s5)
act(1, "sOp='DELETE'"); s7 = same('one part of the building demolished: the others stay in it', n0 + 4); check('the group stays', G2(s7) == G2(s3), (s3, s7))
p = both(PARTS); check('the same parts', p[0] == p[1], p)
st = both("MPZ.Coop.tStats.nRefused..' '..MPZ.Coop.tStats.nError"); check('nothing refused, the zoo was not sent', st == ('0 0', '0 0') and val(2, 'MPZ.Link.nSyncs') == sy, st)
lua(1, 'return MPZ.Link.Resync()', 3); t = time.time()
def loaded(): r = val(2, 'MPZ.Link.nSyncs'); return r.isdigit() and int(r) > int(sy) and 'state=idle session=true' in val(2, 'MPZ.Link.State()')
while time.time() - t < 200 and not loaded(): time.sleep(3)
check('the zoo was really loaded again', loaded(), (sy, val(2, 'MPZ.Link.nSyncs'))); time.sleep(8); same('the zoo of the host saved, and loaded by the guest: every building is still there, those of the guest too', n0 + 4)
p = both(PARTS); check('... and all the parts', p[0] == p[1], p); check('both games hold', alive(1) and alive(2))
sys.exit(0 if summary(t0) else 1)
