"""Checks of the order in which coop.lua sends what names a part, without the game: waiting for the numbers, for the answer to a PLACE, for a blueprint;
two guests; answers that never come. Run: python queue_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute("""
NOW, SENT, LOSS = 0, {}, {}
api = { time = { GetTotalTimeUnscaled = function() return NOW end } }
MPZ = {}
local HD = { tBpName = setmetatable({}, { __mode = 'k' }), tBpNo = {} }
local function L(s) end
local tStats = { nSent = 0 }
local N = { send_to = function(k, s) SENT[#SENT + 1] = k .. ">" .. s return #s end }
local tIds = { [0] = {}, {}, {} }
local function idsOf(k) return tIds[k] end
PEERS = { 1 }
local function peers() return PEERS end
local tMapped, tQueue = {}, {}
local function theirId(k, id) id = tonumber(id) local t = tIds[k][id] return t or nil end
local tBpMineOf, tBpTheirsOf = {}, {}
local function bpq(t, k) k = k or 1 t[k] = t[k] or {} return t[k] end
""" + src[src.index('local tPend = {}\n'):src.index('MPZ.CoopFlush = flush\n')] + """
MPZ.CoopFlush = flush
uncovered = function(s) LOSS[#LOSS + 1] = s end
function send(s) out((s:gsub("{(%d+)}", "\\1%1\\2"):gsub("<(%d+)>", "\\3%1\\4"):gsub("~~", "\\29"):gsub("//", "\\30"))) end
function map(k, ...) for _, p in ipairs({ ... }) do tIds[k][p[1]] = p[2] end tMapped[k] = "map" flush(k) end
function answer(k, id, mine) if mine then tIds[k][id] = mine end answered(k, { id }) end
function late() NOW = NOW + 31 lateFlush() end
function blueprint(k, on) tBpMineOf[k] = on and { {} } or {} flush(k) end
function bpWaitT(...) HD.bpWait(...) end function bpNoneT(...) HD.bpNone(...) end function tQ(k) return bpq(tBpMineOf, k) end
function take() local r = table.concat(SENT, " ; ") SENT = {} return (r:gsub("\\29", "~~"):gsub("\\30", "//")) end
function fresh() PEERS = { 1 } tMapped[1] = "map" tQueue[1] = nil tPend[1] = nil tBpMineOf[1] = nil take() losses() end
function stale(k, id) return HD.stale(k, id) end function read(k, id) HD.numRead(k, id) end function theirs(k, id, n) HD.theirs(k, id, n) end function unmap() tMapped[1] = nil end function hold() return HD.bNumHold end
function losses() local n = #LOSS LOSS = {} return n end
""")
g = L.globals(); ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
g.send('PLACE|50|toilet|x'); g.send('MOVE|{3}|y'); g.send('SET|price'); a = g.take(); L.execute('map(1, {3, 903})'); b = g.take()
check('rien ne part avant les numeros', a == '', a); check('puis tout part dans l\'ordre, sauf ce qui attend une reponse', b == '1>PLACE|50|toilet|x ; 1>MOVE|903|y ; 1>SET|price', b)
g.send('MOVE|{50}|z'); g.send('SET|price of 50'); a = g.take(); g.answer(1, 50, 950); b = g.take()
check('piece posee puis deplacee avant la reponse : le deplacement attend, la suite aussi', a == '' and b == '1>MOVE|950|z ; 1>SET|price of 50' and g.losses() == 0, (a, b))
g.send('PLACE|51|a|x'); g.take(); g.send('DELETE|{51}~a'); g.answer(1, 51, None); check('pose refusee par l\'autre : la suite est perdue et dite', g.take() == '' and g.losses() == 1)
g.send('MOVE|{77}|x'); g.send('MOVE|{3}|w'); check('piece inconnue : perdue et dite, le reste continue', g.take() == '1>MOVE|903|w' and g.losses() == 1)
g.send('PLACE|52|a|x'); g.take(); g.send('MOVE|{52}|x'); g.send('MOVE|{3}|v'); a = g.take(); L.globals().late(); check('reponse qui ne vient jamais : 30 s puis le reste part', a == '' and g.take() == '1>MOVE|903|v' and g.losses() == 1, a)
g.send('PARTS|PLACE~~60~~a//MOVE~~<3>~~x//MOVE~~<88>~~x'); a = g.take(); check('plusieurs pieces : celle que l\'autre n\'a pas est laissee, et dite', a == '1>PARTS|PLACE~~60~~a//MOVE~~903~~x//MOVE~~0~~x' and g.losses() == 1, a)
g.send('MOVE|{60}|x'); a = g.take(); g.answer(1, 60, 960); check('... et la piece posee dans le lot est attendue aussi', a == '' and g.take() == '1>MOVE|960|x')
g.blueprint(1, True); g.send('MOVE|{61}|x'); a = g.take(); L.execute('map(1, {61, 961})'); g.blueprint(1, False); check('piece d\'un plan pas encore apparie : attend', a == '' and g.take() == '1>MOVE|961|x')
g.send('PLACE|62|a|<999>|settings'); check('reglage qui vise une piece inconnue : la piece part quand meme', g.take() == '1>PLACE|62|a|0|settings'); g.answer(1, 62, 962); g.losses()
L.execute('PEERS = { 1, 2 }'); g.send('MOVE|{3}|x'); a = g.take(); L.execute('map(2, {3, 703})'); check('un invite charge encore : l\'autre n\'attend pas', a == '1>MOVE|903|x' and g.take() == '2>MOVE|703|x', a)
g.send('PLACE|70|a|x'); g.take(); g.answer(1, 70, 970); g.send('MOVE|{70}|x'); a = g.take(); g.answer(2, 70, 770); check('chacun a son rythme', a == '1>MOVE|970|x' and g.take() == '2>MOVE|770|x' and g.losses() == 0, a)
# a blueprint one guest refused: nothing to wait for from that guest any more, whether its answer comes before or after this game lists the parts
L.execute('function bp(k, s) local t = { [80] = "x" } bpWaitT(k, t, s) end function no(k, s) bpNoneT(k, s) end')
L.execute('bp(1, "g:1") bp(1, "g:2") bp(2, "g:1")'); g.send('MOVE|{80}|x'); a = g.take(); L.execute('no(1, "g:1")'); b = g.take(); L.execute('no(1, "g:2")'); c = g.take(); n1 = g.losses()
check('deux plans, le premier refuse : l\'autre est encore attendu, puis rien ne reste bloque', 'MOVE' not in a and b == '' and L.eval('#tQ(1)') == 0 and L.eval('#tQ(2)') == 1 and n1 == 1, (a, b, c, n1))
g.send('SET|z'); check('... la suite part de nouveau vers celui qui a refuse', '1>SET|z' in g.take()); L.execute('no(2, "g:1")'); g.take(); g.losses()
L.execute('no(1, "g:9") bp(1, "g:9")'); check('... le refus arrive avant la liste des pieces : rien n\'est attendu', L.eval('#tQ(1)') == 0)
# a number used again after its part's placement was undone: what is heard of it meanwhile is about the old part
L.execute('fresh()'); g.send('PLACE|90|a|x'); g.answer(1, 90, 990); a = g.take(); s0 = g.stale(1, 90); g.send('PLACE|90|b|x'); b = g.take(); s1 = g.stale(1, 90); g.read(1, 90); s2 = g.stale(1, 90)
check('numero repris apres une annulation : l\'autre est prevenu, puis croit au nouveau', 'NUM' not in a and '1>OK|NUM|90' in b and (s0, s1, s2) == (False, True, False), (a, b, s0, s1, s2))
L.execute('fresh() unmap()'); g.send('PLACE|90|c|x'); check('... aussi quand son message est le premier a attendre', g.stale(1, 90) is True); L.execute('fresh()')
g.theirs(0, 95, 95); check('... l\'annulation de ce joueur-ci ne retient rien', not g.hold()); g.theirs(1, 96, 196); check('... le message d\'un autre, si, jusqu\'a la reponse', g.hold() is True)
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
