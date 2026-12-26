-- Fake player: a gate put in a fence, a pillar or a net over a habitat, through the calls the game's fence tool makes.
-- MPZ.tGate = { sDo = "gate" | "pillar" | "roof" | "noroof", x, y, z (on the fence, or inside the habitat), fx, fz (along the fence), sName, nHigh }
-- Result in MPZ.sGate.
local Vector3 = require("Vector3")
local W = api.world.GetWorldAPIs()
local ed, hb, gt = W.editors, W.habitatboundary, W.gameterrain
local t = MPZ.tGate
MPZ.sGate = "running"
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local ok, r = pcall(function()
    local Y = api.task.YieldFrame
    while api.undo.IsPreviewingChangeList() or api.undo.IsBusy() do Y() end
    local v = Vector3:new(t.x, t.y, t.z)
    local h = ed:CreateUndoOperationsHierarchy()
    h:SetBoundaryEditPreviewModeModifyVolumes(true)
    h:SetPerformTerrainModificationsModifyVolumes(false)
    local op = h:GetTerrainEditOperation()
    gt:SetTerrainEditOpCollisionFlags(op, true, false, false, true, true, gt.CheckLakesMode_WhenTerrainCollisionEnabled, false)
    gt:SetTerrainEditOpGridRenderingEnabled(op, false)
    local bcl = h:GetHabitatBoundaryChangeList()
    h:BeginVolumeModificationsBlock()
    if t.sDo == "gate" then
      -- a ray from the player's eye to the fence, a little from the side
      local d = (v + Vector3:new(0, 0.5, 0)) - (v + Vector3:new(-(t.fz or 0) * 12, 9, (t.fx or 1) * 12))
      local from = v + Vector3:new(-(t.fz or 0) * 12, 9, (t.fx or 1) * 12)
      hb:PlaceAttachableProp(t.sName or "habitatgate", { oHabitatBoundaryChangeList = bcl, vRayStart = from, vRayDir = d / d:Length(), vFacingDirection = Vector3:new(t.fx or 1, 0, t.fz or 0),
        nSmoothness = 1, nPanelMode = hb.PanelMode_FlatTop, nHeightAngleStart = 0, nHeightAngleEnd = 0, nWindowCutDistFromBase = 0.35, nWindowCutDistFromTop = 0.35, nBoundaryExtraFlags = 0,
        nTopRelativeHeight = t.nHigh or 2, nTopWorldHeight = t.y + (t.nHigh or 2), bTopHeightWorldRelative = false, bBottomHeightWorldRelative = false, vPlacePoint = v, bUseHeightDeadZones = false,
        nDeadZoneRange = 0.1, bAlignMultiSelectHeights = false, sBoundaryType = t.sFence or "Brick_Red", sHabitatType = "Standard" })
    elseif t.sDo == "pillar" then
      bcl:AddRoofPillar(hb:CreateNewRoofPillar({ vBasePos = v, vYawPitchRoll = Vector3:new(0, math.rad(-90), 0), nConnectHeight = t.nHigh or 11, sPillarType = t.sName or "Aviary_Netting_01",
        tFlexiColours = hb:NewFlexiColourDataForRoofPillarType("Standard", t.sName or "Aviary_Netting_01") }))
    else
      local e = W.habitat:GetHabitatContainingPoint(v, true, 0.01)
      if not e then h:EndVolumeModificationsBlock() return "REFUSED no habitat there" end
      local id = W.habitat:GetHabitatIDFromEntityID(e)
      if t.sDo == "roof" then bcl:AddRoof(id, { sRoofType = t.sName or "AviaryRoof_Netting_01", nSagFactor = -0.2 }) else bcl:RemoveRoof(id) end
    end
    h:EndVolumeModificationsBlock()
    h:SetCashPos(v)
    local cl = h:GetFullUndoChangeList()
    local wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(cl) end
    while not api.undo.IsOperationComplete(wt) do Y() end
    h:SetPerformTerrainModificationsModifyVolumes(true)
    local b, n = api.undo.CanCommitPreview(pt), 0
    while b == nil and n < 600 do Y() n = n + 1 b = api.undo.CanCommitPreview(pt) end
    if not b then
      local w = {} for k, x in pairs(api.undo.GetCommitFailReasons(pt) or {}) do if x then w[#w + 1] = tostring(k) end end
      wt = api.undo.CancelPreview(pt)
      while not api.undo.IsOperationComplete(wt) do Y() end
      return "REFUSED " .. tostring(b) .. " " .. table.concat(w, " ")
    end
    wt = api.undo.CommitPreview(pt)
    while not api.undo.IsOperationComplete(wt) do Y() end
    api.undo.Checkpoint({})
    return "DONE"
  end)
  MPZ.sGate = ok and tostring(r) or ("ERROR " .. tostring(r))
  MPZ.log("GATE " .. tostring(t.sDo) .. " " .. MPZ.sGate)
end)
return "queued"
