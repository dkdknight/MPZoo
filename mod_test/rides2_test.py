"""The transport rides on two PCs: a blueprint of the game that holds one is placed by the host, then its settings (open, ticket, loading
rules and name of a station) are changed by each player in turn and read in the other game.
    python rides2_test.py [blueprint path] [x] [z]   (a game running through the lobby)"""
import sys, time
from tlib import *
for pc in (1, 2):
    if 'session=true' not in val(pc, 'MPZ.Link.State()'): sys.exit('PC%d: no running session' % pc)
a = sys.argv[1:]
PATH = a[0] if a else ''
X, Z = (float(a[1]), float(a[2])) if len(a) > 2 else (-420.0, -250.0)
W = "local W=api.world.GetWorldAPIs() local R=W.rides local P=MPZ.SetSync.PeekKey "
def fn(body): return "(function() %s %s end)()" % (W, body)
# every ride by the place of its stations: open or not, ticket, the rules and the name of each station
STATE = fn("""local r={} for _,n in pairs(R:GetAllRides() or {}) do local s={} for _,e in pairs(R:GetStationsForRide(n) or {}) do
 local p=W.transform:CalculateWorldPosition(e) local l=R:GetStationLoadRules(e) or {} local k={} for x,v in pairs(l) do k[#k+1]=x..'='..(type(v)=='number' and string.format('%.3g',v) or tostring(v)) end table.sort(k)
 s[#s+1]=string.format('%.1f,%.1f',p:GetX(),p:GetZ())..'<'..tostring(api.ui2.GetEntityName(e))..'>('..table.concat(k,',')..')' end table.sort(s)
 r[#r+1]='ticket='..tostring(R:GetTicketPrice(n))..' open='..(R:IsOpen(n) and 'open' or R:IsTesting(n) and 'testing' or 'closed')..' '..table.concat(s,' ') end table.sort(r) return #r..' '..table.concat(r,' // ')""".replace('\n', ' '))
def same(what, was=None, sec=12):
    t = time.time()
    while True:
        u, w = both(STATE)
        if u == w and u != was or time.time() - t > sec: break
        time.sleep(1.5)
    check(what, u == w and u != was and not u.startswith('ERR'), '' if u == w and u != was else '%s | %s' % (u[:260], w[:260])); return u
n0 = val(1, fn("local n=0 for _ in pairs(R:GetAllRides() or {}) do n=n+1 end return tostring(n)")); s0 = val(2, 'MPZ.Link.nSyncs')
if PATH:
    for dx, dz in ((0, 0), (0, -80), (80, 0), (80, -80)):
        lua(1, "MPZ.tBp={sPath='%s',x=%s,z=%s,fx=0,fz=1} return dofile('%st_bp2.lua')" % (PATH, X + dx, Z + dz, D), 4)
        for _ in range(45):
            time.sleep(2); r = val(1, 'tostring(MPZ.sBp)')
            if r.startswith(('PLACED', 'REFUSED', 'ERROR')): break
        print('     PC1 at %g %g: %s' % (X + dx, Z + dz, r[:200]), flush=True)
        if r.startswith('PLACED'): break
    check('a blueprint with a ride placed by the host', r.startswith('PLACED'), r[:200]); time.sleep(8)
u = same('the same rides, stations and rules in both games', sec=60)
check('there is a ride to try', int(u.split()[0]) > 0 if u.split()[0].isdigit() else False, u[:100])
s1 = val(2, 'MPZ.Link.nSyncs'); print('     zoo sent again for the ride: %s -> %s' % (s0, s1))
FIRST = "local n,e for _,x in pairs(R:GetAllRides()) do n=x for _,y in pairs(R:GetStationsForRide(x)) do e=y break end break end "
if int(u.split()[0]) > 0 if u.split()[0].isdigit() else False:
    for pc in (1, 2):
        for what, code in (('ticket', "R:SetTicketPrice(n, %d)" % (300 + pc * 50)),
                           ('loading rules', "local l=R:GetStationLoadRules(e) l.maxWait=(l.maxWait or 30)+%d l.maxWaitEnabled=true R:SetStationLoadRules(e,l)" % (pc * 5)),
                           ('name of a station', "W.ridestation:SetStationName(W.ridestation:GetRideStationEditToken(e),'Gare %d')" % pc),
                           ('tests started', "R:TestRide(n)"), ('ride closed', "R:CloseRide(n)")):
            r = lua(pc, W + FIRST + code + " return 'done'", 4)[0]
            if r != 'done': check('%s set by PC%d' % (what, pc), False, r[:200]); continue
            u = same('%s set by PC%d: the same in both games' % (what, pc), u)
check('the settings did not send the zoo again', val(2, 'MPZ.Link.nSyncs') == s1, (s1, val(2, 'MPZ.Link.nSyncs')))
s = both("MPZ.Coop.tStats.nError..' '..MPZ.Coop.tStats.nRefused"); check('no error, nothing refused, the games hold', s == ('0 0', '0 0') and alive(1) and alive(2), s)
sys.exit(0 if summary(time.time()) else 1)
