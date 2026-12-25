-- Test: one stretch of path laid as the game's path tool lays it (VolumeSplineMode over VolumeEditHelper), from a recorded
-- PATH message whose two ends are replaced. MPZ.tPath = { sMsg, x0, z0, x1, z1, nAct }; nAct is what the tool asks the ground
-- to do under the path (volumes.TerrainActionType_FlattenOnGround 1, _Tunnel 2, _FillGround 4). The steps are in MPZ.sPath.
local Vector3, TransformQ, Quaternion = require("Vector3"), require("TransformQ"), require("Quaternion")
local function S(s) MPZ.sPath = tostring(s) MPZ.log("PATH2 " .. tostring(s)) end
local W = api.world.GetWorldAPIs()
local ed, gt, vol, T = W.editors, W.gameterrain, W.volumes, MPZ.tPath
MPZ.sPath = "started"
MPZ.hPath = MPZ.Coop.AtTools(function()
  local co = coroutine.create(function()
    local function ground(x, z) local _, d = W.voxelterrain:RayCastAll(Vector3:new(x, 500, z), Vector3:new(0, -1, 0), 1000) return 500 - tonumber(tostring(d)) end
    local a = {} for x in (T.sMsg .. "|"):gmatch("(.-)|") do a[#a + 1] = x end
    local D = MPZ.Coop.DecList
    local vStart, vEnd = Vector3:new(T.x0, ground(T.x0, T.z0), T.z0), Vector3:new(T.x1, ground(T.x1, T.z1), T.z1)
    local fl, d, o = D(a[4]), D(a[5]), a[6] ~= "nil" and D(a[6]) or nil
    while api.undo.IsPreviewingChangeList() do coroutine.yield() end
    local function M(x) MPZ.log("PATH2 step: " .. x) end   -- (written before each call: a game that stops shows where)
    M("hierarchy")
    local clh = ed:CreateUndoOperationsHierarchy()
    clh:BeginVolumeModificationsBlock()
    clh:SetPerformTerrainModificationsModifyVolumes(false)
    gt:SetTerrainEditOpCollisionFlags(clh:GetTerrainEditOperation(), true, false, false, true, true, gt.CheckLakesMode_Off, false)
    gt:SetTerrainEditOpGridRenderingEnabled(clh:GetTerrainEditOperation(), false)
    M("spline")
    local mo = vol:CreateMoveObjectForVolumeSpline(clh, TransformQ.FromOrPos(Quaternion.Identity, vStart), fl[1], fl[2], fl[3], fl[4])
    clh:SetErrorOnPathMergeUnchangedModifyVolumes(false)
    vol:SetSplinePathData(mo, d[1], d[2], d[3], d[4], d[5], d[6], d[7], d[8])
    if o then vol:SetSplineBuildingOptions(mo, o[1], o[2], o[3], o[4], o[5], o[6]) end
    -- (the tool tells the ground what to do when it makes the path, before its first preview: VolumeSplineMode, 24/12/2026 a game
    -- stopped here once when the ground was first told after that preview)
    M("path data set, terrain action " .. tostring(T.nAct))
    ed:SetTerrainActionOnMoveObject(mo, T.nAct or vol:GetVCTerrainAction())
    -- The end is put where the player would click before the preview starts, and nothing moves once it is shown. The tool
    -- moves the end at every frame, from the game's own edit mode; done from a task as here, with a tunnel or a fill, the game
    -- stopped in 8 tries of 18 while it worked out the ground of the preview, the mod's hooks removed or not (24/12/2026).
    mo:SetTransform(mo:GetTransform():WithPos(vEnd), {})
    ed:SetTerrainActionOnMoveObject(mo, T.nAct or vol:GetVCTerrainAction())
    clh:SetCashPos(vEnd)
    M("end of block")
    clh:EndVolumeModificationsBlock()
    M("preview")
    local cl = clh:GetFullUndoChangeList()
    local wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do coroutine.yield() wt, pt = api.undo.PreviewChangeList(cl) end
    M("preview asked")
    while not api.undo.IsOperationComplete(wt) do coroutine.yield() end
    M("preview shown")
    -- while the tool is held (VolumeEditHelper's fnUpdateCanCommit): the game is asked whether the path can be laid, and its
    -- answer, once there, is given back to the hierarchy
    local b
    for i = 1, 40 do
      b = api.undo.CanCommitPreview(pt)
      if b ~= nil then clh:SetCanCommitResultModifyVolumes(b) end
      coroutine.yield()
    end
    -- the click (VolumeEditHelper.TryCommitPreview)
    M("terrain modifications on")
    clh:BeginVolumeModificationsBlock()
    clh:SetPerformTerrainModificationsModifyVolumes(true)
    clh:EndVolumeModificationsBlock()
    local n = 0
    b = api.undo.CanCommitPreview(pt)
    while b == nil and n < 600 do coroutine.yield() n = n + 1 b = api.undo.CanCommitPreview(pt) end
    if b ~= nil then clh:SetCanCommitResultModifyVolumes(b) end
    if b ~= true then
      local okR, r = pcall(function() local t = {} for k, v in pairs(api.undo.GetCommitFailReasons(pt)) do if v then t[#t + 1] = tostring(k) .. "=" .. tostring(v) end end return table.concat(t, ",") end)
      clh:SetPerformTerrainModificationsModifyVolumes(false)
      wt = api.undo.CancelPreview(pt)
      while not api.undo.IsOperationComplete(wt) do coroutine.yield() end
      S("REFUSED can=" .. tostring(b) .. " why=" .. tostring(r):sub(1, 160)) return
    end
    M("commit")
    wt = api.undo.CommitPreview(pt)
    while not api.undo.IsOperationComplete(wt) do coroutine.yield() end
    api.undo.Checkpoint({ sMode = "VolumeSplineMode", vStartPos = vStart, vEndPos = vEnd })
    S(string.format("LAID act=%s frames=%d y0=%.2f y1=%.2f", tostring(T.nAct), n, vStart:GetY(), vEnd:GetY()))
  end)
  while true do
    local ok, err = coroutine.resume(co)
    if not ok then S("ERROR " .. tostring(err)) break end
    if coroutine.status(co) == "dead" then break end
    if coroutine.yield() then break end
  end
  co = nil MPZ.hPath = nil
  collectgarbage() collectgarbage()
end)
return "started"
