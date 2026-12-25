"""The infrastructures of a zoo on two PCs: a power producer, a water treatment, a filter, a temperature regulator, the entrances. Each
setting is changed with the call its window makes, by the host then by the guest, and read in the other game.
    python parc2_test.py   (a game running through the lobby)"""
import sys, time
from tlib import *
from water_test import ground, run
for pc in (1, 2):
    if 'session=true' not in val(pc, 'MPZ.Link.State()'): sys.exit('PC%d: no running session' % pc)
W = "local W=api.world.GetWorldAPIs() local P=W.park "
def fn(body): return "(function() %s %s end)()" % (W, body)
LISTS = "local t={} for _,n in ipairs({'GetUIPowerListData','GetUIWaterListData','GetUIPondFilterListData','GetUIWaterTemperatureRegulatorListData'}) do for e,x in pairs(P[n](P) or {}) do local k=MPZ.SetSync.PeekKey(e) if k then t[#t+1]={k=k,e=e,x=x,n=n} end end end table.sort(t,function(a,b) return a.k<b.k end) "
ALL = fn(LISTS + "local r={} for _,i in ipairs(t) do r[#r+1]=i.n:sub(6,12)..':'..tostring(i.x.sType)..':'..tostring(P:GetUtilityActive(i.e)) end return #r..' '..table.concat(r,' ')")
s0 = val(2, 'MPZ.Link.nSyncs')
n0 = val(1, ALL).split()[0]
# one of each, placed as the scenery tool does, by each player in turn (another place when the ground there does not suit)
for i, name in enumerate(('fac_utility_powergenerator_standard', 'fac_utility_waterfilter', 'fac_utility_pondfilter')):
    pc = i % 2 + 1
    for dx in (0, -60, 60):
        x, z = 330 + dx, -250 - 30 * i
        r = run(pc, 'sFac', 't_fac.lua', "MPZ.tFac={sName='%s',x=%s,y=%s,z=%s,nAct=0}" % (name, x, ground(pc, x, z), z), 30)
        if r.startswith('DONE'): break
    check('%s placed by PC%d' % (name, pc), r.startswith('DONE'), r[:120])
time.sleep(6)
a, b = both(ALL); print('   ', a[:400]); check('the same infrastructures on both PCs, on and off, more than before', a == b and a[:1].isdigit() and n0.isdigit() and int(a.split()[0]) > int(n0), '' if a == b else (a[:200], b[:200]))
N = int(a.split()[0]) if a.split()[0].isdigit() else 0
for pc in (1, 2):
    if N == 0: break
    lua(pc, W + LISTS + "MPZ.nWas=P:GetUtilityActive(t[1].e) and 1 or 0 P:SetUtilityActive(t[1].e, MPZ.nWas==0) return 1", 4); time.sleep(3)
    x, y = both(ALL); check('one turned on or off by PC%d: the same' % pc, x == y and x != a, (x[:120], y[:120]))
    lua(pc, W + LISTS + "P:SetUtilityActive(t[1].e, MPZ.nWas==1) return 1", 4); time.sleep(3)
    x, y = both(ALL); check('... and back', x == y == a, (x[:120], y[:120]))
check('the zoo was not sent again', val(2, 'MPZ.Link.nSyncs') == s0)
s = both("MPZ.Coop.tStats.nError..' '..MPZ.Coop.tStats.nRefused"); check('no error, nothing refused', s == ('0 0', '0 0'), s)
sys.exit(0 if summary(time.time()) else 1)
