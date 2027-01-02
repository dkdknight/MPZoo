"""What another player built is made even when the cash of this game does not cover it (coop.lua, HD.pay and HD.paid), without the game.
  python purse_test.py"""
import os, sys, lupa.lua53 as lupa
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []
def check(n, c, i=''): RES.append(bool(c)); print('%s %-92s %s' % ('PASS' if c else 'FAIL', n, '' if c else str(i)[:300]), flush=True)
C = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
part = C[C.index('HD.paid = function()'):C.index('local function commit(clh')]; whole = C[C.index('local function commit(clh'):C.index('-- unrecorded hierarchy.')]
def game(cash, cost, only=True, who=1):
    L = lupa.LuaRuntime(unpack_returned_tuples=True)
    L.execute('''CASH, COST, ONLY, FROM, LOG, PEAK, tStats, HD, DONE, GONE = %r, %r, %s, %d, {}, 0, {}, {}, 0, 0
    M = { GetCash = function() return CASH end, SetCash = function(_, n) CASH = n if n > PEAK then PEAK = n end end }
    api = { world = { GetWorldAPIs = function() return { money = M } end }, undo = {} } MPZ = { Coop = { From = function() return FROM end } }
    L = function(s) LOG[#LOG + 1] = s end
    tUndoPrev = { IsOnlyTooExpensiveReason = function() return CASH < COST and ONLY end, CanCommitPreview = function() return ONLY and CASH >= COST end, GetCommitFailReasons = function() return { bTooExpensive = CASH < COST, bUnknown = CASH < COST, bObstructed = not ONLY } end }
    api.undo = tUndoPrev tUndoPrev.IsOperationComplete = function() return true end tUndoPrev.CancelPreview = function() GONE = GONE + 1 return 1 end tUndoPrev.Checkpoint = function() end
    acquire = function() end prevPreview = function() return 1, 2 end wait = function(f) assert(f()) end postOps = function() end
    prevCommit = function() assert(ONLY and CASH >= COST, "committed without the cash") CASH = CASH - COST DONE = DONE + 1 return 1 end
    ''' % (cash, cost, 'true' if only else 'false', who) + part + whole + ' COMMIT = function() return commit({ GetFullUndoChangeList = function() return 1 end }, nil, FN) end')
    return L
g = game(44134, 51000); r = g.eval('COMMIT()'); check('dix plantes que la caisse ne couvre pas : faites', r is True and g.eval('DONE') == 1, r)
check('... payees leur prix exact, la caisse passe sous zero', abs(g.eval('CASH') - (44134 - 51000)) < 0.01, g.eval('CASH'))
check('... rien ne reste prete, et c\'est dit dans le journal', g.eval('MPZ.nCashLent') is None and 'made all the same' in g.eval('LOG[1]'))
g = game(-3000, 900); check('une caisse deja sous zero : fait aussi, le compte est juste', g.eval('COMMIT()') is True and abs(g.eval('CASH') + 3900) < 0.01, g.eval('CASH'))
g = game(0.5, 3); check('une toute petite somme', g.eval('COMMIT()') is True and abs(g.eval('CASH') + 2.5) < 0.01, g.eval('CASH'))
g = game(10, 2.5e7); check('vingt-cinq millions', g.eval('COMMIT()') is True and abs(g.eval('CASH') - (10 - 2.5e7)) < 1, g.eval('CASH'))
g = game(100, 5000); g.execute('b = HD.pay(2, false)'); check('la somme pretee est celle qu\'il faut, a un millieme pres', 5000 <= g.eval('CASH') <= 5010, g.eval('CASH'))
g.execute('HD.paid()'); check('... rendue quand le changement est abandonne', abs(g.eval('CASH') - 100) < 0.01, g.eval('CASH'))
g = game(44134, 51000, only=False); check('un autre motif que l\'argent : refuse comme avant, la caisse intacte', g.eval('COMMIT()') is False and g.eval('CASH') == 44134 and g.eval('GONE') == 1 and g.eval('PEAK') == 0)
g = game(44134, 51000, who=0); check('ce que ce joueur demande lui-meme : refuse, comme le jeu', g.eval('COMMIT()') is False and g.eval('CASH') == 44134 and g.eval('PEAK') == 0)
g = game(90000, 51000); check('assez d\'argent : rien n\'est prete', g.eval('COMMIT()') is True and g.eval('CASH') == 39000 and g.eval('PEAK') == 0)
g = game(100, 5000); g.execute('FN = function() return false end'); check('abandonne en route : rien n\'est prete ni pris', g.eval('COMMIT()') is False and g.eval('CASH') == 100)
g = game(100, 5000); g.execute('tUndoPrev.CanCommitPreviewApprox = function() return CASH >= 2000 end r = HD.pay(2, false, nil, "CanCommitPreviewApprox") c1 = CASH r2 = HD.pay(2, false) c2 = CASH HD.paid()')
check('un batiment : la question d\'avant le sol, puis le prix entier, et tout est rendu', g.eval('r') is True and g.eval('r2') is True and 2000 <= g.eval('c1') < 2010 and 5000 <= g.eval('c2') <= 5010 and abs(g.eval('CASH') - 100) < 0.01, (g.eval('c1'), g.eval('c2'), g.eval('CASH')))
g = game(100, 5000); g.execute("""late = 0 tUndoPrev.CanCommitPreview = function() return late >= 3 and CASH >= COST end
local co = coroutine.create(function() r = HD.pay(2, false) end) while coroutine.status(co) ~= "dead" do assert(coroutine.resume(co)) late = late + 1 if late == 1 then SIMMED = CASH - MPZ.nCashLent end end HD.paid()""")
check('le jeu ne repond qu\'apres quelques images : attendu, la caisse annoncee reste la vraie, tout est rendu', g.eval('r') is True and g.eval('SIMMED') == 100 and g.eval('CASH') == 100, (g.eval('r'), g.eval('SIMMED'), g.eval('CASH')))
g = game(100, 5000); g.execute("""tUndoPrev.CanCommitPreview = function() return false end local co = coroutine.create(function() r = HD.pay(2, false) end) while coroutine.status(co) ~= "dead" do assert(coroutine.resume(co)) end""")
check('... jamais : refuse, la caisse intacte', g.eval('r') is False and g.eval('CASH') == 100 and g.eval('MPZ.nCashLent') is None)
n = C.count('= prevCommit(pt)') + C.count('= fCommit(pt)'); k = C.count('HD.paid()\n'); print('   %d commits, %d prets' % (n, C.count('b = HD.pay(pt, b')))
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
