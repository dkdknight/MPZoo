-- Test: an existing path changed as the game's path editing tools change it (VolumeSelectMode and VolumeBrushMode over
-- VolumeEditHelper): the handles under a ray, or under a brush, are given to a composite object that is moved, then committed.
-- MPZ.tHand = { sType = "SurfaceAndMoveEdge", nFlags, x, y, z (start of the ray), dx, dy, dz (its direction, down by default),
--   mx, my, mz (how far the handles are moved), tPts = { {x, y, z}, ... } with nRadius, nHeight (a brush instead of a ray),
--   nAct (what the ground is asked to do), tVC = { RoundingRadius = 2, ... } (settings of the tool, set first) }.
-- The result is in MPZ.sHand.
local Vector3 = require("Vector3")
local function S(s) MPZ.sHand = tostring(s) MPZ.log("HAND " .. tostring(s)) end
local W = api.world.GetWorldAPIs()
local ed, gt, vol, T = W.editors, W.gameterrain, W.volumes, MPZ.tHand
MPZ.sHand = "running"
MPZ.hHand = api.task.Spawn(function()
  local co = coroutine.create(function()
    local function M(x) MPZ.log("HAND step: " .. x) end   -- (written before each call: a game that stops shows where)
    if T.nPaint then   -- (a covering picked in the browser of the path tool: the n-th of the standard ones, PathEditUIMode.CreateItemCache)
      local D = api.database
      local q = D.GetPreparedStatementInstance("Paths", "GetPathUIDataForPathCategory")
      D.BindParameter(q, 1, "Standard") D.BindComplete(q) D.Step(q)
      local t = D.GetAllResults(q)
      local x = t[(T.nPaint - 1) % #t + 1]
      M("covering " .. tostring(x[1]) .. " of " .. #t)
      vol:SetVCOutlineType(x[2]:lower()) vol:SetVCOutlineSurfaceType(x[3]:lower())
      if T.vCol then for sTag in pairs(vol:BuildFlexiColours_SurfaceAndCover(vol:GetVCOutlineType(), vol:GetVCOutlineStyle()) or {}) do vol:SetVCSemanticColour(sTag, Vector3:new(T.vCol[1], T.vCol[2], T.vCol[3])) end end
    end
    if T.nRail then   -- (a railing picked in the browser: PathEditUIMode._SetRailingType)
      local D = api.database
      local q = D.GetPreparedStatementInstance("Paths", "GetEdgeUIDataForRenderCategory")
      D.BindParameter(q, 1, "Standard") D.BindComplete(q) D.Step(q)
      local t = {}
      for _, l in ipairs(D.GetAllResults(q) or {}) do if l[5] ~= nil then t[#t + 1] = vol:GetEdgeBaseExternalRenderEdge(l[2]):lower() end end
      M("railing " .. tostring(t[(T.nRail - 1) % math.max(1, #t) + 1]) .. " of " .. #t)
      vol:SetVCRailingType(t[(T.nRail - 1) % #t + 1])
      if T.bOnly then S("DONE railing") return end
    end
    for k, v in pairs(T.tVC or {}) do vol["SetVC" .. k](vol, v) end
    while api.undo.IsPreviewingChangeList() or api.undo.IsBusy() do coroutine.yield() end
    local nType = vol["ControlHandlesType_" .. T.sType]
    local tSel, n = {}, 0
    if T.tPts then
      for _, p in ipairs(T.tPts) do vol:AppendBrushHandles(nType, T.nFlags or 0, Vector3:new(p[1], p[2], p[3]), T.nRadius or 1, T.nHeight or 2, tSel) end
    else
      local shape = vol:CreateDrawingShape()
      local dr = vol:AllocDrawingID(shape)
      local vS, vD = Vector3:new(T.x, T.y, T.z), Vector3:new(T.dx or 0, T.dy or -1, T.dz or 0)
      vol:LockUpdateDrawing(shape) vol:EraseDrawing(shape, dr) vol:BeginDrawing(shape, dr)
      local tH = vol:FindAndDrawControlHandles(nType, T.nFlags or 0, vS, vD, shape)
      if tH ~= nil and next(tH) == nil then tH = vol:FindAndDrawControlHandles(nType, (T.nFlags or 0) | vol.ControlHandlesFlags_Detach, vS, vD, shape) end
      vol:EndDrawing(shape, dr) vol:UnlockUpdateDrawing(shape)
      vol:EraseDrawing(shape, dr) vol:DestroyDrawingShape(shape)
      for _, h in pairs(tH or {}) do tSel[h] = true end
    end
    for _ in pairs(tSel) do n = n + 1 end
    if n == 0 then S("REFUSED no handle there") return end
    M("hierarchy, " .. n .. " handle(s)")
    local clh = ed:CreateUndoOperationsHierarchy()
    clh:BeginVolumeModificationsBlock()
    clh:SetPerformTerrainModificationsModifyVolumes(false)
    gt:SetTerrainEditOpCollisionFlags(clh:GetTerrainEditOperation(), true, false, false, true, true, gt.CheckLakesMode_Off, false)
    local comp = clh:CreateCompositeObject({})
    M("move objects")
    vol:CreateMoveObjectsForControlHandles(comp, clh, tSel)
    local nAct = T.nAct or vol:GetVCTerrainAction()
    ed:SetTerrainActionOnMoveObject(comp, nAct)
    local v0 = comp:GetTransform():GetPos()
    local v1 = v0 + Vector3:new(T.mx or 0, T.my or 0, T.mz or 0)
    -- (the end is set before the preview starts and nothing moves once it is shown: see t_path2.lua)
    if T.mx or T.my or T.mz then
      comp:SetTransform(comp:GetTransform():WithPos(v1), {})
      ed:SetTerrainActionOnMoveObject(comp, nAct)
    end
    M("end of block")
    clh:EndVolumeModificationsBlock()
    local cl = clh:GetFullUndoChangeList()
    local wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do coroutine.yield() wt, pt = api.undo.PreviewChangeList(cl) end
    M("preview asked")
    while not api.undo.IsOperationComplete(wt) do coroutine.yield() end
    M("preview shown")
    local b
    for i = 1, 30 do
      b = api.undo.CanCommitPreview(pt)
      if b ~= nil then clh:SetCanCommitResultModifyVolumes(b) end
      coroutine.yield()
    end
    M("terrain modifications on")
    clh:SetPerformTerrainModificationsModifyVolumes(true)
    local k = 0
    b = api.undo.CanCommitPreview(pt)
    while b == nil and k < 600 do coroutine.yield() k = k + 1 b = api.undo.CanCommitPreview(pt) end
    if b ~= nil then clh:SetCanCommitResultModifyVolumes(b) end
    if b ~= true then
      local okR, r = pcall(function() local t = {} for kk, v in pairs(api.undo.GetCommitFailReasons(pt)) do if v then t[#t + 1] = tostring(kk) .. "=" .. tostring(v) end end return table.concat(t, ",") end)
      clh:SetPerformTerrainModificationsModifyVolumes(false)
      wt = api.undo.CancelPreview(pt)
      while not api.undo.IsOperationComplete(wt) do coroutine.yield() end
      S("REFUSED can=" .. tostring(b) .. " why=" .. tostring(r):sub(1, 160)) return
    end
    M("commit")
    wt = api.undo.CommitPreview(pt)
    while not api.undo.IsOperationComplete(wt) do coroutine.yield() end
    api.undo.Checkpoint({})
    S(string.format("DONE n=%d from %.2f,%.2f,%.2f to %.2f,%.2f,%.2f frames=%d", n, v0:GetX(), v0:GetY(), v0:GetZ(), v1:GetX(), v1:GetY(), v1:GetZ(), k))
  end)
  while true do
    local ok, err = coroutine.resume(co)
    if not ok then S("ERROR " .. tostring(err)) break end
    if coroutine.status(co) == "dead" then break end
    if api.task.YieldFrame() then break end
  end
  co = nil MPZ.hHand = nil
  collectgarbage() collectgarbage()
end)
return "started"
