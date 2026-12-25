"""The guest is still placing the animals it brought from the hub when the host wants to send its zoo (another player joins, a
synchronisation), on two PCs: the host waits, no animal is lost, and the guest's zoo becomes the shared one.
  python placing_test.py [rounds]   (a game running: host PC 1, guest PC 2, through the lobby)"""
import time, sys, os
from tlib import *
src = open(os.path.join(HERE, 'arrivals_test.py'), encoding='utf8').read()
exec(src[src.index('src = open'):src.index('for pc in (1, 2):')])
h2 = open(os.path.join(HERE, 'hub2_test.py'), encoding='utf8').read()
exec(h2[h2.index('PLACE_ARR = '):h2.index('def buy_and_place')])
for pc in (1, 2):
    if 'session=true' not in val(pc, 'MPZ.Link.State()'): sys.exit('PC%d: no running session' % pc)
lua(1, "local m=api.world.GetWorldAPIs().money m:SetUnlimitedCash(false) m:SetCash(50000000) m:SetConservationCredits(1000000) return 1", 3); time.sleep(4)
for r in range(int(sys.argv[1]) if len(sys.argv) > 1 else 3):
    lua(2, HUB, 3); wait(2, W, 'startscreenglobe', 60); time.sleep(8)
    lua(2, BUY0, 3); time.sleep(3); lua(2, BUY, 5); time.sleep(6)
    lua(2, SENDALL, 5); wait(2, W, 'sandbox game', 120); time.sleep(8)
    s0, s1, n0 = syncs(2), syncs(1), int(val(1, INHAB)); print('   tour %d : l\'invite place %s animaux' % (r + 1, val(2, WAITING)), flush=True)
    lua(1, 'return MPZ.Link.Resync()', 3); time.sleep(40)
    check('tour %d : le zoo de l\'hote attend, l\'invite garde ses animaux a placer' % (r + 1), syncs(2) == s0 and val(2, WAITING) == '11', (syncs(2), val(2, WAITING)))
    print('   placement :', lua(2, PLACE_ARR, 4)[0], flush=True); time.sleep(75)   # longer than the comparison needs to act
    n2 = int(val(2, INHAB)); print('   dans les enclos : hote %s invite %s, encore a placer %s' % (val(1, INHAB), n2, val(2, WAITING)), flush=True)
    check('tour %d : les animaux deja places ne sont pas retires' % (r + 1), n2 > n0 or int(val(1, INHAB)) > n0, (n0, n2))
    t = time.time()
    while time.time() - t < 420 and syncs(1) <= s1: time.sleep(4)   # the guest's zoo becomes the shared one
    time.sleep(45); x = int(val(1, INHAB)); check('tour %d : ils arrivent chez l\'hote' % (r + 1), syncs(1) > s1 and x >= n2, (n2, x))
    # (all the animals of the zoo: one of this zoo walks out of its habitat now and then, and was missing in one game only, 25/12/2026)
    ALL = "(function() local n=0 for _ in pairs(api.world.GetWorldAPIs().animalsDataHelpers:GetAllAnimalEntities() or {}) do n=n+1 end return tostring(n) end)()"
    for _ in range(8):
        a, b = val(1, ALL), val(2, ALL)
        if a == b: break
        time.sleep(4)
    check('tour %d : meme nombre d\'animaux des deux cotes' % (r + 1), a == b and a.isdigit(), (a, b, val(1, INHAB), val(2, INHAB)))
    if not (check('tour %d : l\'hote tient' % (r + 1), alive(1)) and check('tour %d : le PC 2 tient' % (r + 1), alive(2))): break
print('%d / %d reussis' % (sum(1 for x in RES if x[1]), len(RES)))
