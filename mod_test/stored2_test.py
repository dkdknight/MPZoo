"""An animal in the storage of the zoo, on two PCs: it is stored, the guest takes it out from the planet hub, and there is one in both zoos;
the one in the host's storage goes. Then the host stores and takes out one of its own.
  python stored2_test.py   (a game running: host PC 1, guest PC 2, through the lobby)"""
import time, sys, os
from tlib import *
h2 = open(os.path.join(HERE, 'hub2_test.py'), encoding='utf8').read()
exec(h2[h2.index('HUB = '):h2.index('# a place where nothing')])
exec(h2[h2.index('PLACE_ARR = '):h2.index('def buy_and_place')])
APIS = "local W=api.world.GetWorldAPIs() local A,F,P=W.animals,W.facilities,W.park "
def fn(s): return '(function() ' + PLAYS + ' ' + APIS + s + ' end)()'
ALL = fn("local a=0 for _ in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do a=a+1 end return a..' in the zoo, '..P:GetNumberOfAnimalsInTradeCentre()..' stored'")   # (one in storage is in no list of animals)
STORAGE = "local F=require('UI.Controllers.FrontEndUI') local h=api.world.GetScript(api.world.GetActive()):GetHUD() local b=api.game.GetEnvironment():RequireInterface('Interfaces.IBackgroundWorldDataManager') b:SetInitialHubScreen(F.HUB_ANIMAL_MARKET, F.ANIMAL_MARKET_SCREEN_STORAGE) h:OnWorldTransition_OpenHUB() return tostring(F.ANIMAL_MARKET_SCREEN_STORAGE)"
IDS = "(function() local r={} for _,p in ipairs({'animal_','storage_','item_',''}) do for i=0,6 do local ok,a,b=pcall(api.planetHub.StorageGetIDAndAIDType,p..i) r[#r+1]=p..i..'='..tostring(ok and a)..'/'..tostring(ok and b) end end return table.concat(r,' ') end)()"
def say(*a): print('  ', *a, flush=True)
def store(pc):
    """an animal of the first habitat that has two goes to the storage"""
    return lua(pc, APIS + "for _,h in ipairs(W.habitat:GetHabitats()) do local t=W.habitat:GetAnimalsInHabitat(h) or {} if #t>1 then for _,e in ipairs(t) do if A:CanSendAnimalToTradeCentre(e) then local g=MPZ.GuidOf(e) return g..' '..tostring(A:AttemptToSendToTradeCentre(e)) end end end end return 'none can go'", 4)[0]
if val(1, fn("return tostring(F:ZooHasTradeCentre())")) != 'true':
    for x, z in ((20, -380), (60, -460), (100, -460), (140, -330)):
        act(1, "sOp='PLACE',sName='FAC_Staff_TradeCentre',x=%d,y=2.25,z=%d" % (x, z)); time.sleep(6)
        if val(1, fn("return tostring(F:ZooHasTradeCentre())")) == 'true': break
say('trade centre:', both(fn("return tostring(F:ZooHasTradeCentre())..' '..tostring(P:GetTradeCentreMaxCapacity())")))
n0 = both(ALL); say(n0)
r = store(1); g = r.split()[0]; say('stored:', r)
t = time.time()
nS = [int(x.split()[4]) for x in n0]   # (each game counts what is in its own storage)
def inside(): return [int(x.split()[4]) for x in both(ALL)]
while time.time() - t < 240 and inside() != [n + 1 for n in nS]: time.sleep(4)
check('un animal range par l\'hote est dans la reserve des deux jeux', inside() == [n + 1 for n in nS], (g, n0, both(ALL)))
say('entity of a stored animal:', both(fn("local ok,e=pcall(A.AnimalGUIDToEntityID,A,'%s') local ok2,l=pcall(A.GetCurrentLocationType,A,e) return tostring(ok)..' '..tostring(e)..' '..tostring(ok2)..' '..tostring(l)..' centre '..tostring(A.CurrentLocationType_TradeCentre)" % g)))
s0 = (syncs(1), syncs(2)); b0 = both(ALL)
say('hub:', lua(2, STORAGE, 4)[0]); dt, r = wait(2, W, 'startscreenglobe', 60); check('l\'invite est au hub', dt is not None, r); time.sleep(8)
lua(2, "pcall(api.planetHub.StorageUIRequestData) return 1", 3); time.sleep(4); r = val(2, IDS); say(r)
sId = next((x.split('=')[0] for x in r.split() if g[:8] in x), None) or next((x.split('=')[0] for x in r.split() if '=nil' not in x and '=false' not in x), 'animal_0')
say('id:', sId, lua(2, "local ok,e=pcall(api.planetHub.StorageUISetAnimalsToBeSentToZoo,{'%s'},true) local hud=require('StartScreen.Shared.BaseStartScreenMode').GetCurrentMode().startScreenHUD hud.bActivateForegroundWorld=true return tostring(ok)..' '..tostring(e)..' '..tostring(MPZ.bArrivals)" % sId, 4)[0])
dt, r = wait(2, W, 'sandbox game', 120); check('l\'invite est de retour', dt is not None, r); time.sleep(10)
say('placement:', lua(2, PLACE_ARR, 4)[0]); time.sleep(20)
check('l\'echange se termine', rest(300), both(W)); time.sleep(20)
a = both(ALL); say(a, 'before', b0)
check('l\'original a quitte la reserve chez les deux', inside() == nS, (nS, a))
check('un seul animal de plus, chez les deux', all(x.startswith('%d in' % (int(b0[0].split()[0]) + 1)) for x in a), (b0, a))
check('aucun zoo recharge', (syncs(1), syncs(2)) == s0, (s0, syncs(1), syncs(2)))
ok, r = alike(60); check('les memes animaux des deux cotes', ok, r)
check('les deux jeux tiennent', alive(1) and alive(2)); same_parts('memes pieces')
# two at once: the keepers fetch them one after the other
n0 = both(ALL); nS = inside(); r = [store(1)]; time.sleep(5); r.append(store(1)); say('stored:', r)
t = time.time()
while time.time() - t < 240 and inside() != [n + 2 for n in nS]: time.sleep(4)
check('deux animaux ranges sont dans la reserve des deux jeux', inside() == [n + 2 for n in nS], (n0, both(ALL)))
s0 = (syncs(1), syncs(2)); lua(2, STORAGE, 4); dt, q = wait(2, W, 'startscreenglobe', 60); check('l\'invite est au hub, encore', dt is not None, q); time.sleep(8)
lua(2, "pcall(api.planetHub.StorageUIRequestData) return 1", 3); time.sleep(4); q = val(2, IDS); say(q)
t2 = [next((x.split('=')[0] for x in q.split() if y.split()[0][:8] in x), None) for y in r]
if None in t2: t2 = [x.split('=')[0] for x in q.split() if '=nil' not in x and '=false' not in x][:2]
say('ids:', t2, lua(2, "local ok,e=pcall(api.planetHub.StorageUISetAnimalsToBeSentToZoo,{'%s'},true) local hud=require('StartScreen.Shared.BaseStartScreenMode').GetCurrentMode().startScreenHUD hud.bActivateForegroundWorld=true return tostring(ok)..' '..tostring(e)" % "','".join(t2), 4)[0])
dt, q = wait(2, W, 'sandbox game', 120); check('l\'invite est de retour, avec deux animaux', dt is not None, q)
t = time.time()
while time.time() - t < 280 and inside() != nS: time.sleep(4)
check('... l\'echange se termine', rest(300), both(W)); time.sleep(20); a = both(ALL); say(a, 'before', n0)
check('... les deux sont dehors, rien d\'eux dans la reserve, chez les deux', a == n0, (n0, a))
check('... aucun zoo recharge', (syncs(1), syncs(2)) == s0, (s0, syncs(1), syncs(2)))
ok, q = alike(60); check('... les memes animaux des deux cotes', ok, q)
# the animal bought next: the game kept 'back to its habitat' for it, and nothing opened to place it (link.lua, WatchReturn)
exec(h2[h2.index('BUYJS = '):h2.index('# 2. the host brings')])
buy_and_place(2, 'de l\'invite, apres la reserve')
print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
