"""Two PCs: the wear of the barriers and the animals that get out are the host's, in both games.
  python escape2_test.py   (a game running: host PC 1, guest PC 2, through the lobby)"""
import time, sys, re
from tlib import *
for pc in (1, 2):
    if 'session=true' not in val(pc, 'MPZ.Link.State()'): sys.exit('PC%d: no running session' % pc)
W = "local W=api.world.GetWorldAPIs() local A,B=W.animals,W.habitatboundary "
LAND = "local h for _,x in ipairs(W.habitat:GetHabitats()) do local t=W.habitat:GetAnimalsInHabitat(x) or {} if not h and #t>0 and not W.habitat:IsAquarium(x) then h=x end end "
PAN = LAND + "local L={} for _,p in ipairs(MPZ.FenceSync.Panels(true)) do local ok,s=pcall(function() return p.d.vBasePosStart end) L[#L+1]=p end table.sort(L,function(a,b) local p,q=a.d.vBasePosStart,b.d.vBasePosStart if math.abs(p:GetX()-q:GetX())>0.05 then return p:GetX()<q:GetX() end return p:GetZ()<q:GetZ() end) "
def fn(s): return "(function() %s end)()" % (W + s)
WEAR = fn(PAN + "local r={} for i,p in ipairs(L) do if p.n<0.8 then r[#r+1]=i..'='..string.format('%.2f',p.n) end end return #L..' '..table.concat(r,' ')")
def until(name, expr, ok, sec=40):
    t = time.time(); a, b = both(expr)
    while not ok(a, b) and time.time() - t < sec: time.sleep(3); a, b = both(expr)
    return check(name, ok(a, b), (a[:150], b[:150]))
lua(1, W + PAN + "for _,p in ipairs(L) do MPZ.FenceSync.SetProp(p.o,1) end return 1", 5)
until('clotures neuves dans les deux jeux', WEAR, lambda a, b: a == b and '=' not in a)
lua(1, W + PAN + "MPZ.FenceSync.SetProp(L[3].o,0.3) MPZ.FenceSync.SetProp(L[7].o,0.5) return 1", 5)
until('usure de l\'hote recopiee chez l\'invite', WEAR, lambda a, b: '3=0.3' in b and re.search(r'7=0\.[5-7]', b))   # (a mechanic of the host may be mending the second one already)
lua(2, W + PAN + "B:RepairPanel(L[3].o) return 1", 5); time.sleep(12); a, b = both(WEAR); print('   apres RepairPanel de l\'invite', a, '/', b)
check('cloture reparee par l\'invite : reparee chez les deux', not re.search(r'\b3=', a) and not re.search(r'\b3=', b), (a, b))
lua(2, W + PAN + "MPZ.FenceSync.SetProp(L[5].o,0.1) return 1", 5); until('usure propre a l\'invite : effacee', WEAR, lambda a, b: '5=' not in b, 60)
# an escape: the habitat's barriers fall to pieces, the animals find their way out
lua(1, W + LAND + "A:SetEnableEscapes(true) for _,p in ipairs(MPZ.FenceSync.Panels(true)) do MPZ.FenceSync.SetProp(p.o,0) end return 1", 5)
OUT = fn("local r={} for _,e in pairs(W.animalsDataHelpers:GetAllAnimalEntities()) do if A:IsEscaped(e) and not A:IsAnimalBoxed(e) then r[#r+1]=tostring(A:EntityIDToAnimalGUID(e)) end end return table.concat(r,' ')")
def pos(pc, g): 
    s = val(pc, fn("for _,e in pairs(W.animalsDataHelpers:GetAllAnimalEntities()) do if tostring(A:EntityIDToAnimalGUID(e))=='%s' then local p=W.transform:CalculateWorldPosition(A:GetAnimalVisual(e)) return string.format('%%.2f %%.2f %%s',p:GetX(),p:GetZ(),tostring(A:IsEscaped(e))) end end return 'none'" % g), 3)
    m = re.match(r'(\S+) (\S+) (\w+)$', s); return (float(m[1]), float(m[2]), m[3]) if m else None
t = time.time(); g = ''; shown = 0
while time.time() - t < 600 and not g:
    g = val(1, OUT, 3); g = g if '-' in g or len(g) > 20 else ''
    if not g:
        # the host's mechanics mend the barriers meanwhile: they are kept broken, and what they had mended is told once a minute
        n = val(1, fn("local n,m=0,0 for _,p in ipairs(MPZ.FenceSync.Panels(true)) do m=m+1 if p.n>0.2 then n=n+1 end MPZ.FenceSync.SetProp(p.o,0) end local r={} for _,e in pairs(W.animalsDataHelpers:GetAllAnimalEntities()) do local q=W.transform:CalculateWorldPosition(A:GetAnimalVisual(e)) r[#r+1]=A:GetSpecies(e)..(A:IsAlive(e) and '' or '(dead)')..string.format(' %.0f,%.0f',q:GetX(),q:GetZ()) end return n..'/'..m..' mended; escapes on: '..tostring(A.GetEnableEscapes and A:GetEnableEscapes())..'; '..table.concat(r,' ; ')"), 3)
        if time.time() > shown + 60: shown = time.time(); print('   %.0f s: %s' % (shown - t, n[:400]), flush=True)
        time.sleep(4)
g = g.split()[0] if g else ''; check('un animal s\'echappe chez l\'hote', bool(g), '%s en %.0f s' % (g[:8], time.time() - t))
if g:
    # the copy walks to where the animal is, then follows it: the way there is not counted (a minute at most)
    t = time.time(); d0 = None
    while time.time() - t < 60 and (d0 is None or d0 > 5):
        a, b = pos(1, g), pos(2, g)
        if not a or not b: break
        d0 = ((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2) ** 0.5
    check('la copie rejoint l\'animal echappe', d0 is not None and d0 <= 5, '%.1f m apres %.0f s' % (d0 if d0 is not None else -1, time.time() - t))
    # a running animal is seen a second or two late: the copy is measured against the path of the host's, not one point
    def seg(p, u, v):
        dx, dy = v[0] - u[0], v[1] - u[1]; n = dx * dx + dy * dy
        k = 0 if n == 0 else max(0, min(1, ((p[0] - u[0]) * dx + (p[1] - u[1]) * dy) / n))
        return ((p[0] - u[0] - k * dx) ** 2 + (p[1] - u[1] - k * dy) ** 2) ** 0.5
    ds = []; t = time.time(); path = []
    while time.time() - t < 90:
        a, b = pos(1, g), pos(2, g)
        if not a or not b or a[2] != 'true': break
        path = (path + [a])[-4:]
        ds.append(min([seg(b, path[i], path[i + 1]) for i in range(len(path) - 1)] or [seg(b, a, a)]))
        print('   hote %s  invite %s  ecart au chemin %.1f m' % (a, b, ds[-1]))
    d = sorted(ds); check('l\'invite voit l\'animal echappe au meme endroit', len(d) >= 3 and d[len(d) // 2] < 5, 'ecart median %.1f m sur %d mesures' % (d[len(d) // 2] if d else -1, len(d)))
lua(1, W + "for _,p in ipairs(MPZ.FenceSync.Panels(true)) do MPZ.FenceSync.SetProp(p.o,1) end return 1", 5); until('clotures remises a neuf partout', WEAR, lambda a, b: a == b and '=' not in a)
same_parts('pieces identiques'); check('les deux jeux tiennent', alive(1) and alive(2)); print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
