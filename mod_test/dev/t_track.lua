-- Fake player: one change of the track of the first ride, made as the game's tools make it. MPZ.tTrackDo = { s = "del"|"extend"|"add"|"move"|"remove", ... }
-- Result in MPZ.sTrack.
local Vector3, TransformQ, Quaternion = require("Vector3"), require("TransformQ"), require("Quaternion")
local W, K, T = api.world.GetWorldAPIs(), api.track, MPZ.tTrackDo
local function S(s) MPZ.sTrack = tostring(s) MPZ.log("TRACK TEST " .. tostring(s)) end
MPZ.sTrack = "running"
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local co = coroutine.create(function()
    local Y = coroutine.yield
    local function done(wt) while not api.undo.IsOperationComplete(wt) do Y() end end
    local track, e
    for _, n in pairs(W.rides:GetAllRides() or {}) do if not T.key or MPZ.SetSync.RideKey(n) == T.key then e = n end end
    if not e then S("no ride") return end
    track = K.GetTrackHolder(e)
    local Cost = require("Editors.Track.TrackEditCostCalculator")
    local c = Cost:new() c:Init(track)
    while api.undo.IsPreviewingChangeList() or api.undo.IsBusy() do Y() end
    local clh = W.editors:CreateUndoOperationsHierarchy()
    local nCash, fnEach = 0, nil
    if T.s == "move" then
      local comp = clh:CreateCompositeObject({})
      K.MoveTrack(clh, comp, track)
      comp:SetCompositeOriginToOBBCentre()
      local p, q = comp:GetPosition(), comp:GetQuaternion()
      local v = Vector3:new(p:GetX() + T.x, p:GetY() + (T.y or 0), p:GetZ() + T.z)
      fnEach = function() comp:SetTransform(TransformQ.FromOrPos(q, v), {}) end
      fnEach()
    elseif T.s == "select" then   -- (moved with the selection tool: MultiFeatureMoveMode puts the origin, and turns it, by itself)
      local comp = clh:CreateCompositeObject({})
      K.MoveTrack(clh, comp, track)
      comp:DecayCompositeAlignmentType(comp.CompositeAlignmentType_BoundingBox)
      comp:SetCompositeOriginToOBBCentre() comp:AlignCompositeRotation()
      local p, q = comp:GetPosition(), comp:GetQuaternion()
      local v, f = Vector3:new(p:GetX() + T.x, p:GetY() + (T.y or 0), p:GetZ() + T.z), q:GetF()
      local a = math.atan(f:GetX(), f:GetZ()) + (T.a or 0.4)
      local q2 = Quaternion.FromFU(Vector3:new(math.sin(a), 0, math.cos(a)), Vector3:new(0, 1, 0))
      fnEach = function() comp:SetTransform(TransformQ.FromOrPos(q2, v), {}) end
      fnEach()
    elseif T.s == "demolish" then   -- (the demolition brush: DemolishEditMode, SceneryUtils.StartDeleteTrackedRides)
      nCash = Cost.MoneyDeltaToDestroyEntireTrack(track)
      local comp = clh:CreateCompositeObject({})
      K.MoveTrack(clh, comp, track)
      comp:Destroy()
    elseif T.s == "remove" then
      K.RemoveHolder(clh, track) nCash = Cost.MoneyDeltaToDestroyEntireTrack(track)
    else
      W.gameterrain:SetTerrainEditOpCollisionFlags(clh:GetTerrainEditOperation(), true, true, false, true, false, W.gameterrain.CheckLakesMode_WhenTerrainCollisionEnabled)
      local st = K.FindStation(track)
      if T.s == "del" then
        local whole = K.CreateSelectionOfWholeTrack(track)
        local x for i = 1, whole:GetLength() do if not K.IsStationElement(track, K.GetElementName(whole:GetSection(i))) then x = i if i >= (T.i or 1) then break end end end
        local sel = (whole:GetLength() == 1 and whole or K.NewSelection(whole, 1 - x, 1 - whole:GetLength()))
        K.RemoveSelection(clh, sel) nCash = c:MoneyDeltaToDestroySelection(sel)
      elseif T.s == "extend" then
        local new = K.CreateModifiedStation(st, K.GetStationJoinPointsForExtend(st, T.n or 4))
        K.ReplaceSelection(clh, st, new, K.PreviewAdd, false) nCash = c:MoneyDeltaToReplaceSelection(st, new)
      elseif T.s == "add" then
        local V = require("Editors.Track.TrackEditValues")
        local tV = V:new() tV:Init(require("Editors.Track.TrackedRideDatabaseQuery").BuildTrackResData(K.GetRideType(track)))
        local free = K.GetFreeEnds(track)[1]
        local bRev = K.FindJoinDirection(free) == K.TrackDirection_In
        tV.Curve:SetValue(T.nCurve or 0.3)
        local a = free:GetJoinPoint(1, false)
        local sel = K.CreateSelection(track, a, tV:BuildEndPoint(a, bRev), tV.sElementName, tV:GetTrackParams(tV.sElementName), tV.tFlexiColours, bRev)
        K.AddSelection(clh, sel, K.PreviewAdd, false, false) nCash = c:MoneyDeltaToBuildSelection(sel)
      end
    end
    clh:AddCashDelta(nCash, W.park.ExpenditureCategory_RideConstruction)
    local cl = clh:GetFullUndoChangeList()
    local wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(cl) end
    done(wt)
    for _ = 1, 20 do if fnEach then fnEach() end Y() end
    local b, n = api.undo.CanCommitPreview(pt), 0
    while b ~= true and n < 200 do Y() n = n + 1 b = api.undo.CanCommitPreview(pt) end
    if b ~= true then
      local okR, r = pcall(function() local t = {} for k, v in pairs(api.undo.GetCommitFailReasons(pt)) do if v then t[#t + 1] = tostring(k) .. "=" .. tostring(v) end end return table.concat(t, ",") end)
      done(api.undo.CancelPreview(pt)) S("REFUSED " .. tostring(r):sub(1, 200)) return
    end
    done(api.undo.CommitPreview(pt))
    api.undo.Checkpoint({ sMode = "TrackEditMode" })
    -- (undone at once: what the change looked like must not be said to the others any more)
    if T.nUndo then for _ = 1, T.nUndo do Y() end while api.undo.IsBusy() do Y() end done(api.undo.Undo()) end
    S("DONE " .. T.s)
  end)
  while true do
    local ok, err = coroutine.resume(co)
    if not ok then S("ERROR " .. tostring(err)) return end
    if coroutine.status(co) == "dead" then return end
    if api.task.YieldFrame() then return end
  end
end)
return "started"
