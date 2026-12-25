"""The window of the visitors on two PCs: numbers, needs, spending, thoughts and graphs are those of the host's game on both.
    python guests2_test.py   (a game running through the lobby)"""
import time, sys, re
from tlib import *
for pc in (1, 2):
    if 'session=true' not in val(pc, 'MPZ.Link.State()'): sys.exit('PC%d: no running session' % pc)
HUD = "api.world.GetScript(api.world.GetActive()):GetHUD()"
READ = r"""(function() local W=api.world.GetWorldAPIs() local G,P=W.guests,W.park local nRef=0
local skip={referenceEntity=1,nTrendingAnimalID=1,nTrendingShopID=1,nTrendingFacilityID=1,oDate=1}
local function d(v) if type(v)=='number' then return v~=v and 'nan' or string.format('%.5g',v) end if type(v)~='table' then return tostring(v) end
 local ks={} for k in pairs(v) do if skip[k] then if k~='oDate' then nRef=nRef+1 end else ks[#ks+1]=k end end table.sort(ks,function(a,b) return tostring(a)<tostring(b) end)
 local r={} for _,k in ipairs(ks) do r[#r+1]=tostring(k)..'='..d(v[k]) end return '{'..table.concat(r,' ')..'}' end
local function all(...) local r={} for i=1,select('#',...) do r[i]=d((select(i,...))) end return table.concat(r,';') end
local r={all(G:GetNumGuestsInsidePark()),all(G:GetGuestAverageHappiness()),all(G:GetGlobalAverageNeeds({})),all(P:GetParkVisitorSeasonStats()),all(G:GetGuestBrainStats()),all(G:GetFavouriteSpeciesFromGuestThoughts(3)),all(G:GetGlobalThoughtSummary(10)),all(G:GetGlobalAverageNeedHistory()),all(G:GetGlobalThoughtsHistory())}
r[#r+1]='refs '..nRef return table.concat(r,'@') end)()""".replace('\n', ' ')
OWN = "(function() for _,x in ipairs(MPZ.GuestSync.tPrev) do if x[2]=='GetNumGuestsInsidePark' then return tostring(x[3](x[1])) end end return 'none' end)()"
ENTRANCE = r"""(function() local W=api.world.GetWorldAPIs() local e=W.park:GetParkEntrances()[1] local t,n=W.guests:GetGlobalThoughtSummary(5,e,0.001) local r={} for _,x in ipairs(t) do r[#r+1]=x.sUIString..'='..x.nCount end return #t..' '..table.concat(r,' ') end)()"""
NAMES = ('inside', 'happiness', 'needs', 'this and last year', 'spending', 'favourites', 'thoughts', 'graph of the needs', 'graph of the thoughts', 'places')
time.sleep(6)
lua(1, "local h=%s h:ChangeSimulationSpeedSettings(true, h.nTimeScaleIndex) return 1" % HUD, 4); time.sleep(6)
print('   visitors inside: PC1 %s, PC2 shows %s, its own game has %s' % (val(1, 'api.world.GetWorldAPIs().guests:GetNumGuestsInsidePark()'), val(2, 'api.world.GetWorldAPIs().guests:GetNumGuestsInsidePark()'), val(2, OWN)))
for _ in range(4):
    a, b = [x.split('@') for x in both(READ)]
    if a[:9] == b[:9]: break
    time.sleep(3)
check('all could be read', len(a) == 10 and len(b) == 10, '%s | %s' % (a[0][:80], b[0][:80]))
for i, n in enumerate(NAMES[:9]):
    if i < len(a) and i < len(b): check('%s: the same on both PCs' % n, a[i] == b[i], a[i][:70] if a[i] == b[i] else 'PC1 %s | PC2 %s' % (a[i][:150], b[i][:150]))
print('   objects behind the thoughts: PC1 %s, PC2 %s' % (a[-1], b[-1]))
for _ in range(5): e = both(ENTRANCE); time.sleep(1.5)
check('the thoughts about the entrance: the same', e[0] == e[1], '%s | %s' % (e[0][:120], e[1][:120]))
# a donation box placed by the host: its number is not the same in the two games
act(1, "sOp='PLACE',sName='FAC_Guest_DonationBin_01',x=26,y=2.25,z=-384"); time.sleep(4)
BOX = "(function() local W=api.world.GetWorldAPIs() local id=%s if not id or not MPZ.Coop.Exists(id) then return 'no box' end local D=W.scenery_guests local r={} for _,x in ipairs(D:GetDonationBoxSpeciesThisSeason(id)) do r[#r+1]=x.sSpecies..'='..string.format('%%.5g',x.nAmount) end table.sort(r) local k={} for n,v in pairs(D:GetDonationBoxSeasonTrivia(id)) do k[#k+1]=n..'='..tostring(v) end table.sort(k) return table.concat(r,' ')..'/'..table.concat(k,' ') end)()"
nBox = val(1, 'tostring(MPZ.nLanPart)'); theirs = val(1, 'tostring(MPZ.Coop.TheirId(1, %s))' % nBox)
for _ in range(6):
    m = (val(1, BOX % nBox), val(2, BOX % theirs)); k = val(2, "(function() local n=0 for q in pairs(MPZ.GuestSync.tHost) do if q:sub(1,3)=='@D;' then n=n+1 end end return tostring(n) end)()")
    if m[0] == m[1] and k == '1': break
    time.sleep(1.2)
check('a donation box: the same, and it is the host that answered', m[0] == m[1] and '/n' in m[0] and k == '1', '%s | %s known=%s (%s, %s)' % (m[0], m[1], k, nBox, theirs))
PROFIT = "(function() local C,r=api.world.GetWorldAPIs().money,{} for p=1,3 do local t=C:GetSummaryForLastNQuarters(1,p) local n=0 for k,v in pairs(t or {}) do if type(v)=='number' and k~='nCash' then n=n+v*#k end end r[#r+1]=string.format('%.6g',n) end return table.concat(r,' ') end)()"
for _ in range(6):
    m = both(PROFIT)
    if m[0] == m[1]: break
    time.sleep(1.2)
check('the seasons an objective about the profit counts: the same', m[0] == m[1] and m[0] != '0 0 0', '%s | %s' % m)
MONEY = r"""(function() local W=api.world.GetWorldAPIs() local m=W.money local H,n=7,0 local function add(s) n=n+1 for i=1,#s do H=(H*31+s:byte(i))%1000000007 end end
local function d(v,p) if type(v)=='table' then local k={} for x in pairs(v) do k[#k+1]=x end table.sort(k,function(a,b) return tostring(a)<tostring(b) end) for _,x in ipairs(k) do if x~='nCash' then d(v[x],p..'.'..tostring(x)) end end elseif type(v)=='number' then add(p..string.format('%.5g',v)) end end
local r={} for i,t in ipairs({m:GetSummaryForPeriod(1) or {},m:GetSummaryForPeriod(2) or {},m:GetLifetimeSummary(),(m:GetSummaryForAllQuarters({}, {}, {}))}) do H,n=7,0 d(t,'') r[#r+1]=n..'#'..H end
local s={} for e in pairs(W.facilities:GetUIFacilityData()) do local c,a,b,l=W.facilities:GetSeasonTrivia(e) H,n=7,0 d(a,'') d(b,'') d(l,'') s[#s+1]=tostring(MPZ.SetSync.PeekKey(e))..'>'..tostring(l.nSales)..'#'..H end table.sort(s)
return table.concat(r,' ')..'|'..table.concat(s,' ') end)()""".replace('\n', ' ')
for _ in range(9):   # (the history and the sales are asked while somebody looks, four at a time)
    m = [q.split('|') for q in both(MONEY)]
    if len(m[0]) == 2 and m[0] == m[1]: break
    time.sleep(1.2)
for i, n in enumerate(('this season', 'the season before', 'since the start', 'the whole history')):
    u, w = [(q[0].split() + ['?'] * 4)[i] for q in m]; check('finances, %s: the same' % n, u == w and u != '?', '%s | %s' % (u, w))
check('the sales of every shop: the same', len(m[0]) == 2 and m[0][-1] == m[1][-1] and '>' in m[0][-1], '%s | %s' % (m[0][-1][:110], m[1][-1][:110]))
HAB = r"""(function() local W=api.world.GetWorldAPIs() local r={} for _,h in ipairs(W.habitat:GetHabitats()) do local t=W.habitat:GetAnimalsInHabitat(h) t[#t+1]=h
 local x=W.guests:GetGlobalThoughtSummaryForEntities(5,t,0.001) local s={} for _,y in ipairs(x) do s[#s+1]=y.sUIString..'='..y.nCount end r[#r+1]=#t..':'..table.concat(s,' ') end table.sort(r) return #r..' '..table.concat(r,'/') end)()""".replace('\n', ' ')
e = both(HAB)   # (read once, as the window of a habitat does when it opens)
check('the thoughts about each habitat, at the first look: the same', e[0] == e[1] and e[0][:2] != '0 ', '%s | %s' % (e[0][:110], e[1][:110]))
for pc in (1, 2): lua(pc, "local W=api.world.GetWorldAPIs() W.InfoPopUpComponent:CreateAndOpenInfoPopUpForEntity(W.habitat:GetHabitats()[1]) return 1", 4)
time.sleep(4); check('the window of a habitat opens, the games hold', alive(1) and alive(2))
lua(1, "local h=%s h:ChangeSimulationSpeedSettings(false, h.nTimeScaleIndex) return 1" % HUD, 4)
for tab in ('guests', 'overview', 'finances'):
    for pc in (1, 2): lua(pc, "%s:SwitchUIMode(true, 'ParkManagement', '%s') return 1" % (HUD, tab), 4)
    time.sleep(8); check('the window "%s" of the game stays open, the games hold' % tab, alive(1) and alive(2))
    for pc in (1, 2): lua(pc, "%s:SwitchUIMode(false, 'ParkManagement') return 1" % HUD, 4)
    time.sleep(3)
v = [int(float(x)) for x in both('api.world.GetWorldAPIs().guests:GetNumGuestsInsidePark()')]
check('the game goes on: the numbers follow', abs(v[0] - v[1]) <= max(4, v[0] * 0.05), v)
s = both("tostring(MPZ.GuestSync.sErr)..' '..MPZ.Coop.tStats.nError..' '..MPZ.Coop.tStats.nRefused"); check('no error, nothing refused', s == ('nil 0 0', 'nil 0 0'), s)
print('   ', both('MPZ.GuestSync.State()'))
sys.exit(0 if summary(time.time()) else 1)
