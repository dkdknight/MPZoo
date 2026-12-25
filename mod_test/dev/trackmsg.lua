-- The track of a transport ride, built, extended, changed, moved or removed: described to the other games piece by piece, instead
-- of sending the whole zoo. Entity ids are not the same in two games: a ride is named by the place of its first station
-- (setsync.lua, RideKey), a piece by its element and its two ends, which the game gives and takes with all their digits.
-- Loaded by coop.lua, which sends and receives:
--   TRACK|ride|op^op...      op = A~tunnel~pieces   D~pieces   R~tunnel~old pieces~new pieces
--   RIDE|type|movement|pieces      RIDEDEL|ride      RIDEMOVE|ride|movement
--   RPRINT|ride|what the whole track looks like once done (the other games compare, and ask for the zoo when theirs is not the same)
local Vector3, TransformQ = require("Vector3"), require("TransformQ")
local K = api.track
local M = {}
MPZ.TrackMsg = M
local W = api.world.GetWorldAPIs()
local MAXP = 400                             -- pieces of one message
local function f9(x) return string.format("%.9g", x) end
local function db() return require("Editors.Track.TrackedRideDatabaseQuery") end
local function clean(s) return type(s) == "string" and #s > 0 and #s < 80 and not s:find("[^%w_%-%.]") end
local function ends(p)
  local v, r = p:GetPos(), p:GetYawPitchRoll()
  return table.concat({ f9(v:GetX()), f9(v:GetY()), f9(v:GetZ()), f9(r:GetX()), f9(r:GetY()), f9(r:GetZ()), f9(p:GetTwist()) }, ",")
end
-- The two ends of a piece alone, always read the same way whatever the selection it was in.
function M.Ends(one) return one:GetSelectionEndJoinPoint(true), one:GetSelectionStartJoinPoint(false) end
function M.Piece(track, x)
  local s, r = K.GetElementName(x), {}
  local one = K.CreateSelectionOfSingleSection(x)
  assert(clean(s) and one:GetLength() == 1, "a piece without a name")
  for k, v in pairs(K.GetTrackParams(x)) do r[#r + 1] = tostring(k) .. "=" .. f9(v) end
  table.sort(r)
  local a, b = M.Ends(one)
  return (K.IsStationElement(track, s) and "T" or K.IsFlexibleElement(track, s) and "F" or "S") .. "!" .. s .. "!" .. ends(a) .. "!" .. ends(b) .. "!" .. table.concat(r, ",")
end
function M.Pieces(sel)
  local t, track, n = {}, sel:GetTrack(), sel:GetLength()
  assert(n > 0 and n <= MAXP, "number of pieces")
  for i = 1, n do t[i] = M.Piece(track, sel:GetSection(i)) end
  return table.concat(t, ";")
end
-- what a piece is recognised by in another game: its element and its two ends, to the centimetre
local function sign(s)
  local _, el, a, b = s:match("^(%a)!([^!]*)!([^!]*)!([^!]*)!")
  local function at(e) local x, y, z = e:match("([^,]+),([^,]+),([^,]+)") return string.format("%.2f,%.2f,%.2f", tonumber(x) + 0.0, tonumber(y) + 0.0, tonumber(z) + 0.0):gsub("%-0%.00", "0.00") end
  local p, q = at(a), at(b)
  return el .. "@" .. (p < q and p .. "/" .. q or q .. "/" .. p)
end
M.Sign = sign
function M.Print(track)
  local sel = K.CreateSelectionOfWholeTrack(track)
  local t, n, h = {}, sel:GetLength(), 5381
  for i = 1, n do t[i] = sign(M.Piece(track, sel:GetSection(i))) end
  table.sort(t)
  for c in table.concat(t, ";"):gmatch(".") do h = (h * 33 + c:byte()) % 2147483647 end
  return n .. "," .. h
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
function M.Make(track, sType, s, tRes)
  local sKind, el, a, b, sP = s:match("^(%a)!([^!]*)!([^!]*)!([^!]*)!([^!]*)$")
  local tP = clean(el) and known(sType, el)
  if not tP then return nil, "element " .. tostring(el) end
  if sKind ~= (K.IsStationElement(track, el) and "T" or K.IsFlexibleElement(track, el) and "F" or "S") then return nil, "kind" end
  local p, q = join(a), join(b)
  if not p or not q then return nil, "ends" end
  local t = {}
  for k, d in pairs(tP) do t[k] = d.nDefault end
  for sk, sv in sP:gmatch("([^,=]+)=([^,]*)") do
    local k, v = math.tointeger(tonumber(sk)), tonumber(sv)
    if not k or not v or v ~= v or math.abs(v) > 1e6 then return nil, "parameter" end
    if tP[k] then t[k] = v end
  end
  if sKind == "F" then return K.CreateSelection(track, p, q, el, t, tRes.tFlexiColourData, false) end
  if sKind == "T" then
    return K.CreateStation(track, p, q, el, { nPlatformHeight = tRes.nPlatformHeight, nHeightAbovePlatform = tRes.nHeightAbovePlatform, nTrackGapWidth = tRes.nTrackGapWidth,
      nTrackBlockWidth = tRes.nTrackBlockWidth, nPlatformBlockWidth = tRes.nPlatformBlockWidth }, t, tRes.tFlexiColourData)
  end
  local pOut = p:Reversed()
  local tr = K.GetElementTransformToMatchPoint(track, el, 1, pOut, t)
  local tJ = K.GetElementJoinPointsForTransform(track, el, tr, t)
  tJ[1], tJ[2] = pOut, q
  return K.CreateSpecial(track, tJ, el, tr, t, tRes.tFlexiColourData, 1)
end
-- the pieces of a message, one selection each
local function makeAll(track, sType, sPieces, tRes)
  local t = {}
  for s in (sPieces .. ";"):gmatch("([^;]*);") do
    if #t >= MAXP then return nil, "too many pieces" end
    local sel, sWhy = M.Make(track, sType, s, tRes)
    if not sel or sel:GetLength() == 0 then return nil, sWhy or "not made" end
    t[#t + 1] = sel
  end
  return t
end
-- the same pieces in this game's track, as one selection
local function find(track, sPieces)
  local whole, tAt, tWant, nWant, sFirst = K.CreateSelectionOfWholeTrack(track), {}, {}, 0, nil
  for i = 1, whole:GetLength() do local x = whole:GetSection(i) tAt[sign(M.Piece(track, x))] = x end
  for s in (sPieces .. ";"):gmatch("([^;]*);") do
    local okS, k = pcall(sign, s)
    if not okS or not tAt[k] then return nil end
    if not tWant[tAt[k]] then nWant = nWant + 1 tWant[tAt[k]] = true end
    sFirst = sFirst or k
  end
  if nWant == 0 then return nil end
  local one = K.CreateSelectionOfSingleSection(tAt[sFirst])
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
function M.Hook(tHier, fnRemote, fnXform)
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
  put("AddSelection", function(t, sel, _, b1, b2) of(t, sel:GetTrack(), "TRACK") t.ops[#t.ops + 1] = "A~" .. tun(b1) .. tun(b2) .. "~" .. M.Pieces(sel) end)
  put("RemoveSelection", function(t, sel) of(t, sel:GetTrack(), "TRACK") t.ops[#t.ops + 1] = "D~0~" .. M.Pieces(sel) end)
  put("ReplaceSelection", function(t, old, new, _, b) of(t, old:GetTrack(), "TRACK") t.ops[#t.ops + 1] = "R~" .. tun(b) .. "~" .. M.Pieces(old) .. "~" .. M.Pieces(new) end)
  put("RemoveHolder", function(t, track) of(t, track, "RIDEDEL") end)
  put("AddAndMoveTrack", function(t, comp, track)
    assert(t.sKind == nil, "two rides in one change")
    t.sKind, t.sType, t.comp, t.track = "RIDE", K.GetRideType(track), comp, track
    assert(clean(t.sType), "type")
    t.ops[1] = M.Pieces(K.CreateSelectionOfWholeTrack(track))
  end)
  put("MoveTrack", function(t, comp, track) of(t, track, "RIDEMOVE") t.comp = comp end)
  -- (colours of the track or of the trains: not described yet)
  for _, k in ipairs({ "SetMaterialFlexiColourForTrack", "SetMaterialFlexiColourForCarsOnTrack", "SetPatternTextureForCarsOnTrack", "SetSelectionMaterialColourForSemanticTag" }) do
    put(k, function() error("a colour") end)
  end
  M.fnXform = fnXform
  return tUndo
end
-- the message of a change being committed, or nil and why
function M.Text(t)
  if t.sBad then return nil, t.sBad end
  if t.sKind == "TRACK" then
    if #t.ops == 0 then return nil, "nothing in it" end
    return "TRACK|" .. t.sKey .. "|" .. table.concat(t.ops, "^")
  elseif t.sKind == "RIDEDEL" then return "RIDEDEL|" .. t.sKey
  elseif t.sKind == "RIDEMOVE" then return "RIDEMOVE|" .. t.sKey .. "|" .. M.fnXform(t.comp):gsub("|", ",")
  elseif t.sKind == "RIDE" then return "RIDE|" .. t.sType .. "|" .. M.fnXform(t.comp):gsub("|", ",") .. "|" .. t.ops[1] end
  return nil, "kind"
end
-- Received. x = what coop.lua lends: newHier, commit, setXform, rigid, wait.
local function flags(clh)
  local g = W.gameterrain
  g:SetTerrainEditOpCollisionFlags(clh:GetTerrainEditOperation(), true, true, false, true, false, g.CheckLakesMode_WhenTerrainCollisionEnabled)
end
local function calc(track) local c = require("Editors.Track.TrackEditCostCalculator"):new() c:Init(track) return c end
local function pay(clh, n) clh:AddCashDelta(n, W.park.ExpenditureCategory_RideConstruction) end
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
    tDo[#tDo + 1] = d
  end
  -- (as the tool does when it opens: no train on the track while it changes)
  local TR = W.trackedrides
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
  local e2 = K.GetTrackEntity(track)
  if e2 then TR:RequestRemoveNormalTrainsOnTrackedRide(e2, false) TR:NotifyTrackedRideOfTrackEdit(e2, false) end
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
  local t, sWhy = makeAll(track, sType, tostring(a[4]), tRes)
  if not t then return "REFUSED|RIDE|" .. sWhy end
  for _, s in ipairs(t) do K.AddSelectionImmeditate(s) end
  local clh = x.newHier()
  pay(clh, require("Editors.Track.TrackEditCostCalculator").MoneyDeltaToBuildEntireTrack(track))
  local comp = clh:CreateCompositeObject({})
  K.AddAndMoveTrack(clh, comp, track)
  local vPos = x.setXform(comp, tX, 1)
  return (x.commit(clh, vPos) and "OK" or "REFUSED") .. "|RIDE"
end
function M.Move(a, x)
  local e = MPZ.SetSync.RideAt(tostring(a[2]))
  local track = e and K.GetTrackHolder(e)
  if not track then return "REFUSED|RIDEMOVE|no such ride" end
  local tX = {}
  for s in (tostring(a[3]) .. ","):gmatch("([^,]*),") do tX[#tX + 1] = s end
  if not x.rigid(tX, 1) then return "REFUSED|RIDEMOVE|place" end
  local clh = x.newHier()
  local comp = clh:CreateCompositeObject({})
  x.move(clh, comp, track)
  comp:SetCompositeOriginToOBBCentre()   -- (as TrackPlacementMode.MoveExisting: the place in the message is that of this centre)
  local vPos = x.setXform(comp, tX, 1)
  return (x.commit(clh, vPos) and "OK" or "REFUSED") .. "|RIDEMOVE"
end
-- RPRINT|ride|print: the same track here?
function M.Same(a, x)
  local e = MPZ.SetSync.RideAt(tostring(a[2]))
  local track = e and K.GetTrackHolder(e)
  if not track then return "REFUSED|RPRINT|no such ride" end
  return (M.Print(track) == tostring(a[3]) and "OK|RPRINT" or "REFUSED|RPRINT|the track is not the same here")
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
