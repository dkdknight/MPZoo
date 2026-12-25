-- Fake player: the way in or out of a station placed, moved or deleted as EntranceExitPlacementMode does.
-- "T": moved as the tool does it: removed without a step for undo, then placed again with one.
-- MPZ.tGateDo = { s = "N"|"M"|"D"|"T", sType = "Entrance"|"Exit", dx, dz (from the middle of the station) }. Result in MPZ.sGate.
local Vector3 = require("Vector3")
local W, T = api.world.GetWorldAPIs(), MPZ.tGateDo
local R, V, ed = W.ridestation, W.volumes, W.editors
local function S(s) MPZ.sGate = tostring(s) MPZ.log("GATE TEST " .. tostring(s)) end
MPZ.sGate = "running"
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local co = coroutine.create(function()
    local Y = coroutine.yield
    local function done(wt) while not api.undo.IsOperationComplete(wt) do Y() end end
    local e for _, n in pairs(W.rides:GetAllRides() or {}) do for _, x in pairs(W.rides:GetStationsForRide(n) or {}) do e = e or x end end
    if not e then S("no station") return end
    while api.undo.IsPreviewingChangeList() or api.undo.IsBusy() do Y() end
    if (T.s ~= "N") ~= (R[T.sType == "Entrance" and "HasEntranceGate" or "HasExitGate"](R, e) and true or false) then S("REFUSED " .. T.s .. ": the gates are not as expected") return end
    if T.s == "T" then
      local st, clh = R:GetRideStationEditToken(e), ed:CreateUndoOperationsHierarchy()
      clh:BeginVolumeModificationsBlock()
      V:CreateMoveObjectPlatformGateJoin(clh, R:GetPathJoinPartGroupIDForToken(st), R:GetEntranceExitEditToken(st, T.sType), true):Destroy()
      R:RemoveEntranceExit(clh:GetFullUndoChangeList(), st, R:GetEntranceExitEditToken(st, T.sType))
      clh:EndVolumeModificationsBlock()
      local wt, pt = api.undo.PreviewChangeList(clh:GetFullUndoChangeList())
      while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(clh:GetFullUndoChangeList()) end
      done(wt)
      while api.undo.CanCommitPreview(pt) == nil do Y() end
      done(api.undo.CommitPreview(pt))
      for _ = 1, T.nGap or 40 do Y() end   -- (how long the gate stays in hand)
      T.s = "N"
    end
    local st = R:GetRideStationEditToken(e)
    local clh = ed:CreateUndoOperationsHierarchy()
    clh:SetPerformTerrainModificationsModifyVolumes(false)
    local i = T.s == "N" and R:CreateEntranceExitEditToken(T.sType == "Entrance" and "StationEntranceGate" or "StationExitGate", T.sType) or R:GetEntranceExitEditToken(st, T.sType)
    local nG = R:GetPathJoinPartGroupIDForToken(st)
    local tok, join
    if T.s == "D" then
      V:CreateMoveObjectPlatformGateJoin(clh, nG, i, true):Destroy()
      R:RemoveEntranceExit(clh:GetFullUndoChangeList(), st, i)
    else
      if T.s == "N" then tok = R:AddEntranceExit(clh:GetFullUndoChangeList(), st, i) else tok = R:MoveEntranceExit(clh:GetFullUndoChangeList(), st, i) end
      join = V:CreateMoveObjectPlatformGateJoin(clh, nG, i, T.s == "M")
      V:SetPlatformGateJoinRaycastToGround(join, true)
    end
    -- (the place is given before the preview: moved from a task while it is shown, the game stopped now and then, see trackmsg.lua)
    local tr = W.transform:CalculateWorldTransform(e)
    local p = tr:GetPos()
    local bFound = T.s == "D"
    if join then
      clh:BeginVolumeModificationsBlock()
      join:SetPosition(Vector3:new(p:GetX() + (T.dx or 0), p:GetY(), p:GetZ() + (T.dz or 0)), {})
      bFound = V:GetPlatformGateJoinSuccess(join)
      if bFound then ed:UpdatePreviewTransform(tok, tr:ToLocal(join:GetTransform())) end
      clh:EndVolumeModificationsBlock()
    end
    local g, op = W.gameterrain, clh:GetTerrainEditOperation()
    g:SetTerrainEditOpCollisionFlags(op, true, false, false, true, true, g.CheckLakesMode_Off, false)
    g:SetTerrainEditOpGridRenderingEnabled(op, false)
    local wt, pt = api.undo.PreviewChangeList(clh:GetFullUndoChangeList())
    while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(clh:GetFullUndoChangeList()) end
    done(wt)
    if join then
      for _ = 1, 10 do Y() end
      clh:BeginVolumeModificationsBlock() clh:SetPerformTerrainModificationsModifyVolumes(true) clh:EndVolumeModificationsBlock()
    end
    local b, n = api.undo.CanCommitPreview(pt), 0
    while b ~= true and n < 200 do Y() n = n + 1 b = api.undo.CanCommitPreview(pt) end
    if b ~= true or not bFound then
      local okR, r = pcall(function() local t = {} for k, v in pairs(api.undo.GetCommitFailReasons(pt)) do if v then t[#t + 1] = tostring(k) .. "=" .. tostring(v) end end return table.concat(t, ",") end)
      done(api.undo.CancelPreview(pt)) S("REFUSED found=" .. tostring(bFound) .. " " .. tostring(r):sub(1, 200)) return
    end
    done(api.undo.CommitPreview(pt)) api.undo.Checkpoint({})
    S("DONE " .. T.s .. " " .. T.sType)
  end)
  while true do
    local ok, err = coroutine.resume(co)
    if not ok then S("ERROR " .. tostring(err)) return end
    if coroutine.status(co) == "dead" then return end
    if api.task.YieldFrame() then return end
  end
end)
return "started"
