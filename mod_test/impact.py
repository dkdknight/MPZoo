"""Which two-PC tests a change calls for: the ones of what it touches, and nothing else.

  python orchestrate.py plan changed    what 'run changed' would run, why, and how long it takes
  python orchestrate.py plan update     the same before an update: also the short regression when a shared part was touched, then the release

A change is looked for since the last release (its tag), or since --since <commit>. A test that already passed on code whose part did
not change after it is not run again. RULES links a file, or a function of coop.lua, to its tests; what no rule knows takes CORE."""
import glob, json, os, re, statistics, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.dirname(HERE)
def git(*a):
    r = subprocess.run(['git', '-C', ROOT] + list(a), capture_output=True, text=True, encoding='utf8', errors='replace')
    if r.returncode: raise SystemExit('git %s: %s' % (' '.join(a[:2]), r.stderr.strip()[:200]))
    return r.stdout
# the short regression: one test for each thing players do most, not every test
CORE = ['multi', 'undo2', 'hand1', 'water2', 'building2', 'rides2', 'leave2', 'watch2']
PATHS, GROUND = ['path2b', 'hand1', 'mmove2'], ['water2', 'stamp1', 'lake1']
FILES = [   # file of mod_test/dev (or of the repository) -> tests; '*' = shared by everything: CORE
    (r'dev/coop\.lua', None),   # by function, below
    (r'dev/(link|loadzoo|session|boot)\.lua|src/mpzoo\.c', ['*', 'leave2', 'pause']),
    (r'dev/net\.lua', ['*', 'steam']), (r'dev/undosync', ['undo2', 'undo15', 'multi', 'back2']), (r'dev/ownundo', ['undo2', 'multi']), (r'dev/driftsync', ['watch2']), (r'dev/twin|src/mpzgene', ['hub2', 'hubboth', 'watch2']), (r'dev/exhibit', ['exhibit3']), (r'dev/mend', ['watch2', 'parts2']), (r'dev/trackmsg', ['rides3', 'rides4']),
    (r'dev/staffsync', ['roster2']), (r'dev/zonesync', ['zone']), (r'dev/setsync', ['habitat2', 'divers', 'rides2']), (r'dev/gamesync', ['divers', 'money']),
    (r'dev/simsync|dev/speed', ['money', 'leave2']), (r'dev/animalsync', ['hub2', 'placing']), (r'dev/healthsync', ['health2']), (r'dev/careersync', ['career2']),
    (r'dev/guestsync', ['guests2']), (r'dev/toursync', ['tours2']), (r'dev/skysync', ['sky2']), (r'dev/fencelog', ['fence2']), (r'dev/fencesame', ['fence2', 'gate2']), (r'dev/heal', ['path2b', 'water2', 'lake1']), (r'dev/fencesync', ['fence2', 'escape2']), (r'dev/partset', ['parts2']),
    (r'dev/ownbp', ['bp2a']), (r'dev/plumbsync', ['plumb2']), (r'dev/anim\.lua', ['lag2']), (r'dev/ratingsync', ['money']), (r'dev/report\.lua', ['report2']),
    (r'dev/(lobby|ui|menu)\.lua', ['refusal2', 'leave2', 'desktop']), (r'dev/(version|cmd|state|place|reset|trace|sim|q_\w+|t_\w+|recorder\d*|replay\d*)\.lua', []),
]
COOP = [    # what the enclosing function of coop.lua, or the changed lines, tell of -> tests
    (r'trySend|flush|\bout\b|acquire|\brelease\b|ticket|forward|atTools|sentNow|answered|\bheld?\b|H\.PING|\bhold\b', ['*']),
    (r'undo|Undo|CommitPreview|nextName|HD\.cancel|Checkpoint', ['undo2', 'multi']),
    (r'stamp|STAMP|bpGround|bpSame|wrapTerrain|terAct|TERRAIN|stroke|batGoes', ['water2', 'stamp1']), (r'(?i)lake', ['lake1', 'water2']),
    (r'handles|HANDLES|HPRINT|CHUNK|H\.PATH|volHier|volTerrain|commitVol|outPts|OUTLINE|DELVOL|C\.chunk|pathNames', PATHS),
    (r'(?i)ride|track|train', ['rides2', 'rides3', 'rides4']), (r'(?i)group|H\.PLACE|newHier|partGround', ['building2', 'fac1']),
    (r'(?i)roof|pillar|barrier|gate', ['gate2']), (r'H\.PARTS|setXform|H\.MOVE|postOps|setStyle', ['parts2', 'mmove1']),
    (r'takeBack|TAKEBACK|TOOKBACK|HD\.answer|gameNo|wasBack|bpNone', ['back2']),
    (r'BLUEPRINT|matchBlueprints|\bbpq\b', ['bp2a', 'plantgroup']), (r'H\.DELETE|C\.destroyed', ['parts2', 'building2']),
    (r'H\.IDS|H\.IDMAP|newIds|theirId|\blearn\b|\bpid\b', ['ids2', 'multi']), (r'afterPreview|clearUncovered|uncovered', ['planthand5', 'safety']), (r'peerLeft|HD\.gone', ['leave2']),
    (r'(?i)fence|HD\.mend|MendFirst', ['fence2', 'gate2']), (r'hookGoing|nGoing', ['hub2', 'hubboth']), (r'tLate|IsLate|WatchArrivalWait', ['late2', 'hub2']), (r'WatchReturn|bTakeStored|M\.Returned|BeforeHub', ['stored2']), (r'HD\.heal|spotsOf|toldAt|SAMEQ|volPrint', PATHS + GROUND), (r'putDown|partGone|tLast', ['parts2', 'hand1']),
    (r'HD\.(aside|nowNew|theirs|stale|delGoes|numAsk)', ['ids2', 'parts2', 'multi']),
    (r'habitatNames', ['hub2']), (r'(?i)staff|vendor', ['roster2']), (r'facilit|Facility', ['facility2']),
]
RELEASE = r'^launcher/|^build_release|^mod_test/src/|dev/(version|boot)\.lua'
DEF = re.compile(r'^(?:local )?function ([\w.:]+)|^local (\w+) *= *function|^([\w.]+) *= *function|^(?:local )?(\w+) *= *\{|^rawset\((\w+, *"\w+")|^(H\.\w+)')

# (what was run is kept with the main copy of the repository, whichever copy asks)
TESTED = os.path.join(os.path.dirname(os.path.abspath(os.path.join(ROOT, git('rev-parse', '--git-common-dir').strip()))), 'mod_test', 'logs', 'orchestrator', 'tested.json')
def last_release(): return git('describe', '--tags', '--abbrev=0').strip()
def is_code(l): return bool(l.strip()) and not l.strip().startswith('--')
def changes(since):
    """[(file, function or '', changed words, how many lines)] from this commit to the working copy, comments and blank lines left out"""
    names = [f for f in git('diff', '--name-only', since).splitlines() + git('ls-files', '--others', '--exclude-standard').splitlines() if f]
    out = []
    for f in sorted(set(names)):
        if not f.endswith('coop.lua'):
            if f.endswith('.lua'):
                d = [l[1:] for l in git('diff', '-U0', '--ignore-space-at-eol', since, '--', f).splitlines() if re.match(r'[+-](?![+-]{2} )', l)]
                if d and not any(map(is_code, d)): continue
                out.append((f, '', '', len(d) or 99)); continue
            out.append((f, '', '', 99)); continue
        try: text = open(os.path.join(ROOT, f), encoding='utf8').read().splitlines()
        except OSError: out.append((f, '', '', 99)); continue
        at, cur = [], ''
        for l in text: m = DEF.match(l); cur = next(g for g in m.groups() if g) if m else cur; at.append(cur)
        n, fn, old, new = 0, '', [], []
        def hunk():
            a, b = [set(re.findall(r'[\w.]+', ' '.join(x))) for x in (old, new)]
            if a ^ b or len(old) != len(new): out.append((f, fn, ' '.join(sorted(a ^ b)), max(len(old), len(new))))
        for l in git('diff', '-U0', '--ignore-space-at-eol', since, '--', f).splitlines():
            m = re.match(r'@@ -\S+ \+(\d+)', l)
            if m:
                if old or new: hunk()
                n, old, new = int(m[1]), [], []; fn = at[min(max(n, 1), len(at)) - 1] if at else ''; continue
            if l.startswith(('+++', '---')) or l[:1] not in '+-' or not l: continue
            if is_code(l[1:]): (new if l[0] == '+' else old).append(l[1:])
        if old or new: hunk()
    return out
def select(ch, known):
    """{test: why}, a shared part was touched, the release has to be tried"""
    want, risk, rel = {}, [], []
    def add(tests, why):
        for t in tests:
            if t == '*': risk.append(why)
            elif t in known: want.setdefault(t, why)
    for f, fn, line, size in ch:
        few = (lambda t: t[:1]) if size <= 3 else (lambda t: t)   # a small change: one test of each part it touches
        if re.search(RELEASE, f): rel.append(f)
        m = re.match(r'mod_test/(\w+_test\.py)$', f)
        if m: add([k for k, t in known.items() if t['needs'] and t['needs'] != 'own' and t['cmd'][0] == m[1]], 'the test itself changed'); continue   # (a test is tried when it is written)
        if not re.match(r'mod_test/(dev/[^/]+\.lua|src/)', f): continue
        if f.endswith('dev/coop.lua') and (fn or line):
            r = [t for x, t in COOP if re.search(x, fn)] or [t for x, t in COOP if re.search(x, line)][:2]
            for t in r: add(few(t), 'coop.lua, ' + (fn or 'top'))
            if not r: add(['*'], 'coop.lua, %s (no rule)' % (fn or 'top'))
            continue
        r = next((t for x, t in FILES if re.search(x, f)), ['*'])
        add(few(r) if r is not None else ['*'], os.path.basename(f))
    return want, sorted(set(risk)), sorted(set(rel))
def tested():
    try: return json.load(open(TESTED, encoding='utf8'))
    except (OSError, ValueError): return {}
def remember(name):
    """this test passed on this commit (only when the mod's files are the commit's)"""
    try:
        if git('status', '--porcelain', '--', 'mod_test/dev/*.lua', 'mod_test/src', 'mod_test/*_test.py').strip(): return
        d = tested(); d[name] = git('rev-parse', 'HEAD').strip(); os.makedirs(os.path.dirname(TESTED), exist_ok=True); json.dump(d, open(TESTED, 'w', encoding='utf8'), indent=1)
    except (SystemExit, OSError): pass
def minutes():
    d = {}
    for p in glob.glob(os.path.join(os.path.dirname(TESTED), '*', 'report.md')):
        for l in open(p, encoding='utf8', errors='replace'):
            c = [x.strip() for x in l.split('|')]
            if len(c) == 6 and c[2] == 'passed' and re.match(r'[\d.]+$', c[4]): d.setdefault(c[1], []).append(float(c[4]))
    return {k: statistics.median(v) for k, v in d.items()}
def choose(what, known, since=None):
    """(tests in order, [lines that say why])"""
    since = since or last_release(); want, risk, rel = select(changes(since), known); why = ['changes since ' + since]
    if what == 'update' and risk:
        for t in CORE: want.setdefault(t, 'short regression')
        why.append('a shared part changed (%s): the short regression is added' % ', '.join(risk[:6]))
    elif risk: want.setdefault('multi', 'a shared part changed'); want.setdefault('undo2', 'a shared part changed'); why.append('a shared part changed (%s): two general tests now, the short regression before the update' % ', '.join(risk[:6]))
    else: why.append('no shared part changed: no regression run')
    done, cache = tested(), {}
    for t in list(want):
        c = done.get(t)
        if not c: continue
        if c not in cache:
            try: s, r, _ = select(changes(c), known); cache[c] = set(s) | (set(CORE) if r else set())
            except SystemExit: cache[c] = None
        if cache[c] is not None and t not in cache[c]: why.append('  %-11s already passed at %s, nothing of it changed since' % (t, c[:7])); del want[t]
    order = [t for t in known if t in want]; order.sort(key=lambda t: {'session': 0, 'menu': 1}.get(known[t]['needs'], 2))
    why += ['  %-11s %s' % (t, want[t]) for t in order]
    if what == 'update': order += ['build', 'release']; why.append('  the release archive, installed on both PCs')
    return order, why
