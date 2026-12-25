"""The track of a ride told piece by piece (dev/trackmsg.lua), without the game: two pretend games whose pieces have other numbers.
What one adds, replaces, removes, moves is the same in the other; a wrong message never reaches the game.      python tracks_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__)); src = open(os.path.join(HERE, 'dev', 'trackmsg.lua'), encoding='utf8').read()
MOCK = r"""
local nOff, SRC = ...
local function vec(x, y, z) return { x = x, y = y, z = z, GetX = function(s) return s.x end, GetY = function(s) return s.y end, GetZ = function(s) return s.z end } end
local Vector3 = { new = function(_, x, y, z) return vec(x, y, z) end }
package.preload["Vector3"] = function() return Vector3 end
package.preload["TransformQ"] = function() return {} end
local ELS = { std = { [1] = { nDefault = 0 }, [4] = { nDefault = 12 } }, station = { [4] = { nDefault = 16 } }, gate = { [4] = { nDefault = 4 } } }
package.preload["Editors.Track.TrackedRideDatabaseQuery"] = function() return {
  LookupElementParams = function(t, el) return t == "Train" and ELS[el] or {} end,
  BuildTrackResData = function(t) assert(t == "Train", "THE GAME STOPS") return { sStationElementName = "station", tFlexiColourData = { Rail = vec(0.2, 0.2, 0.2) } } end } end
CASHES = 0
local Cost = { new = function() return { Init = function() end, MoneyDeltaToBuildSelection = function(_, s) return -10 * s:GetLength() end, MoneyDeltaToDestroySelection = function(_, s) return 5 * s:GetLength() end,
  MoneyDeltaToReplaceSelection = function(_, a, b) return 10 * a:GetLength() - 10 * b:GetLength() end } end, MoneyDeltaToBuildEntireTrack = function() return -100 end, MoneyDeltaToDestroyEntireTrack = function() return 50 end }
package.preload["Editors.Track.TrackEditCostCalculator"] = function() return Cost end
local function jp(p, r, t) return { p = p, r = r, t = t, GetPos = function(s) return s.p end, GetYawPitchRoll = function(s) return s.r end, GetTwist = function(s) return s.t end, Reversed = function(s) return jp(s.p, s.r, s.t) end } end
local nId, SEC, TRACKS = nOff, {}, {}
local function selOf(track, ids) return { track = track, ids = ids, GetTrack = function(s) return s.track end, GetLength = function(s) return #s.ids end, GetSection = function(s, i) return s.ids[i] end,
  -- (the near end of a selection and its far end; the first end of a piece is the far one, unless the selection goes backwards)
  GetEndIndex = function(s) return s.bRev and 1 or 2 end,
  GetSelectionStartJoinPoint = function(s) return s.bRev and SEC[s.ids[1]].a or SEC[s.ids[1]].b end, GetSelectionEndJoinPoint = function(s) return s.bRev and SEC[s.ids[#s.ids]].b or SEC[s.ids[#s.ids]].a end } end
local function new(track, a, b, el, params, col) assert(ELS[el], "THE GAME STOPS") nId = nId + 1 SEC[nId] = { track = track, a = a, b = b, el = el, params = params, col = col and col.Rail or vec(0.2, 0.2, 0.2) } return selOf(track, { nId }) end
local function known(x) return assert(SEC[x], "THE GAME STOPS") end
local function add(sel) for i = #sel.ids, 1, -1 do table.insert(sel.track.list, sel.ids[i]) end end
local function del(sel) for _, x in ipairs(sel.ids) do local n for i, y in ipairs(sel.track.list) do if y == x then n = i end end assert(n, "THE GAME STOPS") table.remove(sel.track.list, n) end end
api = { track = { PreviewAdd = 1, PreviewReplace = 2,
  CreateHolder = function(t) return { type = t, list = {}, at = "0" } end, GetRideType = function(t) return t.type end,
  GetTrackEntity = function(t) return t.e end, GetTrackHolder = function(e) for _, t in ipairs(TRACKS) do if t.e == e then return t end end end,
  IsStationElement = function(t, el) assert(ELS[el] and t.e, "THE GAME STOPS") return el == "station" end, IsFlexibleElement = function(_, el) assert(ELS[el], "THE GAME STOPS") return el == "std" end,
  GetElementName = function(x) return known(x).el end, GetTrackParams = function(x) local s, b = known(x), false for _, t in ipairs(TRACKS) do for _, y in ipairs(t.list) do b = b or y == x end end assert(b, "THE GAME STOPS: not in the world yet") return s.params end,
  CreateSelectionOfSingleSection = function(x) error("THE GAME STOPS: a piece is not an object of the world") end,
  CreateSelectionOfWholeTrack = function(t) local r = {} for i = #t.list, 1, -1 do r[#r + 1] = t.list[i] end return selOf(t, r) end,
  ReverseSelection = function(s) local r = {} for i = #s.ids, 1, -1 do r[#r + 1] = s.ids[i] end local n = selOf(s.track, r) n.bRev = true return n end,
  -- (as the game: moved along the track, forwards; longer or shorter at its far end; a selection not on a track yet moves in itself)
  NewSelection = function(s, nMove, nMore) local l, at = s.track.list, nil
    for i, x in ipairs(l) do if x == s.ids[1] then at = i end end
    if not at then l = {} for i = #s.ids, 1, -1 do l[#l + 1] = s.ids[i] end at = #l end
    local r, d = {}, s.bRev and -1 or 1 for k = 0, #s.ids + nMore - 1 do r[#r + 1] = l[at + d * (nMove - k)] end return selOf(s.track, r) end,
  CreateJoinPoint = function(p, r, t) return jp(p, r, t) end,
  CreateSelection = function(t, a, b, el, p, c) return new(t, a, b, el, p, c) end, CreateStation = function(t, a, b, el, _, p, c) return new(t, a, b, el, p, c) end,
  CreateSpecial = function(t, j, el, _, p, c) return new(t, j[1], j[2], el, p, c) end,
  GetSelectionMaterialCustomisationData = function(s) return { Rail = { { bIsPattern = false, vColour = known(s.ids[1]).col } } } end,
  GetMaterialFlexiColourForTrack = function() return { Rail = { {} } } end, GetMaterialFlexiColourForCarsOnTrack = function() return { Wagon = { {} } } end,
  SetMaterialFlexiColourForTrack = function(h, t, k, v) assert(k == "Rail", "THE GAME STOPS") h[#h + 1] = function() for _, x in ipairs(t.list) do SEC[x].col = v end end end,
  SetSelectionMaterialColourForSemanticTag = function(h, s, k, v) assert(k == "Rail", "THE GAME STOPS") h[#h + 1] = function() for _, x in ipairs(s.ids) do SEC[x].col = v end end end,
  SetMaterialFlexiColourForCarsOnTrack = function(h, t, k, b, v) assert(k == "Wagon", "THE GAME STOPS") h[#h + 1] = function() t.car = (b and "p" or "c") .. v.x end end,
  SetPatternTextureForCarsOnTrack = function() end, GetElementTransformToMatchPoint = function() return {} end, GetElementJoinPointsForTransform = function() return {} end,
  AddSelectionImmeditate = function(s) add(s) end,
  AddSelection = function(h, s) h[#h + 1] = function() add(s) end end, RemoveSelection = function(h, s) h[#h + 1] = function() del(s) end end,
  ReplaceSelection = function(h, a, b) h[#h + 1] = function() del(a) add(b) end end,
  AddAndMoveTrack = function(h, c, t) h[#h + 1] = function() nId = nId + 1 t.e, t.at = nId, c.at TRACKS[#TRACKS + 1] = t end end,
  MoveTrack = function(h, c, t) h[#h + 1] = function() t.at = c.at end end,
  RemoveHolder = function(h, t) h[#h + 1] = function() for i, x in ipairs(TRACKS) do if x == t then table.remove(TRACKS, i) end end end end },
  world = { GetWorldAPIs = function() return { park = {}, rides = { GetStationsForRide = function(_, e) return { e } end }, ridestation = { HasEntranceGate = function(_, e) return GATE_IN end, HasExitGate = function() end }, gameterrain = { SetTerrainEditOpCollisionFlags = function() end }, trackedrides = { NotifyTrackedRideOfTrackEdit = function() end, RequestRemoveNormalTrainsOnTrackedRide = function(_, _, b) TRAINS_OFF = b end,
    RequestRemoveNormalTrainsOnTrackedRide_IsPending = function() return false end } } end } }
MPZ = { SetSync = { RideKey = function(e) local t = api.track.GetTrackHolder(e) return t and t.at or nil end, RideAt = function(k) for _, t in ipairs(TRACKS) do if t.at == k then return t.e end end end } }
assert(load(SRC))()
local tHier, bRemote = {}, false
UNDO = MPZ.TrackMsg.Hook(tHier, function() return bRemote end, function(c) return c.at:gsub(" ", "|") .. "|0|0|0|0|1|0|1" end)
local function hier() return { GetTerrainEditOperation = function() end, AddCashDelta = function(_, n) CASHES = CASHES + n end, CreateCompositeObject = function() return { at = "?", SetCompositeOriginToOBBCentre = function() end } end } end
local function run(h) for _, f in ipairs(h) do f() end end
local X = { newHier = hier, wait = function(f) assert(f()) end, move = api.track.MoveTrack, rigid = function(t) for i = 1, 10 do if not tonumber(t[i]) then return false end end return true end,
  applyMove = function(c, t) c.at = t[1] .. " " .. t[2] .. " " .. t[3] end, setXform = function(c, t) c.at = t[1] .. " " .. t[2] .. " " .. t[3] end, commit = function(h) if REFUSE then return false end run(h) return true end }
function player(f) local h = hier() tHier[h] = {} f(h) local t = tHier[h].tTrack if t.comp then t.sAt = t.comp.at:gsub(" ", "|") .. "|0|0|0|0|1|0|1" t.sMove = t.sAt:gsub("|", ",") end run(h) return MPZ.TrackMsg.Text(t) end
local HANDLE = { TRACK = "Track", RIDE = "Ride", RIDEDEL = "Remove", RIDEMOVE = "Move", RIDECOL = "Colour", RPRINT = "Same" }
function recv(s) local a = {} for p in (s .. "|"):gmatch("(.-)|") do a[#a + 1] = p end bRemote = true local ok, r = pcall(MPZ.TrackMsg[HANDLE[a[1]]], a, X) bRemote = false return ok and r or "ERROR " .. tostring(r) end
function P(x, y, z, t) return jp(vec(x, y, z), vec(0.1, 0, 0), t or 0) end
function G(v) return string.format("%.6g", v) end
function print_() local r = {} for _, t in ipairs(TRACKS) do local n = {} for _, x in ipairs(t.list) do local s = SEC[x] local q = {} for k, v in pairs(s.params) do q[#q + 1] = k .. "=" .. G(v) end table.sort(q) n[#n + 1] = s.el .. G(s.a.p.x) .. ">" .. G(s.b.p.x) .. ":" .. G(s.b.t) .. "c" .. G(s.col.x) .. table.concat(q, ",") end r[#r + 1] = t.at .. " " .. (t.car or "") .. " " .. table.concat(n, " ") end return table.concat(r, " / ") end
K = api.track
VEC = vec
function T() return TRACKS[#TRACKS] end
"""
def game(off): L = lupa.LuaRuntime(unpack_returned_tuples=True); L.eval('function(s, ...) return assert(load(s))(...) end')(MOCK, off, src); return L
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)[:600]))
A, B = game(100), game(900)
def play(me, other, name, code):
    m = me.eval('player')(me.eval('function(h) %s end' % code)); m, why = m if isinstance(m, tuple) else (m, None); r = other.eval('recv')(m) if m else why
    check(name, m and r.startswith('OK') and A.eval('print_()') == B.eval('print_()'), (m, r, A.eval('print_()'), B.eval('print_()'))); return m
play(A, B, 'a station placed', 'local t=K.CreateHolder("Train") K.AddSelectionImmeditate(K.CreateStation(t,P(0,1,0),P(16.123456789,1,0),"station",{},{[4]=16})) local c=h.CreateCompositeObject() c.at="5.5 2 7" K.AddAndMoveTrack(h,c,t)')
play(B, A, 'a piece added by the other player, with its curve and its twist', 'K.AddSelection(h,K.CreateSelection(T(),P(16.123456789,1,0),P(28.1,1.5,0,0.25),"std",{[1]=0.333333333,[4]=12.5}),1,true,false)')
play(A, B, 'two pieces in one change', 'K.AddSelection(h,K.CreateSelection(T(),P(28.1,1.5,0),P(40,1,0),"std",{[1]=0,[4]=12}),1,false,false) K.AddSelection(h,K.CreateSpecial(T(),{P(40,1,0),P(44,1,0)},"gate",{},{[4]=4}),1,false,false)')
play(A, B, 'a piece replaced', 'local x=K.CreateSelectionOfWholeTrack(T()) x=K.NewSelection(x,1-3,1-4) K.ReplaceSelection(h,x,K.CreateSelection(T(),P(16.123456789,1,0),P(28.1,1.5,0),"std",{[1]=0.5,[4]=12.5}),2,false)')
play(A, B, 'a piece replaced, taken backwards: the same way round in the other game', 'local x=K.CreateSelectionOfWholeTrack(T()) x=K.NewSelection(x,0,1-4) local r=K.ReverseSelection(x) r.bRev=true K.ReplaceSelection(h,r,r,2,false)')
play(B, A, 'the colour of the track', 'K.SetMaterialFlexiColourForTrack(h,T(),"Rail",VEC(0.9,0.1,0))')
play(A, B, 'the colour of one piece', 'K.SetSelectionMaterialColourForSemanticTag(h,K.NewSelection(K.CreateSelectionOfWholeTrack(T()),-1,-3),"Rail",VEC(0.5,0.1,0))')
play(A, B, 'the colour of the trains', 'K.SetMaterialFlexiColourForCarsOnTrack(h,T(),"Wagon",false,VEC(0.4,0.1,0))')
play(B, A, 'a new piece keeps the colour it was given', 'K.AddSelection(h,K.CreateSelection(T(),P(44,1,0),P(50,1,0),"std",{[1]=0,[4]=12},{Rail=VEC(0.7,0,0)}),1,false,false)')
play(B, A, '... and goes', 'K.RemoveSelection(h,K.NewSelection(K.CreateSelectionOfWholeTrack(T()),0,-4))')
play(B, A, 'two pieces in a row removed', 'local x=K.CreateSelectionOfWholeTrack(T()) K.RemoveSelection(h,K.NewSelection(x,-1,-2))')
play(A, B, 'the ride moved', 'local c=h.CreateCompositeObject() K.MoveTrack(h,c,T()) c.at="6 2 8"')
p = A.eval('MPZ.TrackMsg.Print(T())'); B.execute('GATE_IN = true'); check('... a missing gate is seen', B.eval('recv')('RPRINT|6 2 8|' + p).startswith('REFUSED')); B.execute('GATE_IN = false')
check('the print of the track: the same here, another one is refused', B.eval('recv')('RPRINT|6 2 8|' + p).startswith('OK') and B.eval('recv')('RPRINT|6 2 8|9,9').startswith('REFUSED'))
q = B.eval('print_()'); good = 'F!std!1,1,1,0,0,0,0!2,1,1,0,0,0,0!!'; col = 'RIDECOL|6 2 8|'
bad = ['TRACK|6 2 8|' + x for x in ('', 'Z~0~' + good, 'A~00~', 'A~00~' + good.replace('std', 'unknown'), 'A~00~' + good.replace('F!', 'T!'), 'A~00~' + good.replace('!1,', '!nan,', 1), 'A~00~' + good.replace('!1,', '!1e30,', 1), 'A~00~' + good.replace('!1,', '!', 1),
       'A~00~' + good[:-1] + '1=nan!', 'A~00~' + good[:-1] + 'x=1!', 'A~00~' + good + 'Rail=2,0,0', 'A~00~' + ';'.join([good] * 401), 'D~0~' + good, 'R~0~' + good + '~' + good, 'D~0~zz')] + ['TRACK|none|A~00~' + good, 'RIDE|Rocket|1,1,1,0,0,0,0,0,0,1|' + good, 'RIDE|Train|1,1|' + good, 'RIDE|Train|1,1,1,0,0,0,0,0,0,1|' + good, 'RIDEDEL|none', 'RIDEMOVE|none|1', 'RIDEMOVE|6 2 8|1,x', 'RPRINT|none|1', col + 'T|Rail|2,0,0|', col + 'T|Rail|nan,0,0|', col + 'T|Other|0,0,0|', col + 'S|Rail|0,0,0|' + good, col + 'X|Rail|0,0,0|', 'RIDECOL|none|T|Rail|0,0,0|', 'TRACK', 'RIDE']
r = [B.eval('recv')(x) for x in bad]
check('wrong messages: refused, nothing reaches the game', all(x.startswith('REFUSED') for x in r) and B.eval('print_()') == q, [(x[:60], y) for x, y in zip(bad, r) if not y.startswith('REFUSED')])
check('... and the trains may run again', not B.eval('TRAINS_OFF'))
m = A.eval('player')(A.eval('function(h) K.RemoveHolder(h,T()) end')); r = B.eval('recv')(m[0] if isinstance(m, tuple) else m); check('the ride removed', r == 'OK|RIDEDEL' and A.eval('print_()') == B.eval('print_()') == '', r)
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
