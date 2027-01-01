"""What is already gone in this game, without the game: pieces of path of which one is not here, an animal made to die twice, an animal that
is not out any more.      python gone_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []
def read(n): return open(os.path.join(HERE, 'dev', n), encoding='utf8').read().replace('\r\n', '\n')
def cut(s, a, b): i = s.index(a); return s[i:s.index(b, i) + len(b)]
def check(n, c, i=''): RES.append(bool(c)); print('%s %-78s %s' % ('PASS' if c else 'FAIL', n, '' if c else i), flush=True)
# pieces of path demolished by another player
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('''H, HERE, DONE = {}, { a = 11, b = 12 }, {}
pv = function(s) return s end L = function() end
chunkAt = function(v) if v == "far" then return 13, 0.8 end return HERE[v], HERE[v] and 0.01 end
volHier = function() return { CreateCompositeObject = function() return { Destroy = function() DONE[#DONE + 1] = "x" end } end,
  AddVolumeChunkToCompositeObject = function(_, _, id) DONE[#DONE + 1] = id end, EndVolumeModificationsBlock = function() end } end
NO, YIELDS, HD = 0, 0, {} coroutine = { yield = function() YIELDS = YIELDS + 1 end }
commitVol = function() if NO > 0 then NO = NO - 1 return false, "can=false" end return true, "" end''')
L.execute(cut(read('coop.lua'), 'HD.twice = function(fn)', '\nend\n'))
L.execute(cut(read('coop.lua'), 'H.DELCHUNK = function(a)', '\nend\n'))
def chunk(s): L.execute('DONE = {}'); r = L.eval('function(s) return H.DELCHUNK({ "DELCHUNK", s }) end')(s); return r, list(L.eval('DONE').values())
r = chunk('a;b'); check('pieces of path that are all here: demolished', r[0].startswith('OK|DELCHUNK|2') and r[1] == [11, 12, 'x'], r)
r = chunk('a;gone;b;far'); check('one is not here, one is another: the others are demolished all the same', r[0].startswith('OK|DELCHUNK|2') and r[1] == [11, 12, 'x'], r)
r = chunk('a;a'); check('the same piece named twice: once', r[1] == [11, 'x'], r)
r = chunk('gone'); check('none is here: nothing done, no zoo asked for', r == ('OK|DELCHUNK|0|already gone', []), r)
L.execute('NO = 1'); r = chunk('a'); check('the game refuses once: tried again half a second later', r[0].startswith('OK|DELCHUNK|1') and r[1] == [11, 'x', 11, 'x'] and L.eval('YIELDS') == 30, r)
L.execute('NO = 2'); r = chunk('a'); check('... twice: refused, with the reason', r[0] == 'REFUSED|DELCHUNK|1|can=false', r)
# the answer of another game to a change of path: a refusal is never left there (the real rule)
rule = next(l for l in read('coop.lua').split('\n') if 'a path the other game could not make' in l)
A = L.eval('function(x) local a, s = x, "s" local r local function uncovered(w) r = w end local k, HD = 1, { takeBack = function(_, x) return x.sKey ~= nil end, heal = uncovered, toldAt = function() end } %s return r end' % rule.strip())
def ans(*t): return A(L.table(*t))
check('a path, a hole or a demolition the other game refused, or that stopped there: the zoo is shared', all(ans(k, c, 'x') for k in ('REFUSED', 'ERROR') for c in ('PATH', 'DELCHUNK', 'DELVOL', 'OUTLINE')))
check('... not one that was made, nor one refused because the zoo is being sent', not ans('OK', 'PATH', 'nil') and not ans('REFUSED', 'PATH', 'synchronising') and not ans('REFUSED', 'PARTS', 'x'))
check('... nor one that its game can take back', not A(L.table_from({1: 'REFUSED', 2: 'PATH', 3: 'x', 'sKey': 'g1:1'})))
# an animal dead in the zoo of the host, that this game still counts among the living
D = lupa.LuaRuntime(unpack_returned_tuples=True); s = read('driftsync.lua')
D.execute('''KILLED, ASKED, LIVE = {}, 0, { g1 = 1, g2 = 2 } M = { tBad = {}, bAuto = true } MPZ = { sCoopPeer = "host", Coop = { H = {} }, log = function() end } L = function() end
guidOf = function(id) return "g" .. id end
A = { GetDeadAnimalGUIDsForUI = function() return {} end, EntityIDToAnimalGUID = function(_, id) return "g" .. id end, KillAnimal = function(_, id) KILLED[#KILLED + 1] = id end, RemoveAnimal = function() error("removed") end }
W = { animalsDataHelpers = { GetAllAnimalEntities = function() return LIVE end } } ask = function() ASKED = ASKED + 1 end''')
i = s.index('MPZ.Coop.H.DRIFTA = function'); g = s.rindex('local function guids', 0, i) if 'local function guids' in s[:i] else None
code = s[s.index('local function named(id)'):].split('\n')[0] + '\n' + cut(s, 'local function deadSet()', '\nend\n') + (cut(s[g:], 'local function guids', '\nend\n') if g is not None else '') + cut(s, 'local function sharing()', 'end\n') + cut(s, 'MPZ.Coop.H.DRIFTA = function', '\nend\n')
D.execute(code)
def drift(): return D.eval('function() return MPZ.Coop.H.DRIFTA({ "DRIFTA", "g1", "g2" }) end')()
for _ in range(6): drift()
k = list(D.eval('KILLED').values()); check('an animal this game does not count as dead: not made to die for ever', k and set(k) == {2} and len(k) <= 2, k); check('... and no zoo asked for', D.eval('ASKED') == 0)
# an animal that goes into storage: out of the list of one game some seconds before the other's (the real lines of both files)
def storing(host, live, stored, after):
    S = lupa.LuaRuntime(unpack_returned_tuples=True)
    S.execute('''NOW, GONE, WANT, ASKED = 100, {}, {}, 0 M = { tBad = { animals = 2 }, bAuto = true } L = function() end guidOf = function(id) return "g" .. id end
    api = { time = { GetTotalTimeUnscaled = function() return NOW end } }
    A = { GetDeadAnimalGUIDsForUI = function() return {} end, RemoveAnimal = function(_, id) GONE[#GONE + 1] = id end } ask = function() ASKED = ASKED + 1 end
    W = { animalsDataHelpers = { GetAllAnimalEntities = function() return LIVE end } }
    MPZ = { sCoopPeer = "host", Coop = { H = {} }, AnimalSync = {}, Twin = { Ask = function(h, m) for g in pairs(h) do if not m[g] then WANT[#WANT + 1] = g end end return 0 end } }''')
    S.execute('do local M = MPZ.AnimalSync ' + cut(read('animalsync.lua'), 'M.tStored = {}', 'M.JustStored = function(g)') + read('animalsync.lua').split('M.JustStored = function(g)')[1].split('\n')[0] + ' STORE = storing end')
    S.execute(code); S.globals().LIVE = S.table_from(live)
    if stored: S.globals().STORE(stored)
    S.execute('NOW = NOW + %d' % after); S.globals().HOST = host; S.execute('MPZ.Coop.H.DRIFTA({ "DRIFTA", HOST, "" })')
    return sorted(S.eval('GONE').values()), sorted(S.eval('WANT').values()), S.eval('ASKED'), S.eval('M.tBad.animals')
check('an animal just stored, still in the list of this game alone: not taken away', storing('g1', [1, 2], 'g2', 3) == ([], [], 0, 0), storing('g1', [1, 2], 'g2', 3))
check('... still in the list of the host alone: not made a second time', storing('g1,g2', [1], 'g2', 3) == ([], [], 0, 0), storing('g1,g2', [1], 'g2', 3))
check('... another one that is gone meanwhile goes here, one that is missing is made', storing('g1,g4', [1, 2, 3], 'g2', 3)[:2] == ([3], ['g4']), storing('g1,g4', [1, 2, 3], 'g2', 3))
check('... a minute later: looked at as any other', storing('g1', [1, 2], 'g2', 61)[0] == [2] and storing('g1,g2', [1], 'g2', 61)[1] == ['g2'])
# this game says no to the storage at first (the real function, driven frame by frame)
def later(yes_at, gone_at=None, told_at=None):
    S = lupa.LuaRuntime(unpack_returned_tuples=True); a = read('animalsync.lua')
    S.execute('''NOW, TRIES, CO, HERE1 = 100, 0, nil, true L = function() end guidOf = function(id) return "g" .. id end tApi = { animals = {} } bApply = false
    api = { time = { GetTotalTimeUnscaled = function() return NOW end }, task = { Spawn = function(f) CO = coroutine.create(f) return CO end, YieldFrame = function() return coroutine.yield() end } }
    W = { animalsDataHelpers = { GetAllAnimalEntities = function() return HERE1 and { 1 } or {} end } } MPZ = { nSess = 1 } M = {}''')
    S.execute(cut(a, 'M.tStored = {}', '\nM.NotLater = function') + a.split('\nM.NotLater = function')[1].split('\n')[0])
    S.globals().YES = yes_at; S.execute('M.StoreLater("g1", function() TRIES = TRIES + 1 return NOW >= YES end)')
    for t in range(100, 480):
        S.execute('NOW = %d' % t)
        if gone_at == t: S.execute('HERE1 = false')
        if told_at == t: S.execute('M.NotLater({ g1 = true })')
        S.execute('if coroutine.status(CO) ~= "dead" then assert(coroutine.resume(CO)) end')
    return S.eval('TRIES'), S.eval('coroutine.status(CO)'), S.eval('next(M.tLater) == nil'), S.eval('bApply'), S.eval('M.JustStored("g1")')
check('an animal this game cannot store yet: asked again until it can', later(130)[:4] == (6, 'dead', True, False), later(130))
check('... no longer than five minutes, not once it is gone, nor once the host has it back in its zoo', 55 <= later(9999)[0] <= 60 and later(9999)[1] == 'dead' and later(9999, gone_at=120)[:3] == (3, 'dead', True) and later(9999, told_at=130)[:3] == (5, 'dead', True), (later(9999), later(9999, gone_at=120), later(9999, told_at=130)))
check('... both ways of storing one are noted, the player\'s own and another\'s', read('animalsync.lua').count('"AttemptToSendToTradeCentre" then storing(') == 2)
# the host's list of animals is waited for behind a long queue: no zoo asked for meanwhile
Q = lupa.LuaRuntime(unpack_returned_tuples=True)
Q.execute('''NOW, SENT, ASKED = 100, {}, 0 L = function() end activity = function() return 1 end ask = function() ASKED = ASKED + 1 end
api = { time = { GetTotalTimeUnscaled = function() return NOW end } }
M = { nRecv = 0, nDiff = 0, tBad = {}, tSeenHost = {}, tSeenMine = {}, bAuto = true, tMine = { parts = "p", animals = "7/1", staff = "s", zones = "z" } }
MPZ = { Coop = { H = {}, N = { send = function(x) SENT[#SENT + 1] = x end } } }''')
Q.execute(cut(s, 'MPZ.Coop.H.DRIFT = function', '\nend\n'))
def cmp(t, parts='p'): Q.execute('NOW = %d' % t); Q.globals().P = parts; Q.execute('MPZ.Coop.H.DRIFT({ "DRIFT", P, "5/1", "s", "z", "-", "1" })'); return Q.eval('ASKED')
r = [cmp(100 + 10 * i) for i in range(6)]
check('two animals more here: the list of the host is asked for once, its zoo is not while the answer waits', r[-1] == 0 and list(Q.eval('SENT').values()) == ['DRIFTQ'], r)
check('... no answer after 90 s: the zoo is asked for', cmp(100 + 10 + 95) == 1)
Q.execute('M.nListAsked = nil'); check('... answered, still different: the zoo is asked for', cmp(210) == 2)
Q.execute('ASKED = 0 M.nListAsked = NOW'); r = [cmp(220 + i, 'other') for i in range(4)]; check('... another difference does not wait for the list', r[-1] >= 1, r)
# a guest that only asks (its window of the visitors does, every two seconds) is not a player who builds: the watch must still see a
# difference that lasts
c = read('coop.lua'); N = lupa.LuaRuntime(unpack_returned_tuples=True)
N.execute('tStats = { nSent = 0, nRecv = 0 } M = {} MPZ = { Coop = { tStats = tStats } }')
N.execute('function got(k) local a = { k } ' + cut(c, 'tStats.nRecv = tStats.nRecv + 1', 'coFrom, coA, coBat = k, a, nil') + ' end')
N.execute(cut(s, 'local function activity()', '\nend\n') + ' act = activity')
def act(k): x = N.eval('act()'); N.globals().got(k); return N.eval('act()') - x
check('a question of a guest is not an action, for the watch of the two zoos', act('GUESTQ') == 0 and act('DRIFTQ') == 0)
check('... what a guest builds is one', act('PARTS') == 1 and act('PATH') == 1 and act('UNDO') == 1)
# the emergency capture asked by another player
a = read('animalsync.lua'); b = cut(a, 'if sFn == "EmergencyCaptureAnimal" then', '\n  end\n')
E = lupa.LuaRuntime(unpack_returned_tuples=True)
E.execute('function cap(alive, out, boxed, bad) local sFn, sGuid, x = "EmergencyCaptureAnimal", "7", 1 local A = { IsAlive = function() if bad then error("x") end return alive end, IsEscaped = function() return out end, IsAnimalBoxed = function() return boxed end } ' + b + ' return "asked" end')
f = E.globals().cap
check('the capture of an animal that is out: asked', f(True, True, False) == 'asked')
check('... dead, back in its habitat, or in its box already: not asked, not refused', all(str(f(*x)).startswith('OK|') for x in ((False, True, False), (True, False, False), (True, True, True), (True, True, False, True))))
# an animal put in an exhibit that has all its places: an empty change, then the species of the exhibit (the real lines)
c = read('coop.lua'); V = lupa.LuaRuntime(unpack_returned_tuples=True); i = c.index('      if rec and not bRemote then\n        local nAt, sNot'); blk = c[i:c.index('\n      end\n', i) + 11]
V.execute('function empty(nSet, rec) MPZ, GOT = { nTicks = 100, tTasks = {} }, "nothing" local co local api = { task = { Spawn = function(f) co = coroutine.create(f) return co end, YieldFrame = function() coroutine.yield() end } } local bRemote, bStop, sWhy = false, false, "nothing known in it" local function L() end local function uncovered(s) GOT = s end\n' + blk + '\n if sWhy then uncovered(sWhy) end for _ = 1, 120 do MPZ.nTicks = MPZ.nTicks + 1 if MPZ.nTicks == nSet then MPZ.nExhibitSet = nSet end if co and coroutine.status(co) ~= "dead" then assert(coroutine.resume(co)) end end return GOT end')
f = V.globals().empty
check('an animal put in an exhibit that lacks no place: the zoo is not shared', f(103, True) == 'nothing', f(103, True))
check('... an empty change followed by nothing known: shared as before, a second and a half later', f(0, True) == 'nothing known in it' and f(103, None) == 'nothing known in it', (f(0, True), f(103, None)))
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
