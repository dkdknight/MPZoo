"""Checks the release archive on the two PCs: installs it with the launcher's own command line (MPZoo.exe --install
--config ...), starts both games the usual way, lets the mod link them from config.lua alone (host with a zoo, guest
on the main menu), then runs the three benches on that installation.
  python release_test.py            install, start, test
  python release_test.py --restore  put the development setup back on both PCs (games are closed first)
Only for the test, token.txt is added to <game>\\MPZoo\\ on both PCs: it opens the development console the benches
drive the games with. A player's installation has no such file and no console."""
import sys, os, time, subprocess, re, glob
from tlib import *
P = __import__('lanconf').USER + '@' + IP; ME = __import__('lanconf').PC1
ROOT = os.path.dirname(HERE)
G1 = r'H:\SteamLibrary\steamapps\common\Planet Zoo 2'
G2 = r'C:\Program Files (x86)\Steam\steamapps\common\Planet Zoo 2'
R2 = 'C:\\Users\\' + __import__('lanconf').USER + '\\mpzoo_release'
os.environ['MPZ_PC1'] = '127.0.0.1'; ENV['MPZ_PC1'] = '127.0.0.1'
def ssh(c, timeout=60): return sh(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', P, c], timeout=timeout)
def stop():
    sh(['taskkill', '/f', '/im', 'PlanetZoo2.exe'], timeout=30); ssh('taskkill /f /im PlanetZoo2.exe'); time.sleep(8)
    # a crash window left open makes Steam believe the game still runs and refuse the next start: closed without sending anything
    sh(['taskkill', '/f', '/im', 'crash_reporter.exe'], timeout=30); ssh('taskkill /f /im crash_reporter.exe'); time.sleep(2)
def until(pc, code, want, sec, what):
    t = time.time(); r = ''
    while time.time() - t < sec:
        r = lua(pc, code, 3)[0]
        if want in r: print('PC%d %s (%.0f s)' % (pc, what, time.time() - t), flush=True); return r
        time.sleep(4)
    print('PC%d: TIMEOUT waiting for %s; last answer: %s' % (pc, what, r), flush=True); return None
def restore():
    stop()
    exe = os.path.join(ROOT, 'release', 'dist', 'MPZoo', 'MPZoo.exe')
    print('PC1 uninstall', subprocess.run([exe, '--uninstall', G1]).returncode)
    print('PC2 uninstall', ssh('start /wait "" "%s\\MPZoo\\MPZoo.exe" --uninstall "%s" & echo done' % (R2, G2)).strip()[-20:])
    d = os.path.join(G1, 'Win64', 'ovldata', 'MPZoo'); os.makedirs(d, exist_ok=True); os.makedirs(os.path.join(G1, 'MPZoo'), exist_ok=True)
    for f in ('Main.ovl', 'Manifest.xml'): open(os.path.join(d, f), 'wb').write(open(os.path.join(HERE, 'pack', 'MPZoo', f), 'rb').read())
    ssh('if not exist "%s\\MPZoo" mkdir "%s\\MPZoo"' % (G2, G2))
    print(sh(['bash', os.path.join(HERE, 'deploy.sh')]).strip())
    print('development setup restored')
if '--restore' in sys.argv: restore(); sys.exit()
t0 = time.time()
zips = sorted(glob.glob(os.path.join(ROOT, 'release', 'MPZoo-*.zip')), key=os.path.getmtime)
dist = os.path.join(ROOT, 'release', 'dist', 'MPZoo'); exe = os.path.join(dist, 'MPZoo.exe')
print('archive', os.path.basename(zips[-1]), flush=True)
if '--nostart' not in sys.argv:
    stop()
    for f in ('mpzt.dll',):
        try: os.remove(os.path.join(G1, f))
        except OSError: pass
    # PC 1: host
    r = subprocess.run([exe, '--uninstall', G1]).returncode
    r = subprocess.run([exe, '--install', G1, '--config', 'host', '--password', 'essai 1']).returncode
    check('PC1 : installation par le launcher', r == 0 and os.path.exists(os.path.join(G1, 'mpzoo.dll')) and os.path.exists(os.path.join(G1, 'MPZoo', 'config.lua')), 'code %d' % r)
    open(os.path.join(G1, 'MPZoo', 'token.txt'), 'w').write(open(os.path.join(HERE, 'dev', 'token.txt')).read())
    # PC 2: guest. The archive is unpacked there and its launcher installs it (the game folder is found through Steam)
    ssh('if exist "%s" rmdir /s /q "%s"' % (R2, R2)); ssh('mkdir "%s"' % R2)
    sh(['scp', '-q', '-o', 'BatchMode=yes', zips[-1], P + ':' + R2.replace('\\', '/') + '/mpzoo.zip'], timeout=120)
    ssh('powershell -NoProfile -Command "Expand-Archive -Force \'%s\\mpzoo.zip\' \'%s\'"' % (R2, R2), timeout=120)
    R2 = R2 + '\\MPZoo'
    out = ssh('start /wait "" "%s\\MPZoo.exe" --uninstall --result "%s\\r0.txt" & start /wait "" "%s\\MPZoo.exe" --install --config guest --peer %s --password "essai 1" --result "%s\\r.txt" & type "%s\\r.txt" & echo. & dir /b "%s\\MPZoo"' % (R2, R2, R2, ME, R2, R2, G2), timeout=120)
    check('PC2 : installation par le launcher (jeu trouve par Steam)', 'ok' in out and 'config.lua' in out and 'coop.lua' in out, out.replace('\n', ' ')[:160])
    sh(['scp', '-q', '-o', 'BatchMode=yes', os.path.join(HERE, 'dev', 'token.txt'), P + ':' + G2.replace('\\', '/') + '/MPZoo/token.txt'], timeout=60)
    ssh('echo lan> "%s\\MPZoo\\console_lan.txt"' % G2)   # (the console answers its own PC only without it)
    # start both games the usual way
    subprocess.Popen([r'E:\Steam\steam.exe', '-applaunch', '3219030']); ssh('schtasks /run /tn PZ2Launch')
ok = all(until(pc, "return 'up'", 'up', 420, 'game started with the release files') for pc in (1, 2))
check('les deux jeux demarrent avec les fichiers de la release', ok)
if not ok: summary(t0); sys.exit(1)
v = both("MPZ.sVersion .. ' ' .. MPZ.sBase"); print(v)
check('le mod tourne depuis le dossier du jeu', 'Planet Zoo 2/MPZoo/' in v[0] and 'Planet Zoo 2/MPZoo/' in v[1], '%s | %s' % v)
a, b = both("MPZ.Link.State()"); check('config.lua lu : hote et invite', 'role=host' in a and 'role=guest' in b, '%s | %s' % (a[:50], b[:50]))
time.sleep(45)
lua(1, "MPZ.bTestSafe=true return 'x'", 3)
until(1, "return dofile('%sloadzoo.lua')" % D, 'load requested', 60, 'load requested')
r = until(2, "return MPZ.Link.State()", 'session=true', 500, 'guest synchronised from the main menu')
check('l\'invite, reste au menu, recoit et charge le zoo de l\'hote', r is not None, str(r)[:100])
until(1, "return MPZ.Link.State()", 'state=idle', 60, 'host idle')
if r is None: summary(t0); sys.exit(1)
lua(2, "MPZ.bTestSafe=true return 'x'", 3)
same_parts('zoos identiques apres la connexion')
# wrong password: the host must refuse and listen to nothing
n0 = val(2, "MPZ.Link.nSyncs")
lua(1, "MPZ.Link.sPassword='autre' return 'x'", 3); lua(2, "MPZ.N.drop(1) return 'x'", 3)
t = time.time(); e = ''
while time.time() - t < 60 and 'wrong password' not in e: time.sleep(4); e = val(2, "MPZ.Link.sLastError")
check('mauvais mot de passe : refuse par l\'hote', 'wrong password' in e and val(1, "MPZ.Link.bPeerHello") == 'false', 'invite: %s  hote bPeerHello=%s' % (e, val(1, "MPZ.Link.bPeerHello")))
lua(1, "MPZ.Link.sPassword='essai 1' return 'x'", 3); lua(2, "MPZ.Link.sLastError=nil MPZ.N.drop(1) return 'x'", 3)
t = time.time(); s = ''
while time.time() - t < 150:
    s = val(2, "MPZ.Link.State()")
    if 'session=true' in s and 'state=idle' in s and val(2, "MPZ.Link.nSyncs") != n0: break
    time.sleep(4)
check('bon mot de passe : reconnexion et zoo recu', 'session=true' in s and val(2, "MPZ.Link.nSyncs") != n0, s[:110])
time.sleep(5); same_parts('zoos identiques apres la reconnexion')
n = sum(1 for _, ok, _ in RES if ok); print('\ninstallation : %d / %d' % (n, len(RES)), flush=True)
# the three benches on the release installation
for script in ('autotest.py', 'autotest2.py', 'autotest3.py'):
    out = sh([sys.executable, os.path.join(HERE, script)], timeout=1800)
    res = [l for l in out.splitlines() if re.match(r'(PASS|FAIL) ', l)]
    k = sum(1 for l in res if l.startswith('PASS'))
    check('%s sur la release' % script, res and k == len(res), '%d / %d' % (k, len(res)))
    bad = any(l.startswith('FAIL') for l in res)
    for l in res:
        if bad: print('     ' + l[:200], flush=True)   # (all of them: what came before tells why)
    if bad:   # the logs of both games, which the development setup takes the place of
        D2 = os.path.join(HERE, 'logs', 'release_fail'); os.makedirs(D2, exist_ok=True)
        open(os.path.join(D2, script[:-3] + '_pc1.log'), 'wb').write(open(os.path.join(G1, 'MPZoo', 'out.log'), 'rb').read())
        sh(['scp', '-q', '-o', 'BatchMode=yes', P + ':' + G2.replace('\\', '/') + '/MPZoo/out.log', os.path.join(D2, script[:-3] + '_pc2.log')], timeout=60)
check('les deux jeux repondent a la fin', alive(1) and alive(2))
summary(t0)
