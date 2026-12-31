"""Second set of unattended two-PC tests: the tools never yet checked between two PCs (undo / redo, barriers, terrain).
Needs a fresh session (barrier ids are per session):
  python autotest2.py            -> on the two running, freshly linked games
  python autotest2.py --restart  -> restarts both games first
Written with the game closed (20/12/2026): the first run tests the tests as much as the mod."""
import sys, os, time
from tlib import *
if '--restart' in sys.argv: print(sh([sys.executable, os.path.join(HERE, 'session.py'), 'start'], timeout=900)[-400:])
t0 = time.time()
v1, v2 = both("MPZ.sVersion"); check('versions identiques', v1 == v2 and v1[:1].isdigit(), '%s / %s' % (v1, v2))
if not same_parts('etat de depart : pieces identiques'): pass
s0 = both(STATS)
# 1. undo / redo: the game's own undo, started only when the undo system is idle (starting one while busy crashed the game on 20/12)
UNDO = "(function() local u=api.undo if u.IsBusy() or u.IsPreviewingChangeList() then return 'busy' end if not u.Can%s() then return 'nothing' end u.%s() return 'done' end)()"
def undo(pc, what):
    for _ in range(5):
        r = val(pc, UNDO % (what, what))
        if r != 'busy': break
        time.sleep(1)
    time.sleep(3); return r
n0 = val(1, PARTS)
for pc, z in ((1, -380), (2, -470)):
    act(pc, "sOp='PLACE',sName='FAC_Guest_Toilet',x=%d,y=2.25,z=%d" % (20 if pc == 1 else 60, z))
    placed = val(1, PARTS); same_parts('annuler : objet pose depuis PC%d' % pc)
    r = undo(pc, 'Undo'); a, b = both(PARTS)
    check('annuler depuis PC%d : l\'objet disparait des deux cotes' % pc, r == 'done' and a == b == n0, '%s  PC1 %s PC2 %s (depart %s)' % (r, a, b, n0))
    r = undo(pc, 'Redo'); a, b = both(PARTS)
    check('retablir depuis PC%d : l\'objet revient des deux cotes' % pc, r == 'done' and a == b == placed, '%s  PC1 %s PC2 %s' % (r, a, b))
    r = undo(pc, 'Undo'); a, b = both(PARTS)
    check('annuler a nouveau depuis PC%d : l\'objet disparait des deux cotes' % pc, r == 'done' and a == b == n0, '%s  PC1 %s PC2 %s (depart %s)' % (r, a, b, n0))
# 2. barriers: two posts then a panel between them, built on PC1 as the barrier tool does
# PC1 names the new barrier pieces -1,-2,-3 (the test's own names), PC2 knows them by PC1's entity ids
BAR = "(function() local hb,m,n=api.world.GetWorldAPIs().habitatboundary,MPZ.Coop.tBoundaryMap,0 for _,id in ipairs({%s}) do if m[id] and hb:GetBoundaryObjectFromEntity(m[id]) then n=n+1 end end return n end)()"
def bars():
    ids = val(1, "(function() local m,r=MPZ.Coop.tBoundaryMap,{} for _,id in ipairs({-1,-2,-3}) do r[#r+1]=tostring(m[id] or 0) end return table.concat(r,',') end)()")
    return val(1, BAR % '-1,-2,-3'), val(2, BAR % ids)
lua(1, "return dofile('%st_bar1.lua')" % D, 4); time.sleep(4)
a, b = bars(); check('barriere : 2 poteaux des deux cotes', a == b == '2', 'PC1 %s PC2 %s' % (a, b))
lua(1, "return dofile('%st_bar2.lua')" % D, 4); time.sleep(4)
a, b = bars(); check('barriere : panneau entre les poteaux des deux cotes', a == b == '3', 'PC1 %s PC2 %s' % (a, b))
# 3. terrain: one push/pull stroke on each PC, then the ground height at the same point
def height(pc, x, z): return lua(pc, "MPZ.tQH={x=%s,z=%s} return dofile('%sq_height.lua')" % (x, z, D), 4)[0]
for pc, (x, z) in ((1, (340, -300)), (2, (360, -300))):
    h0 = height(1, x, z), height(2, x, z)
    lua(pc, "MPZ.tTer={x=%s,y=%s,z=%s} return dofile('%st_ter.lua')" % (x, h0[pc - 1] if h0[pc - 1][0].isdigit() or h0[pc - 1][0] == '-' else 2.2, z, D), 4); time.sleep(4)
    st = val(pc, "MPZ.sTerState"); h1 = height(1, x, z), height(2, x, z)
    try: ok = abs(float(h1[0]) - float(h1[1])) < 0.02
    except ValueError: ok = False
    check('terrain : coup de pinceau depuis PC%d, meme hauteur' % pc, ok and st == 'committed', '%s  avant %s/%s  apres %s/%s' % (st, h0[0], h0[1], h1[0], h1[1]))
    check('terrain : la hauteur a change (PC%d)' % pc, h1[0] != h0[0], '%s -> %s' % (h0[0], h1[0]))
# 3a. staff work zones (zonesync.lua): created with a habitat and a staff member on PC1, renamed, emptied and removed from PC2
ZL = "MPZ.ZoneSync and MPZ.ZoneSync.List() or 'no zonesync'"
FINDZ = "local S=api.world.GetWorldAPIs().staff local function z(n) for _,v in pairs(S:GetAllPatrolZones(false,true)) do if v.sName==n then return v.id end end end "
z0 = both(ZL); check('zones de travail : meme etat au depart', z0[0] == z0[1] and 'no zonesync' not in z0[0], '%s / %s' % (z0[0][:60], z0[1][:60]))
if 'no zonesync' not in z0[0]:
    r = lua(1, "local W=api.world.GetWorldAPIs() local S=W.staff local id=S:CreatePatrolZone() S:SetPatrolZoneName(id,'Essai zone A') "
               "S:AddEntityToPatrolZone(id, W.habitat:GetHabitats()[1]) S:SetStaffMemberPatrolZone(MPZ.StaffSync.tByKey['s0'], id) return 'made '..tostring(id)", 4)[0]; time.sleep(2.5)
    a, b = both(ZL); check('zones de travail : creee sur PC1 avec un habitat et un employe', a == b and 'Essai zone A' in a and 's0=Essai zone A' in a, '%s | %s / %s' % (r, a[:70], b[:70]))
    lua(2, FINDZ + "S:SetPatrolZoneName(z('Essai zone A'),'Essai zone B') return 'x'", 4); time.sleep(2)
    a, b = both(ZL); check('zones de travail : renommee depuis PC2', a == b and 'Essai zone B' in a and 'Essai zone A' not in a, '%s / %s' % (a[:70], b[:70]))
    lua(2, "api.world.GetWorldAPIs().staff:SetStaffMemberPatrolZone(MPZ.StaffSync.tByKey['s0'], 4294967295) return 'x'", 4); time.sleep(2)
    a, b = both(ZL); check('zones de travail : employe retire de la zone depuis PC2', a == b and 's0=' not in a, '%s / %s' % (a[:70], b[:70]))
    lua(2, FINDZ + "S:DestroyPatrolZone(z('Essai zone B')) return 'x'", 4); time.sleep(2)
    a, b = both(ZL); check('zones de travail : supprimee depuis PC2', a == b == z0[0], '%s / %s' % (a[:70], b[:70]))
    a, b = both("MPZ.ZoneSync.State()"); print('     ' + a + ' / ' + b)
# 3b. animals (animalsync.lua): quick sale of one animal from PC2, as the animal panel's button does
AL = "MPZ.AnimalSync and MPZ.AnimalSync.List() or 'no animalsync'"
a, b = both(AL); check('animaux : meme liste au depart', a == b and ':' in a, 'PC1 %s  PC2 %s' % (a[:40], b[:40]))
if ':' in a and a.split(':')[0] != '0':
    n0a = int(a.split(':')[0])
    r = lua(2, "local e=MPZ.AnimalSync.First() return tostring(api.world.GetWorldAPIs().animals:InstantlySellAnimal(e))", 4)[0]; time.sleep(4)
    a, b = both(AL); check('animaux : vente rapide depuis PC2, meme liste des deux cotes', a == b, 'PC1 %s  PC2 %s' % (a[:40], b[:40]))
    check('animaux : un animal de moins', a.split(':')[0] == str(n0a - 1), '%d -> %s (retour de la fonction : %s)' % (n0a, a.split(':')[0], r))
    a, b = both("MPZ.AnimalSync.State()"); print('     ' + a + ' / ' + b)
# 4. end
same_parts('etat final : pieces identiques')
s1 = both(STATS); check('aucune erreur de protocole', all(x.split('/')[2] == y.split('/')[2] for x, y in zip(s0, s1)), 'ok/refus/erreurs PC1 %s -> %s  PC2 %s -> %s' % (s0[0], s1[0], s0[1], s1[1]))
sys.exit(0 if summary(t0) else 1)
