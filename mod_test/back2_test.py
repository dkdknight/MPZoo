"""A change the other player's game cannot make is taken back in the game that made it, in the real game on two PCs: nobody loads the zoo. The
refusal is made by the test, which answers in the place of the game: paths by each player, two paths one on the other, Ctrl+Y afterwards, a
panel of a fence, a blueprint. The third refusal in five minutes, and one that comes
after the host has built, are put right in the background.
    python back2_test.py   (a game running: host PC 1, guest PC 2, through the lobby)"""
import sys, time
from tlib import *
from path2_test import MSG, line, diff, path
from hand_test import grid, differ, syncs
f2 = open(os.path.join(HERE, 'fence2_test.py'), encoding='utf8').read(); exec('\n'.join(l for l in f2.split('\n') if l.startswith(('LIST = ', 'PANEL = '))))
for pc in (1, 2):
    if 'session=true' not in val(pc, 'MPZ.Link.State()'): sys.exit('PC%d: no running session' % pc)
Z, BOX = -330.0, (160, -345, 200, -315)
SHARE = "tostring(MPZ.Link.tShareAt ~= nil)"
CHAT = "(function() local n=0 for _,m in ipairs(MPZ.Lobby.tChat) do if m.text:find('autrement',1,true) or m.text:find('differently',1,true) then n=n+1 end end return n end)()"
def refuse(pc, what, n=1, frames=0):
    """the next n messages of that kind are refused by the game of that PC, after so many frames; and what was refused before is forgotten"""
    lua(pc, "MPZ.nNo=%d local H=MPZ.Coop.H MPZ.tWas=MPZ.tWas or {} MPZ.tWas.%s=MPZ.tWas.%s or H.%s H.%s=function(a) if MPZ.nNo>0 then MPZ.nNo=MPZ.nNo-1 for _=1,%d do coroutine.yield() end return 'REFUSED|%s|approx=true can=false test' end return MPZ.tWas.%s(a) end return 1" % (n, what, what, what, what, frames, what, what), 3)
def zoo(): return [grid(pc, BOX, 2.0) for pc in (1, 2)], [line(pc, 162, Z + 2, 198, Z + 2) for pc in (1, 2)]
def same(name, ref=None, sec=30):
    t = time.time()
    while True:
        g, l = zoo(); n = differ(*g); m, h = diff(*l); r = differ(g[0], ref[0][0]) if ref else 0; rl = diff(l[0], ref[1][0])[0] if ref else 0
        if (n, m, r, rl) == (0, 0, 0, 0) or time.time() - t > sec: return check(name, (n, m, r, rl) == (0, 0, 0, 0), 'cells %s, ground %s, against before %s %s' % (n, m, r, rl))
        time.sleep(3)
def calm(name):
    a = both(SHARE); return check(name, a == ('false', 'false') and syncs() == s0, (a, syncs(), s0))
def forget():   # (the limit is three in five minutes: only counted at the end)
    time.sleep(8)
    for pc in (1, 2): lua(pc, "if MPZ.Coop.ForgetBack then MPZ.Coop.ForgetBack() end return 1", 2)
def go_on():   # (what failed before is not blamed on what follows, and nothing is asked of a game that is gone)
    global s0, start
    if not (alive(1) and alive(2)): check('both games hold', False); sys.exit(1)
    t = time.time()
    while time.time() - t < 150 and not (both(SHARE) == ('false', 'false') and all('state=idle session=true' in x for x in both('MPZ.Link.State()'))): time.sleep(4)
    if syncs() != s0: s0 = syncs(); start = zoo()
for pc in (1, 2): lua(pc, 'MPZ.bSteps=true return 1', 2)
s0 = syncs(); start = zoo(); same('the same ground and paths to begin with'); c0 = [int(val(pc, CHAT)) for pc in (1, 2)]
for pc, who in ((2, 'guest'), (1, 'host')):
    other = 3 - pc
    go_on(); refuse(other, 'PATH'); r = path(pc, 165, Z, 195, Z + 1, 1); check('a path of the %s, laid there' % who, r.startswith('LAID'), r)
    same('... refused by the other game: taken back in both', start); n = [int(val(p, CHAT)) for p in (1, 2)]; check('... its player is told, the other is not', n[pc - 1] == c0[pc - 1] + 1 and n[other - 1] == c0[other - 1], (c0, n)); c0 = n
    calm('... and nobody loads the zoo'); forget()
    lua(pc, "if api.undo.CanRedo() then api.undo.Redo() end return 1", 3); time.sleep(6); same('... Ctrl+Y does not bring it back in one game only', start); calm('... still nothing to load')
go_on()
# the same path laid again passes now, and its undo is shared as ever
r = path(2, 165, Z, 195, Z + 1, 1); same('laid again, it is there in both games'); g, l = zoo(); check('... really there', differ(g[0], start[0][0]) > 0)
lua(2, "api.undo.Undo() return 1", 3); time.sleep(5); same('... and Ctrl+Z takes it away in both', start)
# the refusal comes late: the guest has built on it meanwhile
for i in range(3):
    go_on(); refuse(1, 'PATH', 1, 420); r = path(2, 165, Z, 195, Z + 1, 1); r2 = path(2, 165, Z + 8, 195, Z + 9, 1); check('two paths laid before the answer comes (%d)' % (i + 1), r.startswith('LAID') and r2.startswith('LAID'), (r, r2))
    same('... both taken back, the same in both games', start, 45); calm('... and nobody loads the zoo'); forget()
# the host builds before the answer comes: nothing of the host is undone, that place is put right in the background
go_on(); ref0 = start[0][0]; refuse(1, 'PATH', 1, 420); r = path(2, 165, Z, 195, Z + 1, 1); r2 = path(1, 165, Z + 8, 195, Z + 9, 1); print('     host: ' + r2); t = time.time()
while time.time() - t < 120:
    time.sleep(5); g, l = zoo()
    if differ(*g) == 0 and differ(g[0], ref0) > 0: break
check('the host built meanwhile: its path stands in both games', r2.startswith('LAID') and differ(*g) == 0 and differ(g[0], ref0) > 0, (r2, differ(*g), differ(g[0], ref0))); calm('... put right in the background, nobody loads the zoo'); start = zoo(); forget(); go_on()
# a panel of a habitat, a blueprint
go_on()
n0 = val(1, LIST); cand = val(1, PANEL).split(); p = None; refuse(1, 'BARRIER')
for c in cand[::3] + cand[1::3]:
    lua(2, "MPZ.Coop.LocalBarrier('BARRIER||||sQ%s') return 1" % c, 4); time.sleep(3)
    if val(1, 'MPZ.nNo') == '0': p = c; break
t = time.time()
while both(LIST) != (n0, n0) and time.time() - t < 30: time.sleep(2)
check('a panel the guest takes away, refused by the host: it is back', p is not None and both(LIST) == (n0, n0), (p, n0, both(LIST))); calm('... and nobody loads the zoo'); forget()
go_on(); P0 = both(PARTS); refuse(2, 'BLUEPRINT')
lua(1, "MPZ.tBp={sPath='/run/Blueprints/HabitatProps/SHL_Rock_Small_01.blueprint',x=180,z=-300,fx=0.6,fz=0.8} return dofile('%st_bp2.lua')" % D, 4); r = ''
for _ in range(40):
    time.sleep(2); r = val(1, 'tostring(MPZ.sBp)')
    if r.startswith(('PLACED', 'REFUSED', 'ERROR')): break
t = time.time()
while both(PARTS) != P0 and time.time() - t < 30: time.sleep(2)
check('a blueprint of the host, refused by the guest: taken back in both', r.startswith('PLACED') and P0[0] == P0[1] and both(PARTS) == P0, (r[:80], P0, both(PARTS))); calm('... and nobody loads the zoo'); forget(); go_on()
lua(1, "MPZ.tBp={sPath='/run/Blueprints/HabitatProps/SHL_Rock_Small_01.blueprint',x=186,z=-296,fx=0.6,fz=0.8} return dofile('%st_bp2.lua')" % D, 4); t = time.time()
while (both(PARTS) == P0 or both(PARTS)[0] != both(PARTS)[1]) and time.time() - t < 40: time.sleep(2)
P1 = both(PARTS); w = val(1, 'tostring(MPZ.Coop.Mend and MPZ.Coop.Mend.busy(1))'); check('... laid again a little aside: there in both, and nothing waits any more', P1 != P0 and P1[0] == P1[1] and w == 'false', (P0, P1, w)); calm('... and nobody loads the zoo')
# three in five minutes: not taken back any more
refuse(1, 'PATH', 3)
for i in range(3): path(2, 165, Z, 195, Z + 1, 1); time.sleep(6)
same('the third refusal in five minutes: put right in the background, from the zoo of the host', None, 120); calm('... and nobody loads the zoo')
same('... and the zoos are the same after it', None, 40); check('both games hold', alive(1) and alive(2)); print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
