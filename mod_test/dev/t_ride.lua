-- Fake player: a transport ride built as the game's own tools build it: a station from the browser (TrackPlacementMode), then the
-- track closed by the game's autocomplete (TrackEditMode.DoAutoCompleteBetween). MPZ.tRide = { sType, x, z, bLoop }. Result in MPZ.sRide.
local Vector3, TransformQ, Quaternion = require("Vector3"), require("TransformQ"), require("Quaternion")
local Utils = require("Helpers.TrackedRideUtils")
local DB = require("Editors.Track.TrackedRideDatabaseQuery")
local W, K, T = api.world.GetWorldAPIs(), api.track, MPZ.tRide
local ed = W.editors
local function S(s) MPZ.sRide = tostring(s) MPZ.log("RIDE " .. tostring(s)) end
MPZ.sRide = "running"
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  local co = coroutine.create(function()
    local Y = coroutine.yield
    local function wait(f, n) local i = 0 while not f() do Y() i = i + 1 if n and i > n then return false end end return true end
    local function done(wt) wait(function() return api.undo.IsOperationComplete(wt) end) end
    local function make(clh, fnEach)
      wait(function() return not api.undo.IsPreviewingChangeList() end)
      local cl = clh:GetFullUndoChangeList()
      local wt, pt = api.undo.PreviewChangeList(cl)
      while wt == nil or pt == nil do Y() wt, pt = api.undo.PreviewChangeList(cl) end
      done(wt)
      for _ = 1, 30 do if fnEach then fnEach() end Y() end
      local b, n = api.undo.CanCommitPreview(pt), 0
      while b ~= true and n < 300 do Y() n = n + 1 b = api.undo.CanCommitPreview(pt) end
      if b ~= true then
        local okR, r = pcall(function() local t = {} for k, v in pairs(api.undo.GetCommitFailReasons(pt)) do if v then t[#t + 1] = tostring(k) .. "=" .. tostring(v) end end return table.concat(t, ",") end)
        done(api.undo.CancelPreview(pt))
        return false, tostring(b) .. " " .. tostring(r):sub(1, 200)
      end
      done(api.undo.CommitPreview(pt))
      api.undo.Checkpoint({ sMode = "TrackEditMode" })
      return true
    end
    MPZ.log("RIDE step: station")
    local cTrack, cStation = Utils.CreateTrackHolderAndStation(T.sType)
    K.AddSelectionImmeditate(cStation)
    local _, d = W.voxelterrain:RayCastAll(Vector3:new(T.x, 500, T.z), Vector3:new(0, -1, 0), 1000)
    local vPos = Vector3:new(T.x, 500 - tonumber(tostring(d)) + (T.nUp or 0.1), T.z)
    local clh = ed:CreateUndoOperationsHierarchy()
    local comp = clh:CreateCompositeObject({})
    K.AddAndMoveTrack(clh, comp, cTrack)
    local function put() comp:SetTransform(TransformQ.FromOrPos(Quaternion.Identity, vPos), {}) clh:SetCashPos(vPos) end
    put()
    -- (the bottom of the station on the ground, as the tool does)
    local nOff = comp:GetPosition():GetY() - comp:GetControlPoint(Vector3:new(0, -1, 0)):GetY()
    vPos = Vector3:new(T.x, vPos:GetY() + nOff, T.z)
    put()
    MPZ.log("RIDE bottom " .. string.format("%.2f", nOff))
    local b, sWhy = make(clh, put)
    if not b then S("REFUSED station " .. sWhy) return end
    MPZ.cRideTrack = cTrack
    if not T.bLoop then S("DONE station, ride " .. tostring(K.GetTrackEntity(cTrack))) return end
    for _ = 1, 30 do Y() end
    MPZ.log("RIDE step: loop")
    local tRes = DB.BuildTrackResData(T.sType)
    local tV = require("Editors.Track.TrackEditValues"):new()
    tV:Init(tRes)
    local sOut, sIn
    for _, s in pairs(K.GetFreeEnds(cTrack) or {}) do
      local n = K.FindJoinDirection(s)
      if n == K.TrackDirection_Out then sOut = s elseif n == K.TrackDirection_In then sIn = s end
    end
    if not sOut or not sIn then
      local w = K.CreateSelectionOfWholeTrack(cTrack)
      sOut, sIn = sOut or w, sIn or w
    end
    local tA = { track = cTrack, CancelPreview = function() end, BuildSelectionPreview = function() end, CommitOrCancelPreview = function() end }
    local ac = require("Editors.Track.TrackAutoComplete"):new()
    ac:Init(tA, tV, sOut:GetJoinPoint(1, false), sIn:GetJoinPoint(1, true), tV.sDefaultElementName)
    local o, n = ac.autoComplete, 0
    while not o:HasFoundGoal() and not o:IsSearchExhausted() and n < 60000 do for _ = 1, 40 do if o:HasFoundGoal() or o:IsSearchExhausted() then break end o:Step() n = n + 1 end Y() end
    local bFound = o:HasFoundGoal()
    local sel = bFound and o:BuildSelection()
    if not sel or sel:GetLength() == 0 then ac:Shutdown() S("REFUSED loop: not found after " .. n .. " steps") return end
    local clh2 = ed:CreateUndoOperationsHierarchy()
    W.gameterrain:SetTerrainEditOpCollisionFlags(clh2:GetTerrainEditOperation(), true, true, false, true, false, W.gameterrain.CheckLakesMode_WhenTerrainCollisionEnabled)
    K.AddSelection(clh2, sel, K.PreviewAdd, false, false)
    clh2:SetCashPos(vPos)
    b, sWhy = make(clh2)
    ac:Shutdown()
    S(b and "DONE closed track of " .. sel:GetLength() .. " pieces, ride " .. tostring(K.GetTrackEntity(cTrack)) .. " after " .. n .. " steps" or "REFUSED loop " .. sWhy)
  end)
  while true do
    local ok, err = coroutine.resume(co)
    if not ok then S("ERROR " .. tostring(err)) return end
    if coroutine.status(co) == "dead" then return end
    if api.task.YieldFrame() then return end
  end
end)
return "started"
