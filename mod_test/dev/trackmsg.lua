-- The track of a transport ride, built, extended, changed, moved or removed: described to the other games piece by piece, instead
-- of sending the whole zoo. Entity ids are not the same in two games: a ride is named by the place of its first station
-- (setsync.lua, RideKey), a piece by its element and its two ends, which the game gives and takes with all their digits.
-- Loaded by coop.lua, which sends and receives:
--   TRACK|ride|op^op...      op = A~tunnel~pieces   D~pieces   R~tunnel~old pieces~new pieces
--   RIDE|type|movement|pieces      RIDEDEL|ride      RIDEMOVE|ride|movement
--   GATE|N, M or D|station|Entrance or Exit|part|place      the way in or out of a station: new, moved, deleted
--   RIDECOL|ride|T, C0, C1 or S|which colour|red,green,blue|pieces      the track, the trains (C1: a pattern's), some pieces of the track
--   RPRINT|ride|what the whole track looks like once done (the other games compare, and ask for the zoo when theirs is not the same)
local Vector3, TransformQ = require("Vector3"), require("TransformQ")
local K = api.track
local M = {}
MPZ.TrackMsg = M
local W = api.world.GetWorldAPIs()
local MAXP = 400                             -- pieces of one message
local function f9(x) return string.format("%.9g", x == 0 and 0 or x) end   -- (0, never -0)
local function db() return require("Editors.Track.TrackedRideDatabaseQuery") end
local function clean(s) return type(s) == "string" and #s > 0 and #s < 80 and not s:find("[^%w_%-%.]") end
local function ends(p)
  local v, r = p:GetPos(), p:GetYawPitchRoll()
  return table.concat({ f9(v:GetX()), f9(v:GetY()), f9(v:GetZ()), f9(r:GetX()), f9(r:GetY()), f9(r:GetZ()), f9(p:GetTwist()) }, ",")
end
-- The two ends of a piece alone, from its own first end to its own second, whichever way the selection it was in went (a station
-- read the other way round would have its trains leave backwards).
function M.Ends(one)
  if one:GetEndIndex(1) == 1 then return one:GetSelectionStartJoinPoint(true), one:GetSelectionEndJoinPoint(false) end
  return one:GetSelectionEndJoinPoint(true), one:GetSelectionStartJoinPoint(false)
end
-- The piece number i of a selection, as a selection of its own. (Never CreateSelectionOfSingleSection: it takes the number of an
-- object of the world, and stops the game when given a piece: 25/12/2026.)
function M.One(sel, i)
  local n = sel:GetLength()
  if n == 1 then return sel end
  local one = K.NewSelection(sel, 1 - i, 1 - n)
  assert(one:GetLength() == 1 and one:GetSection(1) == sel:GetSection(i), "a piece of a selection not found")
  return one
end
local function rgb(v) return f9(v:GetX()) .. "," .. f9(v:GetY()) .. "," .. f9(v:GetZ()) end
local function vrgb(s)
  local a, b, c = tostring(s):match("^([^,]+),([^,]+),([^,]+)$")
  a, b, c = tonumber(a), tonumber(b), tonumber(c)
  if a and b and c and a >= 0 and a <= 1 and b >= 0 and b <= 1 and c >= 0 and c <= 1 then return Vector3:new(a, b, c) end
end
-- the colours of a piece: tag=red,green,blue:...
local function colours(one)
  local r = {}
  for sTag, t in pairs(K.GetSelectionMaterialCustomisationData(one) or {}) do
    local u = type(t) == "table" and t[1]
    if clean(sTag) and u and not u.bIsPattern and u.vColour then r[#r + 1] = sTag .. "=" .. rgb(u.vColour) end
  end
  table.sort(r)
  return table.concat(r, ":")
end
function M.Piece(sel, i, bShort)   -- (bShort: enough to find it again)
  local track, one, r = sel:GetTrack(), M.One(sel, i), {}
  local x = one:GetSection(1)
  local s = K.GetElementName(x)
  assert(clean(s) and one:GetLength() == 1, "a piece without a name")
  if not bShort then for k, v in pairs(K.GetTrackParams(x)) do r[#r + 1] = tostring(k) .. "=" .. f9(v) end end
  table.sort(r)
  local a, b = M.Ends(one)
  return (K.IsStationElement(track, s) and "T" or K.IsFlexibleElement(track, s) and "F" or "S") .. "!" .. s .. "!" .. ends(a) .. "!" .. ends(b) .. "!" .. table.concat(r, ",") .. "!" .. (bShort and "" or colours(one))
end
function M.Pieces(sel, bShort)
  local t, n = {}, sel:GetLength()
  assert(n > 0 and n <= MAXP, "number of pieces")
  for i = 1, n do t[i] = M.Piece(sel, i, bShort) end
  return table.concat(t, ";")
end
-- what a piece is recognised by in another game: its element and its two ends, to the centimetre
local function sign(s)
  local _, el, a, b = s:match("^(%a)!([^!]*)!([^!]*)!([^!]*)!")
  local function at(e) local x, y, z = e:match("([^,]+),([^,]+),([^,]+)") return string.format("%.2f,%.2f,%.2f", tonumber(x) + 0.0, tonumber(y) + 0.0, tonumber(z) + 0.0):gsub("%-0%.00", "0.00") end
  local p, q = at(a), at(b)
  return el .. "@" .. p .. "/" .. q
end
M.Sign = sign
function M.Print(track)
  local sel = K.CreateSelectionOfWholeTrack(track)
  local t, n, h = {}, sel:GetLength(), 5381
  for i = 1, n do
    local s = M.Piece(sel, i)
    t[i] = sign(s) .. s:match("^%a![^!]*![^!]*![^!]*(!.*)$"):gsub("=%-?[%d%.e%-+]+", function(x) return string.format("=%.4g", tonumber(x:sub(2)) + 0.0) end)
      :gsub("(,)(%-?[%d%.e%-+]+)", function(c, x) return tonumber(x) and c .. string.format("%.3f", tonumber(x)) or c .. x end)
  end
  -- (the way in and the way out of its stations: how many)
  local e, S = K.GetTrackEntity(track), W.ridestation
  for _, st in pairs(e and W.rides:GetStationsForRide(e) or {}) do t[#t + 1] = (S:HasEntranceGate(st) and "in" or "") .. (S:HasExitGate(st) and "out" or "") end
  table.sort(t)
  for c in table.concat(t, ";"):gmatch(".") do h = (h * 33 + c:byte()) % 2147483647 end
  return n .. "," .. h
end
-- which way a ride is turned
function M.Way(e)
  local ok, s = pcall(function() local f = W.transform:CalculateWorldTransform(e):GetOr():GetF() return string.format("%.3f,%.3f", f:GetX(), f:GetZ()) end)
  return ok and s or "-"
end
-- a piece read from a message -> a selection the game can add to the track, or nil and why
local tAsk = {}
local function known(sType, el)
  local k = sType .. "|" .. el
  if tAsk[k] == nil then
    local ok, t = pcall(function() return db().LookupElementParams(sType, el) end)
    tAsk[k] = ok and type(t) == "table" and next(t) ~= nil and t or false
  end
  return tAsk[k]
end
local function join(s)
  local t = {}
  for x in (s .. ","):gmatch("([^,]*),") do local n = tonumber(x) if not n or n ~= n or math.abs(n) > 20000 then return nil end t[#t + 1] = n + 0.0 end
  if #t ~= 7 then return nil end
  return K.CreateJoinPoint(Vector3:new(t[1], t[2], t[3]), Vector3:new(t[4], t[5], t[6]), t[7])
end
-- (bNew: the ride is not in the world yet. Asking what an element is stops the game then, 25/12/2026: only the station a ride begins
-- with is taken, known by its name.)
function M.Make(track, sType, s, tRes, bNew)
  local sKind, el, a, b, sP, sC = s:match("^(%a)!([^!]*)!([^!]*)!([^!]*)!([^!]*)!([^!]*)$")
  local tP = clean(el) and known(sType, el)
  if not tP then return nil, "element " .. tostring(el) end
  if bNew then if sKind ~= "T" or el ~= tRes.sStationElementName and not el:find("^station") then return nil, "not a station" end
  elseif sKind ~= (K.IsStationElement(track, el) and "T" or K.IsFlexibleElement(track, el) and "F" or "S") then return nil, "kind" end
  local p, q = join(a), join(b)
  if not p or not q then return nil, "ends" end
  local v1, v2 = p:GetPos(), q:GetPos()
  if (v1:GetX() - v2:GetX()) ^ 2 + (v1:GetY() - v2:GetY()) ^ 2 + (v1:GetZ() - v2:GetZ()) ^ 2 > 1000 ^ 2 then return nil, "length" end
  local t = {}
  for k, d in pairs(tP) do t[k] = d.nDefault end
  for sk, sv in sP:gmatch("([^,=]+)=([^,]*)") do
    local k, v = math.tointeger(tonumber(sk)), tonumber(sv)
    if not k or not v or v ~= v or math.abs(v) > 10000 then return nil, "parameter" end
    if tP[k] then t[k] = v end
  end
  local tCol = {}   -- (the colours this ride has, by their names here)
  for k, v in pairs(tRes.tFlexiColourData or {}) do tCol[k] = v end
  for sTag, sV in sC:gmatch("([^:=]+)=([^:]*)") do
    local v = vrgb(sV)
    if not v then return nil, "colour" end
    if tCol[sTag] then tCol[sTag] = v end
  end
  if sKind == "F" then return K.CreateSelection(track, p, q, el, t, tCol, false) end
  if sKind == "T" then
    return K.CreateStation(track, p, q, el, { nPlatformHeight = tRes.nPlatformHeight, nHeightAbovePlatform = tRes.nHeightAbovePlatform, nTrackGapWidth = tRes.nTrackGapWidth,
      nTrackBlockWidth = tRes.nTrackBlockWidth, nPlatformBlockWidth = tRes.nPlatformBlockWidth }, t, tCol)
  end
  local pOut = p:Reversed()
  local tr = K.GetElementTransformToMatchPoint(track, el, 1, pOut, t)
  local tJ = K.GetElementJoinPointsForTransform(track, el, tr, t)
  tJ[1], tJ[2] = pOut, q
  return K.CreateSpecial(track, tJ, el, tr, t, tCol, 1)
end
-- the pieces of a message, one selection each
local function makeAll(track, sType, sPieces, tRes, bNew)
  local t = {}
  for s in (sPieces .. ";"):gmatch("([^;]*);") do
    if #t >= MAXP then return nil, "too many pieces" end
    local sel, sWhy = M.Make(track, sType, s, tRes, bNew)
    if not sel or sel:GetLength() == 0 then return nil, sWhy or "not made" end
    t[#t + 1] = sel
  end
  return t
end
-- the same pieces in this game's track, as one selection
local function find(track, sPieces)
  local whole, tAt, tWant, nWant, sFirst = K.CreateSelectionOfWholeTrack(track), {}, {}, 0, nil
  for i = 1, whole:GetLength() do tAt[sign(M.Piece(whole, i, true))] = i end
  for s in (sPieces .. ";"):gmatch("([^;]*);") do
    local okS, k = pcall(sign, s)
    if not okS or not tAt[k] then return nil end
    local x = whole:GetSection(tAt[k])
    if not tWant[x] then nWant = nWant + 1 tWant[x] = true end
    sFirst = sFirst or k
  end
  if nWant == 0 then return nil end
  local one = M.One(whole, tAt[sFirst])
  if nWant == 1 then return one end
  -- (the pieces of a selection follow one another; which way they are counted is asked of the game, not guessed)
  for _, from in ipairs({ one, K.ReverseSelection(one) }) do
    for _, t in ipairs({ { 0, nWant - 1 }, { 1 - nWant, nWant - 1 }, { -(nWant - 1), 0 } }) do
      local okN, sel = pcall(K.NewSelection, from, t[1], t[2])
      if okN and sel and sel:GetLength() == nWant then
        local n, tSeen = 0, {}
        for i = 1, nWant do local x = sel:GetSection(i) if tWant[x] and not tSeen[x] then tSeen[x] = true n = n + 1 end end
        if n == nWant then return sel end
      end
    end
  end
  return nil
end
M.Find = find
-- What the tool asks of the game while it prepares a change: kept in the record of the hierarchy (coop.lua, tHier).
-- rec.tTrack = { sKind, sKey, ops } ; sBad when something of it could not be described (the whole zoo goes then).
function M.Hook(tHier, fnRemote, fnXform, fnOwner)
  local tUndo = {}
  local function put(k, fnSeen)
    local okF, prev = pcall(function() return K[k] end)
    if not okF or type(prev) ~= "function" then return end
    local okS = pcall(rawset, K, k, function(h, ...)
      local rec = h ~= nil and tHier[h]
      if rec and not fnRemote() then
        rec.tTrack = rec.tTrack or { ops = {} }
        local ok, err = pcall(fnSeen, rec.tTrack, ...)
        if not ok then rec.tTrack.sBad = k .. ": " .. tostring(err) end
      end
      return prev(h, ...)
    end)
    if okS then tUndo[#tUndo + 1] = { K, k, prev } end
  end
  local function of(t, track, sKind)
    local sKey = MPZ.SetSync.RideKey(K.GetTrackEntity(track))
    assert(sKey, "a ride without a station")
    assert(t.sKind == nil or t.sKind == sKind and t.sKey == sKey, "two rides in one change")
    t.sKind, t.sKey, t.track = sKind, sKey, track
  end
  local function tun(b) return b and "1" or "0" end
  -- (a new piece is only kept here, and read once the change is made: reading one that is not in the world yet stops the game.
  -- A piece that goes is read at once.)
  put("AddSelection", function(t, sel, _, b1, b2) of(t, sel:GetTrack(), "TRACK") t.ops[#t.ops + 1] = { "A~" .. tun(b1) .. tun(b2) .. "~", sel } end)
  put("RemoveSelection", function(t, sel) of(t, sel:GetTrack(), "TRACK") t.ops[#t.ops + 1] = { "D~0~" .. M.Pieces(sel, true) } end)
  put("ReplaceSelection", function(t, old, new, _, b) of(t, old:GetTrack(), "TRACK") t.ops[#t.ops + 1] = { "R~" .. tun(b) .. "~" .. M.Pieces(old, true) .. "~", new } end)
  put("RemoveHolder", function(t, track) of(t, track, "RIDEDEL") end)
  put("AddAndMoveTrack", function(t, comp, track)
    assert(t.sKind == nil, "two rides in one change")
    t.sKind, t.sType, t.comp, t.track = "RIDE", K.GetRideType(track), comp, track
    assert(clean(t.sType), "type")
  end)
  put("MoveTrack", function(t, comp, track) of(t, track, "RIDEMOVE") t.comp = comp end)
  local function colour(t, sOn, sTag, v, sPieces)
    assert(clean(sTag) and #t.ops == 0, "colour")
    t.ops[1] = { sOn .. "|" .. sTag .. "|" .. rgb(v) .. "|" .. (sPieces or "") }
  end
  put("SetMaterialFlexiColourForTrack", function(t, track, sTag, v) of(t, track, "RIDECOL") colour(t, "T", sTag, v) end)
  put("SetMaterialFlexiColourForCarsOnTrack", function(t, track, sTag, bPattern, v) of(t, track, "RIDECOL") colour(t, bPattern and "C1" or "C0", sTag, v) end)
  put("SetSelectionMaterialColourForSemanticTag", function(t, sel, sTag, v) of(t, sel:GetTrack(), "RIDECOL") colour(t, "S", sTag, v, M.Pieces(sel, true)) end)
  put("SetPatternTextureForCarsOnTrack", function() error("a pattern") end)   -- (not described: the zoo goes)
  -- The way in and the way out of a station (EntranceExitPlacementMode): the tool gives a point, the game finds the place on the
  -- platform nearest to it. What it found is what is told.
  local S, V = W.ridestation, W.volumes
  local tInfo, tJoin = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
  local function put2(o, k, fnSeen)
    local prev = o and o[k]
    if type(prev) ~= "function" then return end
    M.tGatePrev[k] = prev
    if pcall(rawset, o, k, function(self, ...) return fnSeen(prev, self, ...) end) then tUndo[#tUndo + 1] = { o, k, prev } end
  end
  M.tGatePrev = {}
  put2(S, "CreateEntranceExitEditToken", function(prev, self, sPart, sType, ...) local i = prev(self, sPart, sType, ...) if i ~= nil then tInfo[i] = { sPart, sType } end return i end)
  put2(S, "GetEntranceExitEditToken", function(prev, self, st, sType, ...) local i = prev(self, st, sType, ...) if i ~= nil then tInfo[i] = { nil, sType } end return i end)
  local function gate(sK) return function(prev, self, cl, st, i, ...)
    local rec = cl ~= nil and fnOwner(cl)
    if rec and not fnRemote() then
      rec.tTrack = rec.tTrack or { ops = {} }
      local t = rec.tTrack
      local ok, err = pcall(function()
        assert(t.sKind == nil, "two changes in one")
        t.sKind, t.sGate, t.sType = "GATE", sK, assert(tInfo[i] and tInfo[i][2], "which gate")
        t.sKey = assert(MPZ.SetSync.StationKey(S:GetRideStationEntityIDFromEditToken(st)), "station")
        t.sPart = tInfo[i][1] or S:GetRideEntranceExitInfoPrefabName(i)
        assert(clean(t.sPart) and (t.sType == "Entrance" or t.sType == "Exit"), "part")
        t.info = i
      end)
      if not ok then t.sBad = "gate: " .. tostring(err) end
    end
    return prev(self, cl, st, i, ...)
  end end
  put2(S, "AddEntranceExit", gate("N")) put2(S, "MoveEntranceExit", gate("M")) put2(S, "RemoveEntranceExit", gate("D"))
  put2(V, "CreateMoveObjectPlatformGateJoin", function(prev, self, h, ...)
    local o = prev(self, h, ...)
    local rec = h ~= nil and tHier[h]
    if rec and not fnRemote() then rec.gateJoin = o end
    return o
  end)
  M.fnXform = fnXform
  return tUndo
end
-- the message of a change being committed, or nil and why. TRACK and RIDE: asked once the change is made (M.After)
M.tAfter = { TRACK = true, RIDE = true }
function M.Text(t, rec)
  if t.sBad then return nil, t.sBad end
  if t.sKind == "GATE" then
    local s = "-"
    if t.sGate ~= "D" then
      if not rec or not rec.gateJoin then return nil, "no place" end
      local p = rec.gateJoin:GetTransform():GetPos()
      s = f9(p:GetX()) .. "," .. f9(p:GetY()) .. "," .. f9(p:GetZ())
    end
    return "GATE|" .. t.sGate .. "|" .. t.sKey .. "|" .. t.sType .. "|" .. t.sPart .. "|" .. s
  end
  if t.sKind == "TRACK" then
    if #t.ops == 0 then return nil, "nothing in it" end
    local r = {}
    for i, op in ipairs(t.ops) do r[i] = op[1] .. (op[2] and M.Pieces(op[2]) or "") end
    return "TRACK|" .. t.sKey .. "|" .. table.concat(r, "^")
  elseif t.sKind == "RIDECOL" then return "RIDECOL|" .. t.sKey .. "|" .. t.ops[1][1]
  elseif t.sKind == "RIDEDEL" then return "RIDEDEL|" .. t.sKey
  elseif t.sKind == "RIDEMOVE" then return t.sMove and "RIDEMOVE|" .. t.sKey .. "|" .. t.sMove .. "|" .. tostring(t.sAct or ""), "movement"
  elseif t.sKind == "RIDE" then return "RIDE|" .. t.sType .. "|" .. t.sAt:gsub("|", ",") .. "|" .. M.Pieces(K.CreateSelectionOfWholeTrack(t.track)) .. "|" .. tostring(t.sAct or "") end
  return nil, "kind"
end
-- Received. x = what coop.lua lends: newHier, commit, setXform, rigid, wait.
local function flags(clh)
  local g = W.gameterrain
  g:SetTerrainEditOpCollisionFlags(clh:GetTerrainEditOperation(), true, true, false, true, false, g.CheckLakesMode_WhenTerrainCollisionEnabled)
end
local function calc(track) local c = require("Editors.Track.TrackEditCostCalculator"):new() c:Init(track) return c end
local function pay(clh, n) clh:AddCashDelta(n, W.park.ExpenditureCategory_RideConstruction) end
-- the trains may run again (also when the session ends in the middle: Uninstall)
function M.Release()
  local track = M.trBusy
  M.trBusy = nil
  local e, TR = track and K.GetTrackEntity(track), W.trackedrides
  if e then TR:RequestRemoveNormalTrainsOnTrackedRide(e, false) TR:NotifyTrackedRideOfTrackEdit(e, false) end
end
function M.Track(a, x)
  local e = MPZ.SetSync.RideAt(tostring(a[2]))
  local track = e and K.GetTrackHolder(e)
  if not track then return "REFUSED|TRACK|no such ride" end
  local sType = K.GetRideType(track)
  local tRes = db().BuildTrackResData(sType)
  local tDo, sWhy = {}, nil
  for op in (tostring(a[3]) .. "^"):gmatch("([^^]*)^") do
    local k, b, p1, p2 = op:match("^([ADR])~([01]+)~([^~]*)~?([^~]*)$")
    if not k or #tDo > 20 then return "REFUSED|TRACK|not understood" end
    local d = { k = k, b1 = b:sub(1, 1) == "1", b2 = b:sub(2, 2) == "1" }
    if k ~= "A" then d.old = find(track, p1) if not d.old then return "REFUSED|TRACK|pieces this game does not have" end end
    if k ~= "D" then d.new, sWhy = makeAll(track, sType, k == "A" and p1 or p2, tRes) if not d.new then return "REFUSED|TRACK|" .. sWhy end end
    -- (one piece cannot be put in the place of another by itself here when there are several: a station would lose its name,
    -- its rules and its gates)
    if k == "R" and #d.new ~= 1 then for i = 1, d.old:GetLength() do if K.IsStationElement(track, K.GetElementName(d.old:GetSection(i))) then return "REFUSED|TRACK|a station among several pieces replaced" end end end
    tDo[#tDo + 1] = d
  end
  -- (as the tool does when it opens: no train on the track while it changes)
  local TR = W.trackedrides
  M.trBusy = track
  TR:NotifyTrackedRideOfTrackEdit(e, true) TR:RequestRemoveNormalTrainsOnTrackedRide(e, true)
  local ok, r = pcall(function()
    local n0 = 0
    x.wait(function() n0 = n0 + 1 return n0 > 600 or not TR:RequestRemoveNormalTrainsOnTrackedRide_IsPending(e) end)
    local clh, c, n = x.newHier(), calc(track), 0
    flags(clh)
    for _, d in ipairs(tDo) do
      if d.k == "D" then K.RemoveSelection(clh, d.old) n = n + c:MoneyDeltaToDestroySelection(d.old)
      elseif d.k == "R" and #d.new == 1 then K.ReplaceSelection(clh, d.old, d.new[1], K.PreviewReplace, d.b1) n = n + c:MoneyDeltaToReplaceSelection(d.old, d.new[1])
      else
        if d.old then K.RemoveSelection(clh, d.old) n = n + c:MoneyDeltaToReplaceSelection(d.old, d.new[1]) + c:MoneyDeltaToBuildSelection(d.new[1]) * -1 end
        for _, s in ipairs(d.new) do K.AddSelection(clh, s, K.PreviewAdd, d.b1, d.b2) n = n + c:MoneyDeltaToBuildSelection(s) end
      end
    end
    pay(clh, n)
    return x.commit(clh)
  end)
  M.Release()
  if not ok then error(r, 0) end
  return (r and "OK" or "REFUSED") .. "|TRACK"
end
function M.Ride(a, x)
  local sType = tostring(a[2])
  if not clean(sType) then return "REFUSED|RIDE|type" end
  local okR, tRes = pcall(function() local d = db().BuildTrackResData(sType) return known(sType, d.sStationElementName) and d end)
  if not okR or not tRes then return "REFUSED|RIDE|type" end
  local tX = {}
  for s in (tostring(a[3]) .. ","):gmatch("([^,]*),") do tX[#tX + 1] = s end
  if not x.rigid(tX, 1) then return "REFUSED|RIDE|place" end
  local track = K.CreateHolder(sType)
  local t, sWhy = makeAll(track, sType, tostring(a[4]), tRes, true)
  if not t then return "REFUSED|RIDE|" .. sWhy end
  for _, s in ipairs(t) do K.AddSelectionImmeditate(s) end
  local clh = x.newHier()
  pay(clh, require("Editors.Track.TrackEditCostCalculator").MoneyDeltaToBuildEntireTrack(track))
  local comp = clh:CreateCompositeObject({})
  K.AddAndMoveTrack(clh, comp, track)
  local vPos = x.setXform(comp, tX, 1)
  if x.ground then x.ground(comp, a[5]) end
  return (x.commit(clh, vPos) and "OK" or "REFUSED") .. "|RIDE"
end
-- a ride and the movement another player gave it, looked at first; then put in a change of this game
function M.Take(sKey, sMove, x, sAct)
  local e = MPZ.SetSync.RideAt(tostring(sKey))
  local track = e and K.GetTrackHolder(e)
  if not track then return nil, "no such ride" end
  local tX = {}
  for s in (tostring(sMove) .. ","):gmatch("([^,]*),") do tX[#tX + 1] = s end
  if not x.rigid(tX, 1) then return nil, "place" end
  return { track = track, tX = tX, sAct = sAct }
end
function M.Put(clh, t, x)
  local comp = clh:CreateCompositeObject({})
  x.move(clh, comp, t.track)
  local vPos, fnAgain = x.applyMove(comp, t.tX, 1)   -- (the message holds the movement, not a place)
  if x.ground then x.ground(comp, t.sAct) end
  return fnAgain, vPos
end
function M.Move(a, x)
  local t, sWhy = M.Take(a[2], a[3], x, a[4])
  if not t then return "REFUSED|RIDEMOVE|" .. sWhy end
  local clh = x.newHier()
  local fnAgain, vPos = M.Put(clh, t, x)
  -- (put there again for a few frames once shown, as the tool does: a ride that turns was "obstructed" by itself otherwise)
  local function shown()
    local nWay = MPZ.nMoveWay or 1
    for i = 1, 20 do if fnAgain and (nWay == 1 or nWay == 3 and i == 2) then fnAgain() end coroutine.yield() end
    return true
  end
  return (x.commit(clh, vPos, shown) and "OK" or "REFUSED") .. "|RIDEMOVE"
end
-- RPRINT|ride|print: the same track here?
function M.Same(a, x)
  local e = MPZ.SetSync.RideAt(tostring(a[2]))
  local track = e and K.GetTrackHolder(e)
  if not track then return "REFUSED|RPRINT|no such ride" end
  if M.Print(track) ~= tostring(a[3]) then return "REFUSED|RPRINT|the track is not the same here" end
  local x1, z1 = tostring(a[4]):match("^([^,]+),([^,]+)$")
  local x2, z2 = M.Way(e):match("^([^,]+),([^,]+)$")
  if x1 and x2 and math.abs((tonumber(x1) or 0) - tonumber(x2)) + math.abs((tonumber(z1) or 0) - tonumber(z2)) > 0.02 then return "REFUSED|RPRINT|the ride is not turned the same way here" end
  return "OK|RPRINT"
end
function M.Colour(a, x)
  local e = MPZ.SetSync.RideAt(tostring(a[2]))
  local track = e and K.GetTrackHolder(e)
  if not track then return "REFUSED|RIDECOL|no such ride" end
  local sOn, sTag, v = tostring(a[3]), tostring(a[4]), vrgb(a[5])
  local tHas = (sOn == "T" or sOn == "S") and K.GetMaterialFlexiColourForTrack(track) or (sOn == "C0" or sOn == "C1") and K.GetMaterialFlexiColourForCarsOnTrack(track) or {}
  if not v or not tHas[sTag] then return "REFUSED|RIDECOL|" .. (v and "no such colour" or "value") end
  local sel
  if sOn == "S" then sel = find(track, tostring(a[6])) if not sel then return "REFUSED|RIDECOL|pieces this game does not have" end end
  local clh = x.newHier()
  if sOn == "T" then K.SetMaterialFlexiColourForTrack(clh, track, sTag, v)
  elseif sOn == "S" then K.SetSelectionMaterialColourForSemanticTag(clh, sel, sTag, v)
  else K.SetMaterialFlexiColourForCarsOnTrack(clh, track, sTag, sOn == "C1", v) end
  return (x.commit(clh) and "OK" or "REFUSED") .. "|RIDECOL"
end
-- the gates of a station, to compare: which there are, and where to the decimetre
function M.Gates(e)
  local S, r = W.ridestation, {}
  local st = S:GetRideStationEditToken(e)
  for _, x in ipairs({ { "Entrance", "HasEntranceGate" }, { "Exit", "HasExitGate" } }) do
    if S[x[2]](S, e) then
      local i = S:GetEntranceExitEditToken(st, x[1])
      local n = i and S:GetEntranceExitIDForToken(i)
      local p = n and W.transform:CalculateWorldPosition(n)
      r[#r + 1] = x[1] .. (p and string.format("@%.1f,%.1f,%.1f", p:GetX(), p:GetY(), p:GetZ()) or "@?")
    end
  end
  return table.concat(r, " ")
end
local tParts = { Entrance = { StationEntranceGate = true, FlatRideEntranceGate = true }, Exit = { StationExitGate = true, FlatRideExitGate = true } }
function M.Gate(a, x)
  local sK, sType, sPart = tostring(a[2]), tostring(a[4]), tostring(a[5])
  local e, S, V = MPZ.SetSync.StationAt(tostring(a[3])), W.ridestation, W.volumes
  if not e then return "REFUSED|GATE|no such station" end
  if not tParts[sType] or not tParts[sType][sPart] then return "REFUSED|GATE|part" end
  local bHas = S[sType == "Entrance" and "HasEntranceGate" or "HasExitGate"](S, e) and true or false
  if (sK ~= "N" and sK ~= "M" and sK ~= "D") or bHas ~= (sK ~= "N") then return "REFUSED|GATE|" .. (bHas and "one there already" or "none there") end
  local px, py, pz = tostring(a[6]):match("^([^,]+),([^,]+),([^,]+)$")
  px, py, pz = tonumber(px), tonumber(py), tonumber(pz)
  if sK ~= "D" and not (px and py and pz and math.abs(px) < 20000 and math.abs(py) < 20000 and math.abs(pz) < 20000) then return "REFUSED|GATE|place" end
  local st = S:GetRideStationEditToken(e)
  local i = sK == "N" and S:CreateEntranceExitEditToken(sPart, sType) or S:GetEntranceExitEditToken(st, sType)
  local clh = x.newHier()
  clh:SetPerformTerrainModificationsModifyVolumes(false)
  local g = W.gameterrain
  g:SetTerrainEditOpCollisionFlags(clh:GetTerrainEditOperation(), true, false, false, true, true, g.CheckLakesMode_Off, false)
  local nGroup = S:GetPathJoinPartGroupIDForToken(st)
  if sK == "D" then
    V:CreateMoveObjectPlatformGateJoin(clh, nGroup, i, true):Destroy()
    S:RemoveEntranceExit(clh:GetFullUndoChangeList(), st, i)
    return (x.commit(clh, nil, nil, a[7] == "0") and "OK" or "REFUSED") .. "|GATE|D"
  end
  local tok = sK == "N" and S:AddEntranceExit(clh:GetFullUndoChangeList(), st, i) or S:MoveEntranceExit(clh:GetFullUndoChangeList(), st, i)
  local join = V:CreateMoveObjectPlatformGateJoin(clh, nGroup, i, sK == "M")
  V:SetPlatformGateJoinRaycastToGround(join, true)
  -- The place is given before the change is shown, and nothing moves after that. The tool gives it at every frame from the
  -- game's own edit mode; done from a task as here, the game stopped while drawing, twice on the faster PC (25/12/2026), as it
  -- did with paths moved while they were shown (24/12/2026).
  local ride = W.transform:CalculateWorldTransform(e)
  local bFound
  local function put()
    clh:BeginVolumeModificationsBlock()
    join:SetPosition(Vector3:new(px, py, pz), {})
    bFound = V:GetPlatformGateJoinSuccess(join)
    if bFound then W.editors:UpdatePreviewTransform(tok, ride:ToLocal(join:GetTransform())) end
    clh:EndVolumeModificationsBlock()
  end
  if not MPZ.bGateOld then put() end   -- (bGateOld: tests, to compare)
  local ok = x.commit(clh, Vector3:new(px, py, pz), function()
    for _ = 1, 8 do if MPZ.bGateOld then put() end coroutine.yield() end
    if bFound then clh:BeginVolumeModificationsBlock() clh:SetPerformTerrainModificationsModifyVolumes(true) clh:EndVolumeModificationsBlock() end
    return bFound
  end, a[7] == "0")
  return (ok and "OK" or "REFUSED") .. "|GATE|" .. sK .. (bFound and "" or "|no place on the platform")
end
function M.Remove(a, x)
  local e = MPZ.SetSync.RideAt(tostring(a[2]))
  local track = e and K.GetTrackHolder(e)
  if not track then return "REFUSED|RIDEDEL|no such ride" end
  local clh = x.newHier()
  K.RemoveHolder(clh, track)
  pay(clh, require("Editors.Track.TrackEditCostCalculator").MoneyDeltaToDestroyEntireTrack(track))
  return (x.commit(clh) and "OK" or "REFUSED") .. "|RIDEDEL"
end
return "ok"
