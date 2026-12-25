"""Two PCs: the gate of a habitat taken away and put back, the roof of a habitat laid, changed and removed, a pillar of a roof, by each player.
The same habitats in both games, undone and done again, without sending the zoo (an aquarium with its way in: the whole zoo went each time, 25/12/2026).
  python gate2_test.py   (a shared zoo is open)"""
import sys, time
from tlib import *
t0 = time.time()
if any('session=true' not in val(pc, 'MPZ.Link.State()') for pc in (1, 2)): sys.exit('no running session')
for pc in (1, 2): lua(pc, "return dofile('%st_hab.lua')" % D, 3)
G, R = 'MPZ.TG.State()', 'MPZ.TG.Roofs()'
def same(what, want=lambda a, b: True):
    for _ in range(10):
        g, r = both(G), both(R)
        if g[0] == g[1] and r[0] == r[1] and want(g[0], r[0]): break
        time.sleep(1.2)
    check(what, g[0] == g[1] and r[0] == r[1] and want(g[0], r[0]), '' if g[0] == g[1] and r[0] == r[1] else (g, r)); return g[0], r[0]
s0, r0 = same('the same habitats at the start'); sy = val(2, 'MPZ.Link.nSyncs'); nH = int(s0.split('h')[0])
def undo(pc, k='Undo'): lua(pc, 'api.undo.%s() return 1' % k, 3); time.sleep(1.5)
for pc in (1, 2):
    print('   gate', val(pc, "MPZ.TG.Delete('HabitatGate',1)")); time.sleep(1.5); a, _ = same('PC%d takes the gate of a habitat away' % pc, lambda g, r: g.startswith('%dh' % (nH - 1)))
    undo(pc); same('... undone', lambda g, r: g == s0); undo(pc, 'Redo'); same('... done again', lambda g, r: g == a)
    val(pc, 'MPZ.TG.Place(1)'); time.sleep(1.5); b, _ = same('... and puts a gate back: a habitat again, whole', lambda g, r: g.split()[:3] == s0.split()[:3])
    undo(pc); same('... undone', lambda g, r: g == a); undo(pc, 'Redo'); s0, _ = same('... done again', lambda g, r: g == b)
    N = 'MPZ.TG.Nums()'; n0 = both(N); val(pc, "MPZ.TG.Move('HabitatGate',1,3)"); time.sleep(2.5); n = both(N); check('PC%d moves a gate along its fence: the habitat is the same one' % pc, n[0] == n[1] != n0[0], n)
    undo(pc); n = both(N); check('... undone', n == n0, n)
    val(pc, "MPZ.TG.AddRoof(1,'AviaryRoof_Netting_01',0.5)"); time.sleep(1.5); _, r1 = same('PC%d lays a roof' % pc, lambda g, r: r != r0 and '0.50' in r)
    val(3 - pc, 'MPZ.TG.ChangeRoof(1,0.1)'); time.sleep(1.5); same('the other player changes it', lambda g, r: '0.10' in r)
    undo(3 - pc); same('... undone', lambda g, r: r == r1)
    H = 'MPZ.TG.High(1)'; h0 = val(pc, H); val(pc, 'MPZ.TG.ChangePanel(1,3,1)'); time.sleep(2.5); h = both(H); same('PC%d makes the fence higher under the roof' % pc, lambda g, r: r == r1 and h[0] == h[1] != h0); undo(pc)
    val(pc, 'MPZ.TG.DelAll(1)'); time.sleep(2); same('PC%d demolishes the habitat and its roof' % pc, lambda g, r: r == r0 and g.startswith('%dh' % (nH - 1))); undo(pc); same('... undone', lambda g, r: r == r1)
    val(3 - pc, 'MPZ.TG.DelRoof(1)'); time.sleep(1.5); same('... and removes it', lambda g, r: r == r0)
    H = 'MPZ.TG.High(1)'
    for what, code in (('makes a panel higher', 'MPZ.TG.ChangePanel(1,3,1)'), ('moves a post', 'MPZ.TG.MovePost(1,5,0.6)'), ('changes what a panel is made of', "MPZ.TG.Kind(1,3,'ChainLink')"), ('changes what the whole fence is made of', "MPZ.TG.Multi(1,'Type','Wood_Logs')"), ('paints the whole fence', "MPZ.TG.Multi(1,'Colour')")):
        h0 = val(pc, H); val(pc, code); time.sleep(2.5); h = both(H); check('PC%d %s' % (pc, what), h[0] == h[1] != h0, (h0,) + h)
        undo(pc); time.sleep(1); h = both(H); check('... undone', h == (h0, h0), h)
for pc in (1, 2):   # a whole habitat moved with its gate (the change list does not tell the gate)
    g0, h0 = val(pc, G), val(pc, H)
    for d in ('-1,0,2', '0,-1,2', '1,0,2', '0,1,2'):   # (the game refuses a place that is taken)
        val(pc, "MPZ.TG.Multi(1,'Move',%s)" % d); time.sleep(2.5)
        if val(pc, H) != h0: break
    h = both(H); a, _ = same('PC%d moves a whole habitat with its gate' % pc, lambda g, r: g != g0); check('... the same fence', h[0] == h[1] != h0, (h0,) + h)
    undo(pc); same('... undone', lambda g, r: g == g0)
check('without sending the zoo', val(2, 'MPZ.Link.nSyncs') == sy and both('tostring(MPZ.Link.tShareAt ~= nil)') == ('false', 'false')); same_parts('the same parts'); check('both games hold', alive(1) and alive(2)); summary(t0)
