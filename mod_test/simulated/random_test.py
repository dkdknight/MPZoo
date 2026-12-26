"""Offline test: a host and two guests who place, move, delete, undo and redo at random and at the same time, with the real link.lua and coop.lua, the
game closed. The imitation of the game keeps a real list of parts, one preview at a time, one undo stack, slow operations, and numbers the parts again when
a zoo is loaded; whatever is known to crash the real game (a part that is gone, a preview that is not the current one, an undo while it is busy) is counted
as a crash. At the end the three zoos must hold the same parts at the same places. It says nothing about paths, fences, terrain or memory of the real game.
    python random_test.py [first seed] [seeds] [seconds of play]          MPZ_DEV: another folder of Lua files, to compare versions"""
import os, random, sys
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEV = os.environ.get('MPZ_DEV') or os.path.join(HERE, 'dev')
src = open(os.path.join(HERE, 'simulated', 'sync_test.py'), encoding='utf-8').read().split("IDLE = ")[0].replace("os.path.join(HERE, 'dev', f + '.lua')", "os.path.join(DEV, f + '.lua')")
exec(src)
MOCK += r'''
math.randomseed(SEED * 10 + nOff)
local rnd = math.random
nFrame, UNDO, REDO, CUR_PT, BUSY, RES, CRASHES, ACTS = 0, {}, {}, nil, 0, {}, {}, {}
local function crash(s) CRASHES[#CRASHES + 1] = s MPZ.LOG[#MPZ.LOG + 1] = "CRASH " .. s .. " " .. debug.traceback() error("CRASH " .. s, 0) end
local function part(s) local n, x, y, z = s:match("^([^;]*);([^;]*);([^;]*);([^;]*)$") return n, tonumber(x), tonumber(y), tonumber(z) end
local function has1(id, s) if PARK.parts[id] == nil then crash(s .. ": no part " .. tostring(id)) end end
W.placement.GetPartResourceName = function(_, id) local s = PARK.parts[id] return s and (part(s)) or nil end
W.placement.GetPartPresentedResourceName = W.placement.GetPartResourceName
W.transform.CalculateWorldPosition = function(_, e) local s = PARK.parts[e] if not s then return V:new(0, 0, 0) end local _, x, y, z = part(s) return V:new(x, y, z) end
local function newId()   -- the lowest number nothing uses, neither the zoo, nor something in hand, nor what an undo could bring back
  local t = {} for id in pairs(RES) do t[id] = true end
  for _, l in ipairs({ UNDO, REDO }) do for _, e in ipairs(l) do for _, c in ipairs(e) do t[c.id] = true end end end
  local id = 1 while PARK.parts[id] or t[id] do id = id + 1 end RES[id] = true return id
end
package.preload["Quaternion"] = function() return { FromFU = function(f, u) return { GetF = function() return f end, GetU = function() return u end } end } end
package.preload["TransformQ"] = function() return { FromOrPos = function(q, v) return { q = q, v = v } end } end
local O = {} O.__index = O
O.SetTransform = function(o, t) o.c.q, o.c.v = t.q, t.v end
O.GetPosition = function(o) return o.c.v end O.GetQuaternion = function(o) return o.c.q end O.GetScale = function(o) return SCALE and SCALE[o.c.id] or 1 end O.SetScale = function(o, n) SCALE = SCALE or {} SCALE[o.c.id] = n end
O.GetPlacementPartID = function(o) return o.c.id end
local HM = {} HM.__index = HM
HM.CreateNewPart = function(h, s) local c = { kind = "P", s = s, id = newId() } h.t[#h.t + 1] = c return c end
HM.EditExistingPart = function(h, id) has1(id, "edit") local c = { kind = "M", id = id, s = (part(PARK.parts[id])), v = W.transform:CalculateWorldPosition(id), q = { GetF = function() return V:new(0, 0, 1) end, GetU = function() return V:new(0, 1, 0) end } } h.t[#h.t + 1] = c return c end
HM.DestroyExistingPart = function(h, id) has1(id, "destroy") local c = { kind = "D", id = id } h.t[#h.t + 1] = c return c end
HM.StartEditingPart_Scenery = function(h, c) if c.kind ~= "P" then has1(c.id, "start") end return setmetatable({ c = c }, O) end
HM.StartEditingParts_Scenery = function(h, t) local r = {} for i, c in ipairs(t) do r[i] = setmetatable({ c = c }, O) end return r end
HM.AddPartsToCompositeObject = function() end
HM.CreateCompositeObject = function() return { GetOBB = function() end, Destroy = function() end } end
HM.GetFullUndoChangeList = function(h) return { h = h } end
HM.GetTerrainEditOperation = function() return {} end
HM.SetCashPos = function() end
HM.CreateAdditionalPostOpChangelists = function() return {} end
W.editors = any()
W.editors.CreateUndoOperationsHierarchy = function() return setmetatable({ t = {} }, HM) end
api.entity.CreateRequestCompletionToken = function() return { at = nFrame + rnd(1, 6) } end
api.entity.HaveRequestsCompleted = function(t) return nFrame >= t.at end
local U = api.undo
local function op(n) BUSY = math.max(BUSY, nFrame + n) return { at = nFrame + n } end
local function busy() return nFrame < BUSY end
U.IsOperationComplete = function(t) return t == nil or t == 0 or nFrame >= t.at end
U.IsBusy = busy
U.IsPreviewingChangeList = function() return CUR_PT ~= nil end
U.PreviewChangeList = function(cl)
  if CUR_PT or busy() then return nil, nil end
  for _, c in ipairs(cl.h.t) do if c.kind ~= "P" then has1(c.id, "preview") end end
  local wt = op(rnd(1, 4)) CUR_PT = { cl = cl, at = wt.at } return wt, CUR_PT
end
U.CancelPreview = function(pt) if pt ~= CUR_PT or pt == nil then crash("cancel of what is not the preview") end CUR_PT = nil return op(rnd(1, 3)) end
U.CanCommitPreview = function(pt) if pt ~= CUR_PT then return false end if nFrame < pt.at then return nil end return true end
U.CanCommitPreviewApprox = U.CanCommitPreview
local function set(e, k) for _, c in ipairs(e) do PARK.parts[c.id] = c[k] end end
U.CommitPreview = function(pt)
  if pt ~= CUR_PT or pt == nil then crash("commit of what is not the preview") end
  local e = {}
  for _, c in ipairs(pt.cl.h.t) do
    if c.kind ~= "P" then has1(c.id, "commit") end
    local v = c.v
    e[#e + 1] = { id = c.id, a = PARK.parts[c.id], b = c.kind ~= "D" and string.format("%s;%.4f;%.4f;%.4f", c.s, v.x, v.y, v.z) or nil }
    RES[c.id] = nil
  end
  set(e, "b") CUR_PT, REDO = nil, {} UNDO[#UNDO + 1] = e if #UNDO > 30 then table.remove(UNDO, 1) end
  return op(rnd(1, 4))
end
U.CanUndo = function() return #UNDO > 0 end U.CanRedo = function() return #REDO > 0 end
local function back(l1, l2, k) if busy() or CUR_PT then crash("undo while busy") end local e = table.remove(l1) if e then set(e, k) l2[#l2 + 1] = e end return op(rnd(1, 3)) end
U.Undo = function() return back(UNDO, REDO, "a") end U.Redo = function() return back(REDO, UNDO, "b") end
U.Checkpoint = function() end
api.database = any() api.database.GetAllResults = function() return { 1 } end   -- every name of a part is known
-- the player
local T
local ask0 = LSM.RequestLoadParkFromFile
LSM.RequestLoadParkFromFile = function(...) if LOADING then return false, "RequestPending" end if T or CUR_PT then CRASHES[#CRASHES + 1] = "a zoo loaded with a tool open" LOADING = 1e9 return true end return ask0(...) end   -- (such a load never ends)
local function drop() local t = T T = nil if t and t.pt then api.undo.CancelPreview(t.pt) end end
package.preload["Editors.Shared.BaseEditMode"] = function() return { SetNewMode = function(s) if LOADING then CRASHES[#CRASHES + 1] = "a tool touched during a load" end MODE = s SETMODE = (SETMODE or 0) + 1 drop() end, GetModeHelperEntity = function() return 1 end } end
local NAMES = { "bench", "tree", "lamp", "rock" }
local function at(v) return { q = { GetF = function() return V:new(0, 0, 1) end, GetU = function() return V:new(0, 1, 0) end }, v = v } end
local function place() return V:new(rnd(0, 4000) / 10, 0, rnd(0, 4000) / 10) end
local function anyPart() local t = {} for id in pairs(PARK.parts) do t[#t + 1] = id end table.sort(t) if HOT then for i = #t, 1, -1 do if t[i] > HOT then table.remove(t, i) end end end return t[rnd(1, math.max(1, #t))] end
function player()
  if LOADING or not MPZ.bSession then return end
  if not T then
    if not PLAY or rnd() > PLAY then return end
    local x = rnd()
    ACTS[#ACTS + 1] = x
    if x > 0.86 then
      if UNDOS and not api.undo.IsBusy() and not api.undo.IsPreviewingChangeList() then
        if x < 0.96 then if api.undo.CanUndo() then api.undo.Undo() end elseif api.undo.CanRedo() then api.undo.Redo() end end
      return
    end
    local h = W.editors:CreateUndoOperationsHierarchy()
    local id = anyPart()
    if x < 0.4 or not id then local c = h:CreateNewPart(NAMES[rnd(1, 4)], 0) h:StartEditingPart_Scenery(c):SetTransform(at(place()))
    elseif x < 0.7 then local c = h:EditExistingPart(id, 0, 0) h:StartEditingPart_Scenery(c):SetTransform(at(place()))
    else h:DestroyExistingPart(id) end
    MODE = "Tool"
    T = { cl = h:GetFullUndoChangeList(), n = rnd(3, 60), bQuit = rnd() < 0.15 }
    return
  end
  T.n = T.n - 1
  if not T.pt then local _, pt = api.undo.PreviewChangeList(T.cl) T.pt = pt return end
  if T.n > 0 then api.undo.CanCommitPreview(T.pt) return end
  if T.bQuit then drop() MODE = "Select" return end
  if api.undo.CanCommitPreview(T.pt) then api.undo.CommitPreview(T.pt) T = nil MODE = "Select" api.undo.Checkpoint({}) end
end
local frame0 = frame
function frame(dt)
  nFrame = nFrame + 1
  local bL = LOADING
  if LOADING and T then T = nil end
  frame0(dt)
  if bL and not LOADING then   -- another zoo: numbered again, nothing to undo
    local t, r = {}, {} for id in pairs(PARK.parts) do t[#t + 1] = id end table.sort(t) for i, id in ipairs(t) do r[i] = PARK.parts[id] end
    PARK.parts, UNDO, REDO, CUR_PT, RES, T, BUSY = r, {}, {}, nil, {}, nil, 0
  end
  local ok, e = pcall(player) if not ok then T = nil if not tostring(e):find("CRASH") then error(e) end end
end
function zoo() local r = {} for _, s in pairs(PARK.parts) do r[#r + 1] = s end table.sort(r) return table.concat(r, " ") end
'''
GL = game
def run(seed, secs, undos, hot, crash, share=0, flaky=0):
    global G, WIRE, UP, FROZEN, MOCK
    rng = random.Random(seed)
    G.clear(); WIRE.clear(); UP.clear(); FROZEN.clear()
    m0 = MOCK; MOCK = m0.replace('SEED', str(seed))
    Q = {}; now = [0]; handed = [None]
    def frames(n, dt=0.05):
        for _ in range(n):
            now[0] += 1
            for k in sorted(G):
                L = G[k]; g = L.globals()
                if k in FROZEN: continue
                for key in [q for q in Q if q[1] == k]:
                    while Q[key] and Q[key][0][0] <= now[0]:
                        s = Q[key].pop(0)[1]; L.eval('function(k, s) IN[#IN + 1] = { k, s } end')(1 if k else key[0], s)
                g.frame(dt)
                out = [(x[1], x[2]) for x in g.SENT.values()]; L.execute('SENT = {}')
                for to, s in out:
                    for d in (([to] if to else [x for x in G if x]) if k == 0 else [0]):
                        if (d or k) in UP:
                            q = Q.setdefault((k, d), []); t = max(now[0] + rng.randint(1, 6), q[-1][0] if q else 0); q.append((t, s)); WIRE.append((k, d, s, now[0]))
                m = g.FILEOUT
                if m:
                    g.FILEOUT = None
                    if k: handed[0] = g.DISK   # (a guest gives its zoo to the host)
                    for s in ("FILE|BEGIN|1000", "FILE|END|1000") if k else (): Q.setdefault((k, 0), []).append((now[0] + 6, s))
                    for d in G if k == 0 else ():
                        if d and d in UP and m >> d & 1:
                            for s in ("FILE|BEGIN|1000", "FILE|END|1000"): Q.setdefault((0, d), []).append((now[0] + 6, s))
    def setall(s):
        for L in G.values(): L.execute(s)
    try:
        game(0); G[0].globals().LOADPARK = lambda: deep(G[0], handed[0])
        G[0].execute('PARK = { parts = {}, staff = {}, zones = {} } for i = 1, 25 do PARK.parts[i] = string.format("bench;%.4f;0.0000;%.4f", i * 3, i * 2) end MPZ.Link.Start("host")')
        frames(100); join(1); frames(500); join(2); frames(700)
        l0 = loads()
        cfg = 'PLAY = 0.05 UNDOS = %s HOT = %s' % ('true' if undos else 'false', hot or 'nil')
        setall(cfg)
        for i in range(int(secs)):
            frames(20)
            if flaky and i % 12 == 5 or flaky and i % 12 == 6 and rng.random() < 0.5:   # a connection lost and made again, a load going on or not
                k = rng.randint(1, 2)
                for q in list(Q):
                    if k in q: Q[q] = []
                G[0].execute('IN2 = {} for _, e in ipairs(IN) do if e[1] ~= %d then IN2[#IN2 + 1] = e end end IN = IN2 EV[#EV + 1] = %d EV[#EV + 1] = %d' % (k, -k, k))
                G[k].execute('IN = {} FILELEFT = nil EV[#EV + 1] = -1 EV[#EV + 1] = 1')
            if share and i % 60 == 20: G[1 + i // 60 % 2].execute('MPZ.Link.ShareZoo("test", 3)')
            if crash and i == int(secs) // 2:
                l1 = loads(); UP.discard(2); FROZEN.add(2); G[0].execute('EV[#EV + 1] = -2')
                for q in list(Q):
                    if 2 in q: Q[q] = []
                frames(100); FROZEN.clear(); join(2); G[2].execute(cfg); l0 = [l0[0], l0[1] - l1[1]]
        setall('PLAY = nil'); frames(4000)
        if 'drill' in globals(): return drill(G, frames, loads)
        z = [L.eval('zoo()').split() for L in G.values()]
        diff = [sorted(set(z[0]) ^ set(x)) for x in z[1:]]
        cr = [(k, c) for k in G for c in G[k].globals().CRASHES.values()]
        n = sum(len(list(L.globals().ACTS.values())) for L in G.values())
        st = [L.eval('MPZ.Link.sState .. tostring(MPZ.bSession)') for L in G.values()]
        return dict(acts=n, loads=[a - b for a, b in zip(loads(), l0)], diff=diff, crashes=cr, state=st, parts=len(z[0]))
    finally: MOCK = m0
if __name__ == '__main__':
    a = [int(x) for x in sys.argv[1:]] + [None] * 3
    first, n, secs = a[0] or 1, a[1] or 4, a[2] or 120
    ok = tot = 0
    for name, undos, hot, crash, share, flaky in (('build', 0, 0, 0, 0, 0), ('build, with undo', 1, 0, 0, 0, 0), ('same few objects', 0, 6, 0, 0, 0), ('one crashes and comes back', 1, 0, 1, 0, 0), ('guests share their zoo', 0, 0, 0, 1, 0), ('connections come and go', 0, 0, 0, 0, 1)):
        for s in range(first, first + n):
            r = run(s, secs, undos, hot, crash, share, flaky); good = not any(r['diff']) and not r['crashes'] and all(x == 'idletrue' for x in r['state'])
            tot += 1; ok += good
            print('%-4s %s, seed %d: %d actions, %d parts, loads %s   %s' % ('PASS' if good else 'FAIL', name, s, r['acts'], r['parts'], r['loads'], '' if good else (r['crashes'][:3], len(r['crashes']), [len(d) for d in r['diff']], r['state'])), flush=True)
    print('%d / %d' % (ok, tot)); sys.exit(0 if ok == tot else 1)
