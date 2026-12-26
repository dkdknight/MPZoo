-- Fake player: a fence drawn post after post, closed, and changed, through the calls the game's fence tool makes.
-- MPZ.tFence = { sDo = "post" | "panel" | "type" | "raise" | "curve" | "delete" | "movepost" | "colour", x0, z0, x1, z1 (the ends of the panel; "post": x0, z0), y, nHigh, sType }
-- Result in MPZ.sFence; what the list of changes holds is written to the log (FENCE lists ...).
local Vector3 = require("Vector3")
local W = api.world.GetWorldAPIs()
local ed, hb, gt = W.editors, W.habitatboundary, W.gameterrain
local t = MPZ.tFence
MPZ.sFence = "running"
-- MPZ.bMarks: every task of Lua that wakes up while the preview is shown is named in the log, and each call made here: a crash then has a name.
if MPZ.bMarks and not MPZ.fnYieldReal then
  MPZ.fnYieldReal = api.task.YieldFrame
  rawset(api.task, "YieldFrame", function(...)
    local v = MPZ.fnYieldReal(...)
    if MPZ.bMark then local t = {} for i = 3, 6 do t[#t + 1] = select(2, pcall(error, "", i)) end MPZ.log("MARK woke " .. table.concat(t, " ")) end
    return v
  end)
end
local function mark(k) if MPZ.bMarks then MPZ.log("MARK " .. k) end end
local function ground(x, z) return hb:GroundPoint(Vector3:new(x, t.y + 1, z), true, t.y + 3) end
local function post(x, z)
  for _, e in ipairs(W.spatial:CylinderQuery(Vector3:new(x, t.y - 2, z), Vector3:new(x, t.y + 4, z), 0.5, W.spatial.Flag_HabitatBoundary, 0, 200) or {}) do
    local bHit, _, oPost = hb:GetBoundaryObjectFromEntity(e)
    if bHit and oPost then local p = oPost:GetAllData().vPos if math.abs(p:GetX() - x) < 0.3 and math.abs(p:GetZ() - z) < 0.3 then return oPost end end
  end
end
local function panel()
  local a, b = post(t.x0, t.z0), post(t.x1, t.z1)
  if not a or not b then return nil end
  for _, o in ipairs(hb:GetPanelsConnectedToControlPost(a)) do local d = o:GetAllData() if d.oStartControlPost == b or d.oEndControlPost == b then return o end end
  for _, o in ipairs(hb:GetPanelsConnectedToControlPost(a)) do
    local d = o:GetAllData()
    local function at(v, x, z) return math.abs(v:GetX() - x) < 0.3 and math.abs(v:GetZ() - z) < 0.3 end
    if at(d.vBasePosStart, t.x1, t.z1) or at(d.vBasePosEnd, t.x1, t.z1) then return o end
  end
end
local function kinds(v)
  local r = {}
  for k, x in pairs(v or {}) do
    local function one(y) local ty = type(y) if ty == "number" or ty == "string" or ty == "boolean" then return ty:sub(1, 1) .. tostring(y) end
      local ok, d = pcall(function() return y:GetAllData() end)
      if ok and type(d) == "table" then return ty .. "(" .. (d.vPos and "post" or d.vBasePosStart and "panel" or "?") .. " id=" .. tostring(d.nEntityID) .. " h=" .. tostring(d.nWorldHeight or d.nWorldHeightStart) .. " t=" .. tostring(d.sBoundaryType) .. ")" end
      if ty == "table" then local q = {} for a, b in pairs(y) do q[#q + 1] = tostring(a) .. ":" .. type(b) end return "{" .. table.concat(q, ",") .. "}" end
      return ty end
    r[#r + 1] = one(k) .. "=" .. one(x)
    if #r >= 6 then break end
  end
  return table.concat(r, " ")
end
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local ok, r = pcall(function()
    local Y = api.task.YieldFrame
    while api.undo.IsPreviewingChangeList() or api.undo.IsBusy() do Y() end
    for _ = 1, (MPZ.nSettle or 0) // 2 do Y() end
    local h = ed:CreateUndoOperationsHierarchy()
    h:SetBoundaryEditPreviewModeModifyVolumes(true)
    h:SetPerformTerrainModificationsModifyVolumes(false)
    local op = h:GetTerrainEditOperation()
    gt:SetTerrainEditOpCollisionFlags(op, true, false, false, true, true, gt.CheckLakesMode_WhenTerrainCollisionEnabled, false)
    gt:SetTerrainEditOpGridRenderingEnabled(op, false)
    local bcl = h:GetHabitatBoundaryChangeList()
    local sType, nHigh = t.sType or "Brick_Red", t.nHigh or 2
    local function colours() return hb:NewFlexiColourDataForBoundaryType("Standard", sType) end
    local function newPost(v, vDir) local o = hb:CreateNewControlPost() o:FillData({ vPos = v, vDir = vDir, sBoundaryType = sType, nWorldHeight = v:GetY() + nHigh, tFlexiColours = colours() }) bcl:AddControlPost(o) return o end
    local tSel = { tControlPosts = {}, tPanels = {}, tAttachableProps = {}, tRoofPillars = {}, tRoofs = {} }
    local tEdit = { oHabitatBoundaryChangeList = bcl, vRayStart = Vector3:new(t.x0, t.y + 20, t.z0), vRayDir = Vector3:new(0, -1, 0), vFacingDirection = Vector3:new(0, 0, 1), nSmoothness = 1, nPanelMode = hb.PanelMode_FlatTop,
      nHeightAngleStart = 0, nHeightAngleEnd = 0, nWindowCutDistFromBase = 0.35, nWindowCutDistFromTop = 0.35, nBoundaryExtraFlags = 0, nTopRelativeHeight = nHigh, nTopWorldHeight = t.y + nHigh,
      bTopHeightWorldRelative = false, bBottomHeightWorldRelative = false, vPlacePoint = Vector3:new(t.x0, t.y, t.z0), bUseHeightDeadZones = false, nDeadZoneRange = 0.1, bAlignMultiSelectHeights = false,
      sBoundaryType = sType, sHabitatType = "Standard" }
    h:BeginVolumeModificationsBlock()
    if t.sDo == "post" then newPost(ground(t.x0, t.z0), Vector3:new(0, 0, 1))
    elseif t.sDo == "panel" then
      local a, b = post(t.x0, t.z0), post(t.x1, t.z1)
      if not a then h:EndVolumeModificationsBlock() return "REFUSED no post to start from" end
      local p = a:GetAllData()
      local q = b and b:GetAllData().vPos or ground(t.x1, t.z1)
      local d = Vector3:new(q:GetX() - p.vPos:GetX(), 0, q:GetZ() - p.vPos:GetZ()) d = d / d:Length()
      if #hb:GetPanelsConnectedToControlPost(a) == 0 then   -- the first post turns towards the first panel
        local n = hb:CreateNewControlPost()
        n:FillData({ vPos = p.vPos, vDir = d, sBoundaryType = p.sBoundaryType, nWorldHeight = p.nWorldHeight, tFlexiColours = p.tFlexiColours })
        bcl:ChangeControlPost(a, n)
      end
      local e = b or newPost(q, d)
      local o = hb:CreateNewPanel()
      o:FillData({ vBasePosStart = p.vPos, vDirStart = d, nWorldHeightStart = p.nWorldHeight, oStartControlPost = a, vBasePosEnd = q, vDirEnd = d, nWorldHeightEnd = b and b:GetAllData().nWorldHeight or q:GetY() + nHigh, oEndControlPost = e,
        nPanelMode = hb.PanelMode_FlatTop, nHeightAngleStart = 0, nHeightAngleEnd = 0, nWindowCutDistFromBase = 0.35, nWindowCutDistFromTop = 0.35, nRandomUVLengthOffset = 1.5, nBoundaryExtraFlags = 0,
        sBoundaryType = sType, bHabitatWall = true, nSmoothness = 1, nMaxDurability = 100, tFlexiColours = colours() })
      bcl:AddPanel(o)
    else
      local o = panel()
      if not o then h:EndVolumeModificationsBlock() return "REFUSED no such panel" end
      if t.sDo == "delete" then hb:DeletePanel(o, tEdit)
      elseif t.sDo == "type" then tSel.tPanels[o] = true hb:MultiSelectChangeType(tSel, sType, tEdit)
      elseif t.sDo == "curve" then tSel.tPanels[o] = true tEdit.nSmoothness = 0 hb:MultiSelectChangeSmoothness(tSel, tEdit, 0)
      elseif t.sDo == "colour" then
        tSel.tPanels[o] = true
        local d, sTag = o:GetAllData(), nil
        MPZ.log("FENCE colours " .. type(d.tFlexiColours) .. " " .. MPZ.dump(d.tFlexiColours):sub(1, 400))
        for k, v in pairs(type(d.tFlexiColours) == "table" and d.tFlexiColours or {}) do sTag = type(k) == "string" and k or type(v) == "table" and (v.sSemanticTag or v.sTag) or sTag end
        hb:MultiSelectChangeFlexiColourValue(tSel, tEdit, t.sTag or sTag or "Primary", Vector3:new(0.8, 0.1, 0.1))
      elseif t.sDo == "movepost" then   -- as _MoveControlPost does: the post at x0, z0 goes 2 m further out, its panels follow
        local a = post(t.x0, t.z0)
        local d, c = a:GetAllData(), {}
        for k, v in pairs(d) do c[k] = v end
        c.vPos = ground(t.x0 + (t.dx or 2), t.z0 + (t.dz or 2)) c.nWorldHeight = c.vPos:GetY() + (d.nWorldHeight - d.vPos:GetY())
        local n = hb:CreateNewControlPost() n:FillData(c) bcl:ChangeControlPost(a, n)
        for _, oP in ipairs(hb:GetPanelsConnectedToControlPost(a)) do
          local e, f = oP:GetAllData(), {}
          for k, v in pairs(e) do f[k] = v end
          local b = math.abs(e.vBasePosStart:GetX() - d.vPos:GetX()) < 0.1 and math.abs(e.vBasePosStart:GetZ() - d.vPos:GetZ()) < 0.1
          f[b and "vBasePosStart" or "vBasePosEnd"] = c.vPos f[b and "nWorldHeightStart" or "nWorldHeightEnd"] = c.nWorldHeight
          f.tSegmentData = nil
          local m = hb:CreateNewPanel() m:FillData(f) bcl:ChangePanel(oP, m)
        end
      elseif t.sDo == "raise" then
        local d, c = o:GetAllData(), {}
        for k, v in pairs(d) do c[k] = v end
        c.nWorldHeightStart, c.nWorldHeightEnd = d.nWorldHeightStart + nHigh, d.nWorldHeightEnd + nHigh
        for _, x in ipairs({ post(t.x0, t.z0), post(t.x1, t.z1) }) do
          local n, c2 = hb:CreateNewControlPost(), {}
          for k, v in pairs(x:GetAllData()) do c2[k] = v end
          c2.nWorldHeight = c2.nWorldHeight + nHigh
          n:FillData(c2) bcl:ChangeControlPost(x, n)
        end
        local n = hb:CreateNewPanel() n:FillData(c) bcl:ChangePanel(o, n)
      end
    end
    bcl:RefreshAdjacentPosts()
    h:EndVolumeModificationsBlock()
    h:SetCashPos(Vector3:new(t.x0, t.y, t.z0))
    for _, k in ipairs({ "GetAddedControlPosts", "GetRemovedControlPosts", "GetChangedNewControlPosts", "GetAddedPanels", "GetRemovedPanels", "GetChangedPanels" }) do
      local okL, l = pcall(function() return bcl[k](bcl) end)
      MPZ.log("FENCE lists " .. t.sDo .. " " .. k .. " " .. (okL and kinds(l) or "error " .. tostring(l)))
    end
    MPZ.log("FENCE step: preview")
    local cl = h:GetFullUndoChangeList()
    mark("preview") MPZ.bMark = MPZ.bMarks
    local wt, pt = api.undo.PreviewChangeList(cl)
    while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(cl) end
    while not api.undo.IsOperationComplete(wt) do Y() end
    for _ = 1, MPZ.nSettle or 0 do Y() end   -- (the frames a player takes between the preview and the click)
    -- (as TryCommit does: no block of volume changes is opened while the preview is shown, the game crashed now and then in the next frames)
    mark("cash") hb:AddCashDeltaOperation(bcl, false)
    mark("terrain") h:SetPerformTerrainModificationsModifyVolumes(true) mark("first question")
    MPZ.log("FENCE step: can it be committed")
    local b, n = api.undo.CanCommitPreview(pt), 0
    while b == nil and n < 600 do Y() n = n + 1 mark("question") b = api.undo.CanCommitPreview(pt) mark("answer " .. tostring(b)) end
    if not b then
      local w = {} for k, x in pairs(api.undo.GetCommitFailReasons(pt) or {}) do if x then w[#w + 1] = tostring(k) end end
      wt = api.undo.CancelPreview(pt)
      while not api.undo.IsOperationComplete(wt) do Y() end
      return "REFUSED " .. tostring(b) .. " " .. table.concat(w, " ")
    end
    if (t.nHold or 0) > 0 then for _ = 1, t.nHold do Y() end end   -- (as a player who looks before the click)
    MPZ.log("FENCE step: commit")
    wt = api.undo.CommitPreview(pt)
    MPZ.log("FENCE step: committed") MPZ.bMark = nil
    while not api.undo.IsOperationComplete(wt) do Y() end
    api.undo.Checkpoint({})
    return "DONE"
  end)
  MPZ.bMark = nil
  MPZ.sFence = ok and tostring(r) or ("ERROR " .. tostring(r))
  MPZ.log("FENCE " .. tostring(t.sDo) .. " " .. MPZ.sFence)
end)
return "queued"
