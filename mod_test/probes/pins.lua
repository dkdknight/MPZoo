-- What the game does with the species pinned to a habitat and the number of animals planned for each. Run on a COPY of a zoo, one player, no
-- session: it pins two species to the first habitat, changes the planned numbers, and puts the pins back. Needed before those numbers can be
-- shared: ChangePinnedSpeciesAdultPopulation names neither the habitat nor the species it is about.
if MPZ and MPZ.bSession then return "not during a session" end
local H = api.world.GetWorldAPIs().habitat
local r, seen = {}, {}
local function add(s) r[#r + 1] = tostring(s) end
local function scan(t) if type(t) == "table" then for k in pairs(t) do if type(k) == "string" and not seen[k] and (k:find("Pin") or k:find("Plan") or k:find("Population") or k:find("Space") or k:find("Require")) then seen[k] = true add(k) end end end end
scan(H) local mt = getmetatable(H) if mt then scan(mt) scan(mt.__index) end
table.sort(r) r = { "functions: " .. table.concat(r, " ") }
local e = (H:GetHabitats() or {})[1]
if not e then return r[1] .. "\nno habitat" end
local function call(s, ...) local t = table.pack(pcall(H[s], H, ...)) local o = {} for i = 1, t.n do o[i] = tostring(t[i]) end add(s .. " -> " .. table.concat(o, ", ")) return t[2] end
local tAll = require("Objectives.ObjectiveUtils").GetAnimalList()
local tHad = {}
for _, s in ipairs(tAll) do if H:IsSpeciesPinnedInHabitat(e, s) then tHad[#tHad + 1] = s end end
add("pinned already: " .. table.concat(tHad, " "))
local a, b = tAll[1], tAll[2]
for _, s in ipairs({ a, b }) do call("SetHabitatSpeciesPinnedStatus", e, s, true) call("IsSpeciesPinnedInHabitat", e, s) end
call("SelectHabitatPinnedSpeciesToView", e)
for _, s in ipairs({ a, b, a }) do
  call("ViewSpeciesPinnedInHabitat", s) call("ChangePinnedSpeciesAdultPopulation", 5) call("ChangePinnedSpeciesJuvenilePopulation", 2)
  call("HavePinnedRequirementsBeenMet", e, s)
  for k in pairs(seen) do if k:find("^Get") then add("  " .. k .. " (habitat, species)") call(k, e, s) end end
end
for _, s in ipairs({ a, b }) do local bHad = false for _, x in ipairs(tHad) do bHad = bHad or x == s end if not bHad then call("SetHabitatSpeciesPinnedStatus", e, s, false) end end
return table.concat(r, "\n")
