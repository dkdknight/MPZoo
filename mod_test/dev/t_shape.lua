-- Test: a shape of path stamped or drawn, or a hole cut in the paths with the same tools, as the path tool does it
-- (PathEditUIMode._BeginStampMode over VolumeMoveMode, _BeginDrawMode and _BeginDrawCutMode over VolumeDrawingMode).
-- MPZ.tShape = { bCut, bDraw, x, y, z (its centre), s (half its side), nCover (the n-th standard covering, for a path) }.
-- The result is in MPZ.sShape.
local Vector3, TransformQ, Quaternion = require("Vector3"), require("TransformQ"), require("Quaternion")
local function S(s) MPZ.sShape = tostring(s) MPZ.log("SHAPE " .. tostring(s)) end
local W = api.world.GetWorldAPIs()
local ed, gt, vol, T = W.editors, W.gameterrain, W.volumes, MPZ.tShape
MPZ.sShape = "running"
MPZ.hShape = api.task.Spawn(function()
  local co = coroutine.create(function()
    local Y = coroutine.yield
    local sType, tStyle, sEdge, tEdge, nClip, nGround = "CutHole", {}, "CutHole", {}, vol.ClipPriority_Magic, vol.GroundedRequest_None
    if not T.bCut then
      local D = api.database
      local q = D.GetPreparedStatementInstance("Paths", "GetPathUIDataForPathCategory")
      D.BindParameter(q, 1, "Standard") D.BindComplete(q) D.Step(q)
      local t = D.GetAllResults(q)
      local x = t[((T.nCover or 1) - 1) % #t + 1]
      vol:SetVCOutlineType(x[2]:lower()) vol:SetVCOutlineSurfaceType(x[3]:lower())
      sType, tStyle, sEdge, tEdge, nClip, nGround = vol:GetVCOutlineType(), vol:GetVCOutlineStyle(), vol:GetVCEdgeType(), vol:GetVCEdgeStyle(), vol.ClipPriority_Normal or 0, vol:GetVCGroundedRequest()
    end
    local function outline(ox, oy, oz)
      local s, o = T.s or 1, { sOutlineType = sType, tOutlineStyle = tStyle }
      for i, p in ipairs({ { -s, -s }, { s, -s }, { s, s }, { -s, s } }) do o[i] = { vPos = Vector3:new(ox + p[1], oy, oz + p[2]), nRadius = 0, nDepth = T.bCut and T.bDraw and 0 or vol:GetVCDepth(), sEdgeType = sEdge, tEdgeStyle = tEdge } end
      return o
    end
    while api.undo.IsPreviewingChangeList() or api.undo.IsBusy() do Y() end
    local clh = ed:CreateUndoOperationsHierarchy()
    clh:BeginVolumeModificationsBlock()
    clh:SetPerformTerrainModificationsModifyVolumes(false)
    gt:SetTerrainEditOpCollisionFlags(clh:GetTerrainEditOperation(), true, false, false, true, true, gt.CheckLakesMode_Off, false)
    gt:SetTerrainEditOpGridRenderingEnabled(clh:GetTerrainEditOperation(), false)
    local comp = clh:CreateCompositeObject({})
    clh:SetErrorOnPathMergeUnchangedModifyVolumes(not vol:GetVCPriority())
    if T.bCut then clh:SetMagicModeModifyVolumes(vol.MagicMode_CutPaths) elseif T.bDraw then clh:SetMagicModeModifyVolumes(vol.MagicMode_Standard) end
    if T.bDraw then
      vol:CreateMoveObjectForVolumeOutline(comp, clh, outline(T.x, T.y, T.z), nClip, nGround, false)
      ed:SetTerrainActionOnMoveObject(comp, vol:GetVCTerrainAction())
    else
      local mo = vol:CreateMoveObjectForVolumeOutline(comp, clh, outline(0, 0, 0), nClip, nGround, true)
      vol:SetStampInfoOnMoveObject(mo, 0.25, 4, 1)
      comp:DecayCompositeAlignmentType(comp.CompositeAlignmentType_Average)
      comp:SetCompositeOriginToOBBCentre() comp:AlignCompositeRotation()
      mo = mo or comp
      mo:SetTransform(TransformQ.FromOrPos(Quaternion.Identity, Vector3:new(T.x, T.y, T.z)), {})
      ed:SetTerrainActionOnMoveObject(mo, vol:GetVCTerrainAction())
    end
    clh:EndVolumeModificationsBlock()
    local cl = clh:GetFullUndoChangeList()
    local wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(cl) end
    while not api.undo.IsOperationComplete(wt) do Y() end
    local b
    for _ = 1, 30 do b = api.undo.CanCommitPreview(pt) if b ~= nil then clh:SetCanCommitResultModifyVolumes(b) end Y() end
    clh:BeginVolumeModificationsBlock() clh:SetPerformTerrainModificationsModifyVolumes(true) clh:EndVolumeModificationsBlock()
    local n = 0
    b = api.undo.CanCommitPreview(pt)
    while b == nil and n < 600 do Y() n = n + 1 b = api.undo.CanCommitPreview(pt) end
    if b ~= true then
      local okR, r = pcall(function() local t = {} for k, v in pairs(api.undo.GetCommitFailReasons(pt)) do if v then t[#t + 1] = tostring(k) end end return table.concat(t, ",") end)
      wt = api.undo.CancelPreview(pt)
      while not api.undo.IsOperationComplete(wt) do Y() end
      S("REFUSED " .. tostring(r):sub(1, 160)) return
    end
    wt = api.undo.CommitPreview(pt)
    while not api.undo.IsOperationComplete(wt) do Y() end
    api.undo.Checkpoint({})
    S("DONE " .. sType)
  end)
  while true do
    local ok, err = coroutine.resume(co)
    if not ok then S("ERROR " .. tostring(err)) return end
    if coroutine.status(co) == "dead" then return end
    if api.task.YieldFrame() then return end
  end
end)
return "started"
