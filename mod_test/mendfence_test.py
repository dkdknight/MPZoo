"""Offline test of fence panels that have lost a post (coop.lua: HD.brokenFences, HD.mend, MendFirst): the host makes them again with a post at each end, tells the
guests, and does it before the zoo is saved for a guest. The zoo here is a stand-in for the game that knows posts, panels and gates.   python mendfence_test.py"""
import os, sys
try: from lupa.lua53 import LuaRuntime
except ImportError: from lupa import LuaRuntime
HERE = os.path.dirname(os.path.abspath(__file__)); src = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read()
def cut(a, b): i = src.index(a); return src[i:src.index(b, i)]
PRE = r'''
local V, type0 = {}, type
local mt = { __index = V, __name = "vector3" }
local function N(x, y, z) return setmetatable({ x = x, y = y, z = z }, mt) end
mt.__sub = function(a, b) return N(a.x - b.x, a.y - b.y, a.z - b.z) end mt.__add = function(a, b) return N(a.x + b.x, a.y + b.y, a.z + b.z) end mt.__div = function(a, n) return N(a.x / n, a.y / n, a.z / n) end
mt.__mul = function(a, n) if type0(a) == "number" then a, n = n, a end return N(a.x * n, a.y * n, a.z * n) end V.Normalised = function(v) return v / math.max(v:Length(), 1e-9) end
V.new = function(_, x, y, z) return N(x, y, z) end V.GetX = function(v) return v.x end V.GetY = function(v) return v.y end V.GetZ = function(v) return v.z end
V.PlusY = function(v, n) return N(v.x, v.y + n, v.z) end V.Length = function(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
local Vector3, type = V, function(x) if getmetatable(x) == mt then return "vector3" end return type0(x) end
require = function(s) if s == "Vector3" then return V end error("no module") end
NOW, SENT, LOG, BAD, ALL, NEXT, ERR = 0, {}, {}, {}, {}, ID0, {}
local function L(s) LOG[#LOG + 1] = s end
local function obj(d) local o = { d = d or {} } o.FillData = function(o, t) for k, v in pairs(t) do o.d[k] = v end end
  o.GetAllData = function(o) local t = {} for k, v in pairs(o.d) do t[k] = v end return t end return o end
local hb0 = {}
local function on(o) return o ~= nil and o.d.nEntityID ~= nil and ALL[o.d.nEntityID] == o end
hb0.CreateNewControlPost = function() return obj() end hb0.CreateNewPanel = function() return obj() end hb0.CreateNewAttachableProp = function(_, t) return obj(t) end
hb0.IsCommittedControlPost = function(_, o) return on(o) end hb0.IsCommittedPanel = function(_, o) return on(o) end
hb0.GetBoundaryObjectFromEntity = function(_, e) local o = ALL[e] if not o then return false end if o.d.vBasePosStart then return true, o end if o.d.sPropName then return true, nil, nil, o end return true, nil, o end
hb0.GetPanelsConnectedToControlPost = function(_, p) local r = {} for _, o in pairs(ALL) do if o.d.vBasePosStart and (o.d.oStartControlPost == p or o.d.oEndControlPost == p) then r[#r + 1] = o end end table.sort(r, function(a, b) return a.d.nEntityID < b.d.nEntityID end) return r end
hb0.GetPanelForAttachableProp = function(_, g) for _, o in pairs(ALL) do if o.d.oAttachedProp == g then return o end end end
hb0.GetBoundaryObjectsForHabitat = function() return {} end hb0.IsLakesInLimboEnabled = function() return false end hb0.AddCashDeltaOperation = function() end hb0.GetRoof = function() end hb0.GetRoofHabitat = function() end
hb0.DeleteAttachableProp = function(_, g, e) local p = hb0:GetPanelForAttachableProp(g) local n = obj(p:GetAllData()) n.d.oAttachedProp = nil n.d.nEntityID = nil e.oHabitatBoundaryChangeList:ChangePanel(p, n) e.oHabitatBoundaryChangeList:RemoveAttachableProp(g) end
local spa = { Flag_HabitatBoundary = 1, CylinderQuery = function(_, a, b, r) local t = {} for e, o in pairs(ALL) do
  local function near(p) return (p.x - a.x) ^ 2 + (p.z - a.z) ^ 2 < r * r end
  local d = o.d if d.vPos and near(d.vPos) or d.vBasePosStart and (near(d.vBasePosStart) or near(d.vBasePosEnd)) then t[#t + 1] = e end end table.sort(t) return t end }
local function newBcl()
  local b = { aP = {}, aQ = {}, aG = {}, rP = {}, rQ = {}, rG = {}, cP = {}, cQ = {} }
  local function add(k) return function(b, o) if o == nil then error("nil in " .. k) end for _, x in ipairs(b[k]) do if x == o then return end end b[k][#b[k] + 1] = o end end
  b.AddControlPost, b.AddPanel, b.AddAttachableProp, b.RemoveControlPost, b.RemovePanel, b.RemoveAttachableProp = add("aP"), add("aQ"), add("aG"), add("rP"), add("rQ"), add("rG")
  b.ChangeControlPost = function(b, o, n) b.cP[o] = n end b.ChangePanel = function(b, o, n) b.cQ[o] = n end
  for g, k in pairs({ GetAddedControlPosts = "aP", GetAddedPanels = "aQ", GetAddedAttachableProps = "aG", GetRemovedControlPosts = "rP", GetRemovedPanels = "rQ", GetRemovedAttachableProps = "rG", GetChangedNewControlPosts = "cP", GetChangedPanels = "cQ" }) do b[g] = function(b) return b[k] end end
  b.HasChanges = function(b) return #b.aP + #b.aQ + #b.aG + #b.rP + #b.rQ + #b.rG > 0 or next(b.cP) ~= nil or next(b.cQ) ~= nil end
  b.IsLakesInLimboEnabled = function() return true end b.SetLakesInLimboEnabled = function() end b.RefreshAdjacentPosts = function() end
  return b
end
local function bad(s) BAD[#BAD + 1] = s end
local function whole(sWho)
  local tAt = {}
  for e, o in pairs(ALL) do
    if o.d.vBasePosStart then
      if not on(o.d.oStartControlPost) or not on(o.d.oEndControlPost) then bad(sWho .. ": a panel without a post " .. e) else
        if (o.d.oStartControlPost.d.vPos - o.d.vBasePosStart):Length() > 0.05 or (o.d.oEndControlPost.d.vPos - o.d.vBasePosEnd):Length() > 0.05 then bad(sWho .. ": a panel away from its post " .. e) end end
      if o.d.oAttachedProp and not on(o.d.oAttachedProp) then bad(sWho .. ": a panel with a gate that is gone") end
    elseif o.d.sPropName and not hb0:GetPanelForAttachableProp(o) then bad(sWho .. ": a gate without a panel") end
  end
end
function commitNow(b, sWho)
  for _, k in ipairs({ "rP", "rQ", "rG" }) do for _, o in ipairs(b[k]) do if not on(o) then bad(sWho .. ": taken away twice") end if o.d.nEntityID then ALL[o.d.nEntityID] = nil end end end
  for o, n in pairs(b.cP) do if not on(o) then bad(sWho .. ": a post changed that is gone") end local id = o.d.nEntityID o.d = n:GetAllData() o.d.nEntityID = id end
  for o, n in pairs(b.cQ) do if not on(o) then bad(sWho .. ": a panel changed that is gone") end local id = o.d.nEntityID o.d = n:GetAllData() o.d.nEntityID = id end
  for _, k in ipairs({ "aP", "aG", "aQ" }) do for _, o in ipairs(b[k]) do NEXT = NEXT + 1 o.d.nEntityID = NEXT ALL[NEXT] = o end end
  whole(sWho)
end
local HIER
local function newHier() local b, tOpen = newBcl(), 0 local h = {} HIER = b
  for _, k in ipairs({ "SetBoundaryEditPreviewModeModifyVolumes", "SetPerformTerrainModificationsModifyVolumes" }) do h[k] = function() end end
  h.GetTerrainEditOperation = function() return {} end h.GetHabitatBoundaryChangeList = function() return b end h.GetFullUndoChangeList = function() return b end
  h.BeginVolumeModificationsBlock = function() OPEN = (OPEN or 0) + 1 end h.EndVolumeModificationsBlock = function() OPEN = OPEN - 1 end return h end
local prevCreate, prevPreview, prevCommit = newHier, function(b) return 1, b end, function(b) commitNow(b, "applied") return 1 end
local ed, undo, tUndoPrev = {}, { ClearHistory = function() CLEARED = CLEARED + 1 end }, {}
local gt = { SetTerrainEditOpCollisionFlags = function() end, SetTerrainEditOpGridRenderingEnabled = function() end }
local tGtPrev, bRemote, tPkg, nFrom, tVolPrev, tOwner, bStop = {}, false, {}, 1, {}, {}, false
local W = { habitatboundary = hb0, spatial = spa, habitat = { GetHabitats = function() return {} end, GetHabitatIDFromEntityID = function() end } }
api = { time = { GetTotalTimeUnscaled = function() return NOW end }, world = { GetWorldAPIs = function() return W end }, undo = { IsBusy = function() return false end, IsPreviewingChangeList = function() return false end,
  IsOperationComplete = function() return true end, CanCommitPreview = function(b) if BADAT then for _, q in ipairs(b.aQ) do if q.d.vBasePosStart.x == BADAT then return false end end end return not STUBBORN end, CancelPreview = function() return 1 end, Checkpoint = function() end } }
MPZ = { sCoopPeer = PEER, nTicks = 0, Coop = { tInject = {} }, dump = tostring, Lobby = {} }
local HD, H, SPA = { rest = function() end, stage = function() end, mode = function() end, habitatNames = function() return {} end, roofList = function() return {} end, roofForget = function() end, roofText = function() return "" end,
  colours = function() end, fenceKind = function() end }, {}, spa
local function f9(x) return string.format("%.9g", x) end
local function wait(f) while not f() do coroutine.yield() end end
local function acquire() end
local function uncovered(s) LOG[#LOG + 1] = "UNCOVERED " .. s end
STUBBORN, CLEARED, KEYS, TOLD = false, 0, 0, {}
HD.US = { Key = function() KEYS = KEYS + 1 return "a:" .. KEYS end }
HD.pillarAt = function() end HD.gateMoved = function() end HD.selMoved = function() end
local function out(s) TOLD[#TOLD + 1] = s .. "\31" .. tostring(HD.sKey) end
MPZ.bNoLend = true
''' + cut('HD.paid = function()', 'local function commit(clh') + cut('local function enc(v)', 'local function encList') + cut('local function v3(v)', '\n') + '\nlocal function pkgFor() end\n' + cut('local function decList(s)', '\n') + '\n' + cut('HD.fenceData = ', '\n-- ') + '\n' + cut('local function pv(s)', '\nend\n') + '\nend\n' + 'local hb = api.world.GetWorldAPIs().habitatboundary\nMPZ.Coop.tBoundaryMap = {}\n\nlocal function prevCheckpoint() end\n' + cut('MPZ.Coop.tFences = {}   -- entity ids', '-- test helper: plays a barrier message') + cut('-- PANELS THAT HAVE LOST A POST', '-- test helper: applies a message here only') + cut('HD.placeTwice = ', 'H.PLACE = ') + r'''
HD.freeHabitat = function(n) return n end HD.fenceKind = function() end HD.colours = function() end
local function split(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end return a end
local function run(f, a) local co, r, ok = coroutine.create(f) repeat ok, r = coroutine.resume(co, a) until not ok or coroutine.status(co) == "dead" if not ok then r = "ERROR|" .. a[1] .. "|" .. tostring(r) end return r end
local function posts() local r = {} for _, o in pairs(ALL) do if o.d.vPos and not o.d.sPropName then r[#r + 1] = o end end table.sort(r, function(a, b) return v3(a.d.vPos) < v3(b.d.vPos) end) return r end
local function panels() local r = {} for _, o in pairs(ALL) do if o.d.vBasePosStart then r[#r + 1] = o end end table.sort(r, function(a, b) return v3(a.d.vBasePosStart) .. v3(a.d.vBasePosEnd) < v3(b.d.vBasePosStart) .. v3(b.d.vBasePosEnd) end) return r end
local function newPost(b, v, s) local o = hb0:CreateNewControlPost() o:FillData({ vPos = v, nWorldHeight = v.y + 2, sBoundaryType = s, vDir = N(0, 0, 1) }) b:AddControlPost(o) return o end
local function panelData(p, q, s, hp, hq) return { oStartControlPost = p, oEndControlPost = q, vBasePosStart = p.d.vPos, vBasePosEnd = q.d.vPos, nWorldHeightStart = hp or p.d.vPos.y + 2, nWorldHeightEnd = hq or q.d.vPos.y + 2, sBoundaryType = s, nSmoothness = 0, nRandomUVLengthOffset = NEXT + 0.5, vDirStart = N(1, 0, 0), vDirEnd = N(1, 0, 0) } end
local function newPanel(b, p, q, s) local o = hb0:CreateNewPanel() o:FillData(panelData(p, q, s)) b:AddPanel(o) return o end
local function postAt(x, z) for _, o in ipairs(posts()) do if o.d.vPos.x == x and o.d.vPos.z == z then return o end end end
function put(x1, z1, x2, z2, s, gate)   -- a panel of its own, nobody is told
  local b = newBcl() local function p(x, z) return postAt(x, z) or newPost(b, N(x, 0, z), s) end
  local q = newPanel(b, p(x1, z1), p(x2, z2), s)
  if gate then local g = hb0:CreateNewAttachableProp({ sPropName = gate, vPos = N((x1 + x2) / 2, 0, (z1 + z2) / 2), vDir = N(1, 0, 0) }) q.d.oAttachedProp = g b:AddAttachableProp(g) end
  commitNow(b, "put") MPZ.Coop.tFences[q.d.nEntityID] = q.d.nEntityID
end
function outpost(x, z) ALL[postAt(x, z).d.nEntityID] = nil end   -- (its panels still name it)
function unpost(x, z) ALL[postAt(x, z).d.nEntityID] = nil for _, q in ipairs(panels()) do if q.d.vBasePosStart.x == x and q.d.vBasePosStart.z == z then q.d.oStartControlPost = nil end if q.d.vBasePosEnd.x == x and q.d.vBasePosEnd.z == z then q.d.oEndControlPost = nil end end end
function state() local r = {} for _, o in pairs(ALL) do local d = o.d
  if d.vBasePosStart then local a, b, x, y = v3(d.vBasePosStart), v3(d.vBasePosEnd), d.nWorldHeightStart, d.nWorldHeightEnd if a > b then a, b, x, y = b, a, y, x end r[#r + 1] = "Q" .. a .. ">" .. b .. " " .. d.sBoundaryType .. " " .. f9(x) .. " " .. f9(y) .. (d.oAttachedProp and " gate" or "")
  elseif not d.sPropName then r[#r + 1] = "P" .. v3(d.vPos) end end table.sort(r) return table.concat(r, "\n") end
function clear() ALL, SENT, LOG, BAD, TOLD, CLEARED, STUBBORN = {}, {}, {}, {}, {}, 0, false MPZ.Coop.tFences = {} HD.tMend, HD.tMendFirst, HD.nMendAt, HD.bMendOne, HD.tMendTry = nil, nil, nil, nil, {} MPZ.Coop.tInject = {} end
function broken() return #HD.brokenFences() end
function mend() nFrom = 0 local r = run(H.FENCEMEND, { "FENCEMEND" }) nFrom = 1 return r end
function ask() return run(H.FENCEMEND, { "FENCEMEND" }) end   -- (as a guest)
function take(s) return run(H.BARRIER, split(s:gsub("\31.*", ""))) end
function tick() for _ = 1, 27 do HD.mendTick() end local n = #MPZ.Coop.tInject MPZ.Coop.tInject = {} return n end
function asked() local x = table.remove(MPZ.Coop.tInject, 1) return x and x.s .. "/" .. x.k end
'''
def game(me):
    L = LuaRuntime(unpack_returned_tuples=True); g = L.globals(); g.PEER = None if me == 0 else 'host'; g.ID0 = me * 100000; L.execute(PRE); return L, g
(H, h), (G, g) = game(0), game(1); ok = n = 0
def check(name, c, more=''):
    global ok, n; n += 1; ok += bool(c); print(('PASS ' if c else 'FAIL ') + name + ('' if c else '   ' + str(more)[:600]), flush=True)
def lst(t): return list(t.values())
def mend(name, zoo, posts):
    H.execute('clear() ' + zoo); lost = h.broken(); r = h.mend(); told = lst(h.TOLD)
    check(name, lost and r.startswith('OK|FENCEMEND') and h.broken() == 0 and h.state().count('P') == posts and not lst(h.BAD), (lost, r, h.state(), lst(h.BAD)))
    check('... told once, under a name of its own, and no undo takes it back', len(told) == 1 and told[0].startswith('BARRIER|') and '\x1fa:' in told[0] and h.CLEARED == 1, (told, h.CLEARED))
    G.execute('clear() ' + zoo); r = g.take(told[0]); check('... the same at a guest', r.startswith('OK|') and g.state() == h.state() and g.broken() == 0 and not lst(g.BAD), (r, g.state(), lst(g.BAD)))
SQUARE = 'put(0, 0, 4, 0, "Wood") put(4, 0, 4, 4, "Wood") put(4, 4, 0, 4, "Wood") put(0, 4, 0, 0, "Wood", "Gate")'
mend('two panels that shared the post that is gone', 'put(0, 0, 4, 0, "Wood") put(4, 0, 8, 0, "Wood") put(8, 0, 12, 0, "Wood") unpost(4, 0)', 4)
mend('in the zoo where it was lost: the panel still names it', 'put(0, 0, 4, 0, "Wood") put(4, 0, 8, 0, "Wood") outpost(4, 0)', 3)
mend('one that holds a gate', 'put(0, 0, 4, 0, "Wood", "Gate") put(4, 0, 8, 0, "Wood") unpost(4, 0)', 3); check('... the gate stays', 'gate' in h.state() and 'gate' in g.state(), h.state())
mend('one that lost both its posts', 'put(0, 0, 4, 0, "Wood") unpost(4, 0) unpost(0, 0)', 2)
mend('one post lost beside one that is there', 'put(0, 0, 4, 0, "Wood") put(4, 0, 8, 0, "Wood") unpost(0, 0)', 3)
H.execute('clear() ' + SQUARE); s = h.state(); r = h.mend(); check('nothing broken: nothing done, nothing told, the undo stays', r == 'OK|FENCEMEND|0' and h.state() == s and not lst(h.TOLD) and h.CLEARED == 0, r)
BROKEN = 'clear() ' + SQUARE + ' unpost(4, 0)'
H.execute(BROKEN + ' STUBBORN = true'); s = h.state(); r = h.mend(); check('the game refuses: nothing told, the zoo as it was', r.startswith('REFUSED') and h.state() == s and not lst(h.TOLD) and h.CLEARED == 0, r)
k = 0
for _ in range(20): H.execute('NOW = NOW + 61'); k += h.tick() and h.mend() is not None
check('... then each panel by itself, twice, and left alone', k == 4 and h.tick() == 0, k); H.execute('NOW = NOW + 1900'); check('... looked at again half an hour later', h.tick() == 1)
H.execute('clear() put(0, 0, 4, 0, "Wood") put(4, 0, 8, 0, "Wood") put(20, 0, 24, 0, "Wood") unpost(4, 0) unpost(24, 0) BADAT = 20'); h.mend(); k = 0
for _ in range(12): H.execute('NOW = NOW + 61'); k += h.tick() and h.mend() is not None
check('one the game refuses does not keep the others from it', h.broken() == 0 and h.state().count('P') == 4 and h.tick() == 0, (h.state(), k)); H.execute('BADAT = nil')
H.execute('clear() put(1500, -1500, 1504, -1500, "Wood") unpost(1504, -1500)'); check('one far from the middle is found too', h.tick() == 1)
# when it is looked for
H.execute(BROKEN); check('the host looks for them', h.tick() == 1); H.execute('NOW = NOW + 10'); a = h.tick(); H.execute('NOW = NOW + 60'); check('... once a minute', (a, h.tick()) == (0, 1))
G.execute(BROKEN); check('a guest does not', g.tick() == 0 and g.mend().startswith('REFUSED'))
for name, s, back in (('while the player holds a tool', 'api.undo.IsPreviewingChangeList = function() return true end', 'api.undo.IsPreviewingChangeList = function() return false end'), ('while the zoo is being saved', 'MPZ.Link = { sRole = "host", sState = "saving" }', 'MPZ.Link = nil'),
                      ('while this player is in the hub', 'MPZ.bFrozen = true', 'MPZ.bFrozen = nil')):
    H.execute(BROKEN + ' ' + s); a = h.tick(); H.execute(back); check('not ' + name + ', but after it', (a, h.tick()) == (0, 1), a)
H.execute(BROKEN); r = h.ask(); check('a guest cannot ask for it', r.startswith('REFUSED') and h.broken() == 2, r)
# before the zoo is saved for a guest
first = h.MPZ.Coop.MendFirst
H.execute('clear() ' + SQUARE); check('before a save, nothing broken: it does not wait', first() is False and h.asked() is None)
H.execute(BROKEN); a = first(); q = h.asked(); b = first(); r = h.mend(); c = first(); check('before a save: it waits until the panel has its post again', (a, q, b, c) == (True, 'FENCEMEND/0', True, False) and h.broken() == 0, (a, q, b, r, c))
H.execute(BROKEN); a = first(); H.execute('NOW = NOW + 11'); check('... ten seconds at most', a is True and first() is False)
H.execute(BROKEN + ' STUBBORN = true'); a = first(); h.mend(); check('... and not when the game refuses', a is True and first() is False)
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
