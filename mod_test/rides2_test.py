"""The transport rides on two PCs: one is built by the host, then its settings (open, ticket, loading
rules and name of a station) are changed by each player in turn and read in the other game.
    python rides2_test.py [Steam_Train|Monorail|Safari|RiverBoat|Suspended_Gondola] [x] [z]   (a game running through the lobby)"""
import sys, time
from tlib import *
for pc in (1, 2):
    if 'session=true' not in val(pc, 'MPZ.Link.State()'): sys.exit('PC%d: no running session' % pc)
a = sys.argv[1:]
TYPE = a[0] if a else 'Steam_Train'
X, Z = (float(a[1]), float(a[2])) if len(a) > 2 else (-420.0, -250.0)
W = "local W=api.world.GetWorldAPIs() local R=W.rides local P=MPZ.SetSync.PeekKey "
def fn(body): return "(function() %s %s end)()" % (W, body)
# every ride by the place of its stations: open or not, ticket, the rules and the name of each station
STATE = fn("""local function COL(h) local q={} for _,f in ipairs({'GetMaterialFlexiColourForTrack','GetMaterialFlexiColourForCarsOnTrack'}) do for k,t in pairs(api.track[f](h) or {}) do local v=t[1] and not t[1].bIsPattern and t[1].vColour if v then q[#q+1]=k..string.format('%.2f/%.2f',v:GetX(),v:GetY()) end end end table.sort(q) return table.concat(q,',') end
 local r={} for _,n in pairs(R:GetAllRides() or {}) do local s={} for _,e in pairs(R:GetStationsForRide(n) or {}) do
 local p=W.transform:CalculateWorldPosition(e) local l=R:GetStationLoadRules(e) or {} local k={} for x,v in pairs(l) do k[#k+1]=x..'='..(type(v)=='number' and string.format('%.3g',v) or tostring(v)) end table.sort(k)
 s[#s+1]=string.format('%.1f,%.1f',p:GetX(),p:GetZ())..'<'..tostring(api.ui2.GetEntityName(e))..'>('..table.concat(k,',')..')' end table.sort(s)
 local h=api.track.GetTrackHolder(n) r[#r+1]=tostring(api.ui2.GetEntityName(n))..' trains='..tostring(W.track:GetNumTrains(h))..' speed='..string.format('%.3g',(W.track:GetPoweredTrainsSpeed_Current_Min_Max(h)) or 0)..' colours='..COL(h)..' ticket='..tostring(R:GetTicketPrice(n))..' open='..(R:IsOpen(n) and 'open' or R:IsTesting(n) and 'testing' or 'closed')..' '..table.concat(s,' ') end table.sort(r) return #r..' '..table.concat(r,' // ')""".replace('\n', ' '))
def same(what, was=None, sec=12):
    t = time.time()
    while True:
        u, w = both(STATE)
        if u == w and u != was or time.time() - t > sec: break
        time.sleep(1.5)
    check(what, u == w and u != was and not u.startswith('ERR'), '' if u == w and u != was else '%s | %s' % (u[:260], w[:260])); return u
n0 = val(1, fn("local n=0 for _ in pairs(R:GetAllRides() or {}) do n=n+1 end return tostring(n)")); s0 = val(2, 'MPZ.Link.nSyncs')
for x, z in ((X, Z), (X, Z - 150), (330, -250), (250, -420)):
    lua(1, "MPZ.tRide={sType='%s',x=%s,z=%s,bLoop=true} return dofile('%st_ride.lua')" % (TYPE, x, z, D), 4)
    for _ in range(30):
        time.sleep(1.5); r = val(1, 'tostring(MPZ.sRide)')
        if r != 'running': break
    print('     PC1 at %g %g: %s' % (x, z, r[:200]), flush=True)
    if r.startswith('DONE'): break
check('a ride built by the host as the tools of the game do', r.startswith('DONE'), r[:200]); time.sleep(8)
u = same('the same rides, stations and rules in both games', sec=60)
for t, dz in (('Entrance', 3), ('Exit', -3)):   # (without them the game lets nobody test or open the ride)
    lua(1, "MPZ.tGateDo={s='N',sType='%s',dx=5,dz=%d} return dofile('%st_gate.lua')" % (t, dz, D), 4); time.sleep(5); print('     %s: %s' % (t, val(1, 'tostring(MPZ.sGate)')[:200]))
u = same('... with a way in and a way out', sec=20)
check('there is a ride to try', int(u.split()[0]) > 0 if u.split()[0].isdigit() else False, u[:100])
s1 = val(2, 'MPZ.Link.nSyncs'); print('     zoo sent again for the ride: %s -> %s' % (s0, s1))
# (a change of the window of the ride, made and committed as the edit mode does)
CHANGE = ("local o=api.track.GetTrackHolder(n) local h=W.editors:CreateUndoOperationsHierarchy() %s MPZ.sTr='running' MPZ.tTasks[#MPZ.tTasks+1]=api.task.Spawn(function() local U,Y=api.undo,api.task.YieldFrame "
          "while U.IsPreviewingChangeList() do if Y() then return end end local wt,pt=U.PreviewChangeList(h:GetFullUndoChangeList()) while not U.IsOperationComplete(wt) do if Y() then return end end "
          "local b,k=U.CanCommitPreview(pt),0 while b==nil and k<300 do if Y() then return end k=k+1 b=U.CanCommitPreview(pt) end if b then U.CommitPreview(pt) U.Checkpoint({}) MPZ.sTr='DONE' else U.CancelPreview(pt) MPZ.sTr='REFUSED' end end)")
FIRST = "local n,e for _,x in pairs(R:GetAllRides()) do n=x for _,y in pairs(R:GetStationsForRide(x)) do e=y break end break end "
if int(u.split()[0]) > 0 if u.split()[0].isdigit() else False:
    for pc in (1, 2):
        for what, code in (('ticket', "R:SetTicketPrice(n, %d)" % (300 + pc * 50)),
                           ('loading rules', "local l=R:GetStationLoadRules(e) l.maxWait=(l.maxWait or 30)+%d l.maxWaitEnabled=true R:SetStationLoadRules(e,l)" % (pc * 5)),
                           ('name of a station', "W.ridestation:SetStationName(W.ridestation:GetRideStationEditToken(e),'Gare %d')" % pc),
                           ('name of the ride', "api.track.SetRideName(api.track.GetTrackHolder(n),'Petit train %d')" % pc),
                           ('colour of the track', CHANGE % ("local V=require('Vector3') for k in pairs(api.track.GetMaterialFlexiColourForTrack(o)) do api.track.SetMaterialFlexiColourForTrack(h,o,k,V:new(0.%d,0.2,0.1)) break end" % (pc + 6))),
                           ('colour of the trains', CHANGE % ("local V=require('Vector3') for k,t in pairs(api.track.GetMaterialFlexiColourForCarsOnTrack(o)) do if not t[1].bIsPattern then api.track.SetMaterialFlexiColourForCarsOnTrack(h,o,k,false,V:new(0.%d,0.3,0.1)) break end end" % (pc + 4))),
                           ('speed', CHANGE % "local c,lo,hi=W.track:GetPoweredTrainsSpeed_Current_Min_Max(o) W.track:SetPoweredTrainsSpeed(h,o,c>(lo+hi)/2 and lo or hi)"),
                           ('number of trains', CHANGE % "local lo,hi=W.track:GetMinMaxTrains(o) local c=W.track:GetNumTrains(o) W.track:SetNumTrains(h,o,c<hi and c+1 or lo)"),
                           ('tests started', "if not R:CanBeTested(n) then return 'skip' end R:TestRide(n)"), ('ride closed', "R:CloseRide(n)")):
            r = lua(pc, W + FIRST + code + " return 'done'", 4)[0]
            if r == 'skip': print('     %s: the game does not allow it for this ride (no way in)' % what); continue
            if r != 'done': check('%s set by PC%d' % (what, pc), False, r[:200]); continue
            if 'CreateUndoOperationsHierarchy' in code:
                for _ in range(8):
                    time.sleep(1); r = val(pc, 'tostring(MPZ.sTr)')
                    if r != 'running': break
                if r != 'DONE': check('%s changed by PC%d in its window' % (what, pc), False, r); continue
            if what in ('tests started', 'ride closed'):   # (a ride without an entrance is not tested: the game itself then leaves it closed)
                time.sleep(3); x, y = both(STATE); print('     %s: %s' % (what, x[:90])); check('%s by PC%d: the same in both games' % (what, pc), x == y, '%s | %s' % (x[:260], y[:260])); u = x; continue
            u = same('%s set by PC%d: the same in both games' % (what, pc), u)
check('the ride and its settings did not send the zoo again', val(2, 'MPZ.Link.nSyncs') == s0, (s0, val(2, 'MPZ.Link.nSyncs')))
s = both("MPZ.Coop.tStats.nError..' '..MPZ.Coop.tStats.nRefused"); check('no error, nothing refused, the games hold', s == ('0 0', '0 0') and alive(1) and alive(2), s)
sys.exit(0 if summary(time.time()) else 1)
