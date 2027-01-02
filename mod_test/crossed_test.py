"""What two players do at the same moment, without the game: the same parts demolished by both, then undone in any order; the parts of a ready-made
building told apart by their places; fences walked through from post to panel, a panel that lost a post included.   python crossed_test.py"""
import os, random, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []
def first(x): return x[0] if isinstance(x, tuple) else x   # (Took gives the names told, then all of them)
def read(n): return open(os.path.join(HERE, 'dev', n), encoding='utf8').read().replace('\r\n', '\n')
def cut(s, a, b): i = s.index(a); return s[i:s.index(b, i)]
def check(n, c, i=''): RES.append(bool(c)); print('%s %-84s %s' % ('PASS' if c else 'FAIL', n, '' if c else str(i)[:300]), flush=True)
C = read('coop.lua')

# --- the same parts demolished by several players
DEL = cut(C, 'HD.tGoneBy = {}', '-- BLUEPRINT|file')
class Game:
    def __init__(s, net, no, join=True):
        s.net, s.no, s.steps, s.undone, s.refused, s.key = net, no, [], [], 0, None
        s.L = lupa.LuaRuntime(unpack_returned_tuples=True); s.L.execute('MPZ = {}'); s.L.execute('USM = (function() ' + read('undosync.lua') + ' end)()')
        s.L.globals().py_commit = s.commit
        s.L.execute('''HD = { US = USM.New("%x"), groupOut = function() end, groupsEnd = function() end, stale = function() return false end, goneThere = function() end } H = {} L = function() end HERE = {} for i = 1, 12 do HERE[i] = "wall" end
          exists = function(id) return HERE[id] ~= nil end placementAPI = { GetPartResourceName = function(_, id) return HERE[id] end }
          commit = function(clh) return py_commit(table.concat(clh.t, ",")) end
          newHier = function() return { t = {}, CreateCompositeObject = function() return { GetOBB = function() end, Destroy = function() end } end, DestroyExistingPart = function(self, id) self.t[#self.t + 1] = id return id end,
            StartEditingParts_Scenery = function(_, t) return t end, AddPartsToCompositeObject = function() end } end''' % (no + 10))
        s.L.execute(DEL)
        if not join: s.L.execute('HD.US.Join = function() end')
        s.H = s.L.eval('function(ids, k) return H.DELETE({ "DELETE", ids, sKey = k }) end'); s.u = s.L.globals().HD.US; s.list = s.L.eval('function(...) return { ... } end')
    def here(s): return sorted(s.L.eval('HERE').keys())
    def commit(s, ids):   # (one step of the game)
        ids = [int(x) for x in ids.split(',')]
        for i in ids: s.L.eval('HERE')[i] = None
        s.u.Made(s.u, s.list(s.key)); s.u.Mark(s.u); s.steps.append(ids); s.undone = []; return True
    def step(s, what):
        a, b = (s.steps, s.undone) if what == 'UNDO' else (s.undone, s.steps)
        if not a: return None
        ids = a.pop(); b.append(ids)
        for i in ids:
            assert (i not in s.here()) == (what == 'UNDO'), 'the game would stop'
            s.L.eval('HERE')[i] = 'wall' if what == 'UNDO' else None
        return list((first(s.u.Took(s.u, what)) or s.list()).values())
    def demolish(s, ids):
        ids = [i for i in ids if i in s.here()]
        if not ids: return
        s.key = s.u.Key(s.u); k = s.key; s.commit(','.join(map(str, ids)))
        for i in ids: s.L.eval('HD.tGoneBy')[i] = k
        s.net.send(s, ('DEL', ','.join('%d~wall' % i for i in ids), k))
    def undoredo(s, what):
        t = s.step(what)
        if t: s.net.send(s, ('NUM', s.u.Text(s.u, s.list(*t))))
        s.settle(set())
    def settle(s, say):
        for _ in range(60):
            w = s.u.Next(s.u)
            if not w: break
            t = s.step(w)
            if t is None: s.refused += 1; break
            say |= set(t)
        x = s.u.Text(s.u, s.list(*sorted(say))) if say else None
        if x: s.net.send(s, ('NUM', x))
    def recv(s, frm, m):
        if m[0] == 'DEL':
            s.key = m[2]; s.u.Heard(s.u, m[2]); r = s.H(m[1], m[2])
            if not r.startswith('OK|'): s.refused += 1; return
            if s.no == 0: s.net.send(s, m, frm)
        else:
            ok, back = (lambda r: r if isinstance(r, tuple) else (r, None))(s.u.Told(s.u, m[1]))
            if not ok: s.refused += 1; return
            if s.no == 0: s.net.send(s, m, frm)
            s.settle(set(back.values()) if back else set())
class Net:
    def __init__(n, k, join=True): n.box = {}; n.g = [Game(n, i, join) for i in range(k)]
    def send(n, s, m, but=None):
        for o in (n.g[1:] if s.no == 0 else n.g[:1]):
            if o is not but: n.box.setdefault((s.no, o.no), []).append(m)
    def deliver(n, r):
        q = [k for k, v in n.box.items() if v]
        if q: a, b = r.choice(q); n.g[b].recv(n.g[a], n.box[(a, b)].pop(0))
        return bool(q)
    def end(n, r):
        for _ in range(3000):
            if not n.deliver(r): return True
        return False
def same(n): return all(g.here() == n.g[0].here() for g in n.g) and not any(g.refused for g in n.g)
R = random.Random(1)
n = Net(2); a, b = n.g; a.demolish([1, 2]); b.demolish([2, 3]); n.end(R); x = [g.here() for g in n.g]
check('deux joueurs demolissent en meme temps, une piece en commun : la meme chose partout, rien de refuse', same(n) and x[0] == list(range(4, 13)), (x, a.refused, b.refused))
n = Net(2); a, b = n.g; a.demolish([1]); b.demolish([1]); n.end(R); ok = same(n); a.undoredo('UNDO'); n.end(R)
check('la meme piece par les deux, puis Ctrl+Z du premier : elle revient chez les deux', ok and same(n) and 1 in a.here(), [g.here() for g in n.g])
b.undoredo('REDO'); n.end(R); check('... et Ctrl+Y de l\'autre la retire chez les deux', same(n) and 1 not in a.here(), [g.here() for g in n.g])
def random_games(k, count, join=True):
    bad = 0
    for seed in range(count):
        r = random.Random(seed); n = Net(k, join)
        for _ in range(14):
            g = r.choice(n.g); x = r.random()
            if x < .55: g.demolish(r.sample(range(1, 13), r.randint(1, 3)))
            elif x < .7: g.undoredo('UNDO')
            elif x < .76: g.undoredo('REDO')
            for _ in range(r.randint(0, 3)): n.deliver(r)
        bad += not (n.end(r) and same(n))
    return bad
b2, b3, b0 = random_games(2, 150), random_games(3, 100), random_games(2, 150, False)
check('150 parties a deux et 100 a trois, au hasard : les memes pieces a la fin (sans le lien entre les noms : %d differentes)' % b0, b2 == 0 and b3 == 0 and b0 > 0, (b2, b3, b0))
g = Net(2).g[0]; g.L.execute('HERE[5] = nil'); check('une piece jamais vue ici : refuse comme avant', g.H('5~wall', 'f:1').startswith('REFUSED|DELETE|5|missing')); g.L.execute('HERE[6] = "roof"')
check('... un autre objet sous ce numero : refuse aussi', 'is roof here' in g.H('6~wall', 'f:2') and 6 in g.here())

# --- a ready-made building
P = lupa.LuaRuntime(unpack_returned_tuples=True); P.execute('HD = {} ' + cut(C, '-- The new parts of a blueprint, each with its place', 'HD.tPartsFor = {}' if 'HD.tPartsFor = {}' in C else 'local tBpMineOf'))
pair = P.eval('function(a, b) local r, n = HD.pairPlaces(HD.placesOf(a), HD.placesOf(b)) table.sort(r, function(x, y) return x[1] < y[1] end) local t = {} for i, x in ipairs(r) do t[i] = x[1] .. ":" .. x[2] end return table.concat(t, " ") .. " / " .. n end')
check('plan : deux murs pareils, numerotes dans l\'autre sens, chacun avec le sien', pair('1~w~0~0~0,2~w~4~0~0', '8~w~4~0.3~0,9~w~0~0.3~0') == '1:9 2:8 / 0', pair('1~w~0~0~0,2~w~4~0~0', '8~w~4~0.3~0,9~w~0~0.3~0'))
check('... les groupes, sans place, par leur ordre', pair('1~G,2~w~4~0~0', '7~G,8~w~4~0~0') == '1:7 2:8 / 0')
check('... une piece de moins la-bas : les autres sont associees quand meme', pair('1~w~0~0~0,2~w~4~0~0', '8~w~4~0~0') == '2:8 / 1', pair('1~w~0~0~0,2~w~4~0~0', '8~w~4~0~0'))
check('... ailleurs dans l\'autre jeu : par leur ordre, comme avant', pair('1~w~0~0~0,2~w~4~0~0', '8~w~90~0~0,9~w~94~0~0') == '1:8 2:9 / 0')
check('... le meme nom avec d\'autres majuscules : la meme piece (issue 23)', pair('1~Plant_Fox~0~0~0,2~PL_Sign~4~0~0', '8~pl_sign~4~0~0,9~plant_fox~0~0~0') == '1:9 2:8 / 0')

# which way it faces: this game chose another front (a quarter turn) for the same file, the movement is the same
T = lupa.LuaRuntime(unpack_returned_tuples=True); T.execute('HD = {} L = function(s) SAID = s end f9 = function(x) return string.format("%.9g", x) end ' + cut(C, '  HD.rigid = function(a, i, bScaled)', '\nend\n') + cut(C, '-- the transform that gives a blueprint the movement D', '-- BLUEPRINT|file'))
turn = T.eval("""function(sMove, x, y, z) local a = { "BLUEPRINT", "f", x, y, z, "1", "0", "0", "0", "1", "0", "1", "1", sMove }
  local r = HD.bpAt(a, HD.bpMove(sMove), { p = { 5, 0, 0 }, F = { 0, 0, 1 }, U = { 0, 1, 0 } }) local t = {} for i = 3, 11 do t[#t + 1] = string.format("%g", tonumber(r[i])) end return table.concat(t, " ") end""")
Q = '100,2,50,1,0,0,0,1,0,1'   # (a quarter turn, then 100 2 50)
check('plan : le sens vient du mouvement, pas du devant choisi par ce jeu', turn(Q, 100, 2, 45) == '100 2 45 1 0 0 0 1 0', turn(Q, 100, 2, 45))
check('... un mouvement qui le mettrait ailleurs n\'est pas suivi', turn(Q, 300, 2, 45).startswith('300 2 45 1 0 0'), turn(Q, 300, 2, 45))
check('... ni un mouvement deforme', T.eval('HD.bpMove("0,0,0,2,0,0,0,1,0,1")') is None and T.eval('HD.bpMove("")') is None)

# --- fences
F = lupa.LuaRuntime(unpack_returned_tuples=True)
F.execute('''HD, N, CALLED = {}, 0, 0 L = function() end tVolPrev = {} hb = {}
local function obj(d) N = N + 1 d.nEntityID = N return { GetAllData = function() return d end, d = d } end
function post() return obj({ vPos = {} }) end
function panel(a, b, bGate) local p = obj({ vBasePosStart = {}, oStartControlPost = a, oEndControlPost = b, oAttachedProp = bGate and obj({ sPropName = "gate", vPos = {} }) or nil }) p.isPanel = true ALL[#ALL + 1] = p return p end
ALL = {}
hb.GetPanelsConnectedToControlPost = function(_, o) local r = {} for _, p in ipairs(ALL) do if p.d.oStartControlPost == o or p.d.oEndControlPost == o then r[#r + 1] = p end end return r end
hb.IsCommittedControlPost = function(_, o) return not o.bGone end hb.GetBoundaryObjectsForHabitat = function() return {} end
hb.GetAllConnectedBoundaryObjects = function() CALLED = CALLED + 1 return "game" end''')
F.execute(cut(C, 'HD.joined = function(o, add, tSeen)', 'HD.fencesNear = function'))
F.execute('''A, B, D, E = post(), post(), post(), post() P1, P2, P3 = panel(A, B, true), panel(B, D), panel(D, A) X = panel(E, nil)
function walk(o) local n, t = 0, {} HD.joined(o, function(x) if t[x] then return false end t[x] = true n = n + 1 return true end) return n end
function sel(o) local r = hb:GetAllConnectedBoundaryObjects(o) if r == "game" then return r end local n = 0 for _ in pairs(r.tPanels) do n = n + 1 end for _ in pairs(r.tControlPosts) do n = n + 1 end return n end''')
check('cloture : tout ce qui est joint, une seule fois, porte comprise', F.eval('walk(A)') == 7 and F.eval('walk(P2)') == 7, F.eval('walk(A)'))
check('... un panneau qui a perdu un poteau n\'arrete rien', F.eval('walk(X)') == 2 and F.eval('walk(E)') == 2, F.eval('walk(X)'))
check('outil : la fonction du jeu tant que chaque panneau a ses deux poteaux', F.eval('sel(A)') == 'game')
F.execute('CALLED = 0'); check('... jamais avec un panneau sans poteau (le jeu s\'arretait)', F.eval('sel(X)') == 2 and F.eval('CALLED') == 0)
F.execute('D.bGone = true'); check('... ni avec un poteau qui n\'existe plus', F.eval('sel(A)') == 6 and F.eval('CALLED') == 0, F.eval('sel(A)'))
check('coop.lua n\'appelle plus lui-meme cette fonction du jeu', C.count('GetAllConnectedBoundaryObjects(') == 0 and 'pcall(hb.GetAllConnectedBoundaryObjects' not in C)
# found by the review of 28/12/2026
import random
bad = 0
for _ in range(200):
    n = random.randint(2, 8); at = [random.randint(1, 3) for _ in range(n)]
    A = ['%d~wall~%d~0~0' % (10 + i, at[i] * 5) for i in range(n)]; B = ['%d~wall~%d.0004~0~0' % (90 + i, at[i] * 5) for i in range(n)]; random.shuffle(A); random.shuffle(B)
    r = dict(tuple(map(int, x.split(':'))) for x in pair(','.join(A), ','.join(B)).split('/')[0].replace(' ', ',').split(',') if ':' in x)
    bad += r != {10 + i: 90 + i for i in range(n)}
check('des pieces au meme endroit, tournees autrement : l\'ordre de leurs numeros decide', bad == 0, bad)
r = pair('5~wall~1~2~3', '8~wall~1'); check('une reponse incomplete ou absurde n\'arrete rien', '5:8' in r and '5:8' in pair('5~wall~1~2~3', '8~wall~nan~inf~1e99'), r)
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
