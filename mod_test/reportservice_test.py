"""Checks of the launcher's sending to the report service shared with MPFever, without the game and without the real service:
the built MPZoo.exe (its --report command line, and its real window driven from PowerShell, browser and Explorer replaced)
against a small service of this test, then against a copy of the real MPFeverServerList.exe on 127.0.0.1, GitHub played by this
test. Without that program on this PC, the first part only, and it says so. Nothing leaves the PC: in the window's process any
request to another address goes to a trap, counted at the end.
Run: python reportservice_test.py [folder for the window's pictures]"""
import http.server, json, os, shutil, socket, struct, subprocess, sys, tempfile, threading, time, urllib.request, zipfile
HERE = os.path.dirname(os.path.abspath(__file__))
EXE = os.path.abspath(os.path.join(HERE, '..', 'launcher', 'bin', 'Release', 'MPZoo.exe'))
REAL = r'H:\SteamLibrary\steamapps\common\Transport Fever 3\MPFever\serverlist\bin\Release\MPFeverServerList.exe'
SHOTS = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else None
ROOT = tempfile.mkdtemp(prefix='mpzoo_service_'); GAME = os.path.join(ROOT, 'game'); DATA = os.path.join(GAME, 'MPZoo')
NEW, ISSUES = 'https://github.com/dkdknight/MPZoo/issues/new?', 'https://github.com/dkdknight/MPZoo/issues'
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)), flush=True)

# ---- local servers
class Http(http.server.BaseHTTPRequestHandler):
    def answer(self, code, obj, **hd):
        b = obj if isinstance(obj, bytes) else json.dumps(obj).encode()
        self.send_response(code); [self.send_header(k, v) for k, v in hd.items()]; self.send_header('Content-Length', str(len(b))); self.end_headers(); self.wfile.write(b)
    def body(self): return self.rfile.read(int(self.headers.get('Content-Length', 0)))
    def log_message(self, *a): pass
def serve(cls):
    s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), cls); threading.Thread(target=s.serve_forever, daemon=True).start(); return s, 'http://127.0.0.1:%d' % s.server_port
class Fake(Http):
    """the service's contract, with the answer the case wants"""
    health, reply, posts, gets, hold = None, None, [], [], threading.Event()
    def do_GET(self):
        Fake.gets.append(self.path); h = Fake.health
        if h == 'slow': Fake.hold.wait(30); return
        self.answer(*(h if isinstance(h, tuple) else (200, h)))
    def do_POST(self):
        b = self.body(); k = struct.unpack('<i', b[:4])[0]
        Fake.posts.append(dict(path=self.path, type=self.headers['Content-Type'], raw=b[4:4 + k], head=json.loads(b[4:4 + k]), zip=b[4 + k:]))
        if Fake.reply == 'drop': self.connection.shutdown(socket.SHUT_RDWR); return
        if Fake.reply == 'slow': Fake.hold.wait(30); return
        self.answer(*Fake.reply)
class GitHub(Http):
    calls, refuse = [], False
    def do_POST(self):
        d = json.loads(self.body()); GitHub.calls.append(dict(path=self.path, auth=self.headers['Authorization'], data=d))
        if GitHub.refuse: self.answer(401, {'message': 'Bad credentials'})
        else: self.answer(201, {'html_url': 'https://github.com/' + '/'.join(self.path.split('/')[2:4]) + '/issues/%d' % len(GitHub.calls)})
class Trap(Http):
    hits = []
    def handle_one_request(self): Trap.hits.append(self.rfile.readline(200)); self.close_connection = True

# ---- the launcher (a copy whose settings send any other address to the trap)
def cli(name, text, to):
    res = os.path.join(ROOT, 'res.txt'); z = os.path.join(ROOT, name)
    for f in (res, z):
        if os.path.exists(f): os.remove(f)
    subprocess.run([COPY, '--report', z, '--game', GAME, '--data', DATA, '--text', text, '--result', res, '--report-to'] + ([] if to is None else [to]), timeout=60)
    with zipfile.ZipFile(z) as f: return open(res, encoding='utf8').read(), {i: f.read(i).decode('utf8') for i in f.namelist()}
PS = r'''
$ErrorActionPreference = 'Stop'; $P = [IO.File]::ReadAllText($env:MPZ_IN) | ConvertFrom-Json; $R = @{}
[AppDomain]::CurrentDomain.SetData('APPBASE', $P.root)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Net.WebRequest]::DefaultWebProxy = New-Object Net.WebProxy $P.trap
$F = [Reflection.BindingFlags]'Public,NonPublic,Instance,Static'; $A = [Reflection.Assembly]::LoadFrom($P.exe); $Rep = $A.GetType('MPZoo.Reporter')
$A.GetType('MPZoo.Lang').GetField('Fr', $F).SetValue($null, [bool]$P.fr)
if ($P.max) { $Rep.GetField('MaxSend', $F).SetValue($null, [int]$P.max) }
function Say($e) { while ($e.InnerException) { $e = $e.InnerException }; $e.Message }
if ($P.services) { $R.services = @($P.services | % { $Rep.GetMethod('Service').Invoke($null, @([string]$_)) }) }
elseif ($P.urls) { $R.known = @($P.urls | % { $A.GetType('MPZoo.Links').GetMethod('Known', $F).Invoke($null, @([string]$_)) }) }
elseif ($P.main) {
  $t = $A.GetType('MPZoo.MainForm'); $m = [Activator]::CreateInstance($t, $F, $null, [object[]]@($false), $null); $script:runs = 0; $R.runs = @()
  $t.GetField('UpdateRun', $F).SetValue($m, [Action]{ $script:runs++ })
  $go = { param($k, $open) $t.GetField('reportOpen', $F).SetValue($m, $open); $t.GetMethod($k, $F).Invoke($m, $null); $R.runs += $script:runs }
  & $go 'UpdateFound' $true; & $go 'WaitingUpdate' $true; & $go 'WaitingUpdate' $false; & $go 'WaitingUpdate' $false; & $go 'UpdateFound' $false; & $go 'WaitingUpdate' $false; $m.Dispose()
}
elseif ($P.upload) { try { $x = $Rep.GetMethod('Send').Invoke($null, @([string]$P.to, [string]$P.zip, [string]$P.title, [string]$P.body, $null)); $R.issue = $x.Issue } catch { $R.error = Say $_.Exception } }
else {
  $t = $A.GetType('MPZoo.ReportDialog'); $script:pages = @(); $script:files = @()
  $d = [Activator]::CreateInstance($t, $F, $null, [object[]]@([string]$P.game, [string]$P.data, [string]$P.to, $true, $false), $null)
  $t.GetField('OpenPage', $F).SetValue($d, [Action[string]]{ param($u) $script:pages += $u }); $t.GetField('ShowFile', $F).SetValue($d, [Action[string]]{ param($u) $script:files += $u })
  $g = { param($k) $t.GetField($k, $F).GetValue($d) }; $send = & $g 'send'; $agree = & $g 'agree'; $st = & $g 'status'
  $d.StartPosition = 'Manual'; $d.Location = New-Object Drawing.Point -6000, -6000; $d.Show(); (& $g 'what').Text = $P.text; [Windows.Forms.Application]::DoEvents()
  $shot = { param($k) if ($P.shot) { $b = New-Object Drawing.Bitmap $d.Width, $d.Height; $d.DrawToBitmap($b, (New-Object Drawing.Rectangle 0, 0, $d.Width, $d.Height)); $b.Save($P.shot + $k + '.png'); $b.Dispose() } }
  $R.before = $send.Enabled; $R.tick = [bool]$agree.Parent; $R.ticked = $agree.Checked; $R.tickText = $agree.Text; $R.look = (& $g 'look').Enabled
  $fits = { param($c, $w) [Windows.Forms.TextRenderer]::MeasureText($c.Text, $c.Font, (New-Object Drawing.Size $w, 0), [Windows.Forms.TextFormatFlags]'WordBreak,NoPrefix').Height -le $c.Height }
  $R.fits = & $fits $agree ($agree.Width - 28)
  (& $g 'look').PerformClick(); $R.looked = $script:files.Count; & $shot '1'
  $t.GetMethod('Send', $F).Invoke($d, $null); $send.PerformClick(); [Windows.Forms.Application]::DoEvents(); $R.early = (& $g 'busy') -or (& $g 'done')
  if ($P.tick) { $agree.Checked = $true; $R.after = $send.Enabled; & $shot '2'; $send.PerformClick() }
  if ($P.stop) {
    $posting = { $x = & $g 'sending'; $x -and $x.GetType().GetField('posting', $F).GetValue($x) }
    $end = (Get-Date).AddSeconds($(if ($P.early) { 1 } else { 15 })); while (-not (& $posting) -and (Get-Date) -lt $end) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 10 }
    Start-Sleep -Milliseconds 300; $R.wasBusy = & $g 'busy'; $R.cancel = (& $g 'close').Enabled; $w = Get-Date
    if ($P.stop -eq 'button') { (& $g 'close').PerformClick() } elseif ($P.stop -eq 'cross') { $d.Close() }
    else { $e = New-Object Windows.Forms.FormClosingEventArgs ([Windows.Forms.CloseReason]::WindowsShutDown), $false; $t.GetMethod('OnFormClosing', $F).Invoke($d, [object[]]@($e.PSObject.BaseObject)); $R.held = $e.Cancel }
    [Windows.Forms.Application]::DoEvents(); $R.took = ((Get-Date) - $w).TotalSeconds; $R.open = $d.Visible
  }
  $w = Get-Date; $end = $w.AddSeconds(40); while ((& $g 'busy') -and (Get-Date) -lt $end) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 10 }
  $R.waited = ((Get-Date) - $w).TotalSeconds; $R.closeText = (& $g 'close').Text
  $R.status = $st.Text; $R.statusFits = & $fits $st $st.Width; $R.done = & $g 'done'; $R.pages = @($script:pages); $R.files = @($script:files); $R.button = $send.Text; $R.enabled = $send.Enabled; & $shot '3'
  if ($P.again) { $send.PerformClick(); [Windows.Forms.Application]::DoEvents(); $R.done2 = & $g 'done'; $R.pages2 = @($script:pages); $R.status2 = $st.Text }
  $d.Close()
}
[IO.File]::WriteAllText($env:MPZ_OUT, (ConvertTo-Json $R -Depth 4))
'''
def ps(**p):
    a, b = os.path.join(ROOT, 'in.json'), os.path.join(ROOT, 'out.json')
    if os.path.exists(b): os.remove(b)
    json.dump(dict(dict(root=ROOT, trap=TRAP, exe=EXE, game=GAME, data=DATA, fr=True, text='Le zoo se recharge'), **p), open(a, 'w'))
    r = subprocess.run(['powershell.exe', '-NoProfile', '-NonInteractive', '-STA', '-Command', '-'], input='Invoke-Expression ([IO.File]::ReadAllText($env:MPZ_PS))\n',
        capture_output=True, text=True, timeout=120, env=dict(os.environ, MPZ_PS=SCRIPT, MPZ_IN=a, MPZ_OUT=b, TEMP=ROOT, TMP=ROOT))
    if not os.path.exists(b): raise SystemExit('the window could not be driven:\n' + r.stdout[-1500:] + r.stderr[-1500:])
    return json.load(open(b, encoding='utf8'))
def window(to, tick=True, **p): return ps(to=to, tick=tick, **p)
def by_hand(r, why):
    """back to the sending by hand: the issue already written, the file shown, the reason said"""
    return r['done'] and len(r['pages']) == 1 and r['pages'][0].startswith(NEW) and len(r['files']) == 2 and why in r['status'] and '.zip' in r['status'] and r['statusFits']

os.makedirs(os.path.join(DATA, 'report')); SCRIPT = os.path.join(ROOT, 'window.ps1'); open(SCRIPT, 'w', encoding='utf8').write(PS)
HOME = [r'exe Z:\home\jean dupont\.local\share\Steam\PlanetZoo2.exe', 'lib /home/marie-claude/.steam/x.so', r'json "Z:\\home\\paul.martin\\Games"', r'doubled C:\\Users\\Lucie Petit\\x', 'end /home/bernard', 'end /home/sophie martin',
    '/var/home/gaston/Games', r'Z:\var\home\odette\x', '/run/media/firmin/SSD/SteamLibrary', r'"C:\Users\Jeanne Dupont"', 'cwd=/home/achille: not found', r'C:\users\steamuser\AppData', 'HOME /Home/Yvonne/x', 'é apres']
HOSTS = [r'[10:00:01.000] LINK connect chez-moi.dyndns.org:47800 -> 1', 'LINK connect maison.exemple.net:47801 -> 0', '[10:00:02.000] LOBBY trying zoo-de-lea.ddns.net', 'LOBBY trying Steam', 'LINK connect 81.2.69.142:47800 -> 1',
    'LINK connect <host> -> 1', 'LINK connect <hidden>.no-ip.biz:47800 -> 1', 'LOBBY steam invitation: steam:76561198012345678,81.2.69.142:47800,autre.duckdns.org:5', 'LINK peer 1 connected', 'LINK connect dernier.hopto.org:1']
NAMES = ['jean', 'dupont', 'marie', 'claude', 'paul', 'martin', 'lucie', 'petit', 'bernard', 'sophie', 'gaston', 'odette', 'firmin', 'jeanne', 'achille', 'yvonne']
LOG = '\n'.join(HOME + HOSTS + ['LINK recv CHAT|Bob|secret-du-chat', 'password motdepasse used', 'peer 81.2.69.142', 'the home page and users: kept']) + '\n'
for f in ('out.log', 'out.old.log', os.path.join('report', 'player_1.log')): open(os.path.join(DATA, f), 'w', encoding='utf8', newline='\n').write(LOG)
open(os.path.join(DATA, 'crash.dmp'), 'w').write('memory'); open(os.path.join(DATA, 'config.lua'), 'w').write('return { password = "motdepasse" }')
open(os.path.join(DATA, 'report', 'players.txt'), 'w', encoding='utf8').write('me|Hote|host\nphase|game\nplayer_1.log|Alice|ok\nplayer_1.log|`@octocat`|ok\n-|@robot|left\n')
srv, URL = serve(Fake); gh, GH = serve(GitHub); trap, TRAP = serve(Trap); procs = []
COPY = os.path.join(ROOT, 'MPZoo.exe'); shutil.copy(EXE, COPY)
open(COPY + '.config', 'w').write('<configuration><startup><supportedRuntime version="v4.0" sku=".NETFramework,Version=v4.8"/></startup><system.net><defaultProxy><proxy usesystemdefault="False" proxyaddress="%s" bypassonlocal="True"/></defaultProxy></system.net></configuration>' % TRAP)
GOOD = {'ok': True, 'v': 2, 'reports': ['mpfever', 'mpzoo']}; FILE = URL + '/r/' + '0' * 32 + '.zip'
SENT = (200, {'ok': True, 'file': FILE, 'issue': ISSUES + '/12'})
def case(health=GOOD, reply=SENT, **p): Fake.health, Fake.reply, Fake.posts, Fake.gets = health, reply, [], []; return window(URL, **p)
try:
    # what goes out
    Fake.health, Fake.reply = GOOD, SENT; r, z = cli('a.zip', 'Plante dans /home/jean dupont/zoo\nma note Z:\\home\\bernard', URL)
    p = Fake.posts[-1]; everything = ('\n'.join(z.values()) + json.dumps(p['head'], ensure_ascii=False)).lower()
    check('ligne de commande : envoye, issue lue', r == 'sent|%s/12|%s' % (ISSUES, FILE), r)
    check('service : project=mpzoo, type, zip', p['path'] == '/api/report' and p['head']['project'] == 'mpzoo' and p['type'] == 'application/octet-stream' and p['zip'][:4] == b'PK\x03\x04' and set(p['head']) == {'project', 'title', 'body'}, p['head'])
    check('chemins home, Users, media : aucun nom dans le zip ni dans le message', not [x for x in NAMES if x in everything], [x for x in NAMES if x in everything])
    me = z['me/out.log']
    check('le reste des chemins et du journal est intact', all(x in me for x in [r'\.local\share\Steam\PlanetZoo2.exe', '/home/<user>/.steam/x.so', r'\\home\\<user>\\Games"', '/home/<user>: not found', '/SSD/SteamLibrary', 'é apres', 'the home page and users: kept']), me)
    check('ni discussion, ni mot de passe, ni adresse, ni fichier de plantage', not any(x in everything for x in ['secret-du-chat', 'motdepasse', '81.2.69.142']) and not any('dmp' in x for x in z), list(z))
    low = me.lower(); check('hote rejoint : aucun nom ni adresse dans le journal', not any(x in low for x in ['dyndns', 'chez-moi', 'maison', 'ddns', 'zoo-de-lea', 'no-ip', 'duckdns', 'autre', 'hopto', 'dernier', '7656119']), me)
    check('hote rejoint : le reste de la ligne est intact', all(x in me for x in ['LINK connect <host>:47800 -> 1', 'LINK connect <host>:47801 -> 0', 'LOBBY trying <host>\n', 'LOBBY trying Steam\n', 'LINK connect <public ip>:47800 -> 1', 'LINK connect <host> -> 1', 'invitation: steam:,<public ip>:47800,<host>:5\n', 'LINK peer 1 connected']), me)
    for f in ('me/out.old.log', 'players/Player 2/out.log'): check('le meme nettoyage dans ' + f, z[f] == me)
    b = p['head']['body']; check('aucun nom de joueur dans le message', '`Player 2`, `Player 3`, `Player 4` (`left`)' in b and not any(x in everything for x in ['alice', 'octocat', '@robot']), b)
    cli('b.zip', 'demandez a @quelquun, moi@exemple.fr', URL); b = Fake.posts[-1]['head']['body']; check('un @nom ecrit par le joueur ne notifie personne, une adresse est masquee', '@\u200bquelquun' in b and '<e-mail>' in b and 'exemple.fr' not in b, b)
    m = len(Fake.posts)
    for a in [None, '', '0', 'https://exemple.org', 'http://exemple.org', 'https://127.0.0.1.exemple.org', 'http://127.0.0.1@exemple.org', 'http://127.0.0.2:5', 'file:///c:/x']:
        r, _ = cli('c.zip', 'x', a); check('ligne de commande : adresse %r refusee' % a, r == 'refused address', r)
    r, _ = cli('c.zip', 'x', URL.replace('127.0.0.1', 'localhost')); check('ligne de commande : localhost accepte, le lien d\'un autre hote ignore', r == 'sent|%s/12|' % ISSUES and len(Fake.posts) == m + 1, r)
    # the window
    r = case(shot=SHOTS and os.path.join(SHOTS, 'fr_sent_'))
    check('fenetre : case non cochee, bouton inactif, rien ne part', r['tick'] and not r['ticked'] and not r['before'] and not r['early'], r)
    check('fenetre : dit public, GitHub, 60 jours, et le texte tient', all(x in r['tickText'] for x in ['public', 'GitHub', '60 jours', 'tout le monde', 'journaux anonymisés de tous les joueurs']) and r['fits'], r['tickText'])
    check('fenetre : voir le contenu possible avant', r['look'] and r['looked'] == 1, r)
    check('fenetre : case cochee, envoye une fois, page de l\'issue ouverte', r['after'] and r['done'] and r['pages'] == [ISSUES + '/12'] and len(Fake.posts) == 1 and Fake.gets == ['/api/health'] and Fake.posts[0]['head']['project'] == 'mpzoo', (r, Fake.gets))
    r = case(tick=False); check('sans la case : rien ne part, pas meme la question au service', not r['done'] and not Fake.posts and not Fake.gets and not r['pages'], r)
    r = case(fr=False, shot=SHOTS and os.path.join(SHOTS, 'en_sent_')); check('fenetre en anglais', all(x in r['tickText'] for x in ['public', 'GitHub', '60 days', 'anyone', "every player's anonymised logs"]) and r['fits'] and 'Report sent' in r['status'], r)
    # the service does not take it
    for name, h in [('sans mpzoo', {'ok': True, 'reports': ['mpfever']}), ('ancien, sans liste', {'ok': True}), ('page illisible', (200, b'<html>')), ('redirection', (302, b'', ))]:
        r = case(h); check('service %s : rien n\'est envoye, a la main' % name, not Fake.posts and by_hand(r, 'ne prend pas'), (r, len(Fake.posts)))
    r = case((502, b'bad gateway')); check('service en panne (502) : rien n\'est envoye, a la main', not Fake.posts and by_hand(r, 'injoignable'), r)
    s = socket.socket(); s.bind(('127.0.0.1', 0)); shut = 'http://127.0.0.1:%d' % s.getsockname()[1]; s.close()
    r = window(shut, shot=SHOTS and os.path.join(SHOTS, 'fr_unreachable_')); check('service injoignable : a la main', by_hand(r, 'injoignable'), r)
    for code, e, why in [(429, 'too many reports: wait 10 minutes', 'dans 10 minutes'), (429, 'too many reports today', 'demain'), (413, 'too large (32 MB at most)', 'trop gros'), (400, 'unknown project', 'ne prend pas'), (400, 'not a zip', 'not a zip'), (500, 'could not keep the report', 'could not keep')]:
        r = case(reply=(code, {'error': e})); check('refus %d %s : a la main, une seule requete' % (code, e), by_hand(r, why) and len(Fake.posts) == 1, r)
    r = case(reply=(429, {'error': 'too many reports: wait 10 minutes'}), fr=False, shot=SHOTS and os.path.join(SHOTS, 'en_429_')); check('429 en anglais', by_hand(r, 'try again in 10 minutes'), r)
    def answer(note='', issue='', file=FILE): return (200, dict({'ok': True, 'file': file, 'issue': issue}, **({'note': note} if note else {})))
    linked = lambda u: u.startswith(NEW) and '%2Fr%2F' + '0' * 32 + '.zip' in u
    for note in ('GitHub refused: HTTP 401', 'no GitHub key on the service'):
        r = case(reply=answer(note), shot=SHOTS and '401' in note and os.path.join(SHOTS, 'fr_noissue_') or None)
        check('issue vide, sur (%s) : message a envoyer avec le lien de l\'archive' % note, r['done'] and len(r['pages']) == 1 and linked(r['pages'][0]) and note in r['status'] and r['statusFits'], r)
    maybe = lambda r: not r['done'] and r['pages'] == [ISSUES] and 'peut-être arrivé' in r['status'] and r['statusFits'] and r['enabled'] and r['button'] == 'Finir à la main' and len(Fake.posts) == 1
    bad = 'https://github.com/dkdknight/MPZoo/issues/'
    for name, a in [('GitHub a expire', answer('GitHub refused: The operation has timed out')), ('GitHub en panne', answer('GitHub refused: HTTP 502')), ('sans note', answer()), ('autre depot', answer(issue='https://github.com/dkdknight/MPFever/issues/3')),
            ('adresse piegee', answer(issue=bad + '../../../autre/depot/issues/1')), ('issue suivie d\'autre chose', answer(issue=bad + '12?x=1')), ('issue sur deux lignes', answer(issue=bad + '12\n'))]:
        r = case(reply=a, again=True); check('issue incertaine (%s) : la page des issues, puis a la main avec le lien' % name, maybe(r) and r['done2'] and len(r['pages2']) == 2 and linked(r['pages2'][1]), r)
    for f in ['https://x.invalid/r/' + '0' * 32 + '.zip', URL + '/r/' + '0' * 31 + '.zip', URL + '/r/../r/x.zip', URL + '/x/' + '0' * 32 + '.zip', FILE + '?a=1', FILE.replace('http://', 'http://moi@'), 'x' * 5000]:
        r = case(reply=answer('GitHub refused: HTTP 401', file=f)); check('lien d\'archive refuse (%s) : le fichier a glisser' % f[-50:], by_hand(r, 'HTTP 401') and 'drop%20the%20file' in r['pages'][0], r)
    # stopped
    for how in ('button', 'cross'):
        r = case(reply='slow', stop=how, again=True); Fake.hold.set(); Fake.hold = threading.Event()
        check('envoi interrompu (%s) : aussitot, peut-etre arrive, la fenetre reste' % how, r['wasBusy'] and r['cancel'] and r['open'] and r['took'] < 3 and maybe(r) and r['closeText'] == 'Fermer' and r['done2'], r)
    r = case(health='slow', stop='button', early=True); Fake.hold.set(); Fake.hold = threading.Event()
    check('interrompu avant l\'envoi : rien n\'est parti, on peut recommencer', r['wasBusy'] and not Fake.posts and not r['pages'] and 'rien n\'est parti' in r['status'] and r['enabled'] and not r['done'] and r['open'], r)
    r = case(reply='slow', stop='shutdown'); Fake.hold.set(); Fake.hold = threading.Event(); check('Windows s\'arrete pendant l\'envoi : pas retenu', r['wasBusy'] and r['held'] is False, r)
    r = case(reply='slow', max=2000); Fake.hold.set(); Fake.hold = threading.Event(); check('service muet : arret a la limite de temps', maybe(r) and 1 < r['waited'] < 10, r)
    r = case(health='slow', max=1500); Fake.hold.set(); Fake.hold = threading.Event(); check('question sans reponse : arret a la limite, a la main', by_hand(r, 'injoignable') and not Fake.posts, r)
    for name, a in [('coupee', 'drop'), ('illisible', (200, b'<html>')), ('502 du relais', (502, b'<html>'))]:
        r = case(reply=a, again=True, shot=SHOTS and a == 'drop' and os.path.join(SHOTS, 'fr_maybe_') or None)
        check('reponse %s : une seule requete, le joueur verifie puis choisit' % name, len(Fake.posts) == 1 and not r['done'] and r['pages'] == [ISSUES] and 'peut-être arrivé' in r['status'] and r['statusFits'] and r['enabled'] and r['button'] == 'Finir à la main'
            and r['done2'] and len(r['pages2']) == 2 and r['pages2'][1].startswith(NEW), (r, len(Fake.posts)))
    # addresses the browser may open, an update found meanwhile
    good = [ISSUES, 'https://github.com/dkdknight/MPZoo', ISSUES + '/12', NEW + 'title=a&body=b%0A..', 'https://ko-fi.com/knighthd', 'https://discord.gg/DfMxFUQZCR']
    evil = ['https://github.com/dkdknight/MPZoo/../../autre/depot', 'https://github.com/dkdknight/MPZooX', ISSUES + '/../../../x', ISSUES + '/12/../../..', ISSUES + '/new/../x', 'https://github.com/dkdknight/MPZoo/releases/download/x.exe', ISSUES + '/12\n', 'calc.exe']
    r = ps(urls=good + evil); check('navigateur : les adresses de MPZoo seulement', r['known'] == [True] * len(good) + [False] * len(evil), r)
    r = ps(main=True); check('mise a jour trouvee pendant un rapport : attend sa fermeture, puis une seule fois', r['runs'] == [0, 0, 1, 1, 2, 2], r)
    # no service
    Fake.posts, Fake.gets = [], []; r = window('0', tick=False, shot=SHOTS and os.path.join(SHOTS, 'fr_hand_'))
    check('reporturl=0 : pas de case, a la main, aucun envoi', not r['tick'] and r['before'] and by_hand(r, 'Glissez') and not Fake.posts and not Fake.gets, r)
    r = ps(services=[' ', '0', 'https://exemple.org/', 'http://exemple.org', 'http://127.0.0.1:5', 'n importe quoi'])
    check('reporturl : defaut, aucun, autre adresse, adresse non chiffree refusee', r['services'] == ['https://mpfever.knight-hd.fr', '', 'https://exemple.org', '', 'http://127.0.0.1:5', ''], r)
    # limits: a pair of surrogates falls on each of them
    def long(to, body=None): return ps(upload=True, to=to, zip=os.path.join(ROOT, 'a.zip'), title='t' * 119 + '\U0001F9A5' * 9, body=body or 'b' * 19999 + '\U0001F9A5' * 9)
    Fake.health, Fake.reply, Fake.posts = GOOD, SENT, []; long(URL); h = Fake.posts[-1]['head']
    check('titre et corps coupes, jamais au milieu d\'un caractere', h['title'] == 't' * 119 and h['body'] == 'b' * 19999, (len(h['title']), len(h['body'])))
    long(URL, "<'>" * 9000); check('corps qui grossit en JSON : sous les 64 Ko du service', 1000 < len(Fake.posts[-1]['raw']) <= 65536, len(Fake.posts[-1]['raw']))

    # the real service, a copy of it
    if not os.path.exists(REAL): print('MPFeverServerList.exe is not on this PC: checked against the small service of this test only')
    else:
        prog = os.path.join(ROOT, 'service'); os.makedirs(prog)
        for f in (REAL, REAL + '.config'): shutil.copy(f, prog)
        def start(name, **env):
            s = socket.socket(); s.bind(('127.0.0.1', 0)); port = s.getsockname()[1]; s.close(); url = 'http://127.0.0.1:%d' % port; keep = os.path.join(ROOT, 'kept_' + name)
            e = {k: v for k, v in os.environ.items() if not k.startswith('MPFEVER_')}; e.update(MPFEVER_REPORTS_DIR=keep, MPFEVER_GITHUB_API=GH, MPFEVER_GITHUB_TOKEN='test-key', **env)
            procs.append(subprocess.Popen([os.path.join(prog, 'MPFeverServerList.exe'), str(port), '--loopback'], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=e))
            for i in range(100):
                try: urllib.request.urlopen(url + '/api/health', timeout=2).close(); break
                except OSError: time.sleep(0.1)
            return url, lambda: [os.path.join(d, f) for d, _, l in os.walk(keep) for f in l]
        url, kept = start('a'); r = window(url); c = GitHub.calls[-1] if GitHub.calls else {}
        check('vrai service : issue demandee dans dkdknight/MPZoo et ouverte', c.get('path') == '/repos/dkdknight/MPZoo/issues' and c['auth'] == 'Bearer test-key' and r['pages'] == [ISSUES + '/1'] and r['done'], (r, c))
        t = c.get('data', {}); check('vrai service : titre, texte, lien de l\'archive, signature MPZoo', t.get('title') == 'Le zoo se recharge' and '### Setup' in t['body'] and url + '/r/' in t['body'] and "MPZoo's report service" in t['body'], t)
        k = kept(); mine = os.path.join(ROOT, 'reports'); check('vrai service : archive gardee chez MPZoo, identique', len(k) == 1 and os.path.basename(os.path.dirname(k[0])) == 'mpzoo' and open(k[0], 'rb').read() in [open(os.path.join(mine, f), 'rb').read() for f in os.listdir(mine)], k)
        r = long(url); c = GitHub.calls[-1]['data']; check('vrai service : titre et corps longs acceptes', r.get('issue') == ISSUES + '/2' and c['title'] == 't' * 119 and c['body'].startswith('b' * 19999), r)
        GitHub.refuse = True; r = window(url); GitHub.refuse = False
        check('vrai service, GitHub refuse : lien de l\'archive dans le message a envoyer', r['done'] and len(r['pages']) == 1 and r['pages'][0].startswith(NEW) and '%2Fr%2F' in r['pages'][0] and 'HTTP 401' in r['status'], r)
        m = len(GitHub.calls), len(kept()); r = window(url); check('vrai service, quatrieme rapport : 429, a la main', by_hand(r, 'dans 10 minutes') and (len(GitHub.calls), len(kept())) == m, r)
        url, kept = start('b', MPFEVER_REPORTPROJECTS='0'); m = len(GitHub.calls); r = window(url)
        check('vrai service sans mpzoo : rien n\'est envoye', by_hand(r, 'ne prend pas') and len(GitHub.calls) == m and not kept(), r)
    check('aucune requete vers une autre adresse', not Trap.hits, Trap.hits)
finally:
    for p in procs: p.kill(); p.wait(10)
    for s in (srv, gh, trap): s.shutdown()
    shutil.rmtree(ROOT, ignore_errors=True)
print('%d / %d reussis' % (ok, n))
sys.exit(0 if ok == n else 1)
