"""Checks of "Report a problem" without the game: the real mpzoo.dll, one copy per player (host, Alice, Bob, Carl) in its own
folder, linked over 127.0.0.1, with the real dev/report.lua; then the launcher's zip and its sending to a small local service.
Run: python report_test.py"""
import ctypes, http.server, json, os, shutil, struct, subprocess, sys, tempfile, threading, time, zipfile
import lupa
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = tempfile.mkdtemp(prefix='mpzoo_report_')
import socket
with socket.socket() as _s: _s.bind(("127.0.0.1", 0)); PORT = _s.getsockname()[1]   # (a free one: two runs at once met on the same port)
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)), flush=True)

class Dll:
    """calls the library as Lua 5.3 of the game does: a stack of 24-byte values"""
    def __init__(self, folder):
        shutil.copy(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, 'mpzoo.dll'), os.path.join(folder, 'mpzoo.dll'))
        self.d = ctypes.CDLL(os.path.join(folder, 'mpzoo.dll'))
    def __call__(self, fn, *args):
        stack = ctypes.create_string_buffer(24 * 16); base = ctypes.addressof(stack); keep = []
        for i, a in enumerate(args):
            at = base + 24 * (i + 1)
            if a is None: struct.pack_into('<qqi', stack, 24 * (i + 1), 0, 0, 0); continue
            if isinstance(a, (int, float)): struct.pack_into('<qqi', stack, 24 * (i + 1), int(a), 0, 0x13); continue
            b = a.encode('utf8')
            ts = ctypes.create_string_buffer(24 + len(b) + 1); keep.append(ts)
            struct.pack_into('<Q', ts, 16, len(b)); ts[24:24 + len(b)] = b
            struct.pack_into('<Qqi', stack, 24 * (i + 1), ctypes.addressof(ts), 0, 0x14)
        ci = ctypes.create_string_buffer(8); struct.pack_into('<Q', ci, 0, base)
        L = ctypes.create_string_buffer(64)
        struct.pack_into('<Q', L, 0x10, base + 24 * (len(args) + 1)); struct.pack_into('<Q', L, 0x20, ctypes.addressof(ci))
        f = getattr(self.d, fn); f.restype = ctypes.c_int; f.argtypes = [ctypes.c_void_p]
        if f(ctypes.addressof(L)) != 1: return None
        return struct.unpack_from('<q', stack, struct.unpack_from('<Q', L, 0x10)[0] - base - 24)[0]

NOW = [100.0]
class Player:
    def __init__(self, name, role, log):
        self.name, self.role = name, role
        self.dir = os.path.join(ROOT, name); self.data = os.path.join(self.dir, 'MPZoo'); os.makedirs(self.data)
        open(os.path.join(self.data, 'out.log'), 'wb').write(log.encode('utf8'))
        self.dll = Dll(self.dir); self.said = []
        self.L = lupa.LuaRuntime(unpack_returned_tuples=True); g = self.L.globals()
        g.py_report = lambda *a: self.dll('mpz_report', *a)
        g.py_send = lambda s: self.dll('mpz_net_send', s)
        g.py_sendto = lambda k, s: self.dll('mpz_net_send_to', k, s)
        g.py_now = lambda: NOW[0]
        g.py_say = lambda fr: self.said.append(fr)
        g.NAME, g.ROLE = name, role
        self.L.execute('''api = { time = { GetTotalTimeUnscaled = function() return py_now() end } }
          MPZ = { log = function(s) LOGS = (LOGS or "") .. s .. "\\n" end, N = { report = py_report, send = py_send },
            Menu = { T = function(fr) return fr end, Config = function() return CFG end },
            Lobby = { Name = function() return NAME end, Announce = function(fr) py_say(fr) end, sPhase = "game", tPeers = {} },
            Link = { sRole = ROLE, bUp = true, tPeers = {}, sPassword = "motdepasse", SendTo = py_sendto,
              Guests = function() local t = {} for k = 1, 8 do if MPZ.Link.tPeers[k] then t[#t + 1] = k end end return t end } }
          CFG = {}''')
        self.L.execute(open(os.path.join(HERE, 'dev', 'report.lua'), encoding='utf8').read().replace('return "report ready"', ''))
        self.deaf = False
    def peer(self, k, name): self.L.execute('MPZ.Link.tPeers[%d] = { bHello = true } MPZ.Lobby.tPeers[%d] = { sName = "%s" }' % (k, k, name))
    def step(self):
        while True:
            r = self.dll('mpz_net_poll')
            if r is None or r < 0: break
            s = b''.join(struct.pack('<q', self.dll('mpz_net_word', i)) for i in range((r + 7) // 8))[:r].decode('utf8')
            k = self.dll('mpz_net_from')
            if not self.deaf:
                self.L.globals().F, self.L.globals().K = s, k
                self.L.execute('local a = {} for p in (F .. "|"):gmatch("(.-)|") do a[#a + 1] = p end MPZ.Report.OnFrame(a, K)')
        self.L.execute('MPZ.Report.Tick()')
    def report(self, name): 
        p = os.path.join(self.data, 'report', name)
        return open(p, 'rb').read().decode('utf8') if os.path.exists(p) else None
def run(players, until, sec=20, speed=1.0):
    t = last = time.time()
    while time.time() - t < sec:
        for p in players: p.step()
        now = time.time(); NOW[0] += (now - last) * speed; last = now
        if until(): return True
        time.sleep(0.001)
    return False

STEAMID = '76561198012345678'
def log(who, extra=''):
    return ''.join('[10:00:00.%03d] %s line %d\n' % (i % 1000, who, i) for i in range(6000)) + '\n'.join([
        '[10:00:01.000] LINK connect 192.168.1.23 47800', '[10:00:01.000] LINK connect 81.2.69.142 47800', 'steam network to ' + STEAMID,
        r'file C:\Users\Jeanne Dupont\AppData\x.sav', r'twice C:\\Users\\Jeanne2\\x', 'proton /home/jeannot/.steam/x', r'wine Z:\home\jeannot\y', 'card /run/media/jeannot/z', 'at home/away, media 12', '[10:00:01.000] LINK connect chez-jeannot.ddns.net:47800 -> 0', '[10:00:01.000] LOBBY trying Jeannot-pc', '[10:00:01.000] LOBBY trying Steam', '[10:00:01.000] LOBBY steam invitation: chez-jeannot.ddns.net:47800,steam:1', 'LINK recv CHAT|Bob|mon numero est secret-du-chat', 'password motdepasse used',
        'version 0.5.0 pos 12.5 1.2.3', 'size 123456789012345678901', 'é fin ' + who, extra]) + '\n'
H = Player('Hote', 'host', log('hote')); A = Player('Alice', 'guest', log('alice')); B = Player('Bob', 'guest', log('bob')); C = Player('Carl', 'guest', log('carl'))
ALL = [H, A, B, C]
check('ecoute', H.dll('mpz_net_listen', PORT) == 1)
for i, p in enumerate([A, B, C]):
    assert p.dll('mpz_net_connect', '127.0.0.1', PORT) == 1
    t = time.time()
    while H.dll('mpz_net_count') < i + 1 and time.time() - t < 5: H.dll('mpz_net_poll')
    H.dll('mpz_net_admit', i + 1, 1); H.peer(i + 1, p.name); p.peer(1, 'Hote')
check('trois invites relies', H.dll('mpz_net_count') == 3)
check('une trame de rapport ne peut pas venir de Lua', H.dll('mpz_net_send_to', 1, '\x02abc') == -1)

# the host reports
H.L.execute('MPZ.Report.Start("test")')
check('hote : rapport pret', run(ALL, lambda: H.report('players.txt')), H.L.eval('LOGS'))
txt = H.report('players.txt') or ''
check('hote : les trois journaux sont la', all(x in txt for x in ['player_1.log|Alice|ok', 'player_2.log|Bob|ok', 'player_3.log|Carl|ok']), txt)
la = H.report('player_1.log') or ''
check('hote : chaque journal est celui du bon joueur, en entier', 'alice line 0\n' in la and 'alice line 5999' in la and 'é fin alice' in la and 'é fin bob' in (H.report('player_2.log') or ''))
check('nettoyage avant le depart : adresses', '192.168.1.23' not in la and '81.2.69.142' not in la and '<lan ip>' in la and '<public ip>' in la, la[-600:])
check('nettoyage : identifiant Steam, compte Windows, mot de passe, discussion', not any(x in la for x in [STEAMID, 'Jeanne', 'motdepasse', 'secret-du-chat', 'jeannot', 'Jeannot', 'ddns']) and 'connect <host> -> 0' in la and 'trying Steam' in la, la[-900:])
check('nettoyage : le reste est intact', 'version 0.5.0 pos 12.5 1.2.3' in la and '123456789012345678901' in la and 'CHAT|Bob|' in la and 'at home/away, media 12' in la and '/.steam/x' in la, la[-900:])
check('les invites sont prevenus', all(any('Hote prépare un rapport' in s for s in p.said) for p in (A, B, C)))
check('rien n\'est ecrit chez les invites', all(p.report('player_1.log') is None for p in (A, B, C)))

# a guest reports, another one keeps its log
B.L.execute('CFG = { reportshare = false }')
A.L.execute('MPZ.Report.Start("test")')
check('invite : rapport pret', run(ALL, lambda: A.report('players.txt')), A.L.eval('LOGS'))
txt = A.report('players.txt') or ''
check('invite : hote et Carl presents, Bob garde le sien', 'Hote|ok' in txt and 'Carl|ok' in txt and '-|Bob|kept' in txt, txt)
check('invite : les fichiers sont les bons', 'é fin hote' in (A.report('player_1.log') or '') and 'é fin carl' in (A.report('player_2.log') or ''))
check('invite : le rapport de l\'hote en attente n\'est pas touche', 'é fin alice' in (H.report('player_1.log') or '') and H.report('players.txt'))
check('hote : rien ne reste des journaux relayes', not [f for f in os.listdir(os.path.join(H.data, 'report')) if f.startswith('relay')])

# asked again at once by another guest: refused, said
C.L.execute('MPZ.Report.Start("test")')
check('deuxieme demande aussitot : refusee et dite', run(ALL, lambda: C.report('players.txt')) and 'busy with another report' in C.report('players.txt'), C.report('players.txt'))

# a guest that does not answer, one that leaves meanwhile
B.L.execute('CFG = {}'); C.deaf = True
H.L.execute('MPZ.Report.Start("test")'); t0 = NOW[0]
run(ALL, lambda: False, 1)
H.L.execute('MPZ.Link.tPeers[2] = nil')
check('un joueur muet ne bloque pas le rapport', run(ALL, lambda: H.report('players.txt'), 20, 10) and NOW[0] - t0 < 80, NOW[0] - t0)
check('le muet est nomme, les autres sont la', 'player_1.log|Alice|ok' in H.report('players.txt') and '-|Carl|no answer' in H.report('players.txt'), H.report('players.txt'))
H.peer(2, 'Bob'); C.deaf = False

# bytes nobody asked for are not written
os.remove(os.path.join(H.data, 'report', 'player_1.log'))
A.dll('mpz_report', 4, 1, 0, 'REPORT|END|zz'); run(ALL, lambda: False, 1)
check('un journal non demande n\'est pas ecrit', H.report('player_1.log') is None)

# the launcher asks through a file; pace of a large log
open(os.path.join(H.data, 'out.log'), 'ab').write(b'x' * 99 + b'\n'); open(os.path.join(A.data, 'out.log'), 'wb').write((('y' * 99 + '\n') * 20000).encode())
open(os.path.join(H.data, 'report.ask'), 'w').write('1'); os.remove(os.path.join(H.data, 'report', 'players.txt'))
t = time.time(); worst = [0]
def watch():
    s = time.time(); A.step(); worst[0] = max(worst[0], time.time() - s); return H.report('players.txt')
check('demande du launcher : rapport pret', run(ALL, watch, 40), H.L.eval('LOGS'))
size = len(H.report('player_1.log') or '')
check('un gros journal est coupe a 1 Mo et envoye peu a peu', 1000000 < size <= 1024 * 1024 and 2 < time.time() - t < 15, (size, time.time() - t))
check('le jeu n\'est pas retenu (moins de 100 ms par image)', worst[0] < 0.1, worst[0])
check('demande du launcher : fichier retire', not os.path.exists(os.path.join(H.data, 'report.ask')))
for p in ALL: p.dll('mpz_net_close')

# the launcher: zip and sending
EXE = os.path.join(HERE, '..', 'launcher', 'bin', 'Release', 'MPZoo.exe')
got = {}
class Srv(http.server.BaseHTTPRequestHandler):
    def do_GET(self):   # /api/health
        r = json.dumps({'ok': True, 'reports': ['mpfever', 'mpzoo']}).encode(); self.send_response(200); self.send_header('Content-Length', str(len(r))); self.end_headers(); self.wfile.write(r)
    def do_POST(self):
        b = self.rfile.read(int(self.headers['Content-Length'])); k = struct.unpack('<I', b[:4])[0]
        got.update(path=self.path, head=json.loads(b[4:4 + k]), zip=b[4 + k:], ua=self.headers.get('User-Agent'))
        r = json.dumps({'ok': True, 'issue': 'https://github.com/dkdknight/MPZoo/issues/1', 'file': 'https://x.invalid/f.zip'} if got.get('n') is None else {'ok': False, 'error': 'trop de rapports'}).encode()
        got['n'] = 1; self.send_response(200); self.send_header('Content-Length', str(len(r))); self.end_headers(); self.wfile.write(r)
    def log_message(self, *a): pass
srv = http.server.HTTPServer(('127.0.0.1', 0), Srv); threading.Thread(target=srv.serve_forever, daemon=True).start()
def launcher(zipname, to):
    res = os.path.join(ROOT, 'res.txt')
    if os.path.exists(res): os.remove(res)
    subprocess.run([EXE, '--report', os.path.join(ROOT, zipname), '--game', H.dir, '--data', H.data, '--text', 'Le zoo se recharge\nadresse 81.2.69.142, moi@exemple.fr', '--report-to', to, '--result', res], timeout=60)
    return open(res, encoding='utf8').read()
open(os.path.join(H.data, 'config.lua'), 'w').write('return { port = 47800, password = "motdepasse", last = "mon-serveur.exemple.org:47800" }')
open(os.path.join(H.data, 'out.log'), 'a').write('connect mon-serveur.exemple.org 47800\n')
r = launcher('a.zip', 'http://127.0.0.1:%d' % srv.server_port)
check('launcher : envoye, reponse lue', r.startswith('sent|https://github.com/dkdknight/MPZoo/issues/1|'), r)
with zipfile.ZipFile(os.path.join(ROOT, 'a.zip')) as z: files = {i: z.read(i).decode('utf8') for i in z.namelist()}
check('zip : journal du joueur et des autres, resume', {'me/out.log', 'players/Player 2/out.log', 'players/Player 3/out.log', 'report.txt'} <= set(files), list(files))
everything = '\n'.join(files.values()) + json.dumps(got.get('head'), ensure_ascii=False)
check('zip et message : rien de personnel', not any(x in everything for x in ['81.2.69.142', '192.168.1.23', STEAMID, 'Jeanne', 'motdepasse', 'secret-du-chat', 'moi@exemple.fr', 'mon-serveur.exemple.org']), [x for x in ['81.2.69.142', '192.168.1.23', STEAMID, 'Jeanne', 'motdepasse', 'secret-du-chat', 'moi@exemple.fr', 'mon-serveur.exemple.org'] if x in everything])
check('service : le zip et le titre arrivent', got.get('path') == '/api/report' and got['zip'][:2] == b'PK' and got['head']['title'] == 'Le zoo se recharge' and '### Setup' in got['head']['body'], got.get('head'))
r = launcher('b.zip', 'http://127.0.0.1:%d' % srv.server_port); check('service : refus rapporte', r == 'error: trop de rapports', r)
r = launcher('c.zip', 'http://exemple.org'); check('adresse non chiffree refusee', r == 'refused address', r)

# the form of the game: everything from the panel, sent by the launcher without a window
H.L.globals().py_write = lambda name, s: (open(os.path.join(H.data, name), 'w', encoding='utf8', newline='').write(s), 1)[1]
H.L.globals().py_size = lambda p: os.path.getsize(p) if os.path.exists(p) else 0
H.pushed = []; H.L.globals().py_push = lambda s: (H.pushed.append(json.loads(s[len('MPZ.report('):-1])), 1)[1]
H.L.execute('MPZ.sBase = [[%s/]] MPZ.N.file_write = py_write MPZ.N.fsize = py_size MPZ.N.js_push = py_push' % H.data.replace('\\', '/'))
lob = open(os.path.join(HERE, 'dev', 'lobby.lua'), encoding='utf8').read(); a = lob.index('local tEsc'); b = lob.index('B.Json = json')
H.L.execute('do local type, pairs, ipairs, tostring, string, table, global = type, pairs, ipairs, tostring, string, table, _G ' + lob[a:b] + ' MPZ.Lobby.Json = json end')
H.L.execute('MPZ.Link.tPeers = {}')   # (the other players' way is tested above)
def game_report(to=None):
    res = os.path.join(ROOT, 'res2.txt')
    if os.path.exists(res): os.remove(res)
    subprocess.run([EXE, '--game-report', '--game', H.dir, '--data', H.data, '--report-to', to or 'http://127.0.0.1:%d' % srv.server_port, '--result', res], timeout=60)
    return open(res, encoding='utf8').read()
last = lambda: H.pushed[-1] if H.pushed else {}
H.dll('mpz_report', 1)
H.L.execute('MPZ.Report.Open()'); run([H], lambda: last().get('text', '').startswith('Dans le rapport'), 5)
check('formulaire : ouvert dans le jeu, journaux prets, rien pour le launcher', last().get('open') is True and last().get('step') == 'write' and not H.report('players.txt'), H.pushed)
check('formulaire : le launcher n\'a rien a prendre', game_report() == 'none')
H.L.execute('MPZ.Report.Close()'); run([H], lambda: False, 1)
check('formulaire ferme : abandonne, rien n\'est envoye', not H.report('players.txt') and H.L.eval('MPZ.Report.tHeld') is None and game_report() == 'none')
H.L.execute('MPZ.Report.Send("trop tard")'); check('ferme : un envoi ne fait plus rien', not H.report('players.txt'))
open(os.path.join(H.data, 'out.log'), 'a', encoding='utf8').write('\n'.join(['[1] LOBBY names: Hote|Zoé|Al|Player|host', '[1] LOBBY MPAncien joined the game', '[1] LOBBY Al left the game.', '[1] LOBBY Player loading the zoo, the game goes on.', '[1] COOP Al Player host zoe',
    '[1] SESSION start role=host version=0.5.16 park=Le zoo de Gertrude', '[1] COOP recv SET|park|SetParkName|-|sChez Gertrude', '[1] COOP recv PLACE|1|x|T;s13:SetTextOnSign;s8:Gertrude', '[1] LINK recv CHAT|Zoé|bonjour', '[1] COOP ouvre Le zoo de Gertrude ici', '[1] COOP fin normale']) + '\n')
got.clear(); WHAT = 'Zoé a posé un "enclos" \\n | et tout\nrecharge MPAncien'
H.L.execute('MPZ.Report.Open()'); H.L.globals().WHAT = WHAT; H.L.execute('MPZ.Report.Send(WHAT)')
check('envoi clique avant la fin : attend les journaux', last().get('step') == 'sending')
run([H], lambda: H.report('players.txt'), 5); NOW[0] += 9; run([H], lambda: last().get('step') == 'over', 5)
check('launcher ferme : dit dans le jeu, le rapport attend', "n'est pas ouvert" in last().get('text', '') and H.report('players.txt'), H.pushed[-2:])
r = game_report(); check('le launcher l\'envoie sans fenetre', r == 'sent|https://github.com/dkdknight/MPZoo/issues/1', r)
run([H], lambda: last().get('kind') == 'ok', 5); check('le jeu dit que c\'est envoye, avec le numero', last().get('kind') == 'ok' and 'numéro 1 ' in last()['text'], last())
check('envoye une seule fois', game_report() == 'none' and not H.report('players.txt'))
z = zipfile.ZipFile(__import__('io').BytesIO(got['zip'])); f2 = {i: z.read(i).decode('utf8') for i in z.namelist()}; me = f2['me/out.log']; allz = '\n'.join(f2.values()) + json.dumps(got['head'], ensure_ascii=False)
check('anonyme : ni noms des joueurs, ni nom du zoo, ni textes', not [x for x in ['Zoé', 'zoe ', 'MPAncien', 'Gertrude', 'Hote'] if x in allz.replace('COOP Al Player host zoe', '')], [x for x in ['Zoé', 'MPAncien', 'Gertrude', 'Hote'] if x in allz])
check('anonyme : chaque joueur garde le meme numero', 'LOBBY names: Player 1|Player 2|Player 3|Player 4|Player 5' in me and 'LOBBY Player 3 left the game.' in me and 'LOBBY Player 4 loading' in me and 'CHAT|Player 2|' in me and 'LOBBY Player 6 joined' in me, me[-700:])
check('anonyme : le reste du journal est intact', 'COOP Al Player host zoe' in me and 'role=host version=0.5.16 park=<zoo>' in me and 'COOP fin normale' in me and 'ouvre <zoo> ici' in me, me[-700:])
check('le texte du joueur arrive entier, sans les noms', 'Player 2 a posé un "enclos" \\n | et tout\nrecharge Player 6' in got['head']['body'].replace('\r', ''), got['head']['body'])
# refused by the service: said in the game
H.L.execute('MPZ.Report.Open() MPZ.Report.Send("encore")'); run([H], lambda: H.report('players.txt'), 5); r = game_report()
run([H], lambda: last().get('step') == 'over', 5); check('refus du service : dit dans le jeu, a finir apres', r.startswith('unfinished|trop de rapports') and last().get('kind') == 'warn' and 'Rien n\'est perdu' in last()['text'], (r, last()))
# closed while it leaves: told in the chat
H.L.execute('MPZ.Report.Open() MPZ.Report.Send("x") MPZ.Report.Close()'); run([H], lambda: H.report('players.txt'), 5); n0 = len(H.said); got.clear(); game_report(); run([H], lambda: len(H.said) > n0, 5)
check('ferme pendant l\'envoi : le resultat est dit dans la discussion', len(H.said) == n0 + 1 and 'envoyé' in H.said[-1], H.said[-2:])
check('service distant refuse en ligne de commande', game_report('http://exemple.org') == 'refused address')
srv.shutdown()
# the test console: this PC only, unless console_lan.txt is there
import socket
def reach(name, lan):
    p = Player(name, 'guest', 'x'); open(os.path.join(p.data, 'token.txt'), 'w').write('t')
    if lan: open(os.path.join(p.data, 'console_lan.txt'), 'w').write('lan')
    with socket.socket() as s: s.bind(('127.0.0.1', 0)); port = s.getsockname()[1]
    p.dll('mpz_console', port); time.sleep(0.4); r = []
    for ip in ('127.0.0.1', socket.gethostbyname(socket.gethostname())):
        try: socket.create_connection((ip, port), timeout=3).close(); r.append(True)
        except OSError: r.append(False)
    return r
if not socket.gethostbyname(socket.gethostname()).startswith('127.'):
    r = reach('Zoe', False), reach('Yan', True); check('console de test : seulement depuis ce PC, sauf avec console_lan.txt', r == ([True, False], [True, True]), r)
print('%d / %d reussis' % (ok, n))
for p in ALL: ctypes.windll.kernel32.FreeLibrary(ctypes.c_void_p(p.dll.d._handle))
shutil.rmtree(ROOT, ignore_errors=True)
sys.exit(0 if ok == n else 1)
