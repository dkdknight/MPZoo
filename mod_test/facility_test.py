"""A game: buildings of another player are placed and removed again and again while the list of the facilities is read at every frame, as the
window of the facilities and the mod do. The game reads what is written on a building, and stopped on one still being made.
  python facility_test.py [pcs, 12 by default] [rounds] [old]   (a shared zoo is open; "old": without the protection, the game stops)"""
import sys, time
from tlib import *
PCS = [int(c) for c in (sys.argv[1] if len(sys.argv) > 1 else '12')]
N = int(sys.argv[2]) if len(sys.argv) > 2 else 60
OLD = 'old' in sys.argv
LOOP = """MPZ.bCoopMute=true MPZ.bFacilityOld=%s MPZ.nFac,MPZ.nFacRead,MPZ.sFac=0,0,'running' local W=api.world.GetWorldAPIs()
local function idle() return not (api.undo.IsBusy() or api.undo.IsPreviewingChangeList() or MPZ.Coop.bBusy) end
MPZ.tTasks[#MPZ.tTasks+1]=api.task.Spawn(function() while MPZ.sFac=='running' do for _ in pairs(W.facilities:GetUIFacilityData()) do MPZ.nFacRead=MPZ.nFacRead+1 end if api.task.YieldFrame() then return end end end)
MPZ.tTasks[#MPZ.tTasks+1]=api.task.Spawn(function() for i=1,%d do
MPZ.Coop.Local('PLACE|'..(7000000+i)..'|'..({'FAC_Guest_Toilet','FAC_Staff_Keeper_Hut'})[1]..'|20|2.25|-392|1|0|0|0|1|0|1')
for _=1,20 do if api.task.YieldFrame() then return end end while not idle() do if api.task.YieldFrame() then return end end
for _=1,%d do if api.task.YieldFrame() then return end end
if api.undo.CanUndo() then api.undo.Undo() end
for _=1,20 do if api.task.YieldFrame() then return end end while not idle() do if api.task.YieldFrame() then return end end
MPZ.nFac=i end MPZ.sFac='done' end) return 'ok'""".replace('\n', ' ') % ('true' if OLD else 'false', N, 5)
t0 = time.time(); p0 = {p: val(p, PARTS) for p in PCS}
for p in PCS: print('  ', p, lua(p, LOOP, 5)[0][:200])
while time.time() - t0 < 420:
    time.sleep(8); r = [(p, alive(p), val(p, "MPZ.nFac..' '..MPZ.sFac")) for p in PCS]; print('   %3.0f s' % (time.time() - t0), r, flush=True)
    if all(not a or 'done' in s for _, a, s in r): break
for p in PCS:
    a = alive(p); check('PC%d holds through %d buildings, the list read at every frame' % (p, N), a and val(p, 'MPZ.sFac') == 'done', val(p, 'MPZ.nFac') if a else 'stopped')
    if a: print('     ', val(p, "'read '..MPZ.nFacRead..', shown again '..tostring(MPZ.GuestSync.nHeld)..', errors '..MPZ.Coop.tStats.nError..' '..tostring(MPZ.GuestSync.sErr)")); lua(p, 'MPZ.bCoopMute=false return 1', 2); check('PC%d: the zoo is as before' % p, val(p, PARTS) == p0[p], (p0[p], val(p, PARTS)))
summary(t0); sys.exit(0 if all(r[1] for r in RES) else 1)
