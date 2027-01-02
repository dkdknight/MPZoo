"""One PC only: how the game itself treats a change that the cash does not cover (what coop.lua, HD.purse, relies on).
  MPZ_ONLY_PC=2 python purseprobe_test.py [path]    (the game on its main menu; path: only a path and a building)"""
import os, sys, time
sys.path.insert(0, os.environ.get('MPZ_TESTS') or os.path.dirname(os.path.abspath(__file__)))
from tlib import *
src = open(os.path.join(HERE, 'multi_test.py'), encoding='utf8').read().split('# 1. lobby with three players')[0]
exec(src[src.index('import socket'):])
g = Fake('Script')
lua(1, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(1, ('host', test_save(), '')); time.sleep(2); g.connect(); g.pump(2)
page(1, ('start',)); dt, r = wait(1, "MPZ.Link.State()", 'state=idle session=true', 240, g)
check('la partie demarre', dt is not None, r); SY = val(1, 'MPZ.Link.nSyncs')
if dt is None: sys.exit('no session')
g.pump(8)
PROBE = r"""MPZ.sProbe = '' local function L(s) MPZ.sProbe = MPZ.sProbe .. s .. ' ;; ' MPZ.log('PROBE ' .. s) end
local W = api.world.GetWorldAPIs() local m, PL = W.money, W.placement local V, TQ, Q = require('Vector3'), require('TransformQ'), require('Quaternion')
m:SetUnlimitedCash(false)
local U = api.undo local function cash() return tostring(m:GetCash()) end
local function prev(c, tag)
  while U.IsPreviewingChangeList() or U.IsBusy() do coroutine.yield() end
  local cl = c:GetFullUndoChangeList() local w, p = U.PreviewChangeList(cl)
  while w == nil or p == nil do coroutine.yield() w, p = U.PreviewChangeList(cl) end
  while not U.IsOperationComplete(w) do coroutine.yield() end
  local b, n = U.CanCommitPreview(p), 0 while b == nil and n < 300 do coroutine.yield() n = n + 1 b = U.CanCommitPreview(p) end
  local r = {} for k, v in pairs(U.GetCommitFailReasons(p) or {}) do if v then r[#r + 1] = tostring(k) end end
  local ok, a = pcall(function() return c:CanAfford() end)
  L(tag .. ': can=' .. tostring(b) .. ' only=' .. tostring(U.IsOnlyTooExpensiveReason(p)) .. ' why=' .. table.concat(r, ',') .. ' afford=' .. tostring(ok) .. '/' .. tostring(a) .. ' cash=' .. cash())
  return b, p
end
local function lift(c, p, tag)
  m:SetCash(1000000) local b0, a0 = U.CanCommitPreview(p), select(2, pcall(function() return c:CanAfford() end))
  local n = 0 while not U.CanCommitPreview(p) and n < 120 do coroutine.yield() n = n + 1 end
  L(tag .. ' lifted: same frame can=' .. tostring(b0) .. ' afford=' .. tostring(a0) .. ', can=' .. tostring(U.CanCommitPreview(p)) .. ' after ' .. n .. ' frames')
  if U.CanCommitPreview(p) then
    local w = U.CommitPreview(p) local c1 = cash() local n2 = 0 while not U.IsOperationComplete(w) do coroutine.yield() n2 = n2 + 1 end
    L(tag .. ' committed: cash at once ' .. c1 .. ', complete after ' .. n2 .. ' frames ' .. cash()) for _ = 1, 30 do coroutine.yield() end L(tag .. ' later ' .. cash()) U.Checkpoint({})
  else local w = U.CancelPreview(p) while not U.IsOperationComplete(w) do coroutine.yield() end end
end
local function run()
  m:SetCash(-5000) L('negative cash read back ' .. cash())
  local at for id = 1, 20000 do local s = PL:GetPartResourceName(id) if s and s:lower():find('^bush') then local e = W.scenery_puppets:PlacementIDToEntityID(id) if e then at = { s, W.transform:CalculateWorldPosition(e) } break end end end
  if not at then L('no bush') return end
  L('a ' .. at[1])
  local function new(dx)
    local c, t = W.editors:CreateUndoOperationsHierarchy(), api.entity.CreateRequestCompletionToken() local o = c:CreateNewPart(at[1], t)
    while not api.entity.HaveRequestsCompleted(t) do coroutine.yield() end
    o = c:StartEditingPart_Scenery(o) local v = V:new(at[2]:GetX() + dx, at[2]:GetY(), at[2]:GetZ()) o:SetTransform(TQ.FromOrPos(Q.FromYawPitchRoll(V:new(0, 0, 0)), v), {}) c:SetCashPos(v)
    return c, o:GetPlacementPartID()
  end
  local ids = {}
  for i, n in ipairs({ 1, -3000 }) do m:SetCash(n) local c, id = new(i) ids[i] = id local b, p = prev(c, 'place with ' .. n) lift(c, p, 'place') L('there ' .. tostring(PL:GetPartResourceName(id))) end
  for i, n in ipairs({ 1, -3000 }) do
    if PL:GetPartResourceName(ids[i]) then
      m:SetCash(n) local c = W.editors:CreateUndoOperationsHierarchy() local cp = c:CreateCompositeObject({}) c:AddPartsToCompositeObject(cp, c:StartEditingParts_Scenery({ c:DestroyExistingPart(ids[i]) })) cp:Destroy()
      local b, p = prev(c, 'delete with ' .. n) lift(c, p, 'delete') L('there ' .. tostring((PL:GetPartResourceName(ids[i]))))
    end
  end
  m:SetCash(1000000) L('END')
end
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function() local co = coroutine.create(run) while true do local ok, e = coroutine.resume(co) if not ok then L('ERROR ' .. tostring(e) .. ' END') break end if coroutine.status(co) == 'dead' then break end if api.task.YieldFrame() then break end end end)
return 'probing'"""
if 'path' not in sys.argv:
    print(lua(1, PROBE, 4)[0]); t = time.time()
    while time.time() - t < 60:
        g.pump(2); r = val(1, 'MPZ.sProbe', 3)
        if r.rstrip(' ;').endswith('END'): break
    print(r.replace(' ;; ', '\n'))
    check('le jeu revoit son refus des que la caisse change, et debite ensuite', r.count('same frame can=true') == 4, r[-200:])
lua(1, 'api.world.GetWorldAPIs().money:SetUnlimitedCash(false) return 1', 2)
# ---- the messages of a guest, the cash of the host nearly empty
g.sims = []; on = g.on
def seen(f):
    if f.startswith('SIM|'): g.sims.append(float(f.split('|')[3]))
    on(f)
g.on = seen
W0 = "api.world.GetWorldAPIs()"
def cash(): return float(val(1, "%s.money:GetCash()" % W0))
def put(n): lua(1, "%s.money:SetCash(%d) return 1" % (W0, n), 2); g.pump(1.5)
AT = val(1, "(function() local W=%s for id=1,20000 do local s=W.placement:GetPartResourceName(id) if s and s:lower():find('^bush') then local p=W.transform:CalculateWorldPosition(W.scenery_puppets:PlacementIDToEntityID(id)) return string.format('%%s %%.3f %%.3f %%.3f',s,p:GetX(),p:GetY(),p:GetZ()) end end end)()" % W0).split()
name, x, y, z = AT[0], *[float(v) for v in AT[1:]]; key = [0]
def tell(s, head, sec=12):
    key[0] += 1; n = len(g.got); g.send('%s\x1fabc:%d' % (s, key[0])); t = time.time()
    while time.time() - t < sec:
        g.pump(0.3)
        for a in g.got[n:]:
            if re.match(r'(OK|REFUSED|ERROR)\|' + head, a): return a
    return 'no answer'
def there(ids): return val(1, "(function() local n=0 for _,i in ipairs({%s}) do if %s.placement:GetPartResourceName(i) then n=n+1 end end return n end)()" % (','.join(ids), W0))
if 'path' not in sys.argv:
    put(100); g.sims.clear()
    r = tell('PARTS|' + '\x1e'.join('\x1d'.join(['PLACE', str(800001 + i), name.swapcase() if i == 0 else name] + ['%.3f' % v for v in (x + 3 + i % 5, y, z + 3 + i // 5, 0, 0, 1, 0, 1, 0, 1)]) for i in range(10)), 'PARTS')
    ids = re.findall(r':(\d+)', r); c = cash(); check('dix plantes d\'un invite, 100 en caisse : faites', r.startswith('OK|') and len(ids) == 10 and there(ids) == '10', r)
    check('... payees : la caisse passe sous zero', c < 100 - 1000, c)
    c0 = cash(); r = tell('PLACE|800020|%s|%.3f|%.3f|%.3f|0|0|1|0|1|0|1' % (name, x + 3, y, z + 6), 'PLACE'); one = r.split('|')[-1]; c1 = cash(); check('un objet de plus avec une caisse negative', r.startswith('OK|') and c1 < c0, (r, c0, c1))
    r = tell('DELETE|' + ','.join('%s~%s' % (i, name) for i in ids + [one]), 'DELETE'); check('retires, toujours sans argent', r.startswith('OK|') and there(ids + [one]) == '0', r)
D = (20 - 476.376251, 2.5, -404 + 27.4977074)
bp = 'BLUEPRINT|/run/Blueprints/Facilities/NO_Facility_TradeCentre_01.blueprint|%.4f|%.4f|%.4f|0.997664809|0|-0.0683010817|0|1.00000012|0|1|1|%.6f,%.6f,%.6f,0.0683008879,0,0' % (20, 3.477036 + D[1], -404, 386.490601 + D[0], -0.254 + D[1], -14.3740997 + D[2])
Y = "(function() local W, V = api.world.GetWorldAPIs(), require('Vector3') local _, d = W.voxelterrain:RayCastAll(V:new(%s, 500, %s), V:new(0, -1, 0), 1000) return 500 - tonumber(tostring(d)) end)()"
from path2_test import MSG
A = (87.47, -297.91, 105.47, -300.97); pm = MSG.split('|'); pm[1] = '%s,%s,%s' % (A[0], val(1, Y % A[:2]), A[1]); pm[2] = '%s,%s,%s' % (A[2], val(1, Y % A[2:]), A[3]); pm = '|'.join(pm)
for what, s, head in (('un chemin', pm, 'PATH'), ('un batiment', bp, 'BLUEPRINT')):
    put(5000000); r = tell(s, head, 30); rich = 5000000 - cash(); k0 = key[0]; ok = r.startswith('OK|'); print('   %s, riche : %s, %.0f' % (what, r[:120], rich))
    check('%s : il coute quelque chose' % what, rich > 1000, rich)
    if not ok: check(what + ' : l\'endroit ne va pas, rien n\'est prouve', False, r[:200]); continue
    g.send('UNDO|abc:%d~1' % k0); g.pump(5); put(100); g.sims.clear(); r = tell(s, head, 30); c = cash(); check('%s d\'un invite, 100 en caisse : fait' % what, r.startswith('OK|'), r[:200])
    check('... au meme prix que chez un riche', abs((100 - c) - rich) < max(3500, rich * 0.1), (100 - c, rich))   # (the zoo takes in some 3000 at a time meanwhile)
g.pump(3); check('la caisse annoncee aux autres n\'a jamais monte', g.sims and max(g.sims) <= 101, (len(g.sims), max(g.sims or [0])))
check('rien ne reste prete', val(1, 'tostring(MPZ.nCashLent)') == 'nil')
r = val(1, 'tostring(MPZ.Coop.tStats.nLent)'); print('   prets :', r); r = val(1, 'MPZ.Link.State()'); check('la session continue, sans rechargement', 'state=idle session=true' in r and val(1, 'MPZ.Link.nSyncs') == SY, (r, SY))
