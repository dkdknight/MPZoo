"""The parts that differ between two zoos, put right one by one (mend.lua): two simulated games, no real one.
  python mend_test.py"""
import os, random, sys, lupa.lua53 as lupa
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []
def check(n, c, i=''): RES.append(bool(c)); print('%s %-92s %s' % ('PASS' if c else 'FAIL', n, '' if c else str(i)[:500]), flush=True)
MOCK = r'''
local nOff, sRole = ...
LOG, OUT, NOW, P, nNext, STOPPED = {}, {}, 100, {}, nOff, 0
local V = {} V.__index = V
function V:GetX() return self.x end function V:GetY() return self.y end function V:GetZ() return self.z end
local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
local function part(id) return P[id] or error("THE GAME STOPS: no part " .. tostring(id)) end
local PL = { GetPartResourceName = function(_, id) return P[id] and P[id].s end, GetPartPresentedResourceName = function(_, id) return part(id).s end, HasCommittedData = function(_, id) return not part(id).bPreview end }
W = { placement = PL, scenery_puppets = { PlacementIDToEntityID = function(_, id) return P[id] and id end }, facilities = { IsFacility = function(_, e) return part(e).s:find("^FAC") ~= nil end },
  scenery = { GetPartScaleData = function(_, id) return part(id).n and { nScale = part(id).n } or nil end },
  transform = { CalculateWorldPosition = function(_, e) local p = part(e) return vec(p.x, p.y, p.z) end,
    CalculateWorldTransform = function(_, e) local p = part(e) return { GetPos = function() return vec(p.x, p.y, p.z) end, GetOr = function() return { GetF = function() return vec(p.f or 0, 0, 1) end, GetU = function() return vec(0, 1, 0) end } end } end } }
api = { world = { GetWorldAPIs = function() return W end }, time = { GetTotalTimeUnscaled = function() return NOW end } }
SHARING, ASKED = false, {}
MPZ = { Drift = { nAsked = 0, Sharing = function() return SHARING end, Ask = function(x) if not SOON then MPZ.Drift.nAsked = MPZ.Drift.nAsked + 1 ASKED[#ASKED + 1] = x end end }, log = function(s) LOG[#LOG + 1] = s end, Link = { sRole = sRole }, PartSet = { FromCopy = function(p, id) p.sCol = part(id).col end } }
IDS, SENT, BUSY, FROM = {}, {}, false, 1
local H = {}
local function put(id, b, n) local t = {} for i = 0, 9 do t[i] = tonumber(b[n + i]) end local p = P[id] p.x, p.y, p.z, p.f, p.n, p.col = t[0], t[1], t[2], t[3], t[9], b[n + 10] and b[n + 10]:match("^c(.*)") or p.col end
function ADD(s, x, y, z, id) nNext = nNext + 1 id = id or nNext P[id] = { s = s, x = x, y = y, z = z } return id end
H.PARTS = function(a)
  if REFUSE then return "REFUSED|PARTS|" end
  local r = {}
  for sItem in (a[2] .. "\30"):gmatch("(.-)\30") do
    local b = {} for x in (sItem .. "\29"):gmatch("(.-)\29") do b[#b + 1] = x end
    if b[1] == "PLACE" then local id = ADD(b[3]) put(id, b, 4) P[id].grp = b[#b]:match("^T%d*G(.*)") IDS[id] = tonumber(b[2]) r[#r + 1] = b[2] .. ":" .. id
    elseif P[tonumber(b[2])] then put(tonumber(b[2]), b, 3) end
  end
  return "OK|PARTS|" .. table.concat(r, ",")
end
H.DELETE = function(a)
  for sId, sName in a[2]:gmatch("(%d+)~([^,]*)") do local id = tonumber(sId) if part(id).s:lower() ~= sName:lower() then return "REFUSED|DELETE" end end
  for sId in a[2]:gmatch("(%d+)~") do P[tonumber(sId)] = nil end
  return "OK|DELETE"
end
H.IDMAP = function(a) for m, t in a[2]:gmatch("(%d+):(%d+)") do IDS[tonumber(m)] = tonumber(t) end return "OK|IDMAP" end
local function send(_, s) OUT[#OUT + 1] = s return #s end
MPZ.Coop = { H = H, tInject = {}, N = { send = function(s) return send(1, s) end, send_to = send }, IdsOf = function() return IDS end, From = function() return FROM end, Exists = function(id) return P[id] ~= nil end,
  TheirId = function(_, id) return IDS[id] or nil end }
MPZ.Coop.Mend = { sent = function(id) return SENT[id] end, uncovered = function(x) SHARED = x end, hands = function() HANDS = (HANDS or 0) + 1 end, busy = function() return BUSY end, delete = H.DELETE, name = function(s) return not s:find("^BAD") end,
  text = function(p) return p.sCol and "|c" .. p.sCol .. "|" or "" end, group = function(_, id) return part(id).grp and "|TG" .. part(id).grp or "" end,
  tell = function(k, s) send(k, (s:gsub("\3(%d+)\4", function(i) return tostring(IDS[tonumber(i)] or 0) end))) end }
function RECV(s, k)
  if s:sub(1, 2) == "OK" then for x, y in s:gmatch("(%d+):(%d+)") do IDS[tonumber(x)] = tonumber(y) end return s end
  local a = {} for x in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = x end
  FROM = k
  local h = MPZ.Coop.H[a[1]] if not h then return "ERROR|unknown|" .. a[1] end
  local co = coroutine.create(h)
  while true do
    local ok, r = coroutine.resume(co, a)
    if not ok then LOG[#LOG + 1] = "ERROR " .. tostring(r) return "ERROR|" .. a[1] .. "|" .. tostring(r) end
    if coroutine.status(co) == "dead" then return r end
    if DURING then DURING() end
  end
end
function INJ() local x = table.remove(MPZ.Coop.tInject, 1) return x and x.s end
function TAKE() local t = OUT OUT = {} return table.concat(t, "\0") end
function ZOO() local r = {} for id, p in pairs(P) do r[#r + 1] = string.format("%s %.2f %.2f %.2f %s %s", p.s:lower(), p.x, p.y, p.z, tostring(p.col), tostring(p.grp)) end table.sort(r) return table.concat(r, "\n") end
function NUM() local r = {} for id in pairs(P) do r[#r + 1] = id .. ":" .. tostring(IDS[id] or 0) end return table.concat(r, " ") end
'''
SRC = open(os.path.join(HERE, 'dev', 'mend.lua'), encoding='utf8').read()
class Pair:
    def __init__(s):
        s.h, s.g = [lupa.LuaRuntime(unpack_returned_tuples=True, encoding='latin-1') for _ in 'hg']; s.log = []
        for L, off, role in ((s.h, 0, 'host'), (s.g, 5000, 'guest')): L.globals()['load'](MOCK)(off, role); L.execute(SRC)
    def both(s, name, x, y, z, **k):
        a, b = s.h.globals().ADD(name, x, y, z), s.g.globals().ADD(name, x + k.get('dx', 0), y + k.get('dy', 0), z)
        if k.get('num', True): s.h.execute('IDS[%d] = %d' % (a, b)); s.g.execute('IDS[%d] = %d' % (b, a))
        return a, b
    def pump(s, rounds=12):
        for _ in range(rounds):
            moved = False
            x = s.g.globals().INJ()
            if x: s.log.append('self ' + x); s.g.globals().RECV(x, 0); moved = True
            for me, other in ((s.g, s.h), (s.h, s.g)):
                for m in [q for q in me.globals().TAKE().split('\0') if q]:
                    s.log.append(('g>h ' if me is s.g else 'h>g ') + m); r = other.globals().RECV(m, 1); moved = True
                    if m[:2] != 'OK' and r[:2] == 'OK' and 'PARTS' in r: me.globals().RECV(r, 1)
                    elif r[:2] != 'OK': s.log.append('   -> ' + r)
            if not moved: break
    def mend(s): s.g.execute('NOW = NOW + 30 MPZ.Mend.Ask()'); s.h.execute('NOW = NOW + 30'); s.pump()
    def same(s): return s.h.globals().ZOO() == s.g.globals().ZOO()
    def numbers(s):
        a = dict(x.split(':') for x in s.h.globals().NUM().split()); b = dict(x.split(':') for x in s.g.globals().NUM().split())
        return all(b.get(v) == k for k, v in a.items()) and len(a) == len(b)
    def errs(s): return [l for L in (s.h, s.g) for l in L.eval('table.concat(LOG, "\\0")').split('\0') if 'ERROR' in l]
def zoo(p, n=400, seed=3):
    random.seed(seed); return [p.both(random.choice(['bench', 'lamp', 'rock', 'wall']), round(random.uniform(-300, 300), 3), 2, round(random.uniform(-300, 300), 3)) for _ in range(n)]

p = Pair(); z = zoo(p); p.mend(); check('deux zoos pareils : rien ne change', p.same() and not [x for x in p.log if 'MENDW' in x or 'PARTS' in x], p.log[:4]); size = sum(len(x) for x in p.log)
check('... et peu a dire', size < 6000, size)
p.h.execute('P[%d].col = "red" P[%d].grp = "7" P[%d].n = 1.5' % ((z[5][0],) * 3)); p.g.execute('P[%d] = nil' % z[5][1]); p.mend(); check('un objet qui manque chez l\'invite : fait, avec ses couleurs et son groupe', p.same() and p.numbers(), p.log[-4:]); check('... un seul est envoye', sum(x.count('PLACE\x1d') for x in p.log) == 1)
p.g.globals().ADD('bench', 10, 2, 10); p.mend(); check('un objet de trop chez l\'invite : retire', p.same() and p.numbers())
p.h.execute('P[%d].x = 288.5' % z[9][0]); p.mend(); check('un objet deplace chez l\'hote : deplace, pas refait', p.same() and p.numbers() and p.g.eval('P[%d].x' % z[9][1]) == 288.5, p.log[-4:])
p.g.execute('MPZ.Mend.nGone = 0'); a = p.g.globals().ADD('lamp', 20, 2, 20); p.g.execute('SENT[%d] = true' % a); p.mend(); check('un objet pose a l\'instant et pas encore recu par l\'hote : garde', p.g.eval('P[%d] ~= nil' % a) and p.g.eval('MPZ.Mend.nGone') == 0)
p.g.execute('P[%d], SENT = nil, {}' % a); a = p.g.globals().ADD('lamp', 20, 2, 20); p.g.execute('P[%d].bPreview = true' % a); p.mend(); check('un objet en main, pas pose : jamais touche', p.g.eval('P[%d] ~= nil' % a)); p.g.execute('P[%d] = nil' % a)
p.g.execute('BUSY = true'); n = len(p.log); p.mend(); check('quelque chose n\'est pas encore dit : la comparaison attend', not [x for x in p.log[n:] if 'MENDQ' in x], p.log[n:]); p.g.execute('BUSY = false NOW = NOW + 10 MPZ.Mend.Again()'); p.pump(); check('... et se fait ensuite', [x for x in p.log[n:] if 'MENDQ' in x])
# placed by the guest between its question and the answer
p.g.execute('P[%d] = nil' % z[20][1]); p.g.execute('NOW = NOW + 30 MPZ.Mend.Ask()'); p.g.globals().RECV(p.g.globals().INJ(), 0); a = p.g.globals().ADD('bench', p.g.eval('P[%d].x' % z[21][1]) + 1, 2, p.g.eval('P[%d].z' % z[21][1])); p.pump(); check('un objet pose pendant la reponse : garde', p.g.eval('P[%d] ~= nil' % a)); p.g.execute('P[%d] = nil' % a); check('... et ce qui manquait est fait', p.same() and p.numbers())
q = Pair(); z = zoo(q); q.h.execute('for k in pairs(IDS) do if k %% 9 == 0 then IDS[k] = nil end end' % ()); q.g.execute('for k in pairs(IDS) do if k % 7 == 0 then IDS[k] = false end end'); q.both('hut', 5, 0, 5); q.g.execute('P[%d] = nil' % z[0][1]); q.mend()
bad = q.g.eval('(function() local n = 0 for id, p in pairs(P) do if not IDS[id] then n = n + 1 end end return n end)()'); print('   sans numero ensuite chez l\'invite :', bad)
check('les numeros des cases comparees sont retrouves', bad < 57 and q.same(), bad)
# the guest moved a part without a number, and took one away
r = Pair(); z = zoo(r); a, b = z[3]; r.g.execute('IDS[%d] = false P[%d].x = P[%d].x + 9 MPZ.Mend.Want(%d, P[%d].s)' % ((b,) * 5)); r.h.execute('IDS[%d] = nil' % a); r.pump(); r.mend()
check('l\'invite deplace un objet sans numero : l\'hote le deplace aussi, un seul', r.same() and r.numbers() and r.h.eval('P[%d] ~= nil' % a), r.log[-6:])
b2 = r.g.globals().ADD('rock', 50, 2, 50); r.g.execute('IDS[%d] = false NOW = NOW + 30 MPZ.Mend.Want(%d, "rock")' % (b2, b2)); r.pump(); check('... ou le fait, s\'il ne l\'a pas', r.same() and r.numbers(), r.log[-6:])
a, b = z[8]; r.g.execute('local p = P[%d] P[%d] = nil IDS[%d] = nil NOW = NOW + 30 MPZ.Mend.Want(%d, p.s, { s = p.s, x = p.x, y = p.y, z = p.z })' % ((b,) * 4)); r.pump(); check('... et l\'enleve quand l\'invite l\'a enleve', r.same() and r.h.eval('P[%d] == nil' % a), r.log[-6:])
# an information board: made again with what it teaches; not one that holds a picture of the player's
BOARD = '''TAUGHT = {} W.scenery.IsAdvertPropData = function() return false end W.scenery.IsCustomTexturePropData = function(_, id) return part_(id).s == "board" end
W.scenery_customisables = { CustomTextureActive = function(_, id) return part_(id).bPic or false end }
W.education = { IsEducationSource = function(_, e) return part_(e).s == "board" end, GetEducationSourceData = function(_, e) return { sSpecies = part_(e).sp or "", nContentTypeIndex = 2, bContentTypeUnset = false } end,
  SetEducationSourceSpecies = function(_, e, x) TAUGHT[#TAUGHT + 1] = x .. "@" .. #OUT end, SetEducationSourceContentTypeIndex = function(_, e, n) TAUGHT[#TAUGHT + 1] = n end }'''.replace('part_(', 'P_(')
def boards(s):
    for L in (s.h, s.g): L.execute('P_ = function(id) return P[id] or error("THE GAME STOPS") end ' + BOARD)
s = Pair(); boards(s); z = zoo(s, 60); a = s.h.globals().ADD('board', 5, 2, 5); s.h.execute('P[%d].sp = "Boar"' % a); s.mend()
check('un panneau d\'information qui manque : fait, puis ce qu\'il enseigne est redit', s.same() and list(s.h.eval('TAUGHT').values()) == ['Boar@1', 2], (list(s.h.eval('TAUGHT').values()), s.log[-3:]))
s = Pair(); boards(s); z = zoo(s, 60); a = s.h.globals().ADD('board', 5, 2, 5); s.h.execute('P[%d].bPic = true' % a); s.mend()
check('... avec une image du joueur : dit impossible, comme avant', s.g.eval('MPZ.Mend.Failed()') and any('MENDX|a picture' in x for x in s.log), s.log[-3:])
s = Pair(); boards(s); z = zoo(s, 60); b = s.g.globals().ADD('board', 5, 2, 5); s.g.execute('P[%d].sp = "Lion" NOW = NOW + 30 MPZ.Mend.Want(%d, "board")' % (b, b)); s.pump()
check('... un panneau de l\'invite que l\'hote n\'a pas : fait, et ce qu\'il enseigne est dit', s.same() and len(list(s.g.eval('TAUGHT').values())) == 2, (list(s.g.eval('TAUGHT').values()), s.log[-4:]))
# the same part under other capitals in the two games (issue 23)
s = Pair(); z = zoo(s, 60); a, b = s.both('Plant_Foxglove_Small_01', 9, 2, 9); s.g.execute('P[%d].s = "plant_foxglove_small_01"' % b); s.mend()
check('un nom avec d\'autres majuscules : le meme objet, rien n\'est refait', s.same() and s.g.eval('P[%d] ~= nil' % b) and not [x for x in s.log if 'MENDW' in x or 'squares' in x or 'MENDL|7' in x or 'PARTS' in x] and s.g.eval('MPZ.Mend.nGone') == 0, s.log[-4:])
s.g.execute('P[%d] = nil' % z[4][1]); s.h.execute('P[%d].x = 11' % a); s.mend(); check('... avec une vraie difference a cote : elle seule est corrigee', s.same() and s.g.eval('MPZ.Mend.nGone') == 0 and s.g.eval('P[%d].x' % b) == 11, s.log[-4:])
s.g.execute('IDS[%d] = false NOW = NOW + 30 P[%d].x = 12 MPZ.Mend.Want(%d, "PLANT_Foxglove_Small_01")' % (b, b, b)); s.h.execute('IDS[%d] = nil' % a); s.pump(); check('... et ce que l\'invite en fait est dit a l\'hote', s.same() and s.numbers() and s.h.eval('P[%d].x' % a) == 12, s.log[-4:])
# what cannot be described
s = Pair(); z = zoo(s, 60); s.h.globals().ADD('FAC_Shop', 0, 0, 0); s.mend(); check('une boutique qui manque : dit impossible, le zoo sera demande', s.g.eval('MPZ.Mend.Failed()') and not s.same(), s.log[-3:]); s.g.execute('MPZ.Mend.Same()'); check('... oublie des que les zoos sont pareils', not s.g.eval('MPZ.Mend.Failed()'))
s = Pair(); z = zoo(s, 60); s.g.execute('REFUSE = true P[%d] = nil' % z[0][1])
for _ in range(3): s.mend()
check('ce que le jeu refuse trois fois : le zoo sera demande', s.g.eval('MPZ.Mend.Failed()'))
s = Pair(); zoo(s, 20)
for i in range(400): s.h.globals().ADD('bench', i % 40, 2, i // 40)
s.mend(); check('plus de 300 objets : le zoo entier va plus vite', s.g.eval('MPZ.Mend.Failed()'), s.g.eval('MPZ.Mend.State()'))
co = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read(); i = co.index('HD.partsSaid = '); L = lupa.LuaRuntime(unpack_returned_tuples=True); L.execute('NOW, OUT, HD = 0, {}, { tRefused = {} } api = { time = { GetTotalTimeUnscaled = function() return NOW end } } GONE = {} PL = { GetPartResourceName = function(_, id) return not GONE[id] and "bench" or nil end } IDS = { [7] = 107, [8] = 108, [9] = false } function idsOf() return IDS end function L() end function uncovered(s) OUT[#OUT + 1] = "ZOO" end MPZ = { Mend = { Force = function(k, t) OUT[#OUT + 1] = k .. ":" .. table.concat(t, ",") end } } ' + co[i:i + co[i:].index('\nend') + 4])  # (the two functions)
L.execute('HD.partsRefused(2, "M107,108,555") HD.partsRefused(2, "M555") NOW = 400 HD.partsRefused(2, "M107") HD.partsSaid(3) HD.partsSaid(2) NOW = 410 HD.partsRefused(2, "M107")'); r = L.eval('table.concat(OUT, " ")'); check('un objet repeint que l\'invite refuse : redit une fois, puis le zoo', r == '2:7,8 2:7 ZOO', r)
L.execute('OUT, HD.tRefused = {}, {} HD.partsRefused(2, "107") NOW = 412 HD.partsRefused(2, "107") NOW = 413 HD.partsRefused(2, "107")'); r = L.eval('table.concat(OUT, " ")'); check('... trois refus deja en route avant la reparation : redit, pas de zoo', r == '2:7 2:7 2:7', r)
L.execute('OUT = {} NOW = 480 HD.partsRefused(2, "107")'); r = L.eval('table.concat(OUT, " ")'); check('... une minute sans reponse : la reparation ne vient pas, le zoo', r == 'ZOO', r)
L.execute('OUT = {} HD.partsSaid(2) GONE[7] = true HD.partsRefused(2, "107")'); r = L.eval('table.concat(OUT, " ")'); check('... l\'objet a ete demoli entre-temps : rien', r == '', r)
s = Pair(); zoo(s, 20); r1 = s.g.globals().RECV('MEND|', 1); r2 = s.g.globals().RECV('MENDL|0,0|a|1,1,0,0,0', 1); r3 = s.h.globals().RECV('MENDL|0,0|a|1,1,0,0,0', 1); r4 = s.g.globals().RECV('MENDQ|', 1); r5 = s.h.globals().RECV('MENDX|x', 1); check('ordres venus du mauvais cote, ou sans question : refuses', all(x.startswith('REFUSED') for x in (r1, r2, r3, r4, r5)), (r1, r2, r3, r4, r5))
for t in ('MENDQ|x;1,2;99999999999999999999,1,1,1', 'MENDW|0,99,abc|7', 'MENDW||', 'MENDQ|'): s.h.globals().RECV(t, 1)
check('messages abimes : le jeu tient', not s.errs(), s.errs())
# many small accidents in a row, slightly other heights
w = Pair(); z = [w.both(random.choice(['bench', 'lamp']), round(random.uniform(-90, 90), 3), 2, round(random.uniform(-90, 90), 3), dy=random.choice([0, 0.4]), dx=random.choice([0, 0.04])) for _ in range(300)]; ok = True
for i in range(25):
    a, b = random.choice(z); k = random.randrange(3)
    if k == 0: w.g.execute('P[%d] = nil' % b)
    elif k == 1: w.g.globals().ADD('lamp', random.uniform(-90, 90), 2, random.uniform(-90, 90))
    else: w.h.execute('if P[%d] then P[%d].x = P[%d].x + 3 end' % (a, a, a))
    w.mend(); ok = ok and w.h.eval('(function() local n = 0 for _ in pairs(P) do n = n + 1 end return n end)()') == w.g.eval('(function() local n = 0 for _ in pairs(P) do n = n + 1 end return n end)()'); w.g.execute('MPZ.Mend.Same()')
check('25 accidents de suite, hauteurs un peu differentes : toujours autant d\'objets', ok and not w.errs(), w.errs()); print('  ', w.g.eval('MPZ.Mend.State()'))
check('... chacun avec le numero de l\'autre', w.numbers())
# which changes are seen whole when the parts are compared
C = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read(); K = lupa.LuaRuntime(unpack_returned_tuples=True); K.execute('HD = { US = { tKind = {}, tLoose = {} }, tPartMsg = { PLACE = true, PARTS = true, MOVE = true, DELETE = true } } ed = { TerrainActionType_None = 0 } ' + C[C.index('HD.partsOnly = function(s'):C.index("-- the answer to a PLACE or PARTS came")])
po = K.eval('HD.partsOnly'); X = '|'.join(['1'] * 10); Y = X.replace('|', '\x1d')
check('un objet pose, deplace, enleve : tout se voit en comparant', all(po(x) for x in ('PLACE|5|bench|' + X, 'PLACE|5|bench|' + X + '|T0', 'MOVE|\x015\x02|' + X, 'MOVE|\x015\x02|' + X + '|T0G7:1', 'DELETE|\x015\x02~a', 'PARTS|PLACE\x1d5\x1da\x1d' + Y + '\x1d\x1dt1:\x1eMOVE\x1d\x035\x04\x1d' + Y)))
check('sol aplani, couleur seule, chemin, manege, plan : non', not any(po(x) for x in ('PLACE|5|bench|' + X + '|T2', 'MOVE|\x015\x02|' + X + '||t1:', 'PATH|1', 'PARTS|RIDE\x1dx\x1dy\x1d0', 'BLUEPRINT|x', 'TERRAIN|1', 'PARTS|PLACE\x1d5\x1da\x1d' + Y + '\x1dT2G4N')))
K.execute('HD.kind("a:9", "PARTS|MOVE\\29\\0037\\4\\29" .. ("1\\29"):rep(10):sub(1, -2)) HD.kind("a:8", "MOVE|\\00142\\2|" .. ("1|"):rep(10):sub(1, -2)) HD.kind("a:1", "DELETE|5~x") HD.kind("a:2", "DELETE|5~x") HD.kind("a:2", "TERRAIN|1") HD.kind("a:2", "DELETE|5~x")'); f = K.eval('HD.kindsOf'); check('annulation refusee : zoo entier des qu\'un des changements n\'est pas d\'objets seuls', f('a:1~1') and not f('a:1~1,a:2~1') and not f('a:3~1') and not f(None) and not f('?~1'))
check('... et les objets deplaces sont retenus : la comparaison ne les verrait pas', list(f('a:9~1,a:8~3,a:1~1').values()) == [7, 42], f('a:9~1,a:8~3'))
# what the review of 28/12/2026 found
def num(L): return L.eval('(function() local n = 0 for _ in pairs(P) do n = n + 1 end return n end)()')
def asked(p, cmd=''): p.g.execute('NOW = NOW + 30 ' + cmd + ' MPZ.Mend.Ask()'); p.h.execute('NOW = NOW + 30'); p.g.globals().RECV(p.g.globals().INJ(), 0)
def place(p, name, x, z): a = p.h.globals().ADD(name, x, 2, z); r = p.g.globals().RECV('PARTS|' + '\x1d'.join(['PLACE', str(a), name, str(x), '2', str(z), '0', '0', '1', '0', '1', '0', '1']), 1); p.h.globals().RECV(r, 1); return a
s = Pair(); zoo(s, 60); s.g.globals().ADD('bench', 10, 2, 10); s.g.execute('SHARING = true'); s.mend(); check('le zoo de l\'invite va etre partage : rien ne lui est retire', num(s.g) == 61 and not [x for x in s.log if 'MENDQ' in x])
s = Pair(); zoo(s, 60); s.g.globals().ADD('bench', 10, 2, 10); asked(s); s.g.execute('SHARING = true'); s.pump(); check('... meme decide pendant la question', num(s.g) == 61)
s = Pair(); zoo(s, 60); asked(s)
for i in range(80): place(s, 'wall', i % 10, i // 10)
s.pump(); check('l\'hote construit 80 murs pendant la question : pas un en double', s.same() and s.numbers() and num(s.g) == 140, (num(s.h), num(s.g)))
for what, cmd in (('tourne', 'P[%d].f = 1'), ('leve de 5 m', 'P[%d].y = 7'), ('repeint', 'P[%d].col = "red"'), ('agrandi', 'P[%d].n = 2'), ('deplace de 30 cm', 'P[%d].x = 20.3'), ('emmene loin', 'P[%d].x = -200')):
    ok = []
    for me, no in ((0, 1), (1, 0)):
        s = Pair(); zoo(s, 60); ab = s.both('bench', 20, 2, 20, num=False); s.both('bench', 26, 2, 20, num=False); (s.h, s.g)[me].execute(cmd % ab[me])
        s.h.execute('MPZ.Mend.Force(1, { %d })' % ab[0]) if me == 0 else s.g.execute('MPZ.Mend.Want(%d, "bench")' % ab[1])
        s.pump(); v = [L.eval('P[%d] and table.concat({ P[%d].x, P[%d].y, tostring(P[%d].f), tostring(P[%d].n), tostring(P[%d].col) }, " ")' % ((i,) * 6)) for L, i in ((s.h, ab[0]), (s.g, ab[1]))]
        ok.append(v[0] and [float(x) if x.replace('.', '').replace('-', '').isdigit() else x for x in v[0].split()][:2] == [float(x) if x.replace('.', '').replace('-', '').isdigit() else x for x in v[1].split()][:2] and (what != 'repeint' or v[0].endswith('red') and v[1].endswith('red')) and (what not in ('tourne',) or (float(s.h.eval('P[%d].f' % ab[0])), float(s.g.eval('P[%d].f' % ab[1]))) == (1, 1)) and (what != 'agrandi' or (float(s.h.eval('P[%d].n' % ab[0])), float(s.g.eval('P[%d].n' % ab[1]))) == (2, 2)) and num(s.h) == num(s.g) == 62 or v)
    check('un objet sans numero %s, par l\'hote puis par l\'invite : refait en place chez l\'autre' % what, ok == [True, True], ok)
s = Pair(); zoo(s, 30)
for i in range(400): s.both('wall', i % 20, 2, i // 20, num=False)
s.h.execute('local t = {} for id, p in pairs(P) do if p.s == "wall" then p.x = p.x + 100 t[#t + 1] = id end end MPZ.Mend.Force(1, t)'); s.g.execute('SOON = true'); s.pump(); s.g.execute('MPZ.Mend.Same() MPZ.Mend.Again()'); n = s.g.eval('#ASKED'); s.g.execute('SOON = false MPZ.Mend.Again() MPZ.Mend.Again()')
check('trop d\'objets deplaces, autant de chaque cote : le zoo est demande, une fois, des que c\'est permis', n == 0 and s.g.eval('#ASKED') == 1, (n, s.g.eval('#ASKED')))
GONE = 'local p = P[%d] P[%d] = nil MPZ.Mend.Want(%d, p.s, { s = p.s, x = p.x, y = p.y, z = p.z })'
s = Pair(); zoo(s, 60); A = s.both('lamp', 20, 2, 20, num=False); B = s.both('lamp', 124, 2, 24, num=False); C2 = s.both('lamp', 20, 2, 60, num=False)
s.g.execute('NOW = NOW + 30 ' + GONE % ((A[1],) * 3)); s.g.globals().RECV(s.g.globals().INJ(), 0); s.g.execute('NOW = NOW + 1 ' + GONE % ((B[1],) * 3) + ' P[%d].x = P[%d].x + 9 MPZ.Mend.Want(%d, "lamp")' % ((C2[1],) * 3)); s.pump(); s.g.execute('NOW = NOW + 10 MPZ.Mend.Again()'); s.pump()
check('l\'invite enleve et deplace encore pendant la question : rien n\'est defait, l\'hote suit', s.same() and num(s.g) == 61 and s.g.eval('P[%d].x' % C2[1]) == 29, (num(s.h), num(s.g), s.log[-5:]))
s = Pair(); z = zoo(s, 60); s.g.execute('MPZ.Mend.Want(%d, P[%d].s) P[%d].x = P[%d].x + 5' % ((z[4][1],) * 4)); s.pump(); check('un objet qui a un numero, change sous un nom inconnu de l\'hote (annulation) : l\'hote suit', s.same() and s.numbers(), s.log[-4:])
s = Pair(); z = zoo(s, 60); a, b = s.both('FAC_Shop', 20, 2, 20, num=False); s.h.execute('P[%d].x = 40 MPZ.Mend.Force(1, { %d })' % (a, a)); s.pump(); check('une boutique deplacee : la meme, deplacee', s.g.eval('P[%d].x' % b) == 40 and s.same(), s.log[-3:])
s = Pair(); z = zoo(s, 60); a, b = s.both('FAC_Shop', 20, 2, 20, num=False); s.both('FAC_Shop', 30, 2, 20, num=False); s.h.execute('for _, p in pairs(P) do if p.s == "FAC_Shop" then p.x = p.x + 40 end end'); s.mend(); check('deux boutiques qu\'on ne peut distinguer : aucune demolie, le zoo sera demande', num(s.g) == 62 and s.g.eval('MPZ.Mend.Failed()'), (num(s.g), s.log[-3:]))
s = Pair(); zoo(s, 20); s.h.execute('for i = 0, 89 do local id = ADD("wall", i % 10, 2, i // 10) P[id].grp = "7" end'); s.mend(); check('un batiment de 90 murs : un seul message, un seul groupe', s.same() and len([x for x in s.log if x.startswith('h>g PARTS')]) == 1)
s = Pair(); z = zoo(s, 60); s.g.execute('P[%d] = nil' % z[0][1]); asked(s); s.h.globals().RECV(s.g.globals().TAKE(), 1); old = s.h.globals().TAKE(); y = s.g.globals().ADD('bench', s.h.eval('P[%d].x' % z[0][0]) + 2, 2, s.h.eval('P[%d].z' % z[0][0])); asked(s); r = s.g.globals().RECV(old, 1); check('une vieille reponse n\'est pas comparee', 'REFUSED' in r and s.g.eval('P[%d] ~= nil' % y), r)
s = Pair(); zoo(s, 30); s.g.globals().ADD('BAD_Track', 1, 2, 1); s.mend(); check('un morceau de manege n\'est jamais touche', num(s.g) == 31 and not s.g.eval('MPZ.Mend.sFail'))
s = Pair(); z = zoo(s, 60); s.g.execute('P[%d] = nil' % z[0][1]); s.h.execute('HANDS = 0'); s.mend(); check('l\'hote pose ce qu\'il tient avant de repondre, les deux fois', s.h.eval('HANDS') == 2, s.h.eval('HANDS'))
s = Pair(); zoo(s, 60); b = s.g.globals().ADD('FAC_Shop', 5, 2, 5); s.g.execute('MPZ.Mend.Want(%d, "FAC_Shop")' % b); s.pump(); check('une boutique de l\'invite que l\'hote n\'a pas : gardee, son zoo est partage comme avant', num(s.g) == 61 and s.g.eval('SHARED ~= nil'))
# an undo of what the comparison had put right (coop.lua: HD.mendAll, HD.took), with the steps of undosync.lua
for role in ('host', 'guest'):
    U = lupa.LuaRuntime(unpack_returned_tuples=True); U.execute('MPZ = { sCoopPeer = %s, Mend = { Force = function(k, t) SAID = (SAID or "") .. "F" .. k .. ":" .. table.concat(t, ",") .. " " end, Want = function(id, s, at) SAID = (SAID or "") .. "W" .. id .. (at and "@" .. at.x or "") .. " " end } } P = { [5] = "lamp", [6] = "lamp" } PL = { GetPartResourceName = function(_, id) return P[id] end } HD, tStartParts = {}, { { id = 6, s = "lamp", x = 33 } } peers = function() return { 1, 2 } end' % ('nil' if role == 'host' else '"host"'))
    U.execute(open(os.path.join(HERE, 'dev', 'undosync.lua'), encoding='utf8').read().replace('return M', '')); U.execute('HD.US = MPZ.UndoSync.New("g") ' + C[C.index('HD.mendAll = function(id, sName, bGone)'):C.index('HD.uncovered = function') if C.index('HD.uncovered = function') > C.index('HD.mendAll = function(id, sName, bGone)') else C.index('  return t\nend\n', C.index('HD.took = function(sWhat, tDone)')) + len('  return t\nend\n')])
    U.execute('function DO(id, bGone) HD.tMended = {} HD.mendAll(id, "lamp", bGone) local k = HD.US:Key() HD.US.tMend[k] = HD.tMended HD.US:Quiet(k) HD.US:Made({ k }) HD.US:Mark() SAID = "" end DO(5)')
    U.execute('HD.took("UNDO")'); a = U.eval('SAID'); U.execute('P[6] = nil DO(6, true) P[6] = "lamp" HD.took("UNDO")'); b = U.eval('SAID'); U.execute('SAID = "" P[6] = nil HD.took("REDO")'); d = U.eval('SAID')
    want = ('F1:5 F2:5 ', 'F1:6 F2:6 ', 'F1: F2: ') if role == 'host' else ('W5 ', 'W6 ', 'W6@33 '); check('annuler puis refaire ce qui avait ete repare (%s) : dit aux autres' % role, (a, b, d) == want, (a, b, d))
# parts to place, refused once because somebody was passing there (the real H.PLACE and H.PARTS around the placing itself)
C = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read().replace('\r\n', '\n'); i = C.index('HD.placeTwice = function'); j = C.index('H.PARTS = function(a)')
def twice(sAsk, *tAns):
    U = lupa.LuaRuntime(); U.execute('MPZ, HD, H, N, ANS = {}, {}, {}, 0, {} function L() end ' + C[i:C.index('-- the ground under a ride', i)] + C[j:C.index('-- guest k refused', j)] + ' local function f() N = N + 1 return ANS[N] end HD.place = f HD.parts = f')
    U.execute('H.PLACE = function(a) return HD.placeTwice(HD.place, a) end')
    for n, x in enumerate(tAns): U.globals().ANS[n + 1] = x
    U.globals().ASK = sAsk; U.execute('C = coroutine.create(function() R = H[ASK:match("^%u+")]({ "", ASK:match("|(.*)") }) end) F = 0 while coroutine.status(C) ~= "dead" do assert(coroutine.resume(C)) F = F + 1 end'); return U.eval('R'), U.eval('N'), U.eval('F')
r = [twice('PLACE|7', 'REFUSED|PLACE|7|55', 'OK|PLACE|7|56'), twice('PARTS|PLACE\x1d7', 'REFUSED|PARTS|7:55,8:56', 'OK|PARTS|7:57,8:58'), twice('PLACE|7', 'OK|PLACE|7|55'), twice('PLACE|7', 'REFUSED|PLACE|7|unknown part'),
     twice('PARTS|PLACE\x1d7\x1eMOVE\x1d3', 'REFUSED|PARTS|7:55'), twice('PARTS|RIDE\x1dx', 'REFUSED|PARTS|a ride of the selection|7:55')]
check('un objet refuse a la pose : essaye une seconde fois ; pas ceux a deplacer, ni un manege', [(x[0][:2], x[1]) for x in r] == [('OK', 2), ('OK', 2), ('OK', 1), ('RE', 1), ('RE', 1), ('RE', 1)] and r[0][2] == 31, r)
def fence2(*tAns, hub=0):
    line = next(l for l in C.split('\n') if l.startswith('H.BARRIER = ')); U = lupa.LuaRuntime()
    U.execute('MPZ, HD, H, N, ANS = {}, {}, {}, 0, {} function L() end ' + C[i_:C.index('-- the ground under a ride', i_)] + ' local function applyBarrier(a, b) assert(b == false and a[2] == "x") N = N + 1 return ANS[N] end ' + line)
    for n, x in enumerate(tAns): U.globals().ANS[n + 1] = x
    U.execute('C = coroutine.create(function() R = H.BARRIER({ "BARRIER", "x" }) end) F = 0 while coroutine.status(C) ~= "dead" do MPZ.bFrozen = F > 9 and F < %d assert(coroutine.resume(C)) F = F + 1 end' % hub); return U.eval('R'), U.eval('N'), U.eval('F')
i_ = C.index('HD.placeTwice = function'); r = [fence2('REFUSED|BARRIER|nil {bObstructed=true}', 'OK|BARRIER|posts=2'), fence2('REFUSED|BARRIER|false x', 'REFUSED|BARRIER|false y'), fence2('OK|BARRIER|posts=2')]
check('une cloture refusee : essayee une seconde fois, puis dite refusee', r == [('OK|BARRIER|posts=2', 2, 31), ('REFUSED|BARRIER|false y', 2, 31), ('OK|BARRIER|posts=2', 1, 1)], r)
r = fence2('REFUSED|BARRIER|x', 'OK|BARRIER|y', hub=200); check('... le joueur est dans le hub : le second essai attend son retour', r[:2] == ('OK|BARRIER|y', 2) and r[2] >= 200, r)
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
