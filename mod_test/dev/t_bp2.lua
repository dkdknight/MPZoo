-- Test: a game blueprint placed as the game's own tool does it (BlueprintPlacementMode over SingleFeatureUndoablePlacementModeBase),
-- so that the other game receives what a player's placement sends. MPZ.tBp = { sPath, x, z, fx, fz }; the steps are in MPZ.sBp.
local Vector3, TransformQ, Quaternion = require("Vector3"), require("TransformQ"), require("Quaternion")
local function S(s) MPZ.sBp = tostring(s) MPZ.log("BP2 " .. tostring(s)) end
local W = api.world.GetWorldAPIs()
local ed, gt, T = W.editors, W.gameterrain, MPZ.tBp
MPZ.sBp = "started"
-- (the task is not kept in MPZ.tTasks, and nothing of it is left behind: a hierarchy that holds a loaded blueprint and is
-- still referenced makes every later LoadBlueprintFromFile fail)
MPZ.hBp = MPZ.Coop.AtTools(function()
  local co = coroutine.create(function()
    local function wait(f) while not f() do coroutine.yield() end end
    local function done(wt) wait(function() return api.undo.IsOperationComplete(wt) end) end
    S("step: load")
    local bLoad, nTry = W.worldserialisation:LoadBlueprintFromFile(T.sPath), 0
    while not bLoad and nTry < 300 do coroutine.yield() nTry = nTry + 1 bLoad = W.worldserialisation:LoadBlueprintFromFile(T.sPath) end
    if not bLoad then S("ERROR load") return end
    S("step: hierarchy")
    local clh = ed:CreateUndoOperationsHierarchy()
    clh:SetPerformTerrainModificationsModifyVolumes(false)
    if T.nVar ~= 2 then gt:SetTerrainEditOpCollisionFlags(clh:GetTerrainEditOperation(), true, false, false, true, true, gt.CheckLakesMode_WhenTerrainCollisionEnabled, false) end
    S("step: wait ready")
    wait(function() return clh:IsLoadedBlueprintReadyForEditing() end)
    local nLakes = clh:GetLoadedBlueprintLakeCount()
    S("step: composite")
    local comp = clh:CreateCompositeObject({})
    clh:AddBlueprintToCompositeObject(comp)
    local bGate = comp:ContainsHabitatBoundary() and comp.CompositeAlignmentType_HabitatGate ~= nil
    comp:DecayCompositeAlignmentType(bGate and comp.CompositeAlignmentType_HabitatGate or comp.CompositeAlignmentType_ItemAligned)
    if api.gamevolatileconfig.GetDefaultToBoundingBoxAlignment() then comp:RequestCompositeAlignmentType(comp.CompositeAlignmentType_BoundingBox) end
    S("step: origin")
    comp:SetCompositeOriginToOBBCentre()
    comp:AlignCompositeRotation()
    local _, d = W.voxelterrain:RayCastAll(Vector3:new(T.x, 500, T.z), Vector3:new(0, -1, 0), 1000)
    local y = 500 - tonumber(tostring(d))
    -- the tool puts the bottom of the blueprint (its control point), not its centre, on the ground
    local nOffY = comp:GetPosition():GetY() - comp:GetControlPoint(Vector3:new(0, -1, 0)):GetY()
    local nGround = y
    y = y + nOffY
    if nLakes > 0 then   -- the tool's vertical snapping for a blueprint with water
      local n = W.voxelterrain:GetVoxelSpanSizeInWorldUnits(W.voxelterrain:GetPrimaryVoxelTerrainEntityID())
      local nOff = comp:GetPosition():GetY() % n
      y = math.floor(y / n) * n + nOff
    end
    local vPos = Vector3:new(T.x, y, T.z)
    if T.nVar == 4 then   -- the terrain edit made at every change, from the start
      clh:BeginVolumeModificationsBlock()
      clh:SetPerformTerrainModificationsModifyVolumes(true)
      ed:SetTerrainActionOnMoveObject(comp, ed.TerrainActionType_PathJoinPartFlatten, true)
      clh:EndVolumeModificationsBlock()
    end
    if T.nVar == 7 then   -- (moved before the preview: the game then refuses the terrain edit of a blueprint that digs)
    clh:BeginVolumeModificationsBlock()
    comp:StartTransformChanges()
    comp:SetTransform(TransformQ.FromOrPos(Quaternion.FromFU(Vector3:new(T.fx or 0, 0, T.fz or 1), Vector3:new(0, 1, 0)), vPos), { bSnappingToTerrain = T.nVar ~= 3 })
    clh:SetCashPos(vPos)
    comp:EndTransformChanges()
    clh:EndVolumeModificationsBlock()
    end
    wait(function() return not api.undo.IsPreviewingChangeList() end)
    S("step: preview")
    local cl = clh:GetFullUndoChangeList()
    local wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do coroutine.yield() wt, pt = api.undo.PreviewChangeList(cl) end
    done(wt)
    -- as the tool does at every frame of its preview: the object is put in place again while the preview is shown
    for _ = 1, (T.nMove or 5) do
      clh:BeginVolumeModificationsBlock()
      comp:StartTransformChanges()
      comp:SetTransform(TransformQ.FromOrPos(Quaternion.FromFU(Vector3:new(T.fx or 0, 0, T.fz or 1), Vector3:new(0, 1, 0)), vPos), { bSnappingToTerrain = true })
      clh:SetCashPos(vPos)
      comp:EndTransformChanges()
      clh:EndVolumeModificationsBlock()
      coroutine.yield()
    end
    for _ = 1, (T.nWait or 30) do coroutine.yield() end   -- (PC 2 stopped twice at the terrain action asked 1 ms after the move)
    S("step: approx")
    local bApprox
    for _ = 1, 300 do
      wait(function() return not W.scenery_puppets:HasPartsRequiringUpdate() end)
      bApprox = api.undo.CanCommitPreviewApprox(pt)
      if bApprox ~= nil then clh:SetCanCommitResultModifyVolumes(bApprox) end
      if bApprox then break end
      coroutine.yield()
    end
    if T.nVar == 5 then for _ = 1, 240 do coroutine.yield() end end   -- time for the terrain edit to be prepared
    S("step: terrain action")
    clh:BeginVolumeModificationsBlock()
    clh:SetPerformTerrainModificationsModifyVolumes(true)
    local nTog, bFlat = comp:GetFlattenTerrainToggleState(), true   -- the tool's rule (BlueprintPlacementMode.OnTryCommitCheck)
    if nTog == ed.FlattenTerrain_Unlocked then bFlat = api.gamevolatileconfig.GetShouldFlattenTerrain() elseif nTog == ed.FlattenTerrain_LockedNeverFlatten then bFlat = false end
    if T.nVar == 1 then bFlat = false end
    MPZ.sBpFlat = tostring(nTog) .. "/" .. tostring(bFlat)
    ed:SetTerrainActionOnMoveObject(comp, bFlat and ed.TerrainActionType_PathJoinPartFlatten or ed.TerrainActionType_None, true)
    clh:EndVolumeModificationsBlock()
    local b, n = api.undo.CanCommitPreview(pt), 0
    while b == nil and n < 600 do coroutine.yield() n = n + 1 b = api.undo.CanCommitPreview(pt) end
    local nMore = 0
    while b ~= true and nMore < 180 do coroutine.yield() nMore = nMore + 1 b = api.undo.CanCommitPreview(pt) end
    MPZ.sBpFlat = tostring(MPZ.sBpFlat) .. " frames=" .. n .. "+" .. nMore
    if b ~= true then
      local okR, r = pcall(function() local t = {} for k, v in pairs(api.undo.GetCommitFailReasons(pt)) do if v then t[#t + 1] = tostring(k) .. "=" .. tostring(v) end end return table.concat(t, ",") end)
      done(api.undo.CancelPreview(pt))
      S("REFUSED flat=" .. tostring(MPZ.sBpFlat) .. " approx=" .. tostring(bApprox) .. " can=" .. tostring(b) .. " y=" .. y .. " why=" .. tostring(r):sub(1, 200)) return
    end
    S("step: commit")
    done(api.undo.CommitPreview(pt))
    S("step: post ops")
    local nPost = 0
    for _, c in pairs(clh:CreateAdditionalPostOpChangelists() or {}) do
      local w2, p2 = api.undo.PreviewChangeList(c)
      while w2 == nil or p2 == nil do coroutine.yield() w2, p2 = api.undo.PreviewChangeList(c) end
      done(w2)
      local b2 = api.undo.CanCommitPreview(p2)
      while b2 == nil do coroutine.yield() b2 = api.undo.CanCommitPreview(p2) end
      if b2 then done(api.undo.CommitPreview(p2)) else done(api.undo.CancelPreview(p2)) end
      nPost = nPost + 1
    end
    api.undo.Checkpoint({ sMode = "editors.blueprint.blueprintplacementmode" })
    S(string.format("PLACED flat=" .. tostring(MPZ.sBpFlat) .. " gate=%s lakes=%d post=%d y=%.3f ground=%.3f", tostring(bGate), nLakes, nPost, y, nGround))
  end)
  while true do
    local ok, err = coroutine.resume(co)
    if not ok then S("ERROR " .. tostring(err)) break end
    if coroutine.status(co) == "dead" then break end
    if coroutine.yield() then break end
  end
  co = nil MPZ.hBp = nil
  collectgarbage() collectgarbage()
end)
return "started"
