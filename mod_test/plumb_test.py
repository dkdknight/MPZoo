"""Checks of plumbsync.lua without the game: the water network (junctions, pipes between lakes and filters) made by the host or by a guest,
three games with other numbers for the same things. Run: python plumb_test.py"""
import os, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); SRC = open(os.path.join(HERE, 'dev', 'plumbsync.lua'), encoding='utf8').read()
class Game:
    def __init__(s, first):
        s.L = lupa.LuaRuntime(unpack_returned_tuples=True); s.g = s.L.globals(); s.g.FIRST = first
        s.L.execute("""NEXT, SENT, NODE, PIPE, LAKES, FILTERS, WHOLE, TOOL, WAIT, OTHERS = FIRST, {}, {}, {}, {}, {}, {}, "Plumbing", {}, 0
        local Vm = {} Vm.__index = Vm function Vm:GetX() return self.x end function Vm:GetY() return self.y end function Vm:GetZ() return self.z end function Vm:PlusY(d) return V(self.x, self.y + d, self.z) end
        function V(x, y, z) return setmetatable({ x = x, y = y, z = z }, Vm) end
        package.loaded.Vector3 = { new = function(_, x, y, z) return V(x, y, z) end } package.loaded.Quaternion = { Identity = 1 }
        package.loaded.TransformQ = { FromOrPos = function(_, v) return { GetPos = function() return v end } end }
        package.loaded["Editors.Shared.BaseEditMode"] = { GetModeHelperEntity = function() return 1 end }
        local function key(a, b) return a < b and a .. "-" .. b or b .. "-" .. a end
        function node(kind, x, y, z) NEXT = NEXT + 7 NODE[NEXT] = { kind = kind, v = V(x, y, z) } return NEXT end
        local function strict(id) if not NODE[id] or WAIT[id] then error("the game stops: not a node " .. tostring(id)) end return NODE[id] end
        P = { PlumbingNodeType_Producer = 0, PlumbingNodeType_Consumer = 1, PlumbingNodeType_Junction = 2 }
        function P:IsPlumbingNode(id) return NODE[id] ~= nil and not WAIT[id] end
        function P:GetPlumbingNodeType(id) return strict(id).kind end
        function P:GetPlumbingNodePosition(id) return strict(id).v end
        function P:GetPlumbingNodeForLake(l) return LAKES[l] end
        function P:GetAllWaterTreatmentEntityIDs() return FILTERS end
        function P:ArePlumbingNodesNeighbours(a, b) strict(a) strict(b) return PIPE[key(a, b)] == true end
        function P:GetConnectedPlumbingNodes(a) strict(a) local r, seen, todo = {}, { [a] = true }, { a }
          while #todo > 0 do local x = table.remove(todo) r[#r + 1] = x for k in pairs(PIPE) do local p, q = k:match("(%d+)-(%d+)") p, q = tonumber(p), tonumber(q)
            local o = p == x and q or q == x and p if o and not seen[o] then seen[o] = true todo[#todo + 1] = o end end end return r end
        function P:PlumbingAddPipe(a, b) strict(a) strict(b) if PIPE[key(a, b)] or NOPIPE then return false end PIPE[key(a, b)] = true return true end
        function P:PlumbingRemovePipe(a, b) strict(a) strict(b) PIPE[key(a, b)] = nil end
        local gt = { GetAllLakes = function() local r = {} for l in pairs(LAKES) do r[#r + 1] = l end return r end }
        E = { InstantiatePrefab = function(name, _, tok, tr) local id if name == "PlumbingJunction" then id = node(2, tr:GetPos().x, tr:GetPos().y, tr:GetPos().z) WAIT[id] = 3 else NEXT = NEXT + 1 id = NEXT end return id end,
          DestroyEntity = function(id) if NODE[id] then NODE[id] = nil for k in pairs(PIPE) do local p, q = k:match("(%d+)-(%d+)") if tonumber(p) == id or tonumber(q) == id then PIPE[k] = nil end end else OTHERS = OTHERS + 1 end end,
          CreateRequestCompletionToken = function() return {} end, HaveRequestsCompleted = function() for id, n in pairs(WAIT) do WAIT[id] = n > 1 and n - 1 or nil end return next(WAIT) == nil end }
        function P:GetPlumbingNodeFromSpatial(e) return NODE[e] and e or nil end
        local SP = { Flag_Plumbing = 1, CylinderQuery = function(_, a, b, r) local t = {} for id, n in pairs(NODE) do if math.abs(n.v.x - a.x) <= r and math.abs(n.v.z - a.z) <= r then t[#t + 1] = id end end return t end }
        local W = { park = P, spatial = SP, gameterrain = gt, transform = { HasTransform = function(_, id) return NODE[id] ~= nil end },
          ModeHelperComponent = { GetModeHelper = function() return { GetCurrentModeName = function() return TOOL end } end } }
        api = { world = { GetWorldAPIs = function() return W end }, entity = E, time = { GetTotalTimeUnscaled = function() return 0 end } }
        MPZ = { log = function() end, Coop = { H = {}, N = { send = function(s) SENT[#SENT + 1] = s end }, Uncovered = function(s) WHOLE[#WHOLE + 1] = s end } }
        LAKES[1000 + FIRST] = node(1, 0, 0, 0) LAKES[2000 + FIRST] = node(1, 50, 2, 0) FILTERS[1] = node(0, 20, 2, 30)
        function recv(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end
          local co = coroutine.create(function() return MPZ.Coop.H[a[1]](a) end) for _ = 1, 700 do local ok, r = coroutine.resume(co) if not ok then error(r) end if coroutine.status(co) == "dead" then return r end end return "never done" end
        function take() local r = SENT SENT = {} return table.concat(r, " ") end
        -- what the tool of the game does
        function at(kind, x, z) for id, n in pairs(NODE) do if n.kind == kind and math.abs(n.v.x - x) < 1 and math.abs(n.v.z - z) < 1 then return id end end end
        function place(x, y, z) local id = E.InstantiatePrefab("PlumbingJunction", nil, {}, package.loaded.TransformQ.FromOrPos(1, V(x, y, z))) while not E.HaveRequestsCompleted() do end return id end""")
        s.L.execute(SRC)
    def text(s): return s.g.MPZ.PlumbSync.Text()
def pass_on(src, others):
    r = [x.g.recv(m) for m in src.g.take().split() for x in others]; return r
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
a, b, c = Game(100), Game(5000), Game(90000); all3 = lambda: [x.text() for x in (a, b, c)]
def same(): return len(set(all3())) == 1
check('three games start with the same network', same() and a.text().startswith('3 nodes 0 junctions 0 pipes'), all3())
e = a.L.eval
e('P:PlumbingAddPipe(at(1,0,0), at(0,20,30))'); r = pass_on(a, [b, c]); check('a lake joined to a filter', same() and '1 pipes' in b.text() and r == ['OK|PIPE|ADD'] * 2, (r, all3()))
e('place(25.004, 1.996, 10)'); r = pass_on(a, [b, c]); e('P:PlumbingAddPipe(at(2,25,10), at(1,50,0))'); e('P:PlumbingAddPipe(at(2,25,10), at(0,20,30))'); r += pass_on(a, [b, c])
check('a junction, then its two pipes', same() and '1 junctions 3 pipes' in c.text() and all(x.startswith('OK') for x in r), (r, all3()))
b.L.eval('P:PlumbingRemovePipe(at(1,0,0), at(0,20,30))'); r = pass_on(b, [a, c]); check('another player removes a pipe', same() and '2 pipes' in a.text(), (r, all3()))
b.L.eval('E.DestroyEntity(at(2,25,10))'); m = b.g.SENT[1]; r = pass_on(b, [a, c]); check('... and the junction, made by the first: its pipes go with it', same() and '0 junctions 0 pipes' in a.text(), (m, r, all3()))
check('what is received is not sent again', all(x.g.take() == '' for x in (a, b, c)))
r = a.g.recv('PIPE|DELNODE|2:25.00,2.00,10.00'), a.g.recv('PIPE|DEL|1:0.00,0.00,0.00|2:25.00,2.00,10.00'); check('what is already gone: nothing to do', r == ('OK|PIPE|DELNODE', 'OK|PIPE|DEL'), r)
e('place(10,0,10)'); m = a.g.take(); r = b.g.recv(m), b.g.recv(m), c.g.recv(m); check('the same junction twice makes one', same() and r == ('OK|PIPE|NODE',) * 3, (r, all3()))
e('P:PlumbingAddPipe(at(2,10,10), at(1,0,0))'); m = a.g.take(); r = b.g.recv(m), b.g.recv(m), c.g.recv(m); check('the same pipe twice makes one', same() and r == ('OK|PIPE|ADD',) * 3, r)
r = b.g.recv('PIPE|ADD|2:99.00,0.00,99.00|1:0.00,0.00,0.00'); check('a node that is not here: refused, and the game goes on', r.startswith('REFUSED|PIPE|ADD|no node'), r)
b.g.NOPIPE = True; r = b.g.recv('PIPE|ADD|0:20.00,2.00,30.00|1:0.00,0.00,0.00'); b.g.NOPIPE = None; check('a pipe the game does not make is refused', r.startswith('REFUSED'), r)
bad = ['PIPE', 'PIPE|NODE', 'PIPE|NODE|x', 'PIPE|NODE|1,2', 'PIPE|NODE|9e9,1,1', 'PIPE|NODE|999999,1,1', 'PIPE|NODE|nan,1,1', 'PIPE|ADD', 'PIPE|ADD|1:0,0,0', 'PIPE|DEL', 'PIPE|DELNODE', 'PIPE|DELNODE|1:0.00,0.00,0.00', 'PIPE|XX|1:0,0,0|0:20,2,30', 'PIPE|NODE|1..2,1,1']
was = b.text(); r = [b.g.recv(x) for x in bad]; check('bad messages change nothing', b.text() == was and all(isinstance(x, str) for x in r), r)
e('E.InstantiatePrefab("Other", nil, {}, nil)'); e('E.DestroyEntity(4)'); check('the other things of the game are left alone', a.g.take() == '' and a.g.OTHERS == 1)
a.g.TOOL = 'Select'; e('E.DestroyEntity(at(1,50,0))'); check('a lake that goes with its habitat is not a junction', a.g.take() == '')
a.g.MPZ.bCoopMute = True; e('place(70,0,70)'); a.g.MPZ.bCoopMute = None; check('nothing is sent while the mod rebuilds by itself', a.g.take() == '')
b.L.execute('MPZ.PlumbSync.Uninstall()'); b.L.eval('place(1,2,3)'); check('stopped: nothing is sent, nothing received', b.g.take() == '' and b.g.MPZ.Coop.H.PIPE is None)
a, b = Game(100), Game(5000); [x.g.node(2, 80, 1, 80) for x in (a, b)]; a.L.eval('P:PlumbingAddPipe(at(2,80,80), at(1,50,0))'); m = a.g.take(); r = b.g.recv(m)
check('a junction of the saved zoo, joined to nothing yet', r == 'OK|PIPE|ADD' and '1 pipes' in b.text(), (m, r))
print('%d / %d reussis' % (ok, n)); raise SystemExit(ok != n)
