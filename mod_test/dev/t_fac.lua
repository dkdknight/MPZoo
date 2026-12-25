-- Fake player: a building placed as the scenery tool places it (Scenery/SubModePlacement): hierarchy, the new part, what the
-- ground is asked to do under it (flatten when the player's option is on), preview, the part follows the cursor, commit.
-- MPZ.tFac = { sName, x, y, z, nAct }   Result in MPZ.sFac.
local Vector3, TransformQ, Quaternion = require("Vector3"), require("TransformQ"), require("Quaternion")
local W = api.world.GetWorldAPIs()
local gt, ed = W.gameterrain, W.editors
local t = MPZ.tFac
MPZ.sFac = "running"
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local ok, r = pcall(function()
    local Y = api.task.YieldFrame
    local function M(x) MPZ.log("FAC step: " .. x) end
    while api.undo.IsPreviewingChangeList() do Y() end
    local v = Vector3:new(t.x, t.y, t.z)
    local nAct = t.nAct or ed.TerrainActionType_PathJoinPartFlatten
    M("hierarchy")
    local clh = ed:CreateUndoOperationsHierarchy()
    clh:BeginVolumeModificationsBlock()
    local tok = api.entity.CreateRequestCompletionToken()
    local c = clh:CreateNewPart(t.sName, tok)
    while not api.entity.HaveRequestsCompleted(tok) do Y() end
    local obj = clh:StartEditingPart_Scenery(c)
    clh:SetPerformTerrainModificationsModifyVolumes(false)
    M("state " .. tostring(obj:GetFlattenTerrainToggleState()) .. ", terrain action " .. tostring(nAct))
    ed:SetTerrainActionOnMoveObject(obj, nAct, true)
    obj:SetTransform(TransformQ.FromOrPos(Quaternion.Identity, v), {})
    if obj:IsGridObject() then   -- (as SubModePlacement._EnsureGroupForGridObject: the game does not save it otherwise)
      local tokG = api.entity.CreateRequestCompletionToken()
      local cG = clh:CreateNewPart("PartDataBuildingGroup", tokG)
      while not api.entity.HaveRequestsCompleted(tokG) do Y() end
      local oG = clh:StartEditingPart_Group(cG)
      oG:SetNameFromType(W.scenery_group.GroupType_Scenery)
      oG:AddMember(obj)
    end
    clh:EndVolumeModificationsBlock()
    gt:SetTerrainEditOpGridRenderingEnabled(clh:GetTerrainEditOperation(), false)
    M("preview")
    local cl = clh:GetFullUndoChangeList()
    local wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(cl) end
    while not api.undo.IsOperationComplete(wt) do Y() end
    for _ = 1, 30 do
      obj:SetTransform(TransformQ.FromOrPos(Quaternion.Identity, v), {})
      clh:SetCashPos(v)
      Y()
    end
    M("terrain modifications on")
    clh:SetPerformTerrainModificationsModifyVolumes(true)
    local b, n = api.undo.CanCommitPreview(pt), 0
    while b == nil and n < 600 do Y() n = n + 1 b = api.undo.CanCommitPreview(pt) end
    if not b then
      local okR, s = pcall(function() local x = {} for k, y in pairs(api.undo.GetCommitFailReasons(pt)) do if y then x[#x + 1] = tostring(k) end end return table.concat(x, ",") end)
      api.undo.CancelPreview(pt)
      return "REFUSED can=" .. tostring(b) .. " " .. tostring(s):sub(1, 120)
    end
    M("commit")
    local id = obj:GetPlacementPartID()
    wt = api.undo.CommitPreview(pt)
    while not api.undo.IsOperationComplete(wt) do Y() end
    api.undo.Checkpoint({})
    MPZ.nFacPart = id
    return "DONE " .. tostring(id)
  end)
  MPZ.sFac = ok and tostring(r) or ("ERROR " .. tostring(r))
  MPZ.log("FAC " .. MPZ.sFac)
end)
return "queued"
