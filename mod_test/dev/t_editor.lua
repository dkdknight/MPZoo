-- The track editor of the game itself (mode "Track") on the first ride. MPZ.tEd = { s = "open"|"build"|"close"|"state" }. Result in MPZ.sEd.
-- "build": the piece the editor shows is built by the editor, in its own coroutine, as a click does.
local W, K, T = api.world.GetWorldAPIs(), api.track, MPZ.tEd
local BU, BE = require("Editors.Shared.BaseUIMode"), require("Editors.Shared.BaseEditMode")
local function mode()
  for _, B in ipairs({ BU, BE }) do
    local ok, m = pcall(function() local m = W.ModeHelperComponent:GetCurrentMode(B.GetModeHelperEntity()) return type(m) == "table" and rawget(m, "tActiveData") and m end)
    if ok and m then return m end
  end
end
local m = mode()
local d = m and rawget(m, "tActiveData")
if T.s == "open" then
  local e for _, n in pairs(W.rides:GetAllRides() or {}) do e = n end
  if not e then return "no ride" end
  BU.SetNewMode("Track", K.GetTrackHolder(e)) return "asked"
elseif T.s == "close" then BU.SetNewMode("Select") return "asked"
elseif T.s == "build" then
  if not d then return "not open" end
  MPZ.sEd = "running"
  local prev, n = rawget(d, "HandleRadialMenuEvents"), 0
  local ok, err = pcall(rawset, d, "HandleRadialMenuEvents", function(self, ...)
    n = n + 1
    if rawget(self, "newSelection") and rawget(self, "changelist") and api.undo.CanCommitPreview(self.previewToken) then
      rawset(self, "HandleRadialMenuEvents", prev)
      local okC, r = pcall(function() return self:CommitPreview() end)
      MPZ.sEd = (okC and r and "DONE " or "FAILED ") .. tostring(r)
    elseif n > 400 then
      rawset(self, "HandleRadialMenuEvents", prev) MPZ.sEd = "REFUSED preview=" .. tostring(rawget(self, "changelist") ~= nil)
    end
    return self:HandleRadialMenuEvents(...)
  end)
  return ok and "asked" or tostring(err)
end
return (d and "open" or "closed") .. " preview=" .. tostring(d and rawget(d, "changelist") ~= nil or false) .. " pieces=" .. (d and K.CreateSelectionOfWholeTrack(d.track):GetLength() or 0) .. " print=" .. (d and MPZ.TrackMsg.Print(d.track) or "-")
