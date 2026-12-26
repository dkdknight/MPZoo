"""A whole game through Steam's network on two PCs: PC 1 hosts from its main menu, PC 2 joins with the Steam code only
(no address), chat, ready, start, the zoo sent through Steam, building both ways, then the host closes the game.
python steam_test.py [--lan]   (both games on their main menu; --lan: joined by the host's address, not through Steam)"""
import time, sys
from tlib import *
D = "H:/Planete zoo 2/mod_test/dev/"
LAN = '--lan' in sys.argv
WAY = 'par l\'adresse' if LAN else 'par Steam'
SN = "(function() local n=MPZ.N.steamnet(6) local t={} for i=0,(n-1)//8 do t[#t+1]=string.pack('<i8',MPZ.N.big_word(i)) end return table.concat(t):sub(1,n) end)()"
def page(pc, *msgs): lua(pc, "MPZ.N.js_push([[%s]]) return 1" % ' '.join("window.__mpzOut.push('%s');" % '\\u001f'.join(m) for m in msgs), 3)
def wait(pc, expr, want, sec):
    t = time.time(); r = ''
    while time.time() - t < sec:
        r = val(pc, expr)
        if want in r: return time.time() - t, r
        time.sleep(3)
    return None, r
lua(1, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(1, ('host', test_save(), ''))
sid = val(1, "MPZ.Lobby.SteamId()"); check('hote : code Steam connu', len(sid) >= 15, len(sid))
lua(2, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(2, ('join', __import__('lanconf').PC1 if LAN else 'steam:' + sid))
dt, r = wait(2, "MPZ.Lobby.sPhase", 'lobbyGuest', 60); check('invite : dans le salon ' + WAY, dt is not None, ('%.0f s' % dt) if dt else r)
check('invite : passe bien par ' + ('l\'adresse' if LAN else 'Steam'), ('role=0' if LAN else 'role=2 state=3') in val(2, SN), val(2, SN)[:60])
page(2, ('chat', 'Bonjour par Steam'), ('ready', '1')); time.sleep(4)
check('discussion ' + WAY, val(1, "MPZ.Lobby.tChat[#MPZ.Lobby.tChat].text") == 'Bonjour par Steam')
n0 = int(val(2, 'MPZ.Link.nSyncs') or 0)
page(1, ('start',)); t0 = time.time()
dt, r = wait(2, "MPZ.Link.nSyncs .. ' ' .. MPZ.Link.State()", '%d link' % (n0 + 1), 240); check('zoo envoye ' + WAY + ' et charge', dt is not None, ('%.0f s' % dt) if dt else r)
print('   ', val(1, SN)); time.sleep(5)
same_parts('' + WAY + ' : pieces identiques')
N0 = int(val(1, PARTS).split('/')[0])   # (a building is a part, and its group another one)
act(1, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); time.sleep(3); same_parts('' + WAY + ' : pose de l\'hote'); check('la pose de l\'hote a eu lieu', int((val(1, PARTS) + '/').split('/')[0] or 0) > N0, val(1, PARTS))
act(1, "sOp='DELETE'"); time.sleep(3); same_parts('' + WAY + ' : suppression par l\'hote')
act(2, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); time.sleep(4); same_parts('' + WAY + ' : pose de l\'invite'); check('la pose de l\'invite a eu lieu', int((val(1, PARTS) + '/').split('/')[0] or 0) > N0, val(1, PARTS))
act(2, "sOp='DELETE'"); time.sleep(4); same_parts('' + WAY + ' : suppression par l\'invite')
page(2, ('chat', 'Toujours la ?')); time.sleep(4)
check('discussion en jeu ' + WAY, val(1, "MPZ.Lobby.tChat[#MPZ.Lobby.tChat].text") == 'Toujours la ?')
lua(1, "api.game.RequestReturnToStart() return 1", 2)
dt, r = wait(2, "MPZ.Lobby.sError", 'ferm', 120); check('hote revenu au menu : invite prevenu', dt is not None, r)
time.sleep(60)
check('tunnel Steam ferme des deux cotes', val(1, SN).startswith('role=0') and val(2, SN).startswith('role=0'), val(1, SN)[:40] + ' / ' + val(2, SN)[:40])
print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
