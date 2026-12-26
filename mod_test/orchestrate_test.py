"""Checks of orchestrate.py without the games: small scripts stand for the tests, a fake pair of PCs for the games.
Run: python orchestrate_test.py"""
import os, shutil, sys, tempfile, threading, time
import orchestrate as O
TMP = tempfile.mkdtemp(prefix='mpzoo_orch_')
O.LOGS = TMP; O.STATE = os.path.join(TMP, 'state.json'); O.PAUSE = os.path.join(TMP, 'pause')
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)), flush=True)
def script(name, body): p = os.path.join(TMP, name + '.py'); open(p, 'w').write(body); return [p]
GOOD, BAD = "print('PASS x'); print('3 / 3 reussis')", "print('FAIL la piece manque'); print('2 / 3 reussis')"
class Fake(O.Games):
    """two PCs in memory: procs[pc] = {pid: name}"""
    def __init__(self, st, crash_in=()):
        super().__init__(st); self.procs = {1: {5: 'steam.exe'}, 2: {5: 'steam.exe'}}; self.next = 100; self.did = []
    def listing(self, pc): return '\n'.join('"%s","%d","x"' % (v, k) for k, v in self.procs[pc].items())
    def kill(self, pc, pid): self.did.append(('kill', pc, pid)); self.procs[pc].pop(pid, None)
    def ready(self):
        if self.foreign(): raise O.Refused('a game that was not started here is running')
    def start(self):
        self.close(); self.ready(); self.st['used'] = True; self.did.append('start')
        for pc in (1, 2): self.next += 1; self.procs[pc][self.next] = O.GAME
        self.adopt()
    def session(self, old=False): self.did.append('session')
    def shared(self): return True
    def keep_logs(self, folder, name): self.did.append('logs ' + name)
    def restore(self): self.did.append('restore'); self.st['release_installed'] = False
def state(steps, **k): st = O.new_state(['quick']); st['steps'] = steps; st.update(k); st['folder'] = os.path.join(TMP, 'run%d' % time.time_ns()); return st
T = O.T
tests = {'a': T(script('a', GOOD)), 'b': T(script('b', BAD)), 's1': T(script('s1', GOOD), 'session'), 's2': T(script('s2', GOOD), 'session', chain=True), 'm': T(script('m', GOOD), 'menu'),
         'slow': T(script('slow', "import time\ntime.sleep(60)\nprint('1 / 1 reussis')"), 'menu'), 'long': T(script('long', "import time\ntime.sleep(60)"), minutes=0.03),
         'none': T(script('none', "import sys\nsys.exit('PC1: no running session')")), 'zero': T(script('zero', "print('0 / 0 reussis')")), 'own': T(script('own', GOOD), 'own'),
         'die': T(script('die', "print('3 / 3 reussis')\nraise SystemExit(3)"))}

st = state(['a', 'b', 'none', 'zero', 'long', 'die']); g = Fake(st); r = O.go(st, g, tests); R = st['results']
check('un test complet passe', R['a']['ok'] and R['a']['detail'] == '3 / 3')
check('un echec est vu, la suite continue', not R['b']['ok'] and R['b']['fails'] == ['FAIL la piece manque'] and 'none' in R and r == 1, R)
check('un test sans resultat n\'est pas reussi', not R['none']['ok'] and 'no running session' in R['none']['detail'] and not R['zero']['ok'], R)
check('un test trop long est arrete', not R['long']['ok'] and R['long']['detail'] == 'took too long', R['long'])
check('un test qui finit en erreur n\'est pas reussi', not R['die']['ok'], R['die'])
check('sans jeu : les PC ne sont pas touches', g.did == [], g.did)
rep = open(os.path.join(st['folder'], 'report.md'), encoding='utf8').read()
check('rapport : resultats et echecs', '| a | passed |' in rep and '| b | **failed** |' in rep and '- FAIL la piece manque' in rep, rep)

st = state(['s1', 's2', 'm']); g = Fake(st); r = O.go(st, g, tests)
check('jeux : la partie est gardee pour le test qui suit, relancee pour un autre besoin', g.did.count('start') == 2 and g.did.count('session') == 1 and r == 0, g.did)
check('jeux : fermes a la fin, Steam laisse', all(list(p.values()) == ['steam.exe'] for p in g.procs.values()), g.procs)

st = state(['a', 'm', 's1']); g = Fake(st); g.procs[2][77] = O.GAME; r = O.go(st, g, tests)
check('quelqu\'un joue : refus, son jeu n\'est pas ferme', 77 in g.procs[2] and 'not started here' in st['status'] and st['results']['a']['ok'] and 'm' not in st['results'] and r == 1, (st['status'], g.procs))

class Crash(Fake):
    def adopt(self):
        super().adopt()
        if 'start' in self.did and not getattr(self, 'c', 0): self.c = 1
        elif getattr(self, 'c', 0) == 1: self.c = 2; self.procs[2][900] = O.CRASH
st = state(['m']); g = Crash(st); O.go(st, g, tests)
check('plantage du jeu : test en echec, journaux gardes, rapport ferme', not st['results']['m']['ok'] and 'crash on PC 2' in st['results']['m']['detail'] and 'logs m' in g.did and 900 not in g.procs[2], (st['results'], g.did))

st = state(['own']); g = Fake(st); O.go(st, g, tests)
check('essai de la release : l\'installation habituelle est remise', g.did.count('restore') == 1 and st['results']['own']['ok'], g.did)

st = state(['a', 'slow', 'm']); g = Fake(st)
threading.Timer(4, lambda: open(O.PAUSE, 'w').close()).start(); t = time.time(); O.go(st, g, tests)
check('pause : arret en quelques secondes, jeux fermes', st['status'] == 'paused' and time.time() - t < 12 and not any(O.GAME in p.values() for p in g.procs.values()), (st['status'], time.time() - t, g.procs))
check('pause : ce qui est fait est garde, le reste est a faire', list(st['results']) == ['a'], st['results'])
check('pause : la demande est effacee', not os.path.exists(O.PAUSE))
tests['slow'] = tests['m']; st2 = O.load(); g = Fake(st2); first = st2['results']['a']['minutes']; r = O.go(st2, g, tests)
check('reprise : va au bout sans refaire ce qui etait passe', r == 0 and st2['results']['a']['minutes'] == first and st2['status'] == 'finished', st2['results'])

st = state(['m'], idle=9999); g = Fake(st); threading.Timer(3, lambda: open(O.PAUSE, 'w').close()).start(); O.go(st, g, tests)
check('PC utilise : les jeux ne sont pas lances', 'start' not in g.did and st['status'] == 'paused', g.did)
st = state(['b', 'a'], stop_on_fail=True); O.go(st, Fake(st), tests); check('arret au premier echec', 'a' not in st['results'])
tests['c'] = T(script('c', GOOD), after='b'); st = state(['b', 'c']); r = O.go(st, Fake(st), tests); check('un test qui depend d\'un echec n\'est pas lance', 'c' not in st['results'] and r == 1)
check('liste : chaque suite ne nomme que des tests connus, chaque script existe', all(x in O.TESTS for s in O.SUITES.values() for x in s) and all(os.path.exists(os.path.join(O.HERE, t['cmd'][0])) for t in O.TESTS.values()))
shutil.rmtree(TMP, ignore_errors=True)
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
