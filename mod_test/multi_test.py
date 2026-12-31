"""More than two players, on two PCs: the host on PC 1, a real guest on PC 2, and a scripted third player (this script,
connected to the host like a guest: it speaks the protocol but has no zoo). It checks that the host passes every action on
with each game's own ids, the chat, the players' list, a departure and a late arrival.
  python multi_test.py   (both games on their main menu)"""
import socket, struct, time, sys, re, os
from tlib import *
IP1 = __import__('lanconf').PC1
VERSION = re.search(r'"([^"]+)"', open(os.path.join(HERE, 'dev', 'version.lua')).read()).group(1)
MARK = 1
class Fake:
    """a guest without a zoo: answers what the host sends as a game would, and makes its own actions"""
    def __init__(self, name):
        self.name, self.got, self.ids, self.next_id, self.files, self.log = name, [], {}, 900000, 0, []
    def connect(self):
        self.s = socket.create_connection((IP if ONE == 2 else IP1, 47800), timeout=10); self.s.settimeout(0.05); self.buf = b''; self.ka = 0
        self.send('HELLO|%s||0' % VERSION); self.send('LOBBY|NAME|' + self.name); self.send('LOBBY|READY|1')
    def send(self, t):
        b = t.encode('utf-8'); self.s.sendall(struct.pack('<I', len(b)) + b)
    def close(self):   # as the game does: what is still on its way is read first (closed at once, its goodbye could be lost)
        self.send('BYE|left'); self.s.shutdown(socket.SHUT_WR); t0 = time.time()
        try:
            while time.time() - t0 < 5 and self.s.recv(1 << 16): pass
        except OSError: pass
        self.s.close()
    def pump(self, sec=0.5):
        t0 = time.time()
        while time.time() - t0 < sec:
            if time.time() - self.ka > 4: self.ka = time.time(); self.send('KA')
            try:
                d = self.s.recv(1 << 16)
                if not d: raise ConnectionError('closed')
                self.buf += d
            except socket.timeout: pass
            while len(self.buf) >= 4:
                (n,) = struct.unpack('<I', self.buf[:4])
                if len(self.buf) < 4 + n: break
                f, self.buf = self.buf[4:4 + n], self.buf[4 + n:]
                if f[:1] == bytes([MARK]):
                    self.files += len(f) - 1
                    if getattr(self, 'keep', None) is not None: self.keep.write(f[1:])
                    continue
                self.on(f.decode('utf-8', 'replace'))
    def on(self, f):
        a = f.split('|'); c = a[0]
        if c not in ('KA', 'SIM', 'ANIM', 'APOS', 'RATING', 'DRIFT'): self.got.append(f)
        if c == 'FILE' and a[1] == 'END':
            self.loaded = True
            if not getattr(self, 'hold', False): self.send('RESYNC|DONE'); self.send('IDS|SAME')
        elif c == 'PLACE': self.next_id += 1; self.ids[int(a[1])] = self.next_id; self.send('OK|PLACE|%s|%d' % (a[1], self.next_id))
        elif c in ('MOVE', 'DELETE'): self.send('OK|%s|%s' % (c, a[1]))
        elif c in ('TERRAIN', 'CKPT', 'LAKE', 'STAMP'): self.send('OK|' + c)
        elif c in ('SIM', 'ANIM', 'RATING', 'DRIFT', 'IDMAP'): self.send('OK|' + c)
        elif c == 'OK' and a[1] == 'PLACE': self.host_id = int(a[3])
    def last(self, prefix):
        for f in reversed(self.got):
            if f.startswith(prefix): return f
        return None
def page(pc, *msgs): lua(pc, "MPZ.N.js_push([[%s]]) return 1" % ' '.join("window.__mpzOut.push('%s');" % '\\u001f'.join(m) for m in msgs), 3)
def wait(pc, expr, want, sec, fake=None):
    t = time.time(); r = ''
    while time.time() - t < sec:
        r = val(pc, expr)
        if want in r: return time.time() - t, r
        if fake:
            try: fake.pump(2)
            except (ConnectionError, OSError): time.sleep(2)
        else: time.sleep(2)
    return None, r
X = '|20|2.25|-392|1|0|0|0|1|0|1'
# 1. lobby with three players
lua(1, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(1, ('host', test_save(), ''))
time.sleep(2)
lua(2, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(2, ('name', 'JoueurPC2'), ('join', IP1), ('ready', '1'))
F = Fake('Robot'); F.connect(); F.pump(6)
players = val(1, "MPZ.Lobby.Json(MPZ.Lobby.State().players)")
check('salon : trois joueurs chez l\'hote', 'JoueurPC2' in players and 'Robot' in players, players)
dt, r = wait(2, "MPZ.Lobby.Json(MPZ.Lobby.State().players)", 'Robot', 20, F); check('salon : le PC 2 voit le troisieme joueur', dt is not None, r)
page(2, ('chat', 'salut Robot')); F.pump(3)
check('discussion : le message du PC 2 arrive au troisieme joueur', (F.last('CHAT|') or '').endswith('salut Robot'), F.last('CHAT|'))
F.send('CHAT|Robot|bonjour PC2'); F.pump(3)
check('discussion : le message du troisieme joueur arrive au PC 2', val(2, "MPZ.Lobby.tChat[#MPZ.Lobby.tChat].text") == 'bonjour PC2')
# 2. the game starts: the zoo goes to both guests
n0 = int(val(2, 'MPZ.Link.nSyncs') or 0)
page(1, ('start',))
dt, r = wait(2, "MPZ.Link.nSyncs .. ' ' .. MPZ.Link.State()", '%d link' % (n0 + 1), 240, F); check('lancement : le PC 2 a charge le zoo', dt is not None, r)
check('lancement : le troisieme joueur a recu le zoo', F.files > 1000000, F.files)
dt, r = wait(1, "MPZ.Link.State()", 'state=idle session=true', 60, F); check('lancement : l\'hote a fini la synchronisation des deux', dt is not None, r)
F.pump(5); same_parts('debut : pieces identiques (PC 1, PC 2)')
base = val(1, PARTS)
# 3. the third player builds: the host applies it and passes it on to PC 2 with PC 2's ids
F.send('PLACE|%d|FAC_Guest_Toilet%s' % (F.next_id + 50, X)); F.pump(8)
check('pose du troisieme joueur : appliquee par l\'hote', val(1, PARTS) != base, val(1, PARTS))
same_parts('pose du troisieme joueur : arrivee au PC 2')
hid = getattr(F, 'host_id', None)
F.send('MOVE|%s|24|2.25|-392|1|0|0|0|1|0|1' % hid); F.pump(8)
POS = "(function() local P=api.world.GetWorldAPIs().placement local T=api.world.GetWorldAPIs().transform for id=30000,1,-1 do if P:GetPartResourceName(id)=='fac_guest_toilet' then local v=T:CalculateWorldPosition(id) return string.format('%.1f,%.1f', v:GetX(), v:GetZ()) end end return 'none' end)()"
check('deplacement du troisieme joueur : meme position sur les deux PC', val(1, POS) == val(2, POS) == '24.0,-392.0' or (val(1, POS) == val(2, POS) and val(1, POS) != 'none'), val(1, POS) + ' / ' + val(2, POS))
F.send('DELETE|%s~fac_guest_toilet' % hid); F.pump(8)
check('suppression du troisieme joueur : sur les deux PC', val(1, PARTS) == base and val(2, PARTS) == base, val(1, PARTS) + ' / ' + val(2, PARTS))
# 4. PC 2 builds: the host passes it on to the third player
act(2, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); F.pump(8)
check('pose du PC 2 : relayee au troisieme joueur', (F.last('PLACE|') or '').count('|') > 5 and 'FAC_Guest_Toilet' in (F.last('PLACE|') or ''), F.last('PLACE|'))
same_parts('pose du PC 2 : pieces identiques')
act(2, "sOp='DELETE'"); F.pump(8)
check('suppression du PC 2 : relayee au troisieme joueur', (F.last('DELETE|') or '') != '', F.last('DELETE|'))
same_parts('suppression du PC 2 : pieces identiques')
# 4b. PC 2 shapes the ground, fills the hollow with water and places a terrain stamp: all of it goes on to the third player
from water_test import ground
def frun(var, script, table, sec=90):
    """a fake player's script in the game of PC 2, the third player kept alive meanwhile"""
    lua(2, "%s return dofile('%s%s')" % (table, D, script), 4)
    r = ''
    for _ in range(sec // 2):
        F.pump(2); r = val(2, 'tostring(MPZ.%s)' % var)
        if r != 'running': break
    return r
def fstroke(x, z, n): return frun('sStroke', 't_stroke.lua', "MPZ.tStroke={x=%s,y=%s,z=%s,n=%d,nStep=1.5,nRadius=7,nStrength=-0.7}" % (x, ground(2, x, z), z, n))
r = fstroke(330, -420, 8); F.pump(6); print('     PC2: ' + r, flush=True)
check('coup de pinceau du PC 2 : relaye au troisieme joueur', r == 'DONE 8' and (F.last('TERRAIN|') or '') != '', r[:40] + ' / ' + (F.last('TERRAIN|') or '')[:60])
check('coup de pinceau du PC 2 : sa fin relayee au troisieme joueur', F.last('CKPT') is not None, str(F.last('CKPT')))
for _ in range(2): fstroke(333, -420, 6); F.pump(3)
r = frun('sWater', 't_water.lua', "MPZ.tWater={sDo='add',x=335,y=%s,z=-420}" % ground(2, 335, -420)); F.pump(8); print('     PC2: ' + r, flush=True)
check('eau du PC 2 : relayee au troisieme joueur', r.startswith('DONE') and (F.last('LAKE|add') or '') != '', r[:40] + ' / ' + (F.last('LAKE|') or '')[:60])
r = frun('sStamp', 't_stamp.lua', "MPZ.tStamp={sKind='shape',sId='cube',x=250,y=%s,z=-420}" % ground(2, 250, -420)); F.pump(8); print('     PC2: ' + r, flush=True)
check('tampon du PC 2 : relaye au troisieme joueur', r == 'DONE' and (F.last('STAMP|') or '') != '', r[:40] + ' / ' + (F.last('STAMP|') or '')[:60])
# 5. the host builds: both guests get it
act(1, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); F.pump(8)
same_parts('pose de l\'hote : PC 2'); check('pose de l\'hote : troisieme joueur', 'FAC_Guest_Toilet' in (F.last('PLACE|') or ''))
act(1, "sOp='DELETE'"); F.pump(8); same_parts('suppression de l\'hote : PC 2')
# 6. the third player leaves, then comes back during the game: it gets the zoo, alone
F.close(); time.sleep(4)
dt, r = wait(2, "MPZ.Lobby.tChat[#MPZ.Lobby.tChat].text", 'Robot a quitté', 20); check('depart : le PC 2 est prevenu', dt is not None, r)
n1 = int(val(2, 'MPZ.Link.nSyncs'))
F = Fake('Robot2'); F.connect()
t = time.time(); f0 = 0
while time.time() - t < 240 and (F.files < 1000000 or F.files != f0): f0 = F.files; F.pump(4)
r = val(2, "MPZ.Link.nSyncs .. ' ' .. MPZ.Link.State()"); check('arrivee en cours de partie : le zoo va a cette personne seule, le PC 2 continue de jouer', F.files > 1000000 and r.startswith('%d link' % n1) and 'state=idle session=true' in r, (r, F.files))
dt, r = wait(1, "MPZ.Link.State()", 'state=idle session=true', 60, F); F.pump(5)
same_parts('apres l\'arrivee : pieces identiques')
act(2, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); F.pump(8); same_parts('apres l\'arrivee : une pose du PC 2 est partagee')
check('apres l\'arrivee : relayee au nouveau joueur', 'FAC_Guest_Toilet' in (F.last('PLACE|') or ''))
act(2, "sOp='DELETE'"); F.pump(8); same_parts('apres l\'arrivee : suppression')
F.close()
print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
