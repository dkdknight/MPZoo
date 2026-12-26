"""Parts that only go on the ground (the entrance of a burrow), without the game: the real code of coop.lua that places and moves the parts of
another player, over a pretend game that refuses such a part unless it is set down with the call of the tool for the ground. Run: python ground_test.py"""
import os, sys
from lupa.lua53 import LuaRuntime
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__))); src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
def cut(a, b): i = src.index(a); return src[i:src.index(b, i)]
L = LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
LOG, PARTS, NEXT, HD, SHIFT, NTRY = {}, {}, 100, { theirs = function() end, tMyMove = {} }, 0, 0
local function L(s) LOG[#LOG + 1] = s end
local V = {} V.__index = V V.new = function(_, x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
V.GetX = function(v) return v.x end V.GetY = function(v) return v.y end V.GetZ = function(v) return v.z end
local Vector3, Quaternion, TransformQ = V, { FromFU = function(f, u) return { f = f, u = u } end }, { FromOrPos = function(q, p) return { q = q, p = p } end }
OPEN = nil
local prevPreview = function(cl) assert(not OPEN, "two previews") OPEN = cl NTRY = NTRY + 1 return 1, cl end
local prevCommit = function(cl) assert(OPEN == cl) OPEN = nil for _, o in ipairs(cl) do PARTS[o.id] = o end return 1 end
api = { undo = { IsOperationComplete = function() return true end, CancelPreview = function(cl) assert(OPEN == cl) OPEN = nil return 1 end, Checkpoint = function() end, Reason_Ground = 7,
    CanCommitPreview = function(cl) for _, o in ipairs(cl) do if o.sName == "burrow" and not o.bGround or o.sName == "never" then return false end end return true end,
    GetCommitFailReasons = function() return { NotOnTerrain = true } end },
  entity = { CreateRequestCompletionToken = function() return 1 end, HaveRequestsCompleted = function() return true end },
  world = { GetWorldAPIs = function() return { placement = { GetPartResourceName = function(_, id) return PARTS[id] and PARTS[id].sName end } } end } }
MPZ = { Coop = {} }
local ed = { TerrainActionType_None = 0, TerrainActionType_PathJoinPartFlatten = 3 }
local function prevSetTerAct() end
local function obj(sName, id) return { sName = sName, id = id, SetTransform = function(o, t) o.p, o.bGround = t.p, false end, SetScale = function() end, GetPosition = function(o) return o.p end, GetPlacementPartID = function(o) return o.id end,
  SetTransformForSurfacePlacement = function(o, p, n, q, b) assert(b == true) o.p, o.bGround = V:new(p.x, p.y + SHIFT, p.z), true end } end
local function newHier() local t = {} return { CreateNewPart = function(_, s) NEXT = NEXT + 1 return obj(s, NEXT) end, EditExistingPart = function(_, id) return obj(PARTS[id].sName, id) end,
  StartEditingPart_Scenery = function(_, o) t[#t + 1] = o return o end, SetCashPos = function() end, GetFullUndoChangeList = function() return t end, CreateAdditionalPostOpChangelists = function() return {} end } end
local function wait(f) while not f() do coroutine.yield() end end
local function acquire() end
local function partName() return true end
local PL, nFrom = { GetPartResourceName = function(_, id) return PARTS[id] and PARTS[id].sName end }, 1
local H = {}
''' + cut('local function setXform(obj, a, i, tCtx)', '-- unrecorded hierarchy.') + cut('-- the ground under a part: asked as', 'local nFrom = 1') + cut('H.PLACE = function(a)', '-- DELETE|id,id,...') + r'''
HANDLERS = H
-- (a refused part is set down again over some frames: the handlers wait, as in the game)
local function inGame(f, ...) local co, r = coroutine.create(f), nil local t = table.pack(...)
  repeat local ok ok, r = coroutine.resume(co, table.unpack(t, 1, t.n)) if not ok then error(r) end until coroutine.status(co) == "dead" return r end
INGAME = inGame
function run(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end NTRY = 0 local r = inGame(H[a[1]], a) assert(not OPEN, "a preview left open") return r end
''')
g = L.globals(); ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)), flush=True)
X = '|5.5|2.0|-9.0|0|0|1|0|1|0|1|T3'
r = g.run('PLACE|1|tree' + X); check('any part: placed at the first try', r.startswith('OK|PLACE|1|') and g.NTRY == 1, (r, g.NTRY))
r = g.run('PLACE|2|burrow' + X); check('a burrow: refused, then set down as the tool for the ground does it', r.startswith('OK|PLACE|2|') and g.NTRY == 2, (r, g.NTRY)); b = r.split('|')[3]
check('... the reason is in the log', any('NotOnTerrain' in s for s in g.LOG.values()), list(g.LOG.values()))
r = g.run('PLACE|3|tree' + X); check('... and the next part as before', r.startswith('OK|') and g.NTRY == 1 and L.eval('HD.bSurface') is False, r)
r = g.run('MOVE|' + b + X.replace('5.5', '7.5')); check('a burrow is moved too', r.startswith('OK|MOVE|') and L.eval('PARTS[%s].p.x' % b) == 7.5, r)
r = g.run('PARTS|' + '\x1e'.join(('PLACE|%d|%s' % (i, s) + X).replace('|', '\x1d') for i, s in ((5, 'tree'), (6, 'burrow')))); check('several parts at once', r.startswith('OK|PARTS|5:'), r)
k = L.eval('(function() local n = 0 for _ in pairs(PARTS) do n = n + 1 end return n end)()')
r = g.run('PLACE|7|never' + X); check('a part the game never takes: refused, tried twice, nothing placed', r.startswith('REFUSED|PLACE|7|') and g.NTRY == 2 and L.eval('(function() local n = 0 for _ in pairs(PARTS) do n = n + 1 end return n end)()') == k, (r, g.NTRY))
L.execute('SHIFT = 3'); r = g.run('PLACE|8|burrow' + X); check('one that would stand elsewhere: refused', r.startswith('REFUSED|PLACE|8|'), r)
r = g.run('MOVE|999' + X); check('a part that is not here: not tried again', 'missing' in r and g.NTRY == 0, r)
# what stands in its player's game stands here too: tried again without the collision checks, which come back whatever happens
L.execute(r'''
CFG = { SceneryObstruction = false, TerrainObstruction = false, CoasterObstruction = true, AnimalNavigationTerrainObstruction = false }
api.gamevolatileconfig = {} for s in pairs(CFG) do api.gamevolatileconfig["GetDisable" .. s] = function() return CFG[s] end api.gamevolatileconfig["SetDisable" .. s] = function(b) CFG[s] = b end end
CASH = 100 local W0 = api.world.GetWorldAPIs
api.world.GetWorldAPIs = function() local w = W0() w.money = { HasUnlimitedCash = function() return BSAND end, GetCash = function() return CASH end, SetCash = function(_, n) CASH = n end } return w end
local L = function(s) LOG[#LOG + 1] = s end
''' + cut('MPZ.nCashLoan = 0', 'HD.tBuild = {') + cut('HD.tBuild = {', '-- a refused action of another') + cut('HD.again = function', '-- Undo takes back') + r'''
function cfg() return tostring(CFG.SceneryObstruction) .. tostring(CFG.TerrainObstruction) .. tostring(CFG.CoasterObstruction) .. tostring(CFG.AnimalNavigationTerrainObstruction) .. math.floor(CASH) end
local fnCan = api.undo.CanCommitPreview
api.undo.CanCommitPreview = function(cl) for _, o in ipairs(cl) do if o.sName == "wedged" and not CFG.TerrainObstruction then return false end end return fnCan(cl) end
function run2(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end return INGAME(function() return HD.again(HANDLERS[a[1]], a, HANDLERS[a[1]](a)) end) end
SHIFT = 0
''')
SAME = 'falsefalsetruefalse100'
for sand in (False, True):
    g.BSAND = sand
    r = g.run2('PLACE|10|wedged' + X); check('a part the host finds obstructed is placed all the same' + (' (sandbox)' if sand else ''), r.startswith('OK|PLACE|10|'), r)
    check('... the options and the money are as before', g.cfg() == SAME, g.cfg())
r = g.run2('PLACE|11|never' + X); check('one it never takes: still refused, the options as before', r.startswith('REFUSED|PLACE|11|') and g.cfg() == SAME, (r, g.cfg()))
r = L.eval('HD.again(function() error("boom") end, { "PLACE", "12" }, "REFUSED|PLACE|12|1")'); check('an error on the way: the same', r == 'REFUSED|PLACE|12|1' and g.cfg() == SAME, (r, g.cfg()))
L.execute('api.gamevolatileconfig = nil'); r = L.eval('HD.again(function() return "OK|PLACE" end, { "PLACE", "13" }, "REFUSED|PLACE|13|1")'); check('a game without these options: no crash', r.startswith('REFUSED'), r)
# the net of an aviary follows its fence: no reason to load the zoo. One that changes by itself still is
L.execute('local L = function() end ' + cut('HD.fenceOdd = function', '-- Posts and panels that stay') + r'''
function net(nPanels, bNet) sUncovered = nil
  local function n(k) return function() local t = {} for i = 1, k do t[i] = { GetAllData = function() return {} end } end return t end end
  HD.fenceOdd({ GetAddedPanels = n(0), GetChangedNewRoofPillars = n(0), GetHabitatEntityIDsForChangedRoofs = n(bNet and 1 or 0), GetAddedControlPosts = n(0), GetChangedNewControlPosts = n(0), GetChangedPanels = n(nPanels), GetRemovedControlPosts = n(0), GetRemovedPanels = n(0) })
  return tostring(sUncovered) end''')
check('a net that follows its fence: nothing more to tell', g.net(2, True) == 'nil', g.net(2, True)); check('... one that changes by itself: the zoo is shared', g.net(0, True) == 'a net that changed', g.net(0, True))
print('%d / %d' % (ok, n)); sys.exit(0 if ok == n else 1)
