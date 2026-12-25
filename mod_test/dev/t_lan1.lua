-- Plays the local player: MPZ.tLan = { sOp = "PLACE"|"MOVE"|"DELETE", sName, x, y, z } through the same (recorded) calls the game's tools use.
local Vector3, TransformQ, Quaternion = require("Vector3"), require("TransformQ"), require("Quaternion")
local t = MPZ.tLan
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local ok, err = pcall(function()
    local Y = api.task.YieldFrame
    local w = api.world.GetWorldAPIs()
    local clh = w.editors:CreateUndoOperationsHierarchy()
    local tok = api.entity.CreateRequestCompletionToken()
    local vPos, obj
    if t.sOp ~= "PLACE" and w.placement:GetPartResourceName(MPZ.nLanPart) == nil then MPZ.log("LAN " .. t.sOp .. " skipped: part " .. tostring(MPZ.nLanPart) .. " does not exist") return end
    if t.sOp == "DELETE" then
      local comp = clh:CreateCompositeObject({})
      local e = clh:StartEditingParts_Scenery({ clh:DestroyExistingPart(MPZ.nLanPart) })
      clh:AddPartsToCompositeObject(comp, e)
      local nG = w.scenery_group:TryGetBuildingGroupForPart(MPZ.nLanPart)
      if nG then   -- (SceneryEditHelper.Yielding_RemoveCompositeContentsFromParentGroups)
        local cG = clh:EditExistingPart(nG, nil, tok)
        while not api.entity.HaveRequestsCompleted(tok) do Y() end
        local oG = clh:StartEditingPart_Group(cG)
        for _, o in pairs(e) do oG:RemoveMember(o) end
        if oG:ShouldDestroyGroup() then oG:Destroy() end
      end
      local obb = comp:GetOBB() vPos = obb and obb:Pos() or nil
      comp:Destroy()
    else
      local c = t.sOp == "PLACE" and clh:CreateNewPart(t.sName, tok) or clh:EditExistingPart(MPZ.nLanPart, 0, tok)
      while not api.entity.HaveRequestsCompleted(tok) do Y() end
      obj = clh:StartEditingPart_Scenery(c)
      vPos = Vector3:new(t.x, t.y, t.z)
      obj:SetTransform(TransformQ.FromOrPos(Quaternion.FromYawPitchRoll(Vector3:new(0, 0, 0)), vPos), {})
      if t.sOp == "PLACE" then
        MPZ.nLanPart = obj:GetPlacementPartID()
        if obj:IsGridObject() then   -- (as SubModePlacement._EnsureGroupForGridObject: the game does not save it otherwise)
          local tokG = api.entity.CreateRequestCompletionToken()
          local nWith = t.nWith and w.scenery_group:TryGetBuildingGroupForPart(t.nWith)   -- (nWith: a part whose building this one goes on with)
          local cG = nWith and clh:EditExistingPart(nWith, nil, tokG) or clh:CreateNewPart("PartDataBuildingGroup", tokG)
          while not api.entity.HaveRequestsCompleted(tokG) do Y() end
          local oG = clh:StartEditingPart_Group(cG)
          if not nWith then oG:SetNameFromType(w.scenery_group.GroupType_Scenery) end
          oG:AddMember(obj)
        end
      elseif t.bSplit then   -- (MultiSelectMode, "split": the part leaves its building for one of its own)
        local nG, tokG = w.scenery_group:TryGetBuildingGroupForPart(MPZ.nLanPart), api.entity.CreateRequestCompletionToken()
        local cO, cG = clh:EditExistingPart(nG, nil, tokG), clh:CreateNewPart("PartDataBuildingGroup", tokG)
        while not api.entity.HaveRequestsCompleted(tokG) do Y() end
        clh:StartEditingPart_Group(cO)
        local oG = clh:StartEditingPart_Group(cG)
        oG:SetNameFromType(w.scenery_group.GroupType_Scenery)
        oG:AddMember(obj)
      end
    end
    if vPos then clh:SetCashPos(vPos) end
    while api.undo.IsPreviewingChangeList() do Y() end
    local cl = clh:GetFullUndoChangeList()
    local wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(cl) end
    while not api.undo.IsOperationComplete(wt) do Y() end
    local b, n = api.undo.CanCommitPreview(pt), 0
    while b == nil and n < 600 do Y() n = n + 1 b = api.undo.CanCommitPreview(pt) end
    if b then
      wt = api.undo.CommitPreview(pt)
      while not api.undo.IsOperationComplete(wt) do Y() end
      api.undo.Checkpoint({})
      MPZ.log("LAN " .. t.sOp .. " committed, part " .. tostring(MPZ.nLanPart))
    else
      local r = {} for k, v in pairs(api.undo.GetCommitFailReasons(pt) or {}) do if v then r[#r + 1] = tostring(k) end end
      wt = api.undo.CancelPreview(pt)
      MPZ.log("LAN " .. t.sOp .. " refused locally: " .. table.concat(r, " "))
    end
  end)
  if not ok then MPZ.log("LAN error " .. tostring(err)) end
end)
return "queued " .. tostring(t.sOp)
