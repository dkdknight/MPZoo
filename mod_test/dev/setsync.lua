-- Player settings on things of the zoo, replicated as they are made, in both directions:
--   SET|api|fn|target|args
-- One table (tCalls) lists the functions of the game that a player's click ends in. The first argument names the target:
--   "e" = entity id of a facility, habitat, exhibit... (sent as the place where it stands, see toPeer below),
--   "a" = animal entity (sent as its GUID), "-" = no target (whole zoo),
--   "j" = subject of a staff call (vet for an animal, mechanic for a building...): the job type, its second argument, says which,
--   "c" = a habitat, and its second argument is one of its animals (sent as its GUID),
--   "x" = an exhibit, and its third argument is one of its animals' entity (sent as its UID),
--   "u" = an exhibit animal's entity: sent as a call of the same function ending in UsingUID, with its UID,
--   "z" = a park zone (sent as its stable id, which the save keeps), "s" = a station of a ride (sent as its place),
--   "t" = the edit token of a station (sent as the place of the station it was asked for),
--   "r" = a ride, "h" = the track of a ride (sent as the place of its first station),
--   "l" = number of a running loan (each game has its own; sent as the name of the loan's offer, one loan per offer).
-- The other arguments are sent as they are (numbers, booleans, strings, flat tables of those).
-- A function that the game itself calls in a loop would flood the link: it is switched off after 600 calls in 5 s.
if MPZ.SetSync and MPZ.SetSync.Uninstall then pcall(MPZ.SetSync.Uninstall) end
local W = api.world.GetWorldAPIs()
local A = W.animals
local M = { tPrev = {}, nSent = 0, nRecv = 0, nNotSent = 0, tOff = {}, tRate = {} }
MPZ.SetSync = M
local bApply = false
local function L(s) MPZ.log("SET " .. tostring(s)) end
local tCalls = {
  facilities = { SetOpen = "e", SetShopItemPrice = "e", SetShopItemSold = "e", SetShopInventorySync = "e", SetShopRadioDisabled = "e",
    AddSouvenirShopDisplayCheckboxSelectedItem = "e", RemoveSouvenirShopDisplayCheckboxSelectedItem = "e", SetSouvenirShopDisplaySelectedCategory = "e",
    SetShopItemExtraUsed = "e" },
  habitat = { SetThermostatTemperature = "e", SetThermostatEnabled = "e", SetFoodGrade = "e", SetupHabitatSpeciesFoodGrade = "e",
    SetSpeciesContraceptiveSetting = "e", CallKeeperToInspectHabitat = "e", CallKeeperToRefillHabitat = "e", CallVetToHabitat = "e",
    CallMechanicToHabitat = "e", SetAquariumAutoLightsSettings = "e", SetHabitatSpeciesPinnedStatus = "e", RemoveCarcass = "c" },
  weather = { SetModifierTargetTemperature = "e", SetModifierRadius = "e", SetModifierEnabled = "e" },
  park = { SetWaterTemperatureRegulatorTemperature = "e", SetWaterTemperatureRegulatorRadius = "e", SetUtilityActive = "e",
    SetSpawnPointOpen = "e", SetSalinity = "e", SetPondFilterTargetTemperature = "e", SetParkOpenForGuests = "-",
    SetParkEntranceChildTicketPrice = "-", SetParkEntranceAdultTicketPrice = "-",
    SetOpeningProp = "-", SetClosingProp = "-", SetParkName = "-" },   -- (the name: typed in the zoo overview)
  exhibits = { SetExhibitTargetTemperature = "e", SetExhibitTargetHumidity = "e", SetExhibitSalinity = "e", SetExhibitIsOpen = "e",
    LockExhibitTargetTemperatureToAmbient = "e", LockExhibitTargetHumidityToAmbient = "e", SetExhibitInteriorSpecies = "e",
    SetWaterCustomisationUseNatural = "e", SetWaterCustomisationFogging = "e", SetWaterCustomisationColour = "e", CallKeeperToExhibit = "e",
    ResetWaterCustomisationColour = "e", SetShouldSyncWalls = "e", TeleportExhibitAnimal = "e", SetExhibitAnimalNameUsingUID = "-", SetExhibitAnimalName = "u", SetExhibitAnimalUsingContraceptive = "u",
    SetExhibitAnimalUsingContraceptiveUsingUID = "-" },
  education = { SetSpeakerRadius = "e", SetEducationSourceSpecies = "e", SetEducationSourceContentTypeIndex = "e" },
  animals = { SetName = "a", SetUsingContraceptive = "a", RequestCancelTransport = "a", SetOverpopulationLimit = "e",
    SetOverpopulationAutomationEnabled = "e", SetOverpopulationRemovalPriority = "e", SetOverpopulationProcessingRule = "e",
    SetOverpopulationExemption = "x", SetOverpopulationDescending = "e", SetSpeciesGenderStorageTag = "e", SetSpeciesGenderColourmorphExempt = "e" },
  habitatboundary = { SetRoofStatus = "e" },
  attractions = { OpenAttraction = "e", CloseAttraction = "e", TestAttraction = "e", SetAnimalTalkMonth = "e", CallJanitorToDomeEntrance = "e" },
  rides = { OpenRide = "r", CloseRide = "r", TestRide = "r", SetTicketPrice = "r", SetStationLoadRules = "s" },
  ridestation = { SetStationName = "t" },
  track = { SetRideName = "h" },
  parkzone = { SetParkZoneName_PlayerOverride = "z" },   -- icons, bounds, visibility: only in a screen of the game's makers (and a wrong icon crashes)
  staff = { RequestJob = "j", WithdrawalJob = "j", SetFlexiColourForStaffType = "-", ResetFlexiColourForStaffType = "-",
    SetApplyStaffTypeFlexiColoursToNewStaff = "-", ApplyFlexiColoursToStaffType = "-" },
  money = { TakeLoanOffer = "-", RepayLoan = "l", CompletePaidLoan = "l", SetLoanRepaymentAmount = "l" },
}
local function encScalar(v)
  local ty = type(v)
  if ty == "number" then return "n" .. string.format("%.9g", v) end
  if ty == "boolean" then return v and "b1" or "b0" end
  if ty == "string" then return "s" .. v:gsub("[|~;=]", "/") end
  if ty == "nil" then return "z" end
  if ty == "vector3" then return "v" .. string.format("%.6g,%.6g,%.6g", v:GetX(), v:GetY(), v:GetZ()) end
  return nil
end
local function enc(v)
  if type(v) ~= "table" then return encScalar(v) end
  local r = {}
  for k, x in pairs(v) do
    local sk, sx = encScalar(k), encScalar(x)
    if not sk or not sx then return nil end
    r[#r + 1] = sk .. "=" .. sx
  end
  table.sort(r)
  return "t" .. table.concat(r, ";")
end
local function decScalar(s)
  local c, r = s:sub(1, 1), s:sub(2)
  if c == "n" then return tonumber(r) end
  if c == "b" then return r == "1" end
  if c == "s" then return r end
  if c == "v" then local x, y, z = r:match("^([^,]+),([^,]+),([^,]+)$") return x and require("Vector3"):new(tonumber(x), tonumber(y), tonumber(z)) or nil end
  return nil
end
local function dec(s)
  if s:sub(1, 1) ~= "t" then return decScalar(s) end
  local t = {}
  for sk, sx in s:sub(2):gmatch("([^;=]+)=([^;]*)") do local k = decScalar(sk) if k ~= nil then t[k] = decScalar(sx) end end
  return t
end
local function animalByGuid(sGuid)
  for _, id in pairs(W.animalsDataHelpers:GetAllAnimalEntities() or {}) do
    if tostring(A:EntityIDToAnimalGUID(id)) == sGuid then return id end
  end
end
-- Entity ids are not the same in the two games (a zoo loaded twice gets other ids, seen 21/12/2026), so an object is
-- named by where it stands: "x,y,z#rank" among the objects the game can list (facilities, habitats, exhibits, staff
-- buildings, power, water treatment, entrances, shop inventories, temperature modifiers).
-- An object that is in none of these lists is not sent.
local T = W.transform
local tLists = { { "facilities", "GetAllFacilityEntityIDs" }, { "facilities", "GetAllHabitatsEntityIDs" }, { "facilities", "GetAllExhibitEntityIDs" },
  { "facilities", "GetAllShopEntityIDs" }, { "facilities", "GetAllToiletEntityIDs" }, { "facilities", "GetAllStaffBuildingEntityIDs" },
  { "facilities", "GetAllVendingMachineEntityIDs" }, { "park", "GetAllPowerProducerEntityIDs" }, { "park", "GetAllWaterTreatmentEntityIDs" },
  { "park", "GetParkEntrances" }, { "habitat", "GetHabitats" }, { "tours", "GetAllStops" } }   -- not the education sources: some of them walk
local tMap, tKeyOf, tMapTime = nil, nil, -10
local function posKey(e)
  local ok, p = pcall(function() return T:CalculateWorldPosition(e) end)
  if not ok or not p then return nil end
  return string.format("%.2f,%.2f,%.2f", p:GetX(), p:GetY(), p:GetZ())
end
local function rebuild()
  local seen, all = {}, {}
  local function add(e) if type(e) == "number" and not seen[e] then seen[e] = true all[#all + 1] = e end end
  for _, l in ipairs(tLists) do
    local o = W[l[1]]
    local ok, t = pcall(function() return o[l[2]](o) end)
    if ok and type(t) == "table" then for _, e in pairs(t) do add(e) end end
  end
  -- the stations of the rides (opened and closed one by one: attractions:OpenAttraction)
  pcall(function() for _, n in pairs(W.rides:GetAllRides() or {}) do for _, e in pairs(W.rides:GetStationsForRide(n) or {}) do add(e) end end end)
  -- children the lists do not give. Each function is only ever called on the kind of object the game calls it on:
  -- a wrong kind crashed both games (21/12/2026).
  local okS, tShops = pcall(function() return W.facilities:GetAllShopEntityIDs() end)
  if okS and type(tShops) == "table" then
    for _, e in pairs(tShops) do local ok, inv = pcall(function() return W.facilities:GetShopInventoryEntityID(e) end) if ok then add(inv) end end
  end
  local okH, tHabs = pcall(function() return W.habitat:GetHabitats() end)
  if okH and type(tHabs) == "table" then
    for _, h in pairs(tHabs) do
      local ok, t = pcall(function() return W.habitat:GetTemperatureModifersInHabitat(h) end)
      if ok and type(t) == "table" then for _, m in pairs(t) do if type(m) == "table" then add(m.nEntityID) end end end
    end
  end
  table.sort(all)
  tMap, tKeyOf = {}, {}
  local tAt = {}
  for _, e in ipairs(all) do
    local k = posKey(e)
    if k then
      tAt[k] = (tAt[k] or 0) + 1
      local sKey = k .. "#" .. tAt[k]
      tMap[sKey] = e
      tKeyOf[e] = sKey
    end
  end
  tMapTime = api.time.GetTotalTimeUnscaled()
end
local function fresh() if not tMap or api.time.GetTotalTimeUnscaled() - tMapTime > 2 then rebuild() end end
local function toPeer(e) fresh() local k = tKeyOf[e] if not k then rebuild() k = tKeyOf[e] end return k end
local stationNear
local function fromPeer(sKey)
  fresh()
  local e = tMap[sKey]
  if not e then rebuild() e = tMap[sKey] end
  -- (a station of a ride that was moved: the two games may round its place differently in the last figure)
  if not e then local k = tostring(sKey):match("^(.-)#1$") if k and stationNear then local ok, x = pcall(stationNear, k) e = ok and x or nil end end
  return e
end
M.Key, M.Find = toPeer, fromPeer
-- the same for something only shown (guestsync.lua): what is not in the lists is not looked for again each time, the lists are at most 20 s old
local function recent() if not tMap or api.time.GetTotalTimeUnscaled() - tMapTime > 20 then rebuild() end end
M.PeekKey = function(e) recent() return tKeyOf[e] end
M.PeekFind = function(sKey) recent() return tMap[sKey] end
-- stations of the rides, by their place
local function stations()
  local r = {}
  for _, n in pairs(W.rides:GetAllRides() or {}) do for _, e in pairs(W.rides:GetStationsForRide(n) or {}) do r[#r + 1] = e end end
  return r
end
local function stationKey(e) for _, x in pairs(stations()) do if x == e then return posKey(e) end end end
-- (two games may round the same place differently in the last figure: the nearest one within 2 cm is taken when none is just there)
local function near(s, t, fnKey)
  local x, y, z = tostring(s):match("^([^,]+),([^,]+),([^,]+)$")
  x, y, z = tonumber(x), tonumber(y), tonumber(z)
  local nBest, eBest = 0.0211, nil
  for _, e in pairs(t or {}) do
    local k = fnKey(e)
    if k == s then return e end
    if k and x and y and z then
      local a, b, c = k:match("^([^,]+),([^,]+),([^,]+)$")
      local d = math.max(math.abs(tonumber(a) - x), math.abs(tonumber(b) - y), math.abs(tonumber(c) - z))
      if d < nBest then nBest, eBest = d, e end
    end
  end
  return eBest
end
local function stationAt(s) return near(s, stations(), posKey) end
stationNear = stationAt
-- a ride: named by its stations, the first in order. (A ride of its own has no place in the lists)
local function rideKey(n)
  local r = {}
  for _, e in pairs(W.rides:GetStationsForRide(n) or {}) do r[#r + 1] = posKey(e) end
  table.sort(r)
  return r[1]
end
local function rideAt(s) return near(s, W.rides:GetAllRides(), rideKey) end
M.RideKey, M.RideAt = rideKey, rideAt
M.StationKey, M.StationAt = stationKey, stationAt
M.Stations = function() local r = {} for _, e in pairs(stations()) do r[#r + 1] = tostring(posKey(e)) end table.sort(r) return #r .. ":" .. table.concat(r, " ") end
local fnToken, nTokenOf = W.ridestation and W.ridestation.GetRideStationEditToken, nil
if type(fnToken) == "function" then rawset(W.ridestation, "GetRideStationEditToken", function(self, e, ...) nTokenOf = e return fnToken(self, e, ...) end) end
M.UnhookToken = function() if type(fnToken) == "function" then rawset(W.ridestation, "GetRideStationEditToken", fnToken) end end
local function zoneKey(e) if not W.parkzone:IsParkZoneEntity(e) then return nil end local n = W.parkzone:GetParkZoneStableIDFromEntityID(e) return n and tostring(n) end
local function zoneAt(s)   -- looked for among the zones there are: an unknown number never reaches the game
  for _, g in ipairs({ W.parkzone.ParkZoneGridType_Ecosystem, W.parkzone.ParkZoneGridType_PlayableArea, W.parkzone.ParkZoneGridType_PaperDesign }) do
    for _, e in pairs(W.parkzone:GetAllParkZones(g) or {}) do if zoneKey(e) == s then return e end end
  end
end
M.ZoneKey, M.ZoneAt = zoneKey, zoneAt
M.Keys = function() rebuild() local r = {} for k in pairs(tMap) do r[#r + 1] = k end table.sort(r) return #r .. ":" .. table.concat(r, " ") end
-- running loans: number <-> name of the offer
local function loans() local ok, t = pcall(function() return W.money:GetActiveLoansList() end) return ok and type(t) == "table" and t or {} end
local function loanName(n) for _, l in pairs(loans()) do if l.nActiveLoanID == n then return l.sLoanOfferID end end end
local function loanId(s) for _, l in pairs(loans()) do if l.sLoanOfferID == s then return l.nActiveLoanID, l.nDebtRemaining end end end
-- a call to the staff about an animal names it by its GUID ("g..."), any other by the place where it stands ("p...")
local function animalJob(n)
  for _, s in ipairs({ "AnimalFuneral", "AnimalTranquilisation", "AnimalTransport" }) do if n ~= nil and W.staff["JobType_" .. s] == n then return true end end
  return false
end
local function jobTarget(x, n)
  if animalJob(n) then local g = A:EntityIDToAnimalGUID(x) return g and "g" .. tostring(g) end
  local k = toPeer(x) return k and "p" .. k
end
-- A slider calls its function many times a second: the first value goes at once, then the latest one every 0.3 s.
local tSoon = {}   -- api|function|target -> { t = when it was last sent, s = the value that waits }
local function sendNow(s) M.nSent = M.nSent + 1 L("send " .. s .. " -> " .. tostring(MPZ.Coop.N.send(s))) end
local function sendSoon(s, sFn)
  local sKey = sFn:sub(1, 3) == "Set" and s:match("^(SET|[^|]*|[^|]*|[^|]*)|")
  if not sKey then M.Flush(true) sendNow(s) return end   -- a reset or an order after a slider: its last value goes first
  -- the arguments before the last one say which item is set: only calls about the same one replace each other
  sKey = sKey .. "|" .. (s:sub(#sKey + 2):match("^(.*)~[^~]*$") or "")
  local t, x = api.time.GetTotalTimeUnscaled(), tSoon[sKey]
  if x and t - x.t < 0.3 then x.s = s else tSoon[sKey] = { t = t } sendNow(s) end
end
M.Flush = function(bAll)
  local t = api.time.GetTotalTimeUnscaled()
  for k, x in pairs(tSoon) do
    if x.s and (bAll or t - x.t >= 0.3) then local s = x.s x.s, x.t = nil, t sendNow(s)
    elseif t - x.t > 5 then tSoon[k] = nil end
  end
end
local function flood(sName)
  local t, r = api.time.GetTotalTime(), M.tRate[sName]
  if not r or t - r.t0 > 5 then M.tRate[sName] = { t0 = t, n = 1 } return false end
  r.n = r.n + 1
  if r.n > 600 then   -- no hand does that: the game itself calls it at every frame
    M.tOff[sName] = true L("SWITCHED OFF " .. sName .. ": called in a loop by the game") return true end
  return false
end
for sApi, t in pairs(tCalls) do
  local o = W[sApi]
  for sFn, sKind in pairs(t) do
    local sName = sApi .. ":" .. sFn
    local prev = o and o[sFn]
    if type(prev) ~= "function" then L("no function " .. sName)
    else
      M.tPrev[sName] = prev
      rawset(o, sFn, function(self, ...)
        local sMsg
        if not bApply and not M.tOff[sName] and not flood(sName) then
          local ok, r = pcall(function(n, ...)
            local a, i0, sTarget = {}, 1, "-"
            if sKind ~= "-" then
              local x = (...)
              i0 = 2
              if sKind == "a" then sTarget = A:EntityIDToAnimalGUID(x) elseif sKind == "l" then sTarget = loanName(x) elseif sKind == "u" then sTarget = W.exhibits:ExhibitAnimalEntityIDToUID(x) elseif sKind == "z" then sTarget = zoneKey(x) elseif sKind == "s" then sTarget = stationKey(x) elseif sKind == "r" then sTarget = M.RideKey(x) elseif sKind == "h" then sTarget = M.RideKey(api.track.GetTrackEntity(x)) elseif sKind == "t" then sTarget = nTokenOf and stationKey(nTokenOf) elseif sKind == "j" then sTarget = jobTarget(x, (select(2, ...))) else sTarget = toPeer(x) end
              if sTarget == nil or sTarget == "" then M.nNotSent = M.nNotSent + 1 L("NOT SENT " .. sName .. ": no shared name for " .. tostring(x)) return nil end
            end
            if sFn == "SetExhibitInteriorSpecies" then n = 2 end   -- a third one is a token of this game
            for i = i0, n do
              local v = (select(i, ...))
              if sKind == "c" and i == 2 then v = tostring(A:EntityIDToAnimalGUID(v)) end
              if sKind == "x" and i == 3 then v = W.exhibits:ExhibitAnimalEntityIDToUID(v) end
              local s = enc(v)
              if not s then M.nNotSent = M.nNotSent + 1 L("NOT SENT " .. sName .. ": argument " .. i .. " is a " .. type((select(i, ...)))) return nil end
              a[#a + 1] = s
            end
            if sKind == "u" then return "SET|" .. sApi .. "|" .. sFn .. "UsingUID|-|" .. enc(sTarget) .. "~" .. table.concat(a, "~") end
            return "SET|" .. sApi .. "|" .. sFn .. "|" .. tostring(sTarget) .. "|" .. table.concat(a, "~")
          end, select("#", ...), ...)
          if ok then sMsg = r else L("record error " .. sName .. " " .. tostring(r)) end
        end
        local tR = table.pack(prev(self, ...))
        if sFn == "ApplyFlexiColoursToStaffType" then MPZ.nQuietCommit = MPZ.nTicks end   -- the change it returns is committed next: sent already
        if sMsg then
          sendSoon(sMsg, sFn)
        end
        return table.unpack(tR, 1, tR.n)
      end)
    end
  end
end
-- (the window of a ride names it with the function of api.track, which takes no self; the list of the rides with that of the zoo's)
local fnRideName = api.track and api.track.SetRideName
if type(fnRideName) == "function" and not rawequal(api.track, W.track) then
  M.fnRideNameSeen = function(holder, sName, ...)
    if not bApply and type(sName) == "string" then
      local ok, k = pcall(function() return M.RideKey(api.track.GetTrackEntity(holder)) end)
      if ok and k then sendSoon("SET|track|SetRideName|" .. k .. "|" .. enc(sName), "SetRideName") else L("NOT SENT: the name of a ride") end
    end
    return fnRideName(holder, sName, ...)
  end
  pcall(rawset, api.track, "SetRideName", M.fnRideNameSeen)
end
MPZ.Coop.H.SET = function(a)
  M.nRecv = M.nRecv + 1
  local sApi, sFn, sTarget = tostring(a[2]), tostring(a[3]), a[4]
  if sApi == "ui2" and sFn == "SetEntityName" and M.fnName then
    local e, s = fromPeer(sTarget), dec(a[5] or "")
    if not e or type(s) ~= "string" then return "REFUSED|SET|" .. sFn .. "|no object at " .. tostring(sTarget) end
    bApply = true
    local ok, r = pcall(M.fnName, e, s:sub(1, 200))
    bApply = false
    return (ok and "OK" or "ERROR") .. "|SET|" .. sFn .. "|" .. tostring(ok and sTarget or r)
  end
  local sKind = tCalls[sApi] and tCalls[sApi][sFn]
  local prev = M.tPrev[sApi .. ":" .. sFn]
  if not sKind or not prev then return "REFUSED|SET|" .. sFn .. "|not allowed" end
  local t, n = {}, 0
  if sKind == "a" then
    local x = animalByGuid(sTarget)
    if not x then return "REFUSED|SET|" .. sFn .. "|unknown animal " .. tostring(sTarget) end
    n = 1 t[1] = x
  elseif sKind == "e" or sKind == "x" or sKind == "c" then
    local x = fromPeer(sTarget)
    if not x then return "REFUSED|SET|" .. sFn .. "|no object at " .. tostring(sTarget) end
    n = 1 t[1] = x
  elseif sKind == "j" then
    local c, s = tostring(sTarget):sub(1, 1), tostring(sTarget):sub(2)
    local nJob = dec((a[5] or ""):match("^[^~]*"))
    local x
    if animalJob(nJob) then x = c == "g" and animalByGuid(s) or nil else x = c == "p" and fromPeer(s) or nil end   -- never a building's job on an animal, or the reverse
    if not x then return "REFUSED|SET|" .. sFn .. "|no subject " .. tostring(sTarget) end
    -- as the game's screens: asked once, called off only while it exists
    local okJ, bHas = pcall(function() return W.staff:DoesJobTypeExistOnSubject(x, nJob) end)
    if okJ and (bHas and true or false) == (sFn == "RequestJob") then return "OK|SET|" .. sFn .. "|nothing to do" end
    n = 1 t[1] = x
  elseif sKind == "r" or sKind == "h" then
    local x = M.RideAt(tostring(sTarget))
    if x and sKind == "h" then x = api.track.GetTrackHolder(x) end
    if not x then return "REFUSED|SET|" .. sFn .. "|no ride at " .. tostring(sTarget) end
    n = 1 t[1] = x
  elseif sKind == "z" or sKind == "s" or sKind == "t" then
    local x
    if sKind == "z" then x = zoneAt(sTarget) else x = stationAt(sTarget) end
    if x and sKind == "t" then x = fnToken(W.ridestation, x) end
    if not x then return "REFUSED|SET|" .. sFn .. "|nothing at " .. tostring(sTarget) end
    n = 1 t[1] = x
  elseif sKind == "l" then
    local x, nDebt = loanId(sTarget)
    if not x then return "REFUSED|SET|" .. sFn .. "|no running loan " .. tostring(sTarget) end
    -- as the game's screen: a loan is closed once repaid, and repaid while something is due (each game repays at its own pace)
    if sFn ~= "SetLoanRepaymentAmount" and type(nDebt) == "number" and (sFn == "CompletePaidLoan") ~= (nDebt <= 0) then
      if sFn == "RepayLoan" then return "OK|SET|" .. sFn .. "|repaid already" end
      pcall(M.tPrev["money:RepayLoan"], W.money, x)   -- closed at the other player's: what is left here is due now
      x, nDebt = loanId(sTarget)
      if not x or type(nDebt) == "number" and nDebt > 0 then return "REFUSED|SET|" .. sFn .. "|still due" end
    end
    n = 1 t[1] = x
  end
  if a[5] and a[5] ~= "" then for part in (a[5] .. "~"):gmatch("(.-)~") do n = n + 1 t[n] = dec(part) end end
  if sFn:match("UsingUID$") or sFn == "TeleportExhibitAnimal" or sKind == "x" then   -- an animal that is no longer here must not reach the game
    local sUid, bHere = t[sKind == "x" and 3 or sFn == "TeleportExhibitAnimal" and 2 or 1], false
    for _, x in pairs(W.facilities:GetAllExhibitEntityIDs() or {}) do
      for _, g in pairs(W.exhibits:GetAnimalsInExhibit(x) or {}) do if (type(g) == "table" and tostring(W.exhibits:ExhibitAnimalEntityIDToUID(g.nEntityID)) or tostring(g)) == tostring(sUid) then bHere = true end end   -- (the game lists tables { nEntityID, ... })
    end
    -- (one kept in storage is in no exhibit yet; one that lives in both kinds of homes may still be a habitat animal. Alive in
    -- either way, as the game checks before it moves one: AnimalMovementEditMode.VerifyAnimals)
    if not bHere and sFn == "TeleportExhibitAnimal" and sUid ~= nil then
      local okD, bIs = pcall(function() return W.exhibits:AnimalDataExists(sUid) and W.exhibits:IsAnimalUIDAlive(sUid) end)
      bHere = okD and bIs == true
      local e = not bHere and animalByGuid(tostring(sUid))
      if e then
        local okA, bA = pcall(function()
          if not W.animals:IsAlive(e) then return false end
          local _, bExh = W.animals:GetSpeciesPlacementOptions(W.animals:GetSpeciesFromGUID(sUid)) return bExh
        end)
        bHere = okA and bA == true
      end
    end
    if not bHere then return "REFUSED|SET|" .. sFn .. "|unknown animal " .. tostring(sUid) end
  end
  if sKind == "c" then t[2] = animalByGuid(t[2]) if not t[2] then return "REFUSED|SET|" .. sFn .. "|unknown animal" end end
  if sKind == "x" then t[3] = W.exhibits:ExhibitAnimalUIDToEntityID(t[3]) if t[3] == nil then return "REFUSED|SET|" .. sFn .. "|no entity" end end
  if sKind == "u" then return "REFUSED|SET|" .. sFn .. "|not a message" end
  if sFn == "SetStationName" or sFn == "SetRideName" or sFn == "SetParkZoneName_PlayerOverride" then
    if type(t[2]) ~= "string" then return "REFUSED|SET|" .. sFn .. "|name" end
    n = 2 t[2] = t[2]:sub(1, 200)
  elseif sFn == "SetTicketPrice" then
    if type(t[2]) ~= "number" or not (t[2] >= 0 and t[2] <= 1e6) then return "REFUSED|SET|" .. sFn .. "|price" end
    n = 2 t[2] = math.floor(t[2])
  elseif sFn == "OpenRide" or sFn == "TestRide" then
    -- (its window has no such button while the ride is not ready: broken down, without power, a track not closed)
    local okC, bCan = pcall(function() if sFn == "OpenRide" then return W.rides:CanBeOpened(t[1]) end return W.rides:CanBeTested(t[1]) end)
    if okC and bCan == false then return "REFUSED|SET|" .. sFn .. "|not ready here" end
    n = 1
  elseif sFn == "SetStationLoadRules" then
    local tIs = { minLoadFraction = "number", minWait = "number", minWaitEnabled = "boolean", maxWait = "number", maxWaitEnabled = "boolean", leaveIfWaiting = "boolean", timeBetweenDepartures = "number" }
    local tR = type(t[2]) == "table" and W.rides:GetStationLoadRules(t[1]) or nil
    if type(tR) ~= "table" then return "REFUSED|SET|" .. sFn .. "|rules" end
    for k, v in pairs(t[2]) do if tIs[k] == type(v) and v == v then tR[k] = v end end   -- this game's rules, changed where the message says so
    n = 2 t[2] = tR
  end
  if sFn == "SetExhibitInteriorSpecies" then
    n = 2
    local okS, bS = pcall(function()
      for _, v in pairs(W.exhibits:GetAnimalDatabaseEntries()) do if v.sSpecies == t[2] then return W.exhibits:ExhibitTypeSupportsSpecies(W.exhibits:GetExhibitType(t[1]), t[2]) end end
    end)
    if not okS or not bS then return "REFUSED|SET|" .. sFn .. "|species " .. tostring(t[2]) end
  end
  -- two players who take the same loan at once: it was taken here already
  if sFn == "TakeLoanOffer" and loanId(t[1]) then return "REFUSED|SET|" .. sFn .. "|already running" end
  bApply = true
  local ok, r = pcall(prev, W[sApi], table.unpack(t, 1, n))
  bApply = false
  -- an animal that came from a habitat (some species live in both): the game removes it there once it is in the exhibit
  if ok and sFn == "TeleportExhibitAnimal" then local e = animalByGuid(tostring(t[2])) if e then pcall(W.animals.RemoveAnimal, W.animals, e) end end
  -- the uniforms come back as a change to commit, as the staff screen does
  if ok and sFn == "ApplyFlexiColoursToStaffType" and r ~= nil and MPZ.Coop.Commit then return (MPZ.Coop.Commit(r) and "OK" or "REFUSED") .. "|SET|" .. sFn end
  if not ok then return "ERROR|SET|" .. sFn .. "|" .. tostring(r) end
  return "OK|SET|" .. sFn .. "|" .. tostring(sTarget)
end
-- Loans. Each game works out its own offers (seen 22/12/2026: 4 950 000 here, 4 250 000 there, for the same offer) and pays back at its
-- own pace, so the host sends its offers and its running loans, and the guest follows:
--   LOANS|offer=amount;...|name;name...      every 10 s, and as soon as something changed
local tOdd = {}   -- the guest's loans that differ from the host's: put right when they still do in the next message
MPZ.Coop.H.LOANS = function(a)
  if not MPZ.sCoopPeer or MPZ.bNoSimApply then return "OK|LOANS" end
  local m, tOn, tOdd2 = W.money, {}, {}
  for _, l in pairs(loans()) do tOn[l.sLoanOfferID] = l end
  local tAmount, tHost = {}, {}
  for s, n in (a[2] or ""):gmatch("([^=;]+)=([^;]+)") do tAmount[s] = tonumber(n) end
  for s in (a[3] or ""):gmatch("[^;]+") do tHost[s] = true end
  for _, o in pairs(m:GetLoanOffersList() or {}) do
    local n = tAmount[o.sNameID]
    if n and n > 0 and n ~= o.nTotalLoan and not tOn[o.sNameID] then m:ScenarioOverrideLoanOfferAmount(o.sNameID, n) end
  end
  bApply = true
  local ok, err = pcall(function()
    for s in pairs(tHost) do
      if not tOn[s] and tAmount[s] then
        if tOdd[s] then L("loan " .. s .. " runs in the host's zoo: taken here") m:TakeLoanOffer(s) else tOdd2[s] = true end
      end
    end
    for s, l in pairs(tOn) do
      if not tHost[s] then
        if tOdd[s] then
          L("loan " .. s .. " is over in the host's zoo: closed here")
          if (l.nDebtRemaining or 0) > 0 then m:SetCash(math.max(tonumber(tostring(m:GetCash())) or 0, l.nDebtRemaining * 1.5)) m:RepayLoan(l.nActiveLoanID) end   -- the host's cash comes back within a second
          local x = loanId(s)
          if x then m:CompletePaidLoan(x) end
        else tOdd2[s] = true end
      end
    end
  end)
  bApply = false
  tOdd = tOdd2
  if not ok then return "ERROR|LOANS|" .. tostring(err) end
  return "OK|LOANS"
end
M.LoansFrame = function()
  local r, t = {}, {}
  for _, o in pairs(W.money:GetLoanOffersList() or {}) do r[#r + 1] = o.sNameID .. "=" .. string.format("%.9g", o.nTotalLoan) end
  for _, l in pairs(loans()) do t[#t + 1] = l.sLoanOfferID end
  table.sort(r) table.sort(t)
  return "LOANS|" .. table.concat(r, ";") .. "|" .. table.concat(t, ";")
end
MPZ.nSetGen = (MPZ.nSetGen or 0) + 1
local nGen = MPZ.nSetGen
-- names given by a player: habitats, shops, exhibits, buildings (staff, animals and tours have their own functions)
local fnName = api.ui2 and api.ui2.SetEntityName
if fnName then
  M.fnName = fnName
  M.fnNameSeen = function(e, s, ...)
    if not bApply and type(s) == "string" and type(e) == "number" and not (MPZ.TourSync and MPZ.TourSync.tUid[e]) then
      local ok, k = pcall(toPeer, e)
      if ok and k then sendNow("SET|ui2|SetEntityName|" .. k .. "|" .. enc(s)) end
    end
    return fnName(e, s, ...)
  end
  rawset(api.ui2, "SetEntityName", M.fnNameSeen)
end
MPZ.tTasks = MPZ.tTasks or {}
MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
  while MPZ.nSetGen == nGen do
    M.Flush()
    if api.task.YieldFrame() then return end
  end
end)
if not MPZ.sCoopPeer and W.money and W.money.GetLoanOffersList then
  MPZ.tTasks = MPZ.tTasks or {}
  MPZ.tTasks[#MPZ.tTasks + 1] = api.task.Spawn(function()
    local tNext, tFull, sLast = 0, 0, ""
    while MPZ.nSetGen == nGen do
      local t = api.time.GetTotalTimeUnscaled()
      if t >= tNext and not MPZ.bFrozen then
        tNext = t + 2
        local ok, s = pcall(M.LoansFrame)
        if ok and (s ~= sLast or t >= tFull) then sLast, tFull = s, t + 10 MPZ.Coop.N.send(s) end
      end
      if api.task.YieldFrame() then return end
    end
  end)
end
M.State = function()
  local off = {}
  for k in pairs(M.tOff) do off[#off + 1] = k end
  return string.format("setsync sent=%d recv=%d notsent=%d off=%s", M.nSent, M.nRecv, M.nNotSent, table.concat(off, ","))
end
M.Uninstall = function()
  M.UnhookToken()
  if M.fnName and api.ui2.SetEntityName == M.fnNameSeen then rawset(api.ui2, "SetEntityName", M.fnName) end
  if M.fnRideNameSeen and api.track.SetRideName == M.fnRideNameSeen then rawset(api.track, "SetRideName", fnRideName) end
  MPZ.nSetGen = (MPZ.nSetGen or 0) + 1
  MPZ.Coop.H.LOANS = nil
  for sName, prev in pairs(M.tPrev) do local sApi, sFn = sName:match("([^:]+):(.+)") rawset(W[sApi], sFn, prev) end
  MPZ.Coop.H.SET = nil
end
local n = 0
for _ in pairs(M.tPrev) do n = n + 1 end
return "setsync ready, " .. n .. " functions"
