"""Staff work zones with three players (two PCs and a scripted third player): a part built during the game and added to a
zone reaches each game with that game's own id for it, and two guests never make the same zone uid.
python zone_test.py   (both games on their main menu)"""
import time, sys, re, subprocess
exec(open('multi_test.py', encoding='utf8').read().split('X = ')[0])
D = "H:/Planete zoo 2/mod_test/dev/"
def log2(pat):
    l = __import__('lanconf')
    return subprocess.run(['ssh', '-o', 'BatchMode=yes', l.USER + '@' + l.PC2, 'findstr /c:"%s" "H:\\Planete zoo 2\\mod_test\\dev\\out.log"' % pat], capture_output=True, text=True).stdout
def log1(pat): return [l for l in open('dev/out.log', encoding='utf8', errors='replace') if pat in l]
lua(1, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(1, ('host', __import__('tlib').test_save(), '')); time.sleep(2)
lua(2, "MPZ.N.js_push([[MPZ.open()]]) return 1", 2); page(2, ('name', 'JoueurPC2'), ('join', IP1), ('ready', '1'))
F = Fake('Robot'); F.connect(); F.pump(6)
page(1, ('start',))
dt, r = wait(2, "MPZ.Link.State()", 'session=true', 240, F); check('partie lancee a trois', dt is not None, r)
dt, r = wait(1, "MPZ.Link.State()", 'state=idle session=true', 120, F); F.pump(5)
# 1. PC 2 builds a part, then makes a zone with it
act(2, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-380"); F.pump(6)
p2 = int(val(2, 'MPZ.nLanPart')); hid = int(val(2, 'MPZ.Coop.IdsOf(1)[%d]' % p2) or 0)
check('pose du PC 2 : l\'hote la connait', hid > 0, (p2, hid))
fid = F.ids.get(hid); check('pose du PC 2 : le troisieme joueur l\'a recue', fid is not None, (hid, F.ids))
lua(2, "local S=api.world.GetWorldAPIs().staff local id=S:CreatePatrolZone() S:SetPatrolZoneName(id,'Zone PC2') S:AddPlacementPartToPatrolZone(id,%d) MPZ.tZ=id return 'ok'" % p2, 4); F.pump(6)
zl = val(1, "MPZ.ZoneSync.List()"); check('zone du PC 2 : chez l\'hote', 'Zone PC2' in zl, zl)
zp = F.last('ZONE|PART|') or ''
check('zone du PC 2 : le troisieme joueur recoit SON numero de la piece', zp.endswith('|%s' % fid), (zp, fid))
check('zone du PC 2 : l\'hote recoit SON numero de la piece', any(('recv ZONE|PART|' in l and l.strip().endswith('|%d' % hid)) for l in log1('recv ZONE|PART|')), log1('recv ZONE|PART|')[-1:] )
uid2 = (F.last('ZONE|CREATE|') or '').split('|')[-1]
check('zone du PC 2 : identifiant propre a ce joueur', re.match(r'^g[0-9a-z]{4}-\d+$', uid2) is not None, uid2)
# 2. the host builds a part and makes a zone with it: PC 2 gets its own id
act(1, "sOp='PLACE',sName='FAC_Guest_Toilet',x=20,y=2.25,z=-404"); F.pump(6)
h1 = int(val(1, 'MPZ.nLanPart')); time.sleep(2)
lua(1, "local S=api.world.GetWorldAPIs().staff local id=S:CreatePatrolZone() S:SetPatrolZoneName(id,'Zone hote') S:AddPlacementPartToPatrolZone(id,%d) return 'ok'" % h1, 4); F.pump(6)
mine2 = val(2, "(function() for mine, theirs in pairs(MPZ.Coop.IdsOf(1)) do if theirs == %d then return mine end end return 'none' end)()" % h1)
got = log2('recv ZONE|PART|')
check('zone de l\'hote : le PC 2 recoit SON numero de la piece', mine2 != 'none' and ('|%s' % mine2) in got, (mine2, got[-120:]))
check('zone de l\'hote : le troisieme joueur recoit SON numero', (F.last('ZONE|PART|') or '').endswith('|%s' % F.ids.get(h1)), (F.last('ZONE|PART|'), F.ids.get(h1)))
# 3. the third player makes a zone too: no uid clash with PC 2's
F.send('ZONE|CREATE|gzzzz-1'); F.send('ZONE|NAME|gzzzz-1|Zone Robot'); F.pump(6)
zl1, zl2 = val(1, "MPZ.ZoneSync.List()"), val(2, "MPZ.ZoneSync.List()")
check('trois zones, les memes chez l\'hote et le PC 2', zl1.startswith('3:') and zl1.split(' | ')[0] == zl2.split(' | ')[0], (zl1, zl2))
check('aucune action de zone refusee', not log1('REFUSED|ZONE') and 'REFUSED|ZONE' not in log2('REFUSED|ZONE'), (log1('REFUSED|ZONE')[-1:], log2('REFUSED|ZONE')[-200:]))
same_parts('pieces identiques')
print('%d / %d reussis' % (sum(1 for r in RES if r[1]), len(RES)))
