"""Problem reports on two PCs, in the real game: the host on PC 1, a guest on PC 2, a scripted third player (Fake). Reports asked
from the panel's button by the host and by the guest, then by the launcher's file, while a shared zoo runs.
  python report2_test.py   (both games on their main menu)"""
import time, sys, re, os, struct, threading, ast
from tlib import *
src = open(os.path.join(HERE, 'multi_test.py'), encoding='utf8').read().split('# 1. lobby with three players')[0]
exec(src[src.index('import socket'):])   # Fake, page, wait
def remote(name): return sh(['ssh', '-o', 'BatchMode=yes', sh([sys.executable, os.path.join(HERE, 'lanconf.py')]).strip(), 'type "' + (D + 'report/' + name).replace('/', '\\') + '"'], 60)
def local(name):
    p = os.path.join(HERE, 'dev', 'report', name)
    return open(p, encoding='utf8', errors='replace').read() if os.path.exists(p) else ''
class Fake2(Fake):
    def on(self, f):
        a = f.split('|')
        if a[:2] == ['REPORT', 'WANT']:
            self.asked = f
            b = b'\x02' + b'journal du robot\n' * 50; self.s.sendall(struct.pack('<I', len(b)) + b); self.send('REPORT|END|%s|%d' % (a[2], len(b) - 1))
        Fake.on(self, f)
def ready(read, sec):
    t = time.time()
    while time.time() - t < sec:
        F.pump(1); r = read('players.txt')
        if 'id|' in r: return r
    return ''
lua(1, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(1, ('host', test_save(), '')); time.sleep(2)
lua(2, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(2, ('name', 'JoueurPC2'), ('join', IP1), ('ready', '1'))
F = Fake2('Robot'); F.connect(); F.pump(6)
page(1, ('chat', 'phrase privee du salon')); F.pump(2)
n0 = int(val(2, 'MPZ.Link.nSyncs') or 0)
page(1, ('start',))
dt, r = wait(2, "MPZ.Link.nSyncs .. ' ' .. MPZ.Link.State()", '%d link' % (n0 + 1), 240, F); check('partie lancee : le PC 2 a charge le zoo', dt is not None, r)
dt, r = wait(1, "MPZ.Link.State()", 'state=idle session=true', 60, F); F.pump(5); same_parts('pieces identiques')
for pc in (1, 2): lua(pc, "MPZ.N.report(1) return 1", 3)
# the host's button
page(1, ('report',), ('reportsend', 'essai')); r = ready(local, 60)
check('hote : rapport pret avec les deux joueurs', '|JoueurPC2|ok' in r and '|Robot|ok' in r, r.replace('\n', ' ; '))
g = [x.split('|') for x in r.splitlines() if x.startswith('player_')]
pc2 = next((local(x[0]) for x in g if x[1] == 'JoueurPC2'), ''); bot = next((local(x[0]) for x in g if x[1] == 'Robot'), '')
check('hote : journal du PC 2 recu', len(pc2) > 2000 and 'LINK' in pc2, len(pc2)); check('hote : journal du troisieme joueur recu', bot.startswith('journal du robot'))
check('hote : aucune adresse ni discussion', not re.search(r'(?<![\d.])(192\.168|10\.\d+)\.\d+\.\d+', pc2) and 'phrase privee' not in pc2 and not re.search(r'7656119\d{10}', pc2))
check('PC 2 prevenu', 'rapport' in val(2, "MPZ.Lobby.tChat[#MPZ.Lobby.tChat].text") or 'report' in val(2, "MPZ.Lobby.tChat[#MPZ.Lobby.tChat].text"), val(2, "MPZ.Lobby.tChat[#MPZ.Lobby.tChat].text"))
check('mon propre journal ne contient pas la discussion', 'phrase privee' not in open(os.path.join(HERE, 'dev', 'out.log'), encoding='utf8', errors='replace').read())
# the guest's button
page(2, ('report',), ('reportsend', 'essai')); r = ready(remote, 90)
check('invite : rapport pret avec l\'hote et le robot', r.count('|ok') == 2 and '|Robot|ok' in r, r.replace('\n', ' ; '))
h = remote('player_1.log'); check('invite : journal de l\'hote recu, sans adresse', 'LINK' in h and not re.search(r'(?<![\d.])(192\.168|10\.\d+)\.\d+\.\d+', h) and 'phrase privee' not in h, len(h))
# the launcher's file
lua(1, "MPZ.N.report(1) return 1", 3); open(os.path.join(HERE, 'dev', 'report.ask'), 'w').write('1'); r = ready(local, 60)
check('demande du launcher : rapport pret', r.count('|ok') == 2, r.replace('\n', ' ; '))
# the session goes on
act(2, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); F.pump(8); same_parts('la partie continue : une pose du PC 2 est partagee')
act(2, "sOp='DELETE'"); F.pump(8); same_parts('la partie continue : suppression')
check('aucune nouvelle synchronisation', val(2, 'MPZ.Link.nSyncs') == str(n0 + 1), val(2, 'MPZ.Link.nSyncs'))
F.close()
print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
