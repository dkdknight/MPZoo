"""Two PCs: the water network, made by each player with the calls of the game's own tool: junctions, pipes, removed one by one, in the network
of the other player too. The same in both games, without sending the zoo.   python plumb2_test.py   (a shared zoo is open)"""
import sys, time
from tlib import *
t0 = time.time()
if any('session=true' not in val(pc, 'MPZ.Link.State()') for pc in (1, 2)): sys.exit('no running session')
for pc in (1, 2): lua(pc, "return dofile('%st_pipe.lua')" % D, 3)
T = 'MPZ.PlumbSync.Text()'; P = 'api.world.GetWorldAPIs().park'
def same(what, want):
    for _ in range(12):
        a, b = both(T)
        if a == b and want(a): break
        time.sleep(1)
    check(what, a == b and want(a), (a[:150], b[:150])); return a
def count(s): w = s.split(); return int(w[2]), int(w[4])   # junctions, pipes
s0 = same('the same network at the start', lambda s: 'nodes' in s); j0, p0 = count(s0); sy = val(2, 'MPZ.Link.nSyncs')
def make(pc, x, z):   # two junctions of that player, joined: MPZ.TP.a and MPZ.TP.b
    lua(pc, "MPZ.TP.Pair(%d,2.3,%d) return 1" % (x, z), 3)
for pc, x, z in ((1, 40, -300), (2, 60, -340)):
    a = both(T)[0]; ja, pa = count(a); make(pc, x, z)
    b = same('PC%d: two junctions and a pipe' % pc, lambda s: count(s) == (ja + 2, pa + 1))
# each goes on with the junction of the other one
near = lambda x, z: "(function() local W=api.world.GetWorldAPIs() for id in pairs(MPZ.PlumbSync.tJunction) do local p=W.transform:HasTransform(id) and W.park:GetPlumbingNodePosition(id) if p and math.abs(p:GetX()-(%d))<1 and math.abs(p:GetZ()-(%d))<1 then return id end end end)()" % (x, z)
ja, pa = count(val(1, T)); lua(2, "return %s:PlumbingAddPipe(%s, %s)" % (P, near(40, -300), near(60, -340)), 3); same('PC2 joins its network to the one of PC1', lambda s: count(s) == (ja, pa + 1))
lua(1, "%s:PlumbingRemovePipe(%s, %s) return 1" % (P, near(60, -340), near(72, -340)), 3); same('PC1 removes a pipe of PC2', lambda s: count(s) == (ja, pa))
lua(2, "api.entity.DestroyEntity(%s) return 1" % near(52, -300), 3); same('PC2 removes a junction of PC1, its pipe goes with it', lambda s: count(s) == (ja - 1, pa - 1))
for pc, x, z in ((1, 40, -300), (2, 60, -340), (1, 72, -340)): lua(pc, "api.entity.DestroyEntity(%s) return 1" % near(x, z), 3); time.sleep(.4)
same('all removed: as at the start', lambda s: s == s0)
check('without sending the zoo', val(2, 'MPZ.Link.nSyncs') == sy and both('tostring(MPZ.Link.tShareAt ~= nil)') == ('false', 'false')); check('both games hold', alive(1) and alive(2)); summary(t0)
