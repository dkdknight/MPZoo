"""A selection of fences moved with a gate in it, without the game: the game's change list does not tell the gate, so the same selection is moved here
by the game's own function, and what comes out is compared. The message itself stays whole: the host passes it on.      python selmove_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); RES = []; s = open(os.path.join(HERE, 'dev', 'coop.lua'), encoding='utf8').read().replace('\r\n', '\n')
def check(n, c, i=''): RES.append(bool(c)); print('%s %-86s %s' % ('PASS' if c else 'FAIL', n, '' if c else i), flush=True)
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('''HD, tVolPrev, bStop, bRemote = {}, {}, false, false
local mt = {} mt.__index = { GetX = function(v) return v[1] end, GetY = function(v) return v[2] end, GetZ = function(v) return v[3] end, Length = function(v) return math.sqrt(v[1]^2 + v[2]^2 + v[3]^2) end }
mt.__add = function(a, b) return V(a[1] + b[1], a[2] + b[2], a[3] + b[3]) end mt.__sub = function(a, b) return V(a[1] - b[1], a[2] - b[2], a[3] - b[3]) end
V = function(x, y, z) return setmetatable({ x, y, z }, mt) end
package.loaded.Vector3 = { new = function(_, x, y, z) return V(x, y, z) end }
v3 = function(v) return v[1] .. "," .. v[2] .. "," .. v[3] end pv = function(q) local x, y, z = q:match("^([^,]+),([^,]+),([^,>]+)") return V(tonumber(x), tonumber(y), tonumber(z)) end
decList = function(t) return t end HD.gateEdit = function() return "edit" end
at = function(a, b) return math.abs(a[1] - b[1]) < 0.05 and math.abs(a[2] - b[2]) < 0.05 and math.abs(a[3] - b[3]) < 0.05 end
local function obj(d) return { d = d, GetAllData = function(o) return o.d end } end
-- three posts in a row, two panels, a gate in the first; the third post stays
function zoo(gx) P = { obj{ vPos = V(0, 0, 0) }, obj{ vPos = V(4, 5, 0) }, obj{ vPos = V(8, 0, 0) } } GATE = obj{ sPropName = "HabitatGate", vPos = V(2 + (gx or 0), 0, 0), vDir = V(1, 0, 0) }
  Q = { obj{ vBasePosStart = P[1].d.vPos, vBasePosEnd = P[2].d.vPos, nWorldHeightStart = 3, nWorldHeightEnd = 8, oAttachedProp = GATE }, obj{ vBasePosStart = P[2].d.vPos, vBasePosEnd = P[3].d.vPos, nWorldHeightStart = 8, nWorldHeightEnd = 3 } } end
function existing(id) for _, o in ipairs(id:sub(1, 1) == "P" and P or Q) do local d = o.d if id == (d.vPos and "P" .. v3(d.vPos) or "Q" .. v3(d.vBasePosStart) .. ">" .. v3(d.vBasePosEnd)) then return o end end error("no fence at " .. id) end
-- what the game does: the posts on the ground stay on it, the one above follows the height too
local function pull(p, m, sel) if not sel.tControlPosts[p] then return p.d.vPos end return V(p.d.vPos[1] + m[1], p.d.vPos[2] + (p == P[2] and m[2] or 0), p.d.vPos[3] + m[3]) end
function result(m, sel) local a, b, c = pull(P[1], m, sel), pull(P[2], m, sel), pull(P[3], m, sel)
  return { [Q[1]] = obj{ vBasePosStart = a, vBasePosEnd = b, nWorldHeightStart = 3, nWorldHeightEnd = b[2] + 3 + (WRONG or 0) }, [Q[2]] = obj{ vBasePosStart = b, vBasePosEnd = c, nWorldHeightStart = b[2] + 3, nWorldHeightEnd = 3 } }, { [P[1]] = obj{ vPos = a }, [P[2]] = obj{ vPos = b } } end
hb = { MultiSelectMove = function(_, sel, m, e) SEL, M, CALLS = sel, m, (CALLS or 0) + 1 OUTQ, OUTP = result(m, sel) return "moved" end }
api = { world = { GetWorldAPIs = function() return { habitatboundary = hb } end } }
bcl = { GetChangedPanels = function() return OUTQ end, GetChangedNewControlPosts = function() return OUTP end }
function message(x, y) local sel = { tControlPosts = { [P[1]] = true, [P[2]] = true } } local q, p = result(V(x, y, 0), sel) local a12, a13 = {}, {}
  for o, n in pairs(q) do local d = {} for k, v in pairs(n.d) do d[k] = v end if o == Q[1] then d.vGate = V(2 + x, 0, 0) d.nMoveY = y end a13[#a13 + 1] = "Q" .. v3(o.d.vBasePosStart) .. ">" .. v3(o.d.vBasePosEnd) a13[#a13 + 1] = d end
  for o, n in pairs(p) do a12[#a12 + 1] = "P" .. v3(o.d.vPos) a12[#a12 + 1] = n.d end return { [12] = a12, [13] = a13 } end
function size(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
function go(a) CALLS, SEL, M = 0, nil, nil local ok, r = pcall(HD.selMoved, a, hb, bcl, existing, at) return tostring(ok) .. " " .. tostring(r), CALLS end''')
i = s.index('HD.selMoved = function('); L.execute(s[i:s.index('\nend\n', i) + 5])
L.execute('zoo()'); r, n = L.eval('go(message(3, 2))')
check('the selection is moved by the function of the game, once', r == 'true true' and n == 1, (r, n))
check('its gate, its two posts, the panel between them; the panel at the edge only follows', L.eval('SEL and SEL.tAttachableProps[GATE] and size(SEL.tControlPosts) == 2 and size(SEL.tPanels) == 1 and SEL.tPanels[Q[1]]'))
check('pulled as far as the player did, height too', L.eval('M[1] == 3 and M[2] == 2 and M[3] == 0'))
r, n = L.eval('go((function() local a = message(3, 2) for _, d in ipairs(a[13]) do if type(d) == "table" then d.nMoveY = nil end end return a end)())'); check('the height not told: not the same fence, refused (the zoo is sent)', r.startswith('false') and 'not the same' in r, r)
r, n = L.eval('go((function() local a = message(3, 2) WRONG = 1 return a end)())'); check('a fence that comes out higher: refused', r.startswith('false') and 'not the same' in r, r); L.execute('WRONG = nil')
r, n = L.eval('go((function() local a = message(0, 0) return a end)())'); check('a panel changed where it stands: not a move, as before', r == 'true nil' and n == 0, (r, n))
L.execute('zoo(0.2)'); r, n = L.eval('go(message(0, 0))'); check('... its gate a little beside the other one: still not a move', r == 'true nil' and n == 0, (r, n))
r, n = L.eval('go({ [12] = "", [13] = "" })'); check('a gate alone along its fence is not for this one', r == 'true nil' and n == 0, (r, n))
i = s.index('-- How far a selection of fences is pulled'); L.execute(s[i:s.index('\nend\n', i) + 5])
L.execute('zoo() E = { oHabitatBoundaryChangeList = "list" } R = hb:MultiSelectMove({ tControlPosts = {} }, V(1, 6, 1), E)'); check('the height is noted for its change list', L.eval('HD.selLast.y == 6 and HD.selLast.b == "list" and R == "moved"'))
L.execute('bRemote = true hb:MultiSelectMove({ tControlPosts = {} }, V(1, 9, 1), E) bRemote = false'); check('... not when it is the change of another player', L.eval('HD.selLast.y == 6'))
i = s.index('local function applyBarrier('); f = s[i:s.index('\nend\n', i)]; k = f.index('a = {} for k, v in pairs(tMsg)'); check('the message stays whole for the other guests', 'a[' not in '\n'.join(l for l in f[:k].split('\n') if not l.strip().startswith('--')))
print('%d / %d reussis' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
