"""Full-synchronisation tests (link.lua): the host's zoo is saved, sent and loaded by the guest during a session.
python autotest3.py [--restart]"""
import sys, time, subprocess, os
from tlib import *
D = "H:/Planete zoo 2/mod_test/dev/"
BENCH = 'Plant_Candelabra_Aloe_Medium_01'
FIND = "local function f(p) for mine,peer in pairs(MPZ.Coop.IdsOf(1)) do if peer==p then return mine end end end "
if '--restart' in sys.argv:
    print(sh([sys.executable, os.path.join(HERE, 'session.py'), 'start'], timeout=900)[-300:])
def act(pc, what, pre=''):
    lua(pc, "%s MPZ.tLan={%s} return dofile('%st_lan1.lua')" % (pre, what, D), 4); time.sleep(2)
def syncs(pc):
    s = val(pc, "MPZ.Link.State()")
    try: return int(s.split('syncs=')[1].split()[0]), s
    except Exception: return -1, s
def wait_sync(n0, sec=120):
    t = time.time()
    while time.time() - t < sec:
        n, s = syncs(2)
        if n > n0 and 'session=true' in s and 'state=idle' in s: return time.time() - t, s
        time.sleep(2)
    return None, s
def same(name, expr, tries=4):
    a, b = both(expr)
    while a != b and tries > 1: time.sleep(3); tries -= 1; a, b = both(expr)   # values that move: read again
    check(name, a == b and a not in ('', 'nil') and 'error' not in a.lower(), '%s / %s' % (a[:70], b[:70])); return a
t0 = time.time()
n0, s = syncs(2); check('lien etabli', n0 >= 1 and 'session=true' in s, s)
# (the session of the host goes on through a load of the guest: what the tests before this one had refused on purpose is still counted)
s0 = both(STATS)
# 1. resync asked on the host
lua(1, "return MPZ.Link.Resync()", 3)
dt, s = wait_sync(n0); check('resynchronisation demandee par l\'hote', dt is not None, ('%.0f s' % dt) if dt else s)
time.sleep(3)
same_parts('apres resynchronisation : pieces identiques')
same('apres resynchronisation : employes identiques', "MPZ.StaffSync.Roster()")
same('apres resynchronisation : animaux identiques', "MPZ.AnimalSync.List()")
# (a building is two parts: itself and its group, see building2_test.py)
# 2. building still works in both directions (ids are the same again)
TWO = '%d/' % (int(val(1, PARTS).split('/')[0]) + 2)   # (what is there once a building stands, whatever the tests before this one left)
act(1, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); a1 = val(1, 'MPZ.nLanPart')
act(2, "sOp='MOVE',x=24,y=2.25,z=-384", FIND + "MPZ.nLanPart=f(%s)" % a1)
same_parts('apres resynchronisation : pose PC1 puis deplacement PC2'); check('la pose a bien eu lieu', val(1, PARTS).startswith(TWO), val(1, PARTS))
act(2, "sOp='DELETE'", FIND + "MPZ.nLanPart=f(%s)" % a1)
same_parts('apres resynchronisation : suppression depuis PC2')
# 3. the guest asks
n1, _ = syncs(2)
lua(2, "return MPZ.Link.Resync()", 3)
dt, s = wait_sync(n1); check('resynchronisation demandee par l\'invite', dt is not None, ('%.0f s' % dt) if dt else s)
time.sleep(3); same_parts('apres 2e resynchronisation : pieces identiques')
# 4. the host builds while the guest is loading: the action is replayed on the guest after its load
n2, _ = syncs(2)
lua(1, "return MPZ.Link.Resync()", 3); time.sleep(5)
act(1, "sOp='PLACE',sName='FAC_Guest_Toilet',x=60,y=2.25,z=-470"); a2 = val(1, 'MPZ.nLanPart')
dt, s = wait_sync(n2); check('3e resynchronisation avec une pose de l\'hote pendant le chargement', dt is not None, ('%.0f s' % dt) if dt else s)
time.sleep(4); same_parts('pose faite pendant le chargement presente des deux cotes'); check('la pose a bien eu lieu (2)', val(1, PARTS).startswith(TWO), val(1, PARTS))
act(2, "sOp='DELETE'", FIND + "MPZ.nLanPart=f(%s)" % a2)
same_parts('et supprimable depuis PC2')
# 4b. drift watch: PC2 places an object that is not sent; the guest must notice (3 summaries, 30 s) and get the host's zoo again
a, b = both("MPZ.Drift.Read()")
for _ in range(6):
    if a == b and '/' in a: break
    time.sleep(5); a, b = both("MPZ.Drift.Read()")
check('veille de derive : memes resumes au depart', a == b and '/' in a, '%s / %s' % (a, b))
n3, _ = syncs(2)
lua(2, "MPZ.bCoopMute=true return 'x'", 3)
act(2, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-430"); time.sleep(2)
lua(2, "MPZ.bCoopMute=nil return 'x'", 3)
a, b = both(PARTS); check('veille de derive : difference creee expres', a != b, 'PC1 %s PC2 %s' % (a, b))
def equal(sec):
    t = time.time()
    while time.time() - t < sec:
        a, b = both(PARTS)
        if a == b: return time.time() - t
        time.sleep(3)
    return None
dt = equal(120); check('veille de derive : l\'objet de trop est retire, sans rechargement', dt is not None and syncs(2)[0] == n3, (dt, syncs(2), val(2, 'MPZ.Mend.State()')))
# ... one that only the host has (a bench), then the same without the repair: the zoo is sent, as before
for sWho, bOff in (('fait chez l\'invite sans rechargement', False), ('zoo renvoye quand la reparation est coupee', True)):
    if bOff: lua(2, "MPZ.bNoMend=true return 'x'", 3)
    n3, _ = syncs(2); lua(1, "MPZ.bCoopMute=true return 'x'", 3)
    act(1, "sOp='PLACE',sName='%s',x=20,y=2.25,z=-430" % BENCH); time.sleep(2); a4 = val(1, 'MPZ.nLanPart'); lua(1, "MPZ.bCoopMute=nil return 'x'", 3); a, b = both(PARTS); made = a != b
    if bOff: dt, s = wait_sync(n3, 150); time.sleep(3); check('objet que l\'hote seul a : ' + sWho, made and dt is not None and equal(20) is not None, (made, dt))
    else: dt = equal(120); check('objet que l\'hote seul a : ' + sWho, made and dt is not None and syncs(2)[0] == n3, (made, dt, syncs(2), val(2, 'MPZ.Mend.State()'))); print('   en %.0f s' % (dt or -1))
    act(1, "sOp='DELETE'", 'MPZ.nLanPart=%s' % a4); same_parts('... demoli ensuite des deux cotes')
lua(2, "MPZ.bNoMend=nil return 'x'", 3)
# 4c. animals: the host alone decides. An animal that only the guest has is removed there, without a new load;
#     an animal that only the host has (a birth) arrives with the host's zoo.
SPAWN = ("local W=api.world.GetWorldAPIs() for _,h in ipairs(W.habitat:GetHabitats()) do for _,id in ipairs(W.habitat:GetAnimalsInHabitat(h) or {}) do "
         "if W.animals:GetSpecies(id)=='Boar_Wild' then local r=W.facilities:CreateAnimalInHabitat(h,0,1,'Boar_Wild') return 'made '..tostring(r) end end end return 'no boar habitat'")
AL = "MPZ.AnimalSync.List():match('^%d+')"
a0, b0 = both(AL); n4, _ = syncs(2)
r = lua(2, SPAWN, 4)[0]; time.sleep(3)
a, b = both(AL); check('animaux : un animal en trop cree chez l\'invite', a == a0 and b.isdigit() and int(b) == int(b0) + 1, '%s  PC1 %s PC2 %s' % (r[:30], a, b))
t = time.time()
while time.time() - t < 60 and val(2, AL) != a0: time.sleep(3)
n5, _ = syncs(2)
check('animaux : retire chez l\'invite sans rechargement', val(2, AL) == a0 and n5 == n4, 'PC2 %s en %d s, resynchronisations %d -> %d' % (val(2, AL), time.time() - t, n4, n5))
r = lua(1, SPAWN, 4)[0]; time.sleep(2)
a1 = val(1, AL); check('animaux : naissance simulee chez l\'hote', a1.isdigit() and int(a1) == int(a0) + 1, '%s  PC1 %s' % (r[:30], a1))
t = time.time()
while time.time() - t < 60 and val(2, AL) != a1: time.sleep(2)
check('animaux : le nouvel animal est fait chez l\'invite, sans rechargement', val(2, AL) == a1 and syncs(2)[0] == n5, 'PC2 %s en %d s, %s' % (val(2, AL), time.time() - t, val(2, 'MPZ.Twin.State()'))); time.sleep(12)
time.sleep(3); same('animaux : listes identiques', "MPZ.AnimalSync.List()")
# 5. the simulation follows again
time.sleep(15)
a, b = both("string.format('%.3f', MPZ.SimSync.nErr)"); check('horloge resynchronisee (< 1 s)', b not in ('', 'nil') and abs(float(b)) < 1, b)
same('reputation identique', "MPZ.RatingSync.Read()")
a, b = both(STATS); check('aucune erreur de protocole', all(int(y.split('/')[1]) <= int(x.split('/')[1]) for x, y in zip(s0, (a, b))), 'ok/refus/erreurs PC1 %s -> %s  PC2 %s -> %s' % (s0[0], a, s0[1], b))
check('les deux jeux repondent', alive(1) and alive(2))
summary(t0)
