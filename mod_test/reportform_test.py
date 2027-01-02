"""One PC only: "Report a problem" from the panel of the real game, its form over the game, then the launcher's sending to a small
service of this test. The form is looked at where it is drawn: what the page says of its size, its field and its buttons.
  MPZ_ONLY_PC=2 python reportform_test.py    (the game on its main menu)"""
import http.server, io, json, os, re, shutil, struct, subprocess, sys, tempfile, threading, time, zipfile
MAIN = os.environ.get('MPZ_TESTS') or os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, MAIN)
from tlib import *
src = open(os.path.join(HERE, 'multi_test.py'), encoding='utf8').read().split('# 1. lobby with three players')[0]
exec(src[src.index('import socket'):])   # Fake, page, wait
EXE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'launcher', 'bin', 'Release', 'MPZoo.exe')
P = sh([sys.executable, os.path.join(HERE, 'lanconf.py')]).strip() if ONE == 2 else ''
TMP = tempfile.mkdtemp(prefix='mpzoo_form_'); DATA = os.path.join(TMP, 'MPZoo'); os.makedirs(os.path.join(DATA, 'report'))
def fetch(name):
    to = os.path.join(DATA, name)
    if os.path.exists(to): os.remove(to)
    if P: subprocess.run(['scp', '-q', '-o', 'BatchMode=yes', P + ':' + D + name, to], capture_output=True, timeout=60)
    elif os.path.exists(os.path.join(HERE, 'dev', name)): shutil.copy(os.path.join(HERE, 'dev', name), to)
    return open(to, encoding='utf8', errors='replace').read() if os.path.exists(to) else ''
def give(name):
    if P: subprocess.run(['scp', '-q', '-o', 'BatchMode=yes', os.path.join(DATA, name), P + ':' + D + name], capture_output=True, timeout=60)
    else: shutil.copy(os.path.join(DATA, name), os.path.join(HERE, 'dev', name))
def js(expr):
    """a value of the game's page, through its own way back to the mod"""
    lua(1, "MPZ.sSeen = nil if not MPZ.fnSeen then MPZ.fnSeen = MPZ.Lobby.OnUi MPZ.Lobby.OnUi = function(s) local x = s:match('^seen\\31(.*)') if x then MPZ.sSeen = x else return MPZ.fnSeen(s) end end end "
           "MPZ.N.js_push([==[window.__mpzOut.push('seen\\u001f'+(function(){try{return JSON.stringify(%s)}catch(e){return JSON.stringify(String(e))}})());]==]) return 1" % expr, 3)
    for i in range(20):
        r = val(1, 'MPZ.sSeen')
        if r not in ('nil', ''): return json.loads(r)
        time.sleep(0.3)
def click(e):   # (the game's page has no click() of its own)
    r = js("(function(e){e.dispatchEvent(new MouseEvent('click',{bubbles:true}));return 'clicked'})(%s)" % e)
    if r != 'clicked': print('   click', r, flush=True)
BOX = "(function(e){var r=e.getBoundingClientRect();return [Math.round(r.left),Math.round(r.top),Math.round(r.width),Math.round(r.height)]})"
class Fake2(Fake):
    def on(self, f):
        a = f.split('|')
        if a[:2] == ['REPORT', 'WANT']:
            b = b'\x02' + '[1] LOBBY names: Robot|Zelda\n[1] LOBBY Zelda joined the game\n'.encode() * 20; self.s.sendall(struct.pack('<I', len(b)) + b); self.send('REPORT|END|%s|%d' % (a[2], len(b) - 1))
        Fake.on(self, f)
got = {}
class Srv(http.server.BaseHTTPRequestHandler):
    def put(self, o): r = json.dumps(o).encode(); self.send_response(200); self.send_header('Content-Length', str(len(r))); self.end_headers(); self.wfile.write(r)
    def do_GET(self): self.put({'ok': True, 'reports': ['mpzoo']})
    def do_POST(self):
        b = self.rfile.read(int(self.headers['Content-Length'])); k = struct.unpack('<I', b[:4])[0]; got.update(head=json.loads(b[4:4 + k]), zip=b[4 + k:])
        self.put({'ok': True, 'issue': 'https://github.com/dkdknight/MPZoo/issues/99', 'file': ''})
    def log_message(self, *a): pass
srv = http.server.HTTPServer(('127.0.0.1', 0), Srv); threading.Thread(target=srv.serve_forever, daemon=True).start()
g = Fake2('Robot'); lua(1, 'MPZ.N.report(1) return 1', 3)   # (an earlier test's report)
lua(1, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(1, ('host', test_save(), '')); time.sleep(2); g.connect(); g.pump(2)
page(1, ('start',)); dt, r = wait(1, "MPZ.Link.State()", 'state=idle session=true', 240, g); check('la partie demarre', dt is not None, r)
if dt is None: sys.exit('no session')
g.pump(3); BTN = "[].slice.call(document.querySelectorAll('.mpz-btn')).filter(function(x){return /%s/.test(x.textContent)})[0]"
me = val(1, 'MPZ.Lobby.Name()'); zoo = val(1, "api.world.GetWorldAPIs().park:GetParkName()")
click("document.getElementById('mpz_tog')"); click(BTN % "Signaler un|Report a")
t = time.time(); text = ''
while time.time() - t < 30 and not re.match('Dans le rapport|In the report', text): g.pump(1); text = val(1, "MPZ.Report.tForm and MPZ.Report.tForm.text")
check('les journaux sont la, le robot compris', 'Robot' in text, text)
check('rien n\'est encore pour le launcher', not fetch('report/players.txt'))
v = js("[window.innerWidth,window.innerHeight,%s(document.querySelector('#mpz_rep .mpz-win')),%s(document.querySelector('#mpz_rep textarea')),[].slice.call(document.querySelectorAll('#mpz_rep .mpz-body > div')).map(%s),document.activeElement&&document.activeElement.tagName]" % (BOX, BOX, BOX))
print('   page', v, flush=True); w, hh, win, area, rows, active = v
check('le formulaire est entier a l\'ecran, au milieu', win[0] >= 0 and win[1] >= 0 and win[0] + win[2] <= w and win[1] + win[3] <= hh and win[2] > w * 0.3 and abs(win[0] * 2 + win[2] - w) < 8, v)
check('le champ a sa place', area[2] > win[2] * 0.8 and area[3] > hh * 0.15, area)
boxes = sorted([area] + rows, key=lambda b: b[1]); check('rien ne se chevauche, tout tient dans la fenetre', len(rows) == 5 and all(a[3] > 0 and a[1] + a[3] <= b[1] + 2 for a, b in zip(boxes, boxes[1:])) and boxes[-1][1] + boxes[-1][3] <= win[1] + win[3], boxes)
check('on peut ecrire tout de suite', active == 'TEXTAREA', active)
SEND = BTN % "Envoyer le rapport|Send the report"
js("(document.querySelector('#mpz_rep textarea').value='Robot a pose un enclos\\n%s et Zelda ont vu le zoo se recharger')" % 'moi'); click(SEND); g.pump(2)
check('sans l\'accord, rien ne part', not fetch('report/players.txt'))
click("document.querySelector('#mpz_rep .mpz-tick')"); click(SEND); g.pump(3)
r = fetch('report/players.txt'); check('envoi : le rapport est remis au launcher', 'what|Robot a pose un enclos\\nmoi' in r and 'send|' in r, r)
for l in r.splitlines():
    if l.startswith('player_'): fetch('report/' + l.split('|')[0])
fetch('out.log'); fetch('out.old.log'); res = os.path.join(TMP, 'res.txt')
subprocess.run([EXE, '--game-report', '--game', TMP, '--data', DATA, '--report-to', 'http://127.0.0.1:%d' % srv.server_port, '--result', res], timeout=90)
check('le launcher envoie', open(res, encoding='utf8').read().startswith('sent|'), open(res, encoding='utf8').read()); give('report_answer.lua')
t = time.time(); f = ''
while time.time() - t < 15 and 'ok' not in f: g.pump(1); f = val(1, "MPZ.Report.tForm.step .. ' ' .. MPZ.Report.tForm.kind .. ' ' .. MPZ.Report.tForm.text")
seen = js("document.querySelector('#mpz_rep .mpz-box').textContent"); check('le jeu dit que le rapport est parti', f.startswith('over ok') and '99' in str(seen), (f, seen))
z = zipfile.ZipFile(io.BytesIO(got['zip'])); allz = '\n'.join(z.read(i).decode('utf8') for i in z.namelist()) + json.dumps(got['head'], ensure_ascii=False)
bad = [x for x in ('Robot', 'Zelda', me, zoo) if x and len(x) > 2 and re.search(r'(?<!\w)' + re.escape(x) + r'(?!\w)', allz)]; check('anonyme : aucun nom de joueur ni de zoo dans ce qui part', not bad and 'Player 2' in allz and 'park=<zoo>' in allz, bad)
check('aucune adresse', not re.search(r'(?<![\d.])(192\.168|10\.\d+)\.\d+\.\d+', allz) and not re.search(r'7656119\d{10}', allz))
js("MPZ.close()"); time.sleep(1); v = js("[document.getElementById('mpz_rep').style.display,document.getElementById('mpz_panel').style.display]"); check('Echap ferme le formulaire seul', v == ['none', ''], v)
# closed without sending: nothing is kept
click(BTN % "Signaler un|Report a"); g.pump(6); js("MPZ.close()"); g.pump(4)
check('ferme sans envoyer : rien de garde', not fetch('report/players.txt') and not fetch('report/player_1.log') and val(1, 'MPZ.Report.bForm') == 'false')
g.pump(3); r = val(1, 'MPZ.Link.State()'); check('la partie continue', 'state=idle session=true' in r, r)
g.close(); srv.shutdown(); shutil.rmtree(TMP, ignore_errors=True)
print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
sys.exit(0 if all(r[1] for r in RES) else 1)
