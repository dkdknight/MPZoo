"""One PC only, the other way round: this script is the host, the game of this PC is its guest. It loads the zoo a real host sent (kept by
solo_test.py record), then the host's animals are born, die and are bought without a load. For what needs a real game but not two.
  python guest_test.py [mend | soak | relay | out | twice]   (the game of this PC on its main menu; logs/solo_zoo.bin and logs/solo_start.txt there)"""
import re, sys, time, os, struct, socket, threading
from tlib import *
src = open(os.path.join(HERE, 'multi_test.py'), encoding='utf8').read().split('# 1. lobby with three players')[0]
exec(src[src.index('import socket'):])
LOGS = os.path.join(HERE, 'logs'); ZOO = open(os.path.join(LOGS, 'solo_zoo.bin'), 'rb').read()
START = open(os.path.join(LOGS, 'solo_start.txt'), encoding='utf8').read().split('\n')
class Host:
    """a host without a game: says what a real one said, then what each test wants; answers nothing by itself"""
    def __init__(self):
        self.got, self.buf, self.c, self.lock, self.stop, self.err = [], b'', None, threading.Lock(), False, None
        self.l = socket.socket(); self.l.bind(('127.0.0.1', 47800)); self.l.listen(1); self.l.settimeout(60)
        self.t = threading.Thread(target=self.run, daemon=True); self.t.start()
    def frame(self, b):
        with self.lock: self.c.sendall(struct.pack('<I', len(b)) + b)
    def send(self, s): self.frame(s.encode('utf-8'))
    def run(self):
        try:
            self.c, _ = self.l.accept(); self.c.settimeout(0.1); ka = 0
            while not self.stop:
                if time.time() - ka > 3: ka = time.time(); self.send('KA')
                try:
                    d = self.c.recv(1 << 16)
                    if not d: raise ConnectionError('closed by the game')
                    self.buf += d
                except socket.timeout: pass
                while len(self.buf) >= 4:
                    (n,) = struct.unpack('<I', self.buf[:4])
                    if len(self.buf) < 4 + n: break
                    f, self.buf = self.buf[4:4 + n], self.buf[4 + n:]; s = f.decode('utf-8', 'replace')
                    if self.soak: self.play(s); continue
                    if s.split('|')[0] not in ('KA', 'PONG', 'OK'): self.got.append(s)
                    if s.split('|')[0] in ('PARTS', 'CHUNKS', 'SET', 'UNDO'): self.send('OK|' + s.split('|')[0])
        except Exception as e: self.err = repr(e)
    soak = False
    def play(self, s):   # (soak: a host that has made what it is told, with a number of its own for each part)
        a = s.split('\x1f')[0].split('|')
        if a[0] in ('PARTS', 'PLACE'): self.send('OK|%s|%s' % (a[0], ','.join('%s:%d' % (x, 9100000 + int(x)) for x in re.findall('PLACE\x1d(\\d+)', s)) if a[0] == 'PARTS' else '%s|%d' % (a[1], 9100000 + int(a[1]))))
        elif a[0] in ('MOVE', 'DELETE'): self.send('OK|%s|%s' % (a[0], a[1]))
        elif a[0] in ('UNDO', 'REDO', 'CHUNKS', 'BARRIER', 'PATH', 'LPRINT', 'HPRINT', 'TERRAIN', 'CKPT', 'LAKE', 'STAMP', 'SET'): self.send('OK|' + a[0])
        elif s.startswith('IDS|ASK'): self.send('IDS|LIST||')   # (the parts of the zoo as it was sent are left alone: only those built since have a number. Without an answer the game keeps what it builds)
        if a[0] not in ('KA', 'PONG'): self.got.append(s)
    def wait(self, prefix, sec=30, since=0):
        t = time.time()
        while time.time() - t < sec:
            for x in self.got[since:]:
                if x.startswith(prefix): return x
            if self.err: return None
            time.sleep(0.1)
        return None
    def zoo(self):
        self.send('FILE|BEGIN|%d' % len(ZOO))
        for i in range(0, len(ZOO), 60000): self.frame(bytes([MARK]) + ZOO[i:i + 60000])
        self.send('FILE|END|%d|%d' % (len(ZOO), len(ZOO)))
h = Host()
lua(1, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(1, ('join', '127.0.0.1', '')); r = h.wait('HELLO|', 30); check('le jeu rejoint l\'hote ecrit', r is not None and VERSION in r, (r, h.err))
if not r: sys.exit('no guest')
name = r.split('|')[4] if len(r.split('|')) > 4 else 'Invite'
def sub(s): return s.replace('Script', name)
i0 = next(i for i, x in enumerate(START) if x.startswith('RESYNC|BEGIN'))
for x in START[1:i0]:
    if x.split('|')[0] in ('LOBBY', 'HANDOFF', 'SPEED'): h.send(sub(x))
page(1, ('ready', '1')); time.sleep(2); h.send(START[i0]); h.zoo(); t = time.time()
r = h.wait('RESYNC|DONE', 200) or h.wait('RESYNC|FAILED', 1); check('... recoit son zoo et le charge', r == 'RESYNC|DONE' or (r or '').startswith('RESYNC|DONE'), (r, h.err)); print('   charge en %.0f s' % (time.time() - t))
if not (r or '').startswith('RESYNC|DONE'): sys.exit('no session')
for x in ('SPEED|1|1', 'LOBBY|WAIT|done'): h.send(x)
time.sleep(8)
MODS = "tostring(MPZ.Twin ~= nil) .. tostring(MPZ.Exhibit ~= nil) .. tostring(MPZ.sCoopPeer) .. ' ' .. tostring(MPZ.bSession)"
print('  ', val(1, MODS), val(1, 'MPZ.Link.State()'))
if 'soak' in sys.argv or 'relay' in sys.argv:
    h.soak = True; key = [0]; SYNCS = 'MPZ.Link.nSyncs'; n0 = val(1, SYNCS)
    class G:
        ids = {}; got = h.got
        def send(self, s): h.send(s)
        def pump(self, sec): time.sleep(sec)
    g = G()
    def tell(s): key[0] += 1; n = len(h.got); h.send('%s\x1fabc:%d' % (s, key[0])); return n, 'abc:%d' % key[0]
    def told(s): return s.split('\x1f')[0]
    def named(s): return s.split('\x1f')[1] if '\x1f' in s else None
    name = named; exec(open(os.path.join(HERE, 'relay_rand.py' if 'relay' in sys.argv else 'soak_rand.py'), encoding='utf8').read())
    check('le jeu n\'a jamais redemande le zoo', not [x for x in h.got if x.startswith(('RESYNC|ASK', 'HANDOFF|ASK'))]); check('le jeu tient, sans erreur', h.err is None and val(1, 'MPZ.Coop.tStats.nError') == '0', (h.err, val(1, 'MPZ.Coop.tStats.nError')))
    h.stop = True; n = sum(1 for r in RES if r[1]); print('%d / %d reussis' % (n, len(RES))); sys.exit(0 if n == len(RES) else 1)
if 'out' in sys.argv:
    # ---- an animal out in the host's zoo, with every barrier whole here: no way out, its capture is waited for
    from water_test import ground
    WA = "local W=api.world.GetWorldAPIs() local A=W.animals "
    def fn(s): return "(function() %s end)()" % (WA + s)
    EACH = "for _,e in pairs(W.animalsDataHelpers:GetAllAnimalEntities(W.animalsDataHelpers.AnimalListType_Habitat) or {}) do "
    g = val(1, fn(EACH + "if not W.habitat:IsAquarium(A:GetAssignedHabitatEntityID(e)) then return MPZ.GuidOf(e) end end return ''"))
    AT = fn(EACH + "if MPZ.GuidOf(e)=='%s' then local p=W.transform:CalculateWorldPosition(A:GetAnimalVisual(e)) return string.format('%%.2f %%.2f %%.2f %%s %%s',p:GetX(),p:GetY(),p:GetZ(),tostring(A:IsEscaped(e)),tostring(A:IsAnimalBoxed(e))) end end return 'none'" % g)
    def at():
        s = val(1, AT, 3).split(); return (float(s[0]), float(s[1]), float(s[2]), s[3], s[4]) if len(s) == 5 else None
    p0 = at(); print('   animal', g, p0); check('un animal terrestre dans son enclos', p0 is not None and p0[3] == 'false', p0)
    where = {'x': -34.78, 'z': -471.04, 'c': 'o', 'on': True}; where['y'] = float(ground(1, where['x'], where['z'])); k0 = len(h.got)
    def stream():
        n = 0
        while where['on'] and not h.err: n += 1; h.send('ANIM|%.3f|%s,%.3f,%.3f,%.3f|%s=%s' % (n * 0.5, g, where['x'], where['y'], where['z'], g, where['c'])); time.sleep(0.5)
    # nothing counts in a paused zoo (the session begins paused here), then the game runs
    threading.Thread(target=stream, daemon=True).start(); time.sleep(75); check('zoo en pause plus d\'une minute : rien n\'est compte', val(1, 'MPZ.Drift.nNoWay') == 'nil', at())
    h.send('SPEED|0|1'); time.sleep(80); p = at(); print('  ', val(1, 'MPZ.Speed.State()'), p)
    check('sans issue ici : dit une fois dans le journal', val(1, 'MPZ.Drift.nNoWay') == '1', val(1, 'MPZ.Drift.nNoWay')); check('... et le zoo n\'est pas redemande', not [x for x in h.got[k0:] if x.startswith(('RESYNC', 'HANDOFF'))], p)
    where['c'] = 'b'; t = time.time()
    while time.time() - t < 45 and (at() or [''] * 5)[4] != 'true': time.sleep(2)
    check('l\'hote la capture : elle est en caisse ici aussi', (at() or [''] * 5)[4] == 'true', at()); where['on'] = False; time.sleep(3)
    check('le jeu tient, sans erreur', h.err is None and alive(1) and val(1, 'MPZ.Coop.tStats.nError') == '0', (h.err, val(1, 'MPZ.Coop.tStats.nError')))
    h.stop = True; n = sum(1 for r in RES if r[1]); print('%d / %d reussis' % (n, len(RES))); sys.exit(0 if n == len(RES) else 1)
if 'mend' in sys.argv:
    # ---- parts that are not the same in the two zoos (what the host has: recorded by solo_test.py mend record)
    import math
    names, body, items = open(os.path.join(LOGS, 'solo_parts.txt'), encoding='utf8', newline='').read().split('\n'); names = names.swapcase(); NM = names.split(';');   # (the same names with other capitals, as two games give them: issue 23)
    items = {x.split('\x1d')[1]: x for x in items.split('\x1e')}
    HOST = {x.split(',')[0]: [int(x.split(',')[1])] + [float(v) for v in x.split(',')[2:]] for x in body.split(';')}
    def hsh(s):
        v = 0
        for c in s.lower().encode(): v = (v * 31 + c) % 1000000007
        return v
    def cell(p): return '%d,%d' % (math.floor(p[1] / 64), math.floor(p[3] / 64))
    def cells():
        n = {}
        for p in HOST.values(): c = cell(p); q = n.setdefault(c, [0, 0]); q[0] += 1; q[1] = (q[1] + hsh(NM[p[0] - 1]) + math.floor(p[1] + 0.5) * 7919 + math.floor(p[3] + 0.5) * 104729) % 1000000007
        return {c: '%d,%d' % tuple(q) for c, q in n.items()}
    key = [0]
    def answer(q, forced=''):
        theirs = {','.join(x.split(',')[:2]): ','.join(x.split(',')[2:]) for x in q.split('|')[1].split(';') if x}; mine = cells(); diff = {c for c in set(mine) | set(theirs) if mine.get(c) != theirs.get(c)} | ({cell(HOST[forced])} if forced else set())
        key[0] += 1; h.send('MENDL|%s|%s|%s|%s|%s\x1fabc:%d' % (';'.join(sorted(diff)), names, ';'.join('%s,%d,%.2f,%.2f,%.2f' % ((i,) + tuple(p)) for i, p in HOST.items() if cell(p) in diff), q.split('|')[2].split('\x1f')[0], forced, key[0])); return len(diff)
    def parts(t): key[0] += 1; h.send('PARTS|%s\x1fabc:%d' % ('\x1e'.join(t), key[0]))
    def inject(s): lua(1, "local q = MPZ.Coop.tInject q[#q + 1] = { k = 0, s = %r } return 1" % s, 3); time.sleep(3)
    h.send('IDS|LIST|%s|%s' % (names, body)); r = h.wait('IDS|MAP|', 20); check('les numeros des objets sont mis d\'accord', r is not None, r)
    N = "(function() local n = 0 for id = 1, 30000 do if api.world.GetWorldAPIs().placement:GetPartResourceName(id) then n = n + 1 end end return n end)()"
    AT = "(function() for id, p in pairs(MPZ.tMendTest or {}) do end local W = api.world.GetWorldAPIs() for id = 1, 30000 do if (W.placement:GetPartResourceName(id) or ''):lower() == ('%s'):lower() then local ok, p = pcall(function() return W.transform:CalculateWorldPosition(W.scenery_puppets:PlacementIDToEntityID(id)) end) if ok and p and math.abs(p:GetX() - %.2f) < 0.3 and math.abs(p:GetZ() - %.2f) < 0.3 and math.abs(p:GetY() - %.2f) < 1 then return id end end end return 0 end)()"
    def at(i, dx=0): p = HOST[i]; return int(val(1, AT % (NM[p[0] - 1], p[1] + dx, p[3], p[2])))
    k = len(h.got); h.send('MENDN|'); q = h.wait('MENDQ|', 20, k); n = answer(q) if q else None; time.sleep(3); check('l\'invite dit ce qu\'il a, rien a reparer', q is not None and not [x for x in h.got[k:] if x.startswith('MENDW')], [x[:200] for x in h.got[k:]]); print('   question de %d octets, %s cases a regarder' % (len(q or ''), n)); n0 = int(val(1, N)); time.sleep(6)
    alone = [i for i in items if i in HOST and sum(1 for p in HOST.values() if p[0] == HOST[i][0] and abs(p[1] - HOST[i][1]) < 1 and abs(p[3] - HOST[i][3]) < 1) == 1]; X = alone[0]; Y = alone[1]; nm = NM[HOST[X][0] - 1]
    # one lost: seen by the ordinary comparison
    d0 = val(1, 'MPZ.Drift.Read()'); act = 1; inject('DELETE|%d~%s' % (at(X), nm)); check('un objet perdu chez l\'invite (%s)' % nm, at(X) == 0 and int(val(1, N)) < n0, (at(X), n0))
    k = len(h.got); t = time.time(); q = None
    while time.time() - t < 60 and not q: h.send('DRIFT|%s|%d' % (d0, act)); q = h.wait('MENDQ|', 6, k)
    check('... la comparaison des zoos le voit et demande les objets, pas le zoo', q is not None and not [x for x in h.got[k:] if x.startswith('RESYNC')], [x[:100] for x in h.got[k:]]); print('   vu en %.0f s' % (time.time() - t))
    if q:
        c = answer(q); r = h.wait('MENDW|', 15, k); check('... il demande cet objet, lui seul', r is not None and r.split('|')[1] == X and r.split('|')[2].split('\x1f')[0] == '', r); print('   %d cases' % c); parts([items[X]]); time.sleep(4); check('... le voila', at(X) > 0 and int(val(1, N)) == n0, (at(X), val(1, N), n0))
    # one too many
    time.sleep(3); e = items[Y].split('\x1d'); e[1] = '960000'; e[4] = '%.4f' % (float(e[4]) + 60); e = [v for v in e if not (v.startswith('T') and 'G' in v)]; inject('PARTS|' + '\x1d'.join(e)); n1 = int(val(1, N)); k = len(h.got); h.send('MENDN|'); q = h.wait('MENDQ|', 20, k); q and answer(q); time.sleep(5); check('un objet de trop chez l\'invite : retire', n1 == n0 + 1 and int(val(1, N)) == n0, (n0, n1, val(1, N)))
    # one moved at the host's
    time.sleep(6); p = HOST[Y]; p[1] += 2; k = len(h.got); h.send('MENDN|'); q = h.wait('MENDQ|', 20, k); q and answer(q); r = h.wait('MENDW|', 10, k); e = items[Y].split('\x1d'); w = at(Y, -2); e = ['MOVE', str(w), '%.4f' % (float(e[3]) + 2)] + [v for v in e[4:] if not (v.startswith('T') and 'G' in v)]; ok = r is not None and r.split('|')[2].split('\x1f')[0] == Y
    parts(['\x1d'.join(e)]); time.sleep(4); check('un objet deplace chez l\'hote : deplace, pas refait', ok and at(Y) == w and w > 0 and int(val(1, N)) == n0, (r, w, at(Y), val(1, N), n0))
    # one turned where it stands, on either side: no comparison of places shows it
    k = len(h.got); time.sleep(6); h.send('MENDN|'); q = h.wait('MENDQ|', 20, k); q and answer(q, Y); r = h.wait('MENDW|', 10, k); check('un objet tourne sur place chez l\'hote : redemande, lui seul', r is not None and r.split('|')[1] == '' and r.split('|')[2].split('\x1f')[0] == Y, r)
    k = len(h.got); time.sleep(6); lua(1, "MPZ.Mend.Want(%d, '%s') return 1" % (w, NM[HOST[Y][0] - 1]), 3); q = h.wait('MENDQ|', 20, k); q and answer(q); r = h.wait('PARTS|MOVE', 10, k); check('... ou chez l\'invite : dit a l\'hote, avec son numero', r is not None and r.split('\x1d')[1] == Y, (r, [x[:100] for x in h.got[k:]]))
    print('  ', val(1, 'MPZ.Mend.State()')); check('le jeu n\'a jamais redemande le zoo', not [x for x in h.got if x.startswith('RESYNC|ASK')]); check('le jeu tient, sans erreur', h.err is None and val(1, 'MPZ.Coop.tStats.nError') == '0', (h.err, val(1, 'MPZ.Coop.tStats.nError')))
    h.stop = True; n = sum(1 for r in RES if r[1]); print('%d / %d reussis' % (n, len(RES))); sys.exit(0 if n == len(RES) else 1)
W = "local W = api.world.GetWorldAPIs() local A, X = W.animals, W.exhibits "
def fn(s): return "(function() %s %s end)()" % (W, s)
LIST = fn("local r = {} for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do if A:IsAlive(e) then r[#r + 1] = MPZ.GuidOf(e) end end table.sort(r) return table.concat(r, ',')")
def desc(g): return val(1, fn("for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do if MPZ.GuidOf(e) == '%s' then return MPZ.Twin.Describe(e, '%s') end end" % (g, g)))
def see(g): return val(1, fn("for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do if MPZ.GuidOf(e) == '%s' then return table.concat({ tostring(MPZ.Twin.Shown(e)), string.format('%%.2f', tonumber(tostring(A:GetAge(e))) or 0), A:GetName(e), string.format('%%.4f %%.4f', A:GetAppearanceColourValue(e), A:GetAppearancePatternValue(e)), tostring(A:IsAlive(e)), string.format('%%.1f %%.1f', W.transform:CalculateWorldPosition(A:GetAnimalVisual(e)):GetX(), W.transform:CalculateWorldPosition(A:GetAnimalVisual(e)):GetZ()) }, ';') end end" % g))
a0 = val(1, LIST).split(','); print('  ', len(a0), 'animaux'); D = {g: desc(g) for g in a0}
def asked(k): return [x for x in h.got[k:] if x.startswith(('RESYNC|ASK', 'RESYNC|FAILED', 'HANDOFF|ASK'))]
if 'twice' in sys.argv:
    # ---- two animals of one name here (issue 21: "animals host 88 here 89"): the lists are the same, and the zoo was asked for
    READ, N = 'MPZ.Drift.Read()', fn("local n = 0 for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do n = n + 1 end return n")
    time.sleep(8); d0 = val(1, READ); n0 = val(1, N); k0 = len(h.got); g = next(g for g in a0 if D[g] not in ('nil', ''))
    def compare(sec):   # (what a host says of itself every ten seconds; its list when it is asked for)
        t = time.time(); k = len(h.got); nx = 0
        while time.time() - t < sec:
            if time.time() > nx: h.send('DRIFT|%s|1' % d0); nx = time.time() + 10
            if [x for x in h.got[k:] if x.startswith('DRIFTQ')]: k = len(h.got); h.send('DRIFTA|%s|' % ','.join(a0))
            time.sleep(0.3)
    compare(35); check('zoos pareils : rien n\'est demande', not asked(k0), asked(k0)); k0 = len(h.got)
    # the names of the animals, looked at each frame while one is made
    lua(1, W + "MPZ.tNames = { nNone = 0, nTwo = 0 } MPZ.bNames = true MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function() while MPZ.bNames do local t = {} for _, e in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do local v = tostring(MPZ.GuidOf(e) or '') if v == '' then MPZ.tNames.nNone = MPZ.tNames.nNone + 1 elseif t[v] then MPZ.tNames.nTwo = MPZ.tNames.nTwo + 1 end t[v] = true end if api.task.YieldFrame() then return end end end) return 1", 3)
    lua(1, "MPZ.Coop.H.TWICE = function() local e, x = MPZ.Twin.Make([[%s]]) MPZ.sTwice = tostring(e) .. ' ' .. tostring(x) return 'OK|TWICE' end return 1" % D[g], 3); h.send('TWICE|'); time.sleep(3)
    print('  ', g, 'fait :', val(1, 'MPZ.sTwice'), ' images sans nom', val(1, 'MPZ.tNames.nNone'), ' en double', val(1, 'MPZ.tNames.nTwo'))
    check('un animal est en double ici', int(val(1, N)) == int(n0) + 1, (n0, val(1, N))); compare(50); lua(1, 'MPZ.bNames = false return 1', 2)
    check('... le zoo de l\'hote n\'est pas demande', not asked(k0), asked(k0)); check('... le double est parti, l\'autre est la', val(1, N) == n0 and g in val(1, LIST), (n0, val(1, N)))
    check('... les deux zoos sont pareils', val(1, READ).split('|')[:2] == d0.split('|')[:2], (d0, val(1, READ))); print('  ', val(1, 'MPZ.Twin.nTwice'))
    check('le jeu tient, sans erreur', h.err is None and alive(1) and val(1, 'MPZ.Coop.tStats.nError') == '0', (h.err, val(1, 'MPZ.Coop.tStats.nError')))
    h.stop = True; n = sum(1 for r in RES if r[1]); print('%d / %d reussis' % (n, len(RES))); sys.exit(0 if n == len(RES) else 1)
# the longest frame while an animal is made: what a player would feel
lua(1, "MPZ.nWorst = 0 MPZ.bWatchF = true local t0 = api.time.GetTotalTimeUnscaled() MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function() while MPZ.bWatchF do local t = api.time.GetTotalTimeUnscaled() if t - t0 > MPZ.nWorst then MPZ.nWorst = t - t0 end t0 = t if api.task.YieldFrame() then return end end end) return 1", 3)
def worst(): r = val(1, 'string.format("%.0f", MPZ.nWorst * 1000)'); lua(1, 'MPZ.nWorst = 0 return 1', 2); return int(r)
time.sleep(5); w0 = worst(); k = len(h.got); time.sleep(5); w0 = max(w0, worst())
def say(guids, dead=()): h.send('DRIFTA|' + ','.join(guids) + '|' + ','.join(dead))
def born(g, src, name, x, sec=25):
    """the host's list holds a new animal: the guest asks what it is, makes it, asks for its genes"""
    k = len(h.got); say(CUR + [g]); r = h.wait('TWINQ|', 15, k)
    if not r or g not in r: return None
    f = D[src].split('~'); f[0] = g; f[3] = '0'; f[6] = '0.123456789'; f[7] = '0.987654321'; f[8] = name; p = f[5].split(','); f[5] = '%.3f,%s,%s' % (float(p[0]) + x, p[1], p[2])
    h.send('TWINA|' + '~'.join(f) + '|'); t = time.time()
    while time.time() - t < sec and g not in val(1, LIST): time.sleep(0.3)
    CUR.append(g); return g in val(1, LIST)
CUR = list(a0); NEW = []
for i, g0 in enumerate([g for g in a0 if D[g] not in ('nil', '')][:4]):
    g = 'bbbbbbbb-0000-0000-0000-00000000000%d' % i; k = len(h.got); ok = born(g, g0, 'Petit %d' % i, 1.0); sp = D[g0].split('~')[4]
    check('naissance chez l\'hote (%s) : faite chez l\'invite' % sp, ok, (h.got[k:][-3:], h.err))
    if not ok: continue
    G = ''.join(str((j * 7 + i) % 4) for j in range(72)); r = h.wait('GENEQ|', 25, k); check('... il demande ses genes', r is not None and g in r, r)
    h.send('GENEA|%s~%s~%.1f~0102030405060708090a0b0c' % (g, G, 90 + i)); t = time.time(); s = ''
    while time.time() - t < 40:
        s = see(g).split(';')
        if s[0][:24] == G[:24]: break
        time.sleep(0.5)
    check('... genes, nom et couleurs de l\'hote', s[0][:24] == G[:24] and s[0][36:60] == G[36:60] and s[2] == 'Petit %d' % i and s[3] == '0.1235 0.9877', s); check('... il vit', len(s) > 4 and s[4] == 'true', s); NEW.append(g)
print('   image la plus longue : %d ms avant, %d ms pendant les naissances' % (w0, worst())); print('  ', val(1, 'MPZ.Twin.State()'))
if NEW:
    g = NEW[0]; CUR.remove(g); say(CUR, [g]); time.sleep(4); check('mort chez l\'hote : il meurt chez l\'invite', g not in val(1, LIST), see(g))
    g = NEW[-1]; CUR = [x for x in CUR if x != g]; say(CUR); time.sleep(4); check('vendu chez l\'hote : il part chez l\'invite', g not in val(1, LIST), see(g))
# ---- an exhibit
EXS = fn("local r = {} for _, x in pairs(W.facilities:GetAllExhibitEntityIDs() or {}) do r[#r + 1] = tostring(MPZ.SetSync.Key(x)) .. '~' .. tostring(X:GetExhibitInteriorSpecies(x)) .. '~' .. tostring(#(X:GetAnimalsInExhibit(x) or {})) end return table.concat(r, ';')")
e = val(1, EXS); print('   vivariums :', e)
if '~' in e:
    sKey, sp, _ = e.split(';')[0].split('~')
    PICK = "for _, x in pairs(W.facilities:GetAllExhibitEntityIDs() or {}) do local r = {} for _, v in pairs(X:GetAnimalDatabaseEntries() or {}) do if not X:IsColonySpecies(v.sSpecies) and X:ExhibitTypeSupportsSpecies(X:GetExhibitType(x), v.sSpecies) then r[#r + 1] = v.sSpecies end end table.sort(r) "
    sp = val(1, fn(PICK + "return r[1] end")); lua(1, W + PICK + "X:SetExhibitInteriorSpecies(x, r[1]) end return 1", 4); time.sleep(6)
    # places for them, as the button of the game's own screen makes them
    print('   bouton :', lua(1, W + "for _, x in pairs(W.facilities:GetAllExhibitEntityIDs()) do local m = W.ModeHelperComponent:GetCurrentMode(require('Editors.Shared.BaseEditMode').GetModeHelperEntity()) m:RequestUndoOperation(function(clh) return require('Components.UI.ExhibitInfoPopUp')._AddRequiredRestingPoints(clh, x, '%s', W, 4) end) end return 'demande'" % sp, 5)[0]); time.sleep(6)
    print('   places :', val(1, fn("for _, x in pairs(W.facilities:GetAllExhibitEntityIDs()) do return X:GetVacantRestingPointCount(x, '%s') .. ' ' .. tostring(X:GetExhibitTerrainType(x)) .. ' ' .. tostring(X:ExhibitTerrainTypeSupportsSpecies(X:GetExhibitTerrainType(x), '%s')) end" % (sp, sp))))
    print('   espece :', sp)
    EXN = fn("local r = {} for g, a in pairs(MPZ.Exhibit.List()) do r[#r + 1] = g .. ':' .. a.sp .. a.sex .. tostring(X:GetExhibitAnimalName(a.e)) .. tostring(a.con) end table.sort(r) return table.concat(r, ';')")
    x0 = val(1, EXN); k = len(h.got); u = ['ccccccc%d' % i for i in range(2)]
    h.send('EXA|%s||' % ';'.join('%s~%s~%s~%d~%d~Rainette %d' % (u[i], sKey, sp, i, i, i) for i in range(2))); time.sleep(5); x1 = val(1, EXN)
    check('deux naissances en vivarium chez l\'hote : faites chez l\'invite, nom, sexe et contraception', x1 == 'ccccccc0:%s0Rainette 0false;ccccccc1:%s1Rainette 1true' % (sp, sp), (x0, x1))
    lua(1, "MPZ.Exhibit.Summary(tostring) for g in pairs(MPZ.Exhibit.tSince) do MPZ.Exhibit.tSince[g] = -100 end return 1", 3)
    h.send('EXA|%s~%s~%s~1~1~Rainette 1||%s' % (u[1], sKey, sp, u[0])); time.sleep(5); x2 = val(1, EXN); check('l\'un meurt chez l\'hote : il part chez l\'invite, l\'autre reste', x2 == 'ccccccc1:%s1Rainette 1true' % sp, x2)
    lua(1, "for g in pairs(MPZ.Exhibit.tSince) do MPZ.Exhibit.tSince[g] = -100 end return 1", 3); h.send('EXA|||'); time.sleep(5); check('... l\'autre est vendu', val(1, EXN) == '', val(1, EXN)); print('  ', val(1, 'MPZ.Exhibit.State()'))
# ---- animals this player brought from the hub (those of the zoo stand for them)
g = a0[0]; k = len(h.got); print('  ', lua(1, "MPZ.Link.nHubSpent = -1234 return MPZ.Twin.Give({ '%s' }, -1234, -5)" % g, 3)[0]); r = h.wait('NEWA|', 40, k); a = (r or '').split('|')
check('un achat de l\'invite est dit a l\'hote, avec son prix et ses genes', len(a) == 9 - 1 and a[2:6] == ['1', '1', '-1234', '-5'] and a[6].startswith(g) and a[7].startswith(g) and len(a[7].split('~')[1]) == 72, r)
if r:
    N1 = 'dddddddd-0000-0000-0000-000000000001'; h.send('NEWB|%s|%s~%s' % (a[1], g, N1)); time.sleep(2); l = val(1, LIST); check('... il porte le nom de l\'hote', N1 in l and g not in l, l)
    check('... l\'invite attend la fin', val(1, 'MPZ.Drift.Sharing()') == 'true'); h.send('NEWC|' + a[1]); r = h.wait('HANDOFF|PLACED', 10, k); time.sleep(1); check('... l\'hote a fini : la place est rendue, rien n\'est partage', r is not None and val(1, "tostring(MPZ.Drift.Sharing()) .. tostring(MPZ.Link.nHubSpent)") == 'falsenil', r)
time.sleep(8); check('le jeu n\'a jamais redemande le zoo', not asked(0), asked(0)); check('aucune erreur, le jeu tient', alive(1) and h.err is None and val(1, 'MPZ.Coop.tStats.nError') == '0', (h.err, val(1, 'MPZ.Coop.tStats.nError')))
log = open(os.path.join(HERE, 'dev', 'out.log'), encoding='utf8', errors='replace').read(); bad = [l for l in log.splitlines() if re.search(r'attempt to|stack traceback|record error|not hooked|LUA ERROR', l) and 'open tool put down before the load' not in l]; check('aucune erreur dans le journal', not bad, bad[:3])
h.stop = True; n = sum(1 for r in RES if r[1]); print('%d / %d reussis' % (n, len(RES))); sys.exit(0 if n == len(RES) else 1)
