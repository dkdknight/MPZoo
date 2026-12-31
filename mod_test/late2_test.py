"""An animal of the hub placed late, on two PCs: the guest buys it, the game is paused, and it is placed more than five minutes later, still paused.
It reaches the host's zoo by itself once the game goes on, and nobody loads a zoo.
  python late2_test.py   (a game running: host PC 1, guest PC 2, through the lobby)"""
import time, sys, os
from tlib import *
h2 = open(os.path.join(HERE, 'hub2_test.py'), encoding='utf8').read()
exec(h2[h2.index('HUB = '):h2.index('# a place where nothing')])
exec(h2[h2.index('BUYJS = '):h2.index('def buy_and_place')])
PAUSE = "local h=api.world.GetScript(api.world.GetActive()):GetHUD() h:ChangeSimulationSpeedSettings(%s, 1) return tostring(h.bPaused)"
WAITS = "(function() local w=MPZ.Link.tArrivalWait return tostring(w ~= nil)..' late='..tostring(w and w.tLate ~= nil) end)()"
old = names(1) | names(2); s0 = (syncs(1), syncs(2)); print('   animals:', both(ANIMALS), flush=True)
lua(2, HUB, 3); dt, r = wait(2, W, 'startscreenglobe', 60); check('l\'invite est au hub', dt is not None, r); time.sleep(6)
lua(2, BUY0, 3); time.sleep(3); lua(2, BUY, 5); time.sleep(6); lua(2, BUYJS, 3)
dt, r = wait(2, W, 'sandbox game', 120); check('de retour dans le zoo avec l\'animal', dt is not None, r); t0 = time.time(); time.sleep(10)
print('   pause:', lua(1, PAUSE % 'true', 3)[0], flush=True)
while time.time() - t0 < 345: time.sleep(5)
w = val(2, WAITS); check('cinq minutes passees, rien de place : l\'attente dure, le zoo n\'est pas envoye', w == 'true late=true' and (syncs(1), syncs(2)) == s0, (w, s0, syncs(1), syncs(2)))
print('   placement:', lua(2, PLACE_ARR, 4)[0], flush=True); time.sleep(60)
check('place en pause : toujours personne n\'a recharge', (syncs(1), syncs(2)) == s0, (s0, syncs(1), syncs(2)))
print('   on repart:', lua(1, PAUSE % 'false', 3)[0], flush=True); t = time.time(); new = set()
while not new and time.time() - t < 240: time.sleep(4); new = names(2) - old   # (a keeper brings it)
dt, r = wait(2, homed(new), 'HOME', 300) if new else (None, 'aucun nouvel animal'); check('l\'animal est dans son enclos chez l\'acheteur', dt is not None, r)
dt, r = arrived(1, old, 240); check('il arrive chez l\'hote', dt is not None, r)
check('l\'echange se termine', rest(240), both(W))
check('aucun zoo recharge', (syncs(1), syncs(2)) == s0, (s0, syncs(1), syncs(2)))
ok, r = alike(60); check('les memes animaux des deux cotes', ok, r); check('les deux jeux tiennent', alive(1) and alive(2))
print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
