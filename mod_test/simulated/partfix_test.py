"""Offline test: a guest's zoo in which a few things are missing, stand elsewhere or are too many is put right piece by piece, without a load, and
goes on in step afterwards (the numbers of what was given again are known to both sides). Three players, the real link.lua, coop.lua and driftsync.lua.
    python partfix_test.py"""
import os, sys
sys.argv = sys.argv[:1]
HERE = os.path.dirname(os.path.abspath(__file__))
exec(open(os.path.join(HERE, 'random_test.py'), encoding='utf-8').read().split("if __name__ == '__main__':")[0].replace('__file__', repr(os.path.join(HERE, 'random_test.py'))))
MOCK += r'''
W.scenery_puppets = any() W.scenery_puppets.PlacementIDToEntityID = function(_, id) return PARK.parts[id] and id or nil end
W.placement.HasCommittedData = function(_, id) return PARK.parts[id] ~= nil end
-- the entrance of a burrow: allowed only once it was set down again after its preview was made (real game, 26/12/2026)
local st0, cc0 = O.SetTransform, U.CanCommitPreview
O.SetTransform = function(o, t) st0(o, t) if CUR_PT then o.c.after = true end end
U.CanCommitPreview = function(pt)
  local b = cc0(pt)
  if b then for _, c in ipairs(pt.cl.h.t) do if c.s == "burrow" and c.kind ~= "D" and not c.after then return false end end end
  return b
end
function edit(sKind, id, x, z) local v = V:new(x, 0, z)  -- a player's own change
  local h = W.editors:CreateUndoOperationsHierarchy()
  if sKind == "D" then h:DestroyExistingPart(id)
  else local c = sKind == "M" and h:EditExistingPart(id, 0, 0) or h:CreateNewPart(id, 0) local o, t = h:StartEditingPart_Scenery(c), { q = { GetF = function() return V:new(0, 0, 1) end, GetU = function() return V:new(0, 1, 0) end }, v = v } o:SetTransform(t) AGAIN = function() o:SetTransform(t) end end
  MODE = "Tool" T9 = { cl = h:GetFullUndoChangeList(), again = AGAIN } AGAIN = nil
end
local frame1 = frame
function frame(dt)
  frame1(dt)
  if T9 then
    if not T9.pt then local _, pt = api.undo.PreviewChangeList(T9.cl) T9.pt = pt if pt and T9.again then T9.again() end
    elseif api.undo.CanCommitPreview(T9.pt) then api.undo.CommitPreview(T9.pt) T9 = nil MODE = "Select" api.undo.Checkpoint({}) end
  end
end
function find(s) for id, x in pairs(PARK.parts) do if x == s then return id end end end
'''
DRIFT = open(os.path.join(DEV, 'driftsync.lua'), encoding='utf-8').read()
def drill(G, frames, loads):
    for L in G.values(): L.execute(DRIFT)
    zoo = lambda k: G[k].eval('zoo()').split()
    said = lambda k, s: sum(s in str(x) for x in G[k].globals().MPZ['LOG'].values())
    l0 = loads(); frames(2400)
    check('three zoos alike: nothing put right', zoo(0) == zoo(1) == zoo(2) and not said(1, 'put right piece') and not said(2, 'put right piece'))
    G[1].execute(r'''local t = {} for id in pairs(PARK.parts) do t[#t + 1] = id end table.sort(t)
      GONE = PARK.parts[t[3]] PARK.parts[t[3]] = nil PARK.parts[t[7]] = nil
      PARK.parts[t[10]] = PARK.parts[t[10]]:gsub(";(%d+%.%d+)$", ";777.0000") PARK.parts[400] = "rock;900.0000;0.0000;900.0000"''')
    gone = G[1].globals().GONE
    G[0].globals().S = gone; G[0].execute('SCALE = { [find(S)] = 1.6 }')
    check('two things missing, one elsewhere, one too many', len(set(zoo(0)) ^ set(zoo(1))) == 5, len(set(zoo(0)) ^ set(zoo(1))))
    for _ in range(12):
        frames(600)
        if zoo(1) == zoo(0): break
    if os.environ.get('DBG'): print([w for w in WIRE if 'WHERE' in w[2] or 'DRIFT' in w[2]][:6], list(G[0].globals().MPZ['LOG'].values())[-8:], list(G[1].globals().MPZ['LOG'].values())[-8:])
    check('put right within minutes', zoo(1) == zoo(0), sorted(set(zoo(0)) ^ set(zoo(1))))
    G[1].globals().S = gone; check('... at the size it has at the host', G[1].eval('SCALE and SCALE[find(S)]') == 1.6)
    check('... without a load, and the other guest untouched', loads() == l0 and zoo(2) == zoo(0), loads())
    G[0].globals().S = gone; G[0].execute('edit("M", find(S), 500, 500)'); frames(200)
    check('the host moves a thing that was given again: moved everywhere', zoo(0) == zoo(1) == zoo(2) and '500.0000;0.0000;500.0000' in ' '.join(zoo(1)))
    s = [x for x in zoo(1) if x.endswith(';500.0000;0.0000;500.0000')][0]
    G[1].globals().S = s; G[1].execute('edit("D", find(S))'); frames(200)
    check('the guest takes it away: gone everywhere', s not in zoo(0) and zoo(0) == zoo(1) == zoo(2))
    G[1].execute('edit("P", "lamp", 610, 610)'); frames(200)
    check('the guest places something new: everywhere', zoo(0) == zoo(1) == zoo(2) and 'lamp;610.0000;0.0000;610.0000' in zoo(2))
    G[1].execute('edit("P", "burrow", 620, 620)'); frames(300)
    check('the guest places the entrance of a burrow: everywhere', zoo(0) == zoo(1) == zoo(2) and 'burrow;620.0000;0.0000;620.0000' in zoo(2), sorted(set(zoo(0)) ^ set(zoo(1))))
    check('... with nothing left over, and no load', G[0].eval('MPZ.Coop.HD.tDown == nil') and loads() == l0)
    check('no crash', not any(list(L.globals().CRASHES.values()) for L in G.values()))
for seed in (1, 2, 3): run(seed, 40, 0, 0, 0)
print('%d / %d' % (sum(RES), len(RES))); sys.exit(0 if all(RES) else 1)
