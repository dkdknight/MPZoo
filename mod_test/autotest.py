"""Automatic two-PC test of the co-op mod, with no mouse or keyboard: a fake player in Lua calls the same game
functions as the tools, then the states of both games are compared.
  python autotest.py            -> runs on the two running games (expects a freshly loaded zoo, linked)
  python autotest.py --restart  -> first restarts both games on the save (session.py start)"""
import subprocess, sys, os, time, re
HERE = os.path.dirname(os.path.abspath(__file__)); IP = __import__('lanconf').PC2; D = "H:/Planete zoo 2/mod_test/dev/"
RES = []
try: sys.stdout.reconfigure(errors='replace')
except Exception: pass
def lua(pc, code, wait=5):
    a = [sys.executable, os.path.join(HERE, 'repl.py')] + (['@' + IP] if pc == 2 else []) + [code, str(wait)]
    out = subprocess.run(a, capture_output=True, text=True, encoding='utf8', errors='replace').stdout
    m = re.findall(r'cmd\.lua -> (\w+) : (.*)', out)
    return (m[-1][1].strip() if m and m[-1][0] == 'true' else ('LUA ERROR ' + m[-1][1] if m else 'NO REPLY')), out
def val(pc, expr, wait=4): return lua(pc, 'return tostring(%s)' % expr, wait)[0]
def check(name, ok, detail=''):
    RES.append((name, ok, detail)); print('%-4s %-52s %s' % ('PASS' if ok else 'FAIL', name, detail), flush=True)
def both(expr): return val(1, expr), val(2, expr)
PARTS = "(function() local P,n,s=api.world.GetWorldAPIs().placement,0,0 for id=1,30000 do local x=P:GetPartResourceName(id) if x then n=n+1 for i=1,#x do s=(s+x:byte(i)*i)%1000000007 end end end return n..'/'..s end)()"
def chunks(pc, n=3):
    out = lua(pc, "MPZ.qr=250 return dofile('%sq_chunks.lua')" % D, 5)[1]
    r = sorted(re.findall(r'^-?\d+\.\d+,-?\d+\.\d+,-?\d+\.\d+\s*$', out, re.M))
    if not r and n > 1: time.sleep(1); return chunks(pc, n - 1)   # the first read after a load sometimes comes back empty
    return r
def same_parts(name):
    a, b = both(PARTS); check(name, a == b and '/' in a, 'PC1 %s  PC2 %s' % (a, b))
def same_chunks(name):
    a, b = chunks(1), chunks(2)
    if a != b: time.sleep(3); a, b = chunks(1), chunks(2)   # a read taken while the other game was still applying
    d = ''
    if a != b and len(a) == len(b): d = '  seul PC1 %s  seul PC2 %s' % (sorted(set(a) - set(b))[:4], sorted(set(b) - set(a))[:4])
    check(name, a == b and len(a) > 0, 'PC1 %d  PC2 %d morceaux%s' % (len(a), len(b), d))
def act(pc, what, pre=''):
    lua(pc, "%s MPZ.tLan={%s} return dofile('%st_lan1.lua')" % (pre, what, D), 4); time.sleep(2)
FIND = "local function f(p) for mine,peer in pairs(MPZ.Coop.IdsOf(1)) do if peer==p then return mine end end end "
STATS = "(function() local s=MPZ.Coop.tStats return s.nRefused..'/'..s.nError end)()"

if '--restart' in sys.argv:
    print(subprocess.run([sys.executable, os.path.join(HERE, 'session.py'), 'start'], capture_output=True, text=True, encoding='utf8', errors='replace').stdout[-400:])
t0 = time.time()
# 0. link
v1, v2 = both("MPZ.sVersion"); check('versions identiques', v1 == v2 and v1[:1].isdigit(), '%s / %s' % (v1, v2))
r0 = both(STATS)
same_parts('etat de depart : pieces identiques'); same_chunks('etat de depart : allees identiques')
# 1. objects
act(1, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); a1 = val(1, 'MPZ.nLanPart')
act(2, "sOp='PLACE',sName='FAC_Guest_Toilet',x=60,y=2.25,z=-470"); b2 = val(2, 'MPZ.nLanPart')
same_parts('objets : pose depuis chaque PC')
act(1, "sOp='MOVE',x=24,y=2.25,z=-384")
act(2, "sOp='MOVE',x=22,y=2.25,z=-386", FIND + "MPZ.nLanPart=f(%s)" % a1)
same_parts('objets : deplacement croise')
act(1, "sOp='DELETE'", FIND + "MPZ.nLanPart=f(%s)" % b2)
act(2, "sOp='DELETE'", FIND + "MPZ.nLanPart=f(%s)" % a1)
same_parts('objets : suppression croisee')
lua(1, "MPZ.Coop.N.send('DELETE|999999~x') return 'sent'", 3); time.sleep(1.5)
r1 = val(1, STATS); check('suppression perimee refusee sans plantage', r1.split('/')[0] == str(int(r0[0].split('/')[0]) + 1), 'refus/erreurs PC1 %s -> %s' % (r0[0], r1))
# 2. paths
for pc in (1, 2): lua(pc, "return dofile('%st_pd_build.lua')" % D, 5)
time.sleep(2); same_chunks('allees : pose de deux allees')
lua(1, "return dofile('%st_pd_del.lua')" % D, 5); time.sleep(4); same_chunks('allees : demolition + suppression entiere depuis PC1')
lua(2, "MPZ.qz2=-460 return dofile('%st_pd_del2.lua')" % D, 5); time.sleep(3); same_chunks('allees : demolition depuis PC2')
# 3. peer action while the local player holds a preview
for pc in (1, 2): lua(pc, "return dofile('%st_pd_buildB.lua')" % D, 5)   # path B back on both
time.sleep(2)
lua(1, "MPZ.qzPrev=-445 return dofile('%st_prev.lua')" % D, 4); time.sleep(1.5)
st = val(1, "MPZ.tPrevTest.sState")
n0 = val(1, "MPZ.Coop.tStats.nSusp or 0")
lua(2, "MPZ.qz2=-475 return dofile('%st_pd_del2.lua')" % D, 5); time.sleep(3)
n1 = val(1, "MPZ.Coop.tStats.nSusp or 0"); last = val(1, "MPZ.tPrevTest.bLast")
check('apercu local tenu pendant une action recue', st == 'previewing' and n1 != n0 and last == 'true', 'etat=%s mises de cote %s->%s apercu valide apres=%s' % (st, n0, n1, last))
lua(1, "MPZ.tPrevTest.bStop=true return 'x'", 3); time.sleep(1.5)
check('apercu local annule proprement', val(1, "MPZ.tPrevTest.sState") == 'cancelled')
# 4. speed and pause
hud = "MPZ.Speed.hud"
if val(1, hud) != 'nil':
    lua(1, "MPZ.Speed.hud:ChangeSimulationSpeedSettings(true, 1) return 'x'", 3); time.sleep(1.5)
    a, b = both("MPZ.Speed.State()"); check('pause depuis PC1', a == b and 'paused=true' in a, '%s / %s' % (a, b))
    lua(2, "MPZ.Speed.hud:ChangeSimulationSpeedSettings(false, 1) return 'x'", 3); time.sleep(1.5)
    a, b = both("MPZ.Speed.State()"); check('reprise depuis PC2', a == b and 'paused=false' in a, '%s / %s' % (a, b))
else: check('vitesse et pause', False, 'HUD pas encore vu par le mod')
# 5. simulation
time.sleep(3)
e = val(2, "string.format('%.3f', MPZ.SimSync.nErr)")
try: check('horloge : ecart PC2 / PC1 < 0,5 s de jeu', abs(float(e)) < 0.5, 'ecart %s s' % e)
except ValueError: check('horloge', False, e)
W = "(function() local w=api.world.GetWorldAPIs().weather return tostring((w:GetHUDData()))..' '..tostring(w:GetExposedTemperature()) end)()"
a, b = both(W); t = time.time()
while a != b and time.time() - t < 40: time.sleep(4); a, b = both(W)   # a change of weather takes the guest a moment
check('meteo et temperature identiques', a == b, '%s / %s apres %.0f s' % (a, b, time.time() - t))
lua(1, "local m=api.world.GetWorldAPIs().money MPZ.bWasUnl=m:HasUnlimitedCash() m:SetUnlimitedCash(false) m:ModifyCash(-777) return 'x'", 3); time.sleep(2.5)
C = "api.world.GetWorldAPIs().money:GetCash()"
a, b = both(C)
try: check('argent : PC2 suit PC1 (a 1 % pres)', abs(float(a) - float(b)) <= 0.01 * abs(float(a)) + 1, '%s / %s' % (a, b))
except ValueError: check('argent', False, '%s / %s' % (a, b))
u = both("api.world.GetWorldAPIs().money:HasUnlimitedCash()"); check('argent illimite : meme reglage', u[0] == u[1] == 'false', '%s / %s' % u)
lua(1, "api.world.GetWorldAPIs().money:SetUnlimitedCash(MPZ.bWasUnl) return 'x'", 3)
CC = "api.world.GetWorldAPIs().money:GetConservationCredits()"
a, b = both(CC); check('credits de preservation identiques', a == b, '%s / %s' % (a, b))
# 5b. staff (staffsync.lua): the fake player calls the same staff functions as the game's screens
ST = "api.world.GetWorldAPIs().staff"; ROS = "MPZ.StaffSync and MPZ.StaffSync.Roster() or 'no staffsync'"
def same_roster(name):
    a, b = both(ROS); n = a.count(';') + 1 if ':' in a else 0
    d = [x for x in set(a.split(';')) ^ set(b.split(';'))][:4]
    check(name, a == b and n > 0, '%d employes' % n if a == b else 'liste non lue : PC1 %s / PC2 %s' % (a[:70], b[:70]) if ':' not in a or ':' not in b else 'differences : %s' % ' | '.join(sorted(d)))
    return a
ros = same_roster('employes : meme liste au depart (memes cles)')
if ':' in ros:
    K = ros.split(';')[0].split(':')[0]; E = "MPZ.StaffSync.Entity('%s')" % K
    pay = val(1, "%s:GetSalary(%s)" % (ST, E))
    lua(1, "local s=%s s:SetSalary(%s, tonumber(tostring(s:GetSalary(%s)))+500) return 'x'" % (ST, E, E), 3); time.sleep(1.5)
    r = same_roster('employes : salaire change depuis PC1'); check('employes : le salaire a bien change', ('pay=' + pay) not in r.split(';')[0], r.split(';')[0])
    lua(2, "%s:SetSalary(%s, %s) return 'x'" % (ST, E, pay), 3); time.sleep(1.5); same_roster('employes : salaire remis depuis PC2')
    lua(2, "%s:FireStaffMember(%s) return 'x'" % (ST, E), 3); time.sleep(1.5)
    r = same_roster('employes : renvoi depuis PC2'); check('employes : renvoi pris en compte', 'fired=true' in r.split(';')[0], r.split(';')[0])
    lua(1, "%s:RehireStaffMember(%s) return 'x'" % (ST, E), 3); time.sleep(1.5); same_roster('employes : reembauche depuis PC1')
    G1 = 'g1'   # (each guest has a prefix of its own: g<tag>-1)
    for pc, key in ((1, r'h1'), (2, r'g[0-9a-z]+-1')):
        lua(pc, "MPZ.sHireNear='%s' MPZ.sHireType='Keeper' return dofile('%st_hire.lua')" % (K, D), 4); time.sleep(4)
        r = same_roster('employes : embauche depuis PC%d' % pc); check('employes : le nouvel employe existe des deux cotes', bool(re.search('(?:^|;)' + key + ':Keeper', r)), val(pc, "MPZ.sHireState")); G1 = (re.findall('(?:^|;)(g[0-9a-z]+-1):Keeper', r) or [G1])[-1]
    lua(1, "MPZ.sMoveKey='%s' MPZ.sMoveNear='%s' return dofile('%st_move.lua')" % (G1, K, D), 3); time.sleep(2)
    a, b = both("MPZ.StaffSync.Pos('%s')" % G1)
    try:
        pa, pb = [float(x) for x in a.split(',')], [float(x) for x in b.split(',')]
        check('employes : deplacement depuis PC1', max(abs(x - y) for x, y in zip(pa, pb)) < 3, '%s / %s' % (a, b))   # they start walking at once
    except ValueError: check('employes : deplacement depuis PC1', False, '%s / %s' % (a, b))
    a, b = both("MPZ.StaffSync.State()"); print('     ' + a + ' / ' + b)
# 5d. settings (setsync.lua)
PK = "api.world.GetWorldAPIs().park"
p0 = val(1, PK + ":GetParkEntranceAdultTicketPrice()")
if p0 in ('', 'nil') or 'error' in p0: check('reglages : module charge', False, p0)
else:
    lua(1, "%s:SetParkEntranceAdultTicketPrice(%s+100) return 'x'" % (PK, p0), 3); time.sleep(1.5)
    a, b = both(PK + ":GetParkEntranceAdultTicketPrice()"); check('reglages : prix du billet change depuis PC1', a == b and a != p0, '%s / %s (avant %s)' % (a, b, p0))
    lua(2, "%s:SetParkEntranceAdultTicketPrice(%s) return 'x'" % (PK, p0), 3); time.sleep(1.5)
    a, b = both(PK + ":GetParkEntranceAdultTicketPrice()"); check('reglages : prix remis depuis PC2', a == b == p0, '%s / %s' % (a, b))
    AN = "api.world.GetWorldAPIs().animals"
    lua(2, "%s:SetName(MPZ.AnimalSync.First(), 'Essai MPZoo') return 'x'" % AN, 3); time.sleep(1.5)
    # (wherever it is: one that walks out, or waits in its crate, is in no habitat for a while)
    a, b = both("(function() local A=%s local W=api.world.GetWorldAPIs() local n,w=0,'' for _,e in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do if tostring(A:GetName(e)):find('Essai MPZoo',1,true) then n=n+1 if A:IsEscaped(e) then w=w..' out' end if A:IsAnimalBoxed(e) then w=w..' crate' end end end return n..w end)()" % AN)
    check('reglages : nom d\'un animal change depuis PC2', a[:1] == b[:1] == '1', '%s / %s' % (a, b))
    a, b = both("MPZ.SetSync.Keys()"); check('reglages : memes objets designes par leur position', a == b and a[:2] != '0:', '%s / %s' % (a[:40], b[:40]))
    HK = val(1, "MPZ.SetSync.Key(api.world.GetWorldAPIs().habitat:GetHabitats()[1])")
    OPEN = "api.world.GetWorldAPIs().facilities:IsOpen(MPZ.SetSync.Find('%s'))" % HK
    o0 = val(1, OPEN)
    if '#' in HK and o0 in ('true', 'false'):
        lua(1, "local F=api.world.GetWorldAPIs().facilities local e=MPZ.SetSync.Find('%s') F:SetOpen(e, not F:IsOpen(e)) return 'x'" % HK, 3); time.sleep(1.5)
        a, b = both(OPEN); check('reglages : habitat ferme/ouvert depuis PC1', a == b and a != o0, '%s / %s (avant %s)' % (a, b, o0))
        lua(2, "local F=api.world.GetWorldAPIs().facilities local e=MPZ.SetSync.Find('%s') F:SetOpen(e, %s) return 'x'" % (HK, o0), 3); time.sleep(1.5)
        a, b = both(OPEN); check('reglages : etat remis depuis PC2', a == b == o0, '%s / %s' % (a, b))
    else: check('reglages : habitat designe par sa position', False, '%s %s' % (HK, o0))
    a, b = both("MPZ.SetSync.State()"); print('     ' + a + ' / ' + b)
# 5c. rating, reputation, guests (ratingsync.lua)
time.sleep(6)   # one calculation of the game's rating manager (every 5 s)
for _ in range(4):   # (the host's numbers move: read again until what it sent has arrived)
    a, b = both("MPZ.RatingSync and MPZ.RatingSync.Read() or 'no ratingsync'")
    if a == b: break
    time.sleep(3)
check('reputation, note et cible de visiteurs identiques', a == b and 'rep=' in a, '%s / %s' % (a, b))
for _ in range(4):   # (the two games are not read at the same instant, and visitors come and go)
    a, b = both("api.world.GetWorldAPIs().guests:GetNumGuests()")
    if a.isdigit() and b.isdigit() and abs(int(a) - int(b)) <= 0.10 * max(int(a), 1): break
    time.sleep(5)
try: check('nombre de visiteurs proche (a 10 % pres)', abs(float(a) - float(b)) <= 0.10 * max(float(a), 1), '%s / %s' % (a, b))
except ValueError: check('nombre de visiteurs', False, '%s / %s' % (a, b))
# 6. end state
same_parts('etat final : pieces identiques'); same_chunks('etat final : allees identiques')
r2 = both(STATS); check('aucune erreur de protocole', r2[0].split('/')[1] == r0[0].split('/')[1] and r2[1].split('/')[1] == r0[1].split('/')[1], 'refus/erreurs PC1 %s PC2 %s' % r2)
n = sum(1 for _, ok, _ in RES if ok)
print('\n%d / %d reussis en %d s' % (n, len(RES), time.time() - t0))
sys.exit(0 if n == len(RES) else 1)
