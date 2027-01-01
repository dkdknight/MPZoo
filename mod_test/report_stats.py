"""How stable was a game? Reads the logs of a player's report and prints: time played, time really played together, reloads and their causes,
crashes, lost connections, loading times.

  python report_stats.py report.zip [other.zip, folder or .log ...]     one table per player and per version of the mod
  python report_stats.py report.zip --name "issue 21" --save stats.csv  the same, added to a history (a line already there is replaced)
  python report_stats.py --history stats.csv                            the history, version by version

Only the standard library. What belongs to one mod is in RULES: for another mod, change those lines and nothing else.
Nothing of the archives is executed or written to disk."""
import csv, io, os, re, sys, zipfile

RULES = {
    'time':    r'^\[(\d\d):(\d\d):(\d\d)(?:\.(\d+))?\]',
    'launch':  r'boot\.lua start',                               # the first line of a start of the game
    'version': r'mod version ([\w.]+)',                          # group 1: version of the mod, in the lines that follow
    'clean':   r'the game may close|tick task ended',            # the game was closed on purpose
    'world':   r'SESSION start role=(\w+)',                      # the player is in the zoo; group 1: host or guest
    'leave':   r'world transition requested|return to the main menu requested|quit to the main menu',
    'reload':  r'RELOAD \d+ after (\d+) min of play .*?reason: (.*)',   # a reload that is not an arrival: the mod's own count; 1: minutes, 2: why
    'arrival': r'RELOAD for a player who arrives',
    'begin':   r'(?:send to \d+|recv) RESYNC\|BEGIN\|[^|]*\|(.*?)(?: -> -?\d+)?$',
    'done':    r'(?:recv|send(?: to \d+)?) RESYNC\|DONE|replaying \d+ buffered frames',
    'lost':    r'peer \d+ lost \((.*)\)',
}
RULES = {k: re.compile(v) for k, v in RULES.items()}
ORDER = ['out.old.log', 'out.log']     # one player's files, the oldest first
LIMIT = 64 * 1024 * 1024               # a file of an archive larger than this is not read
COLS = ['name', 'player', 'version', 'role', 'launches', 'open_min', 'world_min', 'together_min', 'reloads', 'reloads_per_h', 'loads', 'load_gap_min', 'load_s', 'crashes', 'lost', 'unfinished', 'counter_min', 'counter_reloads']

def players(path):
    """-> {player: [lines]}"""
    files = {}
    if os.path.isdir(path):
        for d, _, fs in os.walk(path):
            for f in fs:
                if f in ORDER: files[os.path.relpath(os.path.join(d, f), path).replace('\\', '/')] = open(os.path.join(d, f), 'rb').read()
    elif zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as z:
            for i in z.infolist():
                if i.filename.split('/')[-1] in ORDER and i.file_size <= LIMIT: files[i.filename] = z.read(i)
    else: files[os.path.basename(path)] = open(path, 'rb').read()
    r = {}
    for n in sorted(files, key=lambda n: (n.rpartition('/')[0], ORDER.index(n.split('/')[-1]) if n.split('/')[-1] in ORDER else 0)):
        r.setdefault(n.rpartition('/')[0] or 'log', []).extend(files[n].decode('utf8', 'replace').splitlines())
    return r

def launches(lines):
    """The log cut at every start of the game. Times go on past midnight."""
    r, cur, day, prev = [], None, 0, None
    for s in lines:
        m = RULES['time'].match(s)
        if not m: continue
        t = int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]) + float('0.' + (m[4] or '0'))
        if prev is not None and t < prev - 60: day += 86400     # (the clock went back: another day)
        prev = t
        b, v = RULES['launch'].search(s), RULES['version'].search(s)
        if b or cur is None: cur = {'version': None, 'ev': [], 'cut': not b}; r.append(cur)
        if v and not cur['version']: cur['version'] = v[1]
        cur['ev'].append((t + day, s))
    return r

def measure(L, bLast):
    """One start of the game -> what happened in it."""
    ev = L['ev']; t0, t1 = ev[0][0], ev[-1][0]
    o = dict(version=L['version'], role=None, open=t1 - t0, world=0, together=0, reloads=[], loads=[], load=[], lost=[], crash=False, unfinished=0, counter=None, cut=L['cut'])
    inW = tog = start = None; clean = False
    for t, s in ev:
        def hit(k): return RULES[k].search(s)
        m = hit('world')
        if m:
            o['role'] = m[1]
            if inW is None: inW = t
            v = re.search(r'version=([\w.]+)', s)
            if v and not o['version']: o['version'] = v[1]
        elif hit('clean'): clean = True
        elif hit('leave'):
            if inW is not None: o['world'] += t - inW
            inW = None
        m = hit('reload')
        if m: o['reloads'].append(m[2]); o['counter'] = (int(m[1]), int(re.search(r'RELOAD (\d+)', s)[1]))
        if hit('begin'):
            if start is None or t - start > 2: o['loads'].append(t)     # (several guests get the same zoo)
            if start is not None and t - start > 2: o['unfinished'] += 1
            start = t
            if tog is not None: o['together'] += t - tog
            tog = None
        elif hit('done'):
            if start is not None: o['load'].append(t - start)
            start = None
            if tog is None: tog = t
        m = hit('lost')
        if m:
            if tog is not None or start is not None: o['lost'].append(m[1])
            if start is not None: o['unfinished'] += 1
            if tog is not None: o['together'] += t - tog
            tog = start = None
    if start is not None: o['unfinished'] += 1
    if inW is not None: o['world'] += t1 - inW
    if tog is not None: o['together'] += t1 - tog
    o['crash'] = not clean and o['role'] is not None
    o['maybe'] = o['crash'] and bLast      # the last start of the log: the game may still have been running
    return o

def table(name, player, lines, bClosed):
    A = launches(lines); M = [measure(L, i == len(A) - 1 and not bClosed) for i, L in enumerate(A)]; rows = []
    for v in sorted({m['version'] for m in M if m['role']}, key=str):
        g = [m for m in M if m['version'] == v]; w = [m for m in g if m['role']]
        loads = sorted(t for m in w for t in m['loads']); gaps = [b - a for a, b in zip(loads, loads[1:])]; ls = [x for m in w for x in m['load']]
        tog = sum(m['together'] for m in w); n = sum(len(m['reloads']) for m in w); cut = any(m['cut'] for m in w)
        c = [m['counter'] for m in w if m['counter']]
        rows.append(dict(name=name, player=player, version=v or '?', role='/'.join(sorted({m['role'] for m in w})), launches=len(w), open_min=round(sum(m['open'] for m in w) / 60, 1),
            world_min=round(sum(m['world'] for m in w) / 60, 1), together_min=round(tog / 60, 1), reloads=n, reloads_per_h=round(n * 3600 / tog, 1) if tog > 60 else '', loads=len(loads),
            load_gap_min=round(sum(gaps) / len(gaps) / 60, 1) if gaps else '', load_s=round(sum(ls) / len(ls)) if ls else '', crashes=sum(m['crash'] and not m['maybe'] for m in w), lost=sum(len(m['lost']) for m in w),
            unfinished=sum(m['unfinished'] for m in w), counter_min=sum(x[0] for x in c) or '', counter_reloads=sum(x[1] for x in c) or '',
            _why=[x for m in w for x in m['reloads']], _lost=[x for m in w for x in m['lost']], _cut=cut, _maybe=any(m['maybe'] for m in w)))
    return rows

def show(r):
    print('\n%s, player "%s", version %s (%s)%s' % (r['name'], r['player'], r['version'], r['role'], '   [the beginning of this log is missing: times are minimums]' if r['_cut'] else ''))
    def p(a, b): print('  %-38s %s' % (a, b))
    p('game open', '%s min, %d start(s)' % (r['open_min'], r['launches'])); p('in the zoo', '%s min' % r['world_min']); p('really together', '%s min' % r['together_min'])
    p('reloads (arrivals not counted)', '%d%s' % (r['reloads'], ', %s per hour together' % r['reloads_per_h'] if r['reloads_per_h'] != '' else ''))
    for x in r['_why']: p('', '- ' + x[:110])
    if r['counter_min'] != '': p("the mod's own count", '%s in %s min of play' % (r['counter_reloads'], r['counter_min']))
    p('zoo sent, arrivals included', '%d%s' % (r['loads'], ', every %s min' % r['load_gap_min'] if r['load_gap_min'] != '' else ''))
    p('loading', '%s s on average, %d not finished' % (r['load_s'] if r['load_s'] != '' else '?', r['unfinished']))
    p('game stopped abruptly', str(r['crashes']) + (' (and the last start: the game was perhaps still running)' if r['_maybe'] else '')); p('connections lost', '%d%s' % (r['lost'], ' (' + ', '.join(r['_lost']) + ')' if r['_lost'] else ''))

def history(path):
    rows = list(csv.DictReader(open(path, encoding='utf8'))); f = lambda x: float(x or 0)
    print('%-10s %8s %14s %9s %9s %9s %9s' % ('version', 'reports', 'together (min)', 'reloads', 'per hour', 'crashes', 'lost'))
    for v in sorted({r['version'] for r in rows}, key=lambda v: [int(x) if x.isdigit() else 0 for x in v.split('.')]):
        g = [r for r in rows if r['version'] == v and 'host' in r['role']] or [r for r in rows if r['version'] == v]     # (the same game seen by its host: counted once)
        # (the mod's own count goes further back than a log whose beginning is missing)
        best = [(f(r['counter_min']), f(r['counter_reloads'])) if f(r['counter_min']) > f(r['together_min']) else (f(r['together_min']), f(r['reloads'])) for r in g]
        t, n = sum(x[0] for x in best), sum(x[1] for x in best)
        print('%-10s %8d %14.1f %9d %9s %9d %9d' % (v, len({r['name'] for r in g}), t, n, '%.1f' % (n * 60 / t) if t else '?', sum(f(r['crashes']) for r in g), sum(f(r['lost']) for r in g)))

def main(a):
    opt = {}
    for k in ('--name', '--save', '--history'):
        if k in a: i = a.index(k); opt[k] = a[i + 1]; del a[i:i + 2]
    allr = []
    for path in a:
        name = opt.get('--name') or os.path.splitext(os.path.basename(path.rstrip('/\\')))[0]
        txt = ''
        if zipfile.is_zipfile(path):
            with zipfile.ZipFile(path) as z: txt = next((z.read(n).decode('utf8', 'replace') for n in z.namelist() if n.endswith('report.txt')), '')
        for who, lines in players(path).items():
            rows = table(name, who, lines, 'closed when the report was made' in txt); allr += rows
            if not rows: print('\n%s, player "%s": no game in this log' % (name, who))
            for r in rows: show(r)
    if '--save' in opt:
        p = opt['--save']; old = list(csv.DictReader(open(p, encoding='utf8'))) if os.path.exists(p) else []
        new = {(r['name'], r['player'], r['version']) for r in allr}
        with open(p, 'w', encoding='utf8', newline='') as f:
            w = csv.DictWriter(f, COLS, extrasaction='ignore'); w.writeheader(); w.writerows([r for r in old if (r['name'], r['player'], r['version']) not in new] + allr)
    if '--history' in opt: print(); history(opt['--history'])
    return 0 if allr or '--history' in opt else 1

if __name__ == '__main__':
    if hasattr(sys.stdout, 'reconfigure'): sys.stdout.reconfigure(encoding='utf8')
    if len(sys.argv) < 2: print(__doc__); sys.exit(2)
    sys.exit(main(sys.argv[1:]))
