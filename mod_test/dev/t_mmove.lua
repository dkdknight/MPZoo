-- Fake player: a selection moved or copied as the game's tool does it (MultiFeatureMoveMode over
-- SingleFeatureUndoablePlacementModeBase): path chunks, and parts if asked, given to one composite object whose origin is
-- put at the centre of what it holds, moved step by step while it is previewed, then committed.
-- MPZ.tMm = { tPts = { {x, y, z}, ... } (a point on each chunk), tParts = { part ids } (or bGroup: MPZ.tGroupIds),
--   bRide (the first ride too), dx, dy, dz (how far), nYaw (degrees, turned about the centre), bClone, nSteps }.   Result in MPZ.sMm.
local Vector3, TransformQ, Quaternion = require("Vector3"), require("TransformQ"), require("Quaternion")
local W = api.world.GetWorldAPIs()
local ed, gt = W.editors, W.gameterrain
local t = MPZ.tMm
MPZ.sMm = "running"
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local pt
  local ok, r = pcall(function()
    local Y = api.task.YieldFrame
    local function M(x) MPZ.log("MMOVE step: " .. x) end
    while api.undo.IsPreviewingChangeList() or api.undo.IsBusy() do Y() end
    local ids, seen = {}, {}
    for _, p in ipairs(t.tPts or {}) do
      local id = MPZ.Coop.ChunkAt(Vector3:new(p[1], p[2], p[3]))
      if id and not seen[id] then seen[id] = true ids[#ids + 1] = id end
    end
    local tParts = t.tParts or (t.bGroup and MPZ.tGroupIds) or {}
    local track
    if t.bRide then
      for _, n in pairs(W.rides:GetAllRides() or {}) do W.rides:CloseRide(n) track = api.track.GetTrackHolder(n) break end
      if not track then return "REFUSED no ride" end
    end
    if #ids == 0 and #tParts == 0 then return "REFUSED nothing there" end
    M("hierarchy, " .. #ids .. " chunk(s), " .. #tParts .. " part(s)")
    local clh = ed:CreateUndoOperationsHierarchy()
    clh:SetPerformTerrainModificationsModifyVolumes(false)
    local op = clh:GetTerrainEditOperation()
    gt:SetTerrainEditOpCollisionFlags(op, true, false, false, true, true, gt.CheckLakesMode_WhenTerrainCollisionEnabled, false)
    gt:SetTerrainEditOpGridRenderingEnabled(op, false)
    local comp = clh:CreateCompositeObject({})
    clh:BeginVolumeModificationsBlock()
    if #tParts > 0 then
      -- (SceneryEditHelper.Yielding_AddSelectionToCompositeObject)
      local tok, tC, tObj = api.entity.CreateRequestCompletionToken(), {}, {}
      for _, id in ipairs(tParts) do if W.placement:GetPartResourceName(id) then tC[#tC + 1] = clh:EditExistingPart(id, 0, tok) end end
      while not api.entity.HaveRequestsCompleted(tok) do Y() end
      for i, c in ipairs(tC) do tObj[i] = clh:StartEditingPart_Scenery(c) end
      if #tObj > 0 then clh:AddPartsToCompositeObject(comp, tObj) end
    end
    for _, id in ipairs(ids) do clh:AddVolumeChunkToCompositeObject(comp, id, t.bClone and true or false, #ids <= 25) end
    if track then api.track.MoveTrack(clh, comp, track) end   -- (MultiFeatureMoveMode._AddTrackedRides)
    comp:DecayCompositeAlignmentType(comp.CompositeAlignmentType_BoundingBox)
    comp:SetCompositeOriginToOBBCentre()
    comp:AlignCompositeRotation()
    -- The selection is put where the player would drop it before the preview starts, in several steps, and nothing moves once
    -- it is shown: the tool moves it at every frame from the game's own edit mode; done from a task as here, a path moved
    -- while it is previewed stops the game now and then, the mod's hooks removed or not (t_path2.lua, and 24/12/2026 here).
    local p0, q0 = comp:GetPosition(), comp:GetQuaternion()
    local n = t.nSteps or 4
    for i = 1, n do
      local q = q0
      if t.nYaw then q = Quaternion.FromYawPitchRoll(Vector3:new(math.rad(t.nYaw) * i / n, 0, 0)) end
      comp:SetTransform(TransformQ.FromOrPos(q, p0 + Vector3:new((t.dx or 0) * i / n, (t.dy or 0) * i / n, (t.dz or 0) * i / n)), {})
    end
    clh:EndVolumeModificationsBlock()
    M("preview")
    local cl = clh:GetFullUndoChangeList()
    local wt
    wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(cl) end
    while not api.undo.IsOperationComplete(wt) do Y() end
    for _ = 1, 20 do if track and #ids == 0 then comp:SetTransform(comp:GetTransform(), {}) end Y() end
    local p1, f1 = comp:GetPosition(), comp:GetQuaternion():GetF()
    M("placement asked")
    clh:BeginVolumeModificationsBlock()
    clh:SetPerformTerrainModificationsModifyVolumes(true)
    clh:EndVolumeModificationsBlock()
    local b, k = api.undo.CanCommitPreview(pt), 0
    while b == nil and k < 600 do Y() k = k + 1 b = api.undo.CanCommitPreview(pt) end
    if b ~= true then
      local okR, s = pcall(function() local x = {} for kk, y in pairs(api.undo.GetCommitFailReasons(pt)) do if y then x[#x + 1] = tostring(kk) end end return table.concat(x, ",") end)
      wt = api.undo.CancelPreview(pt) pt = nil
      while not api.undo.IsOperationComplete(wt) do Y() end
      return "REFUSED can=" .. tostring(b) .. " " .. tostring(s):sub(1, 120)
    end
    M("commit")
    wt = api.undo.CommitPreview(pt) pt = nil
    while not api.undo.IsOperationComplete(wt) do Y() end
    api.undo.Checkpoint({ sMode = "MultiFeatureMoveMode" })
    return string.format("DONE chunks=%d parts=%d from %.2f,%.2f,%.2f to %.2f,%.2f,%.2f f=%.2f,%.2f", #ids, #tParts, p0:GetX(), p0:GetY(), p0:GetZ(), p1:GetX(), p1:GetY(), p1:GetZ(), f1:GetX(), f1:GetZ())
  end)
  if not ok and pt then pcall(api.undo.CancelPreview, pt) end   -- (never leave a preview open)
  MPZ.sMm = ok and tostring(r) or ("ERROR " .. tostring(r))
  MPZ.log("MMOVE " .. MPZ.sMm)
end)
return "queued"
